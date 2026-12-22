import 'package:flutter_test/flutter_test.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/ai_bill_assistant_service.dart';
import 'package:snap_ledger/services/bill_csv_importer.dart';
import 'package:snap_ledger/services/cloud_sync_service.dart';
import 'package:snap_ledger/services/ios_guide_bridge.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/services/local_payment_parser.dart';
import 'package:snap_ledger/services/transaction_deduplicator.dart';
import 'package:snap_ledger/state/ledger_controller.dart';

void main() {
  group('TransactionDeduplicator', () {
    final existing = [
      TransactionRecord(
        id: 'tx_1',
        amount: 18.90,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡(科技园店)',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '交易单号: 4200002198202603151234567890',
        createdAt: DateTime(2026, 3, 15, 14, 22, 0),
      ),
    ];

    test('normalizes merchant keys by stripping branch parentheses', () {
      expect(
        TransactionDeduplicator.normalizeMerchantKey('瑞幸咖啡(科技园店)'),
        '瑞幸咖啡',
      );
      expect(
        TransactionDeduplicator.normalizeMerchantKey('星巴克（万象城店）'),
        '星巴克',
      );
    });

    test('detects duplicate by exact order ID', () {
      final dup = TransactionDeduplicator.findDuplicate(
        existing: existing,
        amount: 18.90,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 3, 15, 15, 0, 0),
        orderId: '4200002198202603151234567890',
      );
      expect(dup, isNotNull);
      expect(dup!.reason, '交易单号一致');
    });

    test('detects duplicate by same amount within 3-minute window', () {
      final dup = TransactionDeduplicator.findDuplicate(
        existing: existing,
        amount: 18.90,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 3, 15, 14, 24, 30),
      );
      expect(dup, isNotNull);
      expect(dup!.reason, '同金额且时间相近');

      final notDup = TransactionDeduplicator.findDuplicate(
        existing: existing,
        amount: 18.90,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 3, 15, 14, 30, 0),
      );
      expect(notDup, isNull);
    });
  });

  group('BillCsvImporter', () {
    const importer = BillCsvImporter();

    test('parses WeChat CSV, skips neutral rows, applies learning & dedup', () {
      final existing = [
        TransactionRecord(
          id: 'tx_existing',
          amount: 18.90,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '瑞幸咖啡',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.screenshot,
          rawText: '4200002198202603151234567890',
          createdAt: DateTime(2026, 3, 15, 14, 22, 8),
        ),
      ];

      const wechatCsv = '''
微信支付账单明细
----------------------微信支付账单明细列表--------------------
交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
2026-03-15 14:22:08,商户消费,瑞幸咖啡,生椰拿铁,支出,¥18.90,零钱通,支付成功,4200002198202603151234567890\t,M001,/
2026-03-15 18:10:00,商户消费,楼下小卖部(南山店),矿泉水,支出,¥6.00,零钱,支付成功,4200002198202603159999999999\t,M002,/
2026-03-15 19:00:00,零钱提现,零钱提现,提现,/,¥500.00,零钱,已到账,4200002198202603158888888888\t,M003,/
2026-03-15 20:00:00,商户退款,瑞幸咖啡,退款,收入,¥18.90,零钱,已全额退款,4200002198202603157777777777\t,M004,/
''';

      final preview = importer.parseCsv(
        csvContent: wechatCsv,
        existingTransactions: existing,
        categories: kDefaultCategories,
        merchantRules: const {'楼下小卖部': 'food'},
      );

      expect(preview.format, BillCsvSourceFormat.wechat);
      expect(preview.skippedNeutralCount, 1);
      expect(preview.duplicateCount, 1);
      expect(preview.items.length, 3);
      expect(preview.newCount, 2);

      final learned = preview.items.firstWhere((i) => i.merchant.contains('楼下小卖部'));
      expect(learned.categoryId, 'food');
      expect(learned.isDuplicate, isFalse);

      final dupItem = preview.items.firstWhere((i) => i.isDuplicate);
      expect(dupItem.selected, isFalse);
    });

    test('parses Alipay CSV, filters 不计收支 & 交易关闭, maps categories', () {
      const alipayCsv = '''
支付宝交易记录明细查询
------------------------------------------------------------------------------------
交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注
2026-03-16 09:05:12,交通出行,滴滴出行,didi@alipay.com,快车订单,支出,24.50,花呗,交易成功,2026031622001412345678901234,S01,
2026-03-16 10:00:00,投资理财,余额宝,yeb@alipay.com,转入余额宝,不计收支,1000.00,招商银行,交易成功,2026031622001412345678901235,S02,
2026-03-16 11:00:00,餐饮美食,星巴克,sb@alipay.com,未支付取消,支出,38.00,花呗,交易关闭,2026031622001412345678901236,S03,
''';

      final preview = importer.parseCsv(
        csvContent: alipayCsv,
        existingTransactions: const [],
        categories: kDefaultCategories,
      );

      expect(preview.format, BillCsvSourceFormat.alipay);
      expect(preview.skippedNeutralCount, 1);
      expect(preview.skippedClosedCount, 1);
      expect(preview.items.length, 1);
      expect(preview.items.first.merchant, '滴滴出行');
      expect(preview.items.first.amount, closeTo(24.50, 0.001));
      expect(preview.items.first.categoryId, 'transport');
      expect(preview.items.first.paymentMethod, '支付宝花呗');
    });

    test('parses WeChat Excel (.xlsx) TSV output and round-trips draft JSON',
        () {
      const wechatXlsxTsv = '''
【工作表：微信支付账单明细】
微信支付账单明细
起始时间：[2026-12-01 00:00:00] 终止时间：[2026-12-07 23:59:59]
----------------------微信支付账单明细列表--------------------
交易时间\t交易类型\t交易对方\t商品\t收/支\t金额(元)\t支付方式\t当前状态\t交易单号\t商户单号\t备注
2026-12-07 18:47:25\t扫二维码付款\t示例小吃店\t二维码收款\t支出\t¥143.00\t浦发银行储蓄卡(0000)\t支付成功\t10000000000000000000000000000001\t/\t/
2026-12-07 19:14:00\t群收款\t好友A\t聚餐AA\t收入\t¥21.00\t零钱\t已收款\t10001073012026120701993047999999\t/\t/
2026-12-07 20:00:00\t零钱提现\t零钱提现\t/\t/\t¥500.00\t零钱\t已到账\t10001073012026120701993047888888\t/\t/
''';

      final preview = importer.parseCsv(
        csvContent: wechatXlsxTsv,
        existingTransactions: const [],
        categories: kDefaultCategories,
      );

      expect(preview.format, BillCsvSourceFormat.wechat);
      expect(preview.skippedNeutralCount, 1);
      expect(preview.items.length, 2);

      final dinner =
          preview.items.firstWhere((i) => i.merchant == '示例小吃店');
      expect(dinner.amount, closeTo(143.0, 0.001));
      expect(dinner.type, TransactionType.expense);
      expect(dinner.paymentMethod, '浦发银行');
      expect(dinner.categoryId, 'food');

      final roundTripped = CsvImportDraftItem.fromJson(dinner.toJson());
      expect(roundTripped.merchant, dinner.merchant);
      expect(roundTripped.amount, closeTo(143.0, 0.001));
      expect(roundTripped.categoryId, 'food');
      expect(roundTripped.orderId, dinner.orderId);
    });

    test('persists, reloads, and deletes AI assistant sessions cleanly',
        () async {
      final sharedStore = InMemoryKeyValueStore();
      final ctrl1 = LedgerController(
        repository: LedgerRepository(store: sharedStore),
      );
      await ctrl1.initialize();

      final session = AssistantSession(
        id: 'sess_1',
        title: '12月微信账单整理',
        createdAt: DateTime(2026, 12, 7, 20, 0),
        updatedAt: DateTime(2026, 12, 7, 20, 5),
        modelOverride: 'deepseek-flash',
        thinkingEffort: AiThinkingEffort.low,
        showThinking: false,
        turns: [
          AiAssistantTurn(
            id: 'u_1',
            isUser: true,
            text: '识别账单',
            attachments: const [
              AssistantAttachment(
                id: 'att_1',
                fileName: '微信支付账单流水文件.xlsx',
                mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                textContent: '测试摘要',
                base64Image: 'SHOULD_NOT_PERSIST',
                sizeBytes: 12000,
              ),
            ],
          ),
          AiAssistantTurn(
            id: 'a_1',
            isUser: false,
            text: '已解析 **2 笔**账单。',
            reasoningText: '核对收支完毕',
            toolEvents: const ['表格引擎已解析「微信支付账单流水文件.xlsx」'],
          ),
        ],
      );

      await ctrl1.upsertAssistantSession(session);
      expect(ctrl1.assistantSessions.length, 1);
      ctrl1.dispose();

      // 重启控制器后应完整恢复会话历史，且大体积 Base64 不落盘
      final ctrl2 = LedgerController(
        repository: LedgerRepository(store: sharedStore),
      );
      await ctrl2.initialize();
      expect(ctrl2.assistantSessions.length, 1);
      final loaded = ctrl2.assistantSessions.first;
      expect(loaded.id, 'sess_1');
      expect(loaded.title, '12月微信账单整理');
      expect(loaded.showThinking, isFalse);
      expect(loaded.thinkingEffort, AiThinkingEffort.low);
      expect(loaded.turns.length, 2);
      expect(loaded.turns.first.attachments.first.base64Image, isNull);
      expect(loaded.turns.last.toolEvents.first, contains('表格引擎已解析'));

      await ctrl2.deleteAssistantSession('sess_1');
      expect(ctrl2.assistantSessions, isEmpty);
      ctrl2.dispose();
    });

    test('merges merchantRules across WebDAV sync snapshots', () {
      final merged = CloudSyncService.mergePayloads(
        localTransactions: const [],
        localMeta: SyncMetadata(
          merchantRulesUpdatedAt: DateTime(2026, 3, 16, 12, 0),
        ),
        localCategories: kDefaultCategories,
        localMonthlyBudget: 3000,
        localMerchantRules: const {'楼下小卖部': 'food', '公司食堂': 'food'},
        remoteJson: {
          'merchantRules': {'楼下小卖部': 'shopping', '社区药店': 'medical'},
          'merchantRulesUpdatedAt': '2026-03-15T12:00:00.000Z',
        },
      );

      expect(merged.merchantRules['楼下小卖部'], 'food');
      expect(merged.merchantRules['公司食堂'], 'food');
      expect(merged.merchantRules['社区药店'], 'medical');
    });
  });

  group('BillListParser, RecurringRules & RefundOffset', () {
    const parser = LocalPaymentParser();

    test('parses stacked WeChat/Alipay bill list screenshot into multiple items',
        () {
      const sample = '''
2026年3月
支出 ¥1250.00  收入 ¥300.00
瑞幸咖啡(科技园店)
3月15日 14:22
-18.90
滴滴出行
3月14日 21:30
-34.50
退款-优衣库官方旗舰店
3月14日 10:05
+199.00
''';
      final items = parser.parseBillList(
        sample,
        referenceNow: DateTime(2026, 12, 7, 9, 15),
      );

      expect(items.length, 3);
      expect(items[0].merchant, '瑞幸咖啡(科技园店)');
      expect(items[0].amount, closeTo(18.90, 0.001));
      expect(items[0].type, TransactionType.expense);
      expect(items[0].transactionTime, DateTime(2026, 3, 15, 14, 22));
      expect(items[1].merchant, '滴滴出行');
      expect(items[1].amount, closeTo(34.50, 0.001));
      expect(items[2].type, TransactionType.income);
      expect(items[2].amount, closeTo(199.00, 0.001));
    });

    test('applies due recurring rules idempotently and respects deletion tombstone',
        () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();

      final rule = RecurringRule(
        id: 'rent',
        name: '每月房租',
        amount: 2500.0,
        type: TransactionType.expense,
        categoryId: 'housing',
        paymentMethod: '招商银行',
        dayOfMonth: 5,
        createdAt: DateTime(2026, 1, 1),
      );
      await controller.upsertRecurringRule(rule);

      final countFirst = await controller.applyDueRecurringRules(
        now: DateTime(2026, 3, 10, 10, 0),
      );
      expect(countFirst, 1);
      expect(
        controller.allTransactions.any((t) => t.id == 'rec_rent_2026-03'),
        isTrue,
      );

      // 二次触发不会重复生成
      final countSecond = await controller.applyDueRecurringRules(
        now: DateTime(2026, 3, 12, 10, 0),
      );
      expect(countSecond, 0);

      // 删除当月周期记录后，同月再次触发不会复活
      await controller.deleteTransaction('rec_rent_2026-03');
      final countAfterDelete = await controller.applyDueRecurringRules(
        now: DateTime(2026, 3, 15, 10, 0),
      );
      expect(countAfterDelete, 0);
      controller.dispose();
    });

    test('offsets refund from monthly expense when toggle is enabled', () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();
      final now = DateTime.now();

      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'e1',
          amount: 200.0,
          type: TransactionType.expense,
          categoryId: 'shopping',
          categoryName: '日用购物',
          merchant: '优衣库',
          paymentMethod: '支付宝',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: now,
        ),
        TransactionRecord(
          id: 'r1',
          amount: 60.0,
          type: TransactionType.income,
          categoryId: 'refund',
          categoryName: '退款/收款',
          merchant: '退款-优衣库',
          paymentMethod: '支付宝',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: now,
        ),
        TransactionRecord(
          id: 's1',
          amount: 5000.0,
          type: TransactionType.income,
          categoryId: 'salary',
          categoryName: '工资收入',
          merchant: '公司发薪',
          paymentMethod: '招商银行',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: now,
        ),
      ]);

      // 默认开启退款冲抵：净支出 = 200 - 60 = 140，真实收入 = 5000
      expect(controller.offsetRefundFromExpense, isTrue);
      expect(controller.monthRefundTotal, closeTo(60.0, 0.001));
      expect(controller.monthExpense, closeTo(140.0, 0.001));
      expect(controller.monthIncome, closeTo(5000.0, 0.001));

      // 关闭退款冲抵：支出 = 200，收入 = 5060
      await controller.setOffsetRefundFromExpense(false);
      expect(controller.monthExpense, closeTo(200.0, 0.001));
      expect(controller.monthIncome, closeTo(5060.0, 0.001));
      controller.dispose();
    });

    test(
        'does NOT treat ordinary transfers/receipts under default refund/income category as refunds',
        () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();
      final now = DateTime.now();

      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'exp1',
          amount: 3022.43,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '日常消费汇总',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.csvImport,
          rawText: '',
          createdAt: now,
        ),
        // 普通微信转账收款（归入默认「退款/收款」分类，但不是退款）
        TransactionRecord(
          id: 'tr1',
          amount: 4900.0,
          type: TransactionType.income,
          categoryId: 'refund',
          categoryName: '退款/收款',
          merchant: '屋头婆娘',
          paymentMethod: '微信支付',
          note: '转账备注:微信转账',
          source: TransactionSource.csvImport,
          rawText: '微信支付账单 屋头婆娘 转账备注:微信转账 ¥4900.00',
          createdAt: now,
        ),
        // 含界面无关文案「暂不支持发起退款」的普通收款也不应被误判为退款
        TransactionRecord(
          id: 'tr2',
          amount: 200.0,
          type: TransactionType.income,
          categoryId: 'refund',
          categoryName: '退款/收款',
          merchant: '好友收款',
          paymentMethod: '微信支付',
          note: '收款',
          source: TransactionSource.screenshot,
          rawText: '已收款 ¥200.00 暂不支持发起退款',
          createdAt: now,
        ),
        // 真实退款（商户名不含退款，但 note 标明退款）
        TransactionRecord(
          id: 'rf1',
          amount: 8.75,
          type: TransactionType.income,
          categoryId: 'refund',
          categoryName: '退款/收款',
          merchant: '途虎养车',
          paymentMethod: '微信支付',
          note: '退款',
          source: TransactionSource.csvImport,
          rawText: '微信支付账单 途虎养车 途虎养车 ¥8.75',
          createdAt: now,
        ),
        // 真实退款（原始摘录含微信红包-退款）
        TransactionRecord(
          id: 'rf2',
          amount: 50.0,
          type: TransactionType.income,
          categoryId: 'refund',
          categoryName: '退款/收款',
          merchant: '微信红包退款',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.csvImport,
          rawText: '微信支付账单 微信红包-退款 / ¥50.00',
          createdAt: now,
        ),
        // 用户自定义纯退款分类（无「收款/转账」字样）
        TransactionRecord(
          id: 'rf3',
          amount: 11.25,
          type: TransactionType.income,
          categoryId: 'custom_refund',
          categoryName: '售后退款',
          merchant: '淘宝店铺',
          paymentMethod: '支付宝',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: now,
        ),
      ]);

      // 真实退款仅 8.75 + 50.0 + 11.25 = 70.00；普通转账/收款 5100.00 正常计入入账，绝不把支出冲成 0
      expect(controller.monthRefundTotal, closeTo(70.0, 0.001));
      expect(controller.monthExpense, closeTo(2952.43, 0.001));
      expect(controller.monthIncome, closeTo(5100.0, 0.001));
      expect(controller.yearRefundTotalFor(now.year), closeTo(70.0, 0.001));
      expect(controller.yearExpenseFor(now.year), closeTo(2952.43, 0.001));
      expect(controller.yearIncomeFor(now.year), closeTo(5100.0, 0.001));
      controller.dispose();
    });

    test('CSV refund row without refund word in product preserves refund tag in note',
        () {
      const wechatRefundCsv = '''
微信支付账单明细
----------------------微信支付账单明细列表--------------------
交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
2026-09-12 06:33:00,商户退款,途虎养车,机油保养套餐,收入,¥8.75,零钱,已全额退款,50300608522026091210753570481,M001,/
2026-09-16 04:50:00,微信转账,屋头婆娘,转账备注:微信转账,收入,¥4900.00,零钱,已收钱,10000500012026091600001,M002,/
''';
      const importer = BillCsvImporter();
      final preview = importer.parseCsv(
        csvContent: wechatRefundCsv,
        existingTransactions: const [],
        categories: kDefaultCategories,
        paymentMethods: kDefaultPaymentMethods,
      );
      expect(preview.items.length, 2);

      final refundRec = preview.items
          .firstWhere((e) => e.merchant == '途虎养车')
          .toRecord('r_csv');
      final transferRec = preview.items
          .firstWhere((e) => e.merchant == '屋头婆娘')
          .toRecord('t_csv');

      expect(refundRec.note, contains('退款'));
      expect(LedgerController.isRefundTransaction(refundRec), isTrue);
      expect(LedgerController.isRefundTransaction(transferRec), isFalse);
    });
  });
}
