import 'dart:ui';

enum TransactionType {
  expense('expense', '支出'),
  income('income', '收入');

  const TransactionType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static TransactionType fromWire(String? value) {
    return value == 'income' ? TransactionType.income : TransactionType.expense;
  }
}

enum TransactionSource {
  screenshot('screenshot', '截屏识别'),
  notification('notification', '通知自动'),
  applePay('apple_pay', 'Apple Pay'),
  csvImport('csv_import', '账单导入'),
  manual('manual', '手动记账');

  const TransactionSource(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static TransactionSource fromWire(String? value) {
    switch (value) {
      case 'screenshot':
        return TransactionSource.screenshot;
      case 'notification':
        return TransactionSource.notification;
      case 'apple_pay':
        return TransactionSource.applePay;
      case 'csv_import':
        return TransactionSource.csvImport;
      default:
        return TransactionSource.manual;
    }
  }
}

class ExpenseCategory {
  const ExpenseCategory({
    required this.id,
    required this.name,
    required this.emoji,
    required this.colorHex,
    required this.type,
    required this.sortOrder,
    this.iconKey,
  });

  final String id;
  final String name;
  final String emoji;
  final String colorHex;
  final TransactionType type;
  final int sortOrder;
  final String? iconKey;

  Color get color {
    final cleaned = colorHex.replaceFirst('#', '').trim();
    final value = int.tryParse(
      cleaned.length == 6 ? 'FF$cleaned' : cleaned,
      radix: 16,
    );
    return Color(value ?? 0xFF636E72);
  }

  ExpenseCategory copyWith({
    String? id,
    String? name,
    String? emoji,
    String? colorHex,
    TransactionType? type,
    int? sortOrder,
    String? iconKey,
  }) {
    return ExpenseCategory(
      id: id ?? this.id,
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      colorHex: colorHex ?? this.colorHex,
      type: type ?? this.type,
      sortOrder: sortOrder ?? this.sortOrder,
      iconKey: iconKey ?? this.iconKey,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'emoji': emoji,
        'colorHex': colorHex,
        'type': type.wireValue,
        'sortOrder': sortOrder,
        if (iconKey != null && iconKey!.isNotEmpty) 'iconKey': iconKey,
      };

  factory ExpenseCategory.fromJson(Map<String, dynamic> json) {
    return ExpenseCategory(
      id: (json['id'] as String?) ?? 'other',
      name: (json['name'] as String?) ?? '其他支出',
      emoji: (json['emoji'] as String?) ?? '📌',
      colorHex: (json['colorHex'] as String?) ?? '#636E72',
      type: TransactionType.fromWire(json['type'] as String?),
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 99,
      iconKey: json['iconKey'] as String?,
    );
  }
}

const List<ExpenseCategory> kDefaultCategories = [
  ExpenseCategory(
    id: 'food',
    name: '餐饮美食',
    emoji: '🍜',
    colorHex: '#FF6B35',
    type: TransactionType.expense,
    sortOrder: 0,
  ),
  ExpenseCategory(
    id: 'shopping',
    name: '日用购物',
    emoji: '🛍️',
    colorHex: '#E84393',
    type: TransactionType.expense,
    sortOrder: 1,
  ),
  ExpenseCategory(
    id: 'transport',
    name: '交通出行',
    emoji: '🚇',
    colorHex: '#0984E3',
    type: TransactionType.expense,
    sortOrder: 2,
  ),
  ExpenseCategory(
    id: 'housing',
    name: '居家水电',
    emoji: '🏠',
    colorHex: '#00B894',
    type: TransactionType.expense,
    sortOrder: 3,
  ),
  ExpenseCategory(
    id: 'entertainment',
    name: '休闲娱乐',
    emoji: '🎮',
    colorHex: '#6C5CE7',
    type: TransactionType.expense,
    sortOrder: 4,
  ),
  ExpenseCategory(
    id: 'medical',
    name: '医疗健康',
    emoji: '💊',
    colorHex: '#D63031',
    type: TransactionType.expense,
    sortOrder: 5,
  ),
  ExpenseCategory(
    id: 'education',
    name: '学习办公',
    emoji: '📚',
    colorHex: '#00A8A8',
    type: TransactionType.expense,
    sortOrder: 6,
  ),
  ExpenseCategory(
    id: 'social',
    name: '人情往来',
    emoji: '🎁',
    colorHex: '#F39C12',
    type: TransactionType.expense,
    sortOrder: 7,
  ),
  ExpenseCategory(
    id: 'other',
    name: '其他支出',
    emoji: '📌',
    colorHex: '#636E72',
    type: TransactionType.expense,
    sortOrder: 8,
  ),
  ExpenseCategory(
    id: 'salary',
    name: '工资收入',
    emoji: '💰',
    colorHex: '#10B981',
    type: TransactionType.income,
    sortOrder: 9,
  ),
  ExpenseCategory(
    id: 'refund',
    name: '退款/收款',
    emoji: '↩️',
    colorHex: '#059669',
    type: TransactionType.income,
    sortOrder: 10,
  ),
];

class TransactionRecord {
  TransactionRecord({
    required this.id,
    required this.amount,
    required this.type,
    required this.categoryId,
    required this.categoryName,
    required this.merchant,
    required this.paymentMethod,
    required this.note,
    required this.source,
    required this.rawText,
    required this.createdAt,
    DateTime? updatedAt,
    this.aiReviewed = false,
  }) : updatedAt = updatedAt ?? createdAt;

  final String id;
  final double amount;
  final TransactionType type;
  final String categoryId;
  final String categoryName;
  final String merchant;
  final String paymentMethod;
  final String note;
  final TransactionSource source;
  final String rawText;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool aiReviewed;

