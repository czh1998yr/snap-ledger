import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';
import 'local_payment_parser.dart';
import 'transaction_deduplicator.dart';

/// 远程 AI 解析过程中的实时阶段通知（与 iOS `SwiftAiParseStage` 保持双端一致）。
class AiParseStage {
  const AiParseStage({
    required this.stepIndex,
    required this.progress,
    required this.title,
    required this.detail,
    this.isCompleted = false,
    this.isFallback = false,
  });

  /// 0: 整理原文；1: 连接并等待模型推理；2: 核对商户与用途；3: 完成或回退
  final int stepIndex;
  final double progress;
  final String title;
  final String detail;
  final bool isCompleted;
  final bool isFallback;
}

/// 批量打包 AI 复核返回的单笔修订建议。
class BatchReviewSuggestion {
  const BatchReviewSuggestion({
    required this.id,
    required this.merchant,
    required this.paymentMethod,
    required this.categoryId,
    required this.note,
  });

  final String id;
  final String merchant;
  final String paymentMethod;
  final String categoryId;
  final String note;
}

/// 统一截屏识账返回结构（兼容 0 笔 / 单笔 / 多笔，供 Flutter 相册导入与 iOS 截屏协议对齐）。
class ScreenshotParseResult {
  const ScreenshotParseResult({
    required this.items,
    required this.usedAi,
    this.usedVision = false,
    this.diagnostic = '',
    this.emptyReason,
  });

  final List<ParsedPayment> items;
  final bool usedAi;
  final bool usedVision;
  final String diagnostic;
  final String? emptyReason;
}

/// 双轨解析服务：优先调用用户配置的 OpenAI 兼容轻量大模型；
/// 未开启、断网或超时自动无缝回退到 [LocalPaymentParser]。
class HybridPaymentParser {
  HybridPaymentParser({
    LocalPaymentParser? localParser,
    http.Client? httpClient,
  })  : _localParser = localParser ?? const LocalPaymentParser(),
        _httpClient = httpClient ?? http.Client();

  final LocalPaymentParser _localParser;
  final http.Client _httpClient;

  /// 记录拒收 `response_format` 或需直接发极简请求的「接口+模型」键，避免每次记账白发两轮请求。
  final Set<String> _plainFallbackKeys = <String>{};

  /// 记录运行期明确返回「不支持视觉/图片输入」的「视觉接口+模型」键（仅凭真实服务端报错记忆，绝不静态拒绝用户显式开启的 DeepSeek 等视觉端点）。
  final Set<String> _visionUnsupportedKeys = <String>{};

  /// 从 `/models` 接口响应元数据自动探测到的模型上下文窗口缓存：`baseUrl|model` -> tokens。
  final Map<String, int> _probedContextWindows = <String, int>{};

  int? probedContextWindowFor(String baseUrl, String model) {
    final key = '${baseUrl.trim()}|${model.trim().toLowerCase()}';
    return _probedContextWindows[key];
  }

  Map<String, int> get probedContextWindows =>
      Map<String, int>.unmodifiable(_probedContextWindows);

  void recordProbedContextWindow(String baseUrl, String model, int tokens) {
    if (tokens < 2048 || tokens > 4000000) return;
    final key = '${baseUrl.trim()}|${model.trim().toLowerCase()}';
    _probedContextWindows[key] = tokens;
  }

  int? _extractContextLengthFromModelMeta(Map<String, dynamic> item) {
    int? readNum(dynamic v) {
      if (v is num) {
        final i = v.toInt();
        return (i >= 2048 && i <= 4000000) ? i : null;
      }
      if (v is String) {
        final i = int.tryParse(v.trim());
        return (i != null && i >= 2048 && i <= 4000000) ? i : null;
      }
      return null;
    }

    for (final k in const [
      'context_length',
      'max_context_length',
      'context_window',
      'input_token_limit',
      'max_model_len',
      'max_input_tokens',
      'max_tokens',
    ]) {
      final hit = readNum(item[k]);
      if (hit != null) return hit;
    }
    final topProvider = item['top_provider'];
    if (topProvider is Map<String, dynamic>) {
      final hit = readNum(topProvider['context_length']);
      if (hit != null) return hit;
    }
    final limits = item['limits'];
    if (limits is Map<String, dynamic>) {
      final hit = readNum(limits['context_length'] ?? limits['input_tokens']);
      if (hit != null) return hit;
    }
    return null;
  }

  static bool hasPaymentContext(String text) {
    return RegExp(
      r'¥|￥|元|人民币|RMB|CNY|支付|付款|收款|扣款|实付|消费|账单|转账|红包|退款|订单|交易|银行|花呗|零钱|月付|白条|Apple\s*Pay',
      caseSensitive: false,
    ).hasMatch(text);
  }

  Future<ParsedPayment> parse({
    required String rawText,
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    bool forceAi = false,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    String? spatialPromptText,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
    void Function(AiParseStage stage)? onStage,
  }) async {
    final now = referenceNow ?? DateTime.now();
    final fallback = _localParser.applyHotfix(
      _localParser.parse(
        rawText,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: config.preferAccountPaymentMethod,
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: rawText,
    );

    final hasImage = imageBytes != null && imageBytes.isNotEmpty;
    if (rawText.trim().isEmpty && !hasImage) {
      return fallback;
    }

    if (!forceAi) {
      if (!config.isAutoReady ||
          _localParser.isOwnAppScreen(rawText) ||
          _localParser.isNonTransactionMessage(rawText) ||
          _localParser.matchesExtraNonTransactionKeywords(rawText, hotfix) ||
          _localParser.isUnconfirmedChatTransferOnly(rawText) ||
          _localParser.isUnpaidGroupSplitOnly(rawText)) {
        if (config.isReady && !config.autoUseAi) {
          return ParsedPayment(
            amount: fallback.amount,
            type: fallback.type,
            merchant: fallback.merchant,
            paymentMethod: fallback.paymentMethod,
            suggestedCategoryId: fallback.suggestedCategoryId,
            suggestedCategoryName: fallback.suggestedCategoryName,
            transactionTime: fallback.transactionTime,
            note: fallback.note,
            usedAi: false,
            diagnostic: '本地规则秒识（已关闭自动 AI，可点「AI 重新识别」）',
          );
        }
        return fallback;
      }

      // 泛化无商户推送通知（如「你有一笔11.40元的支出，点击领6元话费券。」）本地已提取全部有效字段，不浪费远程 AI 请求
      if (!hasImage && _localParser.isGenericMerchantlessNotification(rawText)) {
        return fallback;
      }

      if (fallback.amount == null && !hasPaymentContext(rawText) && !hasImage) {
        return fallback;
      }

      if (_shouldSkipAiForFastTrack(
        rawText: rawText,
        fallback: fallback,
        config: config,
        merchantRules: merchantRules,
      )) {
        return ParsedPayment(
          amount: fallback.amount,
          type: fallback.type,
          merchant: fallback.merchant,
          paymentMethod: fallback.paymentMethod,
          suggestedCategoryId: fallback.suggestedCategoryId,
          suggestedCategoryName: fallback.suggestedCategoryName,
          transactionTime: fallback.transactionTime,
          note: fallback.note,
          usedAi: false,
          diagnostic: '本地极速快车道命中（已免等 AI）',
        );
      }
    } else if (!config.hasCredentials && !config.hasVisionCredentials) {
      return ParsedPayment(
        amount: fallback.amount,
        type: fallback.type,
        merchant: fallback.merchant,
        paymentMethod: fallback.paymentMethod,
        suggestedCategoryId: fallback.suggestedCategoryId,
        suggestedCategoryName: fallback.suggestedCategoryName,
        transactionTime: fallback.transactionTime,
        note: fallback.note,
        usedAi: false,
        diagnostic: '尚未填写 AI Base URL 或 API Key，请先在「AI 识文灵犀」配置',
      );
    }

    try {
      final effectiveConfig = forceAi
          ? config.copyWith(
              enabled: true,
              autoUseAi: true,
              aiFastTrack: false,
              timeoutSeconds:
                  config.timeoutSeconds < 25 ? 25 : config.timeoutSeconds,
            )
          : config;
      final aiResult = await _parseWithAi(
        rawText: rawText,
        spatialPromptText: spatialPromptText,
        imageBytes: imageBytes,
        imageMimeType: imageMimeType,
        config: effectiveConfig,
        categories: categories,
        paymentMethods: paymentMethods,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        fallback: fallback,
        merchantRules: merchantRules,
        recentTransactions: recentTransactions,
        strictDiagnostics: forceAi,
        hotfix: hotfix,
        onStage: onStage,
      );
      if (aiResult != null) {
        return aiResult;
      }
      return fallback;
    } catch (e) {
      onStage?.call(
        AiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: '已保留本地结果',
          detail: 'AI 解析失败（$e）',
          isCompleted: true,
          isFallback: true,
        ),
      );
      return ParsedPayment(
        amount: fallback.amount,
        type: fallback.type,
        merchant: fallback.merchant,
        paymentMethod: fallback.paymentMethod,
        suggestedCategoryId: fallback.suggestedCategoryId,
        suggestedCategoryName: fallback.suggestedCategoryName,
        transactionTime: fallback.transactionTime,
        note: fallback.note,
        usedAi: false,
        diagnostic: 'AI 解析失败，已保留本地结果（$e）',
      );
    }
  }

