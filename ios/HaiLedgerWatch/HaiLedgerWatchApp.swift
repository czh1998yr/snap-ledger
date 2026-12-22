import SwiftUI
import WatchKit

// MARK: - 潮汐 · 水墨海境 OLED 深墨色板

private enum WatchInkPalette {
  static let abyssTop = Color(hex: "#0D171C")
  static let abyssBottom = Color(hex: "#16252D")
  static let surface = Color(hex: "#1C2E37")
  static let surfaceBorder = Color(hex: "#2E4754")
  static let riceText = Color(hex: "#F5F0E4")
  static let mutedText = Color(hex: "#9BB0B8")
  static let jade = Color(hex: "#58A699")
  static let teal = Color(hex: "#3E92A3")
  static let cinnabar = Color(hex: "#C83E2B")
  static let track = Color(hex: "#233640")
}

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
      r = 0.24
      g = 0.57
      b = 0.64
    }
    self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
  }

  /// OLED 深墨底色下自动提亮低明度水墨色，确保 Apple Watch 上分类图标清晰通透。
  init(watchAccentHex hex: String) {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var value: UInt64 = 0
    Scanner(string: cleaned).scanHexInt64(&value)
    var r = 0.36
    var g = 0.68
    var b = 0.75
    if cleaned.count == 6 {
      r = Double((value >> 16) & 0xFF) / 255.0
      g = Double((value >> 8) & 0xFF) / 255.0
      b = Double(value & 0xFF) / 255.0
    }
    let luma = 0.299 * r + 0.587 * g + 0.114 * b
    if luma < 0.52 {
      let lift = (0.62 - luma) / max(0.01, 1.0 - luma)
      r = r + (1.0 - r) * lift * 0.72
      g = g + (1.0 - g) * lift * 0.72
      b = b + (1.0 - b) * lift * 0.72
    }
    self.init(.sRGB, red: min(1, r), green: min(1, g), blue: min(1, b), opacity: 1.0)
  }
}

private enum WatchMoneyFormat {
  static func compact(_ amount: Double) -> String {
    let absVal = abs(amount)
    if absVal < 0.005 { return "¥0" }
    if absVal >= 10000 {
      return String(format: "¥%.2f万", absVal / 10000.0)
    }
    if abs(absVal - absVal.rounded()) < 0.005 {
      return String(format: "¥%.0f", absVal)
    }
    return String(format: "¥%.1f", absVal)
  }

  static func exact(_ amount: Double) -> String {
    String(format: "¥%.2f", abs(amount))
  }
}

// MARK: - App 入口

@main
struct HaiLedgerWatchApp: App {
  @StateObject private var store = WatchStore()

  var body: some Scene {
    WindowGroup {
      WatchRootView(store: store)
    }
  }
}

private struct WatchRootView: View {
  @ObservedObject var store: WatchStore
  @State private var selectedTab: Int = 0

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [WatchInkPalette.abyssTop, WatchInkPalette.abyssBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .ignoresSafeArea()

      TabView(selection: $selectedTab) {
        WatchOverviewView(store: store, onTapQuickLog: {
          WKInterfaceDevice.current().play(.click)
          selectedTab = 1
        })
        .tag(0)

        WatchQuickLogView(store: store)
          .tag(1)

        WatchRecentListView(store: store)
          .tag(2)
      }
      .tabViewStyle(.page)

      if let toast = store.toastMessage {
        VStack {
          Text(toast)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(WatchInkPalette.riceText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
              Capsule()
                .fill(Color.black.opacity(0.84))
                .overlay(
                  Capsule().strokeBorder(WatchInkPalette.jade.opacity(0.65), lineWidth: 0.8)
                )
            )
            .padding(.top, 4)
          Spacer()
        }
        .transition(.opacity)
        .allowsHitTesting(false)
      }
    }
    .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
  }
}

// MARK: - 页签 1：潮汐概览