  TransactionRecord copyWith({
    String? id,
    double? amount,
    TransactionType? type,
    String? categoryId,
    String? categoryName,
    String? merchant,
    String? paymentMethod,
    String? note,
    TransactionSource? source,
    String? rawText,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? aiReviewed,
  }) {
    return TransactionRecord(
      id: id ?? this.id,
      amount: amount ?? this.amount,
      type: type ?? this.type,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      merchant: merchant ?? this.merchant,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      note: note ?? this.note,
      source: source ?? this.source,
      rawText: rawText ?? this.rawText,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      aiReviewed: aiReviewed ?? this.aiReviewed,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'amount': double.parse(amount.toStringAsFixed(2)),
        'type': type.wireValue,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'merchant': merchant,
        'paymentMethod': paymentMethod,
        'note': note,
        'source': source.wireValue,
        'rawText': rawText,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (aiReviewed) 'aiReviewed': true,
      };

  factory TransactionRecord.fromJson(Map<String, dynamic> json) {
    final parsedCreated =
        DateTime.tryParse((json['createdAt'] as String?) ?? '')?.toLocal() ??
            DateTime.now();
    final parsedUpdated =
        DateTime.tryParse((json['updatedAt'] as String?) ?? '')?.toLocal() ??
            parsedCreated;
    return TransactionRecord(
      id: (json['id'] as String?) ??
          'tx_${DateTime.now().microsecondsSinceEpoch}',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      type: TransactionType.fromWire(json['type'] as String?),
      categoryId: (json['categoryId'] as String?) ?? 'other',
      categoryName: (json['categoryName'] as String?) ?? '其他支出',
      merchant: (json['merchant'] as String?) ?? '未知商户',
      paymentMethod: (json['paymentMethod'] as String?) ?? '其他',
      note: (json['note'] as String?) ?? '',
      source: TransactionSource.fromWire(json['source'] as String?),
      rawText: (json['rawText'] as String?) ?? '',
      createdAt: parsedCreated,
      updatedAt: parsedUpdated,
      aiReviewed: json['aiReviewed'] == true,
    );
  }
}

class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.defaultModel,
    required this.recommendedModels,
    required this.hint,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;
  final List<String> recommendedModels;
  final String hint;
}

const List<AiProviderPreset> kAiProviderPresets = [
  AiProviderPreset(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    defaultModel: 'deepseek-chat',
    recommendedModels: ['deepseek-chat'],
    hint: '若你的 DeepSeek 接口支持视觉识图可直接开启下方视觉开关；官方纯文本接口可单独配视觉模型',
  ),
  AiProviderPreset(
    id: 'qwen',
    name: '通义千问',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    defaultModel: 'qwen-turbo',
    recommendedModels: [
      'qwen-turbo',
      'qwen-plus',
      'qwen-flash',
      'qwen-vl-plus',
      'qwen2.5-vl-7b-instruct',
    ],
    hint: '阿里云 DashScope 兼容接口，qwen-vl-plus / qwen2.5-vl-7b-instruct 原生支持视觉看图',
  ),
  AiProviderPreset(
    id: 'zhipu',
    name: '智谱清言',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    defaultModel: 'glm-4-flash',
    recommendedModels: [
      'glm-4-flash',
      'glm-4v-flash',
      'glm-4-air',
      'glm-4-plus',
    ],
    hint: 'glm-4-flash 与视觉模型 glm-4v-flash 均提供免费额度，响应快',
  ),
  AiProviderPreset(
    id: 'doubao',
    name: '豆包 · 火山方舟',
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    defaultModel: 'doubao-1-5-lite-32k-250115',
    recommendedModels: [
      'doubao-1-5-lite-32k-250115',
      'doubao-1-5-pro-32k-250115',
      'doubao-1-5-vision-lite-250315',
      'doubao-seed-1-6-flash',
    ],
    hint: '模型栏也可直接填火山方舟控制台的推理接入点 ep-xxx（推荐视觉版看图记账）',
  ),
  AiProviderPreset(
    id: 'kimi',
    name: 'Kimi (月之暗面)',
    baseUrl: 'https://api.moonshot.cn/v1',
    defaultModel: 'moonshot-v1-8k',
    recommendedModels: [
      'moonshot-v1-8k',
      'kimi-latest',
      'kimi-k2-0711-preview',
    ],
    hint: 'kimi-latest 原生支持截屏看图，中文理解细腻',
  ),
  AiProviderPreset(
    id: 'siliconflow',
    name: '硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    defaultModel: 'Qwen/Qwen2.5-7B-Instruct',
    recommendedModels: [
      'Qwen/Qwen2.5-7B-Instruct',
      'Qwen/Qwen2.5-VL-7B-Instruct',
      'deepseek-ai/DeepSeek-V3',
    ],
    hint: '聚合多家开源模型，Qwen2.5-VL-7B-Instruct 支持高性价比截屏看图',
  ),
  AiProviderPreset(
    id: 'openai',
    name: 'OpenAI / 代理',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    recommendedModels: ['gpt-4o-mini', 'gpt-4.1-mini', 'gemini-2.5-flash'],
    hint: '官方或任意 OpenAI 兼容中转地址均可（均原生支持视觉看图）',
  ),
  AiProviderPreset(
    id: 'custom',
    name: '自定义接口',
    baseUrl: '',
    defaultModel: '',
    recommendedModels: [],
    hint: '填写任意兼容 /chat/completions 协议的私有模型或本地 Ollama 地址',
  ),
];

class AiParserConfig {
  const AiParserConfig({
    this.enabled = false,
    this.providerId = 'deepseek',
    this.baseUrl = 'https://api.deepseek.com/v1',
    this.apiKey = '',
    this.model = 'deepseek-chat',
    this.timeoutSeconds = 6,
    this.monthlyBudget = 3000.0,
    this.offsetRefundFromExpense = true,
    this.autoUseAi = true,
    this.aiFastTrack = true,
    this.autoConfirmMerchantThreshold = 2,
    this.paymentAccountPreference = 'account',
    this.contextWindowTokens,
    this.useVisionForScreenshot = false,
    this.visionBaseUrl = '',
    this.visionApiKey = '',
    this.visionModel = '',
  });

