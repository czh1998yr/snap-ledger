import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

/// 周期固定收支管理页（房租、订阅会员、话费宽带、每月工资等每月自动落账）。
class RecurringRulesPage extends StatefulWidget {
  const RecurringRulesPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<RecurringRulesPage> createState() => _RecurringRulesPageState();
}

class _RecurringRulesPageState extends State<RecurringRulesPage> {
  static const _quickPresets = <({
    String name,
    double amount,
    TransactionType type,
    String categoryId,
    int day,
  })>[
    (
      name: '每月房租',
      amount: 2500,
      type: TransactionType.expense,
      categoryId: 'housing',
      day: 1,
    ),
    (
      name: 'iCloud / 会员订阅',
      amount: 21,
      type: TransactionType.expense,
      categoryId: 'education',
      day: 5,
    ),
    (
      name: '宽带 / 话费',
      amount: 99,
      type: TransactionType.expense,
      categoryId: 'housing',
      day: 10,
    ),
    (
      name: '每月工资',
      amount: 10000,
      type: TransactionType.income,
      categoryId: 'salary',
      day: 15,
    ),
  ];

  Future<void> _openEditor({RecurringRule? existing, String? presetName, double? presetAmount, TransactionType? presetType, String? presetCategoryId, int? presetDay}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? presetName ?? '');
    final amountCtrl = TextEditingController(
      text: existing != null
          ? existing.amount.toStringAsFixed(2)
          : (presetAmount != null ? presetAmount.toStringAsFixed(0) : ''),
    );
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    var type = existing?.type ?? presetType ?? TransactionType.expense;
    var categoryId = existing?.categoryId ??
        presetCategoryId ??
        (type == TransactionType.income ? 'salary' : 'housing');
    var paymentMethod = existing?.paymentMethod ??
        widget.controller.paymentMethods.firstOrNull?.name ??
        '银行卡';
    var dayOfMonth = existing?.dayOfMonth ?? presetDay ?? 1;

