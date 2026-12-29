import Foundation
import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers

// MARK: - 主题渲染约定
//
// VM 由另一位移植，假定 API：
//   class NtmVm { init?(data: Data); var title: String; var state: NtmVm.State
//                 func render(in: CGContext, time: Double)
//                 var loadPix: Double; var loadInstr: Double }
//   State 字段同安卓 NtmVm.java（powered/speed/power/bat/throttle/gear/
//   thrHold/thrActive/nitro/hazard/turnL/turnR/charge/chargeStandby/dockOn/
//   beam/cruise/dock/modal/light/setCat/setRow/setFocus/setEdit/setVals/
//   cruiseSpeed/cruisePower/speedF/powerF）。
//
// 本界面层的约定（若 VM 移植方定义不同，只改这一处）：
// - 坐标系 854×480、原点左上、y 向下（同安卓 Canvas / SwiftUI Canvas 的
//   cgContext / UIGraphicsImageRenderer 上下文）；调用方负责等比缩放居中。
// - time 为绝对秒数（自主题载入起），开机动画等按 time 推进；
//   封面静态帧传 4.0 跳过开机近黑帧（同安卓 LiveThumb skipBoot 的效果）。

enum ThemeRender {
    static let W: CGFloat = 854
    static let H: CGFloat = 480

    /// 在任意尺寸上下文里等比居中渲染一帧（上下文须为左上原点）。
    static func draw(vm: NtmVm, in cg: CGContext, size: CGSize, time: Double) {
        cg.saveGState()
        cg.setFillColor(red: 0.02, green: 0.027, blue: 0.047, alpha: 1)   // #05070C
        cg.fill(CGRect(origin: .zero, size: size))
        let s = min(size.width / W, size.height / H)
        cg.translateBy(x: (size.width - W * s) / 2, y: (size.height - H * s) / 2)
        cg.scaleBy(x: s, y: s)
        cg.clip(to: CGRect(x: 0, y: 0, width: W, height: H))
        vm.render(in: cg, time: time)
        cg.restoreGState()
    }

    /// 广场卡片静态封面：VM 自带 thumb（渲染 36 帧预热后缩放，同安卓 thumb）。
    static func thumbImage(data: Data) -> UIImage? {
        guard let cg = NtmVm.thumb(data: data) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func configureCruiseState(_ st: NtmVm.State) {
        st.powered = true
        st.speed = 42; st.speedF = 42
        st.power = 2400; st.powerF = 2400
        st.bat = 86
        st.gear = 3
        st.modal = -1
        st.dockOn = false
        st.charge = false; st.chargeStandby = false
        st.hazard = false; st.turnL = false; st.turnR = false
    }
}

// MARK: - 一键预览分幕（同安卓 Core.kt AUTO_SEGS，17 幕）

struct AutoSeg {
    var name: String
    var dur: Double
    var from: (Double, Double, Double)   // speed, bat, power
    var to: (Double, Double, Double)
    var boot = false, nitro = false, hazard = false
    var turnL = false, turnR = false, dock = false, charge = false
    var modal = -1, gear = -1
    var gearAt: [(Int, Int)]? = nil      // (进度百分比, 挡位)
}

let AUTO_SEGS: [AutoSeg] = [
    AutoSeg(name: "开机动画", dur: 3.0, from: (0, 86, 0), to: (0, 86, 0), boot: true, gear: 0),
    AutoSeg(name: "驾驶舱 · 起步加速", dur: 3.0, from: (0, 86, 0), to: (56, 85, 4200), gearAt: [(0, 2), (45, 3), (80, 4)]),
    AutoSeg(name: "驾驶舱 · 高速巡航", dur: 2.6, from: (56, 85, 4200), to: (88, 84, 5100), gearAt: [(0, 4), (40, 5), (75, 6)]),
    AutoSeg(name: "氮气加速", dur: 2.6, from: (88, 84, 5100), to: (106, 82, 6000), nitro: true, gear: 6),
    AutoSeg(name: "减速回落 · 动能回收", dur: 2.6, from: (106, 82, -800), to: (34, 83, -350), gearAt: [(0, 6), (50, 4), (85, 3)]),
    AutoSeg(name: "左转向", dur: 2.2, from: (26, 83, 900), to: (20, 83, 700), turnL: true, gear: 3),
    AutoSeg(name: "右转向", dur: 2.2, from: (22, 83, 900), to: (26, 83, 1100), turnR: true, gear: 3),
    AutoSeg(name: "双闪警示", dur: 2.6, from: (12, 83, 300), to: (0, 83, 0), hazard: true, gearAt: [(0, 3), (70, 0)]),
    AutoSeg(name: "菜单 Dock", dur: 2.8, from: (0, 83, 0), to: (0, 83, 0), dock: true, gear: 0),
    AutoSeg(name: "功率页", dur: 2.2, from: (42, 83, 2800), to: (48, 83, 3100), modal: 3, gear: 3),
    AutoSeg(name: "音乐页", dur: 2.2, from: (48, 83, 3100), to: (50, 82, 2900), modal: 4, gear: 3),
    AutoSeg(name: "行程页", dur: 2.2, from: (50, 82, 2900), to: (46, 82, 2400), modal: 5, gear: 3),
    AutoSeg(name: "消息页", dur: 2.2, from: (46, 82, 2400), to: (40, 82, 1800), modal: 6, gear: 3),
    AutoSeg(name: "导航页", dur: 2.4, from: (40, 82, 1800), to: (30, 82, 1200), modal: 7, gear: 3),
    AutoSeg(name: "设置页", dur: 2.4, from: (30, 82, 1200), to: (0, 82, 0), modal: 9, gear: 0),
    AutoSeg(name: "待机充电", dur: 3.0, from: (0, 62, 0), to: (0, 79, 0), charge: true, gear: 0),
    AutoSeg(name: "驾驶舱 · 满电出发", dur: 2.6, from: (0, 79, 0), to: (48, 78, 2600), gearAt: [(0, 2), (50, 3)])
]
let AUTO_TOTAL: Double = AUTO_SEGS.reduce(0) { $0 + $1.dur }

let GEARS = ["P", "A", "E", "D", "S", "X1", "X2"]
let GEAR_MAX: [Double] = [0, 25, 35, 60, 80, 95, 110]
let MENU_NAMES = ["消息页", "导航页", "功率页", "音乐页", "行程页", "设置页"]
let MENU_PROGS = [6, 7, 3, 4, 5, 9]

// 宿主设置表（同安卓 NtmVm.java HOST_*，主题 prog9 只负责绘制）
let HOST_SET_CATS = ["车辆控制", "声光与屏幕", "设备信息", "仪表设置"]
let HOST_SET_FIRST = [0, 9, 0, 14]
let HOST_SET_COUNT = [9, 5, 0, 6]
let HOST_ROW_TITLES = [
    "新国标 25 码", "能量回收", "边撑感应", "坐垫感应", "TCS 牵引力控制",
    "自动关机", "灯光模式", "ABS 防抱死", "自定义按键", "屏幕亮度",
    "音量调节", "提示音风格", "蓝牙媒体", "提示音量", "主题风格",
    "氮气加速动画", "氮气触发延时", "背景风格", "外部主题管理", "退出设置"
]
let HOST_ROW_NOPTS = [2, 3, 2, 2, 2, 6, 3, 2, 12, 5, 1, 4, 2, 3, 2, 2, 5, 2, 2, 1]

// MARK: - 文件导出文档（保存主题走系统文件选择，自己选文件夹存）

struct ThemeDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 系统分享面板（导出演示视频）
struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Bundle 里的散装图片（车把图等，XcodeGen 把 NTMPreview/ 下资源打进包根目录）
func bundleImage(_ name: String, _ ext: String) -> UIImage? {
    if let url = Bundle.main.url(forResource: name, withExtension: ext),
       let img = UIImage(contentsOfFile: url.path) {
        return img
    }
    return UIImage(named: name)
}

var appVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.2"
}

