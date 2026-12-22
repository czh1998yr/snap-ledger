import AppIntents
import SwiftUI
import WidgetKit

// MARK: - 4 套可切换视觉主题（长按小组件 → 编辑小组件 → 视觉主题）

enum WidgetThemeStyle: String, AppEnum {
  case obsidianGlow = "obsidian"
  case celadonGold = "celadon"
  case liquidGlass = "liquid"
  case ukiyoWave = "ukiyo"

  static var typeDisplayRepresentation: TypeDisplayRepresentation {
    TypeDisplayRepresentation(name: "视觉主题")
  }

  static var caseDisplayRepresentations: [WidgetThemeStyle: DisplayRepresentation] {
    [
      .obsidianGlow: DisplayRepresentation(
        title: "玄海流光",
        subtitle: "暗黑科技水墨 · 霓虹玉环与 7 日潮汐曲线"
      ),
      .celadonGold: DisplayRepresentation(
        title: "青瓷鎏金",
        subtitle: "宋韵黑金 · 香槟金箔与海浪底纹"
      ),
      .liquidGlass: DisplayRepresentation(
        title: "琉璃潮汐",
        subtitle: "液态玻璃 · 极光海蓝与双层波浪水位球"
      ),
      .ukiyoWave: DisplayRepresentation(
        title: "浮世浪涌",
        subtitle: "潮酷撞色 · 红日叠浪与立体按键"
      ),
    ]
  }
}

struct HaiLedgerThemeIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource = "海先生视觉风格"
  static var description = IntentDescription("随时切换 4 套高颜值桌面小组件主题。")

  @Parameter(title: "视觉主题", default: .obsidianGlow)
  var theme: WidgetThemeStyle

  init() {}

  init(theme: WidgetThemeStyle) {
    self.theme = theme
  }
}

// MARK: - 深链常量（严格符合 RFC 3986，主机名不含下划线）

private enum InkWidgetDeepLink {
  static let quickAdd = URL(string: "hailedger://open?action=quick_add")!
  static let ai = URL(string: "hailedger://open?action=ai")!
  static let stats = URL(string: "hailedger://open?action=stats")!
  static let ledger = URL(string: "hailedger://open?action=ledger")!
}

// MARK: - 颜色与格式工具

private extension Color {
  init(hex: String) {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var value: UInt64 = 0
    Scanner(string: cleaned).scanHexInt64(&value)
    let r, g, b: Double
    if cleaned.count == 6 {
      r = Double((value >> 16) & 0xFF) / 255.0
      g = Double((value >> 8) & 0xFF) / 255.0
      b = Double(value & 0xFF) / 255.0
    } else {
      r = 0.20
      g = 0.65
      b = 0.76
    }
    self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
  }

  /// 深色主题下自动提亮低明度水墨色，确保分类徽章通透醒目。
  init(luminousHex hex: String) {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var value: UInt64 = 0
    Scanner(string: cleaned).scanHexInt64(&value)
    var r = 0.30
    var g = 0.85
    var b = 0.88
    if cleaned.count == 6 {
      r = Double((value >> 16) & 0xFF) / 255.0
      g = Double((value >> 8) & 0xFF) / 255.0
      b = Double(value & 0xFF) / 255.0
    }
    let luma = 0.299 * r + 0.587 * g + 0.114 * b
    if luma < 0.62 {
      let lift = (0.75 - luma) / max(0.01, 1.0 - luma)
      r = r + (1.0 - r) * lift * 0.82
      g = g + (1.0 - g) * lift * 0.82
      b = b + (1.0 - b) * lift * 0.82
    }
    self.init(.sRGB, red: min(1, r), green: min(1, g), blue: min(1, b), opacity: 1.0)
  }
}

private enum InkWidgetFormat {
  static func money(_ amount: Double, compact: Bool = false) -> String {
    let absVal = abs(amount)
    if absVal < 0.005 {
      return compact ? "¥0" : "¥0.00"
    }
    if compact && absVal >= 10000 {
      return String(format: "¥%.2f万", absVal / 10000.0)
    }
    if compact {
      if abs(absVal - absVal.rounded()) < 0.005 {
        return String(format: "¥%.0f", absVal)
      }
      return String(format: "¥%.1f", absVal)
    }
    return String(format: "¥%.2f", absVal)
  }

  static func shortMonthTitle(from label: String) -> String {
    if let range = label.range(of: "年") {
      return String(label[range.upperBound...])
    }
    return label.isEmpty ? "本月" : label
  }
}

// MARK: - 4 套主题 1:1 设计图精准 Token

private struct WidgetThemeSpec {
  let style: WidgetThemeStyle
  let isDark: Bool
  let primaryText: Color
  let secondaryText: Color
  let mutedText: Color
  let accent: Color
  let secondaryAccent: Color
  let danger: Color
  let cardFill: Color
  let cardBorder: Color
  let divider: Color
  let track: Color
  let ringColors: [Color]
  let ctaStart: Color
  let ctaEnd: Color
  let ctaBorder: Color
  let useSerif: Bool

  static func of(_ style: WidgetThemeStyle) -> WidgetThemeSpec {
    switch style {
    case .obsidianGlow:
      return WidgetThemeSpec(
        style: style,
        isDark: true,
        primaryText: .white,
        secondaryText: Color(hex: "#A9D5DC"),
        mutedText: Color(hex: "#8FB1BD"),
        accent: Color(hex: "#4BF0D6"),
        secondaryAccent: Color(hex: "#7B61FF"),
        danger: Color(hex: "#FF6B5B"),
        cardFill: Color.white.opacity(0.06),
        cardBorder: Color.white.opacity(0.12),
        divider: Color.white.opacity(0.09),
        track: Color.white.opacity(0.11),
        ringColors: [Color(hex: "#4BF0D6"), Color(hex: "#28A9C8"), Color(hex: "#7B61FF")],
        ctaStart: Color(hex: "#E24E3B"),
        ctaEnd: Color(hex: "#AF291A"),
        ctaBorder: Color.white.opacity(0.20),
        useSerif: false
      )

    case .celadonGold:
      return WidgetThemeSpec(
        style: style,
        isDark: true,
        primaryText: Color(hex: "#FFF4DC"),
        secondaryText: Color(hex: "#E8C684"),
        mutedText: Color(hex: "#C5BDA9"),
        accent: Color(hex: "#F5D99B"),
        secondaryAccent: Color(hex: "#7ECAB6"),
        danger: Color(hex: "#FF7B6B"),
        cardFill: Color(hex: "#081215").opacity(0.46),
        cardBorder: Color(hex: "#E8C684").opacity(0.32),
        divider: Color(hex: "#E8C684").opacity(0.18),
        track: Color(hex: "#E8C684").opacity(0.16),
        ringColors: [Color(hex: "#F7DF9E"), Color(hex: "#D4A657"), Color(hex: "#9A7231")],
        ctaStart: Color(hex: "#C73929"),
        ctaEnd: Color(hex: "#962216"),
        ctaBorder: Color(hex: "#F6D89A").opacity(0.52),
        useSerif: true
      )

    case .liquidGlass:
      return WidgetThemeSpec(
        style: style,
        isDark: true,
        primaryText: .white,
        secondaryText: Color(hex: "#C8F6FF"),
        mutedText: Color.white.opacity(0.84),
        accent: Color(hex: "#69F0FF"),
        secondaryAccent: Color(hex: "#FFB482"),
        danger: Color(hex: "#FF8470"),
        cardFill: Color.white.opacity(0.14),
        cardBorder: Color.white.opacity(0.28),
        divider: Color.white.opacity(0.16),
        track: Color.black.opacity(0.25),
        ringColors: [Color(hex: "#69F0FF"), Color(hex: "#33B8D6"), Color(hex: "#FFB482")],
        ctaStart: Color(hex: "#FF6D52"),
        ctaEnd: Color(hex: "#D43B29"),
        ctaBorder: Color.white.opacity(0.38),
        useSerif: false
      )

    case .ukiyoWave:
      return WidgetThemeSpec(
        style: style,
        isDark: false,
        primaryText: Color(hex: "#13222B"),
        secondaryText: Color(hex: "#172E3B"),
        mutedText: Color(hex: "#4C5C65"),
        accent: Color(hex: "#2A6F82"),
        secondaryAccent: Color(hex: "#D43E2A"),
        danger: Color(hex: "#D43E2A"),
        cardFill: Color(hex: "#FFFDF8"),
        cardBorder: Color(hex: "#172E3B"),
        divider: Color(hex: "#172E3B").opacity(0.15),
        track: Color(hex: "#E2D5B8"),
        ringColors: [Color(hex: "#2A6F82"), Color(hex: "#172E3B"), Color(hex: "#D43E2A")],
        ctaStart: Color(hex: "#D43E2A"),
        ctaEnd: Color(hex: "#C93522"),
        ctaBorder: Color(hex: "#172E3B"),
        useSerif: false
      )
    }
  }
}

