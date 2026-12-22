import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../state/ledger_controller.dart';
import 'ai_review_page.dart';
import 'bill_import_page.dart';
import 'diagnostic_logs_page.dart';
import 'duplicate_cleanup_page.dart';
import 'ink_theme.dart';
import 'ios_guide_page.dart';
import 'parser_rules_page.dart';
import 'recurring_rules_page.dart';
import 'settings_subpages.dart';

/// 一级「器用与云潮」目录页：4 组清晰象牙宣纸叠笺分组 + 水墨微图标，复杂表单全部下沉至二级页。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final LedgerController controller;

  Future<void> _editBudgetDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: controller.aiConfig.monthlyBudget.toStringAsFixed(0),
    );
    const presets = [2000, 3000, 5000, 8000, 10000];

    final updated = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Center(
            heightFactor: 1.0,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 448),
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
              decoration: BoxDecoration(
                color: InkPalette.paperCard,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: InkPalette.paperCardBorder),
                boxShadow: [
                  BoxShadow(
                    color: InkPalette.inkDeep.withValues(alpha: 0.16),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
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
                  const SizedBox(height: 14),
                  Text(
                    '调整月度潮位预算',
                    style: inkSerif(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '用于计算首页水墨海潮水位与月度余潮',
                    style: inkSerif(fontSize: 12, color: InkPalette.inkMuted),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F1E6),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFD9CFBC)),
                    ),
                    child: TextField(
                      controller: ctrl,
                      autofocus: true,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setLocal(() {}),
                      style: inkSerif(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        tabular: true,
                      ),
                      decoration: InputDecoration(
                        prefixText: '¥ ',
                        prefixStyle: inkSerif(
                          fontSize: 24,
                          color: InkPalette.cinnabar,
                        ),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: presets.map((val) {
                      final active = ctrl.text.trim() == '$val';
                      return GestureDetector(
                        onTap: () => setLocal(() => ctrl.text = '$val'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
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
                            '¥$val',
                            style: inkSerif(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? InkPalette.paperTop
                                  : InkPalette.inkSlate,
                              tabular: true,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: InkPalette.inkSlate,
                            side: const BorderSide(color: Color(0xFFD5CBB8)),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                          ),
                          child: Text(
                            '取消',
                            style: inkSerif(
                              fontSize: 14,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: InkPalette.inkSlate,
                            foregroundColor: InkPalette.paperTop,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                          ),
                          onPressed: () {
                            final val = double.tryParse(ctrl.text.trim());
                            if (val != null && val > 0) {
                              Navigator.of(ctx).pop(val);
                            }
                          },
                          child: Text(
                            '确认保存',
                            style: inkSerif(
                              fontSize: 14,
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
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();

    if (updated != null) {
      await controller.saveAiConfig(
        controller.aiConfig.copyWith(monthlyBudget: updated),
      );
      if (!context.mounted) return;
      showInkToast(context, '月度预算已更新为 ¥${updated.toStringAsFixed(0)}');
    }
  }

  Future<void> _copyCsv(BuildContext context) async {
    final csv = controller.exportAllCsv();
    await Clipboard.setData(ClipboardData(text: csv));
    if (!context.mounted) return;
    showInkToast(
      context,
      '已复制全部 ${controller.allTransactions.length} 条账单 CSV 至剪贴板',
    );
  }

  Future<void> _openConfigTransferSheet(BuildContext context) async {
    final ctrl = TextEditingController();
    String? feedback;
    bool isErr = false;
    bool importing = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Center(
            heightFactor: 1.0,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 448),
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              decoration: BoxDecoration(
                color: InkPalette.paperCard,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: InkPalette.paperCardBorder),
                boxShadow: [
                  BoxShadow(
                    color: InkPalette.inkDeep.withValues(alpha: 0.16),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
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
                  const SizedBox(height: 14),
                  Text(
                    '配置迁移（WebDAV & AI）',
                    style: inkSerif(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '本机已开启 iOS Keychain 防丢双写，重装或 SideStore 覆盖更新会自动恢复；也可一键复制口令在另一台手机粘贴导入。',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkMuted,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final token = controller.exportTransferConfigToken();
                      await Clipboard.setData(ClipboardData(text: token));
                      if (!ctx.mounted) return;
                      setLocal(() {
                        isErr = false;
                        feedback =
                            '已复制配置迁移口令（含 WebDAV 密码与 AI Key，仅限发给自己的设备）';
                      });
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: InkPalette.inkSlate,
                      backgroundColor: const Color(0xFFF6F1E6),
                      side: const BorderSide(color: Color(0xFFD5CBB8)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(
                      '复制本机配置口令（导出给其他手机）',
                      style: inkSerif(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkSlate,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkFormField(
                    controller: ctrl,
                    label: '粘贴来自另一台手机的迁移口令',
                    hint: 'HAILEDGER_CFG_V1:...',
                    maxLines: 3,
                    prefixIcon: Icons.vpn_key_outlined,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: importing
                              ? null
                              : () async {
                                  final clip = await Clipboard.getData(
                                    Clipboard.kTextPlain,
                                  );
                                  if (!ctx.mounted) return;
                                  final text = clip?.text?.trim() ?? '';
                                  if (text.isEmpty) {
                                    setLocal(() {
                                      isErr = true;
                                      feedback = '剪贴板为空';
                                    });
                                    return;
                                  }
                                  ctrl.text = text;
                                  setLocal(() {
                                    isErr = false;
                                    feedback = '已粘贴剪贴板内容，点右侧确认导入';
                                  });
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
                          onPressed: importing
                              ? null
                              : () async {
                                  setLocal(() {
                                    importing = true;
                                    feedback = null;
                                  });
                                  try {
                                    final msg = await controller
                                        .importTransferConfigToken(ctrl.text);
                                    if (!ctx.mounted) return;
                                    Navigator.of(ctx).pop();
                                    if (context.mounted) {
                                      showInkToast(context, msg);
                                    }
                                  } catch (e) {
                                    if (!ctx.mounted) return;
                                    setLocal(() {
                                      importing = false;
                                      isErr = true;
                                      feedback = '$e';
                                    });
                                  }
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: InkPalette.inkSlate,
                            foregroundColor: InkPalette.paperTop,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                          child: Text(importing ? '导入中…' : '确认导入配置'),
                        ),
                      ),
                    ],
                  ),
                  if (feedback != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      feedback!,
                      style: inkSerif(
                        fontSize: 11.5,
                        color:
                            isErr ? InkPalette.cinnabar : InkPalette.inkTeal,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
  }

  Future<void> _clearAllTransactions(BuildContext context) async {
    final hasCloud = controller.cloudConfig.isReady;
    final ok = await showInkConfirmSheet(
      context: context,
      title: '确认清空全部账单？',
      message: hasCloud
          ? '将彻底清空本机与 WebDAV 云端（hai_ledger_sync.json）中的全部账单记录，分类与支付途径配置会保留。'
          : '将清空本机全部账单记录，分类与支付途径配置会保留。',
      confirmLabel: '确认清空',
      cancelLabel: '保留',
    );
    if (!ok || !context.mounted) return;
    try {
      final msg = await controller.clearAllTransactions(syncCloud: hasCloud);
      if (!context.mounted) return;
      showInkToast(context, msg);
    } catch (e) {
      if (!context.mounted) return;
      showInkToast(context, '本地已清空，云端清空失败：$e', isError: true);
    }
  }

  Future<void> _quickSync(BuildContext context) async {
    if (!controller.cloudConfig.isReady) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WebDavSettingsPage(controller: controller),
        ),
      );
      return;
    }
    try {
      final msg = await controller.syncWithCloud();
      if (!context.mounted) return;
      showInkToast(context, msg);
    } catch (e) {
      if (!context.mounted) return;
      showInkToast(context, '同步失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final cloud = controller.cloudConfig;
    final ai = controller.aiConfig;
    final hostLabel = _extractHost(cloud.webdavUrl);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, topPad + 16, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '器用与云潮',
                        style: inkSerif(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '云端同步 · 智能识文 · 自定义用途与支付途径',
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
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 128),
          sliver: SliverList.list(
            children: [
              _GuideScrollCard(
                completedCount: controller.guideCompletedCount,
                totalSteps: controller.guideTotalSteps,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        IosAutomationGuidePage(controller: controller),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // 分组 1：WebDAV 云端同步（未开启时只展示配置入口，避免重复入口）
              _InkMenuGroup(
                label: 'WEBDAV 藏书阁',
                children: [
                  _InkMenuRow(
                    icon: Icons.cloud_outlined,
                    iconColor: InkPalette.inkTeal,
                    title: 'WebDAV 云端同步',
                    subtitle: cloud.isReady
                        ? '$hostLabel · ${cloud.remoteDir}'
                        : '免数据库多端同步，点此开启并填写账号',
                    badgeText: cloud.isReady ? '已开启' : '未开启',
                    badgeActive: cloud.isReady,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            WebDavSettingsPage(controller: controller),
                      ),
                    ),
                  ),
                  if (cloud.isReady)
                    _InkMenuRow(
                      icon: Icons.sync_rounded,
                      iconColor: InkPalette.inkSlate,
                      title: '立即双向归档',
                      subtitle: cloud.lastSyncedAt == null
                          ? '点击立即与云端合并账单'
                          : '上次归档 ${DateFormat('MM-dd HH:mm').format(cloud.lastSyncedAt!)}',
                      trailingWidget: controller.isSyncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: InkPalette.inkSlate,
                              ),
                            )
                          : null,
                      badgeText: controller.isSyncing ? null : '同步',
                      badgeActive: true,
                      showChevron: false,
                      onTap: controller.isSyncing
                          ? null
                          : () => _quickSync(context),
                    ),
                ],
              ),
              const SizedBox(height: 16),

              // 分组 2：智能识文与预算
              _InkMenuGroup(
                label: '识文与预算',
                children: [
                  _InkMenuRow(
                    icon: Icons.auto_awesome_outlined,
                    iconColor: InkPalette.cinnabar,
                    title: 'AI 识文灵犀',
                    subtitle: ai.isReady
                        ? '${ai.providerDisplayName} · ${ai.model} · ${ai.autoUseAi ? (ai.aiFastTrack ? "极速快车道" : "每笔自动 AI") : "仅手动召唤"}${ai.isVisionReady ? " · 视觉识图" : ""}'
                        : '离线规则运行中 · 内置 8 家服务商预设',
                    badgeText: ai.isReady
                        ? (ai.isVisionReady
                            ? '视觉 AI'
                            : (ai.autoUseAi ? '自动 AI' : '手动 AI'))
                        : '离线',
                    badgeActive: ai.isReady,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AiSettingsPage(controller: controller),
                      ),
                    ),
                  ),
                  Builder(
                    builder: (_) {
                      final pendingCount =
                          controller.aiRefineCandidates.length;
                      return _InkMenuRow(
                        icon: Icons.auto_fix_high_rounded,
                        iconColor: InkPalette.inkTeal,
                        title: 'AI 账单复核',
                        subtitle: pendingCount > 0
                            ? '按月 / 按年并发批量精校 · 发现 $pendingCount 笔待整理'
                            : '支持按月 / 按年 / 自定义区间高速批量复核',
                        badgeText:
                            pendingCount > 0 ? '待理 $pendingCount' : '复核',
                        badgeActive: pendingCount > 0,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                AiReviewPage(controller: controller),
                          ),
                        ),
                      );
                    },
                  ),
                  Builder(
                    builder: (_) {
                      final groups = controller.findDuplicateGroups();
                      final dupCount = groups.fold<int>(
                        0,
                        (sum, g) => sum + g.duplicates.length,
                      );
                      return _InkMenuRow(
                        icon: Icons.filter_none_rounded,
                        iconColor: dupCount > 0
                            ? InkPalette.cinnabar
                            : InkPalette.inkSage,
                        title: '重复账单清理',
                        subtitle: dupCount > 0
                            ? '检测到 ${groups.length} 组共 $dupCount 笔重复记录，支持一键合并清理'
                            : '按单号、店家、金额与时间窗自动排查重复账单',
                        badgeText: dupCount > 0 ? '清理 $dupCount' : '整洁',
                        badgeActive: dupCount > 0,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                DuplicateCleanupPage(controller: controller),
                          ),
                        ),
                      );
                    },
                  ),
                  _InkMenuRow(
                    icon: Icons.water_outlined,
                    iconColor: InkPalette.inkTeal,
                    title: '月度潮位预算',
                    subtitle: '控制首页水墨海潮水位与余潮提醒',
                    trailingValue: '¥${ai.monthlyBudget.toStringAsFixed(0)}',
                    onTap: () => _editBudgetDialog(context),
                  ),
                  _InkMenuRow(
                    icon: Icons.event_repeat_rounded,
                    iconColor: InkPalette.inkSlate,
                    title: '周期固定收支',
                    subtitle: '房租、会员订阅、每月工资到期自动入账',
                    trailingValue: '${controller.recurringRules.length} 项',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            RecurringRulesPage(controller: controller),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 分组 3：账卷词条管理
              _InkMenuGroup(
                label: '账卷词条管理',
                children: [
                  _InkMenuRow(
                    icon: Icons.category_outlined,
                    iconColor: InkPalette.ochre,
                    title: '消费用途分类',
                    subtitle: '自定义支出/收入用途，同步至 iOS 敲背面弹窗',
                    trailingValue: '${controller.categories.length} 项',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            CategoryManagerPage(controller: controller),
                      ),
                    ),
                  ),
                  _InkMenuRow(
                    icon: Icons.credit_card_outlined,
                    iconColor: InkPalette.inkSage,
                    title: '支付途径管理',
                    subtitle: '自定义银行卡、信用卡、花呗、亲情卡等渠道',
                    trailingValue: '${controller.paymentMethods.length} 项',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            PaymentMethodManagerPage(controller: controller),
                      ),
                    ),
                  ),
                  _InkMenuRow(
                    icon: Icons.bolt_rounded,
                    iconColor: InkPalette.cinnabar,
                    title: '熟客自动归类',
                    subtitle: ai.autoConfirmMerchantThreshold > 0
                        ? '同商户连记 ${ai.autoConfirmMerchantThreshold} 次同用途免弹窗 · 支持永不归类名单'
                        : '熟客置顶推荐 · 管理商户习惯与永不归类名单',
                    trailingValue: controller.ignoredMerchants.isEmpty
                        ? '${controller.merchantRules.length} 家'
                        : '${controller.merchantRules.length} 家 / 忽略 ${controller.ignoredMerchants.length}',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MerchantMemoryPage(controller: controller),
                      ),
                    ),
                  ),
                  _InkMenuRow(
                    icon: Icons.tune_rounded,
                    iconColor: InkPalette.inkSlate,
                    title: '识账规则',
                    subtitle: '修正反复认错的店名、干扰金额与习惯',
                    trailingValue: controller.parserHotfix.customRuleCount > 0
                        ? '${controller.parserHotfix.customRuleCount} 条'
                        : '设置',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ParserRulesPage(controller: controller),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 分组 4：数据与备份
              _InkMenuGroup(
                label: '账卷备份',
                children: [
                  _InkMenuRow(
                    icon: Icons.phonelink_setup_rounded,
                    iconColor: InkPalette.inkTeal,
                    title: '配置迁移（WebDAV & AI）',
                    subtitle: '已开启 iOS Keychain 防丢 · 支持跨手机一键导入导出',
                    badgeText: '迁移',
                    badgeActive: true,
                    onTap: () => _openConfigTransferSheet(context),
                  ),
                  _InkMenuRow(
                    icon: Icons.auto_awesome_rounded,
                    iconColor: InkPalette.cinnabar,
                    title: 'AI 账单助手 / 批量导入',
                    subtitle: '支持多轮对话、选思考强度、传 PDF/CSV/截图与去重入账',
                    badgeText: '助手',
                    badgeActive: true,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => BillImportPage(controller: controller),
                      ),
                    ),
                  ),
                  _InkMenuRow(
                    icon: Icons.file_download_outlined,
                    iconColor: InkPalette.inkSlate,
                    title: '导出全部账单为 CSV',
                    subtitle: '复制全部 ${controller.allTransactions.length} 条记录至剪贴板',
                    badgeText: '复制',
                    badgeActive: false,
                    showChevron: false,
                    onTap: () => _copyCsv(context),
                  ),
                  _InkMenuRow(
                    icon: Icons.delete_sweep_outlined,
                    iconColor: InkPalette.cinnabar,
                    title: '清空全部账单',
                    subtitle: cloud.isReady
                        ? '同步清空本机与 WebDAV 云端账单（保留配置）'
                        : '清空本机全部账单记录（保留分类与配置）',
                    badgeText: '清空',
                    badgeActive: false,
                    showChevron: false,
                    onTap: () => _clearAllTransactions(context),
                  ),
                  Builder(
                    builder: (_) {
                      final issueCount = controller.diagnosticIssueCount;
                      final sessionCount = controller.diagnosticSessions.length;
                      return _InkMenuRow(
                        icon: Icons.bug_report_outlined,
                        iconColor: issueCount > 0
                            ? InkPalette.cinnabar
                            : InkPalette.inkTeal,
                        title: '运行诊断日志',
                        subtitle: issueCount > 0
                            ? '检测到 $issueCount 次异常或中断，点此查看卡点与一键复制排查'
                            : '记录截屏快捷指令、Vision OCR 耗时与内存峰值，随时导出排查',
                        badgeText: issueCount > 0
                            ? '异常 $issueCount'
                            : (sessionCount > 0 ? '$sessionCount 条' : '日志'),
                        badgeActive: issueCount > 0,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                DiagnosticLogsPage(controller: controller),
                          ),
                        ),
                      );
                    },
                  ),
                  _InkMenuRow(
                    icon: Icons.folder_outlined,
                    iconColor: InkPalette.inkMuted,
                    title: '本地共享藏卷目录',
                    subtitle: controller.storagePath.isEmpty
                        ? '初始化中…'
                        : controller.storagePath,
                    showChevron: false,
                    onTap: null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _extractHost(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return rawUrl.trim().isEmpty ? '未配置' : rawUrl.trim();
  }
}

class _GuideScrollCard extends StatelessWidget {
  const _GuideScrollCard({
    required this.completedCount,
    required this.totalSteps,
    required this.onTap,
  });

  final int completedCount;
  final int totalSteps;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final allDone = completedCount >= totalSteps;
    final badgeLabel = allDone ? '已连通' : '快捷工坊';
    final subtitleText = allDone
        ? '截屏 / 语音 / 通用协议已就绪 · 点击随时调整'
        : '敲背面截屏 · Siri 语音 · 跨包名通用指令';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF233E4A), Color(0xFF152730)],
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: InkPalette.inkDeep.withValues(alpha: 0.16),
              blurRadius: 16,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: allDone
                    ? InkPalette.inkSage
                    : InkPalette.cinnabar.withValues(alpha: 0.92),
              ),
              alignment: Alignment.center,
              child: allDone
                  ? const Icon(
                      Icons.check_rounded,
                      size: 19,
                      color: InkPalette.paperTop,
                    )
                  : Text(
                      '捷',
                      style: inkSerif(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.paperTop,
                      ),
                    ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'iOS 快捷记账工坊',
                    style: inkSerif(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.paperTop,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitleText,
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.paperTop.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: InkPalette.paperTop.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: InkPalette.paperTop.withValues(alpha: 0.18),
                ),
              ),
              child: Text(
                badgeLabel,
                style: inkSerif(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.paperTop,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 13,
              color: InkPalette.paperTop.withValues(alpha: 0.72),
            ),
          ],
        ),
      ),
    );
  }
}

