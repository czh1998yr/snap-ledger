import Compression
import Foundation
import PDFKit
import UIKit

/// 通用端侧文档解析器（零第三方依赖，纯 Apple 原生框架）：
/// 支持 Excel (.xlsx/.xls)、Word (.docx/.doc/.rtf)、PPT (.pptx)、Markdown (.md)、
/// PDF（含扫描件自动 Vision OCR）、CSV/TSV（UTF-8/UTF-16/GB18030）、TXT/JSON/HTML/XML、
/// ZIP（自动解压微信/支付宝账单压缩包）以及从「文件」中选择的图片。
enum DocumentTextExtractor {
  static let maxTextChars = 60_000
  static let maxZipEntryBytes = 16 * 1024 * 1024

  struct ExtractedAttachment: Sendable {
    let fileName: String
    let mimeType: String
    let textContent: String
    let base64Data: String?
    let sizeBytes: Int

    func toChannelMap() -> [String: Any] {
      var map: [String: Any] = [
        "fileName": fileName,
        "mimeType": mimeType,
        "textContent": textContent,
        "sizeBytes": sizeBytes,
      ]
      if let base64Data, !base64Data.isEmpty {
        map["base64Data"] = base64Data
      }
      return map
    }
  }

  struct ExtractionBatchResult: Sendable {
    let attachments: [ExtractedAttachment]
    let skippedNotes: [String]
  }

  /// 主入口：将多个已读入内存的文件 `(fileName, data)` 异步解析为 AI 助手附件。
  static func extractBatch(files: [(fileName: String, data: Data)]) async -> ExtractionBatchResult {
    var attachments: [ExtractedAttachment] = []
    var skippedNotes: [String] = []

    for (fileName, data) in files.prefix(6) {
      let ext = (fileName as NSString).pathExtension.lowercased()
      if data.isEmpty {
        skippedNotes.append("\(fileName)：文件内容为空")
        continue
      }

      if ext == "zip" {
        let zipResult = await extractZipArchive(fileName: fileName, data: data)
        attachments.append(contentsOf: zipResult.attachments)
        skippedNotes.append(contentsOf: zipResult.skippedNotes)
        continue
      }

      switch await extractSingleFile(fileName: fileName, ext: ext, data: data) {
      case .success(let item):
        attachments.append(item)
      case .failure(let err):
        skippedNotes.append("\(fileName)：\(err.localizedDescription)")
      }
    }

    return ExtractionBatchResult(attachments: attachments, skippedNotes: skippedNotes)
  }

  private enum ExtractError: LocalizedError {
    case message(String)
    var errorDescription: String? {
      switch self {
      case .message(let m): return m
      }
    }
  }

  private static func extractSingleFile(
    fileName: String,
    ext: String,
    data: Data
  ) async -> Result<ExtractedAttachment, ExtractError> {
    // 1. 图片文件（用户从「文件」App 选图时自动转为视觉+OCR 附件）
    let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "bmp", "gif"]
    if imageExts.contains(ext) {
      let ocrText = (try? await VisionOCRService.shared.recognizeText(from: data))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let jpegData = compressImageForVision(data) ?? data
      let b64 = jpegData.base64EncodedString()
      return .success(
        ExtractedAttachment(
          fileName: fileName,
          mimeType: "image/jpeg",
          textContent: String(ocrText.prefix(maxTextChars)),
          base64Data: b64,
          sizeBytes: jpegData.count
        )
      )
    }

