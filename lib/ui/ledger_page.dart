import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'add_edit_sheet.dart';
import 'ink_theme.dart';

class LedgerPage extends StatefulWidget {
  const LedgerPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  final ValueNotifier<String?> _openSwipeTxId = ValueNotifier<String?>(null);

  @override
  void dispose() {
    _searchCtrl.dispose();
    _openSwipeTxId.dispose();
    super.dispose();
  }

  Future<void> _openEditor({
    TransactionRecord? existing,
    bool openSmartPaste = false,
  }) async {
    final saved = await showModalBottomSheet<TransactionRecord>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEditTransactionSheet(
        controller: widget.controller,
        existing: existing,
        openSmartPasteInitially: openSmartPaste,
      ),
    );
    if (!mounted || saved == null) return;
    final selected = widget.controller.selectedMonth;
    if (saved.createdAt.year != selected.year ||
        saved.createdAt.month != selected.month) {
      final targetLabel = DateFormat('yyyy年M月').format(saved.createdAt);
      showInkToast(
        context,
        '已记入 $targetLabel 账卷',
        actionLabel: '前往查看',
        onAction: () => widget.controller.selectMonth(saved.createdAt),
      );
    }
  }

  Future<void> _handleSync() async {
    final ctrl = widget.controller;
    if (ctrl.cloudConfig.isReady) {
      try {
        final msg = await ctrl.syncWithCloud();
        if (!mounted) return;
        showInkToast(context, msg);
      } catch (e) {
        if (!mounted) return;
        showInkToast(context, '云潮同步失败：$e', isError: true);
      }
    } else {
      await ctrl.reloadFromDisk();
      if (!mounted) return;
      showInkToast(
        context,
        '已刷新本地账卷',
        duration: const Duration(milliseconds: 1400),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final txs = ctrl.monthTransactions;
    final grouped = _groupByDay(txs);
    final topPad = MediaQuery.of(context).padding.top;

    return RefreshIndicator(
      color: InkPalette.inkSlate,
      backgroundColor: InkPalette.paperCard,
      onRefresh: _handleSync,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // 1. 顶部水墨款识栏（草书朱砂「海」印 + 海先生记账本 + 月份微调）
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, topPad + 14, 16, 4),
              child: _searching ? _buildSearchHeader(ctrl) : _buildBrandHeader(ctrl),
            ),
          ),

          // 2. 无框水墨潮汐主视觉（支出大字 + 余潮/入账 + 呼吸起伏的双层水墨海浪）
          SliverToBoxAdapter(
            child: _TidalHeroCanvas(controller: ctrl),
          ),

          // 3. 宣纸细线快速识文入口
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: _QuickSmartStrip(
                aiReady: ctrl.aiConfig.isReady,
                onTap: () => _openEditor(openSmartPaste: true),
              ),
            ),
          ),

          // 4. 古籍诗笺式无框每日流水
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 126),
            sliver: txs.isEmpty
                ? SliverToBoxAdapter(
                    child: _EmptyInkScroll(
                      hasQuery: ctrl.searchQuery.isNotEmpty,
                      onSmartPaste: () => _openEditor(openSmartPaste: true),
                      onSeedDemo: ctrl.seedDemoData,
                      onAddManual: () => _openEditor(),
                    ),
                  )
                : SliverList.list(
                    children: grouped.entries.map((entry) {
                      return _InkDayChronicle(
                        records: entry.value,
                        controller: ctrl,
                        openSwipeTxId: _openSwipeTxId,
                        onTapRecord: (tx) => _openEditor(existing: tx),
                        onDeleteRecord: (tx) async {
                          await ctrl.deleteTransaction(tx.id);
                          if (!context.mounted) return;
                          showInkToast(
                            context,
                            '已抹去「${tx.merchant}」',
                            actionLabel: '复原',
                            onAction: () => ctrl.addOrUpdateTransaction(tx),
                          );
                        },
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrandHeader(LedgerController ctrl) {
    final monthStr = DateFormat('yyyy · M月').format(ctrl.selectedMonth);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const MrHaiSignatureWidget(
                    height: 30,
                    color: InkPalette.inkDeep,
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 1,
                    height: 12,
                    color: InkPalette.cinnabar.withValues(alpha: 0.45),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '记账本',
                    style: inkSerif(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.cinnabar,
                      letterSpacing: 1.8,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  GestureDetector(
                    onTap: () => ctrl.changeMonth(-1),
                    child: const Padding(
                      padding: EdgeInsets.only(right: 6, top: 2, bottom: 2),
                      child: Icon(
                        Icons.chevron_left_rounded,
                        size: 16,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ),
                  Text(
                    monthStr,
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkMuted,
                      letterSpacing: 1.4,
                      tabular: true,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => ctrl.changeMonth(1),
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6, top: 2, bottom: 2),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '寻账',
          onPressed: () => setState(() => _searching = true),
          icon: const Icon(
            Icons.search_rounded,
            size: 20,
            color: InkPalette.inkSlate,
          ),
        ),
        IconButton(
          tooltip: ctrl.cloudConfig.isReady ? '同步 WebDAV 云卷' : '刷新本地账卷',
          onPressed: ctrl.isSyncing ? null : _handleSync,
          icon: ctrl.isSyncing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: InkPalette.inkSlate,
                  ),
                )
              : Icon(
                  ctrl.cloudConfig.isReady
                      ? Icons.cloud_sync_outlined
                      : Icons.refresh_rounded,
                  size: 20,
                  color: InkPalette.inkSlate,
                ),
        ),
      ],
    );
  }

  Widget _buildSearchHeader(LedgerController ctrl) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      decoration: BoxDecoration(
        color: InkPalette.paperInput,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, size: 18, color: InkPalette.inkMuted),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              autofocus: true,
              onChanged: ctrl.setSearchQuery,
              style: inkSerif(fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜索商户、用途、支付方式或备注…',
                hintStyle: inkSerif(fontSize: 13, color: InkPalette.inkFaint),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          IconButton(
            onPressed: () {
              setState(() {
                _searching = false;
                _searchCtrl.clear();
                ctrl.setSearchQuery('');
              });
            },
            icon: const Icon(Icons.close_rounded,
                size: 18, color: InkPalette.inkMuted),
          ),
        ],
      ),
    );
  }

  Map<String, List<TransactionRecord>> _groupByDay(
    List<TransactionRecord> records,
  ) {
    final map = <String, List<TransactionRecord>>{};
    final fmt = DateFormat('yyyy-MM-dd');
    for (final tx in records) {
      final key = fmt.format(tx.createdAt);
      map.putIfAbsent(key, () => []).add(tx);
    }
    return map;
  }
}

