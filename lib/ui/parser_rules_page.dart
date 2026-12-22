import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'diagnostic_logs_page.dart';
import 'ink_theme.dart';

/// 独立二级页：识账规则（留白分组列表 + 底部抽屉交互 + 标题旁按需「?」说明 + 右上角「···」工具菜单）。
/// 每次增删改均即时生效于 Flutter 与 iOS 快捷指令，并自动静默同步至 WebDAV。
class ParserRulesPage extends StatefulWidget {
  const ParserRulesPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<ParserRulesPage> createState() => _ParserRulesPageState();
}

class _ParserRulesPageState extends State<ParserRulesPage> {
  static const List<String> _presetHabits = [
    '忽略押金、冻结与预授权金额',
    '微信群收款优先归入餐饮美食',
    '电商订单优先按具体商品名分类',
    '忽略原价与未生效优惠券',
  ];

  static const List<(String, String)> _presetAliases = [
    ('北京三快在线', '美团'),
    ('上海拉扎斯', '饿了么'),
    ('上海寻梦', '拼多多'),
    ('小桔科技', '滴滴出行'),
  ];

  static const List<String> _presetNoiseWords = [
    '押金',
    '预授权',
    '冻结金额',
    '保证金',
    '保费试算',
    '可用额度',
  ];

  static const List<String> _presetNonTxWords = [
    '物流进度',
    '待付款详情',
    '运费险说明',
    '订单评价',
    '退款政策',
  ];

  bool _syncing = false;
  bool _uploadingDebug = false;

