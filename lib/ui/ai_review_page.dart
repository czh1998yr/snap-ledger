import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../services/transaction_deduplicator.dart';
import '../state/ledger_controller.dart';
import 'add_edit_sheet.dart';
import 'duplicate_cleanup_page.dart';
import 'ink_theme.dart';
import 'settings_subpages.dart';

/// 独立「AI 账单复核」功能页（水墨宣纸高定版）：
/// - 按月 / 按年 / 自定义区间 / 全部账卷自由切换
/// - 内置本地 420+ 中文词库前置 0ms 校准 + 多笔打包（16 笔/批 × 3 并发）高速 AI 复核
/// - 毫秒级即时停止、单笔差异对比撤销、并集成重复账单扫描一键去重入口
class AiReviewPage extends StatefulWidget {
  const AiReviewPage({
    super.key,
    required this.controller,
    this.initialPeriodMode = AiReviewPeriodMode.month,
    this.initialFilterMode = AiReviewFilterMode.pendingOnly,
  });

  final LedgerController controller;
  final AiReviewPeriodMode initialPeriodMode;
  final AiReviewFilterMode initialFilterMode;

  @override
  State<AiReviewPage> createState() => _AiReviewPageState();
}

enum _ResultViewMode { changedOnly, allResults, candidateList }

class _AiReviewPageState extends State<AiReviewPage> {
  late AiReviewPeriodMode _periodMode;
  late AiReviewFilterMode _filterMode;
  late DateTime _anchorMonth;
  late int _anchorYear;
  late DateTime _customStart;
  late DateTime _customEnd;
  bool _useLocalFastPass = true;

  final Set<String> _deselectedIds = <String>{};

  bool _isRunning = false;
  bool _cancelRequested = false;
  Completer<void>? _cancelCompleter;
  int _completedCount = 0;
  int _totalTargets = 0;
  String _currentMerchant = '';
  String? _stageMessage;
  int _liveUpdated = 0;
  int _liveUnchanged = 0;
  int _liveFailed = 0;
  Duration _elapsed = Duration.zero;
  DateTime? _runStartedAt;
  Timer? _elapsedTimer;

