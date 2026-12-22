import '../models/ledger_models.dart';
import 'chinese_ledger_lexicon.dart';

class DuplicateMatch {
  const DuplicateMatch({
    required this.existing,
    required this.reason,
    this.highConfidence = true,
  });

  final TransactionRecord existing;
  final String reason;
  final bool highConfidence;
}

/// 账卷中扫描出的一组重复账单（自动推选信息最完整的一笔作为主保留项，其余列为待合并清理项）。
class DuplicateGroup {
  const DuplicateGroup({
    required this.id,
    required this.keeper,
    required this.mergedKeeper,
    required this.duplicates,
    required this.reason,
    required this.highConfidence,
  });

  final String id;
  final TransactionRecord keeper;
  final TransactionRecord mergedKeeper;
  final List<TransactionRecord> duplicates;
  final String reason;
  final bool highConfidence;

  int get totalCount => 1 + duplicates.length;
}

/// 由 AI 复核或启发式规则识别出的「高概率疑似重复」账单对，供统一归组并交由用户确认。
class DuplicateVerdictPair {
  const DuplicateVerdictPair({
    required this.idA,
    required this.idB,
    required this.reason,
    this.highConfidence = false,
  });

  final String idA;
  final String idB;
  final String reason;
  final bool highConfidence;
}

class AutoConfirmMerchantMatch {
  const AutoConfirmMerchantMatch({
    required this.categoryId,
    required this.consecutiveCount,
  });

  final String categoryId;
  final int consecutiveCount;
}

/// 账单智能去重与商户名称归一化引擎（与 iOS 原生 Swift 保持完全一致规则）。
class TransactionDeduplicator {
  const TransactionDeduplicator._();

  /// 综合电商/大商超/转账平台：同一商户跨多品类消费，默认不自动跳过分类弹窗。
  static const List<String> _multiCategoryPlatformKeywords = [
    '淘宝',
    '天猫',
    '京东',
    '拼多多',
    '美团',
    '抖音',
    '小红书',
    '唯品会',
    '得物',
    '闲鱼',
    '山姆',
    '盒马',
    '沃尔玛',
    '永辉',
    '大润发',
    '华润万家',
    '微信转账',
    '支付宝转账',
    '转账',
    '红包',
    '群收款',
    '扫二维码付款',
  ];

  static const Set<String> _genericMerchants = {
    '日常消费',
    '收款入账',
    '未知商户',
    '其他支付',
    '其他支出',
    '微信支付消费',
    '微信零钱通消费',
    '支付宝消费',
    '支付宝花呗消费',
    '银行卡消费',
    '招商银行消费',
    '浦发银行消费',
    'Apple Pay消费',
    '餐饮美食',
    '日用购物',
    '交通出行',
    '居家水电',
    '休闲娱乐',
    '医疗健康',
    '学习办公',
    '人情往来',
    '工资收入',
    '退款/收款',
  };

  /// 归一化商户名用于「商户 → 分类」记忆学习：
  /// 去掉括号内的门店后缀（如「瑞幸咖啡(科技园店)」→「瑞幸咖啡」）、首尾标点与多余空白。
  static String normalizeMerchantKey(String merchant) {
    var s = merchant.trim().toLowerCase();
    // 去掉中文/英文括号及其中门店信息
    s = s.replaceAll(RegExp(r'[\(（][^\)）]{1,20}[\)）]'), '');
    // 去掉前缀“退款-”/“微信支付-”/“扫二维码付款-给”等
    s = s.replaceFirst(ChineseLedgerLexicon.merchantChannelPrefixPattern, '');
    s = s.replaceAll(RegExp(r'[\s\-_·•,，。!！?？]+'), '');
    return s.trim();
  }

  /// 专为「跨渠道智能去重」设计的深度归一化商户键：
  /// 在 `normalizeMerchantKey` 基础上进一步剥离工商企业后缀（有限公司/分店/旗舰店）并映射知名品牌工商壳。
  static String dedupMerchantKey(String merchant) {
    var key = normalizeMerchantKey(merchant);
    if (key.isEmpty) return '';
    final earlyBrand = ChineseLedgerLexicon.canonicalBrandKey(key);
    if (earlyBrand != key) return earlyBrand;
    key = key.replaceFirst(ChineseLedgerLexicon.merchantLegalSuffixPattern, '');
    // 去掉常见省市行政前缀（如「深圳市示例小吃店」→「示例小吃店」）
    key = key.replaceFirst(
      RegExp(
        r'^(?:中国|北京|上海|天津|重庆|深圳|广州|杭州|成都|武汉|南京|苏州|西安|长沙|郑州|东莞|佛山|宁波|青岛|厦门|福州|合肥|济南|昆明|哈尔滨|沈阳|大连|长春|石家庄|太原|南昌|贵阳|南宁|海口|珠海|惠州|中山|无锡|常州)(?:市|省)?',
      ),
      '',
    );
    key = ChineseLedgerLexicon.canonicalBrandKey(key);
    return key.trim();
  }