  final bool enabled;
  final String providerId;
  final String baseUrl;
  final String apiKey;
  final String model;
  final int timeoutSeconds;
  final double monthlyBudget;
  final bool offsetRefundFromExpense;

  /// 开启后：截屏/短信/识文自动调用远程 AI；关闭后默认 0.05 秒纯本地识别，仅在手动点「AI 重新识别」或批量复核时调用 AI。
  final bool autoUseAi;

  /// 开启后（仅在 autoUseAi=true 时生效）：本地规则已高置信命中（熟客或明确关键词）时 0ms 直接返回，仅疑难账单调用 AI。
  final bool aiFastTrack;

  /// 同一熟客连续选择同一分类达到该次数后，iOS 截屏/通知/Apple Pay 记账免弹窗直记（0 表示关闭）。
  final int autoConfirmMerchantThreshold;

  /// 跨渠道扣款口径：'account' 优先记实际扣款账户（如 浦发银行/花呗），'channel' 优先记支付平台（如 支付宝/微信支付）。
  final String paymentAccountPreference;

  /// 模型上下文窗口上限（Token 数）；`null` 表示自动探测（从 `/models` 元数据或运行期报错探测，兜底按模型家族默认推断）。
  final int? contextWindowTokens;

  /// 显式开启截屏视觉识图（端侧先自动遮盖手机号/收货地址/账户余额再以 1280px 压缩图上传；关闭则仅传 OCR 空间文本）。
  final bool useVisionForScreenshot;

  /// 可选独立视觉接口地址（留空则复用主 `baseUrl`）。
  final String visionBaseUrl;

  /// 可选独立视觉接口密钥（留空则复用主 `apiKey`）。
  final String visionApiKey;

  /// 可选独立视觉模型名（留空则复用主 `model`）。
  final String visionModel;

  bool get hasCredentials =>
      baseUrl.trim().isNotEmpty && apiKey.trim().isNotEmpty;

  String get effectiveVisionBaseUrl =>
      visionBaseUrl.trim().isNotEmpty ? visionBaseUrl.trim() : baseUrl.trim();

  String get effectiveVisionApiKey =>
      visionApiKey.trim().isNotEmpty ? visionApiKey.trim() : apiKey.trim();

  String get effectiveVisionModel =>
      visionModel.trim().isNotEmpty ? visionModel.trim() : model.trim();

  bool get hasVisionCredentials =>
      effectiveVisionBaseUrl.isNotEmpty && effectiveVisionApiKey.isNotEmpty;

  /// 是否已启用截屏多模态视觉识图且视觉通道凭据完整。
  bool get isVisionReady =>
      enabled && useVisionForScreenshot && hasVisionCredentials;

  /// 已启用 AI 且凭据完整（可用于手动「AI 重新识别」与批量复核）。
  bool get isReady => enabled && hasCredentials;

  /// 已启用 AI、凭据完整且打开了「自动调用 AI 识别」。
  bool get isAutoReady => isReady && autoUseAi;

  bool get preferAccountPaymentMethod => paymentAccountPreference != 'channel';

  String get providerDisplayName {
    final matched =
        kAiProviderPresets.where((p) => p.id == providerId).firstOrNull;
    return matched?.name ?? '自定义接口';
  }

  /// 按常见主流模型家族推断默认上下文窗口（Token 数），当用户未手动配置且 `/models` 未返回元数据时兜底使用。
  static int inferDefaultContextWindow(String model) {
    final raw = model.trim().toLowerCase();
    if (raw.isEmpty) return 32768;
    final m = raw.contains('/') ? raw.split('/').last : raw;

    // 1. 先检查模型名里显式标注的窗口后缀（如 -128k / -32k / -8k / -1m）
    final explicitM = RegExp(r'(?:^|[-_])(\d+)m(?:$|[-_])').firstMatch(m);
    if (explicitM != null) {
      final v = int.tryParse(explicitM.group(1) ?? '');
      if (v != null && v >= 1 && v <= 10) return v * 1000000;
    }
    final explicitK = RegExp(r'(?:^|[-_])(\d+)k(?:$|[-_])').firstMatch(m);
    if (explicitK != null) {
      final v = int.tryParse(explicitK.group(1) ?? '');
      if (v != null && v >= 4 && v <= 2048) return v * 1024;
    }

    // 2. 主流模型家族先验
    if (m.startsWith('gemini-1.5') ||
        m.startsWith('gemini-2') ||
        m.startsWith('gemini-3') ||
        m.startsWith('gpt-4.1') ||
        m.startsWith('gpt-5') ||
        m.startsWith('qwen-long')) {
      return 1000000;
    }
    if (m.startsWith('claude-3') ||
        m.startsWith('claude-4') ||
        m.startsWith('claude-sonnet') ||
        m.startsWith('claude-opus') ||
        m.startsWith('claude-haiku') ||
        m.startsWith('o3') ||
        m.startsWith('o4-mini') ||
        m.startsWith('o1')) {
      return 200000;
    }
    if (m.startsWith('glm-4v')) {
      return 8192;
    }
    if (m.startsWith('gpt-4o') ||
        m.startsWith('chatgpt-4o') ||
        m.startsWith('gpt-4-turbo') ||
        m.startsWith('qwen3') ||
        m.startsWith('qwen-plus') ||
        m.startsWith('qwen-turbo') ||
        m.startsWith('qwen-max') ||
        m.startsWith('qwen-flash') ||
        m.startsWith('glm-4') ||
        m.startsWith('glm-5') ||
        m.startsWith('kimi-') ||
        m.startsWith('doubao-seed') ||
        m.startsWith('doubao-1.5') ||
        m.startsWith('doubao-1-5') ||
        m.startsWith('grok-3') ||
        m.startsWith('grok-4') ||
        m.startsWith('llama-4')) {
      return 128000;
    }
    if (m.startsWith('deepseek-')) {
      return 65536;
    }
    if (m.startsWith('gpt-3.5')) {
      return 16384;
    }
    if (m.startsWith('moonshot-v1')) {
      return 8192;
    }
    return 32768;
  }

