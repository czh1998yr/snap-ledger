import AppIntents
import Foundation
import UIKit
import UniformTypeIdentifiers
#if canImport(ActivityKit)
import ActivityKit
#endif

enum SnapLedgerIntentError: Error, CustomLocalizedStringResourceConvertible {
  case invalidScreenshot
  case emptyOcrText
  case saveFailed

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .invalidScreenshot:
      return "无法读取传入的截屏图片，请检查快捷指令中是否已连接「截屏」动作。"
    case .emptyOcrText:
      return "未从截屏中识别到任何文字，请在支付成功页面重试。"
    case .saveFailed:
      return "保存账单失败，请稍后重试。"
    }
  }
}

/// 供 iOS 系统顶部弹窗展示的「消费用途」实体，内容直接同步自 Flutter 设置页。
struct CategoryAppEntity: AppEntity, Sendable {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "消费用途"
  static var defaultQuery = CategoryEntityQuery()

  static let aiReparseActionId = "__action_ai_reparse__"
  static let editAmountActionId = "__action_edit_amount__"

  static let aiReparseAction = CategoryAppEntity(
    id: aiReparseActionId,
    name: "改用 AI 重新识别",
    emoji: "✨",
    type: "expense",
    subtitleNote: "仅本次调用远程 AI 重算金额、商户与用途"
  )

  static let editAmountAction = CategoryAppEntity(
    id: editAmountActionId,
    name: "修改金额",
    emoji: "✏️",
    type: "expense",
    subtitleNote: "金额有误时当场修正后再选用途"
  )

  let id: String
  let name: String
  let emoji: String
  let type: String
  let subtitleNote: String?

  var displayRepresentation: DisplayRepresentation {
    let titleText = LocalizedStringResource(stringLiteral: "\(emoji) \(name)")
    if let subtitleNote, !subtitleNote.isEmpty {
      return DisplayRepresentation(
        title: titleText,
        subtitle: LocalizedStringResource(stringLiteral: subtitleNote)
      )
    }
    return DisplayRepresentation(title: titleText)
  }

  init(
    id: String,
    name: String,
    emoji: String,
    type: String,
    subtitleNote: String? = nil
  ) {
    self.id = id
    self.name = name
    self.emoji = emoji
    self.type = type
    self.subtitleNote = subtitleNote
  }

  init(dto: ExpenseCategoryDTO, subtitleNote: String? = nil) {
    self.id = dto.id
    self.name = dto.name
    self.emoji = dto.emoji
    self.type = dto.type
    self.subtitleNote = subtitleNote
  }
}

struct CategoryEntityQuery: EntityQuery {
  func entities(for identifiers: [CategoryAppEntity.ID]) async throws -> [CategoryAppEntity] {
    let all = LedgerStoreBridge.shared.loadCategories()
    var result = all
      .filter { identifiers.contains($0.id) }
      .map { CategoryAppEntity(dto: $0) }
    if identifiers.contains(CategoryAppEntity.aiReparseActionId) {
      result.append(CategoryAppEntity.aiReparseAction)
    }
    if identifiers.contains(CategoryAppEntity.editAmountActionId) {
      result.append(CategoryAppEntity.editAmountAction)
    }
    return result
  }

  func suggestedEntities() async throws -> [CategoryAppEntity] {
    LedgerStoreBridge.shared.loadCategories().map { CategoryAppEntity(dto: $0) }
  }
}

/// 辅助函数：把推荐分类排在顶部弹窗的第一位并加上「推荐」标签。
private func buildOrderedCategoryOptions(
  allCategories: [ExpenseCategoryDTO],
  type: String,
  suggestedCategoryId: String,
  usedAi: Bool,
  isLearnedMerchant: Bool = false
) -> [CategoryAppEntity] {
  let matching = allCategories.filter { $0.type == type }
  let pool = matching.isEmpty ? allCategories : matching
  var ordered: [CategoryAppEntity] = []
  var seenIds = Set<String>()

  if let suggested = pool.first(where: { $0.id == suggestedCategoryId }) {
    let note: String
    if isLearnedMerchant {
      note = "✨ 熟客常用用途"
    } else if usedAi {
      note = "✨ AI 推荐用途"
    } else {
      note = "✨ 智能推荐用途"
    }
    seenIds.insert(suggested.id)
    ordered.append(
      CategoryAppEntity(
        dto: suggested,
        subtitleNote: note
      )
    )
  }

  for dto in pool where dto.id != suggestedCategoryId && seenIds.insert(dto.id).inserted {
    ordered.append(CategoryAppEntity(dto: dto))
  }

  return ordered
}

/// 若识别到历史账单时间（非当天，或当天早于当前 10 分钟以上），格式化简短时间徽标用于弹窗与回执确认。
private func formatTransactionTimeBadge(_ date: Date?) -> String {
  guard let date else { return "" }
  let now = Date()
  let cal = Calendar.current
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "zh_CN")
  formatter.timeZone = .current

  if cal.isDate(date, inSameDayAs: now) {
    if now.timeIntervalSince(date) > 600 {
      formatter.dateFormat = "今天 HH:mm"
      return formatter.string(from: date)
    }
    return ""
  }

  let sameYear = cal.component(.year, from: date) == cal.component(.year, from: now)
  formatter.dateFormat = sameYear ? "MM-dd HH:mm" : "yyyy-MM-dd HH:mm"
  return formatter.string(from: date)
}

private final class ProgressTickerGate: @unchecked Sendable {
  private let lock = NSLock()
  private var finished = false

  var isFinished: Bool {
    lock.lock()
    defer { lock.unlock() }
    return finished
  }

  func markFinished() {
    lock.lock()
    finished = true
    lock.unlock()
  }
}

@MainActor
private func updateIntentProgress(
  _ progress: Progress,
  completedUnitCount: Int64? = nil,
  description: String? = nil,
  monotonic: Bool = true
) {
  if progress.totalUnitCount != 100 {
    progress.totalUnitCount = 100
  }
  if let unit = completedUnitCount {
    if !monotonic || unit > progress.completedUnitCount {
      progress.completedUnitCount = unit
    }
  }
  if let description {
    progress.localizedDescription = description
  }
}

@MainActor
private func prepareIntentProgress(
  _ progress: Progress,
  startUnit: Int64,
  description: String
) -> Int64 {
  progress.totalUnitCount = 100
  let start = max(progress.completedUnitCount, startUnit)
  progress.completedUnitCount = start
  progress.localizedDescription = description
  return start
}

@MainActor
private func advanceIntentProgress(
  _ progress: Progress,
  to nextUnit: Int64,
  gate: ProgressTickerGate
) {
  guard !gate.isFinished else { return }
  if nextUnit > progress.completedUnitCount {
    progress.completedUnitCount = nextUnit
  }
}

@MainActor
private func finishIntentProgress(
  _ progress: Progress,
  description: String = "完成"
) {
  if progress.totalUnitCount != 100 {
    progress.totalUnitCount = 100
  }
  progress.completedUnitCount = progress.totalUnitCount
  progress.localizedDescription = description
}

@MainActor
private func currentAppStateLabel() -> String {
  switch UIApplication.shared.applicationState {
  case .active: return "active"
  case .inactive: return "inactive"
  case .background: return "background"
  @unknown default: return "unknown"
  }
}

/// 检测设备是否处于锁屏状态：锁屏时绝对不可调用阻塞式交互弹窗（`requestDisambiguation` / `requestValue` / `requestConfirmation`），
/// 否则 iOS Shortcuts 会在后台干等约 4 分钟直至强杀 XPC 连接并报 `XPC error received on message reply handler`。
@MainActor
private func isDeviceLocked() -> Bool {
  !UIApplication.shared.isProtectedDataAvailable
}

private func resolveSuggestedCategoryDTO(
  categories: [ExpenseCategoryDTO],
  suggestedCategoryId: String,
  type: String
) -> ExpenseCategoryDTO {
  categories.first(where: { $0.id == suggestedCategoryId && $0.type == type })
    ?? categories.first(where: { $0.type == type })
    ?? categories.first
    ?? ExpenseCategoryDTO(
      id: type == "income" ? "refund" : "other",
      name: type == "income" ? "退款/收款" : "其他支出",
      emoji: type == "income" ? "↩️" : "📌",
      colorHex: "#636E72",
      type: type,
      sortOrder: 99
    )
}

private func isIntentCancellationError(_ error: Error) -> Bool {
  if error is CancellationError { return true }
  let nsErr = error as NSError
  if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError {
    return true
  }
  let desc = "\(type(of: error)) \(error.localizedDescription)".lowercased()
  return desc.contains("cancel") || desc.contains("取消")
}

/// 在后台 AppIntent 执行 OCR / 远程 AI 解析期间持续驱动 `ProgressReportingIntent.progress`，
/// 严格在主线程串行更新并保证进度单调递增，且在任务结束瞬间锁死写入闸门，绝不向已挂起在弹窗的 `Progress` 残留写入。
private func runWithAnimatedProgress<T>(
  progress: Progress,
  startUnit: Int64,
  targetUnit: Int64,
  description: String,
  operation: () async throws -> T
) async rethrows -> T {
  let effectiveStart = await prepareIntentProgress(
    progress,
    startUnit: startUnit,
    description: description
  )
  let effectiveTarget = max(effectiveStart, min(targetUnit, 99))
  let gate = ProgressTickerGate()
  let ticker = Task {
    var current = effectiveStart
    while !Task.isCancelled && !gate.isFinished && current < effectiveTarget {
      try? await Task.sleep(nanoseconds: 320_000_000)
      if Task.isCancelled || gate.isFinished { break }
      let remaining = effectiveTarget - current
      let step = max(Int64(1), remaining / 4)
      current = min(effectiveTarget, current + step)
      await advanceIntentProgress(progress, to: current, gate: gate)
    }
  }
  defer {
    gate.markFinished()
    ticker.cancel()
  }
  return try await operation()
}

/// 清理历史版本可能遗留的灵动岛 Live Activity：
/// 后台快捷指令统一只通过系统原生 `ProgressReportingIntent.progress` 驱动灵动岛/顶部进度环，
/// 彻底避免并发启动第二个 ActivityKit Live Activity 与 Shortcuts 灵动岛通道冲突导致顶部黑框卡死或吞掉弹窗。
private enum AiRecognitionProgressCoordinator {
  static func dismissAllImmediately() async {
    #if canImport(ActivityKit)
    for running in Activity<AiRecognitionActivityAttributes>.activities {
      await running.end(nil, dismissalPolicy: .immediate)
    }
    #endif
  }
}

