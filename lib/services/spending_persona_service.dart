import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';

/// 消费人格图腾类型（对应水墨人物徽章绘制）。
const Set<String> kPersonaArchetypes = {
  'moonlight', // 月光浪客
  'coffee', // 咖香续命仙
  'foodie', // 烟火饕客
  'minimalist', // 守海极简家
  'shopaholic', // 锦盒鉴赏家
  'traveler', // 乘风行海客
  'nightowl', // 踏月夜行客
  'balanced', // 潮汐掌舵手
};

/// 单月消费人物画像模型（支持本地即时推演与 AI 深度定制生成，按月持久化缓存）。
class SpendingPersonaReport {
  const SpendingPersonaReport({
    required this.monthKey,
    required this.title,
    required this.subtitle,
    required this.archetype,
    required this.tagline,
    required this.tags,
    required this.portraitStory,
    required this.advice,
    required this.restraintScore,
    required this.foodieScore,
    required this.indulgenceScore,
    required this.rhythmScore,
    required this.isAiGenerated,
    required this.generatedAt,
    this.txCountAtGeneration = 0,
  });

  final String monthKey;
  final String title;
  final String subtitle;
  final String archetype;
  final String tagline;
  final List<String> tags;
  final String portraitStory;
  final String advice;
  final int restraintScore;
  final int foodieScore;
  final int indulgenceScore;
  final int rhythmScore;
  final bool isAiGenerated;
  final DateTime generatedAt;
  final int txCountAtGeneration;

  String get normalizedArchetype =>
      kPersonaArchetypes.contains(archetype) ? archetype : 'balanced';

  Map<String, dynamic> toJson() => {
        'monthKey': monthKey,
        'title': title,
        'subtitle': subtitle,
        'archetype': normalizedArchetype,
        'tagline': tagline,
        'tags': tags,
        'portraitStory': portraitStory,
        'advice': advice,
        'restraintScore': restraintScore.clamp(0, 100),
        'foodieScore': foodieScore.clamp(0, 100),
        'indulgenceScore': indulgenceScore.clamp(0, 100),
        'rhythmScore': rhythmScore.clamp(0, 100),
        'isAiGenerated': isAiGenerated,
        'generatedAt': generatedAt.toIso8601String(),
        'txCountAtGeneration': txCountAtGeneration,
      };

