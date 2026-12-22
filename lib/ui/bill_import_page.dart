import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../services/ai_bill_assistant_service.dart';
import '../services/bill_csv_importer.dart';
import '../services/ios_guide_bridge.dart';
import '../services/local_payment_parser.dart';
import '../services/transaction_deduplicator.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';
import 'settings_subpages.dart';

/// 账单批量导入与对话式「AI 识账助手」：
/// - Tab 0：AI 识账助手（多轮对话、4 档思考强度、上传图片/PDF/CSV/TXT/JSON 附件、自动解析含收款并一键入账）
/// - Tab 1：标准微信/支付宝 CSV 与相册批量截屏离线导入
class BillImportPage extends StatefulWidget {
  const BillImportPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<BillImportPage> createState() => _BillImportPageState();
}

class _BillImportPageState extends State<BillImportPage> {
  static const int _draftPageSize = 8;
  static final DateFormat _shortTimeFmt = DateFormat('MM-dd HH:mm');

  final _importer = const BillCsvImporter();
  final _localParser = const LocalPaymentParser();
  final _pasteCtrl = TextEditingController();
  final _chatInputCtrl = TextEditingController();
  final _chatScrollCtrl = ScrollController();
  final ValueNotifier<bool> _showJumpBottomNotifier = ValueNotifier(false);
  final Map<String, int> _turnVisibleDraftLimits = {};
  bool _autoFollowBottom = true;
  bool _isUserDragging = false;
  bool _isPointerDown = false;
  int _scrollJumpGeneration = 0;

  // 0 = AI 识账助手, 1 = 标准 CSV / 批量截屏
  int _activeTab = 0;

  // 标准导入状态
  BillCsvImportPreview? _preview;
  String? _loadedFileName;
  bool _showPasteBox = false;
  bool _showDuplicates = false;
  bool _isImporting = false;
  bool _isOcrBusy = false;

  // AI 识账 Agent 状态（支持多会话持久化、流式思考与显示思考开关）
  String _currentSessionId = 'sess_${DateTime.now().microsecondsSinceEpoch}';
  String? _currentSessionTitle;
  DateTime _currentSessionCreatedAt = DateTime.now();
  AiThinkingEffort _thinkingEffort = AiThinkingEffort.medium;
  bool _showThinking = true;
  bool _includeVisionImages = true;
  bool _forceVisionOverride = false;
  String? _modelOverride;
  bool _isSendingAi = false;
  final ValueNotifier<AiStreamProgress> _streamNotifier = ValueNotifier(
    const AiStreamProgress(
      reasoningText: '',
      contentText: '',
      toolEvents: [],
    ),
  );
  Timer? _streamFlushTimer;
  AiStreamProgress? _queuedStreamProgress;
  DateTime _lastStreamPaintAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isPickingAttachment = false;
  bool _loadingModels = false;
  final List<AssistantAttachment> _pendingAttachments = [];
  final List<AiAssistantTurn> _turns = [];
  final Set<String> _expandedReasoningIds = {};

  @override
  void initState() {
    super.initState();
    _chatScrollCtrl.addListener(_onChatScrollChanged);
    final savedSessions = widget.controller.assistantSessions;
    if (savedSessions.isNotEmpty) {
      _applySession(savedSessions.first, notify: false);
    } else {
      _includeVisionImages =
          _activeVisionCapability != AiModelVisionCapability.textOnly;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChatScrollChanged());
  }

  void _onChatScrollChanged() {
    if (!mounted || !_chatScrollCtrl.hasClients) return;
    final pos = _chatScrollCtrl.position;
    final distanceToBottom = pos.maxScrollExtent - pos.pixels;
    final shouldShow = distanceToBottom > 180;
    if (_showJumpBottomNotifier.value != shouldShow) {
      _showJumpBottomNotifier.value = shouldShow;
    }
  }

