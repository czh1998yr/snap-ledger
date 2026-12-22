import Foundation
import ImageIO
import UIKit
import Vision

struct SwiftParsedPayment: Sendable {
  let amount: Double?
  let type: String
  let merchant: String
  let paymentMethod: String
  let suggestedCategoryId: String
  let transactionTime: Date?
  let note: String
  let usedAi: Bool
  let diagnostic: String

  init(
    amount: Double?,
    type: String,
    merchant: String,
    paymentMethod: String,
    suggestedCategoryId: String,
    transactionTime: Date?,
    note: String,
    usedAi: Bool,
    diagnostic: String = ""
  ) {
    self.amount = amount
    self.type = type
    self.merchant = merchant
    self.paymentMethod = paymentMethod
    self.suggestedCategoryId = suggestedCategoryId
    self.transactionTime = transactionTime
    self.note = note
    self.usedAi = usedAi
    self.diagnostic = diagnostic
  }
}

/// 统一截屏识账返回结构（0 笔 / 单笔 / 多笔），与 Flutter `ScreenshotParseResult` 逐字段对齐。
struct SwiftScreenshotParseResult: Sendable {
  let items: [SwiftParsedPayment]
  let usedAi: Bool
  let usedVision: Bool
  let diagnostic: String
  let emptyReason: String?

  init(
    items: [SwiftParsedPayment],
    usedAi: Bool,
    usedVision: Bool = false,
    diagnostic: String = "",
    emptyReason: String? = nil
  ) {
    self.items = items
    self.usedAi = usedAi
    self.usedVision = usedVision
    self.diagnostic = diagnostic
    self.emptyReason = emptyReason
  }
}

/// 远程 AI 解析过程中的真实阶段通知，供灵动岛实时活动与进度环逐阶段展示。
struct SwiftAiParseStage: Sendable {
  /// 0: 整理原文；1: 连接并等待模型；2: 解析结构与校准；3: 完成或回退
  let stepIndex: Int
  let progress: Double
  let title: String
  let detail: String
  let isCompleted: Bool
  let isFallback: Bool

  init(
    stepIndex: Int,
    progress: Double,
    title: String,
    detail: String,
    isCompleted: Bool = false,
    isFallback: Bool = false
  ) {
    self.stepIndex = stepIndex
    self.progress = progress
    self.title = title
    self.detail = detail
    self.isCompleted = isCompleted
    self.isFallback = isFallback
  }
}

enum VisionOCRError: Error {
  case invalidImage
  case recognitionFailed
}

/// 端侧二维版面感知 OCR 结果：保留纯文本、带字号/分栏锚点的 AI 提示文本、以及需打码的隐私区域框（归一化左上原点）。
struct SpatialOcrResult: Sendable {
  let plainText: String
  let spatialPromptText: String
  let piiBoxes: [CGRect]
  let hasAdShelf: Bool
}

private struct SpatialTextBox {
  var text: String
  var minX: CGFloat
  var maxX: CGFloat
  var topY: CGFloat
  var bottomY: CGFloat

  var midY: CGFloat { (topY + bottomY) * 0.5 }
  var height: CGFloat { max(0.001, bottomY - topY) }
}

private struct SpatialRow {
  var boxes: [SpatialTextBox]
  var topY: CGFloat
  var bottomY: CGFloat

  var midY: CGFloat { (topY + bottomY) * 0.5 }
  var avgHeight: CGFloat {
    guard !boxes.isEmpty else { return 0.02 }
    return boxes.reduce(0.0) { $0 + $1.height } / CGFloat(boxes.count)
  }
  var maxHeight: CGFloat {
    boxes.map(\.height).max() ?? 0.02
  }
}

/// 端侧二维版面感知 Vision OCR + 隐私脱敏压缩引擎（零外部依赖、完全离线可用）：
/// - 单次 EXIF 方向矫正，保证 Vision 框与视觉 JPEG 像素坐标 100% 一致；
/// - 两阶段聚类（先同行近距合词、再不重叠分栏成行），解决「实付 ¥11.4」「总实付 11.8元」「支付金额 ¥11.80」断行与淘宝四列广告货架串行；
/// - 自动识别并打码手机号、收货地址、银行卡余额与顶部状态栏后再生成 1280px 脱敏 JPEG。
final class SpatialOcrEngine: Sendable {
  static let shared = SpatialOcrEngine()
  private init() {}

  private static let ocrQueue = DispatchQueue(
    label: "com.mrhai.hailedger.spatial_ocr",
    qos: .userInitiated,
    autoreleaseFrequency: .workItem
  )

  private static let domainCustomWords = [
    "实付", "实付款", "总实付", "总预估", "一口价", "支付金额", "实际费用", "预估费用",
    "微信支付分", "免密支付", "滴滴出行", "车费卫士", "行程已结束", "先乘车后付款", "费用明细",
    "群收款", "活动收款", "发起的群收款", "你支付了", "你已支付", "需支付", "已收齐", "已收到",
    "淘金币", "闪购", "花呗", "零钱通", "支付宝", "微信支付",
  ]

