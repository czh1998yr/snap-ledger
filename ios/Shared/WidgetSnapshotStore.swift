import Foundation
import Security
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

/// 桌面小组件与 Apple Watch 共用的轻量账本摘要快照（由主 App 与快捷指令实时刷新）。
struct WidgetCategoryStat: Codable, Hashable, Sendable, Identifiable {
  let id: String
  let name: String
  let amount: Double
  let ratio: Double
  let colorHex: String
  let iconKey: String
}

struct WidgetTransactionItem: Codable, Hashable, Sendable, Identifiable {
  let id: String
  let merchant: String
  let categoryName: String
  let iconKey: String
  let colorHex: String
  let amount: Double
  let isExpense: Bool
  let timeLabel: String
  let paymentMethod: String
}

struct WatchQuickCategory: Codable, Hashable, Sendable, Identifiable {
  let id: String
  let name: String
  let type: String
  let iconKey: String
  let colorHex: String
}

struct WidgetSnapshot: Codable, Sendable {
  let updatedAtIso: String
  let monthLabel: String
  let todayExpense: Double
  let todayCount: Int
  let monthExpense: Double
  let monthIncome: Double
  let monthlyBudget: Double
  let dailyAllowance: Double
  let remainingDaysInMonth: Int
  let topCategories: [WidgetCategoryStat]
  let recentTransactions: [WidgetTransactionItem]
  let quickCategories: [WatchQuickCategory]
  /// 近 7 个自然日（从 6 天前到今天）每日支出总额，供「玄海流光」等小组件绘制真实潮汐趋势曲线。
  var last7DaysExpenses: [Double]? = nil

  var effectiveLast7DaysExpenses: [Double] {
    if let arr = last7DaysExpenses, arr.count == 7 {
      return arr
    }
    return [0, 0, 0, 0, 0, 0, todayExpense]
  }

  var budgetUsedRatio: Double {
    guard monthlyBudget > 0 else { return 0 }
    return min(max(monthExpense / monthlyBudget, 0), 1.5)
  }

  var remainingBudget: Double {
    monthlyBudget - monthExpense
  }

  static var empty: WidgetSnapshot {
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy年M月"
    return WidgetSnapshot(
      updatedAtIso: ISO8601DateFormatter().string(from: Date()),
      monthLabel: fmt.string(from: Date()),
      todayExpense: 0,
      todayCount: 0,
      monthExpense: 0,
      monthIncome: 0,
      monthlyBudget: 3000,
      dailyAllowance: 100,
      remainingDaysInMonth: 30,
      topCategories: [],
      recentTransactions: [],
      quickCategories: [
        WatchQuickCategory(id: "food", name: "餐饮美食", type: "expense", iconKey: "food", colorHex: "#264653"),
        WatchQuickCategory(id: "transport", name: "交通出行", type: "expense", iconKey: "transport", colorHex: "#B53322"),
        WatchQuickCategory(id: "shopping", name: "日用购物", type: "expense", iconKey: "shopping", colorHex: "#2A6F7F"),
        WatchQuickCategory(id: "coffee", name: "茶咖饮品", type: "expense", iconKey: "coffee", colorHex: "#5E8B7E"),
        WatchQuickCategory(id: "entertainment", name: "休闲娱乐", type: "expense", iconKey: "entertainment", colorHex: "#A6754B"),
        WatchQuickCategory(id: "other", name: "其他支出", type: "expense", iconKey: "other", colorHex: "#6B655B"),
      ],
      last7DaysExpenses: [0, 0, 0, 0, 0, 0, 0]
    )
  }