  static String formatContextWindowLabel(int tokens) {
    if (tokens >= 1000000) {
      if (tokens % 1048576 == 0) {
        return '${tokens ~/ 1048576}M';
      }
      final m = tokens / 1000000;
      return m == m.roundToDouble() ? '${m.round()}M' : '${m.toStringAsFixed(1)}M';
    }
    if (tokens >= 1024) {
      // 128000 / 256000 等十进制标称值同时能被 1024 整除（128000 = 125 * 1024），优先按十进制展示为 128K 而非 125K
      if (tokens % 1000 == 0 && tokens % 4096 != 0) {
        return '${tokens ~/ 1000}K';
      }
      final k = (tokens % 1024 == 0) ? (tokens ~/ 1024) : (tokens / 1000).round();
      return '${k}K';
    }
    return '$tokens';
  }

  /// 轻量级中英混合 Token 估算（偏保守，避免低估导致超限）。
  static int estimateTextTokens(String text) {
    if (text.isEmpty) return 0;
    var cjk = 0;
    var other = 0;
    for (final rune in text.runes) {
      if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0x3000 && rune <= 0x303F) ||
          (rune >= 0xFF00 && rune <= 0xFFEF)) {
        cjk++;
      } else {
        other++;
      }
    }
    return (cjk * 1.1 + other * 0.35).ceil() + 8;
  }

  /// 从 HTTP 400 报错文本中自动探测模型的真实上下文长度限制（如 `maximum context length is 32768 tokens`）。
  static int? extractContextLimitFromError(String errorBody) {
    if (errorBody.trim().isEmpty) return null;
    final patterns = [
      RegExp(
        r'maximum\s+context\s+length\s+is\s+(\d{4,7})\s*tokens?',
        caseSensitive: false,
      ),
      RegExp(
        r'context[_\s-]*(?:length|window)[^0-9]{0,20}(\d{4,7})',
        caseSensitive: false,
      ),
      RegExp(
        r'(?:max(?:imum)?\s*(?:input\s*)?(?:token|length)|token\s+limit)[^0-9]{0,16}(\d{4,7})',
        caseSensitive: false,
      ),
      RegExp(r'最大上下文(?:长度)?[^0-9]{0,10}(\d{4,7})'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(errorBody);
      final parsed = int.tryParse(m?.group(1) ?? '');
      if (parsed != null && parsed >= 2048 && parsed <= 4000000) {
        return parsed;
      }
    }
    return null;
  }

  ({int tokens, String sourceLabel}) resolveContextWindow({int? probedTokens}) {
    final manual = contextWindowTokens;
    if (manual != null && manual >= 4096) {
      return (tokens: manual, sourceLabel: '手动');
    }
    if (probedTokens != null && probedTokens >= 4096) {
      return (tokens: probedTokens, sourceLabel: '探测');
    }
    return (tokens: inferDefaultContextWindow(model), sourceLabel: '默认');
  }

  AiParserConfig copyWith({
    bool? enabled,
    String? providerId,
    String? baseUrl,
    String? apiKey,
    String? model,
    int? timeoutSeconds,
    double? monthlyBudget,
    bool? offsetRefundFromExpense,
    bool? autoUseAi,
    bool? aiFastTrack,
    int? autoConfirmMerchantThreshold,
    String? paymentAccountPreference,
    int? contextWindowTokens,
    bool clearContextWindowTokens = false,
    bool? useVisionForScreenshot,
    String? visionBaseUrl,
    String? visionApiKey,
    String? visionModel,
  }) {
    return AiParserConfig(
      enabled: enabled ?? this.enabled,
      providerId: providerId ?? this.providerId,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      monthlyBudget: monthlyBudget ?? this.monthlyBudget,
      offsetRefundFromExpense:
          offsetRefundFromExpense ?? this.offsetRefundFromExpense,
      autoUseAi: autoUseAi ?? this.autoUseAi,
      aiFastTrack: aiFastTrack ?? this.aiFastTrack,
      autoConfirmMerchantThreshold:
          autoConfirmMerchantThreshold ?? this.autoConfirmMerchantThreshold,
      paymentAccountPreference:
          paymentAccountPreference ?? this.paymentAccountPreference,
      contextWindowTokens: clearContextWindowTokens
          ? null
          : (contextWindowTokens ?? this.contextWindowTokens),
      useVisionForScreenshot:
          useVisionForScreenshot ?? this.useVisionForScreenshot,
      visionBaseUrl: visionBaseUrl ?? this.visionBaseUrl,
      visionApiKey: visionApiKey ?? this.visionApiKey,
      visionModel: visionModel ?? this.visionModel,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'providerId': providerId,
        'baseUrl': baseUrl.trim(),
        'apiKey': apiKey.trim(),
        'model': model.trim(),
        'timeoutSeconds': timeoutSeconds,
        'monthlyBudget': monthlyBudget,
        'offsetRefundFromExpense': offsetRefundFromExpense,
        'autoUseAi': autoUseAi,
        'aiFastTrack': aiFastTrack,
        'autoConfirmMerchantThreshold': autoConfirmMerchantThreshold,
        'paymentAccountPreference': paymentAccountPreference,
        if (contextWindowTokens != null && contextWindowTokens! >= 4096)
          'contextWindowTokens': contextWindowTokens,
        'useVisionForScreenshot': useVisionForScreenshot,
        if (visionBaseUrl.trim().isNotEmpty)
          'visionBaseUrl': visionBaseUrl.trim(),
        if (visionApiKey.trim().isNotEmpty)
          'visionApiKey': visionApiKey.trim(),
        if (visionModel.trim().isNotEmpty) 'visionModel': visionModel.trim(),
      };

  factory AiParserConfig.fromJson(Map<String, dynamic> json) {
    final baseUrl =
        (json['baseUrl'] as String?) ?? 'https://api.deepseek.com/v1';
    final rawProviderId = json['providerId'] as String?;
    final inferredProvider = rawProviderId ??
        kAiProviderPresets
            .where((p) =>
                p.baseUrl.isNotEmpty && baseUrl.startsWith(p.baseUrl))
            .firstOrNull
            ?.id ??
        'custom';
    final rawPref = (json['paymentAccountPreference'] as String?)?.trim();
    final pref = rawPref == 'channel' ? 'channel' : 'account';
    final rawCtx = (json['contextWindowTokens'] as num?)?.toInt();
    final validCtx =
        (rawCtx != null && rawCtx >= 4096 && rawCtx <= 4000000) ? rawCtx : null;

    return AiParserConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      providerId: inferredProvider,
      baseUrl: baseUrl,
      apiKey: (json['apiKey'] as String?) ?? '',
      model: (json['model'] as String?) ?? 'deepseek-chat',
      timeoutSeconds: (json['timeoutSeconds'] as num?)?.toInt() ?? 6,
      monthlyBudget: (json['monthlyBudget'] as num?)?.toDouble() ?? 3000.0,
      offsetRefundFromExpense:
          (json['offsetRefundFromExpense'] as bool?) ?? true,
      autoUseAi: (json['autoUseAi'] as bool?) ?? true,
      aiFastTrack: (json['aiFastTrack'] as bool?) ?? true,
      autoConfirmMerchantThreshold:
          ((json['autoConfirmMerchantThreshold'] as num?)?.toInt() ?? 2)
              .clamp(0, 5),
      paymentAccountPreference: pref,
      contextWindowTokens: validCtx,
      useVisionForScreenshot:
          (json['useVisionForScreenshot'] as bool?) ?? false,
      visionBaseUrl: (json['visionBaseUrl'] as String?) ?? '',
      visionApiKey: (json['visionApiKey'] as String?) ?? '',
      visionModel: (json['visionModel'] as String?) ?? '',
    );
  }
}

class PaymentMethodItem {
  const PaymentMethodItem({
    required this.id,
    required this.name,
    this.note = '',
    required this.sortOrder,
    this.iconKey,
  });

