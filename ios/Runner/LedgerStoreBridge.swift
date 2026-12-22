import Foundation
import Security
#if canImport(WidgetKit)
import WidgetKit
#endif

struct TransactionRecordDTO: Codable, Sendable {
  let id: String
  let amount: Double
  let type: String
  let categoryId: String
  let categoryName: String
  let merchant: String
  let paymentMethod: String
  let note: String
  let source: String
  let rawText: String
  let createdAt: String
  let updatedAt: String?
  var aiReviewed: Bool? = nil
}

struct ExpenseCategoryDTO: Codable, Sendable {
  let id: String
  let name: String
  let emoji: String
  let colorHex: String
  let type: String
  let sortOrder: Int
  var iconKey: String? = nil
}

struct PaymentMethodDTO: Codable, Sendable {
  let id: String
  let name: String
  let note: String
  let sortOrder: Int
  var iconKey: String? = nil
}

struct AiParserConfigDTO: Codable, Sendable {
  let enabled: Bool
  let baseUrl: String
  let apiKey: String
  let model: String
  let timeoutSeconds: Int
  let monthlyBudget: Double
  var offsetRefundFromExpense: Bool? = nil
  var autoUseAi: Bool? = nil
  var aiFastTrack: Bool? = nil
  var autoConfirmMerchantThreshold: Int? = nil
  var paymentAccountPreference: String? = nil
  var contextWindowTokens: Int? = nil
  var useVisionForScreenshot: Bool? = nil
  var visionBaseUrl: String? = nil
  var visionApiKey: String? = nil
  var visionModel: String? = nil