  static var placeholder: WidgetSnapshot {
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy年M月"
    return WidgetSnapshot(
      updatedAtIso: ISO8601DateFormatter().string(from: Date()),
      monthLabel: fmt.string(from: Date()),
      todayExpense: 68.50,
      todayCount: 3,
      monthExpense: 1842.60,
      monthIncome: 12000.00,
      monthlyBudget: 3000.00,
      dailyAllowance: 96.45,
      remainingDaysInMonth: 12,
      topCategories: [
        WidgetCategoryStat(id: "food", name: "餐饮美食", amount: 862.40, ratio: 0.47, colorHex: "#264653", iconKey: "food"),
        WidgetCategoryStat(id: "shopping", name: "日用购物", amount: 524.00, ratio: 0.28, colorHex: "#2A6F7F", iconKey: "shopping"),
        WidgetCategoryStat(id: "transport", name: "交通出行", amount: 268.20, ratio: 0.15, colorHex: "#B53322", iconKey: "transport"),
      ],
      recentTransactions: [
        WidgetTransactionItem(id: "p1", merchant: "瑞幸咖啡", categoryName: "餐饮美食", iconKey: "coffee", colorHex: "#264653", amount: 18.90, isExpense: true, timeLabel: "今天 09:15", paymentMethod: "微信支付"),
        WidgetTransactionItem(id: "p2", merchant: "示例小吃店", categoryName: "餐饮美食", iconKey: "food", colorHex: "#264653", amount: 36.00, isExpense: true, timeLabel: "今天 12:20", paymentMethod: "浦发银行"),
        WidgetTransactionItem(id: "p3", merchant: "地铁出行", categoryName: "交通出行", iconKey: "subway", colorHex: "#B53322", amount: 5.00, isExpense: true, timeLabel: "今天 08:40", paymentMethod: "Apple Pay"),
        WidgetTransactionItem(id: "p4", merchant: "山姆会员商店", categoryName: "日用购物", iconKey: "cart", colorHex: "#2A6F7F", amount: 248.00, isExpense: true, timeLabel: "昨天 19:30", paymentMethod: "招商银行"),
      ],
      quickCategories: WidgetSnapshot.empty.quickCategories,
      last7DaysExpenses: [42.0, 88.5, 64.0, 126.0, 95.5, 52.0, 68.5]
    )
  }
}

/// 将 Flutter 端 62 款 `iconKey` 无缝映射为 iOS / watchOS 原生 SF Symbols。
enum WidgetCategoryIconMapper {
  static func sfSymbol(for iconKey: String?, fallbackId: String = "") -> String {
    let key = (iconKey?.isEmpty == false ? iconKey! : fallbackId).lowercased()
    switch key {
    case "food": return "fork.knife"
    case "coffee": return "cup.and.saucer.fill"
    case "drink": return "wineglass.fill"
    case "bakery": return "birthday.cake.fill"
    case "fastfood", "lunch": return "takeoutbag.and.cup.and.straw.fill"
    case "ramen": return "flame.fill"
    case "icecream": return "snowflake"
    case "cake": return "birthday.cake.fill"
    case "grocery": return "basket.fill"
    case "shopping": return "bag.fill"
    case "cart": return "cart.fill"
    case "clothes": return "tshirt.fill"
    case "beauty": return "sparkles"
    case "digital": return "desktopcomputer"
    case "phone": return "iphone"
    case "headphones": return "headphones"
    case "watch": return "applewatch"
    case "package": return "shippingbox.fill"
    case "store": return "storefront.fill"
    case "transport": return "car.fill"
    case "subway": return "tram.fill"
    case "bus": return "bus.fill"
    case "taxi": return "car.side.fill"
    case "bike": return "bicycle"
    case "fuel": return "fuelpump.fill"
    case "parking": return "parkingsign.circle.fill"
    case "travel": return "airplane"
    case "train": return "train.side.front.car"
    case "hotel": return "bed.double.fill"
    case "housing": return "house.fill"
    case "electric": return "bolt.fill"
    case "water": return "drop.fill"
    case "wifi": return "wifi"
    case "furniture": return "chair.lounge.fill"
    case "kitchen": return "refrigerator.fill"
    case "repair": return "wrench.and.screwdriver.fill"
    case "clean": return "sparkles"
    case "laundry": return "washer.fill"
    case "plant": return "leaf.fill"
    case "entertainment": return "film.fill"
    case "game": return "gamecontroller.fill"
    case "music": return "music.note"
    case "camera": return "camera.fill"
    case "sport": return "figure.run"
    case "outdoor": return "tree.fill"
    case "medical": return "cross.case.fill"
    case "medicine": return "pills.fill"
    case "education": return "book.fill"
    case "school": return "graduationcap.fill"
    case "social": return "gift.fill"
    case "pet": return "pawprint.fill"
    case "baby": return "figure.2.and.child.holdinghands"
    case "love": return "heart.fill"
    case "party": return "party.popper.fill"
    case "work": return "briefcase.fill"
    case "salary": return "banknote.fill"
    case "bonus": return "star.circle.fill"
    case "invest": return "chart.line.uptrend.xyaxis"
    case "savings": return "building.columns.fill"
    case "refund": return "arrow.uturn.backward.circle.fill"
    default: return "doc.text.fill"
    }
  }

