import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';
import 'bill_csv_importer.dart';
import 'ios_guide_bridge.dart';
import 'local_payment_parser.dart';
import 'transaction_deduplicator.dart';

/// AI 模型的图片多模态能力判定。
enum AiModelVisionCapability {
  supported('多模态', '支持直接看账单原图 + OCR'),
  textOnly('纯文本', '不支持原图，自动提取端侧 OCR 文字发送'),
  unknown('自动探测', '未内置该别名能力，发图时自动探测并支持降级 OCR');

  const AiModelVisionCapability(this.badgeLabel, this.desc);

  final String badgeLabel;
  final String desc;
}

/// AI 账单助手思考强度（兼容 OpenAI reasoning_effort、通义 enable_thinking、智谱/豆包 thinking）。
/// 采用充裕的输出额度，避免推理型模型（如 deepseek-flash / R1 / Qwen3）因思考过程占满 max_tokens 而无正文输出。
enum AiThinkingEffort {
  off('off', '关闭', '直出最快', 4096, 45),
  low('low', '低', '轻推理', 6144, 65),
  medium('medium', '中', '标准推理', 8192, 95),
  high('high', '高', '深度推理', 16384, 120);

  const AiThinkingEffort(
    this.wireValue,
    this.shortLabel,
    this.desc,
    this.maxTokens,
    this.timeoutSeconds,
  );

  final String wireValue;
  final String shortLabel;
  final String desc;
  final int maxTokens;
  final int timeoutSeconds;

  static AiThinkingEffort fromWire(String? raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    return AiThinkingEffort.medium;
  }
}

class AiAssistantTurn {
  AiAssistantTurn({
    required this.id,
    required this.isUser,
    required this.text,
    this.reasoningText = '',
    this.attachments = const [],
    List<CsvImportDraftItem>? draftItems,
    List<String>? toolEvents,
    this.imported = false,
    this.downgradedToOcr = false,
    this.visionNote = '',
    this.elapsedMs = 0,
    this.isError = false,
    DateTime? createdAt,
  })  : draftItems = draftItems ?? <CsvImportDraftItem>[],
        toolEvents = toolEvents ?? <String>[],
        createdAt = createdAt ?? DateTime.now();

