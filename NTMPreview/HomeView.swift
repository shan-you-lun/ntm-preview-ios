import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 主题舞台（Canvas 实时渲染 VM）

struct StageCanvas: View {
    @ObservedObject var store: ThemeStore
    var active: Bool = true

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !active)) { _ in
                Canvas(opaque: true) { context, size in
                    guard let vm = store.vm else {
                        context.fill(Path(CGRect(origin: .zero, size: size)),
                                     with: .color(Color(hex: 0x05070C)))
                        return
                    }
                    context.withCGContext { cg in
                        ThemeRender.draw(vm: vm, in: cg, size: size,
                                         time: store.renderTime)
                    }
                }
            }
            if !store.hasTheme {
                VStack(spacing: 8) {
                    Text("把 .ntm 主题文件导入预览")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Color(hex: 0x9FB0C9))
                    Text("支持驾驶舱 / 开机 / 待机充电 / 弹窗预览")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: 0x9FB0C9).opacity(0.8))
                }
                .padding(.horizontal, 16)
                .multilineTextAlignment(.center)
            }
            if store.hasTheme && !store.poweredUi {
                ZStack {
                    Color.black.opacity(0.9)
                    Text("已关机 · 长按绿键开机")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            // 玻璃高光（清爽外观去掉，不遮预览画面）
            if !store.pal.clean {
                LinearGradient(colors: [Color.white.opacity(0.10), Color.clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(store.pal.clean
                    ? LinearGradient(colors: [Color(hex: 0xE5E5EA), Color(hex: 0xE5E5EA)],
                                     startPoint: .top, endPoint: .bottom)
                    : LinearGradient(
                    colors: [Palette.goldLight.opacity(0.75), Palette.goldMain.opacity(0.30),
                             Color.white.opacity(0.10)],
                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
    }
}

struct FullscreenPreview: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StageCanvas(store: store, active: true)
                .aspectRatio(854 / 480, contentMode: .fit)
                .padding(.horizontal, 8)
            VStack {
                // 预览标签顶部居中：小字描边、无毛玻璃底（同安卓）
                if !store.autoBadge.isEmpty {
                    Text(store.autoBadge)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .shadow(color: Color.black.opacity(0.85), radius: 4, x: 0, y: 1)
                        .padding(.top, 12)
                }
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        store.fullOn = false
                        dismiss()
                    } label: {
                        Text("⛶")
                            .font(.system(size: 15))
                            .foregroundColor(Color.white.opacity(0.9))
                            .shadow(color: Color.black.opacity(0.85), radius: 4, x: 0, y: 1)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
        .statusBar(hidden: true)
    }
}

// MARK: - 主页

struct HomeView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore

    @State private var showImporter = false
    @State private var showExport = false
    @State private var moreOpen = false
    @State private var gripDown = false

    var body: some View {
        let pal = store.pal
        ScrollView {
            VStack(spacing: 0) {
                // 舞台
                ZStack(alignment: .bottomTrailing) {
                    StageCanvas(store: store, active: store.page == 0 && !store.fullOn && store.detailTheme == nil)
                        .aspectRatio(854 / 480, contentMode: .fit)
                    if !store.autoBadge.isEmpty {
                        VStack {
                            Text(store.autoBadge)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .shadow(color: Color.black.opacity(0.85), radius: 4, x: 0, y: 1)
                                .padding(.top, 8)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Button {
                        store.fullOn = true
                    } label: {
                        Text("⛶")
                            .font(.system(size: 15))
                            .foregroundColor(Color.white.opacity(0.9))
                            .shadow(color: Color.black.opacity(0.85), radius: 4, x: 0, y: 1)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 4)

                if store.autoOn {
                    ProgressView(value: store.autoProgress)
                        .progressViewStyle(LinearProgressViewStyle(tint: pal.clean ? pal.acc : pal.red))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 4)
                }

                // 信息一排：左边主题名字（长了省略），右边「已就绪 · 大小」。
                // 估算帧率数字已去掉（手机预览测不到仪表真实帧率，不误导人）；60帧专区保留。
                HStack(spacing: 8) {
                    Text(store.hasTheme
                         ? (store.currentName.isEmpty ? store.metaName : store.currentName)
                         : "未导入主题")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(pal.txt)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(store.hasTheme
                         ? "\(store.metaCrcOk ? "已就绪" : "CRC警告") · \(store.sizeKb) KB"
                         : "等待导入")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(store.hasTheme && !store.metaCrcOk ? pal.red : pal.sub)
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 3)

                // 四键：选择文件 / 一键预览 / 导出演示 / 刷入仪表（红色最右收尾）
                HStack(spacing: 8) {
                    BigButton(pal: pal, title: "选择文件",
                              bg: pal.clean ? Color.white : pal.acc,
                              fg: pal.light ? Color.white : Color.black, height: 40) {
                        showImporter = true
                    }
                    BigButton(pal: pal, title: store.autoOn ? "⏹ 停止预览" : "一键预览",
                              bg: pal.clean ? Color.white : pal.red, fg: Color.white, height: 40) {
                        store.sound.toggle(!store.autoOn)
                        if store.autoOn { store.stopAuto(silent: false) } else { store.startAuto() }
                    }
                    BigButton(pal: pal, title: "导出演示",
                              bg: pal.clean ? Color.white : Color(hex: 0xE85D04),
                              fg: Color.white, height: 40) {
                        if store.currentData == nil { store.toast("先选择主题再导出演示") }
                        else { showExport = true }
                    }
                    BigButton(pal: pal, title: "刷入仪表", bg: pal.red, fg: Color.white, height: 40) {
                        store.flashCurrentFromHome()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)

                // 车把（招牌：拟物底图 + 热区，坐标同安卓 HandlebarView）
                HandlebarView(store: store)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)

                // 油门 + 挡位 + 滑杆
                AppCard(pal: pal, pad: 12) {
                    throttleGrip(pal: pal)
                    Spacer().frame(height: 8)
                    HStack {
                        Text("挡位")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(pal.txt)
                        Spacer()
                        Text(GEARS[min(max(store.gearUi, 0), 6)])
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(pal.clean ? pal.txt : (pal.pure ? pal.acc : Palette.goldLight))
                    }
                    Spacer().frame(height: 6)
                    HStack(spacing: 4) {
                        ForEach(0..<GEARS.count, id: \.self) { i in
                            SegButton(pal: pal, title: GEARS[i], on: store.gearUi == i) {
                                store.stopAuto(silent: true)
                                store.sound.detent()
                                store.setGear(i)
                            }
                        }
                    }
                    Spacer().frame(height: 8)
                    sliderRow(pal: pal, label: "速度", value: Double(store.speedUi),
                              range: 0...120, out: "\(store.speedUi) km/h") { store.setSpeed($0) }
                    sliderRow(pal: pal, label: "电量", value: Double(store.batUi),
                              range: 0...100, out: "\(store.batUi)%") { store.setBat($0) }
                    sliderRow(pal: pal, label: "功率", value: Double(store.powerUi + 1000),
                              range: 0...7000, out: "\(store.powerUi) W") { store.setPower($0 - 1000) }
                }

                // 更多功能
                AppCard(pal: pal) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { moreOpen.toggle() }
                    } label: {
                        Text(moreOpen ? "更多功能 ▴" : "更多功能 ▾")
                            .font(.system(size: 14))
                            .foregroundColor(pal.sub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    if moreOpen {
                        // 更多功能只留 9 个（3×3）：双闪车把已有、氮气一键预览会演、保存截图已删
                        let items: [(String, String)] = [
                            ("▶ 开机动画", "boot"), ("待机充电", "charge"), ("菜单", "dock"),
                            ("功率页", "3"), ("音乐页", "4"), ("行程页", "5"),
                            ("消息页", "6"), ("导航页", "7"), ("设置页", "9")
                        ]
                        VStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { row in
                                HStack(spacing: 6) {
                                    ForEach(0..<3, id: \.self) { col in
                                        let item = items[row * 3 + col]
                                        SegButton(pal: pal, title: item.0, on: false) {
                                            store.moreAction(item.1)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                }

                Text("预览按 MiOS 固件手册语义渲染，与实机细微差别以仪表为准 · v\(appVersion) · 主题本身无音频，音效为工具合成近似（非原厂采样）")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)

                Spacer().frame(height: 96)
            }
            .pageWidthCap()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let file = url.lastPathComponent
                    if store.load(data: data, file: file,
                                  name: file.replacingOccurrences(of: ".ntm", with: ""),
                                  boot: true) {
                        store.toast("已载入「\(store.currentName)」")
                    }
                } catch {
                    store.toast("读取文件失败")
                }
            case .failure:
                break
            }
        }
        .sheet(isPresented: $showExport) {
            ExportSheet(store: store)
        }
    }

    // 油门条：按住拧油门，松开回落；金光流线随速度填充
    private func throttleGrip(pal: Palette) -> some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: store.page != 0)) { timeline in
                Canvas { context, size in
                    let frac = CGFloat(min(max(Double(store.speedUi) / 120, 0), 1))
                    if frac > 0.01 {
                        context.fill(Path(CGRect(x: 0, y: 0, width: size.width * frac, height: size.height)),
                                     with: .color(pal.clean ? Color(hex: 0x0071E3).opacity(0.33)
                                                 : Palette.goldMain.opacity(0.33)))
                    }
                    let tsec = timeline.date.timeIntervalSinceReferenceDate
                    var path = Path()
                    for i in 0...60 {
                        let x = size.width * CGFloat(i) / 60
                        let y = size.height / 2
                            + CGFloat(sin(Double(i) / 60 * 6.28 + tsec * 2.2)) * size.height * 0.20
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(path, with: .color(pal.clean ? Color(hex: 0x0071E3) : Palette.goldMain), lineWidth: 3.5)
                    context.stroke(path, with: .color(pal.clean ? Color(hex: 0x64B5F6) : Palette.goldLight), lineWidth: 1.6)
                }
            }
            Text("⟳  油 门")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(pal.clean ? Color(hex: 0x1D1D1F) : .white)
        }
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(
                    colors: pal.clean
                        ? [Color(hex: 0xF5F5F7), Color(hex: 0xE8E8ED)]
                        : (gripDown
                        ? [Color(hex: 0x3A2C14), Color(hex: 0x171106)]
                        : [Color(hex: 0x241B0E), Color(hex: 0x0D0A06)]),
                    startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(pal.clean
                    ? LinearGradient(colors: [Color(hex: 0xE5E5EA), Color(hex: 0xE5E5EA)],
                                     startPoint: .top, endPoint: .bottom)
                    : LinearGradient(
                    colors: [Palette.goldLight.opacity(0.65), Palette.goldMain.opacity(0.25)],
                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !gripDown {
                        gripDown = true
                        store.throttleDown()
                    }
                }
                .onEnded { _ in
                    gripDown = false
                    store.throttleUp()
                }
        )
    }

    private func sliderRow(pal: Palette, label: String, value: Double,
                           range: ClosedRange<Double>, out: String,
                           onChange: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 14))
                .foregroundColor(pal.sub)
                .frame(width: 44, alignment: .leading)
            ThinSlider(pal: pal, value: value, range: range, onChange: onChange)
            Text(out)
                .font(.system(size: 13))
                .foregroundColor(pal.txt)
                .frame(width: 78, alignment: .trailing)
        }
        .frame(height: 36)
    }
}

/// 细滑杆（速度/电量/功率统一）：5pt 细轨道 + 同细蓝色填充 + 圆形白滑块柔和阴影；
/// 视觉细但触摸区保持 36pt 高，点按/拖动都跟手（同安卓 ThinSlider）。
struct ThinSlider: View {
    var pal: Palette
    var value: Double
    var range: ClosedRange<Double>
    var onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let frac = range.upperBound > range.lowerBound
                ? min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
                : 0
            let thumbR: CGFloat = 11
            let usable = max(geo.size.width - thumbR * 2, 1)
            let cx = thumbR + usable * CGFloat(frac)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(pal.clean ? Color(hex: 0xE5E5EA) : pal.card2)
                    .frame(height: 5)
                Capsule()
                    .fill(pal.acc)
                    .frame(width: cx, height: 5)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbR * 2, height: thumbR * 2)
                    .overlay(Circle().strokeBorder(
                        pal.clean ? Color(hex: 0xDCDCE0) : pal.card2, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.18), radius: 3, x: 0, y: 1.5)
                    .position(x: cx, y: geo.size.height / 2)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let f = min(max((v.location.x - thumbR) / usable, 0), 1)
                        onChange(range.lowerBound + Double(f) * (range.upperBound - range.lowerBound))
                    }
            )
        }
        .frame(height: 36)
    }
}