  factory SpendingPersonaReport.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final parsedTags = rawTags is List
        ? rawTags
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .take(5)
            .toList()
        : <String>[];
    final arch = (json['archetype'] as String?)?.trim().toLowerCase() ?? 'balanced';
    return SpendingPersonaReport(
      monthKey: (json['monthKey'] as String?) ?? '',
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? (json['title'] as String).trim()
          : '潮汐掌舵手',
      subtitle: (json['subtitle'] as String?)?.trim() ?? '收支有度的生活观察者',
      archetype: kPersonaArchetypes.contains(arch) ? arch : 'balanced',
      tagline: (json['tagline'] as String?)?.trim() ?? '',
      tags: parsedTags,
      portraitStory: (json['portraitStory'] as String?)?.trim() ?? '',
      advice: (json['advice'] as String?)?.trim() ?? '',
      restraintScore: ((json['restraintScore'] as num?)?.round() ?? 60).clamp(0, 100),
      foodieScore: ((json['foodieScore'] as num?)?.round() ?? 50).clamp(0, 100),
      indulgenceScore: ((json['indulgenceScore'] as num?)?.round() ?? 50).clamp(0, 100),
      rhythmScore: ((json['rhythmScore'] as num?)?.round() ?? 65).clamp(0, 100),
      isAiGenerated: (json['isAiGenerated'] as bool?) ?? false,
      generatedAt: DateTime.tryParse((json['generatedAt'] as String?) ?? '') ??
          DateTime.now(),
      txCountAtGeneration: (json['txCountAtGeneration'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 消费人物画像服务：
/// 1. 离线引擎基于当月真实账单即时产出「水墨人物画像」（零等待、断网可用）；
/// 2. 开启 AI 接口后支持一键生成高度个性化、带幽默洞察的「AI 专属人物画像」。
class SpendingPersonaService {
  SpendingPersonaService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  final http.Client _httpClient;

  static final RegExp _coffeeRegex = RegExp(
    r'咖啡|瑞幸|星巴克|库迪|manner|luckin|starbucks|奶茶|霸王茶姬|喜茶|奈雪|茶百道|蜜雪|古茗|一点点|沪上阿姨|茶颜',
    caseSensitive: false,
  );

  static String monthKeyFor(DateTime month) =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}';

  static String yearKeyFor(int year) => 'year-$year';

  /// 基于当月或全年真实消费行为即时推演本地人物画像。
  SpendingPersonaReport buildLocalPersona({
    required DateTime month,
    required List<TransactionRecord> monthTransactions,
    required double netMonthExpense,
    required double monthIncome,
    required double monthlyBudget,
    bool isAnnual = false,
  }) {
    final key = isAnnual ? yearKeyFor(month.year) : monthKeyFor(month);
    final periodWord = isAnnual ? '${month.year}年度' : '本月';
    final expenses = monthTransactions
        .where((t) => t.type == TransactionType.expense)
        .toList();

    if (expenses.isEmpty) {
      return SpendingPersonaReport(
        monthKey: key,
        title: '静海待墨人',
        subtitle: isAnnual ? '${month.year}年度尚白 · 蓄势待发' : '账卷尚白 · 蓄势待发',
        archetype: 'balanced',
        tagline: '$periodWord尚未落墨，钱包如平静海面波澜不惊。',
        tags: [
          isAnnual ? '#${month.year}零支出' : '#零花销起步',
          '#蓄力攒钱',
          '#静海观察者',
        ],
        portraitStory: '$periodWord还没有支出记录，等记下几笔日常开销后，海先生就能为你勾勒专属的$periodWord消费人物画像，点击下方按钮还能让 AI 给出更毒舌有趣的深度画像。',
        advice: '先随手记下今天的第一杯咖啡或一顿午饭，点亮专属人物签。',
        restraintScore: 92,
        foodieScore: 20,
        indulgenceScore: 15,
        rhythmScore: 80,
        isAiGenerated: false,
        generatedAt: DateTime.now(),
        txCountAtGeneration: 0,
      );
    }

    final activeMonthTotals = <int, double>{};
    for (final tx in expenses) {
      activeMonthTotals[tx.createdAt.month] =
          (activeMonthTotals[tx.createdAt.month] ?? 0) + tx.amount;
    }
    final effectiveBudget = isAnnual && monthlyBudget > 0
        ? monthlyBudget * activeMonthTotals.length.clamp(1, 12)
        : monthlyBudget;
    final peakMonthEntry = isAnnual && activeMonthTotals.isNotEmpty
        ? (activeMonthTotals.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first
        : null;
    final peakMonthText = peakMonthEntry != null
        ? '，全年最高峰落在 ${peakMonthEntry.key} 月（¥${peakMonthEntry.value.toStringAsFixed(0)}）'
        : '';

    final stats = _analyzeMonthStats(
      expenses: expenses,
      netMonthExpense: netMonthExpense,
      monthIncome: monthIncome,
      monthlyBudget: effectiveBudget,
    );

    final budgetRatio = stats.budgetRatio;
    final restraint = effectiveBudget > 0
        ? (100 - (budgetRatio * 75)).round().clamp(12, 98)
        : (82 - (stats.avgTicket / 20)).round().clamp(25, 90);
    final foodie = ((stats.foodRatio * 125) +
            ((isAnnual ? (stats.coffeeCount / activeMonthTotals.length.clamp(1, 12)) : stats.coffeeCount) * 5))
        .round()
        .clamp(15, 98);
    final indulgence = (((stats.shoppingRatio + stats.entertainmentRatio) * 115) +
            (stats.weekendRatio * 28))
        .round()
        .clamp(15, 98);
    final rhythm = (92 - (stats.nightRatio * 70) - (stats.maxShare * 35))
        .round()
        .clamp(22, 96);

    final topMerchant = stats.topMerchantName;
    final topMerchantCount = stats.topMerchantCount;
    final biggest = stats.biggestTx;
    final coffeeThreshold = isAnnual ? (activeMonthTotals.length.clamp(1, 12) * 3) : 3;

    late final String archetype;
    late final String title;
    late final String subtitle;
    late final String tagline;
    late final List<String> tags;
    late final String story;
    late final String advice;

    if (effectiveBudget > 0 && budgetRatio >= 0.96) {
      archetype = 'moonlight';
      title = budgetRatio >= 1.15 ? '月光破浪侠' : '红线踏浪客';
      subtitle = isAnnual ? '年度预算边缘的潇洒消费派' : '预算边缘的潇洒消费派';
      tagline = '预算红线不是天花板，而是你起跳的踏板。';
      tags = [
        budgetRatio >= 1.0 ? '#预算已击穿' : '#冲刺月光族',
        if (topMerchant.isNotEmpty) '#偏爱$topMerchant',
        '#及时行乐派',
        if (stats.nightCount >= 2) '#深夜下单手',
      ].take(4).toList();
      story = '$periodWord已花 ¥${netMonthExpense.toStringAsFixed(0)}（达参考预算 ${(budgetRatio * 100).round()}%），共落笔 ${expenses.length} 次$peakMonthText。'
          '${biggest != null ? '最大一笔献给了「${biggest.merchant}」（¥${biggest.amount.toStringAsFixed(0)}），' : ''}'
          '花钱时毫不手软，情绪价值必须第一时间到位。';
      advice = '试着给非刚需消费设一道「冷静 10 分钟」缓冲，轻松多留出一笔海面余粮。';
    } else if (stats.nightCount >= 2 && stats.nightRatio >= 0.24) {
      archetype = 'nightowl';
      title = '踏月夜行客';
      subtitle = '入夜才苏醒的账单玩家';
      tagline = '白天克制如水，晚上十点后才是你的消费主场。';
      tags = [
        '#深夜放毒',
        '#夜行消费${(stats.nightRatio * 100).round()}%',
        if (topMerchant.isNotEmpty) '#常去$topMerchant',
        '#越夜越上头',
      ].take(4).toList();
      story = '$periodWord共有 ${stats.nightCount} 笔交易发生在 22:00 之后，占笔数 ${(stats.nightRatio * 100).round()}%$peakMonthText。'
          '白天的理智在夜色降临后悄然松绑，宵夜与深夜下单成了你的解压仪式。';
      advice = '睡前 1 小时把外卖和购物 App 挪到第二屏，很快能省下好几顿大餐。';
    } else if (stats.coffeeCount >= coffeeThreshold) {
      archetype = 'coffee';
      title = '咖香续命仙';
      subtitle = '液体能量忠实拥趸';
      tagline = '别人靠睡眠充电，你靠早 C 晚茶续命。';
      tags = [
        '#$periodWord${stats.coffeeCount}杯续命',
        if (topMerchant.isNotEmpty) '#$topMerchant常客',
        '#精致打工人',
        '#多巴胺补给',
      ].take(4).toList();
      story = '$periodWord至少打卡了 ${stats.coffeeCount} 次咖啡或茶饮，'
          '${topMerchant.isNotEmpty && topMerchantCount >= 2 ? '其中「$topMerchant」高频出现 $topMerchantCount 次，' : ''}'
          '每一杯都是对抗疲惫的小确幸，也是你生活节奏的节拍器。';
      advice = '常去的茶咖品牌顺手领周卡/次卡，同样的快乐直接打七折。';
    } else if (stats.foodRatio >= 0.42) {
      archetype = 'foodie';
      title = '人间烟火饕客';
      subtitle = '把钱花在胃里的幸福派';
      tagline = '唯爱与美食不可辜负，账单大半飘着饭菜香。';
      tags = [
        '#餐饮占${(stats.foodRatio * 100).round()}%',
        if (topMerchant.isNotEmpty) '#打卡$topMerchant',
        '#吃饱才有劲',
        '#烟火生活家',
      ].take(4).toList();
      story = '$periodWord餐饮开销占比高达 ${(stats.foodRatio * 100).round()}%，平均每笔支出 ¥${stats.avgTicket.toStringAsFixed(0)}$peakMonthText。'
          '${topMerchant.isNotEmpty ? '「$topMerchant」荣登高频食堂，' : ''}比起虚无的消费，你更懂好好吃饭的踏实感。';
      advice = '把工作餐和周末聚餐拆开看，既能守住口福也能看清隐藏的外卖溢价。';
    } else if (stats.shoppingRatio >= 0.35) {
      archetype = 'shopaholic';
      title = '锦盒鉴赏家';
      subtitle = '热衷拆箱与好物升级';
      tagline = '快递驿站记得你的名字，每次拆箱都是小型庆典。';
      tags = [
        '#购物占${(stats.shoppingRatio * 100).round()}%',
        '#好物收藏家',
        if (biggest != null) '#大单${biggest.merchant}',
        '#装备升级党',
      ].take(4).toList();
      story = '$periodWord日用与购物占总花销 ${(stats.shoppingRatio * 100).round()}%$peakMonthText，'
          '${biggest != null ? '单笔最高落在「${biggest.merchant}」¥${biggest.amount.toStringAsFixed(0)}，' : ''}'
          '你愿意为顺手的好物买单，持续升级日常生活的质感。';
      advice = '下单前看一眼预算余量，把「想要」先放购物车躺 24 小时，冲动立减一半。';
    } else if (stats.transportRatio >= 0.28) {
      archetype = 'traveler';
      title = '乘风行海客';
      subtitle = '永远在路上的城市穿梭者';
      tagline = '车轮与航线丈量日常，时间比车费更贵。';
      tags = [
        '#出行占${(stats.transportRatio * 100).round()}%',
        '#效率优先',
        '#城市穿梭者',
      ];
      story = '$periodWord交通出行花销占比 ${(stats.transportRatio * 100).round()}%$peakMonthText，通勤与奔波占据了账单的重要一角，你习惯用合理的花销换取更从容的时间。';
      advice = '高频通勤线路可搭配地铁/打车月卡，润物细无声地省下一笔通勤费。';
    } else if (effectiveBudget > 0 && budgetRatio <= 0.55 && expenses.length >= 3) {
      archetype = 'minimalist';
      title = '守海极简家';
      subtitle = '稳如定海神针的克制派';
      tagline = '面对诱惑心如止水，预算余量让人羡慕。';
      tags = [
        '#预算仅用${(budgetRatio * 100).round()}%',
        '#攒钱潜力学霸',
        '#理性消费派',
        '#财务定力满格',
      ];
      story = '$periodWord累计支出 ¥${netMonthExpense.toStringAsFixed(0)}，仅用掉参考预算的 ${(budgetRatio * 100).round()}%，共 ${expenses.length} 笔消费笔笔清醒$peakMonthText。你很清楚钱该流向哪里，几乎不被冲动左右。';
      advice = '克制得很棒！也可以留出一小笔「无罪恶感奖励金」犒劳自己。';
    } else {
      archetype = 'balanced';
      title = '潮汐掌舵手';
      subtitle = '张弛有度的均衡生活家';
      tagline = '花得讲究、留得从容，把生活节奏拿捏得刚刚好。';
      tags = [
        '#收支均衡',
        if (stats.topCategoryName.isNotEmpty) '#主力${stats.topCategoryName}',
        if (topMerchant.isNotEmpty) '#常客$topMerchant',
        '#稳健生活派',
      ].take(4).toList();
      story = '$periodWord共记录 ${expenses.length} 笔支出，合计 ¥${netMonthExpense.toStringAsFixed(0)}$peakMonthText，'
          '${stats.topCategoryName.isNotEmpty ? '花销重心在「${stats.topCategoryName}」' : '结构分布清晰'}。'
          '不盲目省钱也不轻易失控，是把日常过出掌控感的类型。';
      advice = '保持现在的记账节奏，定期回看一次「支付途径」分布，能让小额隐形支出更透明。';
    }

    return SpendingPersonaReport(
      monthKey: key,
      title: title,
      subtitle: subtitle,
      archetype: archetype,
      tagline: tagline,
      tags: tags,
      portraitStory: story,
      advice: advice,
      restraintScore: restraint,
      foodieScore: foodie,
      indulgenceScore: indulgence,
      rhythmScore: rhythm,
      isAiGenerated: false,
      generatedAt: DateTime.now(),
      txCountAtGeneration: monthTransactions.length,
    );
  }

  /// 调用用户配置的 OpenAI 兼容模型，基于当月或全年真实消费习惯深度生成个性化人物画像。
  Future<SpendingPersonaReport> generateAiPersona({
    required AiParserConfig config,
    required DateTime month,
    required List<TransactionRecord> monthTransactions,
    required double netMonthExpense,
    required double monthIncome,
    required double monthlyBudget,
    bool isAnnual = false,
  }) async {
    if (!config.hasCredentials) {
      throw Exception('请先在「器用 → AI 智能解析」中填写 Base URL 与 API Key');
    }
    final expenses = monthTransactions
        .where((t) => t.type == TransactionType.expense)
        .toList();
    if (expenses.isEmpty) {
      throw Exception(
        isAnnual
            ? '${month.year}年暂无支出账单，先记几笔再来请 AI 推演年度画像吧'
            : '当前月份暂无支出账单，先记几笔再来请 AI 推演画像吧',
      );
    }

    final fallback = buildLocalPersona(
      month: month,
      monthTransactions: monthTransactions,
      netMonthExpense: netMonthExpense,
      monthIncome: monthIncome,
      monthlyBudget: monthlyBudget,
      isAnnual: isAnnual,
    );
    final activeMonthTotals = <int, double>{};
    for (final tx in expenses) {
      activeMonthTotals[tx.createdAt.month] =
          (activeMonthTotals[tx.createdAt.month] ?? 0) + tx.amount;
    }
    final effectiveBudget = isAnnual && monthlyBudget > 0
        ? monthlyBudget * activeMonthTotals.length.clamp(1, 12)
        : monthlyBudget;
    final stats = _analyzeMonthStats(
      expenses: expenses,
      netMonthExpense: netMonthExpense,
      monthIncome: monthIncome,
      monthlyBudget: effectiveBudget,
    );

    final sortedMonths = activeMonthTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final summaryPayload = {
      'scope': isAnnual ? 'annual' : 'monthly',
      'period': isAnnual ? '${month.year}年度' : '${month.year}年${month.month}月',
      'expenseCount': expenses.length,
      if (isAnnual) 'activeMonthsCount': activeMonthTotals.length,
      if (isAnnual && sortedMonths.isNotEmpty)
        'peakSpendingMonth': {
          'month': '${sortedMonths.first.key}月',
          'amount': double.parse(sortedMonths.first.value.toStringAsFixed(2)),
        },
      'netExpense': double.parse(netMonthExpense.toStringAsFixed(2)),
      'income': double.parse(monthIncome.toStringAsFixed(2)),
      'referenceBudget': double.parse(effectiveBudget.toStringAsFixed(2)),
      'budgetUsedPercent':
          effectiveBudget > 0 ? (stats.budgetRatio * 100).round() : null,
      'avgExpense': double.parse(stats.avgTicket.toStringAsFixed(2)),
      'lateNightExpenseCount': stats.nightCount,
      'coffeeTeaCount': stats.coffeeCount,
      'weekendExpenseRatioPercent': (stats.weekendRatio * 100).round(),
      'topCategories': stats.topCategories
          .map(
            (e) => {
              'name': e.key,
              'amount': double.parse(e.value.toStringAsFixed(2)),
            },
          )
          .toList(),
      'topMerchants': stats.topMerchants
          .map(
            (e) => {
              'merchant': e.merchant,
              'count': e.count,
              'total': double.parse(e.total.toStringAsFixed(2)),
            },
          )
          .toList(),
      if (stats.biggestTx != null)
        'biggestExpense': {
          'merchant': stats.biggestTx!.merchant,
          'category': stats.biggestTx!.categoryName,
          'amount': double.parse(stats.biggestTx!.amount.toStringAsFixed(2)),
        },
      'recentSamples': expenses
          .take(isAnnual ? 12 : 8)
          .map(
            (t) =>
                '${t.createdAt.month}/${t.createdAt.day} ${t.createdAt.hour.toString().padLeft(2, '0')}:00 ${t.merchant}(${t.categoryName}) ¥${t.amount.toStringAsFixed(1)}',
          )
          .toList(),
    };

    final scopeLabel = isAnnual ? '年度' : '月度';
    final systemPrompt = '''
你是「海先生记账本」的 AI 消费人格画像师，擅长把用户真实的$scopeLabel消费数据提炼成一张既有趣、带一点恰到好处的幽默吐槽，又让人有共鸣的中文「水墨$scopeLabel消费人物画像签」（类似网易云年度人格/年度账单人设）。

必须严格只输出单个合法 JSON 对象，禁止输出任何 Markdown 代码块或额外解释，字段如下：
{
  "title": "4到7个字的酷炫中文人物称号，例如：月光破浪侠、瑞幸名誉股东、深夜烟火食神、守海极简大师",
  "subtitle": "8到14字副标题定位",
  "archetype": "必须严格从以下 8 个枚举中选一个最贴切的：moonlight, coffee, foodie, minimalist, shopaholic, traveler, nightowl, balanced",
  "tagline": "14到28字一针见血、好玩又有画面感的判词",
  "tags": ["#标签1", "#标签2", "#标签3", "#标签4"],
  "portraitStory": "65到115字的人物画像素描，自然融入用户真实的TOP商户名、分类偏好、${isAnnual ? '年度消费高峰月份、' : ''}时段特征或预算状态，有温度有梗但不说教",
  "advice": "25到50字的一条轻松且可执行的${isAnnual ? '新一年' : '下月'}花钱/省钱建议",
  "restraintScore": 0到100整数（克制度）,
  "foodieScore": 0到100整数（烟火气）,
  "indulgenceScore": 0到100整数（享乐值）,
  "rhythmScore": 0到100整数（规律度）
}
''';

    final userPrompt =
        '请根据下面这位用户${isAnnual ? "${month.year}年度" : "本月"}的真实消费统计，为其生成专属 AI $scopeLabel消费人物画像 JSON：\n${jsonEncode(summaryPayload)}';

    final endpoint = _buildChatCompletionsUri(config.baseUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${config.apiKey.trim()}',
    };

    Future<http.Response> sendReq({required bool withJsonFormat}) {
      final body = <String, dynamic>{
        'model': config.model.trim().isEmpty ? 'deepseek-chat' : config.model.trim(),
        'temperature': 0.82,
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userPrompt},
        ],
        if (withJsonFormat) 'response_format': {'type': 'json_object'},
      };
      return _httpClient
          .post(endpoint, headers: headers, body: jsonEncode(body))
          .timeout(Duration(seconds: config.timeoutSeconds.clamp(12, 45)));
    }

    var response = await sendReq(withJsonFormat: true);
    if (response.statusCode == 400) {
      response = await sendReq(withJsonFormat: false);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('AI 画像生成失败（HTTP ${response.statusCode}）');
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final content = _extractAssistantText(decoded);
    final jsonMap = _extractJsonObject(content);
    if (jsonMap == null) {
      throw Exception('AI 返回格式未能解析为人物画像，请稍后重试');
    }

    final rawArch = (jsonMap['archetype'] as String?)?.trim().toLowerCase() ?? '';
    final rawTags = jsonMap['tags'];
    final tags = rawTags is List
        ? rawTags
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .map((e) => e.startsWith('#') ? e : '#$e')
            .take(4)
            .toList()
        : <String>[];

    String pickStr(String key, String fb) {
      final v = (jsonMap[key] as String?)?.trim() ?? '';
      return v.isNotEmpty ? v : fb;
    }

    int pickScore(String key, int fb) {
      final raw = jsonMap[key];
      if (raw is num) return raw.round().clamp(0, 100);
      if (raw is String) {
        final p = double.tryParse(raw.trim());
        if (p != null) return p.round().clamp(0, 100);
      }
      return fb;
    }

    return SpendingPersonaReport(
      monthKey: fallback.monthKey,
      title: pickStr('title', fallback.title),
      subtitle: pickStr('subtitle', fallback.subtitle),
      archetype: kPersonaArchetypes.contains(rawArch)
          ? rawArch
          : fallback.archetype,
      tagline: pickStr('tagline', fallback.tagline),
      tags: tags.isNotEmpty ? tags : fallback.tags,
      portraitStory: pickStr('portraitStory', fallback.portraitStory),
      advice: pickStr('advice', fallback.advice),
      restraintScore: pickScore('restraintScore', fallback.restraintScore),
      foodieScore: pickScore('foodieScore', fallback.foodieScore),
      indulgenceScore: pickScore('indulgenceScore', fallback.indulgenceScore),
      rhythmScore: pickScore('rhythmScore', fallback.rhythmScore),
      isAiGenerated: true,
      generatedAt: DateTime.now(),
      txCountAtGeneration: monthTransactions.length,
    );
  }

  Uri _buildChatCompletionsUri(String rawBaseUrl) {
    final clean = rawBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.endsWith('/chat/completions')) {
      return Uri.parse(clean);
    }
    if (clean.endsWith('/v1')) {
      return Uri.parse('$clean/chat/completions');
    }
    return Uri.parse('$clean/chat/completions');
  }

  String _extractAssistantText(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final choices = decoded['choices'];
      if (choices is List && choices.isNotEmpty) {
        final first = choices.first;
        if (first is Map<String, dynamic>) {
          final msg = first['message'];
          if (msg is Map<String, dynamic>) {
            final content = msg['content'];
            if (content is String) return content;
            if (content is List) {
              return content
                  .whereType<Map<String, dynamic>>()
                  .map((p) => (p['text'] as String?) ?? '')
                  .join('\n');
            }
          }
        }
      }
    }
    return '';
  }

  Map<String, dynamic>? _extractJsonObject(String raw) {
    var cleaned = raw
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
        .replaceAll(RegExp(r'```(?:json)?', caseSensitive: false), '')
        .replaceAll('```', '')
        .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    cleaned = cleaned.substring(start, end + 1);
    try {
      final obj = jsonDecode(cleaned);
      return obj is Map<String, dynamic> ? obj : null;
    } catch (_) {
      return null;
    }
  }

  _MonthBehaviorStats _analyzeMonthStats({
    required List<TransactionRecord> expenses,
    required double netMonthExpense,
    required double monthIncome,
    required double monthlyBudget,
  }) {
    final grossTotal = expenses.fold(0.0, (s, t) => s + t.amount);
    final catMap = <String, double>{};
    final catNameMap = <String, double>{};
    final merchantCounts = <String, int>{};
    final merchantTotals = <String, double>{};

    var nightCount = 0;
    var coffeeCount = 0;
    var weekendSpend = 0.0;
    TransactionRecord? biggest;

    for (final tx in expenses) {
      catMap[tx.categoryId] = (catMap[tx.categoryId] ?? 0) + tx.amount;
      final cname = tx.categoryName.trim().isEmpty ? '其他支出' : tx.categoryName.trim();
      catNameMap[cname] = (catNameMap[cname] ?? 0) + tx.amount;

      final m = tx.merchant.trim();
      if (m.isNotEmpty && m != '日常消费') {
        merchantCounts[m] = (merchantCounts[m] ?? 0) + 1;
        merchantTotals[m] = (merchantTotals[m] ?? 0) + tx.amount;
      }

      if (tx.createdAt.hour >= 22 || tx.createdAt.hour < 5) {
        nightCount++;
      }
      if (tx.categoryId == 'coffee' ||
          _coffeeRegex.hasMatch(tx.merchant) ||
          _coffeeRegex.hasMatch(tx.note) ||
          _coffeeRegex.hasMatch(tx.categoryName)) {
        coffeeCount++;
      }
      if (tx.createdAt.weekday == DateTime.saturday ||
          tx.createdAt.weekday == DateTime.sunday) {
        weekendSpend += tx.amount;
      }
      if (biggest == null || tx.amount > biggest.amount) {
        biggest = tx;
      }
    }

    final sortedCats = catNameMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final sortedMerchants = merchantTotals.entries
        .map(
          (e) => _MerchantFreq(
            merchant: e.key,
            count: merchantCounts[e.key] ?? 1,
            total: e.value,
          ),
        )
        .toList()
      ..sort((a, b) {
        final cmp = b.count.compareTo(a.count);
        return cmp != 0 ? cmp : b.total.compareTo(a.total);
      });

    final denom = grossTotal > 0 ? grossTotal : 1.0;
    final foodSum = (catMap['food'] ?? 0) + (catMap['coffee'] ?? 0);
    return _MonthBehaviorStats(
      budgetRatio: monthlyBudget > 0 ? netMonthExpense / monthlyBudget : 0,
      avgTicket: grossTotal / expenses.length,
      foodRatio: foodSum / denom,
      shoppingRatio: (catMap['shopping'] ?? 0) / denom,
      transportRatio: (catMap['transport'] ?? 0) / denom,
      entertainmentRatio: (catMap['entertainment'] ?? 0) / denom,
      nightCount: nightCount,
      nightRatio: nightCount / expenses.length,
      coffeeCount: coffeeCount,
      weekendRatio: weekendSpend / denom,
      maxShare: biggest != null ? biggest.amount / denom : 0,
      topCategoryName: sortedCats.isNotEmpty ? sortedCats.first.key : '',
      topMerchantName: sortedMerchants.isNotEmpty ? sortedMerchants.first.merchant : '',
      topMerchantCount: sortedMerchants.isNotEmpty ? sortedMerchants.first.count : 0,
      biggestTx: biggest,
      topCategories: sortedCats.take(5).toList(),
      topMerchants: sortedMerchants.take(6).toList(),
    );
  }
}

class _MerchantFreq {
  const _MerchantFreq({
    required this.merchant,
    required this.count,
    required this.total,
  });

  final String merchant;
  final int count;
  final double total;
}

class _MonthBehaviorStats {
  const _MonthBehaviorStats({
    required this.budgetRatio,
    required this.avgTicket,
    required this.foodRatio,
    required this.shoppingRatio,
    required this.transportRatio,
    required this.entertainmentRatio,
    required this.nightCount,
    required this.nightRatio,
    required this.coffeeCount,
    required this.weekendRatio,
    required this.maxShare,
    required this.topCategoryName,
    required this.topMerchantName,
    required this.topMerchantCount,
    required this.biggestTx,
    required this.topCategories,
    required this.topMerchants,
  });

  final double budgetRatio;
  final double avgTicket;
  final double foodRatio;
  final double shoppingRatio;
  final double transportRatio;
  final double entertainmentRatio;
  final int nightCount;
  final double nightRatio;
  final int coffeeCount;
  final double weekendRatio;
  final double maxShare;
  final String topCategoryName;
  final String topMerchantName;
  final int topMerchantCount;
  final TransactionRecord? biggestTx;
  final List<MapEntry<String, double>> topCategories;
  final List<_MerchantFreq> topMerchants;
}
