import 'dart:math' as math;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';
import 'persona_portrait_card.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  String? _selectedCategoryId;
  bool _isAnnual = false;

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final selectedYear = ctrl.selectedMonth.year;
    final breakdown = _isAnnual
        ? ctrl.yearExpenseBreakdownFor(selectedYear)
        : ctrl.monthExpenseBreakdown;
    final paymentBreakdown = (_isAnnual
            ? ctrl.yearPaymentMethodBreakdownFor(selectedYear)
            : ctrl.monthPaymentMethodBreakdown)
        .entries
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final totalExpense =
        _isAnnual ? ctrl.yearExpenseFor(selectedYear) : ctrl.monthExpense;
    final refundTotal = _isAnnual
        ? ctrl.yearRefundTotalFor(selectedYear)
        : ctrl.monthRefundTotal;
    final scopedExpenseCount = (_isAnnual
            ? ctrl.yearTransactionsFor(selectedYear)
            : ctrl.monthTransactions)
        .where((t) => t.type.wireValue == 'expense')
        .length;
    final periodLabel = _isAnnual ? '$selectedYear年' : '本月';
    final topPad = MediaQuery.of(context).padding.top;

    // 切换月份/年份后如果已选中的分类不存在，自动重置为总览
    final selectedSummary = breakdown
        .where((b) => b.category.id == _selectedCategoryId)
        .firstOrNull;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, topPad + 16, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '海图 · 消费总览',
                        style: inkSerif(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.0,
                        ),
                      ),
                    ),
                    // 月度 / 年度切换胶囊
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        color: InkPalette.paperCard,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: InkPalette.paperCardBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _StatsScopeChip(
                            label: '月度',
                            selected: !_isAnnual,
                            onTap: () {
                              if (_isAnnual) {
                                setState(() {
                                  _isAnnual = false;
                                  _selectedCategoryId = null;
                                });
                              }
                            },
                          ),
                          _StatsScopeChip(
                            label: '年度',
                            selected: _isAnnual,
                            onTap: () {
                              if (!_isAnnual) {
                                setState(() {
                                  _isAnnual = true;
                                  _selectedCategoryId = null;
                                });
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: InkPalette.paperCard,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: InkPalette.paperCardBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onTap: () => ctrl.changeMonth(_isAnnual ? -12 : -1),
                            child: const Icon(
                              Icons.chevron_left_rounded,
                              size: 16,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              _isAnnual
                                  ? '$selectedYear年'
                                  : DateFormat('yyyy年M月')
                                      .format(ctrl.selectedMonth),
                              style: inkSerif(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: InkPalette.inkSlate,
                                letterSpacing: 0.8,
                                tabular: true,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => ctrl.changeMonth(_isAnnual ? 12 : 1),
                            child: const Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _isAnnual ? '全年汇总视角' : '单月明细视角',
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 128),
          sliver: SliverList.list(
            children: [
              if (breakdown.isEmpty)
                InkPaperSheet(
                  padding: const EdgeInsets.symmetric(
                    vertical: 48,
                    horizontal: 24,
                  ),
                  child: Column(
                    children: [
                      const InkIconBadge(
                        icon: Icons.donut_large_rounded,
                        color: InkPalette.inkTeal,
                        size: 48,
                        iconSize: 22,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '$periodLabel海面无波 · 暂无支出分布',
                        style: inkSerif(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '记下第一笔开销后，这里会自动绘出清晰的水墨环形图、消费画像与支付占比。',
                        textAlign: TextAlign.center,
                        style: inkSerif(
                          fontSize: 12.5,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                if (refundTotal > 0) ...[
                  _RefundOffsetBar(
                    periodLabel: periodLabel,
                    refundTotal: refundTotal,
                    offsetEnabled: ctrl.offsetRefundFromExpense,
                    onToggle: (v) => ctrl.setOffsetRefundFromExpense(v),
                  ),
                  const SizedBox(height: 12),
                ],
                InkPersonaPortraitCard(
                  controller: ctrl,
                  isAnnual: _isAnnual,
                  onToggleAnnual: (annual) {
                    if (_isAnnual != annual) {
                      setState(() {
                        _isAnnual = annual;
                        _selectedCategoryId = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                _InkDonutOverviewCard(
                  periodTitle: (ctrl.offsetRefundFromExpense && refundTotal > 0)
                      ? '$periodLabel净支出'
                      : '$periodLabel总支出',
                  totalExpense: totalExpense,
                  totalCount: scopedExpenseCount,
                  breakdown: breakdown,
                  selectedSummary: selectedSummary,
                  onSelectCategory: (catId) {
                    setState(() {
                      _selectedCategoryId =
                          _selectedCategoryId == catId ? null : catId;
                    });
                  },
                ),
                const SizedBox(height: 16),
                _InkBrushRankingCard(
                  title: _isAnnual ? '年度潮痕 · 分类排行' : '月度潮痕 · 分类排行',
                  breakdown: breakdown,
                  selectedCategoryId: selectedSummary?.category.id,
                  onSelectCategory: (catId) {
                    setState(() {
                      _selectedCategoryId =
                          _selectedCategoryId == catId ? null : catId;
                    });
                  },
                ),
                const SizedBox(height: 16),
                _InkPaymentChannelCard(
                  entries: paymentBreakdown,
                  paymentMethods: ctrl.paymentMethods,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StatsScopeChip extends StatelessWidget {
  const _StatsScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
        decoration: BoxDecoration(
          color: selected ? InkPalette.inkSlate : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Text(
          label,
          style: inkSerif(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : InkPalette.inkMuted,
          ),
        ),
      ),
    );
  }
}

/// 水墨玉璧环形图卡片：清晰分段留白 + 极细罗盘外圈刻度 + 点击分类可在环心联动高亮查看详情。
class _RefundOffsetBar extends StatelessWidget {
  const _RefundOffsetBar({
    this.periodLabel = '本月',
    required this.refundTotal,
    required this.offsetEnabled,
    required this.onToggle,
  });

  final String periodLabel;
  final double refundTotal;
  final bool offsetEnabled;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      decoration: BoxDecoration(
        color: InkPalette.paperCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: InkPalette.paperCardBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.swap_horiz_rounded,
            size: 18,
            color: InkPalette.inkTeal,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '退款冲抵支出',
                  style: inkSerif(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  offsetEnabled
                      ? '已从$periodLabel支出中冲抵退款 ¥${refundTotal.toStringAsFixed(2)}'
                      : '$periodLabel含退款 ¥${refundTotal.toStringAsFixed(2)}（当前未冲抵）',
                  style: inkSerif(
                    fontSize: 11,
                    color: InkPalette.inkMuted,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: offsetEnabled,
            activeTrackColor: InkPalette.inkSlate,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}

class _InkDonutOverviewCard extends StatelessWidget {
  const _InkDonutOverviewCard({
    this.periodTitle = '本月总支出',
    required this.totalExpense,
    required this.totalCount,
    required this.breakdown,
    required this.selectedSummary,
    required this.onSelectCategory,
  });

  final String periodTitle;
  final double totalExpense;
  final int totalCount;
  final List<CategorySummary> breakdown;
  final CategorySummary? selectedSummary;
  final ValueChanged<String> onSelectCategory;

  @override
  Widget build(BuildContext context) {
    final centerTitle = selectedSummary?.category.name ?? periodTitle;
    final centerAmount = selectedSummary != null
        ? '¥${selectedSummary!.total.toStringAsFixed(2)}'
        : '¥${totalExpense.toStringAsFixed(2)}';
    final centerSub = selectedSummary != null
        ? '${(selectedSummary!.ratio * 100).toStringAsFixed(1)}% · ${selectedSummary!.count} 笔'
        : '共 $totalCount 笔';

    return InkPaperSheet(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '支出用途分布',
                style: inkSerif(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              Text(
                selectedSummary == null ? '点图例可高亮' : '再点复原',
                style: inkSerif(fontSize: 11, color: InkPalette.inkFaint),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              SizedBox(
                width: 156,
                height: 156,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(156, 156),
                      painter: _InkJadeDonutPainter(
                        items: breakdown,
                        selectedCategoryId: selectedSummary?.category.id,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 26),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            centerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              centerAmount,
                              style: inkSerif(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: InkPalette.inkDeep,
                                tabular: true,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            centerSub,
                            style: inkSerif(
                              fontSize: 10.5,
                              color: selectedSummary != null
                                  ? InkPalette.inkTeal
                                  : InkPalette.inkFaint,
                              tabular: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: breakdown.take(6).toList().asMap().entries.map((entry) {
                    final idx = entry.key;
                    final item = entry.value;
                    final color = InkPalette.resolveCategoryColor(
                      item.category.id,
                      idx,
                      colorHex: item.category.colorHex,
                    );
                    final isSelected =
                        selectedSummary?.category.id == item.category.id;
                    return GestureDetector(
                      onTap: () => onSelectCategory(item.category.id),
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5.5,
                        ),
                        margin: const EdgeInsets.only(bottom: 3),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? color.withValues(alpha: 0.12)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item.category.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: inkSerif(
                                  fontSize: 12.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: InkPalette.inkDeep,
                                ),
                              ),
                            ),
                            Text(
                              '${(item.ratio * 100).toStringAsFixed(1)}%',
                              style: inkSerif(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: isSelected
                                    ? color
                                    : InkPalette.inkSlate,
                                tabular: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InkJadeDonutPainter extends CustomPainter {
  _InkJadeDonutPainter({
    required this.items,
    required this.selectedCategoryId,
  });

  final List<CategorySummary> items;
  final String? selectedCategoryId;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerTickRadius = size.width / 2 - 2;
    final ringRadius = size.width / 2 - 19;
    final rect = Rect.fromCircle(center: center, radius: ringRadius);

    // 外圈极细水墨罗盘刻度（增添雅致东方器物细节）
    final tickPaint = Paint()
      ..color = InkPalette.inkSlate.withValues(alpha: 0.16)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    const ticks = 48;
    for (var i = 0; i < ticks; i++) {
      final angle = (i / ticks) * 2 * math.pi;
      final isMajor = i % 12 == 0;
      final inner = outerTickRadius - (isMajor ? 5.0 : 2.5);
      canvas.drawLine(
        Offset(
          center.dx + math.cos(angle) * inner,
          center.dy + math.sin(angle) * inner,
        ),
        Offset(
          center.dx + math.cos(angle) * outerTickRadius,
          center.dy + math.sin(angle) * outerTickRadius,
        ),
        tickPaint,
      );
    }

    // 环形底轨道
    canvas.drawCircle(
      center,
      ringRadius,
      Paint()
        ..color = InkPalette.paperInput
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18,
    );

    var startAngle = -math.pi / 2;
    final gap = items.length > 1 ? 0.045 : 0.0;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final color = InkPalette.resolveCategoryColor(
        item.category.id,
        i,
        colorHex: item.category.colorHex,
      );
      final isSelected = selectedCategoryId == item.category.id;
      final isDimmed = selectedCategoryId != null && !isSelected;

      final fullSweep = item.ratio * 2 * math.pi;
      final sweep = math.max(0.02, fullSweep - gap);

      final paint = Paint()
        ..color = isDimmed ? color.withValues(alpha: 0.30) : color
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? 22 : 18
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(rect, startAngle + gap / 2, sweep, false, paint);
      startAngle += fullSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _InkJadeDonutPainter oldDelegate) =>
      oldDelegate.items != items ||
      oldDelegate.selectedCategoryId != selectedCategoryId;
}

class _InkBrushRankingCard extends StatelessWidget {
  const _InkBrushRankingCard({
    this.title = '月度潮痕 · 分类排行',
    required this.breakdown,
    required this.selectedCategoryId,
    required this.onSelectCategory,
  });

  final String title;
  final List<CategorySummary> breakdown;
  final String? selectedCategoryId;
  final ValueChanged<String> onSelectCategory;

  @override
  Widget build(BuildContext context) {
    return InkPaperSheet(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: inkSerif(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              Text(
                '${breakdown.length} 类',
                style: inkSerif(fontSize: 11.5, color: InkPalette.inkFaint),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...breakdown.asMap().entries.map((entry) {
            final idx = entry.key;
            final item = entry.value;
            final color = InkPalette.resolveCategoryColor(
              item.category.id,
              idx,
              colorHex: item.category.colorHex,
            );
            final isSelected = selectedCategoryId == item.category.id;
            return GestureDetector(
              onTap: () => onSelectCategory(item.category.id),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: idx > 0
                      ? const Border(
                          top: BorderSide(color: InkPalette.inkRuleLight),
                        )
                      : null,
                ),
                child: Row(
                  children: [
                    InkIconBadge(
                      icon: InkPalette.categoryIcon(
                        item.category.id,
                        iconKey: item.category.iconKey,
                      ),
                      color: color,
                      size: 36,
                      iconSize: 17,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                item.category.name,
                                style: inkSerif(
                                  fontSize: 14,
                                  fontWeight: isSelected
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${item.count} 笔 · ${(item.ratio * 100).toStringAsFixed(1)}%',
                                style: inkSerif(
                                  fontSize: 11.5,
                                  color: InkPalette.inkFaint,
                                  tabular: true,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '¥${item.total.toStringAsFixed(2)}',
                                style: inkSerif(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: isSelected
                                      ? color
                                      : InkPalette.inkDeep,
                                  tabular: true,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: item.ratio.clamp(0.0, 1.0),
                              minHeight: 5,
                              backgroundColor: InkPalette.paperInput,
                              valueColor: AlwaysStoppedAnimation<Color>(color),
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
    );
  }
}

class _InkPaymentChannelCard extends StatelessWidget {
  const _InkPaymentChannelCard({
    required this.entries,
    this.paymentMethods = const [],
  });

  final List<MapEntry<String, double>> entries;
  final List<PaymentMethodItem> paymentMethods;

  @override
  Widget build(BuildContext context) {
    final rawChannelTotal = entries.fold(0.0, (sum, e) => sum + e.value);
    return InkPaperSheet(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '支付脉络 · 渠道占比',
            style: inkSerif(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          ...entries.asMap().entries.map((entry) {
            final idx = entry.key;
            final item = entry.value;
            final pct =
                rawChannelTotal > 0 ? (item.value / rawChannelTotal) * 100 : 0.0;
            final color =
                InkPalette.islandColors[idx % InkPalette.islandColors.length];
            final matchedMethod = paymentMethods
                .where((m) => m.name == item.key)
                .firstOrNull;
            return Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: BoxDecoration(
                border: idx > 0
                    ? const Border(
                        top: BorderSide(color: InkPalette.inkRuleLight),
                      )
                    : null,
              ),
              child: Row(
                children: [
                  InkIconBadge(
                    icon: InkPalette.paymentMethodIcon(
                      item.key,
                      iconKey: matchedMethod?.iconKey,
                    ),
                    color: color,
                    size: 34,
                    iconSize: 16,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      item.key,
                      style: inkSerif(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: InkPalette.inkDeep,
                      ),
                    ),
                  ),
                  Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: inkSerif(
                      fontSize: 12,
                      color: InkPalette.inkFaint,
                      tabular: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '¥${item.value.toStringAsFixed(2)}',
                    style: inkSerif(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
