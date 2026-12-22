import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/diagnostic_log.dart';
import '../models/ledger_models.dart';
import '../services/ai_bill_assistant_service.dart';
import '../services/ai_payment_parser.dart';
import '../services/chinese_ledger_lexicon.dart';
import '../services/cloud_sync_service.dart';
import '../services/ios_guide_bridge.dart';
import '../services/ledger_repository.dart';
import '../services/local_payment_parser.dart';
import '../services/spending_persona_service.dart';
import '../services/transaction_deduplicator.dart';

class CategorySummary {
  const CategorySummary({
    required this.category,
    required this.total,
    required this.count,
    required this.ratio,
  });

  final ExpenseCategory category;
  final double total;
  final int count;
  final double ratio;
}

/// 独立「AI 账单复核」支持的时间区间维度。
enum AiReviewPeriodMode {
  month('按月'),
  year('按年'),
  customRange('自定义'),
  all('全部');

  const AiReviewPeriodMode(this.label);
  final String label;
}

/// 独立「AI 账单复核」支持的账单筛选范围。
enum AiReviewFilterMode {
  pendingOnly('待整理'),
  withRawText('含原始摘录'),
  allInScope('全部账单');

  const AiReviewFilterMode(this.label);
  final String label;
}

/// 单笔账单 AI 复核结果（保留复核前后快照以便展示差异与单笔撤销）。
class AiReviewItemResult {
  const AiReviewItemResult({
    required this.before,
    this.after,
    required this.usedAi,
    required this.changed,
    required this.failed,
    required this.diagnostic,
    required this.elapsed,
  });

  final TransactionRecord before;
  final TransactionRecord? after;
  final bool usedAi;
  final bool changed;
  final bool failed;
  final String diagnostic;
  final Duration elapsed;
}

/// 批量 AI 复核汇总结果（含复核过程中识别出的高概率重复账单分组，供用户二次确认是否去重）。
class AiReviewBatchSummary {
  const AiReviewBatchSummary({
    required this.totalSelected,
    required this.processed,
    required this.updated,
    required this.unchanged,
    required this.failed,
    required this.cancelled,
    required this.results,
    this.detectedDuplicates = const [],
  });

  final int totalSelected;
  final int processed;
  final int updated;
  final int unchanged;
  final int failed;
  final bool cancelled;
  final List<AiReviewItemResult> results;
  final List<DuplicateGroup> detectedDuplicates;
}

/// 独立「重复账单清理」页面手动执行「本地规则 + AI 语义判重」后的扫描汇总结果。
class DuplicateDeepScanResult {
  const DuplicateDeepScanResult({
    required this.scannedCount,
    required this.ambiguousPairCount,
    required this.usedAi,
    required this.aiSucceeded,
    required this.groups,
    required this.extraVerifiedPairs,
  });

  final int scannedCount;
  final int ambiguousPairCount;
  final bool usedAi;
  final bool aiSucceeded;
  final List<DuplicateGroup> groups;
  final List<DuplicateVerdictPair> extraVerifiedPairs;
}

class LedgerController extends ChangeNotifier {
  LedgerController({
    LedgerRepository? repository,
    HybridPaymentParser? parser,
    CloudSyncService? cloudSyncService,
    AiBillAssistantService? aiAssistantService,
    SpendingPersonaService? personaService,
  })  : _repository = repository ?? LedgerRepository(),
        _parser = parser ?? HybridPaymentParser(),
        _cloudSyncService = cloudSyncService ?? CloudSyncService(),
        _aiAssistantService = aiAssistantService ?? AiBillAssistantService(),
        _personaService = personaService ?? SpendingPersonaService();

  final LedgerRepository _repository;
  final HybridPaymentParser _parser;
  final CloudSyncService _cloudSyncService;
  final AiBillAssistantService _aiAssistantService;
  final SpendingPersonaService _personaService;

  List<TransactionRecord> _transactions = [];
  List<ExpenseCategory> _categories = List.from(kDefaultCategories);
  List<PaymentMethodItem> _paymentMethods = List.from(kDefaultPaymentMethods);
  AiParserConfig _aiConfig = const AiParserConfig();
  CloudSyncConfig _cloudConfig = const CloudSyncConfig();
  SyncMetadata _syncMeta = const SyncMetadata();
  ParserHotfixConfig _parserHotfix = const ParserHotfixConfig();
  ScreenshotDebugSample? _lastScreenshotDebug;
  List<DiagnosticLogEntry> _diagnosticLogs = [];
  Map<String, String> _runtimeDiagnostics = const {};
  Map<String, String> _merchantRules = {};
  List<RecurringRule> _recurringRules = [];
  List<AssistantSession> _assistantSessions = [];
  Map<String, SpendingPersonaReport> _personaPortraits = {};
  bool _isGeneratingPersona = false;
  Set<String> _guideCompletedSteps = {};
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  bool _isLoading = true;
  bool _isSyncing = false;
  bool _pendingSyncAfterCurrent = false;
  bool _pendingClearRemote = false;
  int _localMutationEpoch = 0;
  Timer? _autoSyncDebounce;
  Future<String>? _activeSyncFuture;
  String? _lastSyncError;
  String _searchQuery = '';
  String _storagePath = '';

  List<TransactionRecord> get allTransactions => List.unmodifiable(_transactions);
  List<ExpenseCategory> get categories => List.unmodifiable(_categories);
  List<PaymentMethodItem> get paymentMethods =>
      List.unmodifiable(_paymentMethods);
  AiParserConfig get aiConfig => _aiConfig;
  CloudSyncConfig get cloudConfig => _cloudConfig;
  ParserHotfixConfig get parserHotfix => _parserHotfix;
  ScreenshotDebugSample? get lastScreenshotDebug => _lastScreenshotDebug;
  List<DiagnosticLogEntry> get diagnosticLogs =>
      List.unmodifiable(_diagnosticLogs);
  Map<String, String> get runtimeDiagnostics =>
      Map.unmodifiable(_runtimeDiagnostics);

  List<DiagnosticRunSession> get diagnosticSessions =>
      DiagnosticRunSession.groupEntries(_diagnosticLogs);

  int get diagnosticIssueCount =>
      diagnosticSessions.where((s) => s.status.isAbnormal).length;
  DateTime get selectedMonth => _selectedMonth;
  bool get isLoading => _isLoading;
  bool get isSyncing => _isSyncing;
  String? get lastSyncError => _lastSyncError;
  String get searchQuery => _searchQuery;
  String get storagePath => _storagePath;
  Map<String, String> get merchantRules {
    final ignored = _syncMeta.ignoredMerchants;
    if (ignored.isEmpty) return Map.unmodifiable(_merchantRules);
    return Map.unmodifiable({
      for (final entry in _merchantRules.entries)
        if (!TransactionDeduplicator.isMerchantIgnored(entry.key, ignored))
          entry.key: entry.value,
    });
  }

  List<String> get ignoredMerchants =>
      List.unmodifiable(_syncMeta.ignoredMerchants);

  List<String> get deletedMerchantRules =>
      List.unmodifiable(_syncMeta.deletedMerchantRules);
  List<RecurringRule> get recurringRules => List.unmodifiable(_recurringRules);
  List<AssistantSession> get assistantSessions =>
      List.unmodifiable(_assistantSessions);
  bool get isGeneratingPersona => _isGeneratingPersona;

  List<TransactionRecord> yearTransactionsFor(int year) {
    return _transactions.where((tx) => tx.createdAt.year == year).toList();
  }

  double yearExpenseFor(int year) {
    final txs = yearTransactionsFor(year);
    final rawExpense = txs
        .where((t) => t.type == TransactionType.expense)
        .fold(0.0, (s, t) => s + t.amount);
    if (!offsetRefundFromExpense) return rawExpense;
    final refundTotal =
        txs.where(_isRefundTransaction).fold(0.0, (s, t) => s + t.amount);
    final net = rawExpense - refundTotal;
    return net > 0 ? net : 0.0;
  }

  double yearRefundTotalFor(int year) {
    return yearTransactionsFor(year)
        .where(_isRefundTransaction)
        .fold(0.0, (s, t) => s + t.amount);
  }

  List<CategorySummary> yearExpenseBreakdownFor(int year) {
    final expenses = yearTransactionsFor(year)
        .where((t) => t.type == TransactionType.expense)
        .toList();
    final total = expenses.fold(0.0, (s, t) => s + t.amount);
    if (total <= 0) return [];

    final grouped = <String, List<TransactionRecord>>{};
    for (final tx in expenses) {
      grouped.putIfAbsent(tx.categoryId, () => []).add(tx);
    }

    final summaries = grouped.entries.map((entry) {
      final cat = findCategory(
        entry.key,
        fallbackName: entry.value.first.categoryName,
      );
      final sum = entry.value.fold(0.0, (s, t) => s + t.amount);
      return CategorySummary(
        category: cat,
        total: sum,
        count: entry.value.length,
        ratio: sum / total,
      );
    }).toList();

    summaries.sort((a, b) => b.total.compareTo(a.total));
    return summaries;
  }

  Map<String, double> yearPaymentMethodBreakdownFor(int year) {
    final map = <String, double>{};
    for (final tx in yearTransactionsFor(year)
        .where((t) => t.type == TransactionType.expense)) {
      map[tx.paymentMethod] = (map[tx.paymentMethod] ?? 0) + tx.amount;
    }
    return map;
  }

  double yearIncomeFor(int year) {
    final txs = yearTransactionsFor(year);
    return txs
        .where(
          (t) =>
              t.type == TransactionType.income &&
              (!offsetRefundFromExpense || !_isRefundTransaction(t)),
        )
        .fold(0.0, (s, t) => s + t.amount);
  }

  /// 当前所选月份的消费人物画像（兼容旧调用）。
  SpendingPersonaReport get currentMonthPersona => personaFor(annual: false);

  /// 获取当前所选月份或所属年份的消费人物画像（有缓存 AI 画像则优先展示，否则实时本地推演）。
  SpendingPersonaReport personaFor({required bool annual}) {
    final key = annual
        ? SpendingPersonaService.yearKeyFor(_selectedMonth.year)
        : SpendingPersonaService.monthKeyFor(_selectedMonth);
    final cached = _personaPortraits[key];
    if (cached != null) return cached;
    final txs = annual ? yearTransactionsFor(_selectedMonth.year) : monthTransactions;
    final netExp = annual ? yearExpenseFor(_selectedMonth.year) : monthExpense;
    final inc = annual ? yearIncomeFor(_selectedMonth.year) : monthIncome;
    return _personaService.buildLocalPersona(
      month: _selectedMonth,
      monthTransactions: txs,
      netMonthExpense: netExp,
      monthIncome: inc,
      monthlyBudget: _aiConfig.monthlyBudget,
      isAnnual: annual,
    );
  }

  /// 若该月/该年已生成 AI 画像，但之后又记了新账单，提示用户可一键重新推演。
  bool get currentMonthPersonaHasNewTransactions =>
      personaHasNewTransactions(annual: false);

  bool personaHasNewTransactions({required bool annual}) {
    final key = annual
        ? SpendingPersonaService.yearKeyFor(_selectedMonth.year)
        : SpendingPersonaService.monthKeyFor(_selectedMonth);
    final cached = _personaPortraits[key];
    if (cached == null || !cached.isAiGenerated) return false;
    final count = annual
        ? yearTransactionsFor(_selectedMonth.year).length
        : monthTransactions.length;
    return count != cached.txCountAtGeneration;
  }

  Future<SpendingPersonaReport> generateCurrentMonthAiPersona({
    bool annual = false,
  }) async {
    if (_isGeneratingPersona) return personaFor(annual: annual);
    _isGeneratingPersona = true;
    notifyListeners();
    try {
      final txs =
          annual ? yearTransactionsFor(_selectedMonth.year) : monthTransactions;
      final netExp = annual ? yearExpenseFor(_selectedMonth.year) : monthExpense;
      final inc = annual ? yearIncomeFor(_selectedMonth.year) : monthIncome;
      final report = await _personaService.generateAiPersona(
        config: _aiConfig,
        month: _selectedMonth,
        monthTransactions: txs,
        netMonthExpense: netExp,
        monthIncome: inc,
        monthlyBudget: _aiConfig.monthlyBudget,
        isAnnual: annual,
      );
      _personaPortraits = {
        ..._personaPortraits,
        report.monthKey: report,
      };
      await _repository.savePersonaPortraits(_personaPortraits);
      return report;
    } finally {
      _isGeneratingPersona = false;
      notifyListeners();
    }
  }
  bool get offsetRefundFromExpense => _aiConfig.offsetRefundFromExpense;
  Set<String> get guideCompletedSteps => Set.unmodifiable(_guideCompletedSteps);

