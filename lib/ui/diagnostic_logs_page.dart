import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/diagnostic_log.dart';
import '../state/ledger_controller.dart';
import 'ink_theme.dart';

enum _DiagnosticFilter {
  all('全部'),
  abnormal('异常与中断'),
  iosShortcuts('截屏与快捷指令'),
  aiAndSync('AI 与同步');

  const _DiagnosticFilter(this.label);
  final String label;
}

/// 独立二级页：运行诊断日志（逐阶段 fsync 落盘追踪、物理内存峰值监控、疑似卡死/Jetsam 强杀自动定位、一键复制与 WebDAV 归档）。
class DiagnosticLogsPage extends StatefulWidget {
  const DiagnosticLogsPage({super.key, required this.controller});

  final LedgerController controller;

  @override
  State<DiagnosticLogsPage> createState() => _DiagnosticLogsPageState();
}

class _DiagnosticLogsPageState extends State<DiagnosticLogsPage>
    with WidgetsBindingObserver {
  _DiagnosticFilter _filter = _DiagnosticFilter.all;
  final Set<String> _expandedKeys = <String>{};
  bool _refreshing = false;
  bool _uploading = false;

  LedgerController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await controller.refreshDiagnosticLogs();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _copyAllReport() async {
    final text = controller.exportDiagnosticLogReport();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showInkToast(
      context,
      '已复制脱敏运行诊断报告（共 ${controller.diagnosticSessions.length} 条轨迹），可直接粘贴排查',
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _copySingleSession(DiagnosticRunSession session) async {
    final text = DiagnosticRunSession.formatPlainTextReport(
      sessions: [session],
      runtimeInfo: controller.runtimeDiagnostics,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showInkToast(context, '已复制本条「${session.title}」运行轨迹');
  }

  Future<void> _uploadReport() async {
    if (_uploading) return;
    setState(() => _uploading = true);
    try {
      final msg = await controller.uploadDiagnosticLogReport();
      if (!mounted) return;
      showInkToast(context, msg, duration: const Duration(seconds: 3));
    } catch (e) {
      if (!mounted) return;
      showInkToast(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showInkConfirmSheet(
      context: context,
      title: '清空运行诊断日志？',
      message: '将清空本机已记录的全部诊断轨迹，不影响账单数据与任何配置。',
      confirmLabel: '确认清空',
      cancelLabel: '保留',
    );
    if (!ok || !mounted) return;
    await controller.clearDiagnosticLogs();
    if (!mounted) return;
    setState(() => _expandedKeys.clear());
    showInkToast(context, '已清空运行诊断日志');
  }

  List<DiagnosticRunSession> _applyFilter(List<DiagnosticRunSession> all) {
    switch (_filter) {
      case _DiagnosticFilter.all:
        return all;
      case _DiagnosticFilter.abnormal:
        return all.where((s) => s.hasWarningOrError).toList();
      case _DiagnosticFilter.iosShortcuts:
        return all.where((s) => s.isIosShortcutRun || s.source == 'ios_app').toList();
      case _DiagnosticFilter.aiAndSync:
        return all
            .where(
              (s) =>
                  s.source == 'flutter_ai' ||
                  s.source == 'flutter_sync' ||
                  s.entries.any((e) => e.stage.startsWith('ai_')),
            )
            .toList();
    }
  }

  String _formatDuration(int? ms) {
    if (ms == null) return '--';
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000.0).toStringAsFixed(1)}s';
  }

  Color _statusColor(DiagnosticRunStatus status) {
    switch (status) {
      case DiagnosticRunStatus.completed:
        return InkPalette.inkSage;
      case DiagnosticRunStatus.cancelled:
        return InkPalette.ochre;
      case DiagnosticRunStatus.error:
      case DiagnosticRunStatus.interrupted:
        return InkPalette.cinnabar;
      case DiagnosticRunStatus.running:
      case DiagnosticRunStatus.event:
        return InkPalette.inkTeal;
    }
  }

  Color _levelColor(DiagnosticLogLevel level) {
    switch (level) {
      case DiagnosticLogLevel.info:
        return InkPalette.inkTeal;
      case DiagnosticLogLevel.warn:
        return InkPalette.ochre;
      case DiagnosticLogLevel.error:
        return InkPalette.cinnabar;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final allSessions = controller.diagnosticSessions;
        final filtered = _applyFilter(allSessions);
        final abnormalCount =
            allSessions.where((s) => s.status.isAbnormal).length;
        double? maxMem;
        for (final s in allSessions) {
          if (s.peakMemMb != null && (maxMem == null || s.peakMemMb! > maxMem)) {
            maxMem = s.peakMemMb;
          }
        }
        final runtime = controller.runtimeDiagnostics;
        final cloudReady = controller.cloudConfig.isReady;

        return Scaffold(
          backgroundColor: const Color(0xFFDED8CA),
          body: InkPaperViewport(
            child: SafeArea(
              child: Column(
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
                                '运行诊断日志',
                                style: inkSerif(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                ),
                              ),
                              Text(
                                '逐阶段落盘追踪 · 内存峰值 · 自动定位卡死或强杀',
                                style: inkSerif(
                                  fontSize: 11,
                                  color: InkPalette.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '刷新日志',
                          onPressed: _refreshing ? null : _refresh,
                          icon: _refreshing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: InkPalette.inkSlate,
                                  ),
                                )
                              : const Icon(
                                  Icons.refresh_rounded,
                                  size: 20,
                                  color: InkPalette.inkSlate,
                                ),
                        ),
                        IconButton(
                          tooltip: '清空日志',
                          onPressed: allSessions.isEmpty ? null : _confirmClear,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: allSessions.isEmpty
                                ? InkPalette.inkFaint
                                : InkPalette.cinnabar,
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
                        _buildSummaryCard(
                          totalSessions: allSessions.length,
                          abnormalCount: abnormalCount,
                          maxMemMb: maxMem,
                          runtime: runtime,
                          cloudReady: cloudReady,
                        ),
                        const SizedBox(height: 14),
                        _buildFilterBar(allSessions),
                        const SizedBox(height: 12),
                        if (filtered.isEmpty)
                          _buildEmptyState()
                        else
                          for (var i = 0; i < filtered.length; i++) ...[
                            _buildSessionCard(filtered[i], index: i),
                            const SizedBox(height: 10),
                          ],
                        if (controller.lastScreenshotDebug != null) ...[
                          const SizedBox(height: 6),
                          _buildLastScreenshotSampleCard(),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSummaryCard({
    required int totalSessions,
    required int abnormalCount,
    required double? maxMemMb,
    required Map<String, String> runtime,
    required bool cloudReady,
  }) {
    final ver = runtime['appVersion'] ?? '';
    final build = runtime['buildNumber'] ?? '';
    final osVer = runtime['osVersion'] ?? '';
    final curMem = runtime['memMb'] ?? '';

    return InkPaperSheet(
      radius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkIconBadge(
                icon: abnormalCount > 0
                    ? Icons.health_and_safety_outlined
                    : Icons.verified_outlined,
                color: abnormalCount > 0
                    ? InkPalette.cinnabar
                    : InkPalette.inkSage,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      abnormalCount > 0
                          ? '发现 $abnormalCount 次异常或疑似中断'
                          : '运行状态正常（已脱敏落盘）',
                      style: inkSerif(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: abnormalCount > 0
                            ? InkPalette.cinnabar
                            : InkPalette.inkSlate,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '所有步骤实时 fsync 落盘，开启 WebDAV 时自动同目录同步 hai_ledger_diagnostics.log（已脱敏）',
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
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: '运行轨迹',
                  value: '$totalSessions',
                  valueColor: InkPalette.inkSlate,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  label: '异常/中断',
                  value: '$abnormalCount',
                  valueColor: abnormalCount > 0
                      ? InkPalette.cinnabar
                      : InkPalette.inkSage,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  label: '内存峰值',
                  value: maxMemMb != null
                      ? '${maxMemMb.toStringAsFixed(0)}MB'
                      : (curMem.isNotEmpty ? '${curMem}MB' : '--'),
                  valueColor: InkPalette.inkTeal,
                ),
              ),
            ],
          ),
          if (ver.isNotEmpty || osVer.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              [
                if (ver.isNotEmpty) '版本 v$ver${build.isNotEmpty ? ' ($build)' : ''}',
                if (osVer.isNotEmpty) osVer,
                if (curMem.isNotEmpty) '当前内存 ${curMem}MB',
              ].join(' · '),
              style: inkSerif(
                fontSize: 10.8,
                color: InkPalette.inkMuted,
                tabular: true,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _copyAllReport,
                  style: FilledButton.styleFrom(
                    backgroundColor: InkPalette.inkSlate,
                    foregroundColor: InkPalette.paperTop,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: Text(
                    '复制全部诊断日志',
                    style: inkSerif(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: InkPalette.paperTop,
                    ),
                  ),
                ),
              ),
              if (cloudReady) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _uploading ? null : _uploadReport,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: InkPalette.inkSlate,
                      side: const BorderSide(color: Color(0xFFD5CBB8)),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    child: Text(
                      _uploading ? '同步中…' : '同步云端',
                      style: inkSerif(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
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
    );
  }

  Widget _buildFilterBar(List<DiagnosticRunSession> allSessions) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _DiagnosticFilter.values.map((f) {
        final active = _filter == f;
        final count = _countForFilter(f, allSessions);
        return GestureDetector(
          onTap: () => setState(() => _filter = f),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: active ? InkPalette.inkSlate : InkPalette.paperCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: active ? InkPalette.inkSlate : InkPalette.paperCardBorder,
              ),
            ),
            child: Text(
              '${f.label} ($count)',
              style: inkSerif(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? InkPalette.paperTop : InkPalette.inkSlate,
                tabular: true,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  int _countForFilter(
    _DiagnosticFilter filter,
    List<DiagnosticRunSession> all,
  ) {
    switch (filter) {
      case _DiagnosticFilter.all:
        return all.length;
      case _DiagnosticFilter.abnormal:
        return all.where((s) => s.hasWarningOrError).length;
      case _DiagnosticFilter.iosShortcuts:
        return all
            .where((s) => s.isIosShortcutRun || s.source == 'ios_app')
            .length;
      case _DiagnosticFilter.aiAndSync:
        return all
            .where(
              (s) =>
                  s.source == 'flutter_ai' ||
                  s.source == 'flutter_sync' ||
                  s.entries.any((e) => e.stage.startsWith('ai_')),
            )
            .length;
    }
  }

  Widget _buildEmptyState() {
    return InkPaperSheet(
      radius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        children: [
          const Icon(
            Icons.receipt_long_outlined,
            size: 32,
            color: InkPalette.inkFaint,
          ),
          const SizedBox(height: 10),
          Text(
            _filter == _DiagnosticFilter.all
                ? '暂无运行诊断日志'
                : '当前筛选下无匹配轨迹',
            style: inkSerif(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: InkPalette.inkSlate,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '触发一次轻点背面截屏记账或云同步后，系统会自动按步骤记录耗时、内存与状态变化。',
            textAlign: TextAlign.center,
            style: inkSerif(
              fontSize: 11.5,
              color: InkPalette.inkMuted,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionCard(
    DiagnosticRunSession session, {
    required int index,
  }) {
    final expandKey = '${session.runId}_${session.startedAt.microsecondsSinceEpoch}';
    final expanded = _expandedKeys.contains(expandKey) ||
        (index == 0 && session.status.isAbnormal && _expandedKeys.isEmpty);
    final statusColor = _statusColor(session.status);
    final timeStr = DateFormat('MM-dd HH:mm:ss').format(session.startedAt);

    return InkPaperSheet(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedKeys.remove(expandKey);
                } else {
                  _expandedKeys.add(expandKey);
                }
              });
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        session.status.label,
                        style: inkSerif(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        session.title,
                        style: inkSerif(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: InkPalette.inkSlate,
                        ),
                      ),
                    ),
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 19,
                      color: InkPalette.inkMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    timeStr,
                    '${session.entries.length} 步',
                    if (session.totalElapsedMs != null)
                      '耗时 ${_formatDuration(session.totalElapsedMs)}',
                    if (session.peakMemMb != null)
                      '峰值 ${session.peakMemMb!.toStringAsFixed(1)}MB',
                  ].join(' · '),
                  style: inkSerif(
                    fontSize: 11,
                    color: InkPalette.inkMuted,
                    tabular: true,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  session.lastEntry.message,
                  maxLines: expanded ? 4 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(
                    fontSize: 12,
                    color: InkPalette.inkDeep,
                    height: 1.45,
                  ),
                ),
                if (session.suspectHint != null &&
                    session.suspectHint!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: InkPalette.cinnabar.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: InkPalette.cinnabar.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      '⚠️ ${session.suspectHint!}',
                      style: inkSerif(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: InkPalette.cinnabar,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: InkPalette.inkRuleLight),
            const SizedBox(height: 8),
            for (final entry in session.entries) ...[
              _buildStepRow(entry),
              const SizedBox(height: 6),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _copySingleSession(session),
                style: TextButton.styleFrom(
                  foregroundColor: InkPalette.inkTeal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                ),
                icon: const Icon(Icons.copy_rounded, size: 13.5),
                label: Text(
                  '复制此条轨迹',
                  style: inkSerif(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: InkPalette.inkTeal,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStepRow(DiagnosticLogEntry entry) {
    final color = _levelColor(entry.level);
    final elapsedText =
        entry.elapsedMs != null ? '+${_formatDuration(entry.elapsedMs)}' : '--';
    final memText =
        entry.memMb != null ? '${entry.memMb!.toStringAsFixed(1)}MB' : '';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F1E6),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.stage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: inkSerif(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                memText.isEmpty ? elapsedText : '$elapsedText · $memText',
                style: inkSerif(
                  fontSize: 10.5,
                  color: InkPalette.inkMuted,
                  tabular: true,
                ),
              ),
            ],
          ),
          if (entry.message.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              entry.message,
              style: inkSerif(
                fontSize: 11.5,
                color: InkPalette.inkSlate,
                height: 1.4,
              ),
            ),
          ],
          if (entry.meta.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: entry.meta.entries.map((kv) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: InkPalette.paperCard,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: InkPalette.inkRuleLight),
                  ),
                  child: Text(
                    '${kv.key}=${kv.value}',
                    style: inkSerif(
                      fontSize: 10,
                      color: InkPalette.inkMuted,
                      tabular: true,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLastScreenshotSampleCard() {
    final sample = controller.lastScreenshotDebug!;
    return InkPaperSheet(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.screenshot_outlined,
                size: 16,
                color: InkPalette.inkTeal,
              ),
              const SizedBox(width: 6),
              Text(
                '最近一次截屏识账脱敏摘要',
                style: inkSerif(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: InkPalette.inkSlate,
                ),
              ),
              const Spacer(),
              Text(
                DateFormat('MM-dd HH:mm').format(sample.capturedAt),
                style: inkSerif(
                  fontSize: 10.5,
                  color: InkPalette.inkMuted,
                  tabular: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '笔数 ${sample.itemCount} · ${sample.usedAi ? "AI" : "本地"} · ${sample.diagnostic}',
            style: inkSerif(fontSize: 11.5, color: InkPalette.inkMuted),
          ),
          if (sample.parsedSummary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              sample.parsedSummary,
              style: inkSerif(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: InkPalette.inkTeal,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F1E6),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFFE0D7C5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: inkSerif(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: valueColor,
              tabular: true,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: inkSerif(
              fontSize: 10.5,
              color: InkPalette.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}