private struct WatchOverviewView: View {
  @ObservedObject var store: WatchStore
  let onTapQuickLog: () -> Void

  private var snapshot: WidgetSnapshot { store.snapshot }
  private var hasBudget: Bool { snapshot.monthlyBudget > 0 }
  private var isOver: Bool { hasBudget && snapshot.remainingBudget < 0 }
  private var clampedRatio: Double {
    guard hasBudget else { return 0 }
    return min(max(snapshot.monthExpense / snapshot.monthlyBudget, 0), 1.0)
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 10) {
        // 顶栏
        HStack {
          HStack(spacing: 5) {
            Circle()
              .fill(store.isReachable ? WatchInkPalette.jade : WatchInkPalette.mutedText.opacity(0.5))
              .frame(width: 6, height: 6)
            Text("海先生")
              .font(.system(size: 13, weight: .bold, design: .serif))
              .foregroundStyle(WatchInkPalette.riceText)
          }
          Spacer()
          Button {
            store.requestRefresh(silent: false)
          } label: {
            Image(systemName: store.isSyncing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(WatchInkPalette.jade)
              .frame(width: 26, height: 26)
              .background(Circle().fill(WatchInkPalette.surface))
          }
          .buttonStyle(.plain)
        }

        // 月度预算玉环
        ZStack {
          Circle()
            .stroke(WatchInkPalette.track, lineWidth: 8)

          Circle()
            .trim(from: 0, to: clampedRatio)
            .stroke(
              AngularGradient(
                gradient: Gradient(colors: isOver
                  ? [WatchInkPalette.cinnabar, Color(hex: "#E6664E"), WatchInkPalette.cinnabar]
                  : [WatchInkPalette.jade, WatchInkPalette.teal, WatchInkPalette.jade]),
                center: .center
              ),
              style: StrokeStyle(lineWidth: 8, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))

          VStack(spacing: 1) {
            Text(WatchMoneyFormat.compact(snapshot.monthExpense))
              .font(.system(size: 17, weight: .bold, design: .serif))
              .monospacedDigit()
              .foregroundStyle(WatchInkPalette.riceText)
              .lineLimit(1)
              .minimumScaleFactor(0.68)
            Text(
              hasBudget
                ? (isOver
                  ? "已超支"
                  : "预算 \(Int((snapshot.monthExpense / snapshot.monthlyBudget * 100).rounded()))%")
                : "本月支出"
            )
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(isOver ? WatchInkPalette.cinnabar : WatchInkPalette.mutedText)
          }
          .padding(.horizontal, 8)
        }
        .frame(width: 104, height: 104)

        // 双卡指标
        HStack(spacing: 6) {
          metricCard(
            title: "今日",
            value: WatchMoneyFormat.compact(snapshot.todayExpense),
            sub: "\(snapshot.todayCount) 笔",
            accent: WatchInkPalette.riceText
          )
          metricCard(
            title: isOver ? "超支" : "日均可用",
            value: hasBudget
              ? WatchMoneyFormat.compact(isOver ? abs(snapshot.remainingBudget) : snapshot.dailyAllowance)
              : "未设",
            sub: hasBudget ? "余\(snapshot.remainingDaysInMonth)天" : "无预算",
            accent: isOver ? WatchInkPalette.cinnabar : WatchInkPalette.jade
          )
        }

        // 朱砂快记入口
        Button(action: onTapQuickLog) {
          HStack(spacing: 5) {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 13, weight: .bold))
            Text("腕上快记")
              .font(.system(size: 13, weight: .bold, design: .serif))
          }
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 9)
          .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(WatchInkPalette.cinnabar)
          )
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 6)
      .padding(.bottom, 10)
    }
  }

  private func metricCard(title: String, value: String, sub: String, accent: Color) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(WatchInkPalette.mutedText)
      Text(value)
        .font(.system(size: 14, weight: .bold, design: .serif))
        .monospacedDigit()
        .foregroundStyle(accent)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
      Text(sub)
        .font(.system(size: 9))
        .monospacedDigit()
        .foregroundStyle(WatchInkPalette.mutedText.opacity(0.85))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(WatchInkPalette.surface)
        .overlay(
          RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(WatchInkPalette.surfaceBorder, lineWidth: 0.7)
        )
    )
  }
}

