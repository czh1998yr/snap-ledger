import '../models/ledger_models.dart';
import 'chinese_ledger_lexicon.dart';
import 'transaction_deduplicator.dart';

/// 离线中文账单/支付截屏/银行短信解析引擎。
/// 规则设计与 iOS 原生 Swift 版本保持一致，用于无网络或未启用 AI 时的兜底解析。
class LocalPaymentParser {
  const LocalPaymentParser();

  static const Map<String, List<String>> _categoryKeywords =
      ChineseLedgerLexicon.categoryKeywords;

  static const List<String> _noiseAmountContexts = [
    '余额',
    '可用额度',
    '剩余额度',
    '尾号',
    '卡号',
    '优惠',
    '共减',
    '总优惠',
    '已优惠',
    '立减',
    '满减',
    '省了',
    '已省',
    '红包抵扣',
    '红包/抵用券',
    '抵用券',
    '代金券',
    '积分',
    '返现',
    '评价得',
    '原价',
    '打包费',
    '配送费',
    '运费',
    '成长值',
    '京豆',
    '淘金币',
    '可抵',
    '抵扣',
    '券后',
    '预估',
    '总预估',
    '最高抵',
    '无门槛',
    '送您',
    '优惠券',
    '话费券',
    '小计',
    '商品总价',
    '笔共',
  ];

  static const List<String> _merchantNoisePhrases = [
    '微信支付',
    '微信支付凭证',
    '支付成功',
    '付款成功',
    '交易成功',
    '已完成',
    '支付金额',
    '付款金额',
    '实付金额',
    '实付款',
    '应付金额',
    '订单金额',
    '交易金额',
    '消费金额',
    '收款金额',
    '总实付',
    '总预估',
    '预估费用',
    '实际费用',
    '一口价',
    '费用说明',
    '费用明细',
    '账单信息',
    '行程信息',
    '行程已结束',
    '行程费用无异常',
    '车费卫士',
    '服务内容',
    '服务单号',
    '计入按时支付记录',
    '先乘车后付款',
    '管理扣费服务',
    '查看商家订单',
    '查看计价规则',
    '在此商户的服务记录',
    '开始时间',
    '结束时间',
    '安心权益',
    '食无忧',
    '去申请',
    '查看全部',
    '未添加开票信息',
    '收货信息',
    '尽快送达',
    '已收齐',
    '活动收款',
    '收款中',
    '呼叫返程',
    '开发票',
    '联系客服',
    '发红包',
    '收下',
    '匿名',
    '很糟糕',
    '一般般',
    '太赞了',
    '已支付',
    '已签收',
    '已消费',
    '订单已送达',
    '包裹已送达',
    '本单已提前',
    '您的订单已签收',
    '卖家已发货',
    '完成',
    '查看详情',
    '查看账单',
    '付款方式',
    '支付方式',
    '商品说明',
    '商品费用',
    '商品总价',
    '商品快照',
    '价格明细',
    '订单详情',
    '订单信息',
    '预订信息',
    '退款规则',
    '到店须知',
    '服务保障',
    '专属权益',
    '购后小助手',
    '全部订单',
    '收款方',
    '商户名称',
    '商家',
    '全部账单',
    '账单详情',
    '交易详情',
    '交易服务',
    '主页',
    '留言',
    '转账单号',
    '发起群收款',
    '本服务由财付通提供',
    '对订单有疑问',
    '当前状态',
    '商品',
    '商户全称',
    '收款方全称',
    '收单机构',
    '支付时间',
    '付款时间',
    '交易时间',
    '消费时间',
    '扣款时间',
    '创建时间',
    '下单时间',
    '送达时间',
    '转账时间',
    '收款时间',
    '退款时间',
    '交易单号',
    '商户单号',
    '订单号',
    '订单编号',
    '交易快照',
    '配送方式',
    '配送骑士',
    '收货地址',
    '包裹详细位置',
    '发票',
    '账单分类',
    '账单服务',
    '账单管理',
    '对此订单有疑问',
    '已全额退款',
    '已部分退款',
    '已退款',
    '对方已收钱',
    '对方已收款',
    '已收款',
    '已被接收',
    '已接收',
    '转账',
    '微信红包',
    '红包',
    '可按住 转文字',
    '按住 说话',
    '通话时长',
    '已存入零钱',
    '收款到账',
    '收款成功',
    '微信收款助手',
    '二维码收款',
    '收钱码收款',
    '交易关闭',
    '标签和备注',
    '收款方备注',
    '转账说明',
    '查看往来记录',
    '返回商家',
    '联系商家',
    '申请售后',
    '申请退款',
    '申请开票',
    '确认收货',
    '查看物流',
    '再买一单',
    '再来一单',
    '再次购买',
    '再次预订',
    '再次拼单',
    '闲鱼转卖',
    '加入购物车',
    '加购物车',
    '分享商品',
    '送朋友',
    '卖了换钱',
    '打赏骑手',
    '进店',
    '进店逛逛',
    '查看代收照',
    '免费上门退换',
    '7天无理由退货',
    '7天无理由退换',
    '15天价保',
    '先用后付',
    '安心闪购',
    '号码保护',
    '更多信息',
    '全部订单信息',
    '实付款',
    '实付',
    '实际付款',
    '实付价',
    '合计',
    '总价',
    '打包费',
    '配送费',
    '返代金券',
    '店铺优惠',
    '平台优惠',
    '折扣商品',
    '满减活动',
    '红包/抵用券',
    '优惠',
    '立减',
    '零钱',
    '零钱通',
    '花呗',
    '余额宝',
    '支付宝',
    '亲情卡',
    '微信',
    '轻点背面',
    '轻点两下',
    '轻点三下',
    '快捷指令',
    '辅助触控',
    '屏幕录制',
    '正在录屏',
    '正在运行',
    '运行中',
    '自动化',
    '海先生记账本',
    '海先生截屏记账',
    '海先生记账',
    '截屏识别记账',
    '通知识别记账',
    '剪贴板识别记账',
    '快速记一笔',
    '一句话记账',
    'HaiLedger',
    'SnapLedger',
    'Back Tap',
    'Shortcuts',
    '中国移动',
    '中国联通',
    '中国电信',
    '5G',
    '4G',
  ];

  static const List<String> _strongTimeLabels = [
    '支付时间',
    '付款时间',
    '交易时间',
    '消费时间',
    '扣款时间',
    '转账时间',
    '收款时间',
    '退款时间',
    '入账时间',
    '成交时间',
    '记账时间',
    '账单时间',
    '交易日期',
    '消费日期',
    '支付日期',
    '付款日期',
    '结束时间',
  ];

  static const List<String> _mediumTimeLabels = [
    '创建时间',
    '下单时间',
    '发起时间',
    '提交时间',
    '订单时间',
    '时间',
    '日期',
  ];

  static const List<String> _noiseTimeLabels = [
    '有效期',
    '到期',
    '还款日',
    '账单日',
    '截止',
    '预计',
    '送达',
    '发货',
    '收货',
    '签收',
    '出票',
    '入住',
    '离店',
    '出发',
    '到达',
    '起飞',
    '降落',
    '乘车时间',
    '发车时间',
    '上映',
    '开场',
    '预约',
    '保质期',
    '生产日期',
    '生日',
    '出生',
    '前完好可享',
    '完好可享',
    '营业中',
    '营业时间',
    '自动确认收货',
    '价保',
    '距您',
  ];