/// 本机实际安装的 build 号（CFBundleVersion，与安卓 versionCode 同步编号）。
var appBuild: Int {
    Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 116
}

/// 更新提示规则（与安卓一致）：只有远端版本严格高于本机才提示，
/// 最新版及更高版本一律不提示，只提示低于最新版的。
func shouldPromptUpdate(remoteCode: Int, localCode: Int) -> Bool {
    remoteCode > localCode
}

struct MyThemeRecord: Codable, Identifiable, Equatable {
    var file: String
    var name: String
    var id: String { file }
}

// MARK: - 合成音效（完整移植安卓 SoundEngine：原厂风提示音=基音+泛音、
// 带通噪声咔哒、双音方波喇叭、电机嗡嗡+谐波+啸叫+风噪随速度升调、
// 转向继电器 420ms 滴答、开机自检音阶、档位音按主题定调。无音频文件，
// 与安卓一样全合成；一次性音效缓存混音，电机/喇叭走实时渲染节点。）

final class SoundSynth {
    var enabled = true
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var started = false
    private var cache: [String: AVAudioPCMBuffer] = [:]
    private let lock = NSLock()

    // 持续音参数（渲染回调读取）
    private var motorDriving = false
    private var motorSpeed = 0.0
    private var motorLoad = 0.0
    private var motorNitro = false
    private var themeMult = 1.0
    private var hornOn = false
    private var hornMinUntil = Date.distantPast
    private var lastTickAt = Date.distantPast
    private var tickPhase = false