  /// 计算两个归一化商户键的 2-gram Dice 相似度（用于容忍「示例小吃店」vs「示例小吃店店」类细微差异）。
  static double _bigramDice(String a, String b) {
    if (a.length < 2 || b.length < 2) return a == b ? 1.0 : 0.0;
    final bigramsA = <String>{
      for (var i = 0; i < a.length - 1; i++) a.substring(i, i + 2),
    };
    final bigramsB = <String>{
      for (var i = 0; i < b.length - 1; i++) b.substring(i, i + 2),
    };
    if (bigramsA.isEmpty || bigramsB.isEmpty) return 0.0;
    final overlap = bigramsA.where(bigramsB.contains).length;
    return (2.0 * overlap) / (bigramsA.length + bigramsB.length);
  }

  /// 判断两个商户名在去重语义下是否指向同一店家（包含括号门店剥离、公司壳别名与高相似度匹配）。
  static bool merchantsMatchForDedup(String a, String b) {
    if (!isLearnableMerchant(a) || !isLearnableMerchant(b)) return false;
    final ka = dedupMerchantKey(a);
    final kb = dedupMerchantKey(b);
    if (ka.length < 2 || kb.length < 2) return false;
    if (ka == kb) return true;
    final minLen = ka.length < kb.length ? ka.length : kb.length;
    if (minLen >= 2 && (ka.contains(kb) || kb.contains(ka))) return true;
    if (ka.length >= 3 && kb.length >= 3 && _bigramDice(ka, kb) >= 0.55) {
      return true;
    }
    return false;
  }

  static final RegExp _unlearnableMerchantNoiseRegex = RegExp(
    r'^(?:支付金额|付款金额|实付金额|实付款|应付金额|订单金额|交易金额|消费金额|收款金额|总实付|总预估|预估费用|实际费用|费用明细|费用说明|服务内容|服务单号|订单信息|订单详情|商品说明|账单信息|账单详情|行程信息|活动收款|计入按时支付记录|先乘车后付款|行程费用无异常|已完成|交易成功|支付成功|付款成功|已收齐)$|'
    r'\d+(?:\.\d+)?\s*(?:元|块|折)|'
    r'可抵|抵扣|立减|话费券|优惠券|无门槛|点击领|点击查看|你有一笔|满减|免单|最高抵|淘金币',
  );

  /// 判断商户名是否值得写入「商户分类记忆」（过滤过短、纯数字、泛化兜底词、界面标签及营销/通知短句）。
  static bool isLearnableMerchant(String merchant) {
    final trimmed = merchant.trim();
    if (_genericMerchants.contains(trimmed)) return false;
    if (_unlearnableMerchantNoiseRegex.hasMatch(trimmed)) return false;
    if (trimmed.contains('，') ||
        trimmed.contains('。') ||
        trimmed.contains('！') ||
        trimmed.contains('？') ||
        (trimmed.contains(',') && trimmed.length > 10)) {
      return false;
    }
    final key = normalizeMerchantKey(trimmed);
    if (key.length < 2 || key.length > 24) return false;
    if (RegExp(r'^\d+$').hasMatch(key)) return false;
    if (_unlearnableMerchantNoiseRegex.hasMatch(key)) return false;
    if (key.endsWith('支付消费') ||
        key.endsWith('卡消费') ||
        key.endsWith('银行消费') ||
        key.endsWith('支付收款') ||
        key.endsWith('卡收款') ||
        key.endsWith('银行收款') ||
        key.endsWith('宝收款') ||
        key.endsWith('钱包收款')) {
      return false;
    }
    return true;
  }

