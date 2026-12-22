import Foundation
import WatchConnectivity

/// iPhone 主 App 与 Apple Watch 配套应用之间的实时双向通信桥接（WatchConnectivity）：
/// - iPhone → Watch：推送最新账本摘要、预算、最近流水与快捷分类列表；
/// - Watch → iPhone：接收腕上快记账单，安全落盘、刷新桌面小组件、自动触发 WebDAV 同步，并通知 Flutter UI 即时刷新。
final class WatchSessionManager: NSObject, WCSessionDelegate, @unchecked Sendable {
  static let shared = WatchSessionManager()

  var onExternalLedgerChanged: (() -> Void)?

  private let dedupLock = NSLock()
  private var processedWatchIds: Set<String> = []

  func activate() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  func pushSnapshotToWatch(_ snapshot: WidgetSnapshot) {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated,
          session.isPaired,
          session.isWatchAppInstalled,
          let data = WidgetSnapshotStore.encode(snapshot) else {
      return
    }
    let payload: [String: Any] = [
      "snapshot": data,
      "updatedAt": Date().timeIntervalSince1970,
    ]
    try? session.updateApplicationContext(payload)
    if session.isReachable {
      session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
    }
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    guard activationState == .activated else { return }
    DispatchQueue.global(qos: .utility).async {
      let snapshot = LedgerStoreBridge.shared.buildWidgetSnapshot()
      self.pushSnapshotToWatch(snapshot)
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    handleIncomingWatchPayload(message, replyHandler: nil)
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    handleIncomingWatchPayload(message, replyHandler: replyHandler)
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    handleIncomingWatchPayload(userInfo, replyHandler: nil)
  }

  // MARK: - Payload Handling

  private func handleIncomingWatchPayload(
    _ payload: [String: Any],
    replyHandler: (([String: Any]) -> Void)?
  ) {
    let action = (payload["action"] as? String) ?? ""
    switch action {
    case "requestSnapshot":
      DispatchQueue.global(qos: .userInitiated).async {
        let snapshot = LedgerStoreBridge.shared.buildWidgetSnapshot()
        self.pushSnapshotToWatch(snapshot)
        if let data = WidgetSnapshotStore.encode(snapshot) {
          replyHandler?(["ok": true, "snapshot": data])
        } else {
          replyHandler?(["ok": false])
        }
      }

    case "quickLog":
      let amount = (payload["amount"] as? Double)
        ?? Double((payload["amount"] as? String) ?? "") ?? 0
      guard amount > 0 else {
        replyHandler?(["ok": false, "error": "无效金额"])
        return
      }
      let watchTxId = (payload["watchTxId"] as? String) ?? ""
      if !watchTxId.isEmpty {
        dedupLock.lock()
        let alreadyHandled = processedWatchIds.contains(watchTxId)
        if !alreadyHandled {
          processedWatchIds.insert(watchTxId)
          if processedWatchIds.count > 200 {
            processedWatchIds.removeFirst()
          }
        }
        dedupLock.unlock()
        if alreadyHandled {
          let snapshot = LedgerStoreBridge.shared.buildWidgetSnapshot()
          if let data = WidgetSnapshotStore.encode(snapshot) {
            replyHandler?(["ok": true, "snapshot": data])
          } else {
            replyHandler?(["ok": true])
          }
          return
        }
      }

      let type = (payload["type"] as? String) == "income" ? "income" : "expense"
      let categoryId = (payload["categoryId"] as? String) ?? (type == "income" ? "refund" : "food")
      let rawMerchant = (payload["merchant"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let paymentMethod = (payload["paymentMethod"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Apple Pay"
      let note = (payload["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Apple Watch 快记"

      DispatchQueue.global(qos: .userInitiated).async {
        let categories = LedgerStoreBridge.shared.loadCategories()
        let cat = categories.first(where: { $0.id == categoryId })
          ?? categories.first(where: { $0.type == type })
          ?? ExpenseCategoryDTO(
            id: type == "income" ? "refund" : "other",
            name: type == "income" ? "退款/收款" : "其他支出",
            emoji: "●",
            colorHex: "#264653",
            type: type,
            sortOrder: 99,
            iconKey: type == "income" ? "refund" : "other"
          )
        let merchant = rawMerchant.isEmpty ? cat.name : rawMerchant
        do {
          let record = try LedgerStoreBridge.shared.appendTransaction(
            amount: amount,
            type: type,
            category: cat,
            merchant: merchant,
            paymentMethod: paymentMethod.isEmpty ? "Apple Pay" : paymentMethod,
            note: note,
            source: "manual",
            rawText: "Apple Watch 快记：\(merchant) ¥\(String(format: "%.2f", amount))"
          )
          let snapshot = LedgerStoreBridge.shared.buildWidgetSnapshot()
          self.pushSnapshotToWatch(snapshot)
          DispatchQueue.main.async {
            self.onExternalLedgerChanged?()
          }
          Task {
            _ = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(record)
          }
          if let data = WidgetSnapshotStore.encode(snapshot) {
            replyHandler?(["ok": true, "snapshot": data])
          } else {
            replyHandler?(["ok": true])
          }
        } catch {
          replyHandler?(["ok": false, "error": error.localizedDescription])
        }
      }

    default:
      replyHandler?(["ok": false])
    }
  }
}