class _TidalHeroCanvas extends StatelessWidget {
  const _TidalHeroCanvas({required this.controller});

  final LedgerController controller;

  @override
  Widget build(BuildContext context) {
    final expense = controller.monthExpense;
    final parts = expense.toStringAsFixed(2).split('.');
    final intPart = NumberFormat('#,##0').format(int.parse(parts[0]));
    final decPart = parts[1];
    final pct = (controller.budgetUsageRatio * 100).round();
    final isOver = controller.monthRemainingBudget < 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '本月出纳 · 潮位 $pct%',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: isOver ? InkPalette.cinnabar : InkPalette.inkMuted,
                      letterSpacing: 2.2,
                    ),
                  ),
                  const Spacer(),
                  if (controller.cloudConfig.isReady)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: InkPalette.paperCard.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: controller.lastSyncError != null
                              ? InkPalette.cinnabar.withValues(alpha: 0.35)
                              : InkPalette.inkTeal.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        controller.isSyncing
                            ? '云潮同步中…'
                            : (controller.lastSyncError != null
                                ? '云潮待续'
                                : '云潮已合'),
                        style: inkSerif(
                          fontSize: 10.5,
                          color: controller.lastSyncError != null
                              ? InkPalette.cinnabar
                              : InkPalette.inkTeal,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: '¥ ',
                      style: inkSerif(
                        fontSize: 22,
                        fontWeight: FontWeight.w400,
                        color: InkPalette.inkFaint,
                      ),
                    ),
                    TextSpan(
                      text: intPart,
                      style: inkSerif(
                        fontSize: 40,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkDeep,
                        letterSpacing: -0.5,
                        tabular: true,
                      ),
                    ),
                    TextSpan(
                      text: '.$decPart',
                      style: inkSerif(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        color: InkPalette.inkFaint,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _TideMetric(
                    label: isOver ? '溢潮' : '余潮',
                    value:
                        '¥${controller.monthRemainingBudget.abs().toStringAsFixed(2)}',
                    valueColor: isOver
                        ? InkPalette.cinnabar
                        : InkPalette.inkSlate,
                  ),
                  _TideMetric(
                    label: '入账',
                    value: '+¥${controller.monthIncome.toStringAsFixed(0)}',
                    valueColor: InkPalette.inkSage,
                  ),
                  _TideMetric(
                    label: '笔数',
                    value: '${controller.monthTransactions.length} 笔',
                    valueColor: InkPalette.inkMuted,
                  ),
                ],
              ),
            ],
          ),
        ),
        TidalInkWaveWidget(
          budgetRatio: controller.budgetUsageRatio,
          height: 78,
        ),
      ],
    );
  }
}