// MARK: - 页签 2：腕上快记

private struct WatchQuickLogView: View {
  @ObservedObject var store: WatchStore

  @State private var amountText: String = ""
  @State private var selectedCategoryId: String = "food"
  @State private var merchant: String = ""
  @State private var isSubmitting: Bool = false

  private let quickPresets: [Int] = [15, 25, 38, 50]
  private let numpadKeys: [String] = [
    "1", "2", "3",
    "4", "5", "6",
    "7", "8", "9",
    ".", "0", "⌫",
  ]

  private var parsedAmount: Double {
    Double(amountText) ?? 0
  }

  private var selectedCategory: WatchQuickCategory {
    let list = store.quickCategories
    return list.first(where: { $0.id == selectedCategoryId })
      ?? list.first
      ?? WatchQuickCategory(id: "other", name: "其他支出", type: "expense", iconKey: "other", colorHex: "#6B655B")
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        // 金额展示区
        HStack(alignment: .firstTextBaseline) {
          Text("¥")
            .font(.system(size: 16, weight: .semibold, design: .serif))
            .foregroundStyle(WatchInkPalette.jade)
          Text(amountText.isEmpty ? "0" : amountText)
            .font(.system(size: 26, weight: .bold, design: .serif))
            .monospacedDigit()
            .foregroundStyle(WatchInkPalette.riceText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
          Spacer()
          if !amountText.isEmpty {
            Button {
              WKInterfaceDevice.current().play(.click)
              amountText = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(WatchInkPalette.mutedText)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(WatchInkPalette.surface)
        )

        // 常用金额速选
        HStack(spacing: 4) {
          ForEach(quickPresets, id: \.self) { preset in
            Button {
              WKInterfaceDevice.current().play(.click)
              amountText = "\(preset)"
            } label: {
              Text("¥\(preset)")
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(WatchInkPalette.riceText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(WatchInkPalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(WatchInkPalette.surfaceBorder, lineWidth: 0.7)
                    )
                )
            }
            .buttonStyle(.plain)
          }
        }

        // 紧凑数字键盘
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3),
          spacing: 4
        ) {
          ForEach(numpadKeys, id: \.self) { key in
            Button {
              handleKeyTap(key)
            } label: {
              Text(key)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(key == "⌫" ? WatchInkPalette.cinnabar : WatchInkPalette.riceText)
                .frame(maxWidth: .infinity)
                .frame(height: 29)
                .background(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(WatchInkPalette.surface.opacity(0.92))
                )
            }
            .buttonStyle(.plain)
          }
        }

        // 分类选择（自动同步自 iPhone）
        VStack(alignment: .leading, spacing: 5) {
          Text("选择分类")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(WatchInkPalette.mutedText)
            .padding(.leading, 2)

          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 2),
            spacing: 5
          ) {
            ForEach(store.quickCategories.prefix(8)) { cat in
              let active = cat.id == selectedCategory.id
              Button {
                WKInterfaceDevice.current().play(.click)
                selectedCategoryId = cat.id
              } label: {
                HStack(spacing: 4) {
                  Image(systemName: WidgetCategoryIconMapper.sfSymbol(for: cat.iconKey, fallbackId: cat.id))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? .white : Color(watchAccentHex: cat.colorHex))
                  Text(cat.name)
                    .font(.system(size: 10.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? .white : WatchInkPalette.riceText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .background(
                  RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? WatchInkPalette.teal : WatchInkPalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                          active ? WatchInkPalette.jade : WatchInkPalette.surfaceBorder,
                          lineWidth: active ? 1.1 : 0.7
                        )
                    )
                )
              }
              .buttonStyle(.plain)
            }
          }
        }