class _InkMenuGroup extends StatelessWidget {
  const _InkMenuGroup({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 6),
          child: Text(
            label,
            style: inkSerif(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkMuted,
              letterSpacing: 1.6,
            ),
          ),
        ),
        InkPaperSheet(
          radius: 20,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(19),
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    const Padding(
                      padding: EdgeInsets.only(left: 62),
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: InkPalette.inkRuleLight,
                      ),
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _InkMenuRow extends StatelessWidget {
  const _InkMenuRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.badgeText,
    this.badgeActive = false,
    this.trailingValue,
    this.trailingWidget,
    this.showChevron = true,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String? badgeText;
  final bool badgeActive;
  final String? trailingValue;
  final Widget? trailingWidget;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: InkPalette.inkTeal.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              InkIconBadge(
                icon: icon,
                color: iconColor,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: inkSerif(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: InkPalette.inkDeep,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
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
              const SizedBox(width: 8),
              ?trailingWidget,
              if (badgeText != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeActive
                        ? InkPalette.inkTeal.withValues(alpha: 0.14)
                        : InkPalette.paperInput,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    badgeText!,
                    style: inkSerif(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeActive
                          ? InkPalette.inkTeal
                          : InkPalette.inkMuted,
                    ),
                  ),
                ),
              if (trailingValue != null)
                Text(
                  trailingValue!,
                  style: inkSerif(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                    tabular: true,
                  ),
                ),
              if (showChevron) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: InkPalette.inkFaint,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
