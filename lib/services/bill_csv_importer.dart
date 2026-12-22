import '../models/ledger_models.dart';
import 'chinese_ledger_lexicon.dart';
import 'local_payment_parser.dart';
import 'transaction_deduplicator.dart';

enum BillCsvSourceFormat {
  wechat('微信支付账单'),
  alipay('支付宝账单'),
  haiLedger('海先生账卷 CSV'),
  screenshotBatch('相册截屏批量识账'),
  unknown('未知格式');

  const BillCsvSourceFormat(this.label);
  final String label;
}

class CsvImportDraftItem {
  CsvImportDraftItem({
    required this.amount,
    required this.type,
    required this.merchant,
    required this.paymentMethod,
    required this.categoryId,
    required this.categoryName,
    required this.occurredAt,
    required this.note,
    required this.orderId,
    required this.rawLine,
    required this.isDuplicate,
    required this.duplicateReason,
    required this.selected,
  });

  final double amount;
  final TransactionType type;
  final String merchant;
  final String paymentMethod;
  String categoryId;
  String categoryName;
  final DateTime occurredAt;
  final String note;
  final String orderId;
  final String rawLine;
  final bool isDuplicate;
  final String duplicateReason;
  bool selected;

  TransactionRecord toRecord(String uniqueSuffix) {
    final raw = orderId.isNotEmpty
        ? '$rawLine\n交易单号: $orderId'
        : rawLine;
    return TransactionRecord(
      id: 'csv_${occurredAt.millisecondsSinceEpoch}_$uniqueSuffix',
      amount: amount,
      type: type,
      categoryId: categoryId,
      categoryName: categoryName,
      merchant: merchant,
      paymentMethod: paymentMethod,
      note: note,
      source: TransactionSource.csvImport,
      rawText: raw,
      createdAt: occurredAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'amount': amount,
        'type': type.wireValue,
        'merchant': merchant,
        'paymentMethod': paymentMethod,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'occurredAt': occurredAt.toIso8601String(),
        'note': note,
        'orderId': orderId,
        'rawLine': rawLine,
        'isDuplicate': isDuplicate,
        'duplicateReason': duplicateReason,
        'selected': selected,
      };

  factory CsvImportDraftItem.fromJson(Map<String, dynamic> json) {
    return CsvImportDraftItem(
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      type: TransactionType.fromWire(json['type'] as String?),
      merchant: (json['merchant'] as String?) ?? '日常消费',
      paymentMethod: (json['paymentMethod'] as String?) ?? '其他支付',
      categoryId: (json['categoryId'] as String?) ?? 'other',
      categoryName: (json['categoryName'] as String?) ?? '其他支出',
      occurredAt: DateTime.tryParse((json['occurredAt'] as String?) ?? '') ??
          DateTime.now(),
      note: (json['note'] as String?) ?? '',
      orderId: (json['orderId'] as String?) ?? '',
      rawLine: (json['rawLine'] as String?) ?? '',
      isDuplicate: json['isDuplicate'] == true,
      duplicateReason: (json['duplicateReason'] as String?) ?? '',
      selected: json['selected'] != false,
    );
  }
}

class BillCsvImportPreview {
  const BillCsvImportPreview({
    required this.format,
    required this.items,
    required this.skippedNeutralCount,
    required this.skippedClosedCount,
    required this.duplicateCount,
    this.errorMessage,
  });

  final BillCsvSourceFormat format;
  final List<CsvImportDraftItem> items;
  final int skippedNeutralCount;
  final int skippedClosedCount;
  final int duplicateCount;
  final String? errorMessage;

  int get newCount => items.where((i) => !i.isDuplicate).length;
}

/// 微信支付 / 支付宝 / 海先生自有 CSV 账单解析与智能去重导入引擎。
class BillCsvImporter {
  const BillCsvImporter({
    LocalPaymentParser? parser,
  }) : _parser = parser ?? const LocalPaymentParser();

  final LocalPaymentParser _parser;

  static const Map<String, String> _alipayCategoryMap = {
    '餐饮美食': 'food',
    '餐饮': 'food',
    '服饰装扮': 'shopping',
    '日用百货': 'shopping',
    '数码电器': 'shopping',
    '母婴亲子': 'shopping',
    '美容美发': 'shopping',
    '交通出行': 'transport',
    '爱车养车': 'transport',
    '住房物业': 'housing',
    '充值缴费': 'housing',
    '家居家装': 'housing',
    '生活服务': 'housing',
    '文化休闲': 'entertainment',
    '运动户外': 'entertainment',
    '酒店旅游': 'entertainment',
    '医疗健康': 'medical',
    '教育培训': 'education',
    '书籍音像': 'education',
    '转账红包': 'social',
    '亲友代付': 'social',
    '公益捐赠': 'social',
  };

