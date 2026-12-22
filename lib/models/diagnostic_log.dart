import 'dart:convert';

import 'ledger_models.dart';

/// 诊断日志事件严重级别。
enum DiagnosticLogLevel {
  info('info', '正常'),
  warn('warn', '警告'),
  error('error', '异常');

  const DiagnosticLogLevel(this.wire, this.label);
  final String wire;
  final String label;

  static DiagnosticLogLevel fromWire(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'warn':
      case 'warning':
        return DiagnosticLogLevel.warn;
      case 'error':
      case 'fatal':
        return DiagnosticLogLevel.error;
      default:
        return DiagnosticLogLevel.info;
    }
  }
}

/// 单条持久化诊断日志（与 iOS 原生 `DiagnosticLogger.swift` 的 JSONL 格式 1:1 逐字段对齐）。
class DiagnosticLogEntry {
  const DiagnosticLogEntry({
    required this.timestamp,
    required this.runId,
    required this.source,
    required this.level,
    required this.stage,
    required this.message,
    this.elapsedMs,
    this.memMb,
    this.meta = const {},
  });

  final DateTime timestamp;
  final String runId;
  final String source;
  final DiagnosticLogLevel level;
  final String stage;
  final String message;
  final int? elapsedMs;
  final double? memMb;
  final Map<String, String> meta;

  static const Set<String> _sensitiveKeyNeedles = {
    'key',
    'pass',
    'token',
    'secret',
    'auth',
    'cookie',
  };

