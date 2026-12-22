import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_ledger/main.dart';
import 'package:snap_ledger/models/ledger_models.dart';
import 'package:snap_ledger/services/ai_bill_assistant_service.dart';
import 'package:snap_ledger/services/ai_payment_parser.dart';
import 'package:snap_ledger/services/bill_csv_importer.dart';
import 'package:snap_ledger/services/ios_guide_bridge.dart';
import 'package:snap_ledger/services/key_value_file_store.dart';
import 'package:snap_ledger/services/ledger_repository.dart';
import 'package:snap_ledger/state/ledger_controller.dart';
import 'package:snap_ledger/ui/add_edit_sheet.dart';
import 'package:snap_ledger/ui/ai_review_page.dart';
import 'package:snap_ledger/ui/bill_import_page.dart';
import 'package:snap_ledger/ui/duplicate_cleanup_page.dart';
import 'package:snap_ledger/ui/ink_theme.dart';
import 'package:snap_ledger/ui/settings_page.dart';
import 'package:snap_ledger/ui/settings_subpages.dart';

void main() {
  testWidgets(
      'SnapLedgerApp renders Tidal Ink UI, swipe-delete confirmation, toggle-gated WebDAV/AI forms, and redesigned sheets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(440, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(SnapLedgerApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(MrHaiSignatureWidget), findsWidgets);
    expect(find.text('记账本'), findsOneWidget);
    expect(find.text('流水'), findsOneWidget);
    expect(find.text('海图'), findsOneWidget);
    expect(find.text('器用'), findsOneWidget);
    expect(find.text('记'), findsOneWidget);

    await tester.tap(find.text('生成示例账单'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('瑞幸咖啡(科技园店)'), findsOneWidget);

    // 验证微信风格两段式左滑删除（左滑露「删除」-> 点击原地展开「确认删除」-> 点行内取消不删除）
    await tester.drag(
      find.text('瑞幸咖啡(科技园店)'),
      const Offset(-160, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('确认抹去这笔账单？'), findsNothing);

    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('确认删除'), findsOneWidget);
    expect(find.text('瑞幸咖啡(科技园店)'), findsOneWidget);

    // 点击行内收回删除按钮，记录不被删除
    await tester.tap(find.text('瑞幸咖啡(科技园店)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('确认删除'), findsNothing);
    expect(find.text('瑞幸咖啡(科技园店)'), findsOneWidget);

    // 切到海图验证水墨玉璧环形图
    await tester.tap(find.text('海图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('海图 · 消费总览'), findsOneWidget);
    expect(find.text('支出用途分布'), findsOneWidget);

    // 切到一级「器用」目录页（未开启 WebDAV 时不应显示重复的「立即双向归档」）
    await tester.tap(find.text('器用'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('WebDAV 云端同步'), findsOneWidget);
    expect(find.text('立即双向归档'), findsNothing);
    expect(find.text('AI 识文灵犀'), findsOneWidget);
    expect(find.text('消费用途分类'), findsOneWidget);
    expect(find.text('支付途径管理'), findsOneWidget);
    expect(find.text('熟客自动归类'), findsOneWidget);

    // 点进二级页：WebDAV 藏书阁，验证未开启时隐藏表单，开启后展开简洁表单且无多余预设
    await tester.tap(find.text('WebDAV 云端同步'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('当前仅保存在本机'), findsOneWidget);
    expect(find.text('服务器连接配置'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('服务器连接配置'), findsOneWidget);
    expect(find.text('WebDAV 地址'), findsOneWidget);
    expect(find.text('坚果云'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 点进二级页：AI 识文灵犀，验证未开启时隐藏表单，开启后展示 8 家供应商预设
    await tester.tap(find.text('AI 识文灵犀'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('当前使用内置离线中文规则引擎'), findsOneWidget);
    expect(find.text('选择模型供应商（预设）'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('选择模型供应商（预设）'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('智谱清言'), findsOneWidget);
    expect(find.text('豆包 · 火山方舟'), findsOneWidget);
    expect(find.text('AI 账单复核已升级为独立功能'), findsNothing);
    expect(find.text('识账规则热更新与样本反馈'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 点进二级页：消费用途分类，验证全新水墨底部新增弹层
    await tester.tap(find.text('消费用途分类'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('+ 新增'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('新增消费用途'), findsOneWidget);
    expect(find.text('挑选水墨图标'), findsOneWidget);
    expect(find.text('墨色印记'), findsOneWidget);
    expect(find.text('添入用途'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 点进二级页：支付途径管理
    await tester.ensureVisible(find.text('支付途径管理'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('支付途径管理'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('快捷添加常用渠道'), findsOneWidget);
    await tester.tap(find.text('+ 工商银行'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('工商银行'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 点进二级页：熟客自动归类，验证免弹窗直记阈值与跨渠道扣款口径切换
    await tester.ensureVisible(find.text('熟客自动归类'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('熟客自动归类'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('熟客免弹窗直记'), findsOneWidget);
    expect(find.text('跨渠道扣款口径'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 点进二级页：识账规则（留白分组列表 + 标题旁按需「?」说明抽屉 + 底部抽屉词汇开关）
    await tester.ensureVisible(find.text('识账规则'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('识账规则'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('教 AI 按你的习惯记账'), findsOneWidget);
    expect(find.text('长店名自动改简称'), findsOneWidget);
    expect(find.text('屏蔽干扰词（防误记）'), findsOneWidget);
    expect(find.text('识账规则是干嘛用的？'), findsNothing);
    await tester.tap(find.text('?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('识账规则是干嘛用的？'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.ensureVisible(find.text('不把这些金额算作消费'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('不把这些金额算作消费'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('押金'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('押金'), findsOneWidget);
    expect(controller.parserHotfix.extraNoiseAmountWords, contains('押金'));
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 回到顶部并点进二级页：iOS 快捷记账工坊，验证极简场景卡、通用协议与进阶自动化折叠展开
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 800));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('iOS 快捷记账工坊'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('iOS 快捷记账工坊'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('iOS 快捷记账工坊'), findsOneWidget);
    expect(find.text('最省心的三层记账组合'), findsOneWidget);
    expect(find.text('截屏识别记账'), findsWidgets);
    expect(find.text('一键导入「海先生截屏记账」'), findsOneWidget);

    final guideScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('安装即用 · 无需建指令'),
      240,
      scrollable: guideScrollable,
    );
    expect(find.text('安装即用 · 无需建指令'), findsOneWidget);

    // 向下滚动到跨包名通用协议卡片并展开验证
    await tester.scrollUntilVisible(
      find.text('跨包名通用协议（URL Scheme）'),
      240,
      scrollable: guideScrollable,
    );
    await tester.ensureVisible(find.text('跨包名通用协议（URL Scheme）'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('跨包名通用协议（URL Scheme）'), findsOneWidget);
    await tester.tap(find.text('跨包名通用协议（URL Scheme）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(
      find.text('复制 hailedger://ingest'),
      200,
      scrollable: guideScrollable,
    );
    expect(find.text('复制 hailedger://ingest'), findsOneWidget);

    // 进阶自动化默认展开，向下滚动直接验证标题与短信关键词复制按钮
    await tester.scrollUntilVisible(
      find.text('进阶自动化与自定义链接'),
      240,
      scrollable: guideScrollable,
    );
    expect(find.text('进阶自动化与自定义链接'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('复制关键词「元」'),
      240,
      scrollable: guideScrollable,
    );
    expect(find.text('复制关键词「元」'), findsOneWidget);
  });

  testWidgets(
      'BillImportPage renders clean AI Agent toolbar with show-thinking toggle, session history sheet, and no file-type overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    await controller.upsertAssistantSession(
      AssistantSession(
        id: 'sess_ui_test',
        title: '微信账单导出分析',
        createdAt: DateTime(2026, 12, 7, 20, 25),
        updatedAt: DateTime(2026, 12, 7, 20, 26),
        turns: [
          AiAssistantTurn(
            id: 'u_ui_1',
            isUser: true,
            text: '识别账单',
            attachments: const [
              AssistantAttachment(
                id: 'a_long',
                fileName:
                    '微信支付账单流水文件(20261201-20261207)_20261207202500_很长的文件名测试.xlsx',
                mimeType:
                    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                sizeBytes: 24576,
              ),
            ],
          ),
          AiAssistantTurn(
            id: 'a_ui_1',
            isUser: false,
            text: '已汇总本次账单，共支出 **¥143.00**。',
            reasoningText: '正在核对表头与商户名称。',
            toolEvents: const ['表格引擎已解析：共 1 笔'],
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: BillImportPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('AI 账单助手'), findsOneWidget);
    expect(find.textContaining('Excel / Word'), findsNothing);
    expect(find.text('显思考'), findsOneWidget);
    expect(find.text('查看 AI 思考过程'), findsOneWidget);
    expect(find.text('表格引擎已解析：共 1 笔'), findsOneWidget);
    expect(find.text('选图'), findsOneWidget);
    expect(find.text('传文件'), findsOneWidget);
    expect(find.text('粘文本'), findsOneWidget);

    // 切换显示思考开关：关闭后立即隐藏思考过程抽屉
    await tester.tap(find.text('显思考'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('隐思考'), findsOneWidget);
    expect(find.text('查看 AI 思考过程'), findsNothing);

    // 打开会话历史底部弹层并验证已有会话展示
    await tester.tap(find.byIcon(Icons.history_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('会话历史（1）'), findsOneWidget);
    expect(find.text('微信账单导出分析'), findsOneWidget);
    expect(find.text('新对话'), findsOneWidget);
  });

  testWidgets(
      'AddEditTransactionSheet displays InkAiLoadingBanner & InkAiSpinner during AI reparse and updates fields on completion',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final responseCompleter = Completer<http.Response>();
    final client = MockClient((_) => responseCompleter.future);
    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
      parser: HybridPaymentParser(httpClient: client),
    );
    await controller.initialize();
    await controller.saveAiConfig(
      const AiParserConfig(
        enabled: true,
        autoUseAi: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-flash',
      ),
    );
    addTearDown(controller.dispose);

    final existing = TransactionRecord(
      id: 'tx_edit_1',
      amount: 143.0,
      type: TransactionType.expense,
      categoryId: 'other',
      categoryName: '其他支出',
      merchant: '交易详情',
      paymentMethod: '其他支付',
      note: '',
      source: TransactionSource.screenshot,
      rawText: '扫二维码付款-给示例小吃店\n-143.00\n支付方式：浦发银行储蓄卡(0000)',
      createdAt: DateTime(2026, 12, 7, 18, 47),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: Scaffold(
          body: AddEditTransactionSheet(
            controller: controller,
            existing: existing,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('AI 重新识别'), findsOneWidget);
    await tester.tap(find.text('AI 重新识别'));
    await tester.pump(const Duration(milliseconds: 100));

    // AI 执行期间展示灵犀等待动画条、3 步过程胶囊与按钮微旋进度环
    expect(find.byType(InkAiLoadingBanner), findsOneWidget);
    expect(find.byType(InkAiSpinner), findsWidgets);
    expect(find.text('AI 正在深度重识原始账单'), findsOneWidget);
    expect(find.text('整理原文'), findsOneWidget);
    expect(find.text('模型推理'), findsOneWidget);
    expect(find.text('校准用途'), findsOneWidget);

    responseCompleter.complete(
      http.Response.bytes(
        utf8.encode(jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'amount': 143.0,
                  'type': 'expense',
                  'merchant': '示例小吃店',
                  'paymentMethod': '浦发银行',
                  'categoryId': 'food',
                  'transactionTime': '2026-12-07 18:47',
                  'note': '',
                }),
              },
            },
          ],
        })),
        200,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(InkAiLoadingBanner), findsNothing);
    expect(find.textContaining('AI 已重新识别：示例小吃店 · 浦发银行'), findsOneWidget);
  });

  testWidgets(
      'BillImportPage paginates large draft lists (8 rows initially + expand more) and opens context window quick sheet',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    final drafts = List.generate(
      25,
      (i) => CsvImportDraftItem(
        amount: 10.0 + i,
        type: TransactionType.expense,
        merchant: '分页测试商户_$i',
        paymentMethod: '浦发银行',
        categoryId: 'food',
        categoryName: '餐饮美食',
        occurredAt: DateTime(2026, 12, 7, 10, i % 59),
        note: '',
        orderId: 'ord_$i',
        rawLine: 'line_$i',
        isDuplicate: false,
        duplicateReason: '',
        selected: true,
      ),
    );

    await controller.upsertAssistantSession(
      AssistantSession(
        id: 'sess_paginate',
        title: '25 笔账单分页测试',
        createdAt: DateTime(2026, 12, 7, 12, 0),
        updatedAt: DateTime(2026, 12, 7, 12, 1),
        turns: [
          AiAssistantTurn(
            id: 'a_paginate_1',
            isUser: false,
            text: '已提取 25 笔账单。',
            draftItems: drafts,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: BillImportPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // 默认首屏仅挂载前 8 笔，不一次性挂载 25 张卡片
    expect(find.text('共 25 笔待核对（显示前 8 笔）'), findsOneWidget);
    expect(find.text('分页测试商户_0'), findsOneWidget);
    expect(find.text('分页测试商户_12'), findsNothing);

    // 滚动并点击“展开更多”后，加载后续批次（因单条气泡已挂载但底部在视口外，先 ensureVisible 再点击）
    final expandBtn = find.text('展开更多（还剩 17 笔）');
    await tester.ensureVisible(expandBtn);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(expandBtn);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('共 25 笔待核对（显示前 23 笔）'), findsOneWidget);
    expect(find.text('展开更多（还剩 2 笔）'), findsOneWidget);

    // 点击顶部副标题打开上下文窗口长度快速调整弹层
    await tester.tap(find.textContaining('上下文'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('模型上下文窗口长度'), findsOneWidget);
    expect(find.text('保存生效'), findsOneWidget);
  });

  testWidgets(
      'AiSettingsPage exposes context window length config with auto/manual preset chips',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(440, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    await controller.initialize();
    await controller.saveAiConfig(
      const AiParserConfig(
        enabled: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: AiSettingsPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final chip128k = find.text('128K');
    await tester.scrollUntilVisible(
      chip128k,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(chip128k);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('上下文窗口长度（Tokens，可选）'), findsOneWidget);
    expect(find.textContaining('当前生效：64K tokens（默认'), findsOneWidget);

    await tester.tap(chip128k);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.textContaining('当前生效：128K tokens（手动'), findsOneWidget);
  });

  testWidgets(
      'MerchantMemoryPage supports ignoring merchants (永不归类) and truly deleting learned rules',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    await controller.initialize();
    await controller.updateMerchantRule('全家便利店', 'shopping');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: MerchantMemoryPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('已学习熟客 (1)'), findsOneWidget);
    expect(find.text('永不归类 (0)'), findsOneWidget);
    expect(find.text('全家便利店'), findsOneWidget);

    // 点禁用按钮一键移入「永不归类」
    await tester.tap(find.byTooltip('设为永不自动归类'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已学习熟客 (0)'), findsOneWidget);
    expect(find.text('永不归类 (1)'), findsOneWidget);

    // 切到「永不归类」标签可见该商户与「恢复学习」按钮
    await tester.tap(find.text('永不归类 (1)'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('全家便利店'), findsOneWidget);
    expect(find.text('恢复学习'), findsOneWidget);

    // 再新增一条规则并彻底删除
    await controller.updateMerchantRule('瑞幸咖啡', 'food');
    await tester.pump();
    await tester.tap(find.text('已学习熟客 (1)'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('瑞幸咖啡'), findsOneWidget);

    await tester.tap(find.byTooltip('彻底删除该商户习惯'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已学习熟客 (0)'), findsOneWidget);
    expect(controller.merchantRules, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'CategoryManagerPage and PaymentMethodManagerPage expose expanded icon pickers',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: CategoryManagerPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('+ 新增'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('挑选水墨图标'), findsOneWidget);
    expect(find.text('共 62 款'), findsOneWidget);
    expect(find.text('出行'), findsOneWidget);

    // 切到支付途径管理验证 18 款渠道图标（使用独立 Key 重建 Navigator，避免沿用前一个弹层路由）
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('payment_method_test_app'),
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: PaymentMethodManagerPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('+ 新增'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('挑选渠道图标'), findsOneWidget);
    expect(find.text('共 18 款'), findsOneWidget);
  });

  testWidgets(
      'BillImportPage renders copy and retry actions on chat turns and retries failed replies',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var retryCalls = 0;
    final mockClient = MockClient((request) async {
      retryCalls++;
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'content': '重试成功：本月餐饮共 ¥143.00。'},
            },
          ],
        })),
        200,
      );
    });

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
      aiAssistantService: AiBillAssistantService(httpClient: mockClient),
    );
    await controller.initialize();
    await controller.saveAiConfig(
      const AiParserConfig(
        enabled: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
      ),
    );
    await controller.upsertAssistantSession(
      AssistantSession(
        id: 'sess_retry_test',
        title: '重试测试会话',
        createdAt: DateTime(2026, 12, 8, 9, 50),
        updatedAt: DateTime(2026, 12, 8, 9, 51),
        turns: [
          AiAssistantTurn(
            id: 'u_r1',
            isUser: true,
            text: '帮我统计本月餐饮支出',
          ),
          AiAssistantTurn(
            id: 'e_r1',
            isUser: false,
            text: '识别失败：网关超时',
            isError: true,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: BillImportPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('复制'), findsNWidgets(2));
    expect(find.text('重发'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('识别失败：网关超时'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(retryCalls, 1);
    expect(find.text('识别失败：网关超时'), findsNothing);
    expect(find.textContaining('重试成功：本月餐饮共 ¥143.00'), findsOneWidget);
  });

  testWidgets(
      'BillImportPage jump-to-bottom button works on idle long chat and allows free upward scroll during streaming',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sseStream = StreamController<List<int>>();
    final mockClient = MockClient.streaming((request, bodyStream) async {
      return http.StreamedResponse(
        sseStream.stream,
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    });

    final controller = LedgerController(
      repository: LedgerRepository(store: InMemoryKeyValueStore()),
      aiAssistantService: AiBillAssistantService(httpClient: mockClient),
    );
    await controller.initialize();
    await controller.saveAiConfig(
      const AiParserConfig(
        enabled: true,
        baseUrl: 'https://router.example.test/v1',
        apiKey: 'sk-test',
        model: 'deepseek-chat',
      ),
    );

    final longTurns = <AiAssistantTurn>[];
    for (var i = 0; i < 12; i++) {
      longTurns.add(
        AiAssistantTurn(
          id: 'u_long_$i',
          isUser: true,
          text: '历史问题第 $i 轮：请核对本月账单明细与分类情况。',
        ),
      );
      longTurns.add(
        AiAssistantTurn(
          id: 'a_long_$i',
          isUser: false,
          text: '历史回复第 $i 轮：已完成本月第 $i 批账单核对，共包含餐饮、交通与购物支出合计 ¥${(i + 1) * 88}.00，明细已归档。',
        ),
      );
    }

    await controller.upsertAssistantSession(
      AssistantSession(
        id: 'sess_long_scroll',
        title: '长对话滚动测试',
        createdAt: DateTime(2026, 12, 8, 10, 0),
        updatedAt: DateTime(2026, 12, 8, 10, 1),
        turns: longTurns,
      ),
    );
    addTearDown(() async {
      if (!sseStream.isClosed) await sseStream.close();
      controller.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: InkPalette.paperTop,
        ),
        home: BillImportPage(controller: controller),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 静止长对话位于顶部时显示「回到底部」，点击后立即收敛到最底部
    expect(find.text('回到底部'), findsOneWidget);
    await tester.tap(find.text('回到底部'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    final scrollableState = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(
      scrollableState.position.maxScrollExtent - scrollableState.position.pixels,
      lessThanOrEqualTo(5.0),
    );
    expect(find.text('回到底部'), findsNothing);

    // 2. 发送新问题进入流式回答，在回答过程中手动上滑查看历史，不应被后续流式 Token 拉回底部
    await tester.enterText(find.byType(TextField).last, '继续分析');
    await tester.tap(find.text('发送'));
    await tester.pump(const Duration(milliseconds: 120));

    sseStream.add(
      utf8.encode(
        'data: ${jsonEncode({'choices': [{'delta': {'content': '正在逐段输出第一段流式回复内容……\n\n'}}]})}\n\n',
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));

    // 用户手指向上翻看历史记录（手指往下拖动）
    await tester.drag(find.byType(ListView).first, const Offset(0, 480));
    await tester.pump(const Duration(milliseconds: 200));
    final scrolledUpPixels = scrollableState.position.pixels;
    expect(
      scrollableState.position.maxScrollExtent - scrolledUpPixels,
      greaterThan(180),
    );
    expect(find.text('回到底部'), findsOneWidget);

    // 继续推送多批流式内容：位置必须保持在用户翻看的历史处，绝不被强制拉回底部
    for (var k = 0; k < 4; k++) {
      sseStream.add(
        utf8.encode(
          'data: ${jsonEncode({'choices': [{'delta': {'content': '第 $k 段新增流式分析内容，字数足够撑高底部气泡。\n\n'}}]})}\n\n',
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(scrollableState.position.pixels, closeTo(scrolledUpPixels, 2.0));

    // 完成流式输出，再点击「回到底部」验证可一键回到最新回复
    sseStream.add(utf8.encode('data: [DONE]\n\n'));
    await sseStream.close();
    await tester.pump(const Duration(milliseconds: 200));
    expect(scrollableState.position.pixels, closeTo(scrolledUpPixels, 2.0));

    await tester.tap(find.text('回到底部'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(
      scrollableState.position.maxScrollExtent - scrollableState.position.pixels,
      lessThanOrEqualTo(5.0),
    );
  });

  testWidgets(
      'iOS Widget deep links switch tabs, mutations refresh widgets/Watch, and Watch quick-log triggers live reload',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(440, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('com.mrhai.snapledger/ios_guide');
    var widgetRefreshCalls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async {
        if (call.method == 'refreshWidgetsAndWatch') {
          widgetRefreshCalls++;
          return true;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });

    final store = InMemoryKeyValueStore();
    final repo = LedgerRepository(store: store);
    final controller = LedgerController(repository: repo);
    addTearDown(controller.dispose);

    await tester.pumpWidget(SnapLedgerApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(widgetRefreshCalls, greaterThanOrEqualTo(1));
    final initialRefreshes = widgetRefreshCalls;

    // 1. 新增一笔账单后，自动通知原生小组件与 Apple Watch 刷新快照
    await controller.addOrUpdateTransaction(
      TransactionRecord(
        id: 'tx_widget_sync_1',
        amount: 28.50,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡',
        paymentMethod: '微信支付',
        note: '',
        source: TransactionSource.manual,
        rawText: '',
        createdAt: DateTime.now(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(widgetRefreshCalls, greaterThan(initialRefreshes));

    // 2. 桌面小组件点击「看海图」深链 (open_stats) 切换到海图页签
    const codec = StandardMethodCodec();
    Object? statsReply;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onQuickAction', 'open_stats')),
      (data) {
        if (data != null) {
          statsReply = codec.decodeEnvelope(data);
        }
      },
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(statsReply, isTrue);
    expect(
      tester.widget<IndexedStack>(find.byType(IndexedStack)).index,
      1,
    );
    expect(find.text('海图 · 消费总览'), findsOneWidget);

    // 3. 桌面小组件点击「AI 助手」深链 (import_bill) 直接打开 AI 识账助手页
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onQuickAction', 'import_bill')),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(BillImportPage), findsOneWidget);

    // 4. 桌面小组件点击「最近流水」深链 (open_ledger) 退回首页并切到流水页签
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onQuickAction', 'open_ledger')),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(BillImportPage), findsNothing);
    expect(
      tester.widget<IndexedStack>(find.byType(IndexedStack)).index,
      0,
    );
    expect(find.text('瑞幸咖啡'), findsOneWidget);

    // 5. 桌面小组件点击「记一笔」深链 (quick_add) 直接拉起记账底部弹层
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onQuickAction', 'quick_add')),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AddEditTransactionSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(AddEditTransactionSheet))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 100));

    // 6. 模拟 Apple Watch 通过 Swift 落盘新账单后推送 onExternalLedgerChanged，Flutter 即时热刷显示
    final watchTx = TransactionRecord(
      id: 'tx_from_watch_1',
      amount: 15.00,
      type: TransactionType.expense,
      categoryId: 'transport',
      categoryName: '交通出行',
      merchant: '腕上地铁快记',
      paymentMethod: 'Apple Pay',
      note: 'Apple Watch 快记',
      source: TransactionSource.manual,
      rawText: 'Apple Watch 快记',
      createdAt: DateTime.now(),
    );
    await repo.saveTransactions([watchTx, ...controller.allTransactions]);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('onExternalLedgerChanged')),
      (_) {},
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('腕上地铁快记'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
    'Standalone AiReviewPage supports month/year/all scopes, batch review diffs, and single-item revert',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(440, 880);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final userPrompt =
            ((body['messages'] as List).last as Map<String, dynamic>)['content']
                as String;
        if (userPrompt.contains('神秘大食堂')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'amount': 48.0,
                      'type': 'expense',
                      'merchant': '神秘大食堂',
                      'paymentMethod': '微信支付',
                      'categoryId': 'food',
                      'transactionTime': null,
                      'note': '工作餐',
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
                    'amount': 199.0,
                    'type': 'expense',
                    'merchant': '京东·蓝牙耳机',
                    'paymentMethod': '招商银行',
                    'categoryId': 'shopping',
                    'transactionTime': null,
                    'note': '数码配件',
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
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-ui-review',
          model: 'deepseek-chat',
        ),
      );

      final now = DateTime.now();
      final thisMonth = DateTime(now.year, now.month, 10, 12, 30);
      final lastYear = DateTime(now.year - 1, 6, 18, 20, 0);
      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'tx_review_cur_1',
          amount: 48.0,
          type: TransactionType.expense,
          categoryId: 'other',
          categoryName: '其他支出',
          merchant: '神秘大食堂',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.screenshot,
          rawText: '微信支付\n神秘大食堂\n-48.00',
          createdAt: thisMonth,
        ),
        TransactionRecord(
          id: 'tx_review_prev_year',
          amount: 199.0,
          type: TransactionType.expense,
          categoryId: 'other',
          categoryName: '其他支出',
          merchant: '京东商城',
          paymentMethod: '其他支付',
          note: '',
          source: TransactionSource.manual,
          rawText: '',
          createdAt: lastYear,
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: InkPalette.paperTop,
          ),
          home: Scaffold(body: SettingsPage(controller: controller)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      // 器用页展示独立「AI 账单复核」入口
      expect(find.text('AI 账单复核'), findsOneWidget);
      await tester.tap(find.text('AI 账单复核'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(AiReviewPage), findsOneWidget);
      // 默认按月：展示当月「神秘大食堂」，不展示去年的「京东商城」
      expect(find.text('神秘大食堂'), findsOneWidget);
      expect(find.text('京东商城'), findsNothing);

      // 切到「全部」：两笔跨年账单均出现
      await tester.tap(find.text('全部'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('神秘大食堂'), findsOneWidget);
      expect(find.text('京东商城'), findsOneWidget);

      // 切回「按月」并对当月执行批量 AI 复核
      await tester.tap(find.text('按月'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(find.textContaining('开始 AI 复核'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('本轮 AI 复核已完成'), findsOneWidget);
      expect(find.textContaining('用途：其他支出 → 餐饮美食'), findsOneWidget);
      expect(
        controller.allTransactions
            .firstWhere((e) => e.id == 'tx_review_cur_1')
            .categoryId,
        'food',
      );

      // 点「撤销此项」恢复原状
      await tester.tap(find.text('撤销此项'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('已撤销恢复'), findsOneWidget);
      expect(
        controller.allTransactions
            .firstWhere((e) => e.id == 'tx_review_cur_1')
            .categoryId,
        'other',
      );
    },
  );

  testWidgets(
    'DuplicateCleanupPage opens from SettingsPage, displays duplicate groups, and cleans up via confirmation sheet',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(440, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'dup_ui_csv',
          amount: 26.5,
          type: TransactionType.expense,
          categoryId: 'other',
          categoryName: '其他支出',
          merchant: '深圳市瑞幸咖啡有限公司',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.csvImport,
          rawText: '微信账单导出 交易单号 420000999988887777666655',
          createdAt: DateTime(2026, 12, 8, 9, 10),
        ),
        TransactionRecord(
          id: 'dup_ui_shot',
          amount: 26.5,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '瑞幸咖啡',
          paymentMethod: '招商银行',
          note: '拿铁',
          source: TransactionSource.screenshot,
          rawText: '招商银行 瑞幸咖啡 -26.50',
          createdAt: DateTime(2026, 12, 8, 10, 5),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: InkPalette.paperTop,
          ),
          home: Scaffold(body: SettingsPage(controller: controller)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('重复账单清理'), findsOneWidget);
      await tester.tap(find.text('重复账单清理'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(DuplicateCleanupPage), findsOneWidget);
      expect(find.textContaining('扫描到 1 组'), findsOneWidget);
      expect(find.text('保留'), findsOneWidget);
      expect(find.text('移除'), findsOneWidget);

      await tester.tap(find.text('一键合并清理 1 笔重复账单'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('确认去重'), findsOneWidget);

      await tester.tap(find.text('确认去重'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(controller.allTransactions.length, 1);
      expect(controller.allTransactions.first.categoryId, 'food');
      expect(controller.allTransactions.first.paymentMethod, '招商银行');
      expect(
        controller.allTransactions.first.rawText,
        contains('420000999988887777666655'),
      );
      expect(find.textContaining('本次共清理 1 笔重复'), findsOneWidget);
    },
  );

  testWidgets(
    'AiReviewPage pops up interactive confirmation sheet for AI-detected high-probability duplicates and deduplicates on user confirmation',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(440, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
                          'idA': 'tx_rev_dup_csv',
                          'idB': 'tx_rev_dup_sms',
                          'confidence': 'high',
                          'reason': '微信表格与银行卡扣款同笔消费',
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
                    'amount': 42.0,
                    'type': 'expense',
                    'merchant': '大米先生',
                    'paymentMethod': '微信支付',
                    'categoryId': 'food',
                    'transactionTime': null,
                    'note': '工作餐',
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
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-ui-dup',
          model: 'deepseek-flash',
        ),
      );

      final now = DateTime.now();
      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'tx_rev_dup_csv',
          amount: 42.0,
          type: TransactionType.expense,
          categoryId: 'other',
          categoryName: '其他支出',
          merchant: '神秘餐饮窗口',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.csvImport,
          rawText: '微信账单导出 神秘餐饮窗口 -42.00',
          createdAt: DateTime(now.year, now.month, 8, 12, 10),
        ),
        TransactionRecord(
          id: 'tx_rev_dup_sms',
          amount: 42.0,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '财付通特约商户',
          paymentMethod: '招商银行',
          note: '',
          source: TransactionSource.notification,
          rawText: '招商银行扣款 42.00元',
          createdAt: DateTime(now.year, now.month, 8, 12, 35),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: InkPalette.paperTop,
          ),
          home: AiReviewPage(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      await tester.tap(find.textContaining('开始 AI 复核'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // 自动弹出高概率重复确认弹层，且此时尚未静默删除
      expect(find.text('发现 1 组高概率重复账单'), findsOneWidget);
      expect(find.textContaining('AI 判定：微信表格与银行卡扣款同笔消费'), findsOneWidget);
      expect(find.text('暂不去重'), findsOneWidget);
      expect(find.text('确认去重（1 笔）'), findsOneWidget);
      expect(controller.allTransactions.length, 2);

      // 用户点击确认去重
      await tester.tap(find.text('确认去重（1 笔）'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(controller.allTransactions.length, 1);
      expect(controller.allTransactions.first.categoryId, 'food');
      expect(controller.allTransactions.first.paymentMethod, '招商银行');
    },
  );

  testWidgets(
    'DuplicateCleanupPage supports manual re-scan and standalone AI deep duplicate scan',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(440, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var aiDupCalls = 0;
      final mockClient = MockClient((request) async {
        aiDupCalls++;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'duplicates': [
                      {
                        'idA': 'dup_manual_csv',
                        'idB': 'dup_manual_sms',
                        'confidence': 'high',
                        'reason': '跨渠道同笔消费',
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

      final controller = LedgerController(
        repository: LedgerRepository(store: InMemoryKeyValueStore()),
        parser: HybridPaymentParser(httpClient: mockClient),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.saveAiConfig(
        const AiParserConfig(
          enabled: true,
          autoUseAi: false,
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: 'sk-test-manual-dup',
          model: 'deepseek-flash',
        ),
      );

      final now = DateTime.now();
      await controller.addTransactionsBatch([
        TransactionRecord(
          id: 'dup_manual_csv',
          amount: 42.0,
          type: TransactionType.expense,
          categoryId: 'other',
          categoryName: '其他支出',
          merchant: '神秘餐饮窗口',
          paymentMethod: '微信支付',
          note: '',
          source: TransactionSource.csvImport,
          rawText: '微信账单导出 神秘餐饮窗口 -42.00',
          createdAt: DateTime(now.year, now.month, 8, 12, 10),
        ),
        TransactionRecord(
          id: 'dup_manual_sms',
          amount: 42.0,
          type: TransactionType.expense,
          categoryId: 'food',
          categoryName: '餐饮美食',
          merchant: '财付通特约商户',
          paymentMethod: '招商银行',
          note: '',
          source: TransactionSource.notification,
          rawText: '招商银行扣款 42.00元',
          createdAt: DateTime(now.year, now.month, 8, 12, 35),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: InkPalette.paperTop,
          ),
          home: DuplicateCleanupPage(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      // 初始仅本地规则扫描：跨渠道商户名不同，显示已扫描 2 笔且提供手动扫描与 AI 深度判重按钮
      expect(find.textContaining('已扫描 2 笔账单 · 暂未发现重复'), findsOneWidget);
      expect(find.text('手动扫描'), findsOneWidget);
      expect(find.text('AI 深度判重'), findsOneWidget);

      // 点击「手动扫描」触发即时本地扫描反馈
      await tester.tap(find.text('手动扫描'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('已完成扫描：排查 2 笔账单，未发现重复'), findsOneWidget);

      // 点击「AI 深度判重」揪出跨渠道疑似重复单
      await tester.tap(find.text('AI 深度判重'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(aiDupCalls, 1);
      expect(find.textContaining('扫描到 1 组'), findsOneWidget);
      expect(find.textContaining('AI 判定：跨渠道同笔消费'), findsOneWidget);
      expect(find.text('一键合并清理 1 笔重复账单'), findsOneWidget);
    },
  );
}