  BillCsvImportPreview parseCsv({
    required String csvContent,
    required List<TransactionRecord> existingTransactions,
    required List<ExpenseCategory> categories,
    List<PaymentMethodItem> paymentMethods = kDefaultPaymentMethods,
    bool preferAccountPaymentMethod = true,
    Map<String, String> merchantRules = const {},
  }) {
    final cleaned = csvContent.replaceFirst('\uFEFF', '').trim();
    if (cleaned.isEmpty) {
      return const BillCsvImportPreview(
        format: BillCsvSourceFormat.unknown,
        items: [],
        skippedNeutralCount: 0,
        skippedClosedCount: 0,
        duplicateCount: 0,
        errorMessage: 'CSV 内容为空，请先选择微信或支付宝导出的账单 CSV 文件。',
      );
    }

    final rows = _parseCsvRows(cleaned);
    var headerIdx = -1;
    var format = BillCsvSourceFormat.unknown;

    for (var i = 0; i < rows.length && i < 40; i++) {
      final headerLine = rows[i].map((c) => c.trim()).toList();
      if (_isWeChatHeader(headerLine)) {
        headerIdx = i;
        format = BillCsvSourceFormat.wechat;
        break;
      }
      if (_isAlipayHeader(headerLine)) {
        headerIdx = i;
        format = BillCsvSourceFormat.alipay;
        break;
      }
      if (_isHaiLedgerHeader(headerLine)) {
        headerIdx = i;
        format = BillCsvSourceFormat.haiLedger;
        break;
      }
    }

    if (headerIdx == -1 || format == BillCsvSourceFormat.unknown) {
      return const BillCsvImportPreview(
        format: BillCsvSourceFormat.unknown,
        items: [],
        skippedNeutralCount: 0,
        skippedClosedCount: 0,
        duplicateCount: 0,
        errorMessage: '未识别到微信支付、支付宝或海先生账单表头，请确认导入的是官方导出的 CSV 文件。',
      );
    }

    final headers = rows[headerIdx].map((c) => c.trim()).toList();
    final colMap = <String, int>{
      for (var i = 0; i < headers.length; i++) headers[i]: i,
    };

    final items = <CsvImportDraftItem>[];
    final runningExisting = List<TransactionRecord>.from(existingTransactions);
    var skippedNeutral = 0;
    var skippedClosed = 0;
    var duplicateCount = 0;

    for (var r = headerIdx + 1; r < rows.length; r++) {
      final row = rows[r];
      if (row.every((c) => c.trim().isEmpty)) continue;

      String cell(List<String> keys) {
        for (final key in keys) {
          final idx = colMap[key];
          if (idx != null && idx < row.length) {
            return row[idx].trim();
          }
        }
        return '';
      }

      final rawTime = cell(['交易时间', '交易创建时间', '时间']);
      final occurredAt = _parseTimestamp(rawTime);
      if (occurredAt == null) continue;

      final status = cell(['当前状态', '交易状态', '资金状态']);
      if (_isClosedStatus(status)) {
        skippedClosed++;
        continue;
      }

      final direction = cell(['收/支', '类型']);
      if (_isNeutralDirection(direction)) {
        skippedNeutral++;
        continue;
      }

      final type = _parseDirection(direction, status);
      final rawAmount = cell(['金额(元)', '金额（元）', '金额']);
      final amount = _parseAmount(rawAmount);
      if (amount == null || amount <= 0) continue;

      final counterparty = cell(['交易对方', '商户']);
      final product = cell(['商品', '商品说明', '商品名称']);
      final rawCategory = cell(['交易分类', '分类', '交易类型']);
      final rawMethod = cell(['支付方式', '收/付款方式']);
      final orderId =
          cell(['交易单号', '交易订单号', '订单号']).replaceAll(RegExp(r'\s+'), '');
      final rawNote = cell(['备注']);

      // 拦截微信/支付宝内部划转（如零钱提现、信用卡还款、转入零钱通/余额宝），即使收/支列未标「/」也不算重复支出
      if (ChineseLedgerLexicon.isNeutralTransferText(
        '$rawCategory $counterparty $product',
      )) {
        skippedNeutral++;
        continue;
      }

      final merchant = _resolveMerchant(
        counterparty: counterparty,
        product: product,
        rawCategory: rawCategory,
        format: format,
      );
      final paymentMethod = _resolvePaymentMethod(
        rawMethod: rawMethod,
        format: format,
        availableMethods: paymentMethods,
        preferAccount: preferAccountPaymentMethod,
      );
      final note = _resolveNote(
        product: product,
        merchant: merchant,
        rawNote: rawNote,
        rawCategory: rawCategory,
        status: status,
        type: type,
      );

      final cat = _resolveCategory(
        merchant: merchant,
        product: product,
        rawCategory: rawCategory,
        rawNote: rawNote,
        type: type,
        categories: categories,
        merchantRules: merchantRules,
      );

      final rawSummary = '${format.label} $merchant $product ¥${amount.toStringAsFixed(2)}';
      final dup = TransactionDeduplicator.findDuplicate(
        existing: runningExisting,
        amount: amount,
        type: type,
        occurredAt: occurredAt,
        merchant: merchant,
        rawText: rawSummary,
        orderId: orderId,
        incomingSource: TransactionSource.csvImport,
      );

      final isDup = dup != null;
      if (isDup) {
        duplicateCount++;
      }

      final draft = CsvImportDraftItem(
        amount: amount,
        type: type,
        merchant: merchant,
        paymentMethod: paymentMethod,
        categoryId: cat.id,
        categoryName: cat.name,
        occurredAt: occurredAt,
        note: note,
        orderId: orderId,
        rawLine: rawSummary,
        isDuplicate: isDup,
        duplicateReason: dup == null ? '' : dup.reason,
        selected: !isDup,
      );
      items.add(draft);
      if (!isDup) {
        runningExisting.add(draft.toRecord('preview_$r'));
      }
    }

    items.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

    return BillCsvImportPreview(
      format: format,
      items: items,
      skippedNeutralCount: skippedNeutral,
      skippedClosedCount: skippedClosed,
      duplicateCount: duplicateCount,
    );
  }

