import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../state/ledger_controller.dart';
import 'ink_theme.dart';

/// 「海境消费画像 · AI 财商人格」展示卡：
/// - 默认根据本月真实消费即时推演本地人物画像（零等待）；
/// - 一键调用已配置的 AI 大模型生成专属幽默/深度人物画像并按月缓存；
/// - 点击卡片可展开完整「水墨人物签」底栏弹层并复制分享文案。
class InkPersonaPortraitCard extends StatelessWidget {
  const InkPersonaPortraitCard({
    super.key,
    required this.controller,
    this.isAnnual = false,
    this.onToggleAnnual,
  });

  final LedgerController controller;
  final bool isAnnual;
  final ValueChanged<bool>? onToggleAnnual;

  @override
  Widget build(BuildContext context) {
    final year = controller.selectedMonth.year;
    final report = controller.personaFor(annual: isAnnual);
    final scopedTxs = isAnnual
        ? controller.yearTransactionsFor(year)
        : controller.monthTransactions;
    final hasExpenses = scopedTxs.any((t) => t.type.wireValue == 'expense');
    final isGenerating = controller.isGeneratingPersona;
    final hasNewTxs = controller.personaHasNewTransactions(annual: isAnnual);
    final palette = _PersonaVisualPalette.forArchetype(report.normalizedArchetype);

    return GestureDetector(
      onTap: () => _openDetailSheet(context),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: palette.cardGradient,
          ),
          border: Border.all(
            color: palette.accent.withValues(alpha: 0.34),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0A1419).withValues(alpha: 0.22),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(23),
          child: Stack(
            children: [
              // 顶部斜向微光与水墨海浪装饰
              Positioned(
                right: -28,
                top: -28,
                child: Container(
                  width: 132,
                  height: 132,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        palette.accent.withValues(alpha: 0.22),
                        palette.accent.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 顶部标识栏
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: palette.accent.withValues(alpha: 0.38),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                report.isAiGenerated
                                    ? Icons.auto_awesome_rounded
                                    : Icons.psychology_alt_rounded,
                                size: 12,
                                color: palette.accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                report.isAiGenerated
                                    ? (isAnnual ? 'AI 年度人物画像' : 'AI 消费人物画像')
                                    : (isAnnual ? '$year年度消费画像' : '本月消费画像'),
                                style: inkSerif(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.accent,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (hasNewTxs) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD94A38)
                                  .withValues(alpha: 0.26),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '有新账单',
                              style: inkSerif(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFFFFB2A6),
                              ),
                            ),
                          ),
                        ],
                        const Spacer(),
                        Text(
                          '展卷详情 ›',
                          style: inkSerif(
                            fontSize: 11,
                            color: const Color(0xFFD7E6EC),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // 中央人物图腾徽章 + 称号与判词
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 68,
                          height: 68,
                          child: CustomPaint(
                            painter: _PersonaMedallionPainter(
                              archetype: report.normalizedArchetype,
                              accent: palette.accent,
                              secondary: palette.secondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                report.title,
                                style: inkSerif(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFFFFF8EC),
                                  letterSpacing: 1.4,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                report.subtitle,
                                style: inkSerif(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: palette.accent,
                                ),
                              ),
                              if (report.tagline.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  '「${report.tagline}」',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: inkSerif(
                                    fontSize: 11.5,
                                    height: 1.4,
                                    color: const Color(0xFFD9E5EA),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),

                    if (report.tags.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: report.tags.take(4).map((tag) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.14),
                              ),
                            ),
                            child: Text(
                              tag,
                              style: inkSerif(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFFF3EFE6),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],

                    const SizedBox(height: 13),

                    // 四维属性紧凑条
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Row(
                        children: [
                          _MiniTraitMeter(
                            label: '克制度',
                            value: report.restraintScore,
                            color: const Color(0xFF5EE8D2),
                          ),
                          const SizedBox(width: 10),
                          _MiniTraitMeter(
                            label: '烟火气',
                            value: report.foodieScore,
                            color: const Color(0xFFF7C572),
                          ),
                          const SizedBox(width: 10),
                          _MiniTraitMeter(
                            label: '享乐值',
                            value: report.indulgenceScore,
                            color: const Color(0xFFFF8875),
                          ),
                          const SizedBox(width: 10),
                          _MiniTraitMeter(
                            label: '规律度',
                            value: report.rhythmScore,
                            color: const Color(0xFF9FB4FF),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // 底部操作条：AI 生成/重新推演按钮
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            report.isAiGenerated
                                ? 'AI 推演于 ${DateFormat('M/d HH:mm').format(report.generatedAt)}'
                                : (isAnnual
                                    ? '基于$year年全年账单推演 · 点右侧请 AI 写词'
                                    : '基于本月账单实时推演 · 点右侧请 AI 深度写词'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: inkSerif(
                              fontSize: 10.5,
                              color: const Color(0xFFB5CBD4),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: isGenerating
                                ? null
                                : () => _triggerAiGenerate(
                                      context,
                                      hasExpenses: hasExpenses,
                                    ),
                            child: Ink(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                gradient: LinearGradient(
                                  colors: isGenerating
                                      ? [
                                          const Color(0xFF425B66),
                                          const Color(0xFF334750),
                                        ]
                                      : const [
                                          Color(0xFFD94A38),
                                          Color(0xFFA82B1D),
                                        ],
                                ),
                                border: Border.all(
                                  color: const Color(0xFFFFDFB0)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isGenerating)
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: Colors.white,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isGenerating
                                        ? '推演中…'
                                        : (report.isAiGenerated
                                            ? '重新推演'
                                            : 'AI 生成画像'),
                                    style: inkSerif(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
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
        ),
      ),
    );
  }

  Future<void> _triggerAiGenerate(
    BuildContext context, {
    required bool hasExpenses,
    bool? annualOverride,
  }) async {
    final targetAnnual = annualOverride ?? isAnnual;
    if (!hasExpenses) {
      showInkToast(
        context,
        targetAnnual
            ? '${controller.selectedMonth.year}年暂无支出记录，先记几笔再来请 AI 推演吧'
            : '本月暂无支出记录，先记几笔再来请 AI 推演画像吧',
      );
      return;
    }
    if (!controller.aiConfig.hasCredentials) {
      showInkToast(context, '请先在「器用 → AI 智能解析」填好 Base URL 与 API Key');
      return;
    }
    try {
      final result = await controller.generateCurrentMonthAiPersona(
        annual: targetAnnual,
      );
      if (!context.mounted) return;
      showInkToast(
        context,
        '已生成${targetAnnual ? "年度" : "本月"} AI 人物画像：${result.title}',
      );
    } catch (e) {
      if (!context.mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      showInkToast(context, msg, isError: true);
    }
  }

  void _openDetailSheet(BuildContext context) {
    var sheetAnnual = isAnnual;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (sbCtx, setSheetState) {
            return AnimatedBuilder(
              animation: controller,
              builder: (ctx, _) {
                final year = controller.selectedMonth.year;
                final periodTitle = sheetAnnual
                    ? '$year年度'
                    : DateFormat('yyyy年M月').format(controller.selectedMonth);
                final report = controller.personaFor(annual: sheetAnnual);
                final palette =
                    _PersonaVisualPalette.forArchetype(report.normalizedArchetype);
                final isGenerating = controller.isGeneratingPersona;
                final scopedTxs = sheetAnnual
                    ? controller.yearTransactionsFor(year)
                    : controller.monthTransactions;
                final hasExpenses =
                    scopedTxs.any((t) => t.type.wireValue == 'expense');
                final bottomPad = MediaQuery.of(ctx).padding.bottom;

                return Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.86,
                  ),
                  decoration: const BoxDecoration(
                    color: InkPalette.paperTop,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                    border: Border(
                      top: BorderSide(color: InkPalette.paperCardBorder, width: 1),
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(20, 12, 20, bottomPad + 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: InkPalette.inkMuted.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 月度 / 年度快速切换胶囊
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: InkPalette.paperCard,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: InkPalette.paperCardBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _SheetPeriodChip(
                                  label: DateFormat('M月画像').format(controller.selectedMonth),
                                  selected: !sheetAnnual,
                                  onTap: () {
                                    setSheetState(() => sheetAnnual = false);
                                    onToggleAnnual?.call(false);
                                  },
                                ),
                                _SheetPeriodChip(
                                  label: '$year年度画像',
                                  selected: sheetAnnual,
                                  onTap: () {
                                    setSheetState(() => sheetAnnual = true);
                                    onToggleAnnual?.call(true);
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 深墨人物海报头部
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: palette.cardGradient,
                            ),
                            border: Border.all(
                              color: palette.accent.withValues(alpha: 0.42),
                            ),
                          ),
                          child: Column(
                            children: [
                              SizedBox(
                                width: 88,
                                height: 88,
                                child: CustomPaint(
                                  painter: _PersonaMedallionPainter(
                                    archetype: report.normalizedArchetype,
                                    accent: palette.accent,
                                    secondary: palette.secondary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                report.title,
                                textAlign: TextAlign.center,
                                style: inkSerif(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFFFFF8EC),
                                  letterSpacing: 2.0,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$periodTitle · ${report.subtitle}',
                                textAlign: TextAlign.center,
                                style: inkSerif(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: palette.accent,
                                ),
                              ),
                              if (report.tagline.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  '「${report.tagline}」',
                                  textAlign: TextAlign.center,
                                  style: inkSerif(
                                    fontSize: 13,
                                    height: 1.5,
                                    color: const Color(0xFFE4EEF2),
                                  ),
                                ),
                              ],
                              if (report.tags.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: report.tags
                                      .map(
                                        (t) => Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white
                                                .withValues(alpha: 0.10),
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.18),
                                            ),
                                          ),
                                          child: Text(
                                            t,
                                            style: inkSerif(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ],
                            ],
                          ),
                        ),

                        const SizedBox(height: 16),

                        // 人物素描正文
                        InkPaperSheet(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.menu_book_rounded,
                                    size: 16,
                                    color: InkPalette.inkSlate,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '人物素描',
                                    style: inkSerif(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    report.isAiGenerated ? 'AI 专属定制' : '本地即时推演',
                                    style: inkSerif(
                                      fontSize: 10.5,
                                      color: InkPalette.inkTeal,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                report.portraitStory,
                                style: inkSerif(
                                  fontSize: 13.5,
                                  height: 1.7,
                                  color: InkPalette.inkDeep,
                                ),
                              ),
                              const SizedBox(height: 14),
                              _FullTraitRow(
                                label: '克制度',
                                value: report.restraintScore,
                                color: InkPalette.inkTeal,
                              ),
                              const SizedBox(height: 8),
                              _FullTraitRow(
                                label: '烟火气',
                                value: report.foodieScore,
                                color: const Color(0xFFB77B3A),
                              ),
                              const SizedBox(height: 8),
                              _FullTraitRow(
                                label: '享乐值',
                                value: report.indulgenceScore,
                                color: InkPalette.cinnabar,
                              ),
                              const SizedBox(height: 8),
                              _FullTraitRow(
                                label: '规律度',
                                value: report.rhythmScore,
                                color: InkPalette.inkSlate,
                              ),
                            ],
                          ),
                        ),

                        if (report.advice.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          InkPaperSheet(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const InkIconBadge(
                                  icon: Icons.lightbulb_outline_rounded,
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
                                        sheetAnnual ? '海先生年度锦囊' : '海先生下月锦囊',
                                        style: inkSerif(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: InkPalette.inkSlate,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        report.advice,
                                        style: inkSerif(
                                          fontSize: 12.5,
                                          height: 1.55,
                                          color: InkPalette.inkDeep,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 16),

                        // 底部双按钮：复制人物签 / AI 重新推演
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  final shareText = [
                                    '【海先生记账本 · $periodTitle消费画像】',
                                    '人物称号：${report.title}（${report.subtitle}）',
                                    if (report.tagline.isNotEmpty)
                                      '判词：「${report.tagline}」',
                                    if (report.tags.isNotEmpty)
                                      '标签：${report.tags.join(' ')}',
                                    '素描：${report.portraitStory}',
                                    if (report.advice.isNotEmpty)
                                      '锦囊：${report.advice}',
                                  ].join('\n');
                                  await Clipboard.setData(
                                    ClipboardData(text: shareText),
                                  );
                                  if (!ctx.mounted) return;
                                  showInkToast(ctx, '已复制$periodTitle消费人物签文案');
                                },
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: Text(
                                  '复制人物签',
                                  style: inkSerif(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: InkPalette.inkDeep,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  side: const BorderSide(
                                    color: InkPalette.paperCardBorder,
                                    width: 1.2,
                                  ),
                                  backgroundColor: InkPalette.paperCard,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: isGenerating
                                    ? null
                                    : () => _triggerAiGenerate(
                                          ctx,
                                          hasExpenses: hasExpenses,
                                          annualOverride: sheetAnnual,
                                        ),
                                icon: isGenerating
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.auto_awesome_rounded,
                                        size: 16,
                                      ),
                                label: Text(
                                  isGenerating
                                      ? 'AI 推演中…'
                                      : (report.isAiGenerated
                                          ? 'AI 重新推演'
                                          : 'AI 深度生成'),
                                  style: inkSerif(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  backgroundColor: InkPalette.cinnabar,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _SheetPeriodChip extends StatelessWidget {
  const _SheetPeriodChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? InkPalette.inkSlate : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: inkSerif(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : InkPalette.inkMuted,
          ),
        ),
      ),
    );
  }
}

class _MiniTraitMeter extends StatelessWidget {
  const _MiniTraitMeter({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ratio = (value.clamp(0, 100)) / 100.0;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                label,
                style: inkSerif(
                  fontSize: 9.5,
                  color: const Color(0xFFC7DAE1),
                ),
              ),
              const Spacer(),
              Text(
                '$value',
                style: inkSerif(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  tabular: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 4,
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullTraitRow extends StatelessWidget {
  const _FullTraitRow({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: InkPalette.inkMuted,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (value.clamp(0, 100)) / 100.0,
              minHeight: 6,
              backgroundColor: InkPalette.paperCardBorder.withValues(alpha: 0.5),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 28,
          child: Text(
            '$value',
            textAlign: TextAlign.right,
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkDeep,
              tabular: true,
            ),
          ),
        ),
      ],
    );
  }
}

class _PersonaVisualPalette {
  const _PersonaVisualPalette({
    required this.cardGradient,
    required this.accent,
    required this.secondary,
  });

  final List<Color> cardGradient;
  final Color accent;
  final Color secondary;

  static _PersonaVisualPalette forArchetype(String archetype) {
    switch (archetype) {
      case 'moonlight':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF1A1423), Color(0xFF2E1A2A), Color(0xFF14111E)],
          accent: Color(0xFFFF8C76),
          secondary: Color(0xFFF6D28B),
        );
      case 'coffee':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF1B1917), Color(0xFF33261E), Color(0xFF161412)],
          accent: Color(0xFFF2C88A),
          secondary: Color(0xFF7FD4C0),
        );
      case 'foodie':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF211615), Color(0xFF3A211C), Color(0xFF171110)],
          accent: Color(0xFFFFB870),
          secondary: Color(0xFFFF7A66),
        );
      case 'minimalist':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF0E2326), Color(0xFF173A3E), Color(0xFF0A1A1D)],
          accent: Color(0xFF6EEBD4),
          secondary: Color(0xFFEAD49A),
        );
      case 'shopaholic':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF141B2D), Color(0xFF232C4A), Color(0xFF101524)],
          accent: Color(0xFFA7B8FF),
          secondary: Color(0xFFFFA585),
        );
      case 'traveler':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF0D202C), Color(0xFF173B4E), Color(0xFF0A1923)],
          accent: Color(0xFF7CE8FF),
          secondary: Color(0xFFF4D18C),
        );
      case 'nightowl':
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF0E1424), Color(0xFF1B2440), Color(0xFF0A0E1A)],
          accent: Color(0xFFF6DE8A),
          secondary: Color(0xFF8AA8FF),
        );
      default:
        return const _PersonaVisualPalette(
          cardGradient: [Color(0xFF0F2027), Color(0xFF1B3641), Color(0xFF0C1A20)],
          accent: Color(0xFF66E4D2),
          secondary: Color(0xFFF0CF89),
        );
    }
  }
}