  final String id;
  final String name;
  final String note;
  final int sortOrder;
  final String? iconKey;

  PaymentMethodItem copyWith({
    String? id,
    String? name,
    String? note,
    int? sortOrder,
    String? iconKey,
  }) {
    return PaymentMethodItem(
      id: id ?? this.id,
      name: name ?? this.name,
      note: note ?? this.note,
      sortOrder: sortOrder ?? this.sortOrder,
      iconKey: iconKey ?? this.iconKey,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'note': note,
        'sortOrder': sortOrder,
        if (iconKey != null && iconKey!.isNotEmpty) 'iconKey': iconKey,
      };

  factory PaymentMethodItem.fromJson(Map<String, dynamic> json) {
    return PaymentMethodItem(
      id: (json['id'] as String?) ??
          'pm_${DateTime.now().microsecondsSinceEpoch}',
      name: (json['name'] as String?) ?? '其他支付',
      note: (json['note'] as String?) ?? '',
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 99,
      iconKey: json['iconKey'] as String?,
    );
  }
}

const List<PaymentMethodItem> kDefaultPaymentMethods = [
  PaymentMethodItem(id: 'wechat', name: '微信支付', note: '零钱 / 扫码', sortOrder: 0),
  PaymentMethodItem(id: 'wechat_lqt', name: '微信零钱通', note: '微信理财扣款', sortOrder: 1),
  PaymentMethodItem(id: 'alipay', name: '支付宝', note: '余额 / 余额宝', sortOrder: 2),
  PaymentMethodItem(id: 'huabei', name: '支付宝花呗', note: '信用消费', sortOrder: 3),
  PaymentMethodItem(id: 'cmb', name: '招商银行', note: '借记卡 / 信用卡', sortOrder: 4),
  PaymentMethodItem(id: 'apple_pay', name: 'Apple Pay', note: '钱包闪付', sortOrder: 5),
  PaymentMethodItem(id: 'jd_baitiao', name: '京东白条', note: '京东消费', sortOrder: 6),
  PaymentMethodItem(id: 'meituan', name: '美团月付', note: '外卖与到店', sortOrder: 7),
  PaymentMethodItem(id: 'bank_card', name: '银行卡', note: '其他银行卡', sortOrder: 8),
  PaymentMethodItem(id: 'other_pay', name: '其他支付', note: '现金或其他渠道', sortOrder: 9),
];

class ParsedPayment {
  const ParsedPayment({
    required this.amount,
    required this.type,
    required this.merchant,
    required this.paymentMethod,
    required this.suggestedCategoryId,
    required this.suggestedCategoryName,
    this.transactionTime,
    this.note = '',
    this.usedAi = false,
    this.diagnostic = '',
  });

  final double? amount;
  final TransactionType type;
  final String merchant;
  final String paymentMethod;
  final String suggestedCategoryId;
  final String suggestedCategoryName;
  final DateTime? transactionTime;
  final String note;
  final bool usedAi;
  final String diagnostic;
}

class WebDavPreset {
  const WebDavPreset({
    required this.name,
    required this.url,
    required this.remoteDir,
    required this.hint,
  });