  static func inkHex(for categoryId: String, colorHex: String?) -> String {
    if let hex = colorHex, !hex.isEmpty, categoryId.hasPrefix("cat_") {
      return hex
    }
    switch categoryId {
    case "food": return "#264653"
    case "shopping": return "#2A6F7F"
    case "transport": return "#B53322"
    case "entertainment": return "#5E8B7E"
    case "housing": return "#A6754B"
    case "medical": return "#8C3B3B"
    case "education": return "#3E5C76"
    case "social": return "#B77B3A"
    case "salary": return "#2E6F5E"
    case "refund": return "#3B7A69"
    default:
      return (colorHex?.isEmpty == false ? colorHex! : "#264653")
    }
  }
}

/// 跨进程小组件快照存储：
/// 1. 优先通过同团队动态 Keychain Access Group（`<TeamID>.hailedger.widget`）在主 App 与 Widget 扩展间共享数据，
///    无需在苹果开发者后台额外申请 App Group 权限，同时兼容公司开发证书与 SideStore 个人签名；
/// 2. 若描述文件恰好包含 App Group，也同步写入共享文件作为双保险。
enum WidgetSnapshotStore {
  private static let keychainService = "com.mrhai.hailedger.widget.snapshot"
  private static let keychainAccount = "latest_v1"
  private static let probeService = "com.mrhai.hailedger.teamprobe"
  private static let probeAccount = "prefix"
  private static let sharedGroupSuffix = "hailedger.widget"
  private static let cacheLock = NSLock()
  private static var cachedAccessGroup: String?

  static func encode(_ snapshot: WidgetSnapshot) -> Data? {
    try? JSONEncoder().encode(snapshot)
  }

  static func decode(_ data: Data) -> WidgetSnapshot? {
    try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
  }

  /// 动态探测当前签名团队前缀（如 `VNF8D63KDW` 或 SideStore 的个人 Team ID），免去硬编码。
  private static func resolveSharedAccessGroup() -> String? {
    cacheLock.lock()
    if let cached = cachedAccessGroup {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: probeService,
      kSecAttrAccount as String: probeAccount,
      kSecReturnAttributes as String: true,
    ]
    var item: CFTypeRef?
    var status = SecItemCopyMatching(baseQuery as CFDictionary, &item)
    if status == errSecItemNotFound {
      var addQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: probeService,
        kSecAttrAccount as String: probeAccount,
        kSecValueData as String: Data("1".utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      _ = SecItemAdd(addQuery as CFDictionary, nil)
      addQuery.removeAll()
      status = SecItemCopyMatching(baseQuery as CFDictionary, &item)
    }

    if status == errSecSuccess,
       let dict = item as? [String: Any],
       let fullGroup = dict[kSecAttrAccessGroup as String] as? String,
       let teamPrefix = fullGroup.split(separator: ".").first,
       teamPrefix.count >= 6 {
      let resolved = "\(teamPrefix).\(sharedGroupSuffix)"
      cacheLock.lock()
      cachedAccessGroup = resolved
      cacheLock.unlock()
      return resolved
    }
    return nil
  }

  private static func appGroupFileURL() -> URL? {
    guard let groupId = Bundle.main.object(forInfoDictionaryKey: "HaiLedgerAppGroup") as? String,
          !groupId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: groupId)?
      .appendingPathComponent("widget_snapshot.json")
  }