  /// 使用 ImageIO 一步完成 EXIF 方向矫正与安全降采样，避免在后台 AppIntent 中把 3x 全尺寸原图完整解码撑爆 Jetsam 内存上限。
  private func decodeDownsampledCGImage(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
    var effectiveMaxSide = max(1024, maxPixelSize)
    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
       let rawW = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
       let rawH = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
       rawW > 0, rawH > 0 {
      let longSide = max(rawW, rawH)
      let shortSide = min(rawW, rawH)
      if longSide > shortSide * 3 {
        effectiveMaxSide = min(longSide, max(2400, effectiveMaxSide))
      }
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: false,
      kCGImageSourceThumbnailMaxPixelSize: effectiveMaxSide,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  func normalizeUprightCGImage(from imageData: Data, maxPixelSize: Int = 1600) throws -> CGImage {
    try autoreleasepool {
      if let source = CGImageSourceCreateWithData(imageData as CFData, nil),
         let thumb = decodeDownsampledCGImage(from: source, maxPixelSize: maxPixelSize) {
        return thumb
      }

      guard let uiImage = UIImage(data: imageData) else {
        throw VisionOCRError.invalidImage
      }
      if uiImage.imageOrientation == .up, let direct = uiImage.cgImage {
        return direct
      }
      let rawW = max(1, (uiImage.size.width * uiImage.scale).rounded())
      let rawH = max(1, (uiImage.size.height * uiImage.scale).rounded())
      let longest = max(rawW, rawH)
      let limit = CGFloat(max(1024, maxPixelSize))
      let scaleRatio = longest > limit ? (limit / longest) : 1.0
      let pixelSize = CGSize(
        width: max(1, (rawW * scaleRatio).rounded()),
        height: max(1, (rawH * scaleRatio).rounded())
      )
      let format = UIGraphicsImageRendererFormat.default()
      format.scale = 1.0
      format.opaque = true
      let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
      let rendered = renderer.image { _ in
        uiImage.draw(in: CGRect(origin: .zero, size: pixelSize))
      }
      guard let cg = rendered.cgImage else {
        throw VisionOCRError.invalidImage
      }
      return cg
    }
  }

  private func normalizeUprightCGImage(
    fileURL: URL?,
    fallbackData: Data?,
    maxPixelSize: Int = 1536
  ) throws -> CGImage {
    try autoreleasepool {
      if let fileURL {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer {
          if scoped { fileURL.stopAccessingSecurityScopedResource() }
        }
        if let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
           let thumb = decodeDownsampledCGImage(from: source, maxPixelSize: maxPixelSize) {
          return thumb
        }
        if let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty {
          return try normalizeUprightCGImage(from: fileData, maxPixelSize: maxPixelSize)
        }
      }
      if let fallbackData, !fallbackData.isEmpty {
        return try normalizeUprightCGImage(from: fallbackData, maxPixelSize: maxPixelSize)
      }
      throw VisionOCRError.invalidImage
    }
  }

  /// 专为后台快捷指令 `LogFromScreenshotIntent` 打造的低内存一体化通道：
  /// 优先从 `fileURL` 直接流式降采样（免复制整张 3x PNG），并在单一 `autoreleasepool` + `ocrQueue` 内完成
  /// OCR 与可选脱敏 JPEG 编码，绝不把数兆 `CGImage` 传出后台队列，最大限度杜绝后台 Jetsam 强杀。
  func recognizeForScreenshotIntent(
    fileURL: URL?,
    fallbackData: Data?,
    buildVisionJpeg: Bool,
    maxOcrPixelSize: Int = 1536,
    visionMaxSide: CGFloat = 1024,
    visionQuality: CGFloat = 0.68,
    trace: DiagnosticRunTrace? = nil
  ) async throws -> (ocr: SpatialOcrResult, visionJpeg: Data?) {
    try await withCheckedThrowingContinuation { continuation in
      Self.ocrQueue.async {
        autoreleasepool {
          do {
            let decodeStart = Date()
            let cgImage = try self.normalizeUprightCGImage(
              fileURL: fileURL,
              fallbackData: fallbackData,
              maxPixelSize: maxOcrPixelSize
            )
            let decodeMs = Int((Date().timeIntervalSince(decodeStart) * 1000.0).rounded())
            trace?.step(
              "ocr_image_decoded",
              "截屏已流式降采样（\(cgImage.width)×\(cgImage.height)）",
              meta: [
                "dim": "\(cgImage.width)x\(cgImage.height)",
                "decodeMs": "\(decodeMs)",
                "viaFileUrl": fileURL != nil ? "true" : "false",
              ]
            )

            let ocrStart = Date()
            let primaryObservations = try self.runVisionTextRecognition(on: cgImage)
            let ocrMs = Int((Date().timeIntervalSince(ocrStart) * 1000.0).rounded())
            let ocrResult: SpatialOcrResult
            var usedPastelBoost = false
            if primaryObservations.isEmpty {
              ocrResult = SpatialOcrResult(plainText: "", spatialPromptText: "", piiBoxes: [], hasAdShelf: false)
            } else {
              let primaryBuilt = self.buildSpatialResult(from: primaryObservations)
              if self.shouldBoostPastelBubbleOcr(plainText: primaryBuilt.plainText),
                 let boostedImage = self.makePastelBubbleContrastImage(from: cgImage, maxSide: 1280),
                 let boostedObservations = try? self.runVisionTextRecognition(on: boostedImage),
                 !boostedObservations.isEmpty {
                usedPastelBoost = true
                let mergedObservations = self.mergeOcrObservations(
                  primary: primaryObservations,
                  boosted: boostedObservations
                )
                ocrResult = self.buildSpatialResult(from: mergedObservations)
              } else {
                ocrResult = primaryBuilt
              }
            }
            trace?.step(
              "ocr_done",
              "Vision OCR 完成（\(ocrResult.plainText.count) 字 · \(ocrMs)ms）",
              meta: [
                "ocrChars": "\(ocrResult.plainText.count)",
                "obsCount": "\(primaryObservations.count)",
                "ocrMs": "\(ocrMs)",
                "pastelBoost": usedPastelBoost ? "true" : "false",
              ]
            )

            let jpeg: Data?
            if buildVisionJpeg {
              let jpegStart = Date()
              jpeg = self.prepareVisionJpeg(
                from: cgImage,
                piiBoxes: ocrResult.piiBoxes,
                maxSide: visionMaxSide,
                quality: visionQuality
              )
              let jpegMs = Int((Date().timeIntervalSince(jpegStart) * 1000.0).rounded())
              trace?.step(
                "vision_jpeg_done",
                jpeg != nil
                  ? "脱敏视觉图已生成（\((jpeg!.count + 512) / 1024) KB）"
                  : "脱敏视觉图生成失败，将回退纯文本",
                meta: [
                  "visionKB": "\(((jpeg?.count ?? 0) + 512) / 1024)",
                  "jpegMs": "\(jpegMs)",
                ]
              )
            } else {
              jpeg = nil
            }
            continuation.resume(returning: (ocrResult, jpeg))
          } catch {
            trace?.error("ocr_error", "截屏解码或 Vision OCR 异常：\(error.localizedDescription)")
            continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  /// 按需（仅当用户主动点击「改用 AI 重新识别」时）延迟生成脱敏视觉 JPEG，避免平时离线截屏记账提前占用图像编码内存。
  func buildVisionJpegLazily(
    fileURL: URL?,
    fallbackData: Data?,
    piiBoxes: [CGRect],
    maxSide: CGFloat = 1024,
    quality: CGFloat = 0.68
  ) async -> Data? {
    await withCheckedContinuation { continuation in
      Self.ocrQueue.async {
        autoreleasepool {
          guard let cgImage = try? self.normalizeUprightCGImage(
            fileURL: fileURL,
            fallbackData: fallbackData,
            maxPixelSize: Int(maxSide)
          ) else {
            continuation.resume(returning: nil)
            return
          }
          let data = self.prepareVisionJpeg(
            from: cgImage,
            piiBoxes: piiBoxes,
            maxSide: maxSide,
            quality: quality
          )
          continuation.resume(returning: data)
        }
      }
    }
  }

  /// 对齐 EXIF 后执行二维版面感知 OCR，并一并返回纯文本、AI 版面提示文本与隐私打码框。
  func recognize(from imageData: Data) async throws -> (ocr: SpatialOcrResult, uprightImage: CGImage) {
    let cgImage = try normalizeUprightCGImage(from: imageData)
    let ocrResult = try await recognize(cgImage: cgImage)
    return (ocrResult, cgImage)
  }

  func recognize(cgImage: CGImage) async throws -> SpatialOcrResult {
    try await withCheckedThrowingContinuation { continuation in
      Self.ocrQueue.async {
        autoreleasepool {
          do {
            let primaryObservations = try self.runVisionTextRecognition(on: cgImage)
            guard !primaryObservations.isEmpty else {
              continuation.resume(
                returning: SpatialOcrResult(plainText: "", spatialPromptText: "", piiBoxes: [], hasAdShelf: false)
              )
              return
            }
            let primaryBuilt = self.buildSpatialResult(from: primaryObservations)
            if self.shouldBoostPastelBubbleOcr(plainText: primaryBuilt.plainText),
               let boostedImage = self.makePastelBubbleContrastImage(from: cgImage),
               let boostedObservations = try? self.runVisionTextRecognition(on: boostedImage),
               !boostedObservations.isEmpty {
              let mergedObservations = self.mergeOcrObservations(
                primary: primaryObservations,
                boosted: boostedObservations
              )
              let mergedBuilt = self.buildSpatialResult(from: mergedObservations)
              continuation.resume(returning: mergedBuilt)
              return
            }
            continuation.resume(returning: primaryBuilt)
          } catch {
            continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  private func runVisionTextRecognition(on cgImage: CGImage) throws -> [VNRecognizedTextObservation] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.customWords = Self.domainCustomWords

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])
    return request.results ?? []
  }

  /// 针对微信群聊「群收款」已付淡绿卡片（浅绿底白字灰度对比仅 ~1.56:1）与淡橙已收款转账气泡，
  /// 按需触发一次色度压暗增强识别，避免 Vision 漏识气泡内「你支付了XX元」白字。
  private func shouldBoostPastelBubbleOcr(plainText: String) -> Bool {
    let hasChatOrBubbleCue = matchesRegex(
      plainText,
      pattern: "群收款|活动收款|发起的群收款|拍了拍|微信红包|QQ红包|已被接收|已收款|请收款|可按住\\s*转文字|按住\\s*说话"
    )
    guard hasChatOrBubbleCue else { return false }
    if matchesRegex(plainText, pattern: "交易单号|商户单号|账单详情|收单机构|已收到\\s*[¥￥]?\\s*\\d") {
      return false
    }
    return true
  }

  /// 通过 `min(R,G,B) - 1.35 * (max(R,G,B) - min(R,G,B))` 压暗浅色高彩度气泡底色（如淡绿/淡橙），
  /// 同时保持纯白文字为 255、中性灰底与黑字不变，将浅绿底白字对比度从 ~1.5:1 提升至 >15:1。
  private func makePastelBubbleContrastImage(from cgImage: CGImage, maxSide: CGFloat = 1440) -> CGImage? {
    autoreleasepool {
      let srcW = cgImage.width
      let srcH = cgImage.height
      guard srcW > 0, srcH > 0 else { return nil }
      let longest = CGFloat(max(srcW, srcH))
      let scale = longest > maxSide ? (maxSide / longest) : 1.0
      let dstW = max(1, Int((CGFloat(srcW) * scale).rounded()))
      let dstH = max(1, Int((CGFloat(srcH) * scale).rounded()))
      let pixelCount = dstW * dstH
      let bytesPerRow = dstW * 4

      let rgbSpace = CGColorSpaceCreateDeviceRGB()
      let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
      guard let ctx = CGContext(
        data: nil,
        width: dstW,
        height: dstH,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: rgbSpace,
        bitmapInfo: bitmapInfo
      ) else {
        return nil
      }
      ctx.interpolationQuality = .high
      ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
      guard let rawData = ctx.data else { return nil }

      let rgba = rawData.bindMemory(to: UInt8.self, capacity: pixelCount * 4)
      var grayData = Data(count: pixelCount)
      grayData.withUnsafeMutableBytes { outBuf in
        guard let gray = outBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        for idx in 0..<pixelCount {
          let off = idx * 4
          let r = Int(rgba[off])
          let g = Int(rgba[off + 1])
          let b = Int(rgba[off + 2])
          let mn = min(r, min(g, b))
          let mx = max(r, max(g, b))
          let satSpan = mx - mn
          let val = mn - (satSpan * 27) / 20
          gray[idx] = val <= 0 ? 0 : (val >= 255 ? 255 : UInt8(val))
        }
      }

      guard let provider = CGDataProvider(data: grayData as CFData) else { return nil }
      let graySpace = CGColorSpaceCreateDeviceGray()
      return CGImage(
        width: dstW,
        height: dstH,
        bitsPerComponent: 8,
        bitsPerPixel: 8,
        bytesPerRow: dstW,
        space: graySpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
      )
    }
  }

  private func mergeOcrObservations(
    primary: [VNRecognizedTextObservation],
    boosted: [VNRecognizedTextObservation]
  ) -> [VNRecognizedTextObservation] {
    var merged = primary
    let strongCuePattern = "(?:你|我|本人)(?:已)?支付(?:了)?\\s*[¥￥]?\\s*\\d|群收款|活动收款|笔共|已收款|已被接收|[¥￥]\\s*\\d|\\d+\\.\\d{2}\\s*元"
    for bObs in boosted {
      guard let bCand = bObs.topCandidates(1).first else { continue }
      let bText = bCand.string.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !bText.isEmpty else { continue }
      let bRect = bObs.boundingBox
      guard bRect.minX.isFinite, bRect.maxX.isFinite, bRect.minY.isFinite, bRect.maxY.isFinite,
            bRect.width > 0.001, bRect.height > 0.001 else {
        continue
      }

      var overlappingIndices: [Int] = []
      for (idx, pObs) in merged.enumerated() {
        let pRect = pObs.boundingBox
        guard pRect.minX.isFinite, pRect.maxX.isFinite, pRect.minY.isFinite, pRect.maxY.isFinite else {
          continue
        }
        let inter = pRect.intersection(bRect)
        guard !inter.isNull, !inter.isEmpty else { continue }
        let interArea = inter.width * inter.height
        let minArea = max(1e-6, min(pRect.width * pRect.height, bRect.width * bRect.height))
        let vertOverlap = inter.height / max(1e-6, min(pRect.height, bRect.height))
        let horizOverlap = inter.width / max(1e-6, min(pRect.width, bRect.width))
        if (interArea / minArea) >= 0.42 || (vertOverlap >= 0.50 && horizOverlap >= 0.35) {
          overlappingIndices.append(idx)
        }
      }

      if overlappingIndices.isEmpty {
        merged.append(bObs)
        continue
      }

      let boostedHasCue = matchesRegex(bText, pattern: strongCuePattern)
      if !boostedHasCue { continue }
      let existingTexts = overlappingIndices.compactMap { merged[$0].topCandidates(1).first?.string }
      let existingJoined = existingTexts.joined(separator: " ")
      let existingHasCue = matchesRegex(existingJoined, pattern: strongCuePattern)
      let avgExistingConf: Float = {
        let confs = overlappingIndices.compactMap { merged[$0].topCandidates(1).first?.confidence }
        guard !confs.isEmpty else { return 0 }
        return confs.reduce(0, +) / Float(confs.count)
      }()
      if !existingHasCue || (bCand.confidence > avgExistingConf + 0.12 && bText.count >= existingJoined.count) {
        for idx in overlappingIndices.reversed() {
          merged.remove(at: idx)
        }
        merged.append(bObs)
      }
    }
    return merged
  }

  /// 对正置原图执行端侧隐私打码（手机号、收货地址、账户余额、顶部状态栏）并缩放为最长边 1024~1280px 的 JPEG。
  /// 全程基于纯 CoreGraphics + ImageIO，完全脱离 UIKit 渲染上下文，更适配后台 AppIntent 线程与内存限制。
  func prepareVisionJpeg(
    from uprightImage: CGImage,
    piiBoxes: [CGRect],
    maxSide: CGFloat = 1024,
    quality: CGFloat = 0.68
  ) -> Data? {
    autoreleasepool {
      let srcW = CGFloat(uprightImage.width)
      let srcH = CGFloat(uprightImage.height)
      guard srcW > 0, srcH > 0 else { return nil }
      let longest = max(srcW, srcH)
      let scaleRatio = longest > maxSide ? (maxSide / longest) : 1.0
      let dstW = max(1, Int((srcW * scaleRatio).rounded()))
      let dstH = max(1, Int((srcH * scaleRatio).rounded()))

      let colorSpace = CGColorSpaceCreateDeviceRGB()
      let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
      guard let cgCtx = CGContext(
        data: nil,
        width: dstW,
        height: dstH,
        bitsPerComponent: 8,
        bytesPerRow: dstW * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      ) else {
        return nil
      }
      cgCtx.interpolationQuality = .high
      let widthF = CGFloat(dstW)
      let heightF = CGFloat(dstH)
      cgCtx.draw(uprightImage, in: CGRect(x: 0, y: 0, width: widthF, height: heightF))

      // CoreGraphics 坐标系原点在左下角；piiBoxes 归一化坐标原点在左上角，需翻转 Y 轴
      cgCtx.setFillColor(red: 0.91, green: 0.90, blue: 0.88, alpha: 1.0)
      for normBox in piiBoxes {
        let clampedX = max(0.0, min(1.0, normBox.origin.x))
        let clampedY = max(0.0, min(1.0, normBox.origin.y))
        let clampedW = max(0.0, min(1.0 - clampedX, normBox.size.width))
        let clampedH = max(0.0, min(1.0 - clampedY, normBox.size.height))
        guard clampedW > 0.002, clampedH > 0.002 else { continue }
        let rectW = clampedW * widthF
        let rectH = clampedH * heightF
        let cgY = heightF - (clampedY + clampedH) * heightF
        let pixelRect = CGRect(x: clampedX * widthF, y: cgY, width: rectW, height: rectH)
        let radius = min(6.0, min(rectW, rectH) * 0.45)
        if radius >= 0.5 {
          let rounded = CGPath(roundedRect: pixelRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
          cgCtx.addPath(rounded)
          cgCtx.fillPath()
        } else {
          cgCtx.fill(pixelRect)
        }
      }

      guard let composed = cgCtx.makeImage() else { return nil }
      let outData = NSMutableData()
      guard let dest = CGImageDestinationCreateWithData(outData as CFMutableData, "public.jpeg" as CFString, 1, nil) else {
        return nil
      }
      let props: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: quality,
      ]
      CGImageDestinationAddImage(dest, composed, props as CFDictionary)
      guard CGImageDestinationFinalize(dest) else { return nil }
      return outData as Data
    }
  }

  private func buildSpatialResult(from observations: [VNRecognizedTextObservation]) -> SpatialOcrResult {
    var rawBoxes: [SpatialTextBox] = []
    var piiBoxes: [CGRect] = [
      // 始终遮盖 iPhone 顶部状态栏（时间、信号、运营商、电量）
      CGRect(x: 0.0, y: 0.0, width: 1.0, height: 0.048),
    ]

    for obs in observations {
      guard let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty else { continue }
      let bb = obs.boundingBox
      guard bb.minX.isFinite, bb.maxX.isFinite, bb.minY.isFinite, bb.maxY.isFinite else {
        continue
      }
      let topY = max(0.0, min(1.0, 1.0 - bb.maxY))
      let bottomY = max(topY, min(1.0, 1.0 - bb.minY))
      let minX = max(0.0, min(1.0, bb.minX))
      let maxX = max(minX, min(1.0, bb.maxX))
      let box = SpatialTextBox(
        text: text,
        minX: minX,
        maxX: maxX,
        topY: topY,
        bottomY: bottomY
      )

      if shouldRedactPiiBox(text: text, topY: topY) {
        piiBoxes.append(expandedNormalizedRect(for: box))
      }

      // 过滤顶部状态栏噪音（须命中状态栏形态，避免误伤截图顶部的有效金额或标题）
      if topY < 0.055 && isStatusBarChrome(text) {
        continue
      }
      rawBoxes.append(box)
    }

    guard !rawBoxes.isEmpty else {
      return SpatialOcrResult(plainText: "", spatialPromptText: "", piiBoxes: piiBoxes, hasAdShelf: false)
    }

    // 严格全序（Strict Weak Ordering）：先按 topY，再按 minX，彻底杜绝非传递比较器导致 Swift sort 崩溃
    rawBoxes.sort { lhs, rhs in
      if lhs.topY != rhs.topY {
        return lhs.topY < rhs.topY
      }
      return lhs.minX < rhs.minX
    }

    // Pass 1: 合并同行紧邻碎片（支持左右双向邻接，解决「总实付」+「11」+「.8元」、「实付」+「¥11.4」等断行）
    var mergedBoxes: [SpatialTextBox] = []
    for box in rawBoxes {
      if let match = findHorizontalMergeTarget(for: box, in: mergedBoxes) {
        let prev = mergedBoxes[match.index]
        let leftBox = match.boxIsRight ? prev : box
        let rightBox = match.boxIsRight ? box : prev
        let gap = rightBox.minX - leftBox.maxX
        let joinedText = joinHorizontalTokens(left: leftBox.text, right: rightBox.text, gap: gap)
        mergedBoxes[match.index] = SpatialTextBox(
          text: joinedText,
          minX: min(prev.minX, box.minX),
          maxX: max(prev.maxX, box.maxX),
          topY: min(prev.topY, box.topY),
          bottomY: max(prev.bottomY, box.bottomY)
        )
      } else {
        mergedBoxes.append(box)
      }
    }

    // Pass 2: 按行聚类（允许同行左右两栏如「支付金额 | ¥11.80」「支付方式 | 支付宝」，禁止横向重叠的上下多行误合并）
    mergedBoxes.sort { lhs, rhs in
      if lhs.topY != rhs.topY {
        return lhs.topY < rhs.topY
      }
      return lhs.minX < rhs.minX
    }

    var rows: [SpatialRow] = []
    for box in mergedBoxes {
      var placed = false
      for i in stride(from: rows.count - 1, through: max(0, rows.count - 6), by: -1) {
        let row = rows[i]
        let overlapY = min(row.bottomY, box.bottomY) - max(row.topY, box.topY)
        let minH = max(0.001, min(row.avgHeight, box.height))
        let verticallyAligned = (overlapY / minH) >= 0.30
          || abs(box.midY - row.midY) <= max(row.avgHeight, box.height) * 0.45
        guard verticallyAligned else { continue }
        let overlapsHorizontally = row.boxes.contains { existing in
          let overlapX = min(existing.maxX, box.maxX) - max(existing.minX, box.minX)
          return overlapX > 0.015
        }
        guard !overlapsHorizontally else { continue }
        rows[i].boxes.append(box)
        rows[i].topY = min(rows[i].topY, box.topY)
        rows[i].bottomY = max(rows[i].bottomY, box.bottomY)
        placed = true
        break
      }
      if !placed {
        rows.append(SpatialRow(boxes: [box], topY: box.topY, bottomY: box.bottomY))
      }
    }

    rows.sort { lhs, rhs in
      if lhs.topY != rhs.topY { return lhs.topY < rhs.topY }
      return lhs.bottomY < rhs.bottomY
    }
    for i in 0..<rows.count {
      rows[i].boxes.sort { lhs, rhs in
        if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
        return lhs.topY < rhs.topY
      }
      // 行内按 minX 排定后再做一次紧邻合词，兜底「左-右-中」顺序到达的三碎片
      var compacted: [SpatialTextBox] = []
      for box in rows[i].boxes {
        if let last = compacted.last {
          let gap = box.minX - last.maxX
          if gap >= -0.015 && gap <= 0.045 {
            let joinedText = joinHorizontalTokens(left: last.text, right: box.text, gap: gap)
            compacted[compacted.count - 1] = SpatialTextBox(
              text: joinedText,
              minX: min(last.minX, box.minX),
              maxX: max(last.maxX, box.maxX),
              topY: min(last.topY, box.topY),
              bottomY: max(last.bottomY, box.bottomY)
            )
            continue
          }
        }
        compacted.append(box)
      }
      rows[i].boxes = compacted
    }

    // 补充行级 PII 脱敏框（如「收货信息」右侧多行地址、「可用余额」同行或次行金额）
    for i in 0..<rows.count {
      let rowJoined = rows[i].boxes.map(\.text).joined(separator: " ")
      if matchesRegex(rowJoined, pattern: "收货信息|收货地址") {
        for b in rows[i].boxes where b.minX > 0.22 {
          piiBoxes.append(expandedNormalizedRect(for: b))
        }
        if i + 1 < rows.count {
          let nextBoxes = rows[i + 1].boxes
          let nextJoined = nextBoxes.map(\.text).joined(separator: " ")
          if nextBoxes.allSatisfy({ $0.minX > 0.22 })
            || matchesRegex(nextJoined, pattern: "1[3-9]\\d{9}|1\\d{2}\\*{3,4}\\d{4}") {
            for b in nextBoxes {
              piiBoxes.append(expandedNormalizedRect(for: b))
            }
          }
        }
      } else if matchesRegex(rowJoined, pattern: "可用余额|账户余额|当前余额|活期余额|交易后余额|可用额度|剩余额度") {
        for b in rows[i].boxes where matchesRegex(b.text, pattern: "\\d") {
          piiBoxes.append(expandedNormalizedRect(for: b))
        }
        if i + 1 < rows.count {
          let nextRow = rows[i + 1]
          let nextJoined = nextRow.boxes.map(\.text).joined(separator: " ")
          if matchesRegex(nextJoined, pattern: "^[¥￥]?\\s*\\d[\\d,.]*\\s*元?$") {
            for b in nextRow.boxes {
              piiBoxes.append(expandedNormalizedRect(for: b))
            }
          }
        }
      }
    }

    // Pass 3: 安全多列广告货架识别（须同时满足多列价格/抵扣徽标特征且不含任何订单实付锚词）
    var adFlags = Array(repeating: false, count: rows.count)
    let orderAnchorPattern = "实付|实付款|总实付|合计|总计|支付金额|已收到|实收|付款方式|支付方式"
    for i in 0..<rows.count {
      let rowText = rows[i].boxes.map(\.text).joined(separator: " ")
      if matchesRegex(rowText, pattern: orderAnchorPattern) { continue }
      let priceBoxCount = rows[i].boxes.filter { matchesRegex($0.text, pattern: "[¥￥]\\s*\\d") }.count
      let promoOffsetCount = rows[i].boxes.filter { matchesRegex($0.text, pattern: "可抵\\s*\\d|立即领取") }.count
      if priceBoxCount >= 3 || promoOffsetCount >= 2 || matchesRegex(rowText, pattern: "淘金币限时领取|猜你喜欢|为你推荐") {
        adFlags[i] = true
      }
    }
    // 若紧邻上方为「淘金币限时领取」等广告头，向下吸收最多 4 行纯广告卡片行（遇到店铺名或订单锚词立刻停止）
    for i in 0..<rows.count where adFlags[i] {
      let rowText = rows[i].boxes.map(\.text).joined(separator: " ")
      if matchesRegex(rowText, pattern: "淘金币限时领取") {
        var j = i + 1
        while j < min(rows.count, i + 6) {
          let t = rows[j].boxes.map(\.text).joined(separator: " ")
          if matchesRegex(t, pattern: "\(orderAnchorPattern)|闪购|共\\d+件|价格明细|订单号|下单时间|收货信息") {
            break
          }
          if rows[j].boxes.count >= 2 || matchesRegex(t, pattern: "^(?:150|币|立即领取|可抵|后失效|[¥￥]\\s*\\d)") {
            adFlags[j] = true
            j += 1
          } else {
            break
          }
        }
      }
    }

    let heights = rows.map(\.maxHeight).sorted()
    let medianHeight = heights.isEmpty ? 0.022 : heights[heights.count / 2]

    var plainLines: [String] = []
    var promptLines: [String] = []
    var emittedAdMarker = false
    let hasAdShelf = adFlags.contains(true)

    for (idx, row) in rows.enumerated() {
      if adFlags[idx] {
        if !emittedAdMarker {
          promptLines.append("[广告推荐货架已略]")
          emittedAdMarker = true
        }
        continue
      }
      emittedAdMarker = false

      let plainRow = row.boxes.map(\.text).joined(separator: " ")
      plainLines.append(plainRow)

      // 构造带字号与宽栏锚点的 AI 提示文本
      var formatted = ""
      for (bIdx, box) in row.boxes.enumerated() {
        if bIdx > 0 {
          let gap = box.minX - row.boxes[bIdx - 1].maxX
          formatted += gap > 0.14 ? " | " : " "
        }
        formatted += box.text
      }
      if row.maxHeight >= medianHeight * 1.45 && row.maxHeight >= 0.026 {
        promptLines.append("[大字] \(formatted)")
      } else {
        promptLines.append(formatted)
      }
    }

    return SpatialOcrResult(
      plainText: plainLines.joined(separator: "\n"),
      spatialPromptText: promptLines.joined(separator: "\n"),
      piiBoxes: piiBoxes,
      hasAdShelf: hasAdShelf
    )
  }

  private func findHorizontalMergeTarget(
    for box: SpatialTextBox,
    in existing: [SpatialTextBox]
  ) -> (index: Int, boxIsRight: Bool)? {
    var bestMatch: (index: Int, boxIsRight: Bool)?
    var bestAbsGap: CGFloat = .greatestFiniteMagnitude
    for i in stride(from: existing.count - 1, through: max(0, existing.count - 10), by: -1) {
      let cand = existing[i]
      let overlapY = min(cand.bottomY, box.bottomY) - max(cand.topY, box.topY)
      let minH = max(0.001, min(cand.height, box.height))
      let sameLine = (overlapY / minH) >= 0.35
        || abs(cand.midY - box.midY) <= max(cand.height, box.height) * 0.45
      guard sameLine else { continue }
      let rightGap = box.minX - cand.maxX
      if rightGap >= -0.015 && rightGap <= 0.045 && abs(rightGap) < bestAbsGap {
        bestAbsGap = abs(rightGap)
        bestMatch = (i, true)
      }
      let leftGap = cand.minX - box.maxX
      if leftGap >= -0.015 && leftGap <= 0.045 && abs(leftGap) < bestAbsGap {
        bestAbsGap = abs(leftGap)
        bestMatch = (i, false)
      }
    }
    return bestMatch
  }

  private func joinHorizontalTokens(left: String, right: String, gap: CGFloat) -> String {
    if right.hasPrefix(".") || right == "元" || left.hasSuffix("¥") || left.hasSuffix("￥") || left.hasSuffix(".") {
      return left + right
    }
    if gap <= 0.010 {
      return left + right
    }
    return "\(left) \(right)"
  }

  private func isStatusBarChrome(_ text: String) -> Bool {
    if matchesRegex(text, pattern: "^\\d{1,2}:\\d{2}$") { return true }
    if matchesRegex(text, pattern: "^\\d{1,3}%?$") { return true }
    if matchesRegex(text, pattern: "(?i)^(?:5G|4G|3G|LTE|Wi-?Fi|中国移动|中国联通|中国电信|无服务)$") { return true }
    return false
  }

  private func shouldRedactPiiBox(text: String, topY: CGFloat) -> Bool {
    if topY < 0.048 { return false }
    if matchesRegex(text, pattern: "(?<!\\d)1[3-9]\\d{9}(?!\\d)") { return true }
    if matchesRegex(text, pattern: "1\\d{2}\\*{3,4}\\d{4}") { return true }
    if matchesRegex(text, pattern: "(?:村\\d+号|路\\d+号|街道.{1,10}号|栋\\d+单元|\\d+室)") { return true }
    if matchesRegex(text, pattern: "(?:可用余额|账户余额|当前余额|活期余额|交易后余额|可用额度|剩余额度)\\s*[:：]?\\s*[¥￥]?\\s*\\d") {
      return true
    }
    return false
  }

  private func expandedNormalizedRect(for box: SpatialTextBox) -> CGRect {
    let padX: CGFloat = 0.008
    let padY: CGFloat = 0.005
    let x = max(0.0, box.minX - padX)
    let y = max(0.0, box.topY - padY)
    let maxX = min(1.0, box.maxX + padX)
    let maxY = min(1.0, box.bottomY + padY)
    return CGRect(x: x, y: y, width: max(0.0, maxX - x), height: max(0.0, maxY - y))
  }

  private func matchesRegex(_ text: String, pattern: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
    return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
}

/// 端侧离线 Vision OCR 兼容门面（底层统一委派至二维版面感知 `SpatialOcrEngine`）。
final class VisionOCRService: Sendable {
  static let shared = VisionOCRService()
  private init() {}

  func recognizeText(from imageData: Data) async throws -> String {
    let (ocr, _) = try await SpatialOcrEngine.shared.recognize(from: imageData)
    return ocr.plainText
  }
}

/// iOS 原生双轨账单解析器：若 Flutter 设置页已配置 AI API，优先调用 AI 解析（带超时保护），
/// 未配置、断网或超时无缝回退本地离线中文规则解析。
final class SwiftPaymentParser: Sendable {
  static let shared = SwiftPaymentParser()
  private init() {}

  private let categoryKeywords: [String: [String]] = [
    "food": [
      "咖啡", "瑞幸", "luckin", "星巴克", "starbucks", "库迪", "cotti",
      "manner", "seesaw", "m stand", "peets", "皮爷", "tims", "挪瓦",
      "幸运咖", "costa", "蓝瓶", "霸王茶姬", "喜茶", "奈雪", "茶颜悦色",
      "蜜雪冰城", "蜜雪", "茶百道", "古茗", "沪上阿姨", "一点点", "coco",
      "都可", "书亦烧仙草", "书亦", "益禾堂", "甜啦啦", "爷爷不泡茶",
      "茉莉奶白", "茶话弄", "乐乐茶", "贡茶", "鹿角巷", "奶茶", "果茶",
      "饮品", "茶饮", "鲜榨", "果汁",
      "麦当劳", "金拱门", "肯德基", "kfc", "汉堡王", "必胜客", "塔斯汀",
      "华莱士", "德克士", "萨莉亚", "达美乐", "棒约翰", "赛百味", "popeyes",
      "百胜餐饮", "百胜", "麦金地", "炸鸡", "汉堡", "披萨", "意面", "牛排",
      "西餐", "简餐", "快餐", "轻食", "沙拉", "wagas", "gaga",
      "海底捞", "呷哺", "凑凑", "巴奴", "小龙坎", "大龙燚", "朱光玉",
      "楠火锅", "珮姐", "怂火锅", "左庭右院", "八合里", "潮汕牛肉",
      "太二", "费大厨", "西贝", "外婆家", "绿茶餐厅", "麻六记", "陶陶居",
      "点都德", "蔡澜", "老乡鸡", "乡村基", "大米先生", "真功夫", "永和大王",
      "吉野家", "味千", "和府捞面", "遇见小面", "陈香贵", "马记永", "张亮",
      "杨国福", "袁记云饺", "吉祥馄饨", "沙县", "兰州拉面", "南城香",
      "老娘舅", "米村拌饭", "半天妖", "烤匠", "探鱼", "蛙来哒", "木屋烧烤",
      "丰茂烤串", "很久以前", "西塔老太太",
      "绝味", "周黑鸭", "煌上煌", "紫燕百味鸡", "久久丫", "廖记棒棒鸡",
      "良品铺子", "三只松鼠", "来伊份", "零食很忙", "赵一鸣", "好想来",
      "零食有鸣", "好利来", "鲍师傅", "泸溪河", "巴黎贝甜", "85度c",
      "面包新语", "味多美", "罗森", "全家", "familymart", "7-11", "711",
      "便利蜂", "美宜佳", "天福", "红旗连锁", "十足", "今日便利", "便利店",
      "盒马", "叮咚买菜", "朴朴", "小象超市", "美团买菜", "七鲜", "钱大妈",
      "百果园", "鲜丰水果", "切果now", "生鲜", "水果", "蔬菜", "菜市场",
      "农贸", "肉铺", "外卖", "美团外卖", "饿了么", "拉扎斯", "闪购",
      "餐饮", "餐厅", "饭店", "食堂", "酒楼", "酒家", "菜馆", "小馆",
      "私房菜", "茶餐厅", "大排档", "排挡", "夜市", "美食", "早餐", "午餐",
      "晚餐", "早饭", "午饭", "晚饭", "夜宵", "宵夜", "吃饭", "聚餐",
      "干饭", "包子", "豆浆", "油条", "煎饼", "饺子", "水饺", "米线",
      "馄饨", "云吞", "面馆", "面条", "粉面", "肠粉", "螺蛳粉", "酸辣粉",
      "过桥米线", "煲仔饭", "盖浇饭", "黄焖鸡", "猪脚饭", "烤肉", "烧烤",
      "火锅", "冒菜", "麻辣烫", "麻辣香锅", "串串", "卤味", "烤鱼",
      "小龙虾", "寿司", "日料", "韩料", "烤鸭", "川菜", "湘菜", "粤菜",
      "东北菜", "本帮菜", "早茶", "甜品", "糖水", "满记", "鲜芋仙",
      "冰淇淋", "雪糕", "dq", "哈根达斯", "面包", "蛋糕", "烘焙", "甜点",
      "零食", "饮料", "矿泉水", "酸奶", "牛奶", "茶叶", "茶楼", "茶室",
    ],
    "transport": [
      "滴滴", "小桔科技", "花小猪", "高德打车", "曹操出行", "t3出行",
      "享道出行", "如祺出行", "首汽约车", "神州专车", "嘀嗒出行",
      "哈啰顺风车", "美团打车", "打车", "网约车", "快车", "专车", "顺风车",
      "出租车", "的士", "代驾", "e代驾",
      "地铁", "轨道交通", "轻轨", "公交", "巴士", "乘车码", "公共交通卡",
      "交通一卡通", "一卡通", "深圳通", "羊城通", "岭南通", "长安通",
      "天府通", "沪通卡", "上海交通卡", "北京一卡通", "京津冀互联互通",
      "杭州通", "金陵通", "武汉通", "通卡联城", "琴岛通", "甬城通",
      "轮渡", "渡轮", "磁悬浮", "机场快线", "大巴", "客运",
      "12306", "中铁网络", "铁路", "高铁", "动车", "火车", "铁道", "智行火车票",
      "机票", "航空", "机场", "航旅纵横", "飞猪机票", "携程机票",
      "中国国航", "东方航空", "南方航空", "海南航空", "厦门航空", "四川航空",
      "深圳航空", "春秋航空", "吉祥航空", "山东航空", "国泰航空", "值机",
      "加油", "中石化", "中石油", "中国石化", "中国石油", "中海油", "壳牌",
      "道达尔", "团油", "小桔加油", "能链", "加油站", "油费", "汽油", "柴油",
      "充电桩", "特来电", "星星充电", "国家电网充电", "小鹏超充", "蔚来换电",
      "蔚来能源", "特斯拉超充", "理想超充", "开迈斯", "云快充", "快电",
      "停车", "停简单", "捷停车", "etcp", "pp停车", "蜜蜂停车", "智慧停车",
      "停车场", "停车费", "泊车", "etc", "高速", "高速公路", "过路费",
      "路桥费", "粤通卡", "苏通卡", "鲁通卡",
      "哈啰", "青桔", "美团单车", "共享单车", "助力车", "电单车", "租车",
      "一嗨租车", "神州租车", "联动云", "洗车", "保养", "途虎养车",
      "天猫养车", "京东养车", "4s店", "修车", "车险", "交强险", "违章",
    ],
    "shopping": [
      "淘宝", "天猫", "京东", "京东世纪", "拼多多", "寻梦信息", "唯品会",
      "得物", "小红书", "抖音商城", "快手小店", "苏宁易购", "苏宁",
      "网易严选", "小米有品", "亚马逊", "amazon", "闲鱼", "转转", "考拉海购",
      "apple store", "苹果电子产品", "苹果直营", "华为商城", "华为体验店",
      "小米之家", "荣耀", "oppo", "vivo", "一加", "大疆", "dji", "索尼",
      "sony", "戴森", "dyson", "海尔", "美的", "格力", "联想", "戴尔",
      "罗技", "绿联", "安克", "anker", "品胜", "倍思",
      "山姆", "costco", "开市客", "胖东来", "沃尔玛", "永辉", "大润发",
      "华润万家", "麦德龙", "物美", "世纪联华", "联华超市", "卜蜂莲花",
      "奥乐齐", "aldi", "天虹", "万象城", "万达广场", "银泰", "百盛",
      "屈臣氏", "丝芙兰", "sephora", "调色师", "kkv", "名创优品", "miniso",
      "无印良品", "muji", "宜家", "ikea", "迪卡侬", "decathlon", "泡泡玛特",
      "三福", "杂物社", "九木杂物社",
      "优衣库", "uniqlo", "zara", "h&m", "ur", "gu", "cos", "波司登",
      "海澜之家", "太平鸟", "蕉内", "蕉下", "耐克", "nike", "阿迪达斯",
      "adidas", "李宁", "安踏", "斐乐", "fila", "lululemon", "始祖鸟",
      "萨洛蒙", "new balance", "斯凯奇", "匡威", "vans", "迪奥", "香奈儿",
      "兰蔻", "雅诗兰黛", "欧莱雅", "资生堂", "珀莱雅",
      "超市", "百货", "小百货", "商贸", "购物", "商城", "旗舰店", "专卖店",
      "官方店", "首府店", "杂货", "服饰", "服装", "男装", "女装", "内衣",
      "鞋帽", "男鞋", "女鞋", "运动鞋", "箱包", "饰品", "手表", "首饰",
      "美妆", "护肤", "化妆品", "口红", "香水", "日用", "日化", "洗护",
      "纸巾", "洗衣液", "数码", "配件", "手机壳", "充电宝", "耳机", "键盘",
      "鼠标", "家电", "小家电", "家居", "家纺", "床品", "厨具", "收纳",
      "建材", "五金", "补墙膏", "母婴", "奶粉", "尿不湿", "玩具", "宠物",
      "猫砂", "猫粮", "狗粮", "宠物医院", "宠物店",
    ],
    "housing": [
      "房租", "租金", "交租", "链家", "贝壳", "自如", "泊寓", "冠寓",
      "魔方公寓", "微领地", "乐乎公寓", "公寓", "物业", "物业费", "管理费",
      "万科物业", "碧桂园服务", "绿城服务", "保利物业", "龙湖物业", "中海物业",
      "房贷", "按揭", "公积金", "装修", "家装",
      "水费", "自来水", "水务", "电费", "水电", "水电费", "智慧水电", "水电管家",
      "水表", "电表", "表具", "充值表具", "燃气表", "国家电网", "国网", "南方电网",
      "南网", "燃气", "天然气", "煤气", "港华燃气", "新奥燃气", "华润燃气",
      "供暖", "暖气", "热力", "垃圾费", "卫生费", "生活缴费", "物业缴费",
      "宽带", "光纤", "话费", "手机充值", "流量包", "中国移动", "中国联通",
      "中国电信", "中国广电", "充值中心", "话费充值", "漫游",
      "家政", "保洁", "阿姨帮", "天鹅到家", "58到家", "干洗", "洗衣",
      "福奈特", "丰巢", "菜鸟裹裹", "菜鸟驿站", "菜鸟", "顺丰", "京东快递",
      "中通", "圆通", "韵达", "申通", "极兔", "ems", "邮政快递", "德邦",
      "跨越速运", "寄件", "快递", "快递费", "运费", "维修", "开锁", "换锁",
      "通下水道", "家电清洗",
    ],
    "entertainment": [
      "电影", "影城", "影院", "万达影城", "cgv", "ume", "英皇电影", "博纳",
      "猫眼", "淘票票", "大麦", "摩天轮", "演出", "演唱会", "音乐节", "话剧",
      "脱口秀", "展览", "音乐会", "网易云", "qq音乐", "酷狗", "酷我",
      "apple music", "spotify", "腾讯视频", "爱奇艺", "优酷", "芒果tv",
      "哔哩哔哩", "b站", "大会员", "喜马拉雅", "得到听书", "抖音币", "抖币",
      "直播打赏",
      "steam", "epic", "nintendo", "任天堂", "switch", "playstation", "psn",
      "xbox", "腾讯游戏", "网易游戏", "米哈游", "mihoyo", "王者荣耀",
      "和平精英", "原神", "星穹铁道", "崩坏", "英雄联盟", "黑神话", "游戏",
      "点券", "充值点卡", "网吧", "网咖", "电竞",
      "ktv", "纯k", "魅ktv", "剧本杀", "密室", "桌游", "台球", "保龄球",
      "电玩", "抓娃娃", "麻将", "棋牌", "茶馆", "健身", "乐刻", "超级猩猩",
      "keep", "威尔仕", "一兆韦德", "健身房", "私教", "游泳", "羽毛球",
      "篮球", "网球", "乒乓球", "滑雪", "潜水", "攀岩", "瑜伽", "普拉提",
      "洗浴", "汤泉", "温泉", "足疗", "按摩", "spa", "采耳", "理发", "美发",
      "美甲", "美睫", "造型", "酒吧", "livehouse", "清吧", "精酿",
      "旅游", "旅行", "旅行社", "景区", "门票", "乐园", "迪士尼", "环球影城",
      "长隆", "方特", "欢乐谷", "海洋世界", "动物园", "植物园", "博物馆",
      "酒店", "宾馆", "民宿", "客栈", "度假村", "华住", "汉庭", "全季",
      "桔子酒店", "亚朵", "如家", "锦江", "维也纳酒店", "希尔顿", "万豪",
      "洲际", "凯悦", "香格里拉", "携程", "去哪儿", "同程", "马蜂窝",
      "途家", "爱彼迎", "airbnb", "美团酒店", "飞猪酒店", "露营", "营地",
    ],
    "medical": [
      "医院", "人民医院", "中医院", "妇幼保健", "协和", "华西", "湘雅",
      "瑞金", "中山医院", "仁济", "同济", "门诊", "急诊", "住院", "诊所",
      "社康", "卫生院", "卫生室", "社区医院", "药房", "药店", "大药房",
      "益丰", "老百姓大药房", "大参林", "一心堂", "海王星辰", "国大药房",
      "同仁堂", "健之佳", "叮当快药", "美团买药", "阿里健康", "京东健康",
      "体检", "美年大健康", "爱康国宾", "慈铭", "瑞慈", "挂号", "诊疗",
      "检验", "化验", "拍片", "ct", "核磁", "口腔", "牙科", "洗牙", "正畸",
      "种植牙", "瑞尔齿科", "拜博", "眼科", "爱尔眼科", "配镜", "眼镜",
      "博士眼镜", "宝岛眼镜", "jins", "医保", "保健", "疫苗", "核酸",
      "理疗", "中医", "推拿", "针灸", "拔罐", "正骨", "医药", "购药",
      "医疗", "挂号费", "诊疗费", "药费", "保险", "医疗险", "重疾险",
    ],
    "education": [
      "书店", "新华书店", "西西弗", "言几又", "方所", "钟书阁", "图书",
      "当当", "京东图书", "微信读书", "得到", "极客时间", "知乎盐选",
      "慕课", "coursera", "udemy", "新东方", "学而思", "粉笔", "中公",
      "华图", "驾校", "驾考", "课程", "网课", "培训", "学费", "补习",
      "考试", "报名费", "雅思", "托福", "考研", "考公", "教辅", "资料",
      "文具", "晨光", "得力", "打印", "复印", "图文", "快印", "扫描全能王",
      "知网", "论文", "查重",
      "chatgpt", "openai", "claude", "anthropic", "cursor", "copilot",
      "github", "jetbrains", "notion", "figma", "linear", "obsidian",
      "slack", "zoom", "tencent meeting", "腾讯会议", "飞书", "钉钉",
      "wps", "office", "microsoft 365", "adobe", "icloud", "google one",
      "dropbox", "百度网盘", "阿里云盘", "夸克网盘", "115网盘", "印象笔记",
      "阿里云", "腾讯云", "华为云", "aws", "cloudflare", "vercel", "域名",
      "服务器", "云服务", "软件订阅", "办公", "印章", "刻章",
    ],
    "social": [
      "红包", "微信红包", "支付宝红包", "转账", "微信转账", "支付宝转账",
      "群收款", "aa", "礼金", "份子钱", "随礼", "压岁钱", "孝敬", "孝心",
      "送礼", "礼物", "礼品", "伴手礼", "鲜花", "花店", "花束", "花点时间",
      "野兽派", "roseonly", "请客", "代付", "亲属卡", "亲情卡", "发给",
      "赞赏", "打赏", "公益", "捐款", "水滴筹", "腾讯公益", "慈善",
    ],
    "salary": [
      "工资", "薪资", "薪酬", "发薪", "代发工资", "月薪", "底薪", "绩效",
      "奖金", "年终奖", "提成", "补贴", "津贴", "餐补", "房补", "交通补贴",
      "高温补贴", "报销", "差旅报销", "费用报销", "劳务费", "稿费", "兼职",
      "外包结算", "分红", "股息", "工资收入",
    ],
    "refund": [
      "退款", "退回", "原路退回", "售后退款", "极速退款", "部分退款",
      "全额退款", "退款成功", "退款到账", "收款", "已收款", "已收钱",
      "收款到账", "收款成功", "二维码收款", "收钱码", "经营收款",
      "微信收款助手", "收账", "转入", "汇入", "转账收款", "红包领取",
      "已存入零钱", "返现", "返利", "理赔", "保险赔付", "医保报销",
      "政府补贴", "消费券返现", "国补", "以旧换新", "闲鱼收款", "卖货收款",
      "押金退还", "退押金", "退票", "利息", "理财收益", "基金收益",
      "余额宝收益", "零钱通收益", "红包",
    ],
  ]

  private let noiseAmountContexts = [
    "余额", "可用额度", "剩余额度", "尾号", "卡号", "优惠", "共减", "总优惠", "已优惠",
    "立减", "满减", "省了", "已省", "红包抵扣", "红包/抵用券", "抵用券", "代金券",
    "积分", "返现", "评价得", "原价", "打包费", "配送费", "运费", "成长值", "京豆", "淘金币",
    "可抵", "抵扣", "券后", "预估", "总预估", "最高抵", "无门槛", "送您", "优惠券", "话费券",
    "小计", "商品总价", "笔共",
  ]

  private let merchantNoisePhrases = [
    "微信支付", "微信支付凭证", "支付成功", "付款成功", "交易成功", "已完成",
    "支付金额", "付款金额", "实付金额", "实付款", "应付金额", "订单金额", "交易金额",
    "消费金额", "收款金额", "总实付", "总预估", "预估费用", "实际费用", "一口价",
    "费用说明", "费用明细", "账单信息", "行程信息", "行程已结束", "行程费用无异常", "车费卫士",
    "服务内容", "服务单号", "计入按时支付记录", "先乘车后付款", "管理扣费服务",
    "查看商家订单", "查看计价规则", "在此商户的服务记录", "开始时间", "结束时间",
    "安心权益", "食无忧", "去申请", "查看全部", "未添加开票信息", "收货信息", "尽快送达",
    "已收齐", "活动收款", "收款中", "呼叫返程", "开发票", "联系客服", "发红包",
    "收下", "匿名", "很糟糕", "一般般", "太赞了",
    "已支付", "已签收", "已消费", "订单已送达", "包裹已送达", "本单已提前", "您的订单已签收", "卖家已发货",
    "完成", "查看详情", "查看账单", "付款方式", "支付方式", "商品说明", "商品费用", "商品总价", "商品快照", "价格明细",
    "订单详情", "订单信息", "预订信息", "退款规则", "到店须知", "服务保障", "专属权益", "购后小助手", "全部订单",
    "收款方", "商户名称", "商家", "全部账单", "账单详情",
    "交易详情", "交易服务", "主页", "留言", "转账单号", "发起群收款", "本服务由财付通提供", "对订单有疑问",
    "当前状态", "商品", "商户全称", "收款方全称", "收单机构",
    "支付时间", "付款时间", "交易时间", "消费时间", "扣款时间", "创建时间",
    "下单时间", "送达时间", "转账时间", "收款时间", "退款时间", "交易单号", "商户单号",
    "订单号", "订单编号", "交易快照", "配送方式", "配送骑士", "收货地址", "包裹详细位置", "发票",
    "账单分类", "账单服务", "账单管理", "对此订单有疑问",
    "已全额退款", "已部分退款", "已退款", "对方已收钱", "对方已收款", "已收款", "已被接收", "已接收",
    "转账", "微信红包", "红包", "可按住 转文字", "按住 说话", "通话时长",
    "已存入零钱", "收款到账", "收款成功", "微信收款助手", "二维码收款", "收钱码收款", "交易关闭",
    "标签和备注", "收款方备注", "转账说明", "查看往来记录",
    "返回商家", "联系商家", "申请售后", "申请退款", "申请开票", "确认收货", "查看物流",
    "再买一单", "再来一单", "再次购买", "再次预订", "再次拼单", "闲鱼转卖", "加入购物车", "加购物车",
    "分享商品", "送朋友", "卖了换钱", "打赏骑手", "进店", "进店逛逛", "查看代收照",
    "免费上门退换", "7天无理由退货", "7天无理由退换", "15天价保", "先用后付", "安心闪购", "号码保护",
    "更多信息", "全部订单信息", "实付", "实际付款", "实付价", "合计", "总价",
    "打包费", "配送费", "返代金券", "店铺优惠", "平台优惠", "折扣商品", "满减活动", "红包/抵用券",
    "优惠", "立减", "零钱", "零钱通", "花呗", "余额宝",
    "支付宝", "亲情卡", "微信", "5G", "4G",
    "轻点背面", "轻点两下", "轻点三下", "快捷指令", "辅助触控", "屏幕录制", "正在录屏",
    "正在运行", "运行中", "自动化", "海先生记账本", "海先生截屏记账", "海先生记账",
    "截屏识别记账", "通知识别记账", "剪贴板识别记账", "快速记一笔", "一句话记账",
    "HaiLedger", "SnapLedger", "Back Tap", "Shortcuts",
  ]

  private let strongTimeLabels = [
    "支付时间", "付款时间", "交易时间", "消费时间", "扣款时间", "转账时间",
    "收款时间", "退款时间", "入账时间", "成交时间", "记账时间", "账单时间",
    "交易日期", "消费日期", "支付日期", "付款日期", "结束时间",
  ]

  private let mediumTimeLabels = [
    "创建时间", "下单时间", "发起时间", "提交时间", "订单时间", "时间", "日期",
  ]

  private let noiseTimeLabels = [
    "有效期", "到期", "还款日", "账单日", "截止", "预计", "送达", "发货",
    "收货", "签收", "出票", "入住", "离店", "出发", "到达", "起飞", "降落",
    "乘车时间", "发车时间", "上映", "开场", "预约", "保质期", "生产日期",
    "生日", "出生", "前完好可享", "完好可享", "营业中", "营业时间", "自动确认收货", "价保", "距您",
  ]

  private static let plainFallbackDefaultsKey = "hai_ledger_ai_plain_fallback_keys"
  private static let visionUnsupportedDefaultsKey = "hai_ledger_ai_vision_unsupported_keys"

  func hasPaymentContext(_ text: String) -> Bool {
    firstMatch(
      in: text,
      pattern: "¥|￥|元|人民币|RMB|CNY|支付|付款|收款|扣款|实付|消费|账单|转账|红包|退款|订单|交易|银行|花呗|零钱|月付|白条|Apple\\s*Pay"
    ) != nil
  }

  private func isPlainFallbackCached(_ key: String) -> Bool {
    let saved = UserDefaults.standard.stringArray(forKey: Self.plainFallbackDefaultsKey) ?? []
    return saved.contains(key)
  }

  private func cachePlainFallbackKey(_ key: String) {
    var saved = UserDefaults.standard.stringArray(forKey: Self.plainFallbackDefaultsKey) ?? []
    if !saved.contains(key) {
      saved.append(key)
      if saved.count > 20 {
        saved = Array(saved.suffix(20))
      }
      UserDefaults.standard.set(saved, forKey: Self.plainFallbackDefaultsKey)
    }
  }

  private func isVisionUnsupportedCached(_ key: String) -> Bool {
    let saved = UserDefaults.standard.stringArray(forKey: Self.visionUnsupportedDefaultsKey) ?? []
    return saved.contains(key)
  }

  private func cacheVisionUnsupportedKey(_ key: String) {
    var saved = UserDefaults.standard.stringArray(forKey: Self.visionUnsupportedDefaultsKey) ?? []
    if !saved.contains(key) {
      saved.append(key)
      if saved.count > 20 {
        saved = Array(saved.suffix(20))
      }
      UserDefaults.standard.set(saved, forKey: Self.visionUnsupportedDefaultsKey)
    }
  }

  private func isLegacyStrictVisionModel(_ model: String) -> Bool {
    let m = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return m.contains("glm-4v")
      || m.contains("qwen2.5-vl")
      || m.contains("qwen-vl-plus")
      || m.contains("qwen-vl-max")
      || m.contains("qwen-vl-ocr")
  }

  private func looksLikeVisionUnsupportedError(statusCode: Int, errorReason: String?) -> Bool {
    if statusCode == 415 { return true }
    guard statusCode == 400 || statusCode == 422 else { return false }
    let detail = (errorReason ?? "").lowercased()
    return detail.contains("image_url")
      || detail.contains("image")
      || detail.contains("vision")
      || detail.contains("multimodal")
      || detail.contains("unsupported content")
      || detail.contains("expected a string")
      || detail.contains("does not support")
      || detail.contains("不支持图片")
      || detail.contains("不支持视觉")
      || detail.contains("多模态")
  }

  func parse(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO] = LedgerStoreBridge.defaultPaymentMethods,
    aiConfig: AiParserConfigDTO,
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    forceAi: Bool = false,
    spatialPromptText: String? = nil,
    visionJpegData: Data? = nil,
    hotfix: ParserHotfixDTO = ParserHotfixDTO(),
    trace: DiagnosticRunTrace? = nil,
    onStage: (@Sendable (SwiftAiParseStage) async -> Void)? = nil
  ) async -> SwiftParsedPayment {
    let fallback = applyHotfix(
      parseLocally(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: aiConfig.preferAccountPaymentMethod
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: rawText
    )

    let hasImage = !(visionJpegData?.isEmpty ?? true)
    guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasImage else {
      return fallback
    }

    if !forceAi {
      let autoCapable = aiConfig.isAutoReady || (aiConfig.isVisionReady && aiConfig.effectiveAutoUseAi && hasImage)
      guard autoCapable,
            !isOwnAppScreen(rawText),
            !isNonTransactionMessage(rawText),
            !matchesExtraNonTransactionKeywords(rawText, hotfix: hotfix),
            !isUnconfirmedChatTransferOnly(rawText),
            !isUnpaidGroupSplitOnly(rawText) else {
        return fallback
      }
      if !hasImage && isGenericMerchantlessNotification(rawText) {
        return fallback
      }
      if fallback.amount == nil && !hasPaymentContext(rawText) && !hasImage {
        return fallback
      }
      if shouldSkipAiForFastTrack(
        rawText: rawText,
        fallback: fallback,
        config: aiConfig,
        merchantRules: merchantRules
      ) {
        return fallback
      }
    } else {
      guard aiConfig.hasCredentials || aiConfig.hasVisionCredentials else {
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: "未配置 AI 凭据",
            detail: "请先在「AI 识文灵犀」填写 Base URL 与 API Key",
            isCompleted: true,
            isFallback: true
          )
        )
        return SwiftParsedPayment(
          amount: fallback.amount,
          type: fallback.type,
          merchant: fallback.merchant,
          paymentMethod: fallback.paymentMethod,
          suggestedCategoryId: fallback.suggestedCategoryId,
          transactionTime: fallback.transactionTime,
          note: fallback.note,
          usedAi: false,
          diagnostic: "未配置 AI Base URL 或 API Key"
        )
      }
    }

    let effectiveConfig: AiParserConfigDTO
    if forceAi {
      effectiveConfig = AiParserConfigDTO(
        enabled: true,
        baseUrl: aiConfig.baseUrl,
        apiKey: aiConfig.apiKey,
        model: aiConfig.model,
        timeoutSeconds: max(aiConfig.timeoutSeconds, 15),
        monthlyBudget: aiConfig.monthlyBudget,
        offsetRefundFromExpense: aiConfig.offsetRefundFromExpense,
        autoUseAi: true,
        aiFastTrack: false,
        autoConfirmMerchantThreshold: aiConfig.autoConfirmMerchantThreshold,
        paymentAccountPreference: aiConfig.paymentAccountPreference,
        contextWindowTokens: aiConfig.contextWindowTokens,
        useVisionForScreenshot: aiConfig.useVisionForScreenshot,
        visionBaseUrl: aiConfig.visionBaseUrl,
        visionApiKey: aiConfig.visionApiKey,
        visionModel: aiConfig.visionModel
      )
    } else {
      effectiveConfig = aiConfig
    }

    let autoBudget = min(12.0, max(Double(aiConfig.timeoutSeconds) + 3.0, 6.0))
    let totalDeadline = Date().addingTimeInterval(forceAi ? 20.0 : autoBudget)
    let aiOutcome = await parseWithAi(
      rawText: rawText,
      spatialPromptText: spatialPromptText,
      visionJpegData: visionJpegData,
      sourceAppHint: sourceAppHint,
      categories: categories,
      paymentMethods: paymentMethods,
      config: effectiveConfig,
      referenceNow: referenceNow,
      fallback: fallback,
      merchantRules: merchantRules,
      preferAiCategory: forceAi,
      hotfix: hotfix,
      deadline: totalDeadline,
      trace: trace,
      onStage: onStage
    )
    if let aiResult = aiOutcome.result {
      return aiResult
    }

    let errReason = aiOutcome.errorReason ?? "AI 暂未返回"
    return SwiftParsedPayment(
      amount: fallback.amount,
      type: fallback.type,
      merchant: fallback.merchant,
      paymentMethod: fallback.paymentMethod,
      suggestedCategoryId: fallback.suggestedCategoryId,
      transactionTime: fallback.transactionTime,
      note: fallback.note,
      usedAi: false,
      diagnostic: errReason
    )
  }

  /// 统一截屏多笔识别协议（支持 0 笔 / 单笔 / 多笔）：
  /// - 具备视觉能力且开启 `hotfix.effectivePreferVlmMultiItem` 时，直接通过统一 `{"items":[...],"reason":"..."}` 协议一次识别整屏所有已完成交易；
  /// - 视觉模式开启时不让纯文本 OCR 待支付启发式提前拦截 VLM，避免浅色已付气泡漏识；
  /// - 开启极速快车道时，高置信度单笔与明确多笔列表仍保持 0ms 离线秒识。
  func parseScreenshotItems(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO] = LedgerStoreBridge.defaultPaymentMethods,
    aiConfig: AiParserConfigDTO,
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    forceAi: Bool = false,
    spatialPromptText: String? = nil,
    visionJpegData: Data? = nil,
    hotfix: ParserHotfixDTO = ParserHotfixDTO(),
    trace: DiagnosticRunTrace? = nil,
    onStage: (@Sendable (SwiftAiParseStage) async -> Void)? = nil
  ) async -> SwiftScreenshotParseResult {
    if isOwnAppScreen(rawText) {
      return SwiftScreenshotParseResult(
        items: [],
        usedAi: false,
        diagnostic: "本应用界面，已跳过",
        emptyReason: "检测到当前截屏是「海先生记账本」自身页面，已跳过以免重复记录。"
      )
    }
    if !forceAi && (isNonTransactionMessage(rawText) || matchesExtraNonTransactionKeywords(rawText, hotfix: hotfix)) {
      return SwiftScreenshotParseResult(
        items: [],
        usedAi: false,
        diagnostic: "非交易页面，已跳过",
        emptyReason: "截屏未发现可入账交易（系统设置/验证码/非账单界面），已跳过记账。"
      )
    }

    let localBatch = parseBillListLocally(
      rawText: rawText,
      sourceAppHint: sourceAppHint,
      categories: categories,
      referenceNow: referenceNow,
      merchantRules: merchantRules,
      preferAccountPaymentMethod: aiConfig.preferAccountPaymentMethod
    ).map {
      applyHotfix($0, hotfix: hotfix, categories: categories)
    }

    let localSingle = applyHotfix(
      parseLocally(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: aiConfig.preferAccountPaymentMethod
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: rawText
    )

    func buildLocalFallback(_ diagnostic: String) -> SwiftScreenshotParseResult {
      if localBatch.count >= 2 {
        return SwiftScreenshotParseResult(items: localBatch, usedAi: false, diagnostic: diagnostic)
      }
      if let amt = localSingle.amount, amt > 0 {
        return SwiftScreenshotParseResult(items: [localSingle], usedAi: false, diagnostic: diagnostic)
      }
      var emptyReason: String? = nil
      if isUnpaidGroupSplitOnly(rawText) {
        emptyReason = "检测到微信群收款待支付/发起占位（尚未付款），已跳过记账。"
      } else if isUnconfirmedChatTransferOnly(rawText) {
        emptyReason = "检测到聊天转账尚未确认收款（请收款/已被接收/已退还），已跳过记账。"
      }
      return SwiftScreenshotParseResult(
        items: [],
        usedAi: false,
        diagnostic: diagnostic,
        emptyReason: emptyReason
      )
    }

    let hasImage = !(visionJpegData?.isEmpty ?? true)
    guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasImage else {
      return buildLocalFallback("无文本且无图片")
    }

    let visionUrl = resolveChatCompletionsUrl(baseUrl: aiConfig.effectiveVisionBaseUrl)
    let visionCacheKey = "\(aiConfig.effectiveVisionBaseUrl)|\(aiConfig.effectiveVisionModel.lowercased())"
    let canAttemptVision = hasImage
      && aiConfig.effectiveUseVisionForScreenshot
      && aiConfig.hasVisionCredentials
      && visionUrl != nil
      && !isVisionUnsupportedCached(visionCacheKey)
    let autoCapable = aiConfig.isAutoReady || (canAttemptVision && aiConfig.effectiveAutoUseAi)

    if !forceAi {
      if !autoCapable {
        return buildLocalFallback(
          aiConfig.isReady && !aiConfig.effectiveAutoUseAi
            ? "本地规则秒识（已关闭自动 AI）"
            : "离线规则识别"
        )
      }
      // 仅在非视觉模式下才用纯文本未确认/待支付启发式短路，避免 OCR 漏读浅色已付气泡时拦截 VLM
      if !canAttemptVision && (isUnconfirmedChatTransferOnly(rawText) || isUnpaidGroupSplitOnly(rawText)) {
        return buildLocalFallback("未确认/待支付页面，已跳过")
      }
      if !hasImage && isGenericMerchantlessNotification(rawText) {
        return buildLocalFallback("通知短句本地秒识")
      }
      if localBatch.isEmpty && localSingle.amount == nil && !hasPaymentContext(rawText) && !hasImage {
        return buildLocalFallback("无交易上下文")
      }
      if aiConfig.effectiveAiFastTrack {
        if localBatch.count >= 2 {
          return SwiftScreenshotParseResult(
            items: localBatch,
            usedAi: false,
            diagnostic: "本地极速快车道命中（多笔）"
          )
        }
        if localBatch.isEmpty && shouldSkipAiForFastTrack(
          rawText: rawText,
          fallback: localSingle,
          config: aiConfig,
          merchantRules: merchantRules
        ) {
          return SwiftScreenshotParseResult(
            items: [localSingle],
            usedAi: false,
            diagnostic: "本地极速快车道命中（已免等 AI）"
          )
        }
      }
    } else {
      guard aiConfig.hasCredentials || aiConfig.hasVisionCredentials else {
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: "未配置 AI 凭据",
            detail: "请先在「AI 识文灵犀」填写 Base URL 与 API Key",
            isCompleted: true,
            isFallback: true
          )
        )
        return buildLocalFallback("未配置 AI Base URL 或 API Key")
      }
    }

    if !hotfix.effectivePreferVlmMultiItem {
      if !forceAi && localBatch.count >= 2 {
        return SwiftScreenshotParseResult(
          items: localBatch,
          usedAi: false,
          diagnostic: "本地账单列表识别（已关闭 VLM 多笔协议）"
        )
      }
      let single = await parse(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        forceAi: forceAi,
        spatialPromptText: spatialPromptText,
        visionJpegData: visionJpegData,
        hotfix: hotfix,
        trace: trace,
        onStage: onStage
      )
      return SwiftScreenshotParseResult(
        items: (single.amount ?? 0) > 0 ? [single] : [],
        usedAi: single.usedAi,
        usedVision: single.diagnostic.contains("视觉"),
        diagnostic: single.diagnostic
      )
    }

    let effectiveConfig: AiParserConfigDTO
    if forceAi {
      effectiveConfig = AiParserConfigDTO(
        enabled: true,
        baseUrl: aiConfig.baseUrl,
        apiKey: aiConfig.apiKey,
        model: aiConfig.model,
        timeoutSeconds: max(aiConfig.timeoutSeconds, 15),
        monthlyBudget: aiConfig.monthlyBudget,
        offsetRefundFromExpense: aiConfig.offsetRefundFromExpense,
        autoUseAi: true,
        aiFastTrack: false,
        autoConfirmMerchantThreshold: aiConfig.autoConfirmMerchantThreshold,
        paymentAccountPreference: aiConfig.paymentAccountPreference,
        contextWindowTokens: aiConfig.contextWindowTokens,
        useVisionForScreenshot: aiConfig.useVisionForScreenshot,
        visionBaseUrl: aiConfig.visionBaseUrl,
        visionApiKey: aiConfig.visionApiKey,
        visionModel: aiConfig.visionModel
      )
    } else {
      effectiveConfig = aiConfig
    }

    let autoBudget = min(12.0, max(Double(aiConfig.timeoutSeconds) + 3.0, 6.0))
    let totalDeadline = Date().addingTimeInterval(forceAi ? 20.0 : autoBudget)
    let aiOutcome = await parseScreenshotWithAi(
      rawText: rawText,
      spatialPromptText: spatialPromptText,
      visionJpegData: visionJpegData,
      sourceAppHint: sourceAppHint,
      categories: categories,
      paymentMethods: paymentMethods,
      config: effectiveConfig,
      referenceNow: referenceNow,
      localSingle: localSingle,
      merchantRules: merchantRules,
      preferAiCategory: forceAi,
      hotfix: hotfix,
      deadline: totalDeadline,
      trace: trace,
      onStage: onStage
    )
    if let aiResult = aiOutcome.result {
      return aiResult
    }
    return buildLocalFallback(aiOutcome.errorReason ?? "AI 暂未返回，已保留本地解析")
  }

  /// 解析微信/支付宝「账单列表」整屏截图 OCR 文本（一次识别 >= 2 笔历史流水）。
  /// 当 `includeBankSmsThread` 为 true 时，也会将银行短信对话流中的多条历史动账短信逐条拆出。
  func parseBillListLocally(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    preferAccountPaymentMethod: Bool = true,
    includeBankSmsThread: Bool = false
  ) -> [SwiftParsedPayment] {
    if isOwnAppScreen(rawText) { return [] }
    let normalized = sanitizeOcrText(rawText)
    if normalized.isEmpty { return [] }

    // 优先识别微信群聊中的多笔「群收款」已支付气泡，以及微信/QQ/支付宝单聊或群聊中的多笔「已收款」气泡
    let chatGroupSplits = extractChatGroupSplitPayments(
      rawText: normalized,
      categories: categories,
      referenceNow: referenceNow,
      merchantRules: merchantRules
    )
    if isChatTransferScreen(normalized) {
      let chatReceives = extractConfirmedChatReceives(
        rawText: normalized,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod
      )
      let combined = chatReceives + chatGroupSplits
      return combined.count >= 2 ? combined : []
    }
    if chatGroupSplits.count >= 2 {
      return chatGroupSplits
    }

    // 单笔账单详情页 / 外卖电商订单 / 网约车费用页 / 微信群收款页绝不按列表多行拆解
    if firstMatch(
      in: normalized,
      pattern: "交易单号|商户单号|当前状态|收单机构|商户全称|收款方全称|账单详情|订单号|订单编号|服务单号|总实付|实付款|实付金额|车费卫士|行程已结束|费用说明|群收款|已收齐|已收到|先乘车后付款"
    ) != nil {
      return []
    }

    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    if lines.count < 3 { return [] }

    if includeBankSmsThread {
      let smsItems = extractBankSmsTransactions(
        rawText: normalized,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod
      )
      if smsItems.count >= 2 {
        return smsItems
      }
    }

    let cal = gregorianCalendar()
    let nowYear = cal.component(.year, from: referenceNow)
    var anchorNow = referenceNow
    let headerText = lines.prefix(6).joined(separator: " ")
    if let yearStr = firstCapture(in: headerText, pattern: "(20\\d{2})\\s*[年\\-/\\.]\\s*\\d{1,2}\\s*月?"),
       let anchorYear = Int(yearStr), anchorYear < nowYear,
       let endOfYear = buildValidDateTime(year: anchorYear, month: 12, day: 31, hour: 23, minute: 59, second: 0) {
      anchorNow = endOfYear
    }

    let defaultMethod = detectPaymentMethod(
      normalized,
      lines: lines,
      sourceAppHint: sourceAppHint,
      preferAccount: preferAccountPaymentMethod
    )
    let summaryNoisePattern = "^(?:支出|收入|总支出|总收入|月支出|月收入|统计|筛选|全部交易类型|本月)"
    let discountLinePattern = "优惠|立减|满减|红包|抵扣|可抵|淘金币|配送费|打包费|运费|代金券|优惠券|小计|预估"
    let standaloneSignedPattern = "^([+\\-])\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*\\.\\d{2})$"
    let inlineSignedPattern = "^(.{2,28}?)\\s+([+\\-])\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*\\.\\d{2})$"

    var items: [SwiftParsedPayment] = []
    var usedIndices = Set<Int>()

    for i in 0..<lines.count {
      let line = lines[i]
      if firstMatch(in: line, pattern: summaryNoisePattern) != nil { continue }
      if firstMatch(in: line, pattern: discountLinePattern) != nil { continue }
      if line.contains("支出") && line.contains("收入") { continue }

      var sign: String?
      var amount: Double?
      var merchant: String?

      if let inlineMatch = firstMatch(in: line, pattern: inlineSignedPattern),
         let rawMerch = substring(line, range: inlineMatch.range(at: 1)),
         let rawSign = substring(line, range: inlineMatch.range(at: 2)),
         let rawNum = substring(line, range: inlineMatch.range(at: 3)),
         let val = parseNumber(rawNum), isValidAmount(val) {
        let cand = cleanMerchant(rawMerch)
        if isLikelyMerchantLine(cand) {
          sign = rawSign
          amount = val
          merchant = cand
          usedIndices.insert(i)
        }
      } else if let standMatch = firstMatch(in: line, pattern: standaloneSignedPattern),
                let rawSign = substring(line, range: standMatch.range(at: 1)),
                let rawNum = substring(line, range: standMatch.range(at: 2)),
                let val = parseNumber(rawNum), isValidAmount(val) {
        sign = rawSign
        amount = val
        usedIndices.insert(i)
        for back in 1...2 where i - back >= 0 {
          let idx = i - back
          if usedIndices.contains(idx) { break }
          let cand = cleanMerchant(lines[idx])
          if firstMatch(in: cand, pattern: summaryNoisePattern) != nil { continue }
          if isLikelyMerchantLine(cand) && extractTransactionTime(lines: [lines[idx]], now: anchorNow) == nil {
            merchant = cand
            usedIndices.insert(idx)
            break
          }
        }
      }

      guard let finalAmount = amount, let finalSign = sign, let finalMerchant = merchant else {
        continue
      }

      var rowTime: Date?
      for offset in [1, -1, 2, -2] {
        let tIdx = i + offset
        guard tIdx >= 0, tIdx < lines.count, !usedIndices.contains(tIdx) else { continue }
        if firstMatch(in: lines[tIdx], pattern: standaloneSignedPattern) != nil
          || firstMatch(in: lines[tIdx], pattern: inlineSignedPattern) != nil {
          continue
        }
        if let dt = extractTransactionTime(lines: [lines[tIdx]], now: anchorNow) {
          rowTime = dt
          usedIndices.insert(tIdx)
          break
        }
      }

      let type = finalSign == "+" ? "income" : "expense"
      let catId = inferCategoryId(
        merchant: finalMerchant,
        text: finalMerchant,
        type: type,
        categories: categories,
        merchantRules: merchantRules
      )
      items.append(
        SwiftParsedPayment(
          amount: finalAmount,
          type: type,
          merchant: finalMerchant,
          paymentMethod: defaultMethod,
          suggestedCategoryId: catId,
          transactionTime: rowTime,
          note: "",
          usedAi: false
        )
      )
    }

    return items.count >= 2 ? items : []
  }

  /// 支持「一句话记多笔」（用于 Siri 语音/自然语言记账），若为结构化单笔账单则不拆分。
  func parseMultiple(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO] = LedgerStoreBridge.defaultPaymentMethods,
    aiConfig: AiParserConfigDTO,
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:]
  ) async -> [SwiftParsedPayment] {
    let localItems = parseMultipleLocally(
      rawText: rawText,
      sourceAppHint: sourceAppHint,
      categories: categories,
      referenceNow: referenceNow,
      merchantRules: merchantRules
    )

    guard aiConfig.isAutoReady,
          !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !isOwnAppScreen(rawText),
          !isNonTransactionMessage(rawText),
          !isUnconfirmedChatTransferOnly(rawText),
          !isUnpaidGroupSplitOnly(rawText) else {
      return localItems
    }

    if aiConfig.effectiveAiFastTrack,
       (isChatTransferScreen(rawText) || !extractChatGroupSplitPayments(rawText: rawText, categories: categories, referenceNow: referenceNow, merchantRules: merchantRules).isEmpty),
       !localItems.isEmpty,
       localItems.allSatisfy({ ($0.amount ?? 0) > 0 }) {
      return localItems
    }

    let numberCount = allMatches(in: rawText, pattern: "\\d+(?:\\.\\d{1,2})?").count
    let shouldUseMultiAi = !isStructuredReceiptOrSms(rawText) && (localItems.count >= 2 || numberCount >= 2)
    if !shouldUseMultiAi {
      let single = await parse(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        paymentMethods: paymentMethods,
        aiConfig: aiConfig,
        referenceNow: referenceNow,
        merchantRules: merchantRules
      )
      return [single]
    }

    if let aiItems = await parseMultipleWithAi(
      rawText: rawText,
      sourceAppHint: sourceAppHint,
      categories: categories,
      paymentMethods: paymentMethods,
      config: aiConfig,
      referenceNow: referenceNow,
      merchantRules: merchantRules
    ), !aiItems.isEmpty {
      return aiItems
    }
    return localItems
  }

  func parseMultipleLocally(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:]
  ) -> [SwiftParsedPayment] {
    if isOwnAppScreen(rawText) {
      return [
        parseLocally(
          rawText: rawText,
          sourceAppHint: sourceAppHint,
          categories: categories,
          referenceNow: referenceNow,
          merchantRules: merchantRules
        ),
      ]
    }
    let normalized = sanitizeOcrText(rawText)

    if normalized.isEmpty || isNonTransactionMessage(normalized) || isStructuredReceiptOrSms(normalized) {
      return [
        parseLocally(
          rawText: rawText,
          sourceAppHint: sourceAppHint,
          categories: categories,
          referenceNow: referenceNow,
          merchantRules: merchantRules
        ),
      ]
    }

    let chatGroupSplits = extractChatGroupSplitPayments(
      rawText: rawText,
      categories: categories,
      referenceNow: referenceNow,
      merchantRules: merchantRules
    )
    if isChatTransferScreen(normalized) {
      let chatReceives = extractConfirmedChatReceives(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules
      )
      let combined = chatReceives + chatGroupSplits
      if !combined.isEmpty {
        return combined
      }
      return [
        parseLocally(
          rawText: rawText,
          sourceAppHint: sourceAppHint,
          categories: categories,
          referenceNow: referenceNow,
          merchantRules: merchantRules
        ),
      ]
    }
    if !chatGroupSplits.isEmpty {
      return chatGroupSplits
    }

    let clauses = splitNaturalClauses(normalized)
    var results: [SwiftParsedPayment] = []
    var inheritedDate: Date?
    for clause in clauses {
      if let item = parseNaturalClause(
        clause,
        categories: categories,
        sourceAppHint: sourceAppHint,
        now: referenceNow,
        inheritedDate: inheritedDate,
        merchantRules: merchantRules
      ) {
        if let dt = item.transactionTime {
          inheritedDate = dt
        }
        results.append(item)
      }
    }
    if !results.isEmpty {
      return results
    }
    return [
      parseLocally(
        rawText: rawText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules
      ),
    ]
  }

  func parseLocally(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    preferAccountPaymentMethod: Bool = true
  ) -> SwiftParsedPayment {
    let fullNormalized = rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "￥", with: "¥")
      .replacingOccurrences(of: "：", with: ":")
      .replacingOccurrences(of: "，", with: ",")
      .trimmingCharacters(in: .whitespacesAndNewlines)

    if isOwnAppScreen(fullNormalized) {
      let fallbackCat = categories.first(where: { $0.id == "other" }) ?? categories.first
      return SwiftParsedPayment(
        amount: nil,
        type: "expense",
        merchant: "日常消费",
        paymentMethod: "其他支付",
        suggestedCategoryId: fallbackCat?.id ?? "other",
        transactionTime: nil,
        note: "",
        usedAi: false
      )
    }

    let rawLines = fullNormalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let overlayCleaned = stripSystemOverlayLines(rawLines)
    let sanitizedFull = overlayCleaned.joined(separator: "\n")
    let adCleanedLines = stripAdAndPromoLines(overlayCleaned)
    let isolatedSms = isolateLatestBankSmsLines(adCleanedLines)
    let lines = isolatedSms ?? adCleanedLines
    let normalized = lines.joined(separator: "\n")
    let noteSourceFull = isolatedSms != nil ? normalized : sanitizedFull

    // 泛化动账推送通知（如支付宝「你有一笔11.40元的支出，点击领6元话费券。」）剥离尾缀营销，避免误把话费券当居家水电
    if let genericPush = tryParseGenericPushNotification(
      normalized: normalized,
      sourceAppHint: sourceAppHint,
      categories: categories,
      referenceNow: referenceNow,
      preferAccountPaymentMethod: preferAccountPaymentMethod
    ) {
      return genericPush
    }

    // 微信群聊「群收款」已支付卡片识别（单笔/多笔兜底取最新一笔），优先于普通聊天转账拦截
    let chatGroupSplits = extractChatGroupSplitPayments(
      rawText: sanitizedFull,
      categories: categories,
      referenceNow: referenceNow,
      merchantRules: merchantRules
    )
    if let latestSplit = chatGroupSplits.last {
      return latestSplit
    }

    // 微信群收款详情页三态机（发起人已收款 income / 参与人已支付 expense / 待支付 nil）
    if let groupSplit = tryParseWeChatGroupSplit(
      normalized: normalized,
      lines: lines,
      categories: categories,
      referenceNow: referenceNow
    ) {
      return groupSplit
    }

    if isChatTransferScreen(normalized) {
      let chatReceives = extractConfirmedChatReceives(
        rawText: sanitizedFull,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod
      )
      if let latest = chatReceives.last {
        return latest
      }
      if !hasOutgoingTransferCue(normalized) {
        let method = detectPaymentMethod(
          normalized,
          lines: lines,
          sourceAppHint: sourceAppHint,
          preferAccount: preferAccountPaymentMethod
        )
        let fallbackCat = categories.first(where: { $0.id == "refund" })
          ?? categories.first(where: { $0.type == "income" })
          ?? categories.first
        return SwiftParsedPayment(
          amount: nil,
          type: "income",
          merchant: extractChatCounterpartyName(lines: lines) ?? "待确认收款",
          paymentMethod: method,
          suggestedCategoryId: fallbackCat?.id ?? "refund",
          transactionTime: nil,
          note: "",
          usedAi: false
        )
      }
    }

    let type = detectType(normalized)
    let paymentMethod = detectPaymentMethod(
      normalized,
      lines: lines,
      sourceAppHint: sourceAppHint,
      preferAccount: preferAccountPaymentMethod
    )
    let amount = extractAmount(fullText: normalized, lines: lines)
    let merchant = extractMerchant(fullText: normalized, lines: lines, paymentMethod: paymentMethod, type: type)
    let transactionTime = isChatTransferScreen(normalized)
      ? extractChatTransferTime(lines: lines, now: referenceNow)
      : extractTransactionTime(lines: lines, now: referenceNow)
    let note = buildAutoNote(
      fullText: noteSourceFull,
      cleanedText: normalized,
      sourceAppHint: sourceAppHint,
      paymentMethod: paymentMethod
    )
    let categoryId = inferCategoryId(
      merchant: merchant,
      text: "\(merchant) \(sourceAppHint ?? "") \(normalized)",
      type: type,
      categories: categories,
      merchantRules: merchantRules
    )

    return SwiftParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: paymentMethod,
      suggestedCategoryId: categoryId,
      transactionTime: transactionTime,
      note: note,
      usedAi: false
    )
  }

  func isOwnAppScreen(_ rawText: String) -> Bool {
    let text = rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return false }
    let ownUiMarkers = [
      "iOS 快捷记账工坊",
      "AI 识文灵犀",
      "AI 账单助手",
      "AI 识账助手",
      "WebDAV 云端同步",
      "熟客自动归类",
      "消费用途分类",
      "支付途径管理",
      "海图 · 消费总览",
      "一键导入「海先生截屏记账」",
      "配置迁移（WebDAV & AI）",
      "落墨记一笔",
      "跨包名通用协议",
      "相册批量截屏识账",
      "标准 CSV / 截屏",
    ]
    var hits = 0
    for marker in ownUiMarkers {
      if text.contains(marker) { hits += 1 }
      if hits >= 2 { return true }
    }
    if text.contains("流水") && text.contains("海图") && text.contains("器用") {
      return true
    }
    return false
  }

