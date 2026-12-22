import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../services/ai_payment_parser.dart';
import '../services/transaction_deduplicator.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

class AddEditTransactionSheet extends StatefulWidget {
  const AddEditTransactionSheet({
    super.key,
    required this.controller,
    this.existing,
    this.openSmartPasteInitially = false,
    this.initialSmartText,
  });

  final LedgerController controller;
  final TransactionRecord? existing;
  final bool openSmartPasteInitially;
  final String? initialSmartText;

  @override
  State<AddEditTransactionSheet> createState() =>
      _AddEditTransactionSheetState();
}

class _AddEditTransactionSheetState extends State<AddEditTransactionSheet> {
  late TransactionType _type;
  late String _categoryId;
  late String _paymentMethod;
  late TransactionSource _source;
  late DateTime _createdAt;
  late String _rawText;

  final _amountCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _smartTextCtrl = TextEditingController();

  bool _showSmartPaste = false;
  bool _isParsing = false;
  bool _isParsingWithAi = false;
  AiParseStage? _parseStage;
  Duration _parseElapsed = Duration.zero;
  Timer? _parseElapsedTimer;
  DateTime? _parseStartedAt;
  String? _parseFeedback;
  bool _parseFeedbackIsError = false;
  DuplicateMatch? _duplicateWarning;
  List<_MultiDraftEntry> _multiParsedItems = [];
  bool _userPickedCategoryManually = false;
  String? _learnedCategoryHint;

  static const _aiParseSteps = <String>['整理原文', '模型推理', '校准用途'];