  /// 是否属于跨品类综合平台（此类平台默认保留弹窗确认，防止买数码被误归为餐饮）。
  static bool isMultiCategoryPlatform(String merchant) {
    final key = normalizeMerchantKey(merchant);
    if (key.isEmpty) return true;
    // 特例：美团外卖/美团单车属于明确垂直场景，允许直记
    if (key.contains('美团外卖') || key.contains('美团单车')) {
      return false;
    }
    return _multiCategoryPlatformKeywords.any(key.contains);
  }

  /// 判断商户是否命中用户设定的「永不自动归类」忽略名单（精确匹配或 >=2 字关键词包含匹配）。
  static bool isMerchantIgnored(
    String merchant,
    Iterable<String> ignoredMerchants,
  ) {
    final key = normalizeMerchantKey(merchant);
    if (key.isEmpty) return false;
    for (final raw in ignoredMerchants) {
      final ig = normalizeMerchantKey(raw);
      if (ig.isEmpty) continue;
      if (key == ig || (ig.length >= 2 && key.contains(ig))) {
        return true;
      }
    }
    return false;
  }

  /// 计算同一归一化商户（同收支方向）在历史账单中「最近连续选择同一分类」的次数。
  static AutoConfirmMerchantMatch? resolveAutoConfirmCategory({
    required String merchant,
    required TransactionType type,
    required List<TransactionRecord> history,
    required Map<String, String> merchantRules,
    required int threshold,
    Iterable<String> ignoredMerchants = const [],
  }) {
    if (threshold <= 0) return null;
    if (!isLearnableMerchant(merchant) ||
        isMultiCategoryPlatform(merchant) ||
        isMerchantIgnored(merchant, ignoredMerchants)) {
      return null;
    }
    final key = normalizeMerchantKey(merchant);
    if (key.isEmpty) return null;
    // 必须存在当前生效的熟客记忆规则：若用户已删除该商户习惯，即使历史账单里曾连记多次也不再免弹窗直记
    final remembered = merchantRules[key];
    if (remembered == null || remembered.isEmpty) return null;

    final matching = history
        .where((tx) =>
            tx.type == type && normalizeMerchantKey(tx.merchant) == key)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    if (matching.length < threshold) return null;
    final targetCatId = matching.first.categoryId;
    if (targetCatId == 'other' || remembered != targetCatId) {
      return null;
    }

    var streak = 0;
    for (final tx in matching) {
      if (tx.categoryId == targetCatId) {
        streak++;
      } else {
        break;
      }
    }
    if (streak < threshold) return null;
    return AutoConfirmMerchantMatch(
      categoryId: targetCatId,
      consecutiveCount: streak,
    );
  }

  /// 统计某商户键当前的连续同分类次数（供「熟客记忆管理」页展示进度）。
  static int consecutiveStreakForKey({
    required String normalizedKey,
    required String categoryId,
    required List<TransactionRecord> history,
  }) {
    final matching = history
        .where((tx) => normalizeMerchantKey(tx.merchant) == normalizedKey)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    var streak = 0;
    for (final tx in matching) {
      if (tx.categoryId == categoryId) {
        streak++;
      } else {
        break;
      }
    }
    return streak;
  }

  /// 提取文本中的 16~32 位交易单号 / 订单号（微信交易单号、支付宝订单号等）。
  static Set<String> extractOrderIds(String text) {
    if (text.isEmpty) return const {};
    return RegExp(r'(?<!\d)\d{16,32}(?!\d)')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toSet();
  }

  /// 判断两个商户/交易对方是否明确为不同的具体对象（用于保护 AA 群收款同分钟同金额不同付款人不被误判重复）。
  static bool _areDistinctConcreteMerchants(String a, String b) {
    if (!isLearnableMerchant(a) || !isLearnableMerchant(b)) return false;
    if (merchantsMatchForDedup(a, b)) return false;
    final ka = dedupMerchantKey(a);
    final kb = dedupMerchantKey(b);
    if (ka.isEmpty || kb.isEmpty) return false;
    return ka != kb && !ka.contains(kb) && !kb.contains(ka);
  }

  static bool _isSameCalendarDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 判断金额是否为精确到角/分的非整数金额（如 32.58 / 18.90，跨渠道误撞概率极低）。
  static bool _hasNonZeroCents(double amount) {
    final cents = (amount * 100).round() % 100;
    return cents != 0;
  }

  static Set<String> _orderIdsOfRecord(TransactionRecord tx) {
    return <String>{
      ...extractOrderIds(tx.rawText),
      ...extractOrderIds(tx.note),
    };
  }