  static final List<(RegExp, String)> _redactPatterns = [
    (
      RegExp(r'bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
      'Bearer [KEY_REDACTED]',
    ),
    (
      RegExp(r'basic\s+[A-Za-z0-9+/=]{8,}', caseSensitive: false),
      'Basic [AUTH_REDACTED]',
    ),
    (RegExp(r'\bsk-[A-Za-z0-9_\-]{8,}'), '[KEY_REDACTED]'),
    (
      RegExp(
        r'''(api[_-]?key|password|passwd|token|secret)\s*[:=]\s*[^\s,;\"'\}]+''',
        caseSensitive: false,
      ),
      r'$1=[REDACTED]',
    ),
    (RegExp(r'''data:image/[^\s\"']+'''), '[IMAGE_DATA_REDACTED]'),
    (RegExp(r'(?<!\d)\d{17}[\dXx](?!\d)'), '[ID_REDACTED]'),
    (RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)'), '[PHONE_REDACTED]'),
    (RegExp(r'(?<!\d)\d{12,32}(?!\d)'), '[NUM_REDACTED]'),
  ];

  /// 严格脱敏，确保 API Key、WebDAV 密码、手机号、身份证与 12 位以上单号永不落盘或复制外泄。
  static String sanitizeText(String raw, {int maxLength = 360}) {
    var out = raw
        .replaceAll('\r\n', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\r', ' ')
        .trim();
    if (out.isEmpty) return '';
    for (final (regex, replacement) in _redactPatterns) {
      out = out.replaceAllMapped(regex, (m) {
        if (replacement.contains(r'$1') && m.groupCount >= 1) {
          return replacement.replaceAll(r'$1', m.group(1) ?? '');
        }
        return replacement;
      });
    }
    if (out.length > maxLength) {
      out = '${out.substring(0, maxLength)}…';
    }
    return out;
  }

  static Map<String, String> sanitizeMeta(Map<String, String> raw) {
    final clean = <String, String>{};
    for (final entry in raw.entries) {
      final lowerK = entry.key.toLowerCase();
      if (_sensitiveKeyNeedles.any(lowerK.contains)) continue;
      final v = sanitizeText(entry.value, maxLength: 120);
      if (v.isNotEmpty) {
        clean[entry.key] = v;
      }
    }
    return clean;
  }

  DiagnosticLogEntry sanitized() {
    return DiagnosticLogEntry(
      timestamp: timestamp,
      runId: runId.trim().isEmpty ? 'app_event' : runId.trim(),
      source: source.trim().isEmpty ? 'flutter_app' : source.trim(),
      level: level,
      stage: stage.trim().isEmpty ? 'event' : stage.trim(),
      message: sanitizeText(message),
      elapsedMs: elapsedMs != null && elapsedMs! >= 0 ? elapsedMs : null,
      memMb: memMb != null && memMb!.isFinite && memMb! >= 0 ? memMb : null,
      meta: sanitizeMeta(meta),
    );
  }

  String get sourceLabel {
    switch (source) {
      case 'ios_screenshot':
        return '截屏识别记账';
      case 'ios_notification':
        return '通知识别记账';
      case 'ios_clipboard':
        return '剪贴板识别记账';
      case 'ios_quicklog':
        return '快速记一笔';
      case 'ios_nl':
        return '一句话记账';
      case 'ios_app':
        return 'iOS 系统进程';
      case 'ios_widget':
        return '桌面小组件同步';
      case 'flutter_ai':
        return 'AI 识账 / 复核';
      case 'flutter_sync':
        return 'WebDAV 云同步';
      default:
        return 'App 运行事件';
    }
  }

  bool get isIosIntentSource =>
      source == 'ios_screenshot' ||
      source == 'ios_notification' ||
      source == 'ios_clipboard' ||
      source == 'ios_quicklog' ||
      source == 'ios_nl';

  Map<String, dynamic> toJson() {
    final clean = sanitized();
    return {
      'ts': clean.timestamp.toUtc().toIso8601String(),
      'runId': clean.runId,
      'source': clean.source,
      'level': clean.level.wire,
      'stage': clean.stage,
      'message': clean.message,
      if (clean.elapsedMs != null) 'elapsedMs': clean.elapsedMs,
      if (clean.memMb != null) 'memMb': clean.memMb,
      if (clean.meta.isNotEmpty) 'meta': clean.meta,
    };
  }

  static DiagnosticLogEntry? tryParseJsonLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      final tsRaw = decoded['ts'] as String?;
      final ts = tsRaw != null ? DateTime.tryParse(tsRaw)?.toLocal() : null;
      final rawMeta = decoded['meta'];
      final metaMap = <String, String>{};
      if (rawMeta is Map) {
        for (final e in rawMeta.entries) {
          final k = e.key?.toString().trim() ?? '';
          final v = e.value?.toString() ?? '';
          if (k.isNotEmpty && v.isNotEmpty) {
            metaMap[k] = v;
          }
        }
      }
      return DiagnosticLogEntry(
        timestamp: ts ?? DateTime.now(),
        runId: (decoded['runId'] as String?) ?? 'app_event',
        source: (decoded['source'] as String?) ?? 'flutter_app',
        level: DiagnosticLogLevel.fromWire(decoded['level'] as String?),
        stage: (decoded['stage'] as String?) ?? 'event',
        message: (decoded['message'] as String?) ?? '',
        elapsedMs: (decoded['elapsedMs'] as num?)?.toInt(),
        memMb: (decoded['memMb'] as num?)?.toDouble(),
        meta: metaMap,
      ).sanitized();
    } catch (_) {
      return null;
    }
  }