// MARK: - 导出演示（30/60 fps，854×480 / 1920×1080，离线渲染）

struct ExportSheet: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.dismiss) private var dismiss
    @State private var fps = 60
    @State private var res = 480
    @State private var showShare = false

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button("‹ 返回") { dismiss() }
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(pal.acc)
                        Spacer()
                    }
                    Text("导出演示视频 · \(store.currentName.isEmpty ? "未导入主题" : store.currentName)")
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundColor(pal.txt)
                    Text("录制一键预览全程 · \(res == 1080 ? "1920×1080" : "854×480") @ \(fps)fps · 约 \(Int(AUTO_TOTAL.rounded())) 秒 · 无声")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)
                    Text("演示内容")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(pal.txt)
                    Text("一键预览全程 \(AUTO_SEGS.count) 幕：开机、加速、巡航、氮气、转向、双闪、菜单、各功能页、待机充电")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)

                    HStack(spacing: 8) {
                        SegButton(pal: pal, title: "30帧", on: fps == 30) { fps = 30 }
                        SegButton(pal: pal, title: "60帧", on: fps == 60) { fps = 60 }
                    }
                    HStack(spacing: 8) {
                        SegButton(pal: pal, title: "854×480", on: res == 480) { res = 480 }
                        SegButton(pal: pal, title: "1920×1080", on: res == 1080) { res = 1080 }
                    }

                    if store.exportRunning {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: max(store.exportProgress, 0))
                                .progressViewStyle(LinearProgressViewStyle(tint: pal.clean ? pal.acc : pal.green))
                            Text("导出中… \(Int(max(store.exportProgress, 0) * 100))%（逐帧渲染，60帧/1080p 会久一点）")
                                .font(.system(size: 13))
                                .foregroundColor(pal.sub)
                        }
                        BigButton(pal: pal, title: "取消导出", bg: pal.card2, fg: pal.txt) {
                            store.cancelExport()
                        }
                    } else {
                        BigButton(pal: pal, title: "开始导出", bg: pal.clean ? pal.acc : Color(hex: 0xE85D04), fg: .white) {
                            store.startExport(fps: fps,
                                              width: res == 1080 ? 1920 : 854,
                                              height: res == 1080 ? 1080 : 480)
                        }
                        if store.exportedURL != nil {
                            BigButton(pal: pal, title: "分享 / 保存视频", bg: pal.green,
                                      fg: pal.light ? Color.white : Color.black) {
                                showShare = true
                            }
                        }
                    }
                    Text("导出后点「分享 / 保存视频」存到相册或文件。渲染在本机完成，不联网。")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                }
                .padding(20)
                .glass(pal, radius: 28, opaque: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 24)
            }
        }
        .sheet(isPresented: $showShare) {
            if let url = store.exportedURL {
                ActivityView(items: [url])
            }
        }
    }
}