  AiReviewBatchSummary? _lastSummary;
  List<DuplicateGroup> _reviewDetectedDuplicates = const [];
  _ResultViewMode _resultViewMode = _ResultViewMode.candidateList;
  final Set<String> _revertedIds = <String>{};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _periodMode = widget.initialPeriodMode;
    _filterMode = widget.initialFilterMode;
    final selected = widget.controller.selectedMonth;
    _anchorMonth = DateTime(selected.year, selected.month);
    _anchorYear = selected.year;
    final now = DateTime.now();
    _customEnd = DateTime(now.year, now.month, now.day);
    _customStart = _customEnd.subtract(const Duration(days: 29));
  }

  @override
  void dispose() {
    _cancelRequested = true;
    if (_cancelCompleter != null && !_cancelCompleter!.isCompleted) {
      _cancelCompleter!.complete();
    }
    _elapsedTimer?.cancel();
    super.dispose();
  }

  List<TransactionRecord> _candidatesFor(AiReviewFilterMode mode) {
    return widget.controller.aiReviewCandidates(
      periodMode: _periodMode,
      anchorMonth: _anchorMonth,
      anchorYear: _anchorYear,
      customStart: _customStart,
      customEnd: _customEnd,
      filterMode: mode,
    );
  }

  void _resetScopeSelection() {
    _deselectedIds.clear();
    _errorMessage = null;
    if (!_isRunning) {
      _reviewDetectedDuplicates = const [];
      _resultViewMode = _ResultViewMode.candidateList;
    }
  }

  void _shiftMonth(int delta) {
    if (_isRunning) return;
    setState(() {
      _anchorMonth = DateTime(_anchorMonth.year, _anchorMonth.month + delta);
      _anchorYear = _anchorMonth.year;
      _resetScopeSelection();
    });
  }

  void _shiftYear(int delta) {
    if (_isRunning) return;
    setState(() {
      _anchorYear += delta;
      _resetScopeSelection();
    });
  }

  String _periodSummaryLabel() {
    switch (_periodMode) {
      case AiReviewPeriodMode.month:
        return DateFormat('yyyy年M月').format(_anchorMonth);
      case AiReviewPeriodMode.year:
        return '$_anchorYear年';
      case AiReviewPeriodMode.customRange:
        return '${DateFormat('MM/dd').format(_customStart)}~${DateFormat('MM/dd').format(_customEnd)}';
      case AiReviewPeriodMode.all:
        return '全部账卷';
    }
  }

  Future<void> _pickMonthSheet() async {
    if (_isRunning) return;
    final months = widget.controller.availableTransactionMonths;
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        heightFactor: 1.0,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 448,
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          decoration: BoxDecoration(
            color: InkPalette.paperCard,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: InkPalette.paperCardBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: InkPalette.inkFaint.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '选择复核月份',
                style: inkSerif(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '点击即可切换任意历史月份账卷',
                style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: months.length,
                  separatorBuilder: (_, _) =>
                      Container(height: 1, color: InkPalette.inkRuleLight),
                  itemBuilder: (_, idx) {
                    final m = months[idx];
                    final isCurrent = m.year == _anchorMonth.year &&
                        m.month == _anchorMonth.month;
                    final countAll = widget.controller
                        .aiReviewCandidates(
                          periodMode: AiReviewPeriodMode.month,
                          anchorMonth: m,
                          filterMode: AiReviewFilterMode.allInScope,
                        )
                        .length;
                    final countPending = widget.controller
                        .aiReviewCandidates(
                          periodMode: AiReviewPeriodMode.month,
                          anchorMonth: m,
                          filterMode: AiReviewFilterMode.pendingOnly,
                        )
                        .length;
                    return InkWell(
                      onTap: () => Navigator.of(ctx).pop(m),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                DateFormat('yyyy年M月').format(m),
                                style: inkSerif(
                                  fontSize: 14,
                                  fontWeight: isCurrent
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: isCurrent
                                      ? InkPalette.inkTeal
                                      : InkPalette.inkDeep,
                                  tabular: true,
                                ),
                              ),
                            ),
                            Text(
                              '共 $countAll 笔${countPending > 0 ? " · 待理 $countPending" : ""}',
                              style: inkSerif(
                                fontSize: 11.5,
                                color: countPending > 0
                                    ? InkPalette.cinnabar
                                    : InkPalette.inkMuted,
                                tabular: true,
                              ),
                            ),
                            if (isCurrent) ...[
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.check_rounded,
                                size: 17,
                                color: InkPalette.inkTeal,
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _anchorMonth = DateTime(picked.year, picked.month);
        _anchorYear = picked.year;
        _resetScopeSelection();
      });
    }
  }

  Future<void> _pickCustomDate({required bool isStart}) async {
    if (_isRunning) return;
    final initial = isStart ? _customStart : _customEnd;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2018),
      lastDate: DateTime(2035),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _customStart = DateTime(picked.year, picked.month, picked.day);
        if (_customStart.isAfter(_customEnd)) {
          _customEnd = _customStart;
        }
      } else {
        _customEnd = DateTime(picked.year, picked.month, picked.day);
        if (_customEnd.isBefore(_customStart)) {
          _customStart = _customEnd;
        }
      }
      _resetScopeSelection();
    });
  }

  void _applyCustomPreset(int daysBack, {bool ytd = false}) {
    if (_isRunning) return;
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day);
    final start = ytd
        ? DateTime(now.year, 1, 1)
        : end.subtract(Duration(days: daysBack - 1));
    setState(() {
      _customStart = start;
      _customEnd = end;
      _resetScopeSelection();
    });
  }

  Future<void> _openAiConfig() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AiSettingsPage(controller: widget.controller),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openDuplicateCleanup() async {
    if (_isRunning) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DuplicateCleanupPage(
          controller: widget.controller,
          periodMode: _periodMode,
          anchorMonth: _anchorMonth,
          anchorYear: _anchorYear,
          customStart: _customStart,
          customEnd: _customEnd,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openTransactionEditor(TransactionRecord tx) async {
    if (_isRunning) return;
    await showModalBottomSheet<TransactionRecord>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEditTransactionSheet(
        controller: widget.controller,
        existing: tx,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _startReview(List<TransactionRecord> selectedTargets) async {
    if (!widget.controller.aiConfig.hasCredentials) {
      showInkToast(
        context,
        '请先在「AI 识文灵犀」配置 Base URL 与 API Key',
        isError: true,
      );
      return;
    }
    if (selectedTargets.isEmpty) {
      showInkToast(context, '请至少勾选 1 笔账单再开始复核', isError: true);
      return;
    }

    _elapsedTimer?.cancel();
    _runStartedAt = DateTime.now();
    final cancelCtrl = Completer<void>();
    _cancelCompleter = cancelCtrl;

    setState(() {
      _isRunning = true;
      _cancelRequested = false;
      _completedCount = 0;
      _totalTargets = selectedTargets.length;
      _currentMerchant = selectedTargets.first.merchant;
      _stageMessage = null;
      _liveUpdated = 0;
      _liveUnchanged = 0;
      _liveFailed = 0;
      _elapsed = Duration.zero;
      _lastSummary = null;
      _reviewDetectedDuplicates = const [];
      _revertedIds.clear();
      _errorMessage = null;
    });

    _elapsedTimer = Timer.periodic(
      const Duration(milliseconds: 150),
      (_) {
        if (!mounted || !_isRunning || _runStartedAt == null) return;
        setState(() {
          _elapsed = DateTime.now().difference(_runStartedAt!);
        });
      },
    );

    try {
      final scopeAll = _candidatesFor(AiReviewFilterMode.allInScope);
      final summary = await widget.controller.reviewTransactionsWithAi(
        targets: selectedTargets,
        duplicateScanScope: scopeAll,
        shouldCancel: () => _cancelRequested,
        cancelSignal: cancelCtrl.future,
        useLocalFastPass: _useLocalFastPass,
        batchSize: 16,
        concurrency: 3,
        onStageMessage: (msg) {
          if (!mounted) return;
          setState(() => _stageMessage = msg);
        },
        onProgress: (current, total, tx, lastResult) {
          if (!mounted) return;
          setState(() {
            _stageMessage = null;
            _totalTargets = total;
            _currentMerchant = tx.merchant;
            if (lastResult != null) {
              _completedCount = current;
              if (lastResult.failed) {
                _liveFailed++;
              } else if (lastResult.changed) {
                _liveUpdated++;
              } else {
                _liveUnchanged++;
              }
            }
          });
        },
      );
      _elapsedTimer?.cancel();
      if (!mounted) return;
      final detectedDups = List<DuplicateGroup>.from(summary.detectedDuplicates);
      setState(() {
        _isRunning = false;
        _cancelRequested = false;
        _cancelCompleter = null;
        _stageMessage = null;
        _lastSummary = summary;
        _reviewDetectedDuplicates = detectedDups;
        _resultViewMode = summary.updated > 0
            ? _ResultViewMode.changedOnly
            : _ResultViewMode.allResults;
      });
      final dupExtra = detectedDups.fold<int>(
        0,
        (sum, g) => sum + g.duplicates.length,
      );
      final msg = summary.cancelled
          ? '已即时停止：处理 ${summary.processed} 笔，已优化 ${summary.updated} 笔'
          : dupExtra > 0
              ? '复核完成：优化 ${summary.updated} 笔，另识别到 $dupExtra 笔高概率重复请确认'
              : summary.updated > 0
                  ? '复核完成：已优化 ${summary.updated} 笔账单'
                  : '复核完成：${summary.processed} 笔账单分类均已准确';
      showInkToast(context, msg);
      if (!summary.cancelled && detectedDups.isNotEmpty) {
        await _showReviewDuplicatesConfirmSheet(detectedDups);
      }
    } catch (e) {
      _elapsedTimer?.cancel();
      if (!mounted) return;
      setState(() {
        _isRunning = false;
        _cancelRequested = false;
        _cancelCompleter = null;
        _errorMessage = '批量复核失败：$e';
      });
      showInkToast(context, '批量复核失败：$e', isError: true);
    }
  }

  void _requestCancel() {
    if (!_isRunning || _cancelRequested) return;
    setState(() => _cancelRequested = true);
    if (_cancelCompleter != null && !_cancelCompleter!.isCompleted) {
      _cancelCompleter!.complete();
    }
  }

  Future<void> _revertSingleResult(AiReviewItemResult item) async {
    await widget.controller.revertReviewedTransaction(item.before);
    if (!mounted) return;
    setState(() => _revertedIds.add(item.before.id));
    showInkToast(context, '已恢复「${item.before.merchant}」至复核前状态');
  }

  String _sourceLabel(TransactionSource source) {
    switch (source) {
      case TransactionSource.csvImport:
        return '账单导入';
      case TransactionSource.screenshot:
        return '截屏记账';
      case TransactionSource.notification:
        return '通知/短信';
      case TransactionSource.applePay:
        return 'Apple Pay';
      case TransactionSource.manual:
        return '手动记账';
    }
  }

  String _formatTimeGap(Duration gap) {
    if (gap.inSeconds < 60) return '相差 ${gap.inSeconds} 秒';
    if (gap.inMinutes < 60) return '相差 ${gap.inMinutes} 分钟';
    final hours = gap.inHours;
    final mins = gap.inMinutes % 60;
    return mins == 0 ? '相差 $hours 小时' : '相差 $hours 小时 $mins 分';
  }

  /// AI 复核识别出高概率重复账单后，弹出水墨宣纸交互确认弹层，由用户逐组勾选确认是否去重。
  Future<void> _showReviewDuplicatesConfirmSheet(
    List<DuplicateGroup> initialGroups,
  ) async {
    if (!mounted || initialGroups.isEmpty) return;
    final existingIds = widget.controller.allTransactions.map((e) => e.id).toSet();
    final activeGroups = initialGroups.where((g) {
      if (!existingIds.contains(g.keeper.id)) return false;
      return g.duplicates.any((d) => existingIds.contains(d.id));
    }).toList();
    if (activeGroups.isEmpty) return;

    final selectedGroupIds = activeGroups
        .where((g) => g.highConfidence)
        .map((g) => g.id)
        .toSet();
    var merging = false;

    final mergedIds = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final selectedGroups = activeGroups
              .where((g) => selectedGroupIds.contains(g.id))
              .toList();
          final selectedRemoveCount = selectedGroups.fold<int>(
            0,
            (sum, g) => sum + g.duplicates.length,
          );
          final allChecked = selectedGroupIds.length == activeGroups.length;
          final maxH = MediaQuery.of(ctx).size.height * 0.78;
          final bottomInset = MediaQuery.of(ctx).padding.bottom;

          return Container(
            constraints: BoxConstraints(maxHeight: maxH),
            decoration: const BoxDecoration(
              color: InkPalette.paperCard,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(
                top: BorderSide(color: InkPalette.paperCardBorder),
                left: BorderSide(color: InkPalette.paperCardBorder),
                right: BorderSide(color: InkPalette.paperCardBorder),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 顶部拖拽条 + 标题栏
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: InkPalette.inkFaint.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const InkIconBadge(
                            icon: Icons.filter_none_rounded,
                            color: InkPalette.cinnabar,
                            size: 32,
                            iconSize: 16,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '发现 ${activeGroups.length} 组高概率重复账单',
                                  style: inkSerif(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: InkPalette.inkSlate,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '请核对并确认是否去重；将保留最完整主项并补齐单号与银行卡',
                                  style: inkSerif(
                                    fontSize: 11,
                                    color: InkPalette.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: merging
                                ? null
                                : () {
                                    setSheetState(() {
                                      if (allChecked) {
                                        selectedGroupIds.clear();
                                      } else {
                                        selectedGroupIds.addAll(
                                          activeGroups.map((e) => e.id),
                                        );
                                      }
                                    });
                                  },
                            style: TextButton.styleFrom(
                              foregroundColor: InkPalette.inkTeal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              allChecked ? '全不选' : '全选',
                              style: inkSerif(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: InkPalette.inkTeal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(height: 1, color: InkPalette.inkRuleLight),
                // 分组明细列表
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    itemCount: activeGroups.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) {
                      final g = activeGroups[idx];
                      final checked = selectedGroupIds.contains(g.id);
                      final k = g.keeper;
                      final sign = k.type == TransactionType.income ? '+' : '-';

                      return GestureDetector(
                        onTap: merging
                            ? null
                            : () {
                                setSheetState(() {
                                  if (checked) {
                                    selectedGroupIds.remove(g.id);
                                  } else {
                                    selectedGroupIds.add(g.id);
                                  }
                                });
                              },
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                          decoration: BoxDecoration(
                            color: checked
                                ? InkPalette.paperTop
                                : const Color(0xFFF6F1E6),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: checked
                                  ? InkPalette.cinnabar.withValues(alpha: 0.45)
                                  : InkPalette.inkRuleLight,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    width: 19,
                                    height: 19,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: checked
                                          ? InkPalette.cinnabar
                                          : Colors.transparent,
                                      border: Border.all(
                                        color: checked
                                            ? InkPalette.cinnabar
                                            : InkPalette.inkFaint,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: checked
                                        ? const Icon(
                                            Icons.check_rounded,
                                            size: 13,
                                            color: InkPalette.paperTop,
                                          )
                                        : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (g.highConfidence
                                              ? InkPalette.cinnabar
                                              : InkPalette.ochre)
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      g.highConfidence ? '高置信重复' : '高概率疑似',
                                      style: inkSerif(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: g.highConfidence
                                            ? InkPalette.cinnabar
                                            : InkPalette.ochre,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      g.reason,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: inkSerif(
                                        fontSize: 11,
                                        color: InkPalette.inkMuted,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '$sign¥${k.amount.toStringAsFixed(2)}',
                                    style: inkSerif(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: k.type == TransactionType.income
                                          ? InkPalette.inkSage
                                          : InkPalette.inkDeep,
                                      tabular: true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // 主保留项
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: InkPalette.inkTeal
                                      .withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: InkPalette.inkTeal,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        '保留',
                                        style: inkSerif(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: InkPalette.paperTop,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            g.mergedKeeper.merchant,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: inkSerif(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: InkPalette.inkDeep,
                                            ),
                                          ),
                                          Text(
                                            '${DateFormat('MM-dd HH:mm').format(k.createdAt)} · ${g.mergedKeeper.categoryName} · ${g.mergedKeeper.paymentMethod} · ${_sourceLabel(k.source)}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: inkSerif(
                                              fontSize: 10,
                                              color: InkPalette.inkMuted,
                                              tabular: true,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // 待移除副本
                              ...g.duplicates.map((dup) {
                                final gap = dup.createdAt
                                    .difference(k.createdAt)
                                    .abs();
                                return Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: InkPalette.cinnabar
                                          .withValues(alpha: 0.06),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: InkPalette.cinnabar
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            '移除',
                                            style: inkSerif(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: InkPalette.cinnabar,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                dup.merchant,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: inkSerif(
                                                  fontSize: 12,
                                                  color: InkPalette.inkMuted,
                                                ).copyWith(
                                                  decoration: TextDecoration
                                                      .lineThrough,
                                                ),
                                              ),
                                              Text(
                                                '${DateFormat('MM-dd HH:mm').format(dup.createdAt)} · ${_formatTimeGap(gap)} · ${dup.paymentMethod} · ${_sourceLabel(dup.source)}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: inkSerif(
                                                  fontSize: 10,
                                                  color: InkPalette.inkFaint,
                                                  tabular: true,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Container(height: 1, color: InkPalette.inkRuleLight),
                // 底部操作按钮行
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    bottomInset > 0 ? bottomInset + 8 : 16,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: merging
                              ? null
                              : () => Navigator.of(ctx).pop(null),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: InkPalette.inkSlate,
                            side: const BorderSide(
                              color: InkPalette.paperCardBorder,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                          ),
                          child: Text(
                            '暂不去重',
                            style: inkSerif(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          onPressed: (merging || selectedRemoveCount == 0)
                              ? null
                              : () async {
                                  setSheetState(() => merging = true);
                                  try {
                                    await widget.controller
                                        .mergeDuplicateGroups(selectedGroups);
                                    if (!ctx.mounted) return;
                                    Navigator.of(ctx).pop(
                                      selectedGroups.map((e) => e.id).toSet(),
                                    );
                                  } catch (_) {
                                    if (!ctx.mounted) return;
                                    setSheetState(() => merging = false);
                                  }
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: InkPalette.cinnabar,
                            foregroundColor: InkPalette.paperTop,
                            disabledBackgroundColor:
                                InkPalette.inkFaint.withValues(alpha: 0.35),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                          ),
                          icon: merging
                              ? const InkAiSpinner(size: 14, strokeWidth: 2)
                              : const Icon(
                                  Icons.cleaning_services_rounded,
                                  size: 16,
                                ),
                          label: Text(
                            merging
                                ? '正在去重…'
                                : '确认去重（$selectedRemoveCount 笔）',
                            style: inkSerif(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.paperTop,
                              tabular: true,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (!mounted || mergedIds == null || mergedIds.isEmpty) return;
    final removedCount = activeGroups
        .where((g) => mergedIds.contains(g.id))
        .fold<int>(0, (sum, g) => sum + g.duplicates.length);
    setState(() {
      _reviewDetectedDuplicates = _reviewDetectedDuplicates
          .where((g) => !mergedIds.contains(g.id))
          .toList();
    });
    showInkToast(
      context,
      '已合并 ${mergedIds.length} 组，清理 $removedCount 笔重复账单',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFDED8CA),
      body: InkPaperViewport(
        child: SafeArea(
          bottom: false,
          child: AnimatedBuilder(
            animation: widget.controller,
            builder: (context, _) {
              final ai = widget.controller.aiConfig;
              final pendingCount =
                  _candidatesFor(AiReviewFilterMode.pendingOnly).length;
              final rawTextCount =
                  _candidatesFor(AiReviewFilterMode.withRawText).length;
              final allCount =
                  _candidatesFor(AiReviewFilterMode.allInScope).length;
              final candidates = _candidatesFor(_filterMode);
              final selectedTargets = candidates
                  .where((tx) => !_deselectedIds.contains(tx.id))
                  .toList();
              final allSelected = candidates.isNotEmpty &&
                  selectedTargets.length == candidates.length;

              final dupGroups = widget.controller.findDuplicateGroups(
                periodMode: _periodMode,
                anchorMonth: _anchorMonth,
                anchorYear: _anchorYear,
                customStart: _customStart,
                customEnd: _customEnd,
              );
              final dupExtraCount = dupGroups.fold<int>(
                0,
                (sum, g) => sum + g.duplicates.length,
              );

              final summary = _lastSummary;
              final showingResults = summary != null &&
                  !_isRunning &&
                  _resultViewMode != _ResultViewMode.candidateList;
              final displayedResults = summary == null
                  ? const <AiReviewItemResult>[]
                  : (_resultViewMode == _ResultViewMode.changedOnly
                      ? summary.results.where((r) => r.changed).toList()
                      : summary.results);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(ai),
                  Container(height: 1, color: InkPalette.inkRuleLight),
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                          sliver: SliverList.list(
                            children: [
                              if (!ai.hasCredentials) ...[
                                _buildUnconfiguredBanner(),
                                const SizedBox(height: 12),
                              ],
                              if (dupExtraCount > 0 && !_isRunning) ...[
                                _buildDuplicateAlertStrip(
                                  groupCount: dupGroups.length,
                                  dupCount: dupExtraCount,
                                ),
                                const SizedBox(height: 12),
                              ],
                              _buildScopeControlCard(
                                pendingCount: pendingCount,
                                rawTextCount: rawTextCount,
                                allCount: allCount,
                                matchedCount: candidates.length,
                                selectedCount: selectedTargets.length,
                                allSelected: allSelected,
                                candidates: candidates,
                              ),
                              if (_isRunning) ...[
                                const SizedBox(height: 12),
                                _buildRunningProgressCard(ai),
                              ],
                              if (_errorMessage != null) ...[
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.all(13),
                                  decoration: BoxDecoration(
                                    color: InkPalette.cinnabar
                                        .withValues(alpha: 0.09),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    _errorMessage!,
                                    style: inkSerif(
                                      fontSize: 12,
                                      color: InkPalette.cinnabar,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ],
                              if (summary != null && !_isRunning) ...[
                                const SizedBox(height: 12),
                                _buildCompletedSummaryCard(summary),
                              ],
                            ],
                          ),
                        ),
                        if (showingResults)
                          displayedResults.isEmpty
                              ? SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  sliver: SliverToBoxAdapter(
                                    child: _buildEmptyCard(
                                      title: '本轮复核无字段变更',
                                      subtitle:
                                          '范围内账单的商户、渠道与消费用途已与 AI 判断一致，可切换「全部结果」或「返回待选列表」。',
                                    ),
                                  ),
                                )
                              : SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    0,
                                    18,
                                    24,
                                  ),
                                  sliver: SliverList.builder(
                                    itemCount: displayedResults.length,
                                    itemBuilder: (_, idx) =>
                                        _buildResultDiffRow(
                                      displayedResults[idx],
                                      isFirst: idx == 0,
                                      isLast:
                                          idx == displayedResults.length - 1,
                                    ),
                                  ),
                                )
                        else if (candidates.isEmpty)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            sliver: SliverToBoxAdapter(
                              child: _buildEmptyCard(
                                title: _filterMode ==
                                        AiReviewFilterMode.pendingOnly
                                    ? '${_periodSummaryLabel()}暂无待整理账单'
                                    : '${_periodSummaryLabel()}暂无匹配账单',
                                subtitle: _filterMode ==
                                        AiReviewFilterMode.pendingOnly
                                    ? '当前范围内的账单已全部清晰归类；可切换「全部」或选择其他月份与年份。'
                                    : '可尝试切换其他月份、年份，或选择「全部」查看整本账卷。',
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                            sliver: SliverList.builder(
                              itemCount: candidates.length,
                              itemBuilder: (_, idx) => _buildUnifiedBillRow(
                                candidates[idx],
                                isFirst: idx == 0,
                                isLast: idx == candidates.length - 1,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  _buildBottomActionBar(
                    aiReady: ai.hasCredentials,
                    selectedTargets: selectedTargets,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AiParserConfig ai) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 10),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () {
              if (_isRunning) {
                _requestCancel();
                return;
              }
              Navigator.of(context).pop();
            },
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 18,
              color: InkPalette.inkDeep,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI 账单复核',
                  style: inkSerif(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                Text(
                  ai.model.trim().isEmpty
                      ? '按月 · 按年 · 自定义区间高速批量复核'
                      : '并发批量引擎 · ${ai.model.trim()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(fontSize: 11, color: InkPalette.inkMuted),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: _isRunning ? null : _openAiConfig,
            style: TextButton.styleFrom(
              foregroundColor: InkPalette.inkSlate,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 32),
            ),
            icon: Icon(
              ai.hasCredentials
                  ? Icons.tune_rounded
                  : Icons.warning_amber_rounded,
              size: 15,
              color: ai.hasCredentials
                  ? InkPalette.inkTeal
                  : InkPalette.cinnabar,
            ),
            label: Text(
              ai.hasCredentials ? '模型' : '去配置',
              style: inkSerif(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ai.hasCredentials
                    ? InkPalette.inkSlate
                    : InkPalette.cinnabar,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDuplicateAlertStrip({
    required int groupCount,
    required int dupCount,
  }) {
    return GestureDetector(
      onTap: _openDuplicateCleanup,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: InkPalette.cinnabar.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: InkPalette.cinnabar.withValues(alpha: 0.24),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.filter_none_rounded,
              size: 16,
              color: InkPalette.cinnabar,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                '检测到 $groupCount 组共 $dupCount 笔重复账单，建议先合并去重',
                style: inkSerif(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: InkPalette.inkDeep,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: InkPalette.cinnabar,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '去重',
                style: inkSerif(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.paperTop,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnconfiguredBanner() {
    return InkPaperSheet(
      radius: 18,
      padding: const EdgeInsets.all(15),
      child: Row(
        children: [
          const InkIconBadge(
            icon: Icons.auto_awesome_outlined,
            color: InkPalette.cinnabar,
            size: 36,
            iconSize: 18,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '尚未配置 AI 模型接口',
                  style: inkSerif(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '前往「AI 识文灵犀」填写 Base URL 与 API Key 即可高速批量复核。',
                  style: inkSerif(
                    fontSize: 11,
                    color: InkPalette.inkMuted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _openAiConfig,
            style: FilledButton.styleFrom(
              backgroundColor: InkPalette.inkSlate,
              foregroundColor: InkPalette.paperTop,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: Text(
              '去配置',
              style: inkSerif(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: InkPalette.paperTop,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScopeControlCard({
    required int pendingCount,
    required int rawTextCount,
    required int allCount,
    required int matchedCount,
    required int selectedCount,
    required bool allSelected,
    required List<TransactionRecord> candidates,
  }) {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. 4 档时间维度切换
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: const Color(0xFFF3EDE0),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(
              children: AiReviewPeriodMode.values.map((mode) {
                final active = _periodMode == mode;
                return Expanded(
                  child: GestureDetector(
                    onTap: _isRunning
                        ? null
                        : () {
                            if (_periodMode == mode) return;
                            setState(() {
                              _periodMode = mode;
                              _resetScopeSelection();
                            });
                          },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 6.5),
                      decoration: BoxDecoration(
                        color:
                            active ? InkPalette.inkSlate : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        mode.label,
                        style: inkSerif(
                          fontSize: 12,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                          color: active
                              ? InkPalette.paperTop
                              : InkPalette.inkMuted,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 11),

          // 2. 具体周期选择条
          _buildPeriodNavigator(),
          const SizedBox(height: 12),

          // 3. 单行三列均衡筛选栏（彻底消除折行孤儿按钮）
          Row(
            children: [
              _buildFilterSegment(
                mode: AiReviewFilterMode.pendingOnly,
                label: '待整理',
                count: pendingCount,
              ),
              const SizedBox(width: 7),
              _buildFilterSegment(
                mode: AiReviewFilterMode.withRawText,
                label: '含原文',
                count: rawTextCount,
              ),
              const SizedBox(width: 7),
              _buildFilterSegment(
                mode: AiReviewFilterMode.allInScope,
                label: '全部',
                count: allCount,
              ),
            ],
          ),
          const SizedBox(height: 11),
          Container(height: 1, color: InkPalette.inkRuleLight),
          const SizedBox(height: 9),

          // 4. 极速模式开关 + 统计与全选
          Row(
            children: [
              GestureDetector(
                onTap: _isRunning
                    ? null
                    : () => setState(
                          () => _useLocalFastPass = !_useLocalFastPass,
                        ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _useLocalFastPass
                          ? Icons.bolt_rounded
                          : Icons.bolt_outlined,
                      size: 14,
                      color: _useLocalFastPass
                          ? InkPalette.inkTeal
                          : InkPalette.inkFaint,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _useLocalFastPass ? '词库极速预校 开' : '词库预校 关',
                      style: inkSerif(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _useLocalFastPass
                            ? InkPalette.inkTeal
                            : InkPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                '已选 $selectedCount / $matchedCount',
                style: inkSerif(
                  fontSize: 11,
                  color: InkPalette.inkMuted,
                  tabular: true,
                ),
              ),
              if (candidates.isNotEmpty) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: _isRunning
                      ? null
                      : () {
                          setState(() {
                            if (allSelected) {
                              _deselectedIds.addAll(
                                candidates.map((e) => e.id),
                              );
                            } else {
                              _deselectedIds.clear();
                            }
                          });
                        },
                  child: Text(
                    allSelected ? '全不选' : '全选',
                    style: inkSerif(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkSlate,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilterSegment({
    required AiReviewFilterMode mode,
    required String label,
    required int count,
  }) {
    final active = _filterMode == mode;
    return Expanded(
      child: GestureDetector(
        onTap: _isRunning
            ? null
            : () {
                if (_filterMode == mode) return;
                setState(() {
                  _filterMode = mode;
                  _resetScopeSelection();
                });
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
          decoration: BoxDecoration(
            color: active
                ? InkPalette.inkTeal.withValues(alpha: 0.13)
                : const Color(0xFFF7F2E8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? InkPalette.inkTeal : const Color(0xFFE3DAC8),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            '$label $count',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: inkSerif(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? InkPalette.inkSlate : InkPalette.inkMuted,
              tabular: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPeriodNavigator() {
    switch (_periodMode) {
      case AiReviewPeriodMode.month:
        final now = DateTime.now();
        final isThisMonth =
            _anchorMonth.year == now.year && _anchorMonth.month == now.month;
        return Row(
          children: [
            _buildArrowPill(
              icon: Icons.chevron_left_rounded,
              tooltip: '上个月',
              onTap: () => _shiftMonth(-1),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                onTap: _pickMonthSheet,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F2E8),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE3DAC8)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        DateFormat('yyyy年M月').format(_anchorMonth),
                        style: inkSerif(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.inkSlate,
                          tabular: true,
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: InkPalette.inkMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildArrowPill(
              icon: Icons.chevron_right_rounded,
              tooltip: '下个月',
              onTap: () => _shiftMonth(1),
            ),
            if (!isThisMonth) ...[
              const SizedBox(width: 7),
              GestureDetector(
                onTap: _isRunning
                    ? null
                    : () => setState(() {
                          _anchorMonth = DateTime(now.year, now.month);
                          _anchorYear = now.year;
                          _resetScopeSelection();
                        }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 7.5,
                  ),
                  decoration: BoxDecoration(
                    color: InkPalette.inkTeal.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '本月',
                    style: inkSerif(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkTeal,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );

      case AiReviewPeriodMode.year:
        final years = widget.controller.availableTransactionYears;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _buildArrowPill(
                  icon: Icons.chevron_left_rounded,
                  tooltip: '上一年',
                  onTap: () => _shiftYear(-1),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F2E8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE3DAC8)),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$_anchorYear年 全年账卷',
                      style: inkSerif(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkSlate,
                        tabular: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildArrowPill(
                  icon: Icons.chevron_right_rounded,
                  tooltip: '下一年',
                  onTap: () => _shiftYear(1),
                ),
              ],
            ),
            if (years.length > 1) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: years.map((y) {
                  final active = y == _anchorYear;
                  return GestureDetector(
                    onTap: _isRunning
                        ? null
                        : () => setState(() {
                              _anchorYear = y;
                              _resetScopeSelection();
                            }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? InkPalette.inkTeal.withValues(alpha: 0.14)
                            : const Color(0xFFF7F2E8),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: active
                              ? InkPalette.inkTeal
                              : const Color(0xFFE3DAC8),
                        ),
                      ),
                      child: Text(
                        '$y年',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                          color: InkPalette.inkSlate,
                          tabular: true,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ],
        );

      case AiReviewPeriodMode.customRange:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _buildDateBox(
                    label: '起始',
                    date: _customStart,
                    onTap: () => _pickCustomDate(isStart: true),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '至',
                    style: inkSerif(fontSize: 12, color: InkPalette.inkMuted),
                  ),
                ),
                Expanded(
                  child: _buildDateBox(
                    label: '截止',
                    date: _customEnd,
                    onTap: () => _pickCustomDate(isStart: false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _buildQuickPresetChip('近7天', () => _applyCustomPreset(7)),
                const SizedBox(width: 6),
                _buildQuickPresetChip('近30天', () => _applyCustomPreset(30)),
                const SizedBox(width: 6),
                _buildQuickPresetChip('近90天', () => _applyCustomPreset(90)),
                const SizedBox(width: 6),
                _buildQuickPresetChip(
                  '今年',
                  () => _applyCustomPreset(0, ytd: true),
                ),
              ],
            ),
          ],
        );

      case AiReviewPeriodMode.all:
        final total = widget.controller.allTransactions.length;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF7F2E8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE3DAC8)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.all_inclusive_rounded,
                size: 15,
                color: InkPalette.inkTeal,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '覆盖整本账卷（共 $total 笔 · 自动并发批处理）',
                  style: inkSerif(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: InkPalette.inkSlate,
                    tabular: true,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildArrowPill({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: _isRunning ? null : onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xFFF7F2E8),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: const Color(0xFFE3DAC8)),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 18, color: InkPalette.inkSlate),
        ),
      ),
    );
  }

  Widget _buildDateBox({
    required String label,
    required DateTime date,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isRunning ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F2E8),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE3DAC8)),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: inkSerif(fontSize: 10.5, color: InkPalette.inkMuted),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                DateFormat('yyyy-MM-dd').format(date),
                textAlign: TextAlign.right,
                style: inkSerif(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.inkSlate,
                  tabular: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickPresetChip(String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: _isRunning ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF7F2E8),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE3DAC8)),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: inkSerif(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: InkPalette.inkSlate,
            ),
          ),
        ),
      ),
    );
  }

  /// 扁平精致单层水墨进度卡（告别双层套框与文字折行）。
  Widget _buildRunningProgressCard(AiParserConfig ai) {
    final ratio =
        _totalTargets > 0 ? (_completedCount / _totalTargets).clamp(0.04, 1.0) : 0.04;
    final secLabel = '${(_elapsed.inMilliseconds / 1000.0).toStringAsFixed(1)}s';

    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const InkAiSpinner(
                size: 15,
                strokeWidth: 2,
                color: InkPalette.inkTeal,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _cancelRequested
                      ? '正在停止复核…'
                      : '高速批量复核中 · $_completedCount / $_totalTargets',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                    tabular: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                secLabel,
                style: inkSerif(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.inkTeal,
                  tabular: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _stageMessage ??
                '正在处理「$_currentMerchant」· 每批 16 笔并发校准（${ai.model.trim()}）',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 4,
              color: InkPalette.inkTeal,
              backgroundColor: const Color(0xFFEAE2D3),
            ),
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: InkPalette.inkRuleLight),
          const SizedBox(height: 9),
          _buildInlineMetricsRow(
            updated: _liveUpdated,
            unchanged: _liveUnchanged,
            failed: _liveFailed,
          ),
        ],
      ),
    );
  }

  Widget _buildCompletedSummaryCard(AiReviewBatchSummary summary) {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkIconBadge(
                icon: summary.cancelled
                    ? Icons.pause_circle_outline_rounded
                    : Icons.verified_rounded,
                color: summary.cancelled
                    ? InkPalette.ochre
                    : InkPalette.inkTeal,
                size: 32,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.cancelled ? '已提前停止复核' : '本轮 AI 复核已完成',
                      style: inkSerif(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkSlate,
                      ),
                    ),
                    Text(
                      '处理 ${summary.processed} / ${summary.totalSelected} 笔 · 已自动落盘同步',
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: InkPalette.inkRuleLight),
          const SizedBox(height: 10),
          _buildInlineMetricsRow(
            updated: summary.updated,
            unchanged: summary.unchanged,
            failed: summary.failed,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _buildResultTabSegment(
                '已优化 ${summary.updated}',
                _ResultViewMode.changedOnly,
              ),
              const SizedBox(width: 6),
              _buildResultTabSegment(
                '全部结果 ${summary.processed}',
                _ResultViewMode.allResults,
              ),
              const SizedBox(width: 6),
              _buildResultTabSegment(
                '待选列表',
                _ResultViewMode.candidateList,
              ),
            ],
          ),
          if (_reviewDetectedDuplicates.isNotEmpty) ...[
            const SizedBox(height: 11),
            GestureDetector(
              onTap: () =>
                  _showReviewDuplicatesConfirmSheet(_reviewDetectedDuplicates),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: InkPalette.cinnabar.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: InkPalette.cinnabar.withValues(alpha: 0.28),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.filter_none_rounded,
                      size: 15,
                      color: InkPalette.cinnabar,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'AI 复核识别到 ${_reviewDetectedDuplicates.length} 组高概率重复（${_reviewDetectedDuplicates.fold<int>(0, (s, g) => s + g.duplicates.length)} 笔）',
                        style: inkSerif(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.cinnabar,
                          tabular: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: InkPalette.cinnabar,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '核对去重',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.paperTop,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInlineMetricsRow({
    required int updated,
    required int unchanged,
    required int failed,
  }) {
    Widget cell(String label, int val, Color color) {
      return Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: inkSerif(fontSize: 11, color: InkPalette.inkMuted),
            ),
            const SizedBox(width: 5),
            Text(
              '$val',
              style: inkSerif(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: color,
                tabular: true,
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        cell('已优化', updated, InkPalette.inkTeal),
        Container(width: 1, height: 14, color: InkPalette.inkRuleLight),
        cell('无需改', unchanged, InkPalette.inkSage),
        Container(width: 1, height: 14, color: InkPalette.inkRuleLight),
        cell('失败', failed, InkPalette.cinnabar),
      ],
    );
  }

  Widget _buildResultTabSegment(String label, _ResultViewMode mode) {
    final active = _resultViewMode == mode;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _resultViewMode = mode),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 4),
          decoration: BoxDecoration(
            color: active ? InkPalette.inkSlate : const Color(0xFFF7F2E8),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: active ? InkPalette.inkSlate : const Color(0xFFE3DAC8),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: inkSerif(
              fontSize: 11,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? InkPalette.paperTop : InkPalette.inkSlate,
              tabular: true,
            ),
          ),
        ),
      ),
    );
  }

  /// 连续宣纸长卷样式的复核差异行（支持虚拟化大列表且视觉如一整张水墨笺纸）。
  Widget _buildResultDiffRow(
    AiReviewItemResult item, {
    required bool isFirst,
    required bool isLast,
  }) {
    final before = item.before;
    final after = item.after;
    final reverted = _revertedIds.contains(before.id);
    final isExpense = before.type == TransactionType.expense;

    final diffs = <String>[];
    if (after != null) {
      if (before.categoryId != after.categoryId) {
        diffs.add('用途：${before.categoryName} → ${after.categoryName}');
      }
      if (before.merchant != after.merchant) {
        diffs.add('商户：${before.merchant} → ${after.merchant}');
      }
      if (before.paymentMethod != after.paymentMethod) {
        diffs.add('渠道：${before.paymentMethod} → ${after.paymentMethod}');
      }
      if (before.note != after.note && after.note.trim().isNotEmpty) {
        diffs.add('附注：${after.note}');
      }
    }

    return Container(
      decoration: _contiguousSheetDecoration(isFirst: isFirst, isLast: isLast),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        after != null && !reverted
                            ? after.merchant
                            : before.merchant,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: inkSerif(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.inkDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${isExpense ? "-" : "+"}¥${before.amount.toStringAsFixed(2)}',
                      style: inkSerif(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: isExpense
                            ? InkPalette.cinnabar
                            : InkPalette.inkSage,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${DateFormat('MM-dd HH:mm').format(before.createdAt)} · ${item.diagnostic.isNotEmpty ? item.diagnostic : "${(item.elapsed.inMilliseconds / 1000.0).toStringAsFixed(1)}s"}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: inkSerif(
                          fontSize: 10.5,
                          color: InkPalette.inkFaint,
                          tabular: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (item.failed)
                      Text(
                        '未返回结果',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.cinnabar,
                        ),
                      )
                    else if (!item.changed)
                      Text(
                        '保持原样',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.inkSage,
                        ),
                      )
                    else if (reverted)
                      Text(
                        '已撤销恢复',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.inkMuted,
                        ),
                      )
                    else
                      GestureDetector(
                        onTap: () => _revertSingleResult(item),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF6F1E6),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: const Color(0xFFD9CFBC)),
                          ),
                          child: Text(
                            '撤销此项',
                            style: inkSerif(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (diffs.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: diffs.map((line) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: reverted
                              ? const Color(0xFFF3EDE0)
                              : InkPalette.inkTeal.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          line,
                          style: inkSerif(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: reverted
                                ? InkPalette.inkMuted
                                : InkPalette.inkSlate,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          if (!isLast)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Divider(height: 1, color: InkPalette.inkRuleLight),
            ),
        ],
      ),
    );
  }

  /// 连续宣纸长卷样式的候选账单行（圆形水墨勾选 + 极简排版，无多余噪音标签）。
  Widget _buildUnifiedBillRow(
    TransactionRecord tx, {
    required bool isFirst,
    required bool isLast,
  }) {
    final checked = !_deselectedIds.contains(tx.id);
    final cat = widget.controller.findCategory(tx.categoryId);
    final catColor = InkPalette.resolveCategoryColor(
      cat.id,
      cat.sortOrder,
      colorHex: cat.colorHex,
    );
    final isExpense = tx.type == TransactionType.expense;

    return GestureDetector(
      onTap: _isRunning
          ? null
          : () {
              setState(() {
                if (checked) {
                  _deselectedIds.add(tx.id);
                } else {
                  _deselectedIds.remove(tx.id);
                }
              });
            },
      child: Container(
        decoration: _contiguousSheetDecoration(
          isFirst: isFirst,
          isLast: isLast,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: checked ? InkPalette.inkSlate : Colors.transparent,
                      border: Border.all(
                        color: checked
                            ? InkPalette.inkSlate
                            : InkPalette.inkFaint.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: checked
                        ? const Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: InkPalette.paperTop,
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  InkIconBadge(
                    icon: InkPalette.categoryIcon(cat.id, iconKey: cat.iconKey),
                    color: catColor,
                    size: 34,
                    iconSize: 17,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tx.merchant,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: inkSerif(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: InkPalette.inkDeep,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${isExpense ? "-" : "+"}¥${tx.amount.toStringAsFixed(2)}',
                              style: inkSerif(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: isExpense
                                    ? InkPalette.cinnabar
                                    : InkPalette.inkSage,
                                tabular: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2.5),
                        Text(
                          '${DateFormat('MM-dd HH:mm').format(tx.createdAt)} · ${cat.name} · ${tx.paymentMethod}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: inkSerif(
                            fontSize: 11,
                            color: InkPalette.inkMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '查看或手动编辑',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed:
                        _isRunning ? null : () => _openTransactionEditor(tx),
                    icon: const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: InkPalette.inkFaint,
                    ),
                  ),
                ],
              ),
            ),
            if (!isLast)
              const Padding(
                padding: EdgeInsets.only(left: 56, right: 14),
                child: Divider(height: 1, color: InkPalette.inkRuleLight),
              ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _contiguousSheetDecoration({
    required bool isFirst,
    required bool isLast,
  }) {
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(18) : Radius.zero,
      bottom: isLast ? const Radius.circular(18) : Radius.zero,
    );
    const side = BorderSide(color: InkPalette.paperCardBorder);
    return BoxDecoration(
      color: InkPalette.paperCard,
      borderRadius: radius,
      border: Border(
        left: side,
        right: side,
        top: isFirst ? side : BorderSide.none,
        bottom: isLast ? side : BorderSide.none,
      ),
    );
  }

  Widget _buildEmptyCard({required String title, required String subtitle}) {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 34),
      child: Column(
        children: [
          const InkIconBadge(
            icon: Icons.auto_fix_high_rounded,
            color: InkPalette.inkTeal,
            size: 44,
            iconSize: 20,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: inkSerif(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: inkSerif(
              fontSize: 12,
              color: InkPalette.inkMuted,
              height: 1.55,
            ),
          ),
        ],
      ),
    );
  }

  /// 全宽吸底操作栏（与顶部宣纸背景自然融合，绝不出现居中悬空小方块）。
  Widget _buildBottomActionBar({
    required bool aiReady,
    required List<TransactionRecord> selectedTargets,
  }) {
    final bottomSafe = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        18,
        12,
        18,
        bottomSafe > 0 ? bottomSafe + 8 : 16,
      ),
      decoration: BoxDecoration(
        color: InkPalette.paperTop.withValues(alpha: 0.96),
        border: const Border(
          top: BorderSide(color: InkPalette.inkRuleLight),
        ),
      ),
      child: SizedBox(
        width: double.infinity,
        child: _isRunning
            ? FilledButton.icon(
                onPressed: _cancelRequested ? null : _requestCancel,
                style: FilledButton.styleFrom(
                  backgroundColor: InkPalette.cinnabar,
                  foregroundColor: InkPalette.paperTop,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: Text(
                  _cancelRequested
                      ? '正在停止…'
                      : '立即停止（已完成 $_completedCount / $_totalTargets）',
                  style: inkSerif(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.paperTop,
                    tabular: true,
                  ),
                ),
              )
            : FilledButton.icon(
                onPressed: (!aiReady || selectedTargets.isEmpty)
                    ? null
                    : () => _startReview(selectedTargets),
                style: FilledButton.styleFrom(
                  backgroundColor: InkPalette.inkSlate,
                  foregroundColor: InkPalette.paperTop,
                  disabledBackgroundColor:
                      InkPalette.inkFaint.withValues(alpha: 0.35),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                label: Text(
                  !aiReady
                      ? '请先配置 AI 模型接口'
                      : selectedTargets.isEmpty
                          ? '当前无可复核账单'
                          : '开始 AI 复核（${_periodSummaryLabel()} · ${selectedTargets.length} 笔）',
                  style: inkSerif(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.paperTop,
                    tabular: true,
                  ),
                ),
              ),
      ),
    );
  }
}