  bool _isWeChatHeader(List<String> cols) {
    return cols.contains('交易时间') &&
        cols.contains('交易类型') &&
        cols.contains('交易对方') &&
        cols.contains('收/支');
  }

  bool _isAlipayHeader(List<String> cols) {
    return (cols.contains('交易时间') || cols.contains('交易创建时间')) &&
        cols.contains('交易对方') &&
        cols.contains('收/支') &&
        (cols.contains('交易分类') ||
            cols.contains('商品说明') ||
            cols.contains('商品名称'));
  }

  bool _isHaiLedgerHeader(List<String> cols) {
    return cols.contains('时间') &&
        cols.contains('类型') &&
        cols.contains('分类') &&
        cols.contains('金额') &&
        cols.contains('商户');
  }

  bool _isClosedStatus(String status) {
    if (status.isEmpty) return false;
    return RegExp(r'交易关闭|已关闭|未支付|等待付款|退款关闭|已撤销|支付失败')
        .hasMatch(status);
  }

  bool _isNeutralDirection(String direction) {
    final d = direction.trim();
    return d.isEmpty ||
        d == '/' ||
        d == '-' ||
        d.contains('不计收支') ||
        d == '其他' ||
        d == '中性交易';
  }

  TransactionType _parseDirection(String direction, String status) {
    final d = direction.trim();
    if (d.contains('支出') || d.contains('转出') || d.contains('借')) {
      return TransactionType.expense;
    }
    if (d.contains('收入') ||
        d.contains('转入') ||
        d.contains('贷') ||
        status.contains('退款成功')) {
      return TransactionType.income;
    }
    return TransactionType.expense;
  }

  double? _parseAmount(String raw) {
    final cleaned = raw
        .replaceAll('¥', '')
        .replaceAll('￥', '')
        .replaceAll(',', '')
        .replaceAll('+', '')
        .replaceAll('-', '')
        .trim();
    return double.tryParse(cleaned);
  }