  /// 在已有账单列表中查找疑似重复记录（四级精准规则，兼容微信/支付宝导出与截屏/手记跨渠道去重）：
  /// 1. 交易单号/订单号一致 → 100% 确定重复；若双方均含不同交易单号，则确定为不同交易直接放行。
  /// 2. 同收支方向 + 同金额 + 商户高度匹配：
  ///    - 时间相差 ≤ 2 小时 → 确定重复
  ///    - 跨来源（如微信导出 vs 截屏/手记）且同一自然日 → 确定重复
  /// 3. 同收支方向 + 同金额 + 时间相差 ≤ timeWindow（默认 3 分钟）且非明确不同具体对象 → 疑似重复
  /// 4. 跨来源 + 同金额 + 含泛化/平台商户名 + 时间相差 ≤ 15 分钟（或精确到角分且 ≤ 2 小时） → 跨渠道疑似重复
  static DuplicateMatch? findDuplicate({
    required List<TransactionRecord> existing,
    required double amount,
    required TransactionType type,
    required DateTime occurredAt,
    String? merchant,
    String rawText = '',
    String? orderId,
    TransactionSource? incomingSource,
    Duration timeWindow = const Duration(minutes: 3),
  }) {
    final incomingOrderIds = <String>{
      ...extractOrderIds(rawText),
      if (orderId != null && orderId.trim().length >= 14) orderId.trim(),
    };
    final incomingMerchant = merchant?.trim() ?? '';

    for (final tx in existing) {
      final txOrderIds = _orderIdsOfRecord(tx);
      if (incomingOrderIds.isNotEmpty && txOrderIds.isNotEmpty) {
        if (incomingOrderIds.any(txOrderIds.contains)) {
          return DuplicateMatch(
            existing: tx,
            reason: '交易单号一致',
            highConfidence: true,
          );
        }
        // 双方均带有官方长交易单号且完全不同 → 确定是两笔独立交易（例如同分钟两笔 1 元红包）
        continue;
      }

      if (tx.type != type || (tx.amount - amount).abs() >= 0.005) {
        continue;
      }

      final diff = tx.createdAt.difference(occurredAt).abs();
      final isCrossSource =
          incomingSource != null && incomingSource != tx.source;

      // 规则 2：店家名匹配 + 同金额（2 小时内，或跨渠道同自然日）
      if (incomingMerchant.isNotEmpty &&
          merchantsMatchForDedup(tx.merchant, incomingMerchant)) {
        if (diff <= const Duration(hours: 2)) {
          return DuplicateMatch(
            existing: tx,
            reason: diff <= const Duration(minutes: 5)
                ? '同商户同金额且时间相近'
                : '同商户同金额（2小时内）',
            highConfidence: true,
          );
        }
        if (isCrossSource && _isSameCalendarDay(tx.createdAt, occurredAt)) {
          return DuplicateMatch(
            existing: tx,
            reason: '跨渠道同日同商户同金额',
            highConfidence: true,
          );
        }
      }

      // 规则 3：紧密时间窗（默认 3 分钟）内同金额且非明确不同商户
      if (diff <= timeWindow) {
        if (incomingMerchant.isNotEmpty &&
            _areDistinctConcreteMerchants(tx.merchant, incomingMerchant)) {
          continue;
        }
        return DuplicateMatch(
          existing: tx,
          reason: '同金额且时间相近',
          highConfidence: true,
        );
      }

      // 规则 4：跨渠道导入（如微信导出 vs 截屏/手记），一侧为泛化/综合平台名时的兜底去重
      if (isCrossSource) {
        final hasGenericOrPlatform = incomingMerchant.isEmpty ||
            !isLearnableMerchant(incomingMerchant) ||
            !isLearnableMerchant(tx.merchant) ||
            isMultiCategoryPlatform(incomingMerchant) ||
            isMultiCategoryPlatform(tx.merchant);
        if (hasGenericOrPlatform) {
          if (diff <= const Duration(minutes: 15)) {
            return DuplicateMatch(
              existing: tx,
              reason: '跨渠道同金额（15分钟内）',
              highConfidence: true,
            );
          }
          if (_hasNonZeroCents(amount) &&
              diff <= const Duration(hours: 2) &&
              _isSameCalendarDay(tx.createdAt, occurredAt)) {
            return DuplicateMatch(
              existing: tx,
              reason: '跨渠道同日精确同金额',
              highConfidence: false,
            );
          }
        }
      }
    }

    return null;
  }