/// 比较 AI 重识前后的字段变化，生成简短直观的变化提示（如「已更新商户与用途」）。
private func describeAiReparseDiff(
  before: SwiftParsedPayment,
  after: SwiftParsedPayment,
  beforeAmount: Double,
  afterAmount: Double
) -> String {
  var changed: [String] = []
  if abs(beforeAmount - afterAmount) >= 0.005 {
    changed.append("金额")
  }
  if before.merchant != after.merchant {
    changed.append("商户")
  }
  if before.suggestedCategoryId != after.suggestedCategoryId {
    changed.append("用途")
  }
  if before.paymentMethod != after.paymentMethod {
    changed.append("渠道")
  }
  if before.type != after.type {
    changed.append("收支类型")
  }
  if changed.isEmpty {
    return "与本地识别一致"
  }
  return "已更新\(changed.joined(separator: "、"))"
}

@MainActor
private func triggerSubtleHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
  let gen = UIImpactFeedbackGenerator(style: style)
  gen.prepare()
  gen.impactOccurred()
}

// MARK: - 1. 截屏识别记账（敲手机背面 / 操作按钮 / iOS 27 截屏自动化）

struct LogFromScreenshotIntent: AppIntent, ProgressReportingIntent {
  static var title: LocalizedStringResource = "截屏识别记账"
  static var description = IntentDescription("通过系统 Vision 离线 OCR 与可选 AI 识别支付截屏，顶部弹窗选择消费用途并记账，不切换当前 App。")
  static var openAppWhenRun: Bool = false

  @Parameter(
    title: "支付截屏",
    supportedContentTypes: [.image],
    inputConnectionBehavior: .connectToPreviousIntentResult
  )
  var screenshot: IntentFile

  @Parameter(title: "当前 App（可选，推荐接「获取当前 App」）")
  var sourceApp: String?

  @Parameter(title: "消费用途")
  var category: CategoryAppEntity?

  @Parameter(title: "交易金额")
  var amountOverride: Double?

  @Parameter(title: "交易时间")
  var transactionDateOverride: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("识别 \(\.$screenshot) 并弹窗记账") {
      \.$sourceApp
      \.$category
      \.$amountOverride
      \.$transactionDateOverride
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trace = DiagnosticRunTrace(source: "ios_screenshot", prefix: "scr")
    let appState = await currentAppStateLabel()
    let deviceLocked = await isDeviceLocked()
    var startMeta = DiagnosticLogger.runtimeSummary()
    startMeta["appState"] = appState
    startMeta["locked"] = deviceLocked ? "true" : "false"
    startMeta["hasFileUrl"] = screenshot.fileURL != nil ? "true" : "false"
    if let src = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
      startMeta["sourceApp"] = src
    }
    trace.step("intent_start", "进入截屏识别记账（状态=\(appState) · 锁屏=\(deviceLocked ? "是" : "否")）", meta: startMeta)