    // 2. PDF（优先提取矢量文字，扫描版 PDF 自动用 Vision OCR 识别前 4 页）
    if ext == "pdf" {
      guard let pdfDoc = PDFDocument(data: data) else {
        return .failure(.message("PDF 无法打开或已加密"))
      }
      var pages: [String] = []
      let maxPages = min(pdfDoc.pageCount, 30)
      for pIdx in 0..<maxPages {
        if let pageText = pdfDoc.page(at: pIdx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pageText.isEmpty {
          pages.append("【第\(pIdx + 1)页】\n\(pageText)")
        }
      }
      if pages.isEmpty {
        let ocrPageCount = min(pdfDoc.pageCount, 4)
        for pIdx in 0..<ocrPageCount {
          guard let page = pdfDoc.page(at: pIdx) else { continue }
          let thumb = page.thumbnail(of: CGSize(width: 1400, height: 1980), for: .mediaBox)
          if let jpg = thumb.jpegData(compressionQuality: 0.8),
             let ocr = try? await VisionOCRService.shared.recognizeText(from: jpg) {
            let trimmed = ocr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
              pages.append("【第\(pIdx + 1)页（扫描 OCR）】\n\(trimmed)")
            }
          }
        }
      }
      let joined = String(pages.joined(separator: "\n\n").prefix(maxTextChars))
      guard !joined.isEmpty else {
        return .failure(.message("PDF 未提取到可读文字（可能是加密文档）"))
      }
      return .success(
        ExtractedAttachment(
          fileName: fileName,
          mimeType: "application/pdf",
          textContent: joined,
          base64Data: nil,
          sizeBytes: data.count
        )
      )
    }

