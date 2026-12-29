import SwiftUI
import UIKit

// MARK: - 外观（五种：清爽默认 / 浅色 / 深色 / 赛车红黑 / 薄荷绿，配色同安卓 Core.paletteOf）

enum AppearanceMode: String, CaseIterable {
    case clean, light, dark, race, mint
    var label: String {
        switch self {
        case .clean: return "清爽"
        case .light: return "浅色"
        case .dark: return "深色"
        case .race: return "赛车红黑"
        case .mint: return "薄荷绿"
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

struct Palette {
    var bg: Color, card: Color, card2: Color, txt: Color, sub: Color
    var acc: Color, green: Color, red: Color, gold: Color
    var light: Bool
    var pure: Bool = false    // 浅色纯白：去掉黑金元素（无金色光晕/描边）
    var clean: Bool = false   // 清爽（苹果式）：纯白底细灰边黑字，选中浅灰玻璃，只一个蓝色主按钮

    static let goldMain = Color(hex: 0xE8A33D)
    static let goldLight = Color(hex: 0xFFD98A)
    static let goldDeep = Color(hex: 0x9A5B14)

    static func of(_ mode: AppearanceMode) -> Palette {
        switch mode {
        case .clean:
            return Palette(bg: Color(hex: 0xFFFFFF), card: Color(hex: 0xFFFFFF),
                           card2: Color(hex: 0xF5F5F7), txt: Color(hex: 0x1D1D1F),
                           sub: Color(hex: 0x6E6E73), acc: Color(hex: 0x0071E3),
                           green: Color(hex: 0x248A3D), red: Color(hex: 0xD70015),
                           gold: Color(hex: 0x0071E3), light: true, pure: true, clean: true)
        case .light:
            return Palette(bg: Color(hex: 0xFFFFFF), card: Color(hex: 0xFFFFFF),
                           card2: Color(hex: 0xF5F7FA), txt: Color(hex: 0x111418),
                           sub: Color(hex: 0x6B7280), acc: Color(hex: 0x1B7FE0),
                           green: Color(hex: 0x00A86B), red: Color(hex: 0xE53935),
                           gold: Color(hex: 0x1B7FE0), light: true, pure: true)
        case .race:
            return Palette(bg: Color(hex: 0x0D0507), card: Color(hex: 0x1C0E12),
                           card2: Color(hex: 0x2A141B), txt: Color(hex: 0xFFF2F2),
                           sub: Color(hex: 0xC99AA3), acc: Color(hex: 0xFF2D55),
                           green: Color(hex: 0x2ECC71), red: Color(hex: 0xFF1744),
                           gold: Color(hex: 0xFFC107), light: false)
        case .mint:
            return Palette(bg: Color(hex: 0x061410), card: Color(hex: 0x0E241C),
                           card2: Color(hex: 0x163329), txt: Color(hex: 0xF0FFF8),
                           sub: Color(hex: 0x93BFA9), acc: Color(hex: 0x2EE6A8),
                           green: Color(hex: 0x2ECC71), red: Color(hex: 0xFF5252),
                           gold: Color(hex: 0xFFC107), light: false)
        case .dark:
            return Palette(bg: Color(hex: 0x070A11), card: Color(hex: 0x121A2A),
                           card2: Color(hex: 0x1A2438), txt: Color(hex: 0xF2F6FF),
                           sub: Color(hex: 0x9FB0C9), acc: Color(hex: 0x29B6F6),
                           green: Color(hex: 0x2ECC71), red: Color(hex: 0xFF5252),
                           gold: Color(hex: 0xFFC107), light: false)
        }
    }
}

// MARK: - 液态玻璃（半透明渐变透出背景彩色光晕 + 顶部镜面高光 + 高光描边）

struct GlassModifier: ViewModifier {
    var pal: Palette
    var radius: CGFloat = 20
    var opaque: Bool = false   // 设置卡等需要可读性的面：霜面更厚

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background(
                ZStack {
                    // 真毛玻璃模糊底层光晕
                    // 不用 Material 毛玻璃：每张卡实时模糊是卡顿主因，渐变面已足够
                    shape.fill(
                        LinearGradient(
                            stops: pal.clean ? [
                                .init(color: Color.white, location: 0),
                                .init(color: Color(hex: 0xFCFCFD), location: 0.5),
                                .init(color: Color(hex: 0xF5F5F7), location: 1)
                            ] : [
                                .init(color: Color.white.opacity(pal.light ? (opaque ? 0.80 : 0.72) : (opaque ? 0.24 : 0.30)), location: 0),
                                .init(color: pal.card.opacity(pal.light ? (opaque ? 0.90 : 0.66) : (opaque ? 0.78 : 0.44)), location: 0.2),
                                .init(color: pal.card2.opacity(pal.light ? (opaque ? 0.86 : 0.58) : (opaque ? 0.70 : 0.36)), location: 0.8),
                                .init(color: bottomColor, location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom)
                    )
                    // 镜面高光带
                    shape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(pal.clean ? 0 : (pal.light ? 0.35 : 0.22)), location: 0),
                                .init(color: Color.clear, location: 0.25),
                                .init(color: Color.clear, location: 0.85),
                                .init(color: (pal.pure ? Color.clear : Palette.goldMain).opacity(pal.clean ? 0 : 0.10), location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom)
                    )
                }
            )
            .overlay(shape.strokeBorder(borderGradient, lineWidth: pal.light ? 1.2 : 1))
            .clipShape(shape)
    }

    private var bottomColor: Color {
        if pal.pure { return pal.card2.opacity(opaque ? 0.98 : 0.96) }
        return pal.card2.opacity(pal.light ? (opaque ? 0.88 : 0.62) : (opaque ? 0.74 : 0.42))
    }

    private var borderGradient: LinearGradient {
        let colors: [Color]
        if pal.clean {
            colors = [Color.white, Color(hex: 0xE5E5EA), Color(hex: 0xDCDCE0)]
        } else if pal.pure {
            colors = [Color.white.opacity(0.98), Color(hex: 0xD7DEE8).opacity(0.85), Color(hex: 0xC3CEDD).opacity(0.75)]
        } else if pal.light {
            colors = [Color.white.opacity(0.95), Palette.goldDeep.opacity(0.50), Color(hex: 0x5B6B82).opacity(0.42)]
        } else {
            colors = [Color.white.opacity(0.48), Palette.goldMain.opacity(0.32), Color.white.opacity(0.08)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// 页面内容宽度封顶屏幕宽：防长文本/横向条把竖向 ScrollView 内容撑宽、
    /// 居中溢出导致左右切割（设置/主题/主页都中过）
    func pageWidthCap() -> some View {
        frame(maxWidth: UIScreen.main.bounds.width)
    }
    func glass(_ pal: Palette, radius: CGFloat = 20, opaque: Bool = false) -> some View {
        modifier(GlassModifier(pal: pal, radius: radius, opaque: opaque))
    }
}

/// 全页背景：底色渐变 + 彩色光晕（玻璃面透出折射色彩）；浅色纯白只留极淡蓝晕
struct AppBackground: View {
    var pal: Palette
    var body: some View {
        ZStack {
            if pal.pure {
                Color.white
            } else if pal.light {
                LinearGradient(colors: [pal.bg, Color(hex: 0xFFF3DF), pal.bg],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color(hex: 0x050505), pal.bg, Color(hex: 0x050505)],
                               startPoint: .top, endPoint: .bottom)
            }
            // 彩色光晕用径向渐变代替大半径 blur（blur 每帧重算，极耗性能）
            if !pal.pure {
                glowCircle(Palette.goldMain.opacity(pal.light ? 0.20 : 0.28), 460, 130, -330)
                glowCircle(Palette.goldLight.opacity(pal.light ? 0.12 : 0.15), 380, -150, 260)
            }
            if !pal.clean {
                glowCircle(pal.acc.opacity(pal.pure ? 0.06 : (pal.light ? 0.16 : 0.20)), 420, -140, -140)
                glowCircle(Color(hex: 0xFF5E9C).opacity(pal.pure ? 0 : (pal.light ? 0.10 : 0.12)), 360, 160, 120)
                glowCircle(Color(hex: 0x2EE6A8).opacity(pal.pure ? 0.04 : (pal.light ? 0.08 : 0.10)), 400, -60, 380)
            }
        }
        .ignoresSafeArea()
    }

    private func glowCircle(_ color: Color, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .offset(x: x, y: y)
            .allowsHitTesting(false)
    }
}

// MARK: - 通用控件（对应安卓 UiCommon.kt）

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/// 染色液态玻璃大按钮
struct BigButton: View {
    var pal: Palette
    var title: String
    var bg: Color
    var fg: Color
    var enabled: Bool = true
    var height: CGFloat = 52
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: height < 48 ? 14 : 15, weight: .bold))
                .foregroundColor(!enabled ? pal.sub
                                 : (pal.clean && !isAcc && !isRed
                                    ? Color(hex: 0x1D1D1F)
                                    : (pal.clean ? Color.white : fg)))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(enabled
                              ? (pal.clean
                                 ? LinearGradient(colors: [cleanBg, cleanBg],
                                                  startPoint: .top, endPoint: .bottom)
                                 : LinearGradient(stops: [
                                    .init(color: bg.opacity(0.88), location: 0),
                                    .init(color: bg.opacity(0.74), location: 0.35),
                                    .init(color: bg.opacity(0.82), location: 1)],
                                  startPoint: .top, endPoint: .bottom))
                              : LinearGradient(colors: [pal.card2.opacity(0.55), pal.card2.opacity(0.45)],
                                               startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(pal.clean
                                      ? LinearGradient(colors: [cleanBorder, cleanBorder],
                                                       startPoint: .top, endPoint: .bottom)
                                      : LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.10)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
                )
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
    }

    // 颜色按分量比较（不依赖 Color 相等语义）
    private func sameColor(_ a: Color, _ b: Color) -> Bool {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(a).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(b).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return abs(r1 - r2) < 0.01 && abs(g1 - g2) < 0.01 && abs(b1 - b2) < 0.01
    }
    private var isAcc: Bool { sameColor(bg, pal.acc) }
    private var isRed: Bool { sameColor(bg, pal.red) }
    private var cleanBg: Color {
        if sameColor(bg, Color.white) { return Color.white }
        if isAcc { return Color(hex: 0x0071E3) }
        if isRed { return Color(hex: 0xD70015) }
        return Color(hex: 0xF5F5F7)
    }
    private var cleanBorder: Color {
        if isAcc { return Color(hex: 0x0071E3) }
        if isRed { return Color(hex: 0xD70015) }
        return Color(hex: 0xE5E5EA)
    }
}

/// 分段按钮（选中染色玻璃，未选中透亮玻璃）
struct SegButton: View {
    var pal: Palette
    var title: String
    var on: Bool
    var height: CGFloat = 42
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(pal.clean ? Color(hex: 0x1D1D1F)
                                 : (on ? (pal.pure ? Color.white : Color(hex: 0x2A1802)) : pal.txt))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(pal.clean
                              ? LinearGradient(colors: on
                                    ? [Color(hex: 0xE8E8ED), Color(hex: 0xE8E8ED)]
                                    : [Color.white, Color(hex: 0xF5F5F7)],
                                  startPoint: .top, endPoint: .bottom)
                              : (on
                              ? LinearGradient(colors: pal.pure
                                    ? [pal.acc.opacity(0.95), pal.acc.opacity(0.92)]
                                    : [Palette.goldLight.opacity(0.92), Palette.goldMain.opacity(0.84)],
                                  startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [
                                    Color.white.opacity(pal.light ? 0.65 : 0.20),
                                    pal.card.opacity(pal.light ? 0.60 : 0.40),
                                    pal.card2.opacity(pal.light ? 0.55 : 0.34)],
                                  startPoint: .top, endPoint: .bottom)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(pal.clean
                            ? LinearGradient(colors: [Color(hex: 0xE5E5EA), Color(hex: 0xE5E5EA)],
                                             startPoint: .top, endPoint: .bottom)
                            : LinearGradient(
                            colors: [Color.white.opacity(on ? 0.75 : 0.40),
                                     (pal.pure ? pal.acc : Palette.goldMain).opacity(on ? 0.40 : 0.20)],
                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
                )
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct Pill: View {
    var pal: Palette
    var text: String
    var color: Color? = nil
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(color ?? pal.sub)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glass(pal, radius: 10)
    }
}

struct PageTitle<Trailing: View>: View {
    var pal: Palette
    var title: String
    var sub: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundColor(pal.txt)
                    .lineLimit(1).truncationMode(.tail)
                if let sub = sub {
                    Text(sub).font(.system(size: 13)).foregroundColor(pal.sub)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }
}

extension PageTitle where Trailing == EmptyView {
    init(pal: Palette, title: String, sub: String? = nil) {
        self.init(pal: pal, title: title, sub: sub, trailing: { EmptyView() })
    }
}

struct SectionTitle: View {
    var pal: Palette
    var text: String
    var body: some View {
        HStack {
            Text(text)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(pal.txt)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }
}

struct AppCard<Content: View>: View {
    var pal: Palette
    var pad: CGFloat = 16
    var opaque: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(pad)
            .glass(pal, radius: 20, opaque: opaque)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
    }
}

// MARK: - 根视图：四页 + 液态玻璃 Dock

struct ContentView: View {
    @StateObject private var store = ThemeStore()
    @StateObject private var plaza = PlazaStore()

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)

            // 四页常驻（保留滚动/轮播状态），只切换可见与可点
            // 限宽到屏幕宽：防横向分类条等宽内容把整页撑出屏幕左右切割
            GeometryReader { geo in
                ZStack {
                    pageView(0) { HomeView(store: store, plaza: plaza) }
                    pageView(1) { ThemesView(store: store, plaza: plaza) }
                    pageView(2) { ConnectView(store: store, plaza: plaza) }
                    pageView(3) { SettingsView(store: store, plaza: plaza) }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }

            VStack {
                Spacer()
                DockView(store: store)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
            // Dock 贴近屏幕底，不再叠加 Home 条安全区导致偏高
            .ignoresSafeArea(.container, edges: .bottom)

            if let toast = store.toastText {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.black.opacity(0.78)))
                        .padding(.horizontal, 32)
                        .padding(.bottom, 82)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.toastText)
        .preferredColorScheme(store.pal.light ? .light : .dark)
        .onAppear { plaza.load(); PlazaWrite.ping() }
        .fullScreenCover(isPresented: $store.fullOn) {
            FullscreenPreview(store: store)
        }
        .fullScreenCover(item: $store.detailTheme) { theme in
            ThemeDetailView(store: store, plaza: plaza, theme: theme)
        }
        .sheet(isPresented: $store.showDisclaimer) {
            DisclaimerView(store: store)
                .interactiveDismissDisabled(store.disclaimerFirst)
        }
    }

    @ViewBuilder
    private func pageView<Content: View>(_ index: Int, @ViewBuilder content: () -> Content) -> some View {
        content()
            .opacity(store.page == index ? 1 : 0)
            .allowsHitTesting(store.page == index)
            .accessibilityHidden(store.page != index)
    }
}

/// 底部 Dock：主页 / 主题 / 连接 / 设置，选中药丸液态滑动
struct DockView: View {
    @ObservedObject var store: ThemeStore

    private let items: [(icon: String, label: String)] = [
        ("house.fill", "主页"),
        ("paintpalette.fill", "主题"),
        ("wifi", "连接"),
        ("gearshape.fill", "设置")
    ]

    var body: some View {
        let pal = store.pal
        // Dock 宽度锁死屏幕宽-28（父级左右各 14 边距）：药丸再怎么弹性滑动
        // 都在 Dock 内，绝不探出屏幕边缘被切（咫尺实测 bug：主页药丸左端出屏）。
        let dockW = max(UIScreen.main.bounds.width - 28, 280)
        let pillW = (dockW - 16) / 4
        ZStack(alignment: .leading) {
            // 选中药丸（独立一层弹性滑动，左右各留 8 内边距）
            RoundedRectangle(cornerRadius: 999, style: .continuous)
                .fill(LinearGradient(colors: pillColors, startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .continuous)
                        .strokeBorder(Color.white.opacity(pal.clean ? 0 : 0.55), lineWidth: 1)
                )
                .frame(width: pillW, height: 48)
                .offset(x: 8 + CGFloat(store.page) * pillW)
                .animation(.spring(response: 0.45, dampingFraction: 0.72), value: store.page)

            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    Button {
                        store.goPage(i)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: items[i].icon)
                                .font(.system(size: 20, weight: .semibold))
                            Text(items[i].label)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(store.page == i ? selFg : idleFg)
                        .frame(width: pillW, height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(width: dockW, height: 62)
        // 毛玻璃霜面：真模糊 + 足够厚的不透明度，Dock 底下只剩模糊光影，
        // 滑杆/文字透不出来读不成字（咫尺实测 bug：Dock 太透，内容与图标重叠）。
        // 只这一处用 Material 实时模糊，不拖全页性能。
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(pal.clean ? Color.white.opacity(0.78)
                          : (pal.light ? Color.white.opacity(0.72)
                             : pal.card.opacity(0.68)))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 999, style: .continuous)
                .strokeBorder(pal.clean ? Color(hex: 0xE5E5EA)
                              : Color.white.opacity(pal.light ? 0.65 : 0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
        .shadow(color: Color.black.opacity(pal.clean ? 0.12 : (pal.light ? 0.14 : 0.45)),
                radius: pal.clean ? 10 : 24, x: 0, y: pal.clean ? 4 : 10)
    }

    private var pillColors: [Color] {
        switch store.appearance {
        case .clean: return [Color(hex: 0xE8E8ED), Color(hex: 0xE8E8ED)]
        case .light: return [Color.white.opacity(0.98), Color(hex: 0xF1F5F9).opacity(0.98)]
        case .race: return [Color(hex: 0xD98A90).opacity(0.82), Color(hex: 0xA34A52).opacity(0.88)]
        case .mint: return [Color(hex: 0x6FAF9F).opacity(0.82), Color(hex: 0x41766A).opacity(0.88)]
        case .dark: return [Color.white.opacity(0.92), Color(hex: 0xDCE6F0).opacity(0.72)]
        }
    }

    private var selFg: Color {
        switch store.appearance {
        case .clean: return Color(hex: 0x1D1D1F)
        case .light: return Color(hex: 0x111418)
        case .dark: return Color(hex: 0x5B8DB8)
        case .race, .mint: return Color.white
        }
    }

    private var idleFg: Color {
        switch store.appearance {
        case .clean: return Color(hex: 0x8E8E93)
        case .light: return Color(hex: 0x64748B)
        case .race: return Color(hex: 0xD8B7BB)
        case .mint: return Color(hex: 0xBFE3D2)
        case .dark: return Color(hex: 0xC7D2E2)
        }
    }
}

// MARK: - 免责声明（首启必读，之后设置里可再看）

struct DisclaimerView: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("免责声明")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundColor(pal.txt)
                    Text("本软件为第三方仪表主题与固件刷入工具，与九号公司、小米公司无隶属或授权关系，相关商标归其权利人所有。\n\n刷主题前请确保车辆静止、电源充足、手机与仪表连接稳定；操作过程中不要锁车、断电或远离车辆。\n\n刷固件不是刷主题：刷错版本、刷一半断电，仪表可能开不了机（变砖），要去售后修，费用和后果自己承担。固件来自上游开源作者 ampm801031-ux（ninebot-tft-miui-firmware，注明来处见刷固件页与关于页），本软件只提供刷入工具，不保证固件本身没有问题；自己找的文件，风险自己担。\n\n主题文件由上传者提供，兼容性与内容由上传者负责。因主题不兼容、连接中断、误操作或车辆固件差异造成的主题异常、数据丢失、车辆故障或其他损失，由使用者自行承担。请保留恢复内置主题与回滚原厂的方法，风险自担。\n\n苹果版连接车辆走蓝牙配对认证后加入车机Wi-Fi刷主题、刷固件；主题广场可直接上传、反馈，使用次数真实计数。")
                        .font(.system(size: 15))
                        .foregroundColor(pal.sub)
                        .lineSpacing(6)
                    BigButton(pal: pal, title: store.disclaimerFirst ? "我已阅读并同意" : "知道了",
                              bg: pal.acc, fg: pal.light ? Color.white : Color.black) {
                        store.agreeDisclaimer()
                        dismiss()
                    }
                    .padding(.top, 8)
                }
                .padding(22)
                .glass(pal, radius: 28, opaque: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 28)
            }
        }
    }
}
