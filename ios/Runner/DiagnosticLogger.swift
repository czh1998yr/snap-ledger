import Darwin
import Foundation
import UIKit

/// 崩溃安全、零依赖的持久化运行诊断日志器（与 Flutter 共享 `<Documents>/snap_ledger/diagnostic_logs.jsonl`）。
///
/// 设计原则：
/// 1. 每条关键检查点以单行 JSONL 追加写入，并立即 `fsync` 落盘，即使下一毫秒被 iOS Jetsam 强杀（SIGKILL），
///    崩溃前最后完成的步骤、耗时与物理内存占用（`phys_footprint` MB）也会完整留在磁盘上；
/// 2. 自动脱敏 API Key、Bearer Token、密码、手机号、身份证与 12 位以上单号/卡号，绝不落盘任何敏感凭据或原图；
/// 3. 文件超过 350 KB 自动裁剪保留最新 500 条，防止长期使用占用存储。
final class DiagnosticLogger: @unchecked Sendable {
  static let shared = DiagnosticLogger()

  private let lock = NSLock()
  private let folderName = "snap_ledger"
  private let fileName = "diagnostic_logs.jsonl"
  private let maxFileBytes = 350 * 1024
  private let keepTailLines = 500

  private init() {}

  private func logFileURL() -> URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    let dir = docs.appendingPathComponent(folderName, isDirectory: true)
    if !FileManager.default.fileExists(atPath: dir.path) {
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    return dir.appendingPathComponent(fileName)
  }

