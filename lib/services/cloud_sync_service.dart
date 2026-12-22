import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';

class CloudSyncResult {
  const CloudSyncResult({
    required this.transactions,
    required this.categories,
    required this.paymentMethods,
    required this.deletedIds,
    this.merchantRules = const {},
    this.ignoredMerchants = const [],
    this.deletedMerchantRules = const [],
    this.recurringRules = const [],
    this.monthlyBudget,
    this.categoriesUpdatedAt,
    this.paymentMethodsUpdatedAt,
    this.budgetUpdatedAt,
    this.merchantRulesUpdatedAt,
    this.recurringRulesUpdatedAt,
    required this.syncedAt,
  });

  final List<TransactionRecord> transactions;
  final List<ExpenseCategory> categories;
  final List<PaymentMethodItem> paymentMethods;
  final List<String> deletedIds;
  final Map<String, String> merchantRules;
  final List<String> ignoredMerchants;
  final List<String> deletedMerchantRules;
  final List<RecurringRule> recurringRules;
  final double? monthlyBudget;
  final DateTime? categoriesUpdatedAt;
  final DateTime? paymentMethodsUpdatedAt;
  final DateTime? budgetUpdatedAt;
  final DateTime? merchantRulesUpdatedAt;
  final DateTime? recurringRulesUpdatedAt;
  final DateTime syncedAt;
}

/// 标准 WebDAV 双向合并同步服务（免数据库、免自建后端）。
/// 远端固定读写 `<webdavUrl>/<remoteDir>/hai_ledger_sync.json`：
/// 每次同步先 GET 远端快照 -> 按时间戳和删除墓碑合并 -> 再 PUT 写回，防止多端覆盖丢账。
class CloudSyncService {
  CloudSyncService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  static const String remoteFileName = 'hai_ledger_sync.json';
  static const String remoteHotfixFileName = 'parser_hotfix.json';
  static const String remoteDiagnosticLogFileName = 'hai_ledger_diagnostics.log';
  static const String remoteDebugDirName = 'debug_cases';
  static const int localCorsProxyPort = 8766;

  final http.Client _httpClient;
  bool _preferLocalCorsProxy = false;

  bool get _isLocalWebPreview =>
      kIsWeb &&
      (Uri.base.host == '127.0.0.1' || Uri.base.host == 'localhost');

  Uri _localProxyUri(Uri targetUri) {
    return Uri(
      scheme: 'http',
      host: Uri.base.host,
      port: localCorsProxyPort,
      path: '/webdav-proxy',
      queryParameters: {'url': targetUri.toString()},
    );
  }

  Future<http.Response> _sendWebDav(
    String method,
    Uri targetUri, {
    required Map<String, String> headers,
    List<int>? body,
    required Duration timeout,
  }) async {
    Future<http.Response> execute(Uri uri) async {
      final req = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) {
        req.bodyBytes = body;
      }
      final streamed = await _httpClient.send(req).timeout(timeout);
      return http.Response.fromStream(streamed);
    }

    if (_preferLocalCorsProxy && _isLocalWebPreview) {
      return execute(_localProxyUri(targetUri));
    }