  DateTime? _parseTimestamp(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(
      r'^(\d{4})[-/\.](\d{1,2})[-/\.](\d{1,2})(?:[T\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?',
    ).firstMatch(trimmed);
    if (match != null) {
      final y = int.tryParse(match.group(1) ?? '');
      final m = int.tryParse(match.group(2) ?? '');
      final d = int.tryParse(match.group(3) ?? '');
      final hh = int.tryParse(match.group(4) ?? '12') ?? 12;
      final mm = int.tryParse(match.group(5) ?? '0') ?? 0;
      final ss = int.tryParse(match.group(6) ?? '0') ?? 0;
      if (y != null && m != null && d != null) {
        final dt = DateTime(y, m, d, hh, mm, ss);
        if (dt.year == y && dt.month == m && dt.day == d) return dt;
      }
    }
    final iso = DateTime.tryParse(trimmed);
    return iso?.toLocal();
  }

  String _resolveMerchant({
    required String counterparty,
    required String product,
    required String rawCategory,
    required BillCsvSourceFormat format,
  }) {
    String cleanCandidate(String raw) {
      final noSlash = raw.replaceAll('/', '').trim();
      if (noSlash.isEmpty) return '';
      final stripped = noSlash
          .replaceFirst(ChineseLedgerLexicon.merchantChannelPrefixPattern, '')
          .trim();
      return stripped.length >= 2 ? stripped : noSlash;
    }

    final cp = cleanCandidate(counterparty);
    if (cp.isNotEmpty) return cp;
    final pd = cleanCandidate(product);
    if (pd.isNotEmpty) return pd;
    if (rawCategory.isNotEmpty && rawCategory != '/') return rawCategory;
    return format == BillCsvSourceFormat.wechat ? '微信消费' : '日常消费';
  }

  String _resolvePaymentMethod({
    required String rawMethod,
    required BillCsvSourceFormat format,
    List<PaymentMethodItem> availableMethods = kDefaultPaymentMethods,
    bool preferAccount = true,
  }) {
    final fallbackPlatform = switch (format) {
      BillCsvSourceFormat.wechat => '微信支付',
      BillCsvSourceFormat.alipay => '支付宝',
      BillCsvSourceFormat.haiLedger ||
      BillCsvSourceFormat.screenshotBatch ||
      BillCsvSourceFormat.unknown =>
        '其他支付',
    };
    final m = rawMethod.replaceAll('/', '').trim();
    if (m.isEmpty) {
      return _parser.normalizePaymentMethodName(
        fallbackPlatform,
        availableMethods: availableMethods,
        preferAccount: preferAccount,
      );
    }
    if (!preferAccount) {
      // 通道优先口径：保留平台或平台自有信用/理财子账户（如花呗/余额宝/零钱通），银行卡扣款统一归回对应平台
      if (m.contains('零钱通')) {
        return _parser.normalizePaymentMethodName(
          '微信零钱通',
          availableMethods: availableMethods,
          preferAccount: false,
        );
      }
      if (m.contains('花呗')) {
        return _parser.normalizePaymentMethodName(
          '支付宝花呗',
          availableMethods: availableMethods,
          preferAccount: false,
        );
      }
      if (m.contains('余额宝')) {
        return _parser.normalizePaymentMethodName(
          '支付宝余额宝',
          availableMethods: availableMethods,
          preferAccount: false,
        );
      }
      if (format == BillCsvSourceFormat.wechat ||
          format == BillCsvSourceFormat.alipay) {
        return _parser.normalizePaymentMethodName(
          fallbackPlatform,
          availableMethods: availableMethods,
          preferAccount: false,
        );
      }
    }
    final normalized = _parser.normalizePaymentMethodName(
      m,
      availableMethods: availableMethods,
      fallbackMethod: fallbackPlatform,
      preferAccount: preferAccount,
    );
    if (normalized != '其他支付') return normalized;
    final byLexicon = ChineseLedgerLexicon.normalizePaymentMethodFromLexicon(m);
    if (byLexicon != null) return byLexicon;
    return m.length > 16 ? m.substring(0, 16) : m;
  }

  String _resolveNote({
    required String product,
    required String merchant,
    required String rawNote,
    String rawCategory = '',
    String status = '',
    TransactionType type = TransactionType.expense,
  }) {
    final parts = <String>[];
    final pd = product.replaceAll('/', '').trim();
    if (pd.isNotEmpty && pd != merchant && !merchant.contains(pd)) {
      parts.add(pd.length > 28 ? '${pd.substring(0, 28)}…' : pd);
    }
    final n = rawNote.replaceAll('/', '').trim();
    if (n.isNotEmpty && n != pd) {
      parts.add(n);
    }
    // 微信/支付宝账单中部分退款行的商品列为原商品名、备注为空，仅在「交易类型」或「当前状态」标明退款；
    // 在备注中保留「退款」标记，避免后续净支出冲抵漏判该笔真实退款。
    if (type == TransactionType.income &&
        (rawCategory.contains('退款') || status.contains('退款'))) {
      final combined = '$merchant ${parts.join(' ')}';
      if (!RegExp(r'退款|退回|退还|退费|退货').hasMatch(combined)) {
        parts.insert(0, '退款');
      }
    }
    return parts.join(' · ');
  }