  ParsedPayment parse(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    bool preferAccountPaymentMethod = true,
  }) {
    final now = referenceNow ?? DateTime.now();
    final fullNormalized = _normalizeText(rawText);
    if (isOwnAppScreen(fullNormalized)) {
      final fallbackCat = categories.where((c) => c.id == 'other').firstOrNull ??
          categories.first;
      return ParsedPayment(
        amount: null,
        type: TransactionType.expense,
        merchant: '日常消费',
        paymentMethod: '其他支付',
        suggestedCategoryId: fallbackCat.id,
        suggestedCategoryName: fallbackCat.name,
        transactionTime: null,
        note: '',
        usedAi: false,
        diagnostic: '检测到海先生记账本自身界面，已自动忽略',
      );
    }

    final rawLines = fullNormalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final overlayCleaned = stripSystemOverlayLines(rawLines);
    final sanitizedFull = overlayCleaned.join('\n');

    // 0.1 支付宝/微信泛化无商户推送通知（如「你有一笔11.40元的支出，点击领6元话费券。」）：
    // 先剥离营销尾缀，避免「话费券」误归居家水电或把整句文案写入商户记忆。
    final genericPush = _tryParseGenericPushNotification(
      sanitizedFull,
      categories: categories,
      sourceAppHint: sourceAppHint,
      now: now,
    );
    if (genericPush != null) {
      return genericPush;
    }

    final adCleanedLines = stripAdAndPromoLines(overlayCleaned);
    final isolatedSms = _isolateLatestBankSmsLines(adCleanedLines);
    final lines = isolatedSms ?? adCleanedLines;
    final normalized = lines.join('\n');
    final noteSourceFull = isolatedSms != null ? normalized : sanitizedFull;

    // 0.2 微信「群收款」识别：先检查群聊中多笔/单笔「你支付了XX元」卡片，再走详情页三态机（发起人收款 vs 参与人已付 vs 参与人未付）。
    final chatGroupSplits = extractChatGroupSplitPayments(
      sanitizedFull,
      categories: categories,
      referenceNow: now,
      merchantRules: merchantRules,
    );
    if (chatGroupSplits.isNotEmpty) {
      return chatGroupSplits.last;
    }

    final groupSplit = _tryParseWeChatGroupSplit(
      normalized,
      lines,
      categories: categories,
      now: now,
    );
    if (groupSplit != null) {
      return groupSplit;
    }

    // 聊天转账/收款截图：严格按「要我收了才算」提取已确认收款气泡；若全屏仅为未收款/别人之间的转账，返回无金额避免误记。
    if (isChatTransferScreen(normalized)) {
      final chatReceives = extractConfirmedChatReceives(
        sanitizedFull,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod,
      );
      if (chatReceives.isNotEmpty) {
        return chatReceives.last;
      }
      if (!_hasOutgoingTransferCue(normalized)) {
        final method = _detectPaymentMethod(
          normalized,
          lines,
          sourceAppHint,
          preferAccount: preferAccountPaymentMethod,
        );
        final fallbackCat = categories
                .where((c) => c.id == 'refund')
                .firstOrNull ??
            categories
                .where((c) => c.type == TransactionType.income)
                .firstOrNull ??
            categories.first;
        return ParsedPayment(
          amount: null,
          type: TransactionType.income,
          merchant: _extractChatCounterpartyName(lines) ?? '待确认收款',
          paymentMethod: method,
          suggestedCategoryId: fallbackCat.id,
          suggestedCategoryName: fallbackCat.name,
          transactionTime: null,
          note: '',
          usedAi: false,
          diagnostic: '检测到未确认收款的转账气泡（仅记录你已收款的项）',
        );
      }
    }

    final type = _detectType(normalized);
    final paymentMethod = _detectPaymentMethod(
      normalized,
      lines,
      sourceAppHint,
      preferAccount: preferAccountPaymentMethod,
    );
    final amount = _extractAmount(normalized, lines);
    final merchant = _extractMerchant(
      normalized,
      lines,
      paymentMethod,
      type: type,
    );
    final transactionTime = isChatTransferScreen(normalized)
        ? _extractChatTransferTime(lines, now)
        : _extractTransactionTime(lines, now);
    final note = _buildAutoNote(
      fullText: noteSourceFull,
      cleanedText: normalized,
      sourceAppHint: sourceAppHint,
      paymentMethod: paymentMethod,
    );
    final category = _inferCategory(
      merchant: merchant,
      text: '$merchant ${sourceAppHint ?? ''} $normalized',
      type: type,
      categories: categories,
      merchantRules: merchantRules,
    );

    return ParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: paymentMethod,
      suggestedCategoryId: category.id,
      suggestedCategoryName: category.name,
      transactionTime: transactionTime,
      note: note,
      usedAi: false,
      diagnostic: amount == null
          ? '本地规则未提取到明确金额，请确认或补充'
          : '本地规则解析完成',
    );
  }

  /// 判断截屏是否为「海先生记账本」自身 App 界面（避免误触轻点背面把本 App 界面文字当外部账单解析）。
  /// 注意：仅当出现本 App 专属界面特征组合时返回 true，绝不误伤顶部仅带「轻点背面 / 海先生截屏记账」灵动岛横幅的真实账单截图。
  bool isOwnAppScreen(String rawText) {
    final text = _normalizeText(rawText);
    if (text.isEmpty) return false;
    const ownUiMarkers = [
      'iOS 快捷记账工坊',
      'AI 识文灵犀',
      'AI 账单助手',
      'AI 识账助手',
      'WebDAV 云端同步',
      '熟客自动归类',
      '消费用途分类',
      '支付途径管理',
      '海图 · 消费总览',
      '一键导入「海先生截屏记账」',
      '配置迁移（WebDAV & AI）',
      '落墨记一笔',
      '跨包名通用协议',
      '相册批量截屏识账',
      '标准 CSV / 截屏',
    ];
    var hits = 0;
    for (final marker in ownUiMarkers) {
      if (text.contains(marker)) hits++;
      if (hits >= 2) return true;
    }
    if (text.contains('流水') && text.contains('海图') && text.contains('器用')) {
      return true;
    }
    return false;
  }

  /// 剔除 iOS 轻点背面 / 灵动岛快捷指令横幅 / 本 App 上一次记账回执弹窗残留在截屏里的系统覆盖文字。
  List<String> stripSystemOverlayLines(List<String> lines) {
    final pureOverlayRegex = RegExp(
      r'^(?:轻点背面|轻点两下|轻点三下|Back\s*Tap|快捷指令|Shortcuts|辅助触控|屏幕录制|正在录屏|海先生记账本|海先生截屏记账|海先生记账|HaiLedger|SnapLedger|截屏识别记账|通知识别记账|剪贴板识别记账|快速记一笔|一句话记账|正在运行(?:你的快捷指令)?|运行中|自动化)(?:[\s·•:：\-|]+(?:轻点背面|轻点两下|轻点三下|Back\s*Tap|快捷指令|Shortcuts|辅助触控|海先生记账本|海先生截屏记账|海先生记账|HaiLedger|SnapLedger|截屏识别记账|通知识别记账|剪贴板识别记账|快速记一笔|一句话记账|正在运行(?:你的快捷指令)?|运行中|完成|取消|停止))*$',
      caseSensitive: false,
    );
    final ownToastRegex = RegExp(
      r'^(?:已记账|已熟客直记|已自动记账|已批量入账|识别到支出|识别到收入|识别到已收款|识别到账单列表|AI\s*识别到|剪贴板识别到|检测到疑似重复账单|检测到未确认收款的转账|当前画面不像支付账单|当前画面为海先生记账本|未自动识别到金额)(?:[:：\s].*)?$',
      caseSensitive: false,
    );
    final mergedBannerRegex = RegExp(
      r'(?:轻点背面|海先生截屏记账|海先生记账本|截屏识别记账|正在运行你的快捷指令|HaiLedger|SnapLedger)',
      caseSensitive: false,
    );

    final kept = <String>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (pureOverlayRegex.hasMatch(line)) continue;
      if (ownToastRegex.hasMatch(line)) continue;
      // 若灵动岛横幅与顶部状态栏时钟/电量拼在同一行（不含金额或收款主体），整行剔除
      if (line.length <= 30 &&
          mergedBannerRegex.hasMatch(line) &&
          !line.contains('¥') &&
          !line.contains('￥') &&
          !line.contains('实付') &&
          !line.contains('来自')) {
        continue;
      }
      kept.add(line);
    }
    return kept;
  }

  /// 对 OCR 原文做归一化并剔除 iOS 轻点背面 / 本 App 横幅噪声（同时供本地规则与 AI 使用）。
  String sanitizeOcrText(String rawText) {
    final normalized = _normalizeText(rawText);
    if (normalized.isEmpty) return '';
    final lines = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return stripSystemOverlayLines(lines).join('\n');
  }

  /// 剥离推送通知末尾常见的营销导流文案（如「，点击领6元话费券。」「，笔笔返现」），避免污染商户与分类。
  String stripNotificationPromoSuffix(String text) {
    return text
        .replaceAll(
          RegExp(
            r'[，,。!！\s]*(?:点击|立即)?领(?:取)?\s*\d*(?:\.\d+)?\s*元?(?:话费|红包|立减|优惠|打车|外卖|现金|会员)?券[^\n]*',
          ),
          '',
        )
        .replaceAll(
          RegExp(r'[，,。!！\s]*(?:点击查看详情|点击查看|笔笔返现|抽免单|领红包|去领取)[^\n]*'),
          '',
        )
        .trim();
  }

  /// 是否属于「无商户名的泛化支付通知」（如支付宝「你有一笔11.40元的支出，点击领6元话费券。」）。
  bool isGenericMerchantlessNotification(String rawText) {
    final cleaned = stripNotificationPromoSuffix(_normalizeText(rawText));
    return RegExp(
      r'^(?:【?(?:支付宝|微信支付|微信|云闪付)】?\s*[:：]?\s*)?你有一笔\s*[¥￥]?\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?\s*元的\s*(?:支出|消费|扣款|付款|收入|收款|入账|退款)[。!！\s]*$',
    ).hasMatch(cleaned);
  }

  ParsedPayment? _tryParseGenericPushNotification(
    String sanitizedFull, {
    required List<ExpenseCategory> categories,
    required String? sourceAppHint,
    required DateTime now,
  }) {
    final cleaned = stripNotificationPromoSuffix(sanitizedFull);
    final match = RegExp(
      r'^(?:【?(支付宝|微信支付|微信|云闪付)】?\s*[:：]?\s*)?你有一笔\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)\s*元的\s*(支出|消费|扣款|付款|收入|收款|入账|退款)[。!！\s]*$',
    ).firstMatch(cleaned);
    if (match == null) return null;

    final amount = _parseNumber(match.group(2));
    if (!_isValidAmount(amount)) return null;

    final verb = match.group(3)!;
    final isIncome = RegExp(r'收入|收款|入账|退款').hasMatch(verb);
    final type = isIncome ? TransactionType.income : TransactionType.expense;

    final prefixApp = match.group(1);
    final hint = _normalizeSourceAppHint(sourceAppHint);
    String method;
    if (prefixApp != null && prefixApp.isNotEmpty) {
      method = prefixApp == '微信' ? '微信支付' : prefixApp;
    } else if (hint.contains('微信')) {
      method = '微信支付';
    } else if (hint.contains('支付宝')) {
      method = '支付宝';
    } else if (hint.contains('云闪付')) {
      method = '云闪付';
    } else {
      // 「你有一笔XX元的支出，点击领X元话费券。」是支付宝经典泛化推送模板
      method = '支付宝';
    }

    final merchant = isIncome ? '$method收款' : '$method消费';
    final cat = isIncome
        ? (categories.where((c) => c.id == 'refund').firstOrNull ??
            categories.where((c) => c.type == TransactionType.income).firstOrNull ??
            categories.first)
        : (categories.where((c) => c.id == 'other').firstOrNull ??
            categories.where((c) => c.type == TransactionType.expense).lastOrNull ??
            categories.first);

    return ParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: method,
      suggestedCategoryId: cat.id,
      suggestedCategoryName: cat.name,
      transactionTime: null,
      note: '',
      usedAi: false,
      diagnostic: '泛化支付通知（已剥离营销尾缀，后续截屏可自动合并补全商户）',
    );
  }

  /// 从微信群聊截图中提取所有「我方已支付」的群收款卡片记录（支持单笔与同屏多笔批量拆解）：
  /// - 仅提取明确带「你支付了XX元 / 你已支付XX元 / 我支付了XX元」的卡片，自动忽略标题总额（如「2笔共68.45元」）、
  ///   未付提示（「群收款，你需支付，可在手机上查看」）、发起人占位（「[你发起一笔群收款，可在手机上查看]」）与他人付款系统提示；
  /// - 跳过单笔「群收款详情页」（含「均摊为 / 已收到¥ / 需收¥ / 人已支付 / 付款详情」），交由 `_tryParseWeChatGroupSplit` 专属三态机处理。
  List<ParsedPayment> extractChatGroupSplitPayments(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
  }) {
    final now = referenceNow ?? DateTime.now();
    if (isOwnAppScreen(rawText)) return const [];
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty) return const [];

    final cleanedButton = normalized.replaceAll('发起群收款', '');
    final hasGroupSplitCue = cleanedButton.contains('群收款') ||
        (cleanedButton.contains('活动收款') &&
            RegExp(r'(?:你|我|本人)(?:已)?支付(?:了)?\s*[¥￥]?\s*\d')
                .hasMatch(cleanedButton));
    if (!hasGroupSplitCue) return const [];

    // 排除详情页（发起人收款详情 / 均摊明细详情），保留给三态机处理
    if (RegExp(
      r'已收到\s*[¥￥]?\s*\d|收到的钱将存入零钱|需收\s*[¥￥]?\s*\d|停止收款|发送提醒|\d+\s*人已支付|均摊为|付款详情',
    ).hasMatch(cleanedButton)) {
      return const [];
    }

    final lines = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length < 2) return const [];

    final header = _extractChatHeader(lines);
    final minTimeLineIdx = header != null ? header.index + 1 : 2;
    final minSenderFloor =
        (header != null && header.isGroup) ? header.index + 1 : 0;

    final paidBubbleRegex = RegExp(
      r'(?:你|我|本人)(?:已)?支付(?:了)?\s*[:：]?\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)\s*元?',
    );
    final tipInitiatorRegex = RegExp(
      r'(?:你|我)支付了([^\n]{1,20}?)发起的群收款',
    );
    final bubbleStopRegex = RegExp(
      r'^(?:群收款|转账|微信红包|QQ红包|已被接收|已收款|已收钱|请收款)$|发起的群收款|可在手机上查看|拍了拍|撤回了一条消息',
    );
    final iconNoiseRegex = RegExp(r'^[✓✔√✅☑○◯●•·vVoO0<>‹›\s]{1,2}$');

    String? cleanInitiatorName(String raw) {
      final s = raw
          .replaceAll(RegExp(r'^[✓✔√✅☑○◯●•·\[\]【】\s]+|[✓✔√✅☑○◯●•·\[\]【】\s]+$'), '')
          .trim();
      if (s.length < 2 || s.length > 20) return null;
      if (RegExp(r'^\d+$').hasMatch(s)) return null;
      if (RegExp(r'群收款|活动收款|笔共|共\s*[¥￥]?\s*\d|[¥￥]|元|需支付|发起一笔|拍了拍|查看')
          .hasMatch(s)) {
        return null;
      }
      if (_merchantNoisePhrases.any((n) => n == s)) return null;
      return s;
    }

    final results = <ParsedPayment>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (RegExp(r'你需支付|待你支付|待我支付|需支付|待支付|未支付').hasMatch(line)) {
        continue;
      }
      final match = paidBubbleRegex.firstMatch(line);
      if (match == null) continue;
      final amount = _parseNumber(match.group(1));
      if (!_isValidAmount(amount)) continue;

      final winStart = (i - 3).clamp(0, lines.length);
      final winEnd = (i + 4).clamp(0, lines.length);
      final localWindow = lines.sublist(winStart, winEnd).join('\n');
      final hasLocalCue = RegExp(r'群收款|活动收款|笔共|均摊|AA', caseSensitive: false)
              .hasMatch(localWindow) ||
          RegExp(r'^(?:[✓✔√✅☑○◯●•·]\s*)?你(?:已)?支付(?:了)?').hasMatch(line);
      if (!hasLocalCue) continue;

      String? initiator;
      String? cardTitle;

      // 若 OCR 把标题和「你支付了XX元」拼在同一行，先提取前置标题
      final beforePaid = line
          .substring(0, match.start)
          .replaceAll(RegExp(r'^[✓✔√✅☑○◯●•·\s]+|[✓✔√✅☑○◯●•·\s]+$'), '')
          .trim();
      if (beforePaid.length >= 2) {
        cardTitle = beforePaid;
      }

      // 向下最多查 3 行，捕获系统提示「你支付了XXX发起的群收款」（遇到下一条已付气泡即止）
      final downEnd = (i + 3).clamp(0, lines.length - 1);
      for (var j = i + 1; j <= downEnd; j++) {
        final nextLine = lines[j];
        if (paidBubbleRegex.hasMatch(nextLine)) break;
        final tipMatch = tipInitiatorRegex.firstMatch(nextLine);
        if (tipMatch != null) {
          initiator = cleanInitiatorName(tipMatch.group(1)!);
          break;
        }
        if (nextLine.contains('可在手机上查看')) break;
      }

      // 向上最多查 4 行（不越过群聊标题、时间分隔行或上一个气泡边界），依次识别卡片标题与发送人昵称
      final upFloor = (i - 4) < minSenderFloor ? minSenderFloor : (i - 4);
      final aboveCands = <String>[];
      for (var k = i - 1; k >= upFloor; k--) {
        final prev = lines[k];
        if (paidBubbleRegex.hasMatch(prev) ||
            bubbleStopRegex.hasMatch(prev) ||
            _isChatTimeDivider(prev)) {
          break;
        }
        if (iconNoiseRegex.hasMatch(prev)) continue;
        final stripped = prev
            .replaceAll(RegExp(r'^[✓✔√✅☑○◯●•·\s]+'), '')
            .trim();
        if (stripped.isEmpty) continue;
        aboveCands.add(stripped);
        if (aboveCands.length >= 2) break;
      }

      if (aboveCands.isNotEmpty) {
        final nearest = aboveCands[0];
        final nearestLooksTitle = nearest == '活动收款' ||
            RegExp(r'笔共|共\s*[¥￥]?\s*\d|\d+(?:\.\d+)?\s*元|[:：…\.]|AA',
                    caseSensitive: false)
                .hasMatch(nearest);
        if (cardTitle == null && (nearestLooksTitle || aboveCands.length >= 2)) {
          cardTitle = nearest;
        } else {
          initiator ??= cleanInitiatorName(nearest);
        }
        if (aboveCands.length >= 2) {
          initiator ??= cleanInitiatorName(aboveCands[1]);
        }
      }

      final cleanTitle = (cardTitle ?? '').trim();
      final isGenericTitle = cleanTitle.isEmpty || cleanTitle == '活动收款';
      final titleHasAmount =
          RegExp(r'笔共|共\s*[¥￥]?\s*\d|\d+(?:\.\d+)?\s*元|[¥￥]')
              .hasMatch(cleanTitle);

      final String merchant;
      if (initiator != null && initiator.isNotEmpty) {
        merchant = '$initiator群收款';
      } else if (!isGenericTitle && !titleHasAmount && cleanTitle.length <= 16) {
        merchant = '群收款·$cleanTitle';
      } else {
        merchant = '微信群收款';
      }

      final note = !isGenericTitle ? '群收款 · $cleanTitle' : '参与群收款';
      final txTime = _extractChatTimeAbove(lines, i, minTimeLineIdx, now);
      final cat = _inferCategory(
        merchant: merchant,
        text: '$merchant $cleanTitle',
        type: TransactionType.expense,
        categories: categories,
        merchantRules: merchantRules,
      );

      results.add(
        ParsedPayment(
          amount: amount,
          type: TransactionType.expense,
          merchant: merchant,
          paymentMethod: '微信支付',
          suggestedCategoryId: cat.id,
          suggestedCategoryName: cat.name,
          transactionTime: txTime,
          note: note,
          usedAi: false,
          diagnostic: '微信群聊群收款（参与人已付）识别完成',
        ),
      );
    }

    return results;
  }

  /// 是否为仅含「待支付/未付款/发起占位」群收款、且无任何我方已付或实收金额的画面。
  bool isUnpaidGroupSplitOnly(String rawText) {
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty) return false;
    final cleanedButton = normalized.replaceAll('发起群收款', '');
    if (!cleanedButton.contains('群收款')) return false;
    if (extractChatGroupSplitPayments(rawText).isNotEmpty) return false;
    if (RegExp(
      r'已收到\s*[¥￥]?\s*\d|收到的钱将存入零钱|需收\s*[¥￥]?\s*\d|停止收款|发送提醒|已收齐|(?:你|我|本人)(?:已)?支付(?:了)?\s*[:：]?\s*[¥￥]?\s*\d|付款详情',
    ).hasMatch(cleanedButton)) {
      return false;
    }
    return RegExp(r'立即支付|去支付|待你支付|待我支付|你需支付|需支付|待支付|你发起一笔群收款')
        .hasMatch(cleanedButton);
  }

  /// 微信「群收款」三态识别：
  /// 1. 发起人收款（含「已收到¥XX / 收到的钱将存入零钱 / 需收¥XX / 停止收款 / 发送提醒」且无「你已支付/我已支付/立即支付」）→ income，金额只取「已收到」；
  /// 2. 参与人已付（含「你已支付 / 你支付了 / 我已支付 / 付款详情」且无发起人独占特征）→ expense，取本人支付份额；
  /// 3. 参与人待支付（含「立即支付 / 去支付 / 待你支付 / 你需支付」且无已付/已收特征）→ 返回无金额避免误记。
  ParsedPayment? _tryParseWeChatGroupSplit(
    String normalized,
    List<String> lines, {
    required List<ExpenseCategory> categories,
    required DateTime now,
  }) {
    final cleanedButton = normalized.replaceAll('发起群收款', '');
    if (!cleanedButton.contains('群收款')) return null;

    final hasParticipantPaid = RegExp(
      r'(?:你|我|本人)(?:已)?支付(?:了)?\s*[:：]?\s*[¥￥]?\s*\d|你已支付|我已支付|本人已支付|付款详情',
    ).hasMatch(cleanedButton);
    final hasParticipantUnpaid = RegExp(
      r'立即支付|去支付|待你支付|待我支付|你需支付|需支付|待支付|你发起一笔群收款',
    ).hasMatch(cleanedButton);
    final receivedMatch = RegExp(
      r'已收到\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)',
    ).firstMatch(cleanedButton);
    final hasOrganizerExclusive = receivedMatch != null ||
        RegExp(r'收到的钱将存入零钱|需收\s*[¥￥]?\s*\d|停止收款|发送提醒')
            .hasMatch(cleanedButton);

    final paidPeopleMatch = RegExp(r'(\d+)\s*人已支付').firstMatch(cleanedButton);
    final paidPeople = paidPeopleMatch?.group(1);
    final titleMatch =
        RegExp(r'([^\n]{1,16})发起的群收款').firstMatch(cleanedButton);

    // 尝试提取群收款活动主题（如「活动收款」「聚餐AA」）
    String? topic;
    for (final line in lines) {
      if (line.contains('发起的群收款') ||
          line.contains('共¥') ||
          line.contains('均摊') ||
          line.contains('需收') ||
          line.contains('已收齐') ||
          line.contains('收款中') ||
          line.contains('已收到') ||
          line.contains('人已支付') ||
          line.contains('已支付') ||
          line.contains('存入零钱') ||
          line.contains('立即支付') ||
          _isPureTimeOrDate(line)) {
        continue;
      }
      if (line.length >= 2 &&
          line.length <= 18 &&
          !RegExp(r'[¥￥\d]{3,}').hasMatch(line)) {
        topic = line;
        break;
      }
    }

    // 状态 1：发起人收款（income）
    if (hasOrganizerExclusive && !hasParticipantPaid && !hasParticipantUnpaid) {
      final receivedAmt = _parseNumber(receivedMatch?.group(1));
      final cat = categories.where((c) => c.id == 'refund').firstOrNull ??
          categories
              .where((c) => c.type == TransactionType.income)
              .firstOrNull ??
          categories.first;
      final isOngoing = cleanedButton.contains('收款中') &&
          !cleanedButton.contains('已收齐');
      final merchant = (topic != null && topic != '活动收款')
          ? '群收款·$topic'
          : (paidPeople != null ? '群收款($paidPeople人)' : '微信群收款');
      final note = isOngoing
          ? '进行中累计已收（收齐前勿重复记账）'
          : (paidPeople != null ? '群收款 · $paidPeople人已付' : '群收款已收齐');
      return ParsedPayment(
        amount: _isValidAmount(receivedAmt) ? receivedAmt : null,
        type: TransactionType.income,
        merchant: merchant,
        paymentMethod: '微信支付',
        suggestedCategoryId: cat.id,
        suggestedCategoryName: cat.name,
        transactionTime: _extractTransactionTime(lines, now),
        note: note,
        usedAi: false,
        diagnostic: _isValidAmount(receivedAmt)
            ? '微信群收款（发起人实收）识别完成'
            : '检测到发起的群收款，但尚未收到款项',
      );
    }

    // 状态 2：参与人未支付 → 拦截不入账
    if (hasParticipantUnpaid && !hasParticipantPaid && !hasOrganizerExclusive) {
      final cat = categories.where((c) => c.id == 'social').firstOrNull ??
          categories.where((c) => c.id == 'other').firstOrNull ??
          categories.first;
      return ParsedPayment(
        amount: null,
        type: TransactionType.expense,
        merchant: titleMatch != null
            ? '${titleMatch.group(1)!.trim()}群收款'
            : '微信群收款',
        paymentMethod: '微信支付',
        suggestedCategoryId: cat.id,
        suggestedCategoryName: cat.name,
        transactionTime: null,
        note: '',
        usedAi: false,
        diagnostic: '检测到待支付的群收款，付款后再记账',
      );
    }

    // 状态 3：参与人已支付（expense）
    if (hasParticipantPaid && !hasOrganizerExclusive) {
      final ownMatch = RegExp(
        r'(?:(?:你|我|本人)(?:已)?支付(?:了)?|应付|实付|金额)\s*[:：]?\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)',
      ).firstMatch(cleanedButton);
      final strippedTotal = cleanedButton.replaceAll(
        RegExp(r'(?:\d+笔)?共\s*[¥￥]?\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?\s*元?'),
        '',
      );
      final amt = _parseNumber(ownMatch?.group(1)) ??
          _extractAmount(strippedTotal, strippedTotal.split('\n'));
      final merchant = titleMatch != null
          ? '${titleMatch.group(1)!.trim()}群收款'
          : (topic != null ? '群收款·$topic' : '微信群收款');
      final cat = _inferCategory(
        merchant: merchant,
        text: '$merchant ${topic ?? ''}',
        type: TransactionType.expense,
        categories: categories,
      );
      return ParsedPayment(
        amount: _isValidAmount(amt) ? amt : null,
        type: TransactionType.expense,
        merchant: merchant,
        paymentMethod: '微信支付',
        suggestedCategoryId: cat.id,
        suggestedCategoryName: cat.name,
        transactionTime: _extractTransactionTime(lines, now),
        note: '参与群收款',
        usedAi: false,
        diagnostic: '微信群收款（参与人支付）识别完成',
      );
    }

    return null;
  }

  /// 裁掉电商订单页顶部淘金币广告架、底部推荐/权益及打车页优惠券与地图 POI 噪声，避免污染金额、商户与分类。
  List<String> stripAdAndPromoLines(List<String> lines) {
    final cutoffRegex = RegExp(
      r'^(?:猜你喜欢|为你推荐|更多推荐|相关推荐|拼单已同步到拼小圈|试试\s*上传账单截图|专属权益|安心权益|评价晒单|评价返现|行程信息)$',
    );
    final actionBarCutoff = RegExp(
      r'^(?:更多\s+)?(?:加入购物车|申请售后|查看物流).*(?:确认收货|再次购买|评价)',
    );
    final inlinePromoRegex = RegExp(
      r'评价得\s*[\d.]+\s*元|微信打款|可领星礼|先用后付(?:订单|额外)送\d+淘金币|回头客超|近\d+天\d+|月销超\d+|已售\d+\+|新品上架\d+天|'
      r'淘金币限时领取|^\d+\s*币$|可抵\s*[\d.]+\s*元|后失效$|送您\d+张优惠券|无门槛立减|最高抵\s*\d+\s*元|'
      r'超\d+分钟免单|食无忧|您对我的服务满意吗|去污不留印|机洗手洗|3项服务保障中|呼叫返程',
    );
    final kept = <String>[];
    for (final line in lines) {
      if (kept.length >= 4 &&
          (cutoffRegex.hasMatch(line) || actionBarCutoff.hasMatch(line))) {
        break;
      }
      if (inlinePromoRegex.hasMatch(line)) {
        continue;
      }
      kept.add(line);
    }
    return kept.isEmpty ? lines : kept;
  }

  String _normalizeSourceAppHint(String? sourceAppHint) {
    final raw = sourceAppHint?.trim() ?? '';
    if (raw.isEmpty) return '';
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
    if (ignoredHints.contains(raw)) return '';
    return switch (raw.toLowerCase()) {
      'wechat' || 'weixin' => '微信',
      'alipay' => '支付宝',
      'taobao' => '淘宝',
      'tmall' => '天猫',
      'jd' || 'jingdong' => '京东',
      'meituan' => '美团',
      'pinduoduo' || 'pdd' => '拼多多',
      'douyin' || 'tiktok' => '抖音',
      'eleme' || 'ele.me' => '饿了么',
      'xiaohongshu' || 'rednote' => '小红书',
      'dewu' || 'poizon' => '得物',
      'wallet' || 'apple pay' || 'apple wallet' => 'Apple Pay',
      'qq' => 'QQ钱包',
      'unionpay' => '云闪付',
      'didi' => '滴滴',
      'ctrip' || 'trip' => '携程',
      '浦大喜奔' => '浦发银行',
      _ => raw,
    };
  }

  String? _inferSourcePlatform(String text, String? sourceAppHint) {
    final hint = _normalizeSourceAppHint(sourceAppHint);
    if (hint.isNotEmpty) return hint;
    if (RegExp(r'京东自营|京豆|白条账单|京东白条|京东支付|京东商城|京东到家').hasMatch(text)) {
      return '京东';
    }
    if (RegExp(r'拼小圈|再次拼单|百亿补贴|拼多多|多多钱包|多多支付').hasMatch(text)) {
      return '拼多多';
    }
    if (RegExp(r'淘金币|88VIP|天猫超市|天猫|淘宝|闲鱼转卖|蜂鸟准时达').hasMatch(text)) return '淘宝';
    if (RegExp(r'闲鱼订单|闲鱼担保|闲鱼交易|闲鱼').hasMatch(text)) return '闲鱼';
    if (RegExp(r'饿了么|拉扎斯|蜂鸟专送').hasMatch(text)) return '饿了么';
    if (RegExp(r'感谢您对美团|安心闪购|美团月付|美团外卖|美团支付|美团钱包|美团团购|美团').hasMatch(text)) {
      return '美团';
    }
    if (RegExp(r'抖音商城|抖音月付|抖音支付|抖音生活服务|抖音').hasMatch(text)) {
      return '抖音';
    }
    if (RegExp(r'小红书商城|小红书').hasMatch(text)) return '小红书';
    if (RegExp(r'得物|先鉴别后发货').hasMatch(text)) return '得物';
    if (RegExp(r'唯品会').hasMatch(text)) return '唯品会';
    if (RegExp(r'携程旅行|携程').hasMatch(text)) return '携程';
    if (RegExp(r'飞猪旅行|飞猪').hasMatch(text)) return '飞猪';
    if (RegExp(r'铁路12306|中铁网络|12306').hasMatch(text)) return '12306';
    if (RegExp(r'滴滴出行|滴滴打车|小桔科技').hasMatch(text)) return '滴滴';
    if (RegExp(r'高德打车|高德地图').hasMatch(text)) return '高德';
    if (RegExp(r'山姆会员商店|山姆').hasMatch(text)) return '山姆';
    if (RegExp(r'盒马鲜生|盒马').hasMatch(text)) return '盒马';
    if (RegExp(r'朴朴超市|朴朴').hasMatch(text)) return '朴朴';
    if (RegExp(r'叮咚买菜').hasMatch(text)) return '叮咚买菜';
    if (RegExp(r'小象超市').hasMatch(text)) return '小象超市';
    if (RegExp(r'猫眼电影|猫眼').hasMatch(text)) return '猫眼';
    if (RegExp(r'淘票票').hasMatch(text)) return '淘票票';
    if (RegExp(r'大麦网|大麦').hasMatch(text)) return '大麦';
    if (RegExp(r'App\s*Store|Apple\s*账单|iCloud\+?', caseSensitive: false)
        .hasMatch(text)) {
      return 'App Store';
    }
    return null;
  }

  String _buildAutoNote({
    required String fullText,
    required String cleanedText,
    required String? sourceAppHint,
    required String paymentMethod,
  }) {
    final parts = <String>[];
    final tail = _extractCardTailNote(cleanedText);
    if (tail.isNotEmpty) parts.add(tail);

    final platform = _inferSourcePlatform(fullText, sourceAppHint);
    const paymentOnlyApps = {
      '微信',
      '微信支付',
      '支付宝',
      'Apple Pay',
      '钱包',
      '云闪付',
    };
    if (platform != null &&
        platform.isNotEmpty &&
        !paymentOnlyApps.contains(platform) &&
        platform != paymentMethod &&
        !paymentMethod.contains(platform)) {
      parts.add('来自$platform');
    }

    if (cleanedText.contains('先用后付')) {
      parts.add('先用后付');
    }
    return parts.join(' · ');
  }

  /// 解析微信/支付宝「账单列表」整屏截图 OCR 文本（一次识别多笔历史流水）。
  /// 当 [includeBankSmsThread] 为 true（如相册批量导入）时，也会将银行短信对话流中的多条历史动账短信逐条拆出。
  /// 若检测不到 >= 2 笔明确账单行，返回空列表（调用方回退单笔解析）。
  List<ParsedPayment> parseBillList(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    bool preferAccountPaymentMethod = true,
    bool includeBankSmsThread = false,
  }) {
    final now = referenceNow ?? DateTime.now();
    if (isOwnAppScreen(rawText)) return const [];
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty) return const [];

    // 优先识别微信群聊中的多笔「群收款」已支付气泡，以及微信/QQ/支付宝单聊或群聊中的多笔「已收款」气泡
    final chatGroupSplits = extractChatGroupSplitPayments(
      normalized,
      categories: categories,
      referenceNow: now,
      merchantRules: merchantRules,
    );
    if (isChatTransferScreen(normalized)) {
      final chatReceives = extractConfirmedChatReceives(
        normalized,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod,
      );
      final combined = <ParsedPayment>[...chatReceives, ...chatGroupSplits];
      if (combined.length >= 2) {
        return combined;
      }
      return const [];
    }
    if (chatGroupSplits.length >= 2) {
      return chatGroupSplits;
    }

    // 明确的“单笔详情页 / 电商订单 / 打车费用 / 群收款”特征：绝不按账单列表多行拆解
    if (RegExp(
      r'交易单号|商户单号|服务单号|订单编号|订单号|当前状态|收单机构|商户全称|收款方全称|账单详情|实付款|总实付|订单已送达|行程已结束|费用说明|车费卫士|群收款|已收齐',
    ).hasMatch(normalized)) {
      return const [];
    }

    final lines = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length < 3) return const [];

    if (includeBankSmsThread) {
      final smsItems = extractBankSmsTransactions(
        normalized,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod,
      );
      if (smsItems.length >= 2) {
        return smsItems;
      }
    }

    // 提取列表顶部的年月锚点（例如「2026年3月」或「2026-03」），用于补全无年份的 MM-dd
    var anchorYear = now.year;
    final headerMonthMatch = RegExp(r'(20\d{2})\s*[年\-/\.]\s*(\d{1,2})\s*月?')
        .firstMatch(lines.take(6).join(' '));
    if (headerMonthMatch != null) {
      anchorYear = int.tryParse(headerMonthMatch.group(1) ?? '') ?? now.year;
    }
    final anchorNow = anchorYear < now.year
        ? DateTime(anchorYear, 12, 31, 23, 59)
        : now;

    final defaultMethod = _detectPaymentMethod(
      normalized,
      lines,
      sourceAppHint,
      preferAccount: preferAccountPaymentMethod,
    );
    final summaryNoise = RegExp(
      r'^(?:支出|收入|总支出|总收入|月支出|月收入|统计|筛选|全部交易类型|本月)|优惠|抵扣|立减|红包|券|减免|补贴|满减|可抵',
    );
    final standaloneSignedAmount =
        RegExp(r'^([+\-])\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*\.\d{2})$');
    final inlineSignedAmount =
        RegExp(r'^(.{2,28}?)\s+([+\-])\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*\.\d{2})$');

    final items = <ParsedPayment>[];
    final usedLineIndices = <int>{};

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (summaryNoise.hasMatch(line)) continue;
      if (line.contains('支出') && line.contains('收入')) continue;

      String? sign;
      double? amount;
      String? merchant;

      final inlineMatch = inlineSignedAmount.firstMatch(line);
      if (inlineMatch != null) {
        final maybeMerchant = _cleanMerchant(inlineMatch.group(1)!);
        final parsedAmt = _parseNumber(inlineMatch.group(3));
        if (_isLikelyMerchantLine(maybeMerchant) && _isValidAmount(parsedAmt)) {
          sign = inlineMatch.group(2);
          amount = parsedAmt;
          merchant = maybeMerchant;
          usedLineIndices.add(i);
        }
      } else {
        final standMatch = standaloneSignedAmount.firstMatch(line);
        if (standMatch != null) {
          final parsedAmt = _parseNumber(standMatch.group(2));
          if (_isValidAmount(parsedAmt)) {
            sign = standMatch.group(1);
            amount = parsedAmt;
            usedLineIndices.add(i);
            // 向上查找 1~2 行寻找商户名（兼容「商户 -> 时间 -> -18.90」与「商户 -> -18.90 -> 时间」）
            for (var back = 1; back <= 2 && i - back >= 0; back++) {
              final idx = i - back;
              if (usedLineIndices.contains(idx)) break;
              final cand = _cleanMerchant(lines[idx]);
              if (summaryNoise.hasMatch(cand)) continue;
              if (_isLikelyMerchantLine(cand) &&
                  _extractTransactionTime([lines[idx]], anchorNow) == null) {
                merchant = cand;
                usedLineIndices.add(idx);
                break;
              }
            }
          }
        }
      }

      if (amount == null || sign == null || merchant == null) continue;

      // 在相邻 1~2 行查找该笔交易的时间（优先向下，再向上）
      DateTime? rowTime;
      for (final offset in [1, -1, 2, -2]) {
        final tIdx = i + offset;
        if (tIdx < 0 || tIdx >= lines.length) continue;
        if (usedLineIndices.contains(tIdx)) continue;
        if (standaloneSignedAmount.hasMatch(lines[tIdx]) ||
            inlineSignedAmount.hasMatch(lines[tIdx])) {
          continue;
        }
        final dt = _extractTransactionTime([lines[tIdx]], anchorNow);
        if (dt != null) {
          rowTime = dt;
          usedLineIndices.add(tIdx);
          break;
        }
      }

      final type = sign == '+'
          ? TransactionType.income
          : TransactionType.expense;
      final category = _inferCategory(
        merchant: merchant,
        text: merchant,
        type: type,
        categories: categories,
        merchantRules: merchantRules,
      );

      items.add(
        ParsedPayment(
          amount: amount,
          type: type,
          merchant: merchant,
          paymentMethod: defaultMethod,
          suggestedCategoryId: category.id,
          suggestedCategoryName: category.name,
          transactionTime: rowTime,
          usedAi: false,
          diagnostic: '账单列表批量识别',
        ),
      );
    }

    return items.length >= 2 ? items : const [];
  }

  /// 支持「一句话记多笔」（例如「早饭包子8块，午饭外卖32.5，打车18元」）；
  /// 若识别到是单笔支付截屏/银行短信，则始终保持单笔不误拆。
  List<ParsedPayment> parseMultiple(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
  }) {
    final now = referenceNow ?? DateTime.now();
    if (isOwnAppScreen(rawText)) {
      return [
        parse(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        ),
      ];
    }
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty || isNonTransactionMessage(normalized)) {
      return [
        parse(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        ),
      ];
    }

    final chatGroupSplits = extractChatGroupSplitPayments(
      rawText,
      categories: categories,
      referenceNow: now,
      merchantRules: merchantRules,
    );
    if (isChatTransferScreen(normalized)) {
      final chatReceives = extractConfirmedChatReceives(
        rawText,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
      );
      final combined = <ParsedPayment>[...chatReceives, ...chatGroupSplits];
      if (combined.isNotEmpty) {
        return combined;
      }
      return [
        parse(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        ),
      ];
    }
    if (chatGroupSplits.isNotEmpty) {
      return chatGroupSplits;
    }

    if (isStructuredReceiptOrSms(normalized)) {
      return [
        parse(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        ),
      ];
    }

    final rawClauses = _splitNaturalClauses(normalized);
    if (rawClauses.length < 2) {
      final singleColloquial = _parseNaturalClause(
        normalized,
        categories: categories,
        sourceAppHint: sourceAppHint,
        now: now,
        inheritedDate: null,
        merchantRules: merchantRules,
      );
      if (singleColloquial != null) return [singleColloquial];
      return [
        parse(
          rawText,
          categories: categories,
          sourceAppHint: sourceAppHint,
          referenceNow: now,
          merchantRules: merchantRules,
        ),
      ];
    }

    final results = <ParsedPayment>[];
    DateTime? inheritedDate;
    for (final clause in rawClauses) {
      final parsed = _parseNaturalClause(
        clause,
        categories: categories,
        sourceAppHint: sourceAppHint,
        now: now,
        inheritedDate: inheritedDate,
        merchantRules: merchantRules,
      );
      if (parsed != null && parsed.amount != null && parsed.amount! > 0) {
        if (parsed.transactionTime != null) {
          inheritedDate = parsed.transactionTime;
        }
        results.add(parsed);
      }
    }

    if (results.length >= 2) {
      return results;
    }
    if (results.length == 1) {
      return results;
    }
    return [
      parse(
        rawText,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
      ),
    ];
  }

  /// 判断是否为结构化单笔支付截屏/历史账单详情/银行通知短信（不应按逗号拆成多笔）。
  bool isStructuredReceiptOrSms(String normalized) {
    return RegExp(
      r'支付成功|付款成功|交易成功|账单详情|实付款|实付金额|交易单号|订单号|当前状态|付款方式|支付方式|微信支付凭证|可用额度|尾号\d{4}|【[^】]{2,12}】',
    ).hasMatch(normalized);
  }

  List<String> _splitNaturalClauses(String normalized) {
    final primary = normalized
        .split(RegExp(r'[\n。；;]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final clauses = <String>[];
    for (final seg in primary) {
      final sub = seg
          .split(RegExp(r'[,，、]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (sub.length >= 2 &&
          sub.where((c) => _extractColloquialAmount(c) != null).length >= 2) {
        clauses.addAll(sub);
      } else {
        clauses.add(seg);
      }
    }
    return clauses;
  }

  ParsedPayment? _parseNaturalClause(
    String clause, {
    required List<ExpenseCategory> categories,
    required String? sourceAppHint,
    required DateTime now,
    required DateTime? inheritedDate,
    required Map<String, String> merchantRules,
  }) {
    final trimmed = clause.trim();
    if (trimmed.isEmpty) return null;

    final base = parse(
      trimmed,
      categories: categories,
      sourceAppHint: sourceAppHint,
      referenceNow: now,
      merchantRules: merchantRules,
    );
    final amount = base.amount ?? _extractColloquialAmount(trimmed);
    if (amount == null || !_isValidAmount(amount)) return null;

    final type = _detectNaturalType(trimmed, base.type);
    final merchant = _cleanNaturalMerchant(trimmed, base.merchant);
    final clauseTime =
        base.transactionTime ?? _extractColloquialDate(trimmed, now) ?? inheritedDate;
    final category = _inferCategory(
      merchant: merchant,
      text: '$merchant $trimmed',
      type: type,
      categories: categories,
      merchantRules: merchantRules,
    );

    return ParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: base.paymentMethod,
      suggestedCategoryId: category.id,
      suggestedCategoryName: category.name,
      transactionTime: clauseTime,
      usedAi: false,
      diagnostic: '本地自然语言解析完成',
    );
  }

  double? _extractColloquialAmount(String clause) {
    final patterns = <RegExp>[
      RegExp(r'[¥￥]\s*(\d{1,7}(?:\.\d{1,2})?)'),
      RegExp(r'(\d{1,7}(?:\.\d{1,2})?)\s*(?:块钱|块|元)'),
      RegExp(
        r'(?:花了|花|用了|用|消费|买了|买|付了|付|转了|收了|赚了|报销了|退了)\s*(\d{1,7}(?:\.\d{1,2})?)',
      ),
      RegExp(r'(?<![\d\-/:年月日时分])(\d{1,6}(?:\.\d{1,2})?)\s*$'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(clause);
      if (m != null) {
        final v = _parseNumber(m.group(1));
        if (_isValidAmount(v)) return v;
      }
    }
    return null;
  }

  TransactionType _detectNaturalType(String clause, TransactionType baseType) {
    final hasExplicitExpense = RegExp(
      r'花了|花掉|用了|买了|付了|支付|消费|支出|扣了|扣款|转给(?![你我您])|转账给(?![你我您])|发红包|发了红包|借给|打车|吃了|喝了|点外卖|请客',
    ).hasMatch(clause);
    final hasExplicitIncome = RegExp(
      r'收到|收了|入账|进账|到账|发工资|领工资|工资到账|发奖金|奖金|报销了|报销到账|报销款|退款|退回|退了|赚了|卖了|卖掉|中奖|兼职收入|分红|收款',
    ).hasMatch(clause);
    if (hasExplicitIncome && !hasExplicitExpense) {
      return TransactionType.income;
    }
    if (hasExplicitExpense &&
        !RegExp(r'收到|收了|退款|退回|赚了|卖了|卖掉|中奖|入账|进账|报销到账')
            .hasMatch(clause)) {
      return TransactionType.expense;
    }
    if (RegExp(r'收到|收了|入账|发工资|奖金|报销到账|退款|退回|赚了|兼职收入')
        .hasMatch(clause)) {
      return TransactionType.income;
    }
    return baseType;
  }

  DateTime? _extractColloquialDate(String clause, DateTime now) {
    if (clause.contains('昨天') || clause.contains('昨日')) {
      final d = DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: 1));
      return DateTime(d.year, d.month, d.day, 12, 0);
    }
    if (clause.contains('前天') || clause.contains('前日')) {
      final d = DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: 2));
      return DateTime(d.year, d.month, d.day, 12, 0);
    }
    if (clause.contains('今天') || clause.contains('今日')) {
      return now;
    }
    return null;
  }

  String _cleanNaturalMerchant(String clause, String fallbackMerchant) {
    var cleaned = clause;
    cleaned = cleaned.replaceAll(
      RegExp(
        r'(?:今天|今日|昨天|昨日|前天|前日|早上|上午|中午|下午|晚上|今晚|刚才)\s*',
      ),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(
        r'(?:花了|花|用了|用|付了|付|消费了|消费|支出|买了|买|收了|收到)\s*[¥￥]?\s*\d{1,7}(?:\.\d{1,2})?\s*(?:块钱|块|元)?',
      ),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'[¥￥]?\s*\d{1,7}(?:\.\d{1,2})?\s*(?:块钱|块|元)?'),
      '',
    );
    cleaned = cleaned.replaceAll(RegExp(r'^[，,、。\s:：\-]+|[，,、。\s:：\-]+$'), '');
    if (cleaned.length >= 2 && cleaned.length <= 24) {
      return cleaned;
    }
    return fallbackMerchant;
  }

  String _normalizeText(String input) {
    return input
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('￥', '¥')
        .replaceAll('：', ':')
        .replaceAll('，', ',')
        .trim();
  }

  bool isChatTransferScreen(String text) {
    final normalized = _normalizeText(text);
    if (RegExp(r'交易单号|商户单号|当前状态|账单详情|收款方全称|付款方式|支付方式')
        .hasMatch(normalized)) {
      return false;
    }
    final hasChatChrome = RegExp(
      r'可按住\s*转文字|按住\s*说话|通话时长|语音通话|视频通话|拍了拍',
    ).hasMatch(normalized);
    final hasTransferBubble = RegExp(
      r'已被接收|已收款|已收钱|请收款|待确认收款|待收款|已退还|已过期|微信红包|QQ红包|转账|向你付款|给你转账|向.+转账|来自.+的',
    ).hasMatch(normalized);
    return (hasChatChrome && hasTransferBubble) ||
        (normalized.contains('已被接收') && normalized.contains('已收款')) ||
        (RegExp(r'来自[^\n]{1,28}的').hasMatch(normalized) &&
            normalized.contains('已收款')) ||
        (RegExp(r'向[^\n]{1,20}转账').hasMatch(normalized) &&
            RegExp(r'已被接收|已收款|请收款|已退还|已过期').hasMatch(normalized));
  }

  bool _isPendingOutgoingTransfer(String text) {
    return RegExp(
      r'待对方收款|待对方确认收款|等待对方收款|等待对方确认收款|提醒对方收款|对方未收款|(?:^|\n)\s*等?待(?![你我您])[^\n¥￥:：]{1,28}(?:确认)?(?:收款|收钱|领取)\s*(?:\n|$)',
    ).hasMatch(text);
  }

  bool _hasOutgoingTransferCue(String text) {
    if (_isPendingOutgoingTransfer(text)) return true;
    return RegExp(
      r'扫二维码付款|二维码付款|扫码付款|扫码支付|向商家付款|商户消费|'
      r'对方已收钱|对方已收款|已存入对方零钱|已存入对方余额|已转入对方|对方已领取|已被对方领取|'
      r'(?:^|\n)\s*(?!(?:你|我|您|转账|微信|支付宝|QQ|红包|收款|扫码|二维码))[^\n¥￥:：]{1,24}(?:已收钱|已收款)\s*(?:\n|$)|'
      r'你已转账|你发起了一笔转账|已转给对方|已付款给|已转出|'
      r'转账给(?![你我您])[^\n]{1,24}|(?<!给)转给(?![你我您])[^\n]{1,24}|'
      r'向(?![你我您])[^\n]{1,24}(?:付款|支付|转账)|付款给(?![你我您])[^\n]{1,24}|'
      r'你发出的红包|发出的红包|已发出红包|发出红包|送出红包|塞钱进红包|'
      r'跨行转出|他行转出|网银转出|手机银行转出|同行转出|转账转出|转账支出|向外转出|转出金额|转出\s*(?:人民币|RMB|CNY|¥)?\s*\d',
    ).hasMatch(text);
  }

  /// 是否为聊天窗口里“仅包含未收款 / 已过期 / 已退还 / 别人之间的转账”的截屏（未收款不算入账）。
  bool isUnconfirmedChatTransferOnly(String rawText) {
    final normalized = _normalizeText(rawText);
    if (!isChatTransferScreen(normalized)) return false;
    if (_hasOutgoingTransferCue(normalized)) return false;
    if (extractChatGroupSplitPayments(rawText).isNotEmpty) return false;
    return extractConfirmedChatReceives(rawText).isEmpty;
  }

  /// 从微信/QQ/支付宝单聊或群聊截图中提取「所有我已确认收款」的独立记录：
  /// - 严格只认「已收款 / 已收钱 / 已存入零钱 / 已存入余额 / 收款成功 / 收款到账 / 已到账 / 红包已领取」气泡；
  /// - 自动跳过成对出现的发送方「已被接收」气泡、未点收款的「请收款 / 待确认收款」、已退还/已过期，以及别人互相转账；
  /// - 群聊收款从气泡内「来自XXX的」提取各自付款人昵称，单聊回退到顶部对方昵称，并忽略普通聊天文字里的数字（如「一共143」）。
  List<ParsedPayment> extractConfirmedChatReceives(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    bool preferAccountPaymentMethod = true,
  }) {
    final now = referenceNow ?? DateTime.now();
    if (isOwnAppScreen(rawText)) return const [];
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty || !isChatTransferScreen(normalized)) {
      return const [];
    }

    final lines = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length < 2) return const [];

    final header = _extractChatHeader(lines);
    final minTimeLineIdx = header != null ? header.index + 1 : 2;
    final singleChatPeer =
        (header != null && !header.isGroup) ? header.name : null;
    final paymentMethod = _detectPaymentMethod(
      normalized,
      lines,
      sourceAppHint,
      preferAccount: preferAccountPaymentMethod,
    );

    final confirmedAnchor = RegExp(
      r'已收款|已收钱|已存入零钱|已转入零钱|已存入余额|收款成功|收款到账|已到账|红包已领取',
    );
    final excludedStatus = RegExp(
      r'对方已收款|对方已收钱|待确认收款|待你收款|请收款|未收款|待收款|已退还|已过期',
    );
    final bubbleBoundary = RegExp(
      r'^(?:转账|微信红包|QQ红包|已被接收|已接收|已收款|已收钱|请收款|待确认收款|待收款|已退还|已过期)$',
    );
    final currencyRegex = RegExp(
      r'[¥+]\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)|^(\d{1,7}(?:,\d{3})*\.\d{2})\s*元?$',
    );

    final results = <ParsedPayment>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!confirmedAnchor.hasMatch(line) || excludedStatus.hasMatch(line)) {
        continue;
      }
      if (line.length > 24 && !currencyRegex.hasMatch(line)) {
        continue;
      }

      double? amount;
      String? payer;

      final lowerBound = (i - 4).clamp(0, lines.length);
      for (var idx = i; idx >= lowerBound; idx--) {
        final cand = lines[idx];
        if (idx != i) {
          if (bubbleBoundary.hasMatch(cand) || _isChatTimeDivider(cand)) {
            break;
          }
          // 跳过发送方气泡行（如「向对方转账¥21.00」），绝不跨气泡抓错金额或昵称
          if (RegExp(r'向[^\n]{1,20}转账').hasMatch(cand)) {
            break;
          }
        }
        if (amount == null) {
          final m = currencyRegex.firstMatch(cand);
          if (m != null) {
            final v = _parseNumber(m.group(1) ?? m.group(2));
            if (_isValidAmount(v)) {
              amount = v;
            }
          }
        }
        payer ??= _extractBubblePayerName(cand);
      }

      // 少数 App 布局若将金额放在「已收款」紧邻下一行，仅在向上未找到金额时兜底检查 1 行
      if (amount == null && i + 1 < lines.length) {
        final nextLine = lines[i + 1];
        if (!bubbleBoundary.hasMatch(nextLine)) {
          final m = RegExp(r'^[¥+]\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)$')
              .firstMatch(nextLine);
          if (m != null) {
            final v = _parseNumber(m.group(1));
            if (_isValidAmount(v)) {
              amount = v;
            }
          }
        }
      }

      if (amount == null) continue;

      final merchant = payer ??
          singleChatPeer ??
          (paymentMethod == '其他支付' ? '收款入账' : '$paymentMethod收款');
      final txTime = _extractChatTimeAbove(lines, i, minTimeLineIdx, now);
      final category = _inferCategory(
        merchant: merchant,
        text: '$merchant 已收款 收款 $paymentMethod',
        type: TransactionType.income,
        categories: categories,
        merchantRules: merchantRules,
      );

      results.add(
        ParsedPayment(
          amount: amount,
          type: TransactionType.income,
          merchant: merchant,
          paymentMethod: paymentMethod,
          suggestedCategoryId: category.id,
          suggestedCategoryName: category.name,
          transactionTime: txTime,
          note: '',
          usedAi: false,
          diagnostic: '聊天已收款识别完成',
        ),
      );
    }

    return results;
  }

  String? _extractBubblePayerName(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;

    // 1. 微信群聊收款气泡：「来自好友A_Hister的」「来自张三的转账」「来自好友的 ¥21.00」
    final fromDe = RegExp(
      r'^来自\s*(.+)\s*的(?:转账|红包)?(?:\s*[¥￥+].*)?$',
    ).firstMatch(trimmed);
    if (fromDe != null) {
      final candidate = _cleanPayerName(fromDe.group(1)!);
      if (candidate != null) return candidate;
    }

    // 2. 兜底：「来自 XXX」（防止 OCR 切掉末尾的「的」；排除电商备注词）
    final fromPlain = RegExp(
      r'^来自\s*([^\n¥￥+]{2,24}?)(?:\s*[¥￥+].*)?$',
    ).firstMatch(trimmed);
    if (fromPlain != null) {
      final raw = fromPlain.group(1)!.trim();
      if (!RegExp(r'^(?:淘宝|京东|拼多多|美团|抖音|微信|支付宝|其他)$').hasMatch(raw)) {
        final candidate = _cleanPayerName(raw);
        if (candidate != null) return candidate;
      }
    }

    // 3. 其他平台聊天收款文案：「张三向你付款」「张三给你转账」「付款方：张三」
    final direct = RegExp(
      r'^([^\n,，。¥￥]{2,24}?)\s*(?:向你付款|给你转账|发来红包)',
    ).firstMatch(trimmed);
    if (direct != null) {
      final candidate = _cleanPayerName(direct.group(1)!);
      if (candidate != null) return candidate;
    }

    final labeled = RegExp(
      r'(?:付款方户名|付款方|付款人|转账人|打款人)\s*[:：]\s*([^\n,，。]{2,24})',
    ).firstMatch(trimmed);
    if (labeled != null) {
      final candidate = _cleanPayerName(labeled.group(1)!);
      if (candidate != null) return candidate;
    }

    return null;
  }

  String? _cleanPayerName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[¥￥]\s*\d+(?:\.\d{1,2})?'), '')
        .replaceAll(RegExp(r'^[：:\-\s]+|[：:\-\s]+$'), '')
        .trim();
    if (cleaned.length < 2 || cleaned.length > 24) return null;
    if (RegExp(r'^\d+$').hasMatch(cleaned)) return null;
    if (_merchantNoisePhrases.any((n) => n == cleaned)) return null;
    return cleaned;
  }

  bool _isChatTimeDivider(String line) {
    final t = line.trim();
    if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(t)) return true;
    if (RegExp(
      r'^(?:今天|今日|昨天|昨日|前天|前日|星期[一二三四五六日天]|周[一二三四五六日天])\s*(?:上午|下午|晚上|中午|凌晨)?\s*\d{1,2}:\d{2}$',
    ).hasMatch(t)) {
      return true;
    }
    if (RegExp(
      r'^(?:20\d{2}年)?\d{1,2}月\d{1,2}日\s*(?:(?:星期|周)[一二三四五六日天]\s*)?(?:上午|下午|晚上|中午|凌晨)?\s*\d{1,2}:\d{2}$',
    ).hasMatch(t)) {
      return true;
    }
    return false;
  }

  DateTime? _extractChatTimeAbove(
    List<String> lines,
    int anchorIdx,
    int minIdx,
    DateTime now,
  ) {
    final clockRegex = RegExp(r'^(\d{1,2}):(\d{2})$');
    final floorIdx = minIdx.clamp(0, lines.length);
    for (var i = anchorIdx - 1; i >= floorIdx; i--) {
      final line = lines[i].trim();
      if (!_isChatTimeDivider(line)) continue;

      final clock = clockRegex.firstMatch(line);
      if (clock != null) {
        final h = int.tryParse(clock.group(1) ?? '');
        final min = int.tryParse(clock.group(2) ?? '');
        final dt = _buildValidDateTime(now.year, now.month, now.day, h, min, 0);
        if (dt != null && !dt.isAfter(now.add(const Duration(minutes: 10)))) {
          return dt;
        }
        continue;
      }

      final explicit = _extractTransactionTime([line], now);
      if (explicit != null) return explicit;
    }
    return null;
  }

  /// 聊天转账/收款截图：忽略上方几周前的旧聊天日期，优先取转账气泡紧邻的 HH:mm 或日期时间。
  DateTime? _extractChatTransferTime(List<String> lines, DateTime now) {
    final amountIdx = lines.lastIndexWhere(
      (l) => RegExp(r'[¥￥]\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?').hasMatch(l),
    );
    if (amountIdx < 0) return null;
    final header = _extractChatHeader(lines);
    final minIdx = header != null ? header.index + 1 : 2;
    return _extractChatTimeAbove(lines, amountIdx, minIdx, now);
  }

  /// 剥离会误导方向判断的界面固定字段、未来条件退款提示与营销/政策按钮文案。
  String _sanitizeForDirectionDetection(String text) {
    return text
        // 1. 未来/条件性自动退还提示（如「1天内对方未收款，将退还给你」「24小时未领取将退回零钱」）
        .replaceAll(
          RegExp(
            r'(?:1天|24小时|48小时|\d+\s*[天小时])内?(?:对方)?(?:未收款|未确认|未领取|未被领取)[^\n。]*',
          ),
          '',
        )
        .replaceAll(
          RegExp(r'将(?:自动)?(?:退还|退回)(?:给你|至[^\n。]{0,16})?'),
          '',
        )
        .replaceAll(
          RegExp(r'(?:如|若)[^\n。]{0,12}(?:未收款|未领取|退款)[^\n。]{0,16}(?:退还|退回)'),
          '',
        )
        .replaceAll(RegExp(r'超时未(?:收款|领取)[^\n。]{0,16}'), '')
        // 2. 消费页自带的退款政策/售后按钮（非真实已完成的退款）
        .replaceAll(
          RegExp(
            r'暂不支持发起退款|不支持退款|不可退款|退款规则|申请退款|发起退款|退款/售后|退换无忧|7天无理由退货|七天无理由退货|极速退款保障|退款保障|售后保障|运费险',
          ),
          '',
        )
        // 3. 支出页常见含「收款/转入/到账/报销/返现/利息/入账」的字段标签、提示与横幅
        .replaceAll(RegExp(r'收款方备注\s*[:：\s]*二维码收款'), '')
        .replaceAll(
          RegExp(
            r'发起群收款|提醒对方收款|催对方收款|查看收款码|收款码申请|开发票报销|报销凭证|笔笔返现|消费返现|满减返现|免息|无利息|0利息',
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'收款方全称|收款方名称|收款方备注|收款方户名|收款方账号|收款方账户|收款方银行|收款方|收款商户|收款人姓名|收款人|收款账号|收款账户|收款银行|收款机构|收款卡号',
          ),
          '',
        )
        .replaceAll(
          RegExp(r'转入账户|转入账号|转入银行|转入户名|转入卡号|转入方|对方账户|对方账号|对方银行'),
          '',
        )
        .replaceAll(
          RegExp(
            r'预计[^\n。]{0,12}到账|实时到账|2小时内到账|次日到账|普通到账|快速到账|T\+\d+到账|已到对方账',
          ),
          '',
        )
        .replaceAll(RegExp(r'(?:本月收入|总收入)\s*[¥￥]?\s*[\d,.]+'), '')
        .replaceAll('消费入账', '消费')
        .replaceAll(RegExp(r'已入账|记账入账|交易入账'), '');
  }

  /// 五级置信度方向判定（同时供离线解析与 AI 识文后置防呆交叉校验使用）：
  /// - Tier 1: 明确已完成的退款/冲正（已先剥离「将退还给你」「申请退款」等条件/按钮噪音） → definitive income
  /// - Tier 2: 明确转出/付款/待对方收款/对方已收钱/独立负号金额/借记动账动词 → definitive expense
  /// - Tier 3: 明确已确认收款/银行转入存入代发/独立正号金额 → definitive income
  /// - Tier 4: 加权次级信号（剔除裸「收款/到账/入账/转入/已被接收」误伤） → non-definitive
  ({TransactionType type, bool isDefinitive}) detectTypeDecision(
    String rawText,
  ) {
    final text = _normalizeText(rawText);
    final sanitized = _sanitizeForDirectionDetection(text);
    final isPendingOut = _isPendingOutgoingTransfer(text);

    // Tier 1: 明确已完成的退款 / 消费撤销 / 交易冲正
    if (!isPendingOut) {
      final hasStrongRefund = RegExp(
        r'退款成功|已全额退款|已部分退款|已退款|退款时间|退款金额|退回金额|退款到账|已完成退款|原路退回|转账退还|退还至(?:你的|您的)?(?:零钱|余额|原账户|银行卡)|微信红包[\-—·\s]?退款|商户退款|消费撤销|交易撤销|撤销消费|交易冲正|支付宝退款|退货退款|退款入账',
      ).hasMatch(sanitized);
      if (hasStrongRefund) {
        return (type: TransactionType.income, isDefinitive: true);
      }
    }

    // Tier 2: 明确转出 / 付款 / 待对方收款 / 对方已收钱 / 独立负号金额
    if (_hasOutgoingTransferCue(text)) {
      return (type: TransactionType.expense, isDefinitive: true);
    }
    final hasStandaloneNegativeAmount = RegExp(
      r'(?:^|\n)\s*-\s*[¥￥]?\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?\s*(?:\n|$)',
    ).hasMatch(text);
    if (hasStandaloneNegativeAmount) {
      return (type: TransactionType.expense, isDefinitive: true);
    }

    final hasDirectDebitAmount = RegExp(
      r'(?:消费|支出|扣款|扣费|扣划|(?:你|我|本人)(?:已)?支付了|支付|付款|实付|实际付款|实付款|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|取款|ATM取现|支取|汇出|转出|转支)\s*(?:\([^)\n]{1,12}\)|（[^）\n]{1,12}）)?\s*(?:人民币|RMB|CNY|¥)?\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?',
    ).hasMatch(sanitized);
    final hasDirectCreditAmount = RegExp(
      r'(?:他行(?:实时)?转入|跨行(?:实时)?转入|网银转入|同行转入|收到(?:跨行|他行)?转入|转入(?!账户|账号|银行|户名|卡号|方|对方)|存入|汇入|入账|收款|实收|收入(?:\([^)\n]{1,12}\)|（[^）\n]{1,12}）)?|代发(?:工资|薪资|收入|奖金|补贴|报销)?|退款|退回)\s*(?:人民币|RMB|CNY|¥)?\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?',
    ).hasMatch(sanitized);

    final hasExplicitIncomingPhrase = RegExp(
      r'向[你我您](?:付款|支付|转账)|给[你我您](?:付款|支付|转账)|转给[你我您]|对方已付款|收到付款|收到转账|收到一笔转账|收到红包|红包已领取|发来红包|已存入零钱|已转入零钱|已存入余额|已转入余额|已存入银行卡',
    ).hasMatch(sanitized);

    if (hasDirectDebitAmount &&
        !hasDirectCreditAmount &&
        !hasExplicitIncomingPhrase) {
      return (type: TransactionType.expense, isDefinitive: true);
    }

    // Tier 3: 明确已确认收款 / 银行入账 / 工资报销收益 / 独立正号金额
    final hasStandalonePositiveAmount = RegExp(
      r'(?:^|\n)\s*\+\s*(?:[¥￥]\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?|\d{1,7}(?:,\d{3})*\.\d{2})\s*(?:\n|$)',
    ).hasMatch(sanitized);
    if (hasStandalonePositiveAmount) {
      return (type: TransactionType.income, isDefinitive: true);
    }

    final hasStrongIncome = hasDirectCreditAmount ||
        RegExp(
          r'(?:^|\n)\s*(?:你|我|您)?(?:已收款|已收钱)\s*(?:\n|$)|'
          r'收款成功|收款到账|收款金额|实收金额|实收款|到账金额|微信收款助手|二维码收款到账|收钱码收款|收款码收款|商家收款|经营收款|支付宝收款|QQ转账已收款|'
          r'收到转账|收到一笔转账|收到付款|收到收款|向你付款|给你转账|对方已付款|收到红包|红包已领取|发来红包|领取了.{0,12}红包|'
          r'已存入零钱|已转入零钱|已存入余额|已转入余额|已存入银行卡|转入到账|钱款已到账|资金已到账|收款已入账|'
          r'他行(?:实时)?转入|跨行(?:实时)?转入|网银转入|同行转入|收到(?:跨行|他行)?转入|'
          r'代发(?:工资|薪资|收入|奖金|补贴|报销)|工资到账|工资入账|薪资到账|发工资|发放工资|报销款|报销到账|报销入账|奖金到账|奖金发放|分红到账|理财收益|收益发放|收益到账|利息入账|结息|理赔款|返现到账|返现入账|补贴到账|退税到账|个税退税',
        ).hasMatch(sanitized);
    if (hasStrongIncome) {
      return (type: TransactionType.income, isDefinitive: true);
    }

    // Tier 4: 次级信号（绝不使用裸「收款/到账/入账/转入/已被接收」以防误判支出）
    final hasExpenseCue = RegExp(
      r'支付成功|付款成功|交易成功|已支付|已付款|消费|支出|扣款|扣费|实付|实际付款|买单|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|付款方式|支付方式|付款账户|扣款账户|收款方|收款人|收款商户|商品说明|订单金额|实付款|先乘车后付款|行程已结束|总实付',
    ).hasMatch(text);
    final hasIncomeCue = RegExp(
      r'收到|收了|入账成功|转入成功|实收|工资|薪资|奖金|报销|分红|理财收益|利息|退税|赚了|兼职收入|稿费|佣金',
    ).hasMatch(sanitized);

    if (hasIncomeCue && !hasExpenseCue) {
      return (type: TransactionType.income, isDefinitive: false);
    }
    // 无任何收入/退款/群收款信号的「支付成功 / 付款成功 / 交易成功 / 实付 / 支付金额」属于高置信支出（保留 FastTrack 能力）
    final isStrongPaymentReceipt = !hasIncomeCue &&
        !text.replaceAll('发起群收款', '').contains('群收款') &&
        RegExp(r'支付成功|付款成功|交易成功|实付款|实付金额|总实付|支付金额|先乘车后付款')
            .hasMatch(sanitized);
    return (type: TransactionType.expense, isDefinitive: isStrongPaymentReceipt);
  }

  TransactionType _detectType(String text) => detectTypeDecision(text).type;

  String? _extractLabeledPaymentValue(List<String> lines) {
    final labelOnly = RegExp(
      r'^(?:付款方式|支付方式|扣款方式|付款账户|支付账户|付款银行|扣款银行|扣款卡|支付卡|收款方式|收款账户|入账账户|资金渠道|退回账户|退款去向|退回至|结算方式|交易渠道)\s*[:：]?$',
    );
    final inline = RegExp(
      r'(?:付款方式|支付方式|扣款方式|付款账户|支付账户|付款银行|扣款银行|扣款卡|支付卡|收款方式|收款账户|入账账户|资金渠道|退回账户|退款去向|退回至|结算方式|交易渠道)\s*[:：]?\s*(.+)$',
    );
    final tinyNoise = RegExp(r'^[>›»·•\-\s]+$');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (labelOnly.hasMatch(line)) {
        for (var offset = 1; offset <= 2 && i + offset < lines.length; offset++) {
          final cand = lines[i + offset].trim();
          if (cand.isNotEmpty && !tinyNoise.hasMatch(cand)) return cand;
        }
        continue;
      }
      final m = inline.firstMatch(line);
      if (m != null) {
        final val = (m.group(1) ?? '').trim();
        if (val.isNotEmpty && !tinyNoise.hasMatch(val)) return val;
      }
    }
    return null;
  }

  String? _extractNormalizedBank(String text) {
    final fullMatch = RegExp(
      r'(招商银行|工商银行|建设银行|农业银行|中国银行|交通银行|中信银行|平安银行|浦发银行|浦东发展银行|浦大喜奔|兴业银行|光大银行|民生银行|广发银行|邮储银行|中国邮政储蓄银行|邮政储蓄银行|华夏银行|北京银行|上海银行|宁波银行|江苏银行|杭州银行|南京银行|桂林银行|北部湾银行|柳州银行|微众银行|网商银行|渤海银行|浙商银行|恒丰银行|重庆银行|成都银行|长沙银行|苏州银行|广州银行|东莞银行|汇丰银行|渣打银行|花旗银行|东亚银行|深圳农商行|农村商业银行|农商银行)',
    ).firstMatch(text);
    if (fullMatch != null) {
      return switch (fullMatch.group(1)!) {
        '中国邮政储蓄银行' || '邮政储蓄银行' => '邮储银行',
        '浦东发展银行' || '浦大喜奔' => '浦发银行',
        '农村商业银行' => '农商银行',
        final exact => exact,
      };
    }

    // 常见银行简称（要求紧邻银行/卡/账单语境或完整简写，避免误伤普通地名如“平安夜”“建设路”）
    final shortMatch = RegExp(
      r'(招行|工行|建行|农行|中行|交行|浦发|邮储|广发|中信|兴业|光大|民生|华夏)(?=\s*(?:银行|信用卡|储蓄卡|借记卡|银行卡|卡|支付|扣款|消费|转入|转出|掌银|APP|[\(（]\d{4}[\)）]|尾号|$))|(招行|工行|建行|农行|中行|交行|浦发)',
    ).firstMatch(text);
    if (shortMatch != null) {
      final token = shortMatch.group(1) ?? shortMatch.group(2) ?? '';
      return switch (token) {
        '招行' => '招商银行',
        '工行' => '工商银行',
        '建行' => '建设银行',
        '农行' => '农业银行',
        '中行' => '中国银行',
        '交行' => '交通银行',
        '浦发' => '浦发银行',
        '邮储' => '邮储银行',
        '广发' => '广发银行',
        '中信' => '中信银行',
        '兴业' => '兴业银行',
        '光大' => '光大银行',
        '民生' => '民生银行',
        '华夏' => '华夏银行',
        _ => null,
      };
    }

    final shortcode = _extractBankFromShortcode(text);
    if (shortcode != null) return shortcode;
    return null;
  }

  static const Map<String, String> _bankShortcodes = {
    '95528': '浦发银行',
    '95555': '招商银行',
    '95588': '工商银行',
    '95533': '建设银行',
    '95599': '农业银行',
    '95566': '中国银行',
    '95559': '交通银行',
    '95511': '平安银行',
    '95561': '兴业银行',
    '95558': '中信银行',
    '95595': '光大银行',
    '95568': '民生银行',
    '95508': '广发银行',
    '95580': '邮储银行',
    '95577': '华夏银行',
    '95526': '北京银行',
    '95594': '上海银行',
    '95574': '宁波银行',
    '96299': '桂林银行',
  };

  String? _extractBankFromShortcode(String text) {
    final m = RegExp(
      r'(?<!\d)(95528|95555|95588|95533|95599|95566|95559|95511|95561|95558|95595|95568|95508|95580|95577|95526|95594|95574|96299)(?!\d)',
    ).firstMatch(text);
    if (m == null) return null;
    return _bankShortcodes[m.group(1)!];
  }

  bool _isApplePayToken(String text) {
    if (RegExp(r'Apple\s*Pay|Apple\s*Wallet|苹果钱包', caseSensitive: false)
        .hasMatch(text)) {
      return true;
    }
    final t = text.trim();
    return t == '钱包' || t == 'Wallet';
  }

  String? _matchConcreteAccount(String text) {
    if (text.contains('零钱通')) return '微信零钱通';
    if (text.contains('微信分付') || text.contains('分付')) return '微信分付';
    if (text.contains('花呗')) return '支付宝花呗';
    if (text.contains('余额宝')) return '支付宝余额宝';
    if (text.contains('数字人民币') ||
        RegExp(r'\be-?cny\b', caseSensitive: false).hasMatch(text)) {
      return '数字人民币';
    }
    if (text.contains('京东白条') || text.contains('白条')) return '京东白条';
    if (text.contains('京东小金库')) return '京东支付';
    if (text.contains('美团月付')) return '美团月付';
    if (text.contains('抖音月付') || text.contains('放心花')) return '抖音月付';
    final bank = _extractNormalizedBank(text);
    if (bank != null) return bank;
    if (text.contains('亲情卡')) return '亲情卡';
    return null;
  }

  /// 将 AI 或 OCR 识别出的原始支付方式归一化为标准名称，并与用户自定义支付方式列表对齐。
  /// 当 AI 给出空值或「其他支付」而本地规则已确定具体账户时，优先保留本地确定性结果。
  String normalizePaymentMethodName(
    String rawMethod, {
    List<PaymentMethodItem> availableMethods = kDefaultPaymentMethods,
    String? fallbackMethod,
    String rawText = '',
    bool preferAccount = true,
  }) {
    final trimmed = rawMethod.trim();
    final fb = fallbackMethod?.trim() ?? '';

    bool isGeneric(String v) =>
        v.isEmpty ||
        v == '其他支付' ||
        v == '其他' ||
        v == '未知' ||
        v == '未提及' ||
        v == '无' ||
        v.toLowerCase() == 'null' ||
        v.toLowerCase() == 'unknown';

    // 若本地规则从「支付方式/付款方式」行识别出了具体银行卡或子账户，且处于账户优先模式，防止 AI 退化回泛化渠道
    if (preferAccount && rawText.isNotEmpty) {
      final rawLines = sanitizeOcrText(rawText)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final labeled = _extractLabeledPaymentValue(rawLines);
      if (labeled != null) {
        final strictAccount = _matchConcreteAccount(labeled);
        if (strictAccount != null &&
            (isGeneric(trimmed) ||
                trimmed == '微信支付' ||
                trimmed == '微信' ||
                trimmed == '支付宝' ||
                trimmed == '银行卡')) {
          return _alignToConfiguredMethods(strictAccount, availableMethods);
        }
      }
    }

    if (isGeneric(trimmed)) {
      if (!isGeneric(fb)) {
        return _alignToConfiguredMethods(fb, availableMethods);
      }
      return '其他支付';
    }

    // 直接命中用户已配置的支付途径
    final directExact = availableMethods
        .where((m) => m.name.toLowerCase() == trimmed.toLowerCase())
        .firstOrNull;
    if (directExact != null) return directExact.name;

    // 归一化具体账户（如「浦发银行储蓄卡(0000)」→「浦发银行」、「花呗分期」→「支付宝花呗」）
    final concrete = _matchConcreteAccount(trimmed) ??
        ChineseLedgerLexicon.normalizePaymentMethodFromLexicon(trimmed);
    if (concrete != null) {
      return _alignToConfiguredMethods(concrete, availableMethods);
    }

    // 归一化平台俗称（如「微信零钱」「零钱」「WeChat Pay」→「微信支付」）
    if (RegExp(r'微信|财付通|零钱|WeChat', caseSensitive: false).hasMatch(trimmed)) {
      return _alignToConfiguredMethods('微信支付', availableMethods);
    }
    if (RegExp(r'支付宝|账户余额|余额支付|Alipay', caseSensitive: false)
        .hasMatch(trimmed)) {
      return _alignToConfiguredMethods('支付宝', availableMethods);
    }
    if (RegExp(r'QQ钱包|QQ支付|QQ红包|QQ转账', caseSensitive: false)
        .hasMatch(trimmed)) {
      return _alignToConfiguredMethods('QQ钱包', availableMethods);
    }
    if (_isApplePayToken(trimmed)) {
      return _alignToConfiguredMethods('Apple Pay', availableMethods);
    }
    if (RegExp(r'云闪付|银联|QuickPass', caseSensitive: false).hasMatch(trimmed)) {
      return _alignToConfiguredMethods('云闪付', availableMethods);
    }
    if (trimmed.contains('京东支付') || trimmed.contains('京东金融')) {
      return _alignToConfiguredMethods('京东支付', availableMethods);
    }
    if (trimmed.contains('美团支付') || trimmed.contains('美团钱包')) {
      return _alignToConfiguredMethods('美团支付', availableMethods);
    }
    if (trimmed.contains('抖音支付')) {
      return _alignToConfiguredMethods('抖音支付', availableMethods);
    }
    if (trimmed.contains('多多钱包') || trimmed.contains('多多支付')) {
      return _alignToConfiguredMethods('多多钱包', availableMethods);
    }

    // 剥除银行卡后缀括号尾号（如「XX银行储蓄卡(1234)」）
    final stripped = trimmed
        .replaceAll(RegExp(r'(?:储蓄卡|信用卡|借记卡|银行卡)?\s*[\(（]\d{4}[\)）]'), '')
        .trim();
    if (stripped.isNotEmpty) {
      return _alignToConfiguredMethods(stripped, availableMethods);
    }
    return _alignToConfiguredMethods(trimmed, availableMethods);
  }

  String _alignToConfiguredMethods(
    String canonical,
    List<PaymentMethodItem> availableMethods,
  ) {
    final exact = availableMethods
        .where((m) => m.name.toLowerCase() == canonical.toLowerCase())
        .firstOrNull;
    if (exact != null) return exact.name;
    return canonical;
  }

  String _detectPaymentMethod(
    String text,
    List<String> lines,
    String? sourceAppHint, {
    bool preferAccount = true,
  }) {
    final normalizedHint = _normalizeSourceAppHint(sourceAppHint);
    final combined = '$normalizedHint $text';
    final labeled = _extractLabeledPaymentValue(lines);

    if (preferAccount) {
      // 优先从「付款方式 / 支付方式 / 收款账户」标签行提取真实资金账户（如支付宝走浦发银行卡 → 浦发银行）
      if (labeled != null) {
        final labeledAccount = _matchConcreteAccount(labeled);
        if (labeledAccount != null) return labeledAccount;
        if (labeled.contains('零钱') || labeled.contains('微信')) return '微信支付';
        if (labeled.contains('账户余额') ||
            labeled.contains('余额支付') ||
            labeled.contains('支付宝')) {
          return '支付宝';
        }
        if (labeled.contains('QQ')) return 'QQ钱包';
        if (labeled.contains('美团')) return '美团支付';
        if (labeled.contains('多多')) return '多多钱包';
        if (labeled.contains('京东')) return '京东支付';
        if (labeled.contains('抖音')) return '抖音支付';
        if (_isApplePayToken(labeled)) return 'Apple Pay';
        if (labeled.contains('云闪付') || labeled.contains('银联')) return '云闪付';
        if (labeled.contains('信用卡') ||
            labeled.contains('储蓄卡') ||
            labeled.contains('借记卡')) {
          return '银行卡';
        }
      }

      // 全文扫描具体资金子账户/银行卡，避免被顶部“支付宝/微信支付”通道标题覆盖
      final concrete = _matchConcreteAccount(combined);
      if (concrete != null) return concrete;
    }

    // 通道优先模式或无具体银行卡时的平台兜底
    if (combined.contains('零钱通')) return '微信零钱通';
    if (combined.contains('微信分付')) return '微信分付';
    if (combined.contains('花呗')) return '支付宝花呗';
    if (combined.contains('余额宝')) return '支付宝余额宝';
    if (combined.contains('数字人民币')) return '数字人民币';
    if (combined.contains('微信') ||
        combined.contains('财付通') ||
        combined.contains('零钱') ||
        combined.contains('微信支付分') ||
        combined.contains('计入按时支付记录') ||
        combined.contains('先乘车后付款') ||
        combined.contains('管理扣费服务') ||
        combined.contains('群收款') ||
        combined.contains('已收齐') ||
        combined.contains('收到的钱将存入零钱') ||
        combined.contains('提醒对方收款') ||
        combined.contains('1天内对方未收款') ||
        combined.contains('24小时内对方未收款') ||
        combined.contains('可按住 转文字') ||
        (combined.contains('已被接收') && combined.contains('已收款')) ||
        (RegExp(r'来自[^\n]{1,28}的').hasMatch(combined) &&
            combined.contains('已收款') &&
            !combined.contains('支付宝') &&
            !combined.contains('QQ'))) {
      return '微信支付';
    }
    if (combined.contains('支付宝') ||
        combined.contains('收钱码') ||
        combined.contains('蚂蚁')) {
      return '支付宝';
    }
    if (combined.contains('QQ红包') ||
        combined.contains('QQ转账') ||
        combined.contains('QQ钱包')) {
      return 'QQ钱包';
    }
    if (_isApplePayToken(combined)) {
      return 'Apple Pay';
    }
    if (combined.contains('京东白条') || combined.contains('白条')) return '京东白条';
    if (combined.contains('京东支付') || combined.contains('京东小金库')) {
      return '京东支付';
    }
    if (combined.contains('美团月付')) return '美团月付';
    if (combined.contains('美团支付') || combined.contains('美团钱包')) {
      return '美团支付';
    }
    if (combined.contains('抖音月付') || combined.contains('放心花')) return '抖音月付';
    if (combined.contains('抖音支付')) return '抖音支付';
    if (combined.contains('多多钱包') || combined.contains('多多支付')) {
      return '多多钱包';
    }
    if (combined.contains('云闪付') ||
        combined.contains('银联') ||
        RegExp(r'QuickPass', caseSensitive: false).hasMatch(combined)) {
      return '云闪付';
    }

    final bank = _extractNormalizedBank(combined);
    if (bank != null) return bank;
    if (combined.contains('信用卡') ||
        combined.contains('储蓄卡') ||
        combined.contains('借记卡')) {
      return '银行卡';
    }
    return '其他支付';
  }

  double? _extractAmount(String fullText, List<String> lines) {
    if (isNonTransactionMessage(fullText)) {
      return null;
    }
    // 未确认收款/已过期/已退还详情页（无任何已成交/已收款信号）：不误入账
    if (RegExp(r'待确认收款|待你收款|请收款|等待收款|已过期|已退还').hasMatch(fullText) &&
        !RegExp(
          r'已收款|已收钱|已存入零钱|已转入零钱|已存入余额|收款成功|收款到账|已到账|红包已领取|支付成功|付款成功|交易成功|已支付|对方已收钱|对方已收款|你已转账|待对方收款|退款成功|已退款|已全额退款',
        ).hasMatch(fullText)) {
      return null;
    }

    // 1. 分层强特征匹配：整单实付 > 合计/到手 > 最后一个单品/汇总「实付」 > 动账动词 > 总价兜底
    // 先检查左右双列被 OCR 拆成两行的整单标签（如「实付款\n¥14.09」「实际付款\n¥118」）
    final orderLabelOnly = RegExp(
      r'^(?:实付款|实际付款|实付金额|实付价|实际支付|总实付|支付金额|付款金额|应付金额|确认收货后再付款|合计|总计)$',
    );
    final amountOnlyLine =
        RegExp(r'^[¥\-]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)\s*元?\s*[>›]?$');

    double? findLastMatch(RegExp regex, {bool checkNoise = false}) {
      double? found;
      for (final match in regex.allMatches(fullText)) {
        if (checkNoise) {
          final prefix = _clausePrefix(fullText, match.start);
          if (_isNoiseAmountContext(prefix, match.group(0) ?? '')) continue;
        }
        final value = _parseNumber(match.group(1));
        if (_isValidAmount(value)) {
          found = value;
        }
      }
      return found;
    }

    // Tier 1: 整单级实付/实收标签（优先于单品「实付」，避免美团/淘宝闪购把单件商品实付当整单）
    final tier1Inline = findLastMatch(
      RegExp(
        r'(?:实付款|实际付款|实付金额|实付价|实际支付|总实付|确认收货后再付款|付款金额|支付金额|收款金额|实收金额|到账金额|交易金额|消费金额|扣款金额|记账金额|入账金额|人民币金额)\s*[:：]?\s*[¥\-+]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)',
      ),
    );
    if (tier1Inline != null) return tier1Inline;

    // 检查跨行整单实付（如「实付款」\n「¥14.09」），跳过中间的「共减 ¥298.9」
    for (var i = lines.length - 2; i >= 0; i--) {
      if (orderLabelOnly.hasMatch(lines[i])) {
        final nextMatch = amountOnlyLine.firstMatch(lines[i + 1]);
        if (nextMatch != null) {
          final val = _parseNumber(nextMatch.group(1));
          if (_isValidAmount(val)) return val;
        }
      }
    }

    // Tier 2: 整单合计 / 到手价（覆盖京东「实付款 共减¥298.9 合计¥170.1」与淘宝详情「合计¥10.74」）
    final tier2Total = findLastMatch(
      RegExp(
        r'(?:合计|总计|到手价|到手)\s*[:：]?\s*[¥\-]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)',
      ),
    );
    if (tier2Total != null) return tier2Total;

    // Tier 3: 单「实付」标签（取最后一个，因为多件商品时整单汇总永远在下方）
    final tier3Paid = findLastMatch(
      RegExp(r'实付\s*[:：]?\s*[¥\-]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)'),
    );
    if (tier3Paid != null) return tier3Paid;

    for (var i = lines.length - 2; i >= 0; i--) {
      if (RegExp(r'^实付\s*[:：]?$').hasMatch(lines[i])) {
        final nextMatch = amountOnlyLine.firstMatch(lines[i + 1]);
        if (nextMatch != null) {
          final val = _parseNumber(nextMatch.group(1));
          if (_isValidAmount(val)) return val;
        }
      }
    }

    // Tier 4: 银行短信/通知动账动词（融合 AutoAccounting 银行短信模板，兼容转入/存入/汇入/代发/收入(工资)等；
    // 严格限制同行空白 `[ \t]*` 并排除 `天/小时/积分/件/次/%` 等非金额单位，防止「申请退款\n7天无理由退货」误抓 7 元）
    final verbPattern = RegExp(
      r'(?:消费|支出|扣款|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|支付|付款|跨行转出|他行转出|转出|转支|支取|取款|汇出|跨行转入|他行转入|转入|存入|汇入|收入(?:\([^)\n]{1,12}\)|（[^）\n]{1,12}）)?|代发(?:工资|薪资)?|收款|入账|退回|退款)[ \t]*(?:人民币|RMB|CNY|¥)?[ \t]*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)(?![_\-\d天日小时分钟秒月年次件个份笔积分折%期])[ \t]*元?',
    );
    for (final match in verbPattern.allMatches(fullText)) {
      final prefix = _clausePrefix(fullText, match.start);
      if (_isNoiseAmountContext(prefix, match.group(0) ?? '')) continue;
      final value = _parseNumber(match.group(1));
      if (_isValidAmount(value)) return value;
    }

    // Tier 5: 应付金额 / 总价 / 人民币（受噪声上下文约束，绝不抢「实付款」）
    final tier5Fallback = <RegExp>[
      RegExp(r'(?:应付金额|总价)\s*[:：]?\s*[¥\-]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)'),
      RegExp(r'(?:人民币|RMB|CNY)\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)\s*元?'),
    ];
    for (final pattern in tier5Fallback) {
      for (final match in pattern.allMatches(fullText)) {
        final prefix = _clausePrefix(fullText, match.start);
        if (_isNoiseAmountContext(prefix, match.group(0) ?? '')) continue;
        final value = _parseNumber(match.group(1));
        if (_isValidAmount(value)) return value;
      }
    }

    // 2. 逐行扫描货币符号（¥28.50 / -28.50 / 28.50元），按上下文打分选出最可能的金额（兼容跨行「可用余额\n115,000.00元」）
    double? bestAmount;
    int bestScore = -999;

    final currencyRegex = RegExp(
      r'(¥|(?<![\dA-Za-z])[\-+])\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)(?![\-/年月日])|(\d{1,7}(?:,\d{3})*\.\d{2})\s*元?',
    );

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (_isPureTimeOrDate(line)) continue;
      final prevLine = i > 0 ? lines[i - 1] : '';

      for (final match in currencyRegex.allMatches(line)) {
        final sign = match.group(1);
        final rawNumber = match.group(2) ?? match.group(3);
        final value = _parseNumber(rawNumber);
        if (!_isValidAmount(value)) continue;

        final beforeMatch = _clausePrefix(line, match.start);
        final prevEndsNoise = match.start <= 4 &&
            prevLine.isNotEmpty &&
            _endsWithNoiseAmountContext(prevLine);
        final matchHasNoise = prevEndsNoise ||
            _isNoiseAmountContext(beforeMatch, match.group(0) ?? '');

        var score = 0;
        if (sign == '¥') score += 35;
        if (sign == '-') score += 25;
        if (rawNumber != null && rawNumber.contains('.')) score += 20;
        if (line.trim() == match.group(0)?.trim()) score += 25; // 独立大字金额行
        if (matchHasNoise) score -= 80;

        // 上一行是“支付成功/付款成功/实付款/收款成功”等，高度加分
        if (i > 0 &&
            RegExp(r'支付成功|付款成功|交易成功|收款成功|收款到账|实付|向.+付款|收款方|付款方|转账')
                .hasMatch(prevLine)) {
          score += 40;
        }
        // 下一行是“付款方式/零钱/完成/已收款/已被接收”
        if (i + 1 < lines.length &&
            RegExp(r'付款方式|支付方式|零钱|花呗|银行|完成|已收款|已被接收|已收钱|已存入零钱|转账')
                .hasMatch(lines[i + 1])) {
          score += 25;
        }

        if (score >= bestScore) {
          bestScore = score;
          bestAmount = value;
        }
      }
    }

    if (bestAmount != null && bestScore > -10) {
      return bestAmount;
    }

    // 3. 兜底：匹配“xx元”
    final yuanMatches =
        RegExp(r'(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)\s*元').allMatches(fullText);
    for (final match in yuanMatches) {
      final prefix = _clausePrefix(fullText, match.start);
      if (_isNoiseAmountContext(prefix, match.group(0) ?? '')) continue;
      final value = _parseNumber(match.group(1));
      if (_isValidAmount(value)) return value;
    }

    return null;
  }

  String _extractMerchant(
    String fullText,
    List<String> lines,
    String paymentMethod, {
    TransactionType type = TransactionType.expense,
  }) {
    // 0. 聊天转账/收款截图（如微信/QQ 聊天窗口）：顶部导航栏第一条有效名称即为对方昵称（如「好友A_Dante」）
    if (isChatTransferScreen(fullText)) {
      final chatPeer = _extractChatCounterpartyName(lines);
      if (chatPeer != null) return chatPeer;
    }

    // 1. 带明确标签的商户/付款方/收款方名（兼容微信待收款/已收钱标题、扫码付款「扫二维码付款-给XXX」、支付宝详情页、收款页、美团到店「门店」与各大银行动账通知）
    final labeledPatterns = <RegExp>[
      RegExp(
        r'(?:^|\n)\s*等?待(?![你我您对方])([^\n¥￥:：]{2,28}?)(?:确认)?(?:收款|收钱)\s*(?:\n|$)',
      ),
      RegExp(
        r'(?:^|\n)\s*(?!(?:你|我|您|对方|微信|支付宝|QQ|转账|扫码|二维码))([^\n¥￥:：]{2,28}?)(?:已收钱|已收款)\s*(?:\n|$)',
      ),
      RegExp(
        r'(?:扫二维码付款|二维码付款|扫码付款|微信转账|支付宝转账|转账|付款)\s*[\-—·\s]*\s*(?:转给|给)\s*([^\n,，。¥]{2,28})',
      ),
      RegExp(
        r'(?:扫二维码付款|二维码付款|扫码付款)\s*[\-—·]\s*([^\n,，。¥]{2,28})',
      ),
      RegExp(
        r'(?:扫二维码收款|二维码收款|转账|收款)\s*[\-—·\s]*\s*来自\s*([^\n,，。¥]{2,28})',
      ),
      RegExp(
        r'(?:付款方户名|付款方|付款人|转账人|打款人|发红包人|转出方|收款方全称|收款方|商户全称|商户名称|商家|商户|对方户名|对方名称|消费场所|收款人|付款给|收款商户|交易商户|商品说明|交易摘要|摘要|汇款附言|转账附言|附言)\s*[:：]\s*([^\n,，。]{2,32})',
      ),
      RegExp(
        r'(?:^|\n)\s*(?:付款方户名|付款方|收款方全称|收款方|商户全称|商户名称|对方户名|对方名称|消费场所|收款商户|交易商户)\s+([^\n,，。]{2,32})',
      ),
      RegExp(r'([^\n,，。¥]{2,20}?)\s*(?:向你付款|给你转账|发来红包)'),
      RegExp(r'(?:^|\n)门店\s*[:：\s]\s*([^\n,，。]{2,32})'),
      RegExp(r'向\s*([^\n,，。¥]{2,24}?)\s*(?:付款|支付|转账)'),
      RegExp(r'在\s*([^\n,，。¥]{2,24}?)\s*(?:消费|支付|支出|付款)'),
    ];

    for (var i = 0; i < labeledPatterns.length; i++) {
      final pattern = labeledPatterns[i];
      final match = pattern.firstMatch(fullText);
      if (match != null) {
        final candidate = _cleanMerchant(match.group(1)!);
        if (candidate.isNotEmpty) {
          // 空格分隔的二维表行匹配（索引 6）额外要求通过商户名合理性检查，避免误抓界面标签
          if (i == 6 && !_isLikelyMerchantLine(candidate)) continue;
          return candidate;
        }
      }
    }

    // 1.1 银行动账短信方括号/括号摘要（如「8,600.00元[工资129_2026-11月工资]」「收入(代发工资)10,200.00元」）
    final bankMemo = _extractBankSmsMemoMerchant(fullText);
    if (bankMemo != null) return bankMemo;

    // 1.2 收款通知/收款详情里的「来自 XXX」（排除系统备注）
    if (type == TransactionType.income) {
      final fromMatch = RegExp(r'来自\s*([^\n,，。¥]{2,24})').firstMatch(fullText);
      if (fromMatch != null) {
        final candidate = _cleanMerchant(fromMatch.group(1)!);
        if (candidate.isNotEmpty && _isLikelyMerchantLine(candidate)) {
          return candidate;
        }
      }
    }

    // 1.3 网约车行程/费用说明页专属品牌识别（防止滴滴车费卫士/行程已结束页误抓地图地名或下车酒店名）
    if (RegExp(r'滴滴出行|滴滴打车|滴滴包车|车费卫士|行程费用无异常').hasMatch(fullText) ||
        (RegExp(r'行程已结束|先乘车后付款').hasMatch(fullText) &&
            RegExp(r'快车|专车|出租车|特惠快车|全程[\d.]+公里|实际路线|费用明细|呼叫返程')
                .hasMatch(fullText))) {
      if (fullText.contains('高德打车')) return '高德打车';
      if (fullText.contains('T3出行')) return 'T3出行';
      if (fullText.contains('曹操出行')) return '曹操出行';
      if (fullText.contains('享道出行')) return '享道出行';
      return '滴滴出行';
    }

    // 1.5 跨平台通用电商/外卖店铺头行：带店铺后缀（旗舰店/超市/小百货/水果/KTV/分店括号）或带右箭头「>」的店名行
    final storeSuffixRegex = RegExp(
      r'(?:旗舰店|专卖店|自营店|首府店|官方店|专营店|小百货|百货|超市|便利店|药房|大药房|水果|餐厅|饭店|面馆|咖啡|奶茶|火锅|烧烤|KTV|影城|酒店|店[\)）]?)$',
      caseSensitive: false,
    );
    for (final line in lines) {
      if (RegExp(r'^\d{1,2}:\d{2}\s+').hasMatch(line)) continue;
      final cleaned = _cleanMerchant(line);
      if (storeSuffixRegex.hasMatch(cleaned) &&
          _isLikelyMerchantLine(cleaned)) {
        return cleaned;
      }
    }
    for (final line in lines) {
      if (RegExp(r'[>›»]\s*$').hasMatch(line)) {
        final cleaned = _cleanMerchant(line);
        if (_isLikelyMerchantLine(cleaned) &&
            !RegExp(
              r'明细|保障|依据|优惠|价保|退货|退换|付款|套餐|星礼|必看|白条|签收|详情|查看|进店|可抵|金币|计价规则|费用明细|去申请|商家订单|开票|服务记录|服务保障|立减|满减|券',
            ).hasMatch(cleaned) &&
            !RegExp(r'\d+(?:\.\d+)?\s*元|¥\s*\d').hasMatch(cleaned)) {
          return cleaned;
        }
      }
    }

    // 2. 独立大字金额行上方一行（兼容微信/支付宝「支付成功」与「历史账单详情」两种布局）
    final standaloneAmountLine =
        RegExp(r'^[¥\-+]\s*\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?$');
    for (var i = 1; i < lines.length; i++) {
      if (standaloneAmountLine.hasMatch(lines[i])) {
        final candidate = _cleanMerchant(lines[i - 1]);
        if (_isLikelyMerchantLine(candidate)) {
          return candidate;
        }
      }
    }

    // 3. 微信/支付宝“支付成功”页面结构：支付成功 → 商户名 → ¥金额（或金额后紧跟商户）
    for (var i = 0; i < lines.length; i++) {
      if (RegExp(r'支付成功|付款成功|交易成功').hasMatch(lines[i])) {
        for (var offset = 1; offset <= 3 && i + offset < lines.length; offset++) {
          final candidate = _cleanMerchant(lines[i + offset]);
          if (_isLikelyMerchantLine(candidate)) {
            return candidate;
          }
        }
      }
    }

    // 4. 退而求其次：找第一条有意义的中文/英文店名行
    for (final line in lines) {
      final candidate = _cleanMerchant(line);
      if (_isLikelyMerchantLine(candidate)) {
        return candidate;
      }
    }

    return type == TransactionType.income
        ? (paymentMethod == '其他支付' ? '收款入账' : '$paymentMethod收款')
        : (paymentMethod == '其他支付' ? '日常消费' : '$paymentMethod消费');
  }

  /// 解析聊天截图顶部导航栏标题（返回行号、标题及是否为群聊 `(人数)`）。
  ({int index, String name, bool isGroup})? _extractChatHeader(
    List<String> lines,
  ) {
    final limit = lines.length < 8 ? lines.length : 8;
    for (var i = 0; i < limit; i++) {
      final raw = lines[i].trim();
      if (raw.isEmpty) continue;
      // 跳过状态栏时间、电量、返回箭头/未读角标、省略号与日期分隔行
      if (_isPureTimeOrDate(raw)) continue;
      if (RegExp(r'^[<＜‹>\.\s·•…\d%]+$').hasMatch(raw)) continue;
      if (RegExp(r'^(?:5G|4G|3G|LTE|Wi-?Fi|中国移动|中国联通|中国电信)$',
              caseSensitive: false)
          .hasMatch(raw)) {
        continue;
      }
      if (RegExp(r'^\d{1,2}月\d{1,2}日').hasMatch(raw)) continue;
      if (RegExp(r'^(?:昨天|前天|星期|周[一二三四五六日天])').hasMatch(raw)) continue;

      final cleaned = raw
          .replaceFirst(RegExp(r'^[<＜‹]\s*\d*\s*'), '')
          .replaceFirst(RegExp(r'\s*[…\.]{2,}\s*$'), '')
          .trim();
      if (cleaned.length < 2 || cleaned.length > 32) continue;
      if (RegExp(r'[。？！?!¥￥]').hasMatch(cleaned)) continue;
      final isGroup = RegExp(r'[\(（]\d+[\)）]\s*$').hasMatch(cleaned);
      if (isGroup) {
        return (index: i, name: cleaned, isGroup: true);
      }
      if (cleaned.length <= 24 && _isLikelyMerchantLine(cleaned)) {
        return (index: i, name: cleaned, isGroup: false);
      }
    }
    return null;
  }

  /// 从微信/QQ/支付宝单聊截图顶部导航栏提取对方昵称（群聊标题不充当收款对象）。
  String? _extractChatCounterpartyName(List<String> lines) {
    final header = _extractChatHeader(lines);
    if (header == null || header.isGroup) return null;
    return header.name;
  }

  DateTime? _extractTransactionTime(List<String> lines, DateTime now) {
    DateTime? bestDate;
    int bestScore = -999;

    final maxFuture = now.add(const Duration(days: 1));
    const minYear = 2015;
    final maxYear = now.year + 1;

    final fullDateTimeRegex = RegExp(
      r'(?<!\d)(20\d{2})\s*[-/\.年]\s*(\d{1,2})\s*[-/\.月]\s*(\d{1,2})\s*日?[T\s]*(?:(?:星期|周)[一二三四五六日天]\s*)?(上午|下午|晚上|中午|凌晨)?\s*(\d{1,2})\s*[:：时]\s*(\d{2})(?:\s*[:：分]\s*(\d{2})\s*秒?)?(?!\d)',
    );
    final monthDayTimeRegex = RegExp(
      r'(?<![\d\-/\.年])(\d{1,2})\s*(?:[-/]|月)\s*(\d{1,2})\s*日?\s*(?:(?:星期|周)[一二三四五六日天]\s*)?(上午|下午|晚上|中午|凌晨)?\s*(\d{1,2})\s*[:：时]\s*(\d{2})(?:\s*[:：分]\s*(\d{2})\s*秒?)?(?!\d)',
    );
    final relativeDayTimeRegex = RegExp(
      r'(今天|今日|昨天|昨日|前天|前日)\s*(上午|下午|晚上|中午|凌晨)?\s*(\d{1,2})\s*[:：时]\s*(\d{2})(?:\s*[:：分]\s*(\d{2})\s*秒?)?(?!\d)',
    );
    final dayTimeRegex = RegExp(
      r'(?<![\d月])(\d{1,2})\s*日\s*(上午|下午|晚上|中午|凌晨)?\s*(\d{1,2})\s*[:：时]\s*(\d{2})(?:\s*[:：分]\s*(\d{2})\s*秒?)?(?!\d)',
    );
    final fullDateOnlyRegex = RegExp(
      r'(?<!\d)(20\d{2})\s*[-/\.年]\s*(\d{1,2})\s*[-/\.月]\s*(\d{1,2})\s*日?(?!\d)',
    );
    final labeledTimeOnlyRegex = RegExp(
      r'(?<![\d:：])(上午|下午|晚上|中午|凌晨)?\s*(\d{1,2})\s*[:：时]\s*(\d{2})(?:\s*[:：分]\s*(\d{2})\s*秒?)?(?!\d)',
    );

    void consider({
      required DateTime? candidate,
      required int baseScore,
      required bool hasSeconds,
      required String line,
      required String prevLine,
      required int matchStart,
      required int matchEnd,
    }) {
      if (candidate == null) return;
      if (candidate.year < minYear || candidate.year > maxYear) return;
      if (candidate.isAfter(maxFuture)) return;

      if (_isNoiseTimeContext(line, prevLine, matchStart, matchEnd)) return;

      final labelBonus = _timeLabelBonus(line, prevLine, matchStart);
      final score = baseScore + labelBonus + (hasSeconds ? 5 : 0);
      if (score > bestScore) {
        bestScore = score;
        bestDate = candidate;
      }
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final prevLine = i > 0 ? lines[i - 1] : '';
      var matchedDateOnLine = false;

      // 1. 完整年月日 + 时分(秒)
      for (final m in fullDateTimeRegex.allMatches(line)) {
        matchedDateOnLine = true;
        final year = int.tryParse(m.group(1) ?? '');
        final month = int.tryParse(m.group(2) ?? '');
        final day = int.tryParse(m.group(3) ?? '');
        final hour = _adjustHourForMeridiem(
          int.tryParse(m.group(5) ?? ''),
          m.group(4),
        );
        final minute = int.tryParse(m.group(6) ?? '');
        final second = int.tryParse(m.group(7) ?? '0') ?? 0;
        final dt = _buildValidDateTime(year, month, day, hour, minute, second);
        consider(
          candidate: dt,
          baseScore: 60,
          hasSeconds: m.group(7) != null,
          line: line,
          prevLine: prevLine,
          matchStart: m.start,
          matchEnd: m.end,
        );
      }

      // 2. 月日 + 时分(秒)（自动补全年份，若落到未来则回退一年）
      for (final m in monthDayTimeRegex.allMatches(line)) {
        matchedDateOnLine = true;
        final month = int.tryParse(m.group(1) ?? '');
        final day = int.tryParse(m.group(2) ?? '');
        final hour = _adjustHourForMeridiem(
          int.tryParse(m.group(4) ?? ''),
          m.group(3),
        );
        final minute = int.tryParse(m.group(5) ?? '');
        final second = int.tryParse(m.group(6) ?? '0') ?? 0;
        var dt = _buildValidDateTime(now.year, month, day, hour, minute, second);
        if (dt == null || dt.isAfter(maxFuture)) {
          dt = _buildValidDateTime(
            now.year - 1,
            month,
            day,
            hour,
            minute,
            second,
          );
        }
        consider(
          candidate: dt,
          baseScore: 45,
          hasSeconds: m.group(6) != null,
          line: line,
          prevLine: prevLine,
          matchStart: m.start,
          matchEnd: m.end,
        );
      }

      // 3. 相对日期（今天/昨天/前天）+ 时分(秒)
      for (final m in relativeDayTimeRegex.allMatches(line)) {
        matchedDateOnLine = true;
        final cue = m.group(1) ?? '';
        final dayOffset = (cue == '昨天' || cue == '昨日')
            ? -1
            : (cue == '前天' || cue == '前日')
                ? -2
                : 0;
        final baseDay = DateTime(now.year, now.month, now.day)
            .add(Duration(days: dayOffset));
        final hour = _adjustHourForMeridiem(
          int.tryParse(m.group(3) ?? ''),
          m.group(2),
        );
        final minute = int.tryParse(m.group(4) ?? '');
        final second = int.tryParse(m.group(5) ?? '0') ?? 0;
        final dt = _buildValidDateTime(
          baseDay.year,
          baseDay.month,
          baseDay.day,
          hour,
          minute,
          second,
        );
        consider(
          candidate: dt,
          baseScore: 40,
          hasSeconds: m.group(5) != null,
          line: line,
          prevLine: prevLine,
          matchStart: m.start,
          matchEnd: m.end,
        );
      }

      // 4. 仅“XX日 HH:mm”（银行扣款短信常见格式，自动补全年/月，未来则回退一个月）
      for (final m in dayTimeRegex.allMatches(line)) {
        matchedDateOnLine = true;
        final day = int.tryParse(m.group(1) ?? '');
        final hour = _adjustHourForMeridiem(
          int.tryParse(m.group(3) ?? ''),
          m.group(2),
        );
        final minute = int.tryParse(m.group(4) ?? '');
        final second = int.tryParse(m.group(5) ?? '0') ?? 0;
        var dt = _buildValidDateTime(
          now.year,
          now.month,
          day,
          hour,
          minute,
          second,
        );
        if (dt == null || dt.isAfter(maxFuture)) {
          final prevMonth = DateTime(now.year, now.month - 1, 1);
          dt = _buildValidDateTime(
            prevMonth.year,
            prevMonth.month,
            day,
            hour,
            minute,
            second,
          );
        }
        consider(
          candidate: dt,
          baseScore: 35,
          hasSeconds: m.group(5) != null,
          line: line,
          prevLine: prevLine,
          matchStart: m.start,
          matchEnd: m.end,
        );
      }

      // 5. 仅完整日期（YYYY-MM-DD / YYYY年M月D日，无具体时分时默认 12:00）
      if (!matchedDateOnLine) {
        for (final m in fullDateOnlyRegex.allMatches(line)) {
          matchedDateOnLine = true;
          final year = int.tryParse(m.group(1) ?? '');
          final month = int.tryParse(m.group(2) ?? '');
          final day = int.tryParse(m.group(3) ?? '');
          final dt = _buildValidDateTime(year, month, day, 12, 0, 0);
          consider(
            candidate: dt,
            baseScore: 25,
            hasSeconds: false,
            line: line,
            prevLine: prevLine,
            matchStart: m.start,
            matchEnd: m.end,
          );
        }
      }

      // 6. 带明确时间标签的纯时分，或银行短信中紧邻动账动词的纯时分（如「08:50转入」，绝不误伤状态栏时钟）
      if (!matchedDateOnLine) {
        final bankInlineClockRegex = RegExp(
          r'^\s*(?:转入|转出|消费|支出|扣款|收入|入账|存入|汇入|汇出|快捷支付|银联消费|网上支付|POS消费|代扣|支取|代发)',
        );
        for (final m in labeledTimeOnlyRegex.allMatches(line)) {
          final labelBonus = _timeLabelBonus(line, prevLine, m.start);
          final afterText = line.substring(m.end);
          final isBankInlineClock = bankInlineClockRegex.hasMatch(afterText);
          if (labelBonus <= 0 && !isBankInlineClock) continue;
          final hour = _adjustHourForMeridiem(
            int.tryParse(m.group(2) ?? ''),
            m.group(1),
          );
          final minute = int.tryParse(m.group(3) ?? '');
          final second = int.tryParse(m.group(4) ?? '0') ?? 0;
          final dt = _buildValidDateTime(
            now.year,
            now.month,
            now.day,
            hour,
            minute,
            second,
          );
          if (dt != null && !dt.isAfter(now.add(const Duration(minutes: 10)))) {
            consider(
              candidate: dt,
              baseScore: isBankInlineClock ? 28 : 20,
              hasSeconds: m.group(4) != null,
              line: line,
              prevLine: prevLine,
              matchStart: m.start,
              matchEnd: m.end,
            );
          }
        }
      }
    }

    return bestDate;
  }

  int? _adjustHourForMeridiem(int? rawHour, String? meridiem) {
    if (rawHour == null) return null;
    if (meridiem == null || meridiem.isEmpty) return rawHour;
    if (meridiem == '下午' || meridiem == '晚上') {
      if (rawHour >= 1 && rawHour <= 11) return rawHour + 12;
    } else if (meridiem == '中午') {
      if (rawHour >= 1 && rawHour <= 5) return rawHour + 12;
    } else if (meridiem == '凌晨' || meridiem == '上午') {
      if (rawHour == 12) return 0;
    }
    return rawHour;
  }

  DateTime? _buildValidDateTime(
    int? year,
    int? month,
    int? day,
    int? hour,
    int? minute,
    int second,
  ) {
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null) {
      return null;
    }
    if (month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        second < 0 ||
        second > 59) {
      return null;
    }
    final dt = DateTime(year, month, day, hour, minute, second);
    if (dt.year != year || dt.month != month || dt.day != day) {
      return null;
    }
    return dt;
  }

  bool _isNoiseTimeContext(
    String line,
    String prevLine,
    int matchStart,
    int matchEnd,
  ) {
    final left = (matchStart - 16).clamp(0, line.length);
    final right = (matchEnd + 8).clamp(0, line.length);
    final localWindow = line.substring(left, right);
    if (_noiseTimeLabels.any(localWindow.contains)) {
      return true;
    }
    if (matchStart <= 2 &&
        prevLine.isNotEmpty &&
        prevLine.length <= 14 &&
        _noiseTimeLabels.any(prevLine.contains)) {
      return true;
    }
    return false;
  }

  int _timeLabelBonus(String line, String prevLine, int matchStart) {
    final left = (matchStart - 18).clamp(0, line.length);
    final before = line.substring(left, matchStart);
    if (_strongTimeLabels.any(before.contains)) return 50;
    if (matchStart <= 2 &&
        prevLine.isNotEmpty &&
        prevLine.length <= 14 &&
        _strongTimeLabels.any(prevLine.contains)) {
      return 45;
    }
    if (_mediumTimeLabels.any(before.contains)) return 30;
    if (matchStart <= 2 &&
        prevLine.isNotEmpty &&
        prevLine.length <= 14 &&
        _mediumTimeLabels.any(prevLine.contains)) {
      return 25;
    }
    return 0;
  }

  /// 仅用「已提纯的商户名本身」（绝不扫描整页 OCR 原文）匹配内置中文商户词库，
  /// 供 AI 极速快车道判断是否真正认识该商户，防止页面噪音词（如「话费券」「地图酒店名」）误触快车道跳过 AI。
  bool hasConcreteMerchantLexiconHit(String merchant) {
    final trimmed = merchant.trim();
    if (trimmed.isEmpty) return false;
    if (!TransactionDeduplicator.isLearnableMerchant(trimmed)) return false;
    if (TransactionDeduplicator.isMultiCategoryPlatform(trimmed)) return false;
    final lower = trimmed.toLowerCase();
    for (final keywords in _categoryKeywords.values) {
      for (final keyword in keywords) {
        final k = keyword.toLowerCase();
        if (k.length >= 2 && lower.contains(k)) {
          return true;
        }
      }
    }
    return false;
  }

  /// 判断当前截屏是否属于广告/推荐货架、复杂多栏费用页、群收款或综合电商平台页；
  /// 这类页面即使离线规则已给出兜底结果，在开启 AI / 视觉识图时仍应交由 AI 复核（除非商户已在熟客记忆中）。
  bool isComplexPageForFastTrack(String rawText) {
    final normalized = _normalizeText(rawText);
    return RegExp(
      r'淘金币|限时领取|可抵|无门槛|最高抵|猜你喜欢|为你推荐|安心权益|爆品团|超20分钟免单|百亿补贴|'
      r'群收款|活动收款|均摊为|预估费用|实际费用|一口价|查看计价规则|费用明细|行程已结束|车费卫士|'
      r'淘宝|天猫|京东|拼多多|抖音|美团|饿了么|闲鱼|得物|唯品会',
    ).hasMatch(normalized);
  }

  /// 供 AI 后置方向纠偏时重新匹配与最终收支方向一致的分类。
  ExpenseCategory inferCategoryFor({
    required String merchant,
    required String text,
    required TransactionType type,
    required List<ExpenseCategory> categories,
    Map<String, String> merchantRules = const {},
  }) =>
      _inferCategory(
        merchant: merchant,
        text: text,
        type: type,
        categories: categories,
        merchantRules: merchantRules,
      );

  ExpenseCategory _inferCategory({
    required String merchant,
    required String text,
    required TransactionType type,
    required List<ExpenseCategory> categories,
    Map<String, String> merchantRules = const {},
  }) {
    final matchingTypeCats = categories.where((c) => c.type == type).toList();
    final pool = matchingTypeCats.isNotEmpty ? matchingTypeCats : categories;
    final lowerText = text.toLowerCase();

    // 0. 最高优先级：用户历史「商户 → 分类」记忆学习（跳过旧版残留的 other 兜底规则，避免锁死 420+ 中文词库）
    if (merchantRules.isNotEmpty) {
      final normKey = TransactionDeduplicator.normalizeMerchantKey(merchant);
      final exactCatId = normKey.isEmpty ? null : merchantRules[normKey];
      if (exactCatId != null && exactCatId != 'other') {
        final exactCat = pool.where((c) => c.id == exactCatId).firstOrNull;
        if (exactCat != null) return exactCat;
      }

      String? bestRuleKey;
      String? bestCatId;
      for (final entry in merchantRules.entries) {
        if (entry.key.length < 2 || entry.value == 'other') continue;
        final matches = (normKey.isNotEmpty && normKey.contains(entry.key)) ||
            lowerText.contains(entry.key);
        if (matches &&
            (bestRuleKey == null || entry.key.length > bestRuleKey.length)) {
          final exists = pool.any((c) => c.id == entry.value);
          if (exists) {
            bestRuleKey = entry.key;
            bestCatId = entry.value;
          }
        }
      }
      if (bestCatId != null) {
        final matched = pool.where((c) => c.id == bestCatId).firstOrNull;
        if (matched != null) return matched;
      }
    }

    // 1. 优先直接匹配用户自定义分类名
    for (final cat in pool) {
      if (lowerText.contains(cat.name.toLowerCase())) {
        return cat;
      }
    }

    ExpenseCategory? matchBestByLexicon(String haystack) {
      ExpenseCategory? bestCat;
      var bestLen = 0;
      for (final entry in _categoryKeywords.entries) {
        final target = pool.where((c) => c.id == entry.key).firstOrNull;
        if (target == null) continue;
        for (final keyword in entry.value) {
          final k = keyword.toLowerCase();
          if (k.length > bestLen && haystack.contains(k)) {
            bestLen = k.length;
            bestCat = target;
          }
        }
      }
      return bestCat;
    }

    // 2. 若商户名是具体商户（非泛化兜底词且非综合大平台），先按商户名最长词条精准定类（如「京东健康」优先于「京东」）
    final lowerMerchant = merchant.toLowerCase();
    if (lowerMerchant.isNotEmpty &&
        TransactionDeduplicator.isLearnableMerchant(merchant) &&
        !TransactionDeduplicator.isMultiCategoryPlatform(merchant)) {
      final byMerchant = matchBestByLexicon(lowerMerchant);
      if (byMerchant != null) return byMerchant;
    }

    // 3. 再按最长关键词优先匹配全文词库（避免短词如「京东/美团」误覆盖「京东健康/美团酒店/美团单车」）
    final byFullText = matchBestByLexicon(lowerText);
    if (byFullText != null) return byFullText;

    // 兜底分类
    if (type == TransactionType.income) {
      return pool.where((c) => c.id == 'refund').firstOrNull ?? pool.first;
    }
    return pool.where((c) => c.id == 'other').firstOrNull ?? pool.last;
  }

  String _clausePrefix(String text, int start) {
    final left = (start - 20).clamp(0, text.length);
    final raw = text.substring(left, start);
    // 若换行前刚好是「可用余额 / 余额 / 可用额度 / 原价」等标签，跨行保留以便识别跨行噪声金额
    final nlIdx = raw.lastIndexOf('\n');
    if (nlIdx >= 0 && raw.substring(nlIdx + 1).trim().length <= 4) {
      final beforeNl = raw.substring(0, nlIdx);
      final prevSep = beforeNl.lastIndexOf(RegExp(r'[,，。；;\n]'));
      final prevClause =
          prevSep >= 0 ? beforeNl.substring(prevSep + 1) : beforeNl;
      if (_endsWithNoiseAmountContext(prevClause)) {
        return prevClause;
      }
    }
    final sepIndex = raw.lastIndexOf(RegExp(r'[,\n。；;]'));
    return sepIndex >= 0 ? raw.substring(sepIndex + 1) : raw;
  }

  bool _endsWithNoiseAmountContext(String line) {
    final trimmed = line.trim().replaceAll(RegExp(r'[\s:：¥￥]+$'), '');
    if (trimmed.isEmpty) return false;
    return _noiseAmountContexts.any(trimmed.endsWith);
  }

  bool _isAsciiAlnum(int codeUnit) {
    return (codeUnit >= 48 && codeUnit <= 57) ||
        (codeUnit >= 65 && codeUnit <= 90) ||
        (codeUnit >= 97 && codeUnit <= 122);
  }

  bool _isSmsChromeLine(String line) {
    final t = line.trim();
    if (t.isEmpty) return true;
    if (RegExp(r'^[+＋\-—·•・|｜/\\<>＜＞‹›»()\s]{1,5}$').hasMatch(t)) {
      return true;
    }
    return RegExp(
      r'^(?:信息\s*[·•・\.\s]?\s*短信|短信\s*/\s*彩信|iMessage|SMS|发短信|输入信息|已读|已送达|未读|通过短信发送)$',
      caseSensitive: false,
    ).hasMatch(t);
  }

  bool _isSmsTimeDivider(String line, {bool allowBareClock = true}) {
    final t = line.trim();
    if (allowBareClock &&
        RegExp(r'^(?:上午|下午|晚上|中午|凌晨)?\s*\d{1,2}:\d{2}$').hasMatch(t)) {
      return true;
    }
    if (RegExp(
      r'^(?:今天|今日|昨天|昨日|前天|前日|星期[一二三四五六日天]|周[一二三四五六日天])\s*(?:上午|下午|晚上|中午|凌晨)?\s*\d{1,2}:\d{2}$',
    ).hasMatch(t)) {
      return true;
    }
    if (RegExp(
      r'^(?:20\d{2}年)?\d{1,2}月\d{1,2}日\s*(?:(?:星期|周)[一二三四五六日天]\s*)?(?:上午|下午|晚上|中午|凌晨)?\s*\d{1,2}:\d{2}$',
    ).hasMatch(t)) {
      return true;
    }
    if (RegExp(r'^20\d{2}[-/\.]\d{1,2}[-/\.]\d{1,2}\s+\d{1,2}:\d{2}$')
        .hasMatch(t)) {
      return true;
    }
    return false;
  }

  bool _hasBankSmsBodyCue(String text) {
    return RegExp(
      r'尾号\s*\d{4}|您尾号|您账户|您的?(?:借记卡|储蓄卡|信用卡|银行卡|账户)|人民币活期|可用余额|当前余额|活期余额|交易后余额|账户余额|可用额度|【[^】]{2,14}(?:银行|信用卡|农商|邮储|招行|工行|建行|农行|中行|交行|浦发|广发|中信|兴业|光大|民生|华夏)[^】]{0,6}】',
    ).hasMatch(text);
  }

  String _joinWrappedSmsLines(List<String> bodyLines) {
    final buf = StringBuffer();
    for (final raw in bodyLines) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      if (buf.isNotEmpty) {
        final prev = buf.toString();
        final prevLast = prev.codeUnitAt(prev.length - 1);
        final nextFirst = part.codeUnitAt(0);
        if (_isAsciiAlnum(prevLast) && _isAsciiAlnum(nextFirst)) {
          buf.write(' ');
        }
      }
      buf.write(part);
    }
    return buf.toString().trim();
  }

  /// 将银行短信对话流截图按时间分隔行与短信签名拆分为独立气泡（由上到下：旧 → 新）。
  List<({String? timeLine, String body, String? threadBankHint})>
      _extractBankSmsBlocks(List<String> lines) {
    if (lines.isEmpty) return const [];
    final joined = lines.join('\n');
    if (isChatTransferScreen(joined)) return const [];
    if (RegExp(
      r'交易单号|商户单号|订单号|订单编号|当前状态|收单机构|商户全称|收款方全称|账单详情|实付款|实付金额|支付成功|付款成功|交易成功|付款方式|支付方式|微信支付凭证',
    ).hasMatch(joined)) {
      return const [];
    }
    if (!_hasBankSmsBodyCue(joined)) return const [];

    String? headerBankHint;
    final blocks =
        <({String? timeLine, String body, String? threadBankHint})>[];
    String? pendingTime;
    var currentBody = <String>[];

    void flush() {
      if (currentBody.isEmpty) return;
      final body = _joinWrappedSmsLines(currentBody);
      if (body.isNotEmpty) {
        blocks.add((
          timeLine: pendingTime,
          body: body,
          threadBankHint: headerBankHint,
        ));
      }
      currentBody = <String>[];
      pendingTime = null;
    }

    final topHeaderNoise = RegExp(
      r'^(?:[<＜‹]\s*\d*|\d{1,3}|100%?|\d{1,2}:\d{2}|5G|4G|3G|LTE|Wi-?Fi|中国移动|中国联通|中国电信|955\d{2}\s*[>›»]?)$',
      caseSensitive: false,
    );
    final leadingSigRegex = RegExp(r'^【[^】]{2,16}】');
    final trailingSigRegex = RegExp(r'【[^】]{2,16}】\s*$');
    final pureSigRegex = RegExp(r'^【[^】]{2,16}】$');
    final smsOpenerRegex = RegExp(
      r'^(?:您尾号|您账户|您的?(?:借记卡|储蓄卡|信用卡|银行卡|尾号|账户)|尊敬的客户)',
    );

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (_isSmsChromeLine(line)) continue;

      if (i < 8 && headerBankHint == null) {
        final codeBank = _extractBankFromShortcode(line);
        if (codeBank != null) headerBankHint = codeBank;
      }

      if (blocks.isEmpty &&
          currentBody.isEmpty &&
          pendingTime == null &&
          i < 8 &&
          topHeaderNoise.hasMatch(line)) {
        continue;
      }

      if (_isSmsTimeDivider(line, allowBareClock: i >= 3)) {
        flush();
        pendingTime = line;
        continue;
      }

      if (pureSigRegex.hasMatch(line)) {
        if (currentBody.isNotEmpty &&
            RegExp(r'[元。]|余额|额度|转入|转出|消费|支出|扣款|下载|提醒')
                .hasMatch(currentBody.last)) {
          currentBody.add(line);
          flush();
        } else {
          flush();
          currentBody.add(line);
        }
        continue;
      }

      final startsWithSig = leadingSigRegex.hasMatch(line);
      final startsWithOpener = smsOpenerRegex.hasMatch(line);
      if ((startsWithSig || startsWithOpener) && currentBody.isNotEmpty) {
        flush();
      }

      currentBody.add(line);

      if (!startsWithSig && trailingSigRegex.hasMatch(line)) {
        flush();
      }
    }
    flush();

    if (blocks.isEmpty) return const [];
    final threadBank = headerBankHint ??
        blocks
            .map((b) => _extractNormalizedBank(b.body))
            .whereType<String>()
            .lastOrNull;
    return blocks
        .map(
          (b) => (
            timeLine: b.timeLine,
            body: b.body,
            threadBankHint: b.threadBankHint ?? threadBank,
          ),
        )
        .toList();
  }

  /// 对银行短信对话流（或跨行折行的单条银行短信）提取最底部最新一条短信并展开折行，
  /// 供单笔本地解析、非交易过滤与 AI 单笔解析共同复用。
  List<String>? _isolateLatestBankSmsLines(List<String> lines) {
    final blocks = _extractBankSmsBlocks(lines);
    if (blocks.isEmpty) return null;
    if (blocks.length == 1 && !_hasBankSmsBodyCue(blocks.first.body)) {
      return null;
    }
    // 忽略底部输入栏/语音波纹图标被 Vision OCR 误识成的极短孤立噪声块（如「川」「小」「+」）
    var latestIdx = blocks.length - 1;
    while (latestIdx > 0) {
      final cand = blocks[latestIdx].body.trim();
      final isTinyIconNoise = cand.length <= 5 &&
          !_hasBankSmsBodyCue(cand) &&
          !RegExp(r'\d').hasMatch(cand);
      if (isTinyIconNoise) {
        latestIdx--;
      } else {
        break;
      }
    }
    final latest = blocks[latestIdx];
    var body = latest.body;
    if (_extractNormalizedBank(body) == null &&
        latest.threadBankHint != null &&
        latest.threadBankHint!.isNotEmpty) {
      body = '$body【${latest.threadBankHint}】';
    }
    return [
      if (latest.timeLine != null && latest.timeLine!.isNotEmpty)
        latest.timeLine!,
      body,
    ];
  }

  /// 若原文为银行短信对话流，返回隔离后的最新单条短信文本；否则返回 null。
  String? isolateLatestBankSmsText(String rawText) {
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty) return null;
    final lines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final isolated = _isolateLatestBankSmsLines(stripAdAndPromoLines(lines));
    if (isolated == null) return null;
    return isolated.join('\n');
  }

  /// 从银行短信对话流截图中批量拆出所有历史动账短信（供相册批量导入勾选使用）。
  List<ParsedPayment> extractBankSmsTransactions(
    String rawText, {
    List<ExpenseCategory> categories = kDefaultCategories,
    String? sourceAppHint,
    DateTime? referenceNow,
    Map<String, String> merchantRules = const {},
    bool preferAccountPaymentMethod = true,
  }) {
    final now = referenceNow ?? DateTime.now();
    if (isOwnAppScreen(rawText)) return const [];
    final normalized = sanitizeOcrText(rawText);
    if (normalized.isEmpty) return const [];
    final lines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final blocks = _extractBankSmsBlocks(stripAdAndPromoLines(lines));
    if (blocks.length < 2) return const [];

    final items = <ParsedPayment>[];
    for (final block in blocks) {
      if (!_hasBankSmsBodyCue(block.body)) continue;
      var body = block.body;
      if (_extractNormalizedBank(body) == null &&
          block.threadBankHint != null &&
          block.threadBankHint!.isNotEmpty) {
        body = '$body【${block.threadBankHint}】';
      }
      final blockText = block.timeLine != null && block.timeLine!.isNotEmpty
          ? '${block.timeLine}\n$body'
          : body;
      if (isNonTransactionMessage(blockText)) continue;
      final parsed = parse(
        blockText,
        categories: categories,
        sourceAppHint: sourceAppHint,
        referenceNow: now,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod,
      );
      if (parsed.amount != null && parsed.amount! > 0) {
        items.add(parsed);
      }
    }
    return items;
  }

  String? _extractBankSmsMemoMerchant(String text) {
    if (!_hasBankSmsBodyCue(text)) return null;

    String? cleanBankMemo(String raw) {
      var memo = raw.trim();
      memo = memo.replaceAll(RegExp(r'^[\[\(（【\s]+|[\]\)）】\s]+$'), '').trim();
      if (memo.length < 2 || memo.length > 36) return null;
      // 排除银行签名、币种、纯数字或尾号说明
      if (RegExp(r'^(?:人民币|RMB|CNY|活期|定期|尾号\d{4}|\d+)$',
              caseSensitive: false)
          .hasMatch(memo)) {
        return null;
      }
      if (RegExp(r'银行$').hasMatch(memo) && memo.length <= 10) return null;

      // 清洗代发工资/报销内部批次号前缀（如「工资129_2026-11月工资」→「2026-11月工资」、「报销88_差旅费」→「报销 差旅费」）
      final batchMatch = RegExp(
        r'^(工资|代发工资|代发|薪资|奖金|报销)\s*\d+[_\-\s]+(.+)$',
      ).firstMatch(memo);
      if (batchMatch != null) {
        final tag = batchMatch.group(1)!;
        final rest = batchMatch.group(2)!.trim();
        if (rest.length >= 2) {
          memo = rest.contains(tag) ||
                  (tag == '工资' && rest.contains('薪')) ||
                  (tag == '代发' &&
                      (rest.contains('工资') || rest.contains('薪资')))
              ? rest
              : '$tag $rest';
        }
      }

      final cleaned = _cleanMerchant(memo);
      if (cleaned.length >= 2 &&
          cleaned.length <= 28 &&
          _isLikelyMerchantLine(cleaned)) {
        return cleaned;
      }
      return null;
    }

    // 1. 紧跟金额后的方括号/括号摘要（如 浦发「8,600.00元[工资129_2026-11月工资]」）
    final afterAmount = RegExp(
      r'元\s*[\[\(（]([^\]\)）\n]{2,36})[\]\)）]',
    ).firstMatch(text);
    if (afterAmount != null) {
      final hit = cleanBankMemo(afterAmount.group(1)!);
      if (hit != null) return hit;
    }

    // 2. 银行动账动词后的括号摘要（如 工行/中行「收入(代发工资)10,200.00元」「支出(网上支付)50.00元」）
    final afterVerb = RegExp(
      r'(?:收入|转入|转出|支出|入账|代发)\s*[\(\[（]([^\)）\]\n]{2,24})[\)\]）]',
    ).firstMatch(text);
    if (afterVerb != null) {
      final hit = cleanBankMemo(afterVerb.group(1)!);
      if (hit != null) return hit;
    }

    return null;
  }

  bool isNonTransactionMessage(String text) {
    final target = isolateLatestBankSmsText(text) ?? text;
    // 验证码短信、信用卡月度账单汇总/还款提醒绝不是单笔交易，直接拦截避免误记或重复记账
    final hardReject = RegExp(
      r'验证码|校验码|动态码|动态密码|切勿泄露|请勿泄露|本期账单|应还金额|最低还款|最后还款日',
    ).hasMatch(target);
    if (hardReject) return true;

    // 营销/领券/退订类通知：仅作用于短消息或完全不含真实交易/订单/行程锚词的画面（防止滴滴图8顶部优惠券横幅误杀整页）
    final hasPromoCue = RegExp(
      r'退订|回T|回复T|领券|点击领取|立即领取|话费券|代金券|优惠券|神券|无门槛|最高享|最高可领|免费领|抽奖|抢购|活动火热|待使用|即将过期|限时优惠|分期优惠',
    ).hasMatch(target);
    if (!hasPromoCue) return false;

    final hasConfirmedTx = RegExp(
      r'消费|支出|扣款|实付|总实付|实际付款|支付成功|付款成功|交易成功|已支付|已扣款|支付金额|转入|转出|入账|代发|工资|退款成功|已完成退款|已全额退款|已退款|退回金额|收到转账|收款成功|买单|行程已结束|费用说明|费用明细|订单已送达|订单编号|服务单号|车费卫士|一口价|群收款|已收齐|已收到',
    ).hasMatch(target);
    return !hasConfirmedTx;
  }

  bool _isNoiseAmountContext(String context, String matchText) {
    final trimmedCtx = context.trimRight();
    for (final noise in _noiseAmountContexts) {
      if (noise == '尾号' || noise == '卡号') {
        // 「尾号/卡号」仅过滤紧随其后的卡号数字（如「尾号0000」），绝不误杀同句后方的「08:50转入8,600.00元 / 消费38.00元」
        if (RegExp(r'(?:尾号|卡号)\s*[:：]?\s*$').hasMatch(trimmedCtx)) {
          return true;
        }
        continue;
      }
      if (context.contains(noise) && !matchText.contains('实付')) {
        return true;
      }
    }
    return false;
  }

  bool _isPureTimeOrDate(String line) {
    if (line.startsWith('-') || line.startsWith('+')) return false;
    if (!RegExp(r'^[\d:\-\/\s\.年月日时時分秒]+$').hasMatch(line)) return false;
    return RegExp(r'[:/年月日时時分秒]|\d-\d|\d+\.\d+\.\d+').hasMatch(line);
  }

  double? _parseNumber(String? raw) {
    if (raw == null) return null;
    return double.tryParse(raw.replaceAll(',', '').trim());
  }

  bool _isValidAmount(double? value) {
    return value != null && value > 0 && value <= 1000000;
  }

  /// 从银行短信或支付详情页提取 4 位银行卡尾号作为对账附注（例如「尾号1234」）。
  String _extractCardTailNote(String text) {
    final patterns = <RegExp>[
      RegExp(r'(?:尾号|卡尾号|卡号末四位|末四位)\s*[:：]?\s*(\d{4})(?!\d)'),
      RegExp(r'(?:储蓄卡|信用卡|借记卡|银行卡)\s*[\(（]\s*(\d{4})\s*[\)）]'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(text);
      if (m != null) {
        return '尾号${m.group(1)}';
      }
    }
    return '';
  }

  /// 清洗商户名：剥离图标误识圆点、银行短信收单前缀、电商平台徽标前缀与尾部箭头/认证标签，并映射常见工商主体简称。
  String _cleanMerchant(String raw) {
    var text = raw.trim();
    text = text.replaceAll(RegExp(r'^[【\[·•●○◦▪▫✓✔√✅☑\-\s]+|[】\]·•●○◦▪▫✓✔√✅☑\s]+$'), '').trim();
    text = text.replaceFirst(
      RegExp(
        r'^(?:财付通|微信支付|支付宝|银联|云闪付|网联|美团点评|京东支付|抖音支付|快捷支付|网上支付)\s*[\-—/:：]\s*',
      ),
      '',
    );
    text = text.replaceFirst(
      RegExp(r'^(?:自营|京东自营|闪购|淘宝|天猫|百亿补贴|品牌认证|官方旗舰|品牌)\s+'),
      '',
    );
    text = text.replaceAll(
      RegExp(r'\s*(?:品牌认证|官方旗舰(?!店)|进店逛逛|进店|已签收|卖家已发货)\s*'),
      ' ',
    );
    text = text.replaceAll(RegExp(r'\s*[>›»]+\s*$'), '').trim();
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 常见工商收款主体名映射为更易读的品牌名，同时提升熟客记忆命中率
    const entityAliases = <String, String>{
      '上海拉扎斯': '饿了么',
      '拉扎斯': '饿了么',
      '北京三快': '美团',
      '三快在线': '美团',
      '上海寻梦信息': '拼多多',
      '北京京东世纪': '京东',
      '小桔科技': '滴滴出行',
      '滴滴出行科技': '滴滴出行',
      '中铁网络': '12306铁路',
      '星巴克企业管理': '星巴克',
      '苹果电子产品商贸': 'Apple Store',
    };
    for (final entry in entityAliases.entries) {
      if (text.contains(entry.key)) {
        return entry.value;
      }
    }
    return text;
  }

  bool _isLikelyMerchantLine(String line) {
    if (line.length < 2 || line.length > 32) return false;
    if (_isPureTimeOrDate(line)) return false;
    if (RegExp(r'^[¥\-+\d,\.\s元>›»]+$').hasMatch(line)) return false;
    if (RegExp(r'^\d{6,}$').hasMatch(line)) return false; // 订单号/尾号
    if (RegExp(r'1\d{2}\*{3,4}\d{4}').hasMatch(line)) return false; // 收货人手机号
    if (RegExp(r'(?:信息产业园|地块|有限公司|街道.*号|村\d+号|路\d+号)').hasMatch(line)) {
      return false; // 收货地址行
    }
    if (RegExp(r'https?://|www\.|\.com\.cn|\.cn/', caseSensitive: false)
        .hasMatch(line)) {
      return false;
    }
    if (RegExp(r'^(?:您尾号|您账户|您的|\d{1,2}:\d{2}\s+)')
        .hasMatch(line)) {
      return false;
    }
    if (RegExp(r'\d+(?:\.\d+)?\s*(?:元|折|公里|分钟)|可抵|话费券|优惠券|无门槛|点击领|你有一笔')
        .hasMatch(line)) {
      return false;
    }
    for (final noise in _merchantNoisePhrases) {
      if (line == noise ||
          line.startsWith('$noise:') ||
          line.startsWith('$noise ')) {
        return false;
      }
    }
    if (line.contains('余额') ||
        line.contains('银行卡') ||
        line.contains('尾号') ||
        line.contains('验证码') ||
        line.contains('客服') ||
        line.contains('致电') ||
        line.contains('公众号') ||
        line.contains('交易提醒') ||
        line.contains('下载APP') ||
        line.contains('下载 APP') ||
        line.contains('人民币活期') ||
        line.contains('如非本人') ||
        line.contains('挂失') ||
        line.contains('已成功签约') ||
        line.contains('回复TD') ||
        line.contains('退订') ||
        line.contains('信息・短信') ||
        line.contains('信息·短信') ||
        line.contains('您的订单') ||
        line.contains('感谢您对') ||
        line.contains('可对快递员') ||
        line.contains('确认商品无误') ||
        line.contains('自动确认收货') ||
        line.contains('暂不支持发起退款')) {
      return false;
    }
    return true;
  }

  /// 检查文本是否命中 WebDAV 热更新的自定义非交易关键词（仅在无强确认动账证据时生效，防止误杀真实账单）。
  bool matchesExtraNonTransactionKeywords(
    String rawText,
    ParserHotfixConfig hotfix,
  ) {
    if (hotfix.extraNonTransactionKeywords.isEmpty) return false;
    final lower = rawText.toLowerCase();
    final matched = hotfix.extraNonTransactionKeywords.any(
      (kw) => kw.trim().isNotEmpty && lower.contains(kw.trim().toLowerCase()),
    );
    if (!matched) return false;
    final hasStrongTx = RegExp(
      r'支付成功|付款成功|交易成功|已存入零钱|收款到账|已收到|你支付了|你已支付|实付款|总实付|动账|扣款成功|退款成功',
    ).hasMatch(rawText);
    return !hasStrongTx;
  }

  /// 将 WebDAV 热更新的「商户别名映射」与「分类强覆盖」应用到解析结果（本地规则与 AI 结果统一复用）。
  ParsedPayment applyHotfix(
    ParsedPayment item, {
    required ParserHotfixConfig hotfix,
    required List<ExpenseCategory> categories,
    String rawText = '',
  }) {
    if (hotfix.merchantAliases.isEmpty && hotfix.categoryOverrides.isEmpty) {
      return item;
    }

    var merchant = item.merchant;
    if (hotfix.merchantAliases.isNotEmpty) {
      final sortedAliases = hotfix.merchantAliases.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length));
      final lowerMerchant = merchant.toLowerCase();
      for (final entry in sortedAliases) {
        final key = entry.key.trim().toLowerCase();
        if (key.isNotEmpty && lowerMerchant.contains(key)) {
          merchant = entry.value.trim();
          break;
        }
      }
    }

    var catId = item.suggestedCategoryId;
    var catName = item.suggestedCategoryName;
    if (hotfix.categoryOverrides.isNotEmpty) {
      final sortedOverrides = hotfix.categoryOverrides.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length));
      final merchantLower = merchant.toLowerCase();
      final combinedLower = '$merchant $rawText'.toLowerCase();
      String? targetId;
      for (final entry in sortedOverrides) {
        final kw = entry.key.trim().toLowerCase();
        if (kw.isNotEmpty && merchantLower.contains(kw)) {
          targetId = entry.value.trim();
          break;
        }
      }
      if (targetId == null && rawText.isNotEmpty) {
        for (final entry in sortedOverrides) {
          final kw = entry.key.trim().toLowerCase();
          if (kw.isNotEmpty && combinedLower.contains(kw)) {
            targetId = entry.value.trim();
            break;
          }
        }
      }
      if (targetId != null && targetId.isNotEmpty) {
        final matchedCat = categories
            .where((c) => c.id == targetId && c.type == item.type)
            .firstOrNull;
        if (matchedCat != null) {
          catId = matchedCat.id;
          catName = matchedCat.name;
        }
      }
    }

    if (merchant == item.merchant &&
        catId == item.suggestedCategoryId &&
        catName == item.suggestedCategoryName) {
      return item;
    }

    return ParsedPayment(
      amount: item.amount,
      type: item.type,
      merchant: merchant,
      paymentMethod: item.paymentMethod,
      suggestedCategoryId: catId,
      suggestedCategoryName: catName,
      transactionTime: item.transactionTime,
      note: item.note,
      usedAi: item.usedAi,
      diagnostic: item.diagnostic,
    );
  }
}
