import 'dart:async';
import 'dart:convert';

import '../models/diagnostic_log.dart';
import '../models/ledger_models.dart';
import 'ai_bill_assistant_service.dart';
import 'ios_guide_bridge.dart';
import 'key_value_file_store.dart';
import 'spending_persona_service.dart';
import 'platform_store_stub.dart'
    if (dart.library.io) 'platform_store_io.dart';

/// 账本共享存储仓库：与 iOS 原生 Swift (`LedgerStoreBridge.swift`) 使用完全一致的 JSON 结构。
class LedgerRepository {
  LedgerRepository({KeyValueFileStore? store})
      : _store = store ?? const PlatformKeyValueStore();

  final KeyValueFileStore _store;

  static const String transactionsFileName = 'transactions.json';
  static const String categoriesFileName = 'categories.json';
  static const String paymentMethodsFileName = 'payment_methods.json';
  static const String aiConfigFileName = 'ai_config.json';
  static const String cloudConfigFileName = 'cloud_config.json';
  static const String syncMetaFileName = 'sync_meta.json';
  static const String guideProgressFileName = 'guide_progress.json';
  static const String merchantRulesFileName = 'merchant_rules.json';
  static const String recurringRulesFileName = 'recurring_rules.json';
  static const String assistantSessionsFileName = 'assistant_sessions.json';
  static const String personaPortraitsFileName = 'persona_portraits.json';
  static const String parserHotfixFileName = 'parser_hotfix.json';
  static const String lastScreenshotDebugFileName = 'last_screenshot_debug.json';
  static const String diagnosticLogsFileName = 'diagnostic_logs.jsonl';
  static const int maxDiagnosticLogEntries = 500;

  Future<List<TransactionRecord>> loadTransactions() async {
    final raw = await _store.readFile(transactionsFileName);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final list = decoded
          .whereType<Map<String, dynamic>>()
          .map(TransactionRecord.fromJson)
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveTransactions(List<TransactionRecord> records) async {
    final sorted = [...records]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(sorted.map((e) => e.toJson()).toList());
    await _store.writeFile(transactionsFileName, encoded);
  }

  Future<List<ExpenseCategory>> loadCategories() async {
    final raw = await _store.readFile(categoriesFileName);
    if (raw == null || raw.trim().isEmpty) {
      await saveCategories(kDefaultCategories);
      return List<ExpenseCategory>.from(kDefaultCategories);
    }
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final list = decoded
          .whereType<Map<String, dynamic>>()
          .map(ExpenseCategory.fromJson)
          .toList();
      if (list.isEmpty) {
        await saveCategories(kDefaultCategories);
        return List<ExpenseCategory>.from(kDefaultCategories);
      }
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return list;
    } catch (_) {
      return List<ExpenseCategory>.from(kDefaultCategories);
    }
  }

  Future<void> saveCategories(List<ExpenseCategory> categories) async {
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(categories.map((e) => e.toJson()).toList());
    await _store.writeFile(categoriesFileName, encoded);
  }