  /// 判断商户名是否属于「不透明代理/平台/银行通道/企业工商壳」（例如财付通、银行消费、某某有限公司、美团平台等）。
  /// 只有当至少一方属于不透明代理/壳名称时，两个字面不同的商户才可能是同一笔现实交易；
  /// 若双方均为明确且不同的具体自然人/品牌名（如群聊 AA 收款「徐乾峻_Arda」与「黄艺_Hister」），绝不判重。
  static bool _isOpaqueOrCorporateShellMerchant(String merchant) {
    final trimmed = merchant.trim();
    if (trimmed.isEmpty) return true;
    if (!isLearnableMerchant(trimmed) || isMultiCategoryPlatform(trimmed)) {
      return true;
    }
    return RegExp(
      r'(?:财付通|支付宝|微信|银联|网联|云闪付|快捷支付|特约商户|平台商户|收单|银行|信用卡|储蓄卡|借记卡|钱包|支付|有限公司|有限责任公司|股份公司|科技公司|商贸|贸易|信息|网络|实业|餐饮管理|商业管理|企业管理|服务部|个体户|收款|付款|转账|红包|订单|消费|扣款|商户)',
      caseSensitive: false,
    ).hasMatch(trimmed);
  }

  /// 判断两条记录是否明显属于「同一张群聊/账单列表截图拆出的多笔独立交易」或「两个明确不同的具体对象」：
  /// 命中时严禁被启发式或 AI 误判为重复账单。
  static bool _isDistinctRealWorldCounterpartyPair(
    TransactionRecord a,
    TransactionRecord b,
  ) {
    if (!_areDistinctConcreteMerchants(a.merchant, b.merchant)) {
      return false;
    }
    final diff = a.createdAt.difference(b.createdAt).abs();
    // 1. 同一张多笔截图/账单列表拆出的独立记录（同来源、同时间、相同原始摘录但不同付款人/商户）
    if (a.source == b.source &&
        diff <= const Duration(seconds: 5) &&
        a.rawText.trim().isNotEmpty &&
        a.rawText.trim() == b.rawText.trim()) {
      return true;
    }
    // 2. 双方都不是平台/银行/工商壳/泛化兜底词（如「徐乾峻_Arda」vs「黄艺_Hister」、「瑞幸咖啡」vs「蜜雪冰城」）
    final aOpaque = _isOpaqueOrCorporateShellMerchant(a.merchant);
    final bOpaque = _isOpaqueOrCorporateShellMerchant(b.merchant);
    if (!aOpaque && !bOpaque) {
      return true;
    }
    return false;
  }

  /// 扫描现有账卷，找出全部重复账单分组，并为每组选出「信息最全」的主保留项与合并补全后的记录。
  /// 可传入 `extraVerifiedPairs`（例如 AI 复核阶段判定的高概率语义重复对），统一安全归组并仍强制遵守「不同官方单号绝不合并」铁律。
  static List<DuplicateGroup> findDuplicateGroups(
    List<TransactionRecord> transactions, {
    List<DuplicateVerdictPair> extraVerifiedPairs = const [],
  }) {
    if (transactions.length < 2) return const [];

    // 按时间排序便于相邻检索
    final sorted = List<TransactionRecord>.from(transactions)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final idxById = <String, int>{
      for (var i = 0; i < sorted.length; i++) sorted[i].id: i,
    };

    final parent = List<int>.generate(sorted.length, (i) => i);
    int find(int x) {
      while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
      }
      return x;
    }

    void union(int a, int b) {
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parent[rb] = ra;
    }

    final edgeReasons = <int, String>{};
    final edgeHighConf = <int, bool>{};

    // 1. 先按交易单号精确归组（O(N)）
    final orderIdFirstIndex = <String, int>{};
    final orderIdsByIdx = <Set<String>>[
      for (final tx in sorted) _orderIdsOfRecord(tx),
    ];
    for (var i = 0; i < sorted.length; i++) {
      for (final oid in orderIdsByIdx[i]) {
        final prev = orderIdFirstIndex[oid];
        if (prev != null) {
          union(prev, i);
          final root = find(prev);
          edgeReasons[root] = '交易单号一致';
          edgeHighConf[root] = true;
        } else {
          orderIdFirstIndex[oid] = i;
        }
      }
    }

