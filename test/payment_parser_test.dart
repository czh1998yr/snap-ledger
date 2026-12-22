import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/ai_bill_assistant_service.dart';
import 'package:snap_ledger/services/ai_payment_parser.dart';
import 'package:snap_ledger/services/cloud_sync_service.dart';
import 'package:snap_ledger/services/ios_guide_bridge.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/services/local_payment_parser.dart';
import 'package:snap_ledger/services/transaction_deduplicator.dart';
import 'package:snap_ledger/state/ledger_controller.dart';
import 'package:snap_ledger/ui/ink_theme.dart';

void main() {
  const parser = LocalPaymentParser();
  final refNow = DateTime(2026, 12, 7, 9, 15);

  group('LocalPaymentParser', () {
    test('parses WeChat Pay success screenshot text and ignores status bar time',
        () {
      const sample = '''
09:15
5G
微信支付
支付成功
瑞幸咖啡(科技园店)
¥18.90
付款方式: 零钱通
完成
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(18.90, 0.001));
      expect(result.type, TransactionType.expense);
      expect(result.paymentMethod, '微信零钱通');
      expect(result.merchant, contains('瑞幸咖啡'));
      expect(result.suggestedCategoryId, 'food');
      expect(result.transactionTime, isNull);
    });

    test('parses WeChat historical bill detail screenshot with multi-line timestamp',
        () {
      const sample = '''
09:15
5G
瑞幸咖啡
-18.90
当前状态
支付成功
商品
生椰拿铁
支付时间
2026年3月15日 14:22:08
支付方式
零钱通
交易单号
4200002198202603151234567890
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(18.90, 0.001));
      expect(result.type, TransactionType.expense);
      expect(result.merchant, '瑞幸咖啡');
      expect(result.paymentMethod, '微信零钱通');
      expect(result.suggestedCategoryId, 'food');
      expect(result.transactionTime, DateTime(2026, 3, 15, 14, 22, 8));
    });

    test('parses Alipay historical bill detail screenshot', () {
      const sample = '''
09:15
账单详情
盒马鲜生
-86.40
交易成功
付款方式 花呗
商品说明 盒马生鲜订单
创建时间 2026-03-15 18:22:10
订单号 2026031522001412345678901234
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(86.40, 0.001));
      expect(result.type, TransactionType.expense);
      expect(result.merchant, '盒马鲜生');
      expect(result.paymentMethod, '支付宝花呗');
      expect(result.suggestedCategoryId, 'food');
      expect(result.transactionTime, DateTime(2026, 3, 15, 18, 22, 10));
    });

    test('parses historical refund detail screen as income with refund time', () {
      const sample = '''
账单详情
退款-瑞幸咖啡
+18.90
当前状态
已全额退款
退款时间
2026年3月16日 10:05:12
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(18.90, 0.001));
      expect(result.type, TransactionType.income);
      expect(result.transactionTime, DateTime(2026, 3, 16, 10, 5, 12));
    });

    test('prioritizes 支付时间 over 下单时间 and ignores 预计送达', () {
      const sample = '''
美团外卖
实付 ¥32.50
预计送达 2026-03-15 12:45
下单时间 2026-03-15 12:01:05
支付时间 2026-03-15 12:01:18
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(32.50, 0.001));
      expect(result.transactionTime, DateTime(2026, 3, 15, 12, 1, 18));
    });

    test('parses bank credit card SMS with day-time and rolls back month if future',
        () {
      const sample =
          '【招商银行】您尾号8821信用卡06日18:22消费人民币34.50元，商户：滴滴出行，当前可用额度26540.00元。';
      final sameMonthResult = parser.parse(sample, referenceNow: refNow);
      expect(sameMonthResult.amount, closeTo(34.50, 0.001));
      expect(sameMonthResult.type, TransactionType.expense);
      expect(sameMonthResult.paymentMethod, '招商银行');
      expect(sameMonthResult.merchant, '滴滴出行');
      expect(sameMonthResult.suggestedCategoryId, 'transport');
      expect(sameMonthResult.transactionTime, DateTime(2026, 12, 6, 18, 22));

      final earlierInMonthResult = parser.parse(
        sample,
        referenceNow: DateTime(2026, 12, 3, 9, 15),
      );
      expect(
        earlierInMonthResult.transactionTime,
        DateTime(2026, 11, 6, 18, 22),
      );
    });

    test('rolls back year for yearless month-day dates in the future', () {
      const sample = '''
支付宝
星巴克咖啡
-35.00
交易时间 12月28日 19:30
''';
      final result = parser.parse(
        sample,
        referenceNow: DateTime(2026, 4, 10, 9, 15),
      );

      expect(result.transactionTime, DateTime(2025, 12, 28, 19, 30));
    });

    test('parses relative day with Chinese meridiem', () {
      const sample = '''
Apple Pay
瑞幸咖啡
¥19.90
昨天 下午2:30
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.transactionTime, DateTime(2026, 12, 6, 14, 30));
    });

    test('ignores expiry and repayment dates', () {
      const sample = '''
招商银行信用卡
实付 ¥120.00
优惠券有效期至 2026-06-30
本期还款日 2026-04-20
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(120.00, 0.001));
      expect(result.transactionTime, isNull);
    });

    test('prefers actual paid amount over original price and coupon discount', () {
      const sample = '''
支付宝
付款成功
淘宝-优衣库官方旗舰店
原价 ¥249.00
优惠立减 ¥50.00
实付款 ¥199.00
付款方式: 花呗
''';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(199.00, 0.001));
      expect(result.type, TransactionType.expense);
      expect(result.paymentMethod, '支付宝花呗');
      expect(result.merchant, contains('优衣库'));
      expect(result.suggestedCategoryId, 'shopping');
    });

    test('detects refund/income notification cleanly', () {
      const sample = '【京东】您的订单已完成退款，退回金额 ¥68.00 元至原支付账户。';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, closeTo(68.00, 0.001));
      expect(result.type, TransactionType.income);
      expect(result.suggestedCategoryId, 'refund');
    });

    test('returns null amount when non-financial message arrives', () {
      const sample = '招商银行：本周五餐饮满100减30活动火热开启，点击领取！';
      final result = parser.parse(sample, referenceNow: refNow);

      expect(result.amount, isNull);
    });

    test('filters OTP, promo coupons with 元, and monthly statement summaries',
        () {
      const otp = '【招商银行】验证码882910，您正在支付199.00元，请勿泄露给他人。';
      const promo = '【中国移动】恭喜您获得50元话费券，点击立即领取，回复TD退订。';
      const statement = '【平安银行】您尾号1234信用卡本期账单金额3520.00元，最后还款日04月20日。';
      const realTxWithUnsub =
          '【工商银行】您尾号1234卡06日18:22支出50.00元，余额1200.00元。回复TD退订提醒。';

      expect(parser.parse(otp, referenceNow: refNow).amount, isNull);
      expect(parser.parse(promo, referenceNow: refNow).amount, isNull);
      expect(parser.parse(statement, referenceNow: refNow).amount, isNull);
      expect(
        parser.parse(realTxWithUnsub, referenceNow: refNow).amount,
        closeTo(50.00, 0.001),
      );
    });

    test('applies learned merchant rules with normalized branch suffix', () {
      const sample = '''
微信支付
支付成功
楼下小卖部(科技园店)
¥15.00
付款方式: 零钱
''';
      final result = parser.parse(
        sample,
        referenceNow: refNow,
        merchantRules: const {'楼下小卖部': 'food'},
      );

      expect(result.amount, closeTo(15.00, 0.001));
      expect(result.suggestedCategoryId, 'food');
    });

    test('splits multi-item natural language sentence into multiple payments', () {
      const text = '早饭包子8块，午饭美团外卖32.5，晚上滴滴打车18元';
      final items = parser.parseMultiple(text, referenceNow: refNow);

      expect(items.length, 3);
      expect(items[0].amount, closeTo(8.0, 0.001));
      expect(items[0].suggestedCategoryId, 'food');
      expect(items[1].amount, closeTo(32.5, 0.001));
      expect(items[1].suggestedCategoryId, 'food');
      expect(items[2].amount, closeTo(18.0, 0.001));
      expect(items[2].suggestedCategoryId, 'transport');
    });

    test('never splits a structured receipt or bank SMS into multiple items', () {
      const sms =
          '【招商银行】您尾号8821信用卡06日18:22消费人民币34.50元，商户：滴滴出行，当前可用额度26540.00元。';
      final items = parser.parseMultiple(sms, referenceNow: refNow);

      expect(items.length, 1);
      expect(items.first.amount, closeTo(34.50, 0.001));
    });

    test('extracts actual funding bank account on Alipay receipt by default and supports channel preference',
        () {
      const sample = '''
支付宝
付款成功
瑞幸咖啡(科技园店)
¥21.50
付款方式
浦发银行储蓄卡(1234)
''';
      final accountPref = parser.parse(
        sample,
        referenceNow: refNow,
        preferAccountPaymentMethod: true,
      );
      expect(accountPref.paymentMethod, '浦发银行');
      expect(accountPref.note, '尾号1234');

      final channelPref = parser.parse(
        sample,
        referenceNow: refNow,
        preferAccountPaymentMethod: false,
      );
      expect(channelPref.paymentMethod, '支付宝');
    });

    test('strips payment gateway prefixes, maps corporate entity names, and extracts card tail',
        () {
      const bankSms =
          '【浦发银行】您尾号6688储蓄卡06日12:30快捷支付28.50元，商户：财付通-瑞幸咖啡，余额3200.00元。';
      final smsRes = parser.parse(bankSms, referenceNow: refNow);
      expect(smsRes.amount, closeTo(28.50, 0.001));
      expect(smsRes.paymentMethod, '浦发银行');
      expect(smsRes.merchant, '瑞幸咖啡');
      expect(smsRes.suggestedCategoryId, 'food');
      expect(smsRes.note, '尾号6688');

      const entityBill = '''
微信支付
支付成功
收款方全称: 上海拉扎斯信息科技有限公司
¥36.80
付款方式: 零钱
''';
      final entityRes = parser.parse(entityBill, referenceNow: refNow);
      expect(entityRes.merchant, '饿了么');
      expect(entityRes.suggestedCategoryId, 'food');

      const refundSms = '【支付宝退款】您尾号1234银行卡于06日15:00原路退回人民币88.00元，对方户名：星巴克企业管理有限公司。';
      final refundRes = parser.parse(refundSms, referenceNow: refNow);
      expect(refundRes.type, TransactionType.income);
      expect(refundRes.amount, closeTo(88.00, 0.001));
      expect(refundRes.merchant, '星巴克');
      expect(refundRes.suggestedCategoryId, 'refund');
      expect(refundRes.note, '尾号1234');
    });

    test('parses JD, Douyin, PDD, Taobao, FlashBuy, and Meituan order screenshots accurately',
        () {
      // 1. 京东白条订单详情（实付款旁有「共减 ¥298.9 合计 ¥170.1」）
      const jdOrder = '''
完成
已签收
您的订单已签收，可对快递员的服务进行评价或打赏哦~
陈先生 138****0000
自营 骆驼 CAMEL 男鞋京东自营旗舰店
进店 >
回头客超3万 近90天5千好评 月销超10万件
骆驼 (CAMEL) 男鞋 到手¥170.1
¥469
实付款
共减 ¥298.9 合计 ¥170.1 >
订单编号 3000000000000001 复制
支付方式 白条账单 白条 >
60京豆 评价晒单
''';
      final jdRes = parser.parse(jdOrder, referenceNow: refNow);
      expect(jdRes.amount, closeTo(170.1, 0.001));
      expect(jdRes.paymentMethod, '京东白条');
      expect(jdRes.merchant, '骆驼 CAMEL 男鞋京东自营旗舰店');
      expect(jdRes.suggestedCategoryId, 'shopping');

      // 2. 抖音订单列表（无 App Logo，通过快捷指令「获取当前 App」传入抖音 + 底部推荐流）
      const douyinList = '''
全部订单 商城 团购 服务
骆驼官方鞋子 已优惠8.45元
襄阳桥沟小百货 >
已签收
家用简约风加厚全包落地式... ¥8.88
x1
实付 ¥5.88
更多 申请售后 查看物流 确认收货
试试 上传账单截图 帮您查找订单
吸尘器过滤网套 ¥19.9
''';
      final dyListRes = parser.parse(
        douyinList,
        sourceAppHint: '抖音',
        referenceNow: refNow,
      );
      expect(dyListRes.amount, closeTo(5.88, 0.001));
      expect(dyListRes.merchant, '襄阳桥沟小百货');
      expect(dyListRes.suggestedCategoryId, 'shopping');
      expect(dyListRes.note, '来自抖音');

      // 3. 抖音订单详情（实付/金额跨行 + 12月11日前完好可享干扰日期）
      const douyinDetail = '''
已签收
1天20小时后自动确认收货
包裹已送达，请确认商品无误
陈先生 138****0000 号码保护中
襄阳桥沟小百货 >
家用简约风加厚全包落地式风... ¥8.88
实付
¥5.88
订单编号 6000000000000000001 复制
服务保障
7天无理由退货 12月11日前完好可享 查看 >
''';
      final dyDetailRes = parser.parse(
        douyinDetail,
        sourceAppHint: '抖音',
        referenceNow: refNow,
      );
      expect(dyDetailRes.amount, closeTo(5.88, 0.001));
      expect(dyDetailRes.merchant, '襄阳桥沟小百货');
      expect(dyDetailRes.transactionTime, isNull);
      expect(dyDetailRes.note, '来自抖音');

      // 4. 拼多多猫砂订单（含「评价得0.5元微信打款」干扰弹窗与拼小圈推荐）
      const pddOrder = '''
交易成功
已签收 陈先生 138****0000 示例地址1号
喵小岛宠物食品用品官方旗舰店 品牌认证 官方旗舰 >
百亿补贴 喵小岛木薯猫砂 ¥29.74
补贴后共优惠¥5.67 先用后付 实付: ¥24.07 (免运费)
订单编号: 260101-300000000000001 复制
拼单已同步到拼小圈 查看 >
造砂工坊 官方旗舰店 40斤木薯猫砂
评价得0.5元微信打款
''';
      final pddRes = parser.parse(pddOrder, referenceNow: refNow);
      expect(pddRes.amount, closeTo(24.07, 0.001));
      expect(pddRes.merchant, '喵小岛宠物食品用品官方旗舰店');
      expect(pddRes.paymentMethod, isNot('微信支付'));
      expect(pddRes.suggestedCategoryId, 'shopping');
      expect(pddRes.note, '来自拼多多 · 先用后付');

      // 5. 淘宝先用后付待收货列表（实付款 ¥0 + 确认收货后再付款 ¥10.74 + 底部高价广告）
      const taobaoList = '''
全部订单 购物 闪购 飞猪
淘宝 司家电商建材首府店 >
卖家已发货
补墙膏刮大白色家用墙面修补膏 ¥10.74
11.27 含保险服务 实付款 ¥0
先用后付 确认收货后再付款¥10.74 可提前付款 >
先用后付订单送10淘金币
更多 加入购物车 查看物流 确认收货
Apple 授权经销商 ¥2811.86 已售4000+
''';
      final tbListRes = parser.parse(taobaoList, referenceNow: refNow);
      expect(tbListRes.amount, closeTo(10.74, 0.001));
      expect(tbListRes.merchant, '司家电商建材首府店');
      expect(tbListRes.suggestedCategoryId, 'shopping');
      expect(tbListRes.note, '来自淘宝 · 先用后付');

      // 6. 淘宝订单详情（全屏无“淘宝”字样，有商品总价 ¥11.9 / 实付价 ¥10.74 / 合计 ¥10.74）
      const taobaoDetail = '''
交易成功
已签收 示例地址1号
先用后付额外送60淘金币
司家电商建材首府店
88VIP好评率100%，客服平均25秒回复 进店逛逛 >
补墙膏刮大白色家用墙面修补... ¥11.9
实付价 ¥10.74 价格明细 >
商品总价 ¥11.9
店铺优惠 -¥0.6 >
平台优惠 平台券 -¥0.56 >
共减¥1.16 合计¥10.74
闲鱼转卖 再买一单 评价
''';
      final tbDetailRes = parser.parse(taobaoDetail, referenceNow: refNow);
      expect(tbDetailRes.amount, closeTo(10.74, 0.001));
      expect(tbDetailRes.merchant, '司家电商建材首府店');
      expect(tbDetailRes.suggestedCategoryId, 'shopping');
      expect(tbDetailRes.note, '来自淘宝');

      // 7. 美团闪购水果订单（多件商品各自带「实付」，整单「实付款 ¥14.09」在下方）
      const meituanFlash = '''
本单已提前16分钟送达
感谢您对美团的信任，期待再次光临。
商品费用
菠拿拿水果（六合路店） >
【爆品】阳光玫瑰+巨峰葡萄 200g 实付¥1.71
¥20.5
【水果桶】2斤冰镇脆甜西瓜桶 实付¥10.18
已省19.72元
打包费 ¥2.2
配送费 免配送费
返代金券 返39.0减5.0代金券
实付款
¥14.09
安心闪购 坏必赔 1项保障 >
专属权益
白银会员
''';
      final mtFlashRes = parser.parse(meituanFlash, referenceNow: refNow);
      expect(mtFlashRes.amount, closeTo(14.09, 0.001));
      expect(mtFlashRes.merchant, '菠拿拿水果（六合路店）');
      expect(mtFlashRes.suggestedCategoryId, 'food');
      expect(mtFlashRes.note, '来自美团');

      // 8. 淘宝闪购超市订单（多件单品「实付 ¥1.3 / ¥0.08」+「总优惠 ¥24.42 实付款 ¥2.88」+「总价 ¥27.3」）
      const taobaoFlash = '''
订单已送达
闪购 考拉生活超市(理工大学店) >
城市理享 植物木薯猫砂 1.25kg/袋 实付¥1.3
巨龙 百味丝香辣辣条 零食 实付¥0.08
打包费 ¥1
配送费 ¥0.5
价格明细 总优惠¥24.42 实付款¥2.88
总价 ¥27.3
满减活动 -¥5
红包/抵用券 -¥17
配送方式 蜂鸟准时达 >
''';
      final tbFlashRes = parser.parse(taobaoFlash, referenceNow: refNow);
      expect(tbFlashRes.amount, closeTo(2.88, 0.001));
      expect(tbFlashRes.merchant, '考拉生活超市(理工大学店)');
      expect(tbFlashRes.suggestedCategoryId, 'shopping');
      expect(tbFlashRes.note, '来自淘宝');

      // 9. 美团到店 KTV 订单（门店标签 + 营业中干扰时间 + 实际付款 ¥118 + 下单时间）
      const meituanKtv = '''
已消费
预订信息
门店 魅KTV·AI辅唱(彰泰天街店)
套餐 炫彩巨幕小包(3~5人) 纯唱套餐 >
时间 11-29 (周日) 15:30-18:30 (3小时)
魅KTV·AI辅唱(彰泰天街店) >
营业中 周一至周日 11:00-05:00
距您3.60km
订单信息
实际付款 ¥118 >
手机号码 138****0000
订单编号 5000000000000000001 复制
下单时间 2026-11-29 14:52:32
''';
      final mtKtvRes = parser.parse(
        meituanKtv,
        sourceAppHint: '美团',
        referenceNow: DateTime(2026, 12, 7, 15, 41),
      );
      expect(mtKtvRes.amount, closeTo(118.0, 0.001));
      expect(mtKtvRes.merchant, '魅KTV·AI辅唱(彰泰天街店)');
      expect(mtKtvRes.suggestedCategoryId, 'entertainment');
      expect(mtKtvRes.transactionTime, DateTime(2026, 11, 29, 14, 52, 32));
      expect(mtKtvRes.note, '来自美团');
    });

    test('resolves familiar-merchant auto-confirm streak and guards multi-category platforms',
        () {
      final t1 = TransactionRecord(
        id: 'tx1',
        amount: 21.5,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡(科技园店)',
        paymentMethod: '浦发银行',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '',
        createdAt: DateTime(2026, 12, 5, 9, 0),
      );
      final t2 = t1.copyWith(
        id: 'tx2',
        merchant: '瑞幸咖啡(万象城店)',
        createdAt: DateTime(2026, 12, 6, 9, 0),
      );
      final match = TransactionDeduplicator.resolveAutoConfirmCategory(
        merchant: '瑞幸咖啡(海岸城店)',
        type: TransactionType.expense,
        history: [t1, t2],
        merchantRules: const {'瑞幸咖啡': 'food'},
        threshold: 2,
      );
      expect(match, isNotNull);
      expect(match!.categoryId, 'food');
      expect(match.consecutiveCount, 2);

      // 手动改成别的分类后连续计数打断，不再免弹窗直记
      final t3 = t2.copyWith(
        id: 'tx3',
        categoryId: 'social',
        categoryName: '人情往来',
        createdAt: DateTime(2026, 12, 7, 9, 0),
      );
      final broken = TransactionDeduplicator.resolveAutoConfirmCategory(
        merchant: '瑞幸咖啡',
        type: TransactionType.expense,
        history: [t1, t2, t3],
        merchantRules: const {'瑞幸咖啡': 'social'},
        threshold: 2,
      );
      expect(broken, isNull);

      // 淘宝/京东等综合平台不自动跳过弹窗
      final tb1 = t1.copyWith(
        id: 'tb1',
        merchant: '淘宝商城',
        categoryId: 'shopping',
        categoryName: '日用购物',
      );
      final tb2 = tb1.copyWith(
        id: 'tb2',
        createdAt: DateTime(2026, 12, 6, 10, 0),
      );
      final tbMatch = TransactionDeduplicator.resolveAutoConfirmCategory(
        merchant: '淘宝商城',
        type: TransactionType.expense,
        history: [tb1, tb2],
        merchantRules: const {'淘宝商城': 'shopping'},
        threshold: 2,
      );
      expect(tbMatch, isNull);
    });
  });

  group('HybridPaymentParser transactionTime & fast-track', () {
    const aiConfig = AiParserConfig(
      enabled: true,
      baseUrl: 'https://example.test/v1',
      apiKey: 'test-key',
      model: 'test-model',
      aiFastTrack: false,
    );

    test('parses transactionTime returned by AI', () async {
      final client = MockClient((request) async {
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'amount': 38.0,
                  'type': 'expense',
                  'merchant': '星巴克',
                  'paymentMethod': '微信支付',
                  'categoryId': 'food',
                  'transactionTime': '2026-03-15 14:22:08',
                  'note': '',
                }),
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final result = await hybrid.parse(
        rawText: '星巴克 -38.00 支付时间 2026年3月15日 14:22:08',
        config: aiConfig,
        categories: kDefaultCategories,
        referenceNow: refNow,
      );

      expect(result.usedAi, isTrue);
      expect(result.transactionTime, DateTime(2026, 3, 15, 14, 22, 8));
    });

    test('falls back to local transactionTime when AI omits it', () async {
      final client = MockClient((request) async {
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'amount': 38.0,
                  'type': 'expense',
                  'merchant': '星巴克',
                  'paymentMethod': '微信支付',
                  'categoryId': 'food',
                  'transactionTime': null,
                  'note': '',
                }),
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final result = await hybrid.parse(
        rawText: '星巴克 -38.00\n支付时间: 2026-03-15 14:22:08',
        config: aiConfig,
        categories: kDefaultCategories,
        referenceNow: refNow,
      );

      expect(result.usedAi, isTrue);
      expect(result.transactionTime, DateTime(2026, 3, 15, 14, 22, 8));
    });

    test('aiFastTrack skips remote AI for familiar or high-confidence merchants and calls AI for unknown ones',
        () async {
      var callCount = 0;
      final client = MockClient((request) async {
        callCount++;
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'amount': 66.0,
                  'type': 'expense',
                  'merchant': '神秘新小店',
                  'paymentMethod': '微信支付',
                  'categoryId': 'entertainment',
                  'transactionTime': null,
                  'note': '',
                }),
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      const fastConfig = AiParserConfig(
        enabled: true,
        baseUrl: 'https://example.test/v1',
        apiKey: 'test-key',
        model: 'test-model',
        aiFastTrack: true,
      );
      final hybrid = HybridPaymentParser(httpClient: client);

      // 已知高置信商户 -> 免调 AI，0ms 本地快车道直接返回
      final fastRes = await hybrid.parse(
        rawText: '微信支付\n支付成功\n瑞幸咖啡\n¥18.90',
        config: fastConfig,
        categories: kDefaultCategories,
        referenceNow: refNow,
      );
      expect(fastRes.usedAi, isFalse);
      expect(fastRes.suggestedCategoryId, 'food');
      expect(callCount, 0);

      // 未知新商户（本地落入 other）-> 调用 AI 精准识别
      final aiRes = await hybrid.parse(
        rawText: '微信支付\n支付成功\n神秘新小店\n¥66.00',
        config: fastConfig,
        categories: kDefaultCategories,
        referenceNow: refNow,
      );
      expect(aiRes.usedAi, isTrue);
      expect(aiRes.suggestedCategoryId, 'entertainment');
      expect(callCount, 1);
    });

    test('injects local few-shot history, cross-validates hallucinated credit limit, and retries on HTTP 400',
        () async {
      final capturedBodies = <Map<String, dynamic>>[];
      var attempt = 0;
      final client = MockClient((request) async {
        attempt++;
        final bodyMap = jsonDecode(request.body) as Map<String, dynamic>;
        capturedBodies.add(bodyMap);
        // 首次模拟老旧中转站拒收 response_format/enable_thinking 返回 HTTP 400
        if (attempt == 1) {
          return http.Response('{"error":"unsupported param"}', 400);
        }
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  // 模拟 AI 偶发把银行可用额度当成实付金额
                  'amount': 19620.0,
                  'type': 'expense',
                  'merchant': '猫咖奇遇馆',
                  'paymentMethod': '招商银行',
                  'categoryId': 'pet_custom',
                  'transactionTime': null,
                  'note': '',
                }),
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      final customCategories = [
        ...kDefaultCategories,
        const ExpenseCategory(
          id: 'pet_custom',
          name: '吸猫基金',
          emoji: '🐱',
          colorHex: '#FF9F43',
          type: TransactionType.expense,
          sortOrder: 20,
        ),
      ];
      final history = [
        TransactionRecord(
          id: 'h1',
          amount: 58.0,
          type: TransactionType.expense,
          categoryId: 'pet_custom',
          categoryName: '吸猫基金',
          merchant: '萌宠猫咖店',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: DateTime(2026, 12, 1, 14, 0),
        ),
      ];

      const qwenConfig = AiParserConfig(
        enabled: true,
        providerId: 'qwen',
        baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        apiKey: 'test-key',
        model: 'qwen3-8b',
        aiFastTrack: true,
      );
      final hybrid = HybridPaymentParser(httpClient: client);
      final res = await hybrid.parse(
        rawText: '【招商银行】您尾号6688信用卡消费38.00元，商户：猫咖奇遇馆，可用额度19620.00元。',
        config: qwenConfig,
        categories: customCategories,
        referenceNow: refNow,
        recentTransactions: history,
      );

      // 验证首次传了 json_object + enable_thinking: false，400 后自动降级重试成功
      expect(attempt, 2);
      expect(capturedBodies[0]['response_format'], {'type': 'json_object'});
      expect(capturedBodies[0]['enable_thinking'], isFalse);
      expect(capturedBodies[1].containsKey('enable_thinking'), isFalse);

      // 验证历史 Few-Shot 样本注入到了 systemPrompt 中
      final sysPrompt =
          (capturedBodies[0]['messages'] as List).first['content'] as String;
      expect(sysPrompt, contains('萌宠猫咖店→pet_custom(吸猫基金)'));

      // 验证交叉校验成功拦住了 AI 幻觉金额 19620.0，保留本地精确金额 38.0 且保留卡尾号备注
      expect(res.usedAi, isTrue);
      expect(res.amount, closeTo(38.0, 0.001));
      expect(res.suggestedCategoryId, 'pet_custom');
      expect(res.note, '尾号6688');
    });

    test('testConnection reports latency and uses generous test timeout',
        () async {
      final client = MockClient((request) async {
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'amount': 18.9,
                  'type': 'expense',
                  'merchant': '瑞幸咖啡',
                  'paymentMethod': '招商银行',
                  'categoryId': 'food',
                  'transactionTime': null,
                  'note': '',
                }),
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final msg = await hybrid.testConnection(
        const AiParserConfig(
          enabled: true,
          baseUrl: 'https://example.test/v1',
          apiKey: 'test-key',
          model: 'deepseek-chat',
          timeoutSeconds: 3,
        ),
      );
      expect(msg, contains('连接成功（耗时'));
      expect(msg, contains('瑞幸咖啡'));
    });

    test('strips <think> block and retries when reasoning_content exhausts tokens',
        () async {
      var callCount = 0;
      int? secondMaxTokens;
      final client = MockClient((request) async {
        callCount++;
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        if (callCount == 1) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {
                    'content': '',
                    'reasoning_content': '思考中...',
                  },
                },
              ],
            })),
            200,
          );
        }
        secondMaxTokens = sent['max_tokens'] as int?;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content':
                      '<think>先分析{测试}金额</think>\n{"amount": 18.9, "type": "expense", "merchant": "瑞幸咖啡", "paymentMethod": "招商银行", "categoryId": "food", "transactionTime": null, "note": ""}',
                },
              },
            ],
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final msg = await hybrid.testConnection(
        const AiParserConfig(
          enabled: true,
          baseUrl: 'https://example.test/v1',
          apiKey: 'test-key',
          model: 'deepseek-flash',
          timeoutSeconds: 12,
        ),
      );
      expect(callCount, 2);
      expect(secondMaxTokens, greaterThanOrEqualTo(1600));
      expect(msg, contains('连接成功'));
      expect(msg, contains('瑞幸咖啡'));
    });

    test('testConnection surfaces HTTP 200 gateway error message clearly',
        () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'code': 4001,
            'msg': 'model deepseek-flash not found',
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      await expectLater(
        () => hybrid.testConnection(
          const AiParserConfig(
            enabled: true,
            baseUrl: 'https://example.test/api/llmrouter',
            apiKey: 'test-key',
            model: 'deepseek-flash',
            timeoutSeconds: 12,
          ),
        ),
        throwsA(
          predicate<Object>(
            (e) => e.toString().contains('[4001] model deepseek-flash not found'),
          ),
        ),
      );
    });

    test('autoUseAi=false skips automatic AI while forceAi=true invokes AI',
        () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'amount': 88.0,
                    'type': 'expense',
                    'merchant': '淘宝旗舰店·猫粮',
                    'paymentMethod': '支付宝花呗',
                    'categoryId': 'shopping',
                    'transactionTime': null,
                    'note': '',
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      const cfg = AiParserConfig(
        enabled: true,
        autoUseAi: false,
        aiFastTrack: false,
        baseUrl: 'https://example.test/v1',
        apiKey: 'test-key',
        model: 'deepseek-chat',
      );
      const text = '支付宝\n支付成功\n淘宝\n¥88.00\n付款方式：花呗';

      final localRes = await hybrid.parse(
        rawText: text,
        config: cfg,
        categories: kDefaultCategories,
      );
      expect(httpCalls, 0);
      expect(localRes.usedAi, isFalse);

      final forcedRes = await hybrid.parse(
        rawText: text,
        config: cfg,
        categories: kDefaultCategories,
        forceAi: true,
      );
      expect(httpCalls, 1);
      expect(forcedRes.usedAi, isTrue);
      expect(forcedRes.merchant, '淘宝旗舰店·猫粮');
    });

    test('non-bill text without payment context skips automatic AI call',
        () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{"choices":[]}', 200);
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final res = await hybrid.parse(
        rawText: '实用工具\n工作\n购物\n财务\n美团\n设置\n微信',
        config: const AiParserConfig(
          enabled: true,
          autoUseAi: true,
          aiFastTrack: false,
          baseUrl: 'https://example.test/v1',
          apiKey: 'test-key',
          model: 'deepseek-chat',
        ),
        categories: kDefaultCategories,
      );
      expect(httpCalls, 0);
      expect(res.amount, isNull);
    });

    test('caches gateway plain-payload fallback to avoid repeated double round trips',
        () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body.containsKey('response_format')) {
          return http.Response('{"error":{"message":"unsupported response_format"}}', 400);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'amount': 25.0,
                    'type': 'expense',
                    'merchant': '淘宝小店',
                    'paymentMethod': '支付宝',
                    'categoryId': 'shopping',
                    'transactionTime': null,
                    'note': '',
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      const cfg = AiParserConfig(
        enabled: true,
        autoUseAi: true,
        aiFastTrack: false,
        baseUrl: 'https://legacy-router.test/v1',
        apiKey: 'test-key',
        model: 'custom-model',
      );

      final first = await hybrid.parse(
        rawText: '支付宝\n支付成功\n淘宝小店\n¥25.00',
        config: cfg,
        categories: kDefaultCategories,
      );
      expect(first.usedAi, isTrue);
      expect(httpCalls, 2);

      final second = await hybrid.parse(
        rawText: '支付宝\n支付成功\n淘宝小店\n¥25.00',
        config: cfg,
        categories: kDefaultCategories,
      );
      expect(second.usedAi, isTrue);
      expect(httpCalls, 3);
    });

    test('fetchAvailableModels parses OpenAI models endpoint and ranks fast models first',
        () async {
      Uri? requestedUri;
      final client = MockClient((request) async {
        requestedUri = request.url;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'data': [
              {'id': 'text-embedding-3-small'},
              {'id': 'deepseek-r1'},
              {'id': 'gpt-4o'},
              {'id': 'deepseek-chat'},
              {'id': 'qwen-turbo'},
            ],
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final models = await hybrid.fetchAvailableModels(
        const AiParserConfig(
          enabled: true,
          baseUrl: 'https://router.example.com/v1/chat/completions',
          apiKey: 'sk-test',
        ),
      );
      expect(requestedUri.toString(), 'https://router.example.com/v1/models');
      expect(models.indexOf('deepseek-chat'), lessThan(models.indexOf('deepseek-r1')));
      expect(models.indexOf('qwen-turbo'), lessThan(models.indexOf('gpt-4o')));
      expect(models.last, 'text-embedding-3-small');
    });
  });

  group('All-platform receives, multi-receive chats, and AA dedup', () {
    final eveningNow = DateTime(2026, 12, 7, 19, 20);

    test('parses 1-on-1 WeChat chat receive screenshot without double-counting or using old dates',
        () {
      const chatReceive = '''
18:59
1
好友A_Dante
11月11日 11:28
来
11月14日 03:32
通话时长 00:37
18:53
¥21.00
已被接收
转账
¥21.00
已收款
转账
可按住 转文字
''';
      final receives = parser.extractConfirmedChatReceives(
        chatReceive,
        referenceNow: eveningNow,
      );
      expect(receives.length, 1);
      expect(receives.first.type, TransactionType.income);
      expect(receives.first.amount, closeTo(21.00, 0.001));
      expect(receives.first.merchant, '好友A_Dante');
      expect(receives.first.paymentMethod, '微信支付');
      expect(receives.first.suggestedCategoryId, 'refund');
      expect(receives.first.transactionTime, DateTime(2026, 12, 7, 18, 53));

      final single = parser.parse(chatReceive, referenceNow: eveningNow);
      expect(single.type, TransactionType.income);
      expect(single.amount, closeTo(21.00, 0.001));
      expect(single.merchant, '好友A_Dante');
      expect(single.paymentMethod, '微信支付');
      expect(single.transactionTime, DateTime(2026, 12, 7, 18, 53));
    });

    test('parses group chat AA multi-receive screenshot and enforces "only count received by me"',
        () {
      const groupAaChat = '''
19:14
1
测试聚餐群~(4)
还没上菜
19:05
一共143
测试A_Hister
向测试者转账¥21.00
已被接收
转账
19:14
来自测试A_Hister的
¥21.00
已收款
转账
测试B_Arda
向测试者转账¥21.00
已被接收
转账
来自测试B_Arda的
¥21.00
已收款
转账
测试C_Pending
向测试者转账¥21.00
请收款
转账
测试D_Other
向路人转账¥50.00
已被接收
转账
测试E_Returned
向测试者转账¥15.00
已退还
转账
可按住 转文字
''';
      final listItems = parser.parseBillList(
        groupAaChat,
        referenceNow: eveningNow,
      );
      expect(listItems.length, 2);
      expect(listItems[0].type, TransactionType.income);
      expect(listItems[0].amount, closeTo(21.00, 0.001));
      expect(listItems[0].merchant, '测试A_Hister');
      expect(listItems[0].paymentMethod, '微信支付');
      expect(listItems[0].suggestedCategoryId, 'refund');
      expect(listItems[0].transactionTime, DateTime(2026, 12, 7, 19, 14));

      expect(listItems[1].type, TransactionType.income);
      expect(listItems[1].amount, closeTo(21.00, 0.001));
      expect(listItems[1].merchant, '测试B_Arda');
      expect(listItems[1].paymentMethod, '微信支付');
      expect(listItems[1].suggestedCategoryId, 'refund');
      expect(listItems[1].transactionTime, DateTime(2026, 12, 7, 19, 14));

      final multiItems = parser.parseMultiple(
        groupAaChat,
        referenceNow: eveningNow,
      );
      expect(multiItems.length, 2);
      expect(multiItems.map((e) => e.merchant).toList(), [
        '测试A_Hister',
        '测试B_Arda',
      ]);
    });

    test('ignores unaccepted or third-party-only chat transfers and skips remote AI call',
        () async {
      const unacceptedOnly = '''
19:18
1
好友A_Dante
19:16
¥21.00
请收款
转账
可按住 转文字
''';
      expect(parser.isUnconfirmedChatTransferOnly(unacceptedOnly), isTrue);
      final parsed = parser.parse(unacceptedOnly, referenceNow: eveningNow);
      expect(parsed.amount, isNull);

      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls++;
        return http.Response('{"choices":[]}', 200);
      });
      final hybrid = HybridPaymentParser(httpClient: client);
      final hybridRes = await hybrid.parse(
        rawText: unacceptedOnly,
        config: const AiParserConfig(
          enabled: true,
          autoUseAi: true,
          aiFastTrack: false,
          baseUrl: 'https://example.test/v1',
          apiKey: 'test-key',
          model: 'deepseek-chat',
        ),
        categories: kDefaultCategories,
        referenceNow: eveningNow,
      );
      expect(httpCalls, 0);
      expect(hybridRes.amount, isNull);
    });

    test('recognizes Alipay, QQ, and bank incoming transfers while keeping outgoing transfers as expense',
        () {
      const alipayReceive = '''
支付宝收款
收钱码收款
付款方：张三
收款金额 ¥88.50
收款时间 2026-12-07 18:10
''';
      final aliRes = parser.parse(alipayReceive, referenceNow: eveningNow);
      expect(aliRes.type, TransactionType.income);
      expect(aliRes.amount, closeTo(88.50, 0.001));
      expect(aliRes.merchant, '张三');
      expect(aliRes.paymentMethod, '支付宝');
      expect(aliRes.suggestedCategoryId, 'refund');

      const qqReceive = '''
QQ转账已收款
来自 李四
¥35.00
已存入余额
''';
      final qqRes = parser.parse(qqReceive, referenceNow: eveningNow);
      expect(qqRes.type, TransactionType.income);
      expect(qqRes.amount, closeTo(35.00, 0.001));
      expect(qqRes.paymentMethod, 'QQ钱包');
      expect(qqRes.merchant, '李四');

      const bankSalary =
          '【招商银行】您尾号8821储蓄卡07日10:00代发工资入账人民币12500.00元，余额25000.00元。';
      final salaryRes = parser.parse(bankSalary, referenceNow: eveningNow);
      expect(salaryRes.type, TransactionType.income);
      expect(salaryRes.amount, closeTo(12500.00, 0.001));
      expect(salaryRes.paymentMethod, '招商银行');
      expect(salaryRes.suggestedCategoryId, 'salary');

      const outgoingTransfer = '''
微信转账
对方已收钱
收款方：李四
¥50.00
''';
      final outRes = parser.parse(outgoingTransfer, referenceNow: eveningNow);
      expect(outRes.type, TransactionType.expense);
      expect(outRes.amount, closeTo(50.00, 0.001));
    });

    test('deduplicator preserves same-amount AA receives from distinct payers while catching real duplicates',
        () {
      final firstReceive = TransactionRecord(
        id: 'aa_1',
        amount: 21.00,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '测试A_Hister',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '来自测试A_Hister的 ¥21.00 已收款',
        createdAt: DateTime(2026, 12, 7, 19, 14),
      );

      // 不同付款人同分钟同金额 -> 不应误判重复
      final distinctPayerDup = TransactionDeduplicator.findDuplicate(
        existing: [firstReceive],
        amount: 21.00,
        type: TransactionType.income,
        occurredAt: DateTime(2026, 12, 7, 19, 14),
        merchant: '测试B_Arda',
      );
      expect(distinctPayerDup, isNull);

      // 同一付款人同分钟同金额 -> 准确判重
      final samePayerDup = TransactionDeduplicator.findDuplicate(
        existing: [firstReceive],
        amount: 21.00,
        type: TransactionType.income,
        occurredAt: DateTime(2026, 12, 7, 19, 14),
        merchant: '测试A_Hister',
      );
      expect(samePayerDup, isNotNull);

      // 泛化商户 vs 具体商户同金额同时间 -> 仍判重（银行短信 + 微信截图去重）
      final genericVsConcrete = TransactionDeduplicator.findDuplicate(
        existing: [
          firstReceive.copyWith(
            id: 'sms_1',
            type: TransactionType.expense,
            merchant: '招商银行消费',
          ),
        ],
        amount: 21.00,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 12, 7, 19, 15),
        merchant: '瑞幸咖啡',
      );
      expect(genericVsConcrete, isNotNull);
    });

    test('strips iOS Back Tap / Dynamic Island / own-app toast overlay banners and ignores own app screen',
        () {
      // 1. 单聊收款截屏顶部恰好夹带「轻点背面 / 海先生截屏记账 / 上一次已记账横幅」
      const chatWithBackTapBanner = '''
19:42
轻点背面
海先生截屏记账
正在运行你的快捷指令
已记账：🍜 餐饮美食 ¥18.90（瑞幸咖啡）
1
好友A_Dante
18:53
¥21.00
已被接收
转账
¥21.00
已收款
转账
可按住 转文字
''';
      final chatRes = parser.parse(
        chatWithBackTapBanner,
        sourceAppHint: 'HaiLedger',
        referenceNow: eveningNow,
      );
      expect(chatRes.type, TransactionType.income);
      expect(chatRes.amount, closeTo(21.00, 0.001));
      expect(chatRes.merchant, '好友A_Dante');
      expect(chatRes.note, isNot(contains('HaiLedger')));

      // 2. 普通支付页顶部带「轻点背面」和上一次回执横幅 -> 仍精确识别下方真实账单
      const receiptWithBanner = '''
19:43
轻点背面 · 海先生截屏记账
已记账：🍜 餐饮美食 ¥18.90（瑞幸咖啡）
微信支付
支付成功
星巴克咖啡
¥35.00
付款方式: 零钱通
''';
      final receiptRes = parser.parse(
        receiptWithBanner,
        sourceAppHint: '快捷指令',
        referenceNow: eveningNow,
      );
      expect(receiptRes.type, TransactionType.expense);
      expect(receiptRes.amount, closeTo(35.00, 0.001));
      expect(receiptRes.merchant, '星巴克咖啡');
      expect(receiptRes.note, isEmpty);

      // 3. 截屏本身就是「海先生记账本」自身界面 -> 直接忽略，不误记
      const ownAppScreen = '''
19:43
海先生记账本
本月结余 ¥2800.00
瑞幸咖啡 -¥18.90
流水
海图
器用
''';
      expect(parser.isOwnAppScreen(ownAppScreen), isTrue);
      final ownRes = parser.parse(ownAppScreen, referenceNow: eveningNow);
      expect(ownRes.amount, isNull);
    });

    test('parses WeChat QR payment detail page (扫二维码付款-给XXX with 收款方备注 二维码收款) accurately offline',
        () {
      const wechatQrDetail = '''
19:45
测试昵称.my
留言
主页
· 交易详情
-143.00
扫二维码付款-给示例小吃店
当前状态
支付成功
收款方备注
二维码收款
支付方式
浦发银行储蓄卡(0000)
转账时间
2026年12月07日 18:47:25
转账单号
100000000000000000000000000001
88
交易服务
对订单有疑问
发起群收款
本服务由财付通提供
''';
      final res = parser.parse(
        wechatQrDetail,
        referenceNow: DateTime(2026, 12, 7, 19, 45),
      );
      expect(res.type, TransactionType.expense);
      expect(res.amount, closeTo(143.00, 0.001));
      expect(res.merchant, '示例小吃店');
      expect(res.paymentMethod, '浦发银行');
      expect(res.note, '尾号0000');
      expect(res.suggestedCategoryId, 'food');
      expect(res.transactionTime, DateTime(2026, 12, 7, 18, 47, 25));
    });
  });

  group('AiBillAssistantService', () {
    const cfg = AiParserConfig(
      enabled: true,
      baseUrl: 'https://router.example.test/v1',
      apiKey: 'sk-test',
      model: 'gpt-4o-mini',
    );
    final now = DateTime(2026, 12, 7, 19, 25);

    test('sends thinking effort, extracts reasoning + multi-receive drafts, and runs merchant-aware dedup',
        () async {
      Map<String, dynamic>? capturedPayload;
      final client = MockClient((request) async {
        capturedPayload = jsonDecode(request.body) as Map<String, dynamic>;
        final body = jsonEncode({
          'choices': [
            {
              'message': {
                'reasoning_content': '检查到 2 笔已收款气泡，跳过 1 笔请收款和聊天数字 143。',
                'content': '''
已为你识别到 2 笔群聊 AA 收款（未收款的已自动跳过）：
```json
{"items":[
  {"amount":21.00,"type":"income","merchant":"测试A_Hister","paymentMethod":"微信支付","categoryId":"refund","occurredAt":"2026-12-07 19:14","note":"聚餐AA"},
  {"amount":21.00,"type":"income","merchant":"测试B_Arda","paymentMethod":"微信支付","categoryId":"refund","occurredAt":"2026-12-07 19:14","note":"聚餐AA"}
]}
```
''',
              },
            },
          ],
        });
        return http.Response.bytes(utf8.encode(body), 200);
      });

      final existingTx = TransactionRecord(
        id: 'existing_1',
        amount: 21.00,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '测试A_Hister',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '',
        createdAt: DateTime(2026, 12, 7, 19, 14),
      );

      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: cfg,
        history: const [],
        userText: '帮我整理这张群聊收款图，只要我已收款的',
        attachments: const [
          AssistantAttachment(
            id: 'f1',
            fileName: '群聊.txt',
            mimeType: 'text/plain',
            textContent: '来自测试A_Hister的 ¥21.00 已收款\n来自测试B_Arda的 ¥21.00 已收款',
          ),
        ],
        thinkingEffort: AiThinkingEffort.high,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: [existingTx],
        referenceNow: now,
      );

      expect(capturedPayload?['reasoning_effort'], 'high');
      expect(reply.reasoningText, contains('跳过 1 笔请收款'));
      expect(reply.replyText, contains('识别到 2 笔'));
      expect(reply.replyText, isNot(contains('"items"')));
      expect(reply.draftItems.length, 2);
      final itemA = reply.draftItems.firstWhere((d) => d.merchant == '测试A_Hister');
      final itemB = reply.draftItems.firstWhere((d) => d.merchant == '测试B_Arda');
      expect(itemA.isDuplicate, isTrue);
      expect(itemA.selected, isFalse);
      expect(itemB.isDuplicate, isFalse);
      expect(itemB.selected, isTrue);
    });

    test('downgrades thinking params and Vision image_url to OCR text automatically on HTTP 400',
        () async {
      final payloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        payloads.add(body);
        if (payloads.length <= 2) {
          return http.Response('{"error":{"message":"image_url unsupported"}}', 400);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '''
<think>使用端侧 OCR 文本解析</think>
已按 OCR 文本提取 1 笔收款：
```json
{"items":[{"amount":21.00,"type":"income","merchant":"好友A_Dante","paymentMethod":"微信支付","categoryId":"refund","occurredAt":"2026-12-07 18:53","note":""}]}
```
''',
                },
              },
            ],
          })),
          200,
        );
      });

      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: cfg,
        history: const [],
        userText: '',
        attachments: const [
          AssistantAttachment(
            id: 'img1',
            fileName: '账单截图_1.jpg',
            mimeType: 'image/jpeg',
            base64Image: 'AAAA',
            textContent: '好友A_Dante\n¥21.00\n已收款',
          ),
        ],
        thinkingEffort: AiThinkingEffort.medium,
        includeVisionImages: true,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );

      expect(payloads.length, 3);
      expect(payloads[0].containsKey('reasoning_effort'), isTrue);
      expect(payloads[1].containsKey('reasoning_effort'), isFalse);
      // 第 3 次请求应已降级为纯文本消息而非 multimodal list
      final lastMsgs = payloads[2]['messages'] as List<dynamic>;
      final lastUser = lastMsgs.last as Map<String, dynamic>;
      expect(lastUser['content'], isA<String>());
      expect(reply.downgradedToOcr, isTrue);
      expect(reply.reasoningText, '使用端侧 OCR 文本解析');
      expect(reply.draftItems.length, 1);
      expect(reply.draftItems.first.merchant, '好友A_Dante');
    });

    test('classifies multimodal vs text-only vs unknown model names accurately',
        () {
      for (final m in [
        'gpt-4o',
        'gpt-4o-mini',
        'openai/gpt-4.1',
        'gemini-2.5-flash',
        'claude-sonnet-4-20250514',
        'qwen-vl-max',
        'qwen2.5-vl-72b-instruct',
        'glm-4v-plus',
        'doubao-1-5-vision-pro',
        'kimi-latest',
      ]) {
        expect(
          AiBillAssistantService.classifyModelVisionCapability(m),
          AiModelVisionCapability.supported,
          reason: 'Expected $m to be multimodal',
        );
      }

      for (final m in [
        'deepseek-chat',
        'deepseek-reasoner',
        'Pro/deepseek-ai/DeepSeek-R1',
        'qwen-turbo',
        'qwen-plus',
        'qwen3-32b',
        'glm-4-flash',
        'moonshot-v1-8k',
        'doubao-pro-32k',
        'gpt-3.5-turbo',
      ]) {
        expect(
          AiBillAssistantService.classifyModelVisionCapability(m),
          AiModelVisionCapability.textOnly,
          reason: 'Expected $m to be textOnly',
        );
      }

      expect(
        AiBillAssistantService.classifyModelVisionCapability(
          'ep-20250601123456-abcde',
        ),
        AiModelVisionCapability.unknown,
      );
    });

    test('skips Vision image_url upfront for known text-only models and caches runtime downgrade for custom aliases',
        () async {
      // 1. 已知纯文本模型（deepseek-chat）：不白传原图，1 次请求直接发 OCR 文本
      final deepseekPayloads = <Map<String, dynamic>>[];
      final dsClient = MockClient((request) async {
        deepseekPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '''
已按 OCR 提取 1 笔收款：
```json
{"items":[{"amount":21.00,"type":"income","merchant":"好友A_Dante","paymentMethod":"微信支付","categoryId":"refund","occurredAt":"2026-12-07 18:53","note":""}]}
```
''',
                },
              },
            ],
          })),
          200,
        );
      });
      final dsService = AiBillAssistantService(httpClient: dsClient);
      const dsCfg = AiParserConfig(
        enabled: true,
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
      );
      final dsReply = await dsService.sendMessage(
        config: dsCfg,
        history: const [],
        userText: '',
        attachments: const [
          AssistantAttachment(
            id: 'img_ds',
            fileName: '截图.jpg',
            mimeType: 'image/jpeg',
            base64Image: 'AAAA',
            textContent: '好友A_Dante\n¥21.00\n已收款',
          ),
        ],
        thinkingEffort: AiThinkingEffort.off,
        includeVisionImages: true,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );
      expect(deepseekPayloads.length, 1);
      final dsUserMsg =
          (deepseekPayloads.first['messages'] as List<dynamic>).last
              as Map<String, dynamic>;
      expect(dsUserMsg['content'], isA<String>());
      expect(dsReply.downgradedToOcr, isTrue);
      expect(dsReply.visionNote, contains('纯文本模型'));

      // 2. 自定义未知别名首次探测不支持图片后自动记住，第 2 次直接跳原图走 OCR（仅 1 次请求）
      var aliasCalls = 0;
      final aliasClient = MockClient((request) async {
        aliasCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final msgs = body['messages'] as List<dynamic>;
        final lastUser = msgs.last as Map<String, dynamic>;
        if (lastUser['content'] is List) {
          return http.Response('{"error":{"message":"does not support image_url"}}', 400);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '已整理。\n```json\n{"items":[{"amount":18.0,"type":"expense","merchant":"简餐店","paymentMethod":"微信支付","categoryId":"food","occurredAt":"2026-12-07 19:00","note":""}]}\n```',
                },
              },
            ],
          })),
          200,
        );
      });
      final aliasService = AiBillAssistantService(httpClient: aliasClient);
      const aliasCfg = AiParserConfig(
        enabled: true,
        baseUrl: 'https://proxy.example.test/v1',
        apiKey: 'sk-test',
        model: 'ep-custom-alias-01',
      );
      const imgAtt = [
        AssistantAttachment(
          id: 'img_a',
          fileName: '截图.jpg',
          mimeType: 'image/jpeg',
          base64Image: 'BBBB',
          textContent: '简餐店 ¥18.00',
        ),
      ];

      final firstAliasReply = await aliasService.sendMessage(
        config: aliasCfg,
        history: const [],
        userText: '',
        attachments: imgAtt,
        thinkingEffort: AiThinkingEffort.off,
        includeVisionImages: true,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );
      expect(firstAliasReply.downgradedToOcr, isTrue);
      expect(
        aliasService.resolveEffectiveVisionCapability(aliasCfg),
        AiModelVisionCapability.textOnly,
      );
      final callsAfterFirst = aliasCalls;

      await aliasService.sendMessage(
        config: aliasCfg,
        history: const [],
        userText: '',
        attachments: imgAtt,
        thinkingEffort: AiThinkingEffort.off,
        includeVisionImages: true,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );
      expect(aliasCalls, callsAfterFirst + 1);
    });

    test('pre-parses attached WeChat Excel TSV deterministically without blowing token budget',
        () async {
      Map<String, dynamic>? sentPayload;
      final client = MockClient((request) async {
        sentPayload = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '已汇总本次微信账单：共支出 **¥143.00**（示例小吃店），收入 **¥21.00**。',
                },
              },
            ],
          })),
          200,
        );
      });

      const wechatTsv = '''
【工作表：微信支付账单明细】
交易时间\t交易类型\t交易对方\t商品\t收/支\t金额(元)\t支付方式\t当前状态\t交易单号\t商户单号\t备注
2026-12-07 18:47:25\t扫二维码付款\t示例小吃店\t二维码收款\t支出\t¥143.00\t浦发银行储蓄卡(0000)\t支付成功\t10001073012026120701\t/\t/
2026-12-07 19:14:00\t群收款\t好友A\t聚餐AA\t收入\t¥21.00\t零钱\t已收款\t10001073012026120702\t/\t/
''';

      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: const AiParserConfig(
          enabled: true,
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test',
          model: 'deepseek-flash',
        ),
        history: const [],
        userText: '识别账单',
        attachments: const [
          AssistantAttachment(
            id: 'xlsx_1',
            fileName: '微信支付账单流水文件(20261201-20261207).xlsx',
            mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            textContent: wechatTsv,
            sizeBytes: 4096,
          ),
        ],
        thinkingEffort: AiThinkingEffort.medium,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );

      // 即使模型只输出自然语言总结，确定性表格引擎预解析的 2 笔草稿仍完整挂在卡片上
      expect(reply.toolEvents.any((e) => e.contains('表格引擎已解析')), isTrue);
      expect(reply.draftItems.length, 2);
      expect(reply.draftItems.any((d) => d.merchant == '示例小吃店'), isTrue);
      expect(reply.replyText, contains('示例小吃店'));
      final sentMsgs = sentPayload?['messages'] as List<dynamic>;
      final userPrompt = (sentMsgs.last as Map<String, dynamic>)['content'] as String;
      expect(userPrompt, contains('内置表格引擎已全量解析'));
    });

    test('streams SSE reasoning_content and markdown content deltas via onProgress',
        () async {
      final sseBody = [
        'data: ${jsonEncode({"choices": [{"delta": {"reasoning_content": "先核对金额与时间"}}]})}\n\n',
        'data: ${jsonEncode({"choices": [{"delta": {"reasoning_content": "，确认 1 笔餐饮消费。"}}]})}\n\n',
        'data: ${jsonEncode({"choices": [{"delta": {"content": "已识别 **示例小吃店** "}}]})}\n\n',
        'data: ${jsonEncode({"choices": [{"delta": {"content": "¥143.00。"}, "finish_reason": "stop"}]})}\n\n',
        'data: [DONE]\n\n',
      ];
      final client = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        return http.StreamedResponse(
          Stream.fromIterable(sseBody.map(utf8.encode)),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      });

      final progressEvents = <AiStreamProgress>[];
      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: cfg,
        history: const [],
        userText: '帮我看下示例小吃店 143 元',
        attachments: const [],
        thinkingEffort: AiThinkingEffort.low,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        onProgress: progressEvents.add,
        referenceNow: now,
      );

      expect(progressEvents.length, greaterThanOrEqualTo(4));
      expect(reply.reasoningText, '先核对金额与时间，确认 1 笔餐饮消费。');
      expect(reply.replyText, '已识别 **示例小吃店** ¥143.00。');
    });

    test('executes ReAct tool calls (query_existing_ledger & propose_bill_items) end-to-end',
        () async {
      final capturedBodies = <Map<String, dynamic>>[];
      var callIdx = 0;
      final client = MockClient((request) async {
        callIdx++;
        capturedBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (callIdx == 1) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'finish_reason': 'tool_calls',
                  'message': {
                    'content': null,
                    'tool_calls': [
                      {
                        'id': 'call_query_1',
                        'type': 'function',
                        'function': {
                          'name': 'query_existing_ledger',
                          'arguments': jsonEncode({'keyword': '餐饮', 'days': 30}),
                        },
                      },
                      {
                        'id': 'call_propose_1',
                        'type': 'function',
                        'function': {
                          'name': 'propose_bill_items',
                          'arguments': jsonEncode({
                            'items': [
                              {
                                'amount': 35.0,
                                'type': 'expense',
                                'merchant': '麦当劳',
                                'paymentMethod': '微信支付',
                                'categoryId': 'food',
                                'occurredAt': '2026-12-07 12:30',
                                'note': '午餐',
                              },
                            ],
                          }),
                        },
                      },
                    ],
                  },
                },
              ],
            })),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content': '近 30 天餐饮已有 **1 笔 ¥143.00**，同时已为你准备好新的 **麦当劳 ¥35.00** 入账卡片。',
                },
              },
            ],
          })),
          200,
        );
      });

      final existing = [
        TransactionRecord(
          id: 'tx_food_1',
          amount: 143.0,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '示例小吃店',
          paymentMethod: '浦发银行',
          note: '',
          source: TransactionSource.screenshot,
          rawText: '',
          createdAt: DateTime(2026, 12, 7, 18, 47),
        ),
      ];

      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: cfg,
        history: const [],
        userText: '查下近 30 天餐饮，再帮我记一笔麦当劳 35 元',
        attachments: const [],
        thinkingEffort: AiThinkingEffort.low,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: existing,
        referenceNow: now,
      );

      expect(callIdx, 2);
      expect(reply.toolEvents.any((e) => e.contains('已查询账本')), isTrue);
      expect(reply.toolEvents.any((e) => e.contains('已生成 1 笔账单卡片')), isTrue);
      expect(reply.draftItems.length, 1);
      expect(reply.draftItems.first.merchant, '麦当劳');
      // 验证第 2 轮把真实账本查询结果回传给了模型
      final secondMsgs = capturedBodies[1]['messages'] as List<dynamic>;
      final toolMsg = secondMsgs
          .whereType<Map<String, dynamic>>()
          .firstWhere((m) => m['role'] == 'tool' && m['tool_call_id'] == 'call_query_1');
      final toolResult = jsonDecode(toolMsg['content'] as String) as Map<String, dynamic>;
      expect(toolResult['matchedCount'], 1);
      expect(toolResult['totalExpense'], closeTo(143.0, 0.001));
    });

    test('recovers automatically when reasoning exhausts output budget instead of failing',
        () async {
      final payloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        payloads.add(body);
        if (payloads.length == 1) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {
                    'reasoning_content': '正在逐行分析全部明细，思考过程很长……',
                    'content': '',
                  },
                },
              ],
            })),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content': '已整理完成：共 1 笔消费。',
                },
              },
            ],
          })),
          200,
        );
      });

      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: const AiParserConfig(
          enabled: true,
          baseUrl: 'https://proxy.example.test/v1',
          apiKey: 'sk-test',
          model: 'deepseek-flash',
        ),
        history: const [],
        userText: '分析这份文档',
        attachments: const [
          AssistantAttachment(
            id: 'doc_1',
            fileName: '报销单.docx',
            mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            textContent: '出差报销 餐饮 88 元',
          ),
        ],
        thinkingEffort: AiThinkingEffort.medium,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: now,
      );

      expect(payloads.length, 2);
      expect(payloads[0]['reasoning_effort'], 'medium');
      expect(payloads[1].containsKey('reasoning_effort'), isFalse);
      expect(payloads[1]['max_tokens'], 16384);
      expect(reply.toolEvents.any((e) => e.contains('自动切换直出模式')), isTrue);
      expect(reply.replyText, '已整理完成：共 1 笔消费。');
      expect(reply.reasoningText, contains('正在逐行分析'));
    });
  });

  group('Long-text AI reliability & payment source accuracy regressions', () {
    final now = DateTime(2026, 12, 8, 9, 10);

    test('fixes 钱包 -> Apple Pay false positives and improves payment source & English app hint detection',
        () {
      // 1. 美团钱包 / 多多钱包 / 零钱包 绝不应误判为 Apple Pay
      const meituanWallet = '''
美团外卖
支付成功
老乡鸡(科技园店)
实付款 ¥36.50
支付方式：美团钱包
''';
      final mtRes = parser.parse(meituanWallet, referenceNow: now);
      expect(mtRes.paymentMethod, '美团支付');
      // 支付方式已包含「美团」，备注不再重复拼接「来自美团」
      expect(mtRes.note, isEmpty);

      const meituanBank = '''
美团外卖
支付成功
老乡鸡(科技园店)
实付款 ¥36.50
支付方式：招商银行储蓄卡(8821)
''';
      final mtBankRes = parser.parse(meituanBank, referenceNow: now);
      expect(mtBankRes.paymentMethod, '招商银行');
      expect(mtBankRes.note, contains('尾号8821'));
      expect(mtBankRes.note, contains('来自美团'));

      const pddWallet = '''
拼多多订单详情
小百货家居旗舰店
实付款 ¥29.90
扣款方式：多多钱包
''';
      final pddRes = parser.parse(pddWallet, referenceNow: now);
      expect(pddRes.paymentMethod, '多多钱包');
      expect(pddRes.note, contains('来自拼多多'));

      // 2. 扩展标签与银行简称（扣款银行、收款账户、广发/兴业/数字人民币/微信分付）
      const cgbReceipt = '''
订单已签收
山姆会员商店
实付款 ¥268.00
扣款银行：广发信用卡(5678)
''';
      final cgbRes = parser.parse(cgbReceipt, referenceNow: now);
      expect(cgbRes.paymentMethod, '广发银行');
      expect(cgbRes.note, contains('尾号5678'));
      expect(cgbRes.note, contains('来自山姆'));

      const cibIncome = '''
收款成功
实收金额 ¥120.00
收款账户：兴业储蓄卡(3344)
付款方：测试同事
''';
      final cibRes = parser.parse(cibIncome, referenceNow: now);
      expect(cibRes.type, TransactionType.income);
      expect(cibRes.paymentMethod, '兴业银行');

      const ecnyReceipt = '''
支付成功
深圳地铁乘车码
¥6.00
交易渠道：数字人民币
''';
      final ecnyRes = parser.parse(ecnyReceipt, referenceNow: now);
      expect(ecnyRes.paymentMethod, '数字人民币');

      // 3. 英文 iOS sourceAppHint 归一化（WeChat / Apple Pay）
      const enHintText = '支付成功\n瑞幸咖啡\n¥19.90';
      final wechatHintRes = parser.parse(
        enHintText,
        sourceAppHint: 'WeChat',
        referenceNow: now,
      );
      expect(wechatHintRes.paymentMethod, '微信支付');

      const applePayReceipt = 'Apple Pay\n猫眼电影\n¥58.00';
      final apRes = parser.parse(applePayReceipt, referenceNow: now);
      expect(apRes.paymentMethod, 'Apple Pay');
    });

    test('preserves head+tail on long text, retries non-JSON & reasoning truncation with 4096 tokens, and normalizes AI payment method',
        () async {
      final capturedPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        capturedPayloads.add(body);
        if (capturedPayloads.length == 1) {
          // 模拟长文本下推理模型第 1 次思考占满 max_tokens 导致 content 为空
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {
                    'reasoning_content': '正在逐段分析长订单内容……',
                    'content': '',
                  },
                },
              ],
            })),
            200,
          );
        }
        // 第 2 次重试返回带干扰大括号与非规范支付方式（“微信支付”，实际底栏明确写了浦发银行储蓄卡）
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content':
                      '说明{无需展示}：\n```json\n{"amount":168.50,"type":"expense","merchant":"示例小吃店","paymentMethod":"微信支付","categoryId":"food","transactionTime":"2026-12-08 08:30","note":"商务午餐"}\n```',
                },
              },
            ],
          })),
          200,
        );
      });

      final filler =
          List.generate(85, (i) => '商品明细项$i 规格常规 配送正常 状态已核销').join('\n');
      final longRawText = '''
微信支付交易详情
示例小吃店(科技园总店)
$filler
实付款 ¥168.50
支付方式：浦发银行储蓄卡(0000)
支付时间：2026-12-08 08:30:12
''';
      expect(longRawText.length, greaterThan(1800));

      final hybrid = HybridPaymentParser(httpClient: client);
      final parsed = await hybrid.parse(
        rawText: longRawText,
        config: const AiParserConfig(
          enabled: true,
          autoUseAi: true,
          aiFastTrack: false,
          baseUrl: 'https://router.example.test/v1',
          apiKey: 'sk-test',
          model: 'deepseek-flash',
          timeoutSeconds: 6,
        ),
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        forceAi: true,
        referenceNow: now,
      );

      expect(capturedPayloads.length, 2);
      expect(capturedPayloads[0]['max_tokens'], 2048);
      expect(capturedPayloads[1]['max_tokens'], 4096);
      // 验证首尾双保留窗口同时保留了顶部商户和底部实付款/支付方式
      final sentUserMsg =
          ((capturedPayloads[0]['messages'] as List<dynamic>).last
              as Map<String, dynamic>)['content'] as String;
      expect(sentUserMsg, contains('示例小吃店'));
      expect(sentUserMsg, contains('浦发银行储蓄卡(0000)'));
      expect(sentUserMsg, contains('168.50'));

      expect(parsed.usedAi, isTrue);
      expect(parsed.amount, closeTo(168.50, 0.001));
      expect(parsed.merchant, '示例小吃店');
      // 确定性支付方式交叉对齐：不被 AI 退化回“微信支付”，保留具体扣款银行并合并尾号备注
      expect(parsed.paymentMethod, '浦发银行');
      expect(parsed.note, contains('商务午餐'));
      expect(parsed.note, contains('尾号0000'));
    });
  });

  group('Model context window configuration, probing & dynamic budgeting', () {
    test('serializes contextWindowTokens, infers model defaults, extracts error limits, and prioritizes manual > probed > default',
        () {
      const cfg = AiParserConfig(
        enabled: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
        contextWindowTokens: 32768,
      );
      final restored = AiParserConfig.fromJson(cfg.toJson());
      expect(restored.contextWindowTokens, 32768);

      final cleared = restored.copyWith(clearContextWindowTokens: true);
      expect(cleared.contextWindowTokens, isNull);
      expect(cleared.toJson().containsKey('contextWindowTokens'), isFalse);

      // 模型家族与显式后缀默认推断
      expect(AiParserConfig.inferDefaultContextWindow('gemini-2.5-flash'), 1000000);
      expect(AiParserConfig.inferDefaultContextWindow('claude-sonnet-4'), 200000);
      expect(AiParserConfig.inferDefaultContextWindow('gpt-4o'), 128000);
      expect(AiParserConfig.inferDefaultContextWindow('deepseek-chat'), 65536);
      expect(AiParserConfig.inferDefaultContextWindow('custom-model-32k'), 32768);
      expect(AiParserConfig.inferDefaultContextWindow('unknown-model'), 32768);

      // 报错文本探测上下文上限
      expect(
        AiParserConfig.extractContextLimitFromError(
          "This model's maximum context length is 32768 tokens. However, your messages resulted in 41200 tokens.",
        ),
        32768,
      );
      expect(
        AiParserConfig.extractContextLimitFromError('请求失败：最大上下文长度 16384'),
        16384,
      );

      // 优先级：手动 > 探测 > 默认
      final manualRes = cfg.resolveContextWindow(probedTokens: 131072);
      expect(manualRes.tokens, 32768);
      expect(manualRes.sourceLabel, '手动');

      final probedRes = cleared.resolveContextWindow(probedTokens: 131072);
      expect(probedRes.tokens, 131072);
      expect(probedRes.sourceLabel, '探测');

      final defaultRes = cleared.resolveContextWindow();
      expect(defaultRes.tokens, 65536);
      expect(defaultRes.sourceLabel, '默认');
    });

    test('fetchAvailableModels probes context_length metadata from /models response',
        () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'data': [
              {'id': 'my-custom-fast', 'context_length': 49152},
              {
                'id': 'vendor/pro-vision',
                'top_provider': {'context_length': 262144},
              },
              {
                'id': 'compact-mini',
                'limits': {'context_length': 16384},
              },
            ],
          })),
          200,
        );
      });

      final hybrid = HybridPaymentParser(httpClient: client);
      final models = await hybrid.fetchAvailableModels(
        const AiParserConfig(
          enabled: true,
          baseUrl: 'https://router.example.test/v1',
          apiKey: 'sk-test',
          model: 'my-custom-fast',
        ),
      );
      expect(models, containsAll(['my-custom-fast', 'vendor/pro-vision', 'compact-mini']));
      expect(
        hybrid.probedContextWindowFor('https://router.example.test/v1', 'my-custom-fast'),
        49152,
      );
      expect(
        hybrid.probedContextWindowFor('https://router.example.test/v1', 'vendor/pro-vision'),
        262144,
      );
      expect(
        hybrid.probedContextWindowFor('https://router.example.test/v1', 'compact-mini'),
        16384,
      );
    });

    test('AiBillAssistantService dynamically folds long history within configured context window and recovers from HTTP 400 context-limit errors',
        () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        capturedBodies.add(body);
        if (capturedBodies.length == 1) {
          // 模拟网关实际窗口只有 8192，首次请求按默认 64K 发送后返回 HTTP 400 上下文超限
          return http.Response(
            jsonEncode({
              'error': {
                'message':
                    "This model's maximum context length is 8192 tokens. However, your messages resulted in 14000 tokens.",
              },
            }),
            400,
          );
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '已按压缩后的上下文完成汇总。'},
              },
            ],
          })),
          200,
        );
      });

      // 构造 30 轮较长历史对话
      final longHistory = <AiAssistantTurn>[];
      final detailChunk = List.generate(20, (k) => '明细项$k 餐饮消费 ¥35.00').join('；');
      for (var i = 0; i < 15; i++) {
        longHistory.add(
          AiAssistantTurn(
            id: 'u_$i',
            isUser: true,
            text: '第 $i 轮请帮我核对账单：$detailChunk',
          ),
        );
        longHistory.add(
          AiAssistantTurn(
            id: 'a_$i',
            isUser: false,
            text: '第 $i 轮已核对完成：$detailChunk',
          ),
        );
      }

      const cfg = AiParserConfig(
        enabled: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
      );
      final service = AiBillAssistantService(httpClient: client);
      final reply = await service.sendMessage(
        config: cfg,
        history: longHistory,
        userText: '再汇总一下刚才的结论',
        attachments: const [],
        thinkingEffort: AiThinkingEffort.medium,
        includeVisionImages: false,
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
        merchantRules: const {},
        existingTransactions: const [],
        referenceNow: DateTime(2026, 12, 8, 9, 30),
      );

      expect(capturedBodies.length, 2);
      expect(reply.replyText, contains('已按压缩后的上下文完成汇总'));
      expect(
        reply.toolEvents.any((e) => e.contains('探测到模型上下文上限 8K')),
        isTrue,
      );

      // 探测到的 8192 已被运行期缓存，后续自动生效
      final cachedCtx = service.resolveEffectiveContextWindow(cfg);
      expect(cachedCtx.tokens, 8192);
      expect(cachedCtx.sourceLabel, '探测');

      // 第 2 次重试请求已自动折叠更早历史、仅保留单条 system 消息且收紧了 max_tokens
      final retryMsgs = (capturedBodies[1]['messages'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
      final firstMsgs = (capturedBodies[0]['messages'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
      expect(retryMsgs.length, lessThan(firstMsgs.length));
      expect(retryMsgs.where((m) => m['role'] == 'system').length, 1);
      expect(retryMsgs.first['content'] as String, contains('已按模型上下文窗口自动折叠'));
      // 折叠后首条非 system 消息必须为 user（不能出现孤立 assistant）
      expect(retryMsgs[1]['role'], 'user');
      expect((capturedBodies[1]['max_tokens'] as int), lessThanOrEqualTo(3686));
    });
  });

  group('Merchant memory true delete, ignore list, WebDAV LWW & icon catalog', () {
    test('deleteMerchantRule persists across WebDAV LWW sync and disables auto-confirm immediately',
        () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      final t1 = TransactionRecord(
        id: 'tx_m1',
        amount: 18.9,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡(科技园店)',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.manual,
        rawText: '',
        createdAt: DateTime(2026, 12, 6, 9, 0),
      );
      final t2 = t1.copyWith(
        id: 'tx_m2',
        createdAt: DateTime(2026, 12, 7, 9, 0),
      );
      await controller.addOrUpdateTransaction(t1);
      await controller.addOrUpdateTransaction(t2);
      await controller.updateMerchantRule('星巴克', 'food');

      expect(controller.merchantRules['瑞幸咖啡'], 'food');
      expect(controller.merchantRules['星巴克'], 'food');

      // 彻底删除「瑞幸咖啡」后：内存立即消失，且不再因旧历史账单触发免弹窗直记
      await controller.deleteMerchantRule('瑞幸咖啡');
      expect(controller.merchantRules.containsKey('瑞幸咖啡'), isFalse);
      final autoAfterDelete = TransactionDeduplicator.resolveAutoConfirmCategory(
        merchant: '瑞幸咖啡',
        type: TransactionType.expense,
        history: [t1, t2],
        merchantRules: controller.merchantRules,
        threshold: 2,
      );
      expect(autoAfterDelete, isNull);

      // WebDAV 合并：远端旧快照仍含「瑞幸咖啡」，本地墓碑 deletedMerchantRules 阻止其复活，且不影响远端另一台设备新学的规则
      expect(controller.deletedMerchantRules, contains('瑞幸咖啡'));
      final merged = CloudSyncService.mergePayloads(
        localTransactions: [t1, t2],
        localMeta: SyncMetadata(
          deletedMerchantRules: controller.deletedMerchantRules,
          merchantRulesUpdatedAt: DateTime(2026, 12, 8, 10, 0),
        ),
        localCategories: kDefaultCategories,
        localMonthlyBudget: 3000,
        localMerchantRules: controller.merchantRules,
        remoteJson: {
          'merchantRules': {
            '瑞幸咖啡': 'food',
            '星巴克': 'food',
            '另一台设备商户': 'transport',
          },
          'merchantRulesUpdatedAt':
              DateTime(2026, 12, 7, 10, 0).toUtc().toIso8601String(),
        },
      );
      expect(merged.merchantRules.containsKey('瑞幸咖啡'), isFalse);
      expect(merged.merchantRules['星巴克'], 'food');
      expect(merged.merchantRules['另一台设备商户'], 'transport');
    });

    test('ignoreMerchant blocks learning, lookup, auto-confirm, and syncs via SyncMetadata/WebDAV',
        () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      await controller.updateMerchantRule('全家便利店', 'food');
      expect(controller.merchantRules['全家便利店'], 'food');

      // 加入「永不自动归类」关键词「便利店」：立刻清掉命中的旧规则
      await controller.ignoreMerchant('便利店');
      expect(controller.ignoredMerchants, contains('便利店'));
      expect(controller.merchantRules.containsKey('全家便利店'), isFalse);

      // 后续即使多次记账，也不会再自动学习或免弹窗直记
      final tx1 = TransactionRecord(
        id: 'tx_ig1',
        amount: 12.0,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '全家便利店(软件园店)',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.manual,
        rawText: '',
        createdAt: DateTime(2026, 12, 7, 12, 0),
      );
      final tx2 = tx1.copyWith(
        id: 'tx_ig2',
        createdAt: DateTime(2026, 12, 8, 12, 0),
      );
      await controller.addOrUpdateTransaction(tx1);
      await controller.addOrUpdateTransaction(tx2);
      expect(controller.merchantRules.containsKey('全家便利店'), isFalse);
      expect(controller.lookupLearnedCategoryForMerchant('全家便利店'), isNull);

      final autoRes = TransactionDeduplicator.resolveAutoConfirmCategory(
        merchant: '全家便利店(软件园店)',
        type: TransactionType.expense,
        history: [tx1, tx2],
        merchantRules: const {'全家便利店': 'food'},
        ignoredMerchants: controller.ignoredMerchants,
        threshold: 2,
      );
      expect(autoRes, isNull);

      // SyncMetadata 序列化保留 ignoredMerchants
      final metaRoundTrip = SyncMetadata.fromJson(
        const SyncMetadata(ignoredMerchants: ['便利店', '转账']).toJson(),
      );
      expect(metaRoundTrip.ignoredMerchants, containsAll(['便利店', '转账']));

      // 移出忽略名单后可恢复学习
      await controller.unignoreMerchant('便利店');
      expect(controller.ignoredMerchants, isEmpty);
      await controller.addOrUpdateTransaction(tx2.copyWith(id: 'tx_ig3'));
      expect(controller.merchantRules['全家便利店'], 'food');
    });

    test('expanded category & payment icon catalogs and PaymentMethodItem iconKey JSON parity',
        () {
      expect(InkPalette.selectableCategoryIcons.length, greaterThanOrEqualTo(60));
      expect(InkPalette.selectablePaymentIcons.length, greaterThanOrEqualTo(18));

      const pm = PaymentMethodItem(
        id: 'pm_custom',
        name: '招行全币种卡',
        note: '尾号 8888',
        sortOrder: 3,
        iconKey: 'credit_card',
      );
      final restored = PaymentMethodItem.fromJson(pm.toJson());
      expect(restored.iconKey, 'credit_card');
      expect(
        InkPalette.paymentMethodIcon(restored.name, iconKey: restored.iconKey),
        InkPalette.selectablePaymentIcons['credit_card'],
      );

      // 旧版无 iconKey 的 JSON 保持向后兼容
      final legacy = PaymentMethodItem.fromJson({
        'id': 'pm_old',
        'name': '工商银行',
        'note': '',
        'sortOrder': 1,
      });
      expect(legacy.iconKey, isNull);
    });

    test(
        'isolates latest bank SMS bubble from multi-SMS iOS Messages thread and ignores wrapped balance',
        () {
      const spdbThreadOcr = '''
08:53
100
< 218
您尾号0000卡已成功签约拼多多
快捷支付。谨防电信诈
骗，如非本人操作，请挂失账
户或致电95528
95528 >
APP或微信公众号(95528)
获取免费实时的交易提醒。点此
下载APP: http://t.spdb.com.cn/
3GsTvY 【浦发银行】
9月10日 周四 08:40
您尾号0000卡人民币活期
08:40转入 9,000.00元[工资
293_2026-08月工资],可用余额
100,000.00元。【浦发银行】
10月10日 周六 08:35
您尾号0000卡人民币活期
08:35转入 9,100.00元[工资
281_2026-09月工资],可用余额
105,000.00元。【浦发银行】
11月10日 周二 08:35
您尾号0000卡人民币活期
08:35转入 8,800.00元[工资
273_2026-10月工资],可用余额
110,000.00元。【浦发银行】
今天 08:50
您尾号0000卡人民币活期
08:50转入 8,600.00元[工资
129_2026-11月工资],可用余额
115,000.00元。【浦发银行】
+
信息・短信
''';
      final smsNow = DateTime(2026, 12, 10, 8, 53);

      // 1. 单笔识账（背敲截屏 / 粘贴识别）：严格只取最底部最新一条，不误抓余额、旧月份或顶部拼多多签约提示
      final single = parser.parse(spdbThreadOcr, referenceNow: smsNow);
      expect(single.amount, closeTo(8600.00, 0.001));
      expect(single.type, TransactionType.income);
      expect(single.merchant, '2026-11月工资');
      expect(single.paymentMethod, '浦发银行');
      expect(single.suggestedCategoryId, 'salary');
      expect(single.transactionTime, DateTime(2026, 12, 10, 8, 50));
      expect(single.note, '尾号0000');
      expect(single.note, isNot(contains('拼多多')));

      // 2. 背敲默认不强行按批量列表吞并历史短信；相册批量导入开启 includeBankSmsThread 时可全部拆出勾选
      expect(
        parser.parseBillList(spdbThreadOcr, referenceNow: smsNow),
        isEmpty,
      );
      final batch = parser.parseBillList(
        spdbThreadOcr,
        referenceNow: smsNow,
        includeBankSmsThread: true,
      );
      expect(batch.length, 4);
      expect(batch.map((e) => e.amount).toList(), [
        9000.00,
        9100.00,
        8800.00,
        8600.00,
      ]);
      expect(batch.map((e) => e.merchant).toList(), [
        '2026-08月工资',
        '2026-09月工资',
        '2026-10月工资',
        '2026-11月工资',
      ]);
      expect(batch.map((e) => e.transactionTime).toList(), [
        DateTime(2026, 9, 10, 8, 40),
        DateTime(2026, 10, 10, 8, 35),
        DateTime(2026, 11, 10, 8, 35),
        DateTime(2026, 12, 10, 8, 50),
      ]);
    });

    test(
        'bank SMS thread handles OTP above new transaction vs OTP at bottom, and inline clock',
        () {
      final smsNow = DateTime(2026, 12, 10, 9, 10);
      const otpAboveRealTx = '''
95528 >
12月8日 周二 14:10
您正在办理网银登录，验证码662819，请勿泄露。【浦发银行】
今天 08:50
您尾号0000卡人民币活期
08:50转入 8,600.00元[工资
129_2026-11月工资],可用余额
115,000.00元。【浦发银行】
''';
      expect(parser.isNonTransactionMessage(otpAboveRealTx), isFalse);
      final parsedOk = parser.parse(otpAboveRealTx, referenceNow: smsNow);
      expect(parsedOk.amount, closeTo(8600.00, 0.001));
      expect(parsedOk.merchant, '2026-11月工资');

      const otpAtBottom = '''
95528 >
今天 08:50
您尾号0000卡人民币活期08:50转入8,600.00元[工资129_2026-11月工资],可用余额115,000.00元。【浦发银行】
今天 09:05
验证码881920，您正在登录手机银行，切勿泄露。【浦发银行】
''';
      expect(parser.isNonTransactionMessage(otpAtBottom), isTrue);
      expect(parser.parse(otpAtBottom, referenceNow: smsNow).amount, isNull);

      // 无头部日期行的单条折行银行短信：仍能提取行内 08:50、折行工资摘要与工行/中行收入括号格式
      const singleWrapped = '''
您尾号0000卡人民币活期
08:50转入8,600.00元[工资
129_2026-11月工资],可用余额
115,000.00元。【浦发银行】
''';
      final wrappedRes = parser.parse(singleWrapped, referenceNow: smsNow);
      expect(wrappedRes.amount, closeTo(8600.00, 0.001));
      expect(wrappedRes.merchant, '2026-11月工资');
      expect(wrappedRes.transactionTime, DateTime(2026, 12, 10, 8, 50));

      const icbcSalary =
          '【工商银行】您尾号8888的储蓄卡10日08:50收入(代发工资)10,200.00元，余额55,000.00元。';
      final icbcRes = parser.parse(icbcSalary, referenceNow: smsNow);
      expect(icbcRes.amount, closeTo(10200.00, 0.001));
      expect(icbcRes.type, TransactionType.income);
      expect(icbcRes.merchant, '代发工资');
      expect(icbcRes.paymentMethod, '工商银行');
      expect(icbcRes.suggestedCategoryId, 'salary');

      // 桂林银行 & 浦大喜奔通知银行归一化
      const glBankSms =
          '【桂林银行】您尾号3312借记卡10日09:00消费25.50元，余额1,820.50元。';
      final glRes = parser.parse(glBankSms, referenceNow: smsNow);
      expect(glRes.amount, closeTo(25.50, 0.001));
      expect(glRes.paymentMethod, '桂林银行');

      const pdxbNotif = '您尾号6688信用卡消费68.00元，商户：瑞幸咖啡';
      final pdxbRes = parser.parse(
        pdxbNotif,
        sourceAppHint: '浦大喜奔',
        referenceNow: smsNow,
      );
      expect(pdxbRes.amount, closeTo(68.00, 0.001));
      expect(pdxbRes.paymentMethod, '浦发银行');
    });

    test(
        'HybridPaymentParser sends isolated latest bank SMS to AI and rejects comma-formatted balance hallucinations',
        () async {
      final smsNow = DateTime(2026, 12, 10, 8, 53);
      const spdbThreadOcr = '''
08:53
95528 >
9月10日 周四 08:40
您尾号0000卡人民币活期08:40转入9,000.00元[工资293_2026-08月工资],可用余额100,000.00元。【浦发银行】
今天 08:50
您尾号0000卡人民币活期
08:50转入8,600.00元[工资
129_2026-11月工资],可用余额
115,000.00元。【浦发银行】
信息・短信
''';
      String? capturedUserMsg;
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final msgs = body['messages'] as List<dynamic>;
        capturedUserMsg = (msgs.last as Map<String, dynamic>)['content'] as String?;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  // 模拟大模型把带千分位逗号的「可用余额 115,000.00」误当成金额返回
                  'content': jsonEncode({
                    'amount': 115000.00,
                    'type': 'income',
                    'merchant': '2026-11月工资',
                    'paymentMethod': '浦发银行',
                    'categoryId': 'salary',
                    'transactionTime': '2026-12-10 08:50',
                    'note': '',
                  }),
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final hybrid = HybridPaymentParser(httpClient: mockClient);
      final parsed = await hybrid.parse(
        rawText: spdbThreadOcr,
        config: const AiParserConfig(
          enabled: true,
          baseUrl: 'https://api.example.com/v1',
          apiKey: 'test-key',
          model: 'test-fast',
          autoUseAi: true,
          aiFastTrack: false,
        ),
        categories: kDefaultCategories,
        referenceNow: smsNow,
        forceAi: true,
      );

      // 发给 AI 的文本应已精准隔离到最底部最新一条短信，不含历史 9,000.00
      expect(capturedUserMsg, isNotNull);
      expect(capturedUserMsg, contains('8,600.00'));
      expect(capturedUserMsg, isNot(contains('9,000.00')));

      // 千分位余额 115,000.00 被交叉核验拦截，自动纠偏为真实入账金额 8600.00
      expect(parsed.usedAi, isTrue);
      expect(parsed.amount, closeTo(8600.00, 0.001));
      expect(parsed.type, TransactionType.income);
      expect(parsed.merchant, '2026-11月工资');
      expect(parsed.paymentMethod, '浦发银行');
      expect(parsed.suggestedCategoryId, 'salary');
      expect(parsed.transactionTime, DateTime(2026, 12, 10, 8, 50));
      expect(parsed.note, '尾号0000');
    });

    test(
      'comprehensive direction classification: pending outgoing transfers, recipient-accepted wording, field labels, credit card posting, bank SMS, and post-AI guardrails',
      () async {
        final refNow = DateTime(2026, 12, 11, 16, 28);

        // 1. 微信「待XXX收款」+「1天内对方未收款，将退还给你。提醒对方收款」必须为支出且精准提取商户与餐饮分类
        const wechatPendingTransfer = '''
16:28
待A二师兄隆江猪脚饭收款
¥10.00
1天内对方未收款，将退还给你。提醒对方收款
转账时间 2026年12月11日 11:58:43
账单详情
''';
        final pendingRes =
            parser.parse(wechatPendingTransfer, referenceNow: refNow);
        expect(pendingRes.type, TransactionType.expense);
        expect(pendingRes.amount, closeTo(10.00, 0.001));
        expect(pendingRes.merchant, 'A二师兄隆江猪脚饭');
        expect(pendingRes.paymentMethod, '微信支付');
        expect(pendingRes.suggestedCategoryId, 'food');
        expect(pendingRes.transactionTime, DateTime(2026, 12, 11, 11, 58, 43));

        // 2. 即使 AI 模型被「收款/退还给你」误导返回 income + refund，后置方向交叉校验也必须强制纠偏为 expense + food
        final hallucinatingClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'amount': 10.0,
                      'type': 'income',
                      'merchant': 'A二师兄隆江猪脚饭',
                      'paymentMethod': '微信支付',
                      'categoryId': 'refund',
                      'transactionTime': '2026-12-11 11:58',
                      'note': '',
                    }),
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final hybrid = HybridPaymentParser(httpClient: hallucinatingClient);
        final aiCorrected = await hybrid.parse(
          rawText: wechatPendingTransfer,
          config: const AiParserConfig(
            enabled: true,
            baseUrl: 'https://api.example.com/v1',
            apiKey: 'test-key',
            model: 'test-fast',
            autoUseAi: true,
            aiFastTrack: false,
          ),
          categories: kDefaultCategories,
          referenceNow: refNow,
          forceAi: true,
        );
        expect(aiCorrected.usedAi, isTrue);
        expect(aiCorrected.type, TransactionType.expense);
        expect(aiCorrected.suggestedCategoryId, 'food');
        expect(aiCorrected.merchant, 'A二师兄隆江猪脚饭');

        // 3. 对方已收钱（「XXX已收钱」+「已存入对方零钱」）必须为支出
        const recipientAccepted = '''
A二师兄隆江猪脚饭已收钱
¥10.00
已存入对方零钱
转账时间 2026年12月11日 11:58:43
收款时间 2026年12月11日 11:59:10
''';
        final acceptedRes =
            parser.parse(recipientAccepted, referenceNow: refNow);
        expect(acceptedRes.type, TransactionType.expense);
        expect(acceptedRes.merchant, 'A二师兄隆江猪脚饭');

        // 4. 支付宝/银行向他人转账（含「收款方账户 / 转入银行 / 预计2小时内到账」）必须为支出
        const alipayOutgoingTransfer = '''
转账成功
张三
¥500.00
收款方账户 138****1234
转入银行 招商银行
预计2小时内到账
付款方式 余额宝
''';
        final aliOutRes =
            parser.parse(alipayOutgoingTransfer, referenceNow: refNow);
        expect(aliOutRes.type, TransactionType.expense);
        expect(aliOutRes.amount, closeTo(500.00, 0.001));

        // 5. 银行信用卡「消费入账」与「转出至转入账户」短信必须为强支出
        const ccPostingSms =
            '【工商银行】您尾号5678信用卡12月11日消费入账人民币88.00元，当前可用额度30,000.00元。';
        final ccRes = parser.parse(ccPostingSms, referenceNow: refNow);
        expect(ccRes.type, TransactionType.expense);
        expect(ccRes.amount, closeTo(88.00, 0.001));
        expect(parser.detectTypeDecision(ccPostingSms).isDefinitive, isTrue);

        const bankOutToInAcctSms =
            '【建设银行】您尾号1234账户12月11日转出人民币200.00元至转入账户6222****，预计实时到账。';
        final bankOutRes =
            parser.parse(bankOutToInAcctSms, referenceNow: refNow);
        expect(bankOutRes.type, TransactionType.expense);
        expect(bankOutRes.amount, closeTo(200.00, 0.001));

        // 6. 消费页自带退款政策/返现/报销凭证/积分加号不得误判为收入
        const receiptWithTraps = '''
山姆会员商店
¥168.00
支付方式 招商银行
申请退款
7天无理由退货 退换无忧
笔笔返现 报销凭证 +50积分
''';
        final trapRes = parser.parse(receiptWithTraps, referenceNow: refNow);
        expect(trapRes.type, TransactionType.expense);
        expect(trapRes.amount, closeTo(168.00, 0.001));

        // 7. 我方已收钱（「已收钱」+「已存入零钱，可直接消费」）必须为强收入
        const wechatReceivedByMe = '''
已收钱
¥200.00
已存入零钱，可直接消费
查看零钱
转账时间 2026年12月11日 12:00:00
收款时间 2026年12月11日 12:01:00
''';
        final myReceiveRes =
            parser.parse(wechatReceivedByMe, referenceNow: refNow);
        expect(myReceiveRes.type, TransactionType.income);
        expect(myReceiveRes.amount, closeTo(200.00, 0.001));
        expect(
          parser.detectTypeDecision(wechatReceivedByMe).isDefinitive,
          isTrue,
        );

        // 8. 好友向你付款 / 转给你 / 银行他行实时转入 / 退税到账 / 独立正号金额 必须为强收入
        final friendToMe = parser.parse(
          '张三向你付款 ¥50.00',
          referenceNow: refNow,
        );
        expect(friendToMe.type, TransactionType.income);

        final bankRealtimeIn = parser.parse(
          '【招商银行】您尾号1234账户于12月11日09:10他行实时转入人民币2,000.00元，付方：张三，余额15,000.00元。',
          referenceNow: refNow,
        );
        expect(bankRealtimeIn.type, TransactionType.income);
        expect(bankRealtimeIn.amount, closeTo(2000.00, 0.001));

        final taxRefund = parser.parse(
          '【国家税务总局】个税退税到账 ¥1280.00，已存入银行卡。',
          referenceNow: refNow,
        );
        expect(taxRefund.type, TransactionType.income);
        expect(taxRefund.amount, closeTo(1280.00, 0.001));

        final standalonePlus = parser.parse(
          '账单详情\n好友转账\n+¥88.00\n当前状态 已存入零钱',
          referenceNow: refNow,
        );
        expect(standalonePlus.type, TransactionType.income);

        // 9. 口语多笔混杂：发工资请客花了200（支出）与收到报销320（收入）准确区分
        final naturalMulti = parser.parseMultiple(
          '发工资请客花了200，收到报销320',
          referenceNow: refNow,
        );
        expect(naturalMulti.length, 2);
        expect(naturalMulti[0].type, TransactionType.expense);
        expect(naturalMulti[0].amount, closeTo(200.0, 0.001));
        expect(naturalMulti[1].type, TransactionType.income);
        expect(naturalMulti[1].amount, closeTo(320.0, 0.001));
      },
    );

    test(
      'V2 offline golden matrix: handles all 8 real-world failure screenshots 100% offline',
      () {
        final decNow = DateTime(2026, 12, 13, 10, 10);

        // 1. 淘宝闪购外卖（顶部 4 列淘金币货架 + 实付 ¥11.4 + 支付宝）
        const taobaoFlash = '''
10:09
已提前8分钟送达
淘金币限时领取 13:50:43 后失效
150 币 可抵1.5元 立即领取
可抵6.93元 ¥36.62
可抵17.96元 ¥431.04
可抵2.43元 ¥345.57
闪购 杨氏手撕烤鸭(烤鸭饭) >
闪购准时达
共1件
价格明细 实付 ¥11.4
收货信息 示例路1号 陈(先生)
13800000000
备注 依据餐量提供餐具
发票 未添加开票信息 >
配送骑士 骑手甲 >
订单号 8000000000000000001 复制
送达时间 尽快送达
下单时间 2026-12-12 19:47:45
支付方式 支付宝
订单信息
安心权益 3项服务保障中 查看全部 >
食无忧 去申请 >
超20分钟免单 商家赠送
''';
        final r1 = parser.parse(taobaoFlash, referenceNow: decNow);
        expect(r1.amount, closeTo(11.40, 0.001));
        expect(r1.type, TransactionType.expense);
        expect(r1.merchant, '杨氏手撕烤鸭(烤鸭饭)');
        expect(r1.paymentMethod, '支付宝');
        expect(r1.suggestedCategoryId, 'food');
        expect(r1.transactionTime, DateTime(2026, 12, 12, 19, 47, 45));
        expect(parser.parseBillList(taobaoFlash, referenceNow: decNow), isEmpty);

        // 2. 微信支付分 · 滴滴出行完成页（先乘车后付款 + 支付金额 ¥11.80 + 结束时间）
        const wechatPayScoreDidi = '''
10:10
已完成
计入按时支付记录
滴滴出行
服务内容 先乘车后付款
到达目的地后开门即走，自动支付实际产生的出行费用。
支付金额 ¥11.80
查看商家订单 >
开始时间 2026-12-12
结束时间 2026-12-12 16:12
服务单号 1000000000000000000000000000002
商户单号 210_200000000000000000000001
对订单有疑惑 管理扣费服务
在此商户的服务记录
''';
        final r2 = parser.parse(wechatPayScoreDidi, referenceNow: decNow);
        expect(r2.amount, closeTo(11.80, 0.001));
        expect(r2.type, TransactionType.expense);
        expect(r2.merchant, '滴滴出行');
        expect(r2.paymentMethod, '微信支付');
        expect(r2.suggestedCategoryId, 'transport');
        expect(r2.transactionTime, DateTime(2026, 12, 12, 16, 12));

        // 3. 滴滴费用说明 / 车费卫士（总预估 vs 总实付 + 底部地图地名）
        const didiFareExplain = '''
10:10
费用说明
车费卫士
行程费用无异常
下单 接单 行程 支付
选择3车型 快车 3.68公里 16分钟 11.8元
账单信息 查看计价规则 >
预估费用 实际费用
一口价 11.80元 --
一口价(不含优惠) -- 11.80元
总预估11.8元 总实付11.8元
查看支付方式
微信支付分免密支付 11.80元
支付时间 2026-12-12 16:12:25
订单号 210_200000000000000000000001
行程信息
桂林站 万达广场 白骨洞
实际路线 3.68公里 16分钟
预估路线 5.02公里 13分钟
''';
        final r3 = parser.parse(didiFareExplain, referenceNow: decNow);
        expect(r3.amount, closeTo(11.80, 0.001));
        expect(r3.type, TransactionType.expense);
        expect(r3.merchant, '滴滴出行');
        expect(r3.paymentMethod, '微信支付');
        expect(r3.suggestedCategoryId, 'transport');
        expect(r3.transactionTime, DateTime(2026, 12, 12, 16, 12, 25));

        // 4. 滴滴行程已结束页（顶部 20元/60元优惠券横幅 + 下车酒店名干扰）
        const didiTripEnded = '''
10:09
行程已结束
滴滴包车 送您2张优惠券！
20元 无门槛立减 6折 最高抵60元
发红包
¥11.80 费用明细 >
桂林站 万达广场
快车 全程3.68公里 17分钟
16:07 一周假日酒店(桂林理工大学店)
呼叫返程 开发票 联系客服
''';
        expect(parser.isNonTransactionMessage(didiTripEnded), isFalse);
        final r4 = parser.parse(didiTripEnded, referenceNow: decNow);
        expect(r4.amount, closeTo(11.80, 0.001));
        expect(r4.type, TransactionType.expense);
        expect(r4.merchant, '滴滴出行');
        expect(r4.suggestedCategoryId, 'transport');

        // 5. 支付宝泛化动账通知（含 6元话费券 尾缀，不得误抓居家水电或把整句当商户）
        const alipayGenericPush = '你有一笔11.40元的支出，点击领6元话费券。';
        expect(
          parser.isGenericMerchantlessNotification(alipayGenericPush),
          isTrue,
        );
        final r5 = parser.parse(alipayGenericPush, referenceNow: decNow);
        expect(r5.amount, closeTo(11.40, 0.001));
        expect(r5.type, TransactionType.expense);
        expect(r5.paymentMethod, '支付宝');
        expect(r5.merchant, '支付宝消费');
        expect(r5.suggestedCategoryId, 'other');

        // 6. 微信群收款三态机：发起人实收 / 参与人已付 / 参与人待付
        const wechatGroupOrganizer = '''
10:08
要开心发起的群收款
共¥20.40，均摊为3份，需收¥13.60
活动收款
已收齐
已收到¥13.60
2人已支付
光镇源_Luke 已支付 ¥6.80
王五_Orson 已支付 ¥6.80
收到的钱将存入零钱
''';
        final r6Org = parser.parse(wechatGroupOrganizer, referenceNow: decNow);
        expect(r6Org.amount, closeTo(13.60, 0.001));
        expect(r6Org.type, TransactionType.income);
        expect(r6Org.paymentMethod, '微信支付');
        expect(r6Org.suggestedCategoryId, 'refund');
        expect(r6Org.merchant, '群收款(2人)');
        expect(
          parser.parseBillList(wechatGroupOrganizer, referenceNow: decNow),
          isEmpty,
        );

        const wechatGroupPaidParticipant = '''
要开心发起的群收款
共¥20.40，均摊为3份
聚餐AA
你已支付 ¥6.80
''';
        final r6Paid =
            parser.parse(wechatGroupPaidParticipant, referenceNow: decNow);
        expect(r6Paid.amount, closeTo(6.80, 0.001));
        expect(r6Paid.type, TransactionType.expense);
        expect(r6Paid.paymentMethod, '微信支付');
        expect(r6Paid.suggestedCategoryId, 'social');

        const wechatGroupUnpaid = '''
要开心发起的群收款
共¥20.40，均摊为3份
聚餐AA
需支付 ¥6.80
立即支付
''';
        final r6Unpaid = parser.parse(wechatGroupUnpaid, referenceNow: decNow);
        expect(r6Unpaid.amount, isNull);

        // 7. isLearnableMerchant 严拒界面标签与营销/通知碎片
        expect(TransactionDeduplicator.isLearnableMerchant('币 可抵2.43元'), isFalse);
        expect(TransactionDeduplicator.isLearnableMerchant('支付金额'), isFalse);
        expect(TransactionDeduplicator.isLearnableMerchant('费用说明'), isFalse);
        expect(
          TransactionDeduplicator.isLearnableMerchant(alipayGenericPush),
          isFalse,
        );
        expect(
          TransactionDeduplicator.isLearnableMerchant('杨氏手撕烤鸭(烤鸭饭)'),
          isTrue,
        );
      },
    );

    test(
      'V2 VLM multimodal pipeline: supports vision DeepSeek without static block, glm-4v compat, runtime fallback, and safe amount validation',
      () async {
        final fakeJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

        // 1. 用户开启截屏视觉识图并配置视觉版 DeepSeek -> 绝不静态拦截，直接发 image_url（无 detail，max_tokens=512）
        final dsBodies = <Map<String, dynamic>>[];
        final dsClient = MockClient((request) async {
          dsBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': jsonEncode({
                        'amount': 11.4,
                        'type': 'expense',
                        'merchant': '杨氏手撕烤鸭(烤鸭饭)',
                        'paymentMethod': '支付宝',
                        'categoryId': 'food',
                        'transactionTime': '2026-12-12 19:47',
                        'note': '来自淘宝',
                      }),
                    },
                  },
                ],
              }),
            ),
            200,
          );
        });
        final dsHybrid = HybridPaymentParser(httpClient: dsClient);
        const dsVisionCfg = AiParserConfig(
          enabled: true,
          providerId: 'deepseek',
          baseUrl: 'https://vision-proxy.example.test/v1',
          apiKey: 'sk-vision-ds',
          model: 'deepseek-chat',
          autoUseAi: true,
          aiFastTrack: true,
          useVisionForScreenshot: true,
        );
        final dsRes = await dsHybrid.parse(
          rawText: '淘金币限时领取\n实付 ¥11.4\n支付方式 支付宝',
          config: dsVisionCfg,
          categories: kDefaultCategories,
          imageBytes: fakeJpeg,
          referenceNow: DateTime(2026, 12, 13, 10, 10),
        );
        expect(dsRes.usedAi, isTrue);
        expect(dsRes.diagnostic, contains('AI 视觉识图成功'));
        expect(dsRes.merchant, '杨氏手撕烤鸭(烤鸭饭)');
        expect(dsRes.amount, closeTo(11.4, 0.001));
        expect(dsBodies.length, 1);
        expect(dsBodies.first['max_tokens'], 512);
        final userParts =
            (dsBodies.first['messages'] as List).last['content'] as List;
        expect(userParts.length, 2);
        expect(userParts[1]['type'], 'image_url');
        expect(
          (userParts[1]['image_url'] as Map).containsKey('detail'),
          isFalse,
        );

        // 2. 独立视觉接口配 glm-4v-flash -> 省略 thinking/response_format 且 max_tokens=512
        final glmBodies = <Map<String, dynamic>>[];
        final glmClient = MockClient((request) async {
          glmBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': jsonEncode({
                        'amount': 1280.0,
                        'type': 'expense',
                        'merchant': '苹果旗舰店',
                        'paymentMethod': '支付宝',
                        'categoryId': 'shopping',
                        'transactionTime': null,
                        'note': '',
                      }),
                    },
                  },
                ],
              }),
            ),
            200,
          );
        });
        final glmHybrid = HybridPaymentParser(httpClient: glmClient);
        final glmRes = await glmHybrid.parse(
          // 模拟本地正则误抓小额 2.43，VLM 识别出真实 ¥1280.00（不在噪音上下文中）-> 保留 1280.00
          rawText: '订单页\n满减抵扣 ¥2.43\n实付商品\n支付方式 支付宝',
          config: const AiParserConfig(
            enabled: true,
            baseUrl: 'https://api.deepseek.com/v1',
            apiKey: 'sk-main',
            model: 'deepseek-chat',
            useVisionForScreenshot: true,
            visionBaseUrl: 'https://open.bigmodel.cn/api/paas/v4',
            visionApiKey: 'sk-glm',
            visionModel: 'glm-4v-flash',
            aiFastTrack: false,
          ),
          categories: kDefaultCategories,
          imageBytes: fakeJpeg,
          referenceNow: DateTime(2026, 12, 13, 10, 10),
        );
        expect(glmBodies.length, 1);
        expect(glmBodies.first['model'], 'glm-4v-flash');
        expect(glmBodies.first['max_tokens'], 512);
        expect(glmBodies.first.containsKey('thinking'), isFalse);
        expect(glmBodies.first.containsKey('response_format'), isFalse);
        expect(glmRes.amount, closeTo(1280.0, 0.001));

        // 3. 服务端运行期明确返回不支持图片 -> 自动降级纯文本 LLM 并缓存，第二次不再白发 400
        var fallbackCalls = 0;
        final fbClient = MockClient((request) async {
          fallbackCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final userContent = (body['messages'] as List).last['content'];
          if (userContent is List) {
            return http.Response(
              '{"error":{"message":"This model does not support image_url multimodal input"}}',
              400,
            );
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': jsonEncode({
                        'amount': 28.0,
                        'type': 'expense',
                        'merchant': '街头小馆',
                        'paymentMethod': '微信支付',
                        'categoryId': 'food',
                        'transactionTime': null,
                        'note': '',
                      }),
                    },
                  },
                ],
              }),
            ),
            200,
          );
        });
        final fbHybrid = HybridPaymentParser(httpClient: fbClient);
        const textOnlyCfg = AiParserConfig(
          enabled: true,
          baseUrl: 'https://text-only.example.test/v1',
          apiKey: 'sk-text',
          model: 'deepseek-chat',
          useVisionForScreenshot: true,
          aiFastTrack: false,
        );
        final fbRes1 = await fbHybrid.parse(
          rawText: '微信支付\n街头小馆\n¥28.00',
          config: textOnlyCfg,
          categories: kDefaultCategories,
          imageBytes: fakeJpeg,
          referenceNow: DateTime(2026, 12, 13, 10, 10),
        );
        expect(fbRes1.usedAi, isTrue);
        expect(fbRes1.merchant, '街头小馆');
        expect(fallbackCalls, 2); // 第 1 次视觉 400 + 自动回退文本 200

        final fbRes2 = await fbHybrid.parse(
          rawText: '微信支付\n街头小馆\n¥28.00',
          config: textOnlyCfg,
          categories: kDefaultCategories,
          imageBytes: fakeJpeg,
          referenceNow: DateTime(2026, 12, 13, 10, 10),
        );
        expect(fbRes2.usedAi, isTrue);
        expect(fallbackCalls, 3); // 已缓存视觉不支持，直接 1 次纯文本成功

        // 4. 泛化无商户通知在非 forceAi 模式下直接 0ms 本地处理，不浪费远程 AI 额度
        var notifAiCalls = 0;
        final notifClient = MockClient((request) async {
          notifAiCalls++;
          return http.Response('{}', 200);
        });
        final notifHybrid = HybridPaymentParser(httpClient: notifClient);
        final notifRes = await notifHybrid.parse(
          rawText: '你有一笔11.40元的支出，点击领6元话费券。',
          config: const AiParserConfig(
            enabled: true,
            baseUrl: 'https://example.test/v1',
            apiKey: 'sk-test',
            model: 'deepseek-chat',
            autoUseAi: true,
            aiFastTrack: false,
          ),
          categories: kDefaultCategories,
          referenceNow: DateTime(2026, 12, 13, 10, 10),
        );
        expect(notifAiCalls, 0);
        expect(notifRes.amount, closeTo(11.40, 0.001));
        expect(notifRes.paymentMethod, '支付宝');
        expect(notifRes.suggestedCategoryId, 'other');
      },
    );

    test(
      'parses WeChat group-chat multi group-split paid bubbles, skips unpaid/total traps, and cross-validates AI',
      () async {
        final chatNow = DateTime(2026, 12, 14, 11, 41);

        // 1. 真实微信群聊截屏：含 2 笔已付群收款（「2笔共68.45元」+「你支付了17.12元」、「活动收款」+「你支付了13.55元」）、
        //    1 笔未付提示（「群收款，你需支付，可在手机上查看」）、1 笔发起占位与他人付款系统提示
        const realGroupChatSplits = '''
11:41
点(6)
我拍了拍 "王五"
点
11:33
王五
2笔共68.45元：佳...
你支付了17.12元
群收款
你支付了王五发起的群收款
李四
活动收款
你支付了13.55元
群收款
张三
群收款，你需支付，可在手机上查看
李四
[你发起一笔群收款，可在手机上查看]
王五支付了李四发起的群收款
张三支付了李四发起的群收款
你支付了李四发起的群收款
''';
        expect(parser.isUnpaidGroupSplitOnly(realGroupChatSplits), isFalse);
        expect(parser.isUnconfirmedChatTransferOnly(realGroupChatSplits), isFalse);

        final batchItems = parser.parseBillList(
          realGroupChatSplits,
          referenceNow: chatNow,
        );
        expect(batchItems.length, 2);
        expect(batchItems[0].type, TransactionType.expense);
        expect(batchItems[0].amount, closeTo(17.12, 0.001));
        expect(batchItems[0].merchant, '王五群收款');
        expect(batchItems[0].paymentMethod, '微信支付');
        expect(batchItems[0].suggestedCategoryId, 'social');
        expect(batchItems[0].transactionTime, DateTime(2026, 12, 14, 11, 33));
        expect(batchItems[0].note, contains('68.45'));

        expect(batchItems[1].type, TransactionType.expense);
        expect(batchItems[1].amount, closeTo(13.55, 0.001));
        expect(batchItems[1].merchant, '李四群收款');
        expect(batchItems[1].paymentMethod, '微信支付');
        expect(batchItems[1].suggestedCategoryId, 'social');
        expect(batchItems[1].transactionTime, DateTime(2026, 12, 14, 11, 33));

        final multiItems = parser.parseMultiple(
          realGroupChatSplits,
          referenceNow: chatNow,
        );
        expect(multiItems.length, 2);
        expect(multiItems.map((e) => e.amount).toList(), [17.12, 13.55]);

        // 单笔兜底取最新已付气泡，绝不误抓总额 68.45
        final singleFallback = parser.parse(
          realGroupChatSplits,
          referenceNow: chatNow,
        );
        expect(singleFallback.type, TransactionType.expense);
        expect(singleFallback.amount, closeTo(13.55, 0.001));
        expect(singleFallback.merchant, '李四群收款');

        // 2. 裁剪图仅含单笔已付群收款（无顶部群名，且带 ✓ 符号）
        const singleCroppedBubble = '''
王五
✓
2笔共68.45元：佳...
你支付了17.12元
群收款
''';
        expect(
          parser.parseBillList(singleCroppedBubble, referenceNow: chatNow),
          isEmpty,
        );
        final singleBubbleRes = parser.parse(
          singleCroppedBubble,
          referenceNow: chatNow,
        );
        expect(singleBubbleRes.type, TransactionType.expense);
        expect(singleBubbleRes.amount, closeTo(17.12, 0.001));
        expect(singleBubbleRes.merchant, '王五群收款');
        expect(singleBubbleRes.paymentMethod, '微信支付');

        // 3. 仅有待支付/发起占位的群收款聊天：拦截入账且不调远程 AI
        const unpaidOnlyChat = '''
点(6)
11:33
张三
群收款，你需支付，可在手机上查看
李四
[你发起一笔群收款，可在手机上查看]
王五支付了李四发起的群收款
''';
        expect(parser.isUnpaidGroupSplitOnly(unpaidOnlyChat), isTrue);
        expect(
          parser.parse(unpaidOnlyChat, referenceNow: chatNow).amount,
          isNull,
        );
        var unpaidAiCalls = 0;
        final unpaidHybrid = HybridPaymentParser(
          httpClient: MockClient((_) async {
            unpaidAiCalls++;
            return http.Response('{}', 200);
          }),
        );
        final unpaidAiRes = await unpaidHybrid.parse(
          rawText: unpaidOnlyChat,
          config: const AiParserConfig(
            enabled: true,
            baseUrl: 'https://example.test/v1',
            apiKey: 'sk-test',
            model: 'deepseek-chat',
            autoUseAi: true,
            aiFastTrack: false,
          ),
          categories: kDefaultCategories,
          referenceNow: chatNow,
        );
        expect(unpaidAiCalls, 0);
        expect(unpaidAiRes.amount, isNull);

        // 4. 若 AI 误把「2笔共68.45元」当成本人实付金额，交叉核验必须拦下并恢复 17.12
        final totalTrapHybrid = HybridPaymentParser(
          httpClient: MockClient((_) async {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': jsonEncode({
                          'amount': 68.45,
                          'type': 'expense',
                          'merchant': '王五群收款',
                          'paymentMethod': '微信支付',
                          'categoryId': 'social',
                          'transactionTime': null,
                          'note': '',
                        }),
                      },
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        );
        final guarded = await totalTrapHybrid.parse(
          rawText: singleCroppedBubble,
          config: const AiParserConfig(
            enabled: true,
            baseUrl: 'https://example.test/v1',
            apiKey: 'sk-test',
            model: 'deepseek-chat',
            autoUseAi: true,
            aiFastTrack: false,
          ),
          categories: kDefaultCategories,
          referenceNow: chatNow,
          forceAi: true,
        );
        expect(guarded.usedAi, isTrue);
        expect(guarded.amount, closeTo(17.12, 0.001));
        expect(guarded.type, TransactionType.expense);

        // 5. 同分钟同金额、不同发起人的群收款支出不误判重复，且群收款不自动免弹窗归类
        expect(TransactionDeduplicator.isMultiCategoryPlatform('王五群收款'), isTrue);
        final firstSplit = TransactionRecord(
          id: 'gs_1',
          amount: 15.0,
          type: TransactionType.expense,
          categoryId: 'social',
          categoryName: '人情往来',
          merchant: '王五群收款',
          paymentMethod: '微信支付',
          note: '参与群收款',
          source: TransactionSource.screenshot,
          rawText: realGroupChatSplits,
          createdAt: DateTime(2026, 12, 14, 11, 33),
        );
        final dupCheck = TransactionDeduplicator.findDuplicate(
          existing: [firstSplit],
          amount: 15.0,
          type: TransactionType.expense,
          occurredAt: DateTime(2026, 12, 14, 11, 33),
          merchant: '李四群收款',
          rawText: realGroupChatSplits,
          incomingSource: TransactionSource.screenshot,
        );
        expect(dupCheck, isNull);
      },
    );

    test(
      'unified VLM multi-item screenshot protocol & ParserHotfixConfig handle 0/1/N items, vision bypass, and hotfix rules',
      () async {
        final now = DateTime(2026, 12, 14, 12, 30);
        final dummyImg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
        const visionCfg = AiParserConfig(
          enabled: true,
          baseUrl: 'https://example.test/v1',
          apiKey: 'sk-test',
          model: 'deepseek-chat',
          autoUseAi: true,
          aiFastTrack: false,
          useVisionForScreenshot: true,
          visionModel: 'qwen-vl-max',
        );

        // 1. 陌生多卡页面（本地正则找不到任何账单）：VLM 返回 {"items": [2笔]}，统一协议直接解析出 2 笔并应用热更新别名与分类覆盖
        String? capturedSystemPrompt;
        final multiVlmHybrid = HybridPaymentParser(
          httpClient: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final msgs = body['messages'] as List<dynamic>;
            capturedSystemPrompt =
                (msgs.first as Map<String, dynamic>)['content'] as String?;
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': jsonEncode({
                          'items': [
                            {
                              'amount': 18.5,
                              'type': 'expense',
                              'merchant': '园区科技餐饮主体',
                              'paymentMethod': '微信支付',
                              'categoryId': 'other',
                              'transactionTime': '2026-12-14 12:05',
                              'note': '午饭',
                            },
                            {
                              'amount': 9.9,
                              'type': 'expense',
                              'merchant': '楼下便利店',
                              'paymentMethod': '支付宝',
                              'categoryId': 'food',
                              'transactionTime': '2026-12-14 12:12',
                              'note': '',
                            },
                          ],
                          'reason': '',
                        }),
                      },
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        );

        const hotfix = ParserHotfixConfig(
          preferVlmMultiItem: true,
          aiPromptAppend: '园区科技餐饮主体请忽略押金行并归入餐饮',
          extraNoiseAmountWords: ['押金', '预授权'],
          extraNonTransactionKeywords: ['纯物流进度页'],
          merchantAliases: {'园区科技餐饮主体': '公司食堂'},
          categoryOverrides: {'公司食堂': 'food'},
        );

        // 即使纯 OCR 文本看似只有待支付提示，开启视觉后也不应被纯文本启发式拦住，VLM 仍会被调用看图救回真实账单
        final vlmMultiRes = await multiVlmHybrid.parseScreenshotItems(
          rawText: '群收款，你需支付，可在手机上查看',
          config: visionCfg,
          categories: kDefaultCategories,
          referenceNow: now,
          imageBytes: dummyImg,
          hotfix: hotfix,
        );
        expect(capturedSystemPrompt, contains('园区科技餐饮主体请忽略押金行并归入餐饮'));
        expect(capturedSystemPrompt, contains('押金'));
        expect(vlmMultiRes.usedAi, isTrue);
        expect(vlmMultiRes.usedVision, isTrue);
        expect(vlmMultiRes.items.length, 2);
        expect(vlmMultiRes.items[0].merchant, '公司食堂');
        expect(vlmMultiRes.items[0].suggestedCategoryId, 'food');
        expect(vlmMultiRes.items[0].amount, closeTo(18.5, 0.001));
        expect(vlmMultiRes.items[1].merchant, '楼下便利店');
        expect(vlmMultiRes.items[1].amount, closeTo(9.9, 0.001));

        // 2. VLM 显式返回 {"items": [], "reason": "均为待支付订单"}：尊重 0 笔结论并透出原因
        final zeroVlmHybrid = HybridPaymentParser(
          httpClient: MockClient((_) async {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': jsonEncode({
                          'items': <dynamic>[],
                          'reason': '屏幕仅含待支付群收款，尚无已付记录',
                        }),
                      },
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        );
        final zeroRes = await zeroVlmHybrid.parseScreenshotItems(
          rawText: '待付款 ¥39.00',
          config: visionCfg,
          categories: kDefaultCategories,
          referenceNow: now,
          imageBytes: dummyImg,
          hotfix: hotfix,
        );
        expect(zeroRes.usedAi, isTrue);
        expect(zeroRes.items, isEmpty);
        expect(zeroRes.emptyReason, contains('待支付群收款'));

        // 3. 兼容较弱模型忽略 items 包装直接输出平铺单笔 JSON，并验证 extraNoiseAmountWords 交叉核验生效
        final flatFallbackHybrid = HybridPaymentParser(
          httpClient: MockClient((_) async {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': jsonEncode({
                          'amount': 200.0,
                          'type': 'expense',
                          'merchant': '充电宝租借',
                          'paymentMethod': '微信支付',
                          'categoryId': 'other',
                          'transactionTime': null,
                          'note': '',
                        }),
                      },
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        );
        final flatRes = await flatFallbackHybrid.parseScreenshotItems(
          rawText: '支付成功\n街电充电宝\n实付款 ¥4.00\n押金 ¥200.00',
          config: visionCfg.copyWith(useVisionForScreenshot: false),
          categories: kDefaultCategories,
          referenceNow: now,
          hotfix: hotfix,
        );
        expect(flatRes.usedAi, isTrue);
        expect(flatRes.items.length, 1);
        expect(flatRes.items.first.amount, closeTo(4.0, 0.001));

        // 4. 命中热更新自定义非账单关键词时直接跳过且不调 AI
        var skippedAiCalls = 0;
        final skipHybrid = HybridPaymentParser(
          httpClient: MockClient((_) async {
            skippedAiCalls++;
            return http.Response('{}', 200);
          }),
        );
        final skipRes = await skipHybrid.parseScreenshotItems(
          rawText: '顺丰速运 纯物流进度页 已揽收 ¥12.00',
          config: visionCfg,
          categories: kDefaultCategories,
          referenceNow: now,
          imageBytes: dummyImg,
          hotfix: hotfix,
        );
        expect(skippedAiCalls, 0);
        expect(skipRes.items, isEmpty);
        expect(skipRes.emptyReason, isNotNull);

        // 5. ScreenshotDebugSample 自动脱敏手机号、长单号与身份证号
        final redacted = ScreenshotDebugSample.redactSensitiveText(
          '联系人 13812345678 订单号 4200002491202612141 身份证 44030119980101123X 金额 ¥17.12',
        );
        expect(redacted, isNot(contains('13812345678')));
        expect(redacted, isNot(contains('4200002491202612141')));
        expect(redacted, isNot(contains('44030119980101123X')));
        expect(redacted, contains('¥17.12'));
      },
    );
  });
}