    do {
      let result = try await performScreenshotFlow(trace: trace)
      await finishIntentProgress(progress, description: "完成")
      return result
    } catch {
      await AiRecognitionProgressCoordinator.dismissAllImmediately()
      await finishIntentProgress(progress, description: "已结束")
      if isIntentCancellationError(error) {
        trace.warn("intent_cancelled", "用户取消或系统中断了本次截屏记账")
      } else {
        trace.error(
          "intent_error",
          "截屏记账异常终止：\(error.localizedDescription)",
          meta: ["errType": "\(type(of: error))"]
        )
        _ = await LedgerStoreBridge.shared.pushDiagnosticLogsToCloudIfEnabled(maxWaitSeconds: 1.2)
      }
      throw error
    }
  }

  private func performScreenshotFlow(trace: DiagnosticRunTrace) async throws -> some IntentResult & ProvidesDialog {
    await AiRecognitionProgressCoordinator.dismissAllImmediately()
    await updateIntentProgress(progress, completedUnitCount: 8, description: "正在读取截屏…", monotonic: false)

    let categories = LedgerStoreBridge.shared.loadCategories()
    let paymentMethods = LedgerStoreBridge.shared.loadPaymentMethods()
    let aiConfig = LedgerStoreBridge.shared.loadAiConfig()
    let merchantRules = LedgerStoreBridge.shared.loadMerchantRules()
    let hotfix = LedgerStoreBridge.shared.loadParserHotfix()

    let wantAutoVision = aiConfig.isVisionReady && aiConfig.effectiveAutoUseAi
    trace.step(
      "config_loaded",
      "已加载配置（自动AI=\(aiConfig.isAutoReady ? "开" : "关") · 视觉=\(wantAutoVision ? "开" : "关") · 快车道=\(aiConfig.effectiveAiFastTrack ? "开" : "关")）",
      meta: [
        "autoAi": aiConfig.isAutoReady ? "true" : "false",
        "visionAuto": wantAutoVision ? "true" : "false",
        "visionReady": aiConfig.isVisionReady ? "true" : "false",
        "fastTrack": aiConfig.effectiveAiFastTrack ? "true" : "false",
        "timeoutSec": "\(aiConfig.timeoutSeconds)",
        "cats": "\(categories.count)",
        "rules": "\(merchantRules.count)",
      ]
    )

    // 在单一后台 `ocrQueue` + `autoreleasepool` 中流式降采样并执行 OCR，绝不把数兆 `CGImage` 带出闭包；
    // 优先使用 fileURL 零拷贝流式读取，若因系统沙盒权限失败则无缝回退单次读取 screenshot.data；
    // 仅在开启「自动调用 AI + 视觉识图」时预生成脱敏 JPEG，离线模式下零视觉编码开销。
    let (spatialOcr, initialVisionJpeg): (SpatialOcrResult, Data?) = try await runWithAnimatedProgress(
      progress: progress,
      startUnit: 12,
      targetUnit: 34,
      description: "正在提取截屏版面与文字…"
    ) {
      if let fileURL = self.screenshot.fileURL {
        trace.step(
          "ocr_start",
          "开始端侧 Vision OCR（文件流式）",
          meta: [
            "viaFileUrl": "true",
            "buildVisionJpeg": wantAutoVision ? "true" : "false",
          ]
        )
        do {
          return try await SpatialOcrEngine.shared.recognizeForScreenshotIntent(
            fileURL: fileURL,
            fallbackData: nil,
            buildVisionJpeg: wantAutoVision,
            maxOcrPixelSize: 1536,
            visionMaxSide: 1024,
            visionQuality: 0.68,
            trace: trace
          )
        } catch {
          let fallbackData = self.screenshot.data
          guard !fallbackData.isEmpty else {
            throw SnapLedgerIntentError.invalidScreenshot
          }
          trace.warn(
            "ocr_fileurl_fallback",
            "fileURL 读取失败，自动回退内存字节（\(fallbackData.count)B）"
          )
          return try await SpatialOcrEngine.shared.recognizeForScreenshotIntent(
            fileURL: nil,
            fallbackData: fallbackData,
            buildVisionJpeg: wantAutoVision,
            maxOcrPixelSize: 1536,
            visionMaxSide: 1024,
            visionQuality: 0.68,
            trace: trace
          )
        }
      }
      let directData = self.screenshot.data
      guard !directData.isEmpty else {
        throw SnapLedgerIntentError.invalidScreenshot
      }
      trace.step(
        "ocr_start",
        "开始端侧 Vision OCR（内存字节 \(directData.count)B）",
        meta: [
          "viaFileUrl": "false",
          "buildVisionJpeg": wantAutoVision ? "true" : "false",
        ]
      )
      return try await SpatialOcrEngine.shared.recognizeForScreenshotIntent(
        fileURL: nil,
        fallbackData: directData,
        buildVisionJpeg: wantAutoVision,
        maxOcrPixelSize: 1536,
        visionMaxSide: 1024,
        visionQuality: 0.68,
        trace: trace
      )
    }
    var visionJpegData = initialVisionJpeg

    let ocrText = spatialOcr.plainText
    guard !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || visionJpegData != nil else {
      trace.warn("empty_ocr", "OCR 未提取到任何有效文字")
      throw SnapLedgerIntentError.emptyOcrText
    }

    let cleanedSourceApp = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines)
    let ignoredSourceApps: Set<String> = [
      "HaiLedger", "hailedger", "SnapLedger", "snapledger", "snap_ledger",
      "海先生记账本", "海先生记账", "快捷指令", "Shortcuts", "shortcuts", "SpringBoard",
    ]
    let effectiveSourceHint: String? = {
      guard let s = cleanedSourceApp, !s.isEmpty, !ignoredSourceApps.contains(s) else { return nil }
      return s
    }()

    // 误触在本 App 界面上截屏时直接忽略，不把海先生记账本自身文案当外部账单解析
    if category == nil && amountOverride == nil && SwiftPaymentParser.shared.isOwnAppScreen(ocrText) {
      trace.step("intent_done", "命中本应用自身界面，自动跳过")
      return .result(dialog: "当前画面为海先生记账本自身界面，已自动忽略，请在支付或账单页面触发截屏记账。")
    }

    let willAttemptVision = aiConfig.isVisionReady && visionJpegData != nil
    let autoAiEnabled = aiConfig.isAutoReady || (willAttemptVision && aiConfig.effectiveAutoUseAi)
    let parseStageDesc = willAttemptVision
      ? "AI 视觉统一识图中…"
      : (autoAiEnabled ? "AI 灵犀正在识账…" : "正在分析账单内容…")
    let intentProgress = progress
    trace.step(
      "parse_start",
      "开始解析账单（\(willAttemptVision ? "视觉AI" : (autoAiEnabled ? "文本AI" : "离线规则"))）",
      meta: [
        "ocrChars": "\(ocrText.count)",
        "hasVisionJpeg": visionJpegData != nil ? "true" : "false",
      ]
    )
    let screenResult = await runWithAnimatedProgress(
      progress: intentProgress,
      startUnit: 34,
      targetUnit: 50,
      description: parseStageDesc
    ) {
      await SwiftPaymentParser.shared.parseScreenshotItems(
        rawText: ocrText,
        sourceAppHint: effectiveSourceHint,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        merchantRules: merchantRules,
        spatialPromptText: spatialOcr.spatialPromptText,
        visionJpegData: visionJpegData,
        hotfix: hotfix,
        trace: trace,
        onStage: { stage in
          let mappedUnit = Int64(34 + Int((stage.progress * 16.0).rounded()))
          await updateIntentProgress(
            intentProgress,
            completedUnitCount: min(50, mappedUnit),
            description: stage.detail
          )
        }
      )
    }
    await updateIntentProgress(progress, completedUnitCount: 52, description: "识别完成，准备确认")

    // 保存脱敏后的最近一次截屏诊断样本（纯文本摘要，不含原图与密钥），便于在 App 内一键归档排查
    let parsedSummary = screenResult.items.map { item in
      let kind = item.type == "income" ? "收入" : "支出"
      return "\(kind) \(String(format: "%.2f", item.amount ?? 0)) · \(item.merchant)"
    }.joined(separator: " | ")
    trace.step(
      "parse_done",
      "解析完成：\(screenResult.items.count) 笔 · \(screenResult.diagnostic)",
      meta: [
        "itemCount": "\(screenResult.items.count)",
        "usedAi": screenResult.usedAi ? "true" : "false",
        "usedVision": screenResult.usedVision ? "true" : "false",
        "summary": parsedSummary,
      ]
    )
    LedgerStoreBridge.shared.saveLastScreenshotDebugSample(
      ocrText: ocrText,
      itemCount: screenResult.items.count,
      usedAi: screenResult.usedAi,
      diagnostic: screenResult.diagnostic,
      emptyReason: screenResult.emptyReason,
      parsedSummary: parsedSummary
    )

    // 结果分支 A：识别到 >= 2 笔独立账单（本地账单列表/群收款/聊天收款，或 VLM 统一多笔协议），走批量去重确认入账
    if category == nil && amountOverride == nil && screenResult.items.count >= 2 {
      let doneMsg = try await handleBatchScreenshotItems(
        screenResult.items,
        ocrText: ocrText,
        categories: categories,
        usedAi: screenResult.usedAi,
        trace: trace
      )
      trace.step("intent_done", doneMsg)
      return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMsg)))
    }

    // 结果分支 B：明确判定为 0 笔可入账（待支付、未确认收款、非交易页面或 AI 显式返回空数组）
    if category == nil && amountOverride == nil && screenResult.items.isEmpty,
       let emptyReason = screenResult.emptyReason,
       !emptyReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      trace.step("intent_done", "0 笔可入账：\(emptyReason)")
      return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: emptyReason)))
    }

    var parsed = screenResult.items.first ?? SwiftParsedPayment(
      amount: nil,
      type: "expense",
      merchant: "日常消费",
      paymentMethod: "其他支付",
      suggestedCategoryId: categories.first(where: { $0.id == "other" })?.id ?? "other",
      transactionTime: nil,
      note: "",
      usedAi: screenResult.usedAi,
      diagnostic: screenResult.diagnostic
    )

    let hasPaymentCue = SwiftPaymentParser.shared.hasPaymentContext(ocrText)
    var amountManuallyEdited = false
    var finalAmount: Double
    if let override = amountOverride, override > 0 {
      finalAmount = override
      amountManuallyEdited = true
    } else if let detected = parsed.amount, detected > 0 {
      finalAmount = detected
    } else {
      let askAmount: String
      if !hasPaymentCue {
        // 非账单页面误触（例如桌面/相册）不强行把无关图标文字套作商户名
        parsed = SwiftParsedPayment(
          amount: nil,
          type: parsed.type,
          merchant: "日常消费",
          paymentMethod: parsed.paymentMethod,
          suggestedCategoryId: parsed.suggestedCategoryId,
          transactionTime: parsed.transactionTime,
          note: parsed.note,
          usedAi: parsed.usedAi
        )
        askAmount = "当前画面不像支付账单（未识别到金额），点「取消」即可退出，或输入金额手动补记（元）"
      } else {
        askAmount = "未自动识别到金额（\(parsed.merchant)），请输入本次金额（元）"
      }
      if await isDeviceLocked() {
        trace.warn("locked_skip_amount_prompt", "设备处于锁屏状态且未识别到金额，避免阻塞 XPC，直接返回")
        return .result(dialog: "设备已锁屏且未识别到明确金额，请解锁后再试。")
      }
      trace.step("prompt_amount_enter", "弹出金额输入框（hasPaymentCue=\(hasPaymentCue ? "true" : "false")）")
      finalAmount = try await $amountOverride.requestValue(
        IntentDialog(LocalizedStringResource(stringLiteral: askAmount))
      )
      trace.step("prompt_amount_done", "用户已输入金额 ¥\(String(format: "%.2f", finalAmount))")
      amountManuallyEdited = true
    }

    var effectiveDate = transactionDateOverride ?? parsed.transactionTime
    var enrichTarget = LedgerStoreBridge.shared.findRecentGenericNotificationToEnrich(
      amount: finalAmount,
      type: parsed.type,
      occurredAt: effectiveDate ?? Date(),
      incomingMerchant: parsed.merchant
    )
    if enrichTarget == nil,
       let dup = LedgerStoreBridge.shared.findPotentialDuplicate(
        amount: finalAmount,
        type: parsed.type,
        occurredAt: effectiveDate ?? Date(),
        rawText: ocrText,
        merchant: parsed.merchant,
        incomingSource: "screenshot"
      ) {
      if await isDeviceLocked() {
        let skipMsg = "锁屏状态下检测到疑似重复账单（\(dup.record.merchant) ¥\(String(format: "%.2f", dup.record.amount))），已自动跳过。"
        trace.step("intent_done", skipMsg)
        return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: skipMsg)))
      }
      let dupDialog = "检测到疑似重复账单（\(dup.reason)）：已记过「\(dup.record.merchant)」¥\(String(format: "%.2f", dup.record.amount))，仍要重复记入吗？"
      trace.step("prompt_dup_enter", "弹出重复账单确认框（\(dup.reason)）")
      try await requestConfirmation(
        actionName: .continue,
        dialog: IntentDialog(LocalizedStringResource(stringLiteral: dupDialog))
      )
      trace.step("prompt_dup_done", "用户确认仍要继续记入重复账单")
    }

    var autoConfirmedStreak: Int? = nil
    var lockedAutoSaved = false
    let chosenEntity: CategoryAppEntity
    if let preset = category {
      chosenEntity = preset
      trace.step("category_preset", "使用预设用途：\(preset.name)")
    } else if let autoMatch = LedgerStoreBridge.shared.resolveAutoConfirmCategory(
      merchant: parsed.merchant,
      type: parsed.type,
      merchantRules: merchantRules,
      threshold: aiConfig.effectiveAutoConfirmThreshold
    ), let autoCat = categories.first(where: { $0.id == autoMatch.categoryId && $0.type == parsed.type }) {
      chosenEntity = CategoryAppEntity(dto: autoCat)
      autoConfirmedStreak = autoMatch.consecutiveCount
      trace.step("category_autoconfirm", "熟客直记命中：\(autoCat.name)（连记 \(autoMatch.consecutiveCount) 次）")
    } else if await isDeviceLocked() {
      let autoCat = resolveSuggestedCategoryDTO(
        categories: categories,
        suggestedCategoryId: parsed.suggestedCategoryId,
        type: parsed.type
      )
      chosenEntity = CategoryAppEntity(dto: autoCat)
      lockedAutoSaved = true
      trace.step("locked_auto_save", "设备已锁屏，免弹窗按推荐用途「\(autoCat.name)」自动入账")
    } else {
      var resolvedChoice: CategoryAppEntity? = nil
      var statusHint = ""
      for attemptIdx in 0..<4 {
        let curAmountStr = String(format: "%.2f", finalAmount)
        let curTimeBadge = formatTransactionTimeBadge(effectiveDate)
        let curTimeSuffix = curTimeBadge.isEmpty ? "" : "（\(curTimeBadge)）"
        let merchantKey = LedgerStoreBridge.normalizeMerchantKey(parsed.merchant)
        let isLearnedMerchant = !merchantKey.isEmpty && merchantRules[merchantKey] == parsed.suggestedCategoryId
        var options = buildOrderedCategoryOptions(
          allCategories: categories,
          type: parsed.type,
          suggestedCategoryId: parsed.suggestedCategoryId,
          usedAi: parsed.usedAi,
          isLearnedMerchant: isLearnedMerchant
        )
        if !parsed.usedAi && (aiConfig.hasCredentials || aiConfig.hasVisionCredentials) {
          options.append(CategoryAppEntity.aiReparseAction)
        }
        options.append(CategoryAppEntity.editAmountAction)

        if options.count < 2 {
          resolvedChoice = options.first
          trace.warn("prompt_disambig_skip", "候选用途少于 2 项，跳过弹窗直接落盘")
          break
        }

        let modeTag = parsed.usedAi ? "AI 识别到" : "识别到"
        let actionWord = parsed.type == "income" ? "收入/收款用途" : "消费用途"
        let typeBadge = parsed.type == "income" ? "收入" : "支出"
        let enrichHint = enrichTarget != nil ? "✨ 将合并补全原通知账单｜" : ""
        let prompt = "\(statusHint)\(enrichHint)\(modeTag)\(typeBadge) \(parsed.paymentMethod) ¥\(curAmountStr) · \(parsed.merchant)\(curTimeSuffix)，请选择\(actionWord)"
        trace.step(
          "prompt_disambig_enter",
          "弹出用途选择框（第 \(attemptIdx + 1) 轮 · \(options.count) 项 · \(parsed.merchant) ¥\(curAmountStr)）",
          meta: [
            "round": "\(attemptIdx + 1)",
            "options": "\(options.count)",
            "suggestedCat": parsed.suggestedCategoryId,
            "type": parsed.type,
          ]
        )
        let picked = try await $category.requestDisambiguation(
          among: options,
          dialog: IntentDialog(LocalizedStringResource(stringLiteral: prompt))
        )
        trace.step(
          "prompt_disambig_done",
          "用户已选择：\(picked.name)",
          meta: ["pickedId": picked.id]
        )

        if picked.id == CategoryAppEntity.aiReparseActionId {
          await triggerSubtleHaptic(.medium)
          let prevParsed = parsed
          let prevAmount = finalAmount
          let wantsVisionReparse = aiConfig.effectiveUseVisionForScreenshot && aiConfig.hasVisionCredentials
          if wantsVisionReparse && visionJpegData == nil {
            if let fileURL = self.screenshot.fileURL {
              visionJpegData = await SpatialOcrEngine.shared.buildVisionJpegLazily(
                fileURL: fileURL,
                fallbackData: nil,
                piiBoxes: spatialOcr.piiBoxes,
                maxSide: 1024,
                quality: 0.68
              )
            }
            if visionJpegData == nil {
              let fallbackData = self.screenshot.data
              if !fallbackData.isEmpty {
                visionJpegData = await SpatialOcrEngine.shared.buildVisionJpegLazily(
                  fileURL: nil,
                  fallbackData: fallbackData,
                  piiBoxes: spatialOcr.piiBoxes,
                  maxSide: 1024,
                  quality: 0.68
                )
              }
            }
          }
          let reparseUsesVision = wantsVisionReparse && visionJpegData != nil
          let reparseModel = reparseUsesVision ? aiConfig.effectiveVisionModel : aiConfig.model
          let reparseModelDisplay = reparseModel.isEmpty ? "AI 模型" : reparseModel
          trace.step(
            "ai_reparse_start",
            "手动召唤 AI 重识（\(reparseUsesVision ? "视觉" : "文本") · \(reparseModelDisplay)）",
            meta: ["mode": reparseUsesVision ? "vision" : "text", "model": reparseModelDisplay]
          )
          let reparseProgress = progress
          let reparseResult = await runWithAnimatedProgress(
            progress: reparseProgress,
            startUnit: 54,
            targetUnit: 92,
            description: reparseUsesVision
              ? "AI 视觉正在重新识别（\(reparseModelDisplay)）…"
              : "AI 灵犀正在重新识别（\(reparseModelDisplay)）…"
          ) {
            await SwiftPaymentParser.shared.parseScreenshotItems(
              rawText: ocrText,
              sourceAppHint: effectiveSourceHint,
              categories: categories,
              paymentMethods: paymentMethods,
              aiConfig: aiConfig,
              merchantRules: merchantRules,
              forceAi: true,
              spatialPromptText: spatialOcr.spatialPromptText,
              visionJpegData: visionJpegData,
              hotfix: hotfix,
              trace: trace,
              onStage: { stage in
                let mappedUnit = Int64(54 + Int((stage.progress * 38.0).rounded()))
                await updateIntentProgress(
                  reparseProgress,
                  completedUnitCount: min(92, mappedUnit),
                  description: stage.detail
                )
              }
            )
          }
          await triggerSubtleHaptic(reparseResult.usedAi ? .light : .rigid)
          await updateIntentProgress(
            progress,
            completedUnitCount: 94,
            description: reparseResult.usedAi ? "AI 识别完成" : "AI 未返回，保留本地结果"
          )

          let reparseSummary = reparseResult.items.map { item in
            let kind = item.type == "income" ? "收入" : "支出"
            return "\(kind) \(String(format: "%.2f", item.amount ?? 0)) · \(item.merchant)"
          }.joined(separator: " | ")
          trace.step(
            "ai_reparse_done",
            "AI 重识结束（usedAi=\(reparseResult.usedAi ? "true" : "false") · \(reparseResult.items.count) 笔 · \(reparseResult.diagnostic)）",
            meta: ["usedAi": reparseResult.usedAi ? "true" : "false", "itemCount": "\(reparseResult.items.count)"]
          )
          LedgerStoreBridge.shared.saveLastScreenshotDebugSample(
            ocrText: ocrText,
            itemCount: reparseResult.items.count,
            usedAi: reparseResult.usedAi,
            diagnostic: reparseResult.diagnostic,
            emptyReason: reparseResult.emptyReason,
            parsedSummary: reparseSummary
          )

          // 若重识后发现屏幕实际包含 >= 2 笔独立账单，无缝切入批量确认入账
          if reparseResult.items.count >= 2 {
            let doneMsg = try await handleBatchScreenshotItems(
              reparseResult.items,
              ocrText: ocrText,
              categories: categories,
              usedAi: reparseResult.usedAi,
              trace: trace
            )
            trace.step("intent_done", doneMsg)
            return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMsg)))
          }
          // 若 AI 重识明确判定该页面无任何已完成交易且未手动改价，直接说明原因退出
          if reparseResult.items.isEmpty && reparseResult.usedAi && !amountManuallyEdited,
             let emptyMsg = reparseResult.emptyReason,
             !emptyMsg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            trace.step("intent_done", "AI 重识判定 0 笔：\(emptyMsg)")
            return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: emptyMsg)))
          }

          let aiParsed = reparseResult.items.first ?? SwiftParsedPayment(
            amount: prevParsed.amount,
            type: prevParsed.type,
            merchant: prevParsed.merchant,
            paymentMethod: prevParsed.paymentMethod,
            suggestedCategoryId: prevParsed.suggestedCategoryId,
            transactionTime: prevParsed.transactionTime,
            note: prevParsed.note,
            usedAi: false,
            diagnostic: reparseResult.diagnostic
          )
          parsed = aiParsed
          if !amountManuallyEdited, let aiAmt = aiParsed.amount, aiAmt > 0 {
            finalAmount = aiAmt
          }
          effectiveDate = transactionDateOverride ?? aiParsed.transactionTime
          enrichTarget = LedgerStoreBridge.shared.findRecentGenericNotificationToEnrich(
            amount: finalAmount,
            type: parsed.type,
            occurredAt: effectiveDate ?? Date(),
            incomingMerchant: parsed.merchant
          )
          if aiParsed.usedAi {
            let diffSummary = describeAiReparseDiff(
              before: prevParsed,
              after: aiParsed,
              beforeAmount: prevAmount,
              afterAmount: finalAmount
            )
            let diagPart = aiParsed.diagnostic.isEmpty ? "" : "\(aiParsed.diagnostic) · "
            statusHint = "✨ AI 已重识（\(diagPart)\(diffSummary)）｜"
          } else {
            let reason = aiParsed.diagnostic.isEmpty ? "请检查网络或密钥" : aiParsed.diagnostic
            statusHint = "（AI 未返回：\(reason)，已保留本地结果）"
          }
          continue
        }

        if picked.id == CategoryAppEntity.editAmountActionId {
          let editPrompt = "当前金额 ¥\(curAmountStr)（\(parsed.merchant)），请输入正确金额（元）"
          trace.step("prompt_edit_amount_enter", "弹出修改金额输入框")
          let updatedAmount = try await $amountOverride.requestValue(
            IntentDialog(LocalizedStringResource(stringLiteral: editPrompt))
          )
          trace.step("prompt_edit_amount_done", "金额已改为 ¥\(String(format: "%.2f", updatedAmount))")
          if updatedAmount > 0 {
            finalAmount = updatedAmount
            amountManuallyEdited = true
            statusHint = ""
          }
          continue
        }

        resolvedChoice = picked
        break
      }

      if let resolved = resolvedChoice {
        chosenEntity = resolved
      } else {
        let fallbackCat = categories.first(where: { $0.id == parsed.suggestedCategoryId })
          ?? categories.first(where: { $0.type == parsed.type })
          ?? categories.first
          ?? ExpenseCategoryDTO(id: "other", name: "其他支出", emoji: "📌", colorHex: "#636E72", type: "expense", sortOrder: 8)
        chosenEntity = CategoryAppEntity(dto: fallbackCat)
      }
    }

    let amountStr = String(format: "%.2f", finalAmount)
    let timeBadge = formatTransactionTimeBadge(effectiveDate)

    let matchedDto = categories.first(where: { $0.id == chosenEntity.id })
      ?? ExpenseCategoryDTO(
        id: chosenEntity.id,
        name: chosenEntity.name,
        emoji: chosenEntity.emoji,
        colorHex: "#636E72",
        type: chosenEntity.type,
        sortOrder: 99
      )

    let savedRecord: TransactionRecordDTO
    var enrichedExisting = false
    trace.step("save_start", "开始落盘账单（\(matchedDto.name) ¥\(amountStr) · \(parsed.merchant)）")
    do {
      if let target = enrichTarget,
         let updated = try LedgerStoreBridge.shared.enrichExistingTransaction(
          id: target.id,
          category: matchedDto,
          merchant: parsed.merchant,
          paymentMethod: parsed.paymentMethod,
          note: parsed.note,
          rawText: ocrText,
          occurredAt: effectiveDate
        ) {
        savedRecord = updated
        enrichedExisting = true
      } else {
        savedRecord = try LedgerStoreBridge.shared.appendTransaction(
          amount: finalAmount,
          type: matchedDto.type,
          category: matchedDto,
          merchant: parsed.merchant,
          paymentMethod: parsed.paymentMethod,
          note: parsed.note,
          source: "screenshot",
          rawText: ocrText,
          occurredAt: effectiveDate
        )
      }
    } catch {
      trace.error("save_error", "落盘账单失败：\(error.localizedDescription)")
      throw SnapLedgerIntentError.saveFailed
    }
    trace.step(
      "save_done",
      "已写入本地账卷（\(enrichedExisting ? "补全原通知" : "新增") · \(matchedDto.name) ¥\(amountStr)）",
      meta: ["recordId": savedRecord.id, "enriched": enrichedExisting ? "true" : "false"]
    )

    await updateIntentProgress(progress, completedUnitCount: 96, description: "正在写入账卷…")
    let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(savedRecord)
    trace.step("cloud_sync_done", synced ? "WebDAV 即时同步成功" : "本地已保存（未同步或同步超时）", meta: ["synced": synced ? "true" : "false"])
    await AiRecognitionProgressCoordinator.dismissAllImmediately()
    await finishIntentProgress(progress, description: "记账完成")
    let syncSuffix = synced ? " · 已同步云端" : ""
    let detailPart = timeBadge.isEmpty ? parsed.merchant : "\(parsed.merchant) · \(timeBadge)"
    let doneMessage: String
    if enrichedExisting {
      doneMessage = "已合并补全通知账单：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    } else if let streak = autoConfirmedStreak {
      doneMessage = "已熟客直记：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart) · 连记\(streak + 1)次）\(syncSuffix)"
    } else if lockedAutoSaved {
      doneMessage = "锁屏已自动记账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    } else {
      doneMessage = "已记账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    }
    trace.step("intent_done", doneMessage)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMessage)))
  }

  /// 整屏多笔账单（本地列表/群收款 或 VLM 统一多笔输出）统一去重、二次确认与批量落盘。
  private func handleBatchScreenshotItems(
    _ batchItems: [SwiftParsedPayment],
    ocrText: String,
    categories: [ExpenseCategoryDTO],
    usedAi: Bool,
    trace: DiagnosticRunTrace? = nil
  ) async throws -> String {
    var pending: [SwiftParsedPayment] = []
    var skippedDupCount = 0
    for item in batchItems {
      guard let amt = item.amount, amt > 0 else { continue }
      let itemDate = item.transactionTime ?? Date()
      let dupOnDisk = LedgerStoreBridge.shared.findPotentialDuplicate(
        amount: amt,
        type: item.type,
        occurredAt: itemDate,
        rawText: ocrText,
        merchant: item.merchant,
        incomingSource: "screenshot"
      ) != nil
      let dupInBatch = pending.contains { prev in
        guard let prevAmt = prev.amount,
              prev.type == item.type,
              abs(prevAmt - amt) < 0.005 else { return false }
        let prevDate = prev.transactionTime ?? itemDate
        guard abs(prevDate.timeIntervalSince(itemDate)) <= 180 else { return false }
        return !LedgerStoreBridge.areDistinctConcreteMerchants(prev.merchant, item.merchant)
      }
      if dupOnDisk || dupInBatch {
        skippedDupCount += 1
      } else {
        pending.append(item)
      }
    }
    if pending.isEmpty {
      return "截屏中的 \(batchItems.count) 笔记录均已记过，已自动跳过。"
    }
    let sum = pending.reduce(0.0) { $0 + ($1.amount ?? 0) }
    let skipTip = skippedDupCount > 0 ? "（自动跳过 \(skippedDupCount) 笔重复）" : ""
    let allIncome = pending.allSatisfy { $0.type == "income" }
    let allExpense = pending.allSatisfy { $0.type == "expense" }
    let allGroupSplit = pending.allSatisfy { $0.merchant.contains("群收款") || $0.note.contains("群收款") }
    let signPrefix = allIncome ? "+" : ""
    let modePrefix = usedAi ? "AI 识别到" : "识别到"
    let batchTitle = allIncome ? "已收款" : (allGroupSplit ? "群收款" : "账单列表")
    let summaryAmountText = (allIncome || allExpense)
      ? "（共 \(signPrefix)¥\(String(format: "%.2f", sum))）"
      : "（含收入与支出）"
    let previewNames = pending.prefix(3).map { item in
      let itemSign = item.type == "income" ? "+" : ""
      return "\(item.merchant) \(itemSign)¥\(String(format: "%.2f", item.amount ?? 0))"
    }.joined(separator: "、")
    let confirmMsg = "\(modePrefix)\(batchTitle) \(pending.count) 笔新记录\(summaryAmountText)\(skipTip)：\(previewNames)，确认批量入账吗？"
    if await isDeviceLocked() {
      trace?.step("locked_auto_batch_save", "设备已锁屏，免弹窗直接批量入账 \(pending.count) 笔")
    } else {
      trace?.step("prompt_batch_confirm_enter", "弹出多笔批量入账确认框（\(pending.count) 笔）")
      try await requestConfirmation(
        actionName: .continue,
        dialog: IntentDialog(LocalizedStringResource(stringLiteral: confirmMsg))
      )
      trace?.step("prompt_batch_confirm_done", "用户确认批量入账 \(pending.count) 笔")
    }

    var lastSaved: TransactionRecordDTO?
    var savedCount = 0
    for item in pending {
      guard let amt = item.amount, amt > 0 else { continue }
      let cat = categories.first(where: { $0.id == item.suggestedCategoryId })
        ?? categories.first(where: { $0.type == item.type })
        ?? categories.first
        ?? ExpenseCategoryDTO(
          id: "other",
          name: "其他支出",
          emoji: "📌",
          colorHex: "#636E72",
          type: item.type,
          sortOrder: 99
        )
      if let rec = try? LedgerStoreBridge.shared.appendTransaction(
        amount: amt,
        type: cat.type,
        category: cat,
        merchant: item.merchant,
        paymentMethod: item.paymentMethod,
        note: item.note,
        source: "screenshot",
        rawText: ocrText,
        occurredAt: item.transactionTime
      ) {
        lastSaved = rec
        savedCount += 1
      }
    }
    var syncSuffix = ""
    if let lastSaved {
      let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(lastSaved)
      if synced { syncSuffix = " · 已同步云端" }
    }
    return "已批量入账 \(savedCount) 笔\(summaryAmountText)\(skipTip)\(syncSuffix)"
  }
}