  static const List<String> guideStepIds = [
    'shortcut_create',
    'back_tap_bind',
    'notification_auto',
    'verify_run',
  ];

  int get guideCompletedCount =>
      guideStepIds.where(_guideCompletedSteps.contains).length;

  int get guideTotalSteps => guideStepIds.length;

  bool get isGuideFullyCompleted => guideCompletedCount >= guideTotalSteps;

  bool get hasAutomatedTransaction => _transactions.any(
        (t) =>
            t.source == TransactionSource.screenshot ||
            t.source == TransactionSource.notification ||
            t.source == TransactionSource.applePay,
      );

  List<TransactionRecord> get monthTransactions {
    return _transactions.where((tx) {
      final sameMonth = tx.createdAt.year == _selectedMonth.year &&
          tx.createdAt.month == _selectedMonth.month;
      if (!sameMonth) return false;
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.trim().toLowerCase();
      return tx.merchant.toLowerCase().contains(q) ||
          tx.categoryName.toLowerCase().contains(q) ||
          tx.paymentMethod.toLowerCase().contains(q) ||
          tx.note.toLowerCase().contains(q);
    }).toList();
  }

  static final RegExp _refundCueRegex = RegExp(
    r'退款|退回|退还|退费|退货|退单|退票|退订|退差价|退押金|消费撤销|交易撤销|撤销消费|交易冲正|冲正|refund|chargeback',
    caseSensitive: false,
  );

  static final RegExp _refundUiNoiseRegex = RegExp(
    r'暂不支持发起退款|不可退款|不支持退款|退款规则|申请退款|退款/售后',
  );

  static final RegExp _pureRefundCategoryRegex = RegExp(r'退款|退货|退费');

  static final RegExp _mixedIncomeCategoryRegex = RegExp(r'收款|转账|收入|入账');

  /// 精准识别真正属于「退款/撤销冲正」的收入账单。
  ///
  /// 默认收入分类 `refund` 的名称为「退款/收款」，会同时承载普通微信转账、红包、AA 收款与真实退款。
  /// 若直接按 `categoryId == 'refund'` 整类冲抵支出，会把普通转账/收款误算作退款导致支出归零、入账为 0。
  /// 因此仅当：
  /// 1. 分类本身是用户单独创建的纯退款类（含退款/退货/退费且不含收款/转账/收入/入账），或
  /// 2. 商户名、备注、或去除界面按钮文案后的原始摘录中包含明确退款/退回/冲正特征
  /// 才判定为真实退款并参与冲抵。
  static bool isRefundTransaction(TransactionRecord tx) {
    if (tx.type != TransactionType.income) return false;
    if (tx.categoryId == 'salary' || tx.categoryName.contains('工资')) {
      return false;
    }
    final catName = tx.categoryName.trim();
    if (_pureRefundCategoryRegex.hasMatch(catName) &&
        !_mixedIncomeCategoryRegex.hasMatch(catName)) {
      return true;
    }
    if (_refundCueRegex.hasMatch(tx.merchant) ||
        _refundCueRegex.hasMatch(tx.note)) {
      return true;
    }
    if (tx.rawText.isNotEmpty) {
      final cleanedRaw = tx.rawText.replaceAll(_refundUiNoiseRegex, '');
      if (_refundCueRegex.hasMatch(cleanedRaw)) {
        return true;
      }
    }
    return false;
  }

  bool _isRefundTransaction(TransactionRecord tx) => isRefundTransaction(tx);

  double get monthRawExpense => monthTransactions
      .where((t) => t.type == TransactionType.expense)
      .fold(0.0, (sum, t) => sum + t.amount);

  double get monthRefundTotal => monthTransactions
      .where(_isRefundTransaction)
      .fold(0.0, (sum, t) => sum + t.amount);

  double get monthExpense {
    if (!offsetRefundFromExpense) return monthRawExpense;
    final net = monthRawExpense - monthRefundTotal;
    return net > 0 ? net : 0.0;
  }

  double get monthIncome => monthTransactions
      .where(
        (t) =>
            t.type == TransactionType.income &&
            (!offsetRefundFromExpense || !_isRefundTransaction(t)),
      )
      .fold(0.0, (sum, t) => sum + t.amount);

  double get monthRemainingBudget => _aiConfig.monthlyBudget - monthExpense;

  double get budgetUsageRatio {
    if (_aiConfig.monthlyBudget <= 0) return 0;
    return (monthExpense / _aiConfig.monthlyBudget).clamp(0.0, 1.5);
  }

  List<CategorySummary> get monthExpenseBreakdown {
    final expenses = monthTransactions
        .where((t) => t.type == TransactionType.expense)
        .toList();
    final total = expenses.fold(0.0, (s, t) => s + t.amount);
    if (total <= 0) return [];

    final grouped = <String, List<TransactionRecord>>{};
    for (final tx in expenses) {
      grouped.putIfAbsent(tx.categoryId, () => []).add(tx);
    }

    final summaries = grouped.entries.map((entry) {
      final cat = findCategory(
        entry.key,
        fallbackName: entry.value.first.categoryName,
      );
      final sum = entry.value.fold(0.0, (s, t) => s + t.amount);
      return CategorySummary(
        category: cat,
        total: sum,
        count: entry.value.length,
        ratio: sum / total,
      );
    }).toList();

    summaries.sort((a, b) => b.total.compareTo(a.total));
    return summaries;
  }

  Map<String, double> get monthPaymentMethodBreakdown {
    final map = <String, double>{};
    for (final tx
        in monthTransactions.where((t) => t.type == TransactionType.expense)) {
      map[tx.paymentMethod] = (map[tx.paymentMethod] ?? 0) + tx.amount;
    }
    return map;
  }

  ExpenseCategory findCategory(String categoryId, {String? fallbackName}) {
    return _categories.where((c) => c.id == categoryId).firstOrNull ??
        ExpenseCategory(
          id: categoryId,
          name: fallbackName ?? '其他支出',
          emoji: '📌',
          colorHex: '#636E72',
          type: TransactionType.expense,
          sortOrder: 99,
        );
  }

  Future<void> initialize() async {
    _isLoading = true;
    notifyListeners();
    try {
      await _loadLocalState();
      await applyDueRecurringRules();
      _storagePath = await _repository.getStorageDescription();
    } catch (_) {
      _storagePath = '本地默认目录';
    } finally {
      _isLoading = false;
      notifyListeners();
    }

    if (_cloudConfig.isReady && _cloudConfig.autoSync) {
      unawaited(syncWithCloud(silent: true));
    }
    _notifyNativeWidgetsAndWatch();
  }

  Future<void> _loadLocalState() async {
    final results = await Future.wait([
      _repository.loadTransactions(),
      _repository.loadCategories(),
      _repository.loadPaymentMethods(),
      _repository.loadAiConfig(),
      _repository.loadCloudConfig(),
      _repository.loadSyncMeta(),
      _repository.loadGuideCompletedSteps(),
      _repository.loadMerchantRules(),
      _repository.loadRecurringRules(),
      _repository.loadAssistantSessions(),
      _repository.loadPersonaPortraits(),
      _repository.loadParserHotfix(),
      _repository.loadLastScreenshotDebugSample(),
      _repository.loadDiagnosticLogs(),
    ]);
    _transactions = results[0] as List<TransactionRecord>;
    _categories = results[1] as List<ExpenseCategory>;
    _paymentMethods = results[2] as List<PaymentMethodItem>;
    _aiConfig = results[3] as AiParserConfig;
    _cloudConfig = results[4] as CloudSyncConfig;
    _syncMeta = results[5] as SyncMetadata;
    _guideCompletedSteps = results[6] as Set<String>;
    _merchantRules = results[7] as Map<String, String>;
    _recurringRules = results[8] as List<RecurringRule>;
    _assistantSessions = results[9] as List<AssistantSession>;
    _personaPortraits = results[10] as Map<String, SpendingPersonaReport>;
    _parserHotfix = results[11] as ParserHotfixConfig;
    _lastScreenshotDebug = results[12] as ScreenshotDebugSample?;
    _diagnosticLogs = results[13] as List<DiagnosticLogEntry>;
  }

  /// 每次从后台回到前台时调用：先同步本地磁盘中 Swift 写入的账单，若开启了云同步则自动双向同步。
  Future<void> reloadFromDisk({
    bool triggerCloudSync = true,
    bool refreshNative = true,
  }) async {
    await _loadLocalState();
    notifyListeners();
    if (refreshNative) {
      _notifyNativeWidgetsAndWatch();
    }
    if (triggerCloudSync && _cloudConfig.isReady && _cloudConfig.autoSync) {
      unawaited(syncWithCloud(silent: true));
    }
  }

