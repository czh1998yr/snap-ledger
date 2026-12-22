import Combine
import Foundation
import WatchConnectivity
import WatchKit

/// Apple Watch 端账本状态管理与 WatchConnectivity 双向同步器。
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
  @Published var snapshot: WidgetSnapshot
  @Published var isReachable: Bool = false
  @Published var isSyncing: Bool = false
  @Published var toastMessage: String?

  private let cacheKey = "com.mrhai.hailedger.watch.snapshot.v1"
  private var toastWorkItem: DispatchWorkItem?

  override init() {
    if let cachedData = UserDefaults.standard.data(forKey: "com.mrhai.hailedger.watch.snapshot.v1"),
       let decoded = WidgetSnapshotStore.decode(cachedData) {
      self.snapshot = decoded
    } else {
      self.snapshot = .empty
    }
    super.init()
    activateSession()
  }

  var quickCategories: [WatchQuickCategory] {
    let list = snapshot.quickCategories.filter { $0.type == "expense" }
    return list.isEmpty ? WidgetSnapshot.empty.quickCategories : list
  }

  private func activateSession() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  func showToast(_ message: String) {
    DispatchQueue.main.async {
      self.toastWorkItem?.cancel()
      self.toastMessage = message
      let work = DispatchWorkItem { [weak self] in
        self?.toastMessage = nil
      }
      self.toastWorkItem = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }
  }

  func requestRefresh(silent: Bool = false) {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated else { return }

    // 先消费 iPhone 后台推送过来的最新 applicationContext
    if !session.receivedApplicationContext.isEmpty {
      applyPayload(session.receivedApplicationContext)
    }

    guard session.isReachable else {
      if !silent {
        WKInterfaceDevice.current().play(.notification)
        showToast("靠近 iPhone 自动刷新")
      }
      return
    }

    DispatchQueue.main.async {
      self.isSyncing = true
    }

    session.sendMessage(
      ["action": "requestSnapshot"],
      replyHandler: { [weak self] reply in
        guard let self else { return }
        self.applyPayload(reply)
        DispatchQueue.main.async {
          self.isSyncing = false
          if !silent {
            WKInterfaceDevice.current().play(.click)
            self.showToast("已同步最新账本")
          }
        }
      },
      errorHandler: { [weak self] _ in
        guard let self else { return }
        DispatchQueue.main.async {
          self.isSyncing = false
          if !silent {
            self.showToast("已显示本地缓存")
          }
        }
      }
    )
  }

  func submitQuickLog(
    amount: Double,
    category: WatchQuickCategory,
    merchant: String,
    completion: @escaping (Bool) -> Void
  ) {
    guard amount > 0 else {
      completion(false)
      return
    }

    let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    let finalMerchant = trimmedMerchant.isEmpty ? category.name : trimmedMerchant
    let watchTxId = UUID().uuidString

    // 1. 先做本地乐观更新，腕上零延迟反馈
    applyOptimisticTransaction(
      id: "watch_\(watchTxId.prefix(8))",
      amount: amount,
      category: category,
      merchant: finalMerchant
    )
    WKInterfaceDevice.current().play(.success)

    let payload: [String: Any] = [
      "action": "quickLog",
      "watchTxId": watchTxId,
      "amount": amount,
      "type": category.type,
      "categoryId": category.id,
      "merchant": finalMerchant,
      "paymentMethod": "Apple Pay",
      "note": "Apple Watch 快记",
    ]

    guard WCSession.isSupported() else {
      showToast("已记录 ¥\(Self.formatCompact(amount))")
      completion(true)
      return
    }

    let session = WCSession.default
    if session.activationState == .activated && session.isReachable {
      session.sendMessage(
        payload,
        replyHandler: { [weak self] reply in
          guard let self else { return }
          self.applyPayload(reply)
          self.showToast("已入账 ¥\(Self.formatCompact(amount))")
          DispatchQueue.main.async { completion(true) }
        },
        errorHandler: { [weak self] _ in
          guard let self else { return }
          // 若瞬时通信中断，自动降级为后台队列保证不丢单
          session.transferUserInfo(payload)
          self.showToast("已暂存，靠近手机自动入账")
          DispatchQueue.main.async { completion(true) }
        }
      )
    } else {
      if session.activationState == .activated {
        session.transferUserInfo(payload)
      }
      showToast("已暂存，靠近手机自动入账")
      DispatchQueue.main.async { completion(true) }
    }
  }

  private func applyOptimisticTransaction(
    id: String,
    amount: Double,
    category: WatchQuickCategory,
    merchant: String
  ) {
    let isExpense = category.type != "income"
    let newItem = WidgetTransactionItem(
      id: id,
      merchant: merchant,
      categoryName: category.name,
      iconKey: category.iconKey,
      colorHex: category.colorHex,
      amount: amount,
      isExpense: isExpense,
      timeLabel: "刚刚",
      paymentMethod: "Apple Watch"
    )
    let cur = snapshot
    let newTodayExpense = cur.todayExpense + (isExpense ? amount : 0)
    let newTodayCount = cur.todayCount + (isExpense ? 1 : 0)
    let newMonthExpense = cur.monthExpense + (isExpense ? amount : 0)
    let newMonthIncome = cur.monthIncome + (isExpense ? 0 : amount)
    let remaining = max(0, cur.monthlyBudget - newMonthExpense)
    let days = max(1, cur.remainingDaysInMonth)
    let newDaily = cur.monthlyBudget > 0 ? (remaining / Double(days)) : 0

    let updated = WidgetSnapshot(
      updatedAtIso: ISO8601DateFormatter().string(from: Date()),
      monthLabel: cur.monthLabel,
      todayExpense: newTodayExpense,
      todayCount: newTodayCount,
      monthExpense: newMonthExpense,
      monthIncome: newMonthIncome,
      monthlyBudget: cur.monthlyBudget,
      dailyAllowance: newDaily,
      remainingDaysInMonth: cur.remainingDaysInMonth,
      topCategories: cur.topCategories,
      recentTransactions: Array(([newItem] + cur.recentTransactions).prefix(8)),
      quickCategories: cur.quickCategories,
      last7DaysExpenses: cur.last7DaysExpenses
    )
    saveAndPublish(updated)
  }

  private func applyPayload(_ payload: [String: Any]) {
    guard let data = payload["snapshot"] as? Data,
          let decoded = WidgetSnapshotStore.decode(data) else {
      return
    }
    saveAndPublish(decoded)
  }

  private func saveAndPublish(_ next: WidgetSnapshot) {
    if let data = WidgetSnapshotStore.encode(next) {
      UserDefaults.standard.set(data, forKey: cacheKey)
    }
    DispatchQueue.main.async {
      self.snapshot = next
    }
  }

  static func formatCompact(_ amount: Double) -> String {
    let absVal = abs(amount)
    if absVal < 0.005 { return "0" }
    if abs(absVal - absVal.rounded()) < 0.005 {
      return String(format: "%.0f", absVal)
    }
    return String(format: "%.2f", absVal)
  }

  // MARK: - WCSessionDelegate (watchOS)

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async {
      self.isReachable = session.isReachable
    }
    if activationState == .activated {
      if !session.receivedApplicationContext.isEmpty {
        applyPayload(session.receivedApplicationContext)
      }
      requestRefresh(silent: true)
    }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    DispatchQueue.main.async {
      self.isReachable = session.isReachable
    }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    applyPayload(applicationContext)
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    applyPayload(message)
  }
}