  bool _handleChatScrollNotification(ScrollNotification notification) {
    // 忽略内部思考过程滚动框（depth > 0）的通知，只响应外层聊天虚拟列表
    if (notification.depth != 0) return false;

    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        _isUserDragging = true;
        _scrollJumpGeneration++;
      }
    } else if (notification is UserScrollNotification) {
      // 用户主动向上翻看历史记录（ScrollDirection.forward）：立刻解除底部自动跟随
      if (notification.direction == ScrollDirection.forward) {
        _autoFollowBottom = false;
      }
    } else if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails != null &&
          (notification.scrollDelta ?? 0) < -0.5) {
        _autoFollowBottom = false;
      }
      _onChatScrollChanged();
    } else if (notification is ScrollEndNotification) {
      _isUserDragging = false;
      _onChatScrollChanged();
      if (_chatScrollCtrl.hasClients) {
        final pos = _chatScrollCtrl.position;
        if ((pos.maxScrollExtent - pos.pixels) <= 28) {
          _autoFollowBottom = true;
        }
      }
    }
    return false;
  }

  void _applySession(AssistantSession session, {bool notify = true}) {
    void update() {
      _currentSessionId = session.id;
      _currentSessionTitle = session.title;
      _currentSessionCreatedAt = session.createdAt;
      _thinkingEffort = session.thinkingEffort;
      _showThinking = session.showThinking;
      _modelOverride = session.modelOverride;
      _forceVisionOverride = false;
      _includeVisionImages =
          _activeVisionCapability != AiModelVisionCapability.textOnly;
      _turns
        ..clear()
        ..addAll(session.turns);
      _expandedReasoningIds.clear();
      _turnVisibleDraftLimits.clear();
      _pendingAttachments.clear();
      _autoFollowBottom = true;
      _isUserDragging = false;
      _isPointerDown = false;
      _scrollJumpGeneration++;
      _showJumpBottomNotifier.value = false;
    }

    if (notify) {
      setState(update);
    } else {
      update();
    }
  }

  void _resetStreamBuffer() {
    _streamFlushTimer?.cancel();
    _streamFlushTimer = null;
    _queuedStreamProgress = null;
    _streamNotifier.value = const AiStreamProgress(
      reasoningText: '',
      contentText: '',
      toolEvents: [],
    );
  }

  /// 将高频 SSE Token 合并为约 75ms 一帧，且只局部刷新流式气泡，彻底消除整页重建与回弹闪动。
  void _pushStreamProgress(AiStreamProgress progress) {
    if (!mounted) return;
    _queuedStreamProgress = progress;
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastStreamPaintAt).inMilliseconds;
    if (elapsedMs >= 75) {
      _flushStreamProgress();
      return;
    }
    _streamFlushTimer ??= Timer(
      Duration(milliseconds: 75 - elapsedMs),
      _flushStreamProgress,
    );
  }

  void _flushStreamProgress() {
    _streamFlushTimer?.cancel();
    _streamFlushTimer = null;
    final next = _queuedStreamProgress;
    if (next == null || !mounted) return;
    _queuedStreamProgress = null;
    _lastStreamPaintAt = DateTime.now();
    _streamNotifier.value = next;
    _scrollChatToBottom(animated: false, onlyIfNearBottom: true);
  }

  void _startNewSession({bool showToast = false}) {
    if (_isSendingAi) return;
    _resetStreamBuffer();
    setState(() {
      _currentSessionId = 'sess_${DateTime.now().microsecondsSinceEpoch}';
      _currentSessionTitle = null;
      _currentSessionCreatedAt = DateTime.now();
      _turns.clear();
      _expandedReasoningIds.clear();
      _turnVisibleDraftLimits.clear();
      _pendingAttachments.clear();
      _autoFollowBottom = true;
      _isUserDragging = false;
      _isPointerDown = false;
      _scrollJumpGeneration++;
      _showJumpBottomNotifier.value = false;
    });
    if (showToast) {
      showInkToast(context, '已开启新对话');
    }
  }

  String _deriveSessionTitle() {
    final firstUser = _turns.where((t) => t.isUser).firstOrNull;
    if (firstUser == null) return '新对话';
    final rawText = firstUser.text.trim();
    if (rawText.isNotEmpty &&
        !rawText.startsWith('请帮我识别这 ') &&
        rawText != '识别账单') {
      return rawText.length > 22 ? '${rawText.substring(0, 22)}…' : rawText;
    }
    if (firstUser.attachments.isNotEmpty) {
      final name = firstUser.attachments.first.fileName;
      return name.length > 24 ? '${name.substring(0, 24)}…' : name;
    }
    return rawText.isEmpty ? '账单分析对话' : rawText;
  }

  void _persistCurrentSession() {
    if (_turns.isEmpty) return;
    final resolvedTitle =
        (_currentSessionTitle != null && _currentSessionTitle!.trim().isNotEmpty)
            ? _currentSessionTitle!
            : _deriveSessionTitle();
    _currentSessionTitle = resolvedTitle;
    final session = AssistantSession(
      id: _currentSessionId,
      title: resolvedTitle,
      createdAt: _currentSessionCreatedAt,
      updatedAt: DateTime.now(),
      turns: List<AiAssistantTurn>.from(_turns),
      modelOverride: _modelOverride,
      thinkingEffort: _thinkingEffort,
      showThinking: _showThinking,
    );
    unawaited(widget.controller.upsertAssistantSession(session));
  }

  Future<void> _openSessionHistorySheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final currentList = widget.controller.assistantSessions;
          return Center(
            heightFactor: 1.0,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: 448,
                maxHeight: MediaQuery.of(ctx).size.height * 0.72,
              ),
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              decoration: BoxDecoration(
                color: InkPalette.paperCard,
                borderRadius: BorderRadius.circular(24),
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '会话历史（${currentList.length}）',
                          style: inkSerif(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _startNewSession(showToast: true);
                        },
                        icon: const Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: InkPalette.inkTeal,
                        ),
                        label: Text(
                          '新对话',
                          style: inkSerif(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.inkTeal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (currentList.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        '暂无历史会话，开始对话后会自动保存在本机。',
                        textAlign: TextAlign.center,
                        style: inkSerif(
                          fontSize: 12.5,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: currentList.length,
                        separatorBuilder: (_, _) => Container(
                          height: 1,
                          color: InkPalette.inkRuleLight,
                        ),
                        itemBuilder: (_, idx) {
                          final s = currentList[idx];
                          final active = s.id == _currentSessionId;
                          final timeText =
                              DateFormat('MM-dd HH:mm').format(s.updatedAt);
                          return InkWell(
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _applySession(s);
                              _scrollChatToBottom();
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    active
                                        ? Icons.chat_bubble_rounded
                                        : Icons.chat_bubble_outline_rounded,
                                    size: 16,
                                    color: active
                                        ? InkPalette.inkTeal
                                        : InkPalette.inkMuted,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: inkSerif(
                                            fontSize: 13.5,
                                            fontWeight: active
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            color: active
                                                ? InkPalette.inkTeal
                                                : InkPalette.inkDeep,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '$timeText · ${s.turns.length} 条消息',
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
                                    tooltip: '删除会话',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () async {
                                      await widget.controller
                                          .deleteAssistantSession(s.id);
                                      if (!ctx.mounted) return;
                                      if (s.id == _currentSessionId) {
                                        _startNewSession();
                                      }
                                      setLocal(() {});
                                    },
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 17,
                                      color: InkPalette.inkFaint,
                                    ),
                                  ),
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
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _streamFlushTimer?.cancel();
    _streamNotifier.dispose();
    _chatScrollCtrl.removeListener(_onChatScrollChanged);
    _showJumpBottomNotifier.dispose();
    _pasteCtrl.dispose();
    _chatInputCtrl.dispose();
    _chatScrollCtrl.dispose();
    super.dispose();
  }

  String get _activeModelName {
    final override = _modelOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return widget.controller.aiConfig.model.trim();
  }

  AiModelVisionCapability get _activeVisionCapability => widget.controller
      .resolveAiModelVisionCapability(modelOverride: _modelOverride);

  IconData _attachmentIcon(AssistantAttachment att) {
    if (att.isImage) return Icons.image_outlined;
    final lower = att.fileName.toLowerCase();
    if (lower.endsWith('.xlsx') ||
        lower.endsWith('.xls') ||
        lower.endsWith('.xlsm') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.tsv')) {
      return Icons.table_chart_outlined;
    }
    if (lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (lower.endsWith('.zip')) return Icons.folder_zip_outlined;
    if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
      return Icons.article_outlined;
    }
    return Icons.description_outlined;
  }

  // ==================== AI 识账助手逻辑 ====================

  Future<void> _pickAssistantImages() async {
    if (_isPickingAttachment) return;
    setState(() => _isPickingAttachment = true);
    try {
      final picked = await IosGuideBridge.pickAssistantImages();
      if (!mounted) return;
      if (picked == null || picked.isEmpty) {
        showInkToast(
          context,
          '未选择图片（iPhone 相册支持多选图片并自动做端侧 OCR；网页端请点「粘文本」添加）',
        );
        return;
      }
      setState(() => _pendingAttachments.addAll(picked));
      final cap = _activeVisionCapability;
      if (cap == AiModelVisionCapability.textOnly && !_forceVisionOverride) {
        showInkToast(
          context,
          '已添加 ${picked.length} 张截图（当前「$_activeModelName」为纯文本模型，将自动发端侧 OCR 文字；点上方模型可换多模态模型看原图）',
        );
      } else {
        showInkToast(context, '已添加 ${picked.length} 张账单图片附件');
      }
    } finally {
      if (mounted) setState(() => _isPickingAttachment = false);
    }
  }

  Future<void> _pickAssistantFiles() async {
    if (_isPickingAttachment) return;
    setState(() => _isPickingAttachment = true);
    try {
      final picked = await IosGuideBridge.pickAssistantFiles();
      if (!mounted) return;
      if (picked == null) {
        showInkToast(
          context,
          '未选择文件（支持 Excel / Word / PPT / MD / PDF / CSV / TXT / ZIP / 图片；网页端请点「粘文本」）',
        );
        return;
      }
      if (picked.attachments.isEmpty) {
        final reason = picked.skippedNotes.isNotEmpty
            ? picked.skippedNotes.first
            : '所选文件未提取到可读文字';
        showInkToast(context, reason, isError: true);
        return;
      }
      setState(() => _pendingAttachments.addAll(picked.attachments));
      final hasImages = picked.attachments.any((a) => a.isImage);
      final skipNote = picked.skippedNotes.isNotEmpty
          ? '（另有 ${picked.skippedNotes.length} 个文件跳过：${picked.skippedNotes.first}）'
          : '';
      if (hasImages &&
          _activeVisionCapability == AiModelVisionCapability.textOnly &&
          !_forceVisionOverride) {
        showInkToast(
          context,
          '已添加 ${picked.attachments.length} 个附件（含图片，纯文本模型将发 OCR 文字）$skipNote',
        );
      } else {
        showInkToast(
          context,
          '已添加 ${picked.attachments.length} 个账单附件$skipNote',
        );
      }
    } finally {
      if (mounted) setState(() => _isPickingAttachment = false);
    }
  }

  Future<void> _openPasteAttachmentSheet() async {
    final nameCtrl = TextEditingController(text: '粘贴账单文本.txt');
    final bodyCtrl = TextEditingController();

    final created = await showModalBottomSheet<AssistantAttachment>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Center(
          heightFactor: 1.0,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 448),
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            decoration: BoxDecoration(
              color: InkPalette.paperCard,
              borderRadius: BorderRadius.circular(24),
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
                  '添加文本 / 表格附件给 AI',
                  style: inkSerif(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                InkFormField(
                  controller: nameCtrl,
                  label: '附件名称',
                  hint: '例如：招行账单.csv / 聊天收款.txt',
                  prefixIcon: Icons.description_outlined,
                ),
                const SizedBox(height: 10),
                InkFormField(
                  controller: bodyCtrl,
                  label: '账单原文 / CSV / 短信内容',
                  hint: '粘贴任意银行、微信、支付宝或电商账单内容…',
                  maxLines: 5,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          final clip =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          if (!ctx.mounted) return;
                          final text = clip?.text?.trim() ?? '';
                          if (text.isNotEmpty) {
                            bodyCtrl.text = text;
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: InkPalette.inkSlate,
                          side: const BorderSide(color: Color(0xFFD5CBB8)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('粘贴剪贴板'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          final txt = bodyCtrl.text.trim();
                          if (txt.isEmpty) return;
                          final fileName = nameCtrl.text.trim().isEmpty
                              ? '粘贴账单文本.txt'
                              : nameCtrl.text.trim();
                          Navigator.of(ctx).pop(
                            AssistantAttachment(
                              id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
                              fileName: fileName,
                              mimeType: fileName.toLowerCase().endsWith('.csv')
                                  ? 'text/csv'
                                  : 'text/plain',
                              textContent: txt,
                              sizeBytes: txt.length,
                            ),
                          );
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.inkSlate,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('添入附件'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    nameCtrl.dispose();
    bodyCtrl.dispose();

    if (created != null && mounted) {
      setState(() => _pendingAttachments.add(created));
      showInkToast(context, '已附加「${created.fileName}」');
    }
  }

  Future<void> _switchAssistantModel() async {
    if (!widget.controller.aiConfig.hasCredentials) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AiSettingsPage(controller: widget.controller),
        ),
      );
      if (mounted) setState(() {});
      return;
    }
    if (_loadingModels) return;
    setState(() => _loadingModels = true);
    try {
      final models = await widget.controller
          .fetchAvailableAiModels(widget.controller.aiConfig);
      if (!mounted) return;
      setState(() => _loadingModels = false);
      final searchCtrl = TextEditingController();
      final picked = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) {
            final q = searchCtrl.text.trim().toLowerCase();
            final filtered = q.isEmpty
                ? models
                : models.where((m) => m.toLowerCase().contains(q)).toList();
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Center(
                heightFactor: 1.0,
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: 448,
                    maxHeight: MediaQuery.of(ctx).size.height * 0.68,
                  ),
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  decoration: BoxDecoration(
                    color: InkPalette.paperCard,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: InkPalette.paperCardBorder),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '切换助手模型（仅本次对话生效）',
                        style: inkSerif(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '带「多模态」标签可直接看账单原图；「纯文本」发图时自动提取端侧 OCR 文字',
                        style: inkSerif(
                          fontSize: 11,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                      if (models.length > 8) ...[
                        const SizedBox(height: 10),
                        InkFormField(
                          controller: searchCtrl,
                          label: '筛选模型',
                          hint: '输入关键字如 flash、vl、4o、r1、pro…',
                          prefixIcon: Icons.search_rounded,
                          onChanged: (_) => setLocal(() {}),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => Container(
                            height: 1,
                            color: InkPalette.inkRuleLight,
                          ),
                          itemBuilder: (_, i) {
                            final id = filtered[i];
                            final active = id == _activeModelName;
                            final cap = AiBillAssistantService
                                .classifyModelVisionCapability(
                              id,
                              baseUrl: widget.controller.aiConfig.baseUrl,
                            );
                            final ctxInfo = widget.controller
                                .resolveAiContextWindow(modelOverride: id);
                            final ctxLabel =
                                AiParserConfig.formatContextWindowLabel(
                              ctxInfo.tokens,
                            );
                            final isMulti =
                                cap == AiModelVisionCapability.supported;
                            final isText =
                                cap == AiModelVisionCapability.textOnly;
                            return InkWell(
                              onTap: () => Navigator.of(ctx).pop(id),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        id,
                                        style: inkSerif(
                                          fontSize: 13.5,
                                          fontWeight: active
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: active
                                              ? InkPalette.inkTeal
                                              : InkPalette.inkDeep,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF3EEE3),
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Text(
                                        ctxLabel,
                                        style: inkSerif(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w600,
                                          color: InkPalette.inkMuted,
                                          tabular: true,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isMulti
                                            ? InkPalette.inkTeal
                                                .withValues(alpha: 0.14)
                                            : (isText
                                                ? const Color(0xFFEEE8DA)
                                                : InkPalette.ochre
                                                    .withValues(alpha: 0.14)),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        cap.badgeLabel,
                                        style: inkSerif(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: isMulti
                                              ? InkPalette.inkTeal
                                              : (isText
                                                  ? InkPalette.inkMuted
                                                  : InkPalette.ochre),
                                        ),
                                      ),
                                    ),
                                    if (active) ...[
                                      const SizedBox(width: 6),
                                      const Icon(
                                        Icons.check_rounded,
                                        size: 18,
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
          },
        ),
      );
      searchCtrl.dispose();
      if (picked != null && mounted) {
        final nextCap = widget.controller
            .resolveAiModelVisionCapability(modelOverride: picked);
        setState(() {
          _modelOverride = picked;
          _forceVisionOverride = false;
          _includeVisionImages = nextCap != AiModelVisionCapability.textOnly;
        });
        showInkToast(
          context,
          '助手已切换至「$picked」（${nextCap.badgeLabel}：${nextCap.desc}）',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingModels = false);
      showInkToast(context, '拉取模型失败：$e', isError: true);
    }
  }

  Future<void> _sendAiMessage({String? presetText}) async {
    if (_isSendingAi) return;
    final text = (presetText ?? _chatInputCtrl.text).trim();
    final attachments = List<AssistantAttachment>.from(_pendingAttachments);
    if (text.isEmpty && attachments.isEmpty) {
      showInkToast(context, '请输入问题或先添加账单图片 / 文件附件');
      return;
    }

    if (!widget.controller.aiConfig.hasCredentials) {
      showInkToast(
        context,
        '请先在「器用 → AI 识文灵犀」配置 Base URL 与 API Key',
        isError: true,
      );
      return;
    }

    final priorHistory = List<AiAssistantTurn>.from(_turns);
    final userTurn = AiAssistantTurn(
      id: 'u_${DateTime.now().microsecondsSinceEpoch}',
      isUser: true,
      text: text.isNotEmpty
          ? text
          : '请帮我识别这 ${attachments.length} 个附件里的全部收支账单（区分消费与收款）。',
      attachments: attachments,
    );

    _resetStreamBuffer();
    _autoFollowBottom = true;
    setState(() {
      _turns.add(userTurn);
      _pendingAttachments.clear();
      _chatInputCtrl.clear();
      _isSendingAi = true;
    });
    _persistCurrentSession();
    _scrollChatToBottom();

    await _executeAiReplyForTurn(
      priorHistory: priorHistory,
      userTurn: userTurn,
      promptText: text,
    );
  }

  Future<void> _copyTurnText(AiAssistantTurn turn) async {
    final text = turn.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showInkToast(context, turn.isUser ? '已复制提问内容' : '已复制回复内容');
  }

  Future<void> _retryFromTurn(AiAssistantTurn turn) async {
    if (_isSendingAi) return;
    if (!widget.controller.aiConfig.hasCredentials) {
      showInkToast(
        context,
        '请先在「器用 → AI 识文灵犀」配置 Base URL 与 API Key',
        isError: true,
      );
      return;
    }
    final idx = _turns.indexWhere((t) => t.id == turn.id);
    if (idx < 0) return;

    int userIdx;
    if (turn.isUser) {
      userIdx = idx;
    } else {
      userIdx = -1;
      for (var i = idx - 1; i >= 0; i--) {
        if (_turns[i].isUser) {
          userIdx = i;
          break;
        }
      }
    }
    if (userIdx < 0) {
      showInkToast(context, '未找到对应的提问消息，请重新发送', isError: true);
      return;
    }

    final userTurn = _turns[userIdx];
    final priorHistory = _turns.sublist(0, userIdx);
    _resetStreamBuffer();
    _autoFollowBottom = true;
    setState(() {
      if (userIdx + 1 < _turns.length) {
        _turns.removeRange(userIdx + 1, _turns.length);
      }
      _isSendingAi = true;
    });
    _persistCurrentSession();
    _scrollChatToBottom();

    await _executeAiReplyForTurn(
      priorHistory: priorHistory,
      userTurn: userTurn,
      promptText: userTurn.text,
    );
  }

  Future<void> _executeAiReplyForTurn({
    required List<AiAssistantTurn> priorHistory,
    required AiAssistantTurn userTurn,
    required String promptText,
  }) async {
    try {
      final reply = await widget.controller.sendAiBillAssistantMessage(
        history: priorHistory,
        userText: promptText,
        attachments: userTurn.attachments,
        thinkingEffort: _thinkingEffort,
        includeVisionImages: _includeVisionImages,
        forceVisionOverride: _forceVisionOverride,
        modelOverride: _modelOverride,
        onProgress: _pushStreamProgress,
      );
      if (!mounted) return;
      _resetStreamBuffer();
      final refreshedCap = _activeVisionCapability;
      final assistantTurn = AiAssistantTurn(
        id: 'a_${DateTime.now().microsecondsSinceEpoch}',
        isUser: false,
        text: reply.replyText,
        reasoningText: reply.reasoningText,
        draftItems: reply.draftItems,
        toolEvents: reply.toolEvents,
        downgradedToOcr: reply.downgradedToOcr,
        visionNote: reply.visionNote,
        elapsedMs: reply.elapsedMs,
      );
      setState(() {
        _isSendingAi = false;
        if (refreshedCap == AiModelVisionCapability.textOnly &&
            !_forceVisionOverride) {
          _includeVisionImages = false;
        }
        _turns.add(assistantTurn);
      });
      _persistCurrentSession();
      _scrollChatToBottom(animated: false, onlyIfNearBottom: true);
    } catch (e) {
      if (!mounted) return;
      _resetStreamBuffer();
      final cleanErr =
          e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
      setState(() {
        _isSendingAi = false;
        _turns.add(
          AiAssistantTurn(
            id: 'e_${DateTime.now().microsecondsSinceEpoch}',
            isUser: false,
            text: '识别失败：$cleanErr',
            isError: true,
          ),
        );
      });
      _persistCurrentSession();
      _scrollChatToBottom(animated: false, onlyIfNearBottom: true);
    }
  }

  Future<void> _importAssistantTurnDrafts(AiAssistantTurn turn) async {
    final chosen = turn.draftItems.where((i) => i.selected).toList();
    if (chosen.isEmpty) {
      showInkToast(context, '请至少勾选 1 笔账单', isError: true);
      return;
    }
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final records = [
      for (var i = 0; i < chosen.length; i++)
        chosen[i].toRecord('ai_chat_${stamp}_$i'),
    ];
    await widget.controller.addTransactionsBatch(records);
    if (!mounted) return;
    setState(() => turn.imported = true);
    _persistCurrentSession();
    showInkToast(context, '已成功入账 ${records.length} 笔账单');
  }

  /// 立即收敛到底部（支持虚拟列表逐帧展开未测量气泡，且用户手动点击即使在静止帧也会立即生效）。
  Future<void> _jumpToChatBottom({bool animated = true}) async {
    if (!mounted || !_chatScrollCtrl.hasClients) return;
    _autoFollowBottom = true;
    _isUserDragging = false;
    final gen = ++_scrollJumpGeneration;
    _showJumpBottomNotifier.value = false;

    for (var pass = 0; pass < 6; pass++) {
      if (!mounted ||
          !_chatScrollCtrl.hasClients ||
          gen != _scrollJumpGeneration ||
          !_autoFollowBottom ||
          _isUserDragging) {
        return;
      }
      final pos = _chatScrollCtrl.position;
      final target = pos.maxScrollExtent;
      final remaining = target - pos.pixels;
      if (remaining <= 2.0) break;

      if (pass == 0 && animated && remaining <= 1200) {
        try {
          await _chatScrollCtrl.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        } catch (_) {
          // 动画期间若被用户打断直接退出
          return;
        }
      } else {
        _chatScrollCtrl.jumpTo(target);
      }

      if (!mounted ||
          gen != _scrollJumpGeneration ||
          !_autoFollowBottom ||
          _isUserDragging) {
        return;
      }
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }

    _onChatScrollChanged();
  }

  void _scrollChatToBottom({
    bool animated = true,
    bool onlyIfNearBottom = false,
  }) {
    if (onlyIfNearBottom &&
        (!_autoFollowBottom || _isUserDragging || _isPointerDown)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chatScrollCtrl.hasClients) return;
      if (onlyIfNearBottom) {
        if (!_autoFollowBottom || _isUserDragging || _isPointerDown) return;
        final pos = _chatScrollCtrl.position;
        final target = pos.maxScrollExtent;
        if ((target - pos.pixels).abs() > 1.0) {
          _chatScrollCtrl.jumpTo(target);
        }
        return;
      }
      unawaited(_jumpToChatBottom(animated: animated));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  // ==================== 标准 CSV / 截屏导入逻辑 ====================

  void _parseCsvText(String rawCsv, {String? fileName}) {
    final result = _importer.parseCsv(
      csvContent: rawCsv,
      existingTransactions: widget.controller.allTransactions,
      categories: widget.controller.categories,
      paymentMethods: widget.controller.paymentMethods,
      preferAccountPaymentMethod:
          widget.controller.aiConfig.preferAccountPaymentMethod,
      merchantRules: widget.controller.merchantRules,
    );
    setState(() {
      _preview = result;
      _loadedFileName = fileName;
    });
    if (result.errorMessage != null) {
      showInkToast(context, result.errorMessage!, isError: true);
    } else if (result.items.isEmpty) {
      showInkToast(context, '解析完成，未发现可导入的收支记录');
    } else {
      showInkToast(
        context,
        '识别为「${result.format.label}」：共 ${result.items.length} 笔（新账单 ${result.newCount} 笔，自动去重 ${result.duplicateCount} 笔）',
      );
    }
  }

  Future<void> _pickFromIosFiles() async {
    final picked = await IosGuideBridge.pickBillCsvFile();
    if (!mounted) return;
    if (picked == null) {
      setState(() => _showPasteBox = true);
      showInkToast(
        context,
        '未选择文件（网页/桌面端请直接粘贴 CSV 正文或从剪贴板导入）',
      );
      return;
    }
    _parseCsvText(picked.content, fileName: picked.fileName);
  }

  Future<void> _pickScreenshotsFromPhotos() async {
    if (_isOcrBusy) return;
    setState(() => _isOcrBusy = true);
    try {
      final ocrTexts = await IosGuideBridge.pickBillScreenshotsAndOcr();
      if (!mounted) return;
      if (ocrTexts == null || ocrTexts.isEmpty) {
        showInkToast(
          context,
          '未获取到截图文字（仅 iPhone 端支持相册离线 Vision OCR，网页端请粘贴文本或 CSV）',
        );
        return;
      }

      final now = DateTime.now();
      final runningExisting =
          List<TransactionRecord>.from(widget.controller.allTransactions);
      final drafts = <CsvImportDraftItem>[];
      var dupCount = 0;

      for (var imgIdx = 0; imgIdx < ocrTexts.length; imgIdx++) {
        final raw = ocrTexts[imgIdx];
        final hotfix = widget.controller.parserHotfix;
        final listItems = _localParser
            .parseBillList(
              raw,
              categories: widget.controller.categories,
              referenceNow: now,
              merchantRules: widget.controller.merchantRules,
              includeBankSmsThread: true,
            )
            .map(
              (item) => _localParser.applyHotfix(
                item,
                hotfix: hotfix,
                categories: widget.controller.categories,
              ),
            )
            .toList();
        final List<ParsedPayment> parsedBatch;
        if (listItems.length >= 2) {
          parsedBatch = listItems;
        } else {
          final unified = await widget.controller.parseScreenshotItems(raw);
          parsedBatch = unified.items;
        }

        for (var j = 0; j < parsedBatch.length; j++) {
          final p = parsedBatch[j];
          if (p.amount == null || p.amount! <= 0) continue;
          final occurredAt = p.transactionTime ?? now;
          final dup = TransactionDeduplicator.findDuplicate(
            existing: runningExisting,
            amount: p.amount!,
            type: p.type,
            occurredAt: occurredAt,
            merchant: p.merchant,
            rawText: raw,
          );
          final isDup = dup != null;
          if (isDup) dupCount++;
          final draft = CsvImportDraftItem(
            amount: p.amount!,
            type: p.type,
            merchant: p.merchant,
            paymentMethod: p.paymentMethod,
            categoryId: p.suggestedCategoryId,
            categoryName: p.suggestedCategoryName,
            occurredAt: occurredAt,
            note: p.note,
            orderId: '',
            rawLine: raw,
            isDuplicate: isDup,
            duplicateReason: dup?.reason ?? '',
            selected: !isDup,
          );
          drafts.add(draft);
          if (!isDup) {
            runningExisting.add(draft.toRecord('ocr_${imgIdx}_$j'));
          }
        }
      }

      drafts.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
      if (!mounted) return;
      setState(() {
        _loadedFileName = '${ocrTexts.length} 张相册截图';
        _preview = BillCsvImportPreview(
          format: BillCsvSourceFormat.screenshotBatch,
          items: drafts,
          skippedNeutralCount: 0,
          skippedClosedCount: 0,
          duplicateCount: dupCount,
        );
      });
      if (drafts.isEmpty) {
        showInkToast(context, '未在所选截图中识别到有效账单金额', isError: true);
      } else {
        showInkToast(
          context,
          '已从 ${ocrTexts.length} 张截图识别出 ${drafts.length} 笔账单（自动去重 $dupCount 笔）',
        );
      }
    } finally {
      if (mounted) setState(() => _isOcrBusy = false);
    }
  }

  Future<void> _importFromClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      showInkToast(context, '剪贴板为空，请先复制微信/支付宝 CSV 内容', isError: true);
      return;
    }
    _pasteCtrl.text = text;
    _parseCsvText(text, fileName: '剪贴板 CSV');
  }

  Future<void> _pickItemCategory(CsvImportDraftItem item) async {
    final cats = widget.controller.categories
        .where((c) => c.type == item.type)
        .toList();
    if (cats.isEmpty) return;

    final picked = await showModalBottomSheet<ExpenseCategory>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        top: false,
        child: Center(
          heightFactor: 1.0,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 448),
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            decoration: BoxDecoration(
              color: InkPalette.paperCard,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: InkPalette.paperCardBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '调整「${item.merchant}」${item.type == TransactionType.income ? "收入用途" : "消费用途"}',
                  style: inkSerif(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '调整后会自动记住该商户习惯，下次同类账单自动归类',
                  style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: cats.map((cat) {
                    final active = cat.id == item.categoryId;
                    return GestureDetector(
                      onTap: () => Navigator.of(ctx).pop(cat),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? InkPalette.inkSlate
                              : const Color(0xFFF6F1E6),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: active
                                ? InkPalette.inkSlate
                                : const Color(0xFFD9CFBC),
                          ),
                        ),
                        child: Text(
                          cat.name,
                          style: inkSerif(
                            fontSize: 12.5,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active
                                ? InkPalette.paperTop
                                : InkPalette.inkDeep,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        item.categoryId = picked.id;
        item.categoryName = picked.name;
      });
    }
  }

  Future<void> _confirmImport() async {
    final preview = _preview;
    if (preview == null || _isImporting) return;
    final selectedItems = preview.items.where((i) => i.selected).toList();
    if (selectedItems.isEmpty) {
      showInkToast(context, '请至少勾选 1 笔待导入账单', isError: true);
      return;
    }

    setState(() => _isImporting = true);
    try {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final records = [
        for (var i = 0; i < selectedItems.length; i++)
          selectedItems[i].toRecord('${stamp}_$i'),
      ];
      await widget.controller.addTransactionsBatch(records);
      if (!mounted) return;
      showInkToast(
        context,
        '成功导入 ${records.length} 笔账单（已自动同步商户分类记忆）',
      );
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  // ==================== UI 渲染 ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFDED8CA),
      body: InkPaperViewport(
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: _buildModeSwitcher(),
              ),
              Container(height: 1, color: InkPalette.inkRuleLight),
              Expanded(
                child: _activeTab == 0
                    ? _buildAiAssistantTab()
                    : _buildStandardImportTab(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openContextWindowSheet() async {
    final cfg = widget.controller.aiConfig;
    final ctrl = TextEditingController(
      text: cfg.contextWindowTokens?.toString() ?? '',
    );
    const presets = <(String, int?)>[
      ('自动', null),
      ('16K', 16384),
      ('32K', 32768),
      ('64K', 65536),
      ('128K', 128000),
      ('200K', 200000),
      ('1M', 1000000),
    ];

    int? parseInput(String raw) {
      final s = raw.trim().toLowerCase().replaceAll(',', '');
      if (s.isEmpty) return null;
      if (s.endsWith('m')) {
        final v = double.tryParse(s.substring(0, s.length - 1).trim());
        if (v != null && v >= 0.5 && v <= 4.0) return (v * 1000000).round();
        return null;
      }
      if (s.endsWith('k')) {
        final v = double.tryParse(s.substring(0, s.length - 1).trim());
        if (v != null && v >= 4 && v <= 4000) return (v * 1024).round();
        return null;
      }
      final parsed = int.tryParse(s);
      if (parsed != null && parsed >= 4096 && parsed <= 4000000) return parsed;
      return null;
    }

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final manual = parseInput(ctrl.text);
          final previewCfg = cfg.copyWith(
            contextWindowTokens: manual,
            clearContextWindowTokens: manual == null,
          );
          final effective = widget.controller.resolveAiContextWindow(
            modelOverride: _modelOverride,
            configOverride: previewCfg,
          );
          final effLabel = AiParserConfig.formatContextWindowLabel(
            effective.tokens,
          );
          final invalid = ctrl.text.trim().isNotEmpty && manual == null;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Center(
              heightFactor: 1.0,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 448),
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                decoration: BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: InkPalette.paperCardBorder),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '模型上下文窗口长度',
                      style: inkSerif(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '留空时自动从 /models 元数据及运行期报错探测，未返回时按当前模型「$_activeModelName」默认推断。',
                      style: inkSerif(
                        fontSize: 11.5,
                        color: InkPalette.inkMuted,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkFormField(
                      controller: ctrl,
                      label: '上下文窗口（Tokens，可选）',
                      hint: '留空自动；支持填 64K / 128000 / 1M',
                      prefixIcon: Icons.tune_rounded,
                      onChanged: (_) => setLocal(() {}),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: presets.map((entry) {
                        final label = entry.$1;
                        final val = entry.$2;
                        final active = val == null
                            ? ctrl.text.trim().isEmpty
                            : manual == val;
                        return GestureDetector(
                          onTap: () => setLocal(() {
                            ctrl.text = val == null ? '' : '$val';
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: active
                                  ? InkPalette.inkTeal.withValues(alpha: 0.16)
                                  : const Color(0xFFF6F1E6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: active
                                    ? InkPalette.inkTeal
                                    : const Color(0xFFD9CFBC),
                              ),
                            ),
                            child: Text(
                              label,
                              style: inkSerif(
                                fontSize: 11.5,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: InkPalette.inkSlate,
                                tabular: true,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      invalid
                          ? '格式无效（需 4096~4000000 或如 64K / 1M），保存将恢复自动探测'
                          : '当前生效：$effLabel tokens（${effective.sourceLabel}）',
                      style: inkSerif(
                        fontSize: 11.5,
                        color: invalid
                            ? InkPalette.cinnabar
                            : InkPalette.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(true),
                          style: FilledButton.styleFrom(
                            backgroundColor: InkPalette.inkSlate,
                            foregroundColor: InkPalette.paperTop,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: const Text('保存生效'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    final manual = parseInput(ctrl.text);
    ctrl.dispose();
    if (saved == true && mounted) {
      await widget.controller.saveAiConfig(
        cfg.copyWith(
          contextWindowTokens: manual,
          clearContextWindowTokens: manual == null,
        ),
      );
      if (!mounted) return;
      final effective = widget.controller.resolveAiContextWindow(
        modelOverride: _modelOverride,
      );
      setState(() {});
      showInkToast(
        context,
        '上下文窗口已更新为 ${AiParserConfig.formatContextWindowLabel(effective.tokens)}（${effective.sourceLabel}）',
      );
    }
  }

  Widget _buildHeader() {
    final ctxInfo = widget.controller.resolveAiContextWindow(
      modelOverride: _modelOverride,
    );
    final ctxLabel = AiParserConfig.formatContextWindowLabel(ctxInfo.tokens);
    String subtitle = '上下文 $ctxLabel（${ctxInfo.sourceLabel}）· 点此调整 ›';
    if (_activeTab == 0 && _turns.isNotEmpty) {
      final used = widget.controller.estimateAssistantSessionTokens(_turns);
      final pct = ((used / ctxInfo.tokens) * 100).clamp(1, 100).round();
      subtitle = '上下文 $ctxLabel（${ctxInfo.sourceLabel}）· 已用约 $pct% · ${_turns.length} 条 ›';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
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
                  'AI 账单助手',
                  style: inkSerif(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openContextWindowSheet,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                        tabular: true,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_activeTab == 0) ...[
            IconButton(
              tooltip: '会话历史',
              onPressed: _openSessionHistorySheet,
              icon: const Icon(
                Icons.history_rounded,
                size: 20,
                color: InkPalette.inkSlate,
              ),
            ),
            IconButton(
              tooltip: '新对话',
              onPressed: _isSendingAi ? null : () => _startNewSession(showToast: true),
              icon: const Icon(
                Icons.add_comment_outlined,
                size: 19,
                color: InkPalette.inkSlate,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildModeSwitcher() {
    Widget buildTab(int idx, IconData icon, String label) {
      final active = _activeTab == idx;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _activeTab = idx),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
            decoration: BoxDecoration(
              color: active ? InkPalette.inkSlate : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: active ? InkPalette.paperTop : InkPalette.inkMuted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? InkPalette.paperTop : InkPalette.inkSlate,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: InkPalette.paperCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: InkPalette.paperCardBorder),
      ),
      child: Row(
        children: [
          buildTab(0, Icons.auto_awesome_rounded, 'AI 识账助手'),
          buildTab(1, Icons.table_chart_outlined, '标准 CSV / 截屏'),
        ],
      ),
    );
  }

  // ==================== Tab 0：AI 识账助手 ====================

  Widget _buildAiAssistantTab() {
    return Column(
      children: [
        _buildAssistantToolbar(),
        Expanded(
          child: _turns.isEmpty
              ? _buildAssistantWelcome()
              : Stack(
                  children: [
                    // 虚拟化长列表：禁用隐式 KeepAlive + 受控 scrollCacheExtent + 稳定 Key 映射；
                    // 外层监听触控按压与手势滚动，按住暂停、上滑翻历史时立刻解除底部自动跟随，绝不与用户抢滚动权。
                    Listener(
                      onPointerDown: (_) {
                        _isPointerDown = true;
                        _scrollJumpGeneration++;
                      },
                      onPointerUp: (_) => _isPointerDown = false,
                      onPointerCancel: (_) => _isPointerDown = false,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _handleChatScrollNotification,
                        child: ListView.builder(
                          controller: _chatScrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          scrollCacheExtent: const ScrollCacheExtent.pixels(520),
                          addAutomaticKeepAlives: false,
                          itemCount: _turns.length + (_isSendingAi ? 1 : 0),
                          findChildIndexCallback: (key) {
                            if (key is ValueKey<String>) {
                              if (key.value == '__streaming__') {
                                return _isSendingAi ? _turns.length : null;
                              }
                              final idx =
                                  _turns.indexWhere((t) => t.id == key.value);
                              return idx >= 0 ? idx : null;
                            }
                            return null;
                          },
                          itemBuilder: (context, index) {
                            if (index >= _turns.length) {
                              return _buildThinkingIndicator();
                            }
                            return _buildTurnBubble(_turns[index]);
                          },
                        ),
                      ),
                    ),
                    Positioned(
                      right: 16,
                      bottom: 12,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _showJumpBottomNotifier,
                        builder: (_, visible, _) {
                          if (!visible) return const SizedBox.shrink();
                          return Material(
                            color: InkPalette.paperCard,
                            elevation: 3,
                            shadowColor:
                                InkPalette.inkDeep.withValues(alpha: 0.18),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: const BorderSide(
                                color: InkPalette.paperCardBorder,
                              ),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () =>
                                  unawaited(_jumpToChatBottom(animated: true)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 16,
                                      color: InkPalette.inkSlate,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      '回到底部',
                                      style: inkSerif(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: InkPalette.inkSlate,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
        _buildComposerDock(),
      ],
    );
  }

  Widget _buildAssistantToolbar() {
    final hasCreds = widget.controller.aiConfig.hasCredentials;
    final cap = _activeVisionCapability;
    final isKnownTextOnly =
        cap == AiModelVisionCapability.textOnly && !_forceVisionOverride;
    final sendingImages = !isKnownTextOnly && _includeVisionImages;

    String visionPillLabel;
    if (isKnownTextOnly) {
      visionPillLabel = '纯文本';
    } else if (_forceVisionOverride && _includeVisionImages) {
      visionPillLabel = '强原图';
    } else if (!_includeVisionImages) {
      visionPillLabel = '仅OCR';
    } else if (cap == AiModelVisionCapability.unknown) {
      visionPillLabel = '自动';
    } else {
      visionPillLabel = '多模态';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      decoration: const BoxDecoration(
        color: InkPalette.paperCard,
        border: Border(bottom: BorderSide(color: InkPalette.inkRuleLight)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '思考强度',
                style: inkSerif(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.inkSlate,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: AiThinkingEffort.values.map((effort) {
                    final active = _thinkingEffort == effort;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: GestureDetector(
                          onTap: () {
                            setState(() => _thinkingEffort = effort);
                            _persistCurrentSession();
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            decoration: BoxDecoration(
                              color: active
                                  ? InkPalette.inkSlate
                                  : const Color(0xFFF6F1E6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: active
                                    ? InkPalette.inkSlate
                                    : const Color(0xFFD9CFBC),
                              ),
                            ),
                            child: Text(
                              effort.shortLabel,
                              style: inkSerif(
                                fontSize: 11.5,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active
                                    ? InkPalette.paperTop
                                    : InkPalette.inkDeep,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: _switchAssistantModel,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F1E6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD9CFBC)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.memory_rounded,
                          size: 13,
                          color: hasCreds
                              ? InkPalette.inkTeal
                              : InkPalette.cinnabar,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _loadingModels
                                ? '拉取模型…'
                                : (hasCreds
                                    ? _activeModelName
                                    : '未配置 AI（点此配置）'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: inkSerif(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: hasCreds
                                  ? InkPalette.inkSlate
                                  : InkPalette.cinnabar,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.unfold_more_rounded,
                          size: 14,
                          color: InkPalette.inkMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  setState(() => _showThinking = !_showThinking);
                  _persistCurrentSession();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _showThinking
                        ? InkPalette.inkSlate.withValues(alpha: 0.12)
                        : const Color(0xFFF6F1E6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _showThinking
                          ? InkPalette.inkSlate
                          : const Color(0xFFD9CFBC),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _showThinking
                            ? Icons.psychology_outlined
                            : Icons.visibility_off_outlined,
                        size: 13,
                        color: _showThinking
                            ? InkPalette.inkSlate
                            : InkPalette.inkMuted,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _showThinking ? '显思考' : '隐思考',
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _showThinking
                              ? InkPalette.inkSlate
                              : InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  if (isKnownTextOnly) {
                    showInkToast(
                      context,
                      '「$_activeModelName」为纯文本模型，传图自动发端侧 OCR 文字；点左侧可换带「多模态」标签的模型（长按此按钮可强开原图）',
                    );
                    return;
                  }
                  setState(() {
                    _includeVisionImages = !_includeVisionImages;
                    if (!_includeVisionImages) _forceVisionOverride = false;
                  });
                },
                onLongPress: () {
                  if (cap == AiModelVisionCapability.textOnly) {
                    setState(() {
                      _forceVisionOverride = !_forceVisionOverride;
                      _includeVisionImages = _forceVisionOverride;
                    });
                    showInkToast(
                      context,
                      _forceVisionOverride
                          ? '已强行开启原图发送（若接口报错会自动降级 OCR）'
                          : '已恢复纯文本自动仅发 OCR 模式',
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: sendingImages
                        ? InkPalette.inkTeal.withValues(alpha: 0.14)
                        : const Color(0xFFF6F1E6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: sendingImages
                          ? InkPalette.inkTeal
                          : const Color(0xFFD9CFBC),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        sendingImages
                            ? Icons.image_outlined
                            : Icons.text_snippet_outlined,
                        size: 13,
                        color: sendingImages
                            ? InkPalette.inkTeal
                            : InkPalette.inkMuted,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        visionPillLabel,
                        style: inkSerif(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: sendingImages
                              ? InkPalette.inkTeal
                              : InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantWelcome() {
    const prompts = [
      '整理附件里的全部收支并自动去重',
      '帮我查一下最近 30 天餐饮花了多少',
      '只提取里面的收款与退款记录',
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      children: [
        InkPaperSheet(
          radius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const InkIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    color: InkPalette.cinnabar,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '智能账单 Agent',
                          style: inkSerif(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '传文件或截图直接识账，也能查账对账、边聊边改',
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '• 微信/支付宝导出的表格文件会自动走内置表格引擎秒级解析去重，再由 AI 总结分析。\n'
                '• 支持实时流式输出与「显思考 / 隐思考」切换，所有对话自动保存在右上角「会话历史」。\n'
                '• 识别不满意可直接追问调整，或直接问“本月花了多少”“查某笔消费”。',
                style: inkSerif(
                  fontSize: 11.5,
                  color: InkPalette.inkMuted,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '快捷指令（可先在下方上传附件再点）',
          style: inkSerif(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: InkPalette.inkMuted,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: prompts.map((p) {
            return GestureDetector(
              onTap: () => _sendAiMessage(presetText: p),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: InkPalette.paperCardBorder),
                ),
                child: Text(
                  p,
                  style: inkSerif(
                    fontSize: 12,
                    color: InkPalette.inkSlate,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildThinkingIndicator() {
    return RepaintBoundary(
      key: const ValueKey<String>('__streaming__'),
      child: ValueListenableBuilder<AiStreamProgress>(
        valueListenable: _streamNotifier,
        builder: (context, progress, _) {
          final reasoning = progress.reasoningText;
          final content = progress.contentText;
          final tools = progress.toolEvents;
          return Align(
            alignment: Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.only(bottom: 12, right: 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: InkPalette.paperCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: InkPalette.paperCardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const InkAiSpinner(
                        size: 14,
                        strokeWidth: 2,
                        color: InkPalette.inkTeal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          content.isNotEmpty
                              ? 'AI 正在生成回复'
                              : (reasoning.isNotEmpty
                                  ? 'AI 深度思考中（${_thinkingEffort.shortLabel}）'
                                  : 'Agent 正在识别与分析（思考强度：${_thinkingEffort.shortLabel}）'),
                          style: inkSerif(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: InkPalette.inkMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const InkAiPulseDots(
                        color: InkPalette.inkTeal,
                        dotSize: 4.5,
                      ),
                    ],
                  ),
                  if (tools.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...tools.map(_buildToolEventPill),
                  ],
                  if (_showThinking && reasoning.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F1E6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          reverse: true,
                          child: Text(
                            reasoning,
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkMuted,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (content.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    GptMarkdown(
                      content,
                      isStreaming: false,
                      animation: GptMarkdownAnimation.none,
                      blockAnimation: GptMarkdownBlockAnimation.none,
                      style: inkSerif(
                        fontSize: 13,
                        color: InkPalette.inkDeep,
                        height: 1.55,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildToolEventPill(String label) {
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: InkPalette.inkTeal.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: InkPalette.inkTeal.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1.5),
            child: Icon(
              Icons.bolt_rounded,
              size: 13,
              color: InkPalette.inkTeal,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              style: inkSerif(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: InkPalette.inkTeal,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTurnActionChip({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    Color color = InkPalette.inkMuted,
  }) {
    final effectiveColor = onTap == null ? InkPalette.inkFaint : color;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: effectiveColor),
            const SizedBox(width: 3),
            Text(
              label,
              style: inkSerif(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: effectiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTurnBubble(AiAssistantTurn turn) {
    if (turn.isUser) {
      return RepaintBoundary(
        key: ValueKey(turn.id),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12, left: 42),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: BoxDecoration(
                  color: InkPalette.inkSlate,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (turn.attachments.isNotEmpty) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: turn.attachments.map((att) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: InkPalette.paperTop.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _attachmentIcon(att),
                                  size: 12,
                                  color: InkPalette.paperTop,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 210),
                                    child: Text(
                                      att.fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: inkSerif(
                                        fontSize: 11,
                                        color: InkPalette.paperTop,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Text(
                      turn.text,
                      style: inkSerif(
                        fontSize: 13,
                        color: InkPalette.paperTop,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTurnActionChip(
                    icon: Icons.copy_rounded,
                    label: '复制',
                    onTap: () => _copyTurnText(turn),
                  ),
                  const SizedBox(width: 4),
                  _buildTurnActionChip(
                    icon: Icons.refresh_rounded,
                    label: '重发',
                    onTap: _isSendingAi ? null : () => _retryFromTurn(turn),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final showReasoning = _expandedReasoningIds.contains(turn.id);
    final selectedCount = turn.draftItems.where((i) => i.selected).length;

    return RepaintBoundary(
      key: ValueKey(turn.id),
      child: Align(
        alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: turn.isError
              ? InkPalette.cinnabar.withValues(alpha: 0.08)
              : InkPalette.paperCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: turn.isError
                ? InkPalette.cinnabar.withValues(alpha: 0.35)
                : InkPalette.paperCardBorder,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (turn.toolEvents.isNotEmpty) ...[
              ...turn.toolEvents.map(_buildToolEventPill),
              const SizedBox(height: 6),
            ],
            if (_showThinking && turn.reasoningText.isNotEmpty) ...[
              GestureDetector(
                onTap: () => setState(() {
                  if (showReasoning) {
                    _expandedReasoningIds.remove(turn.id);
                  } else {
                    _expandedReasoningIds.add(turn.id);
                  }
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6F1E6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.psychology_outlined,
                            size: 14,
                            color: InkPalette.inkTeal,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            showReasoning ? '收起思考过程' : '查看 AI 思考过程',
                            style: inkSerif(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: InkPalette.inkTeal,
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            showReasoning
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: InkPalette.inkTeal,
                          ),
                        ],
                      ),
                      if (showReasoning) ...[
                        const SizedBox(height: 6),
                        Text(
                          turn.reasoningText,
                          style: inkSerif(
                            fontSize: 11,
                            color: InkPalette.inkMuted,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (turn.isError)
              Text(
                turn.text,
                style: inkSerif(
                  fontSize: 13,
                  color: InkPalette.cinnabar,
                  height: 1.55,
                ),
              )
            else
              GptMarkdown(
                turn.text,
                isStreaming: false,
                style: inkSerif(
                  fontSize: 13,
                  color: InkPalette.inkDeep,
                  height: 1.55,
                ),
              ),
            if (turn.elapsedMs > 0 ||
                turn.visionNote.isNotEmpty ||
                turn.downgradedToOcr) ...[
              const SizedBox(height: 4),
              Text(
                '耗时 ${(turn.elapsedMs / 1000).toStringAsFixed(1)}s'
                '${turn.visionNote.isNotEmpty ? " · ${turn.visionNote}" : (turn.downgradedToOcr ? " · 已自动降级为端侧 OCR 文本解析" : "")}',
                style: inkSerif(
                  fontSize: 10.5,
                  color: InkPalette.inkFaint,
                ),
              ),
            ],
            if (turn.draftItems.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(height: 1, color: InkPalette.inkRuleLight),
              const SizedBox(height: 8),
              ..._buildPaginatedDraftSection(turn),
              const SizedBox(height: 4),
              FilledButton.icon(
                onPressed: (turn.imported || selectedCount == 0)
                    ? null
                    : () => _importAssistantTurnDrafts(turn),
                style: FilledButton.styleFrom(
                  backgroundColor: turn.imported
                      ? InkPalette.inkSage
                      : InkPalette.cinnabar,
                  foregroundColor: InkPalette.paperTop,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                icon: Icon(
                  turn.imported
                      ? Icons.check_circle_outline_rounded
                      : Icons.library_add_check_outlined,
                  size: 16,
                ),
                label: Text(
                  turn.imported
                      ? '已入账该批账单'
                      : '一键入账选中 $selectedCount 笔',
                  style: inkSerif(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.paperTop,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                _buildTurnActionChip(
                  icon: Icons.copy_rounded,
                  label: '复制',
                  onTap: () => _copyTurnText(turn),
                ),
                const SizedBox(width: 6),
                _buildTurnActionChip(
                  icon: Icons.refresh_rounded,
                  label: '重试',
                  color: turn.isError
                      ? InkPalette.cinnabar
                      : InkPalette.inkTeal,
                  onTap: _isSendingAi ? null : () => _retryFromTurn(turn),
                ),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  /// 长账单分页渲染（默认首屏只挂载前 8 条，避免单条消息内嵌上百张卡片导致滚动掉帧）。
  List<Widget> _buildPaginatedDraftSection(AiAssistantTurn turn) {
    final total = turn.draftItems.length;
    final visibleLimit = _turnVisibleDraftLimits[turn.id] ?? _draftPageSize;
    final shownCount = total <= visibleLimit ? total : visibleLimit;
    final remaining = total - shownCount;
    final newCount = turn.draftItems.where((d) => !d.isDuplicate).length;
    final selectedNewCount =
        turn.draftItems.where((d) => !d.isDuplicate && d.selected).length;

    return [
      if (total > 5) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Text(
                '共 $total 笔待核对（显示前 $shownCount 笔）',
                style: inkSerif(
                  fontSize: 11,
                  color: InkPalette.inkMuted,
                  tabular: true,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () {
                  final selectAll = selectedNewCount < newCount;
                  setState(() {
                    for (final item in turn.draftItems) {
                      if (!item.isDuplicate) item.selected = selectAll;
                    }
                  });
                },
                child: Text(
                  selectedNewCount < newCount ? '全选新账单' : '取消全选',
                  style: inkSerif(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: InkPalette.inkTeal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      for (var i = 0; i < shownCount; i++) _buildDraftRow(turn.draftItems[i]),
      if (remaining > 0 || shownCount > _draftPageSize)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (remaining > 0)
                OutlinedButton(
                  onPressed: () => setState(() {
                    _turnVisibleDraftLimits[turn.id] = shownCount + 15;
                  }),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InkPalette.inkTeal,
                    side: BorderSide(
                      color: InkPalette.inkTeal.withValues(alpha: 0.35),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: Text(
                    '展开更多（还剩 $remaining 笔）',
                    style: inkSerif(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: InkPalette.inkTeal,
                    ),
                  ),
                ),
              if (remaining > 0 && shownCount > _draftPageSize)
                const SizedBox(width: 8),
              if (shownCount > _draftPageSize)
                TextButton(
                  onPressed: () => setState(() {
                    _turnVisibleDraftLimits.remove(turn.id);
                  }),
                  child: Text(
                    '收起',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkMuted,
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  Widget _buildComposerDock() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: const BoxDecoration(
        color: InkPalette.paperCard,
        border: Border(top: BorderSide(color: InkPalette.paperCardBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pendingAttachments.isNotEmpty) ...[
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _pendingAttachments.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final att = _pendingAttachments[idx];
                  return Container(
                    padding: const EdgeInsets.fromLTRB(9, 4, 6, 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F1E6),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFD9CFBC)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _attachmentIcon(att),
                          size: 13,
                          color: InkPalette.inkTeal,
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 130),
                          child: Text(
                            att.sizeLabel.isEmpty
                                ? att.fileName
                                : '${att.fileName} (${att.sizeLabel})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () => setState(
                            () => _pendingAttachments.removeAt(idx),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: InkPalette.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              _ComposerChipButton(
                icon: Icons.photo_library_outlined,
                label: '选图',
                loading: _isPickingAttachment,
                onTap: _isPickingAttachment ? null : _pickAssistantImages,
              ),
              const SizedBox(width: 8),
              _ComposerChipButton(
                icon: Icons.attach_file_rounded,
                label: '传文件',
                loading: _isPickingAttachment,
                onTap: _isPickingAttachment ? null : _pickAssistantFiles,
              ),
              const SizedBox(width: 8),
              _ComposerChipButton(
                icon: Icons.content_paste_rounded,
                label: '粘文本',
                onTap: _openPasteAttachmentSheet,
              ),
              if (_pendingAttachments.isNotEmpty) ...[
                const Spacer(),
                GestureDetector(
                  onTap: () => setState(() => _pendingAttachments.clear()),
                  child: Text(
                    '清空附件',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkMuted,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (_isPickingAttachment) ...[
            const SizedBox(height: 8),
            const InkAiLoadingBanner(
              title: '正在读取附件并提取端侧 OCR / 文档文字…',
              compact: true,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6F1E6),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFD9CFBC)),
                  ),
                  child: TextField(
                    controller: _chatInputCtrl,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendAiMessage(),
                    style: inkSerif(fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: '问账单、查账本，或直接发送附件…',
                      hintStyle: inkSerif(
                        fontSize: 12,
                        color: InkPalette.inkFaint,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _isSendingAi ? null : () => _sendAiMessage(),
                style: FilledButton.styleFrom(
                  backgroundColor: InkPalette.cinnabar,
                  foregroundColor: InkPalette.paperTop,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  minimumSize: const Size(0, 40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                child: _isSendingAi
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkAiSpinner(size: 13, strokeWidth: 2),
                          SizedBox(width: 5),
                          Text('思考中'),
                        ],
                      )
                    : Text(
                        '发送',
                        style: inkSerif(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.paperTop,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==================== Tab 1：标准 CSV / 批量截屏 ====================

  Widget _buildStandardImportTab() {
    final preview = _preview;
    final visibleItems = preview == null
        ? const <CsvImportDraftItem>[]
        : (_showDuplicates
            ? preview.items
            : preview.items.where((i) => !i.isDuplicate).toList());
    final selectedItems =
        preview?.items.where((i) => i.selected).toList() ?? const [];
    final selectedTotal = selectedItems.fold<double>(
      0,
      (sum, item) => sum + item.amount,
    );

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            scrollCacheExtent: const ScrollCacheExtent.pixels(480),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildGuideCard(),
                      const SizedBox(height: 12),
                      _buildSourceButtonsCard(),
                      if (_showPasteBox) ...[
                        const SizedBox(height: 12),
                        _buildPasteCard(),
                      ],
                      if (preview != null && preview.items.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _buildPreviewSummary(preview),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
              ),
              if (preview != null && preview.items.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, idx) => RepaintBoundary(
                        child: _buildDraftRow(visibleItems[idx]),
                      ),
                      childCount: visibleItems.length,
                      addAutomaticKeepAlives: false,
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 28)),
            ],
          ),
        ),
        if (preview != null && preview.items.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
            decoration: const BoxDecoration(
              color: InkPalette.paperCard,
              border: Border(
                top: BorderSide(color: InkPalette.paperCardBorder),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '已选 ${selectedItems.length} 笔待入账',
                        style: inkSerif(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '合计 ¥${selectedTotal.toStringAsFixed(2)}',
                        style: inkSerif(
                          fontSize: 11.5,
                          color: InkPalette.inkMuted,
                          tabular: true,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: selectedItems.isEmpty || _isImporting
                      ? null
                      : _confirmImport,
                  style: FilledButton.styleFrom(
                    backgroundColor: InkPalette.cinnabar,
                    foregroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  child: Text(
                    _isImporting
                        ? '导入中…'
                        : '确认导入 (${selectedItems.length})',
                    style: inkSerif(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.paperTop,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildGuideCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '如何导出官方 CSV 账单（离线极速解析，支持自动去重）',
            style: inkSerif(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '• 微信：我 → 服务 → 钱包 → 账单 → 常见问题 → 下载账单 → 用于个人对账（解压得到 .csv）。\n'
            '• 支付宝：我的 → 账单 → 右上角「···」→ 开具交易流水证明（自动兼容 GBK 编码不乱码）。\n'
            '• 若遇到银行 PDF、招行/浦发异形表格或聊天收款截图，推荐切到左侧「AI 识账助手」对话解析。',
            style: inkSerif(
              fontSize: 11.5,
              color: InkPalette.inkMuted,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceButtonsCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _isOcrBusy ? null : _pickScreenshotsFromPhotos,
            icon: _isOcrBusy
                ? const InkAiSpinner(size: 15, strokeWidth: 2)
                : const Icon(Icons.photo_library_outlined, size: 17),
            label: Text(
              _isOcrBusy
                  ? '正在 OCR 与 AI 解析截屏…'
                  : '相册批量截屏识账（最多 10 张）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: inkSerif(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: InkPalette.paperTop,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: InkPalette.cinnabar,
              foregroundColor: InkPalette.paperTop,
              padding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 13,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
            ),
          ),
          if (_isOcrBusy) ...[
            const SizedBox(height: 10),
            const InkAiLoadingBanner(
              title: '正在识别相册截屏并解析账单',
              subtitle: '离线 Vision OCR 与智能归类同步进行中，请稍候…',
              compact: true,
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _pickFromIosFiles,
            icon: const Icon(Icons.folder_open_rounded, size: 17),
            label: Text(
              _loadedFileName == null
                  ? '从「文件」选择微信 / 支付宝 CSV'
                  : '重选 CSV（当前：$_loadedFileName）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: inkSerif(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: InkPalette.paperTop,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: InkPalette.inkSlate,
              foregroundColor: InkPalette.paperTop,
              padding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 13,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _importFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 15),
                  label: Text(
                    '剪贴板 CSV',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: InkPalette.inkSlate,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InkPalette.inkSlate,
                    side: const BorderSide(color: Color(0xFFD5CBB8)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      setState(() => _showPasteBox = !_showPasteBox),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InkPalette.inkTeal,
                    side: BorderSide(
                      color: InkPalette.inkTeal.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  child: Text(
                    _showPasteBox ? '收起文本框' : '手动粘贴 CSV',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: InkPalette.inkTeal,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPasteCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkFormField(
            controller: _pasteCtrl,
            label: '粘贴微信 / 支付宝 / 海先生 CSV 正文',
            hint: '交易时间,交易类型,交易对方,商品,收/支,金额(元)...',
            maxLines: 5,
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: () => _parseCsvText(
              _pasteCtrl.text,
              fileName: '粘贴 CSV',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: InkPalette.inkTeal,
              foregroundColor: InkPalette.paperTop,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            child: const Text('解析并预览去重结果'),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewSummary(BillCsvImportPreview preview) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: InkPalette.inkTeal.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: InkPalette.inkTeal.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${preview.format.label} · 预览核对',
                style: inkSerif(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.inkSlate,
                ),
              ),
              const Spacer(),
              if (preview.duplicateCount > 0)
                GestureDetector(
                  onTap: () =>
                      setState(() => _showDuplicates = !_showDuplicates),
                  child: Text(
                    _showDuplicates
                        ? '隐藏重复 (${preview.duplicateCount})'
                        : '查看重复 (${preview.duplicateCount})',
                    style: inkSerif(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: InkPalette.inkTeal,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '新账单 ${preview.newCount} 笔 · 自动跳过重复 ${preview.duplicateCount} 笔 · 过滤不计收支 ${preview.skippedNeutralCount} 笔 · 过滤已关闭 ${preview.skippedClosedCount} 笔',
            style: inkSerif(
              fontSize: 11,
              color: InkPalette.inkMuted,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDraftRow(CsvImportDraftItem item) {
    final isExpense = item.type == TransactionType.expense;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
      decoration: BoxDecoration(
        color: item.isDuplicate
            ? const Color(0xFFF3EFE6)
            : const Color(0xFFFAF6EE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: item.selected
              ? InkPalette.paperCardBorder
              : InkPalette.inkRuleLight,
        ),
      ),
      child: Row(
        children: [
          Checkbox(
            value: item.selected,
            activeColor: InkPalette.inkSlate,
            visualDensity: VisualDensity.compact,
            onChanged: (v) => setState(() => item.selected = v == true),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.merchant,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: inkSerif(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: item.isDuplicate
                              ? InkPalette.inkMuted
                              : InkPalette.inkDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${isExpense ? "-" : "+"}¥${item.amount.toStringAsFixed(2)}',
                      style: inkSerif(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: item.isDuplicate
                            ? InkPalette.inkMuted
                            : (isExpense
                                ? InkPalette.inkDeep
                                : InkPalette.inkSage),
                        tabular: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: () => _pickItemCategory(item),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (isExpense
                                  ? InkPalette.inkTeal
                                  : InkPalette.inkSage)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${item.categoryName} ▾',
                          style: inkSerif(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: isExpense
                                ? InkPalette.inkTeal
                                : InkPalette.inkSage,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      '${_shortTimeFmt.format(item.occurredAt)} · ${item.paymentMethod}',
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                        tabular: true,
                      ),
                    ),
                    if (item.isDuplicate)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: InkPalette.cinnabar.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '疑似重复·${item.duplicateReason}',
                          style: inkSerif(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: InkPalette.cinnabar,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ComposerChipButton extends StatelessWidget {
  const _ComposerChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.loading = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFFF6F1E6),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFD9CFBC)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const InkAiSpinner(
                size: 13,
                strokeWidth: 1.8,
                color: InkPalette.inkTeal,
              )
            else
              Icon(icon, size: 14, color: InkPalette.inkSlate),
            const SizedBox(width: 4),
            Text(
              label,
              style: inkSerif(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: InkPalette.inkSlate,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