    // 3. Excel (.xlsx)
    if ext == "xlsx" || ext == "xlsm" {
      do {
        let tableText = try extractXlsxText(from: data)
        let capped = String(tableText.prefix(maxTextChars))
        guard !capped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          return .failure(.message("Excel 工作表为空"))
        }
        return .success(
          ExtractedAttachment(
            fileName: fileName,
            mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            textContent: capped,
            base64Data: nil,
            sizeBytes: data.count
          )
        )
      } catch {
        return .failure(.message("Excel 解析失败（\(error.localizedDescription)）"))
      }
    }

    // 4. Word (.docx)
    if ext == "docx" {
      do {
        let docText = try extractDocxText(from: data)
        let capped = String(docText.prefix(maxTextChars))
        guard !capped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          return .failure(.message("Word 文档内容为空"))
        }
        return .success(
          ExtractedAttachment(
            fileName: fileName,
            mimeType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            textContent: capped,
            base64Data: nil,
            sizeBytes: data.count
          )
        )
      } catch {
        return .failure(.message("Word 解析失败（\(error.localizedDescription)）"))
      }
    }

    // 5. PowerPoint (.pptx)
    if ext == "pptx" {
      do {
        let pptText = try extractPptxText(from: data)
        let capped = String(pptText.prefix(maxTextChars))
        guard !capped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          return .failure(.message("PPT 内容为空"))
        }
        return .success(
          ExtractedAttachment(
            fileName: fileName,
            mimeType: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
            textContent: capped,
            base64Data: nil,
            sizeBytes: data.count
          )
        )
      } catch {
        return .failure(.message("PPT 解析失败（\(error.localizedDescription)）"))
      }
    }

    // 6. RTF 富文本
    if ext == "rtf" {
      let rtfText = await extractRtfTextOnMain(data: data)
      let capped = String((rtfText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTextChars))
      guard !capped.isEmpty else {
        return .failure(.message("RTF 文档内容为空或无法读取"))
      }
      return .success(
        ExtractedAttachment(
          fileName: fileName,
          mimeType: "application/rtf",
          textContent: capped,
          base64Data: nil,
          sizeBytes: data.count
        )
      )
    }

    // 7. HTML / HTM（剥离标签并保留表格单元格分隔）
    if ext == "html" || ext == "htm" {
      let rawHtml = decodePlainTextData(data)
      let stripped = stripHtmlToStructuredText(rawHtml)
      let capped = String(stripped.prefix(maxTextChars))
      guard !capped.isEmpty else {
        return .failure(.message("HTML 文件无可读文本"))
      }
      return .success(
        ExtractedAttachment(
          fileName: fileName,
          mimeType: "text/html",
          textContent: capped,
          base64Data: nil,
          sizeBytes: data.count
        )
      )
    }

    // 8. 旧版二进制 Office (.xls / .doc)：银行导出的 .xls 实际常为 HTML 表格、TSV 或 XML，先探测文本，再尝试可读文本提取
    if ext == "xls" || ext == "doc" {
      if let textLike = tryDecodeTextDisguisedOffice(data: data, ext: ext) {
        let capped = String(textLike.prefix(maxTextChars))
        return .success(
          ExtractedAttachment(
            fileName: fileName,
            mimeType: ext == "xls" ? "application/vnd.ms-excel" : "application/msword",
            textContent: capped,
            base64Data: nil,
            sizeBytes: data.count
          )
        )
      }
      return .failure(.message("旧版二进制 .\(ext) 暂不支持直读，请另存为 .\(ext)x / .pdf / .csv 后上传"))
    }

    // 9. 各类纯文本 / 表格 / Markdown / JSON / XML / 代码日志
    let textExts: Set<String> = [
      "csv", "tsv", "txt", "md", "markdown", "json", "xml", "yaml", "yml", "log", "ini", "conf", "ofx", "qif",
    ]
    if textExts.contains(ext) || isLikelyUtf8OrTextData(data) {
      let decoded = String(decodePlainTextData(data).trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTextChars))
      guard !decoded.isEmpty else {
        return .failure(.message("文本内容为空"))
      }
      let mime: String
      switch ext {
      case "csv": mime = "text/csv"
      case "tsv": mime = "text/tab-separated-values"
      case "md", "markdown": mime = "text/markdown"
      case "json": mime = "application/json"
      case "xml": mime = "application/xml"
      default: mime = "text/plain"
      }
      return .success(
        ExtractedAttachment(
          fileName: fileName,
          mimeType: mime,
          textContent: decoded,
          base64Data: nil,
          sizeBytes: data.count
        )
      )
    }

    return .failure(.message("暂不支持 .\(ext.isEmpty ? "未知" : ext) 二进制格式，支持 Excel/Word/PPT/PDF/MD/CSV/TXT/ZIP/图片"))
  }

  private static func extractZipArchive(fileName: String, data: Data) async -> ExtractionBatchResult {
    do {
      let archive = try SimpleZipArchive(data: data)
      var items: [ExtractedAttachment] = []
      var notes: [String] = []
      var hasEncryptedEntry = false

      for entry in archive.entries {
        if entry.isDirectory { continue }
        let path = entry.fileName
        if path.hasPrefix("__MACOSX/") || path.contains("/._") || (path as NSString).lastPathComponent.hasPrefix(".") {
          continue
        }
        if entry.isEncrypted {
          hasEncryptedEntry = true
          continue
        }
        let innerName = (path as NSString).lastPathComponent
        let innerExt = (innerName as NSString).pathExtension.lowercased()
        if innerExt == "zip" { continue }
        guard let innerData = try? archive.extract(entry: entry), !innerData.isEmpty else {
          continue
        }
        if case .success(let extracted) = await extractSingleFile(fileName: innerName, ext: innerExt, data: innerData) {
          items.append(extracted)
          if items.count >= 5 { break }
        }
      }

      if items.isEmpty {
        if hasEncryptedEntry {
          notes.append("\(fileName)：压缩包已加密，请先在「文件」App 输入密码解压后再上传")
        } else {
          notes.append("\(fileName)：压缩包内未找到可读账单文件")
        }
      }
      return ExtractionBatchResult(attachments: items, skippedNotes: notes)
    } catch {
      return ExtractionBatchResult(
        attachments: [],
        skippedNotes: ["\(fileName)：ZIP 解压失败（\(error.localizedDescription)）"]
      )
    }
  }

  // MARK: - Image Compression Helper

  static func compressImageForVision(_ rawData: Data) -> Data? {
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

  // MARK: - Plain Text / Encoding / Legacy Office Helpers

  static func decodePlainTextData(_ data: Data) -> String {
    if data.count >= 2 {
      if (data[0] == 0xFF && data[1] == 0xFE) || (data[0] == 0xFE && data[1] == 0xFF) {
        if let utf16 = String(data: data, encoding: .utf16) {
          return utf16
        }
      }
    }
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

  private static func isLikelyUtf8OrTextData(_ data: Data) -> Bool {
    let sampleLen = min(data.count, 512)
    guard sampleLen > 0 else { return false }
    var nulCount = 0
    for i in 0..<sampleLen {
      if data[i] == 0 { nulCount += 1 }
    }
    return nulCount == 0 && String(data: data.prefix(sampleLen), encoding: .utf8) != nil
  }

  private static func extractRtfTextOnMain(data: Data) async -> String? {
    await MainActor.run {
      let opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [
        .documentType: NSAttributedString.DocumentType.rtf,
      ]
      return (try? NSAttributedString(data: data, options: opts, documentAttributes: nil))?.string
    }
  }

  private static func tryDecodeTextDisguisedOffice(data: Data, ext: String) -> String? {
    // 若实际是 ZIP (OpenXML 被误命名为 .xls/.doc)
    if data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B && data[2] == 0x03 && data[3] == 0x04 {
      if ext == "xls", let t = try? extractXlsxText(from: data), !t.isEmpty { return t }
      if ext == "doc", let t = try? extractDocxText(from: data), !t.isEmpty { return t }
    }
    // 很多国内银行导出的 .xls 实为 HTML 表格、SpreadsheetML XML 或制表符文本
    let probe = decodePlainTextData(Data(data.prefix(2048))).lowercased()
    if probe.contains("<html") || probe.contains("<table") || probe.contains("<tr") {
      let stripped = stripHtmlToStructuredText(decodePlainTextData(data))
      if !stripped.isEmpty { return stripped }
    }
    if probe.contains("<?xml") || probe.contains("<workbook") || probe.contains("<row") {
      let stripped = stripHtmlToStructuredText(decodePlainTextData(data))
      if !stripped.isEmpty { return stripped }
    }
    // 非 OLE2 魔数（D0 CF 11 E0）且无大量 NUL 字节，当作纯文本/TSV 读取
    let isOle2 = data.count >= 4 && data[0] == 0xD0 && data[1] == 0xCF && data[2] == 0x11 && data[3] == 0xE0
    if !isOle2 && isLikelyUtf8OrTextData(data) {
      let text = decodePlainTextData(data).trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { return text }
    }
    return nil
  }

  private static func stripHtmlToStructuredText(_ html: String) -> String {
    var s = html
    let rules: [(String, String)] = [
      ("(?is)<script[^>]*>.*?</script>", ""),
      ("(?is)<style[^>]*>.*?</style>", ""),
      ("(?i)</(?:td|th|Cell)>", "\t"),
      ("(?i)</(?:tr|p|div|li|h[1-6]|Row)>|<br\\s*/?>", "\n"),
      ("<[^>]+>", ""),
    ]
    for (pat, rep) in rules {
      if let regex = try? NSRegularExpression(pattern: pat) {
        s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: rep)
      }
    }
    s = s
      .replacingOccurrences(of: "&nbsp;", with: " ")
      .replacingOccurrences(of: "&amp;", with: "&")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
    let lines = s
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    return lines.joined(separator: "\n")
  }

  // MARK: - OpenXML (.xlsx / .docx / .pptx) Extractors

  private static func extractXlsxText(from data: Data) throws -> String {
    let archive = try SimpleZipArchive(data: data)

    var sharedStrings: [String] = []
    if let ssEntry = archive.entry(named: "xl/sharedStrings.xml"),
       let ssData = try? archive.extract(entry: ssEntry) {
      let ssParser = XlsxSharedStringsParser()
      let xml = XMLParser(data: ssData)
      xml.delegate = ssParser
      xml.parse()
      sharedStrings = ssParser.strings
    }

    var dateStyleIndices: Set<Int> = []
    if let stylesEntry = archive.entry(named: "xl/styles.xml"),
       let stylesData = try? archive.extract(entry: stylesEntry) {
      let stylesParser = XlsxStylesParser()
      let xml = XMLParser(data: stylesData)
      xml.delegate = stylesParser
      xml.parse()
      dateStyleIndices = stylesParser.dateStyleIndices
    }

    var sheetNames: [String] = []
    if let wbEntry = archive.entry(named: "xl/workbook.xml"),
       let wbData = try? archive.extract(entry: wbEntry) {
      let wbParser = XlsxWorkbookParser()
      let xml = XMLParser(data: wbData)
      xml.delegate = wbParser
      xml.parse()
      sheetNames = wbParser.sheetNames
    }

    let sheetEntries = archive.entries
      .filter { $0.fileName.hasPrefix("xl/worksheets/sheet") && $0.fileName.hasSuffix(".xml") }
      .sorted { extractTrailingNumber($0.fileName) < extractTrailingNumber($1.fileName) }

    guard !sheetEntries.isEmpty else {
      throw ExtractError.message("未找到有效工作表")
    }

    var sections: [String] = []
    for (idx, entry) in sheetEntries.prefix(8).enumerated() {
      guard let sheetData = try? archive.extract(entry: entry) else { continue }
      let sheetParser = XlsxSheetParser(
        sharedStrings: sharedStrings,
        dateStyleIndices: dateStyleIndices
      )
      let xml = XMLParser(data: sheetData)
      xml.delegate = sheetParser
      xml.parse()

      if !sheetParser.rows.isEmpty {
        let title = idx < sheetNames.count ? sheetNames[idx] : "工作表\(idx + 1)"
        let body = sheetParser.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        sections.append("【工作表：\(title)】\n\(body)")
      }
    }

    return sections.joined(separator: "\n\n")
  }

  private static func extractDocxText(from data: Data) throws -> String {
    let archive = try SimpleZipArchive(data: data)
    guard let docEntry = archive.entry(named: "word/document.xml") else {
      throw ExtractError.message("未找到 Word 正文内容")
    }
    let docData = try archive.extract(entry: docEntry)
    let parser = DocxXmlParser()
    let xml = XMLParser(data: docData)
    xml.delegate = parser
    xml.parse()
    return parser.outputLines.joined(separator: "\n")
  }

  private static func extractPptxText(from data: Data) throws -> String {
    let archive = try SimpleZipArchive(data: data)
    let slideEntries = archive.entries
      .filter { $0.fileName.hasPrefix("ppt/slides/slide") && $0.fileName.hasSuffix(".xml") }
      .sorted { extractTrailingNumber($0.fileName) < extractTrailingNumber($1.fileName) }

    var pages: [String] = []
    for (idx, entry) in slideEntries.prefix(30).enumerated() {
      guard let slideData = try? archive.extract(entry: entry) else { continue }
      let parser = PptxSlideXmlParser()
      let xml = XMLParser(data: slideData)
      xml.delegate = parser
      xml.parse()
      let text = parser.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty {
        pages.append("【第\(idx + 1)页】\n\(text)")
      }
    }
    return pages.joined(separator: "\n\n")
  }

  private static func extractTrailingNumber(_ path: String) -> Int {
    if let regex = try? NSRegularExpression(pattern: "(\\d+)\\.xml$"),
       let m = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
       let range = Range(m.range(at: 1), in: path),
       let num = Int(path[range]) {
      return num
    }
    return 0
  }
}

