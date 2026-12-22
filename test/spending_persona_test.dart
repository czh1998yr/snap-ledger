import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/services/spending_persona_service.dart';
import 'package:snap_ledger/state/ledger_controller.dart';
import 'package:snap_ledger/ui/ink_theme.dart';
import 'package:snap_ledger/ui/stats_page.dart';

TransactionRecord _tx({
  required String id,
  required double amount,
  required String categoryId,
  required String categoryName,
  required String merchant,
  required DateTime createdAt,
}) {
  return TransactionRecord(
    id: id,
    amount: amount,
    type: TransactionType.expense,
    categoryId: categoryId,
    categoryName: categoryName,
    merchant: merchant,
    paymentMethod: '微信支付',
    note: '',
    source: TransactionSource.manual,
    rawText: '',
    createdAt: createdAt,
  );
}

void main() {
  group('SpendingPersonaService offline engine', () {
    final service = SpendingPersonaService();
    final month = DateTime(2026, 12);

    test('identifies moonlight archetype when over monthly budget', () {
      final txs = [
        _tx(
          id: 'm1',
          amount: 2100,
          categoryId: 'shopping',
          categoryName: '日用购物',
          merchant: '山姆会员商店',
          createdAt: DateTime(2026, 12, 3, 14, 0),
        ),
        _tx(
          id: 'm2',
          amount: 1500,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '海底捞',
          createdAt: DateTime(2026, 12, 5, 19, 0),
        ),
      ];
      final report = service.buildLocalPersona(
        month: month,
        monthTransactions: txs,
        netMonthExpense: 3600,
        monthIncome: 0,
        monthlyBudget: 3000,
      );
      expect(report.archetype, 'moonlight');
      expect(report.title, '月光破浪侠');
      expect(report.isAiGenerated, isFalse);
      expect(report.restraintScore, lessThan(30));
    });

    test('identifies coffee archetype when user logs >=3 coffee/tea orders', () {
      final txs = [
        _tx(
          id: 'c1',
          amount: 18.9,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '瑞幸咖啡',
          createdAt: DateTime(2026, 12, 1, 9, 10),
        ),
        _tx(
          id: 'c2',
          amount: 22.0,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '霸王茶姬',
          createdAt: DateTime(2026, 12, 2, 15, 0),
        ),
        _tx(
          id: 'c3',
          amount: 34.0,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '星巴克',
          createdAt: DateTime(2026, 12, 4, 10, 0),
        ),
      ];
      final report = service.buildLocalPersona(
        month: month,
        monthTransactions: txs,
        netMonthExpense: 74.9,
        monthIncome: 0,
        monthlyBudget: 3000,
      );
      expect(report.archetype, 'coffee');
      expect(report.title, '咖香续命仙');
    });

    test('identifies nightowl archetype when late-night ratio is high', () {
      final txs = [
        _tx(
          id: 'n1',
          amount: 45,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '深夜烧烤摊',
          createdAt: DateTime(2026, 12, 2, 23, 15),
        ),
        _tx(
          id: 'n2',
          amount: 68,
          categoryId: 'shopping',
          categoryName: '日用购物',
          merchant: '美团闪购',
          createdAt: DateTime(2026, 12, 4, 0, 30),
        ),
        _tx(
          id: 'n3',
          amount: 20,
          categoryId: 'transport',
          categoryName: '交通出行',
          merchant: '滴滴出行',
          createdAt: DateTime(2026, 12, 5, 13, 0),
        ),
      ];
      final report = service.buildLocalPersona(
        month: month,
        monthTransactions: txs,
        netMonthExpense: 133,
        monthIncome: 0,
        monthlyBudget: 3000,
      );
      expect(report.archetype, 'nightowl');
      expect(report.title, '踏月夜行客');
    });
  });

  group('SpendingPersonaService AI generation & StatsPage UI', () {
    testWidgets(
      'generates AI persona (with HTTP 400 fallback), caches per month, and opens detail sheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var attempts = 0;
        final mockClient = MockClient((request) async {
          attempts++;
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          if (payload.containsKey('response_format')) {
            return http.Response('response_format not supported', 400);
          }
          final aiJson = jsonEncode({
            'title': '瑞幸名誉股东',
            'subtitle': '理性中带点咖啡因的打工侠',
            'archetype': 'coffee',
            'tagline': '钱包可以克制，但早八那杯生椰拿铁绝不能少。',
            'tags': ['#早C续命', '#瑞幸铁粉', '#克制派打工人'],
            'portraitStory': '本月你以极高的自律控制住了总开销，唯独对瑞幸咖啡情有独钟，是典型的情绪补给型消费人格。',
            'advice': '顺手办一张瑞幸周卡，下月再省一杯钱。',
            'restraintScore': 84,
            'foodieScore': 72,
            'indulgenceScore': 45,
            'rhythmScore': 88,
          });
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '<think>思考中</think>\n```json\n$aiJson\n```',
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final store = InMemoryKeyValueStore();
        final repo = LedgerRepository(store: store);
        final controller = LedgerController(
          repository: repo,
          personaService: SpendingPersonaService(httpClient: mockClient),
        );
        await controller.initialize();
        await controller.saveAiConfig(
          const AiParserConfig(
            enabled: true,
            baseUrl: 'https://ai.example.test/v1',
            apiKey: 'sk-persona-test',
            model: 'deepseek-chat',
            monthlyBudget: 3000,
          ),
        );
        final now = DateTime.now();
        await controller.addOrUpdateTransaction(
          _tx(
            id: 'p1',
            amount: 18.9,
            categoryId: 'food',
            categoryName: '餐饮美食',
            merchant: '瑞幸咖啡',
            createdAt: now,
          ),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              scaffoldBackgroundColor: InkPalette.paperTop,
            ),
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) => StatsPage(controller: controller),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('本月消费画像'), findsOneWidget);
        expect(find.text('AI 生成画像'), findsOneWidget);

        // 点击触发 AI 生成画像
        await tester.tap(find.text('AI 生成画像'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(attempts, 2); // 首次 400 自动降级无 response_format 重试成功
        expect(find.text('AI 消费人物画像'), findsOneWidget);
        expect(find.text('瑞幸名誉股东'), findsOneWidget);
        expect(find.text('#早C续命'), findsOneWidget);

        // 验证持久化缓存已落盘
        final cached = await repo.loadPersonaPortraits();
        expect(cached.values.first.title, '瑞幸名誉股东');
        expect(cached.values.first.isAiGenerated, isTrue);

        // 点击「展卷详情」弹出完整水墨人物签底栏弹层
        await tester.tap(find.text('展卷详情 ›'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('人物素描'), findsOneWidget);
        expect(find.text('海先生下月锦囊'), findsOneWidget);
        expect(find.text('复制人物签'), findsOneWidget);
        Navigator.of(tester.element(find.text('人物素描'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // 切到「年度」视角，验证跨月汇总与年度 AI 画像独立缓存
        final earlierMonth = DateTime(now.year, now.month == 1 ? 2 : 1, 15, 18, 0);
        await controller.addOrUpdateTransaction(
          _tx(
            id: 'p_year_other_month',
            amount: 500.0,
            categoryId: 'shopping',
            categoryName: '日用购物',
            merchant: '山姆会员商店',
            createdAt: earlierMonth,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.text('年度'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('${now.year}年度消费画像'), findsOneWidget);
        expect(find.text('${now.year}年总支出'), findsOneWidget);
        expect(controller.yearExpenseFor(now.year), closeTo(518.90, 0.01));
        expect(find.text('¥518.90'), findsWidgets);
      },
    );
  });
}