    private lazy var sourceNode: AVAudioSourceNode = {
        var phaseBase = 0.0, phaseHarm = 0.0, phaseWhine = 0.0
        var phaseHorn1 = 0.0, phaseHorn2 = 0.0
        var curFreq = 70.0, curMotorGain = 0.0, curHornGain = 0.0
        var noiseLpFast = 0.0, noiseLpSlow = 0.0, outLp = 0.0
        var hornLpFast = 0.0, hornLpSlow = 0.0
        var rng: UInt64 = 0xBEEF
        func rand() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 33) & 0xFFFFFF) / Double(0x800000) - 1.0
        }
        return AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let self = self, let ch = abl.first?.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let sr = 44100.0
            self.lock.lock()
            let on = self.enabled
            let driving = on && self.motorDriving
            let load = self.motorLoad, speed = self.motorSpeed
            let targetFreq = (driving ? 90 + speed * 3.9 + load * 130 + (self.motorNitro ? 60 : 0) : 70) * self.themeMult
            let targetMotorGain = driving ? 0.035 + load * 0.085 + min(0.03, speed / 3000.0) : 0.0
            let hornActive = self.hornOn || Date() < self.hornMinUntil
            let targetHornGain = (on && hornActive) ? 0.14 : 0.0
            self.lock.unlock()
            let freqCoeff = targetFreq > curFreq ? 0.00012 : 0.00007
            let motorCoeff = targetMotorGain > curMotorGain ? 0.00032 : 0.00010
            let hornCoeff = targetHornGain > curHornGain ? 0.0019 : 0.00076
            let cutoff = 900 + load * 2200 + curFreq * 1.6
            let aOut = 1 - exp(-2 * Double.pi * cutoff / sr)
            let noiseFreq = 1800 + curFreq * 3
            let aNoiseFast = 1 - exp(-2 * Double.pi * noiseFreq * 1.6 / sr)
            let aNoiseSlow = 1 - exp(-2 * Double.pi * noiseFreq * 0.45 / sr)
            let noiseGain = driving ? 0.01 + load * 0.035 : 0.004
            let aHornFast = 1 - exp(-2 * Double.pi * 920 * 1.7 / sr)
            let aHornSlow = 1 - exp(-2 * Double.pi * 920 * 0.42 / sr)
            for i in 0..<Int(frameCount) {
                curFreq += (targetFreq - curFreq) * freqCoeff
                curMotorGain += (targetMotorGain - curMotorGain) * motorCoeff
                curHornGain += (targetHornGain - curHornGain) * hornCoeff
                phaseBase += 2 * Double.pi * curFreq / sr
                phaseHarm += 2 * Double.pi * curFreq * 2 / sr
                phaseWhine += 2 * Double.pi * curFreq * 6.02 / sr
                let white = rand()
                noiseLpFast += aNoiseFast * (white - noiseLpFast)
                noiseLpSlow += aNoiseSlow * (white - noiseLpSlow)
                var motor = sin(phaseBase) + 0.45 * sin(phaseHarm) + 0.12 * sin(phaseWhine)
                motor = motor * curMotorGain + (noiseLpFast - noiseLpSlow) * 2.2 * noiseGain * (curMotorGain > 0.001 ? 1 : 0)
                outLp += aOut * (motor - outLp)
                phaseHorn1 += 2 * Double.pi * 370 / sr
                phaseHorn2 += 2 * Double.pi * 466 / sr
                let hornRaw = tanh(2.4 * sin(phaseHorn1)) * 0.6 + tanh(2.4 * sin(phaseHorn2)) * 0.4
                hornLpFast += aHornFast * (hornRaw - hornLpFast)
                hornLpSlow += aHornSlow * (hornRaw - hornLpSlow)
                let horn = (hornLpFast - hornLpSlow * 0.3) * curHornGain
                var v = (outLp + horn) * 2.0
                v = tanh(v)  // 软削波≈网页版压缩器
                ch[i] = Float(v * 0.9)
            }
            return noErr
        }
    }()

    private func ensureStarted() -> Bool {
        if started { return engine.isRunning }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            engine.attach(player)
            engine.attach(sourceNode)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.connect(sourceNode, to: engine.mainMixerNode, format: format)
            try engine.start()
            started = true
            return true
        } catch {
            return false
        }
    }

    // MARK: 一次性音效合成（参数照安卓 SoundEngine / 网页版）

    private struct Note { var f0, f1, dur, vol, delay: Double; var type: Int }
    private struct NoiseHit { var dur, vol, freq, delay: Double }
    private struct Builder {
        var notes: [Note] = []
        var noises: [NoiseHit] = []
        mutating func tone(_ f: Double, _ dur: Double, _ type: Int, _ vol: Double,
                           _ slideTo: Double = 0, _ delay: Double = 0) {
            notes.append(Note(f0: f, f1: slideTo, dur: dur, vol: vol, delay: delay, type: type))
        }
        mutating func factory(_ f: Double, _ dur: Double, _ vol: Double, _ delay: Double = 0) {
            tone(f, dur, 0, vol, 0, delay)
            tone(f * 2, dur * 0.7, 0, vol * 0.22, 0, delay)
            tone(f * 3.01, dur * 0.35, 1, vol * 0.07, 0, delay)
        }
        mutating func noise(_ dur: Double, _ vol: Double, _ freq: Double, _ delay: Double = 0) {
            noises.append(NoiseHit(dur: dur, vol: vol, freq: freq, delay: delay))
        }
    }

    private func render(_ b: Builder) -> AVAudioPCMBuffer? {
        let sr = 44100.0
        var total = 0.03
        for n in b.notes { total = max(total, n.delay + n.dur) }
        for n in b.noises { total = max(total, n.delay + n.dur) }
        let len = max(1, Int(total * sr))
        var mix = [Double](repeating: 0, count: len)
        for n in b.notes {
            let start = Int(n.delay * sr), count = Int(n.dur * sr)
            var phase = 0.0
            for i in 0..<count where start + i < len {
                let t = Double(i) / sr
                let frac = count <= 1 ? 1.0 : Double(i) / Double(count)
                var freq = n.f0
                if n.f1 > 0 { freq = n.f0 * pow(max(30, n.f1) / n.f0, frac) }
                phase += 2 * Double.pi * freq / sr
                let s: Double
                if n.type == 1 {
                    let p = (phase / (2 * Double.pi)).truncatingRemainder(dividingBy: 1.0)
                    s = p < 0.5 ? (4 * p - 1) : (3 - 4 * p)
                } else if n.type == 2 {
                    s = tanh(2.4 * sin(phase))
                } else {
                    s = sin(phase)
                }
                let attack = min(0.006, n.dur * 0.3)
                let env = min(1.0, t / max(0.0001, attack)) * exp(-6.0 * t / max(0.001, n.dur))
                mix[start + i] += s * n.vol * env
            }
        }
        var rng: UInt64 = 0x5EED
        for n in b.noises {
            let start = Int(n.delay * sr), count = Int(n.dur * sr)
            let aFast = 1 - exp(-2 * Double.pi * n.freq * 1.6 / sr)
            let aSlow = 1 - exp(-2 * Double.pi * n.freq * 0.45 / sr)
            var lpFast = 0.0, lpSlow = 0.0
            for i in 0..<count where start + i < len {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let white = Double((rng >> 33) & 0xFFFFFF) / Double(0x800000) - 1.0
                lpFast += aFast * (white - lpFast)
                lpSlow += aSlow * (white - lpSlow)
                let t = Double(i) / sr
                let env = exp(-4.5 * t / max(0.001, n.dur))
                mix[start + i] += (lpFast - lpSlow) * 2.2 * n.vol * env
            }
        }
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(len)),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(len)
        for i in 0..<len { ch[i] = Float(tanh(mix[i] * 2.0) * 0.9) }
        return buf
    }

    private func play(_ key: String, _ build: (inout Builder) -> Void) {
        guard enabled, ensureStarted() else { return }
        lock.lock()
        var buf = cache[key]
        if buf == nil {
            var b = Builder()
            build(&b)
            buf = render(b)
            if let buf = buf { cache[key] = buf }
        }
        lock.unlock()
        guard let buf = buf else { return }
        player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    func click() { play("click") { $0.noise(0.012, 0.05, 4200); $0.factory(1397, 0.075, 0.085) } }
    func detent() { detent(dir: 1) }
    func detent(dir: Int) {
        play("detent\(dir > 0 ? 1 : -1)") {
            $0.noise(0.01, 0.045, 4600); $0.factory(dir > 0 ? 1568 : 1319, 0.055, 0.07)
        }
    }
    func push(dir: Int) {
        play("push\(dir > 0 ? 1 : -1)") {
            $0.factory(dir > 0 ? 1175 : 1047, 0.07, 0.08)
            $0.factory(dir > 0 ? 1760 : 1568, 0.09, 0.075, 0.055)
        }
    }
    func confirm() { play("confirm") { $0.factory(1047, 0.08, 0.085); $0.factory(1568, 0.14, 0.09, 0.07) } }
    func back() { play("back") { $0.factory(1319, 0.07, 0.08); $0.factory(880, 0.12, 0.08, 0.06) } }
    func mode(up: Bool) {
        play("mode\(up ? 1 : 0)") {
            $0.factory(up ? 988 : 1319, 0.07, 0.085)
            $0.factory(up ? 1480 : 988, 0.12, 0.09, 0.06)
        }
    }
    func setThemeKey(_ themeKey: String) {
        let semi = themeKey.isEmpty ? 0 : ((themeKey.utf8.reduce(0) { ($0 &* 31) &+ Int($1) } % 9) + 9) % 9 - 4
        lock.lock(); themeMult = pow(2.0, Double(semi) / 12.0); lock.unlock()
    }
    func toggle(_ on: Bool) {
        play("toggle\(on ? 1 : 0)") {
            $0.factory(on ? 1175 : 988, 0.07, 0.08)
            $0.factory(on ? 1760 : 784, 0.12, 0.085, 0.06)
        }
    }
    func powerOff() {
        play("powerOff") {
            $0.noise(0.02, 0.12, 2200)
            $0.factory(1319, 0.16, 0.1, 0.05)
            $0.factory(880, 0.2, 0.1, 0.2)
            $0.factory(659, 0.42, 0.1, 0.36)
        }
    }
    func pDing() {
        play("pDing") {
            $0.noise(0.015, 0.1, 3200)
            $0.tone(1175, 0.22, 1, 0.14)
            $0.tone(1760, 0.14, 0, 0.05)
        }
    }
    func boot() {
        play("boot") {
            $0.noise(0.02, 0.12, 2600)
            $0.tone(392, 0.55, 1, 0.035, 784, 0.03)
            $0.factory(659, 0.16, 0.09, 0.08)
            $0.factory(880, 0.16, 0.095, 0.22)
            $0.factory(1109, 0.18, 0.1, 0.36)
            $0.factory(1319, 0.42, 0.11, 0.52)
            $0.factory(2637, 0.3, 0.03, 0.52)
            $0.factory(1760, 0.1, 0.06, 0.98)
        }
    }
    func turnTick() { turnTick(active: true) }
    func turnTick(active: Bool) {
        if !active {
            lock.lock(); lastTickAt = .distantPast; lock.unlock()
            return
        }
        lock.lock()
        let now = Date()
        if now.timeIntervalSince(lastTickAt) < 0.42 { lock.unlock(); return }
        lastTickAt = now
        tickPhase.toggle()
        let phase = tickPhase
        lock.unlock()
        play("tick\(phase ? 1 : 0)") {
            $0.noise(0.03, 0.19, phase ? 3100 : 2300)
            $0.tone(phase ? 1750 : 1350, 0.032, 2, 0.035)
        }
    }
    func hornStart() {
        lock.lock()
        hornOn = true
        hornMinUntil = Date().addingTimeInterval(0.35)
        lock.unlock()
        _ = ensureStarted()
    }
    func hornStop() {
        lock.lock(); hornOn = false; lock.unlock()
    }
    func motor(driving: Bool, speed: Double, load: Double, nitro: Bool) {
        lock.lock()
        motorDriving = driving
        motorSpeed = min(140, max(0, speed))
        motorLoad = min(1, max(0, load))
        motorNitro = nitro
        lock.unlock()
        if driving { _ = ensureStarted() }
    }
}