  ExpenseCategory _resolveCategory({
    required String merchant,
    required String product,
    required String rawCategory,
    String rawNote = '',
    required TransactionType type,
    required List<ExpenseCategory> categories,
    required Map<String, String> merchantRules,
  }) {
    final pool = categories.where((c) => c.type == type).toList();
    final effectivePool = pool.isNotEmpty ? pool : categories;

    // 1. 优先复用用户自己的「商户 → 分类」记忆（跳过旧的「其他支出」兜底规则）
    final normKey = TransactionDeduplicator.normalizeMerchantKey(merchant);
    final learnedId = normKey.isEmpty ? null : merchantRules[normKey];
    if (learnedId != null && learnedId != 'other') {
      final learnedCat =
          effectivePool.where((c) => c.id == learnedId).firstOrNull;
      if (learnedCat != null) return learnedCat;
    }

    // 2. 若 CSV 自带分类名直接命中用户分类
    if (rawCategory.isNotEmpty) {
      final exact = effectivePool
          .where((c) => c.name == rawCategory)
          .firstOrNull;
      if (exact != null) return exact;

      final mappedId = _alipayCategoryMap[rawCategory];
      if (mappedId != null) {
        final mapped =
            effectivePool.where((c) => c.id == mappedId).firstOrNull;
        if (mapped != null) return mapped;
      }
    }

    // 3. 复用本地中文词库（同时参考商户、商品说明、交易类型与备注，精准命中如「桂林旅游」→ 休闲娱乐）
    final cleanRules = <String, String>{
      for (final e in merchantRules.entries)
        if (e.value != 'other') e.key: e.value,
    };
    final parsed = _parser.parse(
      '$merchant $product $rawCategory $rawNote ¥1.00',
      categories: categories,
      merchantRules: cleanRules,
    );
    final byParser = effectivePool
        .where((c) => c.id == parsed.suggestedCategoryId)
        .firstOrNull;
    if (byParser != null) return byParser;

    if (type == TransactionType.income) {
      return effectivePool.where((c) => c.id == 'refund').firstOrNull ??
          effectivePool.first;
    }
    return effectivePool.where((c) => c.id == 'other').firstOrNull ??
        effectivePool.last;
  }

  /// 完整 RFC-4180 CSV / Excel 制表符 TSV 解析器（支持逗号与制表符自动判定、引号包裹、CRLF/LF）。
  List<List<String>> _parseCsvRows(String input) {
    // 若内容来自 Excel (.xlsx) 提取的制表符表格（例如新版微信支付 .xlsx 导出账单），自动按 `\t` 分列
    final sampleLines = input.split('\n').take(45);
    var tabHeaderHit = false;
    var tabCount = 0;
    var commaCount = 0;
    for (final line in sampleLines) {
      final lineTabs = '\t'.allMatches(line).length;
      final lineCommas = ','.allMatches(line).length;
      if (line.contains('交易时间') && lineTabs >= 3 && lineTabs > lineCommas) {
        tabHeaderHit = true;
        break;
      }
      tabCount += lineTabs;
      commaCount += lineCommas;
    }
    final delimiter =
        (tabHeaderHit || (tabCount >= 12 && tabCount > commaCount)) ? '\t' : ',';

    final rows = <List<String>>[];
    var currentRow = <String>[];
    final field = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(ch);
        }
      } else {
        if (ch == '"' && delimiter == ',') {
          inQuotes = true;
        } else if (ch == delimiter) {
          currentRow.add(field.toString());
          field.clear();
        } else if (ch == '\r') {
          if (i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          currentRow.add(field.toString());
          field.clear();
          rows.add(currentRow);
          currentRow = <String>[];
        } else if (ch == '\n') {
          currentRow.add(field.toString());
          field.clear();
          rows.add(currentRow);
          currentRow = <String>[];
        } else {
          field.write(ch);
        }
      }
    }

    if (field.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(field.toString());
      rows.add(currentRow);
    }
    return rows;
  }
}