// MARK: - 2. 通知识别记账（iOS 27 通知自动化 / 银行短信自动化）

struct LogFromNotificationIntent: AppIntent, ProgressReportingIntent {
  static var title: LocalizedStringResource = "通知识别记账"
  static var description = IntentDescription("解析银行推送、支付宝/微信通知或扣款短信，顶部自动弹窗选择消费用途并写入海先生记账本。")
  static var openAppWhenRun: Bool = false

  @Parameter(
    title: "通知或短信正文",
    inputConnectionBehavior: .connectToPreviousIntentResult
  )
  var notificationText: String

  @Parameter(title: "来源 App（可选）")
  var sourceApp: String?

  @Parameter(title: "消费用途")
  var category: CategoryAppEntity?

  @Parameter(title: "交易金额")
  var amountOverride: Double?

  @Parameter(title: "交易时间")
  var transactionDateOverride: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("解析 \(\.$notificationText) 并弹窗记账") {
      \.$sourceApp
      \.$category
      \.$amountOverride
      \.$transactionDateOverride
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trace = DiagnosticRunTrace(source: "ios_notification", prefix: "ntf")
    let appState = await currentAppStateLabel()
    let deviceLocked = await isDeviceLocked()
    trace.step(
      "intent_start",
      "进入通知识别记账（状态=\(appState) · 锁屏=\(deviceLocked ? "是" : "否") · \(notificationText.count) 字）",
      meta: [
        "appState": appState,
        "locked": deviceLocked ? "true" : "false",
        "chars": "\(notificationText.count)",
      ]
    )
    do {
      let result = try await performNotificationFlow(trace: trace)
      await finishIntentProgress(progress, description: "完成")
      return result
    } catch {
      await AiRecognitionProgressCoordinator.dismissAllImmediately()
      await finishIntentProgress(progress, description: "已结束")
      if isIntentCancellationError(error) {
        trace.warn("intent_cancelled", "通知识别记账已取消")
      } else {
        trace.error("intent_error", "通知识别记账异常：\(error.localizedDescription)")
        _ = await LedgerStoreBridge.shared.pushDiagnosticLogsToCloudIfEnabled(maxWaitSeconds: 1.2)
      }
      throw error
    }
  }