  LedgerController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.refreshLastScreenshotDebugSample();
  }

  List<String> _habitLines(String raw) {
    return raw
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _commitHotfix(
    ParserHotfixConfig next,
    String toast, {
    bool silent = false,
  }) async {
    try {
      await controller.saveParserHotfix(next, pushToCloud: true);
      if (!mounted || silent) return;
      showInkToast(context, toast);
    } catch (_) {
      if (!mounted || silent) return;
      showInkToast(context, '$toast（本地已生效，云端稍后同步）');
    }
  }

  Future<void> _pullFromCloud() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final msg = await controller.pullParserHotfixFromCloud();
      if (!mounted) return;
      showInkToast(context, msg);
    } catch (e) {
      if (!mounted) return;
      showInkToast(context, '拉取失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _uploadDebugSample() async {
    if (_uploadingDebug) return;
    setState(() => _uploadingDebug = true);
    try {
      await controller.refreshLastScreenshotDebugSample();
      final msg = await controller.uploadLastScreenshotDebugSample();
      if (!mounted) return;
      showInkToast(context, msg, duration: const Duration(seconds: 3));
    } catch (e) {
      if (!mounted) return;
      showInkToast(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _uploadingDebug = false);
    }
  }

  /// 点击标题旁「?」按需弹出的通俗说明抽屉（平时绝不常显占用主屏）
  Future<void> _showHelpSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _InkSheetContainer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetHandle(),
            const SizedBox(height: 14),
            Text(
              '识账规则是干嘛用的？',
              style: inkSerif(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: InkPalette.inkSlate,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '平时完全可以留空，系统会自动记账。只有遇到某类账单反复认错时，来这里添一条，以后就不再错，且无需重装 App、自动同步到云端：',
              style: inkSerif(
                fontSize: 12.5,
                color: InkPalette.inkMuted,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 12),
            const _HelpItemCard(
              title: '1. 教 AI 按你的习惯记账',
              detail: '写一句大白话（如「微信群收款算餐饮」），AI 识图和识文时优先照办。',
            ),
            const SizedBox(height: 8),
            const _HelpItemCard(
              title: '2. 长店名自动改简称',
              detail: '把「北京三快在线」这类收款主体名自动替换成顺眼的「美团」。',
            ),
            const SizedBox(height: 8),
            const _HelpItemCard(
              title: '3. 屏蔽干扰词（防误记）',
              detail: '遇到「押金 / 预授权」不算消费，遇到「物流进度 / 待付款」直接跳过。',
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: FilledButton.styleFrom(
                backgroundColor: InkPalette.inkSlate,
                foregroundColor: InkPalette.paperTop,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
              child: Text(
                '知道了',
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
    );
  }

  /// 右上角「···」隐蔽工具抽屉（云端刷新 + 截屏脱敏诊断归档）
  Future<void> _showMoreMenu() async {
    await controller.refreshLastScreenshotDebugSample();
    if (!mounted) return;
    final cloudReady = controller.cloudConfig.isReady;
    final sample = controller.lastScreenshotDebug;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _InkSheetContainer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetHandle(),
            const SizedBox(height: 10),
            InkWell(
              onTap: !cloudReady || _syncing
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      _pullFromCloud();
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '从云端刷新规则',
                            style: inkSerif(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: cloudReady
                                  ? InkPalette.inkSlate
                                  : InkPalette.inkFaint,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cloudReady
                                ? '拉取其他设备或云端编辑过的最新规则'
                                : '请先开启 WebDAV 云端同步',
                            style: inkSerif(
                              fontSize: 11.5,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'WebDAV',
                      style: inkSerif(fontSize: 11.5, color: InkPalette.inkFaint),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: InkPalette.inkRuleLight),
            InkWell(
              onTap: () {
                Navigator.of(ctx).pop();
                if (sample == null) {
                  showInkToast(context, '暂无最近截屏记录，触发一次截屏记账后即可查看');
                } else {
                  _showDebugPreviewSheet(sample);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '导出最近一次截屏诊断',
                            style: inkSerif(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '遇到认错的截屏时，可把脱敏纯文本存到云端排查',
                            style: inkSerif(
                              fontSize: 11.5,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      sample == null ? '暂无' : '查看 ›',
                      style: inkSerif(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: sample == null
                            ? InkPalette.inkFaint
                            : InkPalette.inkTeal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: InkPalette.inkRuleLight),
            InkWell(
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DiagnosticLogsPage(controller: controller),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '查看运行诊断日志',
                            style: inkSerif(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: InkPalette.inkSlate,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '逐阶段排查截屏卡死、Vision OCR 耗时与内存峰值',
                            style: inkSerif(
                              fontSize: 11.5,
                              color: InkPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      controller.diagnosticIssueCount > 0
                          ? '异常 ${controller.diagnosticIssueCount} ›'
                          : '查看 ›',
                      style: inkSerif(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: controller.diagnosticIssueCount > 0
                            ? InkPalette.cinnabar
                            : InkPalette.inkTeal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: OutlinedButton.styleFrom(
                foregroundColor: InkPalette.inkSlate,
                side: const BorderSide(color: Color(0xFFD5CBB8)),
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showDebugPreviewSheet(ScreenshotDebugSample sample) async {
    final cloudReady = controller.cloudConfig.isReady;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _InkSheetContainer(
        maxHeightFraction: 0.72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SheetHandle(),
            const SizedBox(height: 14),
            Text(
              '最近一次截屏脱敏摘要',
              style: inkSerif(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: InkPalette.inkSlate,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${DateFormat('MM-dd HH:mm').format(sample.capturedAt)} · 识别 ${sample.itemCount} 笔 · 手机号与单号已自动打码',
              style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
            ),
            if (sample.parsedSummary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                sample.parsedSummary,
                style: inkSerif(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: InkPalette.inkTeal,
                ),
              ),
            ],
            if (sample.emptyReason != null &&
                sample.emptyReason!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '跳过原因：${sample.emptyReason}',
                style: inkSerif(fontSize: 12, color: InkPalette.ochre),
              ),
            ],
            const SizedBox(height: 10),
            Flexible(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF6F1E6),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFD9CFBC)),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    sample.ocrText.isEmpty ? '（无文本内容）' : sample.ocrText,
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkSlate,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: InkPalette.inkSlate,
                      side: const BorderSide(color: Color(0xFFD5CBB8)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: const Text('关闭'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: (!cloudReady || _uploadingDebug)
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            _uploadDebugSample();
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: InkPalette.inkSlate,
                      foregroundColor: InkPalette.paperTop,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: Text(cloudReady ? '归档到云端' : '未开启 WebDAV'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showHabitSheet({int? editIndex, String? initialText}) async {
    final ctrl = TextEditingController(text: initialText ?? '');
    final isEdit = editIndex != null;
    final currentLines = _habitLines(controller.parserHotfix.aiPromptAppend);
    final presets = _presetHabits
        .where((p) => !currentLines.contains(p))
        .toList();
    String? err;

    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => _InkSheetContainer(
          withKeyboardPadding: true,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SheetHandle(),
                const SizedBox(height: 14),
                Text(
                  isEdit ? '修改 AI 习惯' : '添加一条习惯',
                  style: inkSerif(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                  ),
                ),
                if (!isEdit && presets.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '点选常用习惯（直接生效）',
                    style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
                  ),
                  const SizedBox(height: 8),
                  for (final p in presets) ...[
                    GestureDetector(
                      onTap: () => Navigator.of(ctx).pop(p),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 7),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F1E6),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFDCD2BF)),
                        ),
                        child: Text(
                          '+ $p',
                          style: inkSerif(
                            fontSize: 12.5,
                            color: InkPalette.inkSlate,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  const Divider(height: 1, color: InkPalette.inkRuleLight),
                ],
                const SizedBox(height: 12),
                InkFormField(
                  controller: ctrl,
                  label: '自定义一句话要求',
                  hint: '例如：美团团购券统一归入餐饮美食',
                  maxLines: 2,
                  onChanged: (_) => setLocal(() => err = null),
                ),
                if (err != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    err!,
                    style: inkSerif(fontSize: 11.5, color: InkPalette.cinnabar),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: InkPalette.inkSlate,
                          side: const BorderSide(color: Color(0xFFD5CBB8)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () {
                          final v = ctrl.text.trim().replaceAll('\n', ' ');
                          if (v.isEmpty) {
                            setLocal(() => err = '请写一句你的记账习惯');
                            return;
                          }
                          Navigator.of(ctx).pop(v);
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.inkSlate,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('保存'),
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
    ctrl.dispose();

    if (result == null || result.isEmpty || !mounted) return;
    final lines = _habitLines(controller.parserHotfix.aiPromptAppend);
    if (editIndex != null && editIndex >= 0 && editIndex < lines.length) {
      lines[editIndex] = result;
    } else if (!lines.contains(result)) {
      lines.add(result);
    }
    await _commitHotfix(
      controller.parserHotfix.copyWith(aiPromptAppend: lines.join('\n')),
      isEdit ? '已更新习惯' : '已添加习惯',
    );
  }

  Future<void> _showAliasSheet({
    String? initialRaw,
    String? initialDisplay,
  }) async {
    final rawCtrl = TextEditingController(text: initialRaw ?? '');
    final dispCtrl = TextEditingController(text: initialDisplay ?? '');
    final isEdit = initialRaw != null;
    final presets = _presetAliases
        .where((p) => !controller.parserHotfix.merchantAliases.containsKey(p.$1))
        .toList();
    String? err;

    final result = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => _InkSheetContainer(
          withKeyboardPadding: true,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _SheetHandle(),
                const SizedBox(height: 14),
                Text(
                  isEdit ? '修改店名替换' : '添加店名替换',
                  style: inkSerif(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: InkPalette.inkSlate,
                  ),
                ),
                if (!isEdit && presets.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '常用收款主体点选即添',
                    style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in presets)
                        GestureDetector(
                          onTap: () => Navigator.of(ctx).pop(p),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF6F1E6),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0xFFDCD2BF),
                              ),
                            ),
                            child: Text(
                              '${p.$1} → ${p.$2}',
                              style: inkSerif(
                                fontSize: 12,
                                color: InkPalette.inkSlate,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: InkPalette.inkRuleLight),
                ],
                const SizedBox(height: 12),
                InkFormField(
                  controller: rawCtrl,
                  label: '识别到的原店名 / 收款主体',
                  hint: '例：园区科技餐饮主体',
                  onChanged: (_) => setLocal(() => err = null),
                ),
                const SizedBox(height: 10),
                InkFormField(
                  controller: dispCtrl,
                  label: '统一显示为',
                  hint: '例：公司食堂',
                  onChanged: (_) => setLocal(() => err = null),
                ),
                if (err != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    err!,
                    style: inkSerif(fontSize: 11.5, color: InkPalette.cinnabar),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: InkPalette.inkSlate,
                          side: const BorderSide(color: Color(0xFFD5CBB8)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () {
                          final r = rawCtrl.text.trim();
                          final d = dispCtrl.text.trim();
                          if (r.isEmpty || d.isEmpty) {
                            setLocal(() => err = '请填完整原店名与简称');
                            return;
                          }
                          Navigator.of(ctx).pop((r, d));
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.inkSlate,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text('保存'),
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
    rawCtrl.dispose();
    dispCtrl.dispose();

    if (result == null || !mounted) return;
    final nextAliases = Map<String, String>.from(
      controller.parserHotfix.merchantAliases,
    );
    if (initialRaw != null && initialRaw != result.$1) {
      nextAliases.remove(initialRaw);
    }
    nextAliases[result.$1] = result.$2;
    await _commitHotfix(
      controller.parserHotfix.copyWith(merchantAliases: nextAliases),
      '已保存：${result.$1} → ${result.$2}',
    );
  }

  /// 忽略词汇底部抽屉：点选开关 + 自定义添加，主屏零药丸堆叠
  Future<void> _showKeywordSheet({required bool isNoiseAmount}) async {
    final customCtrl = TextEditingController();
    final presets = isNoiseAmount ? _presetNoiseWords : _presetNonTxWords;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AnimatedBuilder(
        animation: controller,
        builder: (ctx, _) {
          final hf = controller.parserHotfix;
          final activeList = isNoiseAmount
              ? hf.extraNoiseAmountWords
              : hf.extraNonTransactionKeywords;
          final allChoices = <String>{...activeList, ...presets}.toList();

          Future<void> toggleWord(String w) async {
            final next = List<String>.from(activeList);
            final added = !next.contains(w);
            if (added) {
              next.add(w);
            } else {
              next.remove(w);
            }
            await _commitHotfix(
              isNoiseAmount
                  ? hf.copyWith(extraNoiseAmountWords: next)
                  : hf.copyWith(extraNonTransactionKeywords: next),
              added ? '已添加「$w」' : '已取消「$w」',
              silent: true,
            );
          }

          return _InkSheetContainer(
            withKeyboardPadding: true,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _SheetHandle(),
                  const SizedBox(height: 14),
                  Text(
                    isNoiseAmount ? '不把这些金额算作消费' : '看到这些页面直接跳过',
                    style: inkSerif(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.inkSlate,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isNoiseAmount
                        ? '勾选后，含这些词的金额行（如押金）不会被误记为实付款'
                        : '勾选后，截屏命中这些页面且无实付凭证时直接跳过不弹窗',
                    style: inkSerif(
                      fontSize: 11.5,
                      color: InkPalette.inkMuted,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final w in allChoices)
                        GestureDetector(
                          onTap: () => toggleWord(w),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: activeList.contains(w)
                                  ? InkPalette.inkSlate
                                  : const Color(0xFFF6F1E6),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: activeList.contains(w)
                                    ? InkPalette.inkSlate
                                    : const Color(0xFFDCD2BF),
                              ),
                            ),
                            child: Text(
                              activeList.contains(w) ? '✓ $w' : w,
                              style: inkSerif(
                                fontSize: 12.5,
                                fontWeight: activeList.contains(w)
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: activeList.contains(w)
                                    ? InkPalette.paperTop
                                    : InkPalette.inkSlate,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: InkFormField(
                          controller: customCtrl,
                          label: '自定义词汇',
                          hint: isNoiseAmount ? '输入其他干扰词…' : '输入页面关键词…',
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final w = customCtrl.text.trim();
                          if (w.isEmpty) return;
                          customCtrl.clear();
                          if (!activeList.contains(w)) {
                            await toggleWord(w);
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: InkPalette.inkSlate,
                          foregroundColor: InkPalette.paperTop,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('添加'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: InkPalette.inkSlate,
                      side: const BorderSide(color: Color(0xFFD5CBB8)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    customCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFDED8CA),
      body: InkPaperViewport(
        child: SafeArea(
          child: Column(
            children: [
              // 极简导航栏：返回 + 标题 + 轻巧「?」说明按钮 + 右上角「···」更多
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
                      child: Row(
                        children: [
                          Text(
                            '识账规则',
                            style: inkSerif(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const SizedBox(width: 2),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _showHelpSheet,
                            child: Tooltip(
                              message: '识账规则说明',
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: InkPalette.inkFaint,
                                      width: 1.1,
                                    ),
                                  ),
                                  child: Text(
                                    '?',
                                    style: inkSerif(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: InkPalette.inkMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '更多操作',
                      onPressed: _showMoreMenu,
                      icon: const Icon(
                        Icons.more_horiz_rounded,
                        size: 22,
                        color: InkPalette.inkSlate,
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: InkPalette.inkRuleLight),
              Expanded(
                child: AnimatedBuilder(
                  animation: controller,
                  builder: (context, _) {
                    final hf = controller.parserHotfix;
                    final habits = _habitLines(hf.aiPromptAppend);
                    final aliases = hf.merchantAliases.entries.toList()
                      ..sort((a, b) => a.key.compareTo(b.key));
                    final noiseWords = hf.extraNoiseAmountWords;
                    final nonTxWords = hf.extraNonTransactionKeywords;

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 36),
                      children: [
                        // 分组 1：教 AI 按你的习惯记账
                        const _SectionHeader(
                          title: '教 AI 按你的习惯记账',
                          subtitle: '大白话写一句，AI 识图和识文时优先照办',
                        ),
                        const SizedBox(height: 8),
                        InkPaperSheet(
                          radius: 20,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(19),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                for (var i = 0; i < habits.length; i++) ...[
                                  if (i > 0)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 16),
                                      child: Divider(
                                        height: 1,
                                        color: InkPalette.inkRuleLight,
                                      ),
                                    ),
                                  InkWell(
                                    onTap: () => _showHabitSheet(
                                      editIndex: i,
                                      initialText: habits[i],
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        8,
                                        12,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              habits[i],
                                              style: inkSerif(
                                                fontSize: 13.5,
                                                color: InkPalette.inkDeep,
                                                height: 1.4,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () {
                                              final next =
                                                  List<String>.from(habits)
                                                    ..removeAt(i);
                                              _commitHotfix(
                                                hf.copyWith(
                                                  aiPromptAppend:
                                                      next.join('\n'),
                                                ),
                                                '已移除该条习惯',
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 16,
                                              color: InkPalette.inkFaint,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                if (habits.isNotEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 16),
                                    child: Divider(
                                      height: 1,
                                      color: InkPalette.inkRuleLight,
                                    ),
                                  ),
                                InkWell(
                                  onTap: () => _showHabitSheet(),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 13,
                                    ),
                                    child: Text(
                                      '+ 添加一条习惯',
                                      style: inkSerif(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: InkPalette.inkTeal,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // 分组 2：长店名自动改简称
                        const _SectionHeader(
                          title: '长店名自动改简称',
                          subtitle: '把难懂的收款主体名（如「北京三快在线」）统一记成常用名',
                        ),
                        const SizedBox(height: 8),
                        InkPaperSheet(
                          radius: 20,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(19),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                for (var i = 0; i < aliases.length; i++) ...[
                                  if (i > 0)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 16),
                                      child: Divider(
                                        height: 1,
                                        color: InkPalette.inkRuleLight,
                                      ),
                                    ),
                                  InkWell(
                                    onTap: () => _showAliasSheet(
                                      initialRaw: aliases[i].key,
                                      initialDisplay: aliases[i].value,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        8,
                                        12,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              aliases[i].key,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: inkSerif(
                                                fontSize: 13.5,
                                                color: InkPalette.inkDeep,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '→ ${aliases[i].value}',
                                            style: inkSerif(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: InkPalette.inkTeal,
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () {
                                              final next =
                                                  Map<String, String>.from(
                                                hf.merchantAliases,
                                              )..remove(aliases[i].key);
                                              _commitHotfix(
                                                hf.copyWith(
                                                  merchantAliases: next,
                                                ),
                                                '已移除「${aliases[i].key}」',
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 16,
                                              color: InkPalette.inkFaint,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                if (aliases.isNotEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 16),
                                    child: Divider(
                                      height: 1,
                                      color: InkPalette.inkRuleLight,
                                    ),
                                  ),
                                InkWell(
                                  onTap: () => _showAliasSheet(),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 13,
                                    ),
                                    child: Text(
                                      '+ 添加店名替换',
                                      style: inkSerif(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: InkPalette.inkTeal,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // 分组 3：屏蔽干扰词（防误记）
                        const _SectionHeader(
                          title: '屏蔽干扰词（防误记）',
                          subtitle: '防止把押金、预授权或非账单页面错记成支出',
                        ),
                        const SizedBox(height: 8),
                        InkPaperSheet(
                          radius: 20,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(19),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                children: [
                                InkWell(
                                  onTap: () =>
                                      _showKeywordSheet(isNoiseAmount: true),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 14,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '不把这些金额算作消费',
                                                style: inkSerif(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: InkPalette.inkDeep,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                noiseWords.isEmpty
                                                    ? '暂未设置'
                                                    : noiseWords.join('、'),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: inkSerif(
                                                  fontSize: 11.5,
                                                  color: InkPalette.inkMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${noiseWords.length} 词',
                                          style: inkSerif(
                                            fontSize: 12.5,
                                            color: InkPalette.inkMuted,
                                            tabular: true,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 18,
                                          color: InkPalette.inkFaint,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.only(left: 16),
                                  child: Divider(
                                    height: 1,
                                    color: InkPalette.inkRuleLight,
                                  ),
                                ),
                                InkWell(
                                  onTap: () =>
                                      _showKeywordSheet(isNoiseAmount: false),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 14,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '看到这些页面直接跳过',
                                                style: inkSerif(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: InkPalette.inkDeep,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                nonTxWords.isEmpty
                                                    ? '暂未设置'
                                                    : nonTxWords.join('、'),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: inkSerif(
                                                  fontSize: 11.5,
                                                  color: InkPalette.inkMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${nonTxWords.length} 词',
                                          style: inkSerif(
                                            fontSize: 12.5,
                                            color: InkPalette.inkMuted,
                                            tabular: true,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 18,
                                          color: InkPalette.inkFaint,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Center(
                          child: Text(
                            controller.cloudConfig.isReady
                                ? '改动后即时生效，并自动同步至 WebDAV'
                                : '改动后即时生效于本机截屏与通知记账',
                            style: inkSerif(
                              fontSize: 11,
                              color: InkPalette.inkFaint,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: inkSerif(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: inkSerif(fontSize: 11, color: InkPalette.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 38,
        height: 3.5,
        decoration: BoxDecoration(
          color: InkPalette.inkFaint.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _HelpItemCard extends StatelessWidget {
  const _HelpItemCard({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F1E6),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDCD2BF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: inkSerif(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
            ),
          ),
          const SizedBox(height: 3),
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
    );
  }
}

class _InkSheetContainer extends StatelessWidget {
  const _InkSheetContainer({
    required this.child,
    this.withKeyboardPadding = false,
    this.maxHeightFraction = 0.82,
  });

  final Widget child;
  final bool withKeyboardPadding;
  final double maxHeightFraction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: withKeyboardPadding
            ? MediaQuery.of(context).viewInsets.bottom
            : 0,
      ),
      child: Center(
        heightFactor: 1.0,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 454,
            maxHeight: MediaQuery.of(context).size.height * maxHeightFraction,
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
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
          child: Material(
            type: MaterialType.transparency,
            child: child,
          ),
        ),
      ),
    );
  }
}
