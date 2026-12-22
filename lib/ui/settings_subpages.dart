import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../services/transaction_deduplicator.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

/// 二级页统一水墨宣纸外壳
class _InkSubPageScaffold extends StatelessWidget {
  const _InkSubPageScaffold({
    required this.title,
    this.subtitle,
    this.trailing,
    required this.body,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget body;

  @override
  Widget build(BuildContext context) {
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
                            title,
                            style: inkSerif(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              style: inkSerif(
                                fontSize: 11,
                                color: InkPalette.inkMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    ?trailing,
                  ],
                ),
              ),
              Container(height: 1, color: InkPalette.inkRuleLight),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 二级页 1：WebDAV 藏书阁（先开启再展表单 · 去掉多余预设 · 象牙宣纸卡片清晰表单）
// ============================================================================

class WebDavSettingsPage extends StatefulWidget {
  const WebDavSettingsPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<WebDavSettingsPage> createState() => _WebDavSettingsPageState();
}

class _WebDavSettingsPageState extends State<WebDavSettingsPage> {
  late bool _enabled;
  late bool _autoSync;
  late TextEditingController _urlCtrl;
  late TextEditingController _userCtrl;
  late TextEditingController _passCtrl;
  late TextEditingController _dirCtrl;

  bool _obscurePass = true;
  bool _testing = false;
  String? _statusMsg;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.cloudConfig;
    _enabled = cfg.enabled;
    _autoSync = cfg.autoSync;
    _urlCtrl = TextEditingController(text: cfg.webdavUrl);
    _userCtrl = TextEditingController(text: cfg.username);
    _passCtrl = TextEditingController(text: cfg.password);
    _dirCtrl = TextEditingController(text: cfg.remoteDir);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _dirCtrl.dispose();
    super.dispose();
  }

  CloudSyncConfig _candidate({bool? enabledOverride}) {
    return widget.controller.cloudConfig.copyWith(
      enabled: enabledOverride ?? _enabled,
      autoSync: _autoSync,
      webdavUrl: _urlCtrl.text.trim(),
      username: _userCtrl.text.trim(),
      password: _passCtrl.text.trim(),
      remoteDir: _dirCtrl.text.trim().isEmpty ? 'HaiLedger' : _dirCtrl.text.trim(),
    );
  }

  Future<void> _onToggleEnabled(bool value) async {
    setState(() {
      _enabled = value;
      _statusMsg = null;
    });
    if (!value) {
      await widget.controller.saveCloudConfig(_candidate(enabledOverride: false));
      if (!mounted) return;
      showInkToast(
        context,
        '已关闭 WebDAV 同步，当前仅本地保存',
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _save() async {
    if (_urlCtrl.text.trim().isEmpty ||
        _userCtrl.text.trim().isEmpty ||
        _passCtrl.text.trim().isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMsg = '请先填写完整的 WebDAV 地址、账号与密码';
      });
      return;
    }
    await widget.controller.saveCloudConfig(_candidate(enabledOverride: true));
    if (!mounted) return;
    setState(() {
      _statusOk = true;
      _statusMsg = 'WebDAV 配置已保存，iPhone 敲背面记账与主 App 将自动同步。';
    });
    showInkToast(context, 'WebDAV 配置已保存');
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _statusMsg = null;
    });
    try {
      final msg = await widget.controller
          .testCloudConnection(_candidate(enabledOverride: true));
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = true;
        _statusMsg = msg;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = false;
        _statusMsg = '连接失败：$e';
      });
    }
  }

  Future<void> _syncNow() async {
    if (_urlCtrl.text.trim().isEmpty ||
        _userCtrl.text.trim().isEmpty ||
        _passCtrl.text.trim().isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMsg = '请先填写完整的 WebDAV 地址、账号与密码';
      });
      return;
    }
    await widget.controller.saveCloudConfig(_candidate(enabledOverride: true));
    try {
      final msg = await widget.controller.syncWithCloud();
      if (!mounted) return;
      setState(() {
        _statusOk = true;
        _statusMsg = msg;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusMsg = '同步失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lastSynced = widget.controller.cloudConfig.lastSyncedAt;
    return _InkSubPageScaffold(
      title: 'WebDAV 藏书阁',
      subtitle: '免数据库 · 多端双向合并 hai_ledger_sync.json',
      body: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
            children: [
              // 顶部主开关宣纸卡
              InkPaperSheet(
                radius: 20,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    const InkIconBadge(
                      icon: Icons.cloud_outlined,
                      color: InkPalette.inkTeal,
                      size: 38,
                      iconSize: 19,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '开启 WebDAV 云端同步',
                            style: inkSerif(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _enabled
                                ? '已展开配置表单，保存后自动双向合并'
                                : '开启后可配置服务器地址与账号',
                            style: inkSerif(
                              fontSize: 11.5,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _enabled,
                      activeTrackColor: InkPalette.inkSlate,
                      onChanged: _onToggleEnabled,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 未开启时仅展示简洁说明，开启后再优雅展开表单
              AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: !_enabled
                    ? InkPaperSheet(
                        radius: 20,
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '当前仅保存在本机',
                              style: inkSerif(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: InkPalette.inkSlate,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '拨开上方开关后，填入你的 WebDAV 地址、账号与密码即可启用多端自动双向同步，重装 App 或换机也不丢账。',
                              style: inkSerif(
                                fontSize: 12.5,
                                color: InkPalette.inkMuted,
                                height: 1.65,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InkPaperSheet(
                            radius: 20,
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '服务器连接配置',
                                  style: inkSerif(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: InkPalette.inkSlate,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                InkFormField(
                                  controller: _urlCtrl,
                                  label: 'WebDAV 地址',
                                  hint: 'https://example.com/dav/',
                                  prefixIcon: Icons.link_rounded,
                                ),
                                const SizedBox(height: 13),
                                Row(
                                  children: [
                                    Expanded(
                                      child: InkFormField(
                                        controller: _userCtrl,
                                        label: '账号 / 用户名',
                                        hint: '输入账号',
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: InkFormField(
                                        controller: _dirCtrl,
                                        label: '远端目录',
                                        hint: 'HaiLedger',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 13),
                                InkFormField(
                                  controller: _passCtrl,
                                  label: '密码',
                                  hint: '输入 WebDAV 密码或应用密码',
                                  obscure: _obscurePass,
                                  prefixIcon: Icons.lock_outline_rounded,
                                  suffix: IconButton(
                                    onPressed: () => setState(
                                      () => _obscurePass = !_obscurePass,
                                    ),
                                    icon: Icon(
                                      _obscurePass
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 18,
                                      color: InkPalette.inkMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                const Divider(
                                  height: 1,
                                  color: InkPalette.inkRuleLight,
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '记账与切回前台时自动同步',
                                            style: inkSerif(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            lastSynced == null
                                                ? '尚未同步过'
                                                : '上次同步：${DateFormat('yyyy-MM-dd HH:mm:ss').format(lastSynced)}',
                                            style: inkSerif(
                                              fontSize: 11.5,
                                              color: InkPalette.inkFaint,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: _autoSync,
                                      activeTrackColor: InkPalette.inkSlate,
                                      onChanged: (v) =>
                                          setState(() => _autoSync = v),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _testing ? null : _test,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: InkPalette.inkSlate,
                                    backgroundColor: InkPalette.paperCard,
                                    side: const BorderSide(
                                      color: InkPalette.paperCardBorder,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                  ),
                                  child: Text(_testing ? '测试中…' : '测试连接'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: widget.controller.isSyncing
                                      ? null
                                      : _syncNow,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: InkPalette.inkSlate,
                                    backgroundColor: InkPalette.paperCard,
                                    side: const BorderSide(
                                      color: InkPalette.paperCardBorder,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                  ),
                                  child: Text(
                                    widget.controller.isSyncing
                                        ? '同步中…'
                                        : '立即同步',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _save,
                            style: FilledButton.styleFrom(
                              backgroundColor: InkPalette.inkSlate,
                              foregroundColor: InkPalette.paperTop,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: Text(
                              '保存 WebDAV 配置',
                              style: inkSerif(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: InkPalette.paperTop,
                                letterSpacing: 1.4,
                              ),
                            ),
                          ),
                          if (_statusMsg != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(13),
                              decoration: BoxDecoration(
                                color: _statusOk
                                    ? InkPalette.inkSage.withValues(alpha: 0.14)
                                    : InkPalette.cinnabar
                                        .withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                _statusMsg!,
                                style: inkSerif(
                                  fontSize: 12.5,
                                  color: _statusOk
                                      ? InkPalette.inkSlate
                                      : InkPalette.cinnabar,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ============================================================================
// 二级页 2：AI 识文灵犀（先开启再展表单 · 8 大供应商预设 + 清晰表单卡片）
// ============================================================================

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late bool _enabled;
  late String _providerId;
  late TextEditingController _baseUrlCtrl;
  late TextEditingController _apiKeyCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _contextWindowCtrl;
  late TextEditingController _visionBaseUrlCtrl;
  late TextEditingController _visionApiKeyCtrl;
  late TextEditingController _visionModelCtrl;
  late int _timeoutSeconds;
  late bool _autoUseAi;
  late bool _aiFastTrack;
  late bool _useVisionForScreenshot;
  bool _showCustomVisionEndpoint = false;

  bool _obscureKey = true;
  bool _obscureVisionKey = true;
  bool _testing = false;
  bool _loadingModels = false;
  String? _testResult;
  bool _testOk = true;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.aiConfig;
    _enabled = cfg.enabled;
    _providerId = cfg.providerId;
    _baseUrlCtrl = TextEditingController(text: cfg.baseUrl);
    _apiKeyCtrl = TextEditingController(text: cfg.apiKey);
    _modelCtrl = TextEditingController(text: cfg.model);
    _contextWindowCtrl = TextEditingController(
      text: cfg.contextWindowTokens?.toString() ?? '',
    );
    _visionBaseUrlCtrl = TextEditingController(text: cfg.visionBaseUrl);
    _visionApiKeyCtrl = TextEditingController(text: cfg.visionApiKey);
    _visionModelCtrl = TextEditingController(text: cfg.visionModel);
    _timeoutSeconds = cfg.timeoutSeconds.clamp(3, 20);
    _autoUseAi = cfg.autoUseAi;
    _aiFastTrack = cfg.aiFastTrack;
    _useVisionForScreenshot = cfg.useVisionForScreenshot;
    _showCustomVisionEndpoint = cfg.visionBaseUrl.trim().isNotEmpty ||
        cfg.visionApiKey.trim().isNotEmpty ||
        cfg.visionModel.trim().isNotEmpty;
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _contextWindowCtrl.dispose();
    _visionBaseUrlCtrl.dispose();
    _visionApiKeyCtrl.dispose();
    _visionModelCtrl.dispose();
    super.dispose();
  }

  static int? _parseContextWindowInput(String raw) {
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

  AiProviderPreset get _selectedPreset {
    return kAiProviderPresets
            .where((p) => p.id == _providerId)
            .firstOrNull ??
        kAiProviderPresets.last;
  }

  static bool _isLikelyVisionModelName(String modelName) {
    final m = modelName.trim().toLowerCase();
    return m.contains('-vl') ||
        m.contains('_vl') ||
        m.contains('vision') ||
        m.contains('glm-4v') ||
        m.contains('gemini-2') ||
        m.contains('kimi-latest') ||
        m.contains('doubao-seed-1-6');
  }

  AiParserConfig _candidate({bool? enabledOverride}) {
    final parsedCtx = _parseContextWindowInput(_contextWindowCtrl.text);
    return widget.controller.aiConfig.copyWith(
      enabled: enabledOverride ?? _enabled,
      providerId: _providerId,
      baseUrl: _baseUrlCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
      model: _modelCtrl.text.trim(),
      timeoutSeconds: _timeoutSeconds,
      autoUseAi: _autoUseAi,
      aiFastTrack: _aiFastTrack,
      contextWindowTokens: parsedCtx,
      clearContextWindowTokens: parsedCtx == null,
      useVisionForScreenshot: _useVisionForScreenshot,
      visionBaseUrl: _visionBaseUrlCtrl.text.trim(),
      visionApiKey: _visionApiKeyCtrl.text.trim(),
      visionModel: _visionModelCtrl.text.trim(),
    );
  }

  Future<void> _onToggleEnabled(bool value) async {
    setState(() {
      _enabled = value;
      _testResult = null;
    });
    if (!value) {
      await widget.controller.saveAiConfig(_candidate(enabledOverride: false));
      if (!mounted) return;
      showInkToast(
        context,
        '已切回纯离线规则解析',
        duration: const Duration(seconds: 2),
      );
    }
  }

  void _selectProvider(AiProviderPreset preset) {
    setState(() {
      _providerId = preset.id;
      if (preset.baseUrl.isNotEmpty) {
        _baseUrlCtrl.text = preset.baseUrl;
      }
      if (preset.defaultModel.isNotEmpty) {
        _modelCtrl.text = preset.defaultModel;
      }
      _testResult = null;
    });
  }

  Future<void> _save() async {
    if (_baseUrlCtrl.text.trim().isEmpty || _apiKeyCtrl.text.trim().isEmpty) {
      setState(() {
        _testOk = false;
        _testResult = '请先填写 Base URL 与 API Key';
      });
      return;
    }
    await widget.controller.saveAiConfig(_candidate(enabledOverride: true));
    if (!mounted) return;
    setState(() {
      _testOk = true;
      _testResult = 'AI 识文配置已保存，并已同步给 iOS 快捷指令使用。';
    });
    showInkToast(context, 'AI 识文配置已保存');
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final msg = await widget.controller
          .testAiConnection(_candidate(enabledOverride: true));
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = true;
        _testResult = msg;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testResult = '测试失败：$e';
      });
    }
  }

  Future<void> _fetchModels() async {
    setState(() {
      _loadingModels = true;
      _testResult = null;
    });
    try {
      final models = await widget.controller
          .fetchAvailableAiModels(_candidate(enabledOverride: true));
      if (!mounted) return;
      setState(() => _loadingModels = false);
      final picked = await _showModelPickerSheet(models);
      if (picked != null && mounted) {
        setState(() => _modelCtrl.text = picked);
        showInkToast(context, '已选择模型：$picked（别忘了点保存）');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingModels = false;
        _testOk = false;
        _testResult = '拉取模型失败：$e';
      });
    }
  }

  Future<String?> _showModelPickerSheet(List<String> models) {
    final searchCtrl = TextEditingController();
    return showModalBottomSheet<String>(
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
                  maxHeight: MediaQuery.of(ctx).size.height * 0.72,
                ),
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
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
                      '选择接口可用模型（共 ${models.length} 个）',
                      style: inkSerif(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '已优先把 flash / turbo / lite / mini / chat 等快速非思考模型排在靠前位置',
                      style: inkSerif(
                        fontSize: 11.5,
                        color: InkPalette.inkMuted,
                      ),
                    ),
                    if (models.length > 8) ...[
                      const SizedBox(height: 10),
                      InkFormField(
                        controller: searchCtrl,
                        label: '筛选模型',
                        hint: '输入关键字如 flash、turbo、chat…',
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
                            final active = _modelCtrl.text.trim() == id;
                            final probedCtx = widget.controller
                                .probedAiContextWindowFor(
                              _baseUrlCtrl.text.trim(),
                              id,
                            );
                            return InkWell(
                              onTap: () => Navigator.of(ctx).pop(id),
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
                                    if (probedCtx != null) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEEE8DA),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          AiParserConfig
                                              .formatContextWindowLabel(
                                            probedCtx,
                                          ),
                                          style: inkSerif(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: InkPalette.inkMuted,
                                            tabular: true,
                                          ),
                                        ),
                                      ),
                                    ],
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
    ).whenComplete(searchCtrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final preset = _selectedPreset;
    return _InkSubPageScaffold(
      title: 'AI 识文灵犀',
      subtitle: _useVisionForScreenshot
          ? '已启视觉识图（端侧自动打码手机号/地址/余额）· 弱网自动回退离线规则'
          : '仅传 OCR 纯文本 · 断网或超时自动回退离线规则',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
        children: [
          InkPaperSheet(
            radius: 20,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const InkIconBadge(
                  icon: Icons.auto_awesome_outlined,
                  color: InkPalette.cinnabar,
                  size: 38,
                  iconSize: 19,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '开启 AI 智能账单解析',
                        style: inkSerif(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _enabled
                            ? '当前供应商：${preset.name}'
                            : '开启后可从 8 家主流模型供应商中一键配置',
                        style: inkSerif(
                          fontSize: 11.5,
                          color: InkPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _enabled,
                  activeTrackColor: InkPalette.inkSlate,
                  onChanged: _onToggleEnabled,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: !_enabled
                ? InkPaperSheet(
                    radius: 20,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前使用内置离线中文规则引擎',
                          style: inkSerif(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '无需联网和接口费用，已覆盖微信、支付宝、淘宝、京东与主流银行短信。若想让复杂满减/外卖页面识别更精准，并自动匹配你的自定义用途与支付途径，可拨开上方开关接入 DeepSeek、通义千问或免费智谱 glm-4-flash。',
                          style: inkSerif(
                            fontSize: 12.5,
                            color: InkPalette.inkMuted,
                            height: 1.65,
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 卡片 1：供应商预设
                      InkPaperSheet(
                        radius: 20,
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '选择模型供应商（预设）',
                              style: inkSerif(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: InkPalette.inkSlate,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: kAiProviderPresets.map((item) {
                                final active = item.id == _providerId;
                                return GestureDetector(
                                  onTap: () => _selectProvider(item),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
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
                                      item.name,
                                      style: inkSerif(
                                        fontSize: 12.5,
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
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    InkPalette.inkTeal.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${preset.name}：${preset.hint}',
                                style: inkSerif(
                                  fontSize: 12,
                                  color: InkPalette.inkSlate,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 卡片 2：接口与密钥表单
                      InkPaperSheet(
                        radius: 20,
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '接口凭据与模型',
                              style: inkSerif(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: InkPalette.inkSlate,
                              ),
                            ),
                            const SizedBox(height: 14),
                            InkFormField(
                              controller: _baseUrlCtrl,
                              label: 'Base URL（OpenAI 兼容）',
                              hint: 'https://api.deepseek.com/v1',
                              prefixIcon: Icons.link_rounded,
                            ),
                            const SizedBox(height: 13),
                            InkFormField(
                              controller: _apiKeyCtrl,
                              label: 'API Key',
                              hint: 'sk-...',
                              obscure: _obscureKey,
                              prefixIcon: Icons.key_outlined,
                              suffix: IconButton(
                                onPressed: () => setState(
                                  () => _obscureKey = !_obscureKey,
                                ),
                                icon: Icon(
                                  _obscureKey
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                  color: InkPalette.inkMuted,
                                ),
                              ),
                            ),
                            const SizedBox(height: 13),
                            InkFormField(
                              controller: _modelCtrl,
                              label: '模型名称',
                              hint: 'deepseek-chat',
                              prefixIcon: Icons.memory_outlined,
                              suffix: TextButton(
                                onPressed: _loadingModels ? null : _fetchModels,
                                style: TextButton.styleFrom(
                                  foregroundColor: InkPalette.inkTeal,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  minimumSize: const Size(0, 32),
                                ),
                                child: _loadingModels
                                    ? const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          InkAiSpinner(
                                            size: 12,
                                            strokeWidth: 1.8,
                                            color: InkPalette.inkTeal,
                                          ),
                                          SizedBox(width: 4),
                                          Text('拉取中…'),
                                        ],
                                      )
                                    : Text(
                                        '拉取模型',
                                        style: inkSerif(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: InkPalette.inkTeal,
                                        ),
                                      ),
                              ),
                            ),
                            if (preset.recommendedModels.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children:
                                    preset.recommendedModels.map((modelName) {
                                  final isCurrent =
                                      _modelCtrl.text.trim() == modelName;
                                  return GestureDetector(
                                    onTap: () => setState(
                                      () => _modelCtrl.text = modelName,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? InkPalette.inkTeal
                                                .withValues(alpha: 0.16)
                                            : const Color(0xFFF6F1E6),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: isCurrent
                                              ? InkPalette.inkTeal
                                              : const Color(0xFFD9CFBC),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (_isLikelyVisionModelName(
                                            modelName,
                                          )) ...[
                                            Icon(
                                              Icons.visibility_outlined,
                                              size: 12,
                                              color: isCurrent
                                                  ? InkPalette.inkTeal
                                                  : InkPalette.inkMuted,
                                            ),
                                            const SizedBox(width: 4),
                                          ],
                                          Text(
                                            modelName,
                                            style: inkSerif(
                                              fontSize: 11.5,
                                              color: InkPalette.inkSlate,
                                              fontWeight: isCurrent
                                                  ? FontWeight.w700
                                                  : FontWeight.w400,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                            const SizedBox(height: 13),
                            Builder(
                              builder: (_) {
                                final effective = widget.controller
                                    .resolveAiContextWindow(
                                  configOverride: _candidate(),
                                );
                                final effLabel =
                                    AiParserConfig.formatContextWindowLabel(
                                  effective.tokens,
                                );
                                const ctxPresets = <(String, int?)>[
                                  ('自动', null),
                                  ('16K', 16384),
                                  ('32K', 32768),
                                  ('64K', 65536),
                                  ('128K', 128000),
                                  ('200K', 200000),
                                  ('1M', 1000000),
                                ];
                                final currentManual = _parseContextWindowInput(
                                  _contextWindowCtrl.text,
                                );
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    InkFormField(
                                      controller: _contextWindowCtrl,
                                      label: '上下文窗口长度（Tokens，可选）',
                                      hint: '留空 = 自动探测 / 按模型默认（支持填 64K / 128000）',
                                      prefixIcon: Icons.tune_rounded,
                                      onChanged: (_) => setState(() {}),
                                    ),
                                    const SizedBox(height: 7),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: ctxPresets.map((entry) {
                                        final label = entry.$1;
                                        final val = entry.$2;
                                        final active = val == null
                                            ? _contextWindowCtrl.text
                                                .trim()
                                                .isEmpty
                                            : currentManual == val;
                                        return GestureDetector(
                                          onTap: () => setState(() {
                                            _contextWindowCtrl.text =
                                                val == null ? '' : '$val';
                                          }),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: active
                                                  ? InkPalette.inkTeal
                                                      .withValues(alpha: 0.16)
                                                  : const Color(0xFFF6F1E6),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: active
                                                    ? InkPalette.inkTeal
                                                    : const Color(0xFFD9CFBC),
                                              ),
                                            ),
                                            child: Text(
                                              label,
                                              style: inkSerif(
                                                fontSize: 11,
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
                                    const SizedBox(height: 5),
                                    Text(
                                      _contextWindowCtrl.text
                                                  .trim()
                                                  .isNotEmpty &&
                                              currentManual == null
                                          ? '输入格式无效（支持 4096~4000000 或如 64K / 1M），当前按自动 $effLabel（${effective.sourceLabel}）生效'
                                          : '当前生效：$effLabel tokens（${effective.sourceLabel}；留空时会自动从 /models 与运行期报错探测，兜底按模型默认匹配）',
                                      style: inkSerif(
                                        fontSize: 11,
                                        color: _contextWindowCtrl.text
                                                    .trim()
                                                    .isNotEmpty &&
                                                currentManual == null
                                            ? InkPalette.cinnabar
                                            : InkPalette.inkMuted,
                                        height: 1.45,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF6F1E6),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFFD9CFBC),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '自动调用 AI 识别',
                                              style: inkSerif(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: InkPalette.inkSlate,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _autoUseAi
                                                  ? '开启：截屏 / 短信 / 识文自动发给 AI 解析（受网络延迟影响）'
                                                  : '关闭（推荐极速）：日常一律 0.05 秒纯本地秒出，只在你手动点「AI 重新识别」或批量复核时调 AI',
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
                                      Switch(
                                        value: _autoUseAi,
                                        activeTrackColor: InkPalette.inkSlate,
                                        onChanged: (v) =>
                                            setState(() => _autoUseAi = v),
                                      ),
                                    ],
                                  ),
                                  if (_autoUseAi) ...[
                                    const SizedBox(height: 10),
                                    Container(
                                      height: 1,
                                      color: InkPalette.inkRuleLight,
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '极速快车道（熟客与常见账单免调 AI）',
                                                style: inkSerif(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: InkPalette.inkSlate,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '熟客或明确商户 0.05 秒本地秒出；关闭则每笔必发给 AI',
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
                                        Switch(
                                          value: _aiFastTrack,
                                          activeTrackColor: InkPalette.inkSlate,
                                          onChanged: (v) =>
                                              setState(() => _aiFastTrack = v),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Container(
                                    height: 1,
                                    color: InkPalette.inkRuleLight,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '截屏视觉识图（端侧自动脱敏打码）',
                                              style: inkSerif(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: InkPalette.inkSlate,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _useVisionForScreenshot
                                                  ? '已开启：发送前在端侧自动遮盖手机号、地址、余额与状态栏，并自动识别整屏单笔与多笔账单；弱网或模型不支持时自动回退纯文本'
                                                  : '默认关闭（仅传 OCR 文字）：开启后将脱敏压缩截图直接交由支持视觉的模型精准识图（自动支持单笔与多笔）',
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
                                      Switch(
                                        value: _useVisionForScreenshot,
                                        activeTrackColor: InkPalette.inkSlate,
                                        onChanged: (v) => setState(
                                          () => _useVisionForScreenshot = v,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_useVisionForScreenshot) ...[
                                    const SizedBox(height: 8),
                                    GestureDetector(
                                      onTap: () => setState(
                                        () => _showCustomVisionEndpoint =
                                            !_showCustomVisionEndpoint,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              _showCustomVisionEndpoint
                                                  ? Icons.expand_less_rounded
                                                  : Icons.expand_more_rounded,
                                              size: 16,
                                              color: InkPalette.inkTeal,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '独立视觉接口（选填，留空复用上方主接口）',
                                              style: inkSerif(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: InkPalette.inkTeal,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (_showCustomVisionEndpoint) ...[
                                      const SizedBox(height: 8),
                                      InkFormField(
                                        controller: _visionModelCtrl,
                                        label: '视觉模型名称（留空复用主模型）',
                                        hint: '如 qwen-vl-plus / glm-4v-flash',
                                        prefixIcon: Icons.visibility_outlined,
                                      ),
                                      const SizedBox(height: 10),
                                      InkFormField(
                                        controller: _visionBaseUrlCtrl,
                                        label: '视觉 Base URL（留空复用主接口）',
                                        hint:
                                            'https://open.bigmodel.cn/api/paas/v4',
                                        prefixIcon: Icons.link_rounded,
                                      ),
                                      const SizedBox(height: 10),
                                      InkFormField(
                                        controller: _visionApiKeyCtrl,
                                        label: '视觉 API Key（留空复用主密钥）',
                                        hint: 'sk-...',
                                        obscure: _obscureVisionKey,
                                        prefixIcon: Icons.key_outlined,
                                        suffix: IconButton(
                                          onPressed: () => setState(
                                            () => _obscureVisionKey =
                                                !_obscureVisionKey,
                                          ),
                                          icon: Icon(
                                            _obscureVisionKey
                                                ? Icons.visibility_off_outlined
                                                : Icons.visibility_outlined,
                                            size: 18,
                                            color: InkPalette.inkMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Text(
                                  '超时回退：$_timeoutSeconds 秒',
                                  style: inkSerif(
                                    fontSize: 12.5,
                                    color: InkPalette.inkMuted,
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _timeoutSeconds
                                        .clamp(3, 20)
                                        .toDouble(),
                                    min: 3,
                                    max: 20,
                                    divisions: 17,
                                    activeColor: InkPalette.inkSlate,
                                    onChanged: (v) => setState(
                                      () => _timeoutSeconds = v.round(),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_timeoutSeconds <= 4)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '提示：4G/移动网络下大模型通常需要 3~6 秒返回，建议设为 6~8 秒（熟客已走 0.05 秒快车道不受此影响）。',
                                  style: inkSerif(
                                    fontSize: 11,
                                    color: InkPalette.ochre,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _testing ? null : _test,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: InkPalette.inkSlate,
                                backgroundColor: InkPalette.paperCard,
                                side: const BorderSide(
                                  color: InkPalette.paperCardBorder,
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              child: _testing
                                  ? const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        InkAiSpinner(
                                          size: 13,
                                          strokeWidth: 1.8,
                                          color: InkPalette.inkTeal,
                                        ),
                                        SizedBox(width: 6),
                                        Text('测试中…'),
                                      ],
                                    )
                                  : const Text('测试连接'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: _save,
                              style: FilledButton.styleFrom(
                                backgroundColor: InkPalette.inkSlate,
                                foregroundColor: InkPalette.paperTop,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              child: const Text('保存 AI 配置'),
                            ),
                          ),
                        ],
                      ),
                      if (_testing) ...[
                        const SizedBox(height: 12),
                        InkAiLoadingBanner(
                          title: '正在连接模型并试解析账单样张…',
                          subtitle:
                              '测试 ${_modelCtrl.text.trim().isEmpty ? "当前模型" : _modelCtrl.text.trim()} 的连通性与返回耗时',
                        ),
                      ],
                      if (_testResult != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: _testOk
                                ? InkPalette.inkSage.withValues(alpha: 0.14)
                                : InkPalette.cinnabar.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _testResult!,
                            style: inkSerif(
                              fontSize: 12.5,
                              color: _testOk
                                  ? InkPalette.inkSlate
                                  : InkPalette.cinnabar,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 二级页 3：消费用途分类管理（分组 62 款水墨图标自选 + 实时徽章预览 + 点击可编辑）
// ============================================================================

class CategoryManagerPage extends StatelessWidget {
  const CategoryManagerPage({super.key, required this.controller});

  final LedgerController controller;

  static const _inkHexPalette = [
    '#264653',
    '#2A6F7F',
    '#B53322',
    '#5E8B7E',
    '#A6754B',
    '#4F5D75',
    '#7D5A50',
    '#B77B3A',
    '#3E5C76',
    '#8C3B3B',
  ];

  static final List<(String, String)> _allIconChoices = [
    for (final g in InkPalette.categoryIconGroups) ...g.$2,
  ];

  Future<void> _showCategoryEditorSheet(
    BuildContext context, {
    ExpenseCategory? existing,
  }) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    var selectedType = existing?.type ?? TransactionType.expense;
    var selectedColorHex = existing != null &&
            _inkHexPalette.contains(existing.colorHex.toUpperCase())
        ? existing.colorHex.toUpperCase()
        : _inkHexPalette.first;
    var selectedIconKey = (existing?.iconKey != null &&
            InkPalette.selectableCategoryIcons.containsKey(existing!.iconKey))
        ? existing.iconKey!
        : (existing != null &&
                InkPalette.selectableCategoryIcons.containsKey(existing.id)
            ? existing.id
            : 'coffee');
    var selectedGroupIdx = 0; // 0 = 全部, 1..N = 分组
    String? validationError;

    final saved = await showModalBottomSheet<ExpenseCategory>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final previewColor = Color(
            int.parse('FF${selectedColorHex.replaceFirst('#', '')}', radix: 16),
          );
          final previewName = nameCtrl.text.trim().isEmpty
              ? '未命名用途'
              : nameCtrl.text.trim();
          final visibleIcons = selectedGroupIdx == 0
              ? _allIconChoices
              : InkPalette.categoryIconGroups[selectedGroupIdx - 1].$2;

          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Center(
              heightFactor: 1.0,
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: 454,
                  maxHeight: MediaQuery.of(ctx).size.height * 0.90,
                ),
                decoration: const BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(
                    top: BorderSide(color: InkPalette.paperCardBorder),
                    left: BorderSide(color: InkPalette.paperCardBorder),
                    right: BorderSide(color: InkPalette.paperCardBorder),
                  ),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: InkPalette.inkFaint.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            isEdit ? '编辑消费用途' : '新增消费用途',
                            style: inkSerif(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // 实时效果预览条
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F1E6),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: InkPalette.paperCardBorder),
                        ),
                        child: Row(
                          children: [
                            InkIconBadge(
                              icon: InkPalette.categoryIcon(
                                selectedIconKey,
                                iconKey: selectedIconKey,
                              ),
                              color: previewColor,
                              size: 42,
                              iconSize: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    previewName,
                                    style: inkSerif(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '${selectedType.label}用途 · 实时预览',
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
                      const SizedBox(height: 14),

                      // 自定义水墨支出/收入胶囊切换
                      if (!isEdit) ...[
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEDE6D8),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            children: TransactionType.values.map((t) {
                              final active = selectedType == t;
                              return Expanded(
                                child: GestureDetector(
                                  onTap: () =>
                                      setLocal(() => selectedType = t),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 9),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? InkPalette.inkSlate
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${t.label}用途',
                                      style: inkSerif(
                                        fontSize: 13,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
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
                        const SizedBox(height: 14),
                      ],

                      InkFormField(
                        controller: nameCtrl,
                        label: '用途名称',
                        hint: '例如：咖啡饮品、宠物开销、数码配件',
                        onChanged: (_) => setLocal(() => validationError = null),
                      ),
                      if (validationError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          validationError!,
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.cinnabar,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),

                      Row(
                        children: [
                          Text(
                            '挑选水墨图标',
                            style: inkSerif(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '共 ${_allIconChoices.length} 款',
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkMuted,
                              tabular: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 30,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: InkPalette.categoryIconGroups.length + 1,
                          separatorBuilder: (_, _) => const SizedBox(width: 6),
                          itemBuilder: (_, idx) {
                            final label = idx == 0
                                ? '全部'
                                : InkPalette.categoryIconGroups[idx - 1].$1;
                            final active = selectedGroupIdx == idx;
                            return GestureDetector(
                              onTap: () =>
                                  setLocal(() => selectedGroupIdx = idx),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 4,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: active
                                      ? InkPalette.inkSlate
                                      : const Color(0xFFF6F1E6),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active
                                        ? InkPalette.inkSlate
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
                                    color: active
                                        ? InkPalette.paperTop
                                        : InkPalette.inkMuted,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 224),
                        child: GridView.builder(
                          shrinkWrap: true,
                          itemCount: visibleIcons.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 5,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 1.05,
                          ),
                          itemBuilder: (_, idx) {
                            final entry = visibleIcons[idx];
                            final active = entry.$1 == selectedIconKey;
                            return GestureDetector(
                              onTap: () =>
                                  setLocal(() => selectedIconKey = entry.$1),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                decoration: BoxDecoration(
                                  color: active
                                      ? previewColor.withValues(alpha: 0.15)
                                      : const Color(0xFFF6F1E6),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active
                                        ? previewColor
                                        : const Color(0xFFE2D9C8),
                                    width: active ? 1.5 : 1,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      InkPalette.categoryIcon(
                                        entry.$1,
                                        iconKey: entry.$1,
                                      ),
                                      size: 20,
                                      color: active
                                          ? previewColor
                                          : InkPalette.inkMuted,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      entry.$2,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: inkSerif(
                                        fontSize: 9.5,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                        color: active
                                            ? previewColor
                                            : InkPalette.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 14),

                      Text(
                        '墨色印记',
                        style: inkSerif(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: InkPalette.inkSlate,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _inkHexPalette.map((hex) {
                          final active = hex == selectedColorHex;
                          final color = Color(
                            int.parse(
                              'FF${hex.replaceFirst('#', '')}',
                              radix: 16,
                            ),
                          );
                          return GestureDetector(
                            onTap: () =>
                                setLocal(() => selectedColorHex = hex),
                            child: Container(
                              width: 30,
                              height: 30,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: active
                                    ? Border.all(color: color, width: 2)
                                    : null,
                              ),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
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
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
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
                            flex: 2,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: InkPalette.inkSlate,
                                foregroundColor: InkPalette.paperTop,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              onPressed: () {
                                final name = nameCtrl.text.trim();
                                if (name.isEmpty) {
                                  setLocal(() => validationError = '请先输入消费用途名称');
                                  return;
                                }
                                if (isEdit) {
                                  Navigator.of(ctx).pop(
                                    existing.copyWith(
                                      name: name,
                                      colorHex: selectedColorHex,
                                      iconKey: selectedIconKey,
                                    ),
                                  );
                                } else {
                                  Navigator.of(ctx).pop(
                                    ExpenseCategory(
                                      id: 'cat_${DateTime.now().millisecondsSinceEpoch}',
                                      name: name,
                                      emoji: '●',
                                      colorHex: selectedColorHex,
                                      type: selectedType,
                                      sortOrder: controller.categories.length,
                                      iconKey: selectedIconKey,
                                    ),
                                  );
                                }
                              },
                              child: Text(
                                isEdit ? '保存修改' : '添入用途',
                                style: inkSerif(
                                  fontSize: 14.5,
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
          );
        },
      ),
    );

    nameCtrl.dispose();
    if (saved != null) {
      if (isEdit) {
        final updated = controller.categories
            .map((c) => c.id == saved.id ? saved : c)
            .toList();
        await controller.saveCategories(updated);
        if (!context.mounted) return;
        showInkToast(context, '已更新用途「${saved.name}」');
      } else {
        await controller.saveCategories([...controller.categories, saved]);
        if (!context.mounted) return;
        showInkToast(context, '已新增用途「${saved.name}」，iOS 敲背面弹窗将同步显示');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _InkSubPageScaffold(
      title: '消费用途分类',
      subtitle: '点任意分类可更换图标与墨色 · 同步至 iOS 快捷记账',
      trailing: GestureDetector(
        onTap: () => _showCategoryEditorSheet(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: InkPalette.cinnabar,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '+ 新增',
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.paperTop,
            ),
          ),
        ),
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final expenseCats = controller.categories
              .where((c) => c.type == TransactionType.expense)
              .toList();
          final incomeCats = controller.categories
              .where((c) => c.type == TransactionType.income)
              .toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
            children: [
              _buildGroup(context, '支出用途（${expenseCats.length} 项）', expenseCats),
              const SizedBox(height: 22),
              _buildGroup(context, '收入用途（${incomeCats.length} 项）', incomeCats),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context,
    String title,
    List<ExpenseCategory> items,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 4),
          child: Text(
            title,
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkMuted,
              letterSpacing: 1.4,
            ),
          ),
        ),
        InkPaperSheet(
          radius: 20,
          child: Column(
            children: items.asMap().entries.map((entry) {
              final idx = entry.key;
              final cat = entry.value;
              final isProtected = cat.id == 'other' || cat.id == 'refund';
              final color = InkPalette.resolveCategoryColor(
                cat.id,
                idx,
                colorHex: cat.colorHex,
              );
              return InkWell(
                onTap: () => _showCategoryEditorSheet(context, existing: cat),
                borderRadius: BorderRadius.vertical(
                  top: idx == 0 ? const Radius.circular(20) : Radius.zero,
                  bottom: idx == items.length - 1
                      ? const Radius.circular(20)
                      : Radius.zero,
                ),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
                          cat.id,
                          iconKey: cat.iconKey,
                        ),
                        color: color,
                        size: 36,
                        iconSize: 17,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          cat.name,
                          style: inkSerif(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isProtected)
                        Text(
                          '默认兜底',
                          style: inkSerif(
                            fontSize: 11,
                            color: InkPalette.inkFaint,
                          ),
                        )
                      else
                        IconButton(
                          tooltip: '删除分类',
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            final ok = await showInkConfirmSheet(
                              context: context,
                              title: '确认删除分类？',
                              message: '删除「${cat.name}」后，已有历史账单不受影响。',
                              confirmLabel: '确认删除',
                              cancelLabel: '保留',
                            );
                            if (!ok) return;
                            final updated = controller.categories
                                .where((c) => c.id != cat.id)
                                .toList();
                            await controller.saveCategories(updated);
                          },
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: InkPalette.inkFaint,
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
    );
  }
}

// ============================================================================
// 二级页 4：支付途径管理（18 款自选图标 + 自动匹配 + 点击可编辑 + 删除二次确认）
// ============================================================================

class PaymentMethodManagerPage extends StatelessWidget {
  const PaymentMethodManagerPage({super.key, required this.controller});

  final LedgerController controller;

  static const _quickSuggestions = [
    ('工商银行', '储蓄卡 / 信用卡', 'bank'),
    ('建设银行', '储蓄卡 / 信用卡', 'bank'),
    ('中信信用卡', '信用卡消费', 'credit_card'),
    ('抖音月付', '抖音商城 / 团购', 'installment'),
    ('亲情卡', '微信 / 支付宝亲情卡', 'family'),
    ('公司报销卡', '差旅与办公垫付', 'company'),
  ];

  Future<void> _showMethodEditorSheet(
    BuildContext context, {
    PaymentMethodItem? existing,
  }) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    var selectedIconKey = (existing?.iconKey != null &&
            InkPalette.selectablePaymentIcons.containsKey(existing!.iconKey))
        ? existing.iconKey!
        : InkPalette.inferDefaultPaymentIconKey(existing?.name ?? '');
    var userPickedIcon = existing?.iconKey != null;
    String? validationError;

    final saved = await showModalBottomSheet<PaymentMethodItem>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final previewName = nameCtrl.text.trim().isEmpty
              ? '未命名支付途径'
              : nameCtrl.text.trim();
          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Center(
              heightFactor: 1.0,
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: 454,
                  maxHeight: MediaQuery.of(ctx).size.height * 0.88,
                ),
                decoration: const BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(
                    top: BorderSide(color: InkPalette.paperCardBorder),
                    left: BorderSide(color: InkPalette.paperCardBorder),
                    right: BorderSide(color: InkPalette.paperCardBorder),
                  ),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: InkPalette.inkFaint.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            isEdit ? '编辑支付途径' : '新增支付途径',
                            style: inkSerif(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F1E6),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: InkPalette.paperCardBorder),
                        ),
                        child: Row(
                          children: [
                            InkIconBadge(
                              icon: InkPalette.paymentMethodIcon(
                                previewName,
                                iconKey: selectedIconKey,
                              ),
                              color: InkPalette.inkTeal,
                              size: 40,
                              iconSize: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    previewName,
                                    style: inkSerif(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    noteCtrl.text.trim().isEmpty
                                        ? '保存后同步至记账面板与 AI 识别'
                                        : noteCtrl.text.trim(),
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
                      const SizedBox(height: 14),
                      InkFormField(
                        controller: nameCtrl,
                        label: '途径名称',
                        hint: '例如：招行信用卡(6688)、家庭亲情卡',
                        onChanged: (v) => setLocal(() {
                          validationError = null;
                          if (!userPickedIcon) {
                            selectedIconKey =
                                InkPalette.inferDefaultPaymentIconKey(v);
                          }
                        }),
                      ),
                      if (validationError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          validationError!,
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.cinnabar,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      InkFormField(
                        controller: noteCtrl,
                        label: '备注说明（可选）',
                        hint: '例如：日常餐饮专用 / 尾号 6688',
                        onChanged: (_) => setLocal(() {}),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            '挑选渠道图标',
                            style: inkSerif(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '共 ${InkPalette.paymentIconChoices.length} 款',
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkMuted,
                              tabular: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: InkPalette.paymentIconChoices.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          mainAxisSpacing: 7,
                          crossAxisSpacing: 7,
                          childAspectRatio: 0.92,
                        ),
                        itemBuilder: (_, idx) {
                          final entry = InkPalette.paymentIconChoices[idx];
                          final active = entry.$1 == selectedIconKey;
                          return GestureDetector(
                            onTap: () => setLocal(() {
                              selectedIconKey = entry.$1;
                              userPickedIcon = true;
                            }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              decoration: BoxDecoration(
                                color: active
                                    ? InkPalette.inkTeal
                                        .withValues(alpha: 0.15)
                                    : const Color(0xFFF6F1E6),
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: active
                                      ? InkPalette.inkTeal
                                      : const Color(0xFFE2D9C8),
                                  width: active ? 1.5 : 1,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    InkPalette.selectablePaymentIcons[entry.$1],
                                    size: 18,
                                    color: active
                                        ? InkPalette.inkTeal
                                        : InkPalette.inkMuted,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    entry.$2,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: inkSerif(
                                      fontSize: 8.5,
                                      fontWeight: active
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: active
                                          ? InkPalette.inkTeal
                                          : InkPalette.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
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
                            flex: 2,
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
                                final name = nameCtrl.text.trim();
                                if (name.isEmpty) {
                                  setLocal(() => validationError = '请先输入支付途径名称');
                                  return;
                                }
                                if (isEdit) {
                                  Navigator.of(ctx).pop(
                                    existing.copyWith(
                                      name: name,
                                      note: noteCtrl.text.trim(),
                                      iconKey: selectedIconKey,
                                    ),
                                  );
                                } else {
                                  Navigator.of(ctx).pop(
                                    PaymentMethodItem(
                                      id: 'pm_${DateTime.now().millisecondsSinceEpoch}',
                                      name: name,
                                      note: noteCtrl.text.trim(),
                                      sortOrder:
                                          controller.paymentMethods.length,
                                      iconKey: selectedIconKey,
                                    ),
                                  );
                                }
                              },
                              child: Text(
                                isEdit ? '保存修改' : '添入途径',
                                style: inkSerif(
                                  fontSize: 14.5,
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
          );
        },
      ),
    );

    nameCtrl.dispose();
    noteCtrl.dispose();

    if (saved != null) {
      if (isEdit) {
        final updated = controller.paymentMethods
            .map((m) => m.id == saved.id ? saved : m)
            .toList();
        await controller.savePaymentMethods(updated);
        if (!context.mounted) return;
        showInkToast(context, '已更新支付途径「${saved.name}」');
      } else {
        await controller
            .savePaymentMethods([...controller.paymentMethods, saved]);
        if (!context.mounted) return;
        showInkToast(context, '已添加支付途径「${saved.name}」');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _InkSubPageScaffold(
      title: '支付途径管理',
      subtitle: '点任意渠道可更换图标与备注 · 同步至 AI 识别与云卷',
      trailing: GestureDetector(
        onTap: () => _showMethodEditorSheet(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: InkPalette.cinnabar,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '+ 新增',
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.paperTop,
            ),
          ),
        ),
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final methods = controller.paymentMethods;
          final existingNames = methods.map((m) => m.name).toSet();
          final availableQuick = _quickSuggestions
              .where((item) => !existingNames.contains(item.$1))
              .toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
            children: [
              if (availableQuick.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 8, left: 4),
                  child: Text(
                    '快捷添加常用渠道',
                    style: inkSerif(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkMuted,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: availableQuick.map((item) {
                    return GestureDetector(
                      onTap: () async {
                        await controller.savePaymentMethods([
                          ...methods,
                          PaymentMethodItem(
                            id: 'pm_${DateTime.now().microsecondsSinceEpoch}',
                            name: item.$1,
                            note: item.$2,
                            sortOrder: methods.length,
                            iconKey: item.$3,
                          ),
                        ]);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: InkPalette.paperCard,
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: InkPalette.paperCardBorder),
                        ),
                        child: Text(
                          '+ ${item.$1}',
                          style: inkSerif(
                            fontSize: 12,
                            color: InkPalette.inkSlate,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 20),
              ],
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 4),
                child: Text(
                  '已启用支付途径（${methods.length} 项）',
                  style: inkSerif(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkMuted,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              InkPaperSheet(
                radius: 20,
                child: Column(
                  children: methods.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final item = entry.value;
                    final canDelete = methods.length > 1;
                    final color = InkPalette
                        .islandColors[idx % InkPalette.islandColors.length];
                    return InkWell(
                      onTap: () =>
                          _showMethodEditorSheet(context, existing: item),
                      borderRadius: BorderRadius.vertical(
                        top: idx == 0 ? const Radius.circular(20) : Radius.zero,
                        bottom: idx == methods.length - 1
                            ? const Radius.circular(20)
                            : Radius.zero,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          border: idx > 0
                              ? const Border(
                                  top:
                                      BorderSide(color: InkPalette.inkRuleLight),
                                )
                              : null,
                        ),
                        child: Row(
                          children: [
                            InkIconBadge(
                              icon: InkPalette.paymentMethodIcon(
                                item.name,
                                iconKey: item.iconKey,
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
                                  Text(
                                    item.name,
                                    style: inkSerif(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (item.note.isNotEmpty)
                                    Text(
                                      item.note,
                                      style: inkSerif(
                                        fontSize: 11.5,
                                        color: InkPalette.inkFaint,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (canDelete)
                              IconButton(
                                tooltip: '移除支付途径',
                                visualDensity: VisualDensity.compact,
                                onPressed: () async {
                                  final ok = await showInkConfirmSheet(
                                    context: context,
                                    title: '确认移除支付途径？',
                                    message:
                                        '移除「${item.name}」后，已有历史账单记录会保留。',
                                    confirmLabel: '确认移除',
                                    cancelLabel: '保留',
                                  );
                                  if (!ok) return;
                                  final updated = methods
                                      .where((m) => m.id != item.id)
                                      .toList();
                                  await controller.savePaymentMethods(updated);
                                },
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                  color: InkPalette.inkFaint,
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
          );
        },
      ),
    );
  }
}

// ============================================================================
// 二级页 5：熟客自动归类与永不归类名单管理
// ============================================================================

class MerchantMemoryPage extends StatefulWidget {
  const MerchantMemoryPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<MerchantMemoryPage> createState() => _MerchantMemoryPageState();
}

class _MerchantMemoryPageState extends State<MerchantMemoryPage> {
  static const List<String> _ignoreQuickSuggestions = [
    '便利店',
    '超市',
    '菜市场',
    '转账',
    '红包',
    '药店',
    '快递',
    '综合商城',
  ];

  // 0 = 已学习熟客, 1 = 永不归类
  int _activeTab = 0;
  final TextEditingController _searchCtrl = TextEditingController();

  LedgerController get controller => widget.controller;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCategoryForMerchant(
    BuildContext context,
    String merchantKey,
    String currentCategoryId,
  ) async {
    final cats = controller.categories;
    final picked = await showModalBottomSheet<ExpenseCategory>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        heightFactor: 1.0,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 448,
            maxHeight: MediaQuery.of(ctx).size.height * 0.72,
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
              const SizedBox(height: 14),
              Text(
                '修改「$merchantKey」常用用途',
                style: inkSerif(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '下次识别到该商户时将按新用途自动归类',
                style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: cats.asMap().entries.map((entry) {
                      final cat = entry.value;
                      final active = cat.id == currentCategoryId;
                      final color = InkPalette.resolveCategoryColor(
                        cat.id,
                        entry.key,
                        colorHex: cat.colorHex,
                      );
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
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                InkPalette.categoryIcon(
                                  cat.id,
                                  iconKey: cat.iconKey,
                                ),
                                size: 14,
                                color: active ? InkPalette.paperTop : color,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                cat.name,
                                style: inkSerif(
                                  fontSize: 12.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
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
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (picked == null) return;
    await controller.updateMerchantRule(merchantKey, picked.id);
    if (!context.mounted) return;
    showInkToast(context, '已将「$merchantKey」归类为 ${picked.name}');
  }

  Future<void> _showAddMerchantSheet({int? initialMode}) async {
    final merchantCtrl = TextEditingController();
    var mode = initialMode ?? _activeTab; // 0 = 指定熟客归类, 1 = 永不自动归类
    final cats = controller.categories;
    var selectedCatId = cats.first.id;
    String? validationError;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Center(
              heightFactor: 1.0,
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: 454,
                  maxHeight: MediaQuery.of(ctx).size.height * 0.84,
                ),
                decoration: const BoxDecoration(
                  color: InkPalette.paperCard,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(
                    top: BorderSide(color: InkPalette.paperCardBorder),
                    left: BorderSide(color: InkPalette.paperCardBorder),
                    right: BorderSide(color: InkPalette.paperCardBorder),
                  ),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: InkPalette.inkFaint.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            mode == 0 ? '新增熟客归类规则' : '新增永不自动归类商户',
                            style: inkSerif(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEDE6D8),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: [
                            for (final item in const [
                              (0, '指定熟客归类'),
                              (1, '永不自动归类'),
                            ])
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => setLocal(() => mode = item.$1),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: mode == item.$1
                                          ? InkPalette.inkSlate
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      item.$2,
                                      style: inkSerif(
                                        fontSize: 12.5,
                                        fontWeight: mode == item.$1
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: mode == item.$1
                                            ? InkPalette.paperTop
                                            : InkPalette.inkMuted,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      InkFormField(
                        controller: merchantCtrl,
                        label: mode == 0 ? '商户名称' : '商户名称或关键词',
                        hint: mode == 0
                            ? '例如：瑞幸咖啡、星巴克、公司食堂'
                            : '例如：全家便利店、盒马、张三（含该词即忽略）',
                        prefixIcon: mode == 0
                            ? Icons.storefront_outlined
                            : Icons.block_rounded,
                        onChanged: (_) => setLocal(() => validationError = null),
                      ),
                      if (validationError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          validationError!,
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.cinnabar,
                          ),
                        ),
                      ],
                      if (mode == 0) ...[
                        const SizedBox(height: 14),
                        Text(
                          '固定归类为',
                          style: inkSerif(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: cats.asMap().entries.map((entry) {
                            final cat = entry.value;
                            final active = cat.id == selectedCatId;
                            final color = InkPalette.resolveCategoryColor(
                              cat.id,
                              entry.key,
                              colorHex: cat.colorHex,
                            );
                            return GestureDetector(
                              onTap: () =>
                                  setLocal(() => selectedCatId = cat.id),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? InkPalette.inkSlate
                                      : const Color(0xFFF6F1E6),
                                  borderRadius: BorderRadius.circular(15),
                                  border: Border.all(
                                    color: active
                                        ? InkPalette.inkSlate
                                        : const Color(0xFFD9CFBC),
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
                                      size: 13,
                                      color:
                                          active ? InkPalette.paperTop : color,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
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
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ] else ...[
                        const SizedBox(height: 10),
                        Text(
                          '加入「永不自动归类」后，该商户永远不会被自动学习、自动归类或免弹窗直记；若此前已有记忆会一并清除。',
                          style: inkSerif(
                            fontSize: 11.5,
                            color: InkPalette.inkMuted,
                            height: 1.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: InkPalette.inkSlate,
                                side: const BorderSide(color: Color(0xFFD5CBB8)),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                              child: const Text('取消'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: mode == 0
                                    ? InkPalette.inkSlate
                                    : InkPalette.cinnabar,
                                foregroundColor: InkPalette.paperTop,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                              onPressed: () {
                                final normalized = TransactionDeduplicator
                                    .normalizeMerchantKey(merchantCtrl.text);
                                if (normalized.isEmpty) {
                                  setLocal(() => validationError = '请输入有效的商户名称');
                                  return;
                                }
                                Navigator.of(ctx).pop(true);
                              },
                              child: Text(
                                mode == 0 ? '保存熟客规则' : '加入永不归类',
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
          );
        },
      ),
    );

    final rawInput = merchantCtrl.text.trim();
    merchantCtrl.dispose();
    if (confirmed != true || !mounted) return;
    if (mode == 0) {
      await controller.updateMerchantRule(rawInput, selectedCatId);
      if (!mounted) return;
      final cat = controller.findCategory(selectedCatId);
      setState(() => _activeTab = 0);
      showInkToast(context, '已新增熟客规则：「$rawInput」→ ${cat.name}');
    } else {
      await controller.ignoreMerchant(rawInput);
      if (!mounted) return;
      setState(() => _activeTab = 1);
      showInkToast(context, '已将「$rawInput」加入永不自动归类');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _InkSubPageScaffold(
      title: '熟客自动归类',
      subtitle: '管理已学习商户、永不归类名单与直记策略',
      trailing: GestureDetector(
        onTap: () => _showAddMerchantSheet(),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: InkPalette.cinnabar,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '+ 新增',
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.paperTop,
            ),
          ),
        ),
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final ai = controller.aiConfig;
          final threshold = ai.autoConfirmMerchantThreshold;
          final preferAccount = ai.preferAccountPaymentMethod;
          final allEntries = controller.merchantRules.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key));
          final allIgnored = List<String>.from(controller.ignoredMerchants)
            ..sort();
          final query = _searchCtrl.text.trim().toLowerCase();
          final filteredEntries = query.isEmpty
              ? allEntries
              : allEntries
                  .where((e) => e.key.toLowerCase().contains(query))
                  .toList();
          final filteredIgnored = query.isEmpty
              ? allIgnored
              : allIgnored
                  .where((e) => e.toLowerCase().contains(query))
                  .toList();
          final availableIgnoreQuick = _ignoreQuickSuggestions
              .where((s) => !allIgnored.contains(
                    TransactionDeduplicator.normalizeMerchantKey(s),
                  ))
              .toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
            children: [
              // 区块 1：自动归类策略（紧凑整合直记阈值 + 扣款口径）
              InkPaperSheet(
                radius: 20,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const InkIconBadge(
                          icon: Icons.bolt_rounded,
                          color: InkPalette.cinnabar,
                          size: 34,
                          iconSize: 17,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '熟客免弹窗直记',
                                style: inkSerif(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                threshold <= 0
                                    ? '每次记账弹窗确认（熟客排第 1 位推荐）'
                                    : '非忽略商户连续 $threshold 次同用途后，下次免弹窗直接入账',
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
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        for (final item in const [
                          (0, '关闭（仅置顶）'),
                          (2, '连记 2 次直记'),
                          (3, '连记 3 次直记'),
                        ]) ...[
                          if (item.$1 != 0) const SizedBox(width: 8),
                          Expanded(
                            child: GestureDetector(
                              onTap: () async {
                                await controller.saveAiConfig(
                                  ai.copyWith(
                                    autoConfirmMerchantThreshold: item.$1,
                                  ),
                                );
                                if (!context.mounted) return;
                                showInkToast(
                                  context,
                                  item.$1 == 0
                                      ? '已关闭免弹窗直记，将保留弹窗推荐'
                                      : '已开启：同商户连续 ${item.$1} 次同分类后免弹窗直记',
                                );
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: threshold == item.$1
                                      ? InkPalette.inkSlate
                                      : const Color(0xFFF6F1E6),
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: threshold == item.$1
                                        ? InkPalette.inkSlate
                                        : const Color(0xFFD9CFBC),
                                  ),
                                ),
                                child: Text(
                                  item.$2,
                                  style: inkSerif(
                                    fontSize: 11.5,
                                    fontWeight: threshold == item.$1
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: threshold == item.$1
                                        ? InkPalette.paperTop
                                        : InkPalette.inkDeep,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(height: 1, color: InkPalette.inkRuleLight),
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        Text(
                          '跨渠道扣款口径',
                          style: inkSerif(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                        const Spacer(),
                        for (final opt in const [
                          ('account', '扣款账户优先'),
                          ('channel', '支付平台优先'),
                        ]) ...[
                          if (opt.$1 == 'channel') const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () async {
                              await controller.saveAiConfig(
                                ai.copyWith(paymentAccountPreference: opt.$1),
                              );
                              if (!context.mounted) return;
                              showInkToast(
                                context,
                                opt.$1 == 'account'
                                    ? '已切换为「实际扣款账户优先」（如记为浦发银行）'
                                    : '已切换为「支付平台优先」（统一记为支付宝/微信）',
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: (opt.$1 == 'account') == preferAccount
                                    ? InkPalette.inkTeal.withValues(alpha: 0.15)
                                    : const Color(0xFFF6F1E6),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: (opt.$1 == 'account') == preferAccount
                                      ? InkPalette.inkTeal
                                      : const Color(0xFFD9CFBC),
                                ),
                              ),
                              child: Text(
                                opt.$2,
                                style: inkSerif(
                                  fontSize: 11,
                                  fontWeight:
                                      (opt.$1 == 'account') == preferAccount
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                  color: InkPalette.inkSlate,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // 区块 2：商户习惯 & 永不自动归类双分栏管理
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE6D8),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    for (final tab in [
                      (0, '已学习熟客 (${allEntries.length})'),
                      (1, '永不归类 (${allIgnored.length})'),
                    ])
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _activeTab = tab.$1),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            decoration: BoxDecoration(
                              color: _activeTab == tab.$1
                                  ? InkPalette.inkSlate
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              tab.$2,
                              style: inkSerif(
                                fontSize: 12.5,
                                fontWeight: _activeTab == tab.$1
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _activeTab == tab.$1
                                    ? InkPalette.paperTop
                                    : InkPalette.inkMuted,
                                tabular: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if ((_activeTab == 0 && allEntries.length > 4) ||
                  (_activeTab == 1 && allIgnored.length > 4)) ...[
                InkFormField(
                  controller: _searchCtrl,
                  label: '筛选商户',
                  hint: '输入关键字快速定位…',
                  prefixIcon: Icons.search_rounded,
                  suffix: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          onPressed: () => setState(() => _searchCtrl.clear()),
                        ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
              ],

              if (_activeTab == 0)
                InkPaperSheet(
                  radius: 20,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '点分类可改用途 · 点禁用移入永不归类 · 点删除彻底清除',
                              style: inkSerif(
                                fontSize: 11,
                                color: InkPalette.inkMuted,
                              ),
                            ),
                          ),
                          if (allEntries.isNotEmpty)
                            GestureDetector(
                              onTap: () async {
                                final ok = await showInkConfirmSheet(
                                  context: context,
                                  title: '清空全部熟客记忆？',
                                  message:
                                      '将彻底清除当前 ${allEntries.length} 家商户的自动归类规则（并同步云端），已有历史账单不受影响。',
                                  confirmLabel: '确认清空',
                                  cancelLabel: '保留',
                                );
                                if (!ok || !context.mounted) return;
                                await controller.clearAllMerchantRules();
                                if (!context.mounted) return;
                                showInkToast(context, '已清空全部熟客归类习惯');
                              },
                              child: Text(
                                '清空全部',
                                style: inkSerif(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: InkPalette.cinnabar,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (filteredEntries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              allEntries.isEmpty
                                  ? '暂无已学习的商户习惯；记账后会自动记住，或点右上角「+ 新增」手动指定。'
                                  : '未找到包含「${_searchCtrl.text.trim()}」的熟客规则',
                              textAlign: TextAlign.center,
                              style: inkSerif(
                                fontSize: 12.5,
                                color: InkPalette.inkMuted,
                                height: 1.6,
                              ),
                            ),
                          ),
                        )
                      else
                        ...filteredEntries.map((entry) {
                          final cat = controller.findCategory(entry.value);
                          final catColor = InkPalette.resolveCategoryColor(
                            cat.id,
                            0,
                            colorHex: cat.colorHex,
                          );
                          final isPlatform = TransactionDeduplicator
                              .isMultiCategoryPlatform(entry.key);
                          final streak =
                              controller.consecutiveStreakForMerchantKey(
                            entry.key,
                            entry.value,
                          );
                          final autoActive =
                              !isPlatform && threshold > 0 && streak >= threshold;
                          final statusLabel = isPlatform
                              ? '综合平台 · 保留弹窗'
                              : autoActive
                                  ? '已连记 $streak 次 · 免弹窗直记'
                                  : threshold > 0
                                      ? '已记 $streak/$threshold 次'
                                      : '弹窗置顶推荐';
                          return Container(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            decoration: const BoxDecoration(
                              border: Border(
                                top: BorderSide(color: InkPalette.inkRuleLight),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.key,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: inkSerif(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        statusLabel,
                                        style: inkSerif(
                                          fontSize: 11,
                                          color: autoActive
                                              ? InkPalette.inkTeal
                                              : InkPalette.inkFaint,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => _pickCategoryForMerchant(
                                    context,
                                    entry.key,
                                    entry.value,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF6F1E6),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: const Color(0xFFD9CFBC),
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
                                          size: 13,
                                          color: catColor,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          cat.name,
                                          style: inkSerif(
                                            fontSize: 11.5,
                                            color: InkPalette.inkSlate,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '设为永不自动归类',
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  onPressed: () async {
                                    await controller.ignoreMerchant(entry.key);
                                    if (!context.mounted) return;
                                    showInkToast(
                                      context,
                                      '已将「${entry.key}」加入永不自动归类，后续不再学习或直记',
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.block_rounded,
                                    size: 16,
                                    color: InkPalette.ochre,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '彻底删除该商户习惯',
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  onPressed: () async {
                                    await controller
                                        .deleteMerchantRule(entry.key);
                                    if (!context.mounted) return;
                                    showInkToast(
                                      context,
                                      '已彻底删除「${entry.key}」的归类习惯',
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 17,
                                    color: InkPalette.cinnabar,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                )
              else
                InkPaperSheet(
                  radius: 20,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '加入此名单的商户永远不会自动学习、自动归类或免弹窗直记（支持关键词包含匹配，例如填「便利店」可排除所有分店）。',
                        style: inkSerif(
                          fontSize: 11.5,
                          color: InkPalette.inkMuted,
                          height: 1.55,
                        ),
                      ),
                      if (availableIgnoreQuick.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          '快捷加入常见多品类词',
                          style: inkSerif(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: availableIgnoreQuick.map((kw) {
                            return GestureDetector(
                              onTap: () async {
                                await controller.ignoreMerchant(kw);
                                if (!context.mounted) return;
                                showInkToast(context, '已将「$kw」加入永不自动归类');
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF6F1E6),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFD9CFBC),
                                  ),
                                ),
                                child: Text(
                                  '+ $kw',
                                  style: inkSerif(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: InkPalette.inkSlate,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (filteredIgnored.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: Text(
                              allIgnored.isEmpty
                                  ? '暂无手动排除的商户；可点上方快捷词，或在「已学习熟客」行尾点禁用图标一键加入。'
                                  : '未找到包含「${_searchCtrl.text.trim()}」的忽略词',
                              textAlign: TextAlign.center,
                              style: inkSerif(
                                fontSize: 12,
                                color: InkPalette.inkMuted,
                                height: 1.6,
                              ),
                            ),
                          ),
                        )
                      else
                        ...filteredIgnored.map((kw) {
                          return Container(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            decoration: const BoxDecoration(
                              border: Border(
                                top: BorderSide(color: InkPalette.inkRuleLight),
                              ),
                            ),
                            child: Row(
                              children: [
                                const InkIconBadge(
                                  icon: Icons.block_rounded,
                                  color: InkPalette.cinnabar,
                                  size: 30,
                                  iconSize: 15,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        kw,
                                        style: inkSerif(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        '永不自动学习与直记',
                                        style: inkSerif(
                                          fontSize: 10.5,
                                          color: InkPalette.inkFaint,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    await controller.unignoreMerchant(kw);
                                    if (!context.mounted) return;
                                    showInkToast(context, '已将「$kw」移出永不归类名单');
                                  },
                                  child: Text(
                                    '恢复学习',
                                    style: inkSerif(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: InkPalette.inkTeal,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F1E6),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '内置保护：淘宝、京东、拼多多、美团、抖音、山姆、盒马、转账等综合平台默认也会保留弹窗确认，防止跨品类误归。',
                          style: inkSerif(
                            fontSize: 11,
                            color: InkPalette.inkMuted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