// MARK: - 全局状态（对应安卓 Core.kt 的 App）

final class ThemeStore: NSObject, ObservableObject {
    private let prefs = UserDefaults.standard
    let sound = SoundSynth()

    // 页面 / 外观
    @Published var page = 0
    @Published var appearance: AppearanceMode {
        didSet { prefs.set(appearance.rawValue, forKey: "themeMode") }
    }
    @Published var soundOn: Bool {
        didSet {
            prefs.set(soundOn, forKey: "soundOn")
            sound.enabled = soundOn
            if !soundOn { sound.hornStop() }
        }
    }
    /// 发烧友高级模式：设置里开关，默认关；开启过风险确认后刷固件页才出现本地文件入口
    @Published var advancedMode: Bool {
        didSet { prefs.set(advancedMode, forKey: "advancedMode") }
    }
    @Published var fullOn = false
    @Published var detailTheme: PlazaTheme?
    @Published var showDisclaimer: Bool
    var disclaimerFirst: Bool
    @Published var toastText: String?
    private var toastWork: DispatchWorkItem?

    // 当前主题 / VM
    private(set) var vm: NtmVm?
    private(set) var currentData: Data?
    private(set) var currentFile = ""
    private var vmStart = CACurrentMediaTime()
    @Published var hasTheme = false
    @Published var currentName = ""
    @Published var metaName = "未导入主题"
    @Published var metaCrc = "等待导入"
    @Published var metaCrcOk = true
    @Published var metaInfo = "-"
    @Published var sizeKb = 0

    // 主页 UI 同步值
    @Published var gearUi = 3
    @Published var speedUi = 48
    @Published var batUi = 76
    @Published var powerUi = 2450
    @Published var poweredUi = true
    @Published var turnLUi = false
    @Published var turnRUi = false
    @Published var hazardUi = false
    @Published var lightUi = 0
    @Published var cruiseUi = false
    @Published var autoOn = false
    @Published var autoBadge = ""
    @Published var autoProgress: Double = 0
    private var autoStart: Date?
    private var autoSegIdx = -1

    // 我的 / 首页主题
    @Published var myThemes: [MyThemeRecord] = []
    @Published var homeThemeName = ""
    private var homeThemeFile = ""

    // 连接页（iOS 限制下只保留流程与日志）
    @Published var connectStatus = "还没开始，先扫描车辆"
    @Published var connectLog = ""
    @Published var pendingFlashName = ""
    private(set) var pendingFlashFile = ""
    /// 车机主题服务已连通（连接页同步写入，主页/详情刷入跳转用）
    @Published var vehicleLinked = false

    // 导出演示
    @Published var exportRunning = false
    @Published var exportProgress: Double = -1
    @Published var exportedURL: URL?
    private var exportCancelFlag = false

    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var uiSyncAt: CFTimeInterval = 0
    private var lastTurnTick: CFTimeInterval = 0
    private var lastPDing: CFTimeInterval = 0

