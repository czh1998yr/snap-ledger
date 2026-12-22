import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_ledger/models/diagnostic_log.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/cloud_sync_service.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/services/local_payment_parser.dart';
import 'package:snap_ledger/state/ledger_controller.dart';
import 'package:snap_ledger/ui/diagnostic_logs_page.dart';

void main() {
  group('DiagnosticLogEntry redaction & JSONL', () {
    test('redacts API keys, tokens, passwords, image data, phone and order IDs', () {
      const raw =
          'Authorization: Bearer sk-live_abcdef1234567890 password=mySecret99 '
          '手机 13812345678 单号 4500000000000000000000000001 '
          'img=data:image/jpeg;base64,/9j/4AAQSkZJRg==';
      final cleaned = DiagnosticLogEntry.sanitizeText(raw);
      expect(cleaned, isNot(contains('sk-live_abcdef1234567890')));
      expect(cleaned, isNot(contains('mySecret99')));
      expect(cleaned, isNot(contains('13812345678')));
      expect(cleaned, isNot(contains('4500000000000000000000000001')));
      expect(cleaned, isNot(contains('/9j/4AAQSkZJRg')));
      expect(cleaned, contains('[KEY_REDACTED]'));
      expect(cleaned, contains('[REDACTED]'));
      expect(cleaned, contains('[PHONE_REDACTED]'));
      expect(cleaned, contains('[NUM_REDACTED]'));
      expect(cleaned, contains('[IMAGE_DATA_REDACTED]'));

      final cleanMeta = DiagnosticLogEntry.sanitizeMeta({
        'apiKey': 'sk-should-drop',
        'webdavPassword': 'secret',
        'model': 'deepseek-flash',
        'host': 'ai.phicotek.com',
      });
      expect(cleanMeta.containsKey('apiKey'), isFalse);
      expect(cleanMeta.containsKey('webdavPassword'), isFalse);
      expect(cleanMeta['model'], 'deepseek-flash');
      expect(cleanMeta['host'], 'ai.phicotek.com');
    });

    test('parses valid JSONL lines and skips malformed lines safely', () {
      final raw = [
        '{"ts":"2026-12-14T10:44:02.100Z","runId":"scr_1","source":"ios_screenshot","level":"info","stage":"intent_start","message":"进入截屏识别记账","elapsedMs":2,"memMb":48.5,"meta":{"appState":"background"}}',
        'not valid json line',
        '{"ts":"2026-12-14T10:44:03.200Z","runId":"scr_1","source":"ios_screenshot","level":"info","stage":"ocr_done","message":"OCR 完成","elapsedMs":1102,"memMb":112.4}',
      ].join('\n');

      final entries = DiagnosticLogEntry.parseJsonl(raw);
      expect(entries.length, 2);
      expect(entries[0].runId, 'scr_1');
      expect(entries[0].memMb, 48.5);
      expect(entries[0].meta['appState'], 'background');
      expect(entries[1].stage, 'ocr_done');
      expect(entries[1].elapsedMs, 1102);
    });
  });

  group('DiagnosticRunSession grouping & freeze detection', () {
    test('flags unfinished iOS intent runs older than 25s as interrupted', () {
      final base = DateTime(2026, 12, 14, 18, 44, 0);
      final entries = [
        // Interrupted run: stopped right at ocr_start (e.g. Jetsam kill)
        DiagnosticLogEntry(
          timestamp: base,
          runId: 'scr_stuck',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'intent_start',
          message: '进入截屏识别记账',
          elapsedMs: 1,
          memMb: 62.0,
        ),
        DiagnosticLogEntry(
          timestamp: base.add(const Duration(milliseconds: 450)),
          runId: 'scr_stuck',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'ocr_start',
          message: '开始 Vision OCR',
          elapsedMs: 450,
          memMb: 148.5,
        ),
        // Completed run
        DiagnosticLogEntry(
          timestamp: base.add(const Duration(seconds: 40)),
          runId: 'scr_ok',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'intent_start',
          message: '进入截屏识别记账',
          elapsedMs: 1,
          memMb: 50.0,
        ),
        DiagnosticLogEntry(
          timestamp: base.add(const Duration(seconds: 42)),
          runId: 'scr_ok',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'intent_done',
          message: '已记账：居家水电 ¥100.00',
          elapsedMs: 2000,
          memMb: 78.2,
        ),
        // Lifecycle singleton event should never be flagged interrupted
        DiagnosticLogEntry(
          timestamp: base.add(const Duration(seconds: 10)),
          runId: 'app_lifecycle',
          source: 'ios_app',
          level: DiagnosticLogLevel.info,
          stage: 'app_launch',
          message: '主 App 前台启动',
          memMb: 41.0,
        ),
      ];

      final sessions = DiagnosticRunSession.groupEntries(
        entries,
        now: base.add(const Duration(minutes: 2)),
      );
      expect(sessions.length, 3);

      final stuck = sessions.firstWhere((s) => s.runId == 'scr_stuck');
      expect(stuck.status, DiagnosticRunStatus.interrupted);
      expect(stuck.peakMemMb, 148.5);
      expect(stuck.suspectHint, contains('ocr_start'));
      expect(stuck.suspectHint, contains('148.5 MB'));

      final ok = sessions.firstWhere((s) => s.runId == 'scr_ok');
      expect(ok.status, DiagnosticRunStatus.completed);
      expect(ok.suspectHint, isNull);

      final lifecycle = sessions.firstWhere((s) => s.runId == 'app_lifecycle');
      expect(lifecycle.status, DiagnosticRunStatus.event);

      final report = DiagnosticRunSession.formatPlainTextReport(
        sessions: sessions,
        runtimeInfo: const {'appVersion': '1.0.0', 'buildNumber': '135'},
      );
      expect(report, contains('疑似卡死/强杀'));
      expect(report, contains('ocr_start'));
      expect(report, contains('buildNumber=135'));
    });
  });

  group('LedgerRepository diagnostic log persistence', () {
    test('appends, caps to maxDiagnosticLogEntries, and clears cleanly', () async {
      final repo = LedgerRepository(store: InMemoryKeyValueStore());
      for (var i = 0; i < 6; i++) {
        await repo.appendDiagnosticLog(
          DiagnosticLogEntry(
            timestamp: DateTime(2026, 12, 14, 18, 0, i),
            runId: 'run_$i',
            source: 'ios_screenshot',
            level: DiagnosticLogLevel.info,
            stage: 'intent_done',
            message: '步骤 $i',
          ),
        );
      }
      final loaded = await repo.loadDiagnosticLogs();
      expect(loaded.length, 6);
      expect(loaded.last.runId, 'run_5');

      await repo.clearDiagnosticLogs();
      expect(await repo.loadDiagnosticLogs(), isEmpty);
    });
  });

  group('WeChat smart utility bill regression (智慧水电管家)', () {
    test('parses 智慧水电管家 -100.00 into housing (居家水电) with 浦发银行', () {
      const billText = '''
全部账单
智慧水电管家
-100.00
当前状态 支付成功
支付时间 2026年12月14日 18:34:31
商品 充值表具
商户全称 安徽新天中研仪表有限公司
收单机构 上海汇付支付有限公司
支付方式 浦发银行储蓄卡(0000)
交易单号 4500000000000000000000000001
商户单号 02000000000000000000001
账单服务
对订单有疑惑 发起群收款
在此商户的交易 申请电子凭证
本服务由财付通提供
''';
      final parsed = LocalPaymentParser().parse(
        billText,
        categories: kDefaultCategories,
        referenceNow: DateTime(2026, 12, 14, 18, 45),
      );
      expect(parsed.amount, 100.0);
      expect(parsed.type, TransactionType.expense);
      expect(parsed.merchant, '智慧水电管家');
      expect(parsed.paymentMethod, '浦发银行');
      expect(parsed.suggestedCategoryId, 'housing');
      expect(parsed.transactionTime?.year, 2026);
      expect(parsed.transactionTime?.month, 12);
      expect(parsed.transactionTime?.day, 14);
      expect(parsed.transactionTime?.hour, 18);
      expect(parsed.transactionTime?.minute, 34);
    });
  });

  testWidgets('DiagnosticLogsPage renders interrupted run, filters, copies, and clears', (
    tester,
  ) async {
    String? copiedClipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map?)?['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final store = InMemoryKeyValueStore();
    final base = DateTime.now().subtract(const Duration(minutes: 5));
    await store.writeFile(
      LedgerRepository.diagnosticLogsFileName,
      DiagnosticLogEntry.encodeJsonl([
        DiagnosticLogEntry(
          timestamp: base,
          runId: 'scr_crash_demo',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'intent_start',
          message: '进入截屏识别记账（状态=background）',
          elapsedMs: 1,
          memMb: 55.2,
        ),
        DiagnosticLogEntry(
          timestamp: base.add(const Duration(milliseconds: 900)),
          runId: 'scr_crash_demo',
          source: 'ios_screenshot',
          level: DiagnosticLogLevel.info,
          stage: 'prompt_disambig_enter',
          message: '弹出用途选择框（10 项 · 智慧水电管家 ¥100.00）',
          elapsedMs: 900,
          memMb: 92.4,
        ),
      ]),
    );

    final controller = LedgerController(
      repository: LedgerRepository(store: store),
    );
    await controller.initialize();

    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DiagnosticLogsPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('运行诊断日志'), findsOneWidget);
    expect(find.textContaining('发现 1 次异常或疑似中断'), findsOneWidget);
    expect(find.text('疑似卡死/强杀'), findsOneWidget);
    expect(find.textContaining('prompt_disambig_enter'), findsWidgets);

    await tester.tap(find.text('复制全部诊断日志'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(copiedClipboard, isNotNull);
    expect(copiedClipboard, contains('scr_crash_demo'));
    expect(copiedClipboard, contains('prompt_disambig_enter'));

    await tester.tap(find.byTooltip('清空日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(find.text('暂无运行诊断日志'), findsOneWidget);

    controller.dispose();
  });

  test('WebDAV sync writes hai_ledger_diagnostics.log alongside hai_ledger_sync.json', () async {
    final putBodies = <String, String>{};
    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET') {
        return http.Response('', 404);
      }
      if (request.method == 'PUT') {
        putBodies[path] = utf8.decode(request.bodyBytes);
        return http.Response('', 201);
      }
      if (request.method == 'MKCOL') {
        return http.Response('', 201);
      }
      return http.Response('', 200);
    });

    final store = InMemoryKeyValueStore();
    final repo = LedgerRepository(store: store);
    await repo.saveCloudConfig(
      const CloudSyncConfig(
        enabled: true,
        webdavUrl: 'https://dav.example.com/',
        username: 'hai',
        password: 'pwd',
        remoteDir: 'HaiLedger',
        autoSync: false,
      ),
    );
    await repo.appendDiagnosticLog(
      DiagnosticLogEntry(
        timestamp: DateTime(2026, 12, 14, 19, 30),
        runId: 'scr_webdav_test',
        source: 'ios_screenshot',
        level: DiagnosticLogLevel.info,
        stage: 'prompt_disambig_enter',
        message: '弹出用途选择框（10 项）',
        elapsedMs: 620,
        memMb: 78.5,
      ),
    );

    final controller = LedgerController(
      repository: repo,
      cloudSyncService: CloudSyncService(httpClient: mockClient),
    );
    await controller.initialize();
    await controller.syncWithCloud(silent: false);

    expect(putBodies.keys, contains('/HaiLedger/hai_ledger_sync.json'));
    expect(putBodies.keys, contains('/HaiLedger/hai_ledger_diagnostics.log'));
    expect(
      putBodies['/HaiLedger/hai_ledger_diagnostics.log'],
      contains('scr_webdav_test'),
    );
    expect(
      putBodies['/HaiLedger/hai_ledger_diagnostics.log'],
      contains('prompt_disambig_enter'),
    );

    final manualMsg = await controller.uploadDiagnosticLogReport();
    expect(manualMsg, contains('HaiLedger/hai_ledger_diagnostics.log'));

    controller.dispose();
  });
}