  /// 统一截屏多笔识别协议（支持 0 笔 / 单笔 / 多笔）：
  /// - 具备视觉能力且开启 `hotfix.preferVlmMultiItem` 时，使用统一 `{"items":[...],"reason":"..."}` 协议一次识别整屏所有有效交易；
  /// - 视觉模式开启时不让纯文本 OCR 的待支付启发式拦截 VLM，避免浅色已付气泡漏识；
  /// - 开启极速快车道时，高置信度单笔与明确多笔列表仍保持 0ms 离线秒识。
  Future<ScreenshotParseResult> parseScreenshotItems({
    required String rawText,
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    bool forceAi = false,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    String? spatialPromptText,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
    void Function(AiParseStage stage)? onStage,
  }) async {
    final now = referenceNow ?? DateTime.now();

    if (_localParser.isOwnAppScreen(rawText)) {
      return const ScreenshotParseResult(
        items: [],
        usedAi: false,
        diagnostic: '本应用界面，已跳过',
        emptyReason: '检测到当前截屏是「海先生记账本」自身页面，已跳过以免重复记录。',
      );
    }
    if (!forceAi &&
        (_localParser.isNonTransactionMessage(rawText) ||
            _localParser.matchesExtraNonTransactionKeywords(rawText, hotfix))) {
      return const ScreenshotParseResult(
        items: [],
        usedAi: false,
        diagnostic: '非交易页面，已跳过',
        emptyReason: '截屏未发现可入账交易（系统设置/验证码/非账单界面），已跳过记账。',
      );
    }

    final localBatch = _localParser
        .parseBillList(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
          preferAccountPaymentMethod: config.preferAccountPaymentMethod,
        )
        .map(
          (item) => _localParser.applyHotfix(
            item,
            hotfix: hotfix,
            categories: categories,
          ),
        )
        .toList();

    final localSingle = _localParser.applyHotfix(
      _localParser.parse(
        rawText,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: config.preferAccountPaymentMethod,
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: rawText,
    );

    ScreenshotParseResult buildLocalFallback(String diagnostic) {
      if (localBatch.length >= 2) {
        return ScreenshotParseResult(
          items: localBatch,
          usedAi: false,
          diagnostic: diagnostic,
        );
      }
      if (localSingle.amount != null && localSingle.amount! > 0) {
        return ScreenshotParseResult(
          items: [localSingle],
          usedAi: false,
          diagnostic: diagnostic,
        );
      }
      String? emptyReason;
      if (_localParser.isUnpaidGroupSplitOnly(rawText)) {
        emptyReason = '检测到微信群收款待支付/发起占位（尚未付款），已跳过记账。';
      } else if (_localParser.isUnconfirmedChatTransferOnly(rawText)) {
        emptyReason = '检测到聊天转账尚未确认收款（请收款/已被接收/已退还），已跳过记账。';
      }
      return ScreenshotParseResult(
        items: const [],
        usedAi: false,
        diagnostic: diagnostic,
        emptyReason: emptyReason,
      );
    }

    final hasImage = imageBytes != null && imageBytes.isNotEmpty;
    if (rawText.trim().isEmpty && !hasImage) {
      return buildLocalFallback('无文本且无图片');
    }

    final visionEndpoint = config.effectiveVisionBaseUrl.trim().isNotEmpty
        ? _resolveChatCompletionsUri(config.effectiveVisionBaseUrl)
        : null;
    final visionCacheKey =
        '${config.effectiveVisionBaseUrl.trim()}|${config.effectiveVisionModel.trim().toLowerCase()}';
    final canAttemptVision = hasImage &&
        config.useVisionForScreenshot &&
        config.hasVisionCredentials &&
        visionEndpoint != null &&
        !_visionUnsupportedKeys.contains(visionCacheKey);
    final autoCapable =
        config.isAutoReady || (canAttemptVision && config.autoUseAi);

    if (!forceAi) {
      if (!autoCapable) {
        return buildLocalFallback(
          config.isReady && !config.autoUseAi
              ? '本地规则秒识（已关闭自动 AI）'
              : '离线规则识别',
        );
      }
      // 仅在非视觉模式下才用纯文本未确认/待支付启发式短路，避免 OCR 漏读浅色已付气泡时拦截 VLM
      if (!canAttemptVision &&
          (_localParser.isUnconfirmedChatTransferOnly(rawText) ||
              _localParser.isUnpaidGroupSplitOnly(rawText))) {
        return buildLocalFallback('未确认/待支付页面，已跳过');
      }
      if (!hasImage && _localParser.isGenericMerchantlessNotification(rawText)) {
        return buildLocalFallback('通知短句本地秒识');
      }
      if (localBatch.isEmpty &&
          localSingle.amount == null &&
          !hasPaymentContext(rawText) &&
          !hasImage) {
        return buildLocalFallback('无交易上下文');
      }
      if (config.aiFastTrack) {
        if (localBatch.length >= 2) {
          return ScreenshotParseResult(
            items: localBatch,
            usedAi: false,
            diagnostic: '本地极速快车道命中（多笔）',
          );
        }
        if (localBatch.isEmpty &&
            _shouldSkipAiForFastTrack(
              rawText: rawText,
              fallback: localSingle,
              config: config,
              merchantRules: merchantRules,
            )) {
          return ScreenshotParseResult(
            items: [localSingle],
            usedAi: false,
            diagnostic: '本地极速快车道命中（已免等 AI）',
          );
        }
      }
    } else if (!config.hasCredentials && !config.hasVisionCredentials) {
      return buildLocalFallback('尚未填写 AI Base URL 或 API Key');
    }

    // 若用户显式关闭统一多笔协议，则沿用旧单笔解析 + 本地多笔兜底
    if (!hotfix.preferVlmMultiItem) {
      if (!forceAi && localBatch.length >= 2) {
        return ScreenshotParseResult(
          items: localBatch,
          usedAi: false,
          diagnostic: '本地账单列表识别（已关闭 VLM 多笔协议）',
        );
      }
      final single = await parse(
        rawText: rawText,
        config: config,
        categories: categories,
        paymentMethods: paymentMethods,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        recentTransactions: recentTransactions,
        forceAi: forceAi,
        imageBytes: imageBytes,
        imageMimeType: imageMimeType,
        spatialPromptText: spatialPromptText,
        hotfix: hotfix,
        onStage: onStage,
      );
      return ScreenshotParseResult(
        items: (single.amount != null && single.amount! > 0)
            ? [single]
            : const [],
        usedAi: single.usedAi,
        usedVision: single.diagnostic.contains('视觉'),
        diagnostic: single.diagnostic,
      );
    }

    try {
      final effectiveConfig = forceAi
          ? config.copyWith(
              enabled: true,
              autoUseAi: true,
              aiFastTrack: false,
              timeoutSeconds:
                  config.timeoutSeconds < 25 ? 25 : config.timeoutSeconds,
            )
          : config;
      final aiResult = await _parseScreenshotWithAi(
        rawText: rawText,
        spatialPromptText: spatialPromptText,
        imageBytes: imageBytes,
        imageMimeType: imageMimeType,
        config: effectiveConfig,
        categories: categories,
        paymentMethods: paymentMethods,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        localSingle: localSingle,
        merchantRules: merchantRules,
        recentTransactions: recentTransactions,
        strictDiagnostics: forceAi,
        hotfix: hotfix,
        onStage: onStage,
      );
      if (aiResult != null) {
        return aiResult;
      }
      return buildLocalFallback('AI 暂未返回有效结果，已保留本地解析');
    } catch (e) {
      onStage?.call(
        AiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: '已保留本地结果',
          detail: 'AI 解析失败（$e）',
          isCompleted: true,
          isFallback: true,
        ),
      );
      return buildLocalFallback('AI 解析失败，已保留本地结果（$e）');
    }
  }

