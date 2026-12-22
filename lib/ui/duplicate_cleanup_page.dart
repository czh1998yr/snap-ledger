import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../services/transaction_deduplicator.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

/// 独立「重复账单扫描与一键合并去重」页面：
/// 按交易单号、同商户同金额（2小时内/跨渠道同日）、紧密时间窗自动归组，
/// 默认保留信息最完整的主项并补全互补字段（单号/银行卡/附注），安全清理冗余副本并同步云端墓碑。
class DuplicateCleanupPage extends StatefulWidget {
  const DuplicateCleanupPage({
    super.key,
    required this.controller,
    this.periodMode = AiReviewPeriodMode.all,
    this.anchorMonth,
    this.anchorYear,
    this.customStart,
    this.customEnd,
  });

  final LedgerController controller;
  final AiReviewPeriodMode periodMode;
  final DateTime? anchorMonth;
  final int? anchorYear;
  final DateTime? customStart;
  final DateTime? customEnd;

  @override
  State<DuplicateCleanupPage> createState() => _DuplicateCleanupPageState();
}

class _DuplicateCleanupPageState extends State<DuplicateCleanupPage> {
  final Set<String> _deselectedGroupIds = <String>{};
  List<DuplicateVerdictPair> _aiVerifiedPairs = const [];
  bool _merging = false;
  bool _aiScanning = false;
  bool _aiScanCompleted = false;
  DateTime _lastScannedAt = DateTime.now();
  int _totalCleanedThisSession = 0;

  List<TransactionRecord> _scopedTransactions() {
    return widget.controller.duplicateScanTransactions(
      periodMode: widget.periodMode,
      anchorMonth: widget.anchorMonth,
      anchorYear: widget.anchorYear,
      customStart: widget.customStart,
      customEnd: widget.customEnd,
    );
  }

  List<DuplicateGroup> _scanGroups() {
    return widget.controller.findDuplicateGroups(
      periodMode: widget.periodMode,
      anchorMonth: widget.anchorMonth,
      anchorYear: widget.anchorYear,
      customStart: widget.customStart,
      customEnd: widget.customEnd,
      extraVerifiedPairs: _aiVerifiedPairs,
    );
  }

  void _runManualLocalScan() {
    if (_merging || _aiScanning) return;
    final scannedCount = _scopedTransactions().length;
    final groups = _scanGroups();
    final totalDups =
        groups.fold<int>(0, (sum, g) => sum + g.duplicates.length);
    setState(() {
      _lastScannedAt = DateTime.now();
      _deselectedGroupIds.removeWhere(
        (id) => !groups.any((g) => g.id == id),
      );
    });
    showInkToast(
      context,
      groups.isEmpty
          ? '已完成扫描：排查 $scannedCount 笔账单，未发现重复'
          : '已完成扫描：排查 $scannedCount 笔，发现 ${groups.length} 组共 $totalDups 笔重复',
    );
  }