  func stripSystemOverlayLines(_ lines: [String]) -> [String] {
    let pureOverlayPattern = "(?i)^(?:轻点背面|轻点两下|轻点三下|Back\\s*Tap|快捷指令|Shortcuts|辅助触控|屏幕录制|正在录屏|海先生记账本|海先生截屏记账|海先生记账|HaiLedger|SnapLedger|截屏识别记账|通知识别记账|剪贴板识别记账|快速记一笔|一句话记账|正在运行(?:你的快捷指令)?|运行中|自动化)(?:[\\s·•:：\\-|]+(?:轻点背面|轻点两下|轻点三下|Back\\s*Tap|快捷指令|Shortcuts|辅助触控|海先生记账本|海先生截屏记账|海先生记账|HaiLedger|SnapLedger|截屏识别记账|通知识别记账|剪贴板识别记账|快速记一笔|一句话记账|正在运行(?:你的快捷指令)?|运行中|完成|取消|停止))*$"
    let ownToastPattern = "(?i)^(?:已记账|已熟客直记|已自动记账|已批量入账|识别到支出|识别到收入|识别到已收款|识别到账单列表|AI\\s*识别到|剪贴板识别到|检测到疑似重复账单|检测到未确认收款的转账|当前画面不像支付账单|当前画面为海先生记账本|未自动识别到金额)(?:[:：\\s].*)?$"
    let mergedBannerPattern = "(?i)(?:轻点背面|海先生截屏记账|海先生记账本|截屏识别记账|正在运行你的快捷指令|HaiLedger|SnapLedger)"

    var kept: [String] = []
    for raw in lines {
      let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if line.isEmpty { continue }
      if firstMatch(in: line, pattern: pureOverlayPattern) != nil { continue }
      if firstMatch(in: line, pattern: ownToastPattern) != nil { continue }
      if line.count <= 30,
         firstMatch(in: line, pattern: mergedBannerPattern) != nil,
         !line.contains("¥"),
         !line.contains("￥"),
         !line.contains("实付"),
         !line.contains("来自") {
        continue
      }
      kept.append(line)
    }
    return kept
  }

