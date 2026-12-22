import AppIntents
import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
  private var guideChannel: FlutterMethodChannel?
  private var pendingCsvPickerResult: FlutterResult?
  private var pendingPhotoOcrResult: FlutterResult?
  private var documentPickerIsAssistantMode = false
  private var photoPickerIsAssistantMode = false
  private var pendingQuickAction: String?
  private var pendingDeepLinkText: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let isBgLaunch = application.applicationState == .background
    var launchMeta = DiagnosticLogger.runtimeSummary()
    launchMeta["appState"] = isBgLaunch ? "background" : "foreground"
    DiagnosticLogger.shared.log(
      runId: "app_lifecycle",
      source: "ios_app",
      level: "info",
      stage: "app_launch",
      message: isBgLaunch ? "进程后台冷启动（快捷指令/系统唤醒）" : "主 App 前台启动",
      meta: launchMeta
    )
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: nil
    ) { _ in
      let memMb = DiagnosticLogger.currentMemoryFootprintMB()
      DiagnosticLogger.shared.log(
        runId: "app_lifecycle",
        source: "ios_app",
        level: "warn",
        stage: "memory_warning",
        message: "收到 iOS 内存紧张警告（phys_footprint=\(String(format: "%.1f", memMb)) MB）",
        meta: ["memMb": String(format: "%.1f", memMb)]
      )
    }

    configureHomeScreenQuickActions(application)
    WatchSessionManager.shared.onExternalLedgerChanged = { [weak self] in
      self?.guideChannel?.invokeMethod("onExternalLedgerChanged", arguments: nil)
    }
    // 后台被快捷指令冷唤醒时延迟 3 秒再激活手表与同步小组件，避免在 OCR 峰值窗口争抢内存/锁/Keychain
    let syncDelay: TimeInterval = isBgLaunch ? 3.0 : 0.0
    if isBgLaunch {
      DispatchQueue.main.asyncAfter(deadline: .now() + syncDelay) {
        WatchSessionManager.shared.activate()
      }
    } else {
      WatchSessionManager.shared.activate()
    }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + syncDelay) {
      LedgerStoreBridge.shared.syncWidgetAndWatchSnapshot()
    }
    if let shortcutItem = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
      pendingQuickAction = shortcutItem.type
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    dispatchQuickAction(shortcutItem.type)
    completionHandler(true)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleIncomingUrl(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  private func dispatchQuickAction(_ action: String) {
    DispatchQueue.main.async {
      self.pendingDeepLinkText = nil
      self.pendingQuickAction = action
      guard let channel = self.guideChannel else { return }
      channel.invokeMethod("onQuickAction", arguments: action) { [weak self] reply in
        if (reply as? Bool) == true, self?.pendingQuickAction == action {
          self?.pendingQuickAction = nil
        }
      }
    }
  }

  private func dispatchDeepLinkText(_ text: String) {
    DispatchQueue.main.async {
      self.pendingQuickAction = nil
      self.pendingDeepLinkText = text
      guard let channel = self.guideChannel else { return }
      channel.invokeMethod("onDeepLinkText", arguments: text) { [weak self] reply in
        if (reply as? Bool) == true, self?.pendingDeepLinkText == text {
          self?.pendingDeepLinkText = nil
        }
      }
    }
  }

  @discardableResult
  func handleIncomingUrl(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "hailedger" else { return false }
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let queryItems = components?.queryItems ?? []
    let rawHost = (url.host ?? "").lowercased()
    let queryAction = queryItems.first(where: { $0.name == "action" })?.value?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""
    let pathToken = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()

    let route = (rawHost == "open" || rawHost.isEmpty)
      ? (!queryAction.isEmpty ? queryAction : pathToken)
      : rawHost

    switch route {
    case "ingest", "add", "parse":
      var rawText = queryItems.first(where: { $0.name == "text" })?.value?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if rawText.isEmpty {
        rawText = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      }
      if !rawText.isEmpty {
        dispatchDeepLinkText(rawText)
      } else {
        dispatchQuickAction("smart_paste")
      }
      return true

    case "quick_add", "quick-add", "quickadd":
      dispatchQuickAction("quick_add")
      return true

    case "smart_paste", "smart-paste", "smartpaste":
      dispatchQuickAction("smart_paste")
      return true

    case "ai", "import_bill", "import-bill", "importbill":
      dispatchQuickAction("import_bill")
      return true

    case "stats", "open_stats", "open-stats":
      dispatchQuickAction("open_stats")
      return true

    case "ledger", "open_ledger", "open-ledger":
      dispatchQuickAction("open_ledger")
      return true

    default:
      return false
    }
  }

  private func configureHomeScreenQuickActions(_ application: UIApplication) {
    application.shortcutItems = [
      UIApplicationShortcutItem(
        type: "quick_add",
        localizedTitle: "落墨记一笔",
        localizedSubtitle: "快速手动记账",
        icon: UIApplicationShortcutIcon(systemImageName: "square.and.pencil")
      ),
      UIApplicationShortcutItem(
        type: "smart_paste",
        localizedTitle: "识文 / 一句话多笔",
        localizedSubtitle: "粘贴短信或一句拆多笔",
        icon: UIApplicationShortcutIcon(systemImageName: "text.bubble")
      ),
      UIApplicationShortcutItem(
        type: "import_bill",
        localizedTitle: "导入账单 / 截图识账",
        localizedSubtitle: "微信支付宝 CSV 或相册批量截图",
        icon: UIApplicationShortcutIcon(systemImageName: "tray.and.arrow.down")
      ),
    ]
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    DiagnosticLogger.shared.log(
      runId: "app_lifecycle",
      source: "ios_app",
      level: "info",
      stage: "flutter_engine_init",
      message: "Flutter 引擎已初始化（appState=\(UIApplication.shared.applicationState == .background ? "background" : "foreground")）"
    )

    // 每次覆盖安装新版本 IPA 首次打开 App 时自动刷新一次 AppIntents 索引，减少 iOS 缓存旧元数据导致快捷指令异常的概率
    let currentBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    let refreshKey = "hai_ledger_last_shortcut_refresh_build"
    if !currentBuild.isEmpty && UserDefaults.standard.string(forKey: refreshKey) != currentBuild {
      UserDefaults.standard.set(currentBuild, forKey: refreshKey)
      DispatchQueue.global(qos: .utility).async {
        SnapLedgerShortcutsProvider.updateAppShortcutParameters()
      }
    }

    let channel = FlutterMethodChannel(
      name: "com.mrhai.snapledger/ios_guide",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    self.guideChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        guard let self else {
          result(false)
          return
        }
        switch call.method {
        case "getPlatformInfo":
          let shortcutsUrl = URL(string: "shortcuts://")
          let shortcutsInstalled = shortcutsUrl.map { UIApplication.shared.canOpenURL($0) } ?? false
          result([
            "isIos": true,
            "shortcutsInstalled": shortcutsInstalled,
            "bundleId": Bundle.main.bundleIdentifier ?? "",
          ])

        case "refreshShortcuts":
          SnapLedgerShortcutsProvider.updateAppShortcutParameters()
          result(true)

        case "refreshWidgetsAndWatch":
          DispatchQueue.global(qos: .utility).async {
            LedgerStoreBridge.shared.syncWidgetAndWatchSnapshot()
          }
          result(true)

        case "openShortcutsCreate":
          self.openUrlsInOrder(
            ["shortcuts://create-shortcut", "shortcuts://"],
            result: result
          )

        case "openShortcutsAutomation":
          self.openUrlsInOrder(
            ["shortcuts://automations", "shortcuts://"],
            result: result
          )

        case "openShortcutsApp":
          self.openUrlsInOrder(
            ["shortcuts://", UIApplication.openSettingsURLString],
            result: result
          )

        case "runShortcut":
          let args = call.arguments as? [String: Any]
          let name = (args?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "海先生截屏记账"
          let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
          self.openUrlsInOrder(
            ["shortcuts://run-shortcut?name=\(encoded)", "shortcuts://"],
            result: result
          )

        case "openBackTapSettings":
          self.openUrlsInOrder(
            [
              "App-Prefs:root=ACCESSIBILITY&path=TOUCH",
              "App-Prefs:root=ACCESSIBILITY",
              UIApplication.openSettingsURLString,
            ],
            result: result
          )

        case "openExternalUrl":
          let args = call.arguments as? [String: Any]
          let rawUrl = (args?["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          guard !rawUrl.isEmpty else {
            result(false)
            return
          }
          self.openUrlsInOrder([rawUrl], result: result)

        case "pickBillCsvFile":
          self.presentBillCsvPicker(result: result)

        case "pickBillScreenshotsAndOcr":
          self.presentBillScreenshotPicker(result: result)

        case "pickAssistantFiles":
          self.presentAssistantFilesPicker(result: result)

        case "pickAssistantImages":
          self.presentAssistantImagesPicker(result: result)

        case "consumePendingQuickAction":
          let action = self.pendingQuickAction
          self.pendingQuickAction = nil
          result(action)

        case "consumePendingDeepLinkText":
          let text = self.pendingDeepLinkText
          self.pendingDeepLinkText = nil
          result(text)

        case "saveSecureConfigBackup":
          let args = call.arguments as? [String: Any]
          let key = (args?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          let value = (args?["value"] as? String) ?? ""
          guard !key.isEmpty, !value.isEmpty else {
            result(false)
            return
          }
          result(LedgerStoreBridge.shared.saveSecureBackup(key: key, value: value))

        case "readSecureConfigBackup":
          let args = call.arguments as? [String: Any]
          let key = (args?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          guard !key.isEmpty else {
            result(nil)
            return
          }
          result(LedgerStoreBridge.shared.readSecureBackup(key: key))

        case "getRuntimeDiagnostics":
          result(DiagnosticLogger.runtimeSummary())

        case "getDiagnosticLogs":
          result(DiagnosticLogger.shared.readRawJsonl())

        case "clearDiagnosticLogs":
          DiagnosticLogger.shared.clear()
          result(true)

        case "appendDiagnosticLog":
          let args = call.arguments as? [String: Any]
          let runId = (args?["runId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "flutter_app"
          let source = (args?["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "flutter_app"
          let level = (args?["level"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "info"
          let stage = (args?["stage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "event"
          let message = (args?["message"] as? String) ?? ""
          let elapsedMs = args?["elapsedMs"] as? Int
          let meta = (args?["meta"] as? [String: String]) ?? [:]
          DiagnosticLogger.shared.log(
            runId: runId,
            source: source,
            level: level,
            stage: stage,
            message: message,
            elapsedMs: elapsedMs,
            meta: meta
          )
          result(true)

        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  private func openUrlsInOrder(_ candidates: [String], result: @escaping FlutterResult) {
    guard let first = candidates.first else {
      result(false)
      return
    }
    let rest = Array(candidates.dropFirst())
    guard let url = URL(string: first) else {
      openUrlsInOrder(rest, result: result)
      return
    }
    UIApplication.shared.open(url, options: [:]) { success in
      if success {
        result(true)
      } else {
        self.openUrlsInOrder(rest, result: result)
      }
    }
  }

  // MARK: - Native CSV File Picker (UTF-8 & Alipay GB18030/GBK auto-decoding)

  private func presentBillCsvPicker(result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(nil)
      return
    }
    pendingCsvPickerResult?(nil)
    pendingCsvPickerResult = result
    documentPickerIsAssistantMode = false

    let types: [UTType] = [.commaSeparatedText, .plainText]
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  private func presentAssistantFilesPicker(result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(nil)
      return
    }
    pendingCsvPickerResult?(nil)
    pendingCsvPickerResult = result
    documentPickerIsAssistantMode = true

    // 允许选择任意文件（Excel .xlsx/.xls、Word .docx/.doc/.rtf、PPT .pptx、Markdown .md、PDF、CSV/TSV、TXT/JSON/HTML/XML、ZIP、图片等）
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = true
    presenter.present(picker, animated: true)
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
      ?? scenes.flatMap(\.windows).first
    var vc = keyWindow?.rootViewController
    while let presented = vc?.presentedViewController {
      vc = presented
    }
    return vc
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let callback = pendingCsvPickerResult
    let isAssistant = documentPickerIsAssistantMode
    pendingCsvPickerResult = nil
    documentPickerIsAssistantMode = false

    guard !urls.isEmpty else {
      callback?(nil)
      return
    }

    if !isAssistant {
      let url = urls[0]
      let scoped = url.startAccessingSecurityScopedResource()
      defer {
        if scoped { url.stopAccessingSecurityScopedResource() }
      }
      guard let data = try? Data(contentsOf: url), !data.isEmpty else {
        callback?(nil)
        return
      }
      let decoded = decodeCsvData(data)
      guard !decoded.isEmpty else {
        callback?(nil)
        return
      }
      callback?([
        "fileName": url.lastPathComponent,
        "content": decoded,
      ])
      return
    }

    // 同步先读入原始字节（避免 asCopy 临时副本在回调结束后被系统清理），再在后台异步解析 Office/PDF/ZIP/OCR
    var rawFiles: [(fileName: String, data: Data)] = []
    var readErrors: [String] = []
    for url in urls.prefix(6) {
      let scoped = url.startAccessingSecurityScopedResource()
      defer {
        if scoped { url.stopAccessingSecurityScopedResource() }
      }
      if let data = try? Data(contentsOf: url) {
        rawFiles.append((url.lastPathComponent, data))
      } else {
        readErrors.append("\(url.lastPathComponent)：读取文件失败")
      }
    }

    let capturedFiles = rawFiles
    let capturedErrors = readErrors
    Task {
      let batch = await DocumentTextExtractor.extractBatch(files: capturedFiles)
      let maps = batch.attachments.map { $0.toChannelMap() }
      let notes = capturedErrors + batch.skippedNotes
      await MainActor.run {
        callback?([
          "attachments": maps,
          "skippedNotes": notes,
        ])
      }
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let callback = pendingCsvPickerResult
    pendingCsvPickerResult = nil
    documentPickerIsAssistantMode = false
    callback?(nil)
  }

  private func decodeCsvData(_ data: Data) -> String {
    if let utf8 = String(data: data, encoding: .utf8) {
      return utf8
    }
    let gb18030 = CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
    )
    if let gbText = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
      return gbText
    }
    return String(decoding: data, as: UTF8.self)
  }

  // MARK: - Native Multi-Screenshot Picker + Offline Vision OCR

  private func presentBillScreenshotPicker(result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(nil)
      return
    }
    pendingPhotoOcrResult?(nil)
    pendingPhotoOcrResult = result
    photoPickerIsAssistantMode = false

    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 10
    config.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  private func presentAssistantImagesPicker(result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(nil)
      return
    }
    pendingPhotoOcrResult?(nil)
    pendingPhotoOcrResult = result
    photoPickerIsAssistantMode = true

    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 6
    config.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    let callback = pendingPhotoOcrResult
    let isAssistant = photoPickerIsAssistantMode
    pendingPhotoOcrResult = nil
    photoPickerIsAssistantMode = false
    guard !results.isEmpty else {
      callback?(nil)
      return
    }

    let providers = results.map(\.itemProvider)
    Task {
      if !isAssistant {
        var texts: [String] = []
        for provider in providers {
          guard let imageData = await Self.loadImageData(from: provider) else { continue }
          if let text = try? await VisionOCRService.shared.recognizeText(from: imageData) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
              texts.append(trimmed)
            }
          }
        }
        await MainActor.run {
          callback?(texts)
        }
        return
      }

      var items: [[String: Any]] = []
      for (idx, provider) in providers.enumerated() {
        guard let imageData = await Self.loadImageData(from: provider) else { continue }
        let ocrText: String
        let jpegData: Data
        if let (ocr, uprightImage) = try? await SpatialOcrEngine.shared.recognize(from: imageData) {
          ocrText = ocr.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
          jpegData = SpatialOcrEngine.shared.prepareVisionJpeg(
            from: uprightImage,
            piiBoxes: ocr.piiBoxes,
            maxSide: 1280,
            quality: 0.72
          ) ?? Self.compressImageForVision(imageData) ?? imageData
        } else {
          ocrText = ""
          jpegData = Self.compressImageForVision(imageData) ?? imageData
        }
        let base64 = jpegData.base64EncodedString()
        items.append([
          "fileName": "账单截图_\(idx + 1).jpg",
          "mimeType": "image/jpeg",
          "base64Data": base64,
          "ocrText": ocrText,
          "sizeBytes": jpegData.count,
        ])
      }
      await MainActor.run {
        callback?(items)
      }
    }
  }

  private static func compressImageForVision(_ rawData: Data) -> Data? {
    guard let image = UIImage(data: rawData) else { return nil }
    let maxSide: CGFloat = 1280
    let size = image.size
    let longest = max(size.width, size.height)
    let targetSize: CGSize
    if longest > maxSide && longest > 0 {
      let scale = maxSide / longest
      targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
    } else {
      targetSize = size
    }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let resized = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    return resized.jpegData(compressionQuality: 0.72)
  }

  private static func loadImageData(from provider: NSItemProvider) async -> Data? {
    await withCheckedContinuation { continuation in
      if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
          continuation.resume(returning: data)
        }
      } else {
        continuation.resume(returning: nil)
      }
    }
  }
}