  Future<void> _runAiDeepScan() async {
    if (_merging || _aiScanning) return;
    if (!widget.controller.aiConfig.isReady) {
      showInkToast(context, '请先在「器用 → AI 识文设置」启用并配置 AI 接口');
      return;
    }
    setState(() => _aiScanning = true);
    try {
      final res = await widget.controller.scanDuplicateGroupsWithAi(
        periodMode: widget.periodMode,
        anchorMonth: widget.anchorMonth,
        anchorYear: widget.anchorYear,
        customStart: widget.customStart,
        customEnd: widget.customEnd,
        useAi: true,
      );
      if (!mounted) return;
      final totalDups =
          res.groups.fold<int>(0, (sum, g) => sum + g.duplicates.length);
      setState(() {
        _aiScanning = false;
        _aiScanCompleted = true;
        _aiVerifiedPairs = res.extraVerifiedPairs;
        _lastScannedAt = DateTime.now();
        _deselectedGroupIds.removeWhere(
          (id) => !res.groups.any((g) => g.id == id),
        );
      });
      if (!res.aiSucceeded) {
        showInkToast(
          context,
          'AI 接口暂不可用，已切换本地跨渠道兜底核查（发现 ${res.groups.length} 组）',
        );
      } else if (res.ambiguousPairCount == 0 && res.groups.isEmpty) {
        showInkToast(
          context,
          'AI 深度扫描完成：排查 ${res.scannedCount} 笔账单，无跨渠道疑似重复',
        );
      } else if (res.groups.isEmpty) {
        showInkToast(
          context,
          'AI 深度扫描完成：已复核 ${res.ambiguousPairCount} 组疑似对，均非重复账单',
        );
      } else {
        showInkToast(
          context,
          'AI 深度扫描完成：发现 ${res.groups.length} 组共 $totalDups 笔可清理重复',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _aiScanning = false);
      showInkToast(context, 'AI 深度扫描失败：$e', isError: true);
    }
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

  Future<void> _mergeSelected(List<DuplicateGroup> selected) async {
    if (_merging || selected.isEmpty) return;
    final totalDups =
        selected.fold<int>(0, (sum, g) => sum + g.duplicates.length);
    final confirmed = await showInkConfirmSheet(
      context: context,
      title: '确认合并并清理 $totalDups 笔重复账单？',
      message:
          '将保留每组信息最完整的主账单（自动补齐交易单号、银行卡渠道与备注），并移除其余 $totalDups 笔重复副本，同时同步 WebDAV 删除标记避免回流。',
      confirmLabel: '确认去重',
      cancelLabel: '再看看',
    );
    if (!confirmed || !mounted) return;

    setState(() => _merging = true);
    try {
      final res = await widget.controller.mergeDuplicateGroups(selected);
      if (!mounted) return;
      setState(() {
        _merging = false;
        _deselectedGroupIds.clear();
        _totalCleanedThisSession += res.removedCount;
      });
      showInkToast(
        context,
        '已合并 ${res.groupsMerged} 组，清理 ${res.removedCount} 笔重复账单',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _merging = false);
      showInkToast(context, '去重失败：$e', isError: true);
    }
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
              final scopedCount = _scopedTransactions().length;
              final groups = _scanGroups();
              final selectedGroups = groups
                  .where((g) => !_deselectedGroupIds.contains(g.id))
                  .toList();
              final totalDupCount = groups.fold<int>(
                0,
                (sum, g) => sum + g.duplicates.length,
              );
              final selectedDupCount = selectedGroups.fold<int>(
                0,
                (sum, g) => sum + g.duplicates.length,
              );
              final allSelected = groups.isNotEmpty &&
                  selectedGroups.length == groups.length;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(scopedCount: scopedCount),
                  Container(height: 1, color: InkPalette.inkRuleLight),
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                          sliver: SliverToBoxAdapter(
                            child: _buildScanControlCard(
                              scopedCount: scopedCount,
                              groups: groups,
                              totalDupCount: totalDupCount,
                              allSelected: allSelected,
                            ),
                          ),
                        ),
                        if (groups.isEmpty)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
                            sliver: SliverToBoxAdapter(
                              child: InkPaperSheet(
                                radius: 22,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 38,
                                ),
                                child: Column(
                                  children: [
                                    const InkIconBadge(
                                      icon: Icons.verified_rounded,
                                      color: InkPalette.inkSage,
                                      size: 48,
                                      iconSize: 22,
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      _totalCleanedThisSession > 0
                                          ? '账卷已清澄 · 本次共清理 $_totalCleanedThisSession 笔重复'
                                          : '账卷整洁 · 未发现重复账单',
                                      textAlign: TextAlign.center,
                                      style: inkSerif(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: InkPalette.inkSlate,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '已按「单号 + 店家 + 金额 + 时间窗」完成 $scopedCount 笔排查（不同官方交易单号默认不判重复）。如需深查跨渠道写法差异，可点击上方「AI 深度判重」。',
                                      textAlign: TextAlign.center,
                                      style: inkSerif(
                                        fontSize: 12,
                                        color: InkPalette.inkMuted,
                                        height: 1.6,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              18,
                              2,
                              18,
                              28,
                            ),
                            sliver: SliverList.separated(
                              itemCount: groups.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, idx) =>
                                  _buildGroupCard(groups[idx]),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (groups.isNotEmpty)
                    _buildBottomBar(
                      selectedGroups: selectedGroups,
                      selectedDupCount: selectedDupCount,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({required int scopedCount}) {
    final scanTime = DateFormat('HH:mm:ss').format(_lastScannedAt);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 10),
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
                  '重复账单清理',
                  style: inkSerif(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                Text(
                  _aiScanning
                      ? '正在调用 AI 深度核查跨渠道疑似重复…'
                      : '已扫描 $scopedCount 笔 · ${_aiScanCompleted ? "含 AI 深度判重" : "本地规则"} · $scanTime',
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
            tooltip: '重新扫描',
            onPressed: (_merging || _aiScanning) ? null : _runManualLocalScan,
            icon: _aiScanning
                ? const InkAiSpinner(size: 16, strokeWidth: 1.8)
                : const Icon(
                    Icons.refresh_rounded,
                    size: 20,
                    color: InkPalette.inkSlate,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildScanControlCard({
    required int scopedCount,
    required List<DuplicateGroup> groups,
    required int totalDupCount,
    required bool allSelected,
  }) {
    final aiReady = widget.controller.aiConfig.isReady;
    return InkPaperSheet(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkIconBadge(
                icon: groups.isEmpty
                    ? Icons.manage_search_rounded
                    : Icons.filter_none_rounded,
                color: groups.isEmpty ? InkPalette.inkTeal : InkPalette.cinnabar,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _aiScanning
                          ? '正在深度扫描 $scopedCount 笔账单…'
                          : (groups.isEmpty
                              ? '已扫描 $scopedCount 笔账单 · 暂未发现重复'
                              : '扫描到 ${groups.length} 组 · 共 $totalDupCount 笔可清理重复'),
                      style: inkSerif(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkSlate,
                        tabular: true,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      groups.isEmpty
                          ? '打开页面即自动排查，也可随时手动重扫或启用 AI 深度判重'
                          : '默认保留最完整项并补齐单号与银行卡，不同官方单号绝不误删',
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (groups.isNotEmpty) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () {
                    setState(() {
                      if (allSelected) {
                        _deselectedGroupIds.addAll(
                          groups.map((e) => e.id),
                        );
                      } else {
                        _deselectedGroupIds.clear();
                      }
                    });
                  },
                  child: Text(
                    allSelected ? '全不选' : '全选',
                    style: inkSerif(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkTeal,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      (_merging || _aiScanning) ? null : _runManualLocalScan,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InkPalette.inkSlate,
                    side: const BorderSide(color: InkPalette.paperCardBorder),
                    backgroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.radar_rounded, size: 15),
                  label: Text(
                    '手动扫描',
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkSlate,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: (_merging || _aiScanning) ? null : _runAiDeepScan,
                  style: FilledButton.styleFrom(
                    backgroundColor: aiReady
                        ? InkPalette.inkSlate
                        : InkPalette.inkFaint.withValues(alpha: 0.45),
                    foregroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _aiScanning
                      ? const InkAiSpinner(size: 14, strokeWidth: 1.8)
                      : const Icon(Icons.auto_awesome_rounded, size: 15),
                  label: Text(
                    _aiScanning ? 'AI 判重中…' : 'AI 深度判重',
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.paperTop,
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

  Widget _buildGroupCard(DuplicateGroup group) {
    final checked = !_deselectedGroupIds.contains(group.id);
    final keeper = group.mergedKeeper;
    final isExpense = keeper.type == TransactionType.expense;

    return GestureDetector(
      onTap: () {
        setState(() {
          if (checked) {
            _deselectedGroupIds.add(group.id);
          } else {
            _deselectedGroupIds.remove(group.id);
          }
        });
      },
      child: InkPaperSheet(
        radius: 18,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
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
                          : InkPalette.inkFaint.withValues(alpha: 0.65),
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
                const SizedBox(width: 9),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: group.highConfidence
                        ? InkPalette.inkTeal.withValues(alpha: 0.12)
                        : InkPalette.ochre.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    group.reason,
                    style: inkSerif(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: group.highConfidence
                          ? InkPalette.inkTeal
                          : InkPalette.ochre,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '${isExpense ? "-" : "+"}¥${keeper.amount.toStringAsFixed(2)}',
                  style: inkSerif(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: isExpense ? InkPalette.cinnabar : InkPalette.inkSage,
                    tabular: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: InkPalette.inkSage.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: InkPalette.inkSage.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: InkPalette.inkSage,
                      borderRadius: BorderRadius.circular(6),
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
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          keeper.merchant,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: inkSerif(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.inkDeep,
                          ),
                        ),
                        Text(
                          '${DateFormat('yyyy-MM-dd HH:mm').format(keeper.createdAt)} · ${keeper.categoryName} · ${keeper.paymentMethod} · ${_sourceLabel(keeper.source)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: inkSerif(
                            fontSize: 10.5,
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
            const SizedBox(height: 6),
            ...group.duplicates.map((dup) {
              final gapMin = dup.createdAt
                  .difference(group.keeper.createdAt)
                  .abs()
                  .inMinutes;
              final gapLabel = gapMin == 0 ? '同分钟' : '相差 $gapMin 分钟';
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F2E8),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: InkPalette.cinnabar.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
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
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dup.merchant,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: inkSerif(
                                fontSize: 12,
                                color: InkPalette.inkMuted,
                              ),
                            ),
                            Text(
                              '${DateFormat('yyyy-MM-dd HH:mm').format(dup.createdAt)} · $gapLabel · ${dup.categoryName} · ${_sourceLabel(dup.source)}',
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
  }

  Widget _buildBottomBar({
    required List<DuplicateGroup> selectedGroups,
    required int selectedDupCount,
  }) {
    final bottomSafe = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(18, 12, 18, bottomSafe > 0 ? bottomSafe + 8 : 16),
      decoration: BoxDecoration(
        color: InkPalette.paperTop.withValues(alpha: 0.96),
        border: const Border(
          top: BorderSide(color: InkPalette.inkRuleLight),
        ),
      ),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: (_merging || selectedDupCount == 0)
              ? null
              : () => _mergeSelected(selectedGroups),
          style: FilledButton.styleFrom(
            backgroundColor: InkPalette.cinnabar,
            foregroundColor: InkPalette.paperTop,
            disabledBackgroundColor:
                InkPalette.inkFaint.withValues(alpha: 0.35),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          icon: _merging
              ? const InkAiSpinner(size: 15, strokeWidth: 2)
              : const Icon(Icons.cleaning_services_rounded, size: 17),
          label: Text(
            _merging
                ? '正在合并去重…'
                : '一键合并清理 $selectedDupCount 笔重复账单',
            style: inkSerif(
              fontSize: 14.5,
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