  func sanitizeOcrText(_ rawText: String) -> String {
    let normalized = rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "￥", with: "¥")
      .replacingOccurrences(of: "：", with: ":")
      .replacingOccurrences(of: "，", with: ",")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "" }
    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return stripSystemOverlayLines(lines).joined(separator: "\n")
  }

  private func stripAdAndPromoLines(_ lines: [String]) -> [String] {
    let cutoffPattern = "^(?:猜你喜欢|为你推荐|更多推荐|相关推荐|拼单已同步到拼小圈|试试\\s*上传账单截图|专属权益|评价晒单|评价返现|行程信息|安心权益)"
    let actionBarPattern = "^(?:更多\\s+)?(?:加入购物车|申请售后|查看物流).*(?:确认收货|再次购买|评价)"
    let inlinePromoPattern = "评价得\\s*[\\d.]+\\s*元|微信打款|可领星礼|先用后付(?:订单|额外)送\\d+淘金币|回头客超|近\\d+天\\d+|月销超\\d+|已售\\d+\\+|新品上架\\d+天|淘金币限时领取|可抵\\s*[\\d.]+\\s*元|立即领取|后失效|送您\\d+张优惠券|无门槛立减|最高抵\\s*\\d+\\s*元|全程\\s*[\\d.]+\\s*公里|实际路线|预估路线|计入按时支付记录|到达目的地后开门即走|超\\d+分钟免单"
    var kept: [String] = []
    for line in lines {
      if kept.count >= 4,
         firstMatch(in: line, pattern: cutoffPattern) != nil || firstMatch(in: line, pattern: actionBarPattern) != nil {
        break
      }
      if firstMatch(in: line, pattern: inlinePromoPattern) != nil {
        continue
      }
      kept.append(line)
    }
    return kept.isEmpty ? lines : kept
  }

  /// 剥离支付宝/微信泛化动账通知后半截营销尾巴（如「,点击领6元话费券。」），避免污染商户与分类。
  func stripNotificationPromoSuffix(_ text: String) -> String {
    let pat = "[,，。\\s]*(?:点击|立即|前往|去|速)?(?:领|领取|抢|查看|享|抽|得)[^\\n]{0,24}(?:券|红包|立减|优惠|奖励|积分|金|福利|补贴|返现)[^\\n]*$"
    guard let regex = try? NSRegularExpression(pattern: pat) else { return text }
    return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 判断是否为不含具体商户名的泛化动账推送通知（如「你有一笔11.40元的支出，点击领6元话费券。」）。
  func isGenericMerchantlessNotification(_ rawText: String) -> Bool {
    let compact = sanitizeOcrText(rawText)
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !compact.isEmpty, compact.count <= 90 else { return false }
    let core = stripNotificationPromoSuffix(compact)
    return firstMatch(
      in: core,
      pattern: "^(?:您|你)有一笔\\s*[¥￥]?\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?\\s*元的?(?:支出|消费|付款|扣款|收入|收款|退款|入账)[。!！]?$"
    ) != nil
  }

  private func tryParseGenericPushNotification(
    normalized: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date,
    preferAccountPaymentMethod: Bool
  ) -> SwiftParsedPayment? {
    let compact = normalized
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard compact.count <= 90 else { return nil }
    let core = stripNotificationPromoSuffix(compact)
    guard let match = firstMatch(
      in: core,
      pattern: "^(?:您|你)有一笔\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)\\s*元的?(支出|消费|付款|扣款|收入|收款|退款|入账)[。!！]?$"
    ),
    let rawNum = substring(core, range: match.range(at: 1)),
    let verb = substring(core, range: match.range(at: 2)),
    let amount = parseNumber(rawNum),
    isValidAmount(amount) else {
      return nil
    }

    let isIncome = verb == "收入" || verb == "收款" || verb == "退款" || verb == "入账"
    let type = isIncome ? "income" : "expense"
    var paymentMethod = detectPaymentMethod(
      normalized,
      lines: [compact],
      sourceAppHint: sourceAppHint,
      preferAccount: preferAccountPaymentMethod
    )
    if paymentMethod == "其他支付" {
      if compact.contains("话费券") || compact.contains("点击领") || compact.contains("你有一笔") {
        paymentMethod = "支付宝"
      }
    }
    let merchant: String
    if isIncome {
      merchant = paymentMethod == "其他支付" ? "收款入账" : "\(paymentMethod)收款"
    } else {
      merchant = paymentMethod == "其他支付" ? "日常消费" : "\(paymentMethod)消费"
    }
    let catId: String
    if isIncome {
      catId = categories.first(where: { $0.id == "refund" && $0.type == "income" })?.id
        ?? categories.first(where: { $0.type == "income" })?.id
        ?? "refund"
    } else {
      catId = categories.first(where: { $0.id == "other" && $0.type == "expense" })?.id
        ?? categories.first(where: { $0.type == "expense" })?.id
        ?? "other"
    }
    return SwiftParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: paymentMethod,
      suggestedCategoryId: catId,
      transactionTime: extractTransactionTime(lines: [core], now: referenceNow),
      note: "来自通知推送",
      usedAi: false,
      diagnostic: "泛化动账通知精准提取"
    )
  }

  /// 从微信群聊截图中提取所有「我方已支付」的群收款卡片记录（支持单笔与同屏多笔批量拆解）：
  /// - 仅提取明确带「你支付了XX元 / 你已支付XX元 / 我支付了XX元」的卡片，忽略标题总额（如「2笔共68.45元」）、
  ///   未付提示（「群收款，你需支付，可在手机上查看」）、发起人占位（「[你发起一笔群收款，可在手机上查看]」）与他人付款系统提示；
  /// - 跳过单笔「群收款详情页」（含「均摊为 / 已收到¥ / 需收¥ / 人已支付 / 付款详情」），交由 `tryParseWeChatGroupSplit` 处理。
  func extractChatGroupSplitPayments(
    rawText: String,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:]
  ) -> [SwiftParsedPayment] {
    if isOwnAppScreen(rawText) { return [] }
    let normalized = sanitizeOcrText(rawText)
    guard !normalized.isEmpty else { return [] }

    let cleanedButton = normalized.replacingOccurrences(of: "发起群收款", with: "")
    let hasGroupSplitCue = cleanedButton.contains("群收款")
      || (cleanedButton.contains("活动收款")
        && firstMatch(in: cleanedButton, pattern: "(?:你|我|本人)(?:已)?支付(?:了)?\\s*[¥￥]?\\s*\\d") != nil)
    guard hasGroupSplitCue else { return [] }

    if firstMatch(
      in: cleanedButton,
      pattern: "已收到\\s*[¥￥]?\\s*\\d|收到的钱将存入零钱|需收\\s*[¥￥]?\\s*\\d|停止收款|发送提醒|\\d+\\s*人已支付|均摊为|付款详情"
    ) != nil {
      return []
    }

    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard lines.count >= 2 else { return [] }

    let header = extractChatHeader(lines: lines)
    let minTimeLineIdx = header.map { $0.index + 1 } ?? 2
    let minSenderFloor = (header?.isGroup == true) ? ((header?.index ?? 0) + 1) : 0

    let paidBubblePattern = "(?:你|我|本人)(?:已)?支付(?:了)?\\s*[:：]?\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)\\s*元?"
    let tipInitiatorPattern = "(?:你|我)支付了([^\\n]{1,20}?)发起的群收款"
    let bubbleStopPattern = "^(?:群收款|转账|微信红包|QQ红包|已被接收|已收款|已收钱|请收款)$|发起的群收款|可在手机上查看|拍了拍|撤回了一条消息"
    let iconNoisePattern = "^[✓✔√✅☑○◯●•·vVoO0<>‹›\\s]{1,2}$"

    func cleanInitiatorName(_ raw: String) -> String? {
      let trimmed = raw
        .trimmingCharacters(in: CharacterSet(charactersIn: "✓✔√✅☑○◯●•·[]【】 \t\n"))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.count >= 2, trimmed.count <= 20 else { return nil }
      guard !trimmed.allSatisfy({ $0.isNumber }) else { return nil }
      if firstMatch(in: trimmed, pattern: "群收款|活动收款|笔共|共\\s*[¥￥]?\\s*\\d|[¥￥]|元|需支付|发起一笔|拍了拍|查看") != nil {
        return nil
      }
      if merchantNoisePhrases.contains(trimmed) { return nil }
      return trimmed
    }

    var results: [SwiftParsedPayment] = []
    for i in 0..<lines.count {
      let line = lines[i]
      if firstMatch(in: line, pattern: "你需支付|待你支付|待我支付|需支付|待支付|未支付") != nil {
        continue
      }
      guard let match = firstMatch(in: line, pattern: paidBubblePattern),
            let rawNum = substring(line, range: match.range(at: 1)),
            let amount = parseNumber(rawNum),
            isValidAmount(amount) else {
        continue
      }

      let winStart = max(0, i - 3)
      let winEnd = min(lines.count - 1, i + 3)
      let localWindow = lines[winStart...winEnd].joined(separator: "\n")
      let hasLocalCue = firstMatch(in: localWindow, pattern: "(?i)群收款|活动收款|笔共|均摊|AA") != nil
        || firstMatch(in: line, pattern: "^(?:[✓✔√✅☑○◯●•·]\\s*)?你(?:已)?支付(?:了)?") != nil
      guard hasLocalCue else { continue }

      var initiator: String?
      var cardTitle: String?

      if match.range.location > 0 {
        let nsLine = line as NSString
        let prefix = nsLine.substring(to: match.range.location)
          .trimmingCharacters(in: CharacterSet(charactersIn: "✓✔√✅☑○◯●•· \t\n"))
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if prefix.count >= 2 {
          cardTitle = prefix
        }
      }

      if i + 1 < lines.count {
        let downEnd = min(lines.count - 1, i + 3)
        for j in (i + 1)...downEnd {
          let nextLine = lines[j]
          if firstMatch(in: nextLine, pattern: paidBubblePattern) != nil { break }
          if let cap = firstCapture(in: nextLine, pattern: tipInitiatorPattern),
             let cleaned = cleanInitiatorName(cap) {
            initiator = cleaned
            break
          }
          if nextLine.contains("可在手机上查看") { break }
        }
      }

      let upFloor = max(minSenderFloor, i - 4)
      var aboveCands: [String] = []
      if i > upFloor {
        for k in stride(from: i - 1, through: upFloor, by: -1) {
          let prev = lines[k]
          if firstMatch(in: prev, pattern: paidBubblePattern) != nil
            || firstMatch(in: prev, pattern: bubbleStopPattern) != nil
            || isChatTimeDivider(prev) {
            break
          }
          if firstMatch(in: prev, pattern: iconNoisePattern) != nil { continue }
          let stripped = prev
            .trimmingCharacters(in: CharacterSet(charactersIn: "✓✔√✅☑○◯●•· \t"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if stripped.isEmpty { continue }
          aboveCands.append(stripped)
          if aboveCands.count >= 2 { break }
        }
      }

      if !aboveCands.isEmpty {
        let nearest = aboveCands[0]
        let nearestLooksTitle = nearest == "活动收款"
          || firstMatch(in: nearest, pattern: "(?i)笔共|共\\s*[¥￥]?\\s*\\d|\\d+(?:\\.\\d+)?\\s*元|[:：…\\.]|AA") != nil
        if cardTitle == nil && (nearestLooksTitle || aboveCands.count >= 2) {
          cardTitle = nearest
        } else if initiator == nil {
          initiator = cleanInitiatorName(nearest)
        }
        if aboveCands.count >= 2 && initiator == nil {
          initiator = cleanInitiatorName(aboveCands[1])
        }
      }

      let cleanTitle = (cardTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let isGenericTitle = cleanTitle.isEmpty || cleanTitle == "活动收款"
      let titleHasAmount = firstMatch(in: cleanTitle, pattern: "笔共|共\\s*[¥￥]?\\s*\\d|\\d+(?:\\.\\d+)?\\s*元|[¥￥]") != nil

      let merchant: String
      if let initName = initiator, !initName.isEmpty {
        merchant = "\(initName)群收款"
      } else if !isGenericTitle && !titleHasAmount && cleanTitle.count <= 16 {
        merchant = "群收款·\(cleanTitle)"
      } else {
        merchant = "微信群收款"
      }

      let note = !isGenericTitle ? "群收款 · \(cleanTitle)" : "参与群收款"
      let txTime = extractChatTimeAbove(lines: lines, anchorIdx: i, minIdx: minTimeLineIdx, now: referenceNow)
      let catId = inferCategoryId(
        merchant: merchant,
        text: "\(merchant) \(cleanTitle)",
        type: "expense",
        categories: categories,
        merchantRules: merchantRules
      )

      results.append(
        SwiftParsedPayment(
          amount: amount,
          type: "expense",
          merchant: merchant,
          paymentMethod: "微信支付",
          suggestedCategoryId: catId,
          transactionTime: txTime,
          note: note,
          usedAi: false,
          diagnostic: "微信群聊群收款（参与人已付）"
        )
      )
    }

    return results
  }

  /// 是否为仅含「待支付/未付款/发起占位」群收款、且无任何我方已付或实收金额的画面。
  func isUnpaidGroupSplitOnly(_ rawText: String) -> Bool {
    let normalized = sanitizeOcrText(rawText)
    guard !normalized.isEmpty else { return false }
    let cleanedButton = normalized.replacingOccurrences(of: "发起群收款", with: "")
    guard cleanedButton.contains("群收款") else { return false }
    if !extractChatGroupSplitPayments(rawText: rawText, categories: LedgerStoreBridge.defaultCategories).isEmpty {
      return false
    }
    if firstMatch(
      in: cleanedButton,
      pattern: "已收到\\s*[¥￥]?\\s*\\d|收到的钱将存入零钱|需收\\s*[¥￥]?\\s*\\d|停止收款|发送提醒|已收齐|(?:你|我|本人)(?:已)?支付(?:了)?\\s*[:：]?\\s*[¥￥]?\\s*\\d|付款详情"
    ) != nil {
      return false
    }
    return firstMatch(
      in: cleanedButton,
      pattern: "立即支付|去支付|待你支付|待我支付|你需支付|需支付|待支付|你发起一笔群收款"
    ) != nil
  }

  /// 微信群收款三态机：
  /// 1) 发起人视角（含「已收到¥XX / 收到的钱将存入零钱 / 需收 / 停止收款 / 发送提醒」）：记为 income，金额取「已收到¥XX」；
  /// 2) 参与人已支付视角（含「你已支付 / 你支付了 / 我已支付」）：记为 expense，金额取个人已支付额；
  /// 3) 参与人待支付视角（含「立即支付 / 待支付 / 去支付 / 你需支付 / 你发起一笔群收款」）：未付款不入账，返回 amount=nil。
  private func tryParseWeChatGroupSplit(
    normalized: String,
    lines: [String],
    categories: [ExpenseCategoryDTO],
    referenceNow: Date
  ) -> SwiftParsedPayment? {
    let cleanedButton = normalized.replacingOccurrences(of: "发起群收款", with: "")
    let isGroupSplit = cleanedButton.contains("发起的群收款")
      || (cleanedButton.contains("群收款")
        && firstMatch(in: cleanedButton, pattern: "均摊为|活动收款|已收齐|已收到|人已支付|收到的钱将存入零钱|立即支付|去支付|你需支付|需支付|待支付|你发起一笔群收款|(?:你|我|本人)(?:已)?支付") != nil)
    guard isGroupSplit else { return nil }

    let isOrganizer = firstMatch(
      in: cleanedButton,
      pattern: "已收到\\s*[¥￥]?\\s*\\d|收到的钱将存入零钱|停止收款|发送提醒|需收\\s*[¥￥]?\\s*\\d|已收齐"
    ) != nil
    let isParticipantPaid = firstMatch(
      in: cleanedButton,
      pattern: "(?:你|我|本人)(?:已)?支付(?:了)?\\s*[:：]?\\s*[¥￥]?\\s*\\d|(?:你|我)已支付|已向发起人支付|付款详情"
    ) != nil && !isOrganizer
    let isParticipantUnpaid = firstMatch(
      in: cleanedButton,
      pattern: "立即支付|去支付|待支付|待你支付|待我支付|你需支付|需支付|你发起一笔群收款"
    ) != nil && !isOrganizer && !isParticipantPaid

    let subject: String = {
      if let titleLine = lines.first(where: { line in
        firstMatch(in: line, pattern: "发起的群收款|均摊为|已收齐|已收到|人已支付|已支付|收到的钱将存入零钱|立即支付|停止收款|发送提醒") == nil
          && line.count >= 2 && line.count <= 20
          && !isPureTimeOrDate(line)
          && firstMatch(in: line, pattern: "^[¥￥\\d.,\\s]+$") == nil
      }) {
        return titleLine
      }
      if normalized.contains("活动收款") { return "活动收款" }
      return "微信群收款"
    }()

    let refundCatId = categories.first(where: { $0.id == "refund" && $0.type == "income" })?.id
      ?? categories.first(where: { $0.type == "income" })?.id
      ?? "refund"
    let socialCatId = categories.first(where: { $0.id == "social" && $0.type == "expense" })?.id
      ?? categories.first(where: { $0.id == "other" && $0.type == "expense" })?.id
      ?? "other"

    if isOrganizer {
      var receivedAmt: Double?
      if let cap = firstCapture(in: normalized, pattern: "已收到\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"),
         let val = parseNumber(cap), isValidAmount(val) {
        receivedAmt = val
      } else if let cap = firstCapture(in: normalized, pattern: "需收\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"),
                normalized.contains("已收齐"),
                let val = parseNumber(cap), isValidAmount(val) {
        receivedAmt = val
      }
      var noteParts: [String] = []
      if let totalCap = firstCapture(in: normalized, pattern: "共\\s*[¥￥]?\\s*(\\d{1,7}(?:\\.\\d{1,2})?)") {
        noteParts.append("总额¥\(totalCap)")
      }
      if let countCap = firstCapture(in: normalized, pattern: "(\\d+人已支付)") {
        noteParts.append(countCap)
      }
      let paidPeople = firstCapture(in: normalized, pattern: "(\\d+)\\s*人已支付")
      let organizerMerchant: String
      if subject != "活动收款" && subject != "微信群收款" {
        organizerMerchant = "群收款·\(subject)"
      } else if let count = paidPeople {
        organizerMerchant = "群收款(\(count)人)"
      } else {
        organizerMerchant = "微信群收款"
      }
      return SwiftParsedPayment(
        amount: receivedAmt,
        type: "income",
        merchant: organizerMerchant,
        paymentMethod: "微信支付",
        suggestedCategoryId: refundCatId,
        transactionTime: extractTransactionTime(lines: lines, now: referenceNow),
        note: noteParts.joined(separator: " · "),
        usedAi: false,
        diagnostic: "微信群收款（发起人实收）"
      )
    }

    if isParticipantPaid {
      var paidAmt: Double?
      if let cap = firstCapture(in: cleanedButton, pattern: "(?:(?:你|我|本人)(?:已)?支付(?:了)?|应付|实付|金额)\\s*[:：]?\\s*[¥￥]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"),
         let val = parseNumber(cap), isValidAmount(val) {
        paidAmt = val
      } else if let totalRegex = try? NSRegularExpression(pattern: "(?:\\d+笔)?共\\s*[¥￥]?\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?\\s*元?") {
        let stripped = totalRegex.stringByReplacingMatches(
          in: cleanedButton,
          range: NSRange(cleanedButton.startIndex..., in: cleanedButton),
          withTemplate: ""
        )
        paidAmt = extractAmount(fullText: stripped, lines: stripped.components(separatedBy: "\n"))
      }
      let titleInitiator = firstCapture(in: cleanedButton, pattern: "([^\\n]{1,16})发起的群收款")?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let paidMerchant: String
      if let initName = titleInitiator, !initName.isEmpty, initName.count <= 16 {
        paidMerchant = "\(initName)群收款"
      } else {
        paidMerchant = subject
      }
      return SwiftParsedPayment(
        amount: paidAmt,
        type: "expense",
        merchant: paidMerchant,
        paymentMethod: "微信支付",
        suggestedCategoryId: socialCatId,
        transactionTime: extractTransactionTime(lines: lines, now: referenceNow),
        note: "参与群收款",
        usedAi: false,
        diagnostic: "微信群收款（参与人已付）"
      )
    }

    if isParticipantUnpaid {
      return SwiftParsedPayment(
        amount: nil,
        type: "expense",
        merchant: subject,
        paymentMethod: "微信支付",
        suggestedCategoryId: socialCatId,
        transactionTime: nil,
        note: "待支付群收款",
        usedAi: false,
        diagnostic: "微信群收款尚未支付"
      )
    }
    return nil
  }

  private func normalizeSourceAppHint(_ sourceAppHint: String?) -> String {
    let raw = sourceAppHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !raw.isEmpty else { return "" }
    let ignoredHints: Set<String> = [
      "HaiLedger", "hailedger", "SnapLedger", "snapledger", "snap_ledger",
      "海先生记账本", "海先生记账", "快捷指令", "Shortcuts", "shortcuts", "SpringBoard",
    ]
    if ignoredHints.contains(raw) { return "" }
    switch raw.lowercased() {
    case "wechat", "weixin": return "微信"
    case "alipay": return "支付宝"
    case "taobao": return "淘宝"
    case "tmall": return "天猫"
    case "jd", "jingdong": return "京东"
    case "meituan": return "美团"
    case "pinduoduo", "pdd": return "拼多多"
    case "douyin", "tiktok": return "抖音"
    case "eleme", "ele.me": return "饿了么"
    case "xiaohongshu", "rednote": return "小红书"
    case "dewu", "poizon": return "得物"
    case "wallet", "apple pay", "apple wallet": return "Apple Pay"
    case "qq": return "QQ钱包"
    case "unionpay": return "云闪付"
    case "didi": return "滴滴"
    case "ctrip", "trip": return "携程"
    case "浦大喜奔": return "浦发银行"
    default: return raw
    }
  }

  private func inferSourcePlatform(_ text: String, sourceAppHint: String?) -> String? {
    let hint = normalizeSourceAppHint(sourceAppHint)
    if !hint.isEmpty { return hint }
    if firstMatch(in: text, pattern: "京东自营|京豆|白条账单|京东白条|京东支付|京东商城|京东到家") != nil { return "京东" }
    if firstMatch(in: text, pattern: "拼小圈|再次拼单|百亿补贴|拼多多|多多钱包|多多支付") != nil { return "拼多多" }
    if firstMatch(in: text, pattern: "淘金币|88VIP|天猫超市|天猫|淘宝|闲鱼转卖|蜂鸟准时达") != nil { return "淘宝" }
    if firstMatch(in: text, pattern: "闲鱼订单|闲鱼担保|闲鱼交易|闲鱼") != nil { return "闲鱼" }
    if firstMatch(in: text, pattern: "饿了么|拉扎斯|蜂鸟专送") != nil { return "饿了么" }
    if firstMatch(in: text, pattern: "感谢您对美团|安心闪购|美团月付|美团外卖|美团支付|美团钱包|美团团购|美团") != nil { return "美团" }
    if firstMatch(in: text, pattern: "抖音商城|抖音月付|抖音支付|抖音生活服务|抖音") != nil { return "抖音" }
    if firstMatch(in: text, pattern: "小红书商城|小红书") != nil { return "小红书" }
    if firstMatch(in: text, pattern: "得物|先鉴别后发货") != nil { return "得物" }
    if firstMatch(in: text, pattern: "唯品会") != nil { return "唯品会" }
    if firstMatch(in: text, pattern: "携程旅行|携程") != nil { return "携程" }
    if firstMatch(in: text, pattern: "飞猪旅行|飞猪") != nil { return "飞猪" }
    if firstMatch(in: text, pattern: "铁路12306|中铁网络|12306") != nil { return "12306" }
    if firstMatch(in: text, pattern: "滴滴出行|滴滴打车|小桔科技") != nil { return "滴滴" }
    if firstMatch(in: text, pattern: "高德打车|高德地图") != nil { return "高德" }
    if firstMatch(in: text, pattern: "山姆会员商店|山姆") != nil { return "山姆" }
    if firstMatch(in: text, pattern: "盒马鲜生|盒马") != nil { return "盒马" }
    if firstMatch(in: text, pattern: "朴朴超市|朴朴") != nil { return "朴朴" }
    if firstMatch(in: text, pattern: "叮咚买菜") != nil { return "叮咚买菜" }
    if firstMatch(in: text, pattern: "小象超市") != nil { return "小象超市" }
    if firstMatch(in: text, pattern: "猫眼电影|猫眼") != nil { return "猫眼" }
    if firstMatch(in: text, pattern: "淘票票") != nil { return "淘票票" }
    if firstMatch(in: text, pattern: "大麦网|大麦") != nil { return "大麦" }
    if firstMatch(in: text, pattern: "(?i)App\\s*Store|Apple\\s*账单|iCloud\\+?") != nil { return "App Store" }
    return nil
  }

  private func buildAutoNote(
    fullText: String,
    cleanedText: String,
    sourceAppHint: String?,
    paymentMethod: String
  ) -> String {
    var parts: [String] = []
    let tail = extractCardTailNote(cleanedText)
    if !tail.isEmpty { parts.append(tail) }

    let paymentOnlyApps: Set<String> = ["微信", "微信支付", "支付宝", "Apple Pay", "钱包", "云闪付"]
    if let platform = inferSourcePlatform(fullText, sourceAppHint: sourceAppHint),
       !platform.isEmpty,
       !paymentOnlyApps.contains(platform),
       platform != paymentMethod,
       !paymentMethod.contains(platform) {
      parts.append("来自\(platform)")
    }

    if cleanedText.contains("先用后付") {
      parts.append("先用后付")
    }
    return parts.joined(separator: " · ")
  }

  // MARK: - AI API (OpenAI Compatible)

  private func parseWithAi(
    rawText: String,
    spatialPromptText: String? = nil,
    visionJpegData: Data? = nil,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO],
    config: AiParserConfigDTO,
    referenceNow: Date,
    fallback: SwiftParsedPayment,
    merchantRules: [String: String],
    preferAiCategory: Bool = false,
    hotfix: ParserHotfixDTO = ParserHotfixDTO(),
    deadline: Date? = nil,
    trace: DiagnosticRunTrace? = nil,
    onStage: (@Sendable (SwiftAiParseStage) async -> Void)? = nil
  ) async -> (result: SwiftParsedPayment?, errorReason: String?) {
    let startedAt = Date()
    let hasImage = !(visionJpegData?.isEmpty ?? true)
    let visionUrl = resolveChatCompletionsUrl(baseUrl: config.effectiveVisionBaseUrl)
    let visionCacheKey = "\(config.effectiveVisionBaseUrl)|\(config.effectiveVisionModel.lowercased())"
    let canAttemptVision = hasImage
      && config.effectiveUseVisionForScreenshot
      && config.hasVisionCredentials
      && visionUrl != nil
      && !isVisionUnsupportedCached(visionCacheKey)

    let primaryUrl = resolveChatCompletionsUrl(baseUrl: config.baseUrl) ?? visionUrl
    guard let url = primaryUrl else {
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: "AI 地址无效",
          detail: "请检查 Base URL 格式",
          isCompleted: true,
          isFallback: true
        )
      )
      return (nil, "Base URL 格式无效")
    }

    let activeModel = canAttemptVision
      ? config.effectiveVisionModel
      : config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let modelLabel = activeModel.isEmpty ? "当前模型" : activeModel

    let ctxTokens = config.effectiveContextWindowTokens
    let ocrMaxChars = ctxTokens >= 100_000 ? 3200 : (ctxTokens >= 32_000 ? 2000 : 1200)
    let isolatedSmsText = isolateLatestBankSmsText(rawText)
    let effectiveRawText = isolatedSmsText ?? rawText
    let promptSource: String
    if let spatial = spatialPromptText, !spatial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, isolatedSmsText == nil {
      promptSource = spatial
    } else {
      promptSource = effectiveRawText
    }
    let compactText = compactOcrTextForAi(promptSource, maxChars: ocrMaxChars)

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 0,
        progress: 0.20,
        title: canAttemptVision ? "AI 视觉识图中" : "AI 灵犀识别中",
        detail: canAttemptVision
          ? "已脱敏压缩截图，结合 \(compactText.count) 字版面锚点与 \(categories.count) 项用途"
          : "已整理 \(compactText.count) 字账单原文与 \(categories.count) 项用途"
      )
    )

    let categorySpec = categories.map { "\($0.id):\($0.name)(\($0.type))" }.joined(separator: ", ")
    let methodSpec = paymentMethods.map { $0.name }.joined(separator: "、")
    let nowText = formatLocalDateTime(referenceNow)
    let habitHint = buildHabitAndFewShotHint(
      rawText: effectiveRawText,
      fallbackMerchant: fallback.merchant,
      merchantRules: merchantRules,
      categories: categories
    )
    let methodRule = config.preferAccountPaymentMethod
      ? "优先填实际扣款账户（如支付宝走浦发银行卡填“浦发银行”，花呗填“支付宝花呗”，微信支付分填“微信支付”），无具体银行卡再填平台；参考：\(methodSpec)"
      : "优先填支付平台通道（如“支付宝”“微信支付”），银行短信填对应银行；参考：\(methodSpec)"
    let hotfixBlock = buildHotfixPromptBlock(hotfix)
    let systemPrompt = """
    中国消费与收款账单解析器，只输出单个合法 JSON（无解释无 Markdown）：
    {"amount":number|null,"type":"expense"|"income","merchant":string,"paymentMethod":string,"categoryId":string,"transactionTime":"YYYY-MM-DD HH:mm"|null,"note":string}
    规则：
    1. amount 取实际成交/实付/总实付/支付金额/实收/已收到/转入/转出金额，严禁取广告推荐价、淘金币/优惠券/可抵/无门槛立减/最高抵、原价/总预估、余额/可用余额/当前余额/可用额度/卡尾号及普通聊天数字（如“一共143”）；若截屏为银行/运营商短信对话流（包含多条历史短信），只解析最底部最新的一条动账短信；微信群收款若为发起人页（含「已收到¥XX」「收到的钱将存入零钱」）取已收到金额填 "income"，若为群聊卡片或参与人页含「你支付了XX元 / 你已支付XX元」则填 "expense" 且金额严格只取本人实付额（严禁取标题汇总如「2笔共68.45元」），若仅为待支付（「立即支付 / 群收款，你需支付」）或无金额占位（「[你发起一笔群收款]」）返回 null；若聊天中仅为未点收款的「请收款/待确认收款/已过期/已退还」或别人互相转账的「已被接收」，返回 null。
    2. type：严判资金真实流向！以下一律属于我方付钱/转出，必须填 "expense"：消费/付款/扣款/转出、群收款「你支付了XX元 / 你已支付」、待XXX收款/等待对方收款/对方未收款将退还给你/提醒对方收款、XXX已收钱/对方已收款/已存入对方零钱/已被接收、向XXX转账/转账给XXX、发出的红包、消费入账、先乘车后付款、收款方/转入账户等支出页字段、申请退款按钮或退款政策文案。仅当资金**实际进入我方账户**时才填 "income"：已完成退款（退款成功/已全额退款/已退款/原路退回至我方账户/交易冲正）、我方已确认收款（独立「已收钱/已收款」且存入我方零钱/余额、你已收款、「来自XXX的」已收款、群收款发起人「已收到/已收齐」、收款到账、红包已领取、向你付款/给你转账）、银行转入/存入/代发工资/报销到账/理财收益/独立正号+金额。
    3. merchant 2-20字简短商户、商品名、事由或交易对方名称（如「待A二师兄隆江猪脚饭收款」提取「A二师兄隆江猪脚饭」；滴滴行程/费用说明/微信支付分打车填「滴滴出行」，绝不填地图地名或下车酒店；群聊收款优先取「来自XXX的」中的付款人昵称，群聊已付群收款卡片取「发起人名+群收款」如「王五群收款」，群收款发起页取事由如「活动收款」或「群收款」；银行工资/报销/转账短信优先提取方括号/摘要中的核心事由如「2026-11月工资」；绝不填「支付金额」「费用说明」「可抵X元」等界面标签、营销文案、银行客服号或网址）。
    4. paymentMethod：\(methodRule)。
    5. categoryId 必须选其一且收支类型必须与 type 一致：\(categorySpec)。
    6. transactionTime 仅在有明确实际支付/收款/入账/结束/下单时间时填写（缺年份按当前 \(nowText) 补全为过去时间；注意区分工资所属月份如“2026-11月工资”与实际入账时间如“今天 08:50”），忽略状态栏时钟/有效期/还款日/上方旧聊天或旧短信日期，无则 null。\(habitHint)\(hotfixBlock)
    """

    let singleMaxTokens = min(2048, max(512, ctxTokens / 3))
    let ignoredHints: Set<String> = [
      "HaiLedger", "hailedger", "SnapLedger", "snapledger", "snap_ledger",
      "海先生记账本", "海先生记账", "快捷指令", "Shortcuts", "shortcuts", "SpringBoard",
    ]
    let effectiveHint: String? = {
      guard let hint = sourceAppHint?.trimmingCharacters(in: .whitespacesAndNewlines),
            !hint.isEmpty,
            !ignoredHints.contains(hint) else { return nil }
      return hint
    }()
    let userPrompt: String
    if let hint = effectiveHint {
      userPrompt = "当前时间：\(nowText)\n来源：\(hint)\n\(compactText)"
    } else {
      userPrompt = "当前时间：\(nowText)\n\(compactText)"
    }

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 1,
        progress: 0.36,
        title: canAttemptVision ? "AI 视觉识图中" : "AI 灵犀识别中",
        detail: canAttemptVision
          ? "已发送脱敏截图与版面锚点，等待 \(modelLabel) 视觉识别…"
          : "已送出原文，正在等待 \(modelLabel) 推理…"
      )
    )

    var rawContent: String?
    var lastError: String?
    var usedVision = false
    var finalModelLabel = modelLabel

    if canAttemptVision, let jpegData = visionJpegData, let vUrl = visionUrl {
      let visionTimeout = preferAiCategory
        ? max(config.timeoutSeconds, 15)
        : min(10, max(config.timeoutSeconds, 5))
      let visionConfig = AiParserConfigDTO(
        enabled: true,
        baseUrl: config.effectiveVisionBaseUrl,
        apiKey: config.effectiveVisionApiKey,
        model: config.effectiveVisionModel,
        timeoutSeconds: visionTimeout,
        monthlyBudget: config.monthlyBudget,
        offsetRefundFromExpense: config.offsetRefundFromExpense,
        autoUseAi: true,
        aiFastTrack: false,
        autoConfirmMerchantThreshold: config.autoConfirmMerchantThreshold,
        paymentAccountPreference: config.paymentAccountPreference,
        contextWindowTokens: config.contextWindowTokens,
        useVisionForScreenshot: true,
        visionBaseUrl: config.visionBaseUrl,
        visionApiKey: config.visionApiKey,
        visionModel: config.visionModel
      )
      let visionPromptText: String
      if let hint = effectiveHint {
        visionPromptText = "请直接看截图（已做隐私打码）并结合下方辅助 OCR 文字提取这笔账单，忽略顶部广告/优惠券/推荐货架，只输出单个 JSON。\n当前时间：\(nowText)\n来源：\(hint)\n辅助 OCR：\n\(compactText)"
      } else {
        visionPromptText = "请直接看截图（已做隐私打码）并结合下方辅助 OCR 文字提取这笔账单，忽略顶部广告/优惠券/推荐货架，只输出单个 JSON。\n当前时间：\(nowText)\n辅助 OCR：\n\(compactText)"
      }
      let b64 = jpegData.base64EncodedString()
      let multimodalContent: [[String: Any]] = [
        ["type": "text", "text": visionPromptText],
        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]],
      ]
      let visionOutcome = await postChatCompletionWithFallback(
        url: vUrl,
        config: visionConfig,
        systemPrompt: systemPrompt,
        userContent: multimodalContent,
        maxTokens: 512,
        forcePlain: isLegacyStrictVisionModel(visionConfig.model),
        isVisionCall: true,
        deadline: deadline,
        trace: trace,
        onRetryStage: { reason in
          await onStage?(
            SwiftAiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: "AI 视觉识图中",
              detail: reason
            )
          )
        }
      )
      if let content = visionOutcome.content, !content.isEmpty {
        rawContent = content
        usedVision = true
        finalModelLabel = visionConfig.model.isEmpty ? modelLabel : visionConfig.model
      } else if visionOutcome.visionUnsupported {
        cacheVisionUnsupportedKey(visionCacheKey)
        lastError = visionOutcome.errorReason
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 1,
            progress: 0.56,
            title: "AI 灵犀识别中",
            detail: "当前视觉模型拒收图片，已自动切换纯文本 OCR 推理…"
          )
        )
      } else {
        // 视觉请求因超时/弱网/服务端故障失败：若剩余时间不足，直接保留本地高精度结果，绝不二次空等拖垮快捷指令
        lastError = visionOutcome.errorReason
      }
    }

    let remainingBeforeText = deadline.map { $0.timeIntervalSinceNow } ?? 20.0
    if (rawContent == nil || rawContent?.isEmpty == true),
       config.hasCredentials,
       (!canAttemptVision || isVisionUnsupportedCached(visionCacheKey)),
       remainingBeforeText >= 3.5 {
      finalModelLabel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
      if finalModelLabel.isEmpty { finalModelLabel = "当前模型" }
      let textOutcome = await postChatCompletionWithFallback(
        url: url,
        config: config,
        systemPrompt: systemPrompt,
        userContent: userPrompt,
        maxTokens: singleMaxTokens,
        deadline: deadline,
        trace: trace,
        onRetryStage: { reason in
          await onStage?(
            SwiftAiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: "AI 灵犀识别中",
              detail: reason
            )
          )
        }
      )
      rawContent = textOutcome.content
      lastError = textOutcome.errorReason ?? lastError
    }

    var jsonObj = rawContent.flatMap { unwrapSingleJsonObject(extractJsonObject(from: $0)) }
    let remainingBeforeRetry = deadline.map { $0.timeIntervalSinceNow } ?? 15.0
    if jsonObj == nil, rawContent != nil, config.hasCredentials, remainingBeforeRetry >= 4.0 {
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 1,
          progress: 0.70,
          title: "AI 灵犀识别中",
          detail: "返回结构不完整，正在用直出 JSON 模式重试…"
        )
      )
      let retryOutcome = await postChatCompletionWithFallback(
        url: url,
        config: config,
        systemPrompt: systemPrompt + "\n注意：严禁输出思考过程或解释，只返回单个合法 JSON 对象。",
        userContent: userPrompt,
        maxTokens: min(4096, max(1024, ctxTokens / 2)),
        forcePlain: true,
        deadline: deadline
      )
      if let retryContent = retryOutcome.content, !retryContent.isEmpty {
        jsonObj = unwrapSingleJsonObject(extractJsonObject(from: retryContent))
      }
      if jsonObj == nil {
        lastError = retryOutcome.errorReason ?? "模型返回格式非合法 JSON"
      }
    }
    guard let finalJson = jsonObj else {
      let reason = lastError ?? "AI 暂未返回结果"
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: "已保留本地结果",
          detail: reason,
          isCompleted: true,
          isFallback: true
        )
      )
      return (nil, reason)
    }

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 2,
        progress: 0.88,
        title: usedVision ? "AI 视觉核对中" : "AI 灵犀识别中",
        detail: "已收到回复，正在核对金额、商户与用途…"
      )
    )

    let decoded = decodeAiItem(
      jsonObj: finalJson,
      rawText: effectiveRawText,
      categories: categories,
      paymentMethods: paymentMethods,
      now: referenceNow,
      fallback: fallback,
      merchantRules: merchantRules,
      preferAccount: config.preferAccountPaymentMethod,
      preferAiCategory: preferAiCategory,
      hotfix: hotfix
    )
    let elapsedSec = Date().timeIntervalSince(startedAt)
    let catName = categories.first(where: { $0.id == decoded.suggestedCategoryId })?.name ?? decoded.suggestedCategoryId
    await onStage?(
      SwiftAiParseStage(
        stepIndex: 3,
        progress: 1.0,
        title: usedVision ? "AI 视觉识图完成" : "AI 识别完成",
        detail: "\(decoded.merchant) · \(catName)（\(String(format: "%.1fs", elapsedSec))）",
        isCompleted: true,
        isFallback: false
      )
    )

    let modePrefix = usedVision ? "视觉 · " : ""
    let diag = "\(modePrefix)\(String(format: "%.1fs", elapsedSec)) · \(finalModelLabel)"
    return (
      SwiftParsedPayment(
        amount: decoded.amount,
        type: decoded.type,
        merchant: decoded.merchant,
        paymentMethod: decoded.paymentMethod,
        suggestedCategoryId: decoded.suggestedCategoryId,
        transactionTime: decoded.transactionTime,
        note: decoded.note,
        usedAi: true,
        diagnostic: diag
      ),
      nil
    )
  }

  private func buildHotfixPromptBlock(_ hotfix: ParserHotfixDTO) -> String {
    let extraPrompt = hotfix.effectiveAiPromptAppend
    let extraNoise = hotfix.effectiveExtraNoiseWords
    if extraPrompt.isEmpty && extraNoise.isEmpty { return "" }
    var out = ""
    if !extraNoise.isEmpty {
      out += "\n额外金额噪声排除词（严禁作为实付金额）：\(extraNoise.joined(separator: "、"))。"
    }
    if !extraPrompt.isEmpty {
      out += "\n【用户云端热更新补充规则（最高优先级）】：\n\(extraPrompt)"
    }
    return out
  }

  func matchesExtraNonTransactionKeywords(_ rawText: String, hotfix: ParserHotfixDTO) -> Bool {
    let keywords = hotfix.effectiveExtraNonTxKeywords
    guard !keywords.isEmpty else { return false }
    let lower = rawText.lowercased()
    guard keywords.contains(where: { lower.contains($0.lowercased()) }) else { return false }
    let hasStrongTx = firstMatch(
      in: rawText,
      pattern: "支付成功|付款成功|交易成功|已存入零钱|收款到账|已收到|你支付了|你已支付|实付款|总实付|动账|扣款成功|退款成功"
    ) != nil
    return !hasStrongTx
  }

  func applyHotfix(
    _ item: SwiftParsedPayment,
    hotfix: ParserHotfixDTO,
    categories: [ExpenseCategoryDTO],
    rawText: String = ""
  ) -> SwiftParsedPayment {
    let aliases = hotfix.effectiveMerchantAliases
    let overrides = hotfix.effectiveCategoryOverrides
    if aliases.isEmpty && overrides.isEmpty { return item }

    var merchant = item.merchant
    if !aliases.isEmpty {
      let sortedAliases = aliases.sorted { $0.key.count > $1.key.count }
      let lowerMerchant = merchant.lowercased()
      for (k, v) in sortedAliases {
        if lowerMerchant.contains(k.lowercased()) {
          merchant = v
          break
        }
      }
    }

    var catId = item.suggestedCategoryId
    if !overrides.isEmpty {
      let sortedOverrides = overrides.sorted { $0.key.count > $1.key.count }
      let merchantLower = merchant.lowercased()
      let combinedLower = "\(merchant) \(rawText)".lowercased()
      var targetId: String? = nil
      for (k, v) in sortedOverrides {
        if merchantLower.contains(k.lowercased()) {
          targetId = v
          break
        }
      }
      if targetId == nil && !rawText.isEmpty {
        for (k, v) in sortedOverrides {
          if combinedLower.contains(k.lowercased()) {
            targetId = v
            break
          }
        }
      }
      if let targetId,
         categories.contains(where: { $0.id == targetId && $0.type == item.type }) {
        catId = targetId
      }
    }

    if merchant == item.merchant && catId == item.suggestedCategoryId {
      return item
    }
    return SwiftParsedPayment(
      amount: item.amount,
      type: item.type,
      merchant: merchant,
      paymentMethod: item.paymentMethod,
      suggestedCategoryId: catId,
      transactionTime: item.transactionTime,
      note: item.note,
      usedAi: item.usedAi,
      diagnostic: item.diagnostic
    )
  }

  private func parseScreenshotWithAi(
    rawText: String,
    spatialPromptText: String?,
    visionJpegData: Data?,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO],
    config: AiParserConfigDTO,
    referenceNow: Date,
    localSingle: SwiftParsedPayment,
    merchantRules: [String: String],
    preferAiCategory: Bool = false,
    hotfix: ParserHotfixDTO = ParserHotfixDTO(),
    deadline: Date? = nil,
    trace: DiagnosticRunTrace? = nil,
    onStage: (@Sendable (SwiftAiParseStage) async -> Void)? = nil
  ) async -> (result: SwiftScreenshotParseResult?, errorReason: String?) {
    let startedAt = Date()
    let hasImage = !(visionJpegData?.isEmpty ?? true)
    let visionUrl = resolveChatCompletionsUrl(baseUrl: config.effectiveVisionBaseUrl)
    let visionCacheKey = "\(config.effectiveVisionBaseUrl)|\(config.effectiveVisionModel.lowercased())"
    let canAttemptVision = hasImage
      && config.effectiveUseVisionForScreenshot
      && config.hasVisionCredentials
      && visionUrl != nil
      && !isVisionUnsupportedCached(visionCacheKey)

    let primaryUrl = resolveChatCompletionsUrl(baseUrl: config.baseUrl) ?? visionUrl
    guard let url = primaryUrl else {
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: "AI 地址无效",
          detail: "请检查 Base URL 格式",
          isCompleted: true,
          isFallback: true
        )
      )
      return (nil, "Base URL 格式无效")
    }

    let activeModel = canAttemptVision
      ? config.effectiveVisionModel
      : config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let modelLabel = activeModel.isEmpty ? "当前模型" : activeModel

    let ctxTokens = config.effectiveContextWindowTokens
    let ocrMaxChars = ctxTokens >= 100_000 ? 3600 : (ctxTokens >= 32_000 ? 2400 : 1500)
    let isolatedSmsText = isolateLatestBankSmsText(rawText)
    let effectiveRawText = isolatedSmsText ?? rawText
    let promptSource: String
    if let spatial = spatialPromptText,
       !spatial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       isolatedSmsText == nil {
      promptSource = spatial
    } else {
      promptSource = effectiveRawText
    }
    let compactText = compactOcrTextForAi(promptSource, maxChars: ocrMaxChars)

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 0,
        progress: 0.20,
        title: canAttemptVision ? "AI 视觉统一识图中" : "AI 灵犀识别中",
        detail: canAttemptVision
          ? "已脱敏压缩截图，结合 \(compactText.count) 字版面文本（支持单笔与多笔）"
          : "已整理 \(compactText.count) 字原文（支持单笔与多笔）"
      )
    )

    let categorySpec = categories.map { "\($0.id):\($0.name)(\($0.type))" }.joined(separator: ", ")
    let methodSpec = paymentMethods.map { $0.name }.joined(separator: "、")
    let nowText = formatLocalDateTime(referenceNow)
    let habitHint = buildHabitAndFewShotHint(
      rawText: effectiveRawText,
      fallbackMerchant: localSingle.merchant,
      merchantRules: merchantRules,
      categories: categories
    )
    let hotfixBlock = buildHotfixPromptBlock(hotfix)
    let methodRule = config.preferAccountPaymentMethod
      ? "优先填实际扣款账户（如支付宝走浦发银行卡填“浦发银行”，花呗填“支付宝花呗”，微信支付分填“微信支付”），无具体银行卡再填平台；参考：\(methodSpec)"
      : "优先填支付平台通道（如“支付宝”“微信支付”），银行短信填对应银行；参考：\(methodSpec)"

    let systemPrompt = """
    中国消费与收款截屏统一解析器。请审阅截屏图片与辅助 OCR，识别屏幕中所有【已实际发生且归属我方】的收支记录（可能为 0 笔、1 笔或多笔）。
    严格只输出单个合法 JSON（无解释无 Markdown）：
    {"items":[{"amount":number,"type":"expense"|"income","merchant":string,"paymentMethod":string,"categoryId":string,"transactionTime":"YYYY-MM-DD HH:mm"|null,"note":string}],"reason":string}
    规则：
    1. 笔数判定：若屏幕无任何我方已完成的真实资金变动（如待支付页面、未点收款的「请收款/待确认收款/已过期/已退还」、别人互相转账的「已被接收」、群收款「你需支付/[你发起一笔群收款]」、非账单界面），必须返回 {"items":[],"reason":"简短中文原因"}；若为银行/运营商短信对话流，仅取最底部最新 1 条动账短信；若为账单列表、群聊多笔已收款或多张已付群收款卡片，请逐笔拆进 items（每笔 amount 必须 > 0）。
    2. amount：只取实际成交/实付/实收/本人已支付金额，严禁取优惠券/可抵/淘金币/立减/原价/预估/余额/可用额度/卡尾号、聊天普通数字或群收款标题汇总金额（如「2笔共68.45元」中绝不取 68.45，只取「你支付了17.12元」的 17.12）。
    3. type：严判资金流向！消费/付款/扣款/转出、群收款「你支付了XX元」、待对方收款/对方已收钱/已被接收/向对方转账/发出红包/申请退款按钮均填 "expense"；仅资金实际进入我方账户（已完成退款、我方已确认收款/来自XXX已收款、群收款发起人「已收到/已收齐」、银行转入/工资/报销/收益）才填 "income"。
    4. merchant：2-20字简短商户/事由/对方昵称（群聊已付群收款填「发起人名+群收款」；群聊已收款填付款人昵称；滴滴行程填「滴滴出行」；绝不填界面按钮、金额标签或广告语）。
    5. paymentMethod：\(methodRule)。
    6. categoryId 必须选其一且与 type 一致：\(categorySpec)。
    7. transactionTime：仅在有明确实际支付/收款/入账/下单时间时填写（缺年份按当前 \(nowText) 补全为过去时间），忽略状态栏时钟/有效期/上方旧消息日期，无则 null。\(habitHint)\(hotfixBlock)
    """

    let multiMaxTokens = min(3072, max(1024, ctxTokens / 2))
    let ignoredHints: Set<String> = [
      "HaiLedger", "hailedger", "SnapLedger", "snapledger", "snap_ledger",
      "海先生记账本", "海先生记账", "快捷指令", "Shortcuts", "shortcuts", "SpringBoard",
    ]
    let effectiveHint: String? = {
      guard let hint = sourceAppHint?.trimmingCharacters(in: .whitespacesAndNewlines),
            !hint.isEmpty,
            !ignoredHints.contains(hint) else { return nil }
      return hint
    }()
    let userPrompt: String
    if let hint = effectiveHint {
      userPrompt = "当前时间：\(nowText)\n来源：\(hint)\n\(compactText)"
    } else {
      userPrompt = "当前时间：\(nowText)\n\(compactText)"
    }

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 1,
        progress: 0.36,
        title: canAttemptVision ? "AI 视觉统一识图中" : "AI 灵犀识别中",
        detail: canAttemptVision
          ? "已发送脱敏截图与版面锚点，等待 \(modelLabel) 视觉识别…"
          : "已送出原文，正在等待 \(modelLabel) 推理…"
      )
    )

    var rawContent: String?
    var lastError: String?
    var usedVision = false
    var finalModelLabel = modelLabel

    if canAttemptVision, let jpegData = visionJpegData, let vUrl = visionUrl {
      let visionTimeout = preferAiCategory
        ? max(config.timeoutSeconds, 15)
        : min(10, max(config.timeoutSeconds, 5))
      let visionConfig = AiParserConfigDTO(
        enabled: true,
        baseUrl: config.effectiveVisionBaseUrl,
        apiKey: config.effectiveVisionApiKey,
        model: config.effectiveVisionModel,
        timeoutSeconds: visionTimeout,
        monthlyBudget: config.monthlyBudget,
        offsetRefundFromExpense: config.offsetRefundFromExpense,
        autoUseAi: true,
        aiFastTrack: false,
        autoConfirmMerchantThreshold: config.autoConfirmMerchantThreshold,
        paymentAccountPreference: config.paymentAccountPreference,
        contextWindowTokens: config.contextWindowTokens,
        useVisionForScreenshot: true,
        visionBaseUrl: config.visionBaseUrl,
        visionApiKey: config.visionApiKey,
        visionModel: config.visionModel
      )
      let isLegacyVlm = isLegacyStrictVisionModel(visionConfig.model)
      let visionPromptText: String
      if let hint = effectiveHint {
        visionPromptText = "请直接审阅截图（已做隐私打码）并结合下方辅助 OCR，提取屏幕中所有已完成的个人收支记录（0笔/1笔/多笔），忽略顶部广告/优惠券/待支付提示，只输出 {\"items\":[...],\"reason\":\"\"}。\n当前时间：\(nowText)\n来源：\(hint)\n辅助 OCR：\n\(compactText)"
      } else {
        visionPromptText = "请直接审阅截图（已做隐私打码）并结合下方辅助 OCR，提取屏幕中所有已完成的个人收支记录（0笔/1笔/多笔），忽略顶部广告/优惠券/待支付提示，只输出 {\"items\":[...],\"reason\":\"\"}。\n当前时间：\(nowText)\n辅助 OCR：\n\(compactText)"
      }
      let b64 = jpegData.base64EncodedString()
      let multimodalContent: [[String: Any]] = [
        ["type": "text", "text": visionPromptText],
        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]],
      ]
      let visionOutcome = await postChatCompletionWithFallback(
        url: vUrl,
        config: visionConfig,
        systemPrompt: systemPrompt,
        userContent: multimodalContent,
        maxTokens: isLegacyVlm ? 768 : 1024,
        forcePlain: isLegacyVlm,
        isVisionCall: true,
        deadline: deadline,
        trace: trace,
        onRetryStage: { reason in
          await onStage?(
            SwiftAiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: "AI 视觉统一识图中",
              detail: reason
            )
          )
        }
      )
      if let content = visionOutcome.content, !content.isEmpty {
        rawContent = content
        usedVision = true
        finalModelLabel = visionConfig.model.isEmpty ? modelLabel : visionConfig.model
      } else if visionOutcome.visionUnsupported {
        cacheVisionUnsupportedKey(visionCacheKey)
        lastError = visionOutcome.errorReason
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 1,
            progress: 0.56,
            title: "AI 灵犀识别中",
            detail: "当前视觉模型拒收图片，已自动切换纯文本 OCR 推理…"
          )
        )
      } else {
        lastError = visionOutcome.errorReason
      }
    }

    let remainingBeforeText = deadline.map { $0.timeIntervalSinceNow } ?? 20.0
    if (rawContent == nil || rawContent?.isEmpty == true),
       config.hasCredentials,
       (!canAttemptVision || isVisionUnsupportedCached(visionCacheKey)),
       remainingBeforeText >= 3.5 {
      finalModelLabel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
      if finalModelLabel.isEmpty { finalModelLabel = "当前模型" }
      let textOutcome = await postChatCompletionWithFallback(
        url: url,
        config: config,
        systemPrompt: systemPrompt,
        userContent: userPrompt,
        maxTokens: multiMaxTokens,
        deadline: deadline,
        trace: trace,
        onRetryStage: { reason in
          await onStage?(
            SwiftAiParseStage(
              stepIndex: 1,
              progress: 0.62,
              title: "AI 灵犀识别中",
              detail: reason
            )
          )
        }
      )
      rawContent = textOutcome.content
      lastError = textOutcome.errorReason ?? lastError
    }

    var jsonObj = rawContent.flatMap { extractJsonObject(from: $0) }
    let remainingBeforeRetry = deadline.map { $0.timeIntervalSinceNow } ?? 15.0
    if jsonObj == nil, rawContent != nil, config.hasCredentials, remainingBeforeRetry >= 4.0 {
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 1,
          progress: 0.70,
          title: "AI 灵犀识别中",
          detail: "返回结构不完整，正在用直出 JSON 模式重试…"
        )
      )
      let retryOutcome = await postChatCompletionWithFallback(
        url: url,
        config: config,
        systemPrompt: systemPrompt + "\n注意：严禁输出思考过程或解释，只返回 {\"items\":[...],\"reason\":\"\"}。",
        userContent: userPrompt,
        maxTokens: multiMaxTokens,
        forcePlain: true,
        deadline: deadline
      )
      if let retryContent = retryOutcome.content, !retryContent.isEmpty {
        jsonObj = extractJsonObject(from: retryContent)
      }
      if jsonObj == nil {
        lastError = retryOutcome.errorReason ?? "模型返回格式非合法 JSON"
      }
    }

    guard let finalJson = jsonObj else {
      let reason = lastError ?? "AI 暂未返回结果"
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: "已保留本地结果",
          detail: reason,
          isCompleted: true,
          isFallback: true
        )
      )
      return (nil, reason)
    }

    await onStage?(
      SwiftAiParseStage(
        stepIndex: 2,
        progress: 0.88,
        title: usedVision ? "AI 视觉核对中" : "AI 灵犀识别中",
        detail: "已收到回复，正在核对金额、商户与用途…"
      )
    )

    let elapsedSec = Date().timeIntervalSince(startedAt)
    let modePrefix = usedVision ? "视觉 · " : ""
    let baseDiag = "\(modePrefix)\(String(format: "%.1fs", elapsedSec)) · \(finalModelLabel)"
    let reasonText = (finalJson["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

    let rawList = (finalJson["items"] ?? finalJson["transactions"] ?? finalJson["records"]) as? [Any]
    if let rawList {
      let rawDicts = rawList.compactMap { $0 as? [String: Any] }
      if rawDicts.isEmpty {
        let emptyMsg = reasonText.isEmpty ? "AI 判定当前截屏暂无已完成的个人账单。" : reasonText
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: usedVision ? "AI 视觉识图完成" : "AI 识别完成",
            detail: "0 笔可入账 · \(emptyMsg)",
            isCompleted: true,
            isFallback: false
          )
        )
        return (
          SwiftScreenshotParseResult(
            items: [],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: "\(baseDiag) · 0 笔",
            emptyReason: emptyMsg
          ),
          nil
        )
      }

      if rawDicts.count == 1 {
        let singleDecoded = decodeAiItem(
          jsonObj: rawDicts[0],
          rawText: effectiveRawText,
          categories: categories,
          paymentMethods: paymentMethods,
          now: referenceNow,
          fallback: localSingle,
          merchantRules: merchantRules,
          preferAccount: config.preferAccountPaymentMethod,
          preferAiCategory: preferAiCategory,
          isMultiItem: false,
          hotfix: hotfix
        )
        if let amt = singleDecoded.amount, amt > 0 {
          let stamped = SwiftParsedPayment(
            amount: singleDecoded.amount,
            type: singleDecoded.type,
            merchant: singleDecoded.merchant,
            paymentMethod: singleDecoded.paymentMethod,
            suggestedCategoryId: singleDecoded.suggestedCategoryId,
            transactionTime: singleDecoded.transactionTime,
            note: singleDecoded.note,
            usedAi: true,
            diagnostic: baseDiag
          )
          let catName = categories.first(where: { $0.id == stamped.suggestedCategoryId })?.name ?? stamped.suggestedCategoryId
          await onStage?(
            SwiftAiParseStage(
              stepIndex: 3,
              progress: 1.0,
              title: usedVision ? "AI 视觉识图完成" : "AI 识别完成",
              detail: "\(stamped.merchant) · \(catName)（\(String(format: "%.1fs", elapsedSec))）",
              isCompleted: true,
              isFallback: false
            )
          )
          return (
            SwiftScreenshotParseResult(
              items: [stamped],
              usedAi: true,
              usedVision: usedVision,
              diagnostic: baseDiag
            ),
            nil
          )
        }
        if !reasonText.isEmpty {
          return (
            SwiftScreenshotParseResult(
              items: [],
              usedAi: true,
              usedVision: usedVision,
              diagnostic: "\(baseDiag) · 0 笔",
              emptyReason: reasonText
            ),
            nil
          )
        }
        return (nil, "AI 未提取到有效金额")
      }

      var parsedItems: [SwiftParsedPayment] = []
      var seenKeys = Set<String>()
      for raw in rawDicts {
        let decoded = decodeAiItem(
          jsonObj: raw,
          rawText: effectiveRawText,
          categories: categories,
          paymentMethods: paymentMethods,
          now: referenceNow,
          fallback: nil,
          merchantRules: merchantRules,
          preferAccount: config.preferAccountPaymentMethod,
          preferAiCategory: preferAiCategory,
          isMultiItem: true,
          hotfix: hotfix
        )
        guard let amt = decoded.amount, amt > 0 else { continue }
        let stamped = SwiftParsedPayment(
          amount: amt,
          type: decoded.type,
          merchant: decoded.merchant,
          paymentMethod: decoded.paymentMethod,
          suggestedCategoryId: decoded.suggestedCategoryId,
          transactionTime: decoded.transactionTime,
          note: decoded.note,
          usedAi: true,
          diagnostic: baseDiag
        )
        let tsKey = Int(stamped.transactionTime?.timeIntervalSince1970 ?? 0)
        let dedupKey = "\(stamped.type)|\(String(format: "%.2f", amt))|\(stamped.merchant)|\(tsKey)"
        if seenKeys.insert(dedupKey).inserted {
          parsedItems.append(stamped)
        }
      }
      if parsedItems.isEmpty {
        if !reasonText.isEmpty {
          return (
            SwiftScreenshotParseResult(
              items: [],
              usedAi: true,
              usedVision: usedVision,
              diagnostic: "\(baseDiag) · 0 笔",
              emptyReason: reasonText
            ),
            nil
          )
        }
        return (nil, "AI 多笔结果中无有效金额")
      }
      await onStage?(
        SwiftAiParseStage(
          stepIndex: 3,
          progress: 1.0,
          title: usedVision ? "AI 视觉识图完成" : "AI 识别完成",
          detail: "已识别 \(parsedItems.count) 笔账单（\(String(format: "%.1fs", elapsedSec))）",
          isCompleted: true,
          isFallback: false
        )
      )
      return (
        SwiftScreenshotParseResult(
          items: parsedItems,
          usedAi: true,
          usedVision: usedVision,
          diagnostic: "\(baseDiag) · \(parsedItems.count) 笔"
        ),
        nil
      )
    }

    // 兼容较弱模型忽略 items 包装、直接输出单笔 JSON 的情况
    if finalJson["amount"] != nil || finalJson["merchant"] != nil {
      let singleDecoded = decodeAiItem(
        jsonObj: finalJson,
        rawText: effectiveRawText,
        categories: categories,
        paymentMethods: paymentMethods,
        now: referenceNow,
        fallback: localSingle,
        merchantRules: merchantRules,
        preferAccount: config.preferAccountPaymentMethod,
        preferAiCategory: preferAiCategory,
        isMultiItem: false,
        hotfix: hotfix
      )
      if let amt = singleDecoded.amount, amt > 0 {
        let stamped = SwiftParsedPayment(
          amount: amt,
          type: singleDecoded.type,
          merchant: singleDecoded.merchant,
          paymentMethod: singleDecoded.paymentMethod,
          suggestedCategoryId: singleDecoded.suggestedCategoryId,
          transactionTime: singleDecoded.transactionTime,
          note: singleDecoded.note,
          usedAi: true,
          diagnostic: baseDiag
        )
        let catName = categories.first(where: { $0.id == stamped.suggestedCategoryId })?.name ?? stamped.suggestedCategoryId
        await onStage?(
          SwiftAiParseStage(
            stepIndex: 3,
            progress: 1.0,
            title: usedVision ? "AI 视觉识图完成" : "AI 识别完成",
            detail: "\(stamped.merchant) · \(catName)（\(String(format: "%.1fs", elapsedSec))）",
            isCompleted: true,
            isFallback: false
          )
        )
        return (
          SwiftScreenshotParseResult(
            items: [stamped],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: baseDiag
          ),
          nil
        )
      }
      if !reasonText.isEmpty {
        return (
          SwiftScreenshotParseResult(
            items: [],
            usedAi: true,
            usedVision: usedVision,
            diagnostic: "\(baseDiag) · 0 笔",
            emptyReason: reasonText
          ),
          nil
        )
      }
    }

    return (nil, "模型返回 JSON 缺少 items 或 amount 字段")
  }

  private func unwrapSingleJsonObject(_ obj: [String: Any]?) -> [String: Any]? {
    guard let obj else { return nil }
    if obj["amount"] != nil || obj["merchant"] != nil { return obj }
    if let items = (obj["items"] ?? obj["data"] ?? obj["results"]) as? [[String: Any]],
       let first = items.first {
      return first
    }
    return obj
  }

  private func parseMultipleWithAi(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO],
    config: AiParserConfigDTO,
    referenceNow: Date,
    merchantRules: [String: String]
  ) async -> [SwiftParsedPayment]? {
    guard let url = resolveChatCompletionsUrl(baseUrl: config.baseUrl) else { return nil }

    let categorySpec = categories.map { "\($0.id):\($0.name)(\($0.type))" }.joined(separator: ", ")
    let methodSpec = paymentMethods.map { $0.name }.joined(separator: "、")
    let nowText = formatLocalDateTime(referenceNow)
    let habitHint = buildHabitAndFewShotHint(
      rawText: rawText,
      fallbackMerchant: "",
      merchantRules: merchantRules,
      categories: categories
    )
    let systemPrompt = """
    你是中国消费与收款账单解析助手。用户可能会用一句话描述多笔收支，或上传含多笔已收款的微信/QQ/支付宝群聊或单聊截图。
    请只输出一个合法 JSON 对象，格式为 {"items": [ ... ]}，不要包含任何多余解释或 Markdown。
    重要规则：
    - 聊天收款截图严格遵守「要我收了才算」：只提取我方已确认收款的项（含「已收款/已收钱/已存入零钱/收款成功/收款到账/红包已领取」），绝不记录未收款的「请收款/待确认收款/已过期/已退还」和别人互相转账的「已被接收」；同一笔转账成对出现的「已被接收」和「已收款」只记 1 笔；忽略聊天普通数字（如“一共143”）。
    - 群聊多笔收款请逐笔拆成多条 "income"，每条 merchant 填「来自XXX的」中的对应付款人昵称；单聊收款填顶部对方昵称。
    - 群聊多笔微信「群收款」卡片只提取含「你支付了XX元 / 你已支付XX元」的我方已付支出("expense")，每条 merchant 填「发起人名+群收款」（如「王五群收款」），严禁把标题汇总金额（如「2笔共68.45元」）、未付提示（「群收款，你需支付」）或他人付款提示（「XXX支付了YYY发起的群收款」）记入账单。
    items 数组中每一项字段要求：
    - amount: number（实际金额，必须 > 0）
    - type: "expense" 或 "income"（严禁把「待XXX收款 / 对方未收款将退还给你 / 提醒对方收款 / 对方已收钱 / 已被接收 / 向XXX转账 / 消费入账」误判为 income；仅资金实际进入我方账户才填 "income"）
    - merchant: string（简短清晰的商户或事由，2-20字）
    - paymentMethod: string（从用户支付途径中选最匹配的一个：\(methodSpec)；未提及则填“其他支付”）
    - categoryId: string（必须从给定分类 id 中选最合适的一个：\(categorySpec)）
    - transactionTime: string 或 null（格式 "YYYY-MM-DD HH:mm"，结合当前时间 \(nowText) 解析昨天/前天/具体日期，未提及则填 null）
    - note: string（简短备注，可为空字符串）\(habitHint)
    """

    let ctxTokens = config.effectiveContextWindowTokens
    let multiMaxChars = ctxTokens >= 100_000 ? 4000 : (ctxTokens >= 32_000 ? 2400 : 1500)
    let compactMultiText = compactOcrTextForAi(rawText, maxChars: multiMaxChars)
    let userPrompt = "当前时间：\(nowText)\n请拆分并解析以下记账内容：\n\(compactMultiText)"
    let multiOutcome = await postChatCompletionWithFallback(
      url: url,
      config: config,
      systemPrompt: systemPrompt,
      userContent: userPrompt,
      maxTokens: min(3072, max(1024, ctxTokens / 2))
    )
    guard let content = multiOutcome.content,
    let jsonObj = extractJsonObject(from: content),
    let rawItems = jsonObj["items"] as? [[String: Any]] else {
      return nil
    }

    return rawItems.compactMap { raw in
      let item = decodeAiItem(
        jsonObj: raw,
        rawText: rawText,
        categories: categories,
        paymentMethods: paymentMethods,
        now: referenceNow,
        fallback: nil,
        merchantRules: merchantRules,
        preferAccount: config.preferAccountPaymentMethod,
        isMultiItem: true
      )
      guard let amt = item.amount, amt > 0 else { return nil }
      return item
    }
  }

  private func resolveChatCompletionsUrl(baseUrl: String) -> URL? {
    var base = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    while base.hasSuffix("/") { base.removeLast() }
    let endpointString = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
    return URL(string: endpointString)
  }

  private func postChatCompletionWithFallback(
    url: URL,
    config: AiParserConfigDTO,
    systemPrompt: String,
    userContent: Any,
    maxTokens: Int,
    forcePlain: Bool = false,
    isVisionCall: Bool = false,
    deadline: Date? = nil,
    trace: DiagnosticRunTrace? = nil,
    onRetryStage: (@Sendable (String) async -> Void)? = nil
  ) async -> (content: String?, errorReason: String?, visionUnsupported: Bool) {
    let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let lowerUrl = config.baseUrl.lowercased()
    let lowerModel = modelName.lowercased()
    let isLegacyVlm = isLegacyStrictVisionModel(lowerModel)
    let effectiveMaxTokens = (isVisionCall && isLegacyVlm && maxTokens > 1024) ? 512 : maxTokens

    let basePayload: [String: Any] = [
      "model": modelName,
      "temperature": 0,
      "max_tokens": effectiveMaxTokens,
      "messages": [
        ["role": "system", "content": systemPrompt],
        ["role": "user", "content": userContent],
      ],
    ]

    var enhancedPayload = basePayload
    if !isLegacyVlm {
      enhancedPayload["response_format"] = ["type": "json_object"]
      if lowerUrl.contains("dashscope.aliyuncs.com")
        || lowerModel.contains("qwen3")
        || lowerModel.contains("qwen-plus")
        || lowerModel.contains("qwen-flash") {
        enhancedPayload["enable_thinking"] = false
      } else if lowerUrl.contains("open.bigmodel.cn")
        || lowerModel.hasPrefix("glm-4.5")
        || lowerModel.hasPrefix("glm-4.6")
        || lowerModel.hasPrefix("glm-5")
        || lowerUrl.contains("volces.com")
        || lowerModel.contains("doubao-seed") {
        enhancedPayload["thinking"] = ["type": "disabled"]
      } else if lowerModel.contains("flash")
        || lowerModel.contains("gemini")
        || lowerModel.contains("deepseek") {
        enhancedPayload["reasoning_effort"] = "none"
      }
    }

    let cacheKey = "\(url.absoluteString)|\(modelName)\(isVisionCall ? "|vision" : "")"
    let usePlainDirectly = forcePlain || isLegacyVlm || isPlainFallbackCached(cacheKey)
    let firstPayload = usePlainDirectly ? basePayload : enhancedPayload
    let firstAttempt = await sendChatRequest(
      url: url,
      payload: firstPayload,
      config: config,
      isVisionCall: isVisionCall,
      deadline: deadline,
      trace: trace
    )
    if let content = firstAttempt.content, !content.isEmpty {
      return (content, nil, false)
    }
    if isVisionCall && looksLikeVisionUnsupportedError(statusCode: firstAttempt.statusCode, errorReason: firstAttempt.errorReason) {
      return (nil, firstAttempt.errorReason, true)
    }
    // 超时或断网（statusCode == 0）或剩余预算不足绝不二次重试
    let remaining = deadline.map { $0.timeIntervalSinceNow } ?? 15.0
    let shouldRetryPlain = !usePlainDirectly
      && remaining >= 3.5
      && (firstAttempt.statusCode == 400
        || firstAttempt.statusCode == 422
        || (200...299).contains(firstAttempt.statusCode))
    let shouldRetryReasoning = firstAttempt.truncatedByReasoning
      && remaining >= 3.5
      && (200...299).contains(firstAttempt.statusCode)
    if shouldRetryPlain || shouldRetryReasoning {
      if firstAttempt.truncatedByReasoning {
        await onRetryStage?("模型思考耗时较长，切换直出模式重试…")
      } else {
        await onRetryStage?("接口不支持扩展参数，切换兼容模式重试…")
      }
      var retryPayload = basePayload
      if firstAttempt.truncatedByReasoning {
        retryPayload["max_tokens"] = isLegacyVlm ? effectiveMaxTokens : max(effectiveMaxTokens, 4096)
        retryPayload["messages"] = [
          ["role": "system", "content": systemPrompt + "\n请直接输出最终 JSON，不要展开冗长推理。"],
          ["role": "user", "content": userContent],
        ]
      }
      let secondAttempt = await sendChatRequest(
        url: url,
        payload: retryPayload,
        config: config,
        isVisionCall: isVisionCall,
        deadline: deadline,
        trace: trace
      )
      if let content = secondAttempt.content, !content.isEmpty {
        if !usePlainDirectly {
          cachePlainFallbackKey(cacheKey)
        }
        return (content, nil, false)
      }
      if isVisionCall && looksLikeVisionUnsupportedError(statusCode: secondAttempt.statusCode, errorReason: secondAttempt.errorReason) {
        return (nil, secondAttempt.errorReason, true)
      }
      return (nil, secondAttempt.errorReason ?? firstAttempt.errorReason, false)
    }
    return (nil, firstAttempt.errorReason, false)
  }

  private func sendChatRequest(
    url: URL,
    payload: [String: Any],
    config: AiParserConfigDTO,
    isVisionCall: Bool = false,
    deadline: Date? = nil,
    trace: DiagnosticRunTrace? = nil
  ) async -> (statusCode: Int, content: String?, truncatedByReasoning: Bool, errorReason: String?) {
    guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
      trace?.error("ai_http_encode_error", "AI 请求 JSON 编码失败")
      return (0, nil, false, "请求参数编码失败")
    }
    var timeoutSec = Double(max(3, min(config.timeoutSeconds, 30)))
    if let deadline {
      let remaining = deadline.timeIntervalSinceNow
      if remaining < 2.5 {
        trace?.warn("ai_http_budget_exhausted", "AI 超时预算已用尽（剩余 \(String(format: "%.1fs", remaining))）")
        return (0, nil, false, "识别超时预算已用尽")
      }
      timeoutSec = min(timeoutSec, remaining)
    }
    let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let hostLabel = url.host ?? "custom-host"
    let bodyKB = (bodyData.count + 512) / 1024
    trace?.step(
      "ai_http_start",
      "发起 AI 请求（\(isVisionCall ? "视觉" : "文本") · \(modelName) · 限时 \(Int(timeoutSec.rounded()))s）",
      meta: [
        "mode": isVisionCall ? "vision" : "text",
        "model": modelName,
        "host": hostLabel,
        "bodyKB": "\(bodyKB)",
        "timeoutSec": "\(Int(timeoutSec.rounded()))",
      ]
    )

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = timeoutSec
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(
      "Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
      forHTTPHeaderField: "Authorization"
    )
    request.httpBody = bodyData

    // 使用带严格总时限（timeoutIntervalForResource）的短生命周期 ephemeral session：
    // 1) 杜绝后台恢复后 URLSession.shared 复用失效连接池报 -1005；
    // 2) 杜绝代理服务器慢速响应导致 URLSession.shared 忽略单包超时无限挂死；
    // 3) 关闭 urlCache 避免大体积 Base64 视觉请求驻留后台内存。
    let sessionConfig = URLSessionConfiguration.ephemeral
    sessionConfig.waitsForConnectivity = false
    sessionConfig.timeoutIntervalForRequest = timeoutSec
    sessionConfig.timeoutIntervalForResource = timeoutSec + 1.5
    sessionConfig.urlCache = nil
    sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: sessionConfig)
    defer { session.finishTasksAndInvalidate() }

    let httpStartedAt = Date()
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let urlErr as URLError {
      let costMs = Int((Date().timeIntervalSince(httpStartedAt) * 1000.0).rounded())
      let reason: String
      switch urlErr.code {
      case .timedOut:
        reason = "请求超时（\(Int(timeoutSec.rounded()))s）"
      case .notConnectedToInternet, .networkConnectionLost:
        reason = "当前无网络连接"
      case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
        reason = "无法连接 AI 接口地址"
      default:
        reason = "网络异常（\(urlErr.code.rawValue)）"
      }
      trace?.warn(
        "ai_http_error",
        "AI 请求失败：\(reason)（\(costMs)ms）",
        meta: ["errCode": "\(urlErr.code.rawValue)", "httpMs": "\(costMs)"]
      )
      return (0, nil, false, reason)
    } catch {
      let costMs = Int((Date().timeIntervalSince(httpStartedAt) * 1000.0).rounded())
      trace?.warn(
        "ai_http_error",
        "AI 网络请求失败：\(error.localizedDescription)（\(costMs)ms）",
        meta: ["httpMs": "\(costMs)"]
      )
      return (0, nil, false, "网络请求失败")
    }

    let costMs = Int((Date().timeIntervalSince(httpStartedAt) * 1000.0).rounded())
    guard let httpResponse = response as? HTTPURLResponse else {
      trace?.warn("ai_http_error", "未收到有效 HTTP 响应（\(costMs)ms）")
      return (0, nil, false, "未收到有效 HTTP 响应")
    }
    guard (200...299).contains(httpResponse.statusCode) else {
      var detail = "HTTP \(httpResponse.statusCode)"
      if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let errObj = root["error"] as? [String: Any],
         let msg = errObj["message"] as? String,
         !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let short = String(msg.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        detail = "HTTP \(httpResponse.statusCode)（\(short)）"
      } else if httpResponse.statusCode == 401 {
        detail = "HTTP 401（API Key 无效）"
      } else if httpResponse.statusCode == 429 {
        detail = "HTTP 429（请求限流或余额不足）"
      }
      trace?.warn(
        "ai_http_error",
        "AI 返回错误：\(detail)（\(costMs)ms）",
        meta: ["status": "\(httpResponse.statusCode)", "httpMs": "\(costMs)"]
      )
      return (httpResponse.statusCode, nil, false, detail)
    }
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let choices = root["choices"] as? [[String: Any]],
          let message = choices.first?["message"] as? [String: Any] else {
      trace?.warn("ai_http_error", "AI 接口返回数据结构异常（HTTP \(httpResponse.statusCode) · \(costMs)ms）")
      return (httpResponse.statusCode, nil, false, "接口返回数据结构异常")
    }
    if let content = extractMessageText(message["content"]), !content.isEmpty {
      trace?.step(
        "ai_http_done",
        "AI 响应成功（HTTP \(httpResponse.statusCode) · \(costMs)ms · \(content.count) 字）",
        meta: ["status": "\(httpResponse.statusCode)", "httpMs": "\(costMs)", "respChars": "\(content.count)"]
      )
      return (httpResponse.statusCode, content, false, nil)
    }
    let reasoning = extractMessageText(message["reasoning_content"] ?? message["reasoning"])
    let truncated = reasoning != nil && !(reasoning ?? "").isEmpty
    trace?.warn(
      "ai_http_empty",
      truncated ? "AI 思考输出被截断正文为空（\(costMs)ms）" : "AI 返回正文为空（\(costMs)ms）",
      meta: ["status": "\(httpResponse.statusCode)", "httpMs": "\(costMs)"]
    )
    return (
      httpResponse.statusCode,
      nil,
      truncated,
      truncated ? "模型思考输出被截断，正文为空" : "模型返回内容为空"
    )
  }

  private func extractMessageText(_ raw: Any?) -> String? {
    if let str = raw as? String {
      let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let parts = raw as? [Any] {
      var texts: [String] = []
      for item in parts {
        if let str = item as? String {
          let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
          if !t.isEmpty { texts.append(t) }
        } else if let dict = item as? [String: Any],
                  let str = (dict["text"] ?? dict["content"]) as? String {
          let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
          if !t.isEmpty { texts.append(t) }
        }
      }
      let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      return joined.isEmpty ? nil : joined
    }
    return nil
  }

  private func crossValidateType(
    aiType: String,
    rawText: String,
    isMultiItem: Bool = false
  ) -> String {
    if isMultiItem || rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return aiType
    }
    let decision = detectTypeDecision(rawText)
    if decision.isDefinitive {
      return decision.type
    }
    return aiType
  }

  private func decodeAiItem(
    jsonObj: [String: Any],
    rawText: String,
    categories: [ExpenseCategoryDTO],
    paymentMethods: [PaymentMethodDTO] = LedgerStoreBridge.defaultPaymentMethods,
    now: Date,
    fallback: SwiftParsedPayment?,
    merchantRules: [String: String],
    preferAccount: Bool = true,
    preferAiCategory: Bool = false,
    isMultiItem: Bool = false,
    hotfix: ParserHotfixDTO = ParserHotfixDTO()
  ) -> SwiftParsedPayment {
    let aiType = (jsonObj["type"] as? String) == "income" ? "income" : "expense"
    let type = crossValidateType(
      aiType: aiType,
      rawText: rawText,
      isMultiItem: isMultiItem
    )
    let aiAmount: Double?
    if let num = jsonObj["amount"] as? Double, num > 0 {
      aiAmount = num
    } else if let num = jsonObj["amount"] as? NSNumber, num.doubleValue > 0 {
      aiAmount = num.doubleValue
    } else if let str = jsonObj["amount"] as? String, let parsed = Double(str), parsed > 0 {
      aiAmount = parsed
    } else {
      aiAmount = nil
    }
    let finalAmount = crossValidateAmount(
      aiAmount: aiAmount,
      localAmount: fallback?.amount,
      rawText: rawText,
      extraNoiseWords: hotfix.effectiveExtraNoiseWords
    )

    let rawMerchant = (jsonObj["merchant"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let merchant = rawMerchant.isEmpty ? (fallback?.merchant ?? "日常消费") : rawMerchant

    let rawMethod = (jsonObj["paymentMethod"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let paymentMethod = normalizePaymentMethodName(
      rawMethod,
      availableMethods: paymentMethods,
      fallbackMethod: fallback?.paymentMethod,
      rawText: rawText,
      preferAccount: preferAccount
    )

    let requestedCatId = (jsonObj["categoryId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let requestedValidId = categories.first(where: { $0.id == requestedCatId && $0.type == type })?.id
    let normKey = LedgerStoreBridge.normalizeMerchantKey(merchant)
    let learnedCatId: String? = normKey.isEmpty ? nil : merchantRules[normKey]
    let learnedValidId: String? = (learnedCatId != nil && learnedCatId != "other")
      ? categories.first(where: { $0.id == learnedCatId && $0.type == type })?.id
      : nil
    let resolvedCategoryId = (preferAiCategory
      ? (requestedValidId ?? learnedValidId)
      : (learnedValidId ?? requestedValidId))
      ?? inferCategoryId(
        merchant: merchant,
        text: "\(merchant) \(rawText)",
        type: type,
        categories: categories,
        merchantRules: merchantRules
      )

    let aiNote = (jsonObj["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fbNote = (fallback?.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let mergedNote: String
    if aiNote.isEmpty {
      mergedNote = fbNote
    } else if fbNote.isEmpty || aiNote.contains(fbNote) {
      mergedNote = aiNote
    } else {
      let extraParts = fbNote
        .components(separatedBy: " · ")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && !aiNote.contains($0) }
      mergedNote = extraParts.isEmpty ? aiNote : "\(aiNote) · \(extraParts.joined(separator: " · "))"
    }
    let aiTransactionTime = parseAiDateTime(jsonObj["transactionTime"] as? String, now: now)

    return applyHotfix(
      SwiftParsedPayment(
        amount: finalAmount,
        type: type,
        merchant: merchant,
        paymentMethod: paymentMethod,
        suggestedCategoryId: resolvedCategoryId,
        transactionTime: aiTransactionTime ?? fallback?.transactionTime,
        note: mergedNote,
        usedAi: true
      ),
      hotfix: hotfix,
      categories: categories,
      rawText: isMultiItem ? "" : rawText
    )
  }

  private func crossValidateAmount(
    aiAmount: Double?,
    localAmount: Double?,
    rawText: String,
    extraNoiseWords: [String] = []
  ) -> Double? {
    guard let aiVal = aiAmount, aiVal > 0 else { return localAmount }
    guard let localVal = localAmount, localVal > 0 else { return aiVal }
    if abs(aiVal - localVal) < 0.005 { return aiVal }
    if appearsInNoiseContext(text: rawText, amount: aiVal, extraNoiseWords: extraNoiseWords),
       !appearsInNoiseContext(text: rawText, amount: localVal, extraNoiseWords: extraNoiseWords) {
      return localVal
    }
    return aiVal
  }

  private func formatWithThousandsComma(_ numericText: String) -> String {
    let parts = numericText.components(separatedBy: ".")
    let intPart = parts[0]
    guard intPart.count > 3 else { return numericText }
    let chars = Array(intPart)
    var out = ""
    for i in 0..<chars.count {
      if i > 0 && (chars.count - i) % 3 == 0 {
        out.append(",")
      }
      out.append(chars[i])
    }
    return parts.count > 1 ? "\(out).\(parts[1])" : out
  }

  private func appearsInNoiseContext(
    text: String,
    amount: Double,
    extraNoiseWords: [String] = []
  ) -> Bool {
    let fixed2 = String(format: "%.2f", amount)
    var needleSet: Set<String> = [fixed2, formatWithThousandsComma(fixed2)]
    if amount == amount.rounded(.towardZero) {
      let compact = "\(Int(amount))"
      needleSet.insert(compact)
      needleSet.insert(formatWithThousandsComma(compact))
    }
    let noiseWords = [
      "余额", "可用额度", "剩余额度", "原价", "优惠", "立减", "满减", "尾号", "卡号",
      "可抵", "最高抵", "无门槛", "优惠券", "话费券", "淘金币", "总预估", "预估费用", "共¥", "笔共",
    ] + extraNoiseWords
    let ns = text as NSString
    for needle in needleSet {
      var searchStart = 0
      while searchStart < ns.length {
        let range = ns.range(
          of: needle,
          options: [],
          range: NSRange(location: searchStart, length: ns.length - searchStart)
        )
        if range.location == NSNotFound { break }
        let left = max(0, range.location - 16)
        let rawPrefix = ns.substring(with: NSRange(location: left, length: range.location - left))
        let prefix = rawPrefix.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        let isCardTail = firstMatch(in: prefix, pattern: "(?:尾号|卡号)[:：]?$") != nil
        let isGroupSplitTotal = firstMatch(in: prefix, pattern: "共[¥￥]?$") != nil
        let isOtherNoise = noiseWords.contains { $0 != "尾号" && $0 != "卡号" && prefix.contains($0) }
        if isCardTail || isGroupSplitTotal || isOtherNoise {
          return true
        }
        searchStart = range.location + range.length
      }
    }
    return false
  }

  private func hasConcreteMerchantLexiconHit(_ merchant: String) -> Bool {
    let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          LedgerStoreBridge.isLearnableMerchant(trimmed),
          !LedgerStoreBridge.isMultiCategoryPlatform(trimmed) else {
      return false
    }
    let lower = trimmed.lowercased()
    for keywords in categoryKeywords.values {
      for kw in keywords {
        let k = kw.lowercased()
        if k.count >= 2 && lower.contains(k) {
          return true
        }
      }
    }
    return false
  }

  private func isComplexPageForFastTrack(_ rawText: String) -> Bool {
    firstMatch(
      in: rawText,
      pattern: "淘金币|限时领取|可抵|无门槛|最高抵|猜你喜欢|为你推荐|安心权益|爆品团|超20分钟免单|百亿补贴|群收款|活动收款|均摊为|预估费用|实际费用|一口价|查看计价规则|费用明细|行程已结束|车费卫士|淘宝|天猫|京东|拼多多|抖音|美团|饿了么|闲鱼|得物|唯品会"
    ) != nil
  }

  private func shouldSkipAiForFastTrack(
    rawText: String,
    fallback: SwiftParsedPayment,
    config: AiParserConfigDTO,
    merchantRules: [String: String]
  ) -> Bool {
    guard config.effectiveAiFastTrack else { return false }
    guard let amt = fallback.amount, amt > 0 else { return false }
    guard LedgerStoreBridge.isLearnableMerchant(fallback.merchant) else { return false }
    let pm = fallback.paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !pm.isEmpty && pm != "其他支付" else { return false }
    guard detectTypeDecision(rawText).isDefinitive else { return false }
    let key = LedgerStoreBridge.normalizeMerchantKey(fallback.merchant)
    if !key.isEmpty, let remembered = merchantRules[key], !remembered.isEmpty, remembered != "other" {
      return true
    }
    if isComplexPageForFastTrack(rawText) {
      return false
    }
    if fallback.suggestedCategoryId != "other",
       !LedgerStoreBridge.isMultiCategoryPlatform(fallback.merchant),
       hasConcreteMerchantLexiconHit(fallback.merchant) {
      return true
    }
    return false
  }

  private func compactOcrTextForAi(_ rawText: String, maxChars: Int = 1800) -> String {
    let sanitized = sanitizeOcrText(rawText)
    let skipPattern = "^(?:对此订单有疑问|对订单有疑问|查看往来记录|账单服务|账单管理|交易服务|发起群收款|本服务由财付通提供|返回商家|常见问题|联系客服|申请开票|收单机构|标签和备注|完成|主页|留言|5G|4G|LTE|Wi-?Fi)$"
    let rawLines = sanitized
      .replacingOccurrences(of: "\r\n", with: "\n")
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && firstMatch(in: $0, pattern: skipPattern) == nil }
    let adCleaned = stripAdAndPromoLines(rawLines)
    let joined = adCleaned.joined(separator: "\n")
    if joined.count <= maxChars { return joined }
    let headLen = Int(Double(maxChars) * 0.56)
    let tailLen = max(200, maxChars - headLen - 20)
    return "\(joined.prefix(headLen))\n...(中间冗长内容已略)...\n\(joined.suffix(tailLen))"
  }

  private func buildHabitAndFewShotHint(
    rawText: String,
    fallbackMerchant: String,
    merchantRules: [String: String],
    categories: [ExpenseCategoryDTO]
  ) -> String {
    let defaultIds = Set(LedgerStoreBridge.defaultCategories.map { $0.id })
    var catById: [String: ExpenseCategoryDTO] = [:]
    for cat in categories { catById[cat.id] = cat }

    let querySource = fallbackMerchant.isEmpty ? rawText : fallbackMerchant
    let queryKey = LedgerStoreBridge.normalizeMerchantKey(querySource)
    let queryChars = Set(queryKey)

    var result = ""
    if !fallbackMerchant.isEmpty, !merchantRules.isEmpty {
      let exactKey = LedgerStoreBridge.normalizeMerchantKey(fallbackMerchant)
      if let catId = merchantRules[exactKey], let cat = catById[catId] {
        result += "\n6. 商户习惯：「\(fallbackMerchant)」历史归类为 \(cat.id):\(cat.name)，场景一致请优先沿用。"
      }
    }

    var candidates: [String: (merchant: String, catId: String, score: Int)] = [:]
    let recentTxs = Array(LedgerStoreBridge.shared.loadTransactions().prefix(60))
    for tx in recentTxs {
      if tx.categoryId == "other" || !LedgerStoreBridge.isLearnableMerchant(tx.merchant) {
        continue
      }
      guard let cat = catById[tx.categoryId] else { continue }
      let key = LedgerStoreBridge.normalizeMerchantKey(tx.merchant)
      if key.isEmpty || key == queryKey { continue }
      let overlap = key.filter { queryChars.contains($0) }.count
      let customBonus = defaultIds.contains(cat.id) ? 0 : 4
      let score = overlap * 10 + customBonus + 1
      if let prev = candidates[key] {
        if score > prev.score {
          candidates[key] = (tx.merchant, cat.id, score)
        }
      } else {
        candidates[key] = (tx.merchant, cat.id, score)
      }
    }

    for (ruleKey, catId) in merchantRules {
      if catId == "other" || ruleKey == queryKey { continue }
      guard let cat = catById[catId] else { continue }
      let overlap = ruleKey.filter { queryChars.contains($0) }.count
      let customBonus = defaultIds.contains(cat.id) ? 0 : 4
      let score = overlap * 10 + customBonus
      if let prev = candidates[ruleKey] {
        if score > prev.score {
          candidates[ruleKey] = (ruleKey, cat.id, score)
        }
      } else {
        candidates[ruleKey] = (ruleKey, cat.id, score)
      }
    }

    if !candidates.isEmpty {
      let top = candidates.values.sorted { $0.score > $1.score }.prefix(4)
      let items = top.compactMap { entry -> String? in
        guard let cat = catById[entry.catId] else { return nil }
        return "\(entry.merchant)→\(cat.id)(\(cat.name))"
      }
      if !items.isEmpty {
        result += "\n参考用户历史归类示例：" + items.joined(separator: "；")
      }
    }

    return result
  }

  private func formatLocalDateTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.string(from: date)
  }

  private func parseAiDateTime(_ raw: String?, now: Date) -> Date? {
    guard let raw else { return nil }
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned.lowercased() == "null" { return nil }

    let cal = gregorianCalendar()
    let maxFuture = now.addingTimeInterval(86400)
    let nowYear = cal.component(.year, from: now)
    var parsed: Date?

    if let match = firstMatch(
      in: cleaned,
      pattern: "^(\\d{4})[-/\\.](\\d{1,2})[-/\\.](\\d{1,2})(?:[T\\s]+(\\d{1,2}):(\\d{2})(?::(\\d{2}))?)?$"
    ) {
      let year = substring(cleaned, range: match.range(at: 1)).flatMap(Int.init)
      let month = substring(cleaned, range: match.range(at: 2)).flatMap(Int.init)
      let day = substring(cleaned, range: match.range(at: 3)).flatMap(Int.init)
      let hour = substring(cleaned, range: match.range(at: 4)).flatMap(Int.init) ?? 12
      let minute = substring(cleaned, range: match.range(at: 5)).flatMap(Int.init) ?? 0
      let second = substring(cleaned, range: match.range(at: 6)).flatMap(Int.init) ?? 0
      parsed = buildValidDateTime(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    } else {
      let isoWithFrac = ISO8601DateFormatter()
      isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      let isoPlain = ISO8601DateFormatter()
      isoPlain.formatOptions = [.withInternetDateTime]
      parsed = isoWithFrac.date(from: cleaned) ?? isoPlain.date(from: cleaned)
    }

    guard let result = parsed else { return nil }
    let year = cal.component(.year, from: result)
    guard year >= 2015, year <= nowYear + 1, result <= maxFuture else { return nil }
    return result
  }

  private func extractJsonObject(from raw: String) -> [String: Any]? {
    var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for pat in ["<think>[\\s\\S]*?</think>", "<think>[\\s\\S]*$"] {
      if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
        let full = NSRange(location: 0, length: (cleaned as NSString).length)
        cleaned = regex.stringByReplacingMatches(in: cleaned, options: [], range: full, withTemplate: "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    func tryDecode(_ str: String) -> [String: Any]? {
      guard let data = str.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return nil
      }
      return obj
    }

    // 1. 优先尝试 ```json ... ``` 代码块
    let fencedMatches = allMatches(in: cleaned, pattern: "(?i)```(?:json)?\\s*([\\s\\S]*?)```")
    for m in fencedMatches.reversed() {
      if let body = substring(cleaned, range: m.range(at: 1))?.trimmingCharacters(in: .whitespacesAndNewlines),
         let obj = tryDecode(body) {
        return obj
      }
    }

    // 2. 直接尝试整体解码
    if let whole = tryDecode(cleaned) {
      return whole
    }

    // 3. 平衡括号扫描提取首个合法 JSON 对象
    var depth = 0
    var inStr = false
    var escaped = false
    var objStart: String.Index?
    var idx = cleaned.startIndex
    while idx < cleaned.endIndex {
      let ch = cleaned[idx]
      if inStr {
        if escaped {
          escaped = false
        } else if ch == "\\" {
          escaped = true
        } else if ch == "\"" {
          inStr = false
        }
      } else {
        if ch == "\"" {
          inStr = true
        } else if ch == "{" {
          if depth == 0 { objStart = idx }
          depth += 1
        } else if ch == "}" {
          if depth > 0 {
            depth -= 1
            if depth == 0, let start = objStart {
              if let obj = tryDecode(String(cleaned[start...idx])) {
                return obj
              }
              objStart = nil
            }
          }
        }
      }
      idx = cleaned.index(after: idx)
    }
    return nil
  }

  // MARK: - Local Rule Helpers

  func isChatTransferScreen(_ text: String) -> Bool {
    let normalized = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "￥", with: "¥")
      .replacingOccurrences(of: "：", with: ":")
      .replacingOccurrences(of: "，", with: ",")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if firstMatch(in: normalized, pattern: "交易单号|商户单号|当前状态|账单详情|收款方全称|付款方式|支付方式") != nil {
      return false
    }
    let hasChatChrome = firstMatch(
      in: normalized,
      pattern: "可按住\\s*转文字|按住\\s*说话|通话时长|语音通话|视频通话|拍了拍"
    ) != nil
    let hasTransferBubble = firstMatch(
      in: normalized,
      pattern: "已被接收|已收款|已收钱|请收款|待确认收款|待收款|已退还|已过期|微信红包|QQ红包|转账|向你付款|给你转账|向.+转账|来自.+的"
    ) != nil
    let hasFromAndReceived = firstMatch(in: normalized, pattern: "来自[^\\n]{1,28}的") != nil
      && normalized.contains("已收款")
    let hasGroupTransfer = firstMatch(in: normalized, pattern: "向[^\\n]{1,20}转账") != nil
      && firstMatch(in: normalized, pattern: "已被接收|已收款|请收款|已退还|已过期") != nil
    return (hasChatChrome && hasTransferBubble)
      || (normalized.contains("已被接收") && normalized.contains("已收款"))
      || hasFromAndReceived
      || hasGroupTransfer
  }

  private func isPendingOutgoingTransfer(_ text: String) -> Bool {
    firstMatch(
      in: text,
      pattern: "待对方收款|待对方确认收款|等待对方收款|等待对方确认收款|提醒对方收款|对方未收款|(?:^|\\n)\\s*等?待(?![你我您])[^\\n¥￥:：]{1,28}(?:确认)?(?:收款|收钱|领取)\\s*(?:\\n|$)"
    ) != nil
  }

  private func hasOutgoingTransferCue(_ text: String) -> Bool {
    if isPendingOutgoingTransfer(text) { return true }
    let pattern = "扫二维码付款|二维码付款|扫码付款|扫码支付|向商家付款|商户消费|"
      + "对方已收钱|对方已收款|已存入对方零钱|已存入对方余额|已转入对方|对方已领取|已被对方领取|"
      + "(?:^|\\n)\\s*(?!(?:你|我|您|转账|微信|支付宝|QQ|红包|收款|扫码|二维码))[^\\n¥￥:：]{1,24}(?:已收钱|已收款)\\s*(?:\\n|$)|"
      + "你已转账|你发起了一笔转账|已转给对方|已付款给|已转出|"
      + "转账给(?![你我您])[^\\n]{1,24}|(?<!给)转给(?![你我您])[^\\n]{1,24}|"
      + "向(?![你我您])[^\\n]{1,24}(?:付款|支付|转账)|付款给(?![你我您])[^\\n]{1,24}|"
      + "你发出的红包|发出的红包|已发出红包|发出红包|送出红包|塞钱进红包|"
      + "跨行转出|他行转出|网银转出|手机银行转出|同行转出|转账转出|转账支出|向外转出|转出金额|转出\\s*(?:人民币|RMB|CNY|¥)?\\s*\\d"
    return firstMatch(in: text, pattern: pattern) != nil
  }

  func isUnconfirmedChatTransferOnly(_ rawText: String) -> Bool {
    let normalized = rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "￥", with: "¥")
      .replacingOccurrences(of: "：", with: ":")
      .replacingOccurrences(of: "，", with: ",")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard isChatTransferScreen(normalized), !hasOutgoingTransferCue(normalized) else {
      return false
    }
    if !extractChatGroupSplitPayments(
      rawText: rawText,
      categories: LedgerStoreBridge.defaultCategories
    ).isEmpty {
      return false
    }
    return extractConfirmedChatReceives(
      rawText: rawText,
      sourceAppHint: nil,
      categories: LedgerStoreBridge.defaultCategories
    ).isEmpty
  }

  /// 从微信/QQ/支付宝单聊或群聊截图中提取「所有我已确认收款」的独立记录（严格「要我收了才算」）。
  func extractConfirmedChatReceives(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    preferAccountPaymentMethod: Bool = true
  ) -> [SwiftParsedPayment] {
    if isOwnAppScreen(rawText) { return [] }
    let normalized = sanitizeOcrText(rawText)
    guard !normalized.isEmpty, isChatTransferScreen(normalized) else { return [] }

    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard lines.count >= 2 else { return [] }

    let header = extractChatHeader(lines: lines)
    let minTimeLineIdx = header.map { $0.index + 1 } ?? 2
    let singleChatPeer = (header != nil && header?.isGroup == false) ? header?.name : nil
    let paymentMethod = detectPaymentMethod(
      normalized,
      lines: lines,
      sourceAppHint: sourceAppHint,
      preferAccount: preferAccountPaymentMethod
    )

    let confirmedAnchorPattern = "已收款|已收钱|已存入零钱|已转入零钱|已存入余额|收款成功|收款到账|已到账|红包已领取"
    let excludedStatusPattern = "对方已收款|对方已收钱|待确认收款|待你收款|请收款|未收款|待收款|已退还|已过期"
    let bubbleBoundaryPattern = "^(?:转账|微信红包|QQ红包|已被接收|已接收|已收款|已收钱|请收款|待确认收款|待收款|已退还|已过期)$"
    let currencyPattern = "[¥+]\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)|^(\\d{1,7}(?:,\\d{3})*\\.\\d{2})\\s*元?$"

    var results: [SwiftParsedPayment] = []
    for i in 0..<lines.count {
      let line = lines[i]
      guard firstMatch(in: line, pattern: confirmedAnchorPattern) != nil,
            firstMatch(in: line, pattern: excludedStatusPattern) == nil else {
        continue
      }
      if line.count > 24 && firstMatch(in: line, pattern: currencyPattern) == nil {
        continue
      }

      var amount: Double?
      var payer: String?

      let lowerBound = max(0, i - 4)
      for idx in stride(from: i, through: lowerBound, by: -1) {
        let cand = lines[idx]
        if idx != i {
          if firstMatch(in: cand, pattern: bubbleBoundaryPattern) != nil || isChatTimeDivider(cand) {
            break
          }
          if firstMatch(in: cand, pattern: "向[^\\n]{1,20}转账") != nil {
            break
          }
        }
        if amount == nil, let m = firstMatch(in: cand, pattern: currencyPattern) {
          let rawNum = substring(cand, range: m.range(at: 1)) ?? substring(cand, range: m.range(at: 2))
          if let rawNum, let val = parseNumber(rawNum), isValidAmount(val) {
            amount = val
          }
        }
        if payer == nil {
          payer = extractBubblePayerName(cand)
        }
      }

      if amount == nil, i + 1 < lines.count {
        let nextLine = lines[i + 1]
        if firstMatch(in: nextLine, pattern: bubbleBoundaryPattern) == nil,
           let rawNum = firstCapture(in: nextLine, pattern: "^[¥+]\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)$"),
           let val = parseNumber(rawNum), isValidAmount(val) {
          amount = val
        }
      }

      guard let finalAmount = amount else { continue }

      let merchant = payer
        ?? singleChatPeer
        ?? (paymentMethod == "其他支付" ? "收款入账" : "\(paymentMethod)收款")
      let txTime = extractChatTimeAbove(lines: lines, anchorIdx: i, minIdx: minTimeLineIdx, now: referenceNow)
      let catId = inferCategoryId(
        merchant: merchant,
        text: "\(merchant) 已收款 收款 \(paymentMethod)",
        type: "income",
        categories: categories,
        merchantRules: merchantRules
      )

      results.append(
        SwiftParsedPayment(
          amount: finalAmount,
          type: "income",
          merchant: merchant,
          paymentMethod: paymentMethod,
          suggestedCategoryId: catId,
          transactionTime: txTime,
          note: "",
          usedAi: false
        )
      )
    }

    return results
  }

  private func extractBubblePayerName(_ line: String) -> String? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if let cap = firstCapture(in: trimmed, pattern: "^来自\\s*(.+)\\s*的(?:转账|红包)?(?:\\s*[¥￥+].*)?$"),
       let cleaned = cleanPayerName(cap) {
      return cleaned
    }
    if let cap = firstCapture(in: trimmed, pattern: "^来自\\s*([^\\n¥￥+]{2,24}?)(?:\\s*[¥￥+].*)?$") {
      let raw = cap.trimmingCharacters(in: .whitespacesAndNewlines)
      if firstMatch(in: raw, pattern: "^(?:淘宝|京东|拼多多|美团|抖音|微信|支付宝|其他)$") == nil,
         let cleaned = cleanPayerName(raw) {
        return cleaned
      }
    }
    if let cap = firstCapture(in: trimmed, pattern: "^([^\\n,，。¥￥]{2,24}?)\\s*(?:向你付款|给你转账|发来红包)"),
       let cleaned = cleanPayerName(cap) {
      return cleaned
    }
    if let cap = firstCapture(in: trimmed, pattern: "(?:付款方户名|付款方|付款人|转账人|打款人)\\s*[:：]\\s*([^\\n,，。]{2,24})"),
       let cleaned = cleanPayerName(cap) {
      return cleaned
    }
    return nil
  }

  private func cleanPayerName(_ raw: String) -> String? {
    var s = raw
    if let r1 = try? NSRegularExpression(pattern: "[¥￥]\\s*\\d+(?:\\.\\d{1,2})?") {
      s = r1.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }
    if let r2 = try? NSRegularExpression(pattern: "^[：:\\-\\s]+|[：:\\-\\s]+$") {
      s = r2.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard s.count >= 2, s.count <= 24 else { return nil }
    guard !s.allSatisfy({ $0.isNumber }) else { return nil }
    guard !merchantNoisePhrases.contains(s) else { return nil }
    return s
  }

  private func isChatTimeDivider(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if firstMatch(in: t, pattern: "^\\d{1,2}:\\d{2}$") != nil { return true }
    if firstMatch(in: t, pattern: "^(?:今天|今日|昨天|昨日|前天|前日|星期[一二三四五六日天]|周[一二三四五六日天])\\s*(?:上午|下午|晚上|中午|凌晨)?\\s*\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    if firstMatch(in: t, pattern: "^(?:20\\d{2}年)?\\d{1,2}月\\d{1,2}日\\s*(?:(?:星期|周)[一二三四五六日天]\\s*)?(?:上午|下午|晚上|中午|凌晨)?\\s*\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    return false
  }

  private func extractChatTimeAbove(lines: [String], anchorIdx: Int, minIdx: Int, now: Date) -> Date? {
    let floorIdx = max(0, min(minIdx, lines.count))
    guard anchorIdx > floorIdx else { return nil }
    let cal = gregorianCalendar()
    let comps = cal.dateComponents([.year, .month, .day], from: now)
    for i in stride(from: anchorIdx - 1, through: floorIdx, by: -1) {
      let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
      guard isChatTimeDivider(line) else { continue }
      if let m = firstMatch(in: line, pattern: "^(\\d{1,2}):(\\d{2})$"),
         let h = substring(line, range: m.range(at: 1)).flatMap(Int.init),
         let min = substring(line, range: m.range(at: 2)).flatMap(Int.init),
         let dt = buildValidDateTime(year: comps.year, month: comps.month, day: comps.day, hour: h, minute: min, second: 0),
         dt <= now.addingTimeInterval(600) {
        return dt
      }
      if let explicit = extractTransactionTime(lines: [line], now: now) {
        return explicit
      }
    }
    return nil
  }

  private func extractChatTransferTime(lines: [String], now: Date) -> Date? {
    var amountIdx = -1
    for i in stride(from: lines.count - 1, through: 0, by: -1) {
      if firstMatch(in: lines[i], pattern: "[¥￥]\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?") != nil {
        amountIdx = i
        break
      }
    }
    guard amountIdx >= 0 else { return nil }
    let header = extractChatHeader(lines: lines)
    let minIdx = header.map { $0.index + 1 } ?? 2
    return extractChatTimeAbove(lines: lines, anchorIdx: amountIdx, minIdx: minIdx, now: now)
  }

  private func sanitizeForDirectionDetection(_ text: String) -> String {
    var s = text
    let stripPatterns = [
      "(?:1天|24小时|48小时|\\d+\\s*[天小时])内?(?:对方)?(?:未收款|未确认|未领取|未被领取)[^\\n。]*",
      "将(?:自动)?(?:退还|退回)(?:给你|至[^\\n。]{0,16})?",
      "(?:如|若)[^\\n。]{0,12}(?:未收款|未领取|退款)[^\\n。]{0,16}(?:退还|退回)",
      "超时未(?:收款|领取)[^\\n。]{0,16}",
      "暂不支持发起退款|不支持退款|不可退款|退款规则|申请退款|发起退款|退款/售后|退换无忧|7天无理由退货|七天无理由退货|极速退款保障|退款保障|售后保障|运费险",
      "收款方备注\\s*[:：\\s]*二维码收款",
      "发起群收款|提醒对方收款|催对方收款|查看收款码|收款码申请|开发票报销|报销凭证|笔笔返现|消费返现|满减返现|免息|无利息|0利息",
      "收款方全称|收款方名称|收款方备注|收款方户名|收款方账号|收款方账户|收款方银行|收款方|收款商户|收款人姓名|收款人|收款账号|收款账户|收款银行|收款机构|收款卡号",
      "转入账户|转入账号|转入银行|转入户名|转入卡号|转入方|对方账户|对方账号|对方银行",
      "预计[^\\n。]{0,12}到账|实时到账|2小时内到账|次日到账|普通到账|快速到账|T\\+\\d+到账|已到对方账",
      "(?:本月收入|总收入)\\s*[¥￥]?\\s*[\\d,.]+",
      "已入账|记账入账|交易入账",
    ]
    s = s.replacingOccurrences(of: "消费入账", with: "消费")
    for pat in stripPatterns {
      if let regex = try? NSRegularExpression(pattern: pat) {
        s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
      }
    }
    return s
  }

  private func detectTypeDecision(_ rawText: String) -> (type: String, isDefinitive: Bool) {
    let text = rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .replacingOccurrences(of: "￥", with: "¥")
      .replacingOccurrences(of: "：", with: ":")
      .replacingOccurrences(of: "，", with: ",")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let sanitized = sanitizeForDirectionDetection(text)
    let pendingOut = isPendingOutgoingTransfer(text)

    // Tier 1: 明确已完成退款 / 消费撤销 / 交易冲正
    if !pendingOut {
      let strongRefundPattern = "退款成功|已全额退款|已部分退款|已退款|退款时间|退款金额|退回金额|退款到账|已完成退款|原路退回|转账退还|退还至(?:你的|您的)?(?:零钱|余额|原账户|银行卡)|微信红包[\\-—·\\s]?退款|商户退款|消费撤销|交易撤销|撤销消费|交易冲正|支付宝退款|退货退款|退款入账"
      if firstMatch(in: sanitized, pattern: strongRefundPattern) != nil {
        return ("income", true)
      }
    }

    // Tier 2: 明确转出 / 付款 / 待对方收款 / 对方已收钱 / 独立负号金额 / 借记动账动词
    if hasOutgoingTransferCue(text) {
      return ("expense", true)
    }
    if firstMatch(in: text, pattern: "(?:^|\\n)\\s*-\\s*[¥￥]?\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?\\s*(?:\\n|$)") != nil {
      return ("expense", true)
    }

    let directDebitPattern = "(?:消费|支出|扣款|扣费|扣划|(?:你|我|本人)(?:已)?支付了|支付|付款|实付|实际付款|实付款|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|取款|ATM取现|支取|汇出|转出|转支)\\s*(?:\\([^)\\n]{1,12}\\)|（[^）\\n]{1,12}）)?\\s*(?:人民币|RMB|CNY|¥)?\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?"
    let directCreditPattern = "(?:他行(?:实时)?转入|跨行(?:实时)?转入|网银转入|同行转入|收到(?:跨行|他行)?转入|转入(?!账户|账号|银行|户名|卡号|方|对方)|存入|汇入|入账|收款|实收|收入(?:\\([^)\\n]{1,12}\\)|（[^）\\n]{1,12}）)?|代发(?:工资|薪资|收入|奖金|补贴|报销)?|退款|退回)\\s*(?:人民币|RMB|CNY|¥)?\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?"

    let hasDirectDebit = firstMatch(in: sanitized, pattern: directDebitPattern) != nil
    let hasDirectCredit = firstMatch(in: sanitized, pattern: directCreditPattern) != nil
    let hasExplicitIncomingPhrase = firstMatch(
      in: sanitized,
      pattern: "向[你我您](?:付款|支付|转账)|给[你我您](?:付款|支付|转账)|转给[你我您]|对方已付款|收到付款|收到转账|收到一笔转账|收到红包|红包已领取|发来红包|已存入零钱|已转入零钱|已存入余额|已转入余额|已存入银行卡"
    ) != nil

    if hasDirectDebit && !hasDirectCredit && !hasExplicitIncomingPhrase {
      return ("expense", true)
    }

    // Tier 2.5: 明确完成支出页锚词（如微信/支付宝「支付成功」「实付款」「总实付」「支付金额」「先乘车后付款」），
    // 在无收款/转入/群收款发起人信号时视为高置信度支出
    let isGroupSplitOrganizer = sanitized.contains("群收款")
      && firstMatch(in: sanitized, pattern: "已收到|已收齐|收到的钱将存入零钱|需收") != nil
    if !hasDirectCredit
      && !hasExplicitIncomingPhrase
      && !isGroupSplitOrganizer
      && firstMatch(
        in: sanitized,
        pattern: "支付成功|付款成功|交易成功|实付款|实际付款|实付金额|总实付|支付金额|先乘车后付款"
      ) != nil {
      return ("expense", true)
    }

    // Tier 3: 明确已确认收款 / 银行入账 / 独立正号金额
    if firstMatch(in: sanitized, pattern: "(?:^|\\n)\\s*\\+\\s*(?:[¥￥]\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?|\\d{1,7}(?:,\\d{3})*\\.\\d{2})\\s*(?:\\n|$)") != nil {
      return ("income", true)
    }
    let strongIncomePattern = "(?:^|\\n)\\s*(?:你|我|您)?(?:已收款|已收钱)\\s*(?:\\n|$)|"
      + "收款成功|收款到账|收款金额|实收金额|实收款|到账金额|微信收款助手|二维码收款到账|收钱码收款|收款码收款|商家收款|经营收款|支付宝收款|QQ转账已收款|"
      + "收到转账|收到一笔转账|收到付款|收到收款|向你付款|给你转账|对方已付款|收到红包|红包已领取|发来红包|领取了.{0,12}红包|"
      + "已存入零钱|已转入零钱|已存入余额|已转入余额|已存入银行卡|转入到账|钱款已到账|资金已到账|收款已入账|"
      + "他行(?:实时)?转入|跨行(?:实时)?转入|网银转入|同行转入|收到(?:跨行|他行)?转入|"
      + "代发(?:工资|薪资|收入|奖金|补贴|报销)|工资到账|工资入账|薪资到账|发工资|发放工资|报销款|报销到账|报销入账|奖金到账|奖金发放|分红到账|理财收益|收益发放|收益到账|利息入账|结息|理赔款|返现到账|返现入账|补贴到账|退税到账|个税退税"
    if hasDirectCredit || firstMatch(in: sanitized, pattern: strongIncomePattern) != nil {
      return ("income", true)
    }

    // Tier 4: 次级信号（剔除裸「收款/到账/入账/转入/已被接收」以防误判）
    let hasExpense = firstMatch(
      in: text,
      pattern: "支付成功|付款成功|交易成功|已支付|已付款|消费|支出|扣款|扣费|实付|实际付款|买单|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|付款方式|支付方式|付款账户|扣款账户|收款方|收款人|收款商户|商品说明|订单金额|实付款"
    ) != nil
    let hasIncome = firstMatch(
      in: sanitized,
      pattern: "收到|收了|入账成功|转入成功|实收|工资|薪资|奖金|报销|分红|理财收益|利息|退税|赚了|兼职收入|稿费|佣金"
    ) != nil
    return (hasIncome && !hasExpense) ? ("income", false) : ("expense", false)
  }

  private func detectType(_ text: String) -> String {
    detectTypeDecision(text).type
  }

  private func extractLabeledPaymentValue(lines: [String]) -> String? {
    let labelOnly = "^(?:付款方式|支付方式|扣款方式|付款账户|支付账户|付款银行|扣款银行|扣款卡|支付卡|收款方式|收款账户|入账账户|资金渠道|退回账户|退款去向|退回至|结算方式|交易渠道)\\s*[:：]?$"
    let inline = "(?:付款方式|支付方式|扣款方式|付款账户|支付账户|付款银行|扣款银行|扣款卡|支付卡|收款方式|收款账户|入账账户|资金渠道|退回账户|退款去向|退回至|结算方式|交易渠道)\\s*[:：]?\\s*(.+)$"
    let tinyNoise = "^[>›»·•\\-\\s]+$"
    for i in 0..<lines.count {
      let line = lines[i]
      if firstMatch(in: line, pattern: labelOnly) != nil {
        for offset in 1...2 where i + offset < lines.count {
          let cand = lines[i + offset].trimmingCharacters(in: .whitespacesAndNewlines)
          if !cand.isEmpty && firstMatch(in: cand, pattern: tinyNoise) == nil {
            return cand
          }
        }
        continue
      }
      if let captured = firstCapture(in: line, pattern: inline) {
        let trimmed = captured.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && firstMatch(in: trimmed, pattern: tinyNoise) == nil {
          return trimmed
        }
      }
    }
    return nil
  }

  private func extractNormalizedBank(_ text: String) -> String? {
    if let bank = firstCapture(
      in: text,
      pattern: "(招商银行|工商银行|建设银行|农业银行|中国银行|交通银行|中信银行|平安银行|浦发银行|浦东发展银行|浦大喜奔|兴业银行|光大银行|民生银行|广发银行|邮储银行|中国邮政储蓄银行|邮政储蓄银行|华夏银行|北京银行|上海银行|宁波银行|江苏银行|杭州银行|南京银行|桂林银行|北部湾银行|柳州银行|微众银行|网商银行|渤海银行|浙商银行|恒丰银行|重庆银行|成都银行|长沙银行|苏州银行|广州银行|东莞银行|汇丰银行|渣打银行|花旗银行|东亚银行|深圳农商行|农村商业银行|农商银行)"
    ) {
      switch bank {
      case "中国邮政储蓄银行", "邮政储蓄银行": return "邮储银行"
      case "浦东发展银行", "浦大喜奔": return "浦发银行"
      case "农村商业银行": return "农商银行"
      default: return bank
      }
    }

    if let match = firstMatch(
      in: text,
      pattern: "(招行|工行|建行|农行|中行|交行|浦发|邮储|广发|中信|兴业|光大|民生|华夏)(?=\\s*(?:银行|信用卡|储蓄卡|借记卡|银行卡|卡|支付|扣款|消费|转入|转出|掌银|APP|[\\(（]\\d{4}[\\)）]|尾号|$))|(招行|工行|建行|农行|中行|交行|浦发)"
    ) {
      let token = substring(text, range: match.range(at: 1)) ?? substring(text, range: match.range(at: 2)) ?? ""
      switch token {
      case "招行": return "招商银行"
      case "工行": return "工商银行"
      case "建行": return "建设银行"
      case "农行": return "农业银行"
      case "中行": return "中国银行"
      case "交行": return "交通银行"
      case "浦发": return "浦发银行"
      case "邮储": return "邮储银行"
      case "广发": return "广发银行"
      case "中信": return "中信银行"
      case "兴业": return "兴业银行"
      case "光大": return "光大银行"
      case "民生": return "民生银行"
      case "华夏": return "华夏银行"
      default: return nil
      }
    }
    if let shortcodeBank = extractBankFromShortcode(text) {
      return shortcodeBank
    }
    return nil
  }

  private let bankShortcodes: [String: String] = [
    "95528": "浦发银行",
    "95555": "招商银行",
    "95588": "工商银行",
    "95533": "建设银行",
    "95599": "农业银行",
    "95566": "中国银行",
    "95559": "交通银行",
    "95511": "平安银行",
    "95561": "兴业银行",
    "95558": "中信银行",
    "95595": "光大银行",
    "95568": "民生银行",
    "95508": "广发银行",
    "95580": "邮储银行",
    "95577": "华夏银行",
    "95526": "北京银行",
    "95594": "上海银行",
    "95574": "宁波银行",
    "96299": "桂林银行",
  ]

  private func extractBankFromShortcode(_ text: String) -> String? {
    guard let code = firstCapture(
      in: text,
      pattern: "(?<!\\d)(95528|95555|95588|95533|95599|95566|95559|95511|95561|95558|95595|95568|95508|95580|95577|95526|95594|95574|96299)(?!\\d)"
    ) else {
      return nil
    }
    return bankShortcodes[code]
  }

  private func isApplePayToken(_ text: String) -> Bool {
    if firstMatch(in: text, pattern: "(?i)Apple\\s*Pay|Apple\\s*Wallet|苹果钱包") != nil {
      return true
    }
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return t == "钱包" || t == "Wallet"
  }

  private func matchConcreteAccount(_ text: String) -> String? {
    if text.contains("零钱通") { return "微信零钱通" }
    if text.contains("微信分付") || text.contains("分付") { return "微信分付" }
    if text.contains("花呗") { return "支付宝花呗" }
    if text.contains("余额宝") { return "支付宝余额宝" }
    if text.contains("数字人民币") || firstMatch(in: text, pattern: "(?i)\\be-?cny\\b") != nil {
      return "数字人民币"
    }
    if text.contains("京东白条") || text.contains("白条") { return "京东白条" }
    if text.contains("京东小金库") { return "京东支付" }
    if text.contains("美团月付") { return "美团月付" }
    if text.contains("抖音月付") || text.contains("放心花") { return "抖音月付" }
    if let bank = extractNormalizedBank(text) { return bank }
    if text.contains("亲情卡") { return "亲情卡" }
    return nil
  }

  private func alignToConfiguredMethods(_ canonical: String, availableMethods: [PaymentMethodDTO]) -> String {
    if let exact = availableMethods.first(where: { $0.name.lowercased() == canonical.lowercased() }) {
      return exact.name
    }
    return canonical
  }

  private func normalizePaymentMethodName(
    _ rawMethod: String,
    availableMethods: [PaymentMethodDTO],
    fallbackMethod: String?,
    rawText: String,
    preferAccount: Bool
  ) -> String {
    let trimmed = rawMethod.trimmingCharacters(in: .whitespacesAndNewlines)
    let fb = (fallbackMethod ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    func isGeneric(_ v: String) -> Bool {
      let low = v.lowercased()
      return v.isEmpty || v == "其他支付" || v == "其他" || v == "未知" || v == "未提及" || v == "无" || low == "null" || low == "unknown"
    }

    if preferAccount && !rawText.isEmpty {
      let rawLines = sanitizeOcrText(rawText)
        .components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      if let labeled = extractLabeledPaymentValue(lines: rawLines),
         let strictAccount = matchConcreteAccount(labeled),
         isGeneric(trimmed) || trimmed == "微信支付" || trimmed == "微信" || trimmed == "支付宝" || trimmed == "银行卡" {
        return alignToConfiguredMethods(strictAccount, availableMethods: availableMethods)
      }
    }

    if isGeneric(trimmed) {
      if !isGeneric(fb) {
        return alignToConfiguredMethods(fb, availableMethods: availableMethods)
      }
      return "其他支付"
    }

    if let directExact = availableMethods.first(where: { $0.name.lowercased() == trimmed.lowercased() }) {
      return directExact.name
    }

    if let concrete = matchConcreteAccount(trimmed) {
      return alignToConfiguredMethods(concrete, availableMethods: availableMethods)
    }

    if firstMatch(in: trimmed, pattern: "(?i)微信|财付通|零钱|WeChat") != nil {
      return alignToConfiguredMethods("微信支付", availableMethods: availableMethods)
    }
    if firstMatch(in: trimmed, pattern: "(?i)支付宝|账户余额|余额支付|Alipay") != nil {
      return alignToConfiguredMethods("支付宝", availableMethods: availableMethods)
    }
    if firstMatch(in: trimmed, pattern: "(?i)QQ钱包|QQ支付|QQ红包|QQ转账") != nil {
      return alignToConfiguredMethods("QQ钱包", availableMethods: availableMethods)
    }
    if isApplePayToken(trimmed) {
      return alignToConfiguredMethods("Apple Pay", availableMethods: availableMethods)
    }
    if firstMatch(in: trimmed, pattern: "(?i)云闪付|银联|QuickPass") != nil {
      return alignToConfiguredMethods("云闪付", availableMethods: availableMethods)
    }
    if trimmed.contains("京东支付") || trimmed.contains("京东金融") {
      return alignToConfiguredMethods("京东支付", availableMethods: availableMethods)
    }
    if trimmed.contains("美团支付") || trimmed.contains("美团钱包") {
      return alignToConfiguredMethods("美团支付", availableMethods: availableMethods)
    }
    if trimmed.contains("抖音支付") {
      return alignToConfiguredMethods("抖音支付", availableMethods: availableMethods)
    }
    if trimmed.contains("多多钱包") || trimmed.contains("多多支付") {
      return alignToConfiguredMethods("多多钱包", availableMethods: availableMethods)
    }

    if let regex = try? NSRegularExpression(pattern: "(?:储蓄卡|信用卡|借记卡|银行卡)?\\s*[\\(（]\\d{4}[\\)）]") {
      let stripped = regex.stringByReplacingMatches(
        in: trimmed,
        range: NSRange(trimmed.startIndex..., in: trimmed),
        withTemplate: ""
      ).trimmingCharacters(in: .whitespacesAndNewlines)
      if !stripped.isEmpty {
        return alignToConfiguredMethods(stripped, availableMethods: availableMethods)
      }
    }
    return alignToConfiguredMethods(trimmed, availableMethods: availableMethods)
  }

  private func detectPaymentMethod(
    _ text: String,
    lines: [String],
    sourceAppHint: String?,
    preferAccount: Bool = true
  ) -> String {
    let normalizedHint = normalizeSourceAppHint(sourceAppHint)
    let combined = "\(normalizedHint) \(text)"
    let labeled = extractLabeledPaymentValue(lines: lines)

    if preferAccount {
      if let labeled {
        if let labeledAccount = matchConcreteAccount(labeled) { return labeledAccount }
        if labeled.contains("零钱") || labeled.contains("微信") { return "微信支付" }
        if labeled.contains("账户余额") || labeled.contains("余额支付") || labeled.contains("支付宝") { return "支付宝" }
        if labeled.contains("QQ") { return "QQ钱包" }
        if labeled.contains("美团") { return "美团支付" }
        if labeled.contains("多多") { return "多多钱包" }
        if labeled.contains("京东") { return "京东支付" }
        if labeled.contains("抖音") { return "抖音支付" }
        if isApplePayToken(labeled) { return "Apple Pay" }
        if labeled.contains("云闪付") || labeled.contains("银联") { return "云闪付" }
        if labeled.contains("信用卡") || labeled.contains("储蓄卡") || labeled.contains("借记卡") { return "银行卡" }
      }
      if let concrete = matchConcreteAccount(combined) { return concrete }
    }

    if combined.contains("零钱通") { return "微信零钱通" }
    if combined.contains("微信分付") { return "微信分付" }
    if combined.contains("花呗") { return "支付宝花呗" }
    if combined.contains("余额宝") { return "支付宝余额宝" }
    if combined.contains("数字人民币") { return "数字人民币" }
    if combined.contains("微信")
      || combined.contains("财付通")
      || combined.contains("零钱")
      || combined.contains("微信支付分")
      || combined.contains("计入按时支付记录")
      || combined.contains("管理扣费服务")
      || combined.contains("在此商户的服务记录")
      || combined.contains("先乘车后付款")
      || combined.contains("群收款")
      || combined.contains("已收齐")
      || combined.contains("收到的钱将存入零钱")
      || combined.contains("提醒对方收款")
      || combined.contains("1天内对方未收款")
      || combined.contains("24小时内对方未收款")
      || combined.contains("可按住 转文字")
      || (combined.contains("已被接收") && combined.contains("已收款"))
      || (firstMatch(in: combined, pattern: "来自[^\\n]{1,28}的") != nil
        && combined.contains("已收款")
        && !combined.contains("支付宝")
        && !combined.contains("QQ")) {
      return "微信支付"
    }
    if combined.contains("支付宝") || combined.contains("收钱码") || combined.contains("蚂蚁") { return "支付宝" }
    if combined.contains("QQ红包") || combined.contains("QQ转账") || combined.contains("QQ钱包") {
      return "QQ钱包"
    }
    if isApplePayToken(combined) { return "Apple Pay" }
    if combined.contains("京东白条") || combined.contains("白条") { return "京东白条" }
    if combined.contains("京东支付") || combined.contains("京东小金库") { return "京东支付" }
    if combined.contains("美团月付") { return "美团月付" }
    if combined.contains("美团支付") || combined.contains("美团钱包") { return "美团支付" }
    if combined.contains("抖音月付") || combined.contains("放心花") { return "抖音月付" }
    if combined.contains("抖音支付") { return "抖音支付" }
    if combined.contains("多多钱包") || combined.contains("多多支付") { return "多多钱包" }
    if combined.contains("云闪付") || combined.contains("银联") || firstMatch(in: combined, pattern: "(?i)QuickPass") != nil {
      return "云闪付"
    }

    if let bank = extractNormalizedBank(combined) {
      return bank
    }
    if combined.contains("信用卡") || combined.contains("储蓄卡") || combined.contains("借记卡") { return "银行卡" }
    return "其他支付"
  }

  private func extractAmount(fullText: String, lines: [String]) -> Double? {
    if isNonTransactionMessage(fullText) {
      return nil
    }
    if firstMatch(in: fullText, pattern: "待确认收款|待你收款|请收款|等待收款|已过期|已退还") != nil
      && firstMatch(in: fullText, pattern: "已收款|已收钱|已存入零钱|已转入零钱|已存入余额|收款成功|收款到账|已到账|红包已领取|支付成功|付款成功|交易成功|已支付|对方已收钱|对方已收款|你已转账|待对方收款|退款成功|已退款|已全额退款") == nil {
      return nil
    }

    let orderLabelOnly = "^(?:实付款|实际付款|实付金额|实付价|实际支付|总实付|支付金额|付款金额|确认收货后再付款|合计|总计)$"
    let amountOnlyLine = "^[¥\\-]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)\\s*元?\\s*[>›]?$"

    func findLastMatch(pattern: String, checkNoise: Bool = false) -> Double? {
      var found: Double? = nil
      for match in allMatches(in: fullText, pattern: pattern) {
        if checkNoise {
          let prefix = clausePrefix(fullText, location: match.range.location)
          let matchedText = substring(fullText, range: match.range) ?? ""
          if isNoiseAmountContext(prefix, matchText: matchedText) { continue }
        }
        if let rawNum = substring(fullText, range: match.range(at: 1)),
           let val = parseNumber(rawNum),
           isValidAmount(val) {
          found = val
        }
      }
      return found
    }

    // Tier 1: 整单实付/实收标签（优先于单品「实付」）
    if let tier1 = findLastMatch(
      pattern: "(?:总实付|实付款|实际付款|实付金额|实付价|实际支付|确认收货后再付款|付款金额|支付金额|收款金额|实收金额|到账金额|交易金额|消费金额|扣款金额|记账金额|入账金额|人民币金额)\\s*[:：]?\\s*[¥\\-+]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"
    ) {
      return tier1
    }

    if lines.count >= 2 {
      for i in stride(from: lines.count - 2, through: 0, by: -1) {
        if firstMatch(in: lines[i], pattern: orderLabelOnly) != nil,
           let rawNum = firstCapture(in: lines[i + 1], pattern: amountOnlyLine),
           let val = parseNumber(rawNum),
           isValidAmount(val) {
          return val
        }
      }
    }

    // Tier 2: 整单合计 / 到手价
    if let tier2 = findLastMatch(
      pattern: "(?:合计|总计|到手价|到手)\\s*[:：]?\\s*[¥\\-]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"
    ) {
      return tier2
    }

    // Tier 3: 单「实付」标签（取最后一个，防止多商品时取第一件单品）
    if let tier3 = findLastMatch(
      pattern: "实付\\s*[:：]?\\s*[¥\\-]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)"
    ) {
      return tier3
    }

    if lines.count >= 2 {
      for i in stride(from: lines.count - 2, through: 0, by: -1) {
        if firstMatch(in: lines[i], pattern: "^实付\\s*[:：]?$") != nil,
           let rawNum = firstCapture(in: lines[i + 1], pattern: amountOnlyLine),
           let val = parseNumber(rawNum),
           isValidAmount(val) {
          return val
        }
      }
    }

    // Tier 4: 银行短信/通知动账动词（严格同行空白 `[ \t]*` 并排除 `天/小时/积分/件/次/%` 等非金额单位，防止「申请退款\n7天无理由退货」误抓 7 元）
    let verbPattern = "(?:消费|支出|扣款|快捷支付|银联消费|网上支付|POS消费|代扣|自动扣款|自动续费|免密支付|支付|付款|跨行转出|他行转出|转出|转支|支取|取款|汇出|跨行转入|他行转入|转入|存入|汇入|收入(?:\\([^)\\n]{1,12}\\)|（[^）\\n]{1,12}）)?|代发(?:工资|薪资)?|收款|入账|退回|退款)[ \\t]*(?:人民币|RMB|CNY|¥)?[ \\t]*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)(?![_\\-\\d天日小时分钟秒月年次件个份笔积分折%期])[ \\t]*元?"
    for match in allMatches(in: fullText, pattern: verbPattern) {
      let prefix = clausePrefix(fullText, location: match.range.location)
      let matchedText = substring(fullText, range: match.range) ?? ""
      if isNoiseAmountContext(prefix, matchText: matchedText) { continue }
      if let rawNum = substring(fullText, range: match.range(at: 1)),
         let val = parseNumber(rawNum),
         isValidAmount(val) {
        return val
      }
    }

    // Tier 5: 应付金额 / 总价 / 人民币（受噪声上下文约束）
    let tier5Patterns = [
      "(?:应付金额|总价)\\s*[:：]?\\s*[¥\\-]?\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)",
      "(?:人民币|RMB|CNY)\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)\\s*元?",
    ]
    for pattern in tier5Patterns {
      for match in allMatches(in: fullText, pattern: pattern) {
        let prefix = clausePrefix(fullText, location: match.range.location)
        let matchedText = substring(fullText, range: match.range) ?? ""
        if isNoiseAmountContext(prefix, matchText: matchedText) { continue }
        if let rawNum = substring(fullText, range: match.range(at: 1)),
           let val = parseNumber(rawNum),
           isValidAmount(val) {
          return val
        }
      }
    }

    var bestAmount: Double?
    var bestScore = -999
    let currencyPattern = "(¥|(?<![\\dA-Za-z])[\\-+])\\s*(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)(?![\\-/年月日])|(\\d{1,7}(?:,\\d{3})*\\.\\d{2})\\s*元?"

    for (index, line) in lines.enumerated() {
      if isPureTimeOrDate(line) { continue }
      let prevLine = index > 0 ? lines[index - 1] : ""

      for match in allMatches(in: line, pattern: currencyPattern) {
        let sign = substring(line, range: match.range(at: 1))
        let rawNum = substring(line, range: match.range(at: 2)) ?? substring(line, range: match.range(at: 3))
        guard let rawNum, let val = parseNumber(rawNum), isValidAmount(val) else { continue }

        let beforeMatch = clausePrefix(line, location: match.range.location)
        let prevEndsNoise = match.range.location <= 4 && !prevLine.isEmpty && endsWithNoiseAmountContext(prevLine)
        let matchedText = substring(line, range: match.range) ?? ""
        let matchHasNoise = prevEndsNoise || isNoiseAmountContext(beforeMatch, matchText: matchedText)

        var score = 0
        if sign == "¥" { score += 35 }
        if sign == "-" { score += 25 }
        if rawNum.contains(".") { score += 20 }
        if let whole = substring(line, range: match.range), line == whole.trimmingCharacters(in: .whitespaces) {
          score += 25
        }
        if matchHasNoise { score -= 80 }

        if index > 0 && firstMatch(in: prevLine, pattern: "支付成功|付款成功|交易成功|收款成功|收款到账|实付|向.+付款|收款方|付款方|转账") != nil {
          score += 40
        }
        if index + 1 < lines.count && firstMatch(in: lines[index + 1], pattern: "付款方式|支付方式|零钱|花呗|银行|完成|已收款|已被接收|已收钱|已存入零钱|转账") != nil {
          score += 25
        }

        if score >= bestScore {
          bestScore = score
          bestAmount = val
        }
      }
    }

    if let bestAmount, bestScore > -10 {
      return bestAmount
    }

    for match in allMatches(in: fullText, pattern: "(\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?)\\s*元") {
      let prefix = clausePrefix(fullText, location: match.range.location)
      let matchedText = substring(fullText, range: match.range) ?? ""
      if isNoiseAmountContext(prefix, matchText: matchedText) { continue }
      if let rawNum = substring(fullText, range: match.range(at: 1)),
         let val = parseNumber(rawNum),
         isValidAmount(val) {
        return val
      }
    }

    return nil
  }

  private func extractMerchant(
    fullText: String,
    lines: [String],
    paymentMethod: String,
    type: String = "expense"
  ) -> String {
    if isChatTransferScreen(fullText), let chatPeer = extractChatCounterpartyName(lines: lines) {
      return chatPeer
    }

    let labeledPatterns = [
      "(?:^|\\n)\\s*等?待(?![你我您对方])([^\\n¥￥:：]{2,28}?)(?:确认)?(?:收款|收钱)\\s*(?:\\n|$)",
      "(?:^|\\n)\\s*(?!(?:你|我|您|对方|微信|支付宝|QQ|转账|扫码|二维码))([^\\n¥￥:：]{2,28}?)(?:已收钱|已收款)\\s*(?:\\n|$)",
      "(?:扫二维码付款|二维码付款|扫码付款|微信转账|支付宝转账|转账|付款)\\s*[\\-—·\\s]*\\s*(?:转给|给)\\s*([^\\n,，。¥]{2,28})",
      "(?:扫二维码付款|二维码付款|扫码付款)\\s*[\\-—·]\\s*([^\\n,，。¥]{2,28})",
      "(?:扫二维码收款|二维码收款|转账|收款)\\s*[\\-—·\\s]*\\s*来自\\s*([^\\n,，。¥]{2,28})",
      "(?:付款方户名|付款方|付款人|转账人|打款人|发红包人|转出方|收款方全称|收款方|商户全称|商户名称|商家|商户|对方户名|对方名称|消费场所|收款人|付款给|收款商户|交易商户|商品说明|交易摘要|摘要|汇款附言|转账附言|附言)\\s*[:：]\\s*([^\\n,，。]{2,32})",
      "(?:^|\\n)\\s*(?:付款方户名|付款方|收款方全称|收款方|商户全称|商户名称|对方户名|对方名称|消费场所|收款商户|交易商户)\\s+([^\\n,，。]{2,32})",
      "([^\\n,，。¥]{2,20}?)\\s*(?:向你付款|给你转账|发来红包)",
      "(?:^|\\n)门店\\s*[:：\\s]\\s*([^\\n,，。]{2,32})",
      "向\\s*([^\\n,，。¥]{2,24}?)\\s*(?:付款|支付|转账)",
      "在\\s*([^\\n,，。¥]{2,24}?)\\s*(?:消费|支付|支出|付款)",
    ]

    for (idx, pattern) in labeledPatterns.enumerated() {
      if let captured = firstCapture(in: fullText, pattern: pattern) {
        let cleaned = cleanMerchant(captured)
        if !cleaned.isEmpty {
          if idx == 6 && !isLikelyMerchantLine(cleaned) { continue }
          return cleaned
        }
      }
    }

    if let bankMemo = extractBankSmsMemoMerchant(fullText) {
      return bankMemo
    }

    if type == "income", let fromCap = firstCapture(in: fullText, pattern: "来自\\s*([^\\n,，。¥]{2,24})") {
      let cleaned = cleanMerchant(fromCap)
      if !cleaned.isEmpty && isLikelyMerchantLine(cleaned) {
        return cleaned
      }
    }

    // 网约车行程/费用说明页专属品牌识别（防止滴滴车费卫士/行程已结束页误抓地图地名或下车酒店名）
    if firstMatch(in: fullText, pattern: "滴滴出行|滴滴打车|滴滴包车|车费卫士|行程费用无异常") != nil
      || (firstMatch(in: fullText, pattern: "行程已结束|先乘车后付款") != nil
        && firstMatch(in: fullText, pattern: "快车|专车|出租车|特惠快车|全程[\\d.]+公里|实际路线|费用明细|呼叫返程") != nil) {
      if fullText.contains("高德打车") { return "高德打车" }
      if fullText.contains("T3出行") { return "T3出行" }
      if fullText.contains("曹操出行") { return "曹操出行" }
      if fullText.contains("享道出行") { return "享道出行" }
      return "滴滴出行"
    }

    // 跨平台通用电商/外卖店铺头行：带店铺后缀或右箭头「>」的店名行
    let storeSuffixPattern = "(?:旗舰店|专卖店|自营店|首府店|官方店|专营店|小百货|百货|超市|便利店|药房|大药房|水果|餐厅|饭店|面馆|咖啡|奶茶|火锅|烧烤|KTV|影城|酒店|店[\\)）]?)$"
    for line in lines {
      if firstMatch(in: line, pattern: "^\\d{1,2}:\\d{2}\\s+") != nil { continue }
      let cleaned = cleanMerchant(line)
      if firstMatch(in: cleaned, pattern: storeSuffixPattern) != nil,
         isLikelyMerchantLine(cleaned) {
        return cleaned
      }
    }
    let arrowNoisePattern = "明细|保障|依据|优惠|价保|退货|退换|付款|套餐|星礼|必看|白条|签收|详情|查看|进店|可抵|金币|计价规则|费用明细|去申请|商家订单|开票|服务记录|服务保障|立减|满减|券"
    for line in lines {
      if firstMatch(in: line, pattern: "[>›»]\\s*$") != nil {
        let cleaned = cleanMerchant(line)
        if isLikelyMerchantLine(cleaned),
           firstMatch(in: cleaned, pattern: arrowNoisePattern) == nil,
           firstMatch(in: cleaned, pattern: "\\d+(?:\\.\\d+)?\\s*元|¥\\s*\\d") == nil {
          return cleaned
        }
      }
    }

    // 独立大字金额行上方一行（兼容微信/支付宝「支付成功」与「历史账单详情」两种布局）
    for index in 1..<lines.count {
      if firstMatch(in: lines[index], pattern: "^[¥\\-+]\\s*\\d{1,7}(?:,\\d{3})*(?:\\.\\d{1,2})?$") != nil {
        let candidate = cleanMerchant(lines[index - 1])
        if isLikelyMerchantLine(candidate) {
          return candidate
        }
      }
    }

    for (index, line) in lines.enumerated() {
      if firstMatch(in: line, pattern: "支付成功|付款成功|交易成功") != nil {
        for offset in 1...3 where index + offset < lines.count {
          let candidate = cleanMerchant(lines[index + offset])
          if isLikelyMerchantLine(candidate) {
            return candidate
          }
        }
      }
    }

    for line in lines {
      let candidate = cleanMerchant(line)
      if isLikelyMerchantLine(candidate) {
        return candidate
      }
    }

    if type == "income" {
      return paymentMethod == "其他支付" ? "收款入账" : "\(paymentMethod)收款"
    }
    return paymentMethod == "其他支付" ? "日常消费" : "\(paymentMethod)消费"
  }

  private func extractChatHeader(lines: [String]) -> (index: Int, name: String, isGroup: Bool)? {
    let limit = min(lines.count, 8)
    for i in 0..<limit {
      let raw = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
      if raw.isEmpty { continue }
      if isPureTimeOrDate(raw) { continue }
      if firstMatch(in: raw, pattern: "^[<＜‹>\\.\\s·•…\\d%]+$") != nil { continue }
      if firstMatch(in: raw, pattern: "^(?:5G|4G|3G|LTE|Wi-?Fi|中国移动|中国联通|中国电信)$") != nil { continue }
      if firstMatch(in: raw, pattern: "^\\d{1,2}月\\d{1,2}日") != nil { continue }
      if firstMatch(in: raw, pattern: "^(?:昨天|前天|星期|周[一二三四五六日天])") != nil { continue }

      var cleaned = raw
      if let r1 = try? NSRegularExpression(pattern: "^[<＜‹]\\s*\\d*\\s*") {
        cleaned = r1.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: "")
      }
      if let r2 = try? NSRegularExpression(pattern: "\\s*[…\\.]{2,}\\s*$") {
        cleaned = r2.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: "")
      }
      cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
      if cleaned.count < 2 || cleaned.count > 32 { continue }
      if firstMatch(in: cleaned, pattern: "[。？！?!¥￥]") != nil { continue }
      let isGroup = firstMatch(in: cleaned, pattern: "[\\(（]\\d+[\\)）]\\s*$") != nil
      if isGroup {
        return (i, cleaned, true)
      }
      if cleaned.count <= 24 && isLikelyMerchantLine(cleaned) {
        return (i, cleaned, false)
      }
    }
    return nil
  }

  private func extractChatCounterpartyName(lines: [String]) -> String? {
    guard let header = extractChatHeader(lines: lines), !header.isGroup else {
      return nil
    }
    return header.name
  }

  private func extractTransactionTime(lines: [String], now: Date) -> Date? {
    var bestDate: Date?
    var bestScore = -999

    let cal = gregorianCalendar()
    let nowComps = cal.dateComponents([.year, .month, .day], from: now)
    let nowYear = nowComps.year ?? 2026
    let nowMonth = nowComps.month ?? 1
    let nowDay = nowComps.day ?? 1
    let maxFuture = now.addingTimeInterval(86400)
    let minYear = 2015
    let maxYear = nowYear + 1

    let fullDateTimePattern = "(?<!\\d)(20\\d{2})\\s*[-/\\.年]\\s*(\\d{1,2})\\s*[-/\\.月]\\s*(\\d{1,2})\\s*日?[T\\s]*(?:(?:星期|周)[一二三四五六日天]\\s*)?(上午|下午|晚上|中午|凌晨)?\\s*(\\d{1,2})\\s*[:：时]\\s*(\\d{2})(?:\\s*[:：分]\\s*(\\d{2})\\s*秒?)?(?!\\d)"
    let monthDayTimePattern = "(?<![\\d\\-/\\.年])(\\d{1,2})\\s*(?:[-/]|月)\\s*(\\d{1,2})\\s*日?\\s*(?:(?:星期|周)[一二三四五六日天]\\s*)?(上午|下午|晚上|中午|凌晨)?\\s*(\\d{1,2})\\s*[:：时]\\s*(\\d{2})(?:\\s*[:：分]\\s*(\\d{2})\\s*秒?)?(?!\\d)"
    let relativeDayTimePattern = "(今天|今日|昨天|昨日|前天|前日)\\s*(上午|下午|晚上|中午|凌晨)?\\s*(\\d{1,2})\\s*[:：时]\\s*(\\d{2})(?:\\s*[:：分]\\s*(\\d{2})\\s*秒?)?(?!\\d)"
    let dayTimePattern = "(?<![\\d月])(\\d{1,2})\\s*日\\s*(上午|下午|晚上|中午|凌晨)?\\s*(\\d{1,2})\\s*[:：时]\\s*(\\d{2})(?:\\s*[:：分]\\s*(\\d{2})\\s*秒?)?(?!\\d)"
    let fullDateOnlyPattern = "(?<!\\d)(20\\d{2})\\s*[-/\\.年]\\s*(\\d{1,2})\\s*[-/\\.月]\\s*(\\d{1,2})\\s*日?(?!\\d)"
    let labeledTimeOnlyPattern = "(?<![\\d:：])(上午|下午|晚上|中午|凌晨)?\\s*(\\d{1,2})\\s*[:：时]\\s*(\\d{2})(?:\\s*[:：分]\\s*(\\d{2})\\s*秒?)?(?!\\d)"

    func consider(
      candidate: Date?,
      baseScore: Int,
      hasSeconds: Bool,
      line: String,
      prevLine: String,
      matchRange: NSRange
    ) {
      guard let candidate else { return }
      let y = cal.component(.year, from: candidate)
      guard y >= minYear, y <= maxYear, candidate <= maxFuture else { return }
      if isNoiseTimeContext(line: line, prevLine: prevLine, matchRange: matchRange) { return }

      let labelBonus = timeLabelBonus(line: line, prevLine: prevLine, matchLocation: matchRange.location)
      let score = baseScore + labelBonus + (hasSeconds ? 5 : 0)
      if score > bestScore {
        bestScore = score
        bestDate = candidate
      }
    }

    for (index, line) in lines.enumerated() {
      let prevLine = index > 0 ? lines[index - 1] : ""
      var matchedDateOnLine = false

      // 1. 完整年月日 + 时分(秒)
      for match in allMatches(in: line, pattern: fullDateTimePattern) {
        matchedDateOnLine = true
        let year = substring(line, range: match.range(at: 1)).flatMap(Int.init)
        let month = substring(line, range: match.range(at: 2)).flatMap(Int.init)
        let day = substring(line, range: match.range(at: 3)).flatMap(Int.init)
        let meridiem = substring(line, range: match.range(at: 4))
        let hour = adjustHourForMeridiem(substring(line, range: match.range(at: 5)).flatMap(Int.init), meridiem: meridiem)
        let minute = substring(line, range: match.range(at: 6)).flatMap(Int.init)
        let secStr = substring(line, range: match.range(at: 7))
        let second = secStr.flatMap(Int.init) ?? 0
        let dt = buildValidDateTime(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        consider(
          candidate: dt,
          baseScore: 60,
          hasSeconds: secStr != nil,
          line: line,
          prevLine: prevLine,
          matchRange: match.range
        )
      }

      // 2. 月日 + 时分(秒)
      for match in allMatches(in: line, pattern: monthDayTimePattern) {
        matchedDateOnLine = true
        let month = substring(line, range: match.range(at: 1)).flatMap(Int.init)
        let day = substring(line, range: match.range(at: 2)).flatMap(Int.init)
        let meridiem = substring(line, range: match.range(at: 3))
        let hour = adjustHourForMeridiem(substring(line, range: match.range(at: 4)).flatMap(Int.init), meridiem: meridiem)
        let minute = substring(line, range: match.range(at: 5)).flatMap(Int.init)
        let secStr = substring(line, range: match.range(at: 6))
        let second = secStr.flatMap(Int.init) ?? 0
        var dt = buildValidDateTime(year: nowYear, month: month, day: day, hour: hour, minute: minute, second: second)
        if dt == nil || dt! > maxFuture {
          dt = buildValidDateTime(year: nowYear - 1, month: month, day: day, hour: hour, minute: minute, second: second)
        }
        consider(
          candidate: dt,
          baseScore: 45,
          hasSeconds: secStr != nil,
          line: line,
          prevLine: prevLine,
          matchRange: match.range
        )
      }

      // 3. 相对日期（今天/昨天/前天）+ 时分(秒)
      for match in allMatches(in: line, pattern: relativeDayTimePattern) {
        matchedDateOnLine = true
        let cue = substring(line, range: match.range(at: 1)) ?? ""
        let dayOffset = (cue == "昨天" || cue == "昨日") ? -1 : ((cue == "前天" || cue == "前日") ? -2 : 0)
        guard let todayStart = buildValidDateTime(year: nowYear, month: nowMonth, day: nowDay, hour: 0, minute: 0, second: 0),
              let targetDay = cal.date(byAdding: .day, value: dayOffset, to: todayStart) else { continue }
        let targetComps = cal.dateComponents([.year, .month, .day], from: targetDay)
        let meridiem = substring(line, range: match.range(at: 2))
        let hour = adjustHourForMeridiem(substring(line, range: match.range(at: 3)).flatMap(Int.init), meridiem: meridiem)
        let minute = substring(line, range: match.range(at: 4)).flatMap(Int.init)
        let secStr = substring(line, range: match.range(at: 5))
        let second = secStr.flatMap(Int.init) ?? 0
        let dt = buildValidDateTime(
          year: targetComps.year,
          month: targetComps.month,
          day: targetComps.day,
          hour: hour,
          minute: minute,
          second: second
        )
        consider(
          candidate: dt,
          baseScore: 40,
          hasSeconds: secStr != nil,
          line: line,
          prevLine: prevLine,
          matchRange: match.range
        )
      }

      // 4. 仅“XX日 HH:mm”（银行短信常见格式）
      for match in allMatches(in: line, pattern: dayTimePattern) {
        matchedDateOnLine = true
        let day = substring(line, range: match.range(at: 1)).flatMap(Int.init)
        let meridiem = substring(line, range: match.range(at: 2))
        let hour = adjustHourForMeridiem(substring(line, range: match.range(at: 3)).flatMap(Int.init), meridiem: meridiem)
        let minute = substring(line, range: match.range(at: 4)).flatMap(Int.init)
        let secStr = substring(line, range: match.range(at: 5))
        let second = secStr.flatMap(Int.init) ?? 0
        var dt = buildValidDateTime(year: nowYear, month: nowMonth, day: day, hour: hour, minute: minute, second: second)
        if dt == nil || dt! > maxFuture {
          if let thisMonthFirst = buildValidDateTime(year: nowYear, month: nowMonth, day: 1, hour: 0, minute: 0, second: 0),
             let prevMonth = cal.date(byAdding: .month, value: -1, to: thisMonthFirst) {
            let prevComps = cal.dateComponents([.year, .month], from: prevMonth)
            dt = buildValidDateTime(
              year: prevComps.year,
              month: prevComps.month,
              day: day,
              hour: hour,
              minute: minute,
              second: second
            )
          }
        }
        consider(
          candidate: dt,
          baseScore: 35,
          hasSeconds: secStr != nil,
          line: line,
          prevLine: prevLine,
          matchRange: match.range
        )
      }

      // 5. 仅完整日期（默认 12:00）
      if !matchedDateOnLine {
        for match in allMatches(in: line, pattern: fullDateOnlyPattern) {
          matchedDateOnLine = true
          let year = substring(line, range: match.range(at: 1)).flatMap(Int.init)
          let month = substring(line, range: match.range(at: 2)).flatMap(Int.init)
          let day = substring(line, range: match.range(at: 3)).flatMap(Int.init)
          let dt = buildValidDateTime(year: year, month: month, day: day, hour: 12, minute: 0, second: 0)
          consider(
            candidate: dt,
            baseScore: 25,
            hasSeconds: false,
            line: line,
            prevLine: prevLine,
            matchRange: match.range
          )
        }
      }

      // 6. 带明确时间标签的纯时分，或银行短信紧邻动账动词的纯时分（如「08:50转入」）
      if !matchedDateOnLine {
        let nsLine = line as NSString
        let bankInlineClockPattern = "^\\s*(?:转入|转出|消费|支出|扣款|收入|入账|存入|汇入|汇出|快捷支付|银联消费|网上支付|POS消费|代扣|支取|代发)"
        for match in allMatches(in: line, pattern: labeledTimeOnlyPattern) {
          let labelBonus = timeLabelBonus(line: line, prevLine: prevLine, matchLocation: match.range.location)
          let afterLoc = match.range.location + match.range.length
          let afterText = afterLoc < nsLine.length ? nsLine.substring(from: afterLoc) : ""
          let isBankInlineClock = firstMatch(in: afterText, pattern: bankInlineClockPattern) != nil
          guard labelBonus > 0 || isBankInlineClock else { continue }
          let meridiem = substring(line, range: match.range(at: 1))
          let hour = adjustHourForMeridiem(substring(line, range: match.range(at: 2)).flatMap(Int.init), meridiem: meridiem)
          let minute = substring(line, range: match.range(at: 3)).flatMap(Int.init)
          let secStr = substring(line, range: match.range(at: 4))
          let second = secStr.flatMap(Int.init) ?? 0
          if let dt = buildValidDateTime(year: nowYear, month: nowMonth, day: nowDay, hour: hour, minute: minute, second: second),
             dt <= now.addingTimeInterval(600) {
            consider(
              candidate: dt,
              baseScore: isBankInlineClock ? 28 : 20,
              hasSeconds: secStr != nil,
              line: line,
              prevLine: prevLine,
              matchRange: match.range
            )
          }
        }
      }
    }

    return bestDate
  }

  private func gregorianCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    return cal
  }

  private func adjustHourForMeridiem(_ rawHour: Int?, meridiem: String?) -> Int? {
    guard let rawHour else { return nil }
    guard let meridiem, !meridiem.isEmpty else { return rawHour }
    if meridiem == "下午" || meridiem == "晚上" {
      if rawHour >= 1 && rawHour <= 11 { return rawHour + 12 }
    } else if meridiem == "中午" {
      if rawHour >= 1 && rawHour <= 5 { return rawHour + 12 }
    } else if meridiem == "凌晨" || meridiem == "上午" {
      if rawHour == 12 { return 0 }
    }
    return rawHour
  }

  private func buildValidDateTime(
    year: Int?,
    month: Int?,
    day: Int?,
    hour: Int?,
    minute: Int?,
    second: Int
  ) -> Date? {
    guard let year, let month, let day, let hour, let minute else { return nil }
    guard (1...12).contains(month),
          (1...31).contains(day),
          (0...23).contains(hour),
          (0...59).contains(minute),
          (0...59).contains(second) else {
      return nil
    }
    let cal = gregorianCalendar()
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    guard let date = cal.date(from: comps) else { return nil }
    let check = cal.dateComponents([.year, .month, .day], from: date)
    guard check.year == year, check.month == month, check.day == day else { return nil }
    return date
  }

  private func isNoiseTimeContext(line: String, prevLine: String, matchRange: NSRange) -> Bool {
    let ns = line as NSString
    let left = max(0, matchRange.location - 16)
    let right = min(ns.length, matchRange.location + matchRange.length + 8)
    let localWindow = ns.substring(with: NSRange(location: left, length: max(0, right - left)))
    if noiseTimeLabels.contains(where: { localWindow.contains($0) }) {
      return true
    }
    if matchRange.location <= 2 && !prevLine.isEmpty && prevLine.count <= 14 {
      if noiseTimeLabels.contains(where: { prevLine.contains($0) }) {
        return true
      }
    }
    return false
  }

  private func timeLabelBonus(line: String, prevLine: String, matchLocation: Int) -> Int {
    let ns = line as NSString
    let left = max(0, matchLocation - 18)
    let before = ns.substring(with: NSRange(location: left, length: max(0, matchLocation - left)))
    if strongTimeLabels.contains(where: { before.contains($0) }) { return 50 }
    if matchLocation <= 2 && !prevLine.isEmpty && prevLine.count <= 14 {
      if strongTimeLabels.contains(where: { prevLine.contains($0) }) { return 45 }
    }
    if mediumTimeLabels.contains(where: { before.contains($0) }) { return 30 }
    if matchLocation <= 2 && !prevLine.isEmpty && prevLine.count <= 14 {
      if mediumTimeLabels.contains(where: { prevLine.contains($0) }) { return 25 }
    }
    return 0
  }

  private func inferCategoryId(
    merchant: String,
    text: String,
    type: String,
    categories: [ExpenseCategoryDTO],
    merchantRules: [String: String]
  ) -> String {
    let matchingType = categories.filter { $0.type == type }
    let pool = matchingType.isEmpty ? categories : matchingType
    let lower = text.lowercased()

    // 0. 最高优先级：用户历史「商户 → 分类」记忆学习（跳过旧版残留的 other 兜底规则）
    if !merchantRules.isEmpty {
      let normKey = LedgerStoreBridge.normalizeMerchantKey(merchant)
      if !normKey.isEmpty, let exactId = merchantRules[normKey],
         exactId != "other",
         pool.contains(where: { $0.id == exactId }) {
        return exactId
      }
      var bestKey: String?
      var bestCatId: String?
      for (ruleKey, catId) in merchantRules where ruleKey.count >= 2 && catId != "other" {
        let matched = (!normKey.isEmpty && normKey.contains(ruleKey)) || lower.contains(ruleKey)
        if matched, pool.contains(where: { $0.id == catId }),
           (bestKey == nil || ruleKey.count > bestKey!.count) {
          bestKey = ruleKey
          bestCatId = catId
        }
      }
      if let bestCatId { return bestCatId }
    }

    for cat in pool where lower.contains(cat.name.lowercased()) {
      return cat.id
    }

    let orderedCatIds = [
      "food", "transport", "shopping", "housing", "entertainment",
      "medical", "education", "social", "salary", "refund",
    ]
    func matchBestByLexicon(_ haystack: String) -> String? {
      var bestId: String?
      var bestLen = 0
      for catId in orderedCatIds {
        guard let keywords = categoryKeywords[catId],
              let found = pool.first(where: { $0.id == catId }) else { continue }
        for kw in keywords {
          let k = kw.lowercased()
          if k.count > bestLen && haystack.contains(k) {
            bestLen = k.count
            bestId = found.id
          }
        }
      }
      return bestId
    }

    let lowerMerchant = merchant.lowercased()
    if !lowerMerchant.isEmpty
      && LedgerStoreBridge.isLearnableMerchant(merchant)
      && !LedgerStoreBridge.isMultiCategoryPlatform(merchant),
      let byMerchant = matchBestByLexicon(lowerMerchant) {
      return byMerchant
    }

    if let byFullText = matchBestByLexicon(lower) {
      return byFullText
    }

    if type == "income" {
      return pool.first(where: { $0.id == "refund" })?.id ?? pool.first?.id ?? "refund"
    }
    return pool.first(where: { $0.id == "other" })?.id ?? pool.last?.id ?? "other"
  }

  private func isStructuredReceiptOrSms(_ text: String) -> Bool {
    firstMatch(
      in: text,
      pattern: "支付成功|付款成功|交易成功|账单详情|实付款|实付金额|交易单号|订单号|当前状态|付款方式|支付方式|微信支付凭证|可用额度|尾号\\d{4}|【[^】]{2,12}】"
    ) != nil
  }

  private func splitNaturalClauses(_ text: String) -> [String] {
    let primary = text
      .components(separatedBy: CharacterSet(charactersIn: "\n。；;"))
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    var clauses: [String] = []
    for seg in primary {
      let sub = seg
        .components(separatedBy: CharacterSet(charactersIn: ",，、"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      if sub.count >= 2 && sub.filter({ extractColloquialAmount($0) != nil }).count >= 2 {
        clauses.append(contentsOf: sub)
      } else {
        clauses.append(seg)
      }
    }
    return clauses
  }

  private func parseNaturalClause(
    _ clause: String,
    categories: [ExpenseCategoryDTO],
    sourceAppHint: String?,
    now: Date,
    inheritedDate: Date?,
    merchantRules: [String: String]
  ) -> SwiftParsedPayment? {
    let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let base = parseLocally(
      rawText: trimmed,
      sourceAppHint: sourceAppHint,
      categories: categories,
      referenceNow: now,
      merchantRules: merchantRules
    )
    guard let amount = base.amount ?? extractColloquialAmount(trimmed), isValidAmount(amount) else {
      return nil
    }
    let hasExplicitExpense = firstMatch(
      in: trimmed,
      pattern: "花了|花掉|用了|买了|付了|支付|消费|支出|扣了|扣款|转给(?![你我您])|转账给(?![你我您])|发红包|发了红包|借给|打车|吃了|喝了|点外卖|请客"
    ) != nil
    let hasExplicitIncome = firstMatch(
      in: trimmed,
      pattern: "收到|收了|入账|进账|到账|发工资|领工资|工资到账|发奖金|奖金|报销了|报销到账|报销款|退款|退回|退了|赚了|卖了|卖掉|中奖|兼职收入|分红|收款"
    ) != nil
    let type: String
    if hasExplicitIncome && !hasExplicitExpense {
      type = "income"
    } else if hasExplicitExpense
      && firstMatch(in: trimmed, pattern: "收到|收了|退款|退回|赚了|卖了|卖掉|中奖|入账|进账|报销到账") == nil {
      type = "expense"
    } else if firstMatch(in: trimmed, pattern: "收到|收了|入账|发工资|奖金|报销到账|退款|退回|赚了|兼职收入") != nil {
      type = "income"
    } else {
      type = base.type
    }
    let merchant = cleanNaturalMerchant(trimmed, fallback: base.merchant)
    let clauseTime = base.transactionTime ?? extractColloquialDate(trimmed, now: now) ?? inheritedDate
    let catId = inferCategoryId(
      merchant: merchant,
      text: "\(merchant) \(trimmed)",
      type: type,
      categories: categories,
      merchantRules: merchantRules
    )
    return SwiftParsedPayment(
      amount: amount,
      type: type,
      merchant: merchant,
      paymentMethod: base.paymentMethod,
      suggestedCategoryId: catId,
      transactionTime: clauseTime,
      note: "",
      usedAi: false
    )
  }

  private func extractColloquialAmount(_ clause: String) -> Double? {
    let patterns = [
      "[¥￥]\\s*(\\d{1,7}(?:\\.\\d{1,2})?)",
      "(\\d{1,7}(?:\\.\\d{1,2})?)\\s*(?:块钱|块|元)",
      "(?:花了|花|用了|用|消费|买了|买|付了|付|转了|收了|赚了|报销了|退了)\\s*(\\d{1,7}(?:\\.\\d{1,2})?)",
      "(?<![\\d\\-/:年月日时分])(\\d{1,6}(?:\\.\\d{1,2})?)\\s*$",
    ]
    for pattern in patterns {
      if let raw = firstCapture(in: clause, pattern: pattern),
         let val = parseNumber(raw),
         isValidAmount(val) {
        return val
      }
    }
    return nil
  }

  private func extractColloquialDate(_ clause: String, now: Date) -> Date? {
    let cal = gregorianCalendar()
    let comps = cal.dateComponents([.year, .month, .day], from: now)
    guard let today = buildValidDateTime(year: comps.year, month: comps.month, day: comps.day, hour: 12, minute: 0, second: 0) else {
      return nil
    }
    if clause.contains("昨天") || clause.contains("昨日") {
      return cal.date(byAdding: .day, value: -1, to: today)
    }
    if clause.contains("前天") || clause.contains("前日") {
      return cal.date(byAdding: .day, value: -2, to: today)
    }
    if clause.contains("今天") || clause.contains("今日") {
      return now
    }
    return nil
  }

  private func cleanNaturalMerchant(_ clause: String, fallback: String) -> String {
    var s = clause
    let stripPatterns = [
      "(?:今天|今日|昨天|昨日|前天|前日|早上|上午|中午|下午|晚上|今晚|刚才)\\s*",
      "(?:花了|花|用了|用|付了|付|消费了|消费|支出|买了|买|收了|收到)\\s*[¥￥]?\\s*\\d{1,7}(?:\\.\\d{1,2})?\\s*(?:块钱|块|元)?",
      "[¥￥]?\\s*\\d{1,7}(?:\\.\\d{1,2})?\\s*(?:块钱|块|元)?",
    ]
    for pattern in stripPatterns {
      if let regex = try? NSRegularExpression(pattern: pattern) {
        s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
      }
    }
    s = s.trimmingCharacters(in: CharacterSet(charactersIn: "，,、。:：- \t\n"))
    if s.count >= 2 && s.count <= 24 { return s }
    return fallback
  }

  // MARK: - Regex & String Utilities

  private func allMatches(in text: String, pattern: String) -> [NSTextCheckingResult] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range)
  }

  private func firstMatch(in text: String, pattern: String) -> NSTextCheckingResult? {
    allMatches(in: text, pattern: pattern).first
  }

  private func firstCapture(in text: String, pattern: String) -> String? {
    guard let match = firstMatch(in: text, pattern: pattern), match.numberOfRanges > 1 else {
      return nil
    }
    return substring(text, range: match.range(at: 1))
  }

  private func substring(_ text: String, range: NSRange) -> String? {
    guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else {
      return nil
    }
    return String(text[swiftRange])
  }

  private func clausePrefix(_ text: String, location: Int) -> String {
    let ns = text as NSString
    let start = max(0, location - 20)
    let raw = ns.substring(with: NSRange(location: start, length: max(0, location - start)))
    if let nlRange = raw.range(of: "\n", options: .backwards) {
      let afterNl = String(raw[nlRange.upperBound...]).trimmingCharacters(in: .whitespaces)
      if afterNl.count <= 4 {
        let beforeNl = String(raw[..<nlRange.lowerBound])
        let prevSeps = CharacterSet(charactersIn: ",，。；;\n")
        let prevClause: String
        if let prevRange = beforeNl.rangeOfCharacter(from: prevSeps, options: .backwards) {
          prevClause = String(beforeNl[prevRange.upperBound...])
        } else {
          prevClause = beforeNl
        }
        if endsWithNoiseAmountContext(prevClause) {
          return prevClause
        }
      }
    }
    let seps = CharacterSet(charactersIn: ",\n。；;")
    if let range = raw.rangeOfCharacter(from: seps, options: .backwards) {
      return String(raw[range.upperBound...])
    }
    return raw
  }

  private func endsWithNoiseAmountContext(_ line: String) -> Bool {
    var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = trimmed.last, ":：¥￥ \t".contains(last) {
      trimmed.removeLast()
    }
    guard !trimmed.isEmpty else { return false }
    return noiseAmountContexts.contains { trimmed.hasSuffix($0) }
  }

  private func isAsciiAlnum(_ scalar: UnicodeScalar?) -> Bool {
    guard let v = scalar?.value else { return false }
    return (48...57).contains(v) || (65...90).contains(v) || (97...122).contains(v)
  }

  private func isSmsChromeLine(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return true }
    if firstMatch(in: t, pattern: "^[+＋\\-—·•・|｜/\\\\<>＜＞‹›»()\\s]{1,5}$") != nil {
      return true
    }
    return firstMatch(
      in: t,
      pattern: "(?i)^(?:信息\\s*[·•・\\.\\s]?\\s*短信|短信\\s*/\\s*彩信|iMessage|SMS|发短信|输入信息|已读|已送达|未读|通过短信发送)$"
    ) != nil
  }

  private func isSmsTimeDivider(_ line: String, allowBareClock: Bool = true) -> Bool {
    let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if allowBareClock,
       firstMatch(in: t, pattern: "^(?:上午|下午|晚上|中午|凌晨)?\\s*\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    if firstMatch(in: t, pattern: "^(?:今天|今日|昨天|昨日|前天|前日|星期[一二三四五六日天]|周[一二三四五六日天])\\s*(?:上午|下午|晚上|中午|凌晨)?\\s*\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    if firstMatch(in: t, pattern: "^(?:20\\d{2}年)?\\d{1,2}月\\d{1,2}日\\s*(?:(?:星期|周)[一二三四五六日天]\\s*)?(?:上午|下午|晚上|中午|凌晨)?\\s*\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    if firstMatch(in: t, pattern: "^20\\d{2}[-/\\.]\\d{1,2}[-/\\.]\\d{1,2}\\s+\\d{1,2}:\\d{2}$") != nil {
      return true
    }
    return false
  }

  private func hasBankSmsBodyCue(_ text: String) -> Bool {
    firstMatch(
      in: text,
      pattern: "尾号\\s*\\d{4}|您尾号|您账户|您的?(?:借记卡|储蓄卡|信用卡|银行卡|账户)|人民币活期|可用余额|当前余额|活期余额|交易后余额|账户余额|可用额度|【[^】]{2,14}(?:银行|信用卡|农商|邮储|招行|工行|建行|农行|中行|交行|浦发|广发|中信|兴业|光大|民生|华夏)[^】]{0,6}】"
    ) != nil
  }

  private func joinWrappedSmsLines(_ bodyLines: [String]) -> String {
    var result = ""
    for raw in bodyLines {
      let part = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if part.isEmpty { continue }
      if !result.isEmpty {
        if isAsciiAlnum(result.unicodeScalars.last) && isAsciiAlnum(part.unicodeScalars.first) {
          result.append(" ")
        }
      }
      result.append(part)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func extractBankSmsBlocks(_ lines: [String]) -> [(timeLine: String?, body: String, threadBankHint: String?)] {
    guard !lines.isEmpty else { return [] }
    let joined = lines.joined(separator: "\n")
    if isChatTransferScreen(joined) { return [] }
    if firstMatch(
      in: joined,
      pattern: "交易单号|商户单号|订单号|订单编号|当前状态|收单机构|商户全称|收款方全称|账单详情|实付款|实付金额|支付成功|付款成功|交易成功|付款方式|支付方式|微信支付凭证"
    ) != nil {
      return []
    }
    guard hasBankSmsBodyCue(joined) else { return [] }

    var headerBankHint: String?
    var blocks: [(timeLine: String?, body: String, threadBankHint: String?)] = []
    var pendingTime: String?
    var currentBody: [String] = []

    func flush() {
      guard !currentBody.isEmpty else { return }
      let body = joinWrappedSmsLines(currentBody)
      if !body.isEmpty {
        blocks.append((timeLine: pendingTime, body: body, threadBankHint: headerBankHint))
      }
      currentBody = []
      pendingTime = nil
    }

    let topHeaderNoisePattern = "(?i)^(?:[<＜‹]\\s*\\d*|\\d{1,3}|100%?|\\d{1,2}:\\d{2}|5G|4G|3G|LTE|Wi-?Fi|中国移动|中国联通|中国电信|955\\d{2}\\s*[>›»]?)$"
    let leadingSigPattern = "^【[^】]{2,16}】"
    let trailingSigPattern = "【[^】]{2,16}】\\s*$"
    let pureSigPattern = "^【[^】]{2,16}】$"
    let smsOpenerPattern = "^(?:您尾号|您账户|您的?(?:借记卡|储蓄卡|信用卡|银行卡|尾号|账户)|尊敬的客户)"

    for (i, raw) in lines.enumerated() {
      let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if isSmsChromeLine(line) { continue }

      if i < 8 && headerBankHint == nil, let codeBank = extractBankFromShortcode(line) {
        headerBankHint = codeBank
      }

      if blocks.isEmpty && currentBody.isEmpty && pendingTime == nil && i < 8,
         firstMatch(in: line, pattern: topHeaderNoisePattern) != nil {
        continue
      }

      if isSmsTimeDivider(line, allowBareClock: i >= 3) {
        flush()
        pendingTime = line
        continue
      }

      if firstMatch(in: line, pattern: pureSigPattern) != nil {
        if let lastLine = currentBody.last,
           firstMatch(in: lastLine, pattern: "[元。]|余额|额度|转入|转出|消费|支出|扣款|下载|提醒") != nil {
          currentBody.append(line)
          flush()
        } else {
          flush()
          currentBody.append(line)
        }
        continue
      }

      let startsWithSig = firstMatch(in: line, pattern: leadingSigPattern) != nil
      let startsWithOpener = firstMatch(in: line, pattern: smsOpenerPattern) != nil
      if (startsWithSig || startsWithOpener) && !currentBody.isEmpty {
        flush()
      }

      currentBody.append(line)

      if !startsWithSig && firstMatch(in: line, pattern: trailingSigPattern) != nil {
        flush()
      }
    }
    flush()

    guard !blocks.isEmpty else { return [] }
    let fallbackBank = headerBankHint ?? blocks.compactMap { extractNormalizedBank($0.body) }.last
    return blocks.map { (timeLine: $0.timeLine, body: $0.body, threadBankHint: $0.threadBankHint ?? fallbackBank) }
  }

  private func isolateLatestBankSmsLines(_ lines: [String]) -> [String]? {
    let blocks = extractBankSmsBlocks(lines)
    guard !blocks.isEmpty else { return nil }
    if blocks.count == 1 && !hasBankSmsBodyCue(blocks[0].body) {
      return nil
    }

    var latestIdx = blocks.count - 1
    while latestIdx > 0 {
      let cand = blocks[latestIdx].body.trimmingCharacters(in: .whitespacesAndNewlines)
      let isTinyIconNoise = cand.count <= 5
        && !hasBankSmsBodyCue(cand)
        && firstMatch(in: cand, pattern: "\\d") == nil
      if isTinyIconNoise {
        latestIdx -= 1
      } else {
        break
      }
    }
    let latest = blocks[latestIdx]
    var body = latest.body
    if extractNormalizedBank(body) == nil, let hint = latest.threadBankHint, !hint.isEmpty {
      body = "\(body)【\(hint)】"
    }
    var out: [String] = []
    if let tl = latest.timeLine, !tl.isEmpty {
      out.append(tl)
    }
    out.append(body)
    return out
  }

  func isolateLatestBankSmsText(_ rawText: String) -> String? {
    let normalized = sanitizeOcrText(rawText)
    guard !normalized.isEmpty else { return nil }
    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard let isolated = isolateLatestBankSmsLines(stripAdAndPromoLines(lines)) else {
      return nil
    }
    return isolated.joined(separator: "\n")
  }

  func extractBankSmsTransactions(
    rawText: String,
    sourceAppHint: String?,
    categories: [ExpenseCategoryDTO],
    referenceNow: Date = Date(),
    merchantRules: [String: String] = [:],
    preferAccountPaymentMethod: Bool = true
  ) -> [SwiftParsedPayment] {
    if isOwnAppScreen(rawText) { return [] }
    let normalized = sanitizeOcrText(rawText)
    guard !normalized.isEmpty else { return [] }
    let lines = normalized
      .components(separatedBy: "\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let blocks = extractBankSmsBlocks(stripAdAndPromoLines(lines))
    guard blocks.count >= 2 else { return [] }

    var items: [SwiftParsedPayment] = []
    for block in blocks {
      guard hasBankSmsBodyCue(block.body) else { continue }
      var body = block.body
      if extractNormalizedBank(body) == nil, let hint = block.threadBankHint, !hint.isEmpty {
        body = "\(body)【\(hint)】"
      }
      let blockText: String
      if let tl = block.timeLine, !tl.isEmpty {
        blockText = "\(tl)\n\(body)"
      } else {
        blockText = body
      }
      if isNonTransactionMessage(blockText) { continue }
      let parsed = parseLocally(
        rawText: blockText,
        sourceAppHint: sourceAppHint,
        categories: categories,
        referenceNow: referenceNow,
        merchantRules: merchantRules,
        preferAccountPaymentMethod: preferAccountPaymentMethod
      )
      if let amt = parsed.amount, amt > 0 {
        items.append(parsed)
      }
    }
    return items
  }

  private func extractBankSmsMemoMerchant(_ text: String) -> String? {
    guard hasBankSmsBodyCue(text) else { return nil }

    func cleanBankMemo(_ raw: String) -> String? {
      var memo = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "[]()（）【】 "))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard memo.count >= 2, memo.count <= 36 else { return nil }
      if firstMatch(in: memo, pattern: "(?i)^(?:人民币|RMB|CNY|活期|定期|尾号\\d{4}|\\d+)$") != nil {
        return nil
      }
      if memo.hasSuffix("银行") && memo.count <= 10 { return nil }

      if let batchMatch = firstMatch(in: memo, pattern: "^(工资|代发工资|代发|薪资|奖金|报销)\\s*\\d+[_\\-\\s]+(.+)$"),
         let tag = substring(memo, range: batchMatch.range(at: 1)),
         let restRaw = substring(memo, range: batchMatch.range(at: 2)) {
        let rest = restRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.count >= 2 {
          if rest.contains(tag)
            || (tag == "工资" && rest.contains("薪"))
            || (tag == "代发" && (rest.contains("工资") || rest.contains("薪资"))) {
            memo = rest
          } else {
            memo = "\(tag) \(rest)"
          }
        }
      }

      let cleaned = cleanMerchant(memo)
      if cleaned.count >= 2 && cleaned.count <= 28 && isLikelyMerchantLine(cleaned) {
        return cleaned
      }
      return nil
    }

    if let afterAmt = firstCapture(in: text, pattern: "元\\s*[\\[\\(（]([^\\]\\)）\\n]{2,36})[\\]\\)）]"),
       let hit = cleanBankMemo(afterAmt) {
      return hit
    }
    if let afterVerb = firstCapture(in: text, pattern: "(?:收入|转入|转出|支出|入账|代发)\\s*[\\(\\[（]([^\\)）\\]\\n]{2,24})[\\)\\]）]"),
       let hit = cleanBankMemo(afterVerb) {
      return hit
    }
    return nil
  }

  private func isNonTransactionMessage(_ text: String) -> Bool {
    let target = isolateLatestBankSmsText(text) ?? text
    if firstMatch(
      in: target,
      pattern: "验证码|校验码|动态码|动态密码|切勿泄露|请勿泄露|本期账单|应还金额|最低还款|最后还款日"
    ) != nil {
      return true
    }

    let hasPromoCue = firstMatch(
      in: target,
      pattern: "退订|回T|回复T|领券|点击领取|立即领取|话费券|代金券|优惠券|神券|无门槛|最高享|最高可领|免费领|抽奖|抢购|活动火热|待使用|即将过期|限时优惠|分期优惠"
    ) != nil
    if !hasPromoCue { return false }

    let hasConfirmedTx = firstMatch(
      in: target,
      pattern: "消费|支出|扣款|实付|总实付|实际付款|支付成功|付款成功|交易成功|已支付|已扣款|支付金额|转入|转出|入账|代发|工资|退款成功|已完成退款|已全额退款|已退款|退回金额|收到转账|收款成功|买单|行程已结束|费用说明|费用明细|订单已送达|订单编号|服务单号|车费卫士|一口价|群收款|已收齐|已收到"
    ) != nil
    return !hasConfirmedTx
  }

  private func isNoiseAmountContext(_ context: String, matchText: String) -> Bool {
    let trimmedCtx = context.trimmingCharacters(in: .whitespaces)
    for noise in noiseAmountContexts {
      if noise == "尾号" || noise == "卡号" {
        if firstMatch(in: trimmedCtx, pattern: "(?:尾号|卡号)\\s*[:：]?\\s*$") != nil {
          return true
        }
        continue
      }
      if context.contains(noise) && !matchText.contains("实付") {
        return true
      }
    }
    return false
  }

  private func isPureTimeOrDate(_ line: String) -> Bool {
    if line.hasPrefix("-") || line.hasPrefix("+") { return false }
    guard firstMatch(in: line, pattern: "^[\\d:\\-/\\s\\.年月日时時分秒]+$") != nil else {
      return false
    }
    return firstMatch(in: line, pattern: "[:/年月日时時分秒]|\\d-\\d|\\d+\\.\\d+\\.\\d+") != nil
  }

  private func parseNumber(_ raw: String) -> Double? {
    Double(raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
  }

  private func isValidAmount(_ val: Double) -> Bool {
    val > 0 && val <= 1_000_000
  }

  private func extractCardTailNote(_ text: String) -> String {
    let patterns = [
      "(?:尾号|卡尾号|卡号末四位|末四位)\\s*[:：]?\\s*(\\d{4})(?!\\d)",
      "(?:储蓄卡|信用卡|借记卡|银行卡)\\s*[\\(（]\\s*(\\d{4})\\s*[\\)）]",
    ]
    for pattern in patterns {
      if let tail = firstCapture(in: text, pattern: pattern), !tail.isEmpty {
        return "尾号\(tail)"
      }
    }
    return ""
  }

  private func cleanMerchant(_ raw: String) -> String {
    var s = raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "【】[]·•●○◦▪▫✓✔√✅☑- "))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let replaceRules: [(String, String)] = [
      ("^(?:财付通|微信支付|支付宝|银联|云闪付|网联|美团点评|京东支付|抖音支付|快捷支付|网上支付)\\s*[\\-—/:：]\\s*", ""),
      ("^(?:自营|京东自营|闪购|淘宝|天猫|百亿补贴|品牌认证|官方旗舰|品牌)\\s+", ""),
      ("\\s*(?:品牌认证|官方旗舰(?!店)|进店逛逛|进店|已签收|卖家已发货)\\s*", " "),
      ("\\s*[>›»]+\\s*$", ""),
      ("\\s+", " "),
    ]
    for (pat, rep) in replaceRules {
      if let regex = try? NSRegularExpression(pattern: pat) {
        s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: rep)
      }
    }
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let entityAliases: [(String, String)] = [
      ("上海拉扎斯", "饿了么"),
      ("拉扎斯", "饿了么"),
      ("北京三快", "美团"),
      ("三快在线", "美团"),
      ("上海汉涛", "美团"),
      ("汉涛信息", "美团"),
      ("上海寻梦信息", "拼多多"),
      ("上海寻梦", "拼多多"),
      ("北京京东世纪", "京东"),
      ("小桔科技", "滴滴出行"),
      ("滴滴出行科技", "滴滴出行"),
      ("金拱门", "麦当劳"),
      ("百胜餐饮", "肯德基"),
      ("中铁网络", "12306铁路"),
      ("瑞幸咖啡中国", "瑞幸咖啡"),
      ("星巴克企业管理", "星巴克"),
      ("海底捞餐饮", "海底捞"),
      ("山姆会员商店", "山姆"),
      ("盒马鲜生", "盒马"),
      ("深圳市腾讯计算机", "腾讯"),
      ("苹果电子产品商贸", "Apple Store"),
    ]
    for (needle, alias) in entityAliases {
      if s.contains(needle) {
        return alias
      }
    }
    return s
  }

  private func isLikelyMerchantLine(_ line: String) -> Bool {
    if line.count < 2 || line.count > 32 { return false }
    if isPureTimeOrDate(line) { return false }
    if firstMatch(in: line, pattern: "^[¥\\-+\\d,\\.\\s元>›»]+$") != nil { return false }
    if firstMatch(in: line, pattern: "^\\d{6,}$") != nil { return false }
    if firstMatch(in: line, pattern: "1\\d{2}\\*{3,4}\\d{4}") != nil { return false }
    if firstMatch(in: line, pattern: "(?:信息产业园|地块|有限公司|街道.*号|村\\d+号|路\\d+号)") != nil { return false }
    if firstMatch(in: line, pattern: "(?i)https?://|www\\.|\\.com\\.cn|\\.cn/") != nil { return false }
    if firstMatch(in: line, pattern: "^(?:您尾号|您账户|您的|\\d{1,2}:\\d{2}\\s+)") != nil {
      return false
    }
    if firstMatch(in: line, pattern: "\\d+(?:\\.\\d+)?\\s*(?:元|折|公里|分钟)|可抵|话费券|优惠券|无门槛|点击领|你有一笔") != nil {
      return false
    }
    if merchantNoisePhrases.contains(where: { line == $0 || line.hasPrefix("\($0):") || line.hasPrefix("\($0) ") }) {
      return false
    }
    let rejectContains = [
      "余额", "银行卡", "尾号", "验证码", "客服",
      "致电", "公众号", "交易提醒", "下载APP", "下载 APP",
      "人民币活期", "如非本人", "挂失", "已成功签约", "回复TD", "退订",
      "信息・短信", "信息·短信",
      "您的订单", "感谢您对", "可对快递员", "确认商品无误", "自动确认收货", "暂不支持发起退款",
    ]
    if rejectContains.contains(where: { line.contains($0) }) {
      return false
    }
    return true
  }
}