        // 语音 / 手写备注（点击自动调起系统听写）
        TextField("商户备注（可语音）", text: $merchant)
          .font(.system(size: 12))

        // 提交落笔
        Button {
          submit()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "checkmark.seal.fill")
              .font(.system(size: 13))
            Text(isSubmitting ? "入账中…" : "记一笔")
              .font(.system(size: 13.5, weight: .bold, design: .serif))
          }
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 10)
          .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(parsedAmount > 0 ? WatchInkPalette.cinnabar : WatchInkPalette.surfaceBorder)
          )
        }
        .buttonStyle(.plain)
        .disabled(parsedAmount <= 0 || isSubmitting)
      }
      .padding(.horizontal, 6)
      .padding(.bottom, 12)
    }
  }

  private func handleKeyTap(_ key: String) {
    WKInterfaceDevice.current().play(.click)
    if key == "⌫" {
      if !amountText.isEmpty {
        amountText.removeLast()
      }
      return
    }
    if key == "." {
      if amountText.contains(".") { return }
      amountText = amountText.isEmpty ? "0." : amountText + "."
      return
    }
    // 限制两位小数与最多 8 位字符
    if let dotIndex = amountText.firstIndex(of: ".") {
      let decimals = amountText.distance(from: dotIndex, to: amountText.endIndex) - 1
      if decimals >= 2 { return }
    }
    if amountText.count >= 8 { return }
    if amountText == "0" {
      amountText = key
    } else {
      amountText += key
    }
  }

  private func submit() {
    guard parsedAmount > 0, !isSubmitting else { return }
    isSubmitting = true
    store.submitQuickLog(
      amount: parsedAmount,
      category: selectedCategory,
      merchant: merchant
    ) { _ in
      isSubmitting = false
      amountText = ""
      merchant = ""
    }
  }
}

// MARK: - 页签 3：最近流水

private struct WatchRecentListView: View {
  @ObservedObject var store: WatchStore

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Text("最近流水")
            .font(.system(size: 13, weight: .bold, design: .serif))
            .foregroundStyle(WatchInkPalette.riceText)
          Spacer()
          Button {
            store.requestRefresh(silent: false)
          } label: {
            Image(systemName: "arrow.clockwise")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(WatchInkPalette.jade)
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)

        if store.snapshot.recentTransactions.isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "scroll")
              .font(.system(size: 22, weight: .light))
              .foregroundStyle(WatchInkPalette.mutedText)
            Text("暂无同步记录")
              .font(.system(size: 12, design: .serif))
              .foregroundStyle(WatchInkPalette.mutedText)
            Button("立即同步") {
              store.requestRefresh(silent: false)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(WatchInkPalette.jade)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 24)
        } else {
          ForEach(store.snapshot.recentTransactions.prefix(8)) { tx in
            let tint = Color(watchAccentHex: tx.colorHex)
            HStack(spacing: 7) {
              Image(systemName: WidgetCategoryIconMapper.sfSymbol(for: tx.iconKey))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.22))
                )

              VStack(alignment: .leading, spacing: 1) {
                Text(tx.merchant)
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(WatchInkPalette.riceText)
                  .lineLimit(1)
                Text(tx.timeLabel)
                  .font(.system(size: 9.5))
                  .foregroundStyle(WatchInkPalette.mutedText)
                  .lineLimit(1)
              }

              Spacer(minLength: 2)

              Text("\(tx.isExpense ? "-" : "+")\(WatchMoneyFormat.exact(tx.amount))")
                .font(.system(size: 11.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tx.isExpense ? WatchInkPalette.riceText : WatchInkPalette.jade)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
              RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(WatchInkPalette.surface)
                .overlay(
                  RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(WatchInkPalette.surfaceBorder, lineWidth: 0.6)
                )
            )
          }
        }
      }
      .padding(.horizontal, 6)
      .padding(.bottom, 12)
    }
  }
}