  @discardableResult
  static func save(_ snapshot: WidgetSnapshot) -> Bool {
    saveWithDiagnostic(snapshot).ok
  }

  /// 写入小组件共享快照并返回具体存储通道与 Keychain 状态码，便于运行诊断日志直接排查签名/权限问题。
  static func saveWithDiagnostic(
    _ snapshot: WidgetSnapshot
  ) -> (ok: Bool, channel: String, accessGroup: String, osStatus: Int32) {
    guard let data = encode(snapshot) else {
      return (false, "encode_failed", "", -1)
    }

    var appGroupWritten = false
    if let fileUrl = appGroupFileURL() {
      if (try? data.write(to: fileUrl, options: .atomic)) != nil {
        appGroupWritten = true
      }
    }

    let resolvedGroup = resolveSharedAccessGroup()
    var baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
    ]
    if let group = resolvedGroup {
      baseQuery[kSecAttrAccessGroup as String] = group
    }

    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]

    let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess {
      let ch = resolvedGroup != nil ? "shared_keychain" : "default_keychain"
      return (true, appGroupWritten ? "app_group+\(ch)" : ch, resolvedGroup ?? "", updateStatus)
    }

    var addQuery = baseQuery
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus == errSecSuccess {
      let ch = resolvedGroup != nil ? "shared_keychain" : "default_keychain"
      return (true, appGroupWritten ? "app_group+\(ch)" : ch, resolvedGroup ?? "", addStatus)
    }

    // 若指定共享组失败（例如无 entitlements 的模拟器/单目标或 SideStore 剥离共享组），退回默认应用 Keychain 保证不崩溃
    if baseQuery[kSecAttrAccessGroup as String] != nil {
      baseQuery.removeValue(forKey: kSecAttrAccessGroup as String)
      let fbUpdate = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
      if fbUpdate == errSecSuccess {
        return (true, "private_keychain_fallback", resolvedGroup ?? "", addStatus)
      }
      var fallbackAdd = baseQuery
      fallbackAdd[kSecValueData as String] = data
      fallbackAdd[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let fbAdd = SecItemAdd(fallbackAdd as CFDictionary, nil)
      return (fbAdd == errSecSuccess, "private_keychain_fallback", resolvedGroup ?? "", addStatus)
    }
    return (appGroupWritten, appGroupWritten ? "app_group_only" : "keychain_failed", resolvedGroup ?? "", addStatus)
  }

  static func load() -> WidgetSnapshot? {
    if let fileUrl = appGroupFileURL(),
       let data = try? Data(contentsOf: fileUrl),
       let decoded = decode(data) {
      return decoded
    }

    func readWithGroup(_ group: String?) -> WidgetSnapshot? {
      var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: keychainService,
        kSecAttrAccount as String: keychainAccount,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
      ]
      if let group {
        query[kSecAttrAccessGroup as String] = group
      }
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      guard status == errSecSuccess, let data = item as? Data else {
        return nil
      }
      return decode(data)
    }

    if let group = resolveSharedAccessGroup(), let hit = readWithGroup(group) {
      return hit
    }
    return readWithGroup(nil)
  }
}

#if os(iOS) && canImport(ActivityKit)
/// 截屏/剪贴板「改用 AI 重新识别」期间的灵动岛与锁屏实时活动数据契约（Runner 与 HaiLedgerWidgets 共用）。
struct AiRecognitionActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// 0: 已提取原文；1: 连接并等待 AI 推理；2: 解析商户与用途；3: 已完成/已回退
    let stepIndex: Int
    /// 0.0 ... 1.0 平滑进度值
    let progress: Double
    /// 顶部主标题（如「AI 灵犀识别中」「AI 识别完成」）
    let statusTitle: String
    /// 当前阶段实时详情（如「已送出 268 字截屏原文，等待 deepseek-chat 推理…」）
    let stageDetail: String
    /// 开始时间戳，供灵动岛原生 `Text(startedAt, style: .timer)` 按秒实时递增计时
    let startedAt: Date
    let isCompleted: Bool
    let isFallback: Bool
  }

  let modelName: String
  let billContext: String
  let rawCharCount: Int
}
#endif