// MARK: - 车把（底图 + 滚轮/滑钮叠加 + 热区，坐标同安卓 HandlebarView.layout）

enum HandlebarImages {
    static let bg = bundleImage("handlebar_bg", "jpg")
    static let turnKnob = bundleImage("handlebar_turn_knob", "png")
    static let lightKnob = bundleImage("handlebar_light_knob", "png")
    static let wheel = bundleImage("handlebar_wheel", "png")
}

struct HandlebarView: View {
    @ObservedObject var store: ThemeStore

    private enum Zone { case none, back, wheel, modeUp, modeDown, turn, light, horn, cruise, hazard, green }

    @State private var zone: Zone? = nil
    @State private var downPoint: CGPoint = .zero
    @State private var lastY: CGFloat = 0
    @State private var wheelAcc: CGFloat = 0
    @State private var wheelRoll: CGFloat = 0   // 滚轮纹理滚动量（视觉跟手）
    @State private var wheelMoved = false
    @State private var wheelPushed = false
    @State private var dragMoved = false
    @State private var turnDragVisual: Double? = nil
    @State private var lightDragVisual: Double? = nil
    @State private var longWork: DispatchWorkItem? = nil
    @State private var longFired = false
    @State private var greenLastTap: Date? = nil
    @State private var greenWork: DispatchWorkItem? = nil
    @State private var lastPushAt: Date? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = w * 265 / 390
            let dst = dstRect(w: w, h: h)
            ZStack {
                // 底图 cover 铺满（轻微裁切，同安卓）
                if let bg = HandlebarImages.bg {
                    Image(uiImage: bg)
                        .resizable()
                        .frame(width: dst.width, height: dst.height)
                        .position(x: dst.midX, y: dst.midY)
                } else {
                    Color(hex: 0x0B0C0E)
                }
                // 滚轮
                if let wheel = HandlebarImages.wheel {
                    let r = rect(dst, 0.2723, 0.1663, 0.3376, 0.4075)
                    Image(uiImage: wheel)
                        .resizable()
                        .frame(width: r.width, height: r.height)
                        .clipShape(RoundedRectangle(cornerRadius: r.width * 0.42, style: .continuous))
                        .position(x: r.midX, y: r.midY)
                    // 滚动纹理：横纹随手指上下移动，看得出滚轮在转
                    Canvas { context, size in
                        let spacing: CGFloat = 7
                        var y = wheelRoll.truncatingRemainder(dividingBy: spacing)
                        if y < 0 { y += spacing }
                        while y < size.height {
                            context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2)),
                                         with: .color(Color.white.opacity(0.20)))
                            y += spacing
                        }
                    }
                    .frame(width: r.width, height: r.height)
                    .clipShape(RoundedRectangle(cornerRadius: r.width * 0.42, style: .continuous))
                    .position(x: r.midX, y: r.midY)
                    .allowsHitTesting(false)
                }
                // 转向滑钮（随状态滑动）
                if let knob = HandlebarImages.turnKnob {
                    let r = rect(dst, 0.2484, 0.5527, 0.3519, 0.7119)
                    let visual = turnDragVisual ?? (store.turnLUi ? -1 : (store.turnRUi ? 1 : 0))
                    Image(uiImage: knob)
                        .resizable()
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX + CGFloat(visual) * 0.0494 * dst.width, y: r.midY)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: visual)
                }
                // 灯光滑钮
                if let knob = HandlebarImages.lightKnob {
                    let r = rect(dst, 0.6370, 0.5527, 0.7922, 0.7049)
                    let visual = lightDragVisual ?? Double(store.lightUi - 1)
                    Image(uiImage: knob)
                        .resizable()
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX + CGFloat(visual) * 0.0334 * dst.width, y: r.midY)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: visual)
                }
                // 状态光晕（转向箭头 / 灯光图标 / 圆钮下方微光）
                glow(dst, x: 0.196, y: 0.527, color: Color(hex: 0xFFB02E),
                     on: store.turnLUi || store.hazardUi)
                glow(dst, x: 0.401, y: 0.527, color: Color(hex: 0xFFB02E),
                     on: store.turnRUi || store.hazardUi)
                glow(dst, x: [0.606, 0.702, 0.798][min(max(store.lightUi, 0), 2)], y: 0.552,
                     color: Color(hex: 0xFFE9A8), on: true)
                glow(dst, x: 0.198, y: 0.905, color: Color(hex: 0xFF4455), on: zone == .horn)
                glow(dst, x: 0.612, y: 0.905, color: Color.white, on: store.hazardUi)
                glow(dst, x: 0.802, y: 0.905, color: Color(hex: 0x55FF77), on: store.poweredUi)
            }
            .frame(width: w, height: h)
            .background(LinearGradient(colors: [Color(hex: 0x0B0C0E), Color(hex: 0x050606), Color(hex: 0x120D07)],
                                       startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(store.pal.clean
                        ? LinearGradient(colors: [Color(hex: 0xE5E5EA), Color(hex: 0xE5E5EA)],
                                         startPoint: .top, endPoint: .bottom)
                        : LinearGradient(
                        colors: [Color.white.opacity(0.10), Palette.goldMain.opacity(0.22)],
                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .highPriorityGesture(dragGesture(dst: dst, w: w))
        }
        .aspectRatio(390 / 265, contentMode: .fit)
    }

    private func glow(_ dst: CGRect, x: CGFloat, y: CGFloat, color: Color, on: Bool) -> some View {
        Ellipse()
            .fill(RadialGradient(colors: [color.opacity(on ? 0.55 : 0.12), color.opacity(0)],
                                 center: .center, startRadius: 0,
                                 endRadius: dst.width * 0.045))
            .frame(width: dst.width * 0.09, height: dst.height * 0.045)
            .position(x: dst.minX + x * dst.width, y: dst.minY + y * dst.height)
            .allowsHitTesting(false)
    }

    private func dstRect(w: CGFloat, h: CGFloat) -> CGRect {
        // fit 整图不裁切：cover 会切掉底部圆钮（喇叭/双闪/绿键下半截被遮）
        let iw: CGFloat = 1256, ih: CGFloat = 854
        let scale = min(w / iw, h / ih)
        let dw = iw * scale, dh = ih * scale
        return CGRect(x: (w - dw) / 2, y: (h - dh) / 2, width: dw, height: dh)
    }

    private func rect(_ dst: CGRect, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) -> CGRect {
        CGRect(x: dst.minX + l * dst.width, y: dst.minY + t * dst.height,
               width: (r - l) * dst.width, height: (b - t) * dst.height)
    }

    private func hitZone(_ p: CGPoint, dst: CGRect, w: CGFloat) -> Zone {
        let u = min(max(w / 390, 0.7), 1.15)
        let btnR = 0.052 * dst.width + 12 * u
        func near(_ fx: CGFloat, _ fy: CGFloat) -> Bool {
            let cx = dst.minX + fx * dst.width, cy = dst.minY + fy * dst.height
            let dx = p.x - cx, dy = p.y - cy
            return dx * dx + dy * dy <= btnR * btnR
        }
        func contains(_ r: CGRect, pad: CGFloat) -> Bool {
            p.x >= r.minX - pad && p.x <= r.maxX + pad && p.y >= r.minY - pad && p.y <= r.maxY + pad
        }
        if near(0.198, 0.845) { return .horn }
        if near(0.388, 0.845) { return .cruise }
        if near(0.612, 0.845) { return .hazard }
        if near(0.802, 0.845) { return .green }
        if contains(rect(dst, 0.150, 0.540, 0.440, 0.705), pad: 10 * u) { return .turn }
        if contains(rect(dst, 0.560, 0.540, 0.850, 0.705), pad: 10 * u) { return .light }
        if contains(rect(dst, 0.185, 0.125, 0.405, 0.475), pad: 8 * u) { return .wheel }
        let mode = rect(dst, 0.595, 0.125, 0.815, 0.475)
        if contains(mode, pad: 8 * u) { return p.y < mode.midY ? .modeUp : .modeDown }
        if contains(rect(dst, 0.096, 0.008, 0.268, 0.120), pad: 8 * u) { return .back }
        return .none
    }

    private func dragGesture(dst: CGRect, w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let p = value.location
                if zone == nil {
                    let z = hitZone(p, dst: dst, w: w)
                    zone = z
                    downPoint = p
                    lastY = p.y
                    wheelAcc = 0; wheelMoved = false; wheelPushed = false
                    dragMoved = false; longFired = false
                    guard z != .none else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    switch z {
                    case .horn:
                        store.onHorn(down: true)
                    case .cruise:
                        scheduleLong { store.onCruiseLong() }
                    case .green:
                        scheduleLong { store.onGreenLong() }
                    case .turn:
                        turnDragVisual = store.turnLUi ? -1 : (store.turnRUi ? 1 : 0)
                    case .light:
                        lightDragVisual = Double(store.lightUi - 1)
                    default:
                        break
                    }
                    return
                }
                guard let z = zone, z != .none else { return }
                let u = min(max(w / 390, 0.7), 1.15)
                switch z {
                case .wheel:
                    handleWheelMove(p, u: u)
                case .turn:
                    if abs(p.x - downPoint.x) > 4 * u { dragMoved = true }
                    let start = store.turnLUi ? -1.0 : (store.turnRUi ? 1.0 : 0.0)
                    turnDragVisual = min(1, max(-1, start + Double(p.x - downPoint.x) / Double(0.0494 * dst.width)))
                case .light:
                    if abs(p.x - downPoint.x) > 4 * u { dragMoved = true }
                    let start = Double(store.lightUi - 1)
                    lightDragVisual = min(1, max(-1, start + Double(p.x - downPoint.x) / Double(0.0334 * dst.width)))
                default:
                    break
                }
            }
            .onEnded { value in
                finishTouch(value.location, dst: dst, w: w)
                zone = nil
                turnDragVisual = nil
                lightDragVisual = nil
            }
    }

    private func scheduleLong(_ action: @escaping () -> Void) {
        longWork?.cancel()
        let work = DispatchWorkItem { [self] in
            longFired = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        }
        longWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func handleWheelMove(_ p: CGPoint, u: CGFloat) {
        let dxTotal = p.x - downPoint.x
        let dyTotal = p.y - downPoint.y
        // 一格 14pt（原 42pt 太大，正常滑动根本触发不了，看着像坏了）
        let pushPx = 44 * u, stepPx = 14 * u
        if !wheelPushed && abs(dxTotal) >= pushPx && abs(dxTotal) > abs(dyTotal) * 1.4 {
            if lastPushAt == nil || Date().timeIntervalSince(lastPushAt!) >= 0.35 {
                lastPushAt = Date()
                wheelPushed = true
                wheelMoved = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                store.onWheelPush(dir: dxTotal < 0 ? -1 : 1)
            }
            lastY = p.y
            return
        }
        if wheelPushed { lastY = p.y; return }
        let dy = p.y - lastY
        lastY = p.y
        wheelRoll += dy
        wheelAcc += dy
        while wheelAcc >= stepPx {
            wheelAcc -= stepPx
            wheelMoved = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            store.onWheel(dir: 1)
        }
        while wheelAcc <= -stepPx {
            wheelAcc += stepPx
            wheelMoved = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            store.onWheel(dir: -1)
        }
    }

    private func finishTouch(_ p: CGPoint, dst: CGRect, w: CGFloat) {
        longWork?.cancel()
        guard let z = zone, z != .none else { return }
        if z == .horn { store.onHorn(down: false) }
        let u = min(max(w / 390, 0.7), 1.15)
        switch z {
        case .back:
            store.onBack()
        case .wheel:
            let dist = hypot(p.x - downPoint.x, p.y - downPoint.y)
            if !wheelPushed && !wheelMoved && dist < 12 * u {
                let well = rect(dst, 0.185, 0.125, 0.405, 0.475)
                let rel = (p.x - well.minX) / well.width
                if rel < 0.22 {
                    if lastPushAt == nil || Date().timeIntervalSince(lastPushAt!) >= 0.35 {
                        lastPushAt = Date()
                        store.onWheelPush(dir: -1)
                    }
                } else if rel > 0.78 {
                    if lastPushAt == nil || Date().timeIntervalSince(lastPushAt!) >= 0.35 {
                        lastPushAt = Date()
                        store.onWheelPush(dir: 1)
                    }
                } else {
                    store.onWheelPress()
                }
            }
        case .turn:
            let visual: Double
            if !dragMoved {
                let slot = rect(dst, 0.150, 0.540, 0.440, 0.705)
                let third = slot.width / 6
                let d = p.x - slot.midX
                visual = d < -third ? -1 : (d > third ? 1 : 0)
            } else {
                visual = turnDragVisual ?? 0
            }
            store.onTurn(dir: Int(visual.rounded()))
        case .light:
            let visual: Double
            if !dragMoved {
                let slot = rect(dst, 0.560, 0.540, 0.850, 0.705)
                let third = slot.width / 6
                let d = p.x - slot.midX
                visual = d < -third ? -1 : (d > third ? 1 : 0)
            } else {
                visual = lightDragVisual ?? 0
            }
            store.onLight(mode: Int(visual.rounded()) + 1)
        case .cruise:
            if !longFired { store.onCruise() }
        case .modeUp:
            store.onMode(dir: 1)
        case .modeDown:
            store.onMode(dir: -1)
        case .hazard:
            store.onHazard()
        case .green:
            if !longFired {
                if let last = greenLastTap, Date().timeIntervalSince(last) < 0.35 {
                    greenLastTap = nil
                    greenWork?.cancel()
                    store.onGreenDouble()
                } else {
                    greenLastTap = Date()
                    let work = DispatchWorkItem { [self] in
                        greenLastTap = nil
                        store.onGreenClick()
                    }
                    greenWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
                }
            }
        case .none, .horn:
            break
        }
        _ = u
    }
}