  private func performNotificationFlow(trace: DiagnosticRunTrace) async throws -> some IntentResult & ProvidesDialog {
    let trimmed = notificationText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      trace.step("intent_done", "通知内容为空，已跳过")
      return .result(dialog: "通知内容为空，已跳过记账。")
    }

    let categories = LedgerStoreBridge.shared.loadCategories()
    let paymentMethods = LedgerStoreBridge.shared.loadPaymentMethods()
    let aiConfig = LedgerStoreBridge.shared.loadAiConfig()
    let merchantRules = LedgerStoreBridge.shared.loadMerchantRules()
    let hotfix = LedgerStoreBridge.shared.loadParserHotfix()
    let notifProgress = progress
    var parsed = await runWithAnimatedProgress(
      progress: notifProgress,
      startUnit: 15,
      targetUnit: 50,
      description: aiConfig.isAutoReady ? "AI 灵犀正在解析通知…" : "正在识别通知账单…"
    ) {
      await SwiftPaymentParser.shared.parse(
        rawText: trimmed,
        sourceAppHint: sourceApp,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        merchantRules: merchantRules,
        hotfix: hotfix,
        trace: trace,
        onStage: { stage in
          let mappedUnit = Int64(15 + Int((stage.progress * 35.0).rounded()))
          await updateIntentProgress(
            notifProgress,
            completedUnitCount: min(50, mappedUnit),
            description: stage.detail
          )
        }
      )
    }
    await updateIntentProgress(progress, completedUnitCount: 52)
    trace.step(
      "parse_done",
      "通知解析完成：\(parsed.merchant) · \(parsed.amount.map { String(format: "%.2f", $0) } ?? "无金额")",
      meta: ["usedAi": parsed.usedAi ? "true" : "false", "type": parsed.type]
    )

    var amountManuallyEdited = false
    var finalAmount: Double
    if let override = amountOverride, override > 0 {
      finalAmount = override
      amountManuallyEdited = true
    } else if let detected = parsed.amount, detected > 0 {
      finalAmount = detected
    } else {
      // 通知里完全没有金额（如普通营销通知/聊天消息），静默跳过避免打扰用户
      trace.step("intent_done", "该通知未包含交易金额，已自动忽略")
      return .result(dialog: "该通知未包含交易金额，已自动忽略。")
    }