  /// 读取当前进程真实物理内存占用（`task_vm_info.phys_footprint`，即 iOS Jetsam 判杀所用的精确指标，单位 MB）。
  static func currentMemoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) { infoPtr in
      infoPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
      }
    }
    guard kerr == KERN_SUCCESS else { return -1 }
    let mb = Double(info.phys_footprint) / (1024.0 * 1024.0)
    return (mb * 10.0).rounded() / 10.0
  }

  /// 收集基础运行环境摘要（绝不含设备 UDID 或用户隐私信息）。
  static func runtimeSummary() -> [String: String] {
    let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    let bundleId = Bundle.main.bundleIdentifier ?? ""
    let osVer = ProcessInfo.processInfo.operatingSystemVersionString
    let memMb = currentMemoryFootprintMB()
    return [
      "appVersion": version,
      "buildNumber": build,
      "bundleId": bundleId,
      "osVersion": osVer,
      "memMb": memMb >= 0 ? String(format: "%.1f", memMb) : "unknown",
    ]
  }

  /// 对任意日志消息与元数据执行严格脱敏，防止密钥、口令、手机号或单号泄漏。
  static func sanitize(_ raw: String, maxLength: Int = 360) -> String {
    var out = raw
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !out.isEmpty else { return "" }

    let patterns: [(String, String)] = [
      ("(?i)bearer\\s+[A-Za-z0-9\\-._~+/]+=*", "Bearer [KEY_REDACTED]"),
      ("(?i)basic\\s+[A-Za-z0-9+/=]{8,}", "Basic [AUTH_REDACTED]"),
      ("\\bsk-[A-Za-z0-9_\\-]{8,}", "[KEY_REDACTED]"),
      ("(?i)(api[_-]?key|password|passwd|token|secret)\\s*[:=]\\s*[^\\s,;\"'}]+", "$1=[REDACTED]"),
      ("data:image/[^\\s\"']+", "[IMAGE_DATA_REDACTED]"),
      ("(?<!\\d)\\d{17}[\\dXx](?!\\d)", "[ID_REDACTED]"),
      ("(?<!\\d)1[3-9]\\d{9}(?!\\d)", "[PHONE_REDACTED]"),
      ("(?<!\\d)\\d{12,32}(?!\\d)", "[NUM_REDACTED]"),
    ]
    for (pattern, replacement) in patterns {
      if let regex = try? NSRegularExpression(pattern: pattern) {
        let ns = out as NSString
        out = regex.stringByReplacingMatches(
          in: out,
          options: [],
          range: NSRange(location: 0, length: ns.length),
          withTemplate: replacement
        )
      }
    }
    if out.count > maxLength {
      out = String(out.prefix(maxLength)) + "…"
    }
    return out
  }

  private static func isoTimestampNow() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: Date())
  }

  /// 追加单条结构化诊断事件并立刻 `fsync` 落盘。
  func log(
    runId: String,
    source: String,
    level: String = "info",
    stage: String,
    message: String,
    elapsedMs: Int? = nil,
    meta: [String: String] = [:]
  ) {
    let memMb = Self.currentMemoryFootprintMB()
    var cleanMeta: [String: String] = [:]
    for (k, v) in meta {
      let lowerK = k.lowercased()
      if lowerK.contains("key") || lowerK.contains("pass") || lowerK.contains("token") || lowerK.contains("secret") || lowerK.contains("auth") {
        continue
      }
      let sanitizedVal = Self.sanitize(v, maxLength: 120)
      if !sanitizedVal.isEmpty {
        cleanMeta[k] = sanitizedVal
      }
    }

    var record: [String: Any] = [
      "ts": Self.isoTimestampNow(),
      "runId": runId,
      "source": source,
      "level": level,
      "stage": stage,
      "message": Self.sanitize(message, maxLength: 360),
    ]
    if let elapsedMs {
      record["elapsedMs"] = max(0, elapsedMs)
    }
    if memMb >= 0 {
      record["memMb"] = memMb
    }
    if !cleanMeta.isEmpty {
      record["meta"] = cleanMeta
    }

    guard JSONSerialization.isValidJSONObject(record),
          var lineData = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else {
      return
    }
    lineData.append(0x0A) // '\n'

    lock.lock()
    defer { lock.unlock() }

    let url = logFileURL()
    appendAtomicallyLocked(lineData, to: url)
    rotateIfNeededLocked(at: url)
  }

  private func appendAtomicallyLocked(_ data: Data, to url: URL) {
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
    }
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    defer { try? handle.close() }
    do {
      _ = try handle.seekToEnd()
      try handle.write(contentsOf: data)
      try handle.synchronize()
    } catch {
      return
    }
  }

  private func rotateIfNeededLocked(at url: URL) {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let fileSize = (attrs[.size] as? NSNumber)?.intValue,
          fileSize > maxFileBytes else {
      return
    }
    guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }
    let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
    guard lines.count > keepTailLines else { return }
    let kept = lines.suffix(keepTailLines).joined(separator: "\n") + "\n"
    if let encoded = kept.data(using: .utf8) {
      try? encoded.write(to: url, options: .atomic)
    }
  }

  func readRawJsonl() -> String {
    lock.lock()
    defer { lock.unlock() }
    let url = logFileURL()
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }

  /// 生成适合直接写入 WebDAV 根目录 `hai_ledger_diagnostics.log` 的脱敏可读文本报告（最新记录置顶）。
  func formatReadableReport(maxEntries: Int = 260) -> String {
    let raw = readRawJsonl()
    let rawLines = raw.split(separator: "\n", omittingEmptySubsequences: true)
    let rt = Self.runtimeSummary()

    let outFmt = DateFormatter()
    outFmt.locale = Locale(identifier: "en_US_POSIX")
    outFmt.timeZone = .current
    outFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

    let tsFmt = DateFormatter()
    tsFmt.locale = Locale(identifier: "en_US_POSIX")
    tsFmt.timeZone = .current
    tsFmt.dateFormat = "MM-dd HH:mm:ss.SSS"

    let isoFrac = ISO8601DateFormatter()
    isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoPlain = ISO8601DateFormatter()
    isoPlain.formatOptions = [.withInternetDateTime]

    var out: [String] = [
      "=== 海先生记账本 · 运行诊断日志（iOS 原生实时同步 · 已脱敏）===",
      "生成时间：\(outFmt.string(from: Date()))",
      "运行环境：v\(rt["appVersion"] ?? "") (\(rt["buildNumber"] ?? "")) · \(rt["osVersion"] ?? "") · bundle=\(rt["bundleId"] ?? "") · 内存 \(rt["memMb"] ?? "?") MB",
      "记录条数：\(min(rawLines.count, maxEntries)) / \(rawLines.count)",
      "",
    ]

    if rawLines.isEmpty {
      out.append("（暂无运行诊断记录）")
      return out.joined(separator: "\n") + "\n"
    }

    for lineSub in rawLines.suffix(maxEntries).reversed() {
      guard let data = String(lineSub).data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        continue
      }
      let tsRaw = (obj["ts"] as? String) ?? ""
      let tsLabel: String
      if let d = isoFrac.date(from: tsRaw) ?? isoPlain.date(from: tsRaw) {
        tsLabel = tsFmt.string(from: d)
      } else {
        tsLabel = String(tsRaw.prefix(19))
      }
      let level = ((obj["level"] as? String) ?? "info").uppercased()
      let source = (obj["source"] as? String) ?? "ios"
      let runId = (obj["runId"] as? String) ?? ""
      let stage = (obj["stage"] as? String) ?? ""
      let message = (obj["message"] as? String) ?? ""

      var metrics: [String] = []
      if let ms = (obj["elapsedMs"] as? NSNumber)?.intValue {
        metrics.append("+\(ms)ms")
      }
      if let mem = (obj["memMb"] as? NSNumber)?.doubleValue {
        metrics.append(String(format: "%.1fMB", mem))
      }
      let metricSuffix = metrics.isEmpty ? "" : " [\(metrics.joined(separator: " · "))]"

      var metaSuffix = ""
      if let meta = obj["meta"] as? [String: String], !meta.isEmpty {
        let pairs = meta.keys.sorted().map { "\($0)=\(meta[$0] ?? "")" }.joined(separator: ", ")
        metaSuffix = " {\(pairs)}"
      }

      out.append("[\(tsLabel)] [\(level)] [\(source)/\(runId)] \(stage)\(metricSuffix): \(message)\(metaSuffix)")
    }
    return out.joined(separator: "\n") + "\n"
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }
    let url = logFileURL()
    try? FileManager.default.removeItem(at: url)
  }
}