    // 2. 再按「收支方向 + 精确到分的金额」分桶，仅在同金额桶内比对时间与店家（极速且零跨金额误判）
    final buckets = <String, List<int>>{};
    for (var i = 0; i < sorted.length; i++) {
      final tx = sorted[i];
      final cents = (tx.amount * 100).round();
      final bucketKey = '${tx.type.wireValue}|$cents';
      buckets.putIfAbsent(bucketKey, () => <int>[]).add(i);
    }

    for (final indices in buckets.values) {
      if (indices.length < 2) continue;
      for (var p = 0; p < indices.length; p++) {
        final i = indices[p];
        final a = sorted[i];
        final oidsA = orderIdsByIdx[i];
        for (var q = p + 1; q < indices.length; q++) {
          final j = indices[q];
          final b = sorted[j];
          final diff = b.createdAt.difference(a.createdAt).abs();
          // 超过 24 小时不可能命中任何非单号规则（单号已在第 1 步处理）
          if (diff > const Duration(hours: 24)) break;

          final oidsB = orderIdsByIdx[j];
          if (oidsA.isNotEmpty &&
              oidsB.isNotEmpty &&
              !oidsA.any(oidsB.contains)) {
            continue;
          }

          final sameSource = a.source == b.source;
          final merchantMatch = merchantsMatchForDedup(a.merchant, b.merchant);
          String? matchedReason;
          var highConf = true;

          if (merchantMatch) {
            if (diff <= const Duration(hours: 2)) {
              matchedReason = diff <= const Duration(minutes: 5)
                  ? '同商户同金额且时间相近'
                  : '同商户同金额（2小时内）';
            } else if (!sameSource &&
                _isSameCalendarDay(a.createdAt, b.createdAt)) {
              matchedReason = '跨渠道同日同商户同金额';
            }
          } else if (!_areDistinctConcreteMerchants(a.merchant, b.merchant)) {
            if (diff <= const Duration(minutes: 5)) {
              matchedReason = '同金额且时间相近（5分钟内）';
            } else if (!sameSource) {
              final hasGenericOrPlatform = !isLearnableMerchant(a.merchant) ||
                  !isLearnableMerchant(b.merchant) ||
                  isMultiCategoryPlatform(a.merchant) ||
                  isMultiCategoryPlatform(b.merchant);
              if (hasGenericOrPlatform && diff <= const Duration(minutes: 15)) {
                matchedReason = '跨渠道同金额（15分钟内）';
              } else if (hasGenericOrPlatform &&
                  _hasNonZeroCents(a.amount) &&
                  diff <= const Duration(hours: 2) &&
                  _isSameCalendarDay(a.createdAt, b.createdAt)) {
                matchedReason = '跨渠道同日精确同金额';
                highConf = false;
              }
            }
          }

          if (matchedReason != null) {
            final rBeforeA = find(i);
            final rBeforeB = find(j);
            union(i, j);
            final root = find(i);
            final existingReason =
                edgeReasons[root] ?? edgeReasons[rBeforeA] ?? edgeReasons[rBeforeB];
            edgeReasons[root] =
                existingReason == '交易单号一致' ? existingReason! : matchedReason;
            edgeHighConf[root] =
                (edgeHighConf[root] ?? edgeHighConf[rBeforeA] ?? highConf) ||
                    highConf;
          }
        }
      }
    }

    // 2.5 融合 AI 复核 / 启发式识别出的高概率重复对（严格复核金额、方向、时间窗与不同官方单号隔离）
    for (final pair in extraVerifiedPairs) {
      final i = idxById[pair.idA];
      final j = idxById[pair.idB];
      if (i == null || j == null || i == j) continue;
      final a = sorted[i];
      final b = sorted[j];
      if (a.type != b.type) continue;
      if ((a.amount - b.amount).abs() >= 0.005) continue;
      if (a.createdAt.difference(b.createdAt).abs() >
          const Duration(hours: 24)) {
        continue;
      }
      final oidsA = orderIdsByIdx[i];
      final oidsB = orderIdsByIdx[j];
      if (oidsA.isNotEmpty && oidsB.isNotEmpty && !oidsA.any(oidsB.contains)) {
        continue;
      }
      // 严禁把明确不同的具体自然人/品牌名或同张群聊 AA 截图拆出的多人转账误合并
      if (_isDistinctRealWorldCounterpartyPair(a, b)) {
        continue;
      }
      final rBeforeA = find(i);
      final rBeforeB = find(j);
      union(i, j);
      final root = find(i);
      final existingReason =
          edgeReasons[root] ?? edgeReasons[rBeforeA] ?? edgeReasons[rBeforeB];
      edgeReasons[root] =
          existingReason == '交易单号一致' ? existingReason! : pair.reason;
      edgeHighConf[root] =
          (edgeHighConf[root] ?? edgeHighConf[rBeforeA] ?? pair.highConfidence) ||
              pair.highConfidence;
    }