// MARK: - 跨日校正与 Timeline Provider

struct HaiLedgerWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetSnapshot
  let theme: WidgetThemeStyle
}

private enum SnapshotDateNormalizer {
  static func normalize(_ raw: WidgetSnapshot, now: Date) -> WidgetSnapshot {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let fallbackIso = ISO8601DateFormatter()
    guard let updatedAt = iso.date(from: raw.updatedAtIso) ?? fallbackIso.date(from: raw.updatedAtIso) else {
      return raw
    }
    let cal = Calendar.current
    if cal.isDate(updatedAt, inSameDayAs: now) {
      return raw
    }

    let sameMonth = cal.isDate(updatedAt, equalTo: now, toGranularity: .month)
    let totalDays = cal.range(of: .day, in: .month, for: now)?.count ?? 30
    let currentDay = cal.component(.day, from: now)
    let remainingDays = max(1, totalDays - currentDay + 1)

    let daysShift = max(
      0,
      cal.dateComponents([.day], from: cal.startOfDay(for: updatedAt), to: cal.startOfDay(for: now)).day ?? 1
    )
    let old7 = raw.effectiveLast7DaysExpenses
    let shifted7: [Double] = daysShift >= 7
      ? Array(repeating: 0, count: 7)
      : Array(old7.dropFirst(daysShift)) + Array(repeating: 0, count: daysShift)

    if sameMonth {
      let remaining = max(0, raw.monthlyBudget - raw.monthExpense)
      return WidgetSnapshot(
        updatedAtIso: raw.updatedAtIso,
        monthLabel: raw.monthLabel,
        todayExpense: 0,
        todayCount: 0,
        monthExpense: raw.monthExpense,
        monthIncome: raw.monthIncome,
        monthlyBudget: raw.monthlyBudget,
        dailyAllowance: raw.monthlyBudget > 0 ? (remaining / Double(remainingDays)) : 0,
        remainingDaysInMonth: remainingDays,
        topCategories: raw.topCategories,
        recentTransactions: raw.recentTransactions,
        quickCategories: raw.quickCategories,
        last7DaysExpenses: shifted7
      )
    }

    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy年M月"
    return WidgetSnapshot(
      updatedAtIso: raw.updatedAtIso,
      monthLabel: fmt.string(from: now),
      todayExpense: 0,
      todayCount: 0,
      monthExpense: 0,
      monthIncome: 0,
      monthlyBudget: raw.monthlyBudget,
      dailyAllowance: raw.monthlyBudget > 0 ? (raw.monthlyBudget / Double(remainingDays)) : 0,
      remainingDaysInMonth: remainingDays,
      topCategories: [],
      recentTransactions: raw.recentTransactions,
      quickCategories: raw.quickCategories,
      last7DaysExpenses: shifted7
    )
  }

  static func nextRefreshDate(from now: Date) -> Date {
    let cal = Calendar.current
    let nextHour = cal.date(byAdding: .hour, value: 1, to: now) ?? now.addingTimeInterval(3600)
    let tomorrowStart = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
      .map { $0.addingTimeInterval(5) } ?? nextHour
    return min(nextHour, tomorrowStart)
  }
}

struct HaiLedgerAppIntentProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> HaiLedgerWidgetEntry {
    HaiLedgerWidgetEntry(date: Date(), snapshot: .placeholder, theme: .obsidianGlow)
  }

  func snapshot(for configuration: HaiLedgerThemeIntent, in context: Context) async -> HaiLedgerWidgetEntry {
    let raw = WidgetSnapshotStore.load()
    if context.isPreview, (raw == nil || (raw!.recentTransactions.isEmpty && raw!.monthExpense <= 0)) {
      return HaiLedgerWidgetEntry(date: Date(), snapshot: .placeholder, theme: configuration.theme)
    }
    let normalized = SnapshotDateNormalizer.normalize(raw ?? .empty, now: Date())
    return HaiLedgerWidgetEntry(date: Date(), snapshot: normalized, theme: configuration.theme)
  }

  func timeline(for configuration: HaiLedgerThemeIntent, in context: Context) async -> Timeline<HaiLedgerWidgetEntry> {
    let now = Date()
    let normalized = SnapshotDateNormalizer.normalize(WidgetSnapshotStore.load() ?? .empty, now: now)
    let entry = HaiLedgerWidgetEntry(date: now, snapshot: normalized, theme: configuration.theme)
    return Timeline(entries: [entry], policy: .after(SnapshotDateNormalizer.nextRefreshDate(from: now)))
  }
}

struct HaiLedgerStaticProvider: TimelineProvider {
  func placeholder(in context: Context) -> HaiLedgerWidgetEntry {
    HaiLedgerWidgetEntry(date: Date(), snapshot: .placeholder, theme: .obsidianGlow)
  }

  func getSnapshot(in context: Context, completion: @escaping (HaiLedgerWidgetEntry) -> Void) {
    let raw = WidgetSnapshotStore.load()
    if context.isPreview, (raw == nil || (raw!.recentTransactions.isEmpty && raw!.monthExpense <= 0)) {
      completion(HaiLedgerWidgetEntry(date: Date(), snapshot: .placeholder, theme: .obsidianGlow))
      return
    }
    completion(
      HaiLedgerWidgetEntry(
        date: Date(),
        snapshot: SnapshotDateNormalizer.normalize(raw ?? .empty, now: Date()),
        theme: .obsidianGlow
      )
    )
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<HaiLedgerWidgetEntry>) -> Void) {
    let now = Date()
    let entry = HaiLedgerWidgetEntry(
      date: now,
      snapshot: SnapshotDateNormalizer.normalize(WidgetSnapshotStore.load() ?? .empty, now: now),
      theme: .obsidianGlow
    )
    completion(Timeline(entries: [entry], policy: .after(SnapshotDateNormalizer.nextRefreshDate(from: now))))
  }
}

// MARK: - 核心背景与图形原语（严格 1:1 对齐 4 套视觉设计图）

private struct TidalWaveShape: Shape {
  var phase: Double = 0.0
  var heightRatio: Double = 0.55
  var amplitude: Double = 0.16

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let baseY = rect.height * (1.0 - heightRatio)
    let amp = rect.height * amplitude
    path.move(to: CGPoint(x: 0, y: rect.height))
    path.addLine(to: CGPoint(x: 0, y: baseY))
    let steps = 28
    for i in 0...steps {
      let progress = Double(i) / Double(steps)
      let x = rect.width * progress
      let y = baseY + sin(progress * .pi * 2.0 + phase) * amp
      path.addLine(to: CGPoint(x: x, y: y))
    }
    path.addLine(to: CGPoint(x: rect.width, y: rect.height))
    path.closeSubpath()
    return path
  }
}

/// 方案 A 发光潮汐浪脊线
private struct TidalCrestLine: Shape {
  var phase: Double = 0.6
  var heightRatio: Double = 0.52
  var amplitude: Double = 0.18

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let baseY = rect.height * (1.0 - heightRatio)
    let amp = rect.height * amplitude
    let steps = 28
    for i in 0...steps {
      let progress = Double(i) / Double(steps)
      let x = rect.width * progress
      let y = baseY + sin(progress * .pi * 2.0 + phase) * amp
      if i == 0 {
        path.move(to: CGPoint(x: x, y: y))
      } else {
        path.addLine(to: CGPoint(x: x, y: y))
      }
    }
    return path
  }
}

/// 方案 B 宋韵青海波（Seigaiha）金箔细纹背景
private struct CeladonWavePatternView: View {
  var body: some View {
    GeometryReader { geo in
      let radius: CGFloat = 26
      let stepX = radius * 1.85
      let cols = Int(geo.size.width / stepX) + 2
      Canvas { ctx, size in
        let gold = Color(hex: "#E8C684")
        for row in 0..<2 {
          let rowOffset = row == 0 ? 0.0 : stepX * 0.5
          let cy = size.height + 6 - CGFloat(row) * 16
          for col in -1...cols {
            let cx = CGFloat(col) * stepX + rowOffset
            for ring in [radius, radius * 0.72, radius * 0.44] {
              let rect = CGRect(x: cx - ring, y: cy - ring, width: ring * 2, height: ring * 2)
              ctx.stroke(Path(ellipseIn: rect), with: .color(gold.opacity(row == 0 ? 0.28 : 0.16)), lineWidth: 0.9)
            }
          }
        }
      }
    }
  }
}

/// 方案 D 专属：用独立底层偏移矩形实现潮牌硬阴影，彻底隔离前景文字/图标，100% 杜绝重影！
private struct UkiyoHardShadowBox: View {
  let cornerRadius: CGFloat
  let fillColor: Color
  let borderColor: Color
  var borderWidth: CGFloat = 1.5
  let shadowColor: Color
  var offsetX: CGFloat = 2.0
  var offsetY: CGFloat = 2.0

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(shadowColor)
        .offset(x: offsetX, y: offsetY)
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(fillColor)
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .strokeBorder(borderColor, lineWidth: borderWidth)
    }
  }
}