// MARK: - Minimal Pure-Swift ZIP Reader (STORE & DEFLATE via Apple Compression)

private struct SimpleZipEntry {
  let fileName: String
  let compressionMethod: UInt16
  let compressedSize: Int
  let uncompressedSize: Int
  let localHeaderOffset: Int
  let isEncrypted: Bool
  var isDirectory: Bool { fileName.hasSuffix("/") }
}

private final class SimpleZipArchive {
  enum ZipError: LocalizedError {
    case invalidArchive
    case encryptedEntry
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case entryTooLarge

    var errorDescription: String? {
      switch self {
      case .invalidArchive: return "不是有效的 ZIP/Office 文档"
      case .encryptedEntry: return "文件已加密，请先解密/解压"
      case .unsupportedCompression(let m): return "不支持的压缩算法(\(m))"
      case .decompressionFailed: return "解压数据失败"
      case .entryTooLarge: return "文档单页体积过大"
      }
    }
  }

  private let bytes: [UInt8]
  let entries: [SimpleZipEntry]

  init(data: Data) throws {
    self.bytes = [UInt8](data)
    let count = bytes.count
    guard count >= 22 else { throw ZipError.invalidArchive }

    // 逆向查找 End of Central Directory (0x06054b50)
    let minEocd = max(0, count - 65_557)
    var eocdOffset = -1
    for i in stride(from: count - 22, through: minEocd, by: -1) {
      if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
        eocdOffset = i
        break
      }
    }
    guard eocdOffset >= 0 else { throw ZipError.invalidArchive }