  var hasCredentials: Bool {
    !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var effectiveUseVisionForScreenshot: Bool {
    useVisionForScreenshot ?? false
  }

  var effectiveVisionBaseUrl: String {
    let custom = (visionBaseUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return custom.isEmpty ? baseUrl.trimmingCharacters(in: .whitespacesAndNewlines) : custom
  }

  var effectiveVisionApiKey: String {
    let custom = (visionApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return custom.isEmpty ? apiKey.trimmingCharacters(in: .whitespacesAndNewlines) : custom
  }

  var effectiveVisionModel: String {
    let custom = (visionModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return custom.isEmpty ? model.trimmingCharacters(in: .whitespacesAndNewlines) : custom
  }

  var hasVisionCredentials: Bool {
    !effectiveVisionBaseUrl.isEmpty && !effectiveVisionApiKey.isEmpty
  }

  var isVisionReady: Bool {
    enabled && effectiveUseVisionForScreenshot && hasVisionCredentials
  }

  var isReady: Bool {
    enabled && hasCredentials
  }

  var effectiveAutoUseAi: Bool {
    autoUseAi ?? true
  }

  var isAutoReady: Bool {
    isReady && effectiveAutoUseAi
  }

  var effectiveAiFastTrack: Bool {
    aiFastTrack ?? true
  }

  var effectiveAutoConfirmThreshold: Int {
    max(0, min(autoConfirmMerchantThreshold ?? 2, 5))
  }

  var preferAccountPaymentMethod: Bool {
    (paymentAccountPreference ?? "account") != "channel"
  }

  var effectiveContextWindowTokens: Int {
    if let manual = contextWindowTokens, manual >= 4096 {
      return manual
    }
    return Self.inferDefaultContextWindow(model: model)
  }

  static func inferDefaultContextWindow(model: String) -> Int {
    let raw = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if raw.isEmpty { return 32768 }
    let m = raw.components(separatedBy: "/").last ?? raw
    if m.hasPrefix("gemini-1.5") || m.hasPrefix("gemini-2") || m.hasPrefix("gemini-3")
      || m.hasPrefix("gpt-4.1") || m.hasPrefix("gpt-5") || m.hasPrefix("qwen-long") {
      return 1_000_000
    }
    if m.hasPrefix("claude-3") || m.hasPrefix("claude-4")
      || m.hasPrefix("claude-sonnet") || m.hasPrefix("claude-opus") || m.hasPrefix("claude-haiku")
      || m.hasPrefix("o3") || m.hasPrefix("o4-mini") || m.hasPrefix("o1") {
      return 200_000
    }
    if m.hasPrefix("glm-4v") { return 8_192 }
    if m.hasPrefix("gpt-4o") || m.hasPrefix("chatgpt-4o") || m.hasPrefix("gpt-4-turbo")
      || m.hasPrefix("qwen3") || m.hasPrefix("qwen-plus") || m.hasPrefix("qwen-turbo")
      || m.hasPrefix("qwen-max") || m.hasPrefix("qwen-flash")
      || m.hasPrefix("glm-4") || m.hasPrefix("glm-5") || m.hasPrefix("kimi-")
      || m.hasPrefix("doubao-seed") || m.hasPrefix("doubao-1.5") || m.hasPrefix("doubao-1-5")
      || m.hasPrefix("grok-3") || m.hasPrefix("grok-4") || m.hasPrefix("llama-4") {
      return 128_000
    }
    if m.hasPrefix("deepseek-") { return 65_536 }
    if m.hasPrefix("gpt-3.5") { return 16_384 }
    if m.hasPrefix("moonshot-v1-128k") { return 128_000 }
    if m.hasPrefix("moonshot-v1-32k") { return 32_768 }
    if m.hasPrefix("moonshot-v1") { return 8_192 }
    return 32_768
  }
}

struct CloudSyncConfigDTO: Codable, Sendable {
  let enabled: Bool
  let webdavUrl: String
  let username: String
  let password: String
  let remoteDir: String
  let autoSync: Bool

  var isReady: Bool {
    enabled
      && !webdavUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

struct RecurringRuleDTO: Codable, Sendable {
  let id: String
  let name: String
  let amount: Double
  let type: String
  let categoryId: String
  let paymentMethod: String
  let dayOfMonth: Int
  let note: String
  let enabled: Bool
  let lastAppliedMonth: String?
  let createdAt: String
}

struct SyncMetadataDTO: Codable, Sendable {
  let deletedIds: [String]
  var ignoredMerchants: [String]? = nil
  var deletedMerchantRules: [String]? = nil
  let categoriesUpdatedAt: String?
  let paymentMethodsUpdatedAt: String?
  let budgetUpdatedAt: String?
  var merchantRulesUpdatedAt: String? = nil
  var recurringRulesUpdatedAt: String? = nil
}

private struct WebDavSnapshotDTO: Codable, Sendable {
  let version: Int?
  let app: String?
  let transactions: [TransactionRecordDTO]?
  let categories: [ExpenseCategoryDTO]?
  let paymentMethods: [PaymentMethodDTO]?
  let deletedIds: [String]?
  var merchantRules: [String: String]? = nil
  var ignoredMerchants: [String]? = nil
  var deletedMerchantRules: [String]? = nil
  var recurringRules: [RecurringRuleDTO]? = nil
  let monthlyBudget: Double?
  let categoriesUpdatedAt: String?
  let paymentMethodsUpdatedAt: String?
  let budgetUpdatedAt: String?
  var merchantRulesUpdatedAt: String? = nil
  var recurringRulesUpdatedAt: String? = nil
  let updatedAt: String?
}

/// WebDAV 云端热更新识账配置（与 Flutter `ParserHotfixConfig` 逐字段对齐，全可选保证向后兼容）。
struct ParserHotfixDTO: Codable, Sendable {
  var version: Int? = nil
  var updatedAt: String? = nil
  var preferVlmMultiItem: Bool? = nil
  var aiPromptAppend: String? = nil
  var extraNoiseAmountWords: [String]? = nil
  var extraNonTransactionKeywords: [String]? = nil
  var merchantAliases: [String: String]? = nil
  var categoryOverrides: [String: String]? = nil

  var effectivePreferVlmMultiItem: Bool { preferVlmMultiItem ?? true }
  var effectiveAiPromptAppend: String {
    (aiPromptAppend ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }
  var effectiveExtraNoiseWords: [String] {
    (extraNoiseAmountWords ?? [])
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }
  var effectiveExtraNonTxKeywords: [String] {
    (extraNonTransactionKeywords ?? [])
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }
  var effectiveMerchantAliases: [String: String] {
    var out: [String: String] = [:]
    for (k, v) in merchantAliases ?? [:] {
      let ck = k.trimmingCharacters(in: .whitespacesAndNewlines)
      let cv = v.trimmingCharacters(in: .whitespacesAndNewlines)
      if !ck.isEmpty && !cv.isEmpty { out[ck] = cv }
    }
    return out
  }
  var effectiveCategoryOverrides: [String: String] {
    var out: [String: String] = [:]
    for (k, v) in categoryOverrides ?? [:] {
      let ck = k.trimmingCharacters(in: .whitespacesAndNewlines)
      let cv = v.trimmingCharacters(in: .whitespacesAndNewlines)
      if !ck.isEmpty && !cv.isEmpty { out[ck] = cv }
    }
    return out
  }
}

/// 最近一次截屏识账的脱敏诊断样本（仅存纯文本与解析摘要，绝不存原图与凭据）。
struct ScreenshotDebugSampleDTO: Codable, Sendable {
  let capturedAt: String
  let source: String
  let ocrText: String
  let itemCount: Int
  let usedAi: Bool
  let diagnostic: String
  var emptyReason: String? = nil
  let parsedSummary: String
}

/// 负责在主 App 沙盒 `<Documents>/snap_ledger/` 目录中读写与 Flutter 完全一致的 JSON 文件，
/// 并在用户开启 WebDAV 同步后，将快捷指令刚记下的账单以“下载 -> 合并 -> 写回”的方式安全同步到 WebDAV。
final class LedgerStoreBridge: @unchecked Sendable {
  static let shared = LedgerStoreBridge()

  private let lock = NSLock()
  private let folderName = "snap_ledger"
  private let transactionsFileName = "transactions.json"
  private let categoriesFileName = "categories.json"
  private let paymentMethodsFileName = "payment_methods.json"
  private let aiConfigFileName = "ai_config.json"
  private let cloudConfigFileName = "cloud_config.json"
  private let syncMetaFileName = "sync_meta.json"
  private let merchantRulesFileName = "merchant_rules.json"
  private let recurringRulesFileName = "recurring_rules.json"
  private let parserHotfixFileName = "parser_hotfix.json"
  private let lastScreenshotDebugFileName = "last_screenshot_debug.json"
  private let remoteSyncFileName = "hai_ledger_sync.json"
  private let remoteHotfixFileName = "parser_hotfix.json"
  private let remoteDiagnosticLogFileName = "hai_ledger_diagnostics.log"

  private init() {}

  static let defaultCategories: [ExpenseCategoryDTO] = [
    ExpenseCategoryDTO(id: "food", name: "餐饮美食", emoji: "🍜", colorHex: "#FF6B35", type: "expense", sortOrder: 0),
    ExpenseCategoryDTO(id: "shopping", name: "日用购物", emoji: "🛍️", colorHex: "#E84393", type: "expense", sortOrder: 1),
    ExpenseCategoryDTO(id: "transport", name: "交通出行", emoji: "🚇", colorHex: "#0984E3", type: "expense", sortOrder: 2),
    ExpenseCategoryDTO(id: "housing", name: "居家水电", emoji: "🏠", colorHex: "#00B894", type: "expense", sortOrder: 3),
    ExpenseCategoryDTO(id: "entertainment", name: "休闲娱乐", emoji: "🎮", colorHex: "#6C5CE7", type: "expense", sortOrder: 4),
    ExpenseCategoryDTO(id: "medical", name: "医疗健康", emoji: "💊", colorHex: "#D63031", type: "expense", sortOrder: 5),
    ExpenseCategoryDTO(id: "education", name: "学习办公", emoji: "📚", colorHex: "#00A8A8", type: "expense", sortOrder: 6),
    ExpenseCategoryDTO(id: "social", name: "人情往来", emoji: "🎁", colorHex: "#F39C12", type: "expense", sortOrder: 7),
    ExpenseCategoryDTO(id: "other", name: "其他支出", emoji: "📌", colorHex: "#636E72", type: "expense", sortOrder: 8),
    ExpenseCategoryDTO(id: "salary", name: "工资收入", emoji: "💰", colorHex: "#10B981", type: "income", sortOrder: 9),
    ExpenseCategoryDTO(id: "refund", name: "退款/收款", emoji: "↩️", colorHex: "#059669", type: "income", sortOrder: 10),
  ]

  static let defaultPaymentMethods: [PaymentMethodDTO] = [
    PaymentMethodDTO(id: "wechat", name: "微信支付", note: "零钱 / 扫码", sortOrder: 0),
    PaymentMethodDTO(id: "wechat_lqt", name: "微信零钱通", note: "微信理财扣款", sortOrder: 1),
    PaymentMethodDTO(id: "alipay", name: "支付宝", note: "余额 / 余额宝", sortOrder: 2),
    PaymentMethodDTO(id: "huabei", name: "支付宝花呗", note: "信用消费", sortOrder: 3),
    PaymentMethodDTO(id: "cmb", name: "招商银行", note: "借记卡 / 信用卡", sortOrder: 4),
    PaymentMethodDTO(id: "apple_pay", name: "Apple Pay", note: "钱包闪付", sortOrder: 5),
    PaymentMethodDTO(id: "jd_baitiao", name: "京东白条", note: "京东消费", sortOrder: 6),
    PaymentMethodDTO(id: "meituan", name: "美团月付", note: "外卖与到店", sortOrder: 7),
    PaymentMethodDTO(id: "bank_card", name: "银行卡", note: "其他银行卡", sortOrder: 8),
    PaymentMethodDTO(id: "other_pay", name: "其他支付", note: "现金或其他渠道", sortOrder: 9),
  ]

  private func storageDirectory() -> URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    let dir = docs.appendingPathComponent(folderName, isDirectory: true)
    if !FileManager.default.fileExists(atPath: dir.path) {
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    return dir
  }

  func loadTransactions() -> [TransactionRecordDTO] {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(transactionsFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([TransactionRecordDTO].self, from: data) else {
      return []
    }
    return decoded
  }

  func loadCategories() -> [ExpenseCategoryDTO] {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(categoriesFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([ExpenseCategoryDTO].self, from: data),
          !decoded.isEmpty else {
      return Self.defaultCategories
    }
    return decoded.sorted { $0.sortOrder < $1.sortOrder }
  }

  func loadPaymentMethods() -> [PaymentMethodDTO] {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(paymentMethodsFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([PaymentMethodDTO].self, from: data),
          !decoded.isEmpty else {
      return Self.defaultPaymentMethods
    }
    return decoded.sorted { $0.sortOrder < $1.sortOrder }
  }

  func loadParserHotfix() -> ParserHotfixDTO {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(parserHotfixFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode(ParserHotfixDTO.self, from: data) else {
      return ParserHotfixDTO()
    }
    return decoded
  }

  func saveParserHotfix(_ hotfix: ParserHotfixDTO) {
    lock.lock()
    defer { lock.unlock() }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(hotfix) else { return }
    let url = storageDirectory().appendingPathComponent(parserHotfixFileName)
    try? data.write(to: url, options: .atomic)
  }

  static func redactSensitiveText(_ input: String) -> String {
    var out = input
    let patterns: [(String, String)] = [
      ("(?<!\\d)\\d{17}[\\dXx](?!\\d)", "[ID_REDACTED]"),
      ("(?<!\\d)\\d{12,19}(?!\\d)", "[NUM_REDACTED]"),
      ("(?<!\\d)1[3-9]\\d{9}(?!\\d)", "[PHONE_REDACTED]"),
    ]
    for (pattern, replacement) in patterns {
      if let regex = try? NSRegularExpression(pattern: pattern) {
        let range = NSRange(out.startIndex..., in: out)
        out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: replacement)
      }
    }
    if out.count > 1800 {
      out = String(out.prefix(1800)) + "...(truncated)"
    }
    return out
  }

  func saveLastScreenshotDebugSample(
    ocrText: String,
    itemCount: Int,
    usedAi: Bool,
    diagnostic: String,
    emptyReason: String?,
    parsedSummary: String
  ) {
    let sample = ScreenshotDebugSampleDTO(
      capturedAt: currentIsoString(),
      source: "ios_screenshot",
      ocrText: Self.redactSensitiveText(ocrText),
      itemCount: itemCount,
      usedAi: usedAi,
      diagnostic: Self.redactSensitiveText(diagnostic),
      emptyReason: emptyReason.map { Self.redactSensitiveText($0) },
      parsedSummary: Self.redactSensitiveText(parsedSummary)
    )
    lock.lock()
    defer { lock.unlock() }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(sample) else { return }
    let url = storageDirectory().appendingPathComponent(lastScreenshotDebugFileName)
    try? data.write(to: url, options: .atomic)
  }

  private let keychainService = "com.mrhai.hailedger.config"

  @discardableResult
  func saveSecureBackup(key: String, value: String) -> Bool {
    guard let data = value.data(using: .utf8), !data.isEmpty else { return false }
    let baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
    ]
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
    ]
    let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess {
      return true
    }
    var addQuery = baseQuery
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    return addStatus == errSecSuccess
  }

  func readSecureBackup(key: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess,
          let data = item as? Data,
          let text = String(data: data, encoding: .utf8),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return text
  }

  func loadAiConfig() -> AiParserConfigDTO {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(aiConfigFileName)
    if let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode(AiParserConfigDTO.self, from: data) {
      return decoded
    }
    if let backupJson = readSecureBackup(key: aiConfigFileName),
       let backupData = backupJson.data(using: .utf8),
       let restored = try? JSONDecoder().decode(AiParserConfigDTO.self, from: backupData) {
      try? backupData.write(to: url, options: .atomic)
      return restored
    }
    return AiParserConfigDTO(
      enabled: false,
      baseUrl: "https://api.deepseek.com/v1",
      apiKey: "",
      model: "deepseek-chat",
      timeoutSeconds: 6,
      monthlyBudget: 3000.0
    )
  }

  func loadCloudConfig() -> CloudSyncConfigDTO {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(cloudConfigFileName)
    if let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode(CloudSyncConfigDTO.self, from: data) {
      return decoded
    }
    if let backupJson = readSecureBackup(key: cloudConfigFileName),
       let backupData = backupJson.data(using: .utf8),
       let restored = try? JSONDecoder().decode(CloudSyncConfigDTO.self, from: backupData) {
      try? backupData.write(to: url, options: .atomic)
      return restored
    }
    return CloudSyncConfigDTO(
      enabled: false,
      webdavUrl: "",
      username: "",
      password: "",
      remoteDir: "HaiLedger",
      autoSync: true
    )
  }

  private func loadSyncMetaLocked() -> SyncMetadataDTO {
    let url = storageDirectory().appendingPathComponent(syncMetaFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode(SyncMetadataDTO.self, from: data) else {
      return SyncMetadataDTO(
        deletedIds: [],
        ignoredMerchants: nil,
        categoriesUpdatedAt: nil,
        paymentMethodsUpdatedAt: nil,
        budgetUpdatedAt: nil,
        merchantRulesUpdatedAt: nil
      )
    }
    return decoded
  }

  func loadSyncMeta() -> SyncMetadataDTO {
    lock.lock()
    defer { lock.unlock() }
    return loadSyncMetaLocked()
  }

  func loadIgnoredMerchants() -> [String] {
    return loadSyncMeta().ignoredMerchants ?? []
  }

  func loadRecurringRules() -> [RecurringRuleDTO] {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(recurringRulesFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([RecurringRuleDTO].self, from: data) else {
      return []
    }
    return decoded
  }

  func loadMerchantRules() -> [String: String] {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(merchantRulesFileName)
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
      return [:]
    }
    let ignored = loadSyncMetaLocked().ignoredMerchants ?? []
    return decoded.filter { key, catId in
      catId != "other" && !Self.isMerchantIgnored(key, ignoredMerchants: ignored)
    }
  }

  static func isMerchantIgnored(_ merchant: String, ignoredMerchants: [String]) -> Bool {
    guard !ignoredMerchants.isEmpty else { return false }
    let key = normalizeMerchantKey(merchant)
    guard !key.isEmpty else { return false }
    for raw in ignoredMerchants {
      let ig = normalizeMerchantKey(raw)
      if ig.isEmpty { continue }
      if key == ig || (ig.count >= 2 && key.contains(ig)) {
        return true
      }
    }
    return false
  }

  static func normalizeMerchantKey(_ merchant: String) -> String {
    var s = merchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let parenRegex = try? NSRegularExpression(pattern: "[\\(（][^\\)）]{1,20}[\\)）]") {
      let range = NSRange(s.startIndex..., in: s)
      s = parenRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "")
    }
    if let prefixRegex = try? NSRegularExpression(
      pattern: "^(?:扫二维码付款|二维码付款|二维码收款|扫码付款|向商家付款|商户消费|商户退款|退款|微信支付|微信转账|支付宝转账|支付宝|财付通|美团平台商户|美团|银联|网联|快捷支付|特约商户|转账给|转账|收款)[\\-—:：\\s]*给?[\\-—:：\\s]*"
    ) {
      let range = NSRange(s.startIndex..., in: s)
      s = prefixRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "")
    }
    if let punctRegex = try? NSRegularExpression(pattern: "[\\s\\-_·•,，。!！?？]+") {
      let range = NSRange(s.startIndex..., in: s)
      s = punctRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "")
    }
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func dedupMerchantKey(_ merchant: String) -> String {
    var key = normalizeMerchantKey(merchant)
    guard !key.isEmpty else { return "" }
    let brandAliases: [(String, String)] = [
      ("北京三快在线", "美团"), ("三快在线", "美团"), ("上海汉涛", "美团"),
      ("汉涛信息", "美团"), ("美团平台商户", "美团"),
      ("拉扎斯", "饿了么"), ("小桔科技", "滴滴出行"), ("滴滴出行科技", "滴滴出行"),
      ("寻梦信息", "拼多多"), ("上海寻梦", "拼多多"),
      ("京东世纪", "京东"), ("北京京东", "京东"), ("京东自营", "京东"), ("京东商城", "京东"),
      ("金拱门", "麦当劳"), ("百胜餐饮", "肯德基"), ("苹果电子产品", "applestore"),
      ("中铁网络", "12306"), ("财付通支付", "微信支付"), ("蚂蚁智信", "支付宝"),
      ("淘宝网", "淘宝"), ("天猫超市", "天猫"),
      ("瑞幸咖啡中国", "瑞幸咖啡"), ("星巴克企业管理", "星巴克"),
      ("海底捞餐饮", "海底捞"), ("山姆会员商店", "山姆"), ("盒马鲜生", "盒马"),
      ("叮咚买菜", "叮咚"), ("深圳市腾讯计算机", "腾讯"),
    ]
    for (needle, canonical) in brandAliases where key.contains(needle) {
      return canonical
    }
    if let suffixRegex = try? NSRegularExpression(
      pattern: "(?:股份有限公司|有限责任公司|餐饮管理有限公司|电子商务有限公司|信息科技有限公司|网络科技有限公司|信息技术有限公司|商业管理有限公司|贸易有限公司|科技有限公司|商贸有限公司|服务有限公司|管理有限公司|有限公司|科技公司|商贸行|餐饮店|个体工商户|旗舰店|官方旗舰店|专卖店|官方店|自营店|直营店|分公司|分店)$"
    ) {
      let range = NSRange(key.startIndex..., in: key)
      key = suffixRegex.stringByReplacingMatches(in: key, range: range, withTemplate: "")
    }
    if let cityRegex = try? NSRegularExpression(
      pattern: "^(?:中国|北京|上海|天津|重庆|深圳|广州|杭州|成都|武汉|南京|苏州|西安|长沙|郑州|东莞|佛山|宁波|青岛|厦门|福州|合肥|济南|昆明|哈尔滨|沈阳|大连|长春|石家庄|太原|南昌|贵阳|南宁|海口|珠海|惠州|中山|无锡|常州)(?:市|省)?"
    ) {
      let range = NSRange(key.startIndex..., in: key)
      key = cityRegex.stringByReplacingMatches(in: key, range: range, withTemplate: "")
    }
    for (needle, canonical) in brandAliases where key.contains(needle) {
      return canonical
    }
    return key
  }

  private static func bigramDice(_ a: String, _ b: String) -> Double {
    let charsA = Array(a)
    let charsB = Array(b)
    if charsA.count < 2 || charsB.count < 2 {
      return a == b ? 1.0 : 0.0
    }
    var setA = Set<String>()
    for i in 0..<(charsA.count - 1) {
      setA.insert(String([charsA[i], charsA[i + 1]]))
    }
    var setB = Set<String>()
    for i in 0..<(charsB.count - 1) {
      setB.insert(String([charsB[i], charsB[i + 1]]))
    }
    guard !setA.isEmpty, !setB.isEmpty else { return 0.0 }
    let overlap = setA.intersection(setB).count
    return (2.0 * Double(overlap)) / Double(setA.count + setB.count)
  }

  static func merchantsMatchForDedup(_ a: String, _ b: String) -> Bool {
    guard isLearnableMerchant(a), isLearnableMerchant(b) else { return false }
    let ka = dedupMerchantKey(a)
    let kb = dedupMerchantKey(b)
    guard ka.count >= 2, kb.count >= 2 else { return false }
    if ka == kb { return true }
    if min(ka.count, kb.count) >= 2 && (ka.contains(kb) || kb.contains(ka)) { return true }
    if ka.count >= 3 && kb.count >= 3 && bigramDice(ka, kb) >= 0.55 { return true }
    return false
  }

  static func isLearnableMerchant(_ merchant: String) -> Bool {
    let generic: Set<String> = [
      "日常消费", "收款入账", "未知商户", "其他支付", "其他支出",
      "微信支付消费", "微信零钱通消费", "支付宝消费", "支付宝花呗消费",
      "银行卡消费", "招商银行消费", "浦发银行消费", "Apple Pay消费",
      "餐饮美食", "日用购物", "交通出行", "居家水电", "休闲娱乐",
      "医疗健康", "学习办公", "人情往来", "工资收入", "退款/收款",
    ]
    let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    if generic.contains(trimmed) { return false }
    let noisePattern = "^(?:支付金额|付款金额|实付金额|实付款|应付金额|订单金额|交易金额|消费金额|收款金额|总实付|总预估|预估费用|实际费用|费用明细|费用说明|服务内容|服务单号|订单信息|订单详情|商品说明|账单信息|账单详情|行程信息|活动收款|计入按时支付记录|先乘车后付款|行程费用无异常|已完成|交易成功|支付成功|付款成功|已收齐)$|\\d+(?:\\.\\d+)?\\s*(?:元|块|折)|可抵|抵扣|立减|话费券|优惠券|无门槛|点击领|点击查看|你有一笔|满减|免单|最高抵|淘金币"
    if let regex = try? NSRegularExpression(pattern: noisePattern),
       regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
      return false
    }
    if trimmed.contains("，") || trimmed.contains("。") || trimmed.contains("！") || trimmed.contains("？")
      || (trimmed.contains(",") && trimmed.count > 10) {
      return false
    }
    let key = normalizeMerchantKey(trimmed)
    if key.count < 2 || key.count > 24 { return false }
    if key.allSatisfy({ $0.isNumber }) { return false }
    if let regex = try? NSRegularExpression(pattern: noisePattern),
       regex.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil {
      return false
    }
    if key.hasSuffix("支付消费") || key.hasSuffix("卡消费") || key.hasSuffix("银行消费")
      || key.hasSuffix("支付收款") || key.hasSuffix("卡收款") || key.hasSuffix("银行收款")
      || key.hasSuffix("宝收款") || key.hasSuffix("钱包收款") {
      return false
    }
    return true
  }

  static func isMultiCategoryPlatform(_ merchant: String) -> Bool {
    let key = normalizeMerchantKey(merchant)
    if key.isEmpty { return true }
    if key.contains("美团外卖") || key.contains("美团单车") { return false }
    let multiPlatforms = [
      "淘宝", "天猫", "京东", "拼多多", "美团", "抖音", "小红书",
      "唯品会", "得物", "闲鱼", "山姆", "盒马", "沃尔玛", "永辉",
      "大润发", "华润万家", "微信转账", "支付宝转账", "转账", "红包", "群收款", "扫二维码付款",
    ]
    return multiPlatforms.contains { key.contains($0) }
  }

  func resolveAutoConfirmCategory(
    merchant: String,
    type: String,
    merchantRules: [String: String],
    threshold: Int
  ) -> (categoryId: String, consecutiveCount: Int)? {
    guard threshold > 0 else { return nil }
    let ignored = loadIgnoredMerchants()
    guard Self.isLearnableMerchant(merchant),
          !Self.isMultiCategoryPlatform(merchant),
          !Self.isMerchantIgnored(merchant, ignoredMerchants: ignored) else {
      return nil
    }
    let key = Self.normalizeMerchantKey(merchant)
    guard !key.isEmpty, let remembered = merchantRules[key], !remembered.isEmpty else {
      return nil
    }

    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoPlain = ISO8601DateFormatter()
    isoPlain.formatOptions = [.withInternetDateTime]

    let matching = loadTransactions()
      .filter { $0.type == type && Self.normalizeMerchantKey($0.merchant) == key }
      .sorted { a, b in
        let da = isoFrac.date(from: a.createdAt) ?? isoPlain.date(from: a.createdAt) ?? .distantPast
        let db = isoFrac.date(from: b.createdAt) ?? isoPlain.date(from: b.createdAt) ?? .distantPast
        return da > db
      }

    guard matching.count >= threshold, let first = matching.first else { return nil }
    let targetCatId = first.categoryId
    guard targetCatId != "other", remembered == targetCatId else { return nil }

    var streak = 0
    for tx in matching {
      if tx.categoryId == targetCatId {
        streak += 1
      } else {
        break
      }
    }
    guard streak >= threshold else { return nil }
    return (targetCatId, streak)
  }

  static func extractOrderIds(from text: String) -> Set<String> {
    guard !text.isEmpty,
          let regex = try? NSRegularExpression(pattern: "(?<!\\d)\\d{16,32}(?!\\d)") else {
      return []
    }
    let ns = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
    return Set(matches.map { ns.substring(with: $0.range) })
  }

  static func areDistinctConcreteMerchants(_ a: String, _ b: String) -> Bool {
    guard isLearnableMerchant(a), isLearnableMerchant(b) else { return false }
    if merchantsMatchForDedup(a, b) { return false }
    let ka = dedupMerchantKey(a)
    let kb = dedupMerchantKey(b)
    guard !ka.isEmpty, !kb.isEmpty else { return false }
    return ka != kb && !ka.contains(kb) && !kb.contains(ka)
  }

  func findPotentialDuplicate(
    amount: Double,
    type: String,
    occurredAt: Date,
    rawText: String,
    merchant: String? = nil,
    incomingSource: String? = nil,
    timeWindowSeconds: TimeInterval = 180
  ) -> (record: TransactionRecordDTO, reason: String)? {
    let existing = loadTransactions()
    let incomingOrderIds = Self.extractOrderIds(from: rawText)
    let incomingMerchant = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let trimmedRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoPlain = ISO8601DateFormatter()
    isoPlain.formatOptions = [.withInternetDateTime]
    let cal = Calendar.current

    for tx in existing {
      let txOrderIds = Self.extractOrderIds(from: tx.rawText)
        .union(Self.extractOrderIds(from: tx.note))
      if !incomingOrderIds.isEmpty && !txOrderIds.isEmpty {
        if !incomingOrderIds.isDisjoint(with: txOrderIds) {
          return (tx, "交易单号一致")
        }
        continue
      }

      if tx.type == type, abs(tx.amount - amount) < 0.005 {
        guard let txDate = isoFrac.date(from: tx.createdAt) ?? isoPlain.date(from: tx.createdAt) else {
          continue
        }
        let diff = abs(txDate.timeIntervalSince(occurredAt))
        let isCrossSource = (incomingSource != nil && incomingSource != tx.source)

        // 同张群聊 AA / 多笔账单列表截图拆出的不同对象独立记录：绝不误判重复
        if !incomingMerchant.isEmpty
          && !isCrossSource
          && diff <= 5
          && !trimmedRaw.isEmpty
          && trimmedRaw == tx.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
          && Self.areDistinctConcreteMerchants(tx.merchant, incomingMerchant) {
          continue
        }

        if !incomingMerchant.isEmpty && Self.merchantsMatchForDedup(tx.merchant, incomingMerchant) {
          if diff <= 7200 {
            return (tx, diff <= 300 ? "同商户同金额且时间相近" : "同商户同金额（2小时内）")
          }
          if isCrossSource && cal.isDate(txDate, inSameDayAs: occurredAt) {
            return (tx, "跨渠道同日同商户同金额")
          }
        }
        if diff <= timeWindowSeconds {
          if !incomingMerchant.isEmpty && Self.areDistinctConcreteMerchants(tx.merchant, incomingMerchant) {
            continue
          }
          return (tx, "同金额且时间相近")
        }
      }
    }
    return nil
  }

  private func learnMerchantCategoryLocked(merchant: String, categoryId: String, nowIso: String) {
    guard categoryId != "other", Self.isLearnableMerchant(merchant) else { return }
    let key = Self.normalizeMerchantKey(merchant)
    guard !key.isEmpty else { return }

    var meta = loadSyncMetaLocked()
    if Self.isMerchantIgnored(merchant, ignoredMerchants: meta.ignoredMerchants ?? []) {
      return
    }

    let rulesUrl = storageDirectory().appendingPathComponent(merchantRulesFileName)
    var rules: [String: String] = [:]
    if let data = try? Data(contentsOf: rulesUrl),
       let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
      rules = decoded
    }
    if rules[key] == categoryId { return }
    rules[key] = categoryId
    if rules.count > 500 {
      let keysToDrop = Array(rules.keys).prefix(rules.count - 500)
      for k in keysToDrop { rules.removeValue(forKey: k) }
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let encoded = try? encoder.encode(rules) {
      try? encoded.write(to: rulesUrl, options: .atomic)
    }

    let metaUrl = storageDirectory().appendingPathComponent(syncMetaFileName)
    if var deleted = meta.deletedMerchantRules {
      deleted.removeAll { $0 == key }
      meta.deletedMerchantRules = deleted.isEmpty ? nil : deleted
    }
    meta.merchantRulesUpdatedAt = nowIso
    if let encodedMeta = try? encoder.encode(meta) {
      try? encodedMeta.write(to: metaUrl, options: .atomic)
    }
  }

  func appendTransaction(
    amount: Double,
    type: String,
    category: ExpenseCategoryDTO,
    merchant: String,
    paymentMethod: String,
    note: String,
    source: String,
    rawText: String,
    occurredAt: Date? = nil
  ) throws -> TransactionRecordDTO {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(transactionsFileName)
    var existing: [TransactionRecordDTO] = []
    if let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode([TransactionRecordDTO].self, from: data) {
      existing = decoded
    }

    let now = Date()
    let nowIso = isoString(from: now)
    let createdIso = isoString(from: occurredAt ?? now)
    let roundedAmount = (amount * 100).rounded() / 100
    let record = TransactionRecordDTO(
      id: "ios_\(UUID().uuidString.lowercased())",
      amount: roundedAmount,
      type: type,
      categoryId: category.id,
      categoryName: category.name,
      merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? category.name
        : merchant.trimmingCharacters(in: .whitespacesAndNewlines),
      paymentMethod: paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? "其他支付"
        : paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines),
      note: note.trimmingCharacters(in: .whitespacesAndNewlines),
      source: source,
      rawText: rawText,
      createdAt: createdIso,
      updatedAt: nowIso
    )

    existing.append(record)
    existing.sort { $0.createdAt > $1.createdAt }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let encoded = try encoder.encode(existing)
    try encoded.write(to: url, options: .atomic)
    learnMerchantCategoryLocked(merchant: record.merchant, categoryId: category.id, nowIso: nowIso)
    DispatchQueue.global(qos: .utility).async {
      self.syncWidgetAndWatchSnapshot()
    }
    return record
  }

  /// 查找最近 10 分钟内由「泛化动账通知」（如「支付宝消费 / 微信支付消费」）记入、同金额同方向的账单，
  /// 供后续订单截屏一键原地补全具体商户与分类，避免产生重复账单。
  func findRecentGenericNotificationToEnrich(
    amount: Double,
    type: String,
    occurredAt: Date,
    incomingMerchant: String
  ) -> TransactionRecordDTO? {
    guard Self.isLearnableMerchant(incomingMerchant) else { return nil }
    let existing = loadTransactions()
    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoPlain = ISO8601DateFormatter()
    isoPlain.formatOptions = [.withInternetDateTime]

    for tx in existing {
      guard tx.source == "notification",
            tx.type == type,
            abs(tx.amount - amount) < 0.005,
            !Self.isLearnableMerchant(tx.merchant) else {
        continue
      }
      let txDate = isoFrac.date(from: tx.createdAt) ?? isoPlain.date(from: tx.createdAt)
      if let dt = txDate, abs(dt.timeIntervalSince(occurredAt)) <= 600 {
        return tx
      }
    }
    return nil
  }

  /// 原地补全既有通知账单的商户名、分类、支付方式、备注与精确时间，并更新 `updatedAt` 以便 WebDAV 双向同步覆盖旧记录。
  func enrichExistingTransaction(
    id: String,
    category: ExpenseCategoryDTO,
    merchant: String,
    paymentMethod: String,
    note: String,
    rawText: String,
    occurredAt: Date? = nil
  ) throws -> TransactionRecordDTO? {
    lock.lock()
    defer { lock.unlock() }

    let url = storageDirectory().appendingPathComponent(transactionsFileName)
    guard let data = try? Data(contentsOf: url),
          var existing = try? JSONDecoder().decode([TransactionRecordDTO].self, from: data),
          let idx = existing.firstIndex(where: { $0.id == id }) else {
      return nil
    }

    let old = existing[idx]
    let nowIso = isoString(from: Date())
    let cleanMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanMethod = paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
    let updated = TransactionRecordDTO(
      id: old.id,
      amount: old.amount,
      type: category.type,
      categoryId: category.id,
      categoryName: category.name,
      merchant: cleanMerchant.isEmpty ? old.merchant : cleanMerchant,
      paymentMethod: (cleanMethod.isEmpty || cleanMethod == "其他支付") ? old.paymentMethod : cleanMethod,
      note: cleanNote.isEmpty ? old.note : cleanNote,
      source: "screenshot",
      rawText: rawText.isEmpty ? old.rawText : rawText,
      createdAt: occurredAt.map { isoString(from: $0) } ?? old.createdAt,
      updatedAt: nowIso,
      aiReviewed: old.aiReviewed
    )
    existing[idx] = updated
    existing.sort { $0.createdAt > $1.createdAt }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let encoded = try encoder.encode(existing)
    try encoded.write(to: url, options: .atomic)
    learnMerchantCategoryLocked(merchant: updated.merchant, categoryId: category.id, nowIso: nowIso)
    DispatchQueue.global(qos: .utility).async {
      self.syncWidgetAndWatchSnapshot()
    }
    return updated
  }

  /// 汇总当月预算、今日支出、Top 3 消费分类与最近 6 笔流水，构建供桌面小组件与 Apple Watch 使用的轻量化快照。
  func buildWidgetSnapshot() -> WidgetSnapshot {
    let txs = loadTransactions()
    let cats = loadCategories()
    let ai = loadAiConfig()
    let offsetRefund = ai.offsetRefundFromExpense ?? true
    let catById = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0) })

    let now = Date()
    let cal = Calendar.current
    let nowComps = cal.dateComponents([.year, .month, .day], from: now)
    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoPlain = ISO8601DateFormatter()
    isoPlain.formatOptions = [.withInternetDateTime]

    let localFormats = [
      "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
      "yyyy-MM-dd'T'HH:mm:ss.SSS",
      "yyyy-MM-dd'T'HH:mm:ss",
      "yyyy-MM-dd HH:mm:ss",
    ].map { pattern -> DateFormatter in
      let df = DateFormatter()
      df.locale = Locale(identifier: "en_US_POSIX")
      df.timeZone = TimeZone.current
      df.dateFormat = pattern
      return df
    }

    func parseDate(_ raw: String) -> Date? {
      if let d = isoFrac.date(from: raw) ?? isoPlain.date(from: raw) {
        return d
      }
      for df in localFormats {
        if let d = df.date(from: raw) {
          return d
        }
      }
      return nil
    }

    let refundCueRegex = try? NSRegularExpression(
      pattern: "退款|退回|退还|退费|退货|退单|退票|退订|退差价|退押金|消费撤销|交易撤销|撤销消费|交易冲正|冲正|refund|chargeback",
      options: [.caseInsensitive]
    )
    let refundNoiseRegex = try? NSRegularExpression(
      pattern: "暂不支持发起退款|不可退款|不支持退款|退款规则|申请退款|退款/售后",
      options: []
    )
    let pureRefundCatRegex = try? NSRegularExpression(pattern: "退款|退货|退费", options: [])
    let mixedIncomeCatRegex = try? NSRegularExpression(pattern: "收款|转账|收入|入账", options: [])

    func matchesRegex(_ regex: NSRegularExpression?, in text: String) -> Bool {
      guard let regex, !text.isEmpty else { return false }
      let range = NSRange(text.startIndex..<text.endIndex, in: text)
      return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    func isRefundTransaction(_ tx: TransactionRecordDTO) -> Bool {
      guard tx.type == "income" else { return false }
      if tx.categoryId == "salary" || tx.categoryName.contains("工资") {
        return false
      }
      let catName = tx.categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
      if matchesRegex(pureRefundCatRegex, in: catName)
        && !matchesRegex(mixedIncomeCatRegex, in: catName) {
        return true
      }
      if matchesRegex(refundCueRegex, in: tx.merchant)
        || matchesRegex(refundCueRegex, in: tx.note) {
        return true
      }
      if !tx.rawText.isEmpty {
        let range = NSRange(tx.rawText.startIndex..<tx.rawText.endIndex, in: tx.rawText)
        let cleanedRaw = refundNoiseRegex?.stringByReplacingMatches(
          in: tx.rawText,
          options: [],
          range: range,
          withTemplate: ""
        ) ?? tx.rawText
        if matchesRegex(refundCueRegex, in: cleanedRaw) {
          return true
        }
      }
      return false
    }

    let datedTxs: [(tx: TransactionRecordDTO, date: Date?)] = txs
      .map { ($0, parseDate($0.createdAt)) }
      .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }

    var todayExpense = 0.0
    var todayCount = 0
    var grossMonthExpense = 0.0
    var monthRefundTotal = 0.0
    var monthIncome = 0.0
    var catExpenseMap: [String: Double] = [:]
    var last7Days: [Double] = Array(repeating: 0.0, count: 7)
    let startOfToday = cal.startOfDay(for: now)

    let timeFmt = DateFormatter()
    timeFmt.dateFormat = "HH:mm"
    let mdTimeFmt = DateFormatter()
    mdTimeFmt.dateFormat = "M/d HH:mm"

    var recentItems: [WidgetTransactionItem] = []

    for entry in datedTxs {
      let tx = entry.tx
      let parsedDt = entry.date
      if let dt = parsedDt {
        let comps = cal.dateComponents([.year, .month, .day], from: dt)
        let sameMonth = comps.year == nowComps.year && comps.month == nowComps.month
        let sameDay = sameMonth && comps.day == nowComps.day

        if tx.type == "expense" {
          let txDayStart = cal.startOfDay(for: dt)
          if let diffDays = cal.dateComponents([.day], from: txDayStart, to: startOfToday).day,
             diffDays >= 0 && diffDays < 7 {
            last7Days[6 - diffDays] += tx.amount
          }
        }

        if sameMonth {
          if tx.type == "expense" {
            grossMonthExpense += tx.amount
            catExpenseMap[tx.categoryId, default: 0] += tx.amount
            if sameDay {
              todayExpense += tx.amount
              todayCount += 1
            }
          } else {
            let refund = isRefundTransaction(tx)
            if refund {
              monthRefundTotal += tx.amount
            }
            if !offsetRefund || !refund {
              monthIncome += tx.amount
            }
          }
        }
      }

      if recentItems.count < 6 {
        let cat = catById[tx.categoryId]
        let iconKey = (cat?.iconKey?.isEmpty == false ? cat?.iconKey : nil) ?? tx.categoryId
        let hex = WidgetCategoryIconMapper.inkHex(for: tx.categoryId, colorHex: cat?.colorHex)
        let timeLabel: String
        if let dt = parsedDt {
          if cal.isDateInToday(dt) {
            timeLabel = "今天 \(timeFmt.string(from: dt))"
          } else if cal.isDateInYesterday(dt) {
            timeLabel = "昨天 \(timeFmt.string(from: dt))"
          } else {
            timeLabel = mdTimeFmt.string(from: dt)
          }
        } else {
          timeLabel = String(tx.createdAt.prefix(10))
        }
        recentItems.append(
          WidgetTransactionItem(
            id: tx.id,
            merchant: tx.merchant.isEmpty ? tx.categoryName : tx.merchant,
            categoryName: tx.categoryName,
            iconKey: iconKey,
            colorHex: hex,
            amount: tx.amount,
            isExpense: tx.type == "expense",
            timeLabel: timeLabel,
            paymentMethod: tx.paymentMethod
          )
        )
      }
    }

    let monthExpense = offsetRefund
      ? max(0, grossMonthExpense - monthRefundTotal)
      : grossMonthExpense
    let monthlyBudget = ai.monthlyBudget > 0 ? ai.monthlyBudget : 3000.0
    let daysRange = cal.range(of: .day, in: .month, for: now)
    let totalDays = daysRange?.count ?? 30
    let curDay = nowComps.day ?? 1
    let remainingDays = max(1, totalDays - curDay + 1)
    let dailyAllowance = max(0, (monthlyBudget - monthExpense) / Double(remainingDays))

    let topCats: [WidgetCategoryStat] = catExpenseMap
      .sorted { $0.value > $1.value }
      .prefix(3)
      .map { (catId, sum) in
        let cat = catById[catId]
        let ratio = grossMonthExpense > 0 ? min(max(sum / grossMonthExpense, 0), 1) : 0
        return WidgetCategoryStat(
          id: catId,
          name: cat?.name ?? "其他支出",
          amount: sum,
          ratio: ratio,
          colorHex: WidgetCategoryIconMapper.inkHex(for: catId, colorHex: cat?.colorHex),
          iconKey: (cat?.iconKey?.isEmpty == false ? cat?.iconKey : nil) ?? catId
        )
      }

    let quickCats: [WatchQuickCategory] = cats
      .sorted { $0.sortOrder < $1.sortOrder }
      .prefix(14)
      .map { cat in
        WatchQuickCategory(
          id: cat.id,
          name: cat.name,
          type: cat.type,
          iconKey: (cat.iconKey?.isEmpty == false ? cat.iconKey : nil) ?? cat.id,
          colorHex: WidgetCategoryIconMapper.inkHex(for: cat.id, colorHex: cat.colorHex)
        )
      }

    let monthFmt = DateFormatter()
    monthFmt.dateFormat = "yyyy年M月"

    return WidgetSnapshot(
      updatedAtIso: currentIsoString(),
      monthLabel: monthFmt.string(from: now),
      todayExpense: (todayExpense * 100).rounded() / 100,
      todayCount: todayCount,
      monthExpense: (monthExpense * 100).rounded() / 100,
      monthIncome: (monthIncome * 100).rounded() / 100,
      monthlyBudget: (monthlyBudget * 100).rounded() / 100,
      dailyAllowance: (dailyAllowance * 100).rounded() / 100,
      remainingDaysInMonth: remainingDays,
      topCategories: topCats,
      recentTransactions: recentItems,
      quickCategories: quickCats.isEmpty ? WidgetSnapshot.empty.quickCategories : quickCats,
      last7DaysExpenses: last7Days.map { ($0 * 100).rounded() / 100 }
    )
  }

  /// 将最新账本摘要写入共享 Keychain，刷新全部桌面与锁屏小组件，并推送至配对的 Apple Watch。
  func syncWidgetAndWatchSnapshot() {
    let snapshot = buildWidgetSnapshot()
    let saveDiag = WidgetSnapshotStore.saveWithDiagnostic(snapshot)
    let monthStr = String(format: "%.2f", snapshot.monthExpense)
    let todayStr = String(format: "%.2f", snapshot.todayExpense)
    let level = (!saveDiag.ok || saveDiag.channel == "private_keychain_fallback") ? "warn" : "info"
    let msg: String
    if saveDiag.channel == "private_keychain_fallback" {
      msg = "小组件共享 Keychain 写入受限（OSStatus=\(saveDiag.osStatus)），已退回私有 Keychain，桌面小组件可能读不到数据（本月 ¥\(monthStr)）"
    } else if !saveDiag.ok {
      msg = "小组件快照写入失败（channel=\(saveDiag.channel) · OSStatus=\(saveDiag.osStatus)）"
    } else {
      msg = "小组件快照已同步（\(saveDiag.channel) · 本月 ¥\(monthStr) · 今日 ¥\(todayStr) · 最近 \(snapshot.recentTransactions.count) 笔）"
    }
    DiagnosticLogger.shared.log(
      runId: "widget_sync",
      source: "ios_widget",
      level: level,
      stage: "widget_snapshot_saved",
      message: msg,
      meta: [
        "channel": saveDiag.channel,
        "osStatus": "\(saveDiag.osStatus)",
        "accessGroup": saveDiag.accessGroup,
        "recentCount": "\(snapshot.recentTransactions.count)",
      ]
    )
    #if canImport(WidgetKit)
    WidgetCenter.shared.reloadAllTimelines()
    #endif
    WatchSessionManager.shared.pushSnapshotToWatch(snapshot)
  }

  /// 将刚入账的本地账本以 WebDAV 双向合并的方式安全写回云端（默认 2.0 秒总限时，绝不拖慢敲背面回执；超时后本地已落盘，下次进 App 自动补传）。
  func pushTransactionToCloudIfEnabled(_ record: TransactionRecordDTO, maxWaitSeconds: Double = 2.0) async -> Bool {
    let config = loadCloudConfig()
    guard config.isReady, config.autoSync else { return false }

    return await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        await self.performWebDavPush(record: record, config: config)
      }
      group.addTask {
        let nanos = UInt64(max(0.5, maxWaitSeconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanos)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }

  private func performWebDavPush(record: TransactionRecordDTO, config: CloudSyncConfigDTO) async -> Bool {
    guard let authHeader = makeBasicAuthHeader(username: config.username, password: config.password),
          let fileUrl = buildWebDavFileURL(config: config) else {
      return false
    }

    // 1. 拉取远端已有快照，防止覆盖其他设备的新增记录
    var getReq = URLRequest(url: fileUrl)
    getReq.httpMethod = "GET"
    getReq.timeoutInterval = 1.5
    getReq.setValue(authHeader, forHTTPHeaderField: "Authorization")

    var remoteSnapshot: WebDavSnapshotDTO?
    do {
      let (data, response) = try await URLSession.shared.data(for: getReq)
      guard let http = response as? HTTPURLResponse else { return false }
      if http.statusCode == 401 || http.statusCode == 403 {
        return false
      } else if http.statusCode == 200 && !data.isEmpty {
        remoteSnapshot = try? JSONDecoder().decode(WebDavSnapshotDTO.self, from: data)
      } else if http.statusCode == 404 || http.statusCode == 409 {
        await ensureWebDavDirectories(config: config, authHeader: authHeader)
      } else if !(200...299).contains(http.statusCode) {
        return false
      }
    } catch {
      return false
    }

    // 2. 合并本地全部账单 + 远端账单 + 删除墓碑
    let localTxs = loadTransactions()
    let localCategories = loadCategories()
    let localMethods = loadPaymentMethods()
    let localAi = loadAiConfig()
    let localMeta = loadSyncMeta()
    let localMerchantRules = loadMerchantRules()
    let localIgnoredMerchants = localMeta.ignoredMerchants ?? []
    let localDeletedRules = Set(localMeta.deletedMerchantRules ?? [])
    let localRecurringRules = loadRecurringRules()

    let remoteRules = remoteSnapshot?.merchantRules ?? [:]
    let remoteIgnored = remoteSnapshot?.ignoredMerchants ?? []
    let remoteDeletedRules = Set(remoteSnapshot?.deletedMerchantRules ?? [])
    let remoteRulesTs = remoteSnapshot?.merchantRulesUpdatedAt
    let localRulesTs = localMeta.merchantRulesUpdatedAt
    let useRemoteRules: Bool = {
      if let lTs = localRulesTs, let rTs = remoteRulesTs {
        return rTs > lTs
      }
      return localRulesTs == nil && (!remoteRules.isEmpty || !remoteIgnored.isEmpty)
    }()
    let mergedIgnoredMerchants = useRemoteRules ? remoteIgnored : localIgnoredMerchants
    var mergedDeletedRules = localDeletedRules.union(remoteDeletedRules)
    let newerRuleKeys = useRemoteRules ? remoteRules.keys : localMerchantRules.keys
    for k in newerRuleKeys { mergedDeletedRules.remove(k) }
    var mergedMerchantRules = useRemoteRules ? localMerchantRules : remoteRules
    for (k, v) in (useRemoteRules ? remoteRules : localMerchantRules) {
      mergedMerchantRules[k] = v
    }
    mergedMerchantRules = mergedMerchantRules.filter { (k, _) in
      !mergedDeletedRules.contains(k) && !Self.isMerchantIgnored(k, ignoredMerchants: mergedIgnoredMerchants)
    }
    let finalMerchantRulesTs = useRemoteRules ? (remoteRulesTs ?? localRulesTs) : (localRulesTs ?? remoteRulesTs)
    let mergedRecurringRules = (remoteSnapshot?.recurringRules?.isEmpty == false && localMeta.recurringRulesUpdatedAt == nil)
      ? (remoteSnapshot?.recurringRules ?? localRecurringRules)
      : (localRecurringRules.isEmpty ? (remoteSnapshot?.recurringRules ?? []) : localRecurringRules)

    var deletedSet = Set(localMeta.deletedIds)
    if let remoteDeleted = remoteSnapshot?.deletedIds {
      deletedSet.formUnion(remoteDeleted)
    }
    deletedSet.remove(record.id)

    var mergedMap: [String: TransactionRecordDTO] = [:]
    let upsert: (TransactionRecordDTO) -> Void = { tx in
      guard !deletedSet.contains(tx.id) else { return }
      if let existing = mergedMap[tx.id] {
        let existingTs = existing.updatedAt ?? existing.createdAt
        let incomingTs = tx.updatedAt ?? tx.createdAt
        if incomingTs >= existingTs {
          mergedMap[tx.id] = tx
        }
      } else {
        mergedMap[tx.id] = tx
      }
    }

    remoteSnapshot?.transactions?.forEach(upsert)
    localTxs.forEach(upsert)
    upsert(record)

    let mergedTxs = mergedMap.values.sorted { $0.createdAt > $1.createdAt }
    let mergedCats = (remoteSnapshot?.categories?.isEmpty == false && localMeta.categoriesUpdatedAt == nil)
      ? (remoteSnapshot?.categories ?? localCategories)
      : localCategories
    let mergedMethods = (remoteSnapshot?.paymentMethods?.isEmpty == false && localMeta.paymentMethodsUpdatedAt == nil)
      ? (remoteSnapshot?.paymentMethods ?? localMethods)
      : localMethods

    let snapshot = WebDavSnapshotDTO(
      version: 1,
      app: "海先生记账本",
      transactions: mergedTxs,
      categories: mergedCats,
      paymentMethods: mergedMethods,
      deletedIds: Array(Array(deletedSet).suffix(2000)),
      merchantRules: mergedMerchantRules,
      ignoredMerchants: mergedIgnoredMerchants,
      deletedMerchantRules: Array(mergedDeletedRules).sorted(),
      recurringRules: mergedRecurringRules,
      monthlyBudget: remoteSnapshot?.monthlyBudget ?? localAi.monthlyBudget,
      categoriesUpdatedAt: localMeta.categoriesUpdatedAt ?? remoteSnapshot?.categoriesUpdatedAt,
      paymentMethodsUpdatedAt: localMeta.paymentMethodsUpdatedAt ?? remoteSnapshot?.paymentMethodsUpdatedAt,
      budgetUpdatedAt: localMeta.budgetUpdatedAt ?? remoteSnapshot?.budgetUpdatedAt,
      merchantRulesUpdatedAt: finalMerchantRulesTs,
      recurringRulesUpdatedAt: localMeta.recurringRulesUpdatedAt ?? remoteSnapshot?.recurringRulesUpdatedAt,
      updatedAt: currentIsoString()
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let payload = try? encoder.encode(snapshot) else { return false }

    // 3. PUT 写回 WebDAV（若遇 409/404 自动建目录后重试一次）
    let firstCode = await putWebDavFile(url: fileUrl, authHeader: authHeader, body: payload)
    let ok: Bool
    if (200...299).contains(firstCode) {
      ok = true
    } else if firstCode == 409 || firstCode == 404 {
      await ensureWebDavDirectories(config: config, authHeader: authHeader)
      let retryCode = await putWebDavFile(url: fileUrl, authHeader: authHeader, body: payload)
      ok = (200...299).contains(retryCode)
    } else {
      ok = false
    }

    // 顺手并发拉取云端 parser_hotfix.json 并推送运行诊断日志 hai_ledger_diagnostics.log（静默，不阻断主账单入账）
    if ok {
      async let hotfixTask: Void = pullParserHotfixSilently(config: config, authHeader: authHeader)
      async let diagTask: Void = pushDiagnosticLogsSilently(config: config, authHeader: authHeader)
      _ = await (hotfixTask, diagTask)
    }
    return ok
  }

  /// 独立推送本地脱敏诊断日志到 WebDAV 同级文件 `<remoteDir>/hai_ledger_diagnostics.log`（用于快捷指令异常/提前返回时自动留档）。
  @discardableResult
  func pushDiagnosticLogsToCloudIfEnabled(maxWaitSeconds: Double = 1.5) async -> Bool {
    let config = loadCloudConfig()
    guard config.isReady, config.autoSync,
          let authHeader = makeBasicAuthHeader(username: config.username, password: config.password) else {
      return false
    }
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        await self.pushDiagnosticLogsSilently(config: config, authHeader: authHeader)
        return true
      }
      group.addTask {
        let nanos = UInt64(max(0.5, maxWaitSeconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanos)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }

  private func pushDiagnosticLogsSilently(config: CloudSyncConfigDTO, authHeader: String) async {
    guard let url = buildWebDavFileURL(config: config, fileName: remoteDiagnosticLogFileName) else { return }
    let report = DiagnosticLogger.shared.formatReadableReport(maxEntries: 260)
    guard let body = report.data(using: .utf8), !body.isEmpty else { return }
    let firstCode = await putWebDavFile(
      url: url,
      authHeader: authHeader,
      body: body,
      contentType: "text/plain; charset=utf-8"
    )
    if firstCode == 409 || firstCode == 404 {
      await ensureWebDavDirectories(config: config, authHeader: authHeader)
      _ = await putWebDavFile(
        url: url,
        authHeader: authHeader,
        body: body,
        contentType: "text/plain; charset=utf-8"
      )
    }
  }

  /// 静默拉取 WebDAV 上的 `parser_hotfix.json`，若云端更新时间更新则落盘覆盖本地缓存。
  private func pullParserHotfixSilently(config: CloudSyncConfigDTO, authHeader: String) async {
    guard let url = buildWebDavFileURL(config: config, fileName: remoteHotfixFileName) else { return }
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.timeoutInterval = 1.2
    req.setValue(authHeader, forHTTPHeaderField: "Authorization")
    guard let (data, response) = try? await URLSession.shared.data(for: req),
          let http = response as? HTTPURLResponse,
          http.statusCode == 200,
          !data.isEmpty,
          let remote = try? JSONDecoder().decode(ParserHotfixDTO.self, from: data) else {
      return
    }
    let local = loadParserHotfix()
    let remoteTs = remote.updatedAt ?? ""
    let localTs = local.updatedAt ?? ""
    if localTs.isEmpty || (!remoteTs.isEmpty && remoteTs > localTs) {
      saveParserHotfix(remote)
    }
  }

  // MARK: - WebDAV Helpers

  private func currentIsoString() -> String {
    isoString(from: Date())
  }

  private func isoString(from date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }

  private func makeBasicAuthHeader(username: String, password: String) -> String? {
    let raw = "\(username.trimmingCharacters(in: .whitespacesAndNewlines)):\(password.trimmingCharacters(in: .whitespacesAndNewlines))"
    guard let data = raw.data(using: .utf8) else { return nil }
    return "Basic \(data.base64EncodedString())"
  }

  private func normalizedBaseUrl(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    return trimmed
  }

  private func dirSegments(from remoteDir: String) -> [String] {
    remoteDir
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: "/")
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private func buildWebDavFileURL(
    config: CloudSyncConfigDTO,
    fileName: String? = nil
  ) -> URL? {
    var path = normalizedBaseUrl(config.webdavUrl)
    for seg in dirSegments(from: config.remoteDir) {
      let encoded = seg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? seg
      path += "/\(encoded)"
    }
    path += "/\(fileName ?? remoteSyncFileName)"
    return URL(string: path)
  }

  private func ensureWebDavDirectories(config: CloudSyncConfigDTO, authHeader: String) async {
    var current = normalizedBaseUrl(config.webdavUrl)
    for seg in dirSegments(from: config.remoteDir) {
      let encoded = seg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? seg
      current += "/\(encoded)"
      guard let url = URL(string: "\(current)/") else { continue }
      var req = URLRequest(url: url)
      req.httpMethod = "MKCOL"
      req.timeoutInterval = 1.5
      req.setValue(authHeader, forHTTPHeaderField: "Authorization")
      _ = try? await URLSession.shared.data(for: req)
    }
  }

  private func putWebDavFile(
    url: URL,
    authHeader: String,
    body: Data,
    contentType: String = "application/json; charset=utf-8"
  ) async -> Int {
    var req = URLRequest(url: url)
    req.httpMethod = "PUT"
    req.timeoutInterval = 1.5
    req.setValue(authHeader, forHTTPHeaderField: "Authorization")
    req.setValue(contentType, forHTTPHeaderField: "Content-Type")
    req.httpBody = body

    let cfg = URLSessionConfiguration.ephemeral
    cfg.waitsForConnectivity = false
    cfg.timeoutIntervalForRequest = 1.5
    cfg.timeoutIntervalForResource = 2.2
    cfg.urlCache = nil
    let session = URLSession(configuration: cfg)
    defer { session.finishTasksAndInvalidate() }

    guard let (_, response) = try? await session.data(for: req),
          let http = response as? HTTPURLResponse else {
      return 0
    }
    return http.statusCode
  }
}