/// 单次快捷指令 / 后台识账执行轨迹追踪器，自动维护 `runId` 与各阶段精确耗时（毫秒）。
final class DiagnosticRunTrace: @unchecked Sendable {
  let runId: String
  let source: String
  private let startedAt: Date

  init(source: String, prefix: String) {
    self.source = source
    self.startedAt = Date()
    let stamp = Int64(startedAt.timeIntervalSince1970 * 1000)
    let shortUuid = UUID().uuidString.prefix(6).lowercased()
    self.runId = "\(prefix)_\(stamp)_\(shortUuid)"
  }

  var elapsedMs: Int {
    max(0, Int((Date().timeIntervalSince(startedAt) * 1000.0).rounded()))
  }

  func step(_ stage: String, _ message: String, meta: [String: String] = [:]) {
    DiagnosticLogger.shared.log(
      runId: runId,
      source: source,
      level: "info",
      stage: stage,
      message: message,
      elapsedMs: elapsedMs,
      meta: meta
    )
  }

  func warn(_ stage: String, _ message: String, meta: [String: String] = [:]) {
    DiagnosticLogger.shared.log(
      runId: runId,
      source: source,
      level: "warn",
      stage: stage,
      message: message,
      elapsedMs: elapsedMs,
      meta: meta
    )
  }

  func error(_ stage: String, _ message: String, meta: [String: String] = [:]) {
    DiagnosticLogger.shared.log(
      runId: runId,
      source: source,
      level: "error",
      stage: stage,
      message: message,
      elapsedMs: elapsedMs,
      meta: meta
    )
  }
}