    let totalEntries = Int(Self.u16(bytes, eocdOffset + 10))
    let cdOffset = Int(Self.u32(bytes, eocdOffset + 16))
    guard cdOffset >= 0, cdOffset < count else { throw ZipError.invalidArchive }

    var parsed: [SimpleZipEntry] = []
    var cursor = cdOffset
    for _ in 0..<totalEntries {
      guard cursor + 46 <= count else { break }
      guard Self.u32(bytes, cursor) == 0x02014B50 else { break }
      let flags = Self.u16(bytes, cursor + 8)
      let method = Self.u16(bytes, cursor + 10)
      let compSize = Int(Self.u32(bytes, cursor + 20))
      let uncompSize = Int(Self.u32(bytes, cursor + 24))
      let nameLen = Int(Self.u16(bytes, cursor + 28))
      let extraLen = Int(Self.u16(bytes, cursor + 30))
      let commentLen = Int(Self.u16(bytes, cursor + 32))
      let localOffset = Int(Self.u32(bytes, cursor + 42))

      let nameStart = cursor + 46
      guard nameStart + nameLen <= count else { break }
      let nameData = Data(bytes[nameStart..<(nameStart + nameLen)])
      let name = DocumentTextExtractor.decodePlainTextData(nameData)

      parsed.append(
        SimpleZipEntry(
          fileName: name,
          compressionMethod: method,
          compressedSize: compSize,
          uncompressedSize: uncompSize,
          localHeaderOffset: localOffset,
          isEncrypted: (flags & 0x0001) != 0
        )
      )
      cursor = nameStart + nameLen + extraLen + commentLen
    }
    self.entries = parsed
  }

  func entry(named exact: String) -> SimpleZipEntry? {
    entries.first { $0.fileName.lowercased() == exact.lowercased() }
  }

  func extract(entry: SimpleZipEntry) throws -> Data {
    if entry.isEncrypted { throw ZipError.encryptedEntry }
    if entry.uncompressedSize > DocumentTextExtractor.maxZipEntryBytes {
      throw ZipError.entryTooLarge
    }
    let local = entry.localHeaderOffset
    guard local >= 0, local + 30 <= bytes.count else { throw ZipError.invalidArchive }
    guard Self.u32(bytes, local) == 0x04034B50 else { throw ZipError.invalidArchive }

    let localNameLen = Int(Self.u16(bytes, local + 26))
    let localExtraLen = Int(Self.u16(bytes, local + 28))
    let dataStart = local + 30 + localNameLen + localExtraLen
    let dataEnd = dataStart + entry.compressedSize
    guard dataStart >= 0, dataEnd <= bytes.count else { throw ZipError.invalidArchive }

    let rawSlice = Data(bytes[dataStart..<dataEnd])
    if entry.compressionMethod == 0 {
      return rawSlice
    }
    if entry.compressionMethod == 8 {
      if rawSlice.isEmpty { return Data() }
      var dstCapacity = max(entry.uncompressedSize + 64, min(entry.compressedSize * 8 + 1024, 4 * 1024 * 1024))
      for _ in 0..<3 {
        var dst = Data(count: dstCapacity)
        let decodedSize = rawSlice.withUnsafeBytes { srcRaw -> Int in
          guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
          return dst.withUnsafeMutableBytes { dstRaw -> Int in
            guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(
              dstPtr,
              dstCapacity,
              srcPtr,
              rawSlice.count,
              nil,
              COMPRESSION_ZLIB
            )
          }
        }
        if decodedSize == 0 {
          throw ZipError.decompressionFailed
        }
        if decodedSize < dstCapacity || dstCapacity >= DocumentTextExtractor.maxZipEntryBytes {
          dst.count = decodedSize
          return dst
        }
        dstCapacity = min(dstCapacity * 2, DocumentTextExtractor.maxZipEntryBytes)
      }
      throw ZipError.decompressionFailed
    }
    throw ZipError.unsupportedCompression(entry.compressionMethod)
  }

  private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
    UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
  }

  private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
    UInt32(b[o])
      | (UInt32(b[o + 1]) << 8)
      | (UInt32(b[o + 2]) << 16)
      | (UInt32(b[o + 3]) << 24)
  }
}