private enum UkiyoBackdropStyle {
  case smallBudgetWaves  // 小号预算卡：鲜红太阳 + 下半部双层深靛叠浪
  case mediumQuickSun    // 中号速记卡：右上鲜红太阳 + 右下青波
  case cleanSunAccent    // 大号/列表卡：顶部淡红日点缀，保持大面积暖宣高对比度
}

/// 4 套主题全铺画布背景（含边缘 ContainerRelativeShape 专属光边/金边/黑粗框）
private struct ThemeWidgetBackground: View {
  @Environment(\.widgetFamily) private var family
  let theme: WidgetThemeStyle
  var ukiyoStyle: UkiyoBackdropStyle = .cleanSunAccent

  var body: some View {
    switch theme {
    case .obsidianGlow:
      ZStack {
        LinearGradient(
          colors: [Color(hex: "#0B161C"), Color(hex: "#13252F"), Color(hex: "#091217")],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        Circle()
          .fill(RadialGradient(colors: [Color(hex: "#38D9E0").opacity(0.28), .clear], center: .center, startRadius: 4, endRadius: 115))
          .frame(width: 230, height: 230)
          .offset(x: 92, y: -64)
        Circle()
          .fill(RadialGradient(colors: [Color(hex: "#E24E3B").opacity(0.20), .clear], center: .center, startRadius: 4, endRadius: 96))
          .frame(width: 190, height: 190)
          .offset(x: -90, y: 74)
        VStack {
          Spacer()
          ZStack {
            TidalWaveShape(phase: 0.6, heightRatio: 0.62, amplitude: 0.18)
              .fill(
                LinearGradient(
                  colors: [Color(hex: "#38D9E0").opacity(0.20), .clear],
                  startPoint: .top,
                  endPoint: .bottom
                )
              )
            TidalCrestLine(phase: 0.6, heightRatio: 0.62, amplitude: 0.18)
              .stroke(Color(hex: "#5CE1E6").opacity(0.55), lineWidth: 1.1)
          }
          .frame(height: 52)
        }
        ContainerRelativeShape()
          .strokeBorder(Color(hex: "#5CE1E6").opacity(0.32), lineWidth: 1.2)
      }

    case .celadonGold:
      ZStack {
        LinearGradient(
          colors: [Color(hex: "#163338"), Color(hex: "#0E2125"), Color(hex: "#0A171A")],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        Circle()
          .fill(RadialGradient(colors: [Color(hex: "#E8C684").opacity(0.22), .clear], center: .center, startRadius: 4, endRadius: 120))
          .frame(width: 240, height: 240)
          .offset(x: -74, y: -66)
        VStack {
          Spacer()
          CeladonWavePatternView()
            .frame(height: 64)
        }
        ContainerRelativeShape()
          .strokeBorder(Color(hex: "#E8C684").opacity(0.45), lineWidth: 1.3)
      }

    case .liquidGlass:
      ZStack {
        LinearGradient(
          colors: [Color(hex: "#163A4E"), Color(hex: "#1F5B70"), Color(hex: "#153447")],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        Circle()
          .fill(RadialGradient(colors: [Color(hex: "#69F0FF").opacity(0.46), .clear], center: .center, startRadius: 6, endRadius: 128))
          .frame(width: 250, height: 250)
          .offset(x: -88, y: -72)
        Circle()
          .fill(RadialGradient(colors: [Color(hex: "#FF865E").opacity(0.42), .clear], center: .center, startRadius: 6, endRadius: 124))
          .frame(width: 240, height: 240)
          .offset(x: 98, y: 74)
        // 顶部液态折光高光层
        LinearGradient(
          colors: [Color.white.opacity(0.16), .clear, Color.white.opacity(0.05)],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        ContainerRelativeShape()
          .strokeBorder(
            LinearGradient(
              colors: [Color.white.opacity(0.48), Color.white.opacity(0.16), Color.white.opacity(0.32)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: 1.3
          )
      }

    case .ukiyoWave:
      let isSmallWaves = (ukiyoStyle == .smallBudgetWaves && family == .systemSmall)
      let isMediumSun = (ukiyoStyle == .mediumQuickSun && family == .systemMedium)
      ZStack {
        LinearGradient(
          colors: [Color(hex: "#F8F0DF"), Color(hex: "#EFE2C6")],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )

        GeometryReader { geo in
          if isSmallWaves {
            // 方案 D 小号预算卡：鲜红红日 + 虚线日晕（严格对齐设计图）
            ZStack {
              Circle()
                .stroke(Color(hex: "#D43E2A").opacity(0.34), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: 60, height: 60)
              Circle()
                .fill(Color(hex: "#D43E2A"))
                .frame(width: 48, height: 48)
            }
            .position(x: geo.size.width - 36, y: 40)
          } else if isMediumSun {
            // 方案 D 中号速记卡：右上鲜红太阳映衬在深靛「本月累计」卡后（与设计图一致）
            ZStack {
              Circle()
                .stroke(Color(hex: "#D43E2A").opacity(0.28), style: StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
                .frame(width: 66, height: 66)
              Circle()
                .fill(Color(hex: "#D43E2A").opacity(0.92))
                .frame(width: 52, height: 52)
            }
            .position(x: geo.size.width - 30, y: 24)
          } else {
            // 其余尺寸：淡雅红日移至中上偏右，绝不遮挡文字与按钮
            Circle()
              .fill(Color(hex: "#D43E2A").opacity(0.14))
              .frame(width: 56, height: 56)
              .position(x: geo.size.width * 0.64, y: 26)
          }
        }

        if isSmallWaves {
          VStack(spacing: 0) {
            Spacer()
            ZStack(alignment: .bottom) {
              TidalWaveShape(phase: 0.35, heightRatio: 0.72, amplitude: 0.14)
                .fill(Color(hex: "#2A6F82"))
                .frame(height: 82)
              TidalWaveShape(phase: 2.15, heightRatio: 0.68, amplitude: 0.13)
                .fill(Color(hex: "#172E3B"))
                .frame(height: 68)
            }
          }
        } else {
          VStack {
            Spacer()
            TidalWaveShape(phase: 0.5, heightRatio: 0.58, amplitude: 0.16)
              .fill(Color(hex: "#2A6F82").opacity(0.15))
              .frame(height: 44)
          }
        }

        // 浮世浪涌标志性 2.4pt 深靛粗外框
        ContainerRelativeShape()
          .strokeBorder(Color(hex: "#172E3B"), lineWidth: 2.4)
      }
    }
  }
}

/// 方案 A / B / D 仪表盘玉环（带刻度虚线与荧光/鎏金质感）
private struct CoolBudgetRingView: View {
  let ratio: Double
  let spec: WidgetThemeSpec
  let lineWidth: CGFloat
  let centerTitle: String
  let centerSubtitle: String

  private var isOver: Bool { ratio > 1.0 }
  private var clamped: Double { min(max(ratio, 0), 1.0) }

  var body: some View {
    ZStack {
      if spec.style == .obsidianGlow {
        Circle()
          .stroke(
            Color.white.opacity(0.18),
            style: StrokeStyle(lineWidth: 1.4, dash: [2, 4.5])
          )
          .padding(-5.5)
      } else if spec.style == .celadonGold {
        Circle()
          .stroke(Color(hex: "#E8C684").opacity(0.30), lineWidth: 1.0)
          .padding(-5.5)
      }

      Circle()
        .stroke(spec.track, lineWidth: lineWidth)

      Circle()
        .trim(from: 0, to: clamped)
        .stroke(
          AngularGradient(
            gradient: Gradient(colors: isOver ? [spec.danger, Color(hex: "#FF9278"), spec.danger] : spec.ringColors),
            center: .center
          ),
          style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )
        .rotationEffect(.degrees(-90))
        .shadow(
          color: spec.style == .obsidianGlow
            ? (isOver ? spec.danger : spec.accent).opacity(0.60)
            : .clear,
          radius: 4.5
        )

      VStack(spacing: 1) {
        Text(centerTitle)
          .font(.system(size: lineWidth > 6.0 ? 15 : 13.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
          .monospacedDigit()
          .foregroundStyle(
            isOver
              ? spec.danger
              : (spec.style == .celadonGold ? Color(hex: "#F9E7BE") : spec.primaryText)
          )
          .lineLimit(1)
          .minimumScaleFactor(0.7)
        Text(centerSubtitle)
          .font(.system(size: 8.5, weight: .medium))
          .foregroundStyle(spec.mutedText)
          .lineLimit(1)
      }
      .padding(.horizontal, 5)
    }
  }
}

/// 方案 C 专属：双层波浪液态玻璃水位球（严格对齐设计图：通透冰蓝海浪 + 中心清晰白字）
private struct LiquidTideSphereView: View {
  let remainingRatio: Double
  let isOver: Bool
  let centerTitle: String
  let centerSubtitle: String

  private var fillLevel: Double {
    if isOver { return 0.28 }
    return min(max(remainingRatio, 0.18), 0.88)
  }

  var body: some View {
    ZStack {
      Circle()
        .fill(Color(hex: "#0A1E2A").opacity(0.36))

      // 背面淡冰蓝浪峰
      TidalWaveShape(phase: 1.5, heightRatio: fillLevel + 0.06, amplitude: 0.09)
        .fill(
          (isOver ? Color(hex: "#FF9C8A") : Color(hex: "#93F6FF")).opacity(0.42)
        )
        .clipShape(Circle())

      // 前景通透海蓝渐变水体
      TidalWaveShape(phase: 0.0, heightRatio: fillLevel, amplitude: 0.085)
        .fill(
          LinearGradient(
            colors: isOver
              ? [Color(hex: "#FF725C").opacity(0.92), Color(hex: "#A8261B").opacity(0.96)]
              : [Color(hex: "#4ADDF2").opacity(0.90), Color(hex: "#196F8E").opacity(0.96)],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .clipShape(Circle())

      // 柔和中心压暗光晕，让冰蓝水体上的白色大字清晰锐利
      Circle()
        .fill(
          RadialGradient(
            colors: [Color(hex: "#07202D").opacity(0.42), .clear],
            center: .center,
            startRadius: 2,
            endRadius: 30
          )
        )

      // 玻璃球高光折射边
      Circle()
        .strokeBorder(
          LinearGradient(
            colors: [Color.white.opacity(0.65), Color.white.opacity(0.18), Color.white.opacity(0.40)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 1.6
        )

      VStack(spacing: 1) {
        Text(centerTitle)
          .font(.system(size: 14.5, weight: .heavy, design: .rounded))
          .monospacedDigit()
          .foregroundStyle(.white)
          .lineLimit(1)
          .minimumScaleFactor(0.62)
        Text(centerSubtitle)
          .font(.system(size: 8.5, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.94))
          .lineLimit(1)
      }
      .padding(.horizontal, 6)
    }
  }
}

/// 真实近 7 日支出潮汐曲线（Sparkline）
private struct SevenDaySparklineView: View {
  let values: [Double]
  let accent: Color
  let isLightBg: Bool

  var body: some View {
    GeometryReader { geo in
      let pts = normalizedPoints(in: geo.size)
      if pts.count >= 2 {
        ZStack {
          Path { p in
            p.move(to: CGPoint(x: pts.first!.x, y: geo.size.height))
            for pt in pts {
              p.addLine(to: pt)
            }
            p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
            p.closeSubpath()
          }
          .fill(
            LinearGradient(
              colors: [accent.opacity(isLightBg ? 0.28 : 0.38), accent.opacity(0.0)],
              startPoint: .top,
              endPoint: .bottom
            )
          )

          Path { p in
            p.move(to: pts[0])
            for i in 1..<pts.count {
              let prev = pts[i - 1]
              let curr = pts[i]
              let midX = (prev.x + curr.x) / 2.0
              p.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
              )
            }
          }
          .stroke(accent, style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
          .shadow(color: accent.opacity(isLightBg ? 0.2 : 0.70), radius: 3.5)

          if let last = pts.last {
            Circle()
              .fill(isLightBg ? Color(hex: "#172E3B") : .white)
              .frame(width: 6.5, height: 6.5)
              .overlay(Circle().stroke(accent, lineWidth: 1.8))
              .position(last)
          }
        }
      }
    }
  }

  private func normalizedPoints(in size: CGSize) -> [CGPoint] {
    let data = values.count == 7 ? values : Array(repeating: 0.0, count: 7)
    let maxVal = max(data.max() ?? 0, 1.0)
    let padX: CGFloat = 4
    let padTop: CGFloat = 5
    let padBottom: CGFloat = 4
    let usableW = max(1, size.width - padX * 2)
    let usableH = max(1, size.height - padTop - padBottom)
    let allZero = data.allSatisfy { $0 <= 0.001 }

    return data.enumerated().map { idx, v in
      let x = padX + usableW * CGFloat(idx) / CGFloat(max(1, data.count - 1))
      let yRatio = allZero ? 0.16 : CGFloat(v / maxVal)
      let y = padTop + usableH * (1.0 - yRatio)
      return CGPoint(x: x, y: y)
    }
  }
}

private struct CoolSealBadge: View {
  let spec: WidgetThemeSpec
  var label: String = "记"
  var size: CGFloat = 24

  var body: some View {
    Text(label)
      .font(.system(size: size * 0.50, weight: .bold, design: .serif))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background {
        if spec.style == .ukiyoWave {
          UkiyoHardShadowBox(
            cornerRadius: size * 0.28,
            fillColor: Color(hex: "#172E3B"),
            borderColor: Color(hex: "#172E3B"),
            borderWidth: 1.2,
            shadowColor: Color(hex: "#D43E2A"),
            offsetX: 2.0,
            offsetY: 2.0
          )
        } else {
          RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [spec.ctaStart, spec.ctaEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(
              color: spec.style == .obsidianGlow ? spec.ctaStart.opacity(0.60) : .clear,
              radius: 6
            )
            .overlay(
              RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(spec.ctaBorder, lineWidth: 0.9)
            )
        }
      }
  }
}

private struct CoolCategoryIconBadge: View {
  let iconKey: String
  let colorHex: String
  let spec: WidgetThemeSpec
  var size: CGFloat = 26

  var body: some View {
    let symbol = WidgetCategoryIconMapper.sfSymbol(for: iconKey)
    switch spec.style {
    case .ukiyoWave:
      Image(systemName: symbol)
        .font(.system(size: size * 0.44, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(
          RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color(hex: colorHex))
        )

    case .liquidGlass:
      Image(systemName: symbol)
        .font(.system(size: size * 0.44, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(
          RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(Color.white.opacity(0.22))
            .overlay(
              RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.7)
            )
        )

    case .celadonGold:
      Image(systemName: symbol)
        .font(.system(size: size * 0.44, weight: .semibold))
        .foregroundStyle(Color(hex: "#F5D99B"))
        .frame(width: size, height: size)
        .background(
          RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color(hex: "#E8C684").opacity(0.15))
            .overlay(
              RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(Color(hex: "#E8C684").opacity(0.30), lineWidth: 0.8)
            )
        )

    case .obsidianGlow:
      let tint = Color(luminousHex: colorHex)
      Image(systemName: symbol)
        .font(.system(size: size * 0.44, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: size, height: size)
        .background(
          RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(tint.opacity(0.18))
            .overlay(
              RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 0.7)
            )
        )
    }
  }
}

private struct CoolCardContainer<Content: View>: View {
  let spec: WidgetThemeSpec
  var cornerRadius: CGFloat = 15
  @ViewBuilder var content: () -> Content

  var body: some View {
    content()
      .background {
        if spec.style == .ukiyoWave {
          UkiyoHardShadowBox(
            cornerRadius: cornerRadius,
            fillColor: spec.cardFill,
            borderColor: Color(hex: "#172E3B"),
            borderWidth: 1.5,
            shadowColor: Color(hex: "#172E3B"),
            offsetX: 2.5,
            offsetY: 2.5
          )
        } else if spec.style == .celadonGold {
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(spec.cardFill)
            .overlay(
              RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(spec.cardBorder, lineWidth: 0.9)
            )
        } else {
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(spec.cardFill)
            .overlay(
              RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(spec.cardBorder, lineWidth: 0.9)
            )
        }
      }
  }
}

/// 统一按钮背景器（彻底隔离背景阴影与前景文字/图标，绝无文字重影）
private struct CoolActionButtonBackground: View {
  let theme: WidgetThemeStyle
  let spec: WidgetThemeSpec
  let isPrimary: Bool
  var ukiyoShadowColor: Color = Color(hex: "#172E3B")
  var cornerRadius: CGFloat = 11
  var isAiAccent: Bool = false

  var body: some View {
    if theme == .ukiyoWave {
      UkiyoHardShadowBox(
        cornerRadius: cornerRadius,
        fillColor: isPrimary ? Color(hex: "#D43E2A") : Color(hex: "#FFFDF8"),
        borderColor: Color(hex: "#172E3B"),
        borderWidth: 1.5,
        shadowColor: ukiyoShadowColor,
        offsetX: 2.0,
        offsetY: 2.0
      )
    } else if isPrimary {
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(LinearGradient(colors: [spec.ctaStart, spec.ctaEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
        .shadow(
          color: theme == .obsidianGlow || theme == .liquidGlass ? spec.ctaStart.opacity(0.42) : .clear,
          radius: 6,
          y: 2
        )
        .overlay(
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(spec.ctaBorder, lineWidth: 0.9)
        )
    } else {
      let fill: Color = {
        switch theme {
        case .obsidianGlow:
          return isAiAccent ? spec.accent.opacity(0.14) : Color.white.opacity(0.08)
        case .celadonGold:
          return isAiAccent ? Color(hex: "#E8C684").opacity(0.14) : Color.white.opacity(0.06)
        case .liquidGlass:
          return Color.white.opacity(0.17)
        case .ukiyoWave:
          return Color(hex: "#FFFDF8")
        }
      }()
      let border: Color = {
        switch theme {
        case .obsidianGlow:
          return isAiAccent ? spec.accent.opacity(0.32) : Color.white.opacity(0.16)
        case .celadonGold:
          return isAiAccent ? Color(hex: "#E8C684").opacity(0.36) : Color(hex: "#E8C684").opacity(0.24)
        case .liquidGlass:
          return Color.white.opacity(0.30)
        case .ukiyoWave:
          return Color(hex: "#172E3B")
        }
      }()
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(fill)
        .overlay(
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(border, lineWidth: 0.9)
        )
    }
  }
}

// MARK: - 小组件 1：月度潮汐 · 预算玉璧（支持 4 套主题自由切换）

struct BudgetTideWidget: Widget {
  static let kind = "BudgetTideWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: Self.kind,
      intent: HaiLedgerThemeIntent.self,
      provider: HaiLedgerAppIntentProvider()
    ) { entry in
      BudgetTideWidgetView(snapshot: entry.snapshot, theme: entry.theme)
        .padding(14)
        .containerBackground(for: .widget) {
          ThemeWidgetBackground(theme: entry.theme, ukiyoStyle: .smallBudgetWaves)
        }
    }
    .contentMarginsDisabled()
    .configurationDisplayName("月度潮汐 · 预算玉璧")
    .description("长按可切换「玄海流光 / 青瓷鎏金 / 琉璃潮汐 / 浮世浪涌」4 套风格。")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

private struct BudgetTideWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let snapshot: WidgetSnapshot
  let theme: WidgetThemeStyle

  private var spec: WidgetThemeSpec { WidgetThemeSpec.of(theme) }
  private var hasBudget: Bool { snapshot.monthlyBudget > 0 }
  private var isOver: Bool { hasBudget && snapshot.remainingBudget < 0 }
  private var usedPct: Int {
    guard hasBudget else { return 0 }
    return Int((snapshot.monthExpense / snapshot.monthlyBudget * 100).rounded())
  }
  private var remainPct: Int {
    max(0, 100 - usedPct)
  }

  var body: some View {
    Group {
      switch family {
      case .systemMedium:
        mediumBody
      default:
        if theme == .ukiyoWave {
          ukiyoSmallBody
        } else {
          standardSmallBody
        }
      }
    }
    .widgetURL(InkWidgetDeepLink.stats)
  }

  private var standardSmallBody: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .center, spacing: 4) {
        if theme == .obsidianGlow {
          Circle()
            .fill(spec.accent)
            .frame(width: 6, height: 6)
            .shadow(color: spec.accent, radius: 4)
        }
        Text(
          theme == .liquidGlass
            ? "预算潮位"
            : (theme == .celadonGold
              ? "\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel)) · 玉璧"
              : "\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel))潮汐")
        )
        .font(.system(size: 11, weight: .bold, design: spec.useSerif ? .serif : .rounded))
        .foregroundStyle(spec.secondaryText)
        .lineLimit(1)
        Spacer(minLength: 2)
        if theme == .liquidGlass && hasBudget {
          Text(isOver ? "超支" : "余 \(remainPct)%")
            .font(.system(size: 9.5, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white.opacity(0.22)))
        } else {
          CoolSealBadge(spec: spec, label: "记", size: 22)
        }
      }

      Spacer(minLength: 2)

      HStack {
        Spacer()
        if theme == .liquidGlass {
          LiquidTideSphereView(
            remainingRatio: hasBudget ? max(0, 1.0 - snapshot.budgetUsedRatio) : 0.6,
            isOver: isOver,
            centerTitle: hasBudget
              ? (isOver
                ? InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true)
                : InkWidgetFormat.money(snapshot.remainingBudget, compact: true))
              : InkWidgetFormat.money(snapshot.monthExpense, compact: true),
            centerSubtitle: hasBudget ? (isOver ? "已超支" : "剩余可用") : "本月支出"
          )
          .frame(width: 74, height: 74)
        } else {
          CoolBudgetRingView(
            ratio: hasBudget ? snapshot.budgetUsedRatio : 0,
            spec: spec,
            lineWidth: 6.5,
            centerTitle: hasBudget ? (isOver ? "超支" : "\(usedPct)%") : "无预算",
            centerSubtitle: hasBudget ? (theme == .celadonGold ? "预算已用" : "预算进度") : "本月"
          )
          .frame(width: 68, height: 68)
        }
        Spacer()
      }

      Spacer(minLength: 2)

      VStack(alignment: .leading, spacing: 1.5) {
        if theme == .liquidGlass {
          HStack {
            Text("已花 \(InkWidgetFormat.money(snapshot.monthExpense, compact: true))")
              .font(.system(size: 11.5, weight: .bold, design: .rounded))
              .foregroundStyle(.white)
            Spacer(minLength: 2)
            Text(hasBudget ? "日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))" : "今日 \(InkWidgetFormat.money(snapshot.todayExpense, compact: true))")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(Color(hex: "#C8F6FF"))
          }
          .monospacedDigit()
          .lineLimit(1)
        } else {
          Text(InkWidgetFormat.money(snapshot.monthExpense, compact: true))
            .font(.system(size: 17.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
            .monospacedDigit()
            .foregroundStyle(theme == .celadonGold ? Color(hex: "#F9E7BE") : spec.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.72)

          if hasBudget {
            HStack(spacing: 4) {
              Text(
                isOver
                  ? "超 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
                  : "余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true))"
              )
              .foregroundStyle(isOver ? spec.danger : spec.accent)
              Spacer(minLength: 2)
              Text("日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))")
                .foregroundStyle(theme == .celadonGold ? Color(hex: "#E8C684") : spec.mutedText)
            }
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
          } else {
            Text("今日 \(InkWidgetFormat.money(snapshot.todayExpense, compact: true))")
              .font(.system(size: 10, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(spec.mutedText)
              .lineLimit(1)
          }
        }
      }
    }
  }

  /// 方案 D 浮世浪涌小号预算卡（精确对齐设计图：上半暖宣+红日+深黑百分比，下半深靛海浪内展示白字金额）
  private var ukiyoSmallBody: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text("\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel))预算")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(Color(hex: "#F8F0DF"))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#172E3B")))

          Text(hasBudget ? (isOver ? "超支" : "\(usedPct)%") : "记录中")
            .font(.system(size: 22, weight: .black, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(isOver ? Color(hex: "#D43E2A") : Color(hex: "#142530"))
            .lineLimit(1)
        }
        Spacer()
        CoolSealBadge(spec: spec, label: "记", size: 25)
      }

      Spacer(minLength: 10)

      VStack(alignment: .leading, spacing: 1.5) {
        Text("本月已花")
          .font(.system(size: 9.5, weight: .bold))
          .foregroundStyle(Color(hex: "#9BDCE8"))
        Text(InkWidgetFormat.money(snapshot.monthExpense, compact: true))
          .font(.system(size: 18.5, weight: .black, design: .rounded))
          .monospacedDigit()
          .foregroundStyle(.white)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
        if hasBudget {
          Text(
            isOver
              ? "超支 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
              : "余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true)) · 日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))"
          )
          .font(.system(size: 9.8, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(Color(hex: "#F8E2B8"))
          .lineLimit(1)
          .minimumScaleFactor(0.72)
        }
      }
    }
  }

  private var mediumBody: some View {
    HStack(spacing: 12) {
      CoolCardContainer(spec: spec, cornerRadius: 16) {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 5) {
            if theme == .obsidianGlow {
              Circle().fill(spec.accent).frame(width: 5.5, height: 5.5).shadow(color: spec.accent, radius: 3)
            }
            Text("\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel))预算玉璧")
              .font(.system(size: 11, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(spec.secondaryText)
              .lineLimit(1)
          }

          HStack(spacing: 10) {
            if theme == .liquidGlass {
              LiquidTideSphereView(
                remainingRatio: hasBudget ? max(0, 1.0 - snapshot.budgetUsedRatio) : 0.6,
                isOver: isOver,
                centerTitle: hasBudget ? (isOver ? "超支" : "\(remainPct)%") : "潮位",
                centerSubtitle: hasBudget ? "剩余" : "本月"
              )
              .frame(width: 58, height: 58)
            } else {
              CoolBudgetRingView(
                ratio: hasBudget ? snapshot.budgetUsedRatio : 0,
                spec: spec,
                lineWidth: 6,
                centerTitle: hasBudget ? (isOver ? "超支" : "\(usedPct)%") : "无预算",
                centerSubtitle: isOver ? "警报" : "已用"
              )
              .frame(width: 58, height: 58)
            }

            VStack(alignment: .leading, spacing: 3) {
              Text("本月支出")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(spec.mutedText)
              Text(InkWidgetFormat.money(snapshot.monthExpense, compact: true))
                .font(.system(size: 17.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
                .monospacedDigit()
                .foregroundStyle(theme == .celadonGold ? Color(hex: "#F9E7BE") : spec.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
              if hasBudget {
                Text(
                  isOver
                    ? "超支 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
                    : "日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))"
                )
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(isOver ? spec.danger : spec.accent)
                .lineLimit(1)
              }
            }
          }

          if hasBudget {
            Text("剩余 \(InkWidgetFormat.money(max(0, snapshot.remainingBudget), compact: true)) · 距月底 \(snapshot.remainingDaysInMonth) 天")
              .font(.system(size: 9.5, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(spec.mutedText)
              .lineLimit(1)
              .minimumScaleFactor(0.75)
          }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      }

      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Text("本月去向")
            .font(.system(size: 11, weight: .bold, design: spec.useSerif ? .serif : .rounded))
            .foregroundStyle(theme == .ukiyoWave ? Color(hex: "#F8F0DF") : spec.secondaryText)
            .padding(.horizontal, theme == .ukiyoWave ? 6 : 0)
            .padding(.vertical, theme == .ukiyoWave ? 2 : 0)
            .background {
              if theme == .ukiyoWave {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#172E3B"))
              }
            }
          Spacer()
          Link(destination: InkWidgetDeepLink.quickAdd) {
            CoolSealBadge(spec: spec, label: "记", size: 22)
          }
        }

        if snapshot.topCategories.isEmpty {
          Spacer()
          VStack(alignment: .leading, spacing: 3) {
            Text("本月尚未落笔")
              .font(.system(size: 11.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(spec.primaryText)
            Text("轻点「记」立即入账")
              .font(.system(size: 9.8))
              .foregroundStyle(spec.mutedText)
          }
          Spacer()
        } else {
          ForEach(snapshot.topCategories.prefix(3)) { cat in
            let barTint = spec.isDark ? Color(luminousHex: cat.colorHex) : Color(hex: cat.colorHex)
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 4) {
                Image(systemName: WidgetCategoryIconMapper.sfSymbol(for: cat.iconKey, fallbackId: cat.id))
                  .font(.system(size: 9.5, weight: .bold))
                  .foregroundStyle(barTint)
                Text(cat.name)
                  .font(.system(size: 10.5, weight: .semibold))
                  .foregroundStyle(spec.primaryText)
                  .lineLimit(1)
                Spacer(minLength: 2)
                Text(InkWidgetFormat.money(cat.amount, compact: true))
                  .font(.system(size: 10.2, weight: .bold))
                  .monospacedDigit()
                  .foregroundStyle(spec.secondaryText)
                  .lineLimit(1)
              }
              GeometryReader { geo in
                ZStack(alignment: .leading) {
                  Capsule().fill(spec.track)
                  Capsule()
                    .fill(barTint)
                    .frame(width: max(6, geo.size.width * min(max(cat.ratio, 0.06), 1.0)))
                }
              }
              .frame(height: 5)
            }
          }
          Spacer(minLength: 0)
        }
      }
      .frame(minWidth: 112, maxWidth: 128)
    }
  }
}

// MARK: - 小组件 2：今日速记 · 潮汐快捷（严格对齐 4 套设计图 + 三大精准直达按钮）

struct TodayQuickWidget: Widget {
  static let kind = "TodayQuickWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: Self.kind,
      intent: HaiLedgerThemeIntent.self,
      provider: HaiLedgerAppIntentProvider()
    ) { entry in
      TodayQuickWidgetView(snapshot: entry.snapshot, theme: entry.theme)
        .padding(14)
        .containerBackground(for: .widget) {
          ThemeWidgetBackground(theme: entry.theme, ukiyoStyle: .mediumQuickSun)
        }
    }
    .contentMarginsDisabled()
    .configurationDisplayName("今日速记 · 潮汐快捷")
    .description("今日消费 + 近 7 日趋势曲线 + 一键直达记一笔 / AI 助手 / 看海图，支持 4 套主题。")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

private struct TodayQuickWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let snapshot: WidgetSnapshot
  let theme: WidgetThemeStyle

  private var spec: WidgetThemeSpec { WidgetThemeSpec.of(theme) }

  var body: some View {
    switch family {
    case .systemMedium:
      mediumBody
        .widgetURL(InkWidgetDeepLink.ledger)
    default:
      smallBody
        .widgetURL(InkWidgetDeepLink.quickAdd)
    }
  }

  private var smallBody: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        HStack(spacing: 4) {
          if theme == .obsidianGlow {
            Circle().fill(spec.accent).frame(width: 5.5, height: 5.5).shadow(color: spec.accent, radius: 4)
          }
          Text("今日落笔")
            .font(.system(size: 11, weight: .bold, design: spec.useSerif ? .serif : .rounded))
            .foregroundStyle(theme == .ukiyoWave ? Color(hex: "#F8F0DF") : spec.secondaryText)
            .padding(.horizontal, theme == .ukiyoWave ? 6 : 0)
            .padding(.vertical, theme == .ukiyoWave ? 2 : 0)
            .background {
              if theme == .ukiyoWave {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#172E3B"))
              }
            }
        }
        Spacer()
        Text("\(snapshot.todayCount) 笔")
          .font(.system(size: 9.8, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(theme == .ukiyoWave ? Color(hex: "#172E3B") : spec.accent)
          .padding(.horizontal, 6.5)
          .padding(.vertical, 2)
          .background(
            Capsule()
              .fill(theme == .ukiyoWave ? Color(hex: "#FFFDF8") : spec.accent.opacity(0.18))
              .overlay(
                Capsule().strokeBorder(
                  theme == .ukiyoWave ? Color(hex: "#172E3B") : spec.accent.opacity(0.32),
                  lineWidth: theme == .ukiyoWave ? 1.1 : 0.7
                )
              )
          )
      }

      VStack(alignment: .leading, spacing: 2) {
        Text(InkWidgetFormat.money(snapshot.todayExpense))
          .font(.system(size: 23.5, weight: .heavy, design: spec.useSerif ? .serif : .rounded))
          .monospacedDigit()
          .foregroundStyle(spec.primaryText)
          .lineLimit(1)
          .minimumScaleFactor(0.62)

        Text("本月 \(InkWidgetFormat.money(snapshot.monthExpense, compact: true))")
          .font(.system(size: 10, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(spec.mutedText)
          .lineLimit(1)
      }

      SevenDaySparklineView(
        values: snapshot.effectiveLast7DaysExpenses,
        accent: theme == .ukiyoWave ? Color(hex: "#D43E2A") : spec.accent,
        isLightBg: !spec.isDark
      )
      .frame(height: 24)

      HStack(spacing: 5) {
        Image(systemName: "plus.circle.fill")
          .font(.system(size: 12, weight: .bold))
        Text(theme == .celadonGold ? "落墨记账" : "记一笔")
          .font(.system(size: 12, weight: .bold, design: spec.useSerif ? .serif : .rounded))
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 7.5)
      .background {
        CoolActionButtonBackground(
          theme: theme,
          spec: spec,
          isPrimary: true,
          ukiyoShadowColor: Color(hex: "#172E3B"),
          cornerRadius: 10
        )
      }
    }
  }

  private var mediumBody: some View {
    VStack(spacing: 10) {
      if theme == .obsidianGlow {
        // 方案 A：左侧今日落笔 + 右侧加宽近 7 日霓虹潮汐曲线卡
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
              Circle().fill(spec.accent).frame(width: 6, height: 6).shadow(color: spec.accent, radius: 4)
              Text("今日落笔")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(spec.secondaryText)
              Text("\(snapshot.todayCount) 笔")
                .font(.system(size: 9.8, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color(hex: "#5CE1E6"))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color(hex: "#1C3A45")))
            }
            Text(InkWidgetFormat.money(snapshot.todayExpense))
              .font(.system(size: 26, weight: .heavy, design: .rounded))
              .monospacedDigit()
              .foregroundStyle(.white)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
            HStack(spacing: 4) {
              Text("本月 \(InkWidgetFormat.money(snapshot.monthExpense, compact: true))")
                .foregroundStyle(spec.mutedText)
              if snapshot.monthlyBudget > 0 {
                let over = snapshot.remainingBudget < 0
                Text("·").foregroundStyle(spec.mutedText)
                Text(
                  over
                    ? "超 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
                    : "余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true))"
                )
                .foregroundStyle(over ? spec.danger : spec.accent)
              }
            }
            .font(.system(size: 10.2, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
          }

          Spacer(minLength: 2)

          CoolCardContainer(spec: spec, cornerRadius: 15) {
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text("近 7 日潮汐")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(Color(hex: "#8EB3BD"))
                Spacer()
                Text("趋势")
                  .font(.system(size: 9.2, weight: .bold))
                  .foregroundStyle(spec.accent)
              }
              SevenDaySparklineView(
                values: snapshot.effectiveLast7DaysExpenses,
                accent: spec.accent,
                isLightBg: false
              )
              .frame(height: 40)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
          }
          .frame(width: 140)
        }
      } else if theme == .ukiyoWave {
        // 方案 D：左侧暖宣黑字 + 右侧深靛红影卡片（严格对齐设计图）
        HStack(alignment: .center, spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
              Text("今日落笔")
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(Color(hex: "#F8F0DF"))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#172E3B")))
              Text("\(snapshot.todayCount) 笔")
                .font(.system(size: 10, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(Color(hex: "#B53322"))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#D43E2A").opacity(0.16)))
            }
            Text(InkWidgetFormat.money(snapshot.todayExpense))
              .font(.system(size: 27, weight: .black, design: .rounded))
              .monospacedDigit()
              .foregroundStyle(Color(hex: "#13222B"))
              .lineLimit(1)
              .minimumScaleFactor(0.65)
          }

          Spacer(minLength: 4)

          VStack(alignment: .trailing, spacing: 2) {
            Text("\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel))累计")
              .font(.system(size: 9.8, weight: .semibold))
              .foregroundStyle(Color(hex: "#9ADCE8"))
            Text(InkWidgetFormat.money(snapshot.monthExpense, compact: true))
              .font(.system(size: 16, weight: .black, design: .rounded))
              .monospacedDigit()
              .foregroundStyle(Color(hex: "#F8F0DF"))
            if snapshot.monthlyBudget > 0 {
              let over = snapshot.remainingBudget < 0
              Text(
                over
                  ? "超 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
                  : "余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true))"
              )
              .font(.system(size: 9.8, weight: .bold))
              .monospacedDigit()
              .foregroundStyle(over ? Color(hex: "#FF9B8A") : Color(hex: "#F7D78C"))
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background {
            UkiyoHardShadowBox(
              cornerRadius: 12,
              fillColor: Color(hex: "#172E3B"),
              borderColor: Color(hex: "#172E3B"),
              borderWidth: 1.0,
              shadowColor: Color(hex: "#D43E2A"),
              offsetX: 3.0,
              offsetY: 3.0
            )
          }
        }
      } else {
        // 方案 B 青瓷鎏金 & 方案 C 琉璃潮汐：高透/鎏金顶栏卡片
        HStack(alignment: .center, spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(theme == .celadonGold ? "今日支出" : "今日消费")
                .font(.system(size: 11, weight: .bold, design: spec.useSerif ? .serif : .rounded))
                .foregroundStyle(theme == .celadonGold ? Color(hex: "#E8C684") : Color.white.opacity(0.90))
              Text("\(snapshot.todayCount) 笔")
                .font(.system(size: 9.8, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(theme == .celadonGold ? Color(hex: "#F4D99B") : .white)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                  Capsule()
                    .fill(theme == .celadonGold ? Color(hex: "#E8C684").opacity(0.18) : Color.white.opacity(0.22))
                )
            }
            Text(InkWidgetFormat.money(snapshot.todayExpense))
              .font(.system(size: 25, weight: .heavy, design: spec.useSerif ? .serif : .rounded))
              .monospacedDigit()
              .foregroundStyle(spec.primaryText)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
          }

          Spacer(minLength: 4)

          if theme == .celadonGold {
            Rectangle()
              .fill(Color(hex: "#E8C684").opacity(0.28))
              .frame(width: 1, height: 38)
          }

          VStack(alignment: .trailing, spacing: 3.5) {
            Text("\(InkWidgetFormat.shortMonthTitle(from: snapshot.monthLabel))累计")
              .font(.system(size: 9.8, weight: .medium, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(spec.mutedText)
            Text(InkWidgetFormat.money(snapshot.monthExpense, compact: true))
              .font(.system(size: 16.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .monospacedDigit()
              .foregroundStyle(theme == .celadonGold ? Color(hex: "#F3D797") : .white)
              .lineLimit(1)
            if snapshot.monthlyBudget > 0 {
              let over = snapshot.remainingBudget < 0
              if theme == .liquidGlass {
                let ratio = min(max(snapshot.budgetUsedRatio, 0), 1.0)
                GeometryReader { geo in
                  ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.26))
                    Capsule()
                      .fill(
                        LinearGradient(
                          colors: over ? [spec.danger, Color(hex: "#FFB482")] : [Color(hex: "#69F0FF"), Color(hex: "#FFB482")],
                          startPoint: .leading,
                          endPoint: .trailing
                        )
                      )
                      .frame(width: max(6, geo.size.width * ratio))
                  }
                }
                .frame(width: 96, height: 6)
              }
              Text(
                over
                  ? "超支 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
                  : "余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true)) · 日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))"
              )
              .font(.system(size: 9.5, weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(over ? spec.danger : (theme == .celadonGold ? Color(hex: "#7ECAB6") : Color(hex: "#C8F6FF")))
              .lineLimit(1)
            }
          }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background {
          if theme == .celadonGold {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
              .fill(
                LinearGradient(
                  colors: [Color(hex: "#E8C684").opacity(0.11), Color.white.opacity(0.02)],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              )
              .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                  .strokeBorder(Color(hex: "#E8C684").opacity(0.28), lineWidth: 0.9)
              )
          } else {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
              .fill(Color.white.opacity(0.14))
              .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                  .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9)
              )
          }
        }
      }

      Spacer(minLength: 0)

      // 下半区：三大精准直达按钮（全部零重影！）
      HStack(spacing: 8) {
        Link(destination: InkWidgetDeepLink.quickAdd) {
          HStack(spacing: 4) {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 12, weight: .bold))
            Text(theme == .celadonGold ? "落墨记账" : "记一笔")
              .font(.system(size: 11.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .lineLimit(1)
          }
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 9.5)
          .background {
            CoolActionButtonBackground(
              theme: theme,
              spec: spec,
              isPrimary: true,
              ukiyoShadowColor: Color(hex: "#172E3B"),
              cornerRadius: 11
            )
          }
        }

        Link(destination: InkWidgetDeepLink.ai) {
          HStack(spacing: 4) {
            Image(systemName: "sparkles")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(theme == .ukiyoWave ? Color(hex: "#2A6F82") : spec.accent)
            Text(theme == .celadonGold ? "AI 识账" : "AI 助手")
              .font(.system(size: 11.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(theme == .celadonGold ? Color(hex: "#F5DC9F") : spec.primaryText)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 9.5)
          .background {
            CoolActionButtonBackground(
              theme: theme,
              spec: spec,
              isPrimary: false,
              ukiyoShadowColor: Color(hex: "#2A6F82"),
              cornerRadius: 11,
              isAiAccent: true
            )
          }
        }

        Link(destination: InkWidgetDeepLink.stats) {
          HStack(spacing: 4) {
            Image(systemName: "chart.pie.fill")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(theme == .ukiyoWave ? Color(hex: "#172E3B") : spec.secondaryText)
            Text(theme == .celadonGold ? "收支海图" : "看海图")
              .font(.system(size: 11.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(spec.primaryText)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 9.5)
          .background {
            CoolActionButtonBackground(
              theme: theme,
              spec: spec,
              isPrimary: false,
              ukiyoShadowColor: Color(hex: "#172E3B"),
              cornerRadius: 11
            )
          }
        }
      }
    }
  }
}

// MARK: - 小组件 3：最近流水 · 账卷一览（支持 4 套主题自由切换）

struct RecentLedgerWidget: Widget {
  static let kind = "RecentLedgerWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: Self.kind,
      intent: HaiLedgerThemeIntent.self,
      provider: HaiLedgerAppIntentProvider()
    ) { entry in
      RecentLedgerWidgetView(snapshot: entry.snapshot, theme: entry.theme)
        .padding(14)
        .containerBackground(for: .widget) {
          ThemeWidgetBackground(theme: entry.theme, ukiyoStyle: .cleanSunAccent)
        }
    }
    .contentMarginsDisabled()
    .configurationDisplayName("最近流水 · 账卷一览")
    .description("随时翻阅最近 3 笔或 6 笔收支明细，支持长按切换 4 套酷感主题。")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

private struct RecentLedgerWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let snapshot: WidgetSnapshot
  let theme: WidgetThemeStyle

  private var spec: WidgetThemeSpec { WidgetThemeSpec.of(theme) }
  private var maxRows: Int { family == .systemLarge ? 6 : 3 }

  private var headerTitle: String {
    switch theme {
    case .obsidianGlow: return "玄海账卷"
    case .celadonGold: return "青瓷账卷"
    case .liquidGlass: return "琉璃账卷"
    case .ukiyoWave: return "浮世账卷"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 6) {
        VStack(alignment: .leading, spacing: 1.5) {
          HStack(spacing: 6) {
            if theme == .ukiyoWave {
              Circle()
                .fill(Color(hex: "#D43E2A"))
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(Color(hex: "#172E3B"), lineWidth: 1.2))
            }
            Text(headerTitle)
              .font(.system(size: 13.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
              .foregroundStyle(theme == .celadonGold ? Color(hex: "#F7DF9E") : spec.primaryText)
            if theme == .obsidianGlow {
              Text("实时同步")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(hex: "#5CE1E6"))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color(hex: "#19343F")))
            }
          }
          Text("今日 \(InkWidgetFormat.money(snapshot.todayExpense, compact: true)) · 本月 \(InkWidgetFormat.money(snapshot.monthExpense, compact: true))")
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(spec.mutedText)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Link(destination: InkWidgetDeepLink.quickAdd) {
          HStack(spacing: 3) {
            Image(systemName: "plus")
              .font(.system(size: 10, weight: .bold))
            Text("记一笔")
              .font(.system(size: 10.5, weight: .bold, design: spec.useSerif ? .serif : .rounded))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 10)
          .padding(.vertical, 5.5)
          .background {
            if theme == .ukiyoWave {
              UkiyoHardShadowBox(
                cornerRadius: 9,
                fillColor: Color(hex: "#D43E2A"),
                borderColor: Color(hex: "#172E3B"),
                borderWidth: 1.3,
                shadowColor: Color(hex: "#172E3B"),
                offsetX: 1.8,
                offsetY: 1.8
              )
            } else {
              Capsule()
                .fill(LinearGradient(colors: [spec.ctaStart, spec.ctaEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(
                  color: theme == .obsidianGlow ? spec.ctaStart.opacity(0.45) : .clear,
                  radius: 5
                )
                .overlay(Capsule().strokeBorder(spec.ctaBorder, lineWidth: 0.85))
            }
          }
        }
      }

      CoolCardContainer(spec: spec, cornerRadius: 15) {
        VStack(spacing: 0) {
          let items = Array(snapshot.recentTransactions.prefix(maxRows))
          if items.isEmpty {
            Spacer()
            VStack(spacing: 5) {
              Image(systemName: "water.waves")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(spec.accent)
              Text("账卷尚空，轻点右上角「记一笔」落墨")
                .font(.system(size: 11, weight: .medium, design: spec.useSerif ? .serif : .rounded))
                .foregroundStyle(spec.mutedText)
            }
            .frame(maxWidth: .infinity)
            Spacer()
          } else {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, tx in
              HStack(spacing: 8) {
                CoolCategoryIconBadge(
                  iconKey: tx.iconKey,
                  colorHex: tx.colorHex,
                  spec: spec,
                  size: family == .systemLarge ? 28 : 24
                )

                VStack(alignment: .leading, spacing: 1) {
                  Text(tx.merchant)
                    .font(.system(size: family == .systemLarge ? 12.5 : 11.5, weight: .semibold))
                    .foregroundStyle(spec.primaryText)
                    .lineLimit(1)
                  Text("\(tx.timeLabel) · \(tx.paymentMethod.isEmpty ? tx.categoryName : tx.paymentMethod)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(spec.mutedText)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(tx.isExpense ? "-" : "+")\(InkWidgetFormat.money(tx.amount))")
                  .font(.system(size: family == .systemLarge ? 12.5 : 11.8, weight: .bold))
                  .monospacedDigit()
                  .foregroundStyle(
                    tx.isExpense
                      ? (theme == .celadonGold ? Color(hex: "#F7DF9E") : spec.primaryText)
                      : spec.secondaryAccent
                  )
                  .lineLimit(1)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, family == .systemLarge ? 6.2 : 4.6)

              if index < items.count - 1 {
                Divider()
                  .overlay(spec.divider)
                  .padding(.leading, 42)
              }
            }
            Spacer(minLength: 0)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      if family == .systemLarge && snapshot.monthlyBudget > 0 {
        let over = snapshot.remainingBudget < 0
        let pct = Int((snapshot.monthExpense / snapshot.monthlyBudget * 100).rounded())
        HStack {
          Label(
            over
              ? "预算超支 \(InkWidgetFormat.money(abs(snapshot.remainingBudget), compact: true))"
              : "剩余 \(InkWidgetFormat.money(snapshot.remainingBudget, compact: true)) · 日均 \(InkWidgetFormat.money(snapshot.dailyAllowance, compact: true))",
            systemImage: over ? "exclamationmark.triangle.fill" : "water.waves"
          )
          .font(.system(size: 10.2, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(
            theme == .ukiyoWave
              ? Color(hex: "#F8F0DF")
              : (over ? spec.danger : spec.secondaryText)
          )
          .lineLimit(1)
          Spacer()
          Text("\(pct)%")
            .font(.system(size: 10.2, weight: .heavy))
            .monospacedDigit()
            .foregroundStyle(
              theme == .ukiyoWave
                ? Color(hex: "#F7D78C")
                : (over ? spec.danger : spec.accent)
            )
        }
        .padding(.horizontal, theme == .ukiyoWave ? 10 : 4)
        .padding(.vertical, theme == .ukiyoWave ? 6 : 0)
        .background {
          if theme == .ukiyoWave {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: "#172E3B"))
          }
        }
      }
    }
    .widgetURL(InkWidgetDeepLink.ledger)
  }
}

// MARK: - 小组件 4：锁屏水墨微览

struct LockScreenLedgerWidget: Widget {
  static let kind = "LockScreenLedgerWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: Self.kind, provider: HaiLedgerStaticProvider()) { entry in
      LockScreenLedgerWidgetView(snapshot: entry.snapshot)
        .containerBackground(.clear, for: .widget)
    }
    .configurationDisplayName("锁屏水墨微览")
    .description("在锁屏界面一眼掌握今日消费与月度预算进度，轻点秒开记一笔。")
    .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
  }
}

private struct LockScreenLedgerWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let snapshot: WidgetSnapshot

  private var clampedRatio: Double {
    guard snapshot.monthlyBudget > 0 else { return 0 }
    return min(max(snapshot.monthExpense / snapshot.monthlyBudget, 0), 1.0)
  }

  var body: some View {
    Group {
      switch family {
      case .accessoryCircular:
        circularView
      case .accessoryInline:
        inlineView
      default:
        rectangularView
      }
    }
    .widgetURL(InkWidgetDeepLink.quickAdd)
  }

  private var circularView: some View {
    Gauge(value: clampedRatio, in: 0...1) {
      Image(systemName: "yensign")
    } currentValueLabel: {
      if snapshot.monthlyBudget > 0 {
        Text("\(Int((snapshot.monthExpense / snapshot.monthlyBudget * 100).rounded()))%")
          .font(.system(size: 12, weight: .bold))
          .monospacedDigit()
          .minimumScaleFactor(0.7)
      } else {
        Text(InkWidgetFormat.money(snapshot.todayExpense, compact: true))
          .font(.system(size: 10, weight: .bold))
          .monospacedDigit()
          .minimumScaleFactor(0.65)
      }
    }
    .gaugeStyle(.accessoryCircular)
    .widgetAccentable()
  }

  private var rectangularView: some View {
    VStack(alignment: .leading, spacing: 2.5) {
      HStack(spacing: 4) {
        Image(systemName: "water.waves")
          .font(.system(size: 10, weight: .semibold))
        Text("海先生 · 今日")
          .font(.system(size: 11, weight: .semibold))
        Spacer()
        Text("\(snapshot.todayCount)笔")
          .font(.system(size: 10))
          .monospacedDigit()
          .opacity(0.8)
      }

      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(InkWidgetFormat.money(snapshot.todayExpense, compact: true))
          .font(.system(size: 17, weight: .bold))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.75)
        Text("月 \(InkWidgetFormat.money(snapshot.monthExpense, compact: true))")
          .font(.system(size: 10.5))
          .monospacedDigit()
          .opacity(0.82)
          .lineLimit(1)
      }

      if snapshot.monthlyBudget > 0 {
        Gauge(value: clampedRatio, in: 0...1) {
          EmptyView()
        }
        .gaugeStyle(.accessoryLinearCapacity)
      }
    }
  }

  private var inlineView: some View {
    Group {
      if snapshot.monthlyBudget > 0 {
        let rem = snapshot.remainingBudget
        Label(
          rem >= 0
            ? "今日\(InkWidgetFormat.money(snapshot.todayExpense, compact: true)) · 余\(InkWidgetFormat.money(rem, compact: true))"
            : "今日\(InkWidgetFormat.money(snapshot.todayExpense, compact: true)) · 超\(InkWidgetFormat.money(abs(rem), compact: true))",
          systemImage: "yensign.circle"
        )
      } else {
        Label(
          "今日\(InkWidgetFormat.money(snapshot.todayExpense, compact: true)) · 月\(InkWidgetFormat.money(snapshot.monthExpense, compact: true))",
          systemImage: "yensign.circle"
        )
      }
    }
  }
}

// MARK: - WidgetBundle 入口

@main
struct HaiLedgerWidgetBundle: WidgetBundle {
  var body: some Widget {
    BudgetTideWidget()
    TodayQuickWidget()
    RecentLedgerWidget()
    LockScreenLedgerWidget()
  }
}
