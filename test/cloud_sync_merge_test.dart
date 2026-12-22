import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/cloud_sync_service.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/state/ledger_controller.dart';

void main() {
  group('CloudSyncService.mergePayloads (WebDAV)', () {
    test('merges local and remote transactions and respects newer updates & tombstones', () {
      final t1 = DateTime.utc(2026, 12, 6, 10, 0);
      final t2 = DateTime.utc(2026, 12, 6, 11, 0);
      final t3 = DateTime.utc(2026, 12, 6, 12, 0);

      final localTxs = [
        TransactionRecord(
          id: 'tx_shared',
          amount: 28.5,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '瑞幸咖啡（本地修改版）',
          paymentMethod: '微信支付',
          note: '生椰拿铁',
          source: TransactionSource.screenshot,
          rawText: '',
          createdAt: t1,
          updatedAt: t3,
        ),
        TransactionRecord(
          id: 'tx_local_only',
          amount: 15.0,
          type: TransactionType.expense,
          categoryId: 'transport',
          categoryName: '交通出行',
          merchant: '地铁',
          paymentMethod: 'Apple Pay',
          note: '',
          source: TransactionSource.applePay,
          rawText: '',
          createdAt: t2,
          updatedAt: t2,
        ),
      ];

      final remoteJson = <String, dynamic>{
        'transactions': [
          {
            'id': 'tx_shared',
            'amount': 28.5,
            'type': 'expense',
            'categoryId': 'other',
            'categoryName': '其他支出',
            'merchant': '瑞幸咖啡（旧版）',
            'paymentMethod': '微信支付',
            'note': '',
            'source': 'screenshot',
            'rawText': '',
            'createdAt': t1.toIso8601String(),
            'updatedAt': t1.toIso8601String(),
          },
          {
            'id': 'tx_remote_only',
            'amount': 99.0,
            'type': 'expense',
            'categoryId': 'shopping',
            'categoryName': '日用购物',
            'merchant': '京东超市',
            'paymentMethod': '支付宝',
            'note': '',
            'source': 'notification',
            'rawText': '',
            'createdAt': t3.toIso8601String(),
            'updatedAt': t3.toIso8601String(),
          },
          {
            'id': 'tx_deleted_on_local',
            'amount': 50.0,
            'type': 'expense',
            'categoryId': 'other',
            'categoryName': '其他支出',
            'merchant': '已删除项',
            'paymentMethod': '微信支付',
            'note': '',
            'source': 'manual',
            'rawText': '',
            'createdAt': t1.toIso8601String(),
            'updatedAt': t1.toIso8601String(),
          },
        ],
        'deletedIds': ['tx_deleted_on_remote'],
        'monthlyBudget': 4500.0,
        'budgetUpdatedAt': t3.toIso8601String(),
      };

      final merged = CloudSyncService.mergePayloads(
        localTransactions: localTxs,
        localMeta: SyncMetadata(
          deletedIds: const ['tx_deleted_on_local'],
          budgetUpdatedAt: t1,
        ),
        localCategories: kDefaultCategories,
        localMonthlyBudget: 3000.0,
        remoteJson: remoteJson,
      );

      expect(merged.transactions.length, 3);
      expect(
        merged.transactions.any((t) => t.id == 'tx_deleted_on_local'),
        isFalse,
      );
      final shared =
          merged.transactions.firstWhere((t) => t.id == 'tx_shared');
      expect(shared.merchant, '瑞幸咖啡（本地修改版）');
      expect(shared.categoryId, 'food');
      expect(merged.monthlyBudget, 4500.0);
      expect(
        merged.deletedIds,
        containsAll(['tx_deleted_on_local', 'tx_deleted_on_remote']),
      );
    });

    test(
      'rapid consecutive deletes during in-flight sync and clearAllTransactions leave WebDAV completely empty',
      () async {
        Map<String, dynamic>? remoteBody;
        var putCount = 0;
        final firstPutGate = Completer<void>();

        final mockClient = MockClient((req) async {
          if (req.method == 'GET') {
            if (remoteBody == null) {
              return http.Response('Not Found', 404);
            }
            return http.Response.bytes(
              utf8.encode(jsonEncode(remoteBody)),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (req.method == 'MKCOL') {
            return http.Response('Created', 201);
          }
          if (req.method == 'PUT') {
            putCount++;
            if (putCount == 1 && !firstPutGate.isCompleted) {
              await firstPutGate.future;
            }
            remoteBody =
                jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
            return http.Response('Created', 201);
          }
          return http.Response('OK', 200);
        });

        final controller = LedgerController(
          repository: LedgerRepository(store: InMemoryKeyValueStore()),
          cloudSyncService: CloudSyncService(httpClient: mockClient),
        );
        addTearDown(controller.dispose);

        await controller.initialize();
        await controller.saveCloudConfig(
          const CloudSyncConfig(
            enabled: true,
            webdavUrl: 'https://example.com/dav/',
            username: 'demo',
            password: 'secret',
            remoteDir: 'HaiLedger',
            autoSync: true,
          ),
        );
        await controller.seedDemoData();
        expect(controller.allTransactions.length, 5);

        // 先启动一次同步，卡在第一次 PUT 上，模拟慢网络期间用户连续删完所有记录
        final firstSync = controller.syncWithCloud();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final ids = controller.allTransactions.map((t) => t.id).toList();
        for (final id in ids) {
          await controller.deleteTransaction(id);
        }
        firstPutGate.complete();
        await firstSync;
        // 等待 follow-up sync 完成
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(controller.allTransactions, isEmpty);
        expect(remoteBody, isNotNull);
        expect((remoteBody!['transactions'] as List<dynamic>), isEmpty);

        // 再测试 clearAllTransactions 也能一键清空本地与远端
        await controller.seedDemoData();
        await controller.syncWithCloud();
        expect((remoteBody!['transactions'] as List<dynamic>).length, 5);

        await controller.clearAllTransactions(syncCloud: true);
        expect(controller.allTransactions, isEmpty);
        expect((remoteBody!['transactions'] as List<dynamic>), isEmpty);
      },
    );

    test('exportTransferConfigToken and importTransferConfigToken round-trip AI and WebDAV configs',
        () async {
      final src = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      addTearDown(src.dispose);
      await src.initialize();
      await src.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'custom',
          baseUrl: 'https://router.example.com/v1',
          apiKey: 'sk-roundtrip-123',
          model: 'deepseek-chat',
          timeoutSeconds: 8,
        ),
      );
      await src.saveCloudConfig(
        const CloudSyncConfig(
          enabled: false,
          webdavUrl: 'https://example.com/dav/',
          username: 'demo_user',
          password: 'demo_password',
          remoteDir: 'HaiLedger',
          autoSync: true,
        ),
      );

      final token = src.exportTransferConfigToken();
      expect(token, startsWith('HAILEDGER_CFG_V1:'));

      final dst = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      addTearDown(dst.dispose);
      await dst.initialize();

      final msg = await dst.importTransferConfigToken('  $token\n');
      expect(msg, contains('AI（deepseek-chat）'));
      expect(msg, contains('WebDAV'));
      expect(dst.aiConfig.enabled, isTrue);
      expect(dst.aiConfig.autoUseAi, isFalse);
      expect(dst.aiConfig.baseUrl, 'https://router.example.com/v1');
      expect(dst.aiConfig.apiKey, 'sk-roundtrip-123');
      expect(dst.cloudConfig.webdavUrl, 'https://example.com/dav/');
      expect(dst.cloudConfig.username, 'demo_user');
      expect(dst.cloudConfig.password, 'demo_password');
    });

    test('ParserHotfixConfig WebDAV upload/fetch and redacted debug sample archive',
        () async {
      final remoteFiles = <String, String>{};
      final mockClient = MockClient((req) async {
        final path = req.url.path;
        if (req.method == 'MKCOL') {
          return http.Response('Created', 201);
        }
        if (req.method == 'GET') {
          final body = remoteFiles[path];
          if (body == null) return http.Response('Not Found', 404);
          return http.Response.bytes(
            utf8.encode(body),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'PUT') {
          remoteFiles[path] = utf8.decode(req.bodyBytes);
          return http.Response('Created', 201);
        }
        return http.Response('OK', 200);
      });

      const cfg = CloudSyncConfig(
        enabled: true,
        webdavUrl: 'https://example.com/dav/',
        username: 'demo',
        password: 'secret',
        remoteDir: 'HaiLedger',
      );
      final service = CloudSyncService(httpClient: mockClient);

      // 1. 远端尚无 parser_hotfix.json 时返回 null（不抛异常）
      expect(await service.fetchParserHotfix(cfg), isNull);

      // 2. 推送后可完整拉取 round-trip
      final hotfix = ParserHotfixConfig(
        version: 2,
        updatedAt: DateTime.utc(2026, 12, 14, 6, 0),
        preferVlmMultiItem: true,
        aiPromptAppend: '忽略押金行',
        extraNoiseAmountWords: const ['押金'],
        extraNonTransactionKeywords: const ['物流进度'],
        merchantAliases: const {'测试商户全称': '测试简名'},
        categoryOverrides: const {'测试简名': 'food'},
      );
      await service.uploadParserHotfix(cfg, hotfix);
      final fetched = await service.fetchParserHotfix(cfg);
      expect(fetched, isNotNull);
      expect(fetched!.version, 2);
      expect(fetched.aiPromptAppend, '忽略押金行');
      expect(fetched.merchantAliases['测试商户全称'], '测试简名');
      expect(fetched.categoryOverrides['测试简名'], 'food');

      // 3. 归档截屏诊断样本自动脱敏（绝不上传手机号或长订单号）
      final sample = ScreenshotDebugSample(
        capturedAt: DateTime.utc(2026, 12, 14, 6, 1),
        source: 'ios_screenshot',
        ocrText: '收件人 13900139000 单号 202612140001234567 实付 ¥28.80',
        itemCount: 1,
        usedAi: true,
        diagnostic: '视觉 · 1.2s',
        parsedSummary: '支出 28.80 · 瑞幸咖啡',
      );
      final fileName = await service.uploadDebugSample(
        cfg,
        sample,
        userNote: '请检查 13900139000',
      );
      expect(fileName, startsWith('case_'));
      final uploadedEntry = remoteFiles.entries
          .firstWhere((e) => e.key.contains('/debug_cases/$fileName'));
      expect(uploadedEntry.value, isNot(contains('13900139000')));
      expect(uploadedEntry.value, isNot(contains('202612140001234567')));
      expect(uploadedEntry.value, contains('28.80'));
    });
  });
}