    final saved = await showModalBottomSheet<RecurringRule>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final cats = widget.controller.categories
              .where((c) => c.type == type)
              .toList();
          if (cats.isNotEmpty && !cats.any((c) => c.id == categoryId)) {
            categoryId = cats.first.id;
          }
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Center(
              heightFactor: 1.0,
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: 454,
                  maxHeight: MediaQuery.of(ctx).size.height * 0.88,
                ),
                margin: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
                decoration: const BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                ),
                child: SingleChildScrollView(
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
                        existing == null ? '新增周期固定收支' : '编辑周期固定收支',
                        style: inkSerif(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: TransactionType.values.map((t) {
                          final active = t == type;
                          return Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: t == TransactionType.expense ? 8 : 0,
                              ),
                              child: GestureDetector(
                                onTap: () => setLocal(() => type = t),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 9),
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
                                  alignment: Alignment.center,
                                  child: Text(
                                    t.label,
                                    style: inkSerif(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: active
                                          ? InkPalette.paperTop
                                          : InkPalette.inkMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      InkFormField(
                        controller: nameCtrl,
                        label: '周期名称',
                        hint: '如：每月房租、iCloud 订阅、工资',
                        prefixIcon: Icons.repeat_rounded,
                      ),
                      const SizedBox(height: 10),
                      InkFormField(
                        controller: amountCtrl,
                        label: '固定金额（元）',
                        hint: '0.00',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        prefixIcon: Icons.currency_yen_rounded,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text(
                            '每月入账日：',
                            style: inkSerif(
                              fontSize: 12.5,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: dayOfMonth > 1
                                ? () => setLocal(() => dayOfMonth--)
                                : null,
                            icon: const Icon(Icons.remove_circle_outline, size: 19),
                          ),
                          Text(
                            '每月 $dayOfMonth 日',
                            style: inkSerif(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              tabular: true,
                            ),
                          ),
                          IconButton(
                            onPressed: dayOfMonth < 28
                                ? () => setLocal(() => dayOfMonth++)
                                : null,
                            icon: const Icon(Icons.add_circle_outline, size: 19),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '消费用途',
                        style: inkSerif(fontSize: 12, color: InkPalette.inkMuted),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: cats.map((cat) {
                          final active = cat.id == categoryId;
                          return GestureDetector(
                            onTap: () => setLocal(() => categoryId = cat.id),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? InkPalette.inkSlate
                                    : const Color(0xFFF6F1E6),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: active
                                      ? InkPalette.inkSlate
                                      : const Color(0xFFD9CFBC),
                                ),
                              ),
                              child: Text(
                                cat.name,
                                style: inkSerif(
                                  fontSize: 12,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
                                      ? InkPalette.paperTop
                                      : InkPalette.inkDeep,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '支付渠道',
                        style: inkSerif(fontSize: 12, color: InkPalette.inkMuted),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: widget.controller.paymentMethods.map((m) {
                          final active = m.name == paymentMethod;
                          return GestureDetector(
                            onTap: () => setLocal(() => paymentMethod = m.name),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? InkPalette.inkTeal.withValues(alpha: 0.16)
                                    : const Color(0xFFF6F1E6),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: active
                                      ? InkPalette.inkTeal
                                      : const Color(0xFFD9CFBC),
                                ),
                              ),
                              child: Text(
                                m.name,
                                style: inkSerif(
                                  fontSize: 11.5,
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
                      const SizedBox(height: 12),
                      InkFormField(
                        controller: noteCtrl,
                        label: '备注（可选）',
                        hint: '例如：自动扣款',
                        prefixIcon: Icons.edit_note_rounded,
                      ),
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: () {
                          final name = nameCtrl.text.trim();
                          final amt = double.tryParse(
                            amountCtrl.text.trim().replaceAll(',', ''),
                          );
                          if (name.isEmpty || amt == null || amt <= 0) {
                            showInkToast(ctx, '请填写名称和大于 0 的金额', isError: true);
                            return;
                          }
                          Navigator.of(ctx).pop(
                            RecurringRule(
                              id: existing?.id ??
                                  'rule_${DateTime.now().microsecondsSinceEpoch}',
                              name: name,
                              amount: amt,
                              type: type,
                              categoryId: categoryId,
                              paymentMethod: paymentMethod,
                              dayOfMonth: dayOfMonth,
                              note: noteCtrl.text.trim(),
                              enabled: existing?.enabled ?? true,
                              lastAppliedMonth: existing?.lastAppliedMonth,
                              createdAt: existing?.createdAt ?? DateTime.now(),
                            ),
                          );
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.cinnabar,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                        ),
                        child: Text(
                          existing == null ? '保存周期规则' : '更新周期规则',
                          style: inkSerif(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.paperTop,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );

    nameCtrl.dispose();
    amountCtrl.dispose();
    noteCtrl.dispose();

    if (saved != null && mounted) {
      await widget.controller.upsertRecurringRule(saved);
      if (!mounted) return;
      showInkToast(context, '已保存「${saved.name}」（每月 ${saved.dayOfMonth} 日自动落账）');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFDED8CA),
      body: InkPaperViewport(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: widget.controller,
            builder: (context, _) {
              final rules = widget.controller.recurringRules;
              return Column(
                children: [
                  Padding(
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
                                '周期固定收支',
                                style: inkSerif(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                ),
                              ),
                              Text(
                                '房租 · 会员订阅 · 工资每月自动落账，多端同步不重复',
                                style: inkSerif(
                                  fontSize: 11,
                                  color: InkPalette.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => _openEditor(),
                          child: Text(
                            '+ 新增',
                            style: inkSerif(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.cinnabar,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 1, color: InkPalette.inkRuleLight),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
                      children: [
                        InkPaperSheet(
                          radius: 18,
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '快速添加常用周期项',
                                style: inkSerif(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: InkPalette.inkSlate,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: _quickPresets.map((p) {
                                  return GestureDetector(
                                    onTap: () => _openEditor(
                                      presetName: p.name,
                                      presetAmount: p.amount,
                                      presetType: p.type,
                                      presetCategoryId: p.categoryId,
                                      presetDay: p.day,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF6F1E6),
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: const Color(0xFFD9CFBC),
                                        ),
                                      ),
                                      child: Text(
                                        '+ ${p.name}',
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
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (rules.isEmpty)
                          InkPaperSheet(
                            radius: 18,
                            padding: const EdgeInsets.symmetric(
                              vertical: 34,
                              horizontal: 20,
                            ),
                            child: Column(
                              children: [
                                const InkIconBadge(
                                  icon: Icons.event_repeat_rounded,
                                  color: InkPalette.inkTeal,
                                  size: 44,
                                  iconSize: 21,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  '尚未设定周期固定收支',
                                  style: inkSerif(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '点上方预设或「+ 新增」，设定后每月到期打开 App 即自动入账。',
                                  textAlign: TextAlign.center,
                                  style: inkSerif(
                                    fontSize: 12,
                                    color: InkPalette.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          ...rules.map((rule) {
                            final cat =
                                widget.controller.findCategory(rule.categoryId);
                            final isExp = rule.type == TransactionType.expense;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: InkPalette.paperCard,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: InkPalette.paperCardBorder,
                                ),
                              ),
                              child: Row(
                                children: [
                                  InkIconBadge(
                                    icon: InkPalette.categoryIcon(
                                      cat.id,
                                      iconKey: cat.iconKey,
                                    ),
                                    color: isExp
                                        ? InkPalette.inkSlate
                                        : InkPalette.inkSage,
                                    size: 36,
                                    iconSize: 18,
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => _openEditor(existing: rule),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rule.name,
                                            style: inkSerif(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '每月 ${rule.dayOfMonth} 日 · ${cat.name} · ${rule.paymentMethod}',
                                            style: inkSerif(
                                              fontSize: 11.5,
                                              color: InkPalette.inkMuted,
                                            ),
                                          ),
                                          if (rule.lastAppliedMonth != null)
                                            Text(
                                              '最近已入账：${rule.lastAppliedMonth}',
                                              style: inkSerif(
                                                fontSize: 10.5,
                                                color: InkPalette.inkTeal,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '${isExp ? "-" : "+"}¥${rule.amount.toStringAsFixed(2)}',
                                        style: inkSerif(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: isExp
                                              ? InkPalette.inkDeep
                                              : InkPalette.inkSage,
                                          tabular: true,
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Switch(
                                            value: rule.enabled,
                                            activeTrackColor:
                                                InkPalette.inkSlate,
                                            onChanged: (v) => widget.controller
                                                .upsertRecurringRule(
                                              rule.copyWith(enabled: v),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '删除周期规则',
                                            onPressed: () async {
                                              await widget.controller
                                                  .deleteRecurringRule(rule.id);
                                              if (!context.mounted) return;
                                              showInkToast(
                                                context,
                                                '已删除周期规则「${rule.name}」',
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                              color: InkPalette.cinnabar,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