class _TideMetric extends StatelessWidget {
  const _TideMetric({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label ',
          style: inkSerif(fontSize: 12, color: InkPalette.inkFaint),
        ),
        Text(
          value,
          style: inkSerif(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: valueColor,
            tabular: true,
          ),
        ),
      ],
    );
  }
}

class _QuickSmartStrip extends StatelessWidget {
  const _QuickSmartStrip({required this.aiReady, required this.onTap});

  final bool aiReady;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: InkPaperSheet(
        radius: 16,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            InkIconBadge(
              icon: Icons.auto_awesome_outlined,
              color: aiReady ? InkPalette.cinnabar : InkPalette.inkTeal,
              size: 32,
              iconSize: 16,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '拾屏识文 · 粘贴支付文字测试',
                    style: inkSerif(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkDeep,
                    ),
                  ),
                  Text(
                    aiReady ? '已启 AI 灵犀解析 + 离线规则兜底' : '当前使用离线规则引擎 · 可在器用开启 AI',
                    style: inkSerif(
                      fontSize: 11,
                      color: InkPalette.inkFaint,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: InkPalette.inkFaint,
            ),
          ],
        ),
      ),
    );
  }
}

class _InkDayChronicle extends StatelessWidget {
  const _InkDayChronicle({
    required this.records,
    required this.controller,
    required this.openSwipeTxId,
    required this.onTapRecord,
    required this.onDeleteRecord,
  });

  final List<TransactionRecord> records;
  final LedgerController controller;
  final ValueNotifier<String?> openSwipeTxId;
  final ValueChanged<TransactionRecord> onTapRecord;
  final ValueChanged<TransactionRecord> onDeleteRecord;