  Future<List<PaymentMethodItem>> loadPaymentMethods() async {
    final raw = await _store.readFile(paymentMethodsFileName);
    if (raw == null || raw.trim().isEmpty) {
      await savePaymentMethods(kDefaultPaymentMethods);
      return List<PaymentMethodItem>.from(kDefaultPaymentMethods);
    }
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final list = decoded
          .whereType<Map<String, dynamic>>()
          .map(PaymentMethodItem.fromJson)
          .toList();
      if (list.isEmpty) {
        await savePaymentMethods(kDefaultPaymentMethods);
        return List<PaymentMethodItem>.from(kDefaultPaymentMethods);
      }
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return list;
    } catch (_) {
      return List<PaymentMethodItem>.from(kDefaultPaymentMethods);
    }
  }

  Future<void> savePaymentMethods(List<PaymentMethodItem> methods) async {
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(methods.map((e) => e.toJson()).toList());
    await _store.writeFile(paymentMethodsFileName, encoded);
  }

  Future<AiParserConfig> loadAiConfig() async {
    final raw = await _store.readFile(aiConfigFileName);
    AiParserConfig? localConfig;
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        localConfig = AiParserConfig.fromJson(decoded);
      } catch (_) {}
    }

    if (localConfig != null && localConfig.hasCredentials) {
      // 确保老用户升级到此版本后，现有 AI 配置立即双写进 iOS Keychain
      unawaited(
        IosGuideBridge.saveSecureConfigBackup(
          aiConfigFileName,
          const JsonEncoder.withIndent('  ').convert(localConfig.toJson()),
        ),
      );
      return localConfig;
    }

    // 沙盒重建或重装后本地配置缺失/无凭据时，自动从 iOS Keychain 毫秒恢复
    final backupRaw =
        await IosGuideBridge.readSecureConfigBackup(aiConfigFileName);
    if (backupRaw != null && backupRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(backupRaw) as Map<String, dynamic>;
        final restored = AiParserConfig.fromJson(decoded);
        if (restored.hasCredentials) {
          await _store.writeFile(
            aiConfigFileName,
            const JsonEncoder.withIndent('  ').convert(restored.toJson()),
          );
          return restored;
        }
      } catch (_) {}
    }

    if (localConfig != null) {
      return localConfig;
    }
    const defaults = AiParserConfig();
    await _store.writeFile(
      aiConfigFileName,
      const JsonEncoder.withIndent('  ').convert(defaults.toJson()),
    );
    return defaults;
  }

  Future<void> saveAiConfig(AiParserConfig config) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(config.toJson());
    await _store.writeFile(aiConfigFileName, encoded);
    if (config.hasCredentials) {
      await IosGuideBridge.saveSecureConfigBackup(aiConfigFileName, encoded);
    }
  }

  bool _hasCloudCredentials(CloudSyncConfig config) {
    return config.webdavUrl.trim().isNotEmpty &&
        config.username.trim().isNotEmpty &&
        config.password.trim().isNotEmpty;
  }

  Future<CloudSyncConfig> loadCloudConfig() async {
    final raw = await _store.readFile(cloudConfigFileName);
    CloudSyncConfig? localConfig;
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        localConfig = CloudSyncConfig.fromJson(decoded);
      } catch (_) {}
    }

    if (localConfig != null && _hasCloudCredentials(localConfig)) {
      unawaited(
        IosGuideBridge.saveSecureConfigBackup(
          cloudConfigFileName,
          const JsonEncoder.withIndent('  ').convert(localConfig.toJson()),
        ),
      );
      return localConfig;
    }

    final backupRaw =
        await IosGuideBridge.readSecureConfigBackup(cloudConfigFileName);
    if (backupRaw != null && backupRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(backupRaw) as Map<String, dynamic>;
        final restored = CloudSyncConfig.fromJson(decoded);
        if (_hasCloudCredentials(restored)) {
          await _store.writeFile(
            cloudConfigFileName,
            const JsonEncoder.withIndent('  ').convert(restored.toJson()),
          );
          return restored;
        }
      } catch (_) {}
    }

    if (localConfig != null) {
      return localConfig;
    }
    const defaults = CloudSyncConfig();
    await _store.writeFile(
      cloudConfigFileName,
      const JsonEncoder.withIndent('  ').convert(defaults.toJson()),
    );
    return defaults;
  }

  Future<void> saveCloudConfig(CloudSyncConfig config) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(config.toJson());
    await _store.writeFile(cloudConfigFileName, encoded);
    if (_hasCloudCredentials(config)) {
      await IosGuideBridge.saveSecureConfigBackup(cloudConfigFileName, encoded);
    }
  }

  Future<SyncMetadata> loadSyncMeta() async {
    final raw = await _store.readFile(syncMetaFileName);
    if (raw == null || raw.trim().isEmpty) return const SyncMetadata();
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return SyncMetadata.fromJson(decoded);
    } catch (_) {
      return const SyncMetadata();
    }
  }

  Future<void> saveSyncMeta(SyncMetadata meta) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(meta.toJson());
    await _store.writeFile(syncMetaFileName, encoded);
  }

  Future<Set<String>> loadGuideCompletedSteps() async {
    final raw = await _store.readFile(guideProgressFileName);
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.whereType<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> saveGuideCompletedSteps(Set<String> stepIds) async {
    final encoded = jsonEncode(stepIds.toList()..sort());
    await _store.writeFile(guideProgressFileName, encoded);
  }

  Future<Map<String, String>> loadMerchantRules() async {
    final raw = await _store.readFile(merchantRulesFileName);
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is String && (entry.value as String).isNotEmpty)
            entry.key: entry.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> saveMerchantRules(Map<String, String> rules) async {
    final entries = rules.entries.toList();
    final trimmed = entries.length > 500
        ? Map<String, String>.fromEntries(entries.sublist(entries.length - 500))
        : rules;
    final encoded = const JsonEncoder.withIndent('  ').convert(trimmed);
    await _store.writeFile(merchantRulesFileName, encoded);
  }

  Future<List<RecurringRule>> loadRecurringRules() async {
    final raw = await _store.readFile(recurringRulesFileName);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(RecurringRule.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveRecurringRules(List<RecurringRule> rules) async {
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(rules.map((e) => e.toJson()).toList());
    await _store.writeFile(recurringRulesFileName, encoded);
  }

  Future<List<AssistantSession>> loadAssistantSessions() async {
    final raw = await _store.readFile(assistantSessionsFileName);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final sessions = decoded
          .whereType<Map<String, dynamic>>()
          .map(AssistantSession.fromJson)
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return sessions;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAssistantSessions(List<AssistantSession> sessions) async {
    final sorted = [...sessions]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final capped = sorted.take(30).toList();
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(capped.map((e) => e.toJson()).toList());
    await _store.writeFile(assistantSessionsFileName, encoded);
  }

  Future<Map<String, SpendingPersonaReport>> loadPersonaPortraits() async {
    final raw = await _store.readFile(personaPortraitsFileName);
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final result = <String, SpendingPersonaReport>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          result[entry.key] = SpendingPersonaReport.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> savePersonaPortraits(
    Map<String, SpendingPersonaReport> portraits,
  ) async {
    final sortedKeys = portraits.keys.toList()..sort();
    final trimmedKeys = sortedKeys.length > 24
        ? sortedKeys.sublist(sortedKeys.length - 24)
        : sortedKeys;
    final map = <String, dynamic>{
      for (final k in trimmedKeys) k: portraits[k]!.toJson(),
    };
    final encoded = const JsonEncoder.withIndent('  ').convert(map);
    await _store.writeFile(personaPortraitsFileName, encoded);
  }

  Future<ParserHotfixConfig> loadParserHotfix() async {
    final raw = await _store.readFile(parserHotfixFileName);
    if (raw == null || raw.trim().isEmpty) return const ParserHotfixConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const ParserHotfixConfig();
      return ParserHotfixConfig.fromJson(decoded);
    } catch (_) {
      return const ParserHotfixConfig();
    }
  }

  Future<void> saveParserHotfix(ParserHotfixConfig config) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(config.toJson());
    await _store.writeFile(parserHotfixFileName, encoded);
  }

  Future<ScreenshotDebugSample?> loadLastScreenshotDebugSample() async {
    final raw = await _store.readFile(lastScreenshotDebugFileName);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return ScreenshotDebugSample.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLastScreenshotDebugSample(
    ScreenshotDebugSample sample,
  ) async {
    final clean = sample.sanitized();
    final encoded = const JsonEncoder.withIndent('  ').convert(clean.toJson());
    await _store.writeFile(lastScreenshotDebugFileName, encoded);
  }

  Future<List<DiagnosticLogEntry>> loadDiagnosticLogs() async {
    final raw = await _store.readFile(diagnosticLogsFileName);
    if (raw == null || raw.trim().isEmpty) return [];
    return DiagnosticLogEntry.parseJsonl(raw);
  }

  Future<void> appendDiagnosticLog(DiagnosticLogEntry entry) async {
    final existing = await loadDiagnosticLogs();
    final next = <DiagnosticLogEntry>[...existing, entry.sanitized()];
    final trimmed = next.length > maxDiagnosticLogEntries
        ? next.sublist(next.length - maxDiagnosticLogEntries)
        : next;
    await _store.writeFile(
      diagnosticLogsFileName,
      DiagnosticLogEntry.encodeJsonl(trimmed),
    );
  }

  Future<void> clearDiagnosticLogs() async {
    await _store.writeFile(diagnosticLogsFileName, '');
  }

  Future<String> getStorageDescription() => _store.describeStorageLocation();

  String exportCsv(List<TransactionRecord> records) {
    final buffer = StringBuffer()
      ..writeln('时间,类型,分类,金额,商户,支付方式,触发来源,备注');
    for (final tx in records) {
      final fields = [
        tx.createdAt.toIso8601String(),
        tx.type.label,
        tx.categoryName,
        tx.amount.toStringAsFixed(2),
        tx.merchant,
        tx.paymentMethod,
        tx.source.label,
        tx.note,
      ].map(_escapeCsvField).join(',');
      buffer.writeln(fields);
    }
    return buffer.toString();
  }

  String _escapeCsvField(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