    override init() {
        // 清爽设为默认：首次升级到本版自动切清爽，之后尊重用户在设置里的选择（同安卓）
        if !UserDefaults.standard.bool(forKey: "cleanDefaultV1") {
            UserDefaults.standard.set(true, forKey: "cleanDefaultV1")
            UserDefaults.standard.set(AppearanceMode.clean.rawValue, forKey: "themeMode")
            appearance = .clean
        } else {
            let savedMode = UserDefaults.standard.string(forKey: "themeMode") ?? ""
            switch savedMode {
            case "light", "liquid", "": appearance = .clean
            case "liquidDark": appearance = .dark
            default: appearance = AppearanceMode(rawValue: savedMode) ?? .clean
            }
        }
        soundOn = UserDefaults.standard.object(forKey: "soundOn") as? Bool ?? true
        advancedMode = UserDefaults.standard.bool(forKey: "advancedMode")
        let agreed = UserDefaults.standard.bool(forKey: "disclaimerV1")
        showDisclaimer = !agreed
        disclaimerFirst = !agreed
        super.init()
        sound.enabled = soundOn
        homeThemeFile = prefs.string(forKey: "homeThemeFile") ?? ""
        homeThemeName = prefs.string(forKey: "homeThemeName") ?? ""
        if let raw = prefs.data(forKey: "myThemes"),
           let list = try? JSONDecoder().decode([MyThemeRecord].self, from: raw) {
            myThemes = list
        }
        appendCrash(tag: "启动", msg: "智联表显 v\(appVersion) 苹果版（原生）")
        restoreInitialTheme()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        // 全局 ProMotion 120Hz：不锁软件帧率（配合 Info.plist CADisableMinimumFrameDurationOnPhone）
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    deinit { displayLink?.invalidate() }

    var pal: Palette { Palette.of(appearance) }
    var state: NtmVm.State? { vm?.state }
    var renderTime: Double { CACurrentMediaTime() - vmStart }

    func goPage(_ i: Int) {
        if page != i { sound.click() }
        page = i
    }

    func toast(_ msg: String) {
        toastText = msg
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toastText = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    // MARK: 主题载入 / 保存

    @discardableResult
    func load(data: Data, file: String, name: String, boot: Bool, announce: Bool = true) -> Bool {
        guard let newVm = NtmVm(data: data) else {
            if announce { toast("导入失败：不是有效的 .ntm 主题") }
            appendCrash(tag: "导入", msg: "主题解析失败 file=\(file) size=\(data.count)")
            return false
        }
        stopAuto(silent: true)
        // 宿主设置值跨主题保留（同安卓 st 常驻）
        newVm.state.setVals = vm?.state.setVals ?? loadHostVals()
        vm = newVm
        vmStart = CACurrentMediaTime()
        currentData = data
        currentFile = file
        sound.setThemeKey(file.isEmpty ? name : file)
        hasTheme = true
        currentName = name.isEmpty ? newVm.title : name
        metaName = newVm.title.isEmpty ? currentName : newVm.title
        metaCrcOk = newVm.hdrOk && newVm.payOk
        metaCrc = metaCrcOk ? "CRC 校验通过" : "CRC 警告"
        metaInfo = newVm.infoText
        sizeKb = Int((Double(data.count) / 1024.0).rounded())
        let st = newVm.state
        st.powered = true
        st.modal = -1; st.dockOn = false
        st.charge = false; st.chargeStandby = false
        if !file.isEmpty {
            try? data.write(to: PlazaStore.cacheFileURL(file), options: .atomic)
            prefs.set(file, forKey: "lastThemeFile")
            prefs.set(currentName, forKey: "lastThemeName")
        }
        syncUi(force: true)
        if boot { sound.boot() }
        return true
    }

    private func restoreInitialTheme() {
        let file = !homeThemeFile.isEmpty ? homeThemeFile : (prefs.string(forKey: "lastThemeFile") ?? "")
        guard !file.isEmpty,
              let data = try? Data(contentsOf: PlazaStore.cacheFileURL(file)), !data.isEmpty else { return }
        let name = !homeThemeFile.isEmpty ? homeThemeName : (prefs.string(forKey: "lastThemeName") ?? "")
        load(data: data, file: file, name: name, boot: true, announce: false)
    }

    func setHomeTheme(file: String, name: String) {
        homeThemeFile = file
        homeThemeName = name
        prefs.set(file, forKey: "homeThemeFile")
        prefs.set(name, forKey: "homeThemeName")
    }

    func clearHomeTheme() {
        homeThemeFile = ""
        homeThemeName = ""
        prefs.removeObject(forKey: "homeThemeFile")
        prefs.removeObject(forKey: "homeThemeName")
    }

    var homeThemeFileValue: String { homeThemeFile }

    func addMyTheme(file: String, name: String) {
        if !myThemes.contains(where: { $0.file == file }) {
            myThemes.insert(MyThemeRecord(file: file, name: name), at: 0)
            saveMyThemes()
        }
    }

    func removeMyTheme(file: String) {
        myThemes.removeAll { $0.file == file }
        saveMyThemes()
    }

    private func saveMyThemes() {
        if let raw = try? JSONEncoder().encode(myThemes) {
            prefs.set(raw, forKey: "myThemes")
        }
    }

    /// 保存当前主题用的文件名
    var saveFileName: String {
        if !currentFile.isEmpty { return currentFile }
        let base = currentName.isEmpty ? "theme" : currentName
        return base.hasSuffix(".ntm") ? base : base + ".ntm"
    }


    // MARK: 帧循环（油门物理 / 一键预览 / 转向滴答）

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick == 0 ? 0.016 : min(0.05, now - lastTick)
        lastTick = now
        guard let st = state else { return }
        if autoOn { autoTick() } else { updateThrottle(dt: dt, now: now) }
        if (st.turnL || st.turnR || st.hazard) && now - lastTurnTick >= 0.42 {
            lastTurnTick = now
            sound.turnTick()
        }
        if now - uiSyncAt >= 0.2 {
            uiSyncAt = now
            syncUi(force: false)
        }
    }


    private func syncUi(force: Bool) {
        guard let st = state else { return }
        if gearUi != st.gear { gearUi = st.gear }
        let sp = Int(st.speed.rounded()); if speedUi != sp { speedUi = sp }
        let bt = Int(st.bat.rounded()); if batUi != bt { batUi = bt }
        let pw = Int(st.power.rounded()); if powerUi != pw { powerUi = pw }
        if poweredUi != st.powered { poweredUi = st.powered }
        if turnLUi != st.turnL { turnLUi = st.turnL }
        if turnRUi != st.turnR { turnRUi = st.turnR }
        if hazardUi != st.hazard { hazardUi = st.hazard }
        if lightUi != st.light { lightUi = st.light }
        if cruiseUi != st.cruise { cruiseUi = st.cruise }
        // 电机声随速度/油门（同安卓 SoundEngine.motor）
        sound.motor(driving: st.powered && (st.throttle > 0.005 || st.speed > 0.5),
                    speed: st.speed, load: st.throttle, nitro: st.nitro)
        _ = force
    }

    private func updateThrottle(dt: Double, now: CFTimeInterval) {
        guard let st = state else { return }
        if !st.powered { st.throttle = 0; st.thrHold = false; return }
        if st.thrHold {
            st.throttle = min(1.0, st.throttle + dt * (0.32 + 0.5 * st.throttle))
            if st.gear == 0 && now - lastPDing >= 0.46 {
                lastPDing = now
                sound.pDing()
            }
        } else {
            st.throttle = max(0.0, st.throttle - dt * 3.5)
        }
        let t = st.throttle
        guard t > 0.005 || st.thrHold || st.thrActive || st.cruise else { return }
        let cruiseV = st.cruise ? st.cruiseSpeed : 0
        let cruiseP = st.cruise ? st.cruisePower : 0
        let limit = speedLimit() > 0 ? Double(speedLimit()) : 1e9
        let gearMax = min(GEAR_MAX[min(max(st.gear, 0), 6)], limit)
        let targetSpeed: Double
        if st.gear == 0 { targetSpeed = 0 }
        else if st.thrHold { targetSpeed = max(min(cruiseV, limit), gearMax * t) }
        else { targetSpeed = min(cruiseV, limit) }
        let rg = regen()
        let targetPower: Double
        if st.gear == 0 { targetPower = 0 }
        else if st.thrHold { targetPower = max(cruiseP, t * 6000) }
        else if st.cruise { targetPower = cruiseP }
        else if st.speedF > 5 { targetPower = -Double(rg) * 250 }
        else { targetPower = 0 }
        let ks = 1 - exp(-dt * (st.thrHold ? 1.05 : (st.cruise ? 1.8 : [1.2, 1.9, 2.6, 3.8][rg])))
        let kp = 1 - exp(-dt * (st.thrHold ? 1.5 : (st.cruise ? 2.2 : 3.6)))
        st.speedF += (targetSpeed - st.speedF) * ks
        st.powerF += (targetPower - st.powerF) * kp
        if st.cruise && !st.thrHold {
            if abs(st.speedF - cruiseV) < 0.3 { st.speedF = cruiseV }
            if abs(st.powerF - cruiseP) < 15 { st.powerF = cruiseP }
        }
        if !st.cruise && !st.thrHold && st.speedF < 0.5 { st.speedF = 0 }
        if !st.cruise && !st.thrHold && st.speedF <= 5 && abs(st.powerF) < 25 { st.powerF = 0 }
        st.speed = st.speedF.rounded()
        st.power = (st.powerF / 50).rounded() * 50
        if !st.cruise && !st.thrHold && t == 0 && st.speedF == 0 && st.powerF == 0 {
            st.speed = 0; st.power = 0; st.thrActive = false
        }
    }

    private func speedLimit() -> Int {
        (state?.setVals.first ?? 0) == 1 ? 25 : 0
    }

    private func regen() -> Int {
        let v = (state?.setVals.count ?? 0) > 1 ? state!.setVals[1] : 1
        return [0, 1, 1, 2][min(max(v, 0), 3)]
    }

    // MARK: 车辆状态操作（车把 / 滑杆 / 更多功能，逻辑同安卓 Core）

    func setGear(_ i: Int) {
        guard let st = state else { return }
        st.gear = min(max(i, 0), 6)
        if st.cruise {
            let mx = GEAR_MAX[st.gear]
            if mx == 0 {
                st.cruise = false; st.thrActive = true
                toast("P挡 · 定速巡航已取消")
            } else if st.cruiseSpeed > mx {
                st.cruiseSpeed = mx
                st.cruisePower = min(st.cruisePower, 400 + mx * 35)
                toast("巡航速度已限至 \(Int(mx)) km/h")
            }
        }
        syncUi(force: true)
    }

    func setSpeed(_ v: Double) {
        guard let st = state else { return }
        stopAuto(silent: true)
        st.speed = v; st.speedF = v
        if st.cruise { st.cruiseSpeed = v }
        speedUi = Int(v)
    }

    func setBat(_ v: Double) {
        guard let st = state else { return }
        stopAuto(silent: true)
        st.bat = v
        batUi = Int(v)
    }

    func setPower(_ v: Double) {
        guard let st = state else { return }
        stopAuto(silent: true)
        st.power = v; st.powerF = v
        if st.cruise { st.cruisePower = v }
        powerUi = Int(v)
    }

    func throttleDown() {
        guard let st = state else { return }
        stopAuto(silent: true)
        if !st.powered { toast("已关机 · 长按绿键开机") }
        else if st.gear == 0 { toast("P档 · 先按绿键解除P档") }
        st.speedF = st.speed; st.powerF = st.power
        st.thrHold = true; st.thrActive = true
    }

    func throttleUp() {
        state?.thrHold = false
    }

    private func menuIdx(_ prog: Int) -> Int {
        MENU_PROGS.firstIndex(of: prog) ?? (state?.dock ?? 2)
    }

    func moreAction(_ act: String) {
        guard let st = state else { return }
        stopAuto(silent: true)
        sound.click()
        switch act {
        case "boot": bootAnim()
        case "charge":
            st.chargeStandby = !st.chargeStandby
            st.charge = st.chargeStandby
            toast(st.charge ? "待机充电" : "退出充电")
        case "dock":
            st.dockOn = !st.dockOn
            if st.dockOn { st.modal = -1 }
        default:
            guard let prog = Int(act) else { return }
            st.modal = (st.modal == prog) ? -1 : prog
            st.dockOn = false
            if st.modal == 9 { enterSettings() }
            st.dock = menuIdx(prog)
        }
        syncUi(force: true)
    }

    func bootAnim() {
        guard let st = state else { return }
        st.powered = true
        vm?.boot()
        vmStart = CACurrentMediaTime()   // time 归零重播开机动画
        st.modal = -1; st.chargeStandby = false; st.charge = false
        sound.boot()
        syncUi(force: true)
    }

    func powerOff() {
        guard let st = state else { return }
        st.powered = false; st.cruise = false; st.thrHold = false; st.throttle = 0; st.thrActive = false
        st.speed = 0; st.speedF = 0; st.power = 0; st.powerF = 0; st.gear = 0
        st.modal = -1; st.dockOn = false; st.chargeStandby = false; st.charge = false
        sound.powerOff()
        syncUi(force: true)
        toast("已关机")
    }

    func powerOn() {
        state?.powered = true
        bootAnim()
    }

    // 车把回调（同安卓 HandlebarView.Listener）
    func onWheel(dir: Int) {
        guard let st = state else { return }
        stopAuto(silent: true); sound.detent()
        if st.modal == 9 { settingsWheel(dir); return }
        if st.dockOn {
            st.dock = (st.dock + dir + 6) % 6
        } else if st.modal != -1 {
            let mi = (menuIdx(st.modal) + dir + 6) % 6
            st.dock = mi; st.modal = MENU_PROGS[mi]
            if st.modal == 9 { enterSettings() }
        } else {
            st.dockOn = true
            st.dock = (st.dock + dir + 6) % 6
        }
        syncUi(force: true)
    }

    func onWheelPush(dir: Int) {
        guard let st = state else { return }
        stopAuto(silent: true); sound.detent()
        if st.modal == 9 { settingsPush(dir); return }
        if st.dockOn {
            st.dock = (st.dock + dir + 6) % 6
            toast((dir < 0 ? "◀ " : "") + MENU_NAMES[st.dock] + (dir > 0 ? " ▶" : ""))
        } else if st.modal != -1 {
            let mi = (menuIdx(st.modal) + dir + 6) % 6
            st.dock = mi; st.modal = MENU_PROGS[mi]
            if st.modal == 9 { enterSettings() }
            toast((dir < 0 ? "◀ " : "") + MENU_NAMES[mi] + (dir > 0 ? " ▶" : ""))
        } else {
            st.dockOn = true
            st.dock = (st.dock + dir + 6) % 6
            toast(dir < 0 ? "◀ 打开菜单" : "打开菜单 ▶")
        }
        syncUi(force: true)
    }

    func onWheelPress() {
        guard let st = state else { return }
        stopAuto(silent: true); sound.confirm()
        if st.modal == 9 { settingsPress(); return }
        st.chargeStandby = false; st.charge = false
        if st.dockOn {
            let item = MENU_PROGS[((st.dock % 6) + 6) % 6]
            st.modal = item; st.dockOn = false
            if item == 9 { enterSettings() } else { toast("打开" + MENU_NAMES[menuIdx(item)]) }
        } else if st.modal != -1 {
            st.modal = -1; st.dockOn = true; toast("返回菜单")
        } else {
            st.dockOn = true; toast("打开菜单 · " + MENU_NAMES[min(max(st.dock, 0), 5)])
        }
        syncUi(force: true)
    }

    func onBack() {
        guard let st = state else { return }
        stopAuto(silent: true); sound.back()
        if st.modal == 9 && st.setEdit != 0 {
            st.setEdit = 0; toast("完成编辑"); return
        }
        if st.modal == 9 && st.setFocus != 0 {
            st.setFocus = 0; toast("分类：" + HOST_SET_CATS[min(max(st.setCat, 0), 3)]); return
        }
        st.modal = -1; st.dockOn = false; st.chargeStandby = false; st.charge = false
        toast("返回驾驶舱")
        syncUi(force: true)
    }

    func onTurn(dir: Int) {
        guard let st = state else { return }
        stopAuto(silent: true)
        if dir < 0 {
            sound.toggle(!st.turnL)
            st.turnL = !st.turnL
            if st.turnL { st.turnR = false }
            st.hazard = false
        } else if dir > 0 {
            sound.toggle(!st.turnR)
            st.turnR = !st.turnR
            if st.turnR { st.turnL = false }
            st.hazard = false
        } else {
            sound.click(); st.turnL = false; st.turnR = false
        }
        syncUi(force: true)
    }

    func onHorn(down: Bool) {
        if down { sound.hornStart(); toast("📣 喇叭：嘀——") } else { sound.hornStop() }
    }

    func onCruise() {
        guard let st = state else { return }
        stopAuto(silent: true); sound.click()
        if !st.cruise {
            let v = max(st.speedF, st.speed)
            if st.gear == 0 || v < 5 { toast("速度太低 · 先拧油门再定速"); return }
            st.cruise = true
            st.cruiseSpeed = speedLimit() > 0 ? min(v, Double(speedLimit())) : v
            st.cruisePower = (min(4500.0, 400 + v * 35) / 50).rounded() * 50
            st.thrActive = true
            toast("定速巡航锁定 \(Int(st.cruiseSpeed.rounded())) km/h · 松油保持")
        } else {
            st.cruise = false; st.thrActive = true
            toast(st.thrHold ? "定速巡航已关闭" : "定速巡航已关闭 · 速度回落")
        }
        syncUi(force: true)
    }

    func onCruiseLong() { toast("长按倒车（预览提示）") }

    func onMode(dir: Int) {
        guard let st = state else { return }
        stopAuto(silent: true); sound.detent()
        setGear(st.gear + dir)
    }

    func onLight(mode: Int) {
        guard let st = state else { return }
        stopAuto(silent: true); sound.toggle(true)
        st.light = mode
        st.beam = mode != 2
        toast(["自动感应照明", "照明灯光：开", "照明灯光：关"][min(max(mode, 0), 2)])
        syncUi(force: true)
    }

    func onHazard() {
        guard let st = state else { return }
        stopAuto(silent: true)
        st.hazard = !st.hazard
        if st.hazard { st.turnL = false; st.turnR = false }
        sound.toggle(st.hazard)
        syncUi(force: true)
    }

    func onGreenClick() {
        guard let st = state else { return }
        stopAuto(silent: true)
        if !st.powered {
            toast("已关机 · 长按绿键开机")
        } else if st.gear == 0 {
            sound.detent(); setGear(3); toast("已解除 P 档 · D 档")
        } else {
            toast("双击开坐桶 · 长按关机")
        }
    }

    func onGreenDouble() {
        sound.toggle(true)
        toast("🛵 坐桶已打开")
    }

    func onGreenLong() {
        guard let st = state else { return }
        stopAuto(silent: true)
        if st.powered { powerOff() } else { powerOn() }
    }

    // 固件设置页宿主逻辑
    func enterSettings() {
        guard let st = state else { return }
        st.setCat = 0; st.setRow = 0; st.setFocus = 0; st.setEdit = 0
    }

    private func loadHostVals() -> [Int] {
        let defaults = [0, 1, 1, 1, 1, 2, 0, 1, 1, 3, 0, 0, 1, 1, 0, 1, 2, 0, 1, 0]
        guard let s = prefs.string(forKey: "setVals"), !s.isEmpty else { return defaults }
        var vals = defaults
        for (i, part) in s.split(separator: ",").enumerated() where i < 20 {
            if let v = Int(part) { vals[i] = v }
        }
        return vals
    }

    private func saveHostVals() {
        guard let st = state else { return }
        prefs.set(st.setVals.map { String($0) }.joined(separator: ","), forKey: "setVals")
    }

    private func settingsWheel(_ dir: Int) {
        guard let st = state else { return }
        if st.setFocus == 0 {
            let c = min(max(st.setCat + dir, 0), 3)
            if c != st.setCat {
                st.setCat = c
                if HOST_SET_COUNT[c] > 0 { st.setRow = HOST_SET_FIRST[c] }
            }
            toast(HOST_SET_CATS[st.setCat])
        } else if st.setEdit != 0 {
            stepHostRow(dir)
        } else {
            let lo = HOST_SET_FIRST[st.setCat]
            let hi = lo + HOST_SET_COUNT[st.setCat] - 1
            if HOST_SET_COUNT[st.setCat] > 0 {
                st.setRow = min(max(st.setRow + dir, lo), hi)
            }
        }
    }

    private func settingsPush(_ dir: Int) {
        guard let st = state else { return }
        if st.setFocus == 0 {
            if dir > 0 && HOST_SET_COUNT[st.setCat] > 0 {
                st.setFocus = 1; st.setRow = HOST_SET_FIRST[st.setCat]
            }
        } else if st.setEdit != 0 {
            stepHostRow(dir)
        } else if dir < 0 {
            st.setFocus = 0
        } else {
            stepHostRow(1)
        }
    }

    private func settingsPress() {
        guard let st = state else { return }
        if st.setFocus == 0 {
            if HOST_SET_COUNT[st.setCat] > 0 {
                st.setFocus = 1; st.setRow = HOST_SET_FIRST[st.setCat]
            }
            return
        }
        if st.setRow == 19 {
            st.modal = -1; st.dockOn = false; toast("返回驾驶舱"); return
        }
        if st.setEdit != 0 {
            st.setEdit = 0; toast("完成编辑")
        } else {
            st.setEdit = 1; stepHostRow(0)
        }
    }

    private func stepHostRow(_ dir: Int) {
        guard let st = state, st.setRow >= 0, st.setRow < 20, st.setVals.count > st.setRow else { return }
        let row = st.setRow
        let n = HOST_ROW_NOPTS[row]
        if n <= 1 { return }
        var v = st.setVals[row]
        if dir != 0 { v = ((v + dir) % n + n) % n }
        st.setVals[row] = v
        saveHostVals()
        toast(HOST_ROW_TITLES[row] + "：" + NtmVm.hostRowOpt(row: row, v: v, pkgTitle: vm?.title))
        if row == 6 {
            st.light = v; st.beam = v != 2
            syncUi(force: true)
        }
    }

    // MARK: 一键预览

    func startAuto() {
        guard hasTheme else { toast("先导入主题，再一键预览"); return }
        autoOn = true
        autoSegIdx = -1
        autoStart = Date()
        vm?.boot()
        vmStart = CACurrentMediaTime()
    }

    func stopAuto(silent: Bool) {
        sound.hornStop()
        guard autoOn else { return }
        autoOn = false
        autoSegIdx = -1
        autoBadge = ""
        autoProgress = 0
        if let st = state {
            st.nitro = false; st.hazard = false; st.turnL = false; st.turnR = false
            st.charge = false; st.chargeStandby = false; st.dockOn = false
            st.modal = -1; st.cruise = false
        }
        syncUi(force: true)
        if !silent { toast("已停止自动预览") }
    }

    private func autoTick() {
        guard let st = state, let start = autoStart else { return }
        let elapsed = Date().timeIntervalSince(start)
        let (idx, segElapsed) = Self.segIndex(at: elapsed)
        if idx != autoSegIdx {
            autoSegIdx = idx
            autoBadge = AUTO_SEGS[idx].name + "（\(idx + 1)/\(AUTO_SEGS.count)）"
            if AUTO_SEGS[idx].boot { sound.boot() }
        }
        Self.applyAuto(state: st, elapsed: elapsed)
        _ = segElapsed
        autoProgress = (elapsed.truncatingRemainder(dividingBy: AUTO_TOTAL)) / AUTO_TOTAL
        syncUi(force: false)
    }

    static func segIndex(at elapsed: Double) -> (Int, Double) {
        var el = elapsed.truncatingRemainder(dividingBy: AUTO_TOTAL)
        var idx = 0
        while idx < AUTO_SEGS.count - 1 && el >= AUTO_SEGS[idx].dur {
            el -= AUTO_SEGS[idx].dur
            idx += 1
        }
        return (idx, el)
    }

    /// 把一键预览某一时刻的状态写进 State（主页实时与导出演示共用）
    static func applyAuto(state st: NtmVm.State, elapsed: Double) {
        let (idx, el) = segIndex(at: elapsed)
        let seg = AUTO_SEGS[idx]
        let t = seg.dur > 0 ? el / seg.dur : 0
        let e = t * t * (3 - 2 * t)
        st.powered = true
        st.nitro = seg.nitro
        st.hazard = seg.hazard
        st.turnL = seg.turnL
        st.turnR = seg.turnR
        st.charge = seg.charge
        st.chargeStandby = seg.charge
        st.dockOn = seg.dock
        st.modal = seg.modal
        st.cruise = false
        st.thrHold = false
        st.speed = (seg.from.0 + (seg.to.0 - seg.from.0) * e).rounded()
        st.speedF = st.speed
        st.bat = (seg.from.1 + (seg.to.1 - seg.from.1) * e).rounded()
        st.power = ((seg.from.2 + (seg.to.2 - seg.from.2) * e) / 50).rounded() * 50
        st.powerF = st.power
        if let ga = seg.gearAt {
            var g = ga[0].1
            for (pct, gear) in ga where t * 100 >= Double(pct) { g = gear }
            st.gear = g
        } else if seg.gear >= 0 {
            st.gear = seg.gear
        }
        if seg.dock { st.dock = min(5, Int(t * 6)) }
        if seg.modal >= 0 { st.dock = MENU_PROGS.firstIndex(of: seg.modal) ?? st.dock }
        if seg.modal == 9 {
            let cats = [(0, 1), (1, 9), (3, 14)]
            let ci = min(2, Int(t * 3))
            st.setCat = cats[ci].0; st.setRow = cats[ci].1; st.setFocus = 1; st.setEdit = 0
        }
    }

    // MARK: 连接页日志 / 待刷主题

    func appendConnectLog(_ msg: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let line = "[\(fmt.string(from: Date()))] \(msg)"
        connectLog = connectLog.isEmpty ? line : connectLog + "\n" + line
        // 只保留尾部，避免无限增长
        if connectLog.count > 12000 { connectLog = String(connectLog.suffix(12000)) }
    }

    func clearConnectLog() { connectLog = "" }

    func setPendingFlash(name: String, file: String) {
        pendingFlashName = name
        pendingFlashFile = file
    }

    /// 主页红色「刷入仪表」：刷当前预览主题，不用回商店重找（同安卓 flashCurrentFromHome）。
    /// 已连通跳连接页点红色「刷当前主题」；未连通跳连接页从第1步配对，待刷主题保留。
    func flashCurrentFromHome() {
        guard currentData != nil else { toast("先选择或预览一个主题"); return }
        stopAuto(silent: true)
        sound.click()
        setPendingFlash(name: currentName, file: currentFile)
        page = 2
        if vehicleLinked {
            connectStatus = "主题「\(currentName)」已就绪，点红色「刷当前主题」刷入"
            toast("已连通，点红色「刷当前主题」")
        } else {
            connectStatus = "主题「\(currentName)」已就绪，先连接车辆：从第1步蓝牙配对开始，连通后刷这个主题"
            toast("先连接车辆，再刷主题")
        }
        appendConnectLog("待刷主题「\(currentName)」已载入（主页刷入）")
    }

    // MARK: 崩溃日志（只存本机，设置里查看/清除）

    private var crashFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("crash.txt")
    }