  void changeMonth(int deltaMonths) {
    _selectedMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month + deltaMonths,
    );
    notifyListeners();
  }

  void selectMonth(DateTime date) {
    _selectedMonth = DateTime(date.year, date.month);
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  @override
  void dispose() {
    _autoSyncDebounce?.cancel();
    super.dispose();
  }

  Future<void> addOrUpdateTransaction(TransactionRecord record) async {
    _localMutationEpoch++;
    final stamped = record.copyWith(updatedAt: DateTime.now());
    final index = _transactions.indexWhere((t) => t.id == stamped.id);
    if (index >= 0) {
      _transactions[index] = stamped;
    } else {
      _transactions.insert(0, stamped);
    }
    _transactions.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // 如果是撤销删除恢复的记录，从已删除墓碑列表移除
    var metaChanged = false;
    if (_syncMeta.deletedIds.contains(stamped.id)) {
      _syncMeta = _syncMeta.copyWith(
        deletedIds: _syncMeta.deletedIds.where((id) => id != stamped.id).toList(),
      );
      metaChanged = true;
    }

    // 自动学习「商户 → 分类」记忆，下次离线规则与 iOS 弹窗直接优先推荐（不学习「其他支出」兜底类，也不学习已拉入「永不自动归类」的商户）
    var rulesChanged = false;
    if (stamped.categoryId != 'other' &&
        TransactionDeduplicator.isLearnableMerchant(stamped.merchant) &&
        !TransactionDeduplicator.isMerchantIgnored(
          stamped.merchant,
          _syncMeta.ignoredMerchants,
        )) {
      final key = TransactionDeduplicator.normalizeMerchantKey(stamped.merchant);
      if (_merchantRules[key] != stamped.categoryId) {
        _merchantRules = {..._merchantRules, key: stamped.categoryId};
        final nextDeletedRules = _syncMeta.deletedMerchantRules
            .where((k) => k != key)
            .toList();
        _syncMeta = _syncMeta.copyWith(
          deletedMerchantRules: nextDeletedRules,
          merchantRulesUpdatedAt: DateTime.now(),
        );
        rulesChanged = true;
        metaChanged = true;
      }
    }

    notifyListeners();
    await Future.wait([
      _repository.saveTransactions(_transactions),
      if (rulesChanged) _repository.saveMerchantRules(_merchantRules),
      if (metaChanged) _repository.saveSyncMeta(_syncMeta),
    ]);
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
  }

  /// 批量写入多笔账单（用于「一句话记多笔」与微信/支付宝 CSV 账单导入），一次落盘 + 一次防抖云同步。
  Future<void> addTransactionsBatch(
    List<TransactionRecord> records, {
    bool learnMerchantRules = true,
  }) async {
    if (records.isEmpty) return;
    _localMutationEpoch++;
    final now = DateTime.now();
    var rulesChanged = false;
    final nextRules = {..._merchantRules};
    final deletedSet = {..._syncMeta.deletedIds};
    var metaChanged = false;

    for (final record in records) {
      final stamped = record.copyWith(updatedAt: now);
      final index = _transactions.indexWhere((t) => t.id == stamped.id);
      if (index >= 0) {
        _transactions[index] = stamped;
      } else {
        _transactions.insert(0, stamped);
      }
      if (deletedSet.remove(stamped.id)) {
        metaChanged = true;
      }
      if (learnMerchantRules &&
          stamped.categoryId != 'other' &&
          TransactionDeduplicator.isLearnableMerchant(stamped.merchant) &&
          !TransactionDeduplicator.isMerchantIgnored(
            stamped.merchant,
            _syncMeta.ignoredMerchants,
          )) {
        final key =
            TransactionDeduplicator.normalizeMerchantKey(stamped.merchant);
        if (nextRules[key] != stamped.categoryId) {
          nextRules[key] = stamped.categoryId;
          rulesChanged = true;
        }
      }
    }

    _transactions.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (rulesChanged) {
      _merchantRules = nextRules;
      _syncMeta = _syncMeta.copyWith(
        deletedIds: deletedSet.toList(),
        merchantRulesUpdatedAt: now,
      );
      metaChanged = true;
    } else if (metaChanged) {
      _syncMeta = _syncMeta.copyWith(deletedIds: deletedSet.toList());
    }

    notifyListeners();
    await Future.wait([
      _repository.saveTransactions(_transactions),
      if (rulesChanged) _repository.saveMerchantRules(_merchantRules),
      if (metaChanged) _repository.saveSyncMeta(_syncMeta),
    ]);
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
  }

  DuplicateMatch? findDuplicateFor({
    required double amount,
    required TransactionType type,
    required DateTime occurredAt,
    String? merchant,
    String rawText = '',
    String? orderId,
  }) {
    return TransactionDeduplicator.findDuplicate(
      existing: _transactions,
      amount: amount,
      type: type,
      occurredAt: occurredAt,
      merchant: merchant,
      rawText: rawText,
      orderId: orderId,
    );
  }

  Future<void> deleteTransaction(String id) async {
    _localMutationEpoch++;
    _transactions.removeWhere((t) => t.id == id);
    final updatedDeleted = {..._syncMeta.deletedIds, id}.toList();
    _syncMeta = _syncMeta.copyWith(deletedIds: updatedDeleted);
    notifyListeners();
    await Future.wait([
      _repository.saveTransactions(_transactions),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
  }

  /// 一键清空全部账单（将全部本地及远端账单加入删除墓碑，彻底清空本地与 WebDAV 云端记录）。
  Future<String> clearAllTransactions({bool syncCloud = true}) async {
    _localMutationEpoch++;
    final allIds = _transactions.map((t) => t.id);
    final updatedDeleted = {..._syncMeta.deletedIds, ...allIds}.toList();
    _transactions = [];
    _syncMeta = _syncMeta.copyWith(deletedIds: updatedDeleted);
    notifyListeners();

    await Future.wait([
      _repository.saveTransactions(_transactions),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _notifyNativeWidgetsAndWatch();

    if (syncCloud && _cloudConfig.isReady) {
      await syncWithCloud(silent: false, clearRemoteTransactions: true);
      return '已清空本地与 WebDAV 云端全部账单';
    }
    return '已清空本地全部账单';
  }

  Future<void> saveCategories(List<ExpenseCategory> updated) async {
    _localMutationEpoch++;
    _categories = [
      for (var i = 0; i < updated.length; i++) updated[i].copyWith(sortOrder: i),
    ];
    _syncMeta = _syncMeta.copyWith(categoriesUpdatedAt: DateTime.now());
    notifyListeners();
    await Future.wait([
      _repository.saveCategories(_categories),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    unawaited(IosGuideBridge.refreshShortcuts());
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
  }

  Future<void> setGuideStepCompleted(String stepId, bool completed) async {
    final next = {..._guideCompletedSteps};
    if (completed) {
      next.add(stepId);
    } else {
      next.remove(stepId);
    }
    _guideCompletedSteps = next;
    notifyListeners();
    await _repository.saveGuideCompletedSteps(_guideCompletedSteps);
  }

  Future<void> resetGuideProgress() async {
    _guideCompletedSteps = {};
    notifyListeners();
    await _repository.saveGuideCompletedSteps(_guideCompletedSteps);
  }

  Future<void> savePaymentMethods(List<PaymentMethodItem> updated) async {
    _localMutationEpoch++;
    _paymentMethods = [
      for (var i = 0; i < updated.length; i++) updated[i].copyWith(sortOrder: i),
    ];
    _syncMeta = _syncMeta.copyWith(paymentMethodsUpdatedAt: DateTime.now());
    notifyListeners();
    await Future.wait([
      _repository.savePaymentMethods(_paymentMethods),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  Future<void> saveAiConfig(AiParserConfig updated) async {
    final budgetChanged = updated.monthlyBudget != _aiConfig.monthlyBudget;
    final offsetChanged =
        updated.offsetRefundFromExpense != _aiConfig.offsetRefundFromExpense;
    _aiConfig = updated;
    if (budgetChanged) {
      _localMutationEpoch++;
      _syncMeta = _syncMeta.copyWith(budgetUpdatedAt: DateTime.now());
      await _repository.saveSyncMeta(_syncMeta);
    }
    notifyListeners();
    await _repository.saveAiConfig(_aiConfig);
    if (budgetChanged || offsetChanged) {
      _notifyNativeWidgetsAndWatch();
    }
    if (budgetChanged) {
      _scheduleAutoSync();
    }
  }

  Future<void> setOffsetRefundFromExpense(bool enabled) async {
    if (_aiConfig.offsetRefundFromExpense == enabled) return;
    await saveAiConfig(_aiConfig.copyWith(offsetRefundFromExpense: enabled));
  }

  ExpenseCategory? lookupLearnedCategoryForMerchant(String merchant) {
    if (TransactionDeduplicator.isMerchantIgnored(
      merchant,
      _syncMeta.ignoredMerchants,
    )) {
      return null;
    }
    final key = TransactionDeduplicator.normalizeMerchantKey(merchant);
    if (key.isEmpty) return null;
    final catId = _merchantRules[key];
    if (catId == null || catId.isEmpty || catId == 'other') return null;
    return _categories.where((c) => c.id == catId).firstOrNull;
  }

  int consecutiveStreakForMerchantKey(String normalizedKey, String categoryId) {
    return TransactionDeduplicator.consecutiveStreakForKey(
      normalizedKey: normalizedKey,
      categoryId: categoryId,
      history: _transactions,
    );
  }

  Future<void> updateMerchantRule(String rawMerchantOrKey, String categoryId) async {
    final key = TransactionDeduplicator.normalizeMerchantKey(rawMerchantOrKey);
    if (key.isEmpty) return;
    _localMutationEpoch++;
    final nextIgnored = _syncMeta.ignoredMerchants
        .where((ig) => TransactionDeduplicator.normalizeMerchantKey(ig) != key)
        .toList();
    final nextDeletedRules = _syncMeta.deletedMerchantRules
        .where((k) => k != key)
        .toList();
    _merchantRules = {..._merchantRules, key: categoryId};
    _syncMeta = _syncMeta.copyWith(
      ignoredMerchants: nextIgnored,
      deletedMerchantRules: nextDeletedRules,
      merchantRulesUpdatedAt: DateTime.now(),
    );
    notifyListeners();
    await Future.wait([
      _repository.saveMerchantRules(_merchantRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  Future<void> deleteMerchantRule(String normalizedKey) async {
    final key = TransactionDeduplicator.normalizeMerchantKey(normalizedKey);
    if (!_merchantRules.containsKey(normalizedKey) &&
        !_merchantRules.containsKey(key)) {
      return;
    }
    _localMutationEpoch++;
    final next = {..._merchantRules}
      ..remove(normalizedKey)
      ..remove(key);
    final nextDeletedRules = <String>{
      ..._syncMeta.deletedMerchantRules,
      if (normalizedKey.trim().isNotEmpty) normalizedKey.trim(),
      if (key.isNotEmpty) key,
    }.toList()
      ..sort();
    _merchantRules = next;
    _syncMeta = _syncMeta.copyWith(
      deletedMerchantRules: nextDeletedRules,
      merchantRulesUpdatedAt: DateTime.now(),
    );
    notifyListeners();
    await Future.wait([
      _repository.saveMerchantRules(_merchantRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  Future<void> clearAllMerchantRules() async {
    if (_merchantRules.isEmpty) return;
    _localMutationEpoch++;
    final nextDeletedRules = <String>{
      ..._syncMeta.deletedMerchantRules,
      ..._merchantRules.keys,
    }.toList()
      ..sort();
    _merchantRules = {};
    _syncMeta = _syncMeta.copyWith(
      deletedMerchantRules: nextDeletedRules,
      merchantRulesUpdatedAt: DateTime.now(),
    );
    notifyListeners();
    await Future.wait([
      _repository.saveMerchantRules(_merchantRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  Future<void> ignoreMerchant(String rawMerchant) async {
    final key = TransactionDeduplicator.normalizeMerchantKey(rawMerchant);
    if (key.isEmpty) return;
    _localMutationEpoch++;
    final nextIgnored = <String>{
      ..._syncMeta.ignoredMerchants
          .map(TransactionDeduplicator.normalizeMerchantKey)
          .where((e) => e.isNotEmpty),
      key,
    }.toList()
      ..sort();
    // 同步清理已学习规则中命中该忽略关键词的所有项
    final nextRules = Map<String, String>.from(_merchantRules)
      ..removeWhere(
        (k, _) => TransactionDeduplicator.isMerchantIgnored(k, nextIgnored),
      );
    _merchantRules = nextRules;
    _syncMeta = _syncMeta.copyWith(
      ignoredMerchants: nextIgnored,
      merchantRulesUpdatedAt: DateTime.now(),
    );
    notifyListeners();
    await Future.wait([
      _repository.saveMerchantRules(_merchantRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  Future<void> unignoreMerchant(String rawMerchant) async {
    final key = TransactionDeduplicator.normalizeMerchantKey(rawMerchant);
    if (key.isEmpty) return;
    final nextIgnored = _syncMeta.ignoredMerchants
        .where((e) => TransactionDeduplicator.normalizeMerchantKey(e) != key)
        .toList();
    if (nextIgnored.length == _syncMeta.ignoredMerchants.length) return;
    _localMutationEpoch++;
    _syncMeta = _syncMeta.copyWith(
      ignoredMerchants: nextIgnored,
      merchantRulesUpdatedAt: DateTime.now(),
    );
    notifyListeners();
    await _repository.saveSyncMeta(_syncMeta);
    _scheduleAutoSync();
  }

  Future<void> upsertRecurringRule(RecurringRule rule) async {
    _localMutationEpoch++;
    final idx = _recurringRules.indexWhere((r) => r.id == rule.id);
    if (idx >= 0) {
      _recurringRules[idx] = rule;
    } else {
      _recurringRules.add(rule);
    }
    _syncMeta = _syncMeta.copyWith(recurringRulesUpdatedAt: DateTime.now());
    notifyListeners();
    await Future.wait([
      _repository.saveRecurringRules(_recurringRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    await applyDueRecurringRules();
    _scheduleAutoSync();
  }

  Future<void> deleteRecurringRule(String id) async {
    _localMutationEpoch++;
    _recurringRules.removeWhere((r) => r.id == id);
    _syncMeta = _syncMeta.copyWith(recurringRulesUpdatedAt: DateTime.now());
    notifyListeners();
    await Future.wait([
      _repository.saveRecurringRules(_recurringRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _scheduleAutoSync();
  }

  /// 检查并自动落账本月已到期的周期固定收支（幂等 ID：`rec_<ruleId>_YYYY-MM`，多端同步绝不重复）。
  Future<int> applyDueRecurringRules({DateTime? now}) async {
    if (_recurringRules.isEmpty) return 0;
    final current = now ?? DateTime.now();
    final monthKey =
        '${current.year}-${current.month.toString().padLeft(2, '0')}';

    final generated = <TransactionRecord>[];
    var rulesModified = false;
    final updatedRules = <RecurringRule>[];

    for (final rule in _recurringRules) {
      final dueDay = rule.dayOfMonth.clamp(1, 28);
      if (!rule.enabled ||
          rule.amount <= 0 ||
          current.day < dueDay ||
          rule.lastAppliedMonth == monthKey) {
        updatedRules.add(rule);
        continue;
      }

      final deterministicId = 'rec_${rule.id}_$monthKey';
      final alreadyExists = _transactions.any((t) => t.id == deterministicId);
      final wasDeleted = _syncMeta.deletedIds.contains(deterministicId);

      if (!alreadyExists && !wasDeleted) {
        final cat = findCategory(rule.categoryId);
        generated.add(
          TransactionRecord(
            id: deterministicId,
            amount: rule.amount,
            type: rule.type,
            categoryId: cat.id,
            categoryName: cat.name,
            merchant: rule.name,
            paymentMethod: rule.paymentMethod,
            note: rule.note.isEmpty ? '周期固定自动入账' : rule.note,
            source: TransactionSource.manual,
            rawText: '周期固定收支：${rule.name} ¥${rule.amount.toStringAsFixed(2)}',
            createdAt: DateTime(current.year, current.month, dueDay, 9, 0),
          ),
        );
      }

      updatedRules.add(rule.copyWith(lastAppliedMonth: monthKey));
      rulesModified = true;
    }

    if (generated.isEmpty && !rulesModified) return 0;

    _localMutationEpoch++;
    _recurringRules = updatedRules;
    if (generated.isNotEmpty) {
      _transactions.addAll(generated);
      _transactions.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }
    _syncMeta = _syncMeta.copyWith(recurringRulesUpdatedAt: current);
    notifyListeners();
    await Future.wait([
      if (generated.isNotEmpty) _repository.saveTransactions(_transactions),
      _repository.saveRecurringRules(_recurringRules),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    if (generated.isNotEmpty) {
      _notifyNativeWidgetsAndWatch();
      _scheduleAutoSync();
    }
    return generated.length;
  }

  Future<void> saveCloudConfig(CloudSyncConfig updated) async {
    _cloudConfig = updated;
    _lastSyncError = null;
    notifyListeners();
    await _repository.saveCloudConfig(_cloudConfig);
  }

  Future<String> testCloudConnection(CloudSyncConfig candidate) {
    return _cloudSyncService.testConnection(candidate);
  }

  Future<String> syncWithCloud({
    bool silent = false,
    bool clearRemoteTransactions = false,
  }) async {
    if (!_cloudConfig.isReady) {
      if (!silent) throw Exception('请先开启 WebDAV 并填写地址、账号与密码');
      return '未启用 WebDAV 同步';
    }
    _autoSyncDebounce?.cancel();

    // 若当前已有进行中的同步，排队等待它结束后再以最新本地状态补跑一轮，杜绝丢弃连续删除/编辑
    if (_isSyncing) {
      _pendingSyncAfterCurrent = true;
      if (clearRemoteTransactions) {
        _pendingClearRemote = true;
      }
      final inflight = _activeSyncFuture;
      if (inflight != null) {
        try {
          await inflight;
        } catch (_) {}
      }
      if (!silent && _isSyncing && _activeSyncFuture != null) {
        return _activeSyncFuture!;
      }
      if (!_isSyncing && (_pendingSyncAfterCurrent || clearRemoteTransactions)) {
        final shouldClear = clearRemoteTransactions || _pendingClearRemote;
        _pendingSyncAfterCurrent = false;
        _pendingClearRemote = false;
        return syncWithCloud(
          silent: silent,
          clearRemoteTransactions: shouldClear,
        );
      }
      return '云端同步完成，当前共 ${_transactions.length} 笔账单';
    }

    final future = _runSyncOnce(
      silent: silent,
      clearRemoteTransactions: clearRemoteTransactions,
    );
    _activeSyncFuture = future;
    return future;
  }

  Future<String> _runSyncOnce({
    required bool silent,
    required bool clearRemoteTransactions,
  }) async {
    _isSyncing = true;
    _lastSyncError = null;
    notifyListeners();

    var needFollowUp = false;
    var followUpClearRemote = false;

    try {
      // 同步前合并磁盘里可能由 iOS Swift 后台新写入的账单，但不丢弃当前内存中的删除墓碑
      final epochBeforeDisk = _localMutationEpoch;
      final diskTxs = await _repository.loadTransactions();
      final diskMeta = await _repository.loadSyncMeta();
      if (_localMutationEpoch == epochBeforeDisk) {
        final mergedDeleted = {..._syncMeta.deletedIds, ...diskMeta.deletedIds};
        final txById = <String, TransactionRecord>{
          for (final t in _transactions)
            if (!mergedDeleted.contains(t.id)) t.id: t,
        };
        for (final t in diskTxs) {
          if (mergedDeleted.contains(t.id)) continue;
          final existing = txById[t.id];
          if (existing == null || !t.updatedAt.isBefore(existing.updatedAt)) {
            txById[t.id] = t;
          }
        }
        _transactions = txById.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _syncMeta = _syncMeta.copyWith(deletedIds: mergedDeleted.toList());
      }

      final startEpoch = _localMutationEpoch;
      final snapshotTxs = List<TransactionRecord>.from(_transactions);
      final snapshotMeta = _syncMeta;
      final snapshotCats = List<ExpenseCategory>.from(_categories);
      final snapshotMethods = List<PaymentMethodItem>.from(_paymentMethods);
      final snapshotBudget = _aiConfig.monthlyBudget;
      final snapshotMerchantRules = Map<String, String>.from(_merchantRules);
      final snapshotRecurringRules = List<RecurringRule>.from(_recurringRules);

      final result = await _cloudSyncService.syncBidirectional(
        config: _cloudConfig,
        transactions: snapshotTxs,
        meta: snapshotMeta,
        categories: snapshotCats,
        paymentMethods: snapshotMethods,
        monthlyBudget: snapshotBudget,
        merchantRules: snapshotMerchantRules,
        recurringRules: snapshotRecurringRules,
        clearRemoteTransactions: clearRemoteTransactions,
      );

      // 关键防并发覆盖：若网络请求期间用户又进行了删除/新增/清空操作，绝不用旧快照覆盖当前内存！
      // 而是把远端合并结果与当前最新内存再次合并（保留期间新增的所有删除墓碑），并自动再同步一轮。
      if (_localMutationEpoch != startEpoch) {
        final liveDeleted = {..._syncMeta.deletedIds, ...result.deletedIds};
        final liveMap = <String, TransactionRecord>{};
        for (final tx in result.transactions) {
          if (!liveDeleted.contains(tx.id)) {
            liveMap[tx.id] = tx;
          }
        }
        for (final tx in _transactions) {
          if (liveDeleted.contains(tx.id)) continue;
          final existing = liveMap[tx.id];
          if (existing == null || !tx.updatedAt.isBefore(existing.updatedAt)) {
            liveMap[tx.id] = tx;
          }
        }
        _transactions = liveMap.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _syncMeta = _syncMeta.copyWith(deletedIds: liveDeleted.toList());
        needFollowUp = true;
      } else {
        _transactions = result.transactions;
        _categories = result.categories;
        _paymentMethods = result.paymentMethods;
        _merchantRules = result.merchantRules;
        _recurringRules = result.recurringRules;
        _syncMeta = SyncMetadata(
          deletedIds: result.deletedIds,
          ignoredMerchants: result.ignoredMerchants,
          deletedMerchantRules: result.deletedMerchantRules,
          categoriesUpdatedAt:
              result.categoriesUpdatedAt ?? _syncMeta.categoriesUpdatedAt,
          paymentMethodsUpdatedAt: result.paymentMethodsUpdatedAt ??
              _syncMeta.paymentMethodsUpdatedAt,
          budgetUpdatedAt: result.budgetUpdatedAt ?? _syncMeta.budgetUpdatedAt,
          merchantRulesUpdatedAt: result.merchantRulesUpdatedAt ??
              _syncMeta.merchantRulesUpdatedAt,
          recurringRulesUpdatedAt: result.recurringRulesUpdatedAt ??
              _syncMeta.recurringRulesUpdatedAt,
        );
        if (result.monthlyBudget != null && result.monthlyBudget! > 0) {
          _aiConfig = _aiConfig.copyWith(monthlyBudget: result.monthlyBudget);
        }
      }

      _cloudConfig = _cloudConfig.copyWith(lastSyncedAt: result.syncedAt);

      await Future.wait([
        _repository.saveTransactions(_transactions),
        _repository.saveCategories(_categories),
        _repository.savePaymentMethods(_paymentMethods),
        _repository.saveMerchantRules(_merchantRules),
        _repository.saveRecurringRules(_recurringRules),
        _repository.saveAiConfig(_aiConfig),
        _repository.saveCloudConfig(_cloudConfig),
        _repository.saveSyncMeta(_syncMeta),
      ]);
      _notifyNativeWidgetsAndWatch();

      // 顺手静默拉取云端 parser_hotfix.json（404 或网络波动绝不影响主账本同步结果）
      try {
        final remoteHotfix =
            await _cloudSyncService.fetchParserHotfix(_cloudConfig);
        if (remoteHotfix != null) {
          final remoteIsNewer = _parserHotfix.updatedAt == null ||
              (remoteHotfix.updatedAt != null &&
                  remoteHotfix.updatedAt!.isAfter(_parserHotfix.updatedAt!));
          if (remoteIsNewer) {
            _parserHotfix = remoteHotfix;
            await _repository.saveParserHotfix(_parserHotfix);
          }
        }
      } catch (_) {}

      // 顺手将最新运行诊断日志同步至 WebDAV 同级文件 `<remoteDir>/hai_ledger_diagnostics.log`（静默，绝不影响主账本同步）
      try {
        final diskLogs = await _repository.loadDiagnosticLogs();
        if (diskLogs.isNotEmpty) {
          _diagnosticLogs = diskLogs;
        }
        if (_diagnosticLogs.isNotEmpty || _lastScreenshotDebug != null) {
          final report = exportDiagnosticLogReport();
          await _cloudSyncService.uploadDiagnosticLogReport(
            _cloudConfig,
            report,
          );
        }
      } catch (_) {}

      return '云端同步完成，当前共 ${_transactions.length} 笔账单';
    } catch (e) {
      _lastSyncError = e.toString();
      unawaited(
        recordDiagnosticLog(
          source: 'flutter_sync',
          level: DiagnosticLogLevel.error,
          stage: 'sync_error',
          message: 'WebDAV 同步失败：$e',
        ),
      );
      if (!silent) rethrow;
      return '云端同步失败：$e';
    } finally {
      if (_pendingSyncAfterCurrent) {
        needFollowUp = true;
        followUpClearRemote = _pendingClearRemote;
        _pendingSyncAfterCurrent = false;
        _pendingClearRemote = false;
      }
      _isSyncing = false;
      _activeSyncFuture = null;
      notifyListeners();

      if (needFollowUp && _cloudConfig.isReady) {
        unawaited(
          syncWithCloud(
            silent: true,
            clearRemoteTransactions: followUpClearRemote,
          ),
        );
      }
    }
  }

  void _notifyNativeWidgetsAndWatch() {
    unawaited(IosGuideBridge.refreshWidgetsAndWatch());
  }

  void _scheduleAutoSync() {
    if (!_cloudConfig.isReady || !_cloudConfig.autoSync) return;
    if (_isSyncing) {
      _pendingSyncAfterCurrent = true;
      return;
    }
    _autoSyncDebounce?.cancel();
    _autoSyncDebounce = Timer(const Duration(milliseconds: 550), () {
      if (_cloudConfig.isReady && _cloudConfig.autoSync) {
        unawaited(syncWithCloud(silent: true));
      }
    });
  }

  Future<ParsedPayment> parsePaymentText(
    String rawText, {
    String? sourceAppHint,
    bool forceAi = false,
    void Function(AiParseStage stage)? onStage,
  }) {
    return _parser.parse(
      rawText: rawText,
      config: _aiConfig,
      categories: _categories,
      paymentMethods: _paymentMethods,
      sourceAppHint: sourceAppHint,
      merchantRules: merchantRules,
      recentTransactions: _transactions,
      forceAi: forceAi,
      hotfix: _parserHotfix,
      onStage: onStage,
    );
  }

  Future<List<ParsedPayment>> parseMultiplePaymentTexts(
    String rawText, {
    String? sourceAppHint,
    bool forceAi = false,
    void Function(AiParseStage stage)? onStage,
  }) {
    return _parser.parseMultiple(
      rawText: rawText,
      config: _aiConfig,
      categories: _categories,
      paymentMethods: _paymentMethods,
      sourceAppHint: sourceAppHint,
      merchantRules: merchantRules,
      recentTransactions: _transactions,
      forceAi: forceAi,
      hotfix: _parserHotfix,
      onStage: onStage,
    );
  }

  Future<ScreenshotParseResult> parseScreenshotItems(
    String rawText, {
    String? sourceAppHint,
    bool forceAi = false,
    void Function(AiParseStage stage)? onStage,
  }) async {
    final res = await _parser.parseScreenshotItems(
      rawText: rawText,
      config: _aiConfig,
      categories: _categories,
      paymentMethods: _paymentMethods,
      sourceAppHint: sourceAppHint,
      merchantRules: merchantRules,
      recentTransactions: _transactions,
      forceAi: forceAi,
      hotfix: _parserHotfix,
      onStage: onStage,
    );
    final summary = res.items
        .map(
          (e) =>
              '${e.type.label} ${(e.amount ?? 0).toStringAsFixed(2)} · ${e.merchant}',
        )
        .join(' | ');
    final sample = ScreenshotDebugSample(
      capturedAt: DateTime.now(),
      source: 'flutter_screenshot',
      ocrText: rawText,
      itemCount: res.items.length,
      usedAi: res.usedAi,
      diagnostic: res.diagnostic,
      emptyReason: res.emptyReason,
      parsedSummary: summary,
    ).sanitized();
    _lastScreenshotDebug = sample;
    unawaited(_repository.saveLastScreenshotDebugSample(sample));
    return res;
  }

  /// 保存识账热更新规则到本地（立即对 Flutter 与 iOS 快捷指令生效），若 WebDAV 已就绪则顺手推送云端。
  Future<String> saveParserHotfix(
    ParserHotfixConfig next, {
    bool pushToCloud = true,
  }) async {
    final stamped = next.copyWith(updatedAt: DateTime.now());
    _parserHotfix = stamped;
    await _repository.saveParserHotfix(stamped);
    notifyListeners();
    if (pushToCloud && _cloudConfig.isReady) {
      await _cloudSyncService.uploadParserHotfix(_cloudConfig, stamped);
      return '热更新规则已保存并推送至 WebDAV，多端即时生效';
    }
    return '热更新规则已保存到本地（iOS 截屏立即生效）';
  }

  /// 从 WebDAV 手动拉取最新 `parser_hotfix.json` 并立即生效。
  Future<String> pullParserHotfixFromCloud() async {
    if (!_cloudConfig.isReady) {
      throw Exception('请先在「WebDAV 云端同步」中开启并配置账号');
    }
    final remote = await _cloudSyncService.fetchParserHotfix(_cloudConfig);
    if (remote == null) {
      return '云端暂未保存识账规则，在本页添加任意一条规则后会自动同步';
    }
    _parserHotfix = remote;
    await _repository.saveParserHotfix(remote);
    notifyListeners();
    return '已从云端拉取最新识账规则（共 ${remote.customRuleCount} 条定制规则）';
  }

  /// 重新加载最近一次截屏诊断样本（通常由 iOS 轻点背面快捷指令写入）。
  Future<ScreenshotDebugSample?> refreshLastScreenshotDebugSample() async {
    _lastScreenshotDebug = await _repository.loadLastScreenshotDebugSample();
    notifyListeners();
    return _lastScreenshotDebug;
  }

  /// 将最近一次截屏的脱敏诊断文本上传至 WebDAV `<remoteDir>/debug_cases/`。
  Future<String> uploadLastScreenshotDebugSample({String userNote = ''}) async {
    if (!_cloudConfig.isReady) {
      throw Exception('请先在「WebDAV 云端同步」中开启并配置账号');
    }
    final latest =
        await _repository.loadLastScreenshotDebugSample() ?? _lastScreenshotDebug;
    if (latest == null) {
      throw Exception('暂无最近的截屏识别记录，请先触发一次截屏记账后再归档');
    }
    _lastScreenshotDebug = latest;
    final fileName = await _cloudSyncService.uploadDebugSample(
      _cloudConfig,
      latest,
      userNote: userNote,
    );
    notifyListeners();
    return '已归档脱敏样本至 WebDAV：debug_cases/$fileName';
  }

  /// 重新加载本机共享磁盘上的运行诊断日志（包含 iOS 快捷指令、Vision OCR 与 Flutter 事件）。
  Future<List<DiagnosticLogEntry>> refreshDiagnosticLogs() async {
    final results = await Future.wait([
      _repository.loadDiagnosticLogs(),
      _repository.loadLastScreenshotDebugSample(),
      IosGuideBridge.getRuntimeDiagnostics(),
    ]);
    _diagnosticLogs = results[0] as List<DiagnosticLogEntry>;
    _lastScreenshotDebug = results[1] as ScreenshotDebugSample?;
    _runtimeDiagnostics = results[2] as Map<String, String>;
    notifyListeners();
    return _diagnosticLogs;
  }

  /// 追加一条脱敏后的 Flutter 侧诊断事件（iOS 上优先走原生 fsync 通道以带上实时内存读数）。
  Future<void> recordDiagnosticLog({
    String? runId,
    String source = 'flutter_app',
    DiagnosticLogLevel level = DiagnosticLogLevel.info,
    required String stage,
    required String message,
    int? elapsedMs,
    Map<String, String> meta = const {},
  }) async {
    final effectiveRunId = (runId == null || runId.trim().isEmpty)
        ? source
        : runId.trim();
    final entry = DiagnosticLogEntry(
      timestamp: DateTime.now(),
      runId: effectiveRunId,
      source: source,
      level: level,
      stage: stage,
      message: message,
      elapsedMs: elapsedMs,
      meta: meta,
    ).sanitized();

    try {
      final loggedNatively = await IosGuideBridge.appendNativeDiagnosticLog(
        runId: entry.runId,
        source: entry.source,
        level: entry.level.wire,
        stage: entry.stage,
        message: entry.message,
        elapsedMs: entry.elapsedMs,
        meta: entry.meta,
      );
      if (!loggedNatively) {
        await _repository.appendDiagnosticLog(entry);
      }
      final next = [..._diagnosticLogs, entry];
      _diagnosticLogs = next.length > LedgerRepository.maxDiagnosticLogEntries
          ? next.sublist(next.length - LedgerRepository.maxDiagnosticLogEntries)
          : next;
      notifyListeners();
    } catch (_) {}
  }

  /// 清空本机全部运行诊断日志。
  Future<void> clearDiagnosticLogs() async {
    await IosGuideBridge.clearNativeDiagnosticLogs();
    await _repository.clearDiagnosticLogs();
    _diagnosticLogs = [];
    notifyListeners();
  }

  /// 导出可直接粘贴排查的脱敏诊断纯文本报告。
  String exportDiagnosticLogReport() {
    return DiagnosticRunSession.formatPlainTextReport(
      sessions: diagnosticSessions,
      runtimeInfo: _runtimeDiagnostics,
      lastScreenshotDebug: _lastScreenshotDebug,
    );
  }

  /// 将脱敏后的运行诊断日志报告写入 WebDAV 同步根目录 `<remoteDir>/hai_ledger_diagnostics.log`（与 `hai_ledger_sync.json` 同级）。
  Future<String> uploadDiagnosticLogReport() async {
    if (!_cloudConfig.isReady) {
      throw Exception('请先在「WebDAV 云端同步」中开启并配置账号');
    }
    await refreshDiagnosticLogs();
    final report = exportDiagnosticLogReport();
    final fileName = await _cloudSyncService.uploadDiagnosticLogReport(
      _cloudConfig,
      report,
    );
    final dir = _cloudConfig.remoteDir.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final displayPath = dir.isEmpty ? fileName : '$dir/$fileName';
    return '已同步运行诊断日志至 WebDAV：$displayPath';
  }

  Future<String> testAiConnection(AiParserConfig candidateConfig) {
    return _parser.testConnection(candidateConfig);
  }

  Future<List<String>> fetchAvailableAiModels(
    AiParserConfig candidateConfig,
  ) async {
    final models = await _parser.fetchAvailableModels(candidateConfig);
    final base = candidateConfig.baseUrl.trim();
    for (final m in models) {
      final probed = _parser.probedContextWindowFor(base, m);
      if (probed != null) {
        _aiAssistantService.recordProbedContextWindow(base, m, probed);
      }
    }
    return models;
  }

  int? probedAiContextWindowFor(String baseUrl, String model) {
    return _parser.probedContextWindowFor(baseUrl, model);
  }

  ({int tokens, String sourceLabel}) resolveAiContextWindow({
    AiParserConfig? configOverride,
    String? modelOverride,
  }) {
    final baseCfg = configOverride ?? _aiConfig;
    final effectiveConfig =
        (modelOverride != null && modelOverride.trim().isNotEmpty)
            ? baseCfg.copyWith(model: modelOverride.trim())
            : baseCfg;
    final parserProbed = _parser.probedContextWindowFor(
      effectiveConfig.baseUrl,
      effectiveConfig.model,
    );
    if (parserProbed != null) {
      _aiAssistantService.recordProbedContextWindow(
        effectiveConfig.baseUrl,
        effectiveConfig.model,
        parserProbed,
      );
    }
    return _aiAssistantService.resolveEffectiveContextWindow(effectiveConfig);
  }

  int estimateAssistantSessionTokens(List<AiAssistantTurn> turns) {
    return _aiAssistantService.estimateTurnsTokens(turns);
  }

  AiModelVisionCapability resolveAiModelVisionCapability({
    String? modelOverride,
  }) {
    final effectiveConfig =
        (modelOverride != null && modelOverride.trim().isNotEmpty)
            ? _aiConfig.copyWith(model: modelOverride.trim())
            : _aiConfig;
    return _aiAssistantService.resolveEffectiveVisionCapability(effectiveConfig);
  }

  Future<void> upsertAssistantSession(AssistantSession session) async {
    final next = List<AssistantSession>.from(_assistantSessions);
    final idx = next.indexWhere((s) => s.id == session.id);
    if (idx >= 0) {
      next[idx] = session;
    } else {
      next.insert(0, session);
    }
    next.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _assistantSessions = next.take(30).toList();
    notifyListeners();
    await _repository.saveAssistantSessions(_assistantSessions);
  }

  Future<void> deleteAssistantSession(String sessionId) async {
    _assistantSessions =
        _assistantSessions.where((s) => s.id != sessionId).toList();
    notifyListeners();
    await _repository.saveAssistantSessions(_assistantSessions);
  }

  Future<AiAssistantReply> sendAiBillAssistantMessage({
    required List<AiAssistantTurn> history,
    required String userText,
    required List<AssistantAttachment> attachments,
    required AiThinkingEffort thinkingEffort,
    required bool includeVisionImages,
    bool forceVisionOverride = false,
    void Function(AiStreamProgress progress)? onProgress,
    String? modelOverride,
  }) {
    final effectiveConfig =
        (modelOverride != null && modelOverride.trim().isNotEmpty)
            ? _aiConfig.copyWith(model: modelOverride.trim())
            : _aiConfig;
    return _aiAssistantService.sendMessage(
      config: effectiveConfig,
      history: history,
      userText: userText,
      attachments: attachments,
      thinkingEffort: thinkingEffort,
      includeVisionImages: includeVisionImages,
      forceVisionOverride: forceVisionOverride,
      onProgress: onProgress,
      categories: _categories,
      paymentMethods: _paymentMethods,
      merchantRules: merchantRules,
      existingTransactions: _transactions,
    );
  }

  static const List<String> _ecommerceMultiCategoryKeywords = [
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
  ];

  /// 判断一笔账单是否属于「建议优先 AI 复核」的待整理记录：
  /// 1. 落在「其他支出」未归类；
  /// 2. 尚未通过 AI 复核确认（`!tx.aiReviewed`），且为泛化兜底商户或综合电商/商超支出；
  /// 经 AI 复核确认（含“无需修改”保持原准确分类）的非 other 账单会自动移出待整理队列，实现复核后待整理清零。
  static bool isPendingAiReviewTransaction(TransactionRecord tx) {
    final merchant = tx.merchant.trim();
    if (tx.categoryId == 'other') return true;
    if (tx.aiReviewed) return false;
    if (merchant.isEmpty ||
        merchant == '日常消费' ||
        merchant == '交易详情' ||
        merchant == '未知商户' ||
        merchant.endsWith('消费') ||
        merchant.endsWith('支出')) {
      return true;
    }
    if (tx.type == TransactionType.expense) {
      final key = TransactionDeduplicator.normalizeMerchantKey(merchant);
      if (key.contains('美团外卖') || key.contains('美团单车')) return false;
      if (_ecommerceMultiCategoryKeywords.any(key.contains)) {
        return true;
      }
    }
    return false;
  }

  /// 获取重复账单扫描所覆盖的目标账单集合。
  List<TransactionRecord> duplicateScanTransactions({
    AiReviewPeriodMode periodMode = AiReviewPeriodMode.all,
    DateTime? anchorMonth,
    int? anchorYear,
    DateTime? customStart,
    DateTime? customEnd,
  }) {
    return periodMode == AiReviewPeriodMode.all
        ? List<TransactionRecord>.unmodifiable(_transactions)
        : aiReviewCandidates(
            periodMode: periodMode,
            anchorMonth: anchorMonth,
            anchorYear: anchorYear,
            customStart: customStart,
            customEnd: customEnd,
            filterMode: AiReviewFilterMode.allInScope,
          );
  }

  /// 扫描账卷（可选指定范围）中的重复账单分组，支持一键合并清理。
  List<DuplicateGroup> findDuplicateGroups({
    AiReviewPeriodMode periodMode = AiReviewPeriodMode.all,
    DateTime? anchorMonth,
    int? anchorYear,
    DateTime? customStart,
    DateTime? customEnd,
    List<DuplicateVerdictPair> extraVerifiedPairs = const [],
  }) {
    final scoped = duplicateScanTransactions(
      periodMode: periodMode,
      anchorMonth: anchorMonth,
      anchorYear: anchorYear,
      customStart: customStart,
      customEnd: customEnd,
    );
    return TransactionDeduplicator.findDuplicateGroups(
      scoped,
      extraVerifiedPairs: extraVerifiedPairs,
    );
  }

  /// 在「重复账单清理」页面手动触发的深度重复扫描（本地四级规则 + 可选 AI 语义跨渠道判重）。
  /// 绝不静默删单，仅产出完整重复分组供用户核对并一键合并。
  Future<DuplicateDeepScanResult> scanDuplicateGroupsWithAi({
    AiReviewPeriodMode periodMode = AiReviewPeriodMode.all,
    DateTime? anchorMonth,
    int? anchorYear,
    DateTime? customStart,
    DateTime? customEnd,
    bool useAi = true,
  }) async {
    final scoped = duplicateScanTransactions(
      periodMode: periodMode,
      anchorMonth: anchorMonth,
      anchorYear: anchorYear,
      customStart: customStart,
      customEnd: customEnd,
    );
    if (scoped.length < 2) {
      return DuplicateDeepScanResult(
        scannedCount: scoped.length,
        ambiguousPairCount: 0,
        usedAi: false,
        aiSucceeded: true,
        groups: const [],
        extraVerifiedPairs: const [],
      );
    }

    final ambiguousPairs = TransactionDeduplicator.findAmbiguousDuplicatePairs(
      scoped,
      maxPairs: 24,
    );
    var usedAi = false;
    var aiSucceeded = true;
    var aiVerdicts = <DuplicateVerdictPair>[];

    if (useAi && _aiConfig.isReady && ambiguousPairs.isNotEmpty) {
      usedAi = true;
      try {
        aiVerdicts = await _parser.detectHighProbabilityDuplicates(
          candidatePairs: ambiguousPairs,
          config: _aiConfig,
        );
      } catch (_) {
        aiSucceeded = false;
        // AI 请求异常时，对「跨渠道 30 分钟内同精确金额」的高概率疑似对做保守兜底提示
        aiVerdicts = [
          for (final p in ambiguousPairs)
            if (p.a.source != p.b.source &&
                p.a.createdAt.difference(p.b.createdAt).abs() <=
                    const Duration(minutes: 30))
              DuplicateVerdictPair(
                idA: p.a.id,
                idB: p.b.id,
                reason: '跨渠道30分钟内同金额（高概率疑似，请核对）',
                highConfidence: false,
              ),
        ];
      }
    }

    final groups = TransactionDeduplicator.findDuplicateGroups(
      scoped,
      extraVerifiedPairs: aiVerdicts,
    );
    return DuplicateDeepScanResult(
      scannedCount: scoped.length,
      ambiguousPairCount: ambiguousPairs.length,
      usedAi: usedAi,
      aiSucceeded: aiSucceeded,
      groups: groups,
      extraVerifiedPairs: aiVerdicts,
    );
  }

  /// 原子合并清理选中的重复账单分组：保留并补全主保留项，将冗余副本写入删除墓碑并触发单次云同步。
  Future<({int groupsMerged, int removedCount})> mergeDuplicateGroups(
    List<DuplicateGroup> groups,
  ) async {
    if (groups.isEmpty) return (groupsMerged: 0, removedCount: 0);
    _localMutationEpoch++;

    final removeIds = <String>{};
    final updatedKeepers = <String, TransactionRecord>{};
    for (final g in groups) {
      updatedKeepers[g.keeper.id] = g.mergedKeeper;
      for (final d in g.duplicates) {
        if (d.id != g.keeper.id) {
          removeIds.add(d.id);
        }
      }
    }
    if (removeIds.isEmpty) return (groupsMerged: 0, removedCount: 0);

    final nextList = <TransactionRecord>[];
    for (final tx in _transactions) {
      if (removeIds.contains(tx.id)) continue;
      nextList.add(updatedKeepers[tx.id] ?? tx);
    }
    nextList.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _transactions = nextList;

    final nextDeleted = <String>{..._syncMeta.deletedIds, ...removeIds};
    _syncMeta = _syncMeta.copyWith(deletedIds: nextDeleted.toList());
    notifyListeners();

    await Future.wait([
      _repository.saveTransactions(_transactions),
      _repository.saveSyncMeta(_syncMeta),
    ]);
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
    return (groupsMerged: groups.length, removedCount: removeIds.length);
  }

  /// 账卷中出现过的所有年份（含当前年，按年份倒序）。
  List<int> get availableTransactionYears {
    final years = <int>{DateTime.now().year, _selectedMonth.year};
    for (final tx in _transactions) {
      years.add(tx.createdAt.year);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  /// 账卷中出现过的所有月份（含当前月与选中月，按时间倒序）。
  List<DateTime> get availableTransactionMonths {
    final keys = <int, DateTime>{};
    void addMonth(DateTime d) {
      final k = d.year * 100 + d.month;
      keys.putIfAbsent(k, () => DateTime(d.year, d.month));
    }

    addMonth(DateTime.now());
    addMonth(_selectedMonth);
    for (final tx in _transactions) {
      addMonth(tx.createdAt);
    }
    final list = keys.values.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  /// 按指定时间范围（按月 / 按年 / 自定义日期区间 / 全部）与筛选条件查询全部待复核账单（不截断单页条数）。
  List<TransactionRecord> aiReviewCandidates({
    required AiReviewPeriodMode periodMode,
    DateTime? anchorMonth,
    int? anchorYear,
    DateTime? customStart,
    DateTime? customEnd,
    AiReviewFilterMode filterMode = AiReviewFilterMode.pendingOnly,
  }) {
    final month = anchorMonth ?? _selectedMonth;
    final year = anchorYear ?? month.year;
    final startBound = customStart == null
        ? null
        : DateTime(customStart.year, customStart.month, customStart.day);
    final endBound = customEnd == null
        ? null
        : DateTime(
            customEnd.year,
            customEnd.month,
            customEnd.day,
            23,
            59,
            59,
            999,
          );

    final matched = _transactions.where((tx) {
      switch (periodMode) {
        case AiReviewPeriodMode.month:
          if (tx.createdAt.year != month.year ||
              tx.createdAt.month != month.month) {
            return false;
          }
        case AiReviewPeriodMode.year:
          if (tx.createdAt.year != year) return false;
        case AiReviewPeriodMode.customRange:
          if (startBound != null && tx.createdAt.isBefore(startBound)) {
            return false;
          }
          if (endBound != null && tx.createdAt.isAfter(endBound)) {
            return false;
          }
        case AiReviewPeriodMode.all:
          break;
      }

      switch (filterMode) {
        case AiReviewFilterMode.pendingOnly:
          return isPendingAiReviewTransaction(tx);
        case AiReviewFilterMode.withRawText:
          return tx.rawText.trim().isNotEmpty;
        case AiReviewFilterMode.allInScope:
          return true;
      }
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return matched;
  }

  /// 全部待整理账单（不再硬编码 15 笔单页截断）。
  List<TransactionRecord> get aiRefineCandidates => aiReviewCandidates(
        periodMode: AiReviewPeriodMode.all,
        filterMode: AiReviewFilterMode.pendingOnly,
      );

  /// 为缺少原始 OCR/短信文本的手记/导入账单构造结构化复核文本，以便 AI 结合商户、附注与支付渠道精准归类。
  String _buildAiReviewInputText(TransactionRecord tx) {
    final raw = tx.rawText.trim();
    if (raw.isNotEmpty) return raw;
    String pad(int n) => n.toString().padLeft(2, '0');
    final dt = tx.createdAt;
    final timeStr =
        '${dt.year}-${pad(dt.month)}-${pad(dt.day)} ${pad(dt.hour)}:${pad(dt.minute)}';
    final buf = StringBuffer()
      ..writeln('【历史账单复核】')
      ..writeln('类型：${tx.type == TransactionType.income ? "收入" : "支出"}')
      ..writeln('金额：¥${tx.amount.toStringAsFixed(2)}')
      ..writeln('商户/事由：${tx.merchant}')
      ..writeln('支付方式：${tx.paymentMethod}')
      ..writeln('当前分类：${tx.categoryName}')
      ..writeln('交易时间：$timeStr');
    if (tx.note.trim().isNotEmpty) {
      buf.writeln('附注：${tx.note.trim()}');
    }
    return buf.toString();
  }

  /// 尝试使用内置中文词库与熟客记忆在 0.1ms 内完成确定性本地校准（用于 AI 批量复核前置极速直出）。
  TransactionRecord? _tryLocalLexiconRefine(TransactionRecord tx) {
    const localParser = LocalPaymentParser();
    final combinedInput = [
      tx.merchant,
      if (tx.note.trim().isNotEmpty) tx.note.trim(),
      if (tx.rawText.trim().isNotEmpty) tx.rawText.trim(),
    ].join(' ');
    if (combinedInput.trim().isEmpty) return null;

    final cleanRules = <String, String>{
      for (final entry in merchantRules.entries)
        if (entry.value != 'other') entry.key: entry.value,
    };
    final parsed = localParser.parse(
      '$combinedInput ¥${tx.amount.toStringAsFixed(2)}',
      categories: _categories,
      referenceNow: tx.createdAt,
      merchantRules: cleanRules,
      preferAccountPaymentMethod: _aiConfig.preferAccountPaymentMethod,
    );

    // 1. 清洗商户名冗余前缀（如「扫二维码付款-给示例小吃店」→「示例小吃店」）
    final strippedMerchant = tx.merchant
        .trim()
        .replaceFirst(ChineseLedgerLexicon.merchantChannelPrefixPattern, '')
        .trim();
    final nextMerchant = strippedMerchant.length >= 2 &&
            strippedMerchant != tx.merchant.trim()
        ? strippedMerchant
        : tx.merchant;

    // 2. 若当前是「其他支出」或无具体渠道，且词库命中了明确分类/支付渠道则直接优化
    final matchedCat = _categories
        .where((c) => c.id == parsed.suggestedCategoryId && c.type == tx.type)
        .firstOrNull;
    final nextCat = (tx.categoryId == 'other' &&
            matchedCat != null &&
            matchedCat.id != 'other')
        ? matchedCat
        : findCategory(tx.categoryId);

    final lexMethod = ChineseLedgerLexicon.normalizePaymentMethodFromLexicon(
      tx.paymentMethod,
    );
    final nextMethod = (tx.paymentMethod.trim().isEmpty ||
            tx.paymentMethod.trim() == '其他支付')
        ? (parsed.paymentMethod != '其他支付'
            ? parsed.paymentMethod
            : tx.paymentMethod)
        : (lexMethod ?? tx.paymentMethod);

    final changed = nextCat.id != tx.categoryId ||
        nextMerchant != tx.merchant ||
        nextMethod != tx.paymentMethod;
    if (!changed) return null;

    return tx.copyWith(
      categoryId: nextCat.id,
      categoryName: nextCat.name,
      merchant: nextMerchant,
      paymentMethod: nextMethod,
      aiReviewed: nextCat.id != 'other',
      updatedAt: DateTime.now(),
    );
  }

  /// 对用户指定的任意范围账单列表执行高速 AI 复核：
  /// - 支持可选「本地词库前置 0ms 校准」（`useLocalFastPass`）
  /// - 剩余账单自动按 `batchSize`（默认 16 笔/批）打包并以 `concurrency`（默认 3 并发）并行请求 AI，比逐笔串行提速 20~50 倍
  /// - 复核结束后自动联合「四级规则引擎 + AI 语义判重」扫描区间内高概率重复账单，放入 `summary.detectedDuplicates` 交由用户确认去重（绝不静默误删）
  /// - 支持 `cancelSignal` 毫秒级即时中断等待，已完成的批次结果安全保留并支持逐笔撤销。
  Future<AiReviewBatchSummary> reviewTransactionsWithAi({
    required List<TransactionRecord> targets,
    List<TransactionRecord>? duplicateScanScope,
    bool detectDuplicates = true,
    AiParserConfig? configOverride,
    bool Function()? shouldCancel,
    Future<void>? cancelSignal,
    bool useLocalFastPass = false,
    int batchSize = 16,
    int concurrency = 3,
    void Function(String statusMessage)? onStageMessage,
    void Function(
      int current,
      int total,
      TransactionRecord tx,
      AiReviewItemResult? lastResult,
    )? onProgress,
  }) async {
    final cfg = configOverride ?? _aiConfig;
    if (!cfg.hasCredentials) {
      throw Exception('请先填写 AI Base URL 和 API Key');
    }
    if (targets.isEmpty) {
      return const AiReviewBatchSummary(
        totalSelected: 0,
        processed: 0,
        updated: 0,
        unchanged: 0,
        failed: 0,
        cancelled: false,
        results: [],
      );
    }

    var updated = 0;
    var unchanged = 0;
    var failed = 0;
    var cancelled = false;
    final results = <AiReviewItemResult>[];
    var completedCount = 0;
    var persistChain = Future<void>.value();

    /// 将并发 AI worker 产出的账单批量写盘严格串行化，防止多协程同时落盘竞争。
    Future<void> persistBatchSerialized(List<TransactionRecord> batch) {
      if (batch.isEmpty) return Future<void>.value();
      final next = persistChain.then(
        (_) => addTransactionsBatch(batch, learnMerchantRules: false),
      );
      persistChain = next.catchError((_) {});
      return next;
    }

    Future<void> persistSingleSerialized(TransactionRecord record) {
      final next = persistChain.then((_) => addOrUpdateTransaction(record));
      persistChain = next.catchError((_) {});
      return next;
    }

    bool isCancelled() => shouldCancel?.call() == true;

    /// 复核完成后对区间账单执行「四级规则 + AI 语义高概率重复」联合扫描（绝不自动删单，仅产出待确认清单）。
    Future<List<DuplicateGroup>> scanHighProbabilityDuplicates() async {
      if (!detectDuplicates || cancelled || isCancelled()) {
        return const [];
      }
      final latestById = {for (final tx in _transactions) tx.id: tx};
      late final List<TransactionRecord> freshScope;
      if (duplicateScanScope != null && duplicateScanScope.isNotEmpty) {
        final seenIds = <String>{};
        freshScope = <TransactionRecord>[];
        for (final tx in duplicateScanScope) {
          if (seenIds.add(tx.id)) {
            freshScope.add(latestById[tx.id] ?? tx);
          }
        }
        for (final tx in targets) {
          if (seenIds.add(tx.id)) {
            freshScope.add(latestById[tx.id] ?? tx);
          }
        }
      } else {
        DateTime? minDt;
        DateTime? maxDt;
        for (final tx in targets) {
          final cur = latestById[tx.id] ?? tx;
          if (minDt == null || cur.createdAt.isBefore(minDt)) {
            minDt = cur.createdAt;
          }
          if (maxDt == null || cur.createdAt.isAfter(maxDt)) {
            maxDt = cur.createdAt;
          }
        }
        if (minDt == null || maxDt == null) return const [];
        final low = minDt.subtract(const Duration(hours: 24));
        final high = maxDt.add(const Duration(hours: 24));
        freshScope = _transactions
            .where((t) => !t.createdAt.isBefore(low) && !t.createdAt.isAfter(high))
            .toList();
      }

      if (freshScope.length < 2) return const [];

      final ambiguousPairs = TransactionDeduplicator.findAmbiguousDuplicatePairs(
        freshScope,
        maxPairs: 24,
      );

      var aiVerdicts = <DuplicateVerdictPair>[];
      var aiCheckedOk = false;
      if (ambiguousPairs.isNotEmpty && !isCancelled()) {
        onStageMessage?.call(
          '正在核查 ${ambiguousPairs.length} 组高概率疑似重复账单…',
        );
        try {
          final dupFuture = _parser.detectHighProbabilityDuplicates(
            candidatePairs: ambiguousPairs,
            config: cfg,
          );
          if (cancelSignal != null) {
            final raced = await Future.any<List<DuplicateVerdictPair>?>([
              dupFuture,
              cancelSignal.then((_) => null),
            ]);
            if (raced != null) {
              aiVerdicts = raced;
              aiCheckedOk = true;
            }
          } else {
            aiVerdicts = await dupFuture;
            aiCheckedOk = true;
          }
        } catch (_) {
          aiCheckedOk = false;
        }
      }

      // 若 AI 判重请求因网络/兼容未返回结果，对「跨渠道 30 分钟内同精确金额」的高概率疑似对兜底提示用户核对
      if (!aiCheckedOk && ambiguousPairs.isNotEmpty) {
        aiVerdicts = [
          for (final p in ambiguousPairs)
            if (p.a.source != p.b.source &&
                p.a.createdAt.difference(p.b.createdAt).abs() <=
                    const Duration(minutes: 30))
              DuplicateVerdictPair(
                idA: p.a.id,
                idB: p.b.id,
                reason: '跨渠道30分钟内同金额（高概率疑似，请核对）',
                highConfidence: false,
              ),
        ];
      }

      return TransactionDeduplicator.findDuplicateGroups(
        freshScope,
        extraVerifiedPairs: aiVerdicts,
      );
    }

    // 阶段 0（可选）：本地 420+ 中文词库 0ms 预整理，直接把明确命中的「其他支出」本地秒校，省去无谓网络往返
    final aiQueue = <TransactionRecord>[];
    if (useLocalFastPass) {
      final localUpdates = <TransactionRecord>[];
      for (final tx in targets) {
        if (isCancelled()) {
          cancelled = true;
          break;
        }
        final refined = _tryLocalLexiconRefine(tx);
        if (refined != null && refined.categoryId != 'other') {
          localUpdates.add(refined);
          final res = AiReviewItemResult(
            before: tx,
            after: refined,
            usedAi: false,
            changed: true,
            failed: false,
            diagnostic: '本地词库极速校准',
            elapsed: Duration.zero,
          );
          results.add(res);
          updated++;
          completedCount++;
          onProgress?.call(completedCount, targets.length, tx, res);
        } else {
          aiQueue.add(tx);
        }
      }
      if (localUpdates.isNotEmpty) {
        await addTransactionsBatch(localUpdates, learnMerchantRules: false);
      }
    } else {
      aiQueue.addAll(targets);
    }

    if (cancelled || aiQueue.isEmpty) {
      final detectedDups = await scanHighProbabilityDuplicates();
      return AiReviewBatchSummary(
        totalSelected: targets.length,
        processed: results.length,
        updated: updated,
        unchanged: unchanged,
        failed: failed,
        cancelled: cancelled,
        results: results,
        detectedDuplicates: detectedDups,
      );
    }

    final cleanReviewRules = <String, String>{
      for (final entry in merchantRules.entries)
        if (entry.value != 'other') entry.key: entry.value,
    };

    // 单笔回退执行器（用于小批量 <= 2 笔、或个别中转站未按批量 JSON 数组返回时的无缝兜底）
    Future<void> runSequentialItems(List<TransactionRecord> slice) async {
      for (final tx in slice) {
        if (isCancelled()) {
          cancelled = true;
          return;
        }
        onProgress?.call(completedCount + 1, targets.length, tx, null);
        final sw = Stopwatch()..start();
        final reviewInput = _buildAiReviewInputText(tx);
        final perTxRules = <String, String>{
          for (final entry in cleanReviewRules.entries)
            if (entry.key !=
                TransactionDeduplicator.normalizeMerchantKey(tx.merchant))
              entry.key: entry.value,
        };
        final parseFuture = _parser.parse(
          rawText: reviewInput,
          config: cfg,
          categories: _categories,
          paymentMethods: _paymentMethods,
          referenceNow: tx.createdAt,
          merchantRules: perTxRules,
          recentTransactions: _transactions,
          forceAi: true,
        );
        ParsedPayment? parsed;
        if (cancelSignal != null) {
          parsed = await Future.any<ParsedPayment?>([
            parseFuture,
            cancelSignal.then((_) => null),
          ]);
        } else {
          parsed = await parseFuture;
        }
        sw.stop();

        if (parsed == null || (cancelSignal != null && isCancelled())) {
          cancelled = true;
          return;
        }

        AiReviewItemResult itemRes;
        if (!parsed.usedAi) {
          failed++;
          itemRes = AiReviewItemResult(
            before: tx,
            after: null,
            usedAi: false,
            changed: false,
            failed: true,
            diagnostic: parsed.diagnostic.isNotEmpty
                ? parsed.diagnostic
                : 'AI 暂未返回有效结果',
            elapsed: sw.elapsed,
          );
        } else {
          final cat = _categories
                  .where(
                    (c) =>
                        c.id == parsed!.suggestedCategoryId &&
                        c.type == tx.type,
                  )
                  .firstOrNull ??
              findCategory(tx.categoryId);
          final nextMerchant = parsed.merchant.trim().isNotEmpty
              ? parsed.merchant.trim()
              : tx.merchant;
          final nextMethod = parsed.paymentMethod.trim().isNotEmpty &&
                  parsed.paymentMethod.trim() != '其他支付'
              ? parsed.paymentMethod.trim()
              : tx.paymentMethod;
          final nextNote = tx.note.trim().isNotEmpty ? tx.note : parsed.note;

          final changed = cat.id != tx.categoryId ||
              nextMerchant != tx.merchant ||
              nextMethod != tx.paymentMethod ||
              nextNote != tx.note;
          if (changed) {
            final nextRecord = tx.copyWith(
              categoryId: cat.id,
              categoryName: cat.name,
              merchant: nextMerchant,
              paymentMethod: nextMethod,
              note: nextNote,
              aiReviewed: cat.id != 'other',
              updatedAt: DateTime.now(),
            );
            await persistSingleSerialized(nextRecord);
            updated++;
            itemRes = AiReviewItemResult(
              before: tx,
              after: nextRecord,
              usedAi: true,
              changed: true,
              failed: false,
              diagnostic: parsed.diagnostic,
              elapsed: sw.elapsed,
            );
          } else {
            if (!tx.aiReviewed &&
                tx.categoryId != 'other' &&
                isPendingAiReviewTransaction(tx)) {
              await persistSingleSerialized(
                tx.copyWith(aiReviewed: true, updatedAt: DateTime.now()),
              );
            }
            unchanged++;
            itemRes = AiReviewItemResult(
              before: tx,
              after: null,
              usedAi: true,
              changed: false,
              failed: false,
              diagnostic: parsed.diagnostic,
              elapsed: sw.elapsed,
            );
          }
        }
        results.add(itemRes);
        completedCount++;
        onProgress?.call(completedCount, targets.length, tx, itemRes);
        if (isCancelled()) {
          cancelled = true;
          return;
        }
      }
    }

    // 批量 <= 2 笔或调用方显式要求单笔批大小时走单笔模式；否则启用高并发多笔打包批处理
    final effectiveBatchSize = batchSize.clamp(1, 30);
    if (effectiveBatchSize <= 1 || aiQueue.length <= 2) {
      await runSequentialItems(aiQueue);
    } else {
      final chunks = <List<TransactionRecord>>[];
      for (var i = 0; i < aiQueue.length; i += effectiveBatchSize) {
        final end = (i + effectiveBatchSize).clamp(0, aiQueue.length);
        chunks.add(aiQueue.sublist(i, end));
      }

      final workerCount = concurrency.clamp(1, 4);
      var nextChunkIdx = 0;

      Future<void> worker() async {
        while (true) {
          if (isCancelled()) {
            cancelled = true;
            return;
          }
          final idx = nextChunkIdx;
          if (idx >= chunks.length) return;
          nextChunkIdx++;

          final chunk = chunks[idx];
          onProgress?.call(
            (completedCount + 1).clamp(1, targets.length),
            targets.length,
            chunk.first,
            null,
          );

          final sw = Stopwatch()..start();
          Map<String, BatchReviewSuggestion>? batchSuggestions;
          String? batchErr;
          try {
            final batchFuture = _parser.batchReviewTransactions(
              batch: chunk,
              config: cfg,
              categories: _categories,
              paymentMethods: _paymentMethods,
              merchantRules: cleanReviewRules,
            );
            if (cancelSignal != null) {
              batchSuggestions = await Future.any<Map<String, BatchReviewSuggestion>?>([
                batchFuture,
                cancelSignal.then((_) => null),
              ]);
            } else {
              batchSuggestions = await batchFuture;
            }
          } catch (e) {
            batchErr = '$e';
          }
          sw.stop();

          if (cancelSignal != null &&
              (isCancelled() ||
                  (batchSuggestions == null && batchErr == null))) {
            cancelled = true;
            return;
          }

          // 若该批返回空（例如老旧中转站不认识批量数组格式），无缝降级为逐笔调用，不丢账单
          if (batchSuggestions == null || batchSuggestions.isEmpty) {
            if (batchErr == null || chunk.length <= 4) {
              await runSequentialItems(chunk);
              continue;
            }
            for (final tx in chunk) {
              final itemRes = AiReviewItemResult(
                before: tx,
                after: null,
                usedAi: false,
                changed: false,
                failed: true,
                diagnostic: batchErr,
                elapsed: sw.elapsed,
              );
              results.add(itemRes);
              failed++;
              completedCount++;
              onProgress?.call(completedCount, targets.length, tx, itemRes);
            }
            continue;
          }

          final perItemElapsed = Duration(
            milliseconds:
                (sw.elapsedMilliseconds / chunk.length).round().clamp(1, 60000),
          );
          final toSave = <TransactionRecord>[];
          final missing = <TransactionRecord>[];

          for (final tx in chunk) {
            final sug = batchSuggestions[tx.id];
            if (sug == null) {
              missing.add(tx);
              continue;
            }
            final cat = _categories
                    .where((c) => c.id == sug.categoryId && c.type == tx.type)
                    .firstOrNull ??
                findCategory(tx.categoryId);
            final nextMerchant =
                sug.merchant.trim().isNotEmpty ? sug.merchant.trim() : tx.merchant;
            final nextMethod = sug.paymentMethod.trim().isNotEmpty &&
                    sug.paymentMethod.trim() != '其他支付'
                ? sug.paymentMethod.trim()
                : tx.paymentMethod;
            final nextNote = tx.note.trim().isNotEmpty ? tx.note : sug.note;

            final changed = cat.id != tx.categoryId ||
                nextMerchant != tx.merchant ||
                nextMethod != tx.paymentMethod ||
                nextNote != tx.note;
            if (changed) {
              final nextRecord = tx.copyWith(
                categoryId: cat.id,
                categoryName: cat.name,
                merchant: nextMerchant,
                paymentMethod: nextMethod,
                note: nextNote,
                aiReviewed: cat.id != 'other',
                updatedAt: DateTime.now(),
              );
              toSave.add(nextRecord);
              updated++;
              final itemRes = AiReviewItemResult(
                before: tx,
                after: nextRecord,
                usedAi: true,
                changed: true,
                failed: false,
                diagnostic: '批量 AI 校准（${cfg.model}）',
                elapsed: perItemElapsed,
              );
              results.add(itemRes);
              completedCount++;
              onProgress?.call(completedCount, targets.length, tx, itemRes);
            } else {
              if (!tx.aiReviewed &&
                  tx.categoryId != 'other' &&
                  isPendingAiReviewTransaction(tx)) {
                toSave.add(
                  tx.copyWith(aiReviewed: true, updatedAt: DateTime.now()),
                );
              }
              unchanged++;
              final itemRes = AiReviewItemResult(
                before: tx,
                after: null,
                usedAi: true,
                changed: false,
                failed: false,
                diagnostic: '批量 AI 校准（${cfg.model}）',
                elapsed: perItemElapsed,
              );
              results.add(itemRes);
              completedCount++;
              onProgress?.call(completedCount, targets.length, tx, itemRes);
            }
          }

          if (toSave.isNotEmpty) {
            await persistBatchSerialized(toSave);
          }
          if (missing.isNotEmpty && !isCancelled()) {
            await runSequentialItems(missing);
          }
        }
      }

      await Future.wait(
        List.generate(
          workerCount < chunks.length ? workerCount : chunks.length,
          (_) => worker(),
        ),
      );
    }

    final detectedDups = await scanHighProbabilityDuplicates();
    return AiReviewBatchSummary(
      totalSelected: targets.length,
      processed: results.length,
      updated: updated,
      unchanged: unchanged,
      failed: failed,
      cancelled: cancelled,
      results: results,
      detectedDuplicates: detectedDups,
    );
  }

  /// 撤销单笔 AI 复核变更，恢复为复核前快照。
  Future<void> revertReviewedTransaction(TransactionRecord original) async {
    await addOrUpdateTransaction(original.copyWith(updatedAt: DateTime.now()));
  }

  /// 兼容旧接口：批量调用远程 AI 重新整理全部待复核账单。
  Future<({int scanned, int updated, int failed})>
      batchRefinePendingTransactionsWithAi({
    AiParserConfig? configOverride,
    void Function(int current, int total, String merchant)? onProgress,
  }) async {
    final summary = await reviewTransactionsWithAi(
      targets: aiRefineCandidates,
      configOverride: configOverride,
      onProgress: (cur, total, tx, _) =>
          onProgress?.call(cur, total, tx.merchant),
    );
    return (
      scanned: summary.processed,
      updated: summary.updated,
      failed: summary.failed,
    );
  }

  String exportCurrentMonthCsv() => _repository.exportCsv(monthTransactions);

  String exportAllCsv() => _repository.exportCsv(_transactions);

  static const String _configTransferPrefix = 'HAILEDGER_CFG_V1:';

  /// 生成跨设备一键迁移口令（含 WebDAV 与 AI 接口配置，用于向另一台手机快速导入）。
  String exportTransferConfigToken() {
    final cloudMap = _cloudConfig.toJson()..remove('lastSyncedAt');
    final payload = <String, dynamic>{
      'v': 1,
      'ai': _aiConfig.toJson(),
      'cloud': cloudMap,
    };
    final encoded = base64Url.encode(utf8.encode(jsonEncode(payload)));
    return '$_configTransferPrefix$encoded';
  }

  /// 导入跨设备配置迁移口令（同时双写进本地文件与 iOS Keychain，并在 WebDAV 就绪时自动拉取云端账单）。
  Future<String> importTransferConfigToken(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw Exception('请先粘贴配置迁移口令');
    }

    String jsonStr;
    final prefixIdx = trimmed.indexOf(_configTransferPrefix);
    if (prefixIdx >= 0) {
      var token = trimmed
          .substring(prefixIdx + _configTransferPrefix.length)
          .replaceAll(RegExp(r'\s+'), '');
      final pad = token.length % 4;
      if (pad != 0) {
        token = token.padRight(token.length + (4 - pad), '=');
      }
      try {
        jsonStr = utf8.decode(base64Url.decode(token));
      } catch (_) {
        throw Exception('配置口令解码失败，请确认已完整复制');
      }
    } else if (trimmed.startsWith('{')) {
      jsonStr = trimmed;
    } else {
      throw Exception('无法识别的口令格式（应以 HAILEDGER_CFG_V1: 开头）');
    }

    dynamic decodedAny;
    try {
      decodedAny = jsonDecode(jsonStr);
    } catch (_) {
      throw Exception('配置内容解析失败，请重新复制导出');
    }
    if (decodedAny is! Map<String, dynamic>) {
      throw Exception('配置结构无效');
    }

    final importedParts = <String>[];
    final rawAi = decodedAny['ai'];
    if (rawAi is Map<String, dynamic>) {
      final ai = AiParserConfig.fromJson(rawAi);
      await saveAiConfig(ai);
      if (ai.hasCredentials) {
        importedParts.add('AI（${ai.model}）');
      }
    }

    final rawCloud = decodedAny['cloud'];
    var cloudReady = false;
    if (rawCloud is Map<String, dynamic>) {
      final cloud = CloudSyncConfig.fromJson(rawCloud);
      await saveCloudConfig(cloud);
      cloudReady = cloud.isReady;
      if (cloud.webdavUrl.trim().isNotEmpty &&
          cloud.username.trim().isNotEmpty) {
        importedParts.add('WebDAV');
      }
    }

    if (importedParts.isEmpty) {
      throw Exception('口令中未包含有效的 WebDAV 或 AI 配置');
    }

    if (cloudReady) {
      unawaited(syncWithCloud(silent: true));
    }

    return '已导入 ${importedParts.join(" + ")} 配置并写入防丢安全存储'
        '${cloudReady ? "，正在同步云端账单" : ""}';
  }

  Future<void> seedDemoData() async {
    final now = DateTime.now();
    final samples = [
      TransactionRecord(
        id: 'demo_${now.microsecondsSinceEpoch}_1',
        amount: 18.90,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '瑞幸咖啡(科技园店)',
        paymentMethod: '微信支付',
        note: '生椰拿铁',
        source: TransactionSource.screenshot,
        rawText: '微信支付\n支付成功\n瑞幸咖啡(科技园店)\n¥18.90',
        createdAt: now.subtract(const Duration(hours: 2)),
      ),
      TransactionRecord(
        id: 'demo_${now.microsecondsSinceEpoch}_2',
        amount: 34.50,
        type: TransactionType.expense,
        categoryId: 'transport',
        categoryName: '交通出行',
        merchant: '滴滴出行',
        paymentMethod: '招商银行',
        note: '加班打车回家',
        source: TransactionSource.notification,
        rawText: '【招商银行】您尾号8821信用卡消费人民币34.50元，商户：滴滴出行。',
        createdAt: now.subtract(const Duration(hours: 6)),
      ),
      TransactionRecord(
        id: 'demo_${now.microsecondsSinceEpoch}_3',
        amount: 129.00,
        type: TransactionType.expense,
        categoryId: 'shopping',
        categoryName: '日用购物',
        merchant: '京东自营超市',
        paymentMethod: '京东白条',
        note: '抽纸与洗衣液',
        source: TransactionSource.screenshot,
        rawText: '京东支付\n支付成功\n京东自营超市\n实付款 ¥129.00',
        createdAt: now.subtract(const Duration(days: 1, hours: 3)),
      ),
      TransactionRecord(
        id: 'demo_${now.microsecondsSinceEpoch}_4',
        amount: 42.00,
        type: TransactionType.expense,
        categoryId: 'food',
        categoryName: '餐饮美食',
        merchant: '美团外卖·老乡鸡',
        paymentMethod: '支付宝花呗',
        note: '工作午餐',
        source: TransactionSource.screenshot,
        rawText: '支付宝\n付款成功\n美团外卖·老乡鸡\n¥42.00',
        createdAt: now.subtract(const Duration(days: 2, hours: 5)),
      ),
      TransactionRecord(
        id: 'demo_${now.microsecondsSinceEpoch}_5',
        amount: 68.00,
        type: TransactionType.expense,
        categoryId: 'entertainment',
        categoryName: '休闲娱乐',
        merchant: '猫眼电影',
        paymentMethod: 'Apple Pay',
        note: '周末电影票',
        source: TransactionSource.applePay,
        rawText: 'Apple Pay 交易：猫眼电影 ¥68.00',
        createdAt: now.subtract(const Duration(days: 3, hours: 1)),
      ),
    ];

    _localMutationEpoch++;
    for (final sample in samples) {
      _transactions.insert(0, sample);
    }
    _transactions.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    notifyListeners();
    await _repository.saveTransactions(_transactions);
    _notifyNativeWidgetsAndWatch();
    _scheduleAutoSync();
  }
}