    // 3. 收集大小 >= 2 的连通分量，自动评分选出主保留项并融合互补字段
    final components = <int, List<TransactionRecord>>{};
    for (var i = 0; i < sorted.length; i++) {
      final root = find(i);
      components.putIfAbsent(root, () => <TransactionRecord>[]).add(sorted[i]);
    }

    final groups = <DuplicateGroup>[];
    for (final entry in components.entries) {
      final members = entry.value;
      if (members.length < 2) continue;

      members.sort((a, b) {
        final scoreDiff = _recordRichnessScore(b).compareTo(_recordRichnessScore(a));
        if (scoreDiff != 0) return scoreDiff;
        return b.updatedAt.compareTo(a.updatedAt);
      });

      final keeper = members.first;
      final dups = members.sublist(1);
      final merged = _mergeKeeperWithDuplicates(keeper, dups);
      final root = entry.key;
      groups.add(
        DuplicateGroup(
          id: 'dup_${keeper.id}',
          keeper: keeper,
          mergedKeeper: merged,
          duplicates: dups,
          reason: edgeReasons[root] ?? '同商户同金额重复',
          highConfidence: edgeHighConf[root] ?? true,
        ),
      );
    }

    groups.sort((a, b) => b.keeper.createdAt.compareTo(a.keeper.createdAt));
    return groups;
  }

  /// 找出规则层尚未确定合并、但「同方向 + 同精确金额 + 24小时内跨渠道 / 30分钟内同渠道」的高疑似候选对，
  /// 交由 AI 复核做语义判重（例如微信账单里写实际餐厅名、银行短信里写「财付通/美团」的场景）。
  static List<({TransactionRecord a, TransactionRecord b})>
      findAmbiguousDuplicatePairs(
    List<TransactionRecord> transactions, {
    int maxPairs = 24,
  }) {
    if (transactions.length < 2) return const [];

    final deterministic = findDuplicateGroups(transactions);
    final groupByTxId = <String, String>{};
    for (final g in deterministic) {
      groupByTxId[g.keeper.id] = g.id;
      for (final d in g.duplicates) {
        groupByTxId[d.id] = g.id;
      }
    }

    final sorted = List<TransactionRecord>.from(transactions)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final orderIdsByIdx = <Set<String>>[
      for (final tx in sorted) _orderIdsOfRecord(tx),
    ];

    final buckets = <String, List<int>>{};
    for (var i = 0; i < sorted.length; i++) {
      final tx = sorted[i];
      final cents = (tx.amount * 100).round();
      buckets.putIfAbsent('${tx.type.wireValue}|$cents', () => <int>[]).add(i);
    }

    final candidates = <({
      TransactionRecord a,
      TransactionRecord b,
      Duration diff,
      bool crossSource,
    })>[];

    for (final indices in buckets.values) {
      if (indices.length < 2) continue;
      for (var p = 0; p < indices.length; p++) {
        final i = indices[p];
        final a = sorted[i];
        final oidsA = orderIdsByIdx[i];
        for (var q = p + 1; q < indices.length; q++) {
          final j = indices[q];
          final b = sorted[j];
          final diff = b.createdAt.difference(a.createdAt).abs();
          if (diff > const Duration(hours: 24)) break;

          // 已在规则层归入同一组的无需重复送检
          final gA = groupByTxId[a.id];
          if (gA != null && gA == groupByTxId[b.id]) continue;

          // 双方均有不同官方单号：铁定不是同一笔
          final oidsB = orderIdsByIdx[j];
          if (oidsA.isNotEmpty &&
              oidsB.isNotEmpty &&
              !oidsA.any(oidsB.contains)) {
            continue;
          }

          // 双方为明确不同的自然人/具体品牌，或来自同一张群聊 AA 截图拆出的多人记录：绝不送检判重
          if (_isDistinctRealWorldCounterpartyPair(a, b)) {
            continue;
          }

          final crossSource = a.source != b.source;
          final sameDay = _isSameCalendarDay(a.createdAt, b.createdAt);
          if ((crossSource && sameDay) ||
              (crossSource && diff <= const Duration(hours: 6)) ||
              (!crossSource && diff <= const Duration(minutes: 30))) {
            candidates.add((
              a: a,
              b: b,
              diff: diff,
              crossSource: crossSource,
            ));
          }
        }
      }
    }

    candidates.sort((x, y) {
      if (x.crossSource != y.crossSource) {
        return x.crossSource ? -1 : 1;
      }
      return x.diff.compareTo(y.diff);
    });

    return candidates
        .take(maxPairs)
        .map((e) => (a: e.a, b: e.b))
        .toList();
  }

  static int _recordRichnessScore(TransactionRecord tx) {
    var score = 0;
    if (tx.categoryId != 'other') score += 5;
    if (isLearnableMerchant(tx.merchant) &&
        !isMultiCategoryPlatform(tx.merchant)) {
      score += 4;
    } else if (isLearnableMerchant(tx.merchant)) {
      score += 2;
    }
    if (_orderIdsOfRecord(tx).isNotEmpty) score += 4;
    if (tx.rawText.trim().isNotEmpty) score += 2;
    if (tx.paymentMethod.trim().isNotEmpty &&
        tx.paymentMethod.trim() != '其他支付') {
      score += 2;
    }
    if (tx.note.trim().isNotEmpty) score += 2;
    if (tx.source == TransactionSource.csvImport) score += 1;
    return score;
  }

  /// 合并去重时「保富不丢信息」：保留主项的分类与商户，同时补齐重复项里携带的交易单号、具体支付方式与附注。
  static TransactionRecord _mergeKeeperWithDuplicates(
    TransactionRecord keeper,
    List<TransactionRecord> duplicates,
  ) {
    var catId = keeper.categoryId;
    var catName = keeper.categoryName;
    var merchant = keeper.merchant;
    var method = keeper.paymentMethod;
    var note = keeper.note.trim();
    var rawText = keeper.rawText.trim();
    final knownOrderIds = _orderIdsOfRecord(keeper);

    for (final dup in duplicates) {
      if (catId == 'other' && dup.categoryId != 'other') {
        catId = dup.categoryId;
        catName = dup.categoryName;
      }
      if ((!isLearnableMerchant(merchant) ||
              isMultiCategoryPlatform(merchant)) &&
          isLearnableMerchant(dup.merchant) &&
          !isMultiCategoryPlatform(dup.merchant)) {
        merchant = dup.merchant;
      }
      if ((method.trim().isEmpty ||
              method.trim() == '其他支付' ||
              method.trim() == '微信支付' ||
              method.trim() == '支付宝') &&
          dup.paymentMethod.trim().isNotEmpty &&
          dup.paymentMethod.trim() != '其他支付' &&
          dup.paymentMethod.trim() != method.trim()) {
        // 若另一笔带有更具体的资金渠道（如「浦发银行」「支付宝花呗」），自动补全
        if (dup.paymentMethod.contains('银行') ||
            dup.paymentMethod.contains('花呗') ||
            dup.paymentMethod.contains('零钱通') ||
            dup.paymentMethod.contains('白条') ||
            method.trim().isEmpty ||
            method.trim() == '其他支付') {
          method = dup.paymentMethod;
        }
      }
      if (note.isEmpty && dup.note.trim().isNotEmpty) {
        note = dup.note.trim();
      }
      if (rawText.isEmpty && dup.rawText.trim().isNotEmpty) {
        rawText = dup.rawText.trim();
      } else {
        for (final oid in _orderIdsOfRecord(dup)) {
          if (!knownOrderIds.contains(oid)) {
            knownOrderIds.add(oid);
            rawText = rawText.isEmpty ? '交易单号: $oid' : '$rawText\n交易单号: $oid';
          }
        }
      }
    }

    return keeper.copyWith(
      categoryId: catId,
      categoryName: catName,
      merchant: merchant,
      paymentMethod: method,
      note: note,
      rawText: rawText,
      aiReviewed: keeper.aiReviewed || duplicates.any((d) => d.aiReviewed),
      updatedAt: DateTime.now(),
    );
  }
}