  final String id;
  final bool isUser;
  final String text;
  final String reasoningText;
  final List<AssistantAttachment> attachments;
  final List<CsvImportDraftItem> draftItems;
  final List<String> toolEvents;
  bool imported;
  final bool downgradedToOcr;
  final String visionNote;
  final int elapsedMs;
  final bool isError;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'isUser': isUser,
        'text': text,
        'reasoningText': reasoningText,
        'attachments': attachments.map((a) => a.toStorageJson()).toList(),
        'draftItems': draftItems.map((d) => d.toJson()).toList(),
        'toolEvents': toolEvents,
        'imported': imported,
        'downgradedToOcr': downgradedToOcr,
        'visionNote': visionNote,
        'elapsedMs': elapsedMs,
        'isError': isError,
        'createdAt': createdAt.toIso8601String(),
      };

  factory AiAssistantTurn.fromJson(Map<String, dynamic> json) {
    final rawAtts = json['attachments'] as List<dynamic>? ?? const [];
    final rawDrafts = json['draftItems'] as List<dynamic>? ?? const [];
    final rawTools = json['toolEvents'] as List<dynamic>? ?? const [];
    return AiAssistantTurn(
      id: (json['id'] as String?) ?? 'turn_${DateTime.now().microsecondsSinceEpoch}',
      isUser: json['isUser'] == true,
      text: (json['text'] as String?) ?? '',
      reasoningText: (json['reasoningText'] as String?) ?? '',
      attachments: rawAtts
          .whereType<Map<String, dynamic>>()
          .map(AssistantAttachment.fromStorageJson)
          .toList(),
      draftItems: rawDrafts
          .whereType<Map<String, dynamic>>()
          .map(CsvImportDraftItem.fromJson)
          .toList(),
      toolEvents: rawTools.whereType<String>().toList(),
      imported: json['imported'] == true,
      downgradedToOcr: json['downgradedToOcr'] == true,
      visionNote: (json['visionNote'] as String?) ?? '',
      elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      isError: json['isError'] == true,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// 持久化多会话历史实体（保存在 `<Documents>/snap_ledger/assistant_sessions.json`）。
class AssistantSession {
  const AssistantSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.turns,
    this.modelOverride,
    this.thinkingEffort = AiThinkingEffort.medium,
    this.showThinking = true,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<AiAssistantTurn> turns;
  final String? modelOverride;
  final AiThinkingEffort thinkingEffort;
  final bool showThinking;

  AssistantSession copyWith({
    String? title,
    DateTime? updatedAt,
    List<AiAssistantTurn>? turns,
    String? modelOverride,
    bool clearModelOverride = false,
    AiThinkingEffort? thinkingEffort,
    bool? showThinking,
  }) {
    return AssistantSession(
      id: id,
      title: title ?? this.title,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      turns: turns ?? this.turns,
      modelOverride:
          clearModelOverride ? null : (modelOverride ?? this.modelOverride),
      thinkingEffort: thinkingEffort ?? this.thinkingEffort,
      showThinking: showThinking ?? this.showThinking,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'modelOverride': modelOverride,
        'thinkingEffort': thinkingEffort.wireValue,
        'showThinking': showThinking,
        'turns': turns.map((t) => t.toJson()).toList(),
      };

  factory AssistantSession.fromJson(Map<String, dynamic> json) {
    final rawTurns = json['turns'] as List<dynamic>? ?? const [];
    final created = DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.now();
    return AssistantSession(
      id: (json['id'] as String?) ?? 'sess_${created.microsecondsSinceEpoch}',
      title: (json['title'] as String?) ?? '新对话',
      createdAt: created,
      updatedAt:
          DateTime.tryParse((json['updatedAt'] as String?) ?? '') ?? created,
      modelOverride: json['modelOverride'] as String?,
      thinkingEffort:
          AiThinkingEffort.fromWire(json['thinkingEffort'] as String?),
      showThinking: json['showThinking'] != false,
      turns: rawTurns
          .whereType<Map<String, dynamic>>()
          .map(AiAssistantTurn.fromJson)
          .toList(),
    );
  }
}

class AiStreamProgress {
  const AiStreamProgress({
    required this.reasoningText,
    required this.contentText,
    required this.toolEvents,
  });

  final String reasoningText;
  final String contentText;
  final List<String> toolEvents;
}

class AiAssistantReply {
  const AiAssistantReply({
    required this.replyText,
    this.reasoningText = '',
    this.draftItems = const [],
    this.toolEvents = const [],
    this.downgradedToOcr = false,
    this.visionNote = '',
    this.elapsedMs = 0,
  });

  final String replyText;
  final String reasoningText;
  final List<CsvImportDraftItem> draftItems;
  final List<String> toolEvents;
  final bool downgradedToOcr;
  final String visionNote;
  final int elapsedMs;
}

class _ToolCallSpec {
  _ToolCallSpec({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;
  final String argumentsJson;
}

class _CompletionTurnResult {
  const _CompletionTurnResult({
    required this.content,
    required this.reasoning,
    required this.toolCalls,
    required this.finishReason,
  });

  final String content;
  final String reasoning;
  final List<_ToolCallSpec> toolCalls;
  final String finishReason;
}

/// 对话式「AI 账单 Agent」服务（基于标准 OpenAI SSE 流式协议 + Function Calling 工具调用）：
/// - 内置确定性表格引擎（微信/支付宝 CSV & Excel TSV 秒级全量解析与去重，不爆 Token）
/// - 支持 ReAct 工具调用：`query_existing_ledger`（查已有账本统计/明细）、`propose_bill_items`（结构化生成/修订账单草稿）
/// - 支持 SSE 实时流式输出思考过程与 Markdown 正文，且自动兼容不支持流式/工具/思考参数的第三方中转站
/// - 思考过程占满额度时自动降级重试，不丢弃已解析账单
class AiBillAssistantService {
  AiBillAssistantService({
    http.Client? httpClient,
    BillCsvImporter? csvImporter,
  })  : _httpClient = httpClient ?? http.Client(),
        _csvImporter = csvImporter ?? const BillCsvImporter();

  final http.Client _httpClient;
  final BillCsvImporter _csvImporter;

  /// 运行期探测记忆：`baseUrl|model` -> 实际是否支持 Vision image_url。
  final Map<String, AiModelVisionCapability> _runtimeVisionCache = {};

  /// 运行期工具调用能力记忆：若某网关明确拒收 `tools` 参数则缓存跳过，避免每次多发一次 400。
  final Set<String> _toolsUnsupportedKeys = {};

  /// 运行期上下文窗口探测记忆（来源：`/models` 元数据或 HTTP 400 超限报错自动探测）。
  final Map<String, int> _runtimeContextWindowCache = {};

  void recordProbedContextWindow(String baseUrl, String model, int tokens) {
    if (tokens < 2048 || tokens > 4000000) return;
    final key = '${baseUrl.trim()}|${model.trim().toLowerCase()}';
    _runtimeContextWindowCache[key] = tokens;
  }

  ({int tokens, String sourceLabel}) resolveEffectiveContextWindow(
    AiParserConfig config,
  ) {
    final key = '${config.baseUrl.trim()}|${config.model.trim().toLowerCase()}';
    return config.resolveContextWindow(
      probedTokens: _runtimeContextWindowCache[key],
    );
  }

  /// 估算当前会话已占用的 Token 数（用于 UI 上下文水位指示）。
  int estimateTurnsTokens(List<AiAssistantTurn> turns) {
    var total = 450; // system prompt + tool schema 基准开销
    for (final t in turns) {
      if (t.isError) continue;
      total += AiParserConfig.estimateTextTokens(t.text);
      for (final a in t.attachments) {
        total += AiParserConfig.estimateTextTokens(
          a.textContent.length > 2000
              ? a.textContent.substring(0, 2000)
              : a.textContent,
        );
      }
      if (t.draftItems.isNotEmpty) {
        total += t.draftItems.length.clamp(0, 40) * 32;
      }
    }
    return total;
  }

  /// 按主流模型命名规律判定是否支持图片多模态输入（静态先验，运行期可被真实探测结果修正）。
  static AiModelVisionCapability classifyModelVisionCapability(
    String model, {
    String baseUrl = '',
  }) {
    final raw = model.trim().toLowerCase();
    if (raw.isEmpty) return AiModelVisionCapability.unknown;
    final m = raw.contains('/') ? raw.split('/').last : raw;

    final isVision =
        m.contains('-vl') ||
        m.contains('_vl') ||
        m.endsWith('vl') ||
        m.contains('vision') ||
        m.contains('omni') ||
        m.contains('multimodal') ||
        m.startsWith('qvq') ||
        m.startsWith('pixtral') ||
        m.startsWith('llava') ||
        m.contains('internvl') ||
        m.contains('minicpm-v') ||
        m.startsWith('gpt-4o') ||
        m.startsWith('chatgpt-4o') ||
        m.startsWith('gpt-4.1') ||
        m.startsWith('gpt-4.5') ||
        m.startsWith('gpt-5') ||
        m.startsWith('gpt-4-turbo') ||
        m.startsWith('o4-mini') ||
        (m.startsWith('o3') && !m.startsWith('o3-mini')) ||
        (m.startsWith('o1') &&
            !m.startsWith('o1-mini') &&
            !m.startsWith('o1-preview')) ||
        m.startsWith('gemini-1.5') ||
        m.startsWith('gemini-2') ||
        m.startsWith('gemini-3') ||
        m.startsWith('gemini-pro-vision') ||
        m.startsWith('gemma-3') ||
        m.startsWith('claude-3') ||
        m.startsWith('claude-4') ||
        m.startsWith('claude-sonnet-4') ||
        m.startsWith('claude-opus-4') ||
        m.startsWith('claude-haiku-4') ||
        RegExp(r'^glm-4(?:\.\d+)?v').hasMatch(m) ||
        RegExp(r'^glm-5(?:\.\d+)?v').hasMatch(m) ||
        m.startsWith('doubao-seed-1-6') ||
        m.startsWith('doubao-seed-1.6') ||
        m.startsWith('kimi-latest') ||
        m.startsWith('kimi-k2.5') ||
        m.startsWith('grok-3') ||
        m.startsWith('grok-4') ||
        m.startsWith('llama-4');
    if (isVision) return AiModelVisionCapability.supported;

    final isTextOnly =
        m.startsWith('deepseek-') ||
        m.startsWith('qwen-turbo') ||
        m.startsWith('qwen-plus') ||
        m.startsWith('qwen-max') ||
        m.startsWith('qwen-long') ||
        m.startsWith('qwen-flash') ||
        m.startsWith('qwen2') ||
        m.startsWith('qwen3') ||
        m.startsWith('qwq') ||
        m.startsWith('glm-4') ||
        m.startsWith('glm-3') ||
        m.startsWith('glm-z1') ||
        m.startsWith('gpt-3.5') ||
        m.startsWith('o1-mini') ||
        m.startsWith('o1-preview') ||
        m.startsWith('o3-mini') ||
        m.startsWith('moonshot-v1') ||
        m.startsWith('kimi-k2') ||
        m.startsWith('doubao-lite') ||
        m.startsWith('doubao-pro') ||
        m.startsWith('doubao-1-5-pro') ||
        m.startsWith('doubao-1.5-pro') ||
        m.startsWith('doubao-1-5-lite') ||
        m.startsWith('doubao-1.5-lite') ||
        m.startsWith('llama-3') ||
        m.startsWith('mistral') ||
        m.startsWith('mixtral') ||
        m.startsWith('codestral') ||
        m.startsWith('yi-large') ||
        m.startsWith('yi-lightning') ||
        m.startsWith('hunyuan-lite') ||
        m.startsWith('hunyuan-turbo') ||
        m.startsWith('ernie-');
    if (isTextOnly) return AiModelVisionCapability.textOnly;

    if (baseUrl.toLowerCase().contains('deepseek.com')) {
      return AiModelVisionCapability.textOnly;
    }
    return AiModelVisionCapability.unknown;
  }

  AiModelVisionCapability resolveEffectiveVisionCapability(
    AiParserConfig config,
  ) {
    final key = '${config.baseUrl.trim()}|${config.model.trim().toLowerCase()}';
    final cached = _runtimeVisionCache[key];
    if (cached != null) return cached;
    return classifyModelVisionCapability(
      config.model,
      baseUrl: config.baseUrl,
    );
  }

  Future<AiAssistantReply> sendMessage({
    required AiParserConfig config,
    required List<AiAssistantTurn> history,
    required String userText,
    required List<AssistantAttachment> attachments,
    required AiThinkingEffort thinkingEffort,
    required bool includeVisionImages,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required Map<String, String> merchantRules,
    required List<TransactionRecord> existingTransactions,
    bool forceVisionOverride = false,
    void Function(AiStreamProgress progress)? onProgress,
    DateTime? referenceNow,
  }) async {
    if (!config.hasCredentials) {
      throw Exception('请先在「器用 → AI 识文灵犀」填写 Base URL 和 API Key');
    }

    final now = referenceNow ?? DateTime.now();
    final endpoint = _resolveChatCompletionsUri(config.baseUrl);
    final cacheKey =
        '${config.baseUrl.trim()}|${config.model.trim().toLowerCase()}';
    final modelCap = resolveEffectiveVisionCapability(config);

    final toolEvents = <String>[];
    final preParsedDrafts = <CsvImportDraftItem>[];
    final preParsedDigests = <int, String>{};

    // 1. Agent 确定性表格工具预解析：若附件包含官方微信/支付宝/海先生 CSV 或 Excel 导出的制表符表格，
    //    直接 2ms 全量解析去重并生成紧凑摘要喂给模型，彻底避免 50+ 行账单把思考模型 max_tokens 撑爆。
    final runningExisting = List<TransactionRecord>.from(existingTransactions);
    for (var i = 0; i < attachments.length; i++) {
      final att = attachments[i];
      if (att.isImage || att.textContent.trim().isEmpty) continue;
      final preview = _csvImporter.parseCsv(
        csvContent: att.textContent,
        existingTransactions: runningExisting,
        categories: categories,
        paymentMethods: paymentMethods,
        preferAccountPaymentMethod: config.preferAccountPaymentMethod,
        merchantRules: merchantRules,
      );
      if (preview.errorMessage == null &&
          preview.format != BillCsvSourceFormat.unknown &&
          preview.items.isNotEmpty) {
        preParsedDrafts.addAll(preview.items);
        for (final item in preview.items) {
          if (!item.isDuplicate) {
            runningExisting.add(item.toRecord('pre_${i}_${preParsedDrafts.length}'));
          }
        }
        final eventText =
            '表格引擎已解析「${att.fileName}」（${preview.format.label}）：共 ${preview.items.length} 笔（新账单 ${preview.newCount} 笔，自动去重 ${preview.duplicateCount} 笔）';
        toolEvents.add(eventText);
        preParsedDigests[i] = _buildStandardBillDigest(att.fileName, preview);
      }
    }

    if (toolEvents.isNotEmpty) {
      onProgress?.call(
        AiStreamProgress(
          reasoningText: '',
          contentText: '',
          toolEvents: List<String>.unmodifiable(toolEvents),
        ),
      );
    }

    final hasImageAttachments = attachments.any((a) => a.isImage);
    final hasBase64Images = attachments.any(
      (a) => a.isImage && (a.base64Image?.trim().isNotEmpty ?? false),
    );
    final runtimeConfirmedTextOnly =
        _runtimeVisionCache[cacheKey] == AiModelVisionCapability.textOnly;
    final effectiveForceVision = forceVisionOverride ||
        (config.useVisionForScreenshot && !runtimeConfirmedTextOnly);
    final skipVisionBecauseTextOnly = hasImageAttachments &&
        includeVisionImages &&
        !effectiveForceVision &&
        modelCap == AiModelVisionCapability.textOnly;
    final shouldAttemptVision = includeVisionImages &&
        hasBase64Images &&
        !skipVisionBecauseTextOnly;

    if (!shouldAttemptVision &&
        hasImageAttachments &&
        userText.trim().isEmpty &&
        attachments.every((a) => a.textContent.trim().isEmpty)) {
      throw Exception(
        '当前模型「${config.model.trim()}」为纯文本模型，且截图未能提取到端侧 OCR 文字；请点上方模型栏切换带「多模态」标签的模型看原图。',
      );
    }

    final systemPrompt = _buildSystemPrompt(
      now: now,
      categories: categories,
      paymentMethods: paymentMethods,
      merchantRules: merchantRules,
      preferAccount: config.preferAccountPaymentMethod,
      hasPreParsedBills: preParsedDrafts.isNotEmpty,
    );

    var contextWindowTokens = resolveEffectiveContextWindow(config).tokens;
    int computeOutputBudget(int ctxTokens) {
      final cap = (ctxTokens * 0.45).floor().clamp(1024, 16384);
      return thinkingEffort.maxTokens > cap ? cap : thinkingEffort.maxTokens;
    }

    int computeInputBudget(int ctxTokens, int outReserve) {
      return (ctxTokens - outReserve - 700).clamp(1500, ctxTokens);
    }

    var currentMaxTokens = computeOutputBudget(contextWindowTokens);
    var inputBudgetTokens =
        computeInputBudget(contextWindowTokens, currentMaxTokens);

    final baseMessages = _buildInitialMessages(
      systemPrompt: systemPrompt,
      history: history,
      userText: userText,
      attachments: attachments,
      preParsedDigests: preParsedDigests,
      useVision: shouldAttemptVision,
      inputBudgetTokens: inputBudgetTokens,
    );

    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream, application/json',
      'Authorization': 'Bearer ${config.apiKey.trim()}',
    };
    final timeout = Duration(seconds: thinkingEffort.timeoutSeconds);
    final sw = Stopwatch()..start();

    var downgradedToOcr = skipVisionBecauseTextOnly;
    var visionNote = '';
    if (skipVisionBecauseTextOnly) {
      visionNote = '「${config.model.trim()}」为纯文本模型，已直发端侧 OCR 文字';
    } else if (hasImageAttachments && !includeVisionImages) {
      visionNote = '当前为仅发 OCR 模式';
    }

    final useTools = !_toolsUnsupportedKeys.contains(cacheKey);
    final agentMessages = List<Map<String, dynamic>>.from(baseMessages);
    final combinedReasoning = StringBuffer();
    var finalContent = '';
    List<CsvImportDraftItem>? toolProposedDrafts;

    Future<
        ({
          _CompletionTurnResult? result,
          int statusCode,
          String rawErrorBody,
          bool downgradedVision,
          bool downgradedTools,
        })> executeCompletionRound({
      required List<Map<String, dynamic>> messages,
      required bool attemptVision,
      required bool withThinkingParams,
      required bool forceDisableThinking,
      required bool withTools,
      required int maxTokens,
    }) async {
      final payload = _buildPayload(
        config: config,
        messages: messages,
        thinkingEffort: thinkingEffort,
        maxTokens: maxTokens,
        withThinkingParams: withThinkingParams,
        forceDisableThinking: forceDisableThinking,
        withTools: withTools,
      );

      final streamed = await _postAndConsume(
        endpoint: endpoint,
        headers: headers,
        payload: payload,
        timeout: timeout,
        onStreamDelta: (r, c) {
          final prefix = combinedReasoning.isEmpty ? '' : '${combinedReasoning.toString()}\n';
          onProgress?.call(
            AiStreamProgress(
              reasoningText: '$prefix$r',
              contentText: _stripJsonCodeBlocks(c),
              toolEvents: List<String>.unmodifiable(toolEvents),
            ),
          );
        },
      );

      if (streamed.statusCode >= 200 && streamed.statusCode < 300) {
        if (attemptVision &&
            _looksLikeVisionUnsupportedError(streamed.rawBodyForCheck)) {
          return (
            result: null,
            statusCode: 400,
            rawErrorBody: streamed.rawBodyForCheck,
            downgradedVision: true,
            downgradedTools: false,
          );
        }
        return (
          result: streamed.parsed,
          statusCode: streamed.statusCode,
          rawErrorBody: '',
          downgradedVision: false,
          downgradedTools: false,
        );
      }

      return (
        result: null,
        statusCode: streamed.statusCode,
        rawErrorBody: streamed.rawBodyForCheck,
        downgradedVision: attemptVision &&
            (streamed.statusCode == 400 ||
                streamed.statusCode == 415 ||
                streamed.statusCode == 422 ||
                _looksLikeVisionUnsupportedError(streamed.rawBodyForCheck)),
        downgradedTools: withTools &&
            (streamed.statusCode == 400 || streamed.statusCode == 422) &&
            _looksLikeToolsUnsupportedError(streamed.rawBodyForCheck),
      );
    }

    var currentVision = shouldAttemptVision;
    var currentTools = useTools;
    var currentThinkingParams = true;
    var currentForceDisableThinking = false;
    var retriedContextLimit = false;

    try {
      // ReAct Agent 循环（最多 4 轮：正常回答 1 轮，或思考超额恢复 + 1~2 轮工具调用 + 最终总结）
      for (var step = 0; step < 4; step++) {
        final allowToolsThisStep = currentTools && step < 3;
        var round = await executeCompletionRound(
          messages: agentMessages,
          attemptVision: currentVision,
          withThinkingParams: currentThinkingParams,
          forceDisableThinking: currentForceDisableThinking,
          withTools: allowToolsThisStep,
          maxTokens: currentMaxTokens,
        );

        // 降级 0：优先识别上下文长度超限（HTTP 400/413/422），避免误判为不支持思考参数或工具而污染运行期缓存
        if (round.result == null &&
            !retriedContextLimit &&
            (round.statusCode == 400 ||
                round.statusCode == 413 ||
                round.statusCode == 422) &&
            _looksLikeContextLimitError(round.rawErrorBody)) {
          retriedContextLimit = true;
          final detectedLimit =
              AiParserConfig.extractContextLimitFromError(round.rawErrorBody);
          final tighterCtx = detectedLimit ??
              (contextWindowTokens ~/ 2).clamp(4096, 32768);
          contextWindowTokens = tighterCtx;
          _runtimeContextWindowCache[cacheKey] = tighterCtx;
          currentMaxTokens = computeOutputBudget(tighterCtx);
          inputBudgetTokens = computeInputBudget(tighterCtx, currentMaxTokens);
          final label = AiParserConfig.formatContextWindowLabel(tighterCtx);
          toolEvents.add('探测到模型上下文上限 $label，已自动压缩历史并重试');
          onProgress?.call(
            AiStreamProgress(
              reasoningText: combinedReasoning.toString(),
              contentText: '',
              toolEvents: List<String>.unmodifiable(toolEvents),
            ),
          );
          final compactedMessages = _buildInitialMessages(
            systemPrompt: systemPrompt,
            history: history,
            userText: userText,
            attachments: attachments,
            preParsedDigests: preParsedDigests,
            useVision: currentVision,
            inputBudgetTokens: inputBudgetTokens,
          );
          agentMessages
            ..clear()
            ..addAll(compactedMessages);
          round = await executeCompletionRound(
            messages: agentMessages,
            attemptVision: currentVision,
            withThinkingParams: currentThinkingParams,
            forceDisableThinking: currentForceDisableThinking,
            withTools: currentTools && step < 3,
            maxTokens: currentMaxTokens,
          );
        }

        // 降级 1：若网关不认 tools / 思考扩展参数，先去掉扩展参数重试（排除视觉拒收与上下文超限报错）
        if (round.result == null &&
            !_looksLikeContextLimitError(round.rawErrorBody) &&
            (round.statusCode == 400 || round.statusCode == 422)) {
          if (round.downgradedTools && currentTools) {
            currentTools = false;
            _toolsUnsupportedKeys.add(cacheKey);
          }
          if (currentThinkingParams) {
            currentThinkingParams = false;
            round = await executeCompletionRound(
              messages: agentMessages,
              attemptVision: currentVision,
              withThinkingParams: false,
              forceDisableThinking: currentForceDisableThinking,
              withTools: currentTools && step < 3,
              maxTokens: currentMaxTokens,
            );
          }
          if (round.result == null &&
              currentTools &&
              step < 3 &&
              !_looksLikeVisionUnsupportedError(round.rawErrorBody) &&
              !_looksLikeContextLimitError(round.rawErrorBody) &&
              (round.statusCode == 400 || round.statusCode == 422)) {
            currentTools = false;
            _toolsUnsupportedKeys.add(cacheKey);
            round = await executeCompletionRound(
              messages: agentMessages,
              attemptVision: currentVision,
              withThinkingParams: false,
              forceDisableThinking: currentForceDisableThinking,
              withTools: false,
              maxTokens: currentMaxTokens,
            );
          }
        }

        // 降级 2：若纯文本模型/中转站拒收多模态 image_url，自动降级为端侧 OCR 纯文本并缓存记住
        if (round.result == null && currentVision && round.downgradedVision) {
          currentVision = false;
          downgradedToOcr = true;
          _runtimeVisionCache[cacheKey] = AiModelVisionCapability.textOnly;
          visionNote =
              '探测到「${config.model.trim()}」不支持原图输入，已自动降级为端侧 OCR 并记住';
          final textOnlyMessages = _buildInitialMessages(
            systemPrompt: systemPrompt,
            history: history,
            userText: userText,
            attachments: attachments,
            preParsedDigests: preParsedDigests,
            useVision: false,
            inputBudgetTokens: inputBudgetTokens,
          );
          agentMessages
            ..clear()
            ..addAll(textOnlyMessages);
          round = await executeCompletionRound(
            messages: agentMessages,
            attemptVision: false,
            withThinkingParams: false,
            forceDisableThinking: currentForceDisableThinking,
            withTools: currentTools && step < 3,
            maxTokens: currentMaxTokens,
          );
        }

        if (round.result == null) {
          throw Exception(
            'HTTP ${round.statusCode}：${_extractErrorDetail(round.rawErrorBody)}',
          );
        }

        if (currentVision && step == 0) {
          _runtimeVisionCache[cacheKey] = AiModelVisionCapability.supported;
          visionNote = '已通过多模态原图 + OCR 联合解析';
        }

        final res = round.result!;
        if (res.reasoning.trim().isNotEmpty) {
          if (combinedReasoning.isNotEmpty) combinedReasoning.writeln();
          combinedReasoning.write(res.reasoning.trim());
        }

        // 容错恢复：若思考过程耗尽 max_tokens 导致正文和工具调用都为空，自动切换直出模式并按上下文窗口扩容重试一次
        if (res.content.trim().isEmpty &&
            res.toolCalls.isEmpty &&
            res.reasoning.trim().isNotEmpty &&
            !currentForceDisableThinking) {
          currentForceDisableThinking = true;
          currentThinkingParams = true;
          final expandedMax =
              (contextWindowTokens * 0.5).floor().clamp(4096, 16384);
          currentMaxTokens =
              currentMaxTokens < expandedMax ? expandedMax : currentMaxTokens;
          agentMessages.add({
            'role': 'system',
            'content': '请不要再输出冗长推理，直接给出简洁 Markdown 结论与账单结果。',
          });
          toolEvents.add('思考长度超额，已自动切换直出模式补全正文');
          onProgress?.call(
            AiStreamProgress(
              reasoningText: combinedReasoning.toString(),
              contentText: '',
              toolEvents: List<String>.unmodifiable(toolEvents),
            ),
          );
          continue;
        }

        // 执行 Agent 工具调用
        if (res.toolCalls.isNotEmpty) {
          agentMessages.add({
            'role': 'assistant',
            'content': res.content.isEmpty ? null : res.content,
            'tool_calls': res.toolCalls
                .map(
                  (tc) => {
                    'id': tc.id,
                    'type': 'function',
                    'function': {
                      'name': tc.name,
                      'arguments': tc.argumentsJson,
                    },
                  },
                )
                .toList(),
          });

          for (final tc in res.toolCalls) {
            final toolOutput = _executeAgentTool(
              toolCall: tc,
              categories: categories,
              paymentMethods: paymentMethods,
              existingTransactions: existingTransactions,
              now: now,
              toolEvents: toolEvents,
              onDraftsProposed: (items) => toolProposedDrafts = items,
            );
            agentMessages.add({
              'role': 'tool',
              'tool_call_id': tc.id,
              'content': jsonEncode(toolOutput),
            });
          }

          onProgress?.call(
            AiStreamProgress(
              reasoningText: combinedReasoning.toString(),
              contentText: '',
              toolEvents: List<String>.unmodifiable(toolEvents),
            ),
          );
          continue;
        }

        finalContent = res.content;
        break;
      }
    } on TimeoutException {
      sw.stop();
      // 若确定性表格引擎已经把标准账单全部解析出来，超时也不丢弃结果！
      if (preParsedDrafts.isNotEmpty) {
        return AiAssistantReply(
          replyText:
              '已通过内置表格引擎解析出 **${preParsedDrafts.length} 笔**账单（云端模型响应较慢已跳过总结），请直接在下方核对勾选后一键入账。',
          reasoningText: combinedReasoning.toString(),
          draftItems: preParsedDrafts,
          toolEvents: toolEvents,
          downgradedToOcr: downgradedToOcr,
          visionNote: visionNote,
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
      throw Exception(
        'AI 助手等待 ${thinkingEffort.timeoutSeconds} 秒超时（可调低「思考强度」或稍后重试）',
      );
    }

    sw.stop();

    // 合并账单草稿优先级：Agent 工具显式提交 > 回复末尾 JSON 块 > 内置确定性表格引擎预解析结果
    final jsonDrafts = finalContent.trim().isEmpty
        ? const <CsvImportDraftItem>[]
        : _extractStructuredDrafts(
            content: finalContent,
            categories: categories,
            paymentMethods: paymentMethods,
            existingTransactions: existingTransactions,
            now: now,
          );
    final resolvedDrafts = toolProposedDrafts ??
        (jsonDrafts.isNotEmpty ? jsonDrafts : preParsedDrafts);

    final cleanReply = _stripJsonCodeBlocks(finalContent).trim();
    if (cleanReply.isEmpty && resolvedDrafts.isEmpty) {
      if (combinedReasoning.isNotEmpty) {
        throw Exception('模型思考过程占满了输出额度，请将思考强度调为「关闭」或「低」后重试');
      }
      throw Exception('模型返回内容为空，请更换模型或稍后重试');
    }

    final finalReply = cleanReply.isNotEmpty
        ? cleanReply
        : '已为你整理出 **${resolvedDrafts.length} 笔**账单，请在下方卡片核对勾选后点击一键入账。';

    return AiAssistantReply(
      replyText: finalReply,
      reasoningText: combinedReasoning.toString(),
      draftItems: resolvedDrafts,
      toolEvents: toolEvents,
      downgradedToOcr: downgradedToOcr,
      visionNote: visionNote,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  // ==================== Agent 工具定义与执行 ====================

  List<Map<String, dynamic>> _agentToolDefinitions() {
    return [
      {
        'type': 'function',
        'function': {
          'name': 'query_existing_ledger',
          'description':
              '查询用户当前记账本里已经记录的历史账单、月度/近期总支出与收入、某商户或分类的消费明细。回答查账、对账、统计、核查是否重复记账问题时务必调用。',
          'parameters': {
            'type': 'object',
            'properties': {
              'keyword': {
                'type': 'string',
                'description': '可选，按商户名、分类名、支付途径或备注模糊搜索',
              },
              'type': {
                'type': 'string',
                'enum': ['all', 'expense', 'income'],
                'description': '收支筛选，默认 all',
              },
              'days': {
                'type': 'integer',
                'description': '查询最近多少天，默认 30，查全部填 3650',
              },
              'limit': {
                'type': 'integer',
                'description': '最多返回条数，默认 20',
              },
            },
          },
        },
      },
      {
        'type': 'function',
        'function': {
          'name': 'propose_bill_items',
          'description':
              '提交整理好或按用户追问修订后的待入账账单列表，客户端会自动去重并渲染成可勾选一键入账的交互卡片。',
          'parameters': {
            'type': 'object',
            'properties': {
              'items': {
                'type': 'array',
                'items': {
                  'type': 'object',
                  'properties': {
                    'amount': {'type': 'number'},
                    'type': {
                      'type': 'string',
                      'enum': ['expense', 'income'],
                    },
                    'merchant': {'type': 'string'},
                    'paymentMethod': {'type': 'string'},
                    'categoryId': {'type': 'string'},
                    'occurredAt': {'type': 'string'},
                    'note': {'type': 'string'},
                  },
                  'required': ['amount', 'type', 'merchant', 'categoryId'],
                },
              },
            },
            'required': ['items'],
          },
        },
      },
    ];
  }

  Map<String, dynamic> _executeAgentTool({
    required _ToolCallSpec toolCall,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required List<TransactionRecord> existingTransactions,
    required DateTime now,
    required List<String> toolEvents,
    required void Function(List<CsvImportDraftItem> items) onDraftsProposed,
  }) {
    Map<String, dynamic> args = {};
    try {
      final decoded = jsonDecode(toolCall.argumentsJson);
      if (decoded is Map<String, dynamic>) args = decoded;
    } catch (_) {}

    if (toolCall.name == 'query_existing_ledger') {
      final keyword = (args['keyword'] as String?)?.trim().toLowerCase() ?? '';
      final typeFilter = (args['type'] as String?)?.trim().toLowerCase() ?? 'all';
      final days = ((args['days'] as num?)?.toInt() ?? 30).clamp(1, 3650);
      final limit = ((args['limit'] as num?)?.toInt() ?? 20).clamp(1, 50);
      final cutoff = now.subtract(Duration(days: days));

      final matched = existingTransactions.where((tx) {
        if (tx.createdAt.isBefore(cutoff)) return false;
        if (typeFilter == 'expense' && tx.type != TransactionType.expense) {
          return false;
        }
        if (typeFilter == 'income' && tx.type != TransactionType.income) {
          return false;
        }
        if (keyword.isNotEmpty) {
          final hay =
              '${tx.merchant} ${tx.categoryName} ${tx.paymentMethod} ${tx.note}'
                  .toLowerCase();
          if (!hay.contains(keyword)) return false;
        }
        return true;
      }).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      final totalExpense = matched
          .where((t) => t.type == TransactionType.expense)
          .fold<double>(0, (s, t) => s + t.amount);
      final totalIncome = matched
          .where((t) => t.type == TransactionType.income)
          .fold<double>(0, (s, t) => s + t.amount);

      toolEvents.add(
        '已查询账本（近 $days 天${keyword.isEmpty ? "" : " · $keyword"}）：命中 ${matched.length} 笔',
      );

      return {
        'matchedCount': matched.length,
        'totalExpense': double.parse(totalExpense.toStringAsFixed(2)),
        'totalIncome': double.parse(totalIncome.toStringAsFixed(2)),
        'records': matched.take(limit).map((t) {
          return {
            'time': _formatDateTime(t.createdAt),
            'type': t.type.wireValue,
            'amount': t.amount,
            'merchant': t.merchant,
            'category': t.categoryName,
            'paymentMethod': t.paymentMethod,
            'note': t.note,
          };
        }).toList(),
      };
    }

    if (toolCall.name == 'propose_bill_items') {
      final rawItems = args['items'];
      final drafts = rawItems is List<dynamic>
          ? _buildDraftsFromRawList(
              rawList: rawItems,
              categories: categories,
              paymentMethods: paymentMethods,
              existingTransactions: existingTransactions,
              now: now,
            )
          : <CsvImportDraftItem>[];
      onDraftsProposed(drafts);
      final dupCount = drafts.where((d) => d.isDuplicate).length;
      toolEvents.add(
        '已生成 ${drafts.length} 笔账单卡片（新增 ${drafts.length - dupCount} 笔，自动去重 $dupCount 笔）',
      );
      return {
        'ok': true,
        'count': drafts.length,
        'newCount': drafts.length - dupCount,
        'duplicateCount': dupCount,
      };
    }

    return {'error': 'unknown tool: ${toolCall.name}'};
  }

  String _buildStandardBillDigest(
    String fileName,
    BillCsvImportPreview preview,
  ) {
    final expenses = preview.items
        .where((i) => i.type == TransactionType.expense)
        .toList();
    final incomes =
        preview.items.where((i) => i.type == TransactionType.income).toList();
    final expSum = expenses.fold<double>(0, (s, i) => s + i.amount);
    final incSum = incomes.fold<double>(0, (s, i) => s + i.amount);

    final byCat = <String, double>{};
    for (final e in expenses) {
      byCat[e.categoryName] = (byCat[e.categoryName] ?? 0) + e.amount;
    }
    final topCats = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final catSummary = topCats
        .take(6)
        .map((e) => '${e.key} ¥${e.value.toStringAsFixed(2)}')
        .join('、');

    final buf = StringBuffer()
      ..writeln('【内置表格引擎已全量解析该标准账单：$fileName（${preview.format.label}）】')
      ..writeln(
        '统计：共 ${preview.items.length} 笔有效收支（新账单 ${preview.newCount} 笔、自动去重 ${preview.duplicateCount} 笔、过滤不计收支 ${preview.skippedNeutralCount} 笔、过滤已关闭 ${preview.skippedClosedCount} 笔）',
      )
      ..writeln(
        '支出 ${expenses.length} 笔共 ¥${expSum.toStringAsFixed(2)}；收入/收款 ${incomes.length} 笔共 ¥${incSum.toStringAsFixed(2)}',
      );
    if (catSummary.isNotEmpty) {
      buf.writeln('支出分类分布：$catSummary');
    }
    buf.writeln('明细清单（已自动生成下方入账卡片，无需在回复中重复输出大段 JSON，除非用户要求筛选或修改）：');
    for (var i = 0; i < preview.items.length && i < 60; i++) {
      final d = preview.items[i];
      final sign = d.type == TransactionType.income ? '+' : '-';
      final dupTag = d.isDuplicate ? '[重复]' : '';
      buf.writeln(
        '${i + 1}. ${_formatDateTime(d.occurredAt)} | $sign¥${d.amount.toStringAsFixed(2)} | ${d.merchant} | ${d.categoryName} | ${d.paymentMethod} $dupTag',
      );
    }
    if (preview.items.length > 60) {
      buf.writeln('…其余 ${preview.items.length - 60} 笔已全部加入入账卡片。');
    }
    return buf.toString();
  }

  // ==================== HTTP / SSE 流式与非流式双兼容传输 ====================

  Future<
      ({
        int statusCode,
        _CompletionTurnResult? parsed,
        String rawBodyForCheck,
      })> _postAndConsume({
    required Uri endpoint,
    required Map<String, String> headers,
    required Map<String, dynamic> payload,
    required Duration timeout,
    required void Function(String reasoning, String content) onStreamDelta,
  }) async {
    final req = http.Request('POST', endpoint)
      ..headers.addAll(headers)
      ..bodyBytes = utf8.encode(jsonEncode(payload));

    final streamedResp = await _httpClient.send(req).timeout(timeout);
    final statusCode = streamedResp.statusCode;
    final contentType =
        (streamedResp.headers['content-type'] ?? '').toLowerCase();

    if (statusCode < 200 || statusCode >= 300) {
      final bytes = await streamedResp.stream.toBytes().timeout(timeout);
      final body = utf8.decode(bytes, allowMalformed: true).trim();
      return (statusCode: statusCode, parsed: null, rawBodyForCheck: body);
    }

    if (contentType.contains('text/event-stream')) {
      return _consumeSseStream(
        streamedResp.stream,
        statusCode: statusCode,
        timeout: timeout,
        onStreamDelta: onStreamDelta,
      );
    }

    final bytes = await streamedResp.stream.toBytes().timeout(timeout);
    final rawBody = utf8.decode(bytes, allowMalformed: true).trim();

    // 某些中转站忽略 Content-Type 头但正文仍是 SSE `data: {...}`
    if (rawBody.startsWith('data:')) {
      final sseParsed = _parseSseTextBuffer(rawBody);
      onStreamDelta(sseParsed.reasoning, sseParsed.content);
      return (
        statusCode: statusCode,
        parsed: sseParsed,
        rawBodyForCheck: rawBody,
      );
    }

    final parsed = _parseChatCompletionBody(rawBody);
    onStreamDelta(parsed.reasoning, parsed.content);
    return (statusCode: statusCode, parsed: parsed, rawBodyForCheck: rawBody);
  }

  Future<
      ({
        int statusCode,
        _CompletionTurnResult? parsed,
        String rawBodyForCheck,
      })> _consumeSseStream(
    http.ByteStream stream, {
    required int statusCode,
    required Duration timeout,
    required void Function(String reasoning, String content) onStreamDelta,
  }) async {
    final contentBuf = StringBuffer();
    final reasoningBuf = StringBuffer();
    final rawCapture = StringBuffer();
    final toolAccum = <int, ({String id, String name, StringBuffer args})>{};
    var finishReason = '';
    var inInlineThink = false;

    final lineStream = stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    await for (final line in lineStream.timeout(timeout)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || !trimmed.startsWith('data:')) continue;
      final data = trimmed.substring(5).trim();
      if (data == '[DONE]') break;
      if (rawCapture.length < 4000) rawCapture.writeln(data);

      dynamic decoded;
      try {
        decoded = jsonDecode(data);
      } catch (_) {
        continue;
      }
      if (decoded is! Map<String, dynamic>) continue;

      final choices = decoded['choices'];
      if (choices is! List<dynamic> || choices.isEmpty) continue;
      final first = choices.first;
      if (first is! Map<String, dynamic>) continue;

      final fr = first['finish_reason'];
      if (fr is String && fr.isNotEmpty) finishReason = fr;

      final delta = first['delta'];
      if (delta is! Map<String, dynamic>) continue;

      var updated = false;
      final rPiece =
          _extractRawChunk(delta['reasoning_content'] ?? delta['reasoning']);
      if (rPiece != null && rPiece.isNotEmpty) {
        reasoningBuf.write(rPiece);
        updated = true;
      }

      final cPiece = _extractRawChunk(delta['content']);
      if (cPiece != null && cPiece.isNotEmpty) {
        // 处理把 <think>...</think> 内联在 content 流中的模型
        var chunk = cPiece;
        if (chunk.contains('<think>')) {
          final parts = chunk.split('<think>');
          contentBuf.write(parts.first);
          inInlineThink = true;
          chunk = parts.sublist(1).join('<think>');
        }
        if (inInlineThink && chunk.contains('</think>')) {
          final parts = chunk.split('</think>');
          reasoningBuf.write(parts.first);
          inInlineThink = false;
          contentBuf.write(parts.sublist(1).join('</think>'));
        } else if (inInlineThink) {
          reasoningBuf.write(chunk);
        } else {
          contentBuf.write(chunk);
        }
        updated = true;
      }

      final rawToolCalls = delta['tool_calls'];
      if (rawToolCalls is List<dynamic>) {
        for (final tc in rawToolCalls.whereType<Map<String, dynamic>>()) {
          final idx = (tc['index'] as num?)?.toInt() ?? toolAccum.length;
          final existing = toolAccum[idx];
          final id = (tc['id'] as String?) ?? existing?.id ?? 'call_$idx';
          final fn = tc['function'] as Map<String, dynamic>?;
          final name = (fn?['name'] as String?) ?? existing?.name ?? '';
          final argChunk = (fn?['arguments'] as String?) ?? '';
          final argsBuf = existing?.args ?? StringBuffer();
          argsBuf.write(argChunk);
          toolAccum[idx] = (id: id, name: name, args: argsBuf);
        }
      }

      if (updated) {
        onStreamDelta(reasoningBuf.toString(), contentBuf.toString());
      }
    }

    final toolCalls = toolAccum.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final specs = toolCalls
        .where((e) => e.value.name.isNotEmpty)
        .map(
          (e) => _ToolCallSpec(
            id: e.value.id,
            name: e.value.name,
            argumentsJson: e.value.args.toString(),
          ),
        )
        .toList();

    final finalParsed = _splitInlineThink(
      content: contentBuf.toString(),
      reasoning: reasoningBuf.toString(),
    );

    return (
      statusCode: statusCode,
      parsed: _CompletionTurnResult(
        content: finalParsed.content,
        reasoning: finalParsed.reasoning,
        toolCalls: specs,
        finishReason: finishReason,
      ),
      rawBodyForCheck: rawCapture.toString(),
    );
  }

  _CompletionTurnResult _parseSseTextBuffer(String rawSse) {
    final contentBuf = StringBuffer();
    final reasoningBuf = StringBuffer();
    final toolAccum = <int, ({String id, String name, StringBuffer args})>{};
    var finishReason = '';

    for (final line in const LineSplitter().convert(rawSse)) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final data = trimmed.substring(5).trim();
      if (data == '[DONE]') break;
      try {
        final decoded = jsonDecode(data);
        if (decoded is! Map<String, dynamic>) continue;
        final choices = decoded['choices'];
        if (choices is! List<dynamic> || choices.isEmpty) continue;
        final first = choices.first;
        if (first is! Map<String, dynamic>) continue;
        final fr = first['finish_reason'];
        if (fr is String && fr.isNotEmpty) finishReason = fr;
        final delta = first['delta'];
        if (delta is! Map<String, dynamic>) continue;
        final r = _extractRawChunk(delta['reasoning_content'] ?? delta['reasoning']);
        if (r != null) reasoningBuf.write(r);
        final c = _extractRawChunk(delta['content']);
        if (c != null) contentBuf.write(c);
        final rawTcs = delta['tool_calls'];
        if (rawTcs is List<dynamic>) {
          for (final tc in rawTcs.whereType<Map<String, dynamic>>()) {
            final idx = (tc['index'] as num?)?.toInt() ?? toolAccum.length;
            final ex = toolAccum[idx];
            final fn = tc['function'] as Map<String, dynamic>?;
            final buf = ex?.args ?? StringBuffer();
            buf.write((fn?['arguments'] as String?) ?? '');
            toolAccum[idx] = (
              id: (tc['id'] as String?) ?? ex?.id ?? 'call_$idx',
              name: (fn?['name'] as String?) ?? ex?.name ?? '',
              args: buf,
            );
          }
        }
      } catch (_) {}
    }

    final split = _splitInlineThink(
      content: contentBuf.toString(),
      reasoning: reasoningBuf.toString(),
    );
    final specs = (toolAccum.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key)))
        .where((e) => e.value.name.isNotEmpty)
        .map(
          (e) => _ToolCallSpec(
            id: e.value.id,
            name: e.value.name,
            argumentsJson: e.value.args.toString(),
          ),
        )
        .toList();

    return _CompletionTurnResult(
      content: split.content,
      reasoning: split.reasoning,
      toolCalls: specs,
      finishReason: finishReason,
    );
  }

  // ==================== 消息构建与 Prompt ====================

  List<Map<String, dynamic>> _buildInitialMessages({
    required String systemPrompt,
    required List<AiAssistantTurn> history,
    required String userText,
    required List<AssistantAttachment> attachments,
    required Map<int, String> preParsedDigests,
    required bool useVision,
    required int inputBudgetTokens,
  }) {
    final sysTokens = AiParserConfig.estimateTextTokens(systemPrompt);
    // 根据上下文窗口动态分配附件正文上限（8K 小模型约 4000 字，32K 约 16000 字，128K+ 最高 48000 字）
    final maxFileChars = ((inputBudgetTokens * 0.55).round()).clamp(3500, 48000);

    final hasBase64 = attachments.any(
      (a) => a.isImage && (a.base64Image?.trim().isNotEmpty ?? false),
    );
    final currentUserText = _composeTextOnlyTurn(
      userText,
      attachments,
      briefImages: useVision && hasBase64,
      preParsedDigests: preParsedDigests,
      maxFileChars: maxFileChars,
    );
    final currentUserTokens =
        AiParserConfig.estimateTextTokens(currentUserText) +
            (useVision && hasBase64 ? 850 : 0);

    final historyBudget =
        (inputBudgetTokens - sysTokens - currentUserTokens).clamp(400, 120000);

    // 按上下文 Token 预算从最新轮次往前贪心装入历史消息（最多 40 条），超限时自动折叠更早对话
    final validHistory = history.where((t) => !t.isError).toList();
    final selectedHistoryMsgs = <Map<String, dynamic>>[];
    var usedHistoryTokens = 0;
    var droppedCount = 0;

    for (var i = validHistory.length - 1; i >= 0; i--) {
      if (selectedHistoryMsgs.length >= 40) {
        droppedCount += i + 1;
        break;
      }
      final turn = validHistory[i];
      Map<String, dynamic> msg;
      if (turn.isUser) {
        msg = {
          'role': 'user',
          'content': _composeTextOnlyTurn(
            turn.text,
            turn.attachments,
            maxFileChars: 1600,
          ),
        };
      } else {
        final summary = StringBuffer(turn.text);
        if (turn.draftItems.isNotEmpty) {
          final compactItems = turn.draftItems.take(40).map(
            (d) => {
              'amount': d.amount,
              'type': d.type.wireValue,
              'merchant': d.merchant,
              'paymentMethod': d.paymentMethod,
              'categoryId': d.categoryId,
              'occurredAt': _formatDateTime(d.occurredAt),
              'note': d.note,
            },
          ).toList();
          summary.write(
            '\n```json\n${jsonEncode({'items': compactItems})}\n```',
          );
        }
        msg = {'role': 'assistant', 'content': summary.toString()};
      }

      final cost = AiParserConfig.estimateTextTokens(msg['content'] as String);
      if (usedHistoryTokens + cost > historyBudget) {
        if (selectedHistoryMsgs.isNotEmpty) {
          droppedCount += i + 1;
          break;
        }
        // 单条最新历史消息本身超预算时，按预算裁剪其正文，确保重试压缩必定生效
        final contentStr = msg['content'] as String;
        final safeChars = (historyBudget * 1.4).floor().clamp(300, contentStr.length);
        if (safeChars < contentStr.length) {
          msg = {
            'role': msg['role'],
            'content': '${contentStr.substring(0, safeChars)}\n…(已按上下文窗口裁剪)',
          };
        }
        usedHistoryTokens += AiParserConfig.estimateTextTokens(msg['content'] as String);
        selectedHistoryMsgs.add(msg);
        if (i > 0) {
          droppedCount += i;
        }
        break;
      }
      usedHistoryTokens += cost;
      selectedHistoryMsgs.add(msg);
    }

    // 避免折叠后历史以孤立的 assistant 消息开头（部分严格模型要求首条非 system 消息必须为 user）
    while (selectedHistoryMsgs.length > 1 &&
        selectedHistoryMsgs.last['role'] == 'assistant') {
      selectedHistoryMsgs.removeLast();
      droppedCount++;
    }

    final effectiveSystemPrompt = droppedCount > 0
        ? '$systemPrompt\n\n注：当前对话较长，更早的 $droppedCount 条历史消息已按模型上下文窗口自动折叠。'
        : systemPrompt;

    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': effectiveSystemPrompt},
      ...selectedHistoryMsgs.reversed,
    ];

    if (useVision && hasBase64) {
      final parts = <Map<String, dynamic>>[
        {'type': 'text', 'text': currentUserText},
      ];
      for (final att in attachments) {
        if (att.isImage && (att.base64Image?.isNotEmpty ?? false)) {
          parts.add({
            'type': 'image_url',
            'image_url': {
              'url': 'data:${att.mimeType};base64,${att.base64Image}',
            },
          });
        }
      }
      msgs.add({'role': 'user', 'content': parts});
    } else {
      msgs.add({'role': 'user', 'content': currentUserText});
    }
    return msgs;
  }

  Map<String, dynamic> _buildPayload({
    required AiParserConfig config,
    required List<Map<String, dynamic>> messages,
    required AiThinkingEffort thinkingEffort,
    required int maxTokens,
    required bool withThinkingParams,
    required bool forceDisableThinking,
    required bool withTools,
  }) {
    final payload = <String, dynamic>{
      'model': config.model.trim(),
      'max_tokens': maxTokens,
      'stream': true,
      'messages': messages,
    };

    if (withTools) {
      payload['tools'] = _agentToolDefinitions();
      payload['tool_choice'] = 'auto';
    }

    if (thinkingEffort == AiThinkingEffort.off || forceDisableThinking) {
      payload['temperature'] = 0.1;
    }

    if (withThinkingParams) {
      final lowerUrl = config.baseUrl.toLowerCase();
      final lowerModel = config.model.toLowerCase();
      final isQwen = lowerUrl.contains('dashscope.aliyuncs.com') ||
          lowerModel.contains('qwen');
      final isZhipuOrDoubao = lowerUrl.contains('open.bigmodel.cn') ||
          lowerModel.startsWith('glm-') ||
          lowerUrl.contains('volces.com') ||
          lowerModel.contains('doubao');

      if (thinkingEffort == AiThinkingEffort.off || forceDisableThinking) {
        if (isQwen) {
          payload['enable_thinking'] = false;
        } else if (isZhipuOrDoubao) {
          payload['thinking'] = {'type': 'disabled'};
        }
      } else {
        payload['reasoning_effort'] = thinkingEffort.wireValue;
        if (isQwen) {
          payload['enable_thinking'] = true;
        } else if (isZhipuOrDoubao) {
          payload['thinking'] = {'type': 'enabled'};
        }
      }
    }
    return payload;
  }

  String _buildSystemPrompt({
    required DateTime now,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required Map<String, String> merchantRules,
    required bool preferAccount,
    required bool hasPreParsedBills,
  }) {
    final nowText = _formatDateTime(now);
    final catSpec = categories
        .map((c) => '${c.id}:${c.name}(${c.type.wireValue})')
        .join(', ');
    final methodSpec = paymentMethods.map((m) => m.name).join('、');
    final habitEntries = merchantRules.entries.take(15).map((e) {
      final cat = categories.where((c) => c.id == e.value).firstOrNull;
      return cat == null ? null : '${e.key}→${cat.id}(${cat.name})';
    }).whereType<String>().join('；');
    final methodRule = preferAccount
        ? '优先填实际扣款/收款账户（如浦发银行、支付宝花呗、微信零钱通），无具体银行再填平台'
        : '优先填支付平台通道（如微信支付、支付宝），银行流水填对应银行';
    final preParseHint = hasPreParsedBills
        ? '\n注意：用户本次上传的标准账单表格已由内置表格引擎全量解析并挂载到下方入账卡片；请用简洁 Markdown 汇总收支情况、消费结构与重点提醒，不要把几十条记录重复抄成 JSON（除非用户明确要求筛选/修改某几笔，此时再调用 propose_bill_items 工具提交修改后的子集）。'
        : '';

    return '''
你是「海先生记账本」内置的智能账单 Agent，精通中国各平台与银行的所有账单格式（微信、支付宝、QQ、京东、淘宝、拼多多、抖音、美团、携程、Excel/Word/Markdown/PDF/CSV/ZIP 银行与报销单、聊天转账与收款截图等），并可通过工具查询用户已有账本。
当前时间：$nowText
可用分类（categoryId 必须严格从中选择）：$catSpec
常用支付/收款途径：$methodSpec（$methodRule）
${habitEntries.isNotEmpty ? '用户历史商户归类习惯：$habitEntries\n' : ''}$preParseHint
工作要求：
1. 用清晰简洁的 Markdown 中文回答用户（可用要点列表或精简表格），说明识别结果、总笔数、收入/支出与需要注意的细节；用户查账或核对历史账单时调用 `query_existing_ledger` 工具。
2. 当需要生成或修订待入账账单卡片时：优先调用 `propose_bill_items` 工具；若当前环境未开启工具调用，则在回复末尾附带唯一一个 ```json ... ``` 代码块：
```json
{"items":[{"amount":21.00,"type":"income","merchant":"好友A_Dante","paymentMethod":"微信支付","categoryId":"refund","occurredAt":"2026-12-07 18:53","note":""}]}
```
3. 账单字段与「要我收了才算」铁律：
   - amount：大于 0 的实付或实收数字，忽略原价、优惠、余额、提现、信用卡内部还款、已关闭/未支付订单，绝不把普通聊天数字（如“一共143”）当账单。
   - type：严判资金流向！"expense" 包含所有消费/付款/扣款/转出，以及「待XXX收款 / 对方未收款将退还给你 / 提醒对方收款 / XXX已收钱 / 对方已收款 / 已存入对方零钱 / 已被接收 / 向XXX转账 / 发出红包 / 消费入账 / 收款方字段 / 申请退款按钮」等我方付钱场景；仅资金**实际进入我方账户**（独立已收款且存入我方零钱/余额、收款到账、已完成退款、工资/报销到账/红包已领取/他行转入/理财收益/独立正号+金额）才填 "income"，且 categoryId 收支类型必须与 type 一致。
   - 单聊/群聊收款截图：仅记录我方已确认收款的项（含「已收款 / 已收钱 / 已存入零钱 / 已存入余额 / 收款成功 / 收款到账 / 红包已领取」），绝不记录未点收款的「请收款 / 待确认收款」、已退还/已过期及别人间转账的「已被接收」；成对气泡只记 1 笔；群聊多笔收款按「来自XXX的」拆为多条独立 income。
   - merchant：2-20 字清晰商户名或对方昵称/户名，绝不只写“转账”或“收款”。
   - occurredAt："YYYY-MM-DD HH:mm" 或 null（按当前时间 $nowText 补全缺省年份）。
4. 若用户只是查账统计或咨询，无需生成入账卡片。
''';
  }

  String _composeTextOnlyTurn(
    String userText,
    List<AssistantAttachment> attachments, {
    bool briefImages = false,
    Map<int, String> preParsedDigests = const {},
    int maxFileChars = 16000,
  }) {
    final buf = StringBuffer();
    final trimmed = userText.trim();
    if (trimmed.isNotEmpty) {
      buf.writeln(trimmed);
    } else if (attachments.isNotEmpty) {
      buf.writeln('请帮我识别并整理以下附件里的收支账单：');
    }

    for (var i = 0; i < attachments.length; i++) {
      final att = attachments[i];
      if (preParsedDigests.containsKey(i)) {
        buf.writeln('\n${preParsedDigests[i]}');
        continue;
      }
      buf.writeln('\n--- 附件 ${i + 1}：${att.fileName} (${att.mimeType}) ---');
      if (att.isImage) {
        if (att.textContent.trim().isNotEmpty) {
          final cap = briefImages ? 1800 : 4000;
          final ocr = att.textContent.trim();
          buf.writeln(
            '端侧 OCR 参考文字：\n${ocr.length > cap ? "${ocr.substring(0, cap)}…(已截断)" : ocr}',
          );
        } else if (!briefImages) {
          buf.writeln('（该图片未提取到文字）');
        }
      } else {
        final content = att.textContent.trim();
        buf.writeln(
          content.length > maxFileChars
              ? '${content.substring(0, maxFileChars)}\n…(文件内容较长已按上下文窗口截断前 $maxFileChars 字)'
              : content,
        );
      }
    }
    return buf.toString().trim();
  }

  // ==================== 响应解析与草稿构造 ====================

  _CompletionTurnResult _parseChatCompletionBody(String rawBody) {
    dynamic decodedAny;
    try {
      decodedAny = jsonDecode(rawBody);
    } catch (_) {
      throw Exception('接口返回非 JSON 内容：${_preview(rawBody)}');
    }
    if (decodedAny is! Map<String, dynamic>) {
      throw Exception('接口返回结构异常：${_preview(rawBody)}');
    }
    final choices = decodedAny['choices'];
    if (choices is! List<dynamic> || choices.isEmpty) {
      throw Exception(_extractErrorDetail(rawBody));
    }
    final first = choices.first;
    if (first is! Map<String, dynamic>) {
      throw Exception('接口 choices 格式异常');
    }
    final finishReason = (first['finish_reason'] ?? '').toString();
    final message = first['message'];
    if (message is! Map<String, dynamic>) {
      throw Exception('接口未返回 message 内容');
    }

    final rawContent = _extractText(message['content']) ?? '';
    final rawReasoning = _extractText(
          message['reasoning_content'] ?? message['reasoning'],
        ) ??
        '';
    final split = _splitInlineThink(
      content: rawContent,
      reasoning: rawReasoning,
    );

    final toolCalls = <_ToolCallSpec>[];
    final rawTools = message['tool_calls'];
    if (rawTools is List<dynamic>) {
      for (var i = 0; i < rawTools.length; i++) {
        final tc = rawTools[i];
        if (tc is! Map<String, dynamic>) continue;
        final fn = tc['function'];
        if (fn is! Map<String, dynamic>) continue;
        final name = (fn['name'] as String?)?.trim() ?? '';
        if (name.isEmpty) continue;
        final args = fn['arguments'];
        final argsJson = args is String ? args : jsonEncode(args ?? {});
        toolCalls.add(
          _ToolCallSpec(
            id: (tc['id'] as String?) ?? 'call_$i',
            name: name,
            argumentsJson: argsJson,
          ),
        );
      }
    }

    return _CompletionTurnResult(
      content: split.content,
      reasoning: split.reasoning,
      toolCalls: toolCalls,
      finishReason: finishReason,
    );
  }

  ({String content, String reasoning}) _splitInlineThink({
    required String content,
    required String reasoning,
  }) {
    var outContent = content;
    var outReasoning = reasoning.trim();
    final thinkMatches = RegExp(
      r'<think>([\s\S]*?)</think>',
      caseSensitive: false,
    ).allMatches(outContent);
    if (thinkMatches.isNotEmpty) {
      final inlineThoughts = thinkMatches
          .map((m) => (m.group(1) ?? '').trim())
          .where((s) => s.isNotEmpty)
          .join('\n');
      if (outReasoning.isEmpty && inlineThoughts.isNotEmpty) {
        outReasoning = inlineThoughts;
      }
      outContent = outContent
          .replaceAll(
            RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
            '',
          )
          .trim();
    }
    return (content: outContent.trim(), reasoning: outReasoning);
  }

  List<CsvImportDraftItem> _extractStructuredDrafts({
    required String content,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required List<TransactionRecord> existingTransactions,
    required DateTime now,
  }) {
    final jsonMap = _extractJsonPayload(content);
    if (jsonMap == null) return const [];
    final rawList = jsonMap['items'];
    if (rawList is! List<dynamic> || rawList.isEmpty) return const [];
    return _buildDraftsFromRawList(
      rawList: rawList,
      categories: categories,
      paymentMethods: paymentMethods,
      existingTransactions: existingTransactions,
      now: now,
    );
  }

  List<CsvImportDraftItem> _buildDraftsFromRawList({
    required List<dynamic> rawList,
    required List<ExpenseCategory> categories,
    required List<PaymentMethodItem> paymentMethods,
    required List<TransactionRecord> existingTransactions,
    required DateTime now,
  }) {
    const methodNormalizer = LocalPaymentParser();
    final runningExisting = List<TransactionRecord>.from(existingTransactions);
    final drafts = <CsvImportDraftItem>[];

    for (var i = 0; i < rawList.length; i++) {
      final raw = rawList[i];
      if (raw is! Map<String, dynamic>) continue;

      final rawAmt = raw['amount'];
      final amount = rawAmt is num
          ? rawAmt.toDouble()
          : double.tryParse('$rawAmt'.replaceAll(',', '').trim());
      if (amount == null || amount <= 0 || amount > 10000000) continue;

      final type = TransactionType.fromWire(raw['type'] as String?);
      final rawMerchant = (raw['merchant'] as String?)?.trim() ?? '';
      final merchant = rawMerchant.isNotEmpty
          ? rawMerchant
          : (type == TransactionType.income ? '收款入账' : '日常消费');
      final rawMethod = (raw['paymentMethod'] as String?)?.trim() ?? '';
      final paymentMethod = methodNormalizer.normalizePaymentMethodName(
        rawMethod,
        availableMethods: paymentMethods,
      );
      final requestedCatId = (raw['categoryId'] as String?)?.trim() ?? '';
      final cat = categories
              .where((c) => c.id == requestedCatId && c.type == type)
              .firstOrNull ??
          categories.where((c) => c.id == requestedCatId).firstOrNull ??
          categories.where((c) => c.type == type).firstOrNull ??
          categories.first;
      final occurredAt = _parseDateTime(
            raw['occurredAt'] as String? ?? raw['transactionTime'] as String?,
            now,
          ) ??
          now;
      final note = (raw['note'] as String?)?.trim() ?? '';
      final rawLine =
          '$merchant ¥${amount.toStringAsFixed(2)} $paymentMethod $note';

      final dup = TransactionDeduplicator.findDuplicate(
        existing: runningExisting,
        amount: amount,
        type: type,
        occurredAt: occurredAt,
        merchant: merchant,
        rawText: rawLine,
        incomingSource: TransactionSource.csvImport,
      );
      final isDup = dup != null;
      final draft = CsvImportDraftItem(
        amount: amount,
        type: type,
        merchant: merchant,
        paymentMethod: paymentMethod,
        categoryId: cat.id,
        categoryName: cat.name,
        occurredAt: occurredAt,
        note: note,
        orderId: '',
        rawLine: rawLine,
        isDuplicate: isDup,
        duplicateReason: dup?.reason ?? '',
        selected: !isDup,
      );
      drafts.add(draft);
      if (!isDup) {
        runningExisting.add(draft.toRecord('ai_asst_$i'));
      }
    }

    drafts.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return drafts;
  }

  bool _looksLikeVisionUnsupportedError(String rawBody) {
    final low = rawBody.toLowerCase();
    return low.contains('image_url') ||
        low.contains('does not support image') ||
        low.contains('not support image') ||
        low.contains('vision is not') ||
        low.contains('not a multimodal') ||
        low.contains('multimodal not supported') ||
        low.contains('unknown variant `image_url`') ||
        low.contains('不支持图片') ||
        low.contains('不支持多模态') ||
        low.contains('无法查看图片') ||
        low.contains('无法识别图片');
  }

  bool _looksLikeToolsUnsupportedError(String rawBody) {
    final low = rawBody.toLowerCase();
    return low.contains('tools') ||
        low.contains('tool_choice') ||
        low.contains('function') && low.contains('support');
  }

  bool _looksLikeContextLimitError(String rawBody) {
    final low = rawBody.toLowerCase();
    return low.contains('context_length_exceeded') ||
        low.contains('maximum context length') ||
        low.contains('context length') ||
        low.contains('context window') ||
        low.contains('too many tokens') ||
        low.contains('token limit') ||
        low.contains('exceeds the maximum length') ||
        low.contains('上下文长度') ||
        low.contains('超出最大长度');
  }

  Map<String, dynamic>? _extractJsonPayload(String content) {
    final fencedMatches = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).allMatches(content);
    for (final m in fencedMatches.toList().reversed) {
      final candidate = (m.group(1) ?? '').trim();
      final decoded = _tryDecodeJsonMap(candidate);
      if (decoded != null && decoded['items'] is List) return decoded;
    }

    final start = content.indexOf('{');
    final end = content.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final decoded = _tryDecodeJsonMap(content.substring(start, end + 1));
      if (decoded != null && decoded['items'] is List) return decoded;
    }
    return null;
  }

  Map<String, dynamic>? _tryDecodeJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  String _stripJsonCodeBlocks(String content) {
    var cleaned = content.replaceAll(
      RegExp(
        r'```(?:json)?\s*\{[\s\S]*?"items"[\s\S]*?\}\s*```',
        caseSensitive: false,
      ),
      '',
    );
    cleaned = cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return cleaned;
  }

  DateTime? _parseDateTime(String? raw, DateTime now) {
    if (raw == null) return null;
    final cleaned = raw.trim();
    if (cleaned.isEmpty || cleaned.toLowerCase() == 'null') return null;
    final m = RegExp(
      r'^(\d{4})[-/\.](\d{1,2})[-/\.](\d{1,2})(?:[T\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    ).firstMatch(cleaned);
    if (m != null) {
      final y = int.tryParse(m.group(1) ?? '');
      final mo = int.tryParse(m.group(2) ?? '');
      final d = int.tryParse(m.group(3) ?? '');
      final h = int.tryParse(m.group(4) ?? '12') ?? 12;
      final min = int.tryParse(m.group(5) ?? '0') ?? 0;
      final sec = int.tryParse(m.group(6) ?? '0') ?? 0;
      if (y != null &&
          mo != null &&
          d != null &&
          y >= 2015 &&
          y <= now.year + 1 &&
          mo >= 1 &&
          mo <= 12 &&
          d >= 1 &&
          d <= 31) {
        return DateTime(
          y,
          mo,
          d,
          h.clamp(0, 23),
          min.clamp(0, 59),
          sec.clamp(0, 59),
        );
      }
    }
    final iso = DateTime.tryParse(cleaned);
    if (iso == null) return null;
    return iso.isUtc ? iso.toLocal() : iso;
  }

  String _formatDateTime(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}';
  }

  Uri _resolveChatCompletionsUri(String baseUrl) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse('$trimmed/chat/completions');
  }

  String? _extractRawChunk(dynamic raw) {
    if (raw is String) return raw;
    if (raw is List<dynamic>) {
      final buf = StringBuffer();
      for (final item in raw) {
        if (item is String) {
          buf.write(item);
        } else if (item is Map<String, dynamic>) {
          final t = item['text'] ?? item['content'];
          if (t is String) buf.write(t);
        }
      }
      return buf.isEmpty ? null : buf.toString();
    }
    return null;
  }

  String? _extractText(dynamic raw) {
    final s = _extractRawChunk(raw)?.trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  String _extractErrorDetail(String rawBody) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          final m = err['message'] ?? err['msg'] ?? err['code'];
          if (m != null && m.toString().trim().isNotEmpty) {
            return _preview(m.toString());
          }
        }
        final top = decoded['message'] ?? decoded['msg'] ?? decoded['detail'];
        if (top != null && top.toString().trim().isNotEmpty) {
          return _preview(top.toString());
        }
      }
    } catch (_) {}
    return _preview(rawBody);
  }

  String _preview(String raw, {int maxChars = 120}) {
    final compact = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= maxChars) return compact;
    return '${compact.substring(0, maxChars)}…';
  }
}