    func appendCrash(tag: String, msg: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(fmt.string(from: Date()))] [\(tag)] \(msg)\n"
        var text = (try? String(contentsOf: crashFileURL, encoding: .utf8)) ?? ""
        text += line
        if text.count > 30000 { text = String(text.suffix(30000)) }
        try? text.write(to: crashFileURL, atomically: true, encoding: .utf8)
    }

    func crashLogText() -> String {
        let text = (try? String(contentsOf: crashFileURL, encoding: .utf8)) ?? ""
        return text.isEmpty ? "(无)" : String(text.suffix(8000))
    }

    func clearCrashLog() {
        try? FileManager.default.removeItem(at: crashFileURL)
    }

    func agreeDisclaimer() {
        prefs.set(true, forKey: "disclaimerV1")
        showDisclaimer = false
        disclaimerFirst = false
    }

    // MARK: 导出演示视频（离线逐帧渲染一键预览全程，H.264 MP4，无声）

    func startExport(fps: Int, width: Int, height: Int) {
        guard let data = currentData else { toast("先选择主题再导出演示"); return }
        guard !exportRunning else { return }
        exportRunning = true
        exportProgress = 0
        exportedURL = nil
        exportCancelFlag = false
        let name = (currentName.isEmpty ? "ntm" : currentName) + "-演示.mp4"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let result = Self.renderExport(data: data, fps: fps, width: width, height: height,
                                           fileName: name,
                                           isCancelled: { self.exportCancelFlag },
                                           progress: { p in
                                               DispatchQueue.main.async { self.exportProgress = p }
                                           })
            DispatchQueue.main.async {
                self.exportRunning = false
                self.exportProgress = -1
                switch result {
                case .success(let url):
                    self.exportedURL = url
                    self.toast("演示视频已导出")
                case .failure(let err):
                    if (err as NSError).code != -999 {
                        self.toast("导出失败：\(err.localizedDescription)")
                        self.appendCrash(tag: "导出", msg: err.localizedDescription)
                    } else {
                        self.toast("已取消导出")
                    }
                }
            }
        }
    }

    func cancelExport() { exportCancelFlag = true }

    private static func renderExport(data: Data, fps: Int, width: Int, height: Int,
                                     fileName: String,
                                     isCancelled: () -> Bool,
                                     progress: (Double) -> Void) -> Result<URL, Error> {
        guard let vm = NtmVm(data: data) else {
            return .failure(NSError(domain: "NTMExport", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: "主题解析失败"]))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                               sourcePixelBufferAttributes: attrs)
            guard writer.canAdd(input) else {
                return .failure(NSError(domain: "NTMExport", code: 2,
                                        userInfo: [NSLocalizedDescriptionKey: "无法创建视频轨道"]))
            }
            writer.add(input)
            guard writer.startWriting() else {
                return .failure(writer.error ?? NSError(domain: "NTMExport", code: 3,
                                                        userInfo: [NSLocalizedDescriptionKey: "无法开始写入"]))
            }
            writer.startSession(atSourceTime: .zero)
            let totalFrames = Int((AUTO_TOTAL * Double(fps)).rounded())
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue
            for frame in 0..<totalFrames {
                if isCancelled() {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    return .failure(NSError(domain: "NTMExport", code: -999,
                                            userInfo: [NSLocalizedDescriptionKey: "已取消"]))
                }
                while !input.isReadyForMoreMediaData {
                    if isCancelled() { break }
                    Thread.sleep(forTimeInterval: 0.005)
                }
                guard let pool = adaptor.pixelBufferPool else { continue }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let buffer = pb else { continue }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let base = CVPixelBufferGetBaseAddress(buffer),
                   let cg = CGContext(data: base, width: width, height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: colorSpace, bitmapInfo: bitmapInfo) {
                    // 原始 CGContext 原点左下，翻转成左上与界面渲染一致
                    cg.translateBy(x: 0, y: CGFloat(height))
                    cg.scaleBy(x: 1, y: -1)
                    let t = Double(frame) / Double(fps)
                    applyAuto(state: vm.state, elapsed: t)
                    ThemeRender.draw(vm: vm, in: cg,
                                     size: CGSize(width: width, height: height), time: t)
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
                adaptor.append(buffer, withPresentationTime: pts)
                if frame % 30 == 0 {
                    progress(Double(frame) / Double(max(totalFrames, 1)))
                }
            }
            input.markAsFinished()
            let sem = DispatchSemaphore(value: 0)
            writer.finishWriting { sem.signal() }
            sem.wait()
            if writer.status == .completed {
                progress(1)
                return .success(url)
            }
            return .failure(writer.error ?? NSError(domain: "NTMExport", code: 4,
                                                    userInfo: [NSLocalizedDescriptionKey: "写入未完成"]))
        } catch {
            return .failure(error)
        }
    }
}
