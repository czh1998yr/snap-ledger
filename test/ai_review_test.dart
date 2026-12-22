import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/ai_payment_parser.dart';
import 'package:snap_ledger/services/bill_csv_importer.dart';
import 'package:snap_ledger/services/chinese_ledger_lexicon.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/services/local_payment_parser.dart';
import 'package:snap_ledger/services/platform_store_io.dart';
import 'package:snap_ledger/services/transaction_deduplicator.dart';
import 'package:snap_ledger/state/ledger_controller.dart';

TransactionRecord _tx({
  required String id,
  required DateTime createdAt,
  required String merchant,
  required String categoryId,
  required String categoryName,
  double amount = 38.0,
  String paymentMethod = '微信支付',
  String rawText = '',
  String note = '',
}) {
  return TransactionRecord(
    id: id,
    amount: amount,
    type: TransactionType.expense,
    categoryId: categoryId,
    categoryName: categoryName,
    merchant: merchant,
    paymentMethod: paymentMethod,
    note: note,
    source: rawText.isEmpty
        ? TransactionSource.manual
        : TransactionSource.screenshot,
    rawText: rawText,
    createdAt: createdAt,
  );
}

void main() {
  test(
    'aiReviewCandidates filters by month, year, customRange, all without 15-item truncation',
    () async {
      final store = InMemoryKeyValueStore();
      final repo = LedgerRepository(store: store);
      final controller = LedgerController(repository: repo);
      await controller.initialize();

      // 创建 22 笔跨年、跨月账单（远超旧版 15 笔单页限制）
      final seeded = <TransactionRecord>[
        for (var i = 1; i <= 18; i++)
          _tx(
            id: 'tx_2026_12_$i',
            createdAt: DateTime(2026, 12, i, 12, 0),
            merchant: '淘宝订单$i',
            categoryId: 'other',
            categoryName: '其他支出',
            amount: 10.0 + i,
            rawText: i <= 10 ? '支付宝 淘宝订单$i -${10 + i}.00' : '',
          ),
        _tx(
          id: 'tx_2026_11_food',
          createdAt: DateTime(2026, 11, 20, 18, 30),
          merchant: '瑞幸咖啡',
          categoryId: 'food',
          categoryName: '餐饮美食',
          amount: 18.0,
          rawText: '微信支付 瑞幸咖啡 -18.00',
        ),
        _tx(
          id: 'tx_2026_11_other',
          createdAt: DateTime(2026, 11, 10, 9, 15),
          merchant: '日常消费',
          categoryId: 'other',
          categoryName: '其他支出',
          amount: 55.0,
        ),
        _tx(
          id: 'tx_2025_06_jd',
          createdAt: DateTime(2025, 6, 18, 20, 0),
          merchant: '京东商城',
          categoryId: 'shopping',
          categoryName: '日用购物',
          amount: 299.0,
          rawText: '京东商城 -299.00',
        ),
        _tx(
          id: 'tx_2025_05_food',
          createdAt: DateTime(2025, 5, 1, 12, 0),
          merchant: '海底捞',
          categoryId: 'food',
          categoryName: '餐饮美食',
          amount: 188.0,
        ),
      ];
      await controller.addTransactionsBatch(seeded);

      // 1. 按月（2026 年 12 月）：全部 18 笔待整理均应返回，不截断为 15 笔
      final decPending = controller.aiReviewCandidates(
        periodMode: AiReviewPeriodMode.month,
        anchorMonth: DateTime(2026, 12),
        filterMode: AiReviewFilterMode.pendingOnly,
      );
      expect(decPending.length, 18);

      // 2. 按月 + 仅含原始摘录（2026 年 12 月有 10 笔）
      final decRaw = controller.aiReviewCandidates(
        periodMode: AiReviewPeriodMode.month,
        anchorMonth: DateTime(2026, 12),
        filterMode: AiReviewFilterMode.withRawText,
      );
      expect(decRaw.length, 10);

      // 3. 按月（2026 年 11 月）：pendingOnly=1, allInScope=2
      expect(
        controller
            .aiReviewCandidates(
              periodMode: AiReviewPeriodMode.month,
              anchorMonth: DateTime(2026, 11),
              filterMode: AiReviewFilterMode.pendingOnly,
            )
            .length,
        1,
      );
      expect(
        controller
            .aiReviewCandidates(
              periodMode: AiReviewPeriodMode.month,
              anchorMonth: DateTime(2026, 11),
              filterMode: AiReviewFilterMode.allInScope,
            )
            .length,
        2,
      );

      // 4. 按年（2025 年）：pendingOnly=1 (京东多品类平台), allInScope=2
      final y2025Pending = controller.aiReviewCandidates(
        periodMode: AiReviewPeriodMode.year,
        anchorYear: 2025,
        filterMode: AiReviewFilterMode.pendingOnly,
      );
      expect(y2025Pending.map((e) => e.id).toList(), ['tx_2025_06_jd']);
      expect(
        controller
            .aiReviewCandidates(
              periodMode: AiReviewPeriodMode.year,
              anchorYear: 2025,
              filterMode: AiReviewFilterMode.allInScope,
            )
            .length,
        2,
      );

      // 5. 自定义日期区间（2026-11-15 ~ 2026-12-03）：11/20 + 12/1..12/3 = 4 笔
      final customList = controller.aiReviewCandidates(
        periodMode: AiReviewPeriodMode.customRange,
        customStart: DateTime(2026, 11, 15),
        customEnd: DateTime(2026, 12, 3),
        filterMode: AiReviewFilterMode.allInScope,
      );
      expect(customList.length, 4);

      // 6. 全部账单（pendingOnly = 18 + 1 + 1 = 20 笔，验证无 15 笔上限）
      expect(controller.aiRefineCandidates.length, 20);
      expect(controller.availableTransactionYears, containsAll([2026, 2025]));
    },
  );

  test(
    'reviewTransactionsWithAi supports non-rawText bills, cancellation, and single-item revert',
    () async {
      var callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final userPrompt =
            ((body['messages'] as List).last as Map<String, dynamic>)['content']
                as String;
        if (userPrompt.contains('淘宝猫粮')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'amount': 89.0,
                      'type': 'expense',
                      'merchant': '淘宝·猫粮',
                      'paymentMethod': '支付宝花呗',
                      'categoryId': 'shopping',
                      'transactionTime': null,
                      'note': '宠物粮食',
                    }),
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
                'message': {
                  'content': jsonEncode({
                    'amount': 32.0,
                    'type': 'expense',
                    'merchant': '美团外卖',
                    'paymentMethod': '微信支付',
                    'categoryId': 'food',
                    'transactionTime': null,
                    'note': '午餐',
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final store = InMemoryKeyValueStore();
      final repo = LedgerRepository(store: store);
      final controller = LedgerController(
        repository: repo,
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-review',
          model: 'deepseek-chat',
        ),
      );

      final t1 = _tx(
        id: 'tx_r1',
        createdAt: DateTime(2026, 12, 5, 10, 0),
        merchant: '淘宝猫粮',
        categoryId: 'other',
        categoryName: '其他支出',
        amount: 89.0,
        paymentMethod: '其他支付',
        rawText: '', // 无原始摘录也应支持按结构化明细复核
      );
      final t2 = _tx(
        id: 'tx_r2',
        createdAt: DateTime(2026, 12, 4, 12, 0),
        merchant: '美团外卖',
        categoryId: 'other',
        categoryName: '其他支出',
        amount: 32.0,
        rawText: '微信支付 美团外卖 -32.00',
      );
      final t3 = _tx(
        id: 'tx_r3',
        createdAt: DateTime(2026, 12, 3, 12, 0),
        merchant: '日常消费',
        categoryId: 'other',
        categoryName: '其他支出',
        amount: 20.0,
      );
      await controller.addTransactionsBatch([t1, t2, t3]);

      // 模拟单笔串行模式下在第 2 笔完成后请求停止，验证第 3 笔不被处理且前 2 笔保存生效
      var processedCallbacks = 0;
      final summary = await controller.reviewTransactionsWithAi(
        targets: [t1, t2, t3],
        batchSize: 1,
        shouldCancel: () => callCount >= 2,
        onProgress: (cur, total, tx, last) {
          processedCallbacks++;
        },
      );

      expect(summary.totalSelected, 3);
      expect(summary.processed, 2);
      expect(summary.updated, 2);
      expect(summary.cancelled, isTrue);
      expect(processedCallbacks, greaterThanOrEqualTo(2));

      final updatedT1 =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_r1');
      expect(updatedT1.categoryId, 'shopping');
      expect(updatedT1.merchant, '淘宝·猫粮');
      expect(updatedT1.paymentMethod, '支付宝花呗');
      expect(updatedT1.amount, 89.0);
      expect(updatedT1.createdAt, DateTime(2026, 12, 5, 10, 0));

      // 单笔撤销恢复原状
      await controller.revertReviewedTransaction(summary.results.first.before);
      final revertedT1 =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_r1');
      expect(revertedT1.categoryId, 'other');
      expect(revertedT1.merchant, '淘宝猫粮');
      expect(revertedT1.paymentMethod, '其他支付');
    },
  );

  test(
    'HybridPaymentParser emits multi-stage progress callbacks including compat retry',
    () async {
      var attempts = 0;
      final mockClient = MockClient((request) async {
        attempts++;
        if (attempts == 1) {
          return http.Response('{"error":{"message":"response_format unsupported"}}', 400);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'amount': 42.5,
                    'type': 'expense',
                    'merchant': '星巴克',
                    'paymentMethod': '微信支付',
                    'categoryId': 'food',
                    'transactionTime': null,
                    'note': '拿铁',
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final parser = HybridPaymentParser(httpClient: mockClient);
      final stages = <AiParseStage>[];
      final result = await parser.parse(
        rawText: '微信支付\n星巴克\n¥42.50',
        config: const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-stage',
          model: 'deepseek-chat',
        ),
        categories: kDefaultCategories,
        forceAi: true,
        onStage: stages.add,
      );

      expect(result.usedAi, isTrue);
      expect(result.merchant, '星巴克');
      expect(stages.any((s) => s.stepIndex == 0), isTrue);
      expect(stages.any((s) => s.stepIndex == 1 && s.detail.contains('兼容模式重试')), isTrue);
      expect(stages.any((s) => s.stepIndex == 2), isTrue);
      expect(stages.last.isCompleted, isTrue);
    },
  );

  test(
    'reviewTransactionsWithAi packs 16 bills per batch with reasoning_effort=none and 0ms lexicon fast-pass',
    () async {
      var callCount = 0;
      String? seenReasoningEffort;
      final mockClient = MockClient((request) async {
        callCount++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        seenReasoningEffort = body['reasoning_effort']?.toString();
        final userPrompt =
            ((body['messages'] as List).last as Map<String, dynamic>)['content']
                as String;
        final idMatches = RegExp(r'"id":"(tx_amb_\d+)"').allMatches(userPrompt);
        final items = [
          for (final m in idMatches)
            {
              'id': m.group(1),
              'categoryId': 'shopping',
              'merchant': '已校准商户_${m.group(1)}',
              'paymentMethod': '微信支付',
              'note': '批量校准',
            },
        ];
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({'items': items}),
                },
              },
            ],
          })),
          200,
        );
      });

      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-batch',
          model: 'deepseek-flash',
        ),
      );

      final targets = <TransactionRecord>[
        _tx(
          id: 'tx_lex_coffee',
          createdAt: DateTime(2026, 12, 8, 9, 0),
          merchant: '扫二维码付款-给瑞幸咖啡',
          categoryId: 'other',
          categoryName: '其他支出',
          amount: 19.9,
        ),
        _tx(
          id: 'tx_lex_travel',
          createdAt: DateTime(2026, 12, 8, 10, 0),
          merchant: '桂林旅游 小玲',
          categoryId: 'other',
          categoryName: '其他支出',
          amount: 300.0,
        ),
        for (var i = 1; i <= 16; i++)
          _tx(
            id: 'tx_amb_$i',
            createdAt: DateTime(2026, 12, 8, 11, i),
            merchant: '神秘商户_$i',
            categoryId: 'other',
            categoryName: '其他支出',
            amount: 10.0 + i,
          ),
      ];
      await controller.addTransactionsBatch(targets);

      final summary = await controller.reviewTransactionsWithAi(
        targets: targets,
        useLocalFastPass: true,
        batchSize: 16,
        concurrency: 3,
      );

      expect(callCount, 1);
      expect(seenReasoningEffort, 'none');
      expect(summary.totalSelected, 18);
      expect(summary.processed, 18);
      expect(summary.updated, 18);
      expect(summary.failed, 0);
      expect(summary.cancelled, isFalse);

      final coffee =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_lex_coffee');
      expect(coffee.categoryId, 'food');
      expect(coffee.merchant, '瑞幸咖啡');

      final travel =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_lex_travel');
      expect(travel.categoryId, 'entertainment');

      final amb1 =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_amb_1');
      expect(amb1.categoryId, 'shopping');
      expect(amb1.merchant, '已校准商户_tx_amb_1');
    },
  );

  test(
    'reviewTransactionsWithAi cancels immediately via cancelSignal without waiting for slow HTTP',
    () async {
      final neverResolves = Completer<http.Response>();
      final mockClient = MockClient((_) => neverResolves.future);
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-cancel',
          model: 'deepseek-flash',
        ),
      );

      final t1 = _tx(
        id: 'tx_slow_1',
        createdAt: DateTime(2026, 12, 8, 12, 0),
        merchant: '慢接口商户1',
        categoryId: 'other',
        categoryName: '其他支出',
      );
      final t2 = _tx(
        id: 'tx_slow_2',
        createdAt: DateTime(2026, 12, 8, 12, 1),
        merchant: '慢接口商户2',
        categoryId: 'other',
        categoryName: '其他支出',
      );
      final t3 = _tx(
        id: 'tx_slow_3',
        createdAt: DateTime(2026, 12, 8, 12, 2),
        merchant: '慢接口商户3',
        categoryId: 'other',
        categoryName: '其他支出',
      );
      await controller.addTransactionsBatch([t1, t2, t3]);

      var flag = false;
      final cancelCompleter = Completer<void>();
      Timer(const Duration(milliseconds: 35), () {
        flag = true;
        cancelCompleter.complete();
      });

      final sw = Stopwatch()..start();
      final summary = await controller.reviewTransactionsWithAi(
        targets: [t1, t2, t3],
        shouldCancel: () => flag,
        cancelSignal: cancelCompleter.future,
      );
      sw.stop();

      expect(summary.cancelled, isTrue);
      expect(sw.elapsedMilliseconds, lessThan(500));
    },
  );

  test(
    'ChineseLedgerLexicon longest-keyword matching, neutral transfer cues, and pending filter accuracy',
    () {
      const parser = LocalPaymentParser();

      final jdHealth = parser.parse(
        '微信支付 京东健康 购药 ¥68.00',
        categories: kDefaultCategories,
      );
      expect(jdHealth.suggestedCategoryId, 'medical');

      final mtHotel = parser.parse(
        '支付宝 美团酒店 预订 ¥380.00',
        categories: kDefaultCategories,
      );
      expect(mtHotel.suggestedCategoryId, 'entertainment');

      final travel = parser.parse(
        '微信支付 桂林旅游 小玲 ¥300.00',
        categories: kDefaultCategories,
      );
      expect(travel.suggestedCategoryId, 'entertainment');

      final bankAlias = parser.parse(
        '招行信用卡 瑞幸咖啡 ¥19.90',
        categories: kDefaultCategories,
      );
      expect(bankAlias.suggestedCategoryId, 'food');
      expect(bankAlias.paymentMethod, '招商银行');

      expect(ChineseLedgerLexicon.isNeutralTransferText('零钱提现'), isTrue);
      expect(ChineseLedgerLexicon.isNeutralTransferText('信用卡还款'), isTrue);
      expect(ChineseLedgerLexicon.isNeutralTransferText('转入零钱通'), isTrue);
      expect(ChineseLedgerLexicon.isNeutralTransferText('美团外卖'), isFalse);

      // 已明确归类为退款/收款的微信转账不应再被误判进「待整理」
      final transferIncome = TransactionRecord(
        id: 'tx_wx_transfer_in',
        amount: 1.0,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '微信转账',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '微信转账 +1.00',
        createdAt: DateTime(2026, 12, 8, 0, 18),
      );
      expect(
        LedgerController.isPendingAiReviewTransaction(transferIncome),
        isFalse,
      );
    },
  );

  test(
    'TransactionDeduplicator multi-tier dedup, orderId isolation, and LedgerController.mergeDuplicateGroups',
    () async {
      final store = InMemoryKeyValueStore();
      final repo = LedgerRepository(store: store);
      final controller = LedgerController(
        repository: repo,
      );
      await controller.initialize();

      final tCsv = TransactionRecord(
        id: 'dup_csv_1',
        amount: 28.0,
        type: TransactionType.expense,
        categoryId: 'other',
        categoryName: '其他支出',
        merchant: '深圳市示例小吃店餐饮店',
        paymentMethod: '微信支付',
        note: '订单尾号9012',
        source: TransactionSource.csvImport,
        rawText: '微信账单导出 交易单号 420000123456789012345678',
        createdAt: DateTime(2026, 12, 8, 12, 0),
      );
      final tShot = TransactionRecord(
        id: 'dup_shot_1',
        amount: 28.0,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '示例小吃店',
        paymentMethod: '浦发银行',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '浦发银行 示例小吃店 -28.00',
        createdAt: DateTime(2026, 12, 8, 14, 30),
      );
      // 品牌工商壳映射：上海寻梦信息科技 vs 拼多多（2 小时内同金额）
      final tPddShell = TransactionRecord(
        id: 'dup_pdd_shell',
        amount: 59.9,
        type: TransactionType.expense,
        categoryId: 'shopping',
        categoryName: '日用购物',
        merchant: '上海寻梦信息技术有限公司',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '',
        createdAt: DateTime(2026, 12, 8, 18, 0),
      );
      final tPddShort = TransactionRecord(
        id: 'dup_pdd_short',
        amount: 59.9,
        type: TransactionType.expense,
        categoryId: 'shopping',
        categoryName: '日用购物',
        merchant: '拼多多',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '',
        createdAt: DateTime(2026, 12, 8, 18, 45),
      );
      // 反误杀保护：同分钟两笔不同 28 位官方单号的 1 元微信转账绝不合并
      final tUnique1 = TransactionRecord(
        id: 'uniq_transfer_1',
        amount: 1.0,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '微信转账',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '微信账单 交易单号 4200001111111111111111111111',
        createdAt: DateTime(2026, 12, 8, 0, 18, 10),
      );
      final tUnique2 = TransactionRecord(
        id: 'uniq_transfer_2',
        amount: 1.0,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '微信转账',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '微信账单 交易单号 4200002222222222222222222222',
        createdAt: DateTime(2026, 12, 8, 0, 18, 35),
      );

      await controller.addTransactionsBatch([
        tCsv,
        tShot,
        tPddShell,
        tPddShort,
        tUnique1,
        tUnique2,
      ]);

      final groups = controller.findDuplicateGroups();
      expect(groups.length, 2);
      // 确认不同单号的两笔微信转账不在任何重复分组中
      final allGroupedIds = groups
          .expand((g) => [g.keeper.id, ...g.duplicates.map((d) => d.id)])
          .toSet();
      expect(allGroupedIds.contains('uniq_transfer_1'), isFalse);
      expect(allGroupedIds.contains('uniq_transfer_2'), isFalse);

      // 确认跨渠道合并后保留最丰富的字段（餐饮美食 + 浦发银行 + 官方单号 + 附注）
      final rcGroup = groups.firstWhere(
        (g) => g.keeper.id == 'dup_csv_1' || g.keeper.id == 'dup_shot_1',
      );
      expect(rcGroup.mergedKeeper.categoryId, 'food');
      expect(rcGroup.mergedKeeper.paymentMethod, '浦发银行');
      expect(
        TransactionDeduplicator.extractOrderIds(rcGroup.mergedKeeper.rawText),
        contains('420000123456789012345678'),
      );
      expect(rcGroup.mergedKeeper.note, '订单尾号9012');

      final mergedRes = await controller.mergeDuplicateGroups(groups);
      expect(mergedRes.groupsMerged, 2);
      expect(mergedRes.removedCount, 2);
      expect(controller.allTransactions.length, 4);
      expect(controller.findDuplicateGroups(), isEmpty);

      // 被移除的重复副本必须写入 deletedIds 墓碑，防止 WebDAV 同步回流
      final removedIds =
          groups.expand((g) => g.duplicates.map((d) => d.id)).toList();
      final meta = await repo.loadSyncMeta();
      expect(meta.deletedIds, containsAll(removedIds));
    },
  );

  test(
    'reviewTransactionsWithAi surfaces AI high-probability duplicates without auto-deleting and enforces distinct-orderId guard',
    () async {
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final sysPrompt =
            ((body['messages'] as List).first as Map<String, dynamic>)['content']
                as String;
        if (sysPrompt.contains('重复交易鉴别器')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'duplicates': [
                        {
                          'idA': 'tx_ai_dup_csv',
                          'idB': 'tx_ai_dup_sms',
                          'confidence': 'high',
                          'reason': '微信账单与银行扣款为同笔午餐',
                        },
                        {
                          // 故意模拟 AI 误报两笔不同官方单号的转账，验证引擎铁律拦截
                          'idA': 'tx_ai_uniq_1',
                          'idB': 'tx_ai_uniq_2',
                          'confidence': 'high',
                          'reason': '误报测试',
                        },
                      ],
                    }),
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
                'message': {
                  'content': jsonEncode({
                    'amount': 36.0,
                    'type': 'expense',
                    'merchant': '老乡鸡',
                    'paymentMethod': '微信支付',
                    'categoryId': 'food',
                    'transactionTime': null,
                    'note': '午餐',
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-ai-dup',
          model: 'deepseek-flash',
        ),
      );

      final csvTx = TransactionRecord(
        id: 'tx_ai_dup_csv',
        amount: 36.0,
        type: TransactionType.expense,
        categoryId: 'other',
        categoryName: '其他支出',
        merchant: '神秘餐饮门店',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '微信账单 神秘餐饮门店 -36.00',
        createdAt: DateTime(2026, 12, 8, 12, 8),
      );
      final smsTx = TransactionRecord(
        id: 'tx_ai_dup_sms',
        amount: 36.0,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '财付通特约商户',
        paymentMethod: '浦发银行',
        note: '尾号8888',
        source: TransactionSource.notification,
        rawText: '浦发银行扣款 36.00元 财付通特约商户',
        createdAt: DateTime(2026, 12, 8, 12, 35),
      );
      final uniq1 = TransactionRecord(
        id: 'tx_ai_uniq_1',
        amount: 12.0,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '便利店A',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '交易单号 4200001000000000000000000001',
        createdAt: DateTime(2026, 12, 8, 12, 10),
      );
      final uniq2 = TransactionRecord(
        id: 'tx_ai_uniq_2',
        amount: 12.0,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '便利店B',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '交易单号 4200002000000000000000000002',
        createdAt: DateTime(2026, 12, 8, 12, 12),
      );
      await controller.addTransactionsBatch([csvTx, smsTx, uniq1, uniq2]);

      final summary = await controller.reviewTransactionsWithAi(
        targets: [csvTx],
        duplicateScanScope: [csvTx, smsTx, uniq1, uniq2],
      );

      // 绝不静默删单：4 笔账单此时必须仍全部存在，等待用户确认
      expect(controller.allTransactions.length, 4);
      expect(summary.detectedDuplicates.length, 1);
      final group = summary.detectedDuplicates.first;
      expect(group.reason, contains('AI 判定：'));
      expect(
        {group.keeper.id, ...group.duplicates.map((e) => e.id)},
        {'tx_ai_dup_csv', 'tx_ai_dup_sms'},
      );
    },
  );

  test(
    'PlatformKeyValueStore handles concurrent batch AI review file writes without .tmp rename races',
    () async {
      final tmpDir = await Directory.systemTemp.createTemp('hai_ledger_race_');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final store = PlatformKeyValueStore(overrideDirectoryPath: tmpDir.path);
      // 1. 直接并发触发 24 次同文件写盘，验证零 PathNotFoundException 且无残留 .tmp 文件
      await Future.wait([
        for (var i = 0; i < 24; i++)
          store.writeFile('transactions.json', '{"seq":$i}'),
      ]);
      final rawAfter = await store.readFile('transactions.json');
      expect(rawAfter, '{"seq":23}');
      final leftoverTmps = tmpDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftoverTmps, isEmpty);

      // 2. 端到端：48 笔账单分 3 批 × 3 并发 worker 写入真实文件系统
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final userPrompt =
            ((body['messages'] as List).last as Map<String, dynamic>)['content']
                as String;
        final idMatches = RegExp(r'"id":"(tx_conc_\d+)"').allMatches(userPrompt);
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'items': [
                      for (final m in idMatches)
                        {
                          'id': m.group(1),
                          'categoryId': 'shopping',
                          'merchant': '并发展示_${m.group(1)}',
                          'paymentMethod': '微信支付',
                          'note': '',
                        },
                    ],
                  }),
                },
              },
            ],
          })),
          200,
        );
      });

      final repo = LedgerRepository(store: store);
      final controller = LedgerController(
        repository: repo,
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-race',
          model: 'deepseek-flash',
        ),
      );

      final targets = [
        for (var i = 1; i <= 48; i++)
          _tx(
            id: 'tx_conc_$i',
            createdAt: DateTime(2026, 12, 1, 8, 0).add(Duration(minutes: i * 5)),
            merchant: '未知消费_$i',
            categoryId: 'other',
            categoryName: '其他支出',
            amount: 10.0 + i,
          ),
      ];
      await controller.addTransactionsBatch(targets);

      final summary = await controller.reviewTransactionsWithAi(
        targets: targets,
        batchSize: 16,
        concurrency: 3,
      );
      expect(summary.failed, 0);
      expect(summary.updated, 48);
      final reloaded = await repo.loadTransactions();
      expect(reloaded.length, 48);
      expect(reloaded.every((e) => e.categoryId == 'shopping'), isTrue);
    },
  );

  test(
    'Group-chat AA split receives from distinct payers (e.g. 徐乾峻_Arda vs 黄艺_Hister) are NEVER flagged or merged as duplicates',
    () {
      const sharedChatOcr =
          '微信群聊 AA 聚餐\n徐乾峻_Arda 转账 +21.00 已收款\n黄艺_Hister 转账 +21.00 已收款';
      final aa1 = TransactionRecord(
        id: 'aa_payer_1',
        amount: 21.0,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '徐乾峻_Arda',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: sharedChatOcr,
        createdAt: DateTime(2026, 12, 7, 19, 14),
      );
      final aa2 = TransactionRecord(
        id: 'aa_payer_2',
        amount: 21.0,
        type: TransactionType.income,
        categoryId: 'refund',
        categoryName: '退款/收款',
        merchant: '黄艺_Hister',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: sharedChatOcr,
        createdAt: DateTime(2026, 12, 7, 19, 14),
      );
      // 两个无关具体品牌（不同来源同日同金额）也不应被送检判重
      final brand1 = TransactionRecord(
        id: 'brand_luckin',
        amount: 19.9,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.csvImport,
        rawText: '',
        createdAt: DateTime(2026, 12, 7, 9, 0),
      );
      final brand2 = TransactionRecord(
        id: 'brand_mixue',
        amount: 19.9,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '蜜雪冰城',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.screenshot,
        rawText: '',
        createdAt: DateTime(2026, 12, 7, 14, 0),
      );

      final records = [aa1, aa2, brand1, brand2];
      // 1. 规则层不应把它们标为重复，也不应送入 AI 候选对
      expect(TransactionDeduplicator.findDuplicateGroups(records), isEmpty);
      expect(
        TransactionDeduplicator.findAmbiguousDuplicatePairs(records),
        isEmpty,
      );

      // 2. 即使 AI 强行误报，引擎硬隔离也必须拦截
      final guarded = TransactionDeduplicator.findDuplicateGroups(
        records,
        extraVerifiedPairs: const [
          DuplicateVerdictPair(
            idA: 'aa_payer_1',
            idB: 'aa_payer_2',
            reason: 'AI 判定：同一截图同笔转账双记',
            highConfidence: true,
          ),
          DuplicateVerdictPair(
            idA: 'brand_luckin',
            idB: 'brand_mixue',
            reason: 'AI 误报',
            highConfidence: true,
          ),
        ],
      );
      expect(guarded, isEmpty);
    },
  );

  test(
    'merchantRules never learns other, ignores legacy other in lexicon/fast-track, and CSV importer respects payment preference',
    () async {
      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      await controller.initialize();

      // 1. 保存「其他支出」账单绝不应写入 merchantRules 污染熟客记忆
      await controller.addOrUpdateTransaction(
        _tx(
          id: 'tx_other_no_learn',
          createdAt: DateTime(2026, 12, 8, 10, 0),
          merchant: '老王杂货铺',
          categoryId: 'other',
          categoryName: '其他支出',
          amount: 15.0,
        ),
      );
      expect(controller.merchantRules.containsKey('老王杂货铺'), isFalse);

      // 2. 即使旧数据里残留 {'瑞幸咖啡': 'other'}，本地词库仍优先命中 food，且不误触发快车道跳过 AI
      const local = LocalPaymentParser();
      final parsedCoffee = local.parse(
        '微信支付 瑞幸咖啡 ¥19.90',
        categories: kDefaultCategories,
        merchantRules: const {'瑞幸咖啡': 'other'},
      );
      expect(parsedCoffee.suggestedCategoryId, 'food');

      var aiCalled = false;
      final mockClient = MockClient((request) async {
        aiCalled = true;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'amount': 88.0,
                    'type': 'expense',
                    'merchant': '神秘新店',
                    'paymentMethod': '微信支付',
                    'categoryId': 'entertainment',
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
      final hybrid = HybridPaymentParser(httpClient: mockClient);
      final fastTrackRes = await hybrid.parse(
        rawText: '微信支付 神秘新店 ¥88.00',
        config: const AiParserConfig(
          enabled: true,
          autoUseAi: true,
          aiFastTrack: true,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-other-guard',
          model: 'deepseek-flash',
        ),
        categories: kDefaultCategories,
        merchantRules: const {'神秘新店': 'other'},
      );
      expect(aiCalled, isTrue);
      expect(fastTrackRes.usedAi, isTrue);
      expect(fastTrackRes.suggestedCategoryId, 'entertainment');

      // 3. BillCsvImporter 遵守 preferAccountPaymentMethod 账户优先 vs 通道优先口径
      const importer = BillCsvImporter();
      const wechatCsv =
          '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注\n'
          '2026-12-08 12:15:00,商户消费,瑞幸咖啡,拿铁,支出,¥19.90,浦发银行(0000),支付成功,420000888877776666555544,M1,\n';
      final accountPref = importer.parseCsv(
        csvContent: wechatCsv,
        existingTransactions: const [],
        categories: kDefaultCategories,
        preferAccountPaymentMethod: true,
        merchantRules: const {'瑞幸咖啡': 'other'},
      );
      expect(accountPref.items.single.paymentMethod, '浦发银行');
      expect(accountPref.items.single.categoryId, 'food');

      final channelPref = importer.parseCsv(
        csvContent: wechatCsv,
        existingTransactions: const [],
        categories: kDefaultCategories,
        preferAccountPaymentMethod: false,
      );
      expect(channelPref.items.single.paymentMethod, '微信支付');
    },
  );

  test(
    'reviewTransactionsWithAi stamps aiReviewed on confirmed e-commerce bills so pending queue clears to zero',
    () async {
      final mockClient = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'amount': 5.2,
                    'type': 'expense',
                    'merchant': '拼多多',
                    'paymentMethod': '微信支付',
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

      final repo = LedgerRepository(store: InMemoryKeyValueStore());
      final controller = LedgerController(
        repository: repo,
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-reviewed',
          model: 'deepseek-flash',
        ),
      );

      final pddTx = _tx(
        id: 'tx_pdd_reviewed',
        createdAt: DateTime(2026, 12, 3, 20, 55),
        merchant: '拼多多',
        categoryId: 'shopping',
        categoryName: '日用购物',
        amount: 5.2,
        note: '来自拼多多',
        rawText: '微信支付 拼多多 -5.20',
      );
      await controller.addTransactionsBatch([pddTx]);

      // 复核前：综合电商账单在「待整理」队列中
      expect(controller.aiRefineCandidates.length, 1);

      final summary = await controller.reviewTransactionsWithAi(
        targets: [pddTx],
      );
      expect(summary.processed, 1);
      expect(summary.unchanged, 1);

      // 复核确认后：自动打标 aiReviewed=true 并从「待整理」清零，且持久化后保留
      final saved =
          controller.allTransactions.firstWhere((e) => e.id == 'tx_pdd_reviewed');
      expect(saved.aiReviewed, isTrue);
      expect(controller.aiRefineCandidates, isEmpty);

      final reloaded = await repo.loadTransactions();
      expect(reloaded.single.aiReviewed, isTrue);
    },
  );
}