// MARK: - XMLParser Delegates for XLSX / DOCX / PPTX

private final class XlsxSharedStringsParser: NSObject, XMLParserDelegate {
  var strings: [String] = []
  private var inSi = false
  private var inT = false
  private var current = ""

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "si" {
      inSi = true
      current = ""
    } else if inSi && local == "t" {
      inT = true
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if inSi && inT {
      current += string
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "t" {
      inT = false
    } else if local == "si" {
      inSi = false
      strings.append(current)
      current = ""
    }
  }
}

private final class XlsxStylesParser: NSObject, XMLParserDelegate {
  var dateStyleIndices: Set<Int> = []
  private var customDateFmtIds: Set<Int> = []
  private var inCellXfs = false
  private var xfIndex = 0
  private let builtInDateIds: Set<Int> = Set([14, 15, 16, 17, 18, 19, 20, 21, 22, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 45, 46, 47, 50, 51, 52, 53, 54, 55, 56, 57, 58])

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "numFmt",
       let idStr = attributeDict["numFmtId"],
       let id = Int(idStr),
       let code = attributeDict["formatCode"]?.lowercased() {
      let cleaned = code.replacingOccurrences(of: "\"[^\"]*\"", with: "", options: .regularExpression)
      if (cleaned.contains("yy") || cleaned.contains("mm") || cleaned.contains("dd"))
        && !cleaned.contains("#") && !cleaned.contains("0.00") {
        customDateFmtIds.insert(id)
      }
    } else if local == "cellXfs" {
      inCellXfs = true
      xfIndex = 0
    } else if inCellXfs && local == "xf" {
      if let fmtStr = attributeDict["numFmtId"], let fmtId = Int(fmtStr),
         builtInDateIds.contains(fmtId) || customDateFmtIds.contains(fmtId) {
        dateStyleIndices.insert(xfIndex)
      }
      xfIndex += 1
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "cellXfs" {
      inCellXfs = false
    }
  }
}

private final class XlsxWorkbookParser: NSObject, XMLParserDelegate {
  var sheetNames: [String] = []

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "sheet", let name = attributeDict["name"], !name.isEmpty {
      sheetNames.append(name)
    }
  }
}