  /// 一句话多笔识别（支持单笔支付截屏及自然语言多笔拆分，AI 失败自动回退本地拆分器）。
  Future<List<ParsedPayment>> parseMultiple({
    required String rawText,
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    bool forceAi = false,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
    void Function(AiParseStage stage)? onStage,
  }) async {
    final now = referenceNow ?? DateTime.now();
    final localItems = _localParser
        .parseMultiple(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        )
        .map(
          (item) => _localParser.applyHotfix(
            item,
            hotfix: hotfix,
            categories: categories,
          ),
        )
        .toList();

    if (rawText.trim().isEmpty) {
      return localItems;
    }

    if (!forceAi &&
        (!config.isAutoReady ||
            _localParser.isOwnAppScreen(rawText) ||
            _localParser.isNonTransactionMessage(rawText) ||
            _localParser.matchesExtraNonTransactionKeywords(rawText, hotfix) ||
            _localParser.isUnconfirmedChatTransferOnly(rawText) ||
            _localParser.isUnpaidGroupSplitOnly(rawText))) {
      return localItems;
    }
    if (!forceAi &&
        config.aiFastTrack &&
        (_localParser.isChatTransferScreen(rawText) ||
            _localParser.extractChatGroupSplitPayments(rawText).isNotEmpty) &&
        localItems.isNotEmpty &&
        localItems.every((i) => i.amount != null && i.amount! > 0)) {
      return localItems;
    }
    if (forceAi && !config.hasCredentials) {
      return localItems;
    }

    final shouldUseMultiAi = !_localParser.isStructuredReceiptOrSms(rawText) &&
        (localItems.length >= 2 ||
            RegExp(r'\d+(?:\.\d{1,2})?').allMatches(rawText).length >= 2);
    if (!shouldUseMultiAi) {
      final single = await parse(
        rawText: rawText,
        config: config,
        categories: categories,
        paymentMethods: paymentMethods,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        recentTransactions: recentTransactions,
        forceAi: forceAi,
        hotfix: hotfix,
        onStage: onStage,
      );
      return [single];
    }

    try {
      final effectiveConfig = forceAi
          ? config.copyWith(
              enabled: true,
              autoUseAi: true,
              aiFastTrack: false,
              timeoutSeconds:
                  config.timeoutSeconds < 25 ? 25 : config.timeoutSeconds,
            )
          : config;
      final modelLabel = effectiveConfig.model.trim().isEmpty
          ? '当前模型'
          : effectiveConfig.model.trim();
      onStage?.call(
        AiParseStage(
          stepIndex: 1,
          progress: 0.38,
          title: 'AI 正在拆分多笔账单',
          detail: '已送出原文，等待 $modelLabel 推理拆分…',
        ),
      );
      final aiItems = await _parseMultipleWithAi(
        rawText: rawText,
        config: effectiveConfig,
        categories: categories,
        paymentMethods: paymentMethods,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        recentTransactions: recentTransactions,
        hotfix: hotfix,
      );
      if (aiItems != null && aiItems.isNotEmpty) {
        onStage?.call(
          AiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: 'AI 拆分完成',
            detail: '已拆出 ${aiItems.length} 笔账单',
            isCompleted: true,
          ),
        );
        return aiItems;
      }
    } catch (_) {
      // 自动回退本地拆分结果
    }
    return localItems;
  }

  /// 调用 OpenAI 兼容 `/models` 接口拉取当前中转站/供应商支持的模型列表，并把快速轻量模型排在前面。
  Future<List<String>> fetchAvailableModels(AiParserConfig config) async {
    if (config.baseUrl.trim().isEmpty || config.apiKey.trim().isEmpty) {
      throw Exception('请先填写 Base URL 和 API Key');
    }
    final uri = _resolveModelsUri(config.baseUrl);
    final headers = {
      'Authorization': 'Bearer ${config.apiKey.trim()}',
      'Accept': 'application/json',
    };
    try {
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));
      final rawBody =
          utf8.decode(response.bodyBytes, allowMalformed: true).trim();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String detail = '';
        try {
          final map = jsonDecode(rawBody);
          if (map is Map<String, dynamic>) {
            detail = _extractServerErrorMessage(map) ?? '';
          }
        } catch (_) {}
        throw Exception(
          detail.isNotEmpty
              ? 'HTTP ${response.statusCode}：$detail'
              : 'HTTP ${response.statusCode}',
        );
      }
      final decoded = jsonDecode(rawBody);
      final ids = <String>{};
      void collectFromList(List<dynamic> list) {
        for (final item in list) {
          if (item is String && item.trim().isNotEmpty) {
            ids.add(item.trim());
          } else if (item is Map<String, dynamic>) {
            final id = item['id'] ?? item['name'] ?? item['model'];
            if (id is String && id.trim().isNotEmpty) {
              final cleanId = id.trim();
              ids.add(cleanId);
              final ctx = _extractContextLengthFromModelMeta(item);
              if (ctx != null) {
                recordProbedContextWindow(config.baseUrl, cleanId, ctx);
              }
            }
          }
        }
      }

      if (decoded is Map<String, dynamic>) {
        if (decoded['data'] is List<dynamic>) {
          collectFromList(decoded['data'] as List<dynamic>);
        } else if (decoded['models'] is List<dynamic>) {
          collectFromList(decoded['models'] as List<dynamic>);
        } else {
          final err = _extractServerErrorMessage(decoded);
          if (err != null && err.isNotEmpty) {
            throw Exception(err);
          }
        }
      } else if (decoded is List<dynamic>) {
        collectFromList(decoded);
      }

      if (ids.isEmpty) {
        throw Exception('接口未返回可用模型列表（请检查 Base URL 是否需要以 /v1 结尾）');
      }

      int speedRank(String id) {
        final low = id.toLowerCase();
        if (low.contains('embed') ||
            low.contains('rerank') ||
            low.contains('whisper') ||
            low.contains('tts') ||
            low.contains('dall') ||
            low.contains('image')) {
          return 90;
        }
        if (low.contains('r1') ||
            low.contains('reasoner') ||
            low.contains('thinking')) {
          return 50;
        }
        if (low.contains('flash') ||
            low.contains('turbo') ||
            low.contains('lite') ||
            low.contains('mini') ||
            low.contains('haiku') ||
            low.contains('nano') ||
            low.contains('deepseek-chat')) {
          return 10;
        }
        return 30;
      }

      final sorted = ids.toList()
        ..sort((a, b) {
          final r = speedRank(a).compareTo(speedRank(b));
          return r != 0 ? r : a.compareTo(b);
        });
      return sorted;
    } on TimeoutException {
      throw Exception('拉取模型列表超时（10 秒），请检查网络或 Base URL');
    }
  }

  Future<String> testConnection(AiParserConfig config) async {
    if (config.baseUrl.trim().isEmpty || config.apiKey.trim().isEmpty) {
      throw Exception('请先填写 Base URL 和 API Key');
    }

    final testTimeout = config.timeoutSeconds < 12 ? 12 : config.timeoutSeconds;
    final sw = Stopwatch()..start();
    try {
      final result = await _parseWithAi(
        rawText: '微信支付成功\n瑞幸咖啡(科技园店)\n¥18.90\n付款方式: 招商银行信用卡(1234)',
        config: config.copyWith(
          enabled: true,
          aiFastTrack: false,
          timeoutSeconds: testTimeout,
        ),
        categories: kDefaultCategories,
        sourceAppHint: '微信',
        strictDiagnostics: true,
      );
      sw.stop();
      if (result == null || result.amount == null) {
        throw Exception('接口返回内容无法解析为有效账单金额，请检查模型名称是否支持标准对话补全');
      }
      final secs = (sw.elapsedMilliseconds / 1000).toStringAsFixed(1);
      final suggestTimeout = (sw.elapsedMilliseconds / 1000).ceil() + 3;
      final timeoutWarn =
          sw.elapsedMilliseconds > config.timeoutSeconds * 1000
              ? '\n⚠️ 本次耗时 ${secs}s，超过了你当前设置的 ${config.timeoutSeconds}s 超时阈值，建议把「超时回退」滑块调高到 ${suggestTimeout.clamp(6, 20)} 秒，否则实际记账会被提前中断。'
              : '';
      return '连接成功（耗时 ${secs}s）！试解析结果：${result.paymentMethod} ¥${result.amount!.toStringAsFixed(2)} · '
          '${result.merchant} → 推荐用途「${result.suggestedCategoryName}」$timeoutWarn';
    } on TimeoutException {
      sw.stop();
      throw Exception(
        '等待 $testTimeout 秒仍未返回（当前网络可能无法直连该 Base URL，或模型响应过慢；若为公司内网地址请先连入对应 Wi-Fi/VPN，也可换用更快的模型）',
      );
    }
  }

  bool _isLegacyStrictVisionModel(String model) {
    final m = model.trim().toLowerCase();
    return m.contains('glm-4v') ||
        m.contains('qwen2.5-vl') ||
        m.contains('qwen-vl-plus') ||
        m.contains('qwen-vl-max') ||
        m.contains('qwen-vl-ocr');
  }

  bool _looksLikeVisionUnsupportedError(int statusCode, String? errorDetail) {
    final detail = (errorDetail ?? '').toLowerCase();
    if (statusCode == 415) return true;
    if (statusCode != 400 && statusCode != 422) return false;
    return detail.contains('image_url') ||
        detail.contains('image') ||
        detail.contains('vision') ||
        detail.contains('multimodal') ||
        detail.contains('unsupported content type') ||
        detail.contains('expected a string') ||
        detail.contains('unknown variant `image_url`') ||
        detail.contains('does not support image') ||
        detail.contains('不支持图片') ||
        detail.contains('不支持视觉') ||
        detail.contains('多模态');
  }

  Future<ParsedPayment?> _parseWithAi({
    required String rawText,
    String? spatialPromptText,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    DateTime? referenceNow,
    ParsedPayment? fallback,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    bool strictDiagnostics = false,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
    void Function(AiParseStage stage)? onStage,
  }) async {
    final now = referenceNow ?? DateTime.now();
    final hasImage = imageBytes != null && imageBytes.isNotEmpty;
    final visionEndpoint = config.effectiveVisionBaseUrl.trim().isNotEmpty
        ? _resolveChatCompletionsUri(config.effectiveVisionBaseUrl)
        : null;
    final visionCacheKey =
        '${config.effectiveVisionBaseUrl.trim()}|${config.effectiveVisionModel.trim().toLowerCase()}';
    final canAttemptVision = hasImage &&
        config.useVisionForScreenshot &&
        config.hasVisionCredentials &&
        visionEndpoint != null &&
        !_visionUnsupportedKeys.contains(visionCacheKey);

    final primaryEndpoint = config.baseUrl.trim().isNotEmpty
        ? _resolveChatCompletionsUri(config.baseUrl)
        : visionEndpoint;
    if (primaryEndpoint == null) {
      return null;
    }

    final activeModel = canAttemptVision
        ? config.effectiveVisionModel.trim()
        : config.model.trim();
    final modelLabel = activeModel.isEmpty ? '当前模型' : activeModel;
    final categorySpec = categories
        .map((c) => '${c.id}:${c.name}(${c.type.wireValue})')
        .join(', ');
    final methodSpec = paymentMethods.map((m) => m.name).join('、');
    final nowText = _formatLocalDateTime(now);
    final habitHint = _buildHabitAndFewShotHint(
      rawText: rawText,
      fallbackMerchant: fallback?.merchant ?? '',
      merchantRules: merchantRules,
      recentTransactions: recentTransactions,
      categories: categories,
    );
    final methodRule = config.preferAccountPaymentMethod
        ? '优先填实际扣款账户（如支付宝走浦发银行卡填“浦发银行”，花呗填“支付宝花呗”，微信支付分填“微信支付”），无具体银行卡再填平台；参考：$methodSpec'
        : '优先填支付平台通道（如“支付宝”“微信支付”），银行短信填对应银行；参考：$methodSpec';

    final hotfixBlock = _buildHotfixPromptBlock(hotfix);

    final systemPrompt = '''
中国消费与收款账单解析器，只输出单个合法 JSON（无解释无 Markdown）：
{"amount":number|null,"type":"expense"|"income","merchant":string,"paymentMethod":string,"categoryId":string,"transactionTime":"YYYY-MM-DD HH:mm"|null,"note":string}
规则：
1. amount 取实际成交/实付/总实付/支付金额/实收/已收到/转入/转出金额，严禁取广告推荐价、淘金币/优惠券/可抵/无门槛立减/最高抵、原价/总预估、余额/可用余额/当前余额/可用额度/卡尾号及普通聊天数字（如“一共143”）；若截屏为银行/运营商短信对话流（包含多条历史短信），只解析最底部最新的一条动账短信；微信群收款若为发起人页（含「已收到¥XX」「收到的钱将存入零钱」）取已收到金额填 "income"，若为群聊卡片或参与人页含「你支付了XX元 / 你已支付XX元」则填 "expense" 且金额严格只取本人实付额（严禁取标题汇总如「2笔共68.45元」），若仅为待支付（「立即支付 / 群收款，你需支付」）或无金额占位（「[你发起一笔群收款]」）返回 null；若聊天中仅为未点收款的「请收款/待确认收款/已过期/已退还」或别人互相转账的「已被接收」，返回 null。
2. type：严判资金真实流向！以下一律属于我方付钱/转出，必须填 "expense"：消费/付款/扣款/转出、群收款「你支付了XX元 / 你已支付」、待XXX收款/等待对方收款/对方未收款将退还给你/提醒对方收款、XXX已收钱/对方已收款/已存入对方零钱/已被接收、向XXX转账/转账给XXX、发出的红包、消费入账、先乘车后付款、收款方/转入账户等支出页字段、申请退款按钮或退款政策文案。仅当资金**实际进入我方账户**时才填 "income"：已完成退款（退款成功/已全额退款/已退款/原路退回至我方账户/交易冲正）、我方已确认收款（独立「已收钱/已收款」且存入我方零钱/余额、你已收款、「来自XXX的」已收款、群收款发起人「已收到/已收齐」、收款到账、红包已领取、向你付款/给你转账）、银行转入/存入/代发工资/报销到账/理财收益/独立正号+金额。
3. merchant 2-20字简短商户、商品名、事由或交易对方名称（如「待A二师兄隆江猪脚饭收款」提取「A二师兄隆江猪脚饭」；滴滴行程/费用说明/微信支付分打车填「滴滴出行」，绝不填地图地名或下车酒店；群聊收款优先取「来自XXX的」中的付款人昵称，群聊已付群收款卡片取「发起人名+群收款」如「王五群收款」，群收款发起页取事由如「活动收款」或「群收款」；银行工资/报销/转账短信优先提取方括号/摘要中的核心事由如「2026-11月工资」；绝不填「支付金额」「费用说明」「可抵X元」等界面标签、营销文案、银行客服号或网址）。
4. paymentMethod：$methodRule。
5. categoryId 必须选其一且收支类型必须与 type 一致：$categorySpec。
6. transactionTime 仅在有明确实际支付/收款/入账/结束/下单时间时填写（缺年份按当前 $nowText 补全为过去时间；注意区分工资所属月份如“2026-11月工资”与实际入账时间如“今天 08:50”），忽略状态栏时钟/有效期/还款日/上方旧聊天或旧短信日期，无则 null。$habitHint$hotfixBlock
''';

    final resolvedCtx = config
        .resolveContextWindow(
          probedTokens: probedContextWindowFor(config.baseUrl, config.model),
        )
        .tokens;
    final ocrMaxChars =
        resolvedCtx >= 100000 ? 3200 : (resolvedCtx >= 32000 ? 2000 : 1200);
    final singleMaxTokens =
        (resolvedCtx ~/ 3).clamp(512, 2048);
    final retryMaxTokens =
        (resolvedCtx ~/ 2).clamp(1024, 4096);
    final effectiveRawText =
        _localParser.isolateLatestBankSmsText(rawText) ?? rawText;
    final sourceForPrompt = (spatialPromptText != null &&
            spatialPromptText.trim().isNotEmpty &&
            _localParser.isolateLatestBankSmsText(rawText) == null)
        ? spatialPromptText
        : effectiveRawText;
    final compactText =
        _compactOcrTextForAi(sourceForPrompt, maxChars: ocrMaxChars);
    const ignoredHints = {
      'HaiLedger',
      'hailedger',
      'SnapLedger',
      'snapledger',
      'snap_ledger',
      '海先生记账本',
      '海先生记账',
      '快捷指令',
      'Shortcuts',
      'shortcuts',
      'SpringBoard',
    };
    final effectiveHint =
        (sourceAppHint != null && !ignoredHints.contains(sourceAppHint.trim()))
            ? sourceAppHint.trim()
            : '';
    final userPrompt = effectiveHint.isEmpty
        ? '当前时间：$nowText\n$compactText'
        : '当前时间：$nowText\n来源：$effectiveHint\n$compactText';

    onStage?.call(
      AiParseStage(
        stepIndex: 0,
        progress: 0.20,
        title: canAttemptVision ? 'AI 视觉识图中' : 'AI 正在深度识文分析',
        detail: canAttemptVision
            ? '已对截图脱敏压缩，结合 ${compactText.length} 字版面文本与 ${categories.length} 项用途'
            : '已整理 ${compactText.length} 字原文与 ${categories.length} 项用途',
      ),
    );
    onStage?.call(
      AiParseStage(
        stepIndex: 1,
        progress: 0.38,
        title: canAttemptVision ? 'AI 视觉识图中' : 'AI 正在深度识文分析',
        detail: canAttemptVision
            ? '已发送脱敏截图与版面锚点，等待 $modelLabel 视觉识别…'
            : '已送出账单原文，正在等待 $modelLabel 推理…',
      ),
    );

    String? content;
    var usedVision = false;
    var finalModelName = config.model.trim();

    if (canAttemptVision) {
      final visionConfig = config.copyWith(
        baseUrl: config.effectiveVisionBaseUrl,
        apiKey: config.effectiveVisionApiKey,
        model: config.effectiveVisionModel,
      );
      final visionPromptText = effectiveHint.isEmpty
          ? '请直接看截图（已做隐私打码）并结合下方辅助 OCR 文字提取这笔账单，忽略顶部广告/优惠券/推荐货架，只输出单个 JSON。\n当前时间：$nowText\n辅助 OCR：\n$compactText'
          : '请直接看截图（已做隐私打码）并结合下方辅助 OCR 文字提取这笔账单，忽略顶部广告/优惠券/推荐货架，只输出单个 JSON。\n当前时间：$nowText\n来源：$effectiveHint\n辅助 OCR：\n$compactText';
      final b64 = base64Encode(imageBytes);
      final visionUserContent = <Map<String, dynamic>>[
        {'type': 'text', 'text': visionPromptText},
        {
          'type': 'image_url',
          'image_url': {'url': 'data:$imageMimeType;base64,$b64'},
        },
      ];
      try {
        content = await _postChatCompletionWithFallback(
          endpoint: visionEndpoint,
          config: visionConfig,
          systemPrompt: systemPrompt,
          userContent: visionUserContent,
          maxTokens: 512,
          strictDiagnostics: strictDiagnostics && !config.hasCredentials,
          forcePlain: _isLegacyStrictVisionModel(visionConfig.model),
          visionCacheKey: visionCacheKey,
          onRetryStage: (reason) {
            onStage?.call(
              AiParseStage(
                stepIndex: 1,
                progress: 0.62,
                title: 'AI 视觉识图中',
                detail: reason,
              ),
            );
          },
        );
        if (content != null && content.isNotEmpty) {
          usedVision = true;
          finalModelName = visionConfig.model.trim();
        }
      } on _VisionUnsupportedException {
        _visionUnsupportedKeys.add(visionCacheKey);
        onStage?.call(
          const AiParseStage(
            stepIndex: 1,
            progress: 0.56,
            title: 'AI 正在深度识文分析',
            detail: '当前视觉模型拒收图片格式，已自动切换纯文本 OCR 推理…',
          ),
        );
      }
    }

    if ((content == null || content.isEmpty) && config.hasCredentials) {
      final textEndpoint = _resolveChatCompletionsUri(config.baseUrl);
      finalModelName = config.model.trim();
      content = await _postChatCompletionWithFallback(
        endpoint: textEndpoint,
        config: config,
        systemPrompt: systemPrompt,
        userContent: userPrompt,
        maxTokens: singleMaxTokens,
        strictDiagnostics: strictDiagnostics,
        onRetryStage: (reason) {
          onStage?.call(
            AiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: 'AI 正在深度识文分析',
              detail: reason,
            ),
          );
        },
      );
    }

    if (content == null || content.isEmpty) {
      if (strictDiagnostics) {
        throw Exception('接口返回内容为空，请检查模型是否被思考内容耗尽或受中转路由拦截');
      }
      return null;
    }

    var jsonMap = _unwrapSingleJsonObject(_extractJsonObject(content));
    // 长文本下部分推理/中转模型偶发夹杂说明或截断非合法 JSON：自动追加直出约束并按上下文窗口扩容重试一次
    if (jsonMap == null && config.hasCredentials) {
      onStage?.call(
        const AiParseStage(
          stepIndex: 1,
          progress: 0.72,
          title: 'AI 正在深度识文分析',
          detail: '返回结构不完整，正在用直出 JSON 模式重试…',
        ),
      );
      final retryContent = await _postChatCompletionWithFallback(
        endpoint: _resolveChatCompletionsUri(config.baseUrl),
        config: config,
        systemPrompt: '$systemPrompt\n注意：严禁输出思考过程或解释，只返回单个合法 JSON 对象。',
        userContent: userPrompt,
        maxTokens: retryMaxTokens,
        strictDiagnostics: strictDiagnostics,
        forcePlain: true,
      );
      if (retryContent != null && retryContent.isNotEmpty) {
        content = retryContent;
        jsonMap = _unwrapSingleJsonObject(_extractJsonObject(retryContent));
      }
    }
    if (jsonMap == null) {
      if (strictDiagnostics) {
        final preview = _previewText(content);
        throw Exception('模型返回内容非合法 JSON：$preview');
      }
      return null;
    }

    onStage?.call(
      const AiParseStage(
        stepIndex: 2,
        progress: 0.88,
        title: 'AI 正在核对商户与用途',
        detail: '已收到模型回复，正在校准金额、支付渠道与分类…',
      ),
    );

    final decoded = _decodeAiItem(
      jsonMap: jsonMap,
      rawText: effectiveRawText,
      categories: categories,
      paymentMethods: paymentMethods,
      now: now,
      fallback: fallback,
      modelName: finalModelName.isEmpty ? modelLabel : finalModelName,
      merchantRules: merchantRules,
      preferAccount: config.preferAccountPaymentMethod,
      preferAiCategory: strictDiagnostics,
      usedVision: usedVision,
      hotfix: hotfix,
    );
    onStage?.call(
      AiParseStage(
        stepIndex: 3,
        progress: 1.0,
        title: usedVision ? 'AI 视觉识图完成' : 'AI 识别完成',
        detail: '${decoded.merchant} → ${decoded.suggestedCategoryName}',
        isCompleted: true,
      ),
    );
    return decoded;
  }

  String _buildHotfixPromptBlock(ParserHotfixConfig hotfix) {
    final extraPrompt = hotfix.aiPromptAppend.trim();
    final extraNoise = hotfix.extraNoiseAmountWords;
    if (extraPrompt.isEmpty && extraNoise.isEmpty) return '';
    final buf = StringBuffer();
    if (extraNoise.isNotEmpty) {
      buf.write('\n额外金额噪声排除词（严禁作为实付金额）：${extraNoise.join("、")}。');
    }
    if (extraPrompt.isNotEmpty) {
      buf.write('\n【用户云端热更新补充规则（最高优先级）】：\n$extraPrompt');
    }
    return buf.toString();
  }

  /// 统一 VLM/LLM 截屏多笔 JSON 调用（`{"items": [...], "reason": "..."}`）。
  Future<ScreenshotParseResult?> _parseScreenshotWithAi({
    required String rawText,
    String? spatialPromptText,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    DateTime? referenceNow,
    required ParsedPayment localSingle,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    bool strictDiagnostics = false,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
    void Function(AiParseStage stage)? onStage,
  }) async {
    final now = referenceNow ?? DateTime.now();
    final hasImage = imageBytes != null && imageBytes.isNotEmpty;
    final visionEndpoint = config.effectiveVisionBaseUrl.trim().isNotEmpty
        ? _resolveChatCompletionsUri(config.effectiveVisionBaseUrl)
        : null;
    final visionCacheKey =
        '${config.effectiveVisionBaseUrl.trim()}|${config.effectiveVisionModel.trim().toLowerCase()}';
    final canAttemptVision = hasImage &&
        config.useVisionForScreenshot &&
        config.hasVisionCredentials &&
        visionEndpoint != null &&
        !_visionUnsupportedKeys.contains(visionCacheKey);

    final primaryEndpoint = config.baseUrl.trim().isNotEmpty
        ? _resolveChatCompletionsUri(config.baseUrl)
        : visionEndpoint;
    if (primaryEndpoint == null) return null;

    final activeModel = canAttemptVision
        ? config.effectiveVisionModel.trim()
        : config.model.trim();
    final modelLabel = activeModel.isEmpty ? '当前模型' : activeModel;
    final categorySpec = categories
        .map((c) => '${c.id}:${c.name}(${c.type.wireValue})')
        .join(', ');
    final methodSpec = paymentMethods.map((m) => m.name).join('、');
    final nowText = _formatLocalDateTime(now);
    final habitHint = _buildHabitAndFewShotHint(
      rawText: rawText,
      fallbackMerchant: localSingle.merchant,
      merchantRules: merchantRules,
      recentTransactions: recentTransactions,
      categories: categories,
    );
    final hotfixBlock = _buildHotfixPromptBlock(hotfix);
    final methodRule = config.preferAccountPaymentMethod
        ? '优先填实际扣款账户（如支付宝走浦发银行卡填“浦发银行”，花呗填“支付宝花呗”，微信支付分填“微信支付”），无具体银行卡再填平台；参考：$methodSpec'
        : '优先填支付平台通道（如“支付宝”“微信支付”），银行短信填对应银行；参考：$methodSpec';

    final systemPrompt = '''
中国消费与收款截屏统一解析器。请审阅截屏图片与辅助 OCR，识别屏幕中所有【已实际发生且归属我方】的收支记录（可能为 0 笔、1 笔或多笔）。
严格只输出单个合法 JSON（无解释无 Markdown）：
{"items":[{"amount":number,"type":"expense"|"income","merchant":string,"paymentMethod":string,"categoryId":string,"transactionTime":"YYYY-MM-DD HH:mm"|null,"note":string}],"reason":string}
规则：
1. 笔数判定：若屏幕无任何我方已完成的真实资金变动（如待支付页面、未点收款的「请收款/待确认收款/已过期/已退还」、别人互相转账的「已被接收」、群收款「你需支付/[你发起一笔群收款]」、非账单界面），必须返回 {"items":[],"reason":"简短中文原因"}；若为银行/运营商短信对话流，仅取最底部最新 1 条动账短信；若为账单列表、群聊多笔已收款或多张已付群收款卡片，请逐笔拆进 items（每笔 amount 必须 > 0）。
2. amount：只取实际成交/实付/实收/本人已支付金额，严禁取优惠券/可抵/淘金币/立减/原价/预估/余额/可用额度/卡尾号、聊天普通数字或群收款标题汇总金额（如「2笔共68.45元」中绝不取 68.45，只取「你支付了17.12元」的 17.12）。
3. type：严判资金流向！消费/付款/扣款/转出、群收款「你支付了XX元」、待对方收款/对方已收钱/已被接收/向对方转账/发出红包/申请退款按钮均填 "expense"；仅资金实际进入我方账户（已完成退款、我方已确认收款/来自XXX已收款、群收款发起人「已收到/已收齐」、银行转入/工资/报销/收益）才填 "income"。
4. merchant：2-20字简短商户/事由/对方昵称（群聊已付群收款填「发起人名+群收款」；群聊已收款填付款人昵称；滴滴行程填「滴滴出行」；绝不填界面按钮、金额标签或广告语）。
5. paymentMethod：$methodRule。
6. categoryId 必须选其一且与 type 一致：$categorySpec。
7. transactionTime：仅在有明确实际支付/收款/入账/下单时间时填写（缺年份按当前 $nowText 补全为过去时间），忽略状态栏时钟/有效期/上方旧消息日期，无则 null。$habitHint$hotfixBlock
''';

    final resolvedCtx = config
        .resolveContextWindow(
          probedTokens: probedContextWindowFor(config.baseUrl, config.model),
        )
        .tokens;
    final ocrMaxChars =
        resolvedCtx >= 100000 ? 3600 : (resolvedCtx >= 32000 ? 2400 : 1500);
    final multiMaxTokens = (resolvedCtx ~/ 2).clamp(1024, 3072);
    final effectiveRawText =
        _localParser.isolateLatestBankSmsText(rawText) ?? rawText;
    final sourceForPrompt = (spatialPromptText != null &&
            spatialPromptText.trim().isNotEmpty &&
            _localParser.isolateLatestBankSmsText(rawText) == null)
        ? spatialPromptText
        : effectiveRawText;
    final compactText =
        _compactOcrTextForAi(sourceForPrompt, maxChars: ocrMaxChars);
    const ignoredHints = {
      'HaiLedger',
      'hailedger',
      'SnapLedger',
      'snapledger',
      'snap_ledger',
      '海先生记账本',
      '海先生记账',
      '快捷指令',
      'Shortcuts',
      'shortcuts',
      'SpringBoard',
    };
    final effectiveHint =
        (sourceAppHint != null && !ignoredHints.contains(sourceAppHint.trim()))
            ? sourceAppHint.trim()
            : '';
    final userPrompt = effectiveHint.isEmpty
        ? '当前时间：$nowText\n$compactText'
        : '当前时间：$nowText\n来源：$effectiveHint\n$compactText';

    onStage?.call(
      AiParseStage(
        stepIndex: 0,
        progress: 0.20,
        title: canAttemptVision ? 'AI 视觉统一识图中' : 'AI 统一识账分析中',
        detail: canAttemptVision
            ? '已对截图脱敏压缩，结合 ${compactText.length} 字版面文本（支持单笔与多笔）'
            : '已整理 ${compactText.length} 字原文（支持单笔与多笔）',
      ),
    );
    onStage?.call(
      AiParseStage(
        stepIndex: 1,
        progress: 0.38,
        title: canAttemptVision ? 'AI 视觉统一识图中' : 'AI 统一识账分析中',
        detail: canAttemptVision
            ? '已发送脱敏截图与版面锚点，等待 $modelLabel 视觉识别…'
            : '已送出账单原文，正在等待 $modelLabel 推理…',
      ),
    );

    String? content;
    var usedVision = false;
    var finalModelName = config.model.trim();

    if (canAttemptVision) {
      final visionConfig = config.copyWith(
        baseUrl: config.effectiveVisionBaseUrl,
        apiKey: config.effectiveVisionApiKey,
        model: config.effectiveVisionModel,
      );
      final isLegacyVlm = _isLegacyStrictVisionModel(visionConfig.model);
      final visionPromptText = effectiveHint.isEmpty
          ? '请直接审阅截图（已做隐私打码）并结合下方辅助 OCR，提取屏幕中所有已完成的个人收支记录（0笔/1笔/多笔），忽略顶部广告/优惠券/待支付提示，只输出 {"items":[...],"reason":""}。\n当前时间：$nowText\n辅助 OCR：\n$compactText'
          : '请直接审阅截图（已做隐私打码）并结合下方辅助 OCR，提取屏幕中所有已完成的个人收支记录（0笔/1笔/多笔），忽略顶部广告/优惠券/待支付提示，只输出 {"items":[...],"reason":""}。\n当前时间：$nowText\n来源：$effectiveHint\n辅助 OCR：\n$compactText';
      final b64 = base64Encode(imageBytes);
      final visionUserContent = <Map<String, dynamic>>[
        {'type': 'text', 'text': visionPromptText},
        {
          'type': 'image_url',
          'image_url': {'url': 'data:$imageMimeType;base64,$b64'},
        },
      ];
      try {
        content = await _postChatCompletionWithFallback(
          endpoint: visionEndpoint,
          config: visionConfig,
          systemPrompt: systemPrompt,
          userContent: visionUserContent,
          maxTokens: isLegacyVlm ? 768 : 1024,
          strictDiagnostics: strictDiagnostics && !config.hasCredentials,
          forcePlain: isLegacyVlm,
          visionCacheKey: visionCacheKey,
          onRetryStage: (reason) {
            onStage?.call(
              AiParseStage(
                stepIndex: 1,
                progress: 0.62,
                title: 'AI 视觉统一识图中',
                detail: reason,
              ),
            );
          },
        );
        if (content != null && content.isNotEmpty) {
          usedVision = true;
          finalModelName = visionConfig.model.trim();
        }
      } on _VisionUnsupportedException {
        _visionUnsupportedKeys.add(visionCacheKey);
        onStage?.call(
          const AiParseStage(
            stepIndex: 1,
            progress: 0.56,
            title: 'AI 统一识账分析中',
            detail: '当前视觉模型拒收图片格式，已自动切换纯文本 OCR 推理…',
          ),
        );
      }
    }

    if ((content == null || content.isEmpty) && config.hasCredentials) {
      final textEndpoint = _resolveChatCompletionsUri(config.baseUrl);
      finalModelName = config.model.trim();
      content = await _postChatCompletionWithFallback(
        endpoint: textEndpoint,
        config: config,
        systemPrompt: systemPrompt,
        userContent: userPrompt,
        maxTokens: multiMaxTokens,
        strictDiagnostics: strictDiagnostics,
        onRetryStage: (reason) {
          onStage?.call(
            AiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: 'AI 统一识账分析中',
              detail: reason,
            ),
          );
        },
      );
    }

    if (content == null || content.isEmpty) {
      return null;
    }

    var jsonMap = _extractJsonObject(content);
    if (jsonMap == null && config.hasCredentials) {
      onStage?.call(
        const AiParseStage(
          stepIndex: 1,
          progress: 0.72,
          title: 'AI 统一识账分析中',
          detail: '返回结构不完整，正在用直出 JSON 模式重试…',
        ),
      );
      final retryContent = await _postChatCompletionWithFallback(
        endpoint: _resolveChatCompletionsUri(config.baseUrl),
        config: config,
        systemPrompt:
            '$systemPrompt\n注意：严禁输出思考过程或解释，只返回 {"items":[...],"reason":""}。',
        userContent: userPrompt,
        maxTokens: multiMaxTokens,
        strictDiagnostics: strictDiagnostics,
        forcePlain: true,
      );
      if (retryContent != null && retryContent.isNotEmpty) {
        jsonMap = _extractJsonObject(retryContent);
      }
    }
    if (jsonMap == null) {
      return null;
    }

    onStage?.call(
      const AiParseStage(
        stepIndex: 2,
        progress: 0.88,
        title: 'AI 正在核对账单明细',
        detail: '已收到模型回复，正在校准金额、商户与用途…',
      ),
    );

    final resolvedModel = finalModelName.isEmpty ? modelLabel : finalModelName;
    final modeTag = usedVision ? 'AI 视觉统一识图' : 'AI 统一解析';
    final reasonText = (jsonMap['reason'] as String?)?.trim() ?? '';

    final rawList =
        jsonMap['items'] ?? jsonMap['transactions'] ?? jsonMap['records'];
    if (rawList is List<dynamic>) {
      final rawMaps = rawList.whereType<Map<String, dynamic>>().toList();
      if (rawMaps.isEmpty) {
        final emptyMsg = reasonText.isNotEmpty
            ? reasonText
            : 'AI 判定当前截屏暂无已完成的个人账单。';
        onStage?.call(
          AiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: '$modeTag完成（0 笔）',
            detail: emptyMsg,
            isCompleted: true,
          ),
        );
        return ScreenshotParseResult(
          items: const [],
          usedAi: true,
          usedVision: usedVision,
          diagnostic: '$modeTag（$resolvedModel · 0 笔）',
          emptyReason: emptyMsg,
        );
      }

      if (rawMaps.length == 1) {
        final singleItem = _decodeAiItem(
          jsonMap: rawMaps.first,
          rawText: effectiveRawText,
          categories: categories,
          paymentMethods: paymentMethods,
          now: now,
          fallback: localSingle,
          modelName: resolvedModel,
          merchantRules: merchantRules,
          preferAccount: config.preferAccountPaymentMethod,
          preferAiCategory: strictDiagnostics,
          usedVision: usedVision,
          hotfix: hotfix,
        );
        if (singleItem.amount != null && singleItem.amount! > 0) {
          onStage?.call(
            AiParseStage(
              stepIndex: 3,
              progress: 1.0,
              title: usedVision ? 'AI 视觉识图完成' : 'AI 识别完成',
              detail:
                  '${singleItem.merchant} → ${singleItem.suggestedCategoryName}',
              isCompleted: true,
            ),
          );
          return ScreenshotParseResult(
            items: [singleItem],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: singleItem.diagnostic,
          );
        }
        if (reasonText.isNotEmpty) {
          return ScreenshotParseResult(
            items: const [],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: '$modeTag（$resolvedModel · 0 笔）',
            emptyReason: reasonText,
          );
        }
        return null;
      }

      final parsedItems = <ParsedPayment>[];
      final seenKeys = <String>{};
      for (final raw in rawMaps) {
        final item = _decodeAiItem(
          jsonMap: raw,
          rawText: effectiveRawText,
          categories: categories,
          paymentMethods: paymentMethods,
          now: now,
          fallback: null,
          modelName: resolvedModel,
          merchantRules: merchantRules,
          preferAccount: config.preferAccountPaymentMethod,
          preferAiCategory: strictDiagnostics,
          isMultiItem: true,
          usedVision: usedVision,
          hotfix: hotfix,
        );
        if (item.amount == null || item.amount! <= 0) continue;
        final dedupKey =
            '${item.type.wireValue}|${item.amount!.toStringAsFixed(2)}|${item.merchant}|${item.transactionTime?.millisecondsSinceEpoch ?? 0}';
        if (seenKeys.add(dedupKey)) {
          parsedItems.add(item);
        }
      }
      if (parsedItems.isEmpty) {
        if (reasonText.isNotEmpty) {
          return ScreenshotParseResult(
            items: const [],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: '$modeTag（$resolvedModel · 0 笔）',
            emptyReason: reasonText,
          );
        }
        return null;
      }
      onStage?.call(
        AiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: '$modeTag完成',
          detail: '已识别 ${parsedItems.length} 笔账单',
          isCompleted: true,
        ),
      );
      return ScreenshotParseResult(
        items: parsedItems,
        usedAi: true,
        usedVision: usedVision,
        diagnostic: '$modeTag（$resolvedModel · ${parsedItems.length} 笔）',
      );
    }

    // 兼容较弱模型忽略 items 包装、直接吐平铺单笔 JSON 的情况
    if (jsonMap.containsKey('amount') || jsonMap.containsKey('merchant')) {
      final singleItem = _decodeAiItem(
        jsonMap: jsonMap,
        rawText: effectiveRawText,
        categories: categories,
        paymentMethods: paymentMethods,
        now: now,
        fallback: localSingle,
        modelName: resolvedModel,
        merchantRules: merchantRules,
        preferAccount: config.preferAccountPaymentMethod,
        preferAiCategory: strictDiagnostics,
        usedVision: usedVision,
        hotfix: hotfix,
      );
      if (singleItem.amount != null && singleItem.amount! > 0) {
        onStage?.call(
          AiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: usedVision ? 'AI 视觉识图完成' : 'AI 识别完成',
            detail:
                '${singleItem.merchant} → ${singleItem.suggestedCategoryName}',
            isCompleted: true,
          ),
        );
        return ScreenshotParseResult(
          items: [singleItem],
          usedAi: true,
          usedVision: usedVision,
          diagnostic: singleItem.diagnostic,
        );
      }
      if (reasonText.isNotEmpty) {
        return ScreenshotParseResult(
          items: const [],
          usedAi: true,
          usedVision: usedVision,
          diagnostic: '$modeTag（$resolvedModel · 0 笔）',
          emptyReason: reasonText,
        );
      }
    }

    return null;
  }

  Map<String, dynamic>? _unwrapSingleJsonObject(Map<String, dynamic>? map) {
    if (map == null) return null;
    if (map.containsKey('amount') || map.containsKey('merchant')) return map;
    final items = map['items'] ?? map['data'] ?? map['results'];
    if (items is List<dynamic> &&
        items.isNotEmpty &&
        items.first is Map<String, dynamic>) {
      return items.first as Map<String, dynamic>;
    }
    return map;
  }

  Future<List<ParsedPayment>?> _parseMultipleWithAi({
    required String rawText,
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    String? sourceAppHint,
    required DateTime referenceNow,
    Map<String, String> merchantRules = const {},
    List<TransactionRecord> recentTransactions = const [],
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
  }) async {
    final endpoint = _resolveChatCompletionsUri(config.baseUrl);
    final categorySpec = categories
        .map((c) => '${c.id}:${c.name}(${c.type.wireValue})')
        .join(', ');
    final methodSpec = paymentMethods.map((m) => m.name).join('、');
    final nowText = _formatLocalDateTime(referenceNow);
    final habitHint = _buildHabitAndFewShotHint(
      rawText: rawText,
      fallbackMerchant: '',
      merchantRules: merchantRules,
      recentTransactions: recentTransactions,
      categories: categories,
    );
    final hotfixBlock = _buildHotfixPromptBlock(hotfix);

    final systemPrompt = '''
你是中国消费与收款账单解析助手。用户可能会用一句话描述多笔收支，或上传含多笔已收款的微信/QQ/支付宝群聊或单聊截图。
请只输出一个合法 JSON 对象，格式为 {"items": [ ... ]}，不要包含任何多余解释或 Markdown。
重要规则：
- 聊天收款截图严格遵守「要我收了才算」：只提取我方已确认收款的项（含「已收款/已收钱/已存入零钱/收款成功/收款到账/红包已领取」），绝不记录未收款的「请收款/待确认收款/已过期/已退还」和别人互相转账的「已被接收」；同一笔转账成对出现的「已被接收」和「已收款」只记 1 笔；忽略聊天普通数字（如“一共143”）。
- 群聊多笔收款请逐笔拆成多条 "income"，每条 merchant 填「来自XXX的」中的对应付款人昵称；单聊收款填顶部对方昵称。
- 群聊多笔微信「群收款」卡片只提取含「你支付了XX元 / 你已支付XX元」的我方已付支出("expense")，每条 merchant 填「发起人名+群收款」（如「王五群收款」），严禁把标题汇总金额（如「2笔共68.45元」）、未付提示（「群收款，你需支付」）或他人付款提示（「XXX支付了YYY发起的群收款」）记入账单。
items 数组中每一项字段要求：
- amount: number（实际金额，必须 > 0）
- type: "expense" 或 "income"（严禁把「待XXX收款 / 对方未收款将退还给你 / 提醒对方收款 / 对方已收钱 / 已被接收 / 向XXX转账 / 消费入账」误判为 income；仅资金实际进入我方账户才填 "income"）
- merchant: string（简短清晰的商户或事由，2-20字）
- paymentMethod: string（从用户支付途径中选最匹配的一个：$methodSpec；未提及则填“其他支付”）
- categoryId: string（必须从给定分类 id 中选最合适的一个：$categorySpec）
- transactionTime: string 或 null（格式 "YYYY-MM-DD HH:mm"，结合当前时间 $nowText 解析昨天/前天/具体日期，未提及则填 null）
- note: string（简短备注，可为空字符串）$habitHint$hotfixBlock
''';

    final resolvedCtx = config
        .resolveContextWindow(
          probedTokens: probedContextWindowFor(config.baseUrl, config.model),
        )
        .tokens;
    final multiMaxChars =
        resolvedCtx >= 100000 ? 4000 : (resolvedCtx >= 32000 ? 2400 : 1500);
    final compactMultiText =
        _compactOcrTextForAi(rawText, maxChars: multiMaxChars);
    final userPrompt = sourceAppHint == null || sourceAppHint.isEmpty
        ? '当前时间：$nowText\n请拆分并解析以下记账内容：\n$compactMultiText'
        : '当前时间：$nowText\n来源：$sourceAppHint\n请拆分并解析以下记账内容：\n$compactMultiText';

    final content = await _postChatCompletionWithFallback(
      endpoint: endpoint,
      config: config,
      systemPrompt: systemPrompt,
      userContent: userPrompt,
      maxTokens: (resolvedCtx ~/ 2).clamp(1024, 3072),
    );
    if (content == null || content.isEmpty) return null;

    final jsonMap = _extractJsonObject(content);
    if (jsonMap == null) return null;

    final rawItems = jsonMap['items'];
    if (rawItems is! List<dynamic>) return null;

    final parsedItems = <ParsedPayment>[];
    for (final raw in rawItems.whereType<Map<String, dynamic>>()) {
      final item = _decodeAiItem(
        jsonMap: raw,
        rawText: rawText,
        categories: categories,
        paymentMethods: paymentMethods,
        now: referenceNow,
        fallback: null,
        modelName: config.model,
        merchantRules: merchantRules,
        preferAccount: config.preferAccountPaymentMethod,
        isMultiItem: true,
        hotfix: hotfix,
      );
      if (item.amount != null && item.amount! > 0) {
        parsedItems.add(item);
      }
    }
    return parsedItems;
  }

  /// 批量打包复核多笔账单（单次请求并发处理 15~20 笔，比逐笔串行提速 20~50 倍）。
  Future<Map<String, BatchReviewSuggestion>> batchReviewTransactions({
    required List<TransactionRecord> batch,
    required AiParserConfig config,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    Map<String, String> merchantRules = const {},
  }) async {
    if (batch.isEmpty || !config.hasCredentials) return const {};

    final effectiveConfig = config.copyWith(
      enabled: true,
      autoUseAi: true,
      aiFastTrack: false,
      timeoutSeconds: config.timeoutSeconds < 28 ? 28 : config.timeoutSeconds,
    );
    final endpoint = _resolveChatCompletionsUri(effectiveConfig.baseUrl);
    final categorySpec = categories
        .map((c) => '${c.id}:${c.name}(${c.type.wireValue})')
        .join(', ');
    final methodSpec = paymentMethods.map((m) => m.name).join('、');
    final methodRule = effectiveConfig.preferAccountPaymentMethod
        ? '优先保留或识别具体银行卡/花呗/零钱通等实际账户，其次选平台（可选：$methodSpec）'
        : '优先选平台通道（如微信支付/支付宝，可选：$methodSpec）';

    // 精简用户历史高频习惯（最多 8 条非 other 规则）
    final catById = {for (final c in categories) c.id: c};
    final habitSamples = merchantRules.entries
        .where((e) => e.value != 'other' && catById.containsKey(e.value))
        .take(8)
        .map((e) => '${e.key}→${e.value}')
        .join('；');
    final habitLine = habitSamples.isEmpty ? '' : '\n用户常用习惯：$habitSamples';

    final systemPrompt = '''
你是高速批量账单复核器。请根据每条账单的商户、备注与原始摘要，修正其商户名、支付方式、分类 id 与简短备注。
严格只输出单个合法 JSON 对象（严禁思考过程、解释或 Markdown）：
{"items":[{"id":"原id","m":"规范商户名(2-18字)","p":"支付方式","c":"categoryId","n":"简短备注(可空)"}]}
规则：
1. 必须覆盖输入列表中的每一条 id，且绝不改变原收支方向（支出必须选 expense 分类，收入必须选 income 分类）。
2. c 必须选其一：$categorySpec；只要语义明确（如旅游/酒店/餐饮/出行/购物/水电/医疗/人情/收款），严禁偷懒填 other。
3. p：$methodRule；原渠道已经具体明确（如某银行卡/花呗）则保留。
4. m 清洗掉“扫二维码付款-给/财付通-/有限公司”等冗余前缀壳，保留干净易读的店名或事由。$habitLine
''';

    final payloadItems = batch.map((tx) {
      final rawCompact = tx.rawText
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final clippedRaw = rawCompact.length > 140
          ? rawCompact.substring(0, 140)
          : rawCompact;
      return <String, dynamic>{
        'id': tx.id,
        't': tx.type.wireValue,
        'a': double.parse(tx.amount.toStringAsFixed(2)),
        'm': tx.merchant,
        'p': tx.paymentMethod,
        'c': tx.categoryId,
        if (tx.note.trim().isNotEmpty) 'n': tx.note.trim(),
        if (clippedRaw.isNotEmpty) 'r': clippedRaw,
      };
    }).toList();

    final resolvedCtx = effectiveConfig
        .resolveContextWindow(
          probedTokens: probedContextWindowFor(
            effectiveConfig.baseUrl,
            effectiveConfig.model,
          ),
        )
        .tokens;
    final maxTokens =
        (batch.length * 140 + 400).clamp(1024, (resolvedCtx ~/ 2).clamp(1024, 6144));
    final userPrompt = '待复核账单（共 ${batch.length} 笔）：\n${jsonEncode(payloadItems)}';

    final content = await _postChatCompletionWithFallback(
      endpoint: endpoint,
      config: effectiveConfig,
      systemPrompt: systemPrompt,
      userContent: userPrompt,
      maxTokens: maxTokens,
      strictDiagnostics: true,
    );
    if (content == null || content.isEmpty) return const {};

    final jsonMap = _extractJsonObject(content);
    if (jsonMap == null) return const {};

    final rawList = jsonMap['items'] ?? jsonMap['results'] ?? jsonMap['data'];
    if (rawList is! List<dynamic>) return const {};

    final txById = {for (final tx in batch) tx.id: tx};
    final out = <String, BatchReviewSuggestion>{};
    for (final entry in rawList.whereType<Map<String, dynamic>>()) {
      final id = (entry['id'] ?? '').toString().trim();
      final original = txById[id];
      if (original == null) continue;

      final rawMerchant =
          (entry['m'] ?? entry['merchant'] ?? '').toString().trim();
      final merchant =
          rawMerchant.isNotEmpty ? rawMerchant : original.merchant;

      final rawMethod =
          (entry['p'] ?? entry['paymentMethod'] ?? '').toString().trim();
      final normalizedMethod = rawMethod.isEmpty
          ? original.paymentMethod
          : _localParser.normalizePaymentMethodName(
              rawMethod,
              availableMethods: paymentMethods,
              fallbackMethod: original.paymentMethod,
              rawText: original.rawText,
              preferAccount: effectiveConfig.preferAccountPaymentMethod,
            );

      final reqCat =
          (entry['c'] ?? entry['categoryId'] ?? '').toString().trim();
      final matchedCat = categories
          .where((c) => c.id == reqCat && c.type == original.type)
          .firstOrNull;
      final catId = matchedCat?.id ?? original.categoryId;

      final rawNote = (entry['n'] ?? entry['note'] ?? '').toString().trim();
      out[id] = BatchReviewSuggestion(
        id: id,
        merchant: merchant,
        paymentMethod: normalizedMethod,
        categoryId: catId,
        note: rawNote,
      );
    }
    return out;
  }

  /// 对同方向、同精确金额且时间相近的跨渠道/疑似重复账单对，调用 AI 做高概率语义判重。
  /// 仅返回高概率疑似重复项，最终是否删除一律交由用户二次确认。
  Future<List<DuplicateVerdictPair>> detectHighProbabilityDuplicates({
    required List<({TransactionRecord a, TransactionRecord b})> candidatePairs,
    required AiParserConfig config,
  }) async {
    if (candidatePairs.isEmpty || !config.hasCredentials) return const [];

    final effectiveConfig = config.copyWith(
      enabled: true,
      autoUseAi: true,
      aiFastTrack: false,
      timeoutSeconds: config.timeoutSeconds < 24 ? 24 : config.timeoutSeconds,
    );
    final endpoint = _resolveChatCompletionsUri(effectiveConfig.baseUrl);

    String fmtTime(DateTime d) {
      String p(int n) => n.toString().padLeft(2, '0');
      return '${d.year}-${p(d.month)}-${p(d.day)} ${p(d.hour)}:${p(d.minute)}';
    }

    String clipRaw(String raw) {
      final compact = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      return compact.length > 90 ? compact.substring(0, 90) : compact;
    }

    String sourceTag(TransactionSource s) {
      switch (s) {
        case TransactionSource.csvImport:
          return '账单导入';
        case TransactionSource.screenshot:
          return '截屏记账';
        case TransactionSource.notification:
          return '通知短信';
        case TransactionSource.applePay:
          return 'ApplePay';
        case TransactionSource.manual:
          return '手动记账';
      }
    }

    final payload = [
      for (var i = 0; i < candidatePairs.length; i++)
        {
          'idx': i,
          'gapMin': candidatePairs[i]
              .a
              .createdAt
              .difference(candidatePairs[i].b.createdAt)
              .abs()
              .inMinutes,
          'a': {
            'id': candidatePairs[i].a.id,
            'time': fmtTime(candidatePairs[i].a.createdAt),
            'amt': double.parse(candidatePairs[i].a.amount.toStringAsFixed(2)),
            'type': candidatePairs[i].a.type.wireValue,
            'm': candidatePairs[i].a.merchant,
            'p': candidatePairs[i].a.paymentMethod,
            'src': sourceTag(candidatePairs[i].a.source),
            if (candidatePairs[i].a.note.trim().isNotEmpty)
              'n': candidatePairs[i].a.note.trim(),
            if (clipRaw(candidatePairs[i].a.rawText).isNotEmpty)
              'r': clipRaw(candidatePairs[i].a.rawText),
          },
          'b': {
            'id': candidatePairs[i].b.id,
            'time': fmtTime(candidatePairs[i].b.createdAt),
            'amt': double.parse(candidatePairs[i].b.amount.toStringAsFixed(2)),
            'type': candidatePairs[i].b.type.wireValue,
            'm': candidatePairs[i].b.merchant,
            'p': candidatePairs[i].b.paymentMethod,
            'src': sourceTag(candidatePairs[i].b.source),
            if (candidatePairs[i].b.note.trim().isNotEmpty)
              'n': candidatePairs[i].b.note.trim(),
            if (clipRaw(candidatePairs[i].b.rawText).isNotEmpty)
              'r': clipRaw(candidatePairs[i].b.rawText),
          },
        },
    ];

    const systemPrompt = '''
你是记账重复交易鉴别器。输入是若干组“同收支方向、同精确金额、时间相近”的账单对。
请判断其中哪些【高概率】是现实中同一笔交易被不同途径重复记录（例如：微信/支付宝导出账单 vs 截屏记账或银行动账短信；一方写具体店铺名、另一方写财付通/美团/收单机构/企业主体全称/银行卡消费）。
严格只输出单个合法 JSON（无思考过程无解释无 Markdown）：
{"duplicates":[{"idA":"a的id","idB":"b的id","confidence":"high"|"medium","reason":"不超过16字的中文判断依据"}]}
规则：
1. 【严禁误报】群聊 AA 收款/多人转账（如「徐乾峻_Arda +21」与「黄艺_Hister +21」）、或同一张截图/列表拆出的不同对象同金额记录（即使时间相差 0 分钟且原始摘录相同），属于多笔独立交易，绝对不能判定为重复！
2. 两个明显不同的自然人姓名/微信昵称、或两家无关具体店铺（如瑞幸咖啡与蜜雪冰城），绝对不是重复，不要输出。
3. 只有当两者语义确实指向同一笔现实交易（如具体店名 vs 财付通/银联/银行扣款/企业主体壳/同店简称）时才输出；若无高概率重复，输出 {"duplicates":[]}。
''';

    final userPrompt = '请鉴别以下 ${payload.length} 组候选账单对：\n${jsonEncode(payload)}';

    final content = await _postChatCompletionWithFallback(
      endpoint: endpoint,
      config: effectiveConfig,
      systemPrompt: systemPrompt,
      userContent: userPrompt,
      maxTokens: (payload.length * 90 + 256).clamp(512, 2048),
      strictDiagnostics: true,
    );
    if (content == null || content.isEmpty) return const [];

    final jsonMap = _extractJsonObject(content);
    if (jsonMap == null) return const [];

    final rawList = jsonMap['duplicates'] ?? jsonMap['items'];
    if (rawList is! List<dynamic>) return const [];

    final validPairKeys = <String>{
      for (final p in candidatePairs) ...[
        '${p.a.id}|${p.b.id}',
        '${p.b.id}|${p.a.id}',
      ],
    };

    final verdicts = <DuplicateVerdictPair>[];
    final seenPairs = <String>{};
    for (final entry in rawList.whereType<Map<String, dynamic>>()) {
      final idA = (entry['idA'] ?? entry['a'] ?? '').toString().trim();
      final idB = (entry['idB'] ?? entry['b'] ?? '').toString().trim();
      if (idA.isEmpty || idB.isEmpty || idA == idB) continue;
      final key = '$idA|$idB';
      if (!validPairKeys.contains(key)) continue;
      final canonicalKey = idA.compareTo(idB) < 0 ? '$idA|$idB' : '$idB|$idA';
      if (!seenPairs.add(canonicalKey)) continue;

      final conf = (entry['confidence'] ?? 'medium').toString().toLowerCase();
      final rawReason = (entry['reason'] ?? '').toString().trim();
      final reason = rawReason.isEmpty
          ? 'AI 判定高概率重复（请核对）'
          : (rawReason.startsWith('AI') ? rawReason : 'AI 判定：$rawReason');
      verdicts.add(
        DuplicateVerdictPair(
          idA: idA,
          idB: idB,
          reason: reason,
          highConfidence: conf == 'high',
        ),
      );
    }
    return verdicts;
  }

  /// 优先启用 JSON 结构化输出并关闭已知模型的慢思考模式；
  /// 若遇到老旧/严格中转站拒收扩展参数，或思考模型耗尽 token 导致 content 为空，自动降级重试一次。
  Future<String?> _postChatCompletionWithFallback({
    required Uri endpoint,
    required AiParserConfig config,
    required String systemPrompt,
    required Object userContent,
    required int maxTokens,
    bool strictDiagnostics = false,
    bool forcePlain = false,
    String? visionCacheKey,
    void Function(String reason)? onRetryStage,
  }) async {
    final isVisionCall = visionCacheKey != null && userContent is List;
    final lowerUrl = config.baseUrl.toLowerCase();
    final lowerModel = config.model.toLowerCase();
    final isLegacyVlm = _isLegacyStrictVisionModel(lowerModel);
    final effectiveMaxTokens =
        (isVisionCall && isLegacyVlm && maxTokens > 1024) ? 512 : maxTokens;

    final basePayload = <String, dynamic>{
      'model': config.model.trim(),
      'temperature': 0,
      'max_tokens': effectiveMaxTokens,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userContent},
      ],
    };

    final enhancedPayload = <String, dynamic>{
      ...basePayload,
      if (!isLegacyVlm) 'response_format': {'type': 'json_object'},
    };
    if (!isLegacyVlm) {
      if (lowerUrl.contains('dashscope.aliyuncs.com') ||
          lowerModel.contains('qwen3') ||
          lowerModel.contains('qwen-plus') ||
          lowerModel.contains('qwen-flash')) {
        enhancedPayload['enable_thinking'] = false;
      } else if (lowerUrl.contains('open.bigmodel.cn') ||
          lowerModel.startsWith('glm-4.5') ||
          lowerModel.startsWith('glm-4.6') ||
          lowerModel.startsWith('glm-5') ||
          lowerUrl.contains('volces.com') ||
          lowerModel.contains('doubao-seed')) {
        enhancedPayload['thinking'] = {'type': 'disabled'};
      } else if (lowerModel.contains('flash') ||
          lowerModel.contains('gemini') ||
          lowerModel.contains('deepseek')) {
        // 对 deepseek-flash / Gemini Flash 等中转或默认开启推理的模型尝试关闭慢思考，不支持时自动 400 降级缓存
        enhancedPayload['reasoning_effort'] = 'none';
      }
    }

    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${config.apiKey.trim()}',
    };
    final timeout = Duration(seconds: config.timeoutSeconds.clamp(3, 30));
    final cacheKey =
        '${endpoint.toString()}|${config.model.trim()}${isVisionCall ? "|vision" : ""}';
    final usePlainDirectly =
        forcePlain || isLegacyVlm || _plainFallbackKeys.contains(cacheKey);

    var response = await _httpClient
        .post(
          endpoint,
          headers: headers,
          body: jsonEncode(usePlainDirectly ? basePayload : enhancedPayload),
        )
        .timeout(timeout);

    var retriedWithPlain = usePlainDirectly;
    if (isVisionCall &&
        (response.statusCode == 400 ||
            response.statusCode == 415 ||
            response.statusCode == 422)) {
      final probe = _inspectChatResponse(response);
      if (_looksLikeVisionUnsupportedError(
        response.statusCode,
        probe.errorDetail,
      )) {
        throw const _VisionUnsupportedException();
      }
    }

    if (!retriedWithPlain &&
        (response.statusCode == 400 || response.statusCode == 422)) {
      retriedWithPlain = true;
      onRetryStage?.call('接口不支持扩展参数，切换兼容模式重试…');
      response = await _httpClient
          .post(endpoint, headers: headers, body: jsonEncode(basePayload))
          .timeout(timeout);
      if (isVisionCall &&
          (response.statusCode == 400 ||
              response.statusCode == 415 ||
              response.statusCode == 422)) {
        final probe = _inspectChatResponse(response);
        if (_looksLikeVisionUnsupportedError(
          response.statusCode,
          probe.errorDetail,
        )) {
          throw const _VisionUnsupportedException();
        }
      }
    }

    var extracted = _inspectChatResponse(response);
    // 某些中转站会在不支持 response_format 或思考模式耗尽 max_tokens 时返回 HTTP 200 但 content 为空
    if (extracted.content == null &&
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        (!retriedWithPlain || extracted.truncatedByReasoning)) {
      retriedWithPlain = true;
      onRetryStage?.call(
        extracted.truncatedByReasoning
            ? '模型思考耗时较长，切换直出模式重试…'
            : '接口返回正文为空，切换兼容模式重试…',
      );
      final retryMessages = extracted.truncatedByReasoning
          ? [
              {
                'role': 'system',
                'content': '$systemPrompt\n请直接输出最终 JSON，不要展开冗长推理。',
              },
              {'role': 'user', 'content': userContent},
            ]
          : basePayload['messages'];
      final retryMax = isLegacyVlm
          ? effectiveMaxTokens
          : (extracted.truncatedByReasoning
              ? (effectiveMaxTokens < 4096 ? 4096 : effectiveMaxTokens)
              : effectiveMaxTokens);
      final retryPayload = <String, dynamic>{
        ...basePayload,
        'messages': retryMessages,
        'max_tokens': retryMax,
      };
      response = await _httpClient
          .post(endpoint, headers: headers, body: jsonEncode(retryPayload))
          .timeout(timeout);
      extracted = _inspectChatResponse(response);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (isVisionCall &&
          _looksLikeVisionUnsupportedError(
            response.statusCode,
            extracted.errorDetail,
          )) {
        throw const _VisionUnsupportedException();
      }
      final detail = extracted.errorDetail;
      throw Exception(
        detail != null && detail.isNotEmpty
            ? 'HTTP ${response.statusCode}：$detail'
            : 'HTTP ${response.statusCode}',
      );
    }

    if (extracted.content != null && extracted.content!.isNotEmpty) {
      if (retriedWithPlain && !usePlainDirectly) {
        _plainFallbackKeys.add(cacheKey);
      }
      return extracted.content;
    }

    if (strictDiagnostics &&
        extracted.errorDetail != null &&
        extracted.errorDetail!.isNotEmpty) {
      throw Exception(extracted.errorDetail!);
    }
    return null;
  }

  ({String? content, bool truncatedByReasoning, String? errorDetail})
      _inspectChatResponse(http.Response response) {
    final rawBody = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (rawBody.isEmpty) {
      return (
        content: null,
        truncatedByReasoning: false,
        errorDetail: '服务器返回空响应体',
      );
    }

    dynamic decodedAny;
    try {
      decodedAny = jsonDecode(rawBody);
    } catch (_) {
      return (
        content: null,
        truncatedByReasoning: false,
        errorDetail: '接口返回非 JSON 内容：${_previewText(rawBody)}',
      );
    }

    if (decodedAny is! Map<String, dynamic>) {
      return (
        content: null,
        truncatedByReasoning: false,
        errorDetail: '接口返回结构异常：${_previewText(rawBody)}',
      );
    }

    final decoded = decodedAny;
    final choices = decoded['choices'];
    if (choices is List<dynamic> && choices.isNotEmpty) {
      final firstChoice = choices.first;
      if (firstChoice is Map<String, dynamic>) {
        final finishReason = (firstChoice['finish_reason'] ?? '').toString();
        final message = firstChoice['message'];
        if (message is Map<String, dynamic>) {
          final content = _extractMessageText(message['content']);
          if (content != null && content.isNotEmpty) {
            return (
              content: content,
              truncatedByReasoning: false,
              errorDetail: null,
            );
          }
          final reasoning = _extractMessageText(
            message['reasoning_content'] ?? message['reasoning'],
          );
          if (reasoning != null && reasoning.isNotEmpty) {
            return (
              content: null,
              truncatedByReasoning: true,
              errorDetail:
                  '模型处于思考模式，输出被思考过程占满（finish_reason=$finishReason），建议改用非思考快速模型',
            );
          }
        }
        return (
          content: null,
          truncatedByReasoning: false,
          errorDetail:
              'choices[0] 中未包含有效文本内容（finish_reason=$finishReason）',
        );
      }
    }

    final errMsg = _extractServerErrorMessage(decoded) ?? _previewText(rawBody);
    return (
      content: null,
      truncatedByReasoning: false,
      errorDetail: errMsg,
    );
  }

  String? _extractMessageText(dynamic rawContent) {
    if (rawContent is String) {
      final t = rawContent.trim();
      return t.isEmpty ? null : t;
    }
    if (rawContent is List<dynamic>) {
      final parts = <String>[];
      for (final item in rawContent) {
        if (item is String && item.trim().isNotEmpty) {
          parts.add(item.trim());
        } else if (item is Map<String, dynamic>) {
          final text = item['text'] ?? item['content'];
          if (text is String && text.trim().isNotEmpty) {
            parts.add(text.trim());
          }
        }
      }
      final joined = parts.join('\n').trim();
      return joined.isEmpty ? null : joined;
    }
    return null;
  }

  String? _extractServerErrorMessage(Map<String, dynamic> decoded) {
    final err = decoded['error'];
    if (err is Map<String, dynamic>) {
      final msg = err['message'] ?? err['msg'] ?? err['code'] ?? err['type'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        return _previewText(msg.toString());
      }
    } else if (err is String && err.trim().isNotEmpty) {
      return _previewText(err);
    }
    final topMsg = decoded['message'] ?? decoded['msg'] ?? decoded['detail'];
    final code = decoded['code'];
    if (topMsg != null && topMsg.toString().trim().isNotEmpty) {
      final prefix = code != null ? '[$code] ' : '';
      return _previewText('$prefix$topMsg');
    }
    return null;
  }

  String _previewText(String raw, {int maxChars = 120}) {
    final compact = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= maxChars) return compact;
    return '${compact.substring(0, maxChars)}…';
  }

  /// 后置方向交叉校验：当原始账单文本包含高置信度资金流向证据（如待对方收款、对方已收钱、独立负号/正号金额、
  /// 已完成退款、明确银行转出/转入动账动词等）时，防止小模型/快模型被「收款/退还/入账」字眼误导翻转收支方向。
  TransactionType _crossValidateType({
    required TransactionType aiType,
    required String rawText,
    bool isMultiItem = false,
  }) {
    if (isMultiItem || rawText.trim().isEmpty) return aiType;
    final decision = _localParser.detectTypeDecision(rawText);
    if (decision.isDefinitive) {
      return decision.type;
    }
    return aiType;
  }

  ParsedPayment _decodeAiItem({
    required Map<String, dynamic> jsonMap,
    required String rawText,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    required DateTime now,
    required ParsedPayment? fallback,
    required String modelName,
    required Map<String, String> merchantRules,
    bool preferAccount = true,
    bool preferAiCategory = false,
    bool isMultiItem = false,
    bool usedVision = false,
    ParserHotfixConfig hotfix = const ParserHotfixConfig(),
  }) {
    final aiType = TransactionType.fromWire(jsonMap['type'] as String?);
    final type = _crossValidateType(
      aiType: aiType,
      rawText: rawText,
      isMultiItem: isMultiItem,
    );
    final rawAmount = jsonMap['amount'];
    final aiAmount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse('$rawAmount');
    final validatedAmount = _crossValidateAmount(
      aiAmount: (aiAmount != null && aiAmount > 0) ? aiAmount : null,
      localAmount: fallback?.amount,
      rawText: rawText,
      extraNoiseWords: hotfix.extraNoiseAmountWords,
    );

    final merchant =
        ((jsonMap['merchant'] as String?)?.trim().isNotEmpty ?? false)
            ? (jsonMap['merchant'] as String).trim()
            : (fallback?.merchant ?? '日常消费');

    final resolvedMethod = _localParser.normalizePaymentMethodName(
      (jsonMap['paymentMethod'] as String?) ?? '',
      availableMethods: paymentMethods,
      fallbackMethod: fallback?.paymentMethod,
      rawText: rawText,
      preferAccount: preferAccount,
    );

    final requestedCatId = (jsonMap['categoryId'] as String?)?.trim() ?? '';
    final requestedCat = categories
        .where((c) => c.id == requestedCatId && c.type == type)
        .firstOrNull;
    final learnedCatId = merchantRules[
        TransactionDeduplicator.normalizeMerchantKey(merchant)];
    final learnedCat = (learnedCatId != null && learnedCatId != 'other')
        ? categories
            .where((c) => c.id == learnedCatId && c.type == type)
            .firstOrNull
        : null;
    final matchedCategory = (preferAiCategory
            ? (requestedCat ?? learnedCat)
            : (learnedCat ?? requestedCat)) ??
        _localParser.inferCategoryFor(
          merchant: merchant,
          text: '$merchant $rawText',
          type: type,
          categories: categories,
          merchantRules: merchantRules,
        );

    final aiTransactionTime =
        _parseAiDateTime(jsonMap['transactionTime'] as String?, now);
    final aiNote = (jsonMap['note'] as String?)?.trim() ?? '';
    final fbNote = (fallback?.note ?? '').trim();
    String mergedNote;
    if (aiNote.isEmpty) {
      mergedNote = fbNote;
    } else if (fbNote.isEmpty || aiNote.contains(fbNote)) {
      mergedNote = aiNote;
    } else {
      final extraParts = fbNote
          .split(' · ')
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty && !aiNote.contains(p))
          .toList();
      mergedNote =
          extraParts.isEmpty ? aiNote : '$aiNote · ${extraParts.join(" · ")}';
    }

    final amountAdjusted =
        validatedAmount != null && aiAmount != null && (validatedAmount - aiAmount).abs() >= 0.01;
    final modeTag = usedVision ? 'AI 视觉识图成功' : 'AI 智能解析成功';
    final diag = amountAdjusted
        ? '$modeTag（$modelName · 已通过本地金额交叉核验）'
        : '$modeTag（$modelName）';

    return _localParser.applyHotfix(
      ParsedPayment(
        amount: validatedAmount,
        type: type,
        merchant: merchant,
        paymentMethod: resolvedMethod,
        suggestedCategoryId: matchedCategory.id,
        suggestedCategoryName: matchedCategory.name,
        transactionTime: aiTransactionTime ?? fallback?.transactionTime,
        note: mergedNote,
        usedAi: true,
        diagnostic: diag,
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: isMultiItem ? '' : rawText,
    );
  }

  /// 确定性本地规则 × AI 金额交叉校验：仅当 AI 输出金额确实位于「可用额度 / 余额 / 原价 / 优惠券 / 淘金币」等明确噪音上下文中时才回调本地实付金额，
  /// 避免在本地正则误抓小额优惠时错误覆盖真实大额消费。
  double? _crossValidateAmount({
    required double? aiAmount,
    required double? localAmount,
    required String rawText,
    List<String> extraNoiseWords = const [],
  }) {
    if (aiAmount == null || aiAmount <= 0) return localAmount;
    if (localAmount == null || localAmount <= 0) return aiAmount;
    if ((aiAmount - localAmount).abs() < 0.005) return aiAmount;

    if (_appearsInNoiseContext(
          rawText,
          aiAmount,
          extraNoiseWords: extraNoiseWords,
        ) &&
        !_appearsInNoiseContext(
          rawText,
          localAmount,
          extraNoiseWords: extraNoiseWords,
        )) {
      return localAmount;
    }
    return aiAmount;
  }

  String _formatWithThousandsComma(String numericText) {
    final parts = numericText.split('.');
    final intPart = parts[0];
    if (intPart.length <= 3) return numericText;
    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(intPart[i]);
    }
    return parts.length > 1 ? '${buf.toString()}.${parts[1]}' : buf.toString();
  }

  bool _appearsInNoiseContext(
    String text,
    double amount, {
    List<String> extraNoiseWords = const [],
  }) {
    final fixed2 = amount.toStringAsFixed(2);
    final compact = amount == amount.truncateToDouble()
        ? amount.toInt().toString()
        : fixed2;
    final needles = <String>{
      fixed2,
      compact,
      _formatWithThousandsComma(fixed2),
      _formatWithThousandsComma(compact),
    };
    final noiseWords = <String>[
      '余额',
      '可用额度',
      '剩余额度',
      '原价',
      '优惠',
      '立减',
      '满减',
      '尾号',
      '卡号',
      '可抵',
      '最高抵',
      '无门槛',
      '优惠券',
      '话费券',
      '淘金币',
      '总预估',
      '预估费用',
      '共¥',
      '笔共',
      ...extraNoiseWords.map((e) => e.trim()).where((e) => e.isNotEmpty),
    ];
    for (final needle in needles) {
      var start = 0;
      while (true) {
        final idx = text.indexOf(needle, start);
        if (idx < 0) break;
        final left = (idx - 16).clamp(0, text.length);
        final prefix =
            text.substring(left, idx).replaceAll(RegExp(r'\s+'), '');
        final isCardTail = RegExp(r'(?:尾号|卡号)[:：]?$').hasMatch(prefix);
        final isGroupSplitTotal = RegExp(r'共[¥￥]?$').hasMatch(prefix);
        final isOtherNoise = noiseWords.any(
          (w) => w != '尾号' && w != '卡号' && prefix.contains(w),
        );
        if (isCardTail || isGroupSplitTotal || isOtherNoise) return true;
        start = idx + needle.length;
      }
    }
    return false;
  }

  bool _shouldSkipAiForFastTrack({
    required String rawText,
    required ParsedPayment fallback,
    required AiParserConfig config,
    required Map<String, String> merchantRules,
  }) {
    if (!config.aiFastTrack) return false;
    // 1. 必须有有效金额
    if (fallback.amount == null || fallback.amount! <= 0) return false;
    // 2. 商户名必须可学习（已拦截「支付金额」「币 可抵2.43元」「你有一笔...」等噪音）
    if (!TransactionDeduplicator.isLearnableMerchant(fallback.merchant)) {
      return false;
    }
    // 3. 支付渠道必须明确（出现「其他支付」时绝不跳过 AI）
    if (fallback.paymentMethod.trim().isEmpty ||
        fallback.paymentMethod.trim() == '其他支付') {
      return false;
    }
    // 4. 收支方向必须处于本地高置信度（Tier 1-3 definitive）
    if (!_localParser.detectTypeDecision(rawText).isDefinitive) {
      return false;
    }
    // 5. 商户已在用户历史熟客记忆中 → 直接命中快车道
    final key = TransactionDeduplicator.normalizeMerchantKey(fallback.merchant);
    final remembered = key.isEmpty ? null : merchantRules[key];
    if (remembered != null && remembered.isNotEmpty && remembered != 'other') {
      return true;
    }
    // 6. 复杂电商/广告货架/网约车优惠/群收款页面，未记住商户时不跳过 AI
    if (_localParser.isComplexPageForFastTrack(rawText)) {
      return false;
    }
    // 7. 必须由「已提纯商户名本身」命中词库（绝不因正文里偶然出现「话费券」「酒店地名」跳过 AI）
    if (fallback.suggestedCategoryId != 'other' &&
        !TransactionDeduplicator.isMultiCategoryPlatform(fallback.merchant) &&
        _localParser.hasConcreteMerchantLexiconHit(fallback.merchant)) {
      return true;
    }
    return false;
  }

  /// 剔除 iOS 轻点背面横幅、电商底部广告噪声与无用按钮，并采用「首部 + 尾部」双保留窗口（默认 1800 字），
  /// 既避免长文本在修订账目中被截断丢失底部实付款/支付方式，又控制 Token 防止推理模型超额失败。
  String _compactOcrTextForAi(String rawText, {int maxChars = 1800}) {
    final sanitized = _localParser.sanitizeOcrText(rawText);
    final skipLine = RegExp(
      r'^(?:对此订单有疑问|对订单有疑问|查看往来记录|账单服务|账单管理|交易服务|发起群收款|本服务由财付通提供|返回商家|常见问题|联系客服|申请开票|收单机构|标签和备注|完成|主页|留言|5G|4G|LTE|Wi-?Fi)$',
      caseSensitive: false,
    );
    final rawLines = sanitized
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !skipLine.hasMatch(l))
        .toList();
    final adCleaned = _localParser.stripAdAndPromoLines(rawLines);
    final joined = adCleaned.join('\n');
    if (joined.length <= maxChars) return joined;
    final headLen = (maxChars * 0.56).round();
    final tailLen = maxChars - headLen - 20;
    return '${joined.substring(0, headLen)}\n...(中间冗长内容已略)...\n${joined.substring(joined.length - tailLen)}';
  }

  /// 轻量本地历史 Few-Shot 记忆检索：挑出最多 4 条最相关/自定义分类的历史归类样本供 AI 参考。
  String _buildHabitAndFewShotHint({
    required String rawText,
    required String fallbackMerchant,
    required Map<String, String> merchantRules,
    required List<TransactionRecord> recentTransactions,
    required List<ExpenseCategory> categories,
  }) {
    final defaultIds = kDefaultCategories.map((c) => c.id).toSet();
    final catById = {for (final c in categories) c.id: c};
    final queryKey = TransactionDeduplicator.normalizeMerchantKey(
      fallbackMerchant.isNotEmpty ? fallbackMerchant : rawText,
    );
    final queryRunes = queryKey.runes.toSet();

    final buf = StringBuffer();
    if (fallbackMerchant.isNotEmpty && merchantRules.isNotEmpty) {
      final exactKey =
          TransactionDeduplicator.normalizeMerchantKey(fallbackMerchant);
      final exactCatId = merchantRules[exactKey];
      final exactCat = (exactCatId != null && exactCatId != 'other')
          ? catById[exactCatId]
          : null;
      if (exactCat != null) {
        buf.write(
          '\n6. 商户习惯：「$fallbackMerchant」历史归类为 ${exactCat.id}:${exactCat.name}，场景一致请优先沿用。',
        );
      }
    }

    // 收集候选样本（优先最近账单 + 已记住规则，按商户去重）
    final candidates = <String, ({String merchant, String catId, int score})>{};
    for (final tx in recentTransactions.take(60)) {
      if (tx.categoryId == 'other' ||
          !TransactionDeduplicator.isLearnableMerchant(tx.merchant)) {
        continue;
      }
      final cat = catById[tx.categoryId];
      if (cat == null) continue;
      final key = TransactionDeduplicator.normalizeMerchantKey(tx.merchant);
      if (key.isEmpty || key == queryKey) continue;
      final overlap = key.runes.where(queryRunes.contains).length;
      final customBonus = defaultIds.contains(cat.id) ? 0 : 4;
      final score = overlap * 10 + customBonus + 1;
      final prev = candidates[key];
      if (prev == null || score > prev.score) {
        candidates[key] = (merchant: tx.merchant, catId: cat.id, score: score);
      }
    }
    for (final entry in merchantRules.entries) {
      if (entry.value == 'other' || entry.key == queryKey) continue;
      final cat = catById[entry.value];
      if (cat == null) continue;
      final overlap = entry.key.runes.where(queryRunes.contains).length;
      final customBonus = defaultIds.contains(cat.id) ? 0 : 4;
      final score = overlap * 10 + customBonus;
      final prev = candidates[entry.key];
      if (prev == null || score > prev.score) {
        candidates[entry.key] = (
          merchant: entry.key,
          catId: cat.id,
          score: score,
        );
      }
    }

    if (candidates.isNotEmpty) {
      final top = candidates.values.toList()
        ..sort((a, b) => b.score.compareTo(a.score));
      final picked = top.take(4).map((e) {
        final cat = catById[e.catId]!;
        return '${e.merchant}→${cat.id}(${cat.name})';
      }).join('；');
      buf.write('\n参考用户历史归类示例：$picked');
    }

    return buf.toString();
  }

  String _formatLocalDateTime(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}';
  }

  DateTime? _parseAiDateTime(String? raw, DateTime now) {
    if (raw == null) return null;
    final cleaned = raw.trim();
    if (cleaned.isEmpty || cleaned.toLowerCase() == 'null') return null;

    final maxFuture = now.add(const Duration(days: 1));
    DateTime? parsed;

    final ymdHms = RegExp(
      r'^(\d{4})[-/\.](\d{1,2})[-/\.](\d{1,2})(?:[T\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    ).firstMatch(cleaned);
    if (ymdHms != null) {
      final year = int.tryParse(ymdHms.group(1) ?? '');
      final month = int.tryParse(ymdHms.group(2) ?? '');
      final day = int.tryParse(ymdHms.group(3) ?? '');
      final hour = int.tryParse(ymdHms.group(4) ?? '12') ?? 12;
      final minute = int.tryParse(ymdHms.group(5) ?? '0') ?? 0;
      final second = int.tryParse(ymdHms.group(6) ?? '0') ?? 0;
      if (year != null &&
          month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31 &&
          hour >= 0 &&
          hour <= 23 &&
          minute >= 0 &&
          minute <= 59 &&
          second >= 0 &&
          second <= 59) {
        final candidate = DateTime(year, month, day, hour, minute, second);
        if (candidate.year == year &&
            candidate.month == month &&
            candidate.day == day) {
          parsed = candidate;
        }
      }
    } else {
      final iso = DateTime.tryParse(cleaned);
      if (iso != null) {
        parsed = iso.isUtc ? iso.toLocal() : iso;
      }
    }

    if (parsed == null) return null;
    if (parsed.year < 2015 || parsed.year > now.year + 1) return null;
    if (parsed.isAfter(maxFuture)) return null;
    return parsed;
  }

  Uri _resolveChatCompletionsUri(String baseUrl) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse('$trimmed/chat/completions');
  }

  Uri _resolveModelsUri(String baseUrl) {
    var trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      trimmed = trimmed.substring(0, trimmed.length - '/chat/completions'.length);
    }
    if (trimmed.endsWith('/models')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse('$trimmed/models');
  }

  Map<String, dynamic>? _extractJsonObject(String raw) {
    // 先剔除推理模型可能夹带的 <think>...</think>（含未闭合思考块）
    var cleaned = raw
        .replaceAll(
          RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'<think>[\s\S]*$', caseSensitive: false), '')
        .trim();

    Map<String, dynamic>? tryDecode(String candidate) {
      try {
        final decoded = jsonDecode(candidate);
        return decoded is Map<String, dynamic> ? decoded : null;
      } catch (_) {
        return null;
      }
    }

    // 1. 优先尝试 Markdown 代码块 ```json ... ```
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
        .allMatches(cleaned)
        .toList();
    for (final m in fenced.reversed) {
      final body = (m.group(1) ?? '').trim();
      final decoded = tryDecode(body);
      if (decoded != null) return decoded;
    }

    // 2. 直接整体解析
    final whole = tryDecode(cleaned);
    if (whole != null) return whole;

    // 3. 平衡括号扫描提取首个合法 JSON 对象（防止周围解释文字里带多余大括号）
    var depth = 0;
    var inStr = false;
    var escaped = false;
    var objStart = -1;
    for (var i = 0; i < cleaned.length; i++) {
      final ch = cleaned[i];
      if (inStr) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
      } else if (ch == '{') {
        if (depth == 0) objStart = i;
        depth++;
      } else if (ch == '}') {
        if (depth > 0) {
          depth--;
          if (depth == 0 && objStart >= 0) {
            final decoded = tryDecode(cleaned.substring(objStart, i + 1));
            if (decoded != null) return decoded;
            objStart = -1;
          }
        }
      }
    }
    return null;
  }
}

class _VisionUnsupportedException implements Exception {
  const _VisionUnsupportedException();
}