    try {
      return await execute(targetUri);
    } catch (e) {
      final isCorsFetchError =
          kIsWeb && e.toString().contains('Failed to fetch');
      if (isCorsFetchError && _isLocalWebPreview) {
        try {
          final proxied = await execute(_localProxyUri(targetUri));
          _preferLocalCorsProxy = true;
          return proxied;
        } catch (_) {
          throw Exception(
            '浏览器跨域（CORS）拦截了该 WebDAV 请求，且本地代理未启动。可运行 scripts/webdav_dev_proxy.py、或在服务器 Nginx 放行 CORS；装到 iPhone / Windows 客户端后可直接连接。',
          );
        }
      }
      if (isCorsFetchError) {
        throw Exception(
          '浏览器跨域（CORS）拦截了该 WebDAV 请求。请在服务器 Nginx 放行 OPTIONS 与 CORS 头；装到 iPhone 或 Windows 客户端后可直接连接。',
        );
      }
      rethrow;
    }
  }

  String _normalizeBase(String rawUrl) {
    return rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
  }

  List<String> _dirSegments(String remoteDir) {
    return remoteDir
        .trim()
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Uri _fileUri(CloudSyncConfig config, {String? fileName, String? subDir}) {
    final base = _normalizeBase(config.webdavUrl);
    final segments = [
      ..._dirSegments(config.remoteDir),
      if (subDir != null && subDir.trim().isNotEmpty) ..._dirSegments(subDir),
    ].map(Uri.encodeComponent);
    final dirPart = segments.isEmpty ? '' : '/${segments.join('/')}';
    return Uri.parse('$base$dirPart/${fileName ?? remoteFileName}');
  }

  Map<String, String> _authHeaders(CloudSyncConfig config, {bool isJson = false}) {
    final credentials =
        base64Encode(utf8.encode('${config.username.trim()}:${config.password.trim()}'));
    return {
      'Authorization': 'Basic $credentials',
      if (isJson) 'Content-Type': 'application/json; charset=utf-8',
    };
  }

  Future<void> _ensureRemoteDirectories(
    CloudSyncConfig config, {
    String? extraSubDir,
  }) async {
    final base = _normalizeBase(config.webdavUrl);
    final segments = [
      ..._dirSegments(config.remoteDir),
      if (extraSubDir != null && extraSubDir.trim().isNotEmpty)
        ..._dirSegments(extraSubDir),
    ];
    if (segments.isEmpty) return;

    var currentPath = base;
    for (final segment in segments) {
      currentPath = '$currentPath/${Uri.encodeComponent(segment)}';
      final resp = await _sendWebDav(
        'MKCOL',
        Uri.parse('$currentPath/'),
        headers: _authHeaders(config),
        timeout: const Duration(seconds: 8),
      );
      final code = resp.statusCode;

      if (code == 401 || code == 403) {
        throw Exception(_authErrorMessage(code));
      }
      // 201 Created / 405 Already Exists / 200 / 204 / 301 均视为目录可用
      if (code != 201 &&
          code != 405 &&
          code != 200 &&
          code != 204 &&
          code != 301 &&
          code != 302) {
        throw Exception('创建远端目录失败（HTTP $code），请检查 WebDAV 地址和写入权限');
      }
    }
  }

  Future<String> testConnection(CloudSyncConfig config) async {
    if (config.webdavUrl.trim().isEmpty ||
        config.username.trim().isEmpty ||
        config.password.trim().isEmpty) {
      throw Exception('请填写完整的 WebDAV 地址、账号和密码（坚果云请填应用密码）');
    }

    final fileUrl = _fileUri(config);
    final resp = await _sendWebDav(
      'GET',
      fileUrl,
      headers: _authHeaders(config),
      timeout: const Duration(seconds: 10),
    );

    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw Exception(_authErrorMessage(resp.statusCode));
    }

    if (resp.statusCode == 200) {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      final count = decoded is Map<String, dynamic>
          ? ((decoded['transactions'] as List<dynamic>?)?.length ?? 0)
          : 0;
      return 'WebDAV 连接成功！云端已有 $count 条账单，可以开始多端同步。';
    }

    if (resp.statusCode == 404 || resp.statusCode == 409) {
      // 文件尚未初始化：顺手检查/创建远端目录以验证写入权限
      await _ensureRemoteDirectories(config);
      return 'WebDAV 连接与写入权限验证通过！目录「${config.remoteDir}」已就绪，点击「立即同步」即可上传账本。';
    }

    throw Exception('WebDAV 返回 HTTP ${resp.statusCode}');
  }

  Future<CloudSyncResult> syncBidirectional({
    required CloudSyncConfig config,
    required List<TransactionRecord> transactions,
    required SyncMetadata meta,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required double monthlyBudget,
    Map<String, String> merchantRules = const {},
    List<RecurringRule> recurringRules = const [],
    bool clearRemoteTransactions = false,
  }) async {
    if (!config.isReady) {
      throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
    }

    final fileUrl = _fileUri(config);
    Map<String, dynamic>? remoteMap;

    // 1. 拉取远端最新快照
    final getResp = await _sendWebDav(
      'GET',
      fileUrl,
      headers: _authHeaders(config),
      timeout: const Duration(seconds: 12),
    );

    if (getResp.statusCode == 401 || getResp.statusCode == 403) {
      throw Exception(_authErrorMessage(getResp.statusCode));
    } else if (getResp.statusCode == 200 && getResp.bodyBytes.isNotEmpty) {
      final parsed = jsonDecode(utf8.decode(getResp.bodyBytes));
      if (parsed is Map<String, dynamic>) {
        remoteMap = parsed;
      }
    } else if (getResp.statusCode == 404 || getResp.statusCode == 409) {
      await _ensureRemoteDirectories(config);
    } else if (getResp.statusCode < 200 || getResp.statusCode >= 300) {
      throw Exception('读取 WebDAV 文件失败（HTTP ${getResp.statusCode}）');
    }

    // 2. 在本地执行无冲突双向合并（含删除墓碑；若执行「彻底清空」，一并将远端所有旧账单加入墓碑）
    SyncMetadata effectiveMeta = meta;
    if (clearRemoteTransactions && remoteMap != null) {
      final remoteIds = (remoteMap['transactions'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((m) => m['id'])
          .whereType<String>();
      effectiveMeta = meta.copyWith(
        deletedIds: {...meta.deletedIds, ...remoteIds}.toList(),
      );
    }

    final merged = mergePayloads(
      localTransactions: clearRemoteTransactions ? const [] : transactions,
      localMeta: effectiveMeta,
      localCategories: categories,
      localPaymentMethods: paymentMethods,
      localMonthlyBudget: monthlyBudget,
      localMerchantRules: merchantRules,
      localRecurringRules: recurringRules,
      remoteJson: remoteMap,
    );

    // 3. 写回合并后的权威快照到 WebDAV
    final payloadBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'app': '海先生记账本',
        'transactions': merged.transactions.map((e) => e.toJson()).toList(),
        'categories': merged.categories.map((e) => e.toJson()).toList(),
        'paymentMethods':
            merged.paymentMethods.map((e) => e.toJson()).toList(),
        'deletedIds': merged.deletedIds,
        'merchantRules': merged.merchantRules,
        'ignoredMerchants': merged.ignoredMerchants,
        'deletedMerchantRules': merged.deletedMerchantRules,
        'recurringRules': merged.recurringRules.map((e) => e.toJson()).toList(),
        'monthlyBudget': merged.monthlyBudget ?? monthlyBudget,
        'categoriesUpdatedAt':
            merged.categoriesUpdatedAt?.toUtc().toIso8601String(),
        'paymentMethodsUpdatedAt':
            merged.paymentMethodsUpdatedAt?.toUtc().toIso8601String(),
        'budgetUpdatedAt': merged.budgetUpdatedAt?.toUtc().toIso8601String(),
        'merchantRulesUpdatedAt':
            merged.merchantRulesUpdatedAt?.toUtc().toIso8601String(),
        'recurringRulesUpdatedAt':
            merged.recurringRulesUpdatedAt?.toUtc().toIso8601String(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      }),
    );

    var putResp = await _sendWebDav(
      'PUT',
      fileUrl,
      headers: _authHeaders(config, isJson: true),
      body: payloadBytes,
      timeout: const Duration(seconds: 15),
    );

    // 若父目录尚未创建（常见返回 409 Conflict 或 404），先 MKCOL 再重试一次 PUT
    if (putResp.statusCode == 409 || putResp.statusCode == 404) {
      await _ensureRemoteDirectories(config);
      putResp = await _sendWebDav(
        'PUT',
        fileUrl,
        headers: _authHeaders(config, isJson: true),
        body: payloadBytes,
        timeout: const Duration(seconds: 15),
      );
    }

    if (putResp.statusCode == 401 || putResp.statusCode == 403) {
      throw Exception(_authErrorMessage(putResp.statusCode));
    }
    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw Exception('上传 WebDAV 文件失败（HTTP ${putResp.statusCode}）');
    }

    return merged;
  }

  /// 纯函数双向合并逻辑（方便单元测试与本地验证）。
  static CloudSyncResult mergePayloads({
    required List<TransactionRecord> localTransactions,
    required SyncMetadata localMeta,
    required List<ExpenseCategory> localCategories,
    List<PaymentMethodItem> localPaymentMethods = kDefaultPaymentMethods,
    required double localMonthlyBudget,
    Map<String, String> localMerchantRules = const {},
    List<RecurringRule> localRecurringRules = const [],
    required Map<String, dynamic>? remoteJson,
  }) {
    final remoteDeleted = (remoteJson?['deletedIds'] as List<dynamic>? ?? const [])
        .whereType<String>();
    final deletedSet = <String>{...localMeta.deletedIds, ...remoteDeleted};

    final txMap = <String, TransactionRecord>{};

    void upsert(TransactionRecord tx) {
      if (deletedSet.contains(tx.id)) return;
      final existing = txMap[tx.id];
      if (existing == null || !tx.updatedAt.isBefore(existing.updatedAt)) {
        txMap[tx.id] = tx;
      }
    }

    final remoteTxs = (remoteJson?['transactions'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TransactionRecord.fromJson);
    for (final tx in remoteTxs) {
      upsert(tx);
    }
    for (final tx in localTransactions) {
      upsert(tx);
    }

    final mergedTxs = txMap.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // 分类合并：谁的 categoriesUpdatedAt 更新就采用谁
    final remoteCats = (remoteJson?['categories'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ExpenseCategory.fromJson)
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final remoteCatTime = DateTime.tryParse(
            (remoteJson?['categoriesUpdatedAt'] as String?) ?? '')
        ?.toLocal();

    List<ExpenseCategory> finalCategories = localCategories;
    DateTime? finalCatTime = localMeta.categoriesUpdatedAt;
    if (remoteCats.isNotEmpty) {
      final remoteIsNewer = localMeta.categoriesUpdatedAt == null ||
          (remoteCatTime != null &&
              remoteCatTime.isAfter(localMeta.categoriesUpdatedAt!));
      if (remoteIsNewer) {
        finalCategories = remoteCats;
        finalCatTime = remoteCatTime;
      }
    }

    // 支付途径合并：谁的 paymentMethodsUpdatedAt 更新就采用谁
    final remoteMethods =
        (remoteJson?['paymentMethods'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(PaymentMethodItem.fromJson)
            .toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final remoteMethodTime = DateTime.tryParse(
            (remoteJson?['paymentMethodsUpdatedAt'] as String?) ?? '')
        ?.toLocal();

    List<PaymentMethodItem> finalPaymentMethods = localPaymentMethods;
    DateTime? finalMethodTime = localMeta.paymentMethodsUpdatedAt;
    if (remoteMethods.isNotEmpty) {
      final remoteIsNewer = localMeta.paymentMethodsUpdatedAt == null ||
          (remoteMethodTime != null &&
              remoteMethodTime.isAfter(localMeta.paymentMethodsUpdatedAt!));
      if (remoteIsNewer) {
        finalPaymentMethods = remoteMethods;
        finalMethodTime = remoteMethodTime;
      }
    }

    // 预算合并：谁的 budgetUpdatedAt 更新就采用谁
    final remoteBudget = (remoteJson?['monthlyBudget'] as num?)?.toDouble();
    final remoteBudgetTime =
        DateTime.tryParse((remoteJson?['budgetUpdatedAt'] as String?) ?? '')
            ?.toLocal();
    double finalBudget = localMonthlyBudget;
    DateTime? finalBudgetTime = localMeta.budgetUpdatedAt;
    if (remoteBudget != null && remoteBudget > 0) {
      final remoteIsNewer = localMeta.budgetUpdatedAt == null ||
          (remoteBudgetTime != null &&
              remoteBudgetTime.isAfter(localMeta.budgetUpdatedAt!));
      if (remoteIsNewer) {
        finalBudget = remoteBudget;
        finalBudgetTime = remoteBudgetTime;
      }
    }

    // 商户分类记忆合并：跨端新增规则取并集（冲突键以较新时间戳为准），同时尊重 deletedMerchantRules 墓碑与 ignoredMerchants 忽略名单，彻底杜绝已删习惯在云同步后复活
    final rawRemoteRules = remoteJson?['merchantRules'];
    final remoteRules = <String, String>{};
    if (rawRemoteRules is Map<String, dynamic>) {
      for (final entry in rawRemoteRules.entries) {
        if (entry.value is String && (entry.value as String).isNotEmpty) {
          remoteRules[entry.key] = entry.value as String;
        }
      }
    }
    final remoteIgnored =
        (remoteJson?['ignoredMerchants'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
    final remoteDeletedRules =
        (remoteJson?['deletedMerchantRules'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet();
    final remoteRulesTime = DateTime.tryParse(
            (remoteJson?['merchantRulesUpdatedAt'] as String?) ?? '')
        ?.toLocal();
    final localRulesTime = localMeta.merchantRulesUpdatedAt;
    final remoteRulesNewer = localRulesTime == null ||
        (remoteRulesTime != null && remoteRulesTime.isAfter(localRulesTime));

    final mergedIgnoredMerchants = remoteRulesNewer
        ? (remoteIgnored.isNotEmpty || remoteRulesTime != null
            ? remoteIgnored
            : List<String>.from(localMeta.ignoredMerchants))
        : List<String>.from(localMeta.ignoredMerchants);
    final mergedDeletedRules = <String>{
      ...localMeta.deletedMerchantRules,
      ...remoteDeletedRules,
    };
    // 若较新一方显式重新学习/新增了某商户，将其从墓碑移除
    final newerRules = remoteRulesNewer ? remoteRules : localMerchantRules;
    mergedDeletedRules.removeWhere(newerRules.containsKey);

    final mergedMerchantRules = (remoteRulesNewer
            ? <String, String>{...localMerchantRules, ...remoteRules}
            : <String, String>{...remoteRules, ...localMerchantRules})
      ..removeWhere(
        (k, _) =>
            mergedDeletedRules.contains(k) ||
            mergedIgnoredMerchants.any(
              (ig) => k == ig || (ig.length >= 2 && k.contains(ig)),
            ),
      );
    final finalMerchantRulesTime = remoteRulesNewer
        ? (remoteRulesTime ?? localRulesTime)
        : localRulesTime;
    final trimmedDeletedRules = mergedDeletedRules.toList()..sort();

    // 周期规则合并：谁的 recurringRulesUpdatedAt 更新就采用谁
    final remoteRecurring =
        (remoteJson?['recurringRules'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RecurringRule.fromJson)
            .toList();
    final remoteRecurringTime = DateTime.tryParse(
            (remoteJson?['recurringRulesUpdatedAt'] as String?) ?? '')
        ?.toLocal();
    List<RecurringRule> finalRecurringRules = localRecurringRules;
    DateTime? finalRecurringTime = localMeta.recurringRulesUpdatedAt;
    if (remoteRecurring.isNotEmpty) {
      final remoteIsNewer = localMeta.recurringRulesUpdatedAt == null ||
          (remoteRecurringTime != null &&
              remoteRecurringTime.isAfter(localMeta.recurringRulesUpdatedAt!));
      if (remoteIsNewer) {
        finalRecurringRules = remoteRecurring;
        finalRecurringTime = remoteRecurringTime;
      }
    }

    final deletedList = deletedSet.toList();
    final trimmedDeleted = deletedList.length > 2000
        ? deletedList.sublist(deletedList.length - 2000)
        : deletedList;

    return CloudSyncResult(
      transactions: mergedTxs,
      categories: finalCategories,
      paymentMethods: finalPaymentMethods,
      deletedIds: trimmedDeleted,
      merchantRules: mergedMerchantRules,
      ignoredMerchants: mergedIgnoredMerchants,
      deletedMerchantRules: trimmedDeletedRules.length > 500
          ? trimmedDeletedRules.sublist(trimmedDeletedRules.length - 500)
          : trimmedDeletedRules,
      recurringRules: finalRecurringRules,
      monthlyBudget: finalBudget,
      categoriesUpdatedAt: finalCatTime,
      paymentMethodsUpdatedAt: finalMethodTime,
      budgetUpdatedAt: finalBudgetTime,
      merchantRulesUpdatedAt: finalMerchantRulesTime,
      recurringRulesUpdatedAt: finalRecurringTime,
      syncedAt: DateTime.now(),
    );
  }

  /// 从 WebDAV 拉取热更新识账规则（`<remoteDir>/parser_hotfix.json`）。
  /// 云端尚未创建该文件（HTTP 404/409）时返回 `null`，绝不影响主账本同步。
  Future<ParserHotfixConfig?> fetchParserHotfix(CloudSyncConfig config) async {
    if (!config.isReady) {
      throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
    }
    final uri = _fileUri(config, fileName: remoteHotfixFileName);
    final resp = await _sendWebDav(
      'GET',
      uri,
      headers: _authHeaders(config),
      timeout: const Duration(seconds: 8),
    );
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw Exception(_authErrorMessage(resp.statusCode));
    }
    if (resp.statusCode == 404 || resp.statusCode == 409) {
      return null;
    }
    if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
      throw Exception('读取云端识账热更新失败（HTTP ${resp.statusCode}）');
    }
    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map<String, dynamic>) return null;
    // 防御：若误返回主账本快照而非 hotfix JSON，忽略之
    if (decoded.containsKey('transactions') &&
        !decoded.containsKey('preferVlmMultiItem') &&
        !decoded.containsKey('aiPromptAppend')) {
      return null;
    }
    return ParserHotfixConfig.fromJson(decoded);
  }

  /// 将识账热更新规则推送至 WebDAV（`<remoteDir>/parser_hotfix.json`）。
  Future<void> uploadParserHotfix(
    CloudSyncConfig config,
    ParserHotfixConfig hotfix,
  ) async {
    if (!config.isReady) {
      throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
    }
    final uri = _fileUri(config, fileName: remoteHotfixFileName);
    final payloadBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(hotfix.toJson()),
    );
    var putResp = await _sendWebDav(
      'PUT',
      uri,
      headers: _authHeaders(config, isJson: true),
      body: payloadBytes,
      timeout: const Duration(seconds: 12),
    );
    if (putResp.statusCode == 409 || putResp.statusCode == 404) {
      await _ensureRemoteDirectories(config);
      putResp = await _sendWebDav(
        'PUT',
        uri,
        headers: _authHeaders(config, isJson: true),
        body: payloadBytes,
        timeout: const Duration(seconds: 12),
      );
    }
    if (putResp.statusCode == 401 || putResp.statusCode == 403) {
      throw Exception(_authErrorMessage(putResp.statusCode));
    }
    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw Exception('推送识账热更新失败（HTTP ${putResp.statusCode}）');
    }
  }

  /// 将脱敏后的最近一次截屏识别样本归档到 WebDAV `<remoteDir>/debug_cases/`，
  /// 便于后续按真实样本快速补充热更新 Prompt 或规则（绝不上传原图与密钥）。
  Future<String> uploadDebugSample(
    CloudSyncConfig config,
    ScreenshotDebugSample sample, {
    String userNote = '',
  }) async {
    if (!config.isReady) {
      throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
    }
    final clean = sample.sanitized();
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final fileName = 'case_$stamp.json';
    final uri = _fileUri(
      config,
      fileName: fileName,
      subDir: remoteDebugDirName,
    );
    final bodyMap = {
      ...clean.toJson(),
      if (userNote.trim().isNotEmpty)
        'userNote': ScreenshotDebugSample.redactSensitiveText(userNote.trim()),
      'uploadedAt': now.toUtc().toIso8601String(),
    };
    final payloadBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(bodyMap),
    );

    await _ensureRemoteDirectories(config, extraSubDir: remoteDebugDirName);
    final putResp = await _sendWebDav(
      'PUT',
      uri,
      headers: _authHeaders(config, isJson: true),
      body: payloadBytes,
      timeout: const Duration(seconds: 12),
    );
    if (putResp.statusCode == 401 || putResp.statusCode == 403) {
      throw Exception(_authErrorMessage(putResp.statusCode));
    }
    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw Exception('归档诊断样本失败（HTTP ${putResp.statusCode}）');
    }
    return fileName;
  }

  /// 将脱敏后的运行诊断日志报告写入 WebDAV 同步根目录 `<remoteDir>/hai_ledger_diagnostics.log`
  /// （与 `hai_ledger_sync.json`、`parser_hotfix.json` 同级，覆盖更新为最新完整日志，方便直接查阅）。
  Future<String> uploadDiagnosticLogReport(
    CloudSyncConfig config,
    String reportText,
  ) async {
    if (!config.isReady) {
      throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
    }
    const fileName = remoteDiagnosticLogFileName;
    final uri = _fileUri(config, fileName: fileName);
    final payloadBytes = utf8.encode(reportText);
    final headers = <String, String>{
      ..._authHeaders(config, isJson: false),
      'Content-Type': 'text/plain; charset=utf-8',
    };
    var putResp = await _sendWebDav(
      'PUT',
      uri,
      headers: headers,
      body: payloadBytes,
      timeout: const Duration(seconds: 12),
    );
    if (putResp.statusCode == 409 || putResp.statusCode == 404) {
      await _ensureRemoteDirectories(config);
      putResp = await _sendWebDav(
        'PUT',
        uri,
        headers: headers,
        body: payloadBytes,
        timeout: const Duration(seconds: 12),
      );
    }
    if (putResp.statusCode == 401 || putResp.statusCode == 403) {
      throw Exception(_authErrorMessage(putResp.statusCode));
    }
    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw Exception('同步运行诊断日志失败（HTTP ${putResp.statusCode}）');
    }
    return fileName;
  }

  String _authErrorMessage(int code) {
    return 'WebDAV 鉴权失败（HTTP $code），请检查账号和密码；若使用坚果云请务必使用「第三方应用密码」。';
  }
}