private final class XlsxSheetParser: NSObject, XMLParserDelegate {
  private let sharedStrings: [String]
  private let dateStyleIndices: Set<Int>

  var rows: [[String]] = []
  private var currentRow: [Int: String] = [:]
  private var maxCol = -1
  private var currentCol = 0
  private var currentType = ""
  private var currentStyle: Int? = nil
  private var capturingValue = false
  private var valueBuffer = ""

  init(sharedStrings: [String], dateStyleIndices: Set<Int>) {
    self.sharedStrings = sharedStrings
    self.dateStyleIndices = dateStyleIndices
  }

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "row" {
      currentRow = [:]
      maxCol = -1
      currentCol = 0
    } else if local == "c" {
      currentType = attributeDict["t"] ?? ""
      currentStyle = attributeDict["s"].flatMap(Int.init)
      if let ref = attributeDict["r"], let col = Self.columnIndex(from: ref) {
        currentCol = col
      }
      valueBuffer = ""
      capturingValue = false
    } else if local == "v" || local == "t" {
      capturingValue = true
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if capturingValue {
      valueBuffer += string
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "v" || local == "t" {
      capturingValue = false
    } else if local == "c" {
      let resolved = resolveCellValue(raw: valueBuffer, type: currentType, style: currentStyle)
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\t", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !resolved.isEmpty {
        currentRow[currentCol] = resolved
        if currentCol > maxCol { maxCol = currentCol }
      }
      currentCol += 1
      valueBuffer = ""
    } else if local == "row" {
      if maxCol >= 0 {
        let cappedMax = min(maxCol, 32)
        var line: [String] = []
        for col in 0...cappedMax {
          line.append(currentRow[col] ?? "")
        }
        if line.contains(where: { !$0.isEmpty }) {
          rows.append(line)
        }
      }
    }
  }