    var effectiveDate = transactionDateOverride ?? parsed.transactionTime
    if let dup = LedgerStoreBridge.shared.findPotentialDuplicate(
      amount: finalAmount,
      type: parsed.type,
      occurredAt: effectiveDate ?? Date(),
      rawText: trimmed,
      merchant: parsed.merchant,
      incomingSource: "notification"
    ) {
      let skipAmountStr = String(format: "%.2f", finalAmount)
      let skipMsg = "检测到疑似重复账单（已记录 \(dup.record.merchant) ¥\(skipAmountStr)），已自动跳过。"
      trace.step("intent_done", skipMsg)
      return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: skipMsg)))
    }
    var autoConfirmedStreak: Int? = nil
    var lockedAutoSaved = false
    let chosenEntity: CategoryAppEntity
    if let preset = category {
      chosenEntity = preset
      trace.step("category_preset", "通知使用预设用途：\(preset.name)")
    } else if let autoMatch = LedgerStoreBridge.shared.resolveAutoConfirmCategory(
      merchant: parsed.merchant,
      type: parsed.type,
      merchantRules: merchantRules,
      threshold: aiConfig.effectiveAutoConfirmThreshold
    ), let autoCat = categories.first(where: { $0.id == autoMatch.categoryId && $0.type == parsed.type }) {
      chosenEntity = CategoryAppEntity(dto: autoCat)
      autoConfirmedStreak = autoMatch.consecutiveCount
      trace.step("category_autoconfirm", "通知熟客直记命中：\(autoCat.name)（连记 \(autoMatch.consecutiveCount) 次）")
    } else if await isDeviceLocked() {
      // 关键防卡死：手机锁屏时绝不调用 requestDisambiguation，否则 16 个 App 的通知自动化会干等 4 分钟直到 XPC 断连并堵死所有快捷指令
      let autoCat = resolveSuggestedCategoryDTO(
        categories: categories,
        suggestedCategoryId: parsed.suggestedCategoryId,
        type: parsed.type
      )
      chosenEntity = CategoryAppEntity(dto: autoCat)
      lockedAutoSaved = true
      trace.step("locked_auto_save", "锁屏状态免弹窗直记：\(autoCat.name)（\(parsed.merchant) ¥\(String(format: "%.2f", finalAmount))）")
    } else {
      var resolvedChoice: CategoryAppEntity? = nil
      var statusHint = ""
      for _ in 0..<4 {
        let curAmountStr = String(format: "%.2f", finalAmount)
        let curTimeBadge = formatTransactionTimeBadge(effectiveDate)
        let curTimeSuffix = curTimeBadge.isEmpty ? "" : "（\(curTimeBadge)）"
        let merchantKey = LedgerStoreBridge.normalizeMerchantKey(parsed.merchant)
        let isLearnedMerchant = !merchantKey.isEmpty && merchantRules[merchantKey] == parsed.suggestedCategoryId
        var options = buildOrderedCategoryOptions(
          allCategories: categories,
          type: parsed.type,
          suggestedCategoryId: parsed.suggestedCategoryId,
          usedAi: parsed.usedAi,
          isLearnedMerchant: isLearnedMerchant
        )
        if !parsed.usedAi && aiConfig.hasCredentials {
          options.append(CategoryAppEntity.aiReparseAction)
        }
        options.append(CategoryAppEntity.editAmountAction)
        if options.count < 2 {
          resolvedChoice = options.first
          break
        }

        let modeTag = parsed.usedAi ? "AI 识别到" : "收到"
        let typeBadge = parsed.type == "income" ? "收入" : "支出"
        let actionWord = parsed.type == "income" ? "收入/收款用途" : "消费用途"
        let prompt = "\(statusHint)\(modeTag)\(typeBadge) \(parsed.paymentMethod) ¥\(curAmountStr) · \(parsed.merchant)\(curTimeSuffix)，请选择\(actionWord)"
        trace.step("prompt_disambig_enter", "通知记账弹出用途选择框（\(options.count) 项）")
        let picked = try await $category.requestDisambiguation(
          among: options,
          dialog: IntentDialog(LocalizedStringResource(stringLiteral: prompt))
        )
        trace.step("prompt_disambig_done", "用户选择用途：\(picked.name)")

        if picked.id == CategoryAppEntity.aiReparseActionId {
          await triggerSubtleHaptic(.medium)
          let prevParsed = parsed
          let prevAmount = finalAmount
          let notifReparseProgress = progress
          let aiParsed = await runWithAnimatedProgress(
            progress: notifReparseProgress,
            startUnit: 54,
            targetUnit: 92,
            description: "AI 灵犀正在重新识别（\(aiConfig.model.isEmpty ? "远程模型" : aiConfig.model)）…"
          ) {
            await SwiftPaymentParser.shared.parse(
              rawText: trimmed,
              sourceAppHint: sourceApp,
              categories: categories,
              paymentMethods: paymentMethods,
              aiConfig: aiConfig,
              merchantRules: merchantRules,
              forceAi: true,
              hotfix: hotfix,
              trace: trace,
              onStage: { stage in
                let mappedUnit = Int64(54 + Int((stage.progress * 38.0).rounded()))
                await updateIntentProgress(
                  notifReparseProgress,
                  completedUnitCount: min(92, mappedUnit),
                  description: stage.detail
                )
              }
            )
          }
          await triggerSubtleHaptic(aiParsed.usedAi ? .light : .rigid)
          await updateIntentProgress(progress, completedUnitCount: 94)
          parsed = aiParsed
          if !amountManuallyEdited, let aiAmt = aiParsed.amount, aiAmt > 0 {
            finalAmount = aiAmt
          }
          effectiveDate = transactionDateOverride ?? aiParsed.transactionTime
          if aiParsed.usedAi {
            let diffSummary = describeAiReparseDiff(
              before: prevParsed,
              after: aiParsed,
              beforeAmount: prevAmount,
              afterAmount: finalAmount
            )
            let diagPart = aiParsed.diagnostic.isEmpty ? "" : "\(aiParsed.diagnostic) · "
            statusHint = "✨ AI 已重识（\(diagPart)\(diffSummary)）｜"
          } else {
            let reason = aiParsed.diagnostic.isEmpty ? "请检查网络或密钥" : aiParsed.diagnostic
            statusHint = "（AI 未返回：\(reason)，已保留本地结果）"
          }
          continue
        }

        if picked.id == CategoryAppEntity.editAmountActionId {
          let editPrompt = "当前金额 ¥\(curAmountStr)（\(parsed.merchant)），请输入正确金额（元）"
          let updatedAmount = try await $amountOverride.requestValue(
            IntentDialog(LocalizedStringResource(stringLiteral: editPrompt))
          )
          if updatedAmount > 0 {
            finalAmount = updatedAmount
            amountManuallyEdited = true
            statusHint = ""
          }
          continue
        }

        resolvedChoice = picked
        break
      }

      if let resolved = resolvedChoice {
        chosenEntity = resolved
      } else {
        let fallbackCat = categories.first(where: { $0.id == parsed.suggestedCategoryId })
          ?? categories.first(where: { $0.type == parsed.type })
          ?? categories.first
          ?? ExpenseCategoryDTO(id: "other", name: "其他支出", emoji: "📌", colorHex: "#636E72", type: "expense", sortOrder: 8)
        chosenEntity = CategoryAppEntity(dto: fallbackCat)
      }
    }

    let amountStr = String(format: "%.2f", finalAmount)
    let timeBadge = formatTransactionTimeBadge(effectiveDate)

    let matchedDto = categories.first(where: { $0.id == chosenEntity.id })
      ?? ExpenseCategoryDTO(
        id: chosenEntity.id,
        name: chosenEntity.name,
        emoji: chosenEntity.emoji,
        colorHex: "#636E72",
        type: chosenEntity.type,
        sortOrder: 99
      )

    let effectiveNote: String
    if lockedAutoSaved && parsed.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      effectiveNote = "锁屏自动入账"
    } else {
      effectiveNote = parsed.note
    }

    let savedRecord: TransactionRecordDTO
    do {
      savedRecord = try LedgerStoreBridge.shared.appendTransaction(
        amount: finalAmount,
        type: matchedDto.type,
        category: matchedDto,
        merchant: parsed.merchant,
        paymentMethod: parsed.paymentMethod,
        note: effectiveNote,
        source: "notification",
        rawText: trimmed,
        occurredAt: effectiveDate
      )
    } catch {
      trace.error("save_error", "通知账单落盘失败：\(error.localizedDescription)")
      throw SnapLedgerIntentError.saveFailed
    }

    await updateIntentProgress(progress, completedUnitCount: 96, description: "正在写入账卷…")
    let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(savedRecord)
    await AiRecognitionProgressCoordinator.dismissAllImmediately()
    await finishIntentProgress(progress, description: "记账完成")
    let syncSuffix = synced ? " · 已同步云端" : ""
    let detailPart = timeBadge.isEmpty ? parsed.merchant : "\(parsed.merchant) · \(timeBadge)"
    let doneMessage: String
    if let streak = autoConfirmedStreak {
      doneMessage = "已熟客直记：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart) · 连记\(streak + 1)次）\(syncSuffix)"
    } else if lockedAutoSaved {
      doneMessage = "锁屏已自动入账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    } else {
      doneMessage = "已自动记账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    }
    trace.step("intent_done", doneMessage)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMessage)))
  }
}

// MARK: - 3. 快速记一笔（适配 Apple Pay 钱包交易自动化与 Siri 快捷记账）

struct QuickLogPaymentIntent: AppIntent, ProgressReportingIntent {
  static var title: LocalizedStringResource = "快速记一笔"
  static var description = IntentDescription("传入金额与商户（可直接连接 Apple Pay 交易自动化），弹窗选择用途并快速记账。")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "金额（元）")
  var amount: Double?

  @Parameter(title: "商户名称")
  var merchant: String?

  @Parameter(title: "支付方式")
  var paymentMethod: String?

  @Parameter(title: "消费用途")
  var category: CategoryAppEntity?

  @Parameter(title: "交易时间")
  var transactionDate: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("快速记账 \(\.$amount) 元 · \(\.$merchant)") {
      \.$paymentMethod
      \.$category
      \.$transactionDate
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trace = DiagnosticRunTrace(source: "ios_quicklog", prefix: "qlg")
    trace.step("intent_start", "进入快速记一笔")
    do {
      let result = try await performQuickLogFlow(trace: trace)
      await finishIntentProgress(progress, description: "完成")
      return result
    } catch {
      await finishIntentProgress(progress, description: "已结束")
      if isIntentCancellationError(error) {
        trace.warn("intent_cancelled", "快速记一笔已取消")
      } else {
        trace.error("intent_error", "快速记一笔异常：\(error.localizedDescription)")
      }
      throw error
    }
  }

  private func performQuickLogFlow(trace: DiagnosticRunTrace) async throws -> some IntentResult & ProvidesDialog {
    let finalAmount: Double
    if let provided = amount, provided > 0 {
      finalAmount = provided
    } else {
      finalAmount = try await $amount.requestValue(
        IntentDialog("请输入本次消费金额（元）")
      )
    }

    let merchantName = (merchant?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
      $0.isEmpty ? nil : $0
    } ?? "日常消费"

    let method = (paymentMethod?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
      $0.isEmpty ? nil : $0
    } ?? "Apple Pay"

    let categories = LedgerStoreBridge.shared.loadCategories()
    let paymentMethods = LedgerStoreBridge.shared.loadPaymentMethods()
    let aiConfig = LedgerStoreBridge.shared.loadAiConfig()
    let merchantRules = LedgerStoreBridge.shared.loadMerchantRules()
    let hotfix = LedgerStoreBridge.shared.loadParserHotfix()
    let parsed = await runWithAnimatedProgress(
      progress: progress,
      startUnit: 15,
      targetUnit: 85,
      description: aiConfig.isAutoReady ? "AI 灵犀正在匹配分类…" : "正在匹配消费用途…"
    ) {
      await SwiftPaymentParser.shared.parse(
        rawText: "\(method) \(merchantName) ¥\(String(format: "%.2f", finalAmount))",
        sourceAppHint: method,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        merchantRules: merchantRules,
        hotfix: hotfix,
        trace: trace
      )
    }
    await updateIntentProgress(progress, completedUnitCount: 92)

    let amountStr = String(format: "%.2f", finalAmount)
    let merchantKey = LedgerStoreBridge.normalizeMerchantKey(merchantName)
    let isLearnedMerchant = !merchantKey.isEmpty && merchantRules[merchantKey] == parsed.suggestedCategoryId
    var autoConfirmedStreak: Int? = nil
    let chosenEntity: CategoryAppEntity
    if let preset = category {
      chosenEntity = preset
    } else if let autoMatch = LedgerStoreBridge.shared.resolveAutoConfirmCategory(
      merchant: merchantName,
      type: "expense",
      merchantRules: merchantRules,
      threshold: aiConfig.effectiveAutoConfirmThreshold
    ), let autoCat = categories.first(where: { $0.id == autoMatch.categoryId && $0.type == "expense" }) {
      chosenEntity = CategoryAppEntity(dto: autoCat)
      autoConfirmedStreak = autoMatch.consecutiveCount
    } else if await isDeviceLocked() {
      let autoCat = resolveSuggestedCategoryDTO(
        categories: categories,
        suggestedCategoryId: parsed.suggestedCategoryId,
        type: "expense"
      )
      chosenEntity = CategoryAppEntity(dto: autoCat)
      trace.step("locked_auto_save", "锁屏状态免弹窗直记（Apple Pay/快速记账）：\(autoCat.name)")
    } else {
      let options = buildOrderedCategoryOptions(
        allCategories: categories,
        type: "expense",
        suggestedCategoryId: parsed.suggestedCategoryId,
        usedAi: parsed.usedAi,
        isLearnedMerchant: isLearnedMerchant
      )
      if options.count < 2, let only = options.first {
        chosenEntity = only
      } else if options.isEmpty {
        chosenEntity = CategoryAppEntity(
          dto: ExpenseCategoryDTO(id: "other", name: "其他支出", emoji: "📌", colorHex: "#636E72", type: "expense", sortOrder: 8)
        )
      } else {
        let prompt = "\(method) ¥\(amountStr) · \(merchantName)，请选择消费用途"
        trace.step("prompt_disambig_enter", "快速记一笔弹出用途选择框（\(options.count) 项）")
        chosenEntity = try await $category.requestDisambiguation(
          among: options,
          dialog: IntentDialog(LocalizedStringResource(stringLiteral: prompt))
        )
        trace.step("prompt_disambig_done", "用户选择用途：\(chosenEntity.name)")
      }
    }

    let matchedDto = categories.first(where: { $0.id == chosenEntity.id })
      ?? ExpenseCategoryDTO(
        id: chosenEntity.id,
        name: chosenEntity.name,
        emoji: chosenEntity.emoji,
        colorHex: "#636E72",
        type: matchedType(from: chosenEntity),
        sortOrder: 99
      )

    let sourceTag = method == "Apple Pay" ? "apple_pay" : "manual"
    let savedRecord: TransactionRecordDTO
    do {
      savedRecord = try LedgerStoreBridge.shared.appendTransaction(
        amount: finalAmount,
        type: matchedDto.type,
        category: matchedDto,
        merchant: merchantName,
        paymentMethod: method,
        note: parsed.note,
        source: sourceTag,
        rawText: "\(method) \(merchantName) ¥\(amountStr)",
        occurredAt: transactionDate
      )
    } catch {
      throw SnapLedgerIntentError.saveFailed
    }

    await updateIntentProgress(progress, completedUnitCount: 96, description: "正在写入账卷…")
    let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(savedRecord)
    await AiRecognitionProgressCoordinator.dismissAllImmediately()
    await finishIntentProgress(progress, description: "记账完成")
    let syncSuffix = synced ? " · 已同步云端" : ""
    let timeBadge = formatTransactionTimeBadge(transactionDate)
    let detailPart = timeBadge.isEmpty ? merchantName : "\(merchantName) · \(timeBadge)"
    let doneMessage: String
    if let streak = autoConfirmedStreak {
      doneMessage = "已熟客直记：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart) · 连记\(streak + 1)次）\(syncSuffix)"
    } else {
      doneMessage = "已记账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    }
    trace.step("intent_done", doneMessage)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMessage)))
  }

  private func matchedType(from entity: CategoryAppEntity) -> String {
    entity.type.isEmpty ? "expense" : entity.type
  }
}