  void _startParseProgressClock() {
    _parseElapsedTimer?.cancel();
    _parseStartedAt = DateTime.now();
    _parseElapsed = Duration.zero;
    _parseElapsedTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) {
        if (!mounted || !_isParsing || _parseStartedAt == null) return;
        setState(() {
          _parseElapsed = DateTime.now().difference(_parseStartedAt!);
        });
      },
    );
  }

  void _stopParseProgressClock() {
    _parseElapsedTimer?.cancel();
    _parseElapsedTimer = null;
  }

  static const _sampleTexts = <String, String>{
    '微信支付示例': '微信支付\n支付成功\n瑞幸咖啡(科技园店)\n¥21.50\n付款方式: 零钱通',
    '一句话多笔示例': '早饭包子8块，午饭美团外卖32.5，晚上滴滴打车18元',
    '历史账单示例': '账单详情\n星巴克咖啡\n-38.00\n当前状态: 支付成功\n支付时间: 2026年3月15日 14:22:08\n支付方式: 微信支付',
    '银行短信示例': '【招商银行】您尾号6688信用卡06日18:22消费人民币86.40元，商户：盒马鲜生，当前可用额度12345.00元。',
  };

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _type = existing.type;
      _categoryId = existing.categoryId;
      _paymentMethod = existing.paymentMethod;
      _source = existing.source;
      _createdAt = existing.createdAt;
      _rawText = existing.rawText;
      _amountCtrl.text = existing.amount.toStringAsFixed(2);
      _merchantCtrl.text = existing.merchant;
      _noteCtrl.text = existing.note;
    } else {
      _type = TransactionType.expense;
      final firstExpense = widget.controller.categories
          .where((c) => c.type == TransactionType.expense)
          .firstOrNull;
      _categoryId = firstExpense?.id ?? 'food';
      _paymentMethod =
          widget.controller.paymentMethods.firstOrNull?.name ?? '微信支付';
      _source = TransactionSource.manual;
      _createdAt = DateTime.now();
      _rawText = '';
    }
    _showSmartPaste = widget.openSmartPasteInitially ||
        (widget.initialSmartText?.trim().isNotEmpty ?? false);
    if (widget.existing == null) {
      _merchantCtrl.addListener(_onMerchantChanged);
    }
    final initialText = widget.initialSmartText?.trim();
    if (initialText != null && initialText.isNotEmpty) {
      _smartTextCtrl.text = initialText;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSmartParse();
      });
    }
  }

  void _onMerchantChanged() {
    if (_userPickedCategoryManually) return;
    final text = _merchantCtrl.text.trim();
    if (text.length < 2) {
      if (_learnedCategoryHint != null) {
        setState(() => _learnedCategoryHint = null);
      }
      return;
    }
    final learned = widget.controller.lookupLearnedCategoryForMerchant(text);
    if (learned != null) {
      if (_categoryId != learned.id ||
          _type != learned.type ||
          _learnedCategoryHint != learned.name) {
        setState(() {
          _type = learned.type;
          _categoryId = learned.id;
          _learnedCategoryHint = learned.name;
        });
      }
    } else if (_learnedCategoryHint != null) {
      setState(() => _learnedCategoryHint = null);
    }
  }

  @override
  void dispose() {
    _stopParseProgressClock();
    _merchantCtrl.removeListener(_onMerchantChanged);
    _amountCtrl.dispose();
    _merchantCtrl.dispose();
    _noteCtrl.dispose();
    _smartTextCtrl.dispose();
    super.dispose();
  }

  List<ExpenseCategory> get _filteredCategories => widget.controller.categories
      .where((c) => c.type == _type)
      .toList();

  Future<void> _runSmartParse({bool forceAi = false}) async {
    final text = _smartTextCtrl.text.trim();
    if (text.isEmpty) {
      setState(() => _parseFeedback = '请先粘贴支付截屏文字、银行短信或输入一句话（支持多笔）');
      return;
    }

    setState(() {
      _isParsing = true;
      _isParsingWithAi = forceAi || widget.controller.aiConfig.isAutoReady;
      _parseStage = _isParsingWithAi
          ? AiParseStage(
              stepIndex: 0,
              progress: 0.16,
              title: 'AI 正在深度识文分析',
              detail: '正在整理 ${text.length} 字账单文本…',
            )
          : null;
      _parseFeedback = null;
      _parseFeedbackIsError = false;
      _duplicateWarning = null;
      _multiParsedItems = [];
    });
    if (_isParsingWithAi) {
      _startParseProgressClock();
    }

    final parsedList = await widget.controller.parseMultiplePaymentTexts(
      text,
      forceAi: forceAi,
      onStage: (stage) {
        if (!mounted) return;
        setState(() => _parseStage = stage);
      },
    );
    _stopParseProgressClock();
    if (!mounted) return;

    if (parsedList.length >= 2 && widget.existing == null) {
      final now = DateTime.now();
      final drafts = parsedList
          .where((p) => p.amount != null && p.amount! > 0)
          .map((p) {
        final occurredAt = p.transactionTime ?? now;
        final dup = widget.controller.findDuplicateFor(
          amount: p.amount!,
          type: p.type,
          occurredAt: occurredAt,
          merchant: p.merchant,
          rawText: text,
        );
        return _MultiDraftEntry(
          parsed: p,
          occurredAt: occurredAt,
          duplicate: dup,
          selected: dup == null,
        );
      }).toList();

      setState(() {
        _isParsing = false;
        _isParsingWithAi = false;
        _parseStage = null;
        _multiParsedItems = drafts;
        _rawText = text;
        _parseFeedback =
            '${drafts.first.parsed.usedAi ? "AI 灵犀" : "离线规则"}：已从一句话拆出 ${drafts.length} 笔账单，核对勾选后可一键批量入账';
      });
      return;
    }

    final parsed = parsedList.first;
    final effectiveTime = parsed.transactionTime ?? _createdAt;
    final dup = (parsed.amount != null && widget.existing == null)
        ? widget.controller.findDuplicateFor(
            amount: parsed.amount!,
            type: parsed.type,
            occurredAt: effectiveTime,
            merchant: parsed.merchant,
            rawText: text,
          )
        : null;

    setState(() {
      _isParsing = false;
      _isParsingWithAi = false;
      _parseStage = null;
      _type = parsed.type;
      if (parsed.amount != null) {
        _amountCtrl.text = parsed.amount!.toStringAsFixed(2);
      }
      _merchantCtrl.text = parsed.merchant;
      _paymentMethod = parsed.paymentMethod;
      _categoryId = parsed.suggestedCategoryId;
      if (parsed.transactionTime != null) {
        _createdAt = parsed.transactionTime!;
      }
      if (parsed.note.isNotEmpty && _noteCtrl.text.trim().isEmpty) {
        _noteCtrl.text = parsed.note;
      }
      _rawText = text;
      _duplicateWarning = dup;
      final timeHint = parsed.transactionTime != null
          ? ' · 已识别时间 ${DateFormat('yyyy-MM-dd HH:mm').format(parsed.transactionTime!)}'
          : '';
      _parseFeedbackIsError = forceAi && !parsed.usedAi;
      _parseFeedback =
          '${parsed.usedAi ? "AI 灵犀" : "离线规则"}：推荐用途「${parsed.suggestedCategoryName}」$timeHint · ${parsed.diagnostic}';
    });
  }

  Future<void> _reparseExistingWithAi() async {
    final raw = _rawText.trim();
    if (raw.isEmpty) return;
    if (!widget.controller.aiConfig.hasCredentials) {
      showInkToast(
        context,
        '请先在「器用 → AI 识文灵犀」填写 Base URL 与 API Key',
        isError: true,
      );
      return;
    }

    final prevMerchant = _merchantCtrl.text.trim();
    final prevCategoryId = _categoryId;
    final prevMethod = _paymentMethod;
    final prevAmount = _amountCtrl.text.trim();

    setState(() {
      _isParsing = true;
      _isParsingWithAi = true;
      _parseStage = AiParseStage(
        stepIndex: 0,
        progress: 0.16,
        title: 'AI 正在深度重识原始账单',
        detail: '正在整理 ${raw.length} 字原始截屏/短信摘录…',
      );
      _parseFeedback = null;
      _parseFeedbackIsError = false;
    });
    _startParseProgressClock();

    final parsed = await widget.controller.parsePaymentText(
      raw,
      forceAi: true,
      onStage: (stage) {
        if (!mounted) return;
        setState(() => _parseStage = stage);
      },
    );
    final elapsedMs = _parseStartedAt == null
        ? 0
        : DateTime.now().difference(_parseStartedAt!).inMilliseconds;
    _stopParseProgressClock();
    if (!mounted) return;

    setState(() {
      _isParsing = false;
      _isParsingWithAi = false;
      _parseStage = null;
      if (parsed.usedAi) {
        _type = parsed.type;
        if (parsed.amount != null && parsed.amount! > 0) {
          _amountCtrl.text = parsed.amount!.toStringAsFixed(2);
        }
        if (parsed.merchant.trim().isNotEmpty) {
          _merchantCtrl.text = parsed.merchant.trim();
        }
        if (parsed.paymentMethod.trim().isNotEmpty &&
            parsed.paymentMethod.trim() != '其他支付') {
          _paymentMethod = parsed.paymentMethod.trim();
        }
        _categoryId = parsed.suggestedCategoryId;
        _userPickedCategoryManually = true;
        if (parsed.transactionTime != null) {
          _createdAt = parsed.transactionTime!;
        }
        if (parsed.note.isNotEmpty && _noteCtrl.text.trim().isEmpty) {
          _noteCtrl.text = parsed.note;
        }
        final diffs = <String>[];
        if (_amountCtrl.text.trim() != prevAmount) diffs.add('金额');
        if (_merchantCtrl.text.trim() != prevMerchant) diffs.add('商户');
        if (_categoryId != prevCategoryId) diffs.add('用途');
        if (_paymentMethod != prevMethod) diffs.add('渠道');
        final diffLabel =
            diffs.isEmpty ? '识别结果与当前一致' : '已更新${diffs.join("、")}';
        final secLabel = (elapsedMs / 1000.0).toStringAsFixed(1);
        _parseFeedbackIsError = false;
        _parseFeedback =
            '✨ AI 已重新识别：${parsed.merchant} · ${parsed.paymentMethod} → 「${parsed.suggestedCategoryName}」（${secLabel}s · $diffLabel），核对后点底部「保存修订」生效';
      } else {
        _parseFeedbackIsError = true;
        _parseFeedback = parsed.diagnostic.isNotEmpty
            ? parsed.diagnostic
            : 'AI 暂未返回结果，已保留当前账单内容';
      }
    });
  }

  Future<void> _saveMultiParsedBatch() async {
    final chosen = _multiParsedItems.where((d) => d.selected).toList();
    if (chosen.isEmpty) {
      showInkToast(context, '请至少勾选 1 笔待入账记录', isError: true);
      return;
    }
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final records = [
      for (var i = 0; i < chosen.length; i++)
        TransactionRecord(
          id: 'tx_multi_${stamp}_$i',
          amount: chosen[i].parsed.amount!,
          type: chosen[i].parsed.type,
          categoryId: chosen[i].parsed.suggestedCategoryId,
          categoryName: chosen[i].parsed.suggestedCategoryName,
          merchant: chosen[i].parsed.merchant,
          paymentMethod: chosen[i].parsed.paymentMethod,
          note: chosen[i].parsed.note,
          source: TransactionSource.manual,
          rawText: _rawText,
          createdAt: chosen[i].occurredAt,
        ),
    ];
    await widget.controller.addTransactionsBatch(records);
    if (!mounted) return;
    Navigator.of(context).pop(records.first);
  }

  Future<void> _pickDateTime() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _createdAt,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_createdAt),
    );
    if (!mounted) return;
    setState(() {
      _createdAt = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime?.hour ?? _createdAt.hour,
        pickedTime?.minute ?? _createdAt.minute,
      );
    });
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amountCtrl.text.trim().replaceAll(',', ''));
    if (amount == null || amount <= 0) {
      showInkToast(context, '请输入大于 0 的有效金额', isError: true);
      return;
    }

    final selectedCat = widget.controller.findCategory(_categoryId);
    final merchant = _merchantCtrl.text.trim().isEmpty
        ? selectedCat.name
        : _merchantCtrl.text.trim();

    final record = TransactionRecord(
      id: widget.existing?.id ??
          'tx_${DateTime.now().microsecondsSinceEpoch}',
      amount: amount,
      type: _type,
      categoryId: selectedCat.id,
      categoryName: selectedCat.name,
      merchant: merchant,
      paymentMethod: _paymentMethod,
      note: _noteCtrl.text.trim(),
      source: _source,
      rawText: _rawText,
      createdAt: _createdAt,
    );

    await widget.controller.addOrUpdateTransaction(record);
    if (!mounted) return;
    Navigator.of(context).pop(record);
  }

  Future<void> _deleteExisting() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showInkConfirmSheet(
      context: context,
      title: '确认抹去这笔账单？',
      message:
          '「${existing.merchant}」¥${existing.amount.toStringAsFixed(2)} 将从账卷中永久移除。',
      confirmLabel: '确认抹去',
      cancelLabel: '保留',
    );
    if (!confirmed || !mounted) return;
    await widget.controller.deleteTransaction(existing.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final cats = _filteredCategories;
    if (cats.isNotEmpty && !cats.any((c) => c.id == _categoryId)) {
      _categoryId = cats.first.id;
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 460,
            maxHeight: MediaQuery.of(context).size.height * 0.9,
          ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [InkPalette.paperTop, InkPalette.paperMid],
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 3.5,
                decoration: BoxDecoration(
                  color: InkPalette.inkFaint.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 14, 14, 10),
                child: Row(
                  children: [
                    Text(
                      widget.existing == null ? '落墨记一笔' : '修订账目',
                      style: inkSerif(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                      ),
                    ),
                    const Spacer(),
                    if (widget.existing != null)
                      IconButton(
                        tooltip: '删除账单',
                        onPressed: _deleteExisting,
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: InkPalette.cinnabar,
                        ),
                      ),
                    TextButton(
                      onPressed: () {
                        setState(() => _showSmartPaste = !_showSmartPaste);
                      },
                      child: Text(
                        _showSmartPaste ? '收起识文' : '粘贴识文',
                        style: inkSerif(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.cinnabar,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 2, 22, 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_showSmartPaste) _buildSmartPasteDrawer(),
                      if (!_showSmartPaste &&
                          widget.existing != null &&
                          _rawText.trim().isNotEmpty)
                        _buildExistingRawTextAiCard(),
                      _buildTypeSwitch(),
                      const SizedBox(height: 16),
                      _buildAmountStage(),
                      const SizedBox(height: 18),
                      Text(
                        '消费用途',
                        style: inkSerif(
                          fontSize: 12,
                          color: InkPalette.inkMuted,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: cats.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final cat = entry.value;
                          final selected = cat.id == _categoryId;
                          final inkColor = InkPalette.resolveCategoryColor(
                            cat.id,
                            idx,
                            colorHex: cat.colorHex,
                          );
                          return GestureDetector(
                            onTap: () => setState(() {
                              _categoryId = cat.id;
                              _userPickedCategoryManually = true;
                              _learnedCategoryHint = null;
                            }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? InkPalette.inkSlate
                                    : InkPalette.paperCard,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: selected
                                      ? InkPalette.inkSlate
                                      : InkPalette.paperCardBorder,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    InkPalette.categoryIcon(
                                      cat.id,
                                      iconKey: cat.iconKey,
                                    ),
                                    size: 15,
                                    color: selected
                                        ? InkPalette.paperTop
                                        : inkColor,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    cat.name,
                                    style: inkSerif(
                                      fontSize: 12.5,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: selected
                                          ? InkPalette.paperTop
                                          : InkPalette.inkDeep,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),
                      InkFormField(
                        controller: _merchantCtrl,
                        label: '商户 / 事由',
                        hint: '例如：瑞幸咖啡、滴滴出行、京东超市',
                        prefixIcon: Icons.storefront_outlined,
                      ),
                      if (_learnedCategoryHint != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          '已按熟客记忆自动归类为「$_learnedCategoryHint」',
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.inkTeal,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      InkFormField(
                        controller: _noteCtrl,
                        label: '附注（可选）',
                        hint: '记下这笔开销的细节',
                        prefixIcon: Icons.edit_note_rounded,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '支付渠道',
                        style: inkSerif(
                          fontSize: 12,
                          color: InkPalette.inkMuted,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: {
                          ...widget.controller.paymentMethods.map((m) => m.name),
                          _paymentMethod,
                        }.map((method) {
                          final active = method == _paymentMethod;
                          return GestureDetector(
                            onTap: () =>
                                setState(() => _paymentMethod = method),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? InkPalette.inkTeal.withValues(alpha: 0.16)
                                    : InkPalette.paperInput.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: active
                                      ? InkPalette.inkTeal
                                      : Colors.transparent,
                                ),
                              ),
                              child: Text(
                                method,
                                style: inkSerif(
                                  fontSize: 12,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                  color: active
                                      ? InkPalette.inkSlate
                                      : InkPalette.inkMuted,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                      GestureDetector(
                        onTap: _pickDateTime,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF6F1E6),
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: const Color(0xFFD9CFBC)),
                          ),
                          child: Row(
                            children: [
                              Text(
                                '落墨时辰',
                                style: inkSerif(
                                  fontSize: 13,
                                  color: InkPalette.inkMuted,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                DateFormat('yyyy-MM-dd HH:mm')
                                    .format(_createdAt),
                                style: inkSerif(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  tabular: true,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: InkPalette.inkFaint,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      FilledButton(
                        onPressed: _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.cinnabar,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                        child: Text(
                          widget.existing == null ? '落墨入账' : '保存修订',
                          style: inkSerif(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.paperTop,
                            letterSpacing: 2.0,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExistingRawTextAiCard() {
    final canCallAi = widget.controller.aiConfig.hasCredentials;
    final compactRaw = _rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: InkPalette.inkTeal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: InkPalette.inkTeal.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                size: 15,
                color: InkPalette.inkTeal,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '保留有原始识屏/短信摘录',
                  style: inkSerif(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _isParsing ? null : _reparseExistingWithAi,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      canCallAi ? InkPalette.inkSlate : InkPalette.inkMuted,
                  foregroundColor: InkPalette.paperTop,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 30),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: _isParsing
                    ? const InkAiSpinner(size: 12, strokeWidth: 1.8)
                    : const Icon(Icons.auto_awesome_rounded, size: 13),
                label: Text(
                  _isParsing ? 'AI 识别中…' : 'AI 重新识别',
                  style: inkSerif(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.paperTop,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            compactRaw,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: inkSerif(
              fontSize: 11,
              color: InkPalette.inkMuted,
              height: 1.45,
            ),
          ),
          if (_isParsing) ...[
            const SizedBox(height: 8),
            InkAiLoadingBanner(
              title: 'AI 正在深度重识原始账单',
              subtitle: _parseStage?.detail ??
                  '使用 ${widget.controller.aiConfig.model.trim()} 提取商户、来源渠道与分类…',
              compact: true,
              steps: _aiParseSteps,
              activeStepIndex: _parseStage?.stepIndex ?? 1,
              progress: _parseStage?.progress,
              elapsed: _parseElapsed,
              modelTag: widget.controller.aiConfig.model.trim(),
            ),
          ] else if (_parseFeedback != null) ...[
            const SizedBox(height: 6),
            Text(
              _parseFeedback!,
              style: inkSerif(
                fontSize: 11.5,
                color: _parseFeedbackIsError
                    ? InkPalette.cinnabar
                    : InkPalette.inkTeal,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSmartPasteDrawer() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: InkPalette.inkTeal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: InkPalette.inkTeal.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '拾屏识文（离线规则 + 可选 AI）',
            style: inkSerif(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _sampleTexts.entries.map((entry) {
              return GestureDetector(
                onTap: () {
                  _smartTextCtrl.text = entry.value;
                  _runSmartParse();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: InkPalette.paperCard,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: InkPalette.inkRule),
                  ),
                  child: Text(
                    entry.key,
                    style: inkSerif(fontSize: 11.5, color: InkPalette.inkSlate),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: InkPalette.paperCard,
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              controller: _smartTextCtrl,
              maxLines: 3,
              style: inkSerif(fontSize: 13),
              decoration: InputDecoration(
                hintText: '粘贴微信付款页文字、支付宝账单或银行扣款短信…',
                hintStyle: inkSerif(fontSize: 12, color: InkPalette.inkFaint),
                border: InputBorder.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () async {
                    final clip = await Clipboard.getData(Clipboard.kTextPlain);
                    if (clip?.text != null && clip!.text!.trim().isNotEmpty) {
                      _smartTextCtrl.text = clip.text!.trim();
                      await _runSmartParse();
                    }
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    '从剪贴板识别',
                    style: inkSerif(fontSize: 12, color: InkPalette.inkSlate),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.controller.aiConfig.hasCredentials) ...[
                      OutlinedButton.icon(
                        onPressed: _isParsing
                            ? null
                            : () => _runSmartParse(forceAi: true),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: InkPalette.inkSlate,
                          backgroundColor: InkPalette.paperCard,
                          side: const BorderSide(color: Color(0xFFD5CBB8)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        icon: _isParsing && _isParsingWithAi
                            ? const InkAiSpinner(
                                size: 13,
                                strokeWidth: 1.8,
                                color: InkPalette.inkTeal,
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 14),
                        label: Text(
                          'AI 重识',
                          style: inkSerif(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    FilledButton(
                      onPressed: _isParsing ? null : () => _runSmartParse(),
                      style: FilledButton.styleFrom(
                        backgroundColor: InkPalette.inkSlate,
                        foregroundColor: InkPalette.paperTop,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: _isParsing
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkAiSpinner(size: 12, strokeWidth: 1.8),
                                SizedBox(width: 5),
                                Text('解析中…'),
                              ],
                            )
                          : const Text('立即识别'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_isParsing) ...[
            const SizedBox(height: 8),
            InkAiLoadingBanner(
              title: _isParsingWithAi
                  ? 'AI 正在深度识文分析'
                  : '正在解析账单文本',
              subtitle: _isParsingWithAi
                  ? (_parseStage?.detail ??
                      '调用 ${widget.controller.aiConfig.model.trim()} 提取金额、来源与用途…')
                  : '提取金额、商户与支付途径…',
              compact: true,
              steps: _isParsingWithAi ? _aiParseSteps : null,
              activeStepIndex: _isParsingWithAi
                  ? (_parseStage?.stepIndex ?? 1)
                  : null,
              progress: _isParsingWithAi ? _parseStage?.progress : null,
              elapsed: _isParsingWithAi ? _parseElapsed : null,
              modelTag: _isParsingWithAi
                  ? widget.controller.aiConfig.model.trim()
                  : null,
            ),
          ] else if (_parseFeedback != null) ...[
            const SizedBox(height: 6),
            Text(
              _parseFeedback!,
              style: inkSerif(
                fontSize: 11.5,
                color: _parseFeedbackIsError
                    ? InkPalette.cinnabar
                    : InkPalette.inkTeal,
              ),
            ),
          ],
          if (_duplicateWarning != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: InkPalette.cinnabar.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: InkPalette.cinnabar.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                '疑似重复账单（${_duplicateWarning!.reason}）：已于 ${DateFormat('MM-dd HH:mm').format(_duplicateWarning!.existing.createdAt)} 记过「${_duplicateWarning!.existing.merchant}」¥${_duplicateWarning!.existing.amount.toStringAsFixed(2)}，确认不重复再落墨。',
                style: inkSerif(
                  fontSize: 11,
                  color: InkPalette.cinnabar,
                  height: 1.45,
                ),
              ),
            ),
          ],
          if (_multiParsedItems.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: InkPalette.paperCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: InkPalette.paperCardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ..._multiParsedItems.map((entry) {
                    final isExp = entry.parsed.type == TransactionType.expense;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: Checkbox(
                              value: entry.selected,
                              activeColor: InkPalette.inkSlate,
                              onChanged: (v) => setState(
                                () => entry.selected = v == true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.parsed.merchant,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: inkSerif(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '${entry.parsed.suggestedCategoryName} · ${DateFormat('MM-dd HH:mm').format(entry.occurredAt)}${entry.duplicate != null ? " · 疑似重复" : ""}',
                                  style: inkSerif(
                                    fontSize: 10.5,
                                    color: entry.duplicate != null
                                        ? InkPalette.cinnabar
                                        : InkPalette.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${isExp ? "-" : "+"}¥${entry.parsed.amount!.toStringAsFixed(2)}',
                            style: inkSerif(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isExp
                                  ? InkPalette.cinnabar
                                  : InkPalette.inkSage,
                              tabular: true,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _saveMultiParsedBatch,
                    style: FilledButton.styleFrom(
                      backgroundColor: InkPalette.cinnabar,
                      foregroundColor: InkPalette.paperTop,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: Text(
                      '一键批量入账（${_multiParsedItems.where((d) => d.selected).length} 笔）',
                      style: inkSerif(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.paperTop,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTypeSwitch() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: InkPalette.paperInput,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: TransactionType.values.map((t) {
          final active = _type == t;
          return Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _type = t),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  color: active ? InkPalette.inkSlate : Colors.transparent,
                  borderRadius: BorderRadius.circular(18),
                ),
                alignment: Alignment.center,
                child: Text(
                  t.label,
                  style: inkSerif(
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? InkPalette.paperTop : InkPalette.inkMuted,
                    letterSpacing: 2.0,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildAmountStage() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: InkPalette.paperCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: InkPalette.paperCardBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '¥',
            style: inkSerif(
              fontSize: 26,
              fontWeight: FontWeight.w500,
              color: _type == TransactionType.expense
                  ? InkPalette.cinnabar
                  : InkPalette.inkSage,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: inkSerif(
                fontSize: 34,
                fontWeight: FontWeight.w700,
                tabular: true,
              ),
              decoration: InputDecoration(
                hintText: '0.00',
                hintStyle: inkSerif(
                  fontSize: 34,
                  color: InkPalette.inkFaint.withValues(alpha: 0.5),
                ),
                border: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MultiDraftEntry {
  _MultiDraftEntry({
    required this.parsed,
    required this.occurredAt,
    required this.duplicate,
    required this.selected,
  });

  final ParsedPayment parsed;
  final DateTime occurredAt;
  final DuplicateMatch? duplicate;
  bool selected;
}