  private func resolveCellValue(raw: String, type: String, style: Int?) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if type == "s", let idx = Int(trimmed), idx >= 0, idx < sharedStrings.count {
      return sharedStrings[idx]
    }
    if type == "b" {
      return trimmed == "1" ? "TRUE" : "FALSE"
    }
    if type.isEmpty,
       let style,
       dateStyleIndices.contains(style),
       let serial = Double(trimmed),
       serial > 20_000, serial < 90_000 {
      return Self.formatExcelSerialDate(serial)
    }
    return trimmed
  }

  private static func columnIndex(from cellRef: String) -> Int? {
    var col = 0
    var hasLetter = false
    for scalar in cellRef.unicodeScalars {
      if scalar.value >= 65 && scalar.value <= 90 {
        hasLetter = true
        col = col * 26 + Int(scalar.value - 64)
      } else if scalar.value >= 97 && scalar.value <= 122 {
        hasLetter = true
        col = col * 26 + Int(scalar.value - 96)
      } else {
        break
      }
    }
    return hasLetter ? (col - 1) : nil
  }

  private static func formatExcelSerialDate(_ serial: Double) -> String {
    // Excel 序列日期起点 1899-12-30（兼容 1900 闰年偏移）
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    let base = cal.date(from: DateComponents(year: 1899, month: 12, day: 30)) ?? Date(timeIntervalSince1970: 0)
    let seconds = serial * 86_400.0
    let date = base.addingTimeInterval(seconds)
    let fmt = DateFormatter()
    fmt.calendar = cal
    fmt.timeZone = cal.timeZone
    fmt.locale = Locale(identifier: "en_US_POSIX")
    let frac = serial - floor(serial)
    fmt.dateFormat = frac > 0.0005 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
    return fmt.string(from: date)
  }
}

private final class DocxXmlParser: NSObject, XMLParserDelegate {
  var outputLines: [String] = []
  private var inTable = false
  private var currentRowCells: [String] = []
  private var currentCellParagraphs: [String] = []
  private var currentParagraph = ""
  private var inText = false

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    switch local {
    case "tbl":
      inTable = true
    case "tr":
      currentRowCells = []
    case "tc":
      currentCellParagraphs = []
    case "p":
      currentParagraph = ""
    case "t":
      inText = true
    case "tab":
      currentParagraph += "\t"
    case "br":
      currentParagraph += "\n"
    default:
      break
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if inText {
      currentParagraph += string
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    switch local {
    case "t":
      inText = false
    case "p":
      let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        if inTable {
          currentCellParagraphs.append(trimmed)
        } else {
          outputLines.append(trimmed)
        }
      }
      currentParagraph = ""
    case "tc":
      let cellText = currentCellParagraphs.joined(separator: " ")
        .replacingOccurrences(of: "\t", with: " ")
      currentRowCells.append(cellText)
      currentCellParagraphs = []
    case "tr":
      if currentRowCells.contains(where: { !$0.isEmpty }) {
        outputLines.append(currentRowCells.joined(separator: "\t"))
      }
      currentRowCells = []
    case "tbl":
      inTable = false
    default:
      break
    }
  }
}

private final class PptxSlideXmlParser: NSObject, XMLParserDelegate {
  var lines: [String] = []
  private var currentParagraph = ""
  private var inText = false

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "p" {
      currentParagraph = ""
    } else if local == "t" {
      inText = true
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if inText {
      currentParagraph += string
    }
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
    if local == "t" {
      inText = false
    } else if local == "p" {
      let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        lines.append(trimmed)
      }
      currentParagraph = ""
    }
  }
}