// MARK: - 4. 剪贴板一键识别记账（零配置：安装即自动出现在快捷指令/轻点背面/Siri 中）

struct LogFromClipboardIntent: AppIntent, ProgressReportingIntent {
  static var title: LocalizedStringResource = "剪贴板识别记账"
  static var description = IntentDescription("直接读取刚复制的扣款短信或支付文字，顶部弹窗选用途并记账，无需手动拼快捷指令。")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "消费用途")
  var category: CategoryAppEntity?

  @Parameter(title: "交易金额")
  var amountOverride: Double?

  @Parameter(title: "交易时间")
  var transactionDateOverride: Date?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trace = DiagnosticRunTrace(source: "ios_clipboard", prefix: "clp")
    let appState = await currentAppStateLabel()
    trace.step("intent_start", "进入剪贴板识别记账（状态=\(appState)）", meta: ["appState": appState])
    do {
      let result = try await performClipboardFlow(trace: trace)
      await finishIntentProgress(progress, description: "完成")
      return result
    } catch {
      await AiRecognitionProgressCoordinator.dismissAllImmediately()
      await finishIntentProgress(progress, description: "已结束")
      if isIntentCancellationError(error) {
        trace.warn("intent_cancelled", "剪贴板识别记账已取消")
      } else {
        trace.error("intent_error", "剪贴板识别记账异常：\(error.localizedDescription)")
      }
      throw error
    }
  }

  private func performClipboardFlow(trace: DiagnosticRunTrace) async throws -> some IntentResult & ProvidesDialog {
    let rawText = await MainActor.run {
      UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    guard !rawText.isEmpty else {
      trace.step("intent_done", "剪贴板为空，已跳过")
      return .result(dialog: "剪贴板里还没有文字，请先复制一条支付或银行短信再试。")
    }

    let categories = LedgerStoreBridge.shared.loadCategories()
    let paymentMethods = LedgerStoreBridge.shared.loadPaymentMethods()
    let aiConfig = LedgerStoreBridge.shared.loadAiConfig()
    let merchantRules = LedgerStoreBridge.shared.loadMerchantRules()
    let hotfix = LedgerStoreBridge.shared.loadParserHotfix()
    let clipProgress = progress
    var parsed = await runWithAnimatedProgress(
      progress: clipProgress,
      startUnit: 15,
      targetUnit: 50,
      description: aiConfig.isAutoReady ? "AI 灵犀正在解析剪贴板…" : "正在识别剪贴板账单…"
    ) {
      await SwiftPaymentParser.shared.parse(
        rawText: rawText,
        sourceAppHint: nil,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        merchantRules: merchantRules,
        hotfix: hotfix,
        trace: trace,
        onStage: { stage in
          let mappedUnit = Int64(15 + Int((stage.progress * 35.0).rounded()))
          await updateIntentProgress(
            clipProgress,
            completedUnitCount: min(50, mappedUnit),
            description: stage.detail
          )
        }
      )
    }
    await updateIntentProgress(progress, completedUnitCount: 52)
    trace.step(
      "parse_done",
      "剪贴板解析完成：\(parsed.merchant) · \(parsed.amount.map { String(format: "%.2f", $0) } ?? "无金额")",
      meta: ["usedAi": parsed.usedAi ? "true" : "false", "chars": "\(rawText.count)"]
    )

    var amountManuallyEdited = false
    var finalAmount: Double
    if let override = amountOverride, override > 0 {
      finalAmount = override
      amountManuallyEdited = true
    } else if let detected = parsed.amount, detected > 0 {
      finalAmount = detected
    } else {
      let askAmount = "未从剪贴板识别到金额（\(parsed.merchant)），请输入本次金额（元）"
      finalAmount = try await $amountOverride.requestValue(
        IntentDialog(LocalizedStringResource(stringLiteral: askAmount))
      )
      amountManuallyEdited = true
    }

    var effectiveDate = transactionDateOverride ?? parsed.transactionTime
    if let dup = LedgerStoreBridge.shared.findPotentialDuplicate(
      amount: finalAmount,
      type: parsed.type,
      occurredAt: effectiveDate ?? Date(),
      rawText: rawText,
      merchant: parsed.merchant,
      incomingSource: "notification"
    ) {
      let dupDialog = "检测到疑似重复账单（\(dup.reason)）：已记过「\(dup.record.merchant)」¥\(String(format: "%.2f", dup.record.amount))，仍要重复记入吗？"
      try await requestConfirmation(
        actionName: .continue,
        dialog: IntentDialog(LocalizedStringResource(stringLiteral: dupDialog))
      )
    }

    var autoConfirmedStreak: Int? = nil
    let chosenEntity: CategoryAppEntity
    if let preset = category {
      chosenEntity = preset
    } else if let autoMatch = LedgerStoreBridge.shared.resolveAutoConfirmCategory(
      merchant: parsed.merchant,
      type: parsed.type,
      merchantRules: merchantRules,
      threshold: aiConfig.effectiveAutoConfirmThreshold
    ), let autoCat = categories.first(where: { $0.id == autoMatch.categoryId && $0.type == parsed.type }) {
      chosenEntity = CategoryAppEntity(dto: autoCat)
      autoConfirmedStreak = autoMatch.consecutiveCount
    } else if await isDeviceLocked() {
      let autoCat = resolveSuggestedCategoryDTO(
        categories: categories,
        suggestedCategoryId: parsed.suggestedCategoryId,
        type: parsed.type
      )
      chosenEntity = CategoryAppEntity(dto: autoCat)
      trace.step("locked_auto_save", "剪贴板锁屏免弹窗直记：\(autoCat.name)")
    } else {
      var resolvedChoice: CategoryAppEntity? = nil
      var statusHint = ""
      for _ in 0..<4 {
        let curAmountStr = String(format: "%.2f", finalAmount)
        let curTimeBadge = formatTransactionTimeBadge(effectiveDate)
        let curTimeSuffix = curTimeBadge.isEmpty ? "" : "（\(curTimeBadge)）"
        let merchantKey = LedgerStoreBridge.normalizeMerchantKey(parsed.merchant)
        let isLearnedMerchant = !merchantKey.isEmpty && merchantRules[merchantKey] == parsed.suggestedCategoryId
        var options = buildOrderedCategoryOptions(
          allCategories: categories,
          type: parsed.type,
          suggestedCategoryId: parsed.suggestedCategoryId,
          usedAi: parsed.usedAi,
          isLearnedMerchant: isLearnedMerchant
        )
        if !parsed.usedAi && aiConfig.hasCredentials {
          options.append(CategoryAppEntity.aiReparseAction)
        }
        options.append(CategoryAppEntity.editAmountAction)
        if options.count < 2 {
          resolvedChoice = options.first
          break
        }

        let modeTag = parsed.usedAi ? "AI 识别到" : "剪贴板识别到"
        let actionWord = parsed.type == "income" ? "收入/收款用途" : "消费用途"
        let typeBadge = parsed.type == "income" ? "收入" : "支出"
        let prompt = "\(statusHint)\(modeTag)\(typeBadge) \(parsed.paymentMethod) ¥\(curAmountStr) · \(parsed.merchant)\(curTimeSuffix)，请选择\(actionWord)"
        trace.step("prompt_disambig_enter", "剪贴板记账弹出用途选择框（\(options.count) 项）")
        let picked = try await $category.requestDisambiguation(
          among: options,
          dialog: IntentDialog(LocalizedStringResource(stringLiteral: prompt))
        )
        trace.step("prompt_disambig_done", "用户选择用途：\(picked.name)")

        if picked.id == CategoryAppEntity.aiReparseActionId {
          await triggerSubtleHaptic(.medium)
          let prevParsed = parsed
          let prevAmount = finalAmount
          let clipReparseProgress = progress
          let aiParsed = await runWithAnimatedProgress(
            progress: clipReparseProgress,
            startUnit: 54,
            targetUnit: 92,
            description: "AI 灵犀正在重新识别（\(aiConfig.model.isEmpty ? "远程模型" : aiConfig.model)）…"
          ) {
            await SwiftPaymentParser.shared.parse(
              rawText: rawText,
              sourceAppHint: nil,
              categories: categories,
              paymentMethods: paymentMethods,
              aiConfig: aiConfig,
              merchantRules: merchantRules,
              forceAi: true,
              hotfix: hotfix,
              trace: trace,
              onStage: { stage in
                let mappedUnit = Int64(54 + Int((stage.progress * 38.0).rounded()))
                await updateIntentProgress(
                  clipReparseProgress,
                  completedUnitCount: min(92, mappedUnit),
                  description: stage.detail
                )
              }
            )
          }
          await triggerSubtleHaptic(aiParsed.usedAi ? .light : .rigid)
          await updateIntentProgress(progress, completedUnitCount: 94)
          parsed = aiParsed
          if !amountManuallyEdited, let aiAmt = aiParsed.amount, aiAmt > 0 {
            finalAmount = aiAmt
          }
          effectiveDate = transactionDateOverride ?? aiParsed.transactionTime
          if aiParsed.usedAi {
            let diffSummary = describeAiReparseDiff(
              before: prevParsed,
              after: aiParsed,
              beforeAmount: prevAmount,
              afterAmount: finalAmount
            )
            let diagPart = aiParsed.diagnostic.isEmpty ? "" : "\(aiParsed.diagnostic) · "
            statusHint = "✨ AI 已重识（\(diagPart)\(diffSummary)）｜"
          } else {
            let reason = aiParsed.diagnostic.isEmpty ? "请检查网络或密钥" : aiParsed.diagnostic
            statusHint = "（AI 未返回：\(reason)，已保留本地结果）"
          }
          continue
        }

        if picked.id == CategoryAppEntity.editAmountActionId {
          let editPrompt = "当前金额 ¥\(curAmountStr)（\(parsed.merchant)），请输入正确金额（元）"
          let updatedAmount = try await $amountOverride.requestValue(
            IntentDialog(LocalizedStringResource(stringLiteral: editPrompt))
          )
          if updatedAmount > 0 {
            finalAmount = updatedAmount
            amountManuallyEdited = true
            statusHint = ""
          }
          continue
        }

        resolvedChoice = picked
        break
      }

      if let resolved = resolvedChoice {
        chosenEntity = resolved
      } else {
        let fallbackCat = categories.first(where: { $0.id == parsed.suggestedCategoryId })
          ?? categories.first(where: { $0.type == parsed.type })
          ?? categories.first
          ?? ExpenseCategoryDTO(id: "other", name: "其他支出", emoji: "📌", colorHex: "#636E72", type: "expense", sortOrder: 8)
        chosenEntity = CategoryAppEntity(dto: fallbackCat)
      }
    }

    let amountStr = String(format: "%.2f", finalAmount)
    let timeBadge = formatTransactionTimeBadge(effectiveDate)

    let matchedDto = categories.first(where: { $0.id == chosenEntity.id })
      ?? ExpenseCategoryDTO(
        id: chosenEntity.id,
        name: chosenEntity.name,
        emoji: chosenEntity.emoji,
        colorHex: "#636E72",
        type: chosenEntity.type,
        sortOrder: 99
      )

    let savedRecord: TransactionRecordDTO
    do {
      savedRecord = try LedgerStoreBridge.shared.appendTransaction(
        amount: finalAmount,
        type: matchedDto.type,
        category: matchedDto,
        merchant: parsed.merchant,
        paymentMethod: parsed.paymentMethod,
        note: parsed.note,
        source: "notification",
        rawText: rawText,
        occurredAt: effectiveDate
      )
    } catch {
      throw SnapLedgerIntentError.saveFailed
    }

    await updateIntentProgress(progress, completedUnitCount: 96, description: "正在写入账卷…")
    let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(savedRecord)
    await AiRecognitionProgressCoordinator.dismissAllImmediately()
    await finishIntentProgress(progress, description: "记账完成")
    let syncSuffix = synced ? " · 已同步云端" : ""
    let detailPart = timeBadge.isEmpty ? parsed.merchant : "\(parsed.merchant) · \(timeBadge)"
    let doneMessage: String
    if let streak = autoConfirmedStreak {
      doneMessage = "已熟客直记：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart) · 连记\(streak + 1)次）\(syncSuffix)"
    } else {
      doneMessage = "已记账：\(matchedDto.emoji) \(matchedDto.name) ¥\(amountStr)（\(detailPart)）\(syncSuffix)"
    }
    trace.step("intent_done", doneMessage)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: doneMessage)))
  }
}