  @override
  Widget build(BuildContext context) {
    final dayDate = records.first.createdAt;
    final dayExpense = records
        .where((r) => r.type == TransactionType.expense)
        .fold(0.0, (s, r) => s + r.amount);
    final dayIncome = records
        .where((r) => r.type == TransactionType.income)
        .fold(0.0, (s, r) => s + r.amount);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkPaperSheet(
        radius: 20,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(19),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 宣纸日笺微染顶眉：一眼清晰区分每一天
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFF7F2E7),
                  border: Border(
                    bottom: BorderSide(color: InkPalette.inkRuleLight),
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      _formatDayTitle(dayDate),
                      style: inkSerif(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkSlate,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const Spacer(),
                    if (dayIncome > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          '入 +¥${dayIncome.toStringAsFixed(2)}',
                          style: inkSerif(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: InkPalette.inkSage,
                            tabular: true,
                          ),
                        ),
                      ),
                    Text(
                      '出 ¥${dayExpense.toStringAsFixed(2)}',
                      style: inkSerif(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: InkPalette.inkMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              ...records.asMap().entries.map((entry) {
                final idx = entry.key;
                final tx = entry.value;
                final cat = controller.findCategory(
                  tx.categoryId,
                  fallbackName: tx.categoryName,
                );
                final inkColor = InkPalette.resolveCategoryColor(
                  tx.categoryId,
                  idx,
                  colorHex: cat.colorHex,
                );
                return _WeChatSwipeDeleteRow(
                  key: ValueKey(tx.id),
                  txId: tx.id,
                  openSwipeTxId: openSwipeTxId,
                  onTapContent: () => onTapRecord(tx),
                  onConfirmDelete: () => onDeleteRecord(tx),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: InkPalette.paperCard,
                      border: idx > 0
                          ? const Border(
                              top: BorderSide(
                                color: InkPalette.inkRuleLight,
                                width: 1,
                              ),
                            )
                          : null,
                    ),
                    child: Row(
                      children: [
                        InkIconBadge(
                          icon: InkPalette.categoryIcon(
                            tx.categoryId,
                            iconKey: cat.iconKey,
                          ),
                          color: inkColor,
                          size: 38,
                          iconSize: 18,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      tx.merchant,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: inkSerif(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: InkPalette.inkDeep,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  _InkSourceSeal(source: tx.source),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  tx.categoryName,
                                  tx.paymentMethod,
                                  DateFormat('HH:mm').format(tx.createdAt),
                                  if (tx.note.isNotEmpty) tx.note,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: inkSerif(
                                  fontSize: 11.5,
                                  color: InkPalette.inkFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${tx.type == TransactionType.expense ? "-" : "+"}¥${tx.amount.toStringAsFixed(2)}',
                          style: inkSerif(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: tx.type == TransactionType.expense
                                ? InkPalette.inkDeep
                                : InkPalette.inkSage,
                            tabular: true,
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
      ),
    );
  }

  String _formatDayTitle(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(date.year, date.month, date.day);
    final diff = today.difference(target).inDays;
    final datePart = DateFormat('M月d日').format(date);
    if (diff == 0) return '今日记事 · $datePart';
    if (diff == 1) return '昨日记事 · $datePart';
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return '$datePart · ${weekdays[date.weekday - 1]}';
  }
}

/// 微信风格两段式左滑删除行：
/// 1. 左滑露出右侧「删除」朱砂按钮（无遮挡弹窗）
/// 2. 首次点击「删除」原地平滑展开为「确认删除」二次确认
/// 3. 再次点击「确认删除」执行删除；点行内任意处或滑开其他行自动收回
class _WeChatSwipeDeleteRow extends StatefulWidget {
  const _WeChatSwipeDeleteRow({
    super.key,
    required this.txId,
    required this.openSwipeTxId,
    required this.onTapContent,
    required this.onConfirmDelete,
    required this.child,
  });

  final String txId;
  final ValueNotifier<String?> openSwipeTxId;
  final VoidCallback onTapContent;
  final VoidCallback onConfirmDelete;
  final Widget child;

  @override
  State<_WeChatSwipeDeleteRow> createState() => _WeChatSwipeDeleteRowState();
}

class _WeChatSwipeDeleteRowState extends State<_WeChatSwipeDeleteRow>
    with SingleTickerProviderStateMixin {
  static const double _revealWidth = 84.0;
  static const double _confirmWidth = 132.0;

  late final AnimationController _animCtrl;
  double _offset = 0.0;
  double _animStart = 0.0;
  double _animTarget = 0.0;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_animCtrl.value);
        setState(() {
          _offset = _animStart + (_animTarget - _animStart) * t;
        });
      });
    widget.openSwipeTxId.addListener(_onGlobalSwipeChanged);
  }

  @override
  void didUpdateWidget(covariant _WeChatSwipeDeleteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openSwipeTxId != widget.openSwipeTxId) {
      oldWidget.openSwipeTxId.removeListener(_onGlobalSwipeChanged);
      widget.openSwipeTxId.addListener(_onGlobalSwipeChanged);
    }
  }

  @override
  void dispose() {
    widget.openSwipeTxId.removeListener(_onGlobalSwipeChanged);
    _animCtrl.dispose();
    super.dispose();
  }

  void _onGlobalSwipeChanged() {
    if (widget.openSwipeTxId.value != widget.txId &&
        (_offset < -0.5 || _confirming)) {
      _confirming = false;
      _animateTo(0.0);
    }
  }

  void _animateTo(double target) {
    _animStart = _offset;
    _animTarget = target;
    _animCtrl
      ..stop()
      ..value = 0.0
      ..forward();
  }

  void _closeRow() {
    if (widget.openSwipeTxId.value == widget.txId) {
      widget.openSwipeTxId.value = null;
    }
    _confirming = false;
    _animateTo(0.0);
  }

  void _onDragStart(DragStartDetails details) {
    _animCtrl.stop();
    if (widget.openSwipeTxId.value != null &&
        widget.openSwipeTxId.value != widget.txId) {
      widget.openSwipeTxId.value = widget.txId;
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final maxExtent = _confirming ? _confirmWidth : _revealWidth;
    final next = (_offset + details.delta.dx).clamp(-maxExtent, 0.0);
    if (next != _offset) {
      if (next < -4 && widget.openSwipeTxId.value != widget.txId) {
        widget.openSwipeTxId.value = widget.txId;
      }
      setState(() {
        _offset = next;
        if (_offset > -_revealWidth + 6 && _confirming) {
          _confirming = false;
        }
      });
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.primaryVelocity ?? 0.0;
    if (vx < -240) {
      widget.openSwipeTxId.value = widget.txId;
      setState(() => _confirming = false);
      _animateTo(-_revealWidth);
      return;
    }
    if (vx > 240) {
      _closeRow();
      return;
    }
    final threshold = _confirming ? _confirmWidth * 0.5 : _revealWidth * 0.42;
    if (_offset < -threshold) {
      widget.openSwipeTxId.value = widget.txId;
      _animateTo(_confirming ? -_confirmWidth : -_revealWidth);
    } else {
      _closeRow();
    }
  }

  void _onTapAction() {
    if (!_confirming) {
      widget.openSwipeTxId.value = widget.txId;
      setState(() => _confirming = true);
      _animateTo(-_confirmWidth);
      return;
    }
    if (widget.openSwipeTxId.value == widget.txId) {
      widget.openSwipeTxId.value = null;
    }
    widget.onConfirmDelete();
  }

  void _onTapRow() {
    if (_offset < -1.0 || _confirming) {
      _closeRow();
      return;
    }
    if (widget.openSwipeTxId.value != null) {
      widget.openSwipeTxId.value = null;
      return;
    }
    widget.onTapContent();
  }

  @override
  Widget build(BuildContext context) {
    final revealedWidth = (-_offset).clamp(0.0, _confirmWidth);
    return ClipRect(
      child: Stack(
        children: [
          if (revealedWidth > 0.5)
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onTapAction,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: revealedWidth.clamp(0.0, _confirmWidth),
                    color: _confirming
                        ? const Color(0xFF9E2517)
                        : InkPalette.cinnabar,
                    alignment: Alignment.center,
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        child: Text(
                          _confirming ? '确认删除' : '删除',
                          key: ValueKey(_confirming),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                          style: inkSerif(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.paperTop,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onTap: _onTapRow,
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}

class _InkSourceSeal extends StatelessWidget {
  const _InkSourceSeal({required this.source});

  final TransactionSource source;

  @override
  Widget build(BuildContext context) {
    final (shortLabel, borderColor, textColor) = switch (source) {
      TransactionSource.screenshot => (
          '拾屏',
          InkPalette.inkTeal.withValues(alpha: 0.45),
          InkPalette.inkTeal,
        ),
      TransactionSource.notification => (
          '潮信',
          InkPalette.inkSage.withValues(alpha: 0.55),
          InkPalette.inkSage,
        ),
      TransactionSource.applePay => (
          '闪付',
          InkPalette.cinnabar.withValues(alpha: 0.45),
          InkPalette.cinnabar,
        ),
      TransactionSource.csvImport => (
          '汇卷',
          InkPalette.ochre.withValues(alpha: 0.55),
          InkPalette.ochre,
        ),
      TransactionSource.manual => (
          '手记',
          InkPalette.inkFaint.withValues(alpha: 0.45),
          InkPalette.inkMuted,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: borderColor, width: 0.8),
      ),
      child: Text(
        shortLabel,
        style: inkSerif(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }
}

class _EmptyInkScroll extends StatelessWidget {
  const _EmptyInkScroll({
    required this.hasQuery,
    required this.onSmartPaste,
    required this.onSeedDemo,
    required this.onAddManual,
  });

  final bool hasQuery;
  final VoidCallback onSmartPaste;
  final Future<void> Function() onSeedDemo;
  final VoidCallback onAddManual;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
      child: Column(
        children: [
          const InkIconBadge(
            icon: Icons.water_outlined,
            color: InkPalette.inkTeal,
            size: 48,
            iconSize: 22,
          ),
          const SizedBox(height: 14),
          Text(
            hasQuery ? '卷中未寻得相关账目' : '潮平纸静 · 本月尚未落墨',
            style: inkSerif(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hasQuery
                ? '不妨换一处商户、用途或支付方式再寻'
                : '装入 iPhone 后敲背面即可自动拾屏记账；此刻也可先导入几笔示例流水，一览群岛海图。',
            textAlign: TextAlign.center,
            style: inkSerif(
              fontSize: 12.5,
              color: InkPalette.inkMuted,
              height: 1.7,
            ),
          ),
          if (!hasQuery) ...[
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton(
                  onPressed: onSmartPaste,
                  style: FilledButton.styleFrom(
                    backgroundColor: InkPalette.inkSlate,
                    foregroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: Text(
                    '测试文本识别',
                    style: inkSerif(
                      fontSize: 13,
                      color: InkPalette.paperTop,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                OutlinedButton(
                  onPressed: onSeedDemo,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InkPalette.inkSlate,
                    side: const BorderSide(color: InkPalette.inkSlate),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: Text(
                    '生成示例账单',
                    style: inkSerif(
                      fontSize: 13,
                      color: InkPalette.inkSlate,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onAddManual,
                  child: Text(
                    '手动记一笔',
                    style: inkSerif(
                      fontSize: 13,
                      color: InkPalette.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