  final String name;
  final String url;
  final String remoteDir;
  final String hint;
}

const List<WebDavPreset> kWebDavPresets = [
  WebDavPreset(
    name: '坚果云',
    url: 'https://dav.jianguoyun.com/dav/',
    remoteDir: 'HaiLedger',
    hint: '请在坚果云网页端「安全选项 → 第三方应用管理」生成专用应用密码',
  ),
  WebDavPreset(
    name: 'Alist / NAS',
    url: 'https://example.com/dav/',
    remoteDir: 'HaiLedger',
    hint: '支持 Alist、群晖、Nextcloud 等标准 WebDAV 服务',
  ),
];

class CloudSyncConfig {
  const CloudSyncConfig({
    this.enabled = false,
    this.webdavUrl = '',
    this.username = '',
    this.password = '',
    this.remoteDir = 'HaiLedger',
    this.autoSync = true,
    this.lastSyncedAt,
  });

  final bool enabled;
  final String webdavUrl;
  final String username;
  final String password;
  final String remoteDir;
  final bool autoSync;
  final DateTime? lastSyncedAt;

  bool get isReady =>
      enabled &&
      webdavUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.trim().isNotEmpty;

  CloudSyncConfig copyWith({
    bool? enabled,
    String? webdavUrl,
    String? username,
    String? password,
    String? remoteDir,
    bool? autoSync,
    DateTime? lastSyncedAt,
  }) {
    return CloudSyncConfig(
      enabled: enabled ?? this.enabled,
      webdavUrl: webdavUrl ?? this.webdavUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      remoteDir: remoteDir ?? this.remoteDir,
      autoSync: autoSync ?? this.autoSync,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'webdavUrl': webdavUrl.trim(),
        'username': username.trim(),
        'password': password.trim(),
        'remoteDir': remoteDir.trim().isEmpty ? 'HaiLedger' : remoteDir.trim(),
        'autoSync': autoSync,
        'lastSyncedAt': lastSyncedAt?.toUtc().toIso8601String(),
      };

  factory CloudSyncConfig.fromJson(Map<String, dynamic> json) {
    return CloudSyncConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      webdavUrl: (json['webdavUrl'] as String?) ?? '',
      username: (json['username'] as String?) ?? '',
      password: (json['password'] as String?) ?? '',
      remoteDir: (json['remoteDir'] as String?) ?? 'HaiLedger',
      autoSync: (json['autoSync'] as bool?) ?? true,
      lastSyncedAt:
          DateTime.tryParse((json['lastSyncedAt'] as String?) ?? '')?.toLocal(),
    );
  }
}

class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.name,
    required this.amount,
    required this.type,
    required this.categoryId,
    required this.paymentMethod,
    required this.dayOfMonth,
    this.note = '',
    this.enabled = true,
    this.lastAppliedMonth,
    required this.createdAt,
  });

  final String id;
  final String name;
  final double amount;
  final TransactionType type;
  final String categoryId;
  final String paymentMethod;
  final int dayOfMonth;
  final String note;
  final bool enabled;
  final String? lastAppliedMonth;
  final DateTime createdAt;

  RecurringRule copyWith({
    String? id,
    String? name,
    double? amount,
    TransactionType? type,
    String? categoryId,
    String? paymentMethod,
    int? dayOfMonth,
    String? note,
    bool? enabled,
    String? lastAppliedMonth,
    DateTime? createdAt,
  }) {
    return RecurringRule(
      id: id ?? this.id,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      type: type ?? this.type,
      categoryId: categoryId ?? this.categoryId,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      dayOfMonth: dayOfMonth ?? this.dayOfMonth,
      note: note ?? this.note,
      enabled: enabled ?? this.enabled,
      lastAppliedMonth: lastAppliedMonth ?? this.lastAppliedMonth,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'amount': double.parse(amount.toStringAsFixed(2)),
        'type': type.wireValue,
        'categoryId': categoryId,
        'paymentMethod': paymentMethod,
        'dayOfMonth': dayOfMonth.clamp(1, 28),
        'note': note,
        'enabled': enabled,
        'lastAppliedMonth': lastAppliedMonth,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory RecurringRule.fromJson(Map<String, dynamic> json) {
    return RecurringRule(
      id: (json['id'] as String?) ??
          'rule_${DateTime.now().microsecondsSinceEpoch}',
      name: (json['name'] as String?) ?? '周期账单',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      type: TransactionType.fromWire(json['type'] as String?),
      categoryId: (json['categoryId'] as String?) ?? 'housing',
      paymentMethod: (json['paymentMethod'] as String?) ?? '银行卡',
      dayOfMonth: ((json['dayOfMonth'] as num?)?.toInt() ?? 1).clamp(1, 28),
      note: (json['note'] as String?) ?? '',
      enabled: (json['enabled'] as bool?) ?? true,
      lastAppliedMonth: json['lastAppliedMonth'] as String?,
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class SyncMetadata {
  const SyncMetadata({
    this.deletedIds = const [],
    this.ignoredMerchants = const [],
    this.deletedMerchantRules = const [],
    this.categoriesUpdatedAt,
    this.paymentMethodsUpdatedAt,
    this.budgetUpdatedAt,
    this.merchantRulesUpdatedAt,
    this.recurringRulesUpdatedAt,
  });

  final List<String> deletedIds;

  /// 用户设为「永不自动归类」的商户关键词/归一化键：不会自动学习、不会自动匹配熟客分类、也不会免弹窗直记。
  final List<String> ignoredMerchants;

  /// 已显式删除的熟客归类键墓碑：防止多端 WebDAV 并集合并时把刚删掉的商户习惯重新复活。
  final List<String> deletedMerchantRules;
  final DateTime? categoriesUpdatedAt;
  final DateTime? paymentMethodsUpdatedAt;
  final DateTime? budgetUpdatedAt;
  final DateTime? merchantRulesUpdatedAt;
  final DateTime? recurringRulesUpdatedAt;

  SyncMetadata copyWith({
    List<String>? deletedIds,
    List<String>? ignoredMerchants,
    List<String>? deletedMerchantRules,
    DateTime? categoriesUpdatedAt,
    DateTime? paymentMethodsUpdatedAt,
    DateTime? budgetUpdatedAt,
    DateTime? merchantRulesUpdatedAt,
    DateTime? recurringRulesUpdatedAt,
  }) {
    return SyncMetadata(
      deletedIds: deletedIds ?? this.deletedIds,
      ignoredMerchants: ignoredMerchants ?? this.ignoredMerchants,
      deletedMerchantRules: deletedMerchantRules ?? this.deletedMerchantRules,
      categoriesUpdatedAt: categoriesUpdatedAt ?? this.categoriesUpdatedAt,
      paymentMethodsUpdatedAt:
          paymentMethodsUpdatedAt ?? this.paymentMethodsUpdatedAt,
      budgetUpdatedAt: budgetUpdatedAt ?? this.budgetUpdatedAt,
      merchantRulesUpdatedAt:
          merchantRulesUpdatedAt ?? this.merchantRulesUpdatedAt,
      recurringRulesUpdatedAt:
          recurringRulesUpdatedAt ?? this.recurringRulesUpdatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'deletedIds': deletedIds,
        if (ignoredMerchants.isNotEmpty) 'ignoredMerchants': ignoredMerchants,
        if (deletedMerchantRules.isNotEmpty)
          'deletedMerchantRules': deletedMerchantRules,
        'categoriesUpdatedAt': categoriesUpdatedAt?.toUtc().toIso8601String(),
        'paymentMethodsUpdatedAt':
            paymentMethodsUpdatedAt?.toUtc().toIso8601String(),
        'budgetUpdatedAt': budgetUpdatedAt?.toUtc().toIso8601String(),
        'merchantRulesUpdatedAt':
            merchantRulesUpdatedAt?.toUtc().toIso8601String(),
        'recurringRulesUpdatedAt':
            recurringRulesUpdatedAt?.toUtc().toIso8601String(),
      };

  factory SyncMetadata.fromJson(Map<String, dynamic> json) {
    final rawDeleted = json['deletedIds'] as List<dynamic>?;
    final rawIgnored = json['ignoredMerchants'] as List<dynamic>?;
    final rawDeletedRules = json['deletedMerchantRules'] as List<dynamic>?;
    return SyncMetadata(
      deletedIds: rawDeleted?.whereType<String>().toList() ?? const [],
      ignoredMerchants: rawIgnored
              ?.whereType<String>()
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList() ??
          const [],
      deletedMerchantRules: rawDeletedRules
              ?.whereType<String>()
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList() ??
          const [],
      categoriesUpdatedAt:
          DateTime.tryParse((json['categoriesUpdatedAt'] as String?) ?? '')
              ?.toLocal(),
      paymentMethodsUpdatedAt:
          DateTime.tryParse((json['paymentMethodsUpdatedAt'] as String?) ?? '')
              ?.toLocal(),
      budgetUpdatedAt:
          DateTime.tryParse((json['budgetUpdatedAt'] as String?) ?? '')
              ?.toLocal(),
      merchantRulesUpdatedAt:
          DateTime.tryParse((json['merchantRulesUpdatedAt'] as String?) ?? '')
              ?.toLocal(),
      recurringRulesUpdatedAt:
          DateTime.tryParse((json['recurringRulesUpdatedAt'] as String?) ?? '')
              ?.toLocal(),
    );
  }
}

/// WebDAV 云端热更新的识账规则与 Prompt 补丁（无需重新编译 IPA 即可生效）。
/// 对应本地 `<Documents>/snap_ledger/parser_hotfix.json` 与远端 `<remoteDir>/parser_hotfix.json`。
class ParserHotfixConfig {
  const ParserHotfixConfig({
    this.version = 1,
    this.updatedAt,
    this.preferVlmMultiItem = true,
    this.aiPromptAppend = '',
    this.extraNoiseAmountWords = const [],
    this.extraNonTransactionKeywords = const [],
    this.merchantAliases = const {},
    this.categoryOverrides = const {},
  });

  final int version;
  final DateTime? updatedAt;

  /// 开启后，截屏场景下具备视觉能力时优先走统一的 VLM 多笔 JSON 协议（一次识别 0 / 1 / 多笔账单）。
  final bool preferVlmMultiItem;

  /// 追加到 AI/VLM 系统提示词末尾的自然语言热补丁规则（如新增 App 账单习惯、忽略规则等）。
  final String aiPromptAppend;

  /// 额外金额噪声排除词（金额行含这些词时不作为实付金额候选，如「押金」「预授权」）。
  final List<String> extraNoiseAmountWords;

  /// 额外非交易界面关键词（页面无确认交易凭证时命中即直接判为非账单，不弹窗打扰）。
  final List<String> extraNonTransactionKeywords;

  /// 商户别名映射：`原商户关键词 -> 规范商户名`（本地规则与 AI 识别后均自动归一化）。
  final Map<String, String> merchantAliases;

  /// 分类强覆盖映射：`商户/关键词 -> categoryId`（如 `"公司食堂": "food"`）。
  final Map<String, String> categoryOverrides;

  bool get hasCustomRules =>
      aiPromptAppend.trim().isNotEmpty ||
      extraNoiseAmountWords.isNotEmpty ||
      extraNonTransactionKeywords.isNotEmpty ||
      merchantAliases.isNotEmpty ||
      categoryOverrides.isNotEmpty;

  int get customRuleCount =>
      (aiPromptAppend.trim().isNotEmpty ? 1 : 0) +
      extraNoiseAmountWords.length +
      extraNonTransactionKeywords.length +
      merchantAliases.length +
      categoryOverrides.length;

  ParserHotfixConfig copyWith({
    int? version,
    DateTime? updatedAt,
    bool? preferVlmMultiItem,
    String? aiPromptAppend,
    List<String>? extraNoiseAmountWords,
    List<String>? extraNonTransactionKeywords,
    Map<String, String>? merchantAliases,
    Map<String, String>? categoryOverrides,
  }) {
    return ParserHotfixConfig(
      version: version ?? this.version,
      updatedAt: updatedAt ?? this.updatedAt,
      preferVlmMultiItem: preferVlmMultiItem ?? this.preferVlmMultiItem,
      aiPromptAppend: aiPromptAppend ?? this.aiPromptAppend,
      extraNoiseAmountWords:
          extraNoiseAmountWords ?? this.extraNoiseAmountWords,
      extraNonTransactionKeywords:
          extraNonTransactionKeywords ?? this.extraNonTransactionKeywords,
      merchantAliases: merchantAliases ?? this.merchantAliases,
      categoryOverrides: categoryOverrides ?? this.categoryOverrides,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        if (updatedAt != null)
          'updatedAt': updatedAt!.toUtc().toIso8601String(),
        'preferVlmMultiItem': preferVlmMultiItem,
        'aiPromptAppend': aiPromptAppend,
        'extraNoiseAmountWords': extraNoiseAmountWords,
        'extraNonTransactionKeywords': extraNonTransactionKeywords,
        'merchantAliases': merchantAliases,
        'categoryOverrides': categoryOverrides,
      };

  static List<String> _cleanStringList(dynamic raw) {
    if (raw is! List<dynamic>) return const [];
    return raw
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
  }

  static Map<String, String> _cleanStringMap(dynamic raw) {
    if (raw is! Map<String, dynamic>) return const {};
    final map = <String, String>{};
    for (final entry in raw.entries) {
      final k = entry.key.trim();
      final v = entry.value is String ? (entry.value as String).trim() : '';
      if (k.isNotEmpty && v.isNotEmpty) {
        map[k] = v;
      }
    }
    return map;
  }

  factory ParserHotfixConfig.fromJson(Map<String, dynamic> json) {
    return ParserHotfixConfig(
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAt:
          DateTime.tryParse((json['updatedAt'] as String?) ?? '')?.toLocal(),
      preferVlmMultiItem: (json['preferVlmMultiItem'] as bool?) ?? true,
      aiPromptAppend: (json['aiPromptAppend'] as String?) ?? '',
      extraNoiseAmountWords: _cleanStringList(json['extraNoiseAmountWords']),
      extraNonTransactionKeywords:
          _cleanStringList(json['extraNonTransactionKeywords']),
      merchantAliases: _cleanStringMap(json['merchantAliases']),
      categoryOverrides: _cleanStringMap(json['categoryOverrides']),
    );
  }
}

/// 最近一次截屏识账的脱敏诊断样本（仅存纯文本与解析摘要，绝不存原图与密钥）。
class ScreenshotDebugSample {
  const ScreenshotDebugSample({
    required this.capturedAt,
    required this.source,
    required this.ocrText,
    required this.itemCount,
    required this.usedAi,
    required this.diagnostic,
    this.emptyReason,
    this.parsedSummary = '',
  });

  final DateTime capturedAt;
  final String source;
  final String ocrText;
  final int itemCount;
  final bool usedAi;
  final String diagnostic;
  final String? emptyReason;
  final String parsedSummary;

  static String redactSensitiveText(String input) {
    var s = input;
    // 18 位身份证号
    s = s.replaceAll(RegExp(r'(?<!\d)\d{17}[\dXx](?!\d)'), '[ID_REDACTED]');
    // 12~19 位银行卡号 / 订单号 / 交易单号
    s = s.replaceAll(RegExp(r'(?<!\d)\d{12,19}(?!\d)'), '[NUM_REDACTED]');
    // 11 位中国大陆手机号
    s = s.replaceAll(RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)'), '[PHONE_REDACTED]');
    if (s.length > 1800) {
      s = '${s.substring(0, 1800)}...(truncated)';
    }
    return s;
  }

  ScreenshotDebugSample sanitized() {
    return ScreenshotDebugSample(
      capturedAt: capturedAt,
      source: source,
      ocrText: redactSensitiveText(ocrText),
      itemCount: itemCount,
      usedAi: usedAi,
      diagnostic: redactSensitiveText(diagnostic),
      emptyReason:
          emptyReason == null ? null : redactSensitiveText(emptyReason!),
      parsedSummary: redactSensitiveText(parsedSummary),
    );
  }

  Map<String, dynamic> toJson() => {
        'capturedAt': capturedAt.toUtc().toIso8601String(),
        'source': source,
        'ocrText': ocrText,
        'itemCount': itemCount,
        'usedAi': usedAi,
        'diagnostic': diagnostic,
        if (emptyReason != null && emptyReason!.isNotEmpty)
          'emptyReason': emptyReason,
        'parsedSummary': parsedSummary,
      };

  factory ScreenshotDebugSample.fromJson(Map<String, dynamic> json) {
    return ScreenshotDebugSample(
      capturedAt:
          DateTime.tryParse((json['capturedAt'] as String?) ?? '')?.toLocal() ??
              DateTime.now(),
      source: (json['source'] as String?) ?? 'ios_screenshot',
      ocrText: (json['ocrText'] as String?) ?? '',
      itemCount: (json['itemCount'] as num?)?.toInt() ?? 0,
      usedAi: (json['usedAi'] as bool?) ?? false,
      diagnostic: (json['diagnostic'] as String?) ?? '',
      emptyReason: json['emptyReason'] as String?,
      parsedSummary: (json['parsedSummary'] as String?) ?? '',
    );
  }
}