// MARK: - 5. 一句话记多笔（Siri 语音 / 自然语言快记，支持单句拆多笔并自动去重）

struct LogFromNaturalLanguageIntent: AppIntent, ProgressReportingIntent {
  static var title: LocalizedStringResource = "一句话记账"
  static var description = IntentDescription("通过 Siri 语音或文字输入一句话（支持多笔，如「早饭包子8块，午饭外卖32.5，打车18」），自动拆分分类并批量入账。")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "记账内容")
  var text: String?

  static var parameterSummary: some ParameterSummary {
    Summary("一句话记账 \(\.$text)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let trace = DiagnosticRunTrace(source: "ios_nl", prefix: "nlp")
    trace.step("intent_start", "进入一句话记账")
    do {
      let result = try await performNaturalLanguageFlow(trace: trace)
      await finishIntentProgress(progress, description: "完成")
      return result
    } catch {
      await finishIntentProgress(progress, description: "已结束")
      if isIntentCancellationError(error) {
        trace.warn("intent_cancelled", "一句话记账已取消")
      } else {
        trace.error("intent_error", "一句话记账异常：\(error.localizedDescription)")
      }
      throw error
    }
  }

  private func performNaturalLanguageFlow(trace: DiagnosticRunTrace) async throws -> some IntentResult & ProvidesDialog {
    let rawInput: String
    if let provided = text?.trimmingCharacters(in: .whitespacesAndNewlines), !provided.isEmpty {
      rawInput = provided
    } else {
      rawInput = try await $text.requestValue(
        IntentDialog("请说出或输入消费内容（支持一句话多笔，如：早饭8块，打车18）")
      )
    }
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      trace.step("intent_done", "内容为空，已取消")
      return .result(dialog: "内容为空，已取消记账。")
    }

    let categories = LedgerStoreBridge.shared.loadCategories()
    let paymentMethods = LedgerStoreBridge.shared.loadPaymentMethods()
    let aiConfig = LedgerStoreBridge.shared.loadAiConfig()
    let merchantRules = LedgerStoreBridge.shared.loadMerchantRules()
    let parsedList = await runWithAnimatedProgress(
      progress: progress,
      startUnit: 15,
      targetUnit: 88,
      description: aiConfig.isAutoReady ? "AI 灵犀正在拆分账单…" : "正在解析一句话记账…"
    ) {
      await SwiftPaymentParser.shared.parseMultiple(
        rawText: trimmed,
        sourceAppHint: nil,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        merchantRules: merchantRules
      )
    }
    await updateIntentProgress(progress, completedUnitCount: 94)

    let validItems = parsedList.filter { ($0.amount ?? 0) > 0 }
    guard !validItems.isEmpty else {
      trace.step("intent_done", "未识别到明确金额")
      return .result(dialog: "未识别到明确金额，请换个说法再试（例如：午饭外卖32元）。")
    }

    var savedRecords: [TransactionRecordDTO] = []
    var skippedDupCount = 0
    for item in validItems {
      guard let amount = item.amount, amount > 0 else { continue }
      let occurredAt = item.transactionTime ?? Date()
      if LedgerStoreBridge.shared.findPotentialDuplicate(
        amount: amount,
        type: item.type,
        occurredAt: occurredAt,
        rawText: trimmed,
        merchant: item.merchant,
        incomingSource: "manual"
      ) != nil {
        skippedDupCount += 1
        continue
      }
      let cat = categories.first(where: { $0.id == item.suggestedCategoryId })
        ?? categories.first(where: { $0.type == item.type })
        ?? categories.first
        ?? ExpenseCategoryDTO(
          id: "other",
          name: "其他支出",
          emoji: "📌",
          colorHex: "#636E72",
          type: item.type,
          sortOrder: 99
        )
      if let rec = try? LedgerStoreBridge.shared.appendTransaction(
        amount: amount,
        type: cat.type,
        category: cat,
        merchant: item.merchant,
        paymentMethod: item.paymentMethod,
        note: item.note,
        source: "manual",
        rawText: trimmed,
        occurredAt: item.transactionTime
      ) {
        savedRecords.append(rec)
      }
    }

    guard let lastRecord = savedRecords.last else {
      trace.step("intent_done", "识别到的账单均疑似重复，已跳过")
      return .result(dialog: "识别到的账单均疑似重复，已自动跳过。")
    }

    await updateIntentProgress(progress, completedUnitCount: 96, description: "正在写入账卷…")
    let synced = await LedgerStoreBridge.shared.pushTransactionToCloudIfEnabled(lastRecord)
    await finishIntentProgress(progress, description: "记账完成")
    let syncSuffix = synced ? " · 已同步云端" : ""
    let dupSuffix = skippedDupCount > 0 ? "（跳过 \(skippedDupCount) 笔重复）" : ""
    let total = savedRecords.reduce(0.0) { $0 + $1.amount }
    let summary = savedRecords.prefix(3).map { "\($0.merchant) ¥\(String(format: "%.2f", $0.amount))" }.joined(separator: "、")
    let msg = "已入账 \(savedRecords.count) 笔（共 ¥\(String(format: "%.2f", total))）：\(summary)\(dupSuffix)\(syncSuffix)"
    trace.step("intent_done", msg)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: msg)))
  }
}

struct SnapLedgerShortcutsProvider: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: QuickLogPaymentIntent(),
      phrases: [
        "用 \(.applicationName) 记一笔",
        "在 \(.applicationName) 快速记账",
      ],
      shortTitle: "快速记一笔",
      systemImageName: "yensign.circle.fill"
    )
    AppShortcut(
      intent: LogFromClipboardIntent(),
      phrases: [
        "用 \(.applicationName) 识别剪贴板记账",
        "用 \(.applicationName) 记下复制的账单",
      ],
      shortTitle: "剪贴板识别记账",
      systemImageName: "doc.on.clipboard.fill"
    )
    AppShortcut(
      intent: LogFromNaturalLanguageIntent(),
      phrases: [
        "用 \(.applicationName) 一句话记账",
        "用 \(.applicationName) 说一笔",
      ],
      shortTitle: "一句话记账",
      systemImageName: "text.bubble.fill"
    )
  }
}