  static List<DiagnosticLogEntry> parseJsonl(String raw) {
    if (raw.trim().isEmpty) return const [];
    final out = <DiagnosticLogEntry>[];
    for (final line in raw.split('\n')) {
      final parsed = tryParseJsonLine(line);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  static String encodeJsonl(List<DiagnosticLogEntry> entries) {
    if (entries.isEmpty) return '';
    return '${entries.map((e) => jsonEncode(e.toJson())).join('\n')}\n';
  }
}

/// 单次运行轨迹的汇总状态。
enum DiagnosticRunStatus {
  completed('已完成'),
  cancelled('已取消'),
  error('执行异常'),
  interrupted('疑似卡死/强杀'),
  running('进行中'),
  event('系统记录');

  const DiagnosticRunStatus(this.label);
  final String label;

  bool get isAbnormal =>
      this == DiagnosticRunStatus.error ||
      this == DiagnosticRunStatus.interrupted;
}

/// 按 `runId` 聚合的一次快捷指令/同步/进程运行轨迹，自动识别「有始无终」的卡死或 Jetsam 强杀。
class DiagnosticRunSession {
  const DiagnosticRunSession({
    required this.runId,
    required this.source,
    required this.title,
    required this.startedAt,
    required this.lastEventAt,
    required this.status,
    required this.entries,
    required this.peakMemMb,
    required this.totalElapsedMs,
    this.suspectHint,
  });

  final String runId;
  final String source;
  final String title;
  final DateTime startedAt;
  final DateTime lastEventAt;
  final DiagnosticRunStatus status;
  final List<DiagnosticLogEntry> entries;
  final double? peakMemMb;
  final int? totalElapsedMs;
  final String? suspectHint;

  DiagnosticLogEntry get lastEntry => entries.last;

  bool get hasWarningOrError =>
      status.isAbnormal ||
      entries.any(
        (e) =>
            e.level == DiagnosticLogLevel.warn ||
            e.level == DiagnosticLogLevel.error,
      );

  bool get isIosShortcutRun =>
      source == 'ios_screenshot' ||
      source == 'ios_notification' ||
      source == 'ios_clipboard' ||
      source == 'ios_quicklog' ||
      source == 'ios_nl';

  static const Set<String> _singletonEventRunIds = {
    'app_lifecycle',
    'widget_sync',
    'flutter_app',
    'flutter_error',
    'flutter_sync',
    'flutter_ai',
  };

  /// 将原始日志流按运行轨迹聚合，并按最近活动时间倒序排列。
  static List<DiagnosticRunSession> groupEntries(
    List<DiagnosticLogEntry> entries, {
    DateTime? now,
    Duration interruptThreshold = const Duration(seconds: 25),
  }) {
    if (entries.isEmpty) return const [];
    final effectiveNow = now ?? DateTime.now();

    final grouped = <String, List<DiagnosticLogEntry>>{};
    var singleEventCounter = 0;
    for (final entry in entries) {
      final isSingleton = _singletonEventRunIds.contains(entry.runId);
      final bucketKey = isSingleton
          ? '${entry.runId}#${singleEventCounter++}'
          : entry.runId;
      grouped.putIfAbsent(bucketKey, () => <DiagnosticLogEntry>[]).add(entry);
    }

    final sessions = <DiagnosticRunSession>[];
    for (final bucket in grouped.values) {
      bucket.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      final first = bucket.first;
      final last = bucket.last;

      double? peakMem;
      int? maxElapsed;
      for (final e in bucket) {
        if (e.memMb != null && (peakMem == null || e.memMb! > peakMem)) {
          peakMem = e.memMb;
        }
        if (e.elapsedMs != null &&
            (maxElapsed == null || e.elapsedMs! > maxElapsed)) {
          maxElapsed = e.elapsedMs;
        }
      }
      final wallMs = last.timestamp.difference(first.timestamp).inMilliseconds;
      final effectiveElapsed = maxElapsed ?? (wallMs > 0 ? wallMs : null);

      final isIntentRun = first.isIosIntentSource;
      final hasDone = bucket.any((e) => e.stage == 'intent_done');
      final hasCancelled = bucket.any((e) => e.stage == 'intent_cancelled');
      final hasError = bucket.any(
        (e) =>
            e.level == DiagnosticLogLevel.error || e.stage == 'intent_error',
      );

      final DiagnosticRunStatus status;
      String? suspectHint;
      if (isIntentRun) {
        if (hasError) {
          status = DiagnosticRunStatus.error;
          final errEntry = bucket.lastWhere(
            (e) =>
                e.level == DiagnosticLogLevel.error ||
                e.stage == 'intent_error',
            orElse: () => last,
          );
          suspectHint = '在「${errEntry.stage}」阶段报错：${errEntry.message}';
        } else if (hasDone) {
          status = DiagnosticRunStatus.completed;
        } else if (hasCancelled) {
          status = DiagnosticRunStatus.cancelled;
        } else {
          final idleDuration = effectiveNow.difference(last.timestamp);
          if (idleDuration >= interruptThreshold) {
            status = DiagnosticRunStatus.interrupted;
            final memPart =
                peakMem != null ? ' · 峰值内存 ${peakMem.toStringAsFixed(1)} MB' : '';
            suspectHint =
                '执行未正常结束，最后停留在「${last.stage}」（${last.message}$memPart），疑似弹窗阻塞或被 iOS 后台强杀';
          } else {
            status = DiagnosticRunStatus.running;
          }
        }
      } else {
        if (hasError) {
          status = DiagnosticRunStatus.error;
          suspectHint = last.message;
        } else {
          status = DiagnosticRunStatus.event;
        }
      }

      sessions.add(
        DiagnosticRunSession(
          runId: first.runId,
          source: first.source,
          title: first.sourceLabel,
          startedAt: first.timestamp,
          lastEventAt: last.timestamp,
          status: status,
          entries: List.unmodifiable(bucket),
          peakMemMb: peakMem,
          totalElapsedMs: effectiveElapsed,
          suspectHint: suspectHint,
        ),
      );
    }

    sessions.sort((a, b) => b.lastEventAt.compareTo(a.lastEventAt));
    return sessions;
  }

  /// 生成脱敏后的纯文本诊断报告，便于一键复制或归档 WebDAV 快速排查卡死/识别问题。
  static String formatPlainTextReport({
    required List<DiagnosticRunSession> sessions,
    Map<String, String> runtimeInfo = const {},
    ScreenshotDebugSample? lastScreenshotDebug,
    int maxSessions = 30,
  }) {
    final buf = StringBuffer()
      ..writeln('=== 海先生记账本 · 运行诊断日志报告 ===')
      ..writeln('导出时间: ${DateTime.now().toIso8601String()}');
    if (runtimeInfo.isNotEmpty) {
      final cleanRuntime = DiagnosticLogEntry.sanitizeMeta(runtimeInfo);
      if (cleanRuntime.isNotEmpty) {
        buf.writeln(
          '运行环境: ${cleanRuntime.entries.map((e) => '${e.key}=${e.value}').join(' | ')}',
        );
      }
    }
    final abnormalCount = sessions.where((s) => s.status.isAbnormal).length;
    buf.writeln('轨迹总数: ${sessions.length}（其中异常/疑似中断: $abnormalCount）');

    if (lastScreenshotDebug != null) {
      final cleanSample = lastScreenshotDebug.sanitized();
      buf
        ..writeln('')
        ..writeln('--- 最近一次截屏识账脱敏摘要 ---')
        ..writeln(
          '时间: ${cleanSample.capturedAt.toIso8601String()} | 笔数: ${cleanSample.itemCount} | AI: ${cleanSample.usedAi}',
        )
        ..writeln('诊断: ${cleanSample.diagnostic}');
      if (cleanSample.parsedSummary.isNotEmpty) {
        buf.writeln('结果: ${cleanSample.parsedSummary}');
      }
      if (cleanSample.emptyReason != null &&
          cleanSample.emptyReason!.isNotEmpty) {
        buf.writeln('跳过原因: ${cleanSample.emptyReason}');
      }
    }

    buf.writeln('');
    final slice = sessions.take(maxSessions).toList();
    if (slice.isEmpty) {
      buf.writeln('（暂无运行日志记录）');
      return buf.toString();
    }

    for (var i = 0; i < slice.length; i++) {
      final s = slice[i];
      final memText =
          s.peakMemMb != null ? ' · 峰值${s.peakMemMb!.toStringAsFixed(1)}MB' : '';
      final costText = s.totalElapsedMs != null ? ' · ${s.totalElapsedMs}ms' : '';
      buf.writeln(
        '[#${i + 1}] ${s.title} [${s.status.label}] (${s.startedAt.toIso8601String()}$costText$memText) runId=${s.runId}',
      );
      if (s.suspectHint != null && s.suspectHint!.isNotEmpty) {
        buf.writeln('  ! 诊断提示: ${s.suspectHint}');
      }
      for (final e in s.entries) {
        final msPart = e.elapsedMs != null ? '+${e.elapsedMs}ms' : '--';
        final mPart = e.memMb != null ? ' ${e.memMb!.toStringAsFixed(1)}MB' : '';
        final metaPart = e.meta.isEmpty
            ? ''
            : ' {${e.meta.entries.map((kv) => '${kv.key}=${kv.value}').join(', ')}}';
        buf.writeln(
          '  [$msPart$mPart] (${e.level.wire}/${e.stage}) ${e.message}$metaPart',
        );
      }
      buf.writeln('');
    }
    return buf.toString();
  }
}
