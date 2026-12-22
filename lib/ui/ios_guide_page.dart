import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/ios_guide_bridge.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

/// 极简「iOS 快捷记账工坊」：
/// 按场景自选配置（不强迫打卡进度条），自动识别当前签名 Bundle ID 避免 SideStore 导入报「未知操作」，
/// 并同时提供 AppIntent 后台无感模式与跨包名通用 `hailedger://` URL Scheme。
class IosAutomationGuidePage extends StatefulWidget {
  const IosAutomationGuidePage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<IosAutomationGuidePage> createState() => _IosAutomationGuidePageState();
}

class _IosAutomationGuidePageState extends State<IosAutomationGuidePage>
    with WidgetsBindingObserver {
  static const String _defaultShortcutName = '海先生截屏记账';
  static const String _urlSchemeIngest = 'hailedger://ingest';
  static const String _bundledIcloudShortcutUrl =
      'https://www.icloud.com/shortcuts/52e0c0c77f1b4857a5d9ddda7110c3eb';

  final TextEditingController _icloudLinkCtrl = TextEditingController();
  IosGuidePlatformInfo _platformInfo = const IosGuidePlatformInfo(
    isIos: false,
    shortcutsInstalled: false,
  );
  bool _showManualFallback = false;
  bool _showUrlSchemeCard = false;
  bool _showAdvancedCard = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initNativeState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _icloudLinkCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.reloadFromDisk(triggerCloudSync: false);
    }
  }

  Future<void> _initNativeState() async {
    final info = await IosGuideBridge.getPlatformInfo();
    await IosGuideBridge.refreshShortcuts();
    if (!mounted) return;
    setState(() => _platformInfo = info);
  }

  Future<void> _launch(
    Future<IosGuideLaunchResult> Function() action, {
    String? clipboardValue,
  }) async {
    if (clipboardValue != null && clipboardValue.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: clipboardValue));
    }
    final res = await action();
    if (!mounted) return;
    showInkToast(
      context,
      res.message,
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    showInkToast(context, '已复制$label：$value');
  }

  @override
  Widget build(BuildContext context) {
    final canUseBundledLink = _platformInfo.matchesBundledShortcutBundleId;

    return Scaffold(
      backgroundColor: const Color(0xFFDED8CA),
      body: InkPaperViewport(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 18, 10),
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
                            'iOS 快捷记账工坊',
                            style: inkSerif(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                            ),
                          ),
                          Text(
                            '按场景自选 · 后台识账不切 App · 支持多包名与 SideStore',
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: InkPalette.inkRuleLight),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
                  children: [
                    _buildChannelStrategyCard(),
                    const SizedBox(height: 14),
                    _buildScreenshotCard(canUseBundledLink),
                    const SizedBox(height: 14),
                    _buildZeroConfigCard(),
                    const SizedBox(height: 14),
                    _buildUniversalUrlSchemeCard(),
                    const SizedBox(height: 14),
                    _buildAdvancedAutomationCard(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 推荐分层记账策略卡：结构化通知为主力、视觉截屏为万能补充、CSV 对账兜底
  Widget _buildChannelStrategyCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const InkIconBadge(
                icon: Icons.layers_outlined,
                color: InkPalette.inkTeal,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '最省心的三层记账组合',
                      style: inkSerif(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '少依赖截屏猜页面 · 自动去重合并补全',
                      style: inkSerif(
                        fontSize: 11,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _ZeroConfigItem(
            icon: Icons.notifications_active_outlined,
            title: '主力无感 · 银行短信 / App 通知 + Apple Pay',
            detail: '结构化纯文本直出，无 OCR 误差，绝大多数日常消费自动入账（详见下方「进阶自动化」）。',
          ),
          const _ZeroConfigItem(
            icon: Icons.auto_awesome_outlined,
            title: '万能补充 · 轻点背面截屏（推荐配视觉 AI）',
            detail: '在「AI 识文灵犀」开启视觉模型与统一多笔协议后，任何新页面/群聊多笔卡片都能直接看图识账，并可通过 WebDAV 热更新 Prompt 规则。',
          ),
          const _ZeroConfigItem(
            icon: Icons.table_chart_outlined,
            title: '定期对账 · 微信 / 支付宝 CSV 账单导入',
            detail: '每周末或月末导出官方 CSV 扫一遍，100% 精准补漏并自动去重、补全通知账单商户名。',
          ),
        ],
      ),
    );
  }

  /// 核心主推卡：敲背面 / 操作按钮 · 截屏记账（后台不切 App）
  Widget _buildScreenshotCard(bool canUseBundledLink) {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const InkIconBadge(
                icon: Icons.screenshot_rounded,
                color: InkPalette.cinnabar,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '截屏识别记账',
                          style: inkSerif(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: InkPalette.cinnabar.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '推荐 · 不切 App',
                            style: inkSerif(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.cinnabar,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '支持单笔支付页、历史账单详情与整页账单列表批量入账',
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
          const SizedBox(height: 14),

          // 极简 2 块积木示意图
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF6F1E6),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFD9CFBC)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快捷指令仅需 2 块积木（添加后自动连线）',
                  style: inkSerif(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _BlockPill(
                        step: '1',
                        title: '截屏',
                        subtitle: '系统自带动作',
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 16,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                    Expanded(
                      child: _BlockPill(
                        step: '2',
                        title: '截屏识别记账',
                        subtitle: '海先生记账本',
                        accent: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '💡 全平台来源通用技巧：在两块中间多加 1 块系统动作「获取当前 App」，并展开第 2 块把「当前 App」参数连上去，抖音/拼多多/淘宝/美团等无 Logo 订单页也能 100% 标清来源。',
                  style: inkSerif(
                    fontSize: 11,
                    color: InkPalette.inkMuted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),

          if (!canUseBundledLink) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: InkPalette.inkTeal.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '检测到当前为独立签名包（${_platformInfo.bundleId}），iCloud 预制链接绑定了旧包名会报「未知操作」，点下方打开「快捷指令」按上方 2 块积木搭建即可 10 秒配好。',
                style: inkSerif(
                  fontSize: 11.5,
                  color: InkPalette.inkSlate,
                  height: 1.5,
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => canUseBundledLink
                      ? _launch(
                          () => IosGuideBridge.openExternalUrl(
                            _bundledIcloudShortcutUrl,
                          ),
                        )
                      : _launch(
                          IosGuideBridge.openShortcutsApp,
                          clipboardValue: _defaultShortcutName,
                        ),
                  style: FilledButton.styleFrom(
                    backgroundColor: InkPalette.inkSlate,
                    foregroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  icon: Icon(
                    canUseBundledLink
                        ? Icons.download_rounded
                        : Icons.open_in_new_rounded,
                    size: 16,
                  ),
                  label: Text(
                    canUseBundledLink
                        ? '一键导入「$_defaultShortcutName」'
                        : '打开「快捷指令」App',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.paperTop,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => _launch(
                  () => IosGuideBridge.runShortcut(_defaultShortcutName),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: InkPalette.inkSlate,
                  backgroundColor: InkPalette.paperCard,
                  side: const BorderSide(color: Color(0xFFD5CBB8)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                ),
                child: Text(
                  '试运行',
                  style: inkSerif(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: InkPalette.inkSlate,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF6F1E6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '导入后去 iPhone「设置」手动绑定触发手势（iOS 禁止三方 App 直接跳进无障碍子页）：',
                  style: inkSerif(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '• 轻点背面：设置 → 无障碍（旧版辅助功能）→ 触控 → 轻点背面 → 轻点三下 → 选「$_defaultShortcutName」\n'
                  '• 操作按钮（15 Pro 及以上）：设置 → 操作按钮 → 快捷指令 → 选「$_defaultShortcutName」',
                  style: inkSerif(
                    fontSize: 11.5,
                    color: InkPalette.inkMuted,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),

          if (canUseBundledLink) ...[
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () =>
                  setState(() => _showManualFallback = !_showManualFallback),
              child: Row(
                children: [
                  Text(
                    _showManualFallback
                        ? '收起手动搭建说明'
                        : '导入后显示「未知操作」？查看 2 步手动搭建',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkTeal,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Icon(
                    _showManualFallback
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: InkPalette.inkTeal,
                  ),
                ],
              ),
            ),
            if (_showManualFallback) ...[
              const SizedBox(height: 6),
              Text(
                '打开系统「快捷指令」→ 点右上角「+」→ ① 搜索并添加「截屏」→ ②（可选但强烈推荐）添加「获取当前 App」→ ③ 搜索「海先生记账本」添加「截屏识别记账」（截屏连「支付截屏」，当前 App 连「当前 App」）→ 重命名为「$_defaultShortcutName」即可。',
                style: inkSerif(
                  fontSize: 11.5,
                  color: InkPalette.inkMuted,
                  height: 1.55,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// 零配置即用卡：AppShortcutsProvider + 主屏长按 + 控制中心
  Widget _buildZeroConfigCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const InkIconBadge(
                icon: Icons.auto_fix_high_rounded,
                color: InkPalette.inkTeal,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '安装即用 · 无需建指令',
                      style: inkSerif(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '已通过 iOS AppShortcuts 自动注入系统与 Siri',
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
          const _ZeroConfigItem(
            icon: Icons.mic_none_rounded,
            title: 'Siri 一句话记多笔',
            detail: '对 Siri 说「用海先生记账本一句话记账」，例如“早饭包子8块，打车18”',
          ),
          const _ZeroConfigItem(
            icon: Icons.content_paste_go_rounded,
            title: '剪贴板一键识账',
            detail: '复制任意扣款短信后，在聚焦搜索或快捷指令里直接点「剪贴板识别记账」',
          ),
          const _ZeroConfigItem(
            icon: Icons.touch_app_outlined,
            title: '主屏长按 & 控制中心',
            detail: '长按桌面 App 图标可直达记账/识文/导入；下拉控制中心可添加 10 秒快捷按钮',
          ),
          const SizedBox(height: 10),
          _SubOutlineButton(
            label: '打开系统「快捷指令」查看全部内置动作',
            onTap: () => _launch(IosGuideBridge.openShortcutsApp),
          ),
        ],
      ),
    );
  }

  /// 跨包名通用通道（URL Scheme：任何证书 / SideStore 100% 通用）
  Widget _buildUniversalUrlSchemeCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                setState(() => _showUrlSchemeCard = !_showUrlSchemeCard),
            child: Row(
              children: [
                const InkIconBadge(
                  icon: Icons.link_rounded,
                  color: InkPalette.inkSage,
                  size: 36,
                  iconSize: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '跨包名通用协议（URL Scheme）',
                        style: inkSerif(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'SideStore / 多设备共享指令永不报「未知操作」',
                        style: inkSerif(
                          fontSize: 11.5,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _showUrlSchemeCard
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: InkPalette.inkMuted,
                ),
              ],
            ),
          ),
          if (_showUrlSchemeCard) ...[
            const SizedBox(height: 12),
            Text(
              '开源通用玩法：快捷指令里只放系统自带的 3 个动作，完全不依赖包名——\n'
              '1. 截屏\n'
              '2. 从图像中提取文本\n'
              '3. 拷贝至剪贴板 → 打开 URL「$_urlSchemeIngest」（也可直接拼 ?text=文本）',
              style: inkSerif(
                fontSize: 12,
                color: InkPalette.inkMuted,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 10),
            _SubOutlineButton(
              label: '复制 $_urlSchemeIngest',
              onTap: () => _copy(_urlSchemeIngest, '通用协议地址'),
            ),
          ],
        ],
      ),
    );
  }

  /// 进阶自动化（默认收起：银行短信 1 条规则、Apple Pay、自定义 iCloud 链接）
  Widget _buildAdvancedAutomationCard() {
    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _showAdvancedCard = !_showAdvancedCard),
            child: Row(
              children: [
                const InkIconBadge(
                  icon: Icons.tune_rounded,
                  color: InkPalette.ochre,
                  size: 36,
                  iconSize: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '进阶自动化与自定义链接',
                        style: inkSerif(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '银行扣款短信 · Apple Pay 交易 · 导入分享链接',
                        style: inkSerif(
                          fontSize: 11.5,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _showAdvancedCard
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: InkPalette.inkMuted,
                ),
              ],
            ),
          ),
          if (_showAdvancedCard) ...[
            const SizedBox(height: 14),
            Text(
              '1. 银行短信 / App 通知自动记账（仅需 1 条规则）',
              style: inkSerif(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: InkPalette.inkSlate,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '快捷指令 → 自动化 → 「+」→ 收到通知（或信息）→ 只保留「信息 包含 元」这 1 行条件 → 选「立即运行」→ 添加「通知识别记账」。\n'
              '⚠️ 避坑：苹果快捷指令的「包含」只支持单个词（绝不能用顿号写“消费、支出、转入”），且同时加「标题 / 副标题 / 信息」会变成“且（AND）”关系导致永不触发！只填 1 个「元」字，验证码/营销/账单汇总由本 App 自动静默拦截。',
              style: inkSerif(
                fontSize: 12,
                color: InkPalette.inkMuted,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _SubOutlineButton(
                    label: '复制关键词「元」',
                    onTap: () => _copy('元', '短信关键词'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SubOutlineButton(
                    label: '打开自动化页',
                    onTap: () =>
                        _launch(IosGuideBridge.openShortcutsAutomation),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(height: 1, color: InkPalette.inkRuleLight),
            const SizedBox(height: 12),
            Text(
              '2. Apple Pay 钱包交易自动化',
              style: inkSerif(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: InkPalette.inkSlate,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '自动化 → 「+」→ 交易 → 选定刷卡的卡片 → 勾「立即运行」→ 添加「快速记一笔」，并把金额与商户连接到交易字段即可。',
              style: inkSerif(
                fontSize: 12,
                color: InkPalette.inkMuted,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 14),
            Container(height: 1, color: InkPalette.inkRuleLight),
            const SizedBox(height: 12),
            Text(
              '3. 导入自定义 iCloud 快捷指令链接',
              style: inkSerif(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: InkPalette.inkSlate,
              ),
            ),
            const SizedBox(height: 8),
            InkFormField(
              controller: _icloudLinkCtrl,
              label: 'iCloud 分享链接',
              hint: 'https://www.icloud.com/shortcuts/...',
              prefixIcon: Icons.cloud_download_outlined,
            ),
            const SizedBox(height: 8),
            _SubOutlineButton(
              label: '打开并导入该链接',
              onTap: () => _launch(
                () => IosGuideBridge.openExternalUrl(_icloudLinkCtrl.text),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BlockPill extends StatelessWidget {
  const _BlockPill({
    required this.step,
    required this.title,
    required this.subtitle,
    this.accent = false,
  });

  final String step;
  final String title;
  final String subtitle;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: accent
            ? InkPalette.inkSlate.withValues(alpha: 0.08)
            : InkPalette.paperCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: accent ? InkPalette.inkSlate : const Color(0xFFD9CFBC),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent ? InkPalette.cinnabar : InkPalette.inkSlate,
            ),
            child: Text(
              step,
              style: inkSerif(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: InkPalette.paperTop,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(
                    fontSize: 10,
                    color: InkPalette.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ZeroConfigItem extends StatelessWidget {
  const _ZeroConfigItem({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 17, color: InkPalette.inkSlate),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: inkSerif(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  detail,
                  style: inkSerif(
                    fontSize: 11.5,
                    color: InkPalette.inkMuted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SubOutlineButton extends StatelessWidget {
  const _SubOutlineButton({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: InkPalette.inkSlate,
        backgroundColor: InkPalette.paperCard,
        side: const BorderSide(color: Color(0xFFD5CBB8)),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: inkSerif(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: InkPalette.inkSlate,
        ),
      ),
    );
  }
}