/// 8 款专属东方水墨矢量图腾徽章（高对比度、无外部图片依赖）。
class _PersonaMedallionPainter extends CustomPainter {
  const _PersonaMedallionPainter({
    required this.archetype,
    required this.accent,
    required this.secondary,
  });

  final String archetype;
  final Color accent;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;

    // 底层深邃圆盘
    final bgPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: 0.24),
          Colors.black.withValues(alpha: 0.45),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r - 2, bgPaint);

    // 外圈双环刻度
    canvas.drawCircle(
      center,
      r - 2,
      Paint()
        ..color = accent.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(
      center,
      r - 6,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    final stroke = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillAccent = Paint()..color = accent;
    final fillSecondary = Paint()..color = secondary;

    switch (archetype) {
      case 'moonlight':
        // 红日破浪 + 弯月
        canvas.drawCircle(
          Offset(center.dx + r * 0.2, center.dy - r * 0.18),
          r * 0.24,
          fillAccent,
        );
        final wave = Path()
          ..moveTo(center.dx - r * 0.52, center.dy + r * 0.18)
          ..quadraticBezierTo(
            center.dx - r * 0.16,
            center.dy - r * 0.08,
            center.dx + r * 0.08,
            center.dy + r * 0.16,
          )
          ..quadraticBezierTo(
            center.dx + r * 0.34,
            center.dy + r * 0.36,
            center.dx + r * 0.54,
            center.dy + r * 0.08,
          );
        canvas.drawPath(wave, stroke..color = secondary..strokeWidth = 2.4);
        canvas.drawCircle(
          Offset(center.dx - r * 0.24, center.dy - r * 0.24),
          2.2,
          fillSecondary,
        );

      case 'coffee':
        // 雅致茶咖盏 + 袅袅热气
        final cup = RRect.fromRectAndCorners(
          Rect.fromCenter(
            center: Offset(center.dx - r * 0.04, center.dy + r * 0.16),
            width: r * 0.62,
            height: r * 0.44,
          ),
          bottomLeft: Radius.circular(r * 0.24),
          bottomRight: Radius.circular(r * 0.24),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        canvas.drawRRect(cup, stroke..color = accent..strokeWidth = 2.1);
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(center.dx + r * 0.30, center.dy + r * 0.14),
            width: r * 0.22,
            height: r * 0.22,
          ),
          -math.pi / 2,
          math.pi,
          false,
          stroke,
        );
        for (final dx in [-r * 0.14, r * 0.06]) {
          final steam = Path()
            ..moveTo(center.dx + dx, center.dy - r * 0.14)
            ..quadraticBezierTo(
              center.dx + dx - 4,
              center.dy - r * 0.28,
              center.dx + dx + 3,
              center.dy - r * 0.42,
            );
          canvas.drawPath(steam, stroke..color = secondary..strokeWidth = 1.6);
        }

      case 'foodie':
        // 暖光灯笼 + 烟火圆月
        final lantern = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(center.dx, center.dy + r * 0.04),
            width: r * 0.54,
            height: r * 0.62,
          ),
          Radius.circular(r * 0.26),
        );
        canvas.drawRRect(
          lantern,
          Paint()..color = secondary.withValues(alpha: 0.26),
        );
        canvas.drawRRect(lantern, stroke..color = accent..strokeWidth = 2.0);
        canvas.drawLine(
          Offset(center.dx, center.dy - r * 0.38),
          Offset(center.dx, center.dy - r * 0.27),
          stroke,
        );
        canvas.drawLine(
          Offset(center.dx, center.dy + r * 0.35),
          Offset(center.dx, center.dy + r * 0.48),
          stroke..color = secondary,
        );
        canvas.drawCircle(center, r * 0.11, fillAccent);

      case 'minimalist':
        // 静海玉璧双环
        canvas.drawCircle(
          center,
          r * 0.44,
          stroke..color = accent..strokeWidth = 3.2,
        );
        canvas.drawCircle(
          center,
          r * 0.16,
          stroke..color = secondary..strokeWidth = 1.6,
        );
        canvas.drawLine(
          Offset(center.dx - r * 0.56, center.dy + r * 0.44),
          Offset(center.dx + r * 0.56, center.dy + r * 0.44),
          stroke..color = accent.withValues(alpha: 0.5)..strokeWidth = 1.4,
        );

      case 'shopaholic':
        // 锦盒与星芒
        final box = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(center.dx, center.dy + r * 0.12),
            width: r * 0.64,
            height: r * 0.48,
          ),
          const Radius.circular(6),
        );
        canvas.drawRRect(box, stroke..color = accent..strokeWidth = 2.0);
        canvas.drawLine(
          Offset(center.dx, center.dy - r * 0.12),
          Offset(center.dx, center.dy + r * 0.36),
          stroke..color = secondary,
        );
        canvas.drawLine(
          Offset(center.dx - r * 0.32, center.dy + r * 0.08),
          Offset(center.dx + r * 0.32, center.dy + r * 0.08),
          stroke..color = secondary,
        );
        // 顶部星芒
        canvas.drawCircle(
          Offset(center.dx, center.dy - r * 0.28),
          r * 0.09,
          fillSecondary,
        );

      case 'traveler':
        // 乘风轻舟 + 航向星
        final sail = Path()
          ..moveTo(center.dx, center.dy - r * 0.42)
          ..lineTo(center.dx + r * 0.34, center.dy + r * 0.12)
          ..lineTo(center.dx - r * 0.12, center.dy + r * 0.12)
          ..close();
        canvas.drawPath(sail, Paint()..color = accent.withValues(alpha: 0.28));
        canvas.drawPath(sail, stroke..color = accent..strokeWidth = 2.0);
        final hull = Path()
          ..moveTo(center.dx - r * 0.44, center.dy + r * 0.22)
          ..quadraticBezierTo(
            center.dx,
            center.dy + r * 0.44,
            center.dx + r * 0.44,
            center.dy + r * 0.22,
          );
        canvas.drawPath(hull, stroke..color = secondary..strokeWidth = 2.2);

      case 'nightowl':
        // 弯月 + 繁星
        final moonPath = Path()
          ..addArc(
            Rect.fromCircle(center: center, radius: r * 0.38),
            -math.pi * 0.65,
            math.pi * 1.35,
          );
        canvas.drawPath(moonPath, stroke..color = accent..strokeWidth = 3.2);
        canvas.drawCircle(
          Offset(center.dx + r * 0.22, center.dy - r * 0.20),
          2.8,
          fillSecondary,
        );
        canvas.drawCircle(
          Offset(center.dx + r * 0.34, center.dy + r * 0.04),
          1.9,
          fillAccent,
        );
        canvas.drawCircle(
          Offset(center.dx + r * 0.12, center.dy + r * 0.22),
          1.8,
          fillSecondary,
        );

      default:
        // 潮汐罗盘司南
        canvas.drawCircle(
          center,
          r * 0.42,
          stroke..color = accent.withValues(alpha: 0.7)..strokeWidth = 1.6,
        );
        final needle = Path()
          ..moveTo(center.dx, center.dy - r * 0.36)
          ..lineTo(center.dx + r * 0.12, center.dy)
          ..lineTo(center.dx, center.dy + r * 0.36)
          ..lineTo(center.dx - r * 0.12, center.dy)
          ..close();
        canvas.drawPath(needle, Paint()..color = secondary.withValues(alpha: 0.35));
        canvas.drawPath(needle, stroke..color = secondary..strokeWidth = 1.8);
        canvas.drawCircle(center, 3.0, fillAccent);
    }
  }

  @override
  bool shouldRepaint(covariant _PersonaMedallionPainter oldDelegate) {
    return oldDelegate.archetype != archetype ||
        oldDelegate.accent != accent ||
        oldDelegate.secondary != secondary;
  }
}
