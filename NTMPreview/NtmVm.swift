import Foundation
import CoreGraphics
import CoreText
import UIKit

/// NTM1 主题虚拟机：安卓 NtmVm.java（网页版 parseNtm + VM 的逐行等价移植）的 Swift 版。
/// 坐标系 854x480，opcode 0-45 全部实现。
///
/// 渲染契约：`render(in:time:)` 假设传入的 CGContext 已变换为
/// “原点左上、y 向下”的坐标系（与安卓 Canvas / UIKit draw(_:) 一致），
/// 调用方负责 scale 到实际画布，例如在 UIView.draw 中：
///     ctx.scaleBy(x: bounds.width / 854, y: bounds.height / 480)
///     vm.render(in: ctx, time: dt)
/// 若是裸 CGContext（原点左下），先 ctx.translateBy(x: 0, y: 480); ctx.scaleBy(x: 1, y: -1)
/// 再 scale。精灵/字形/系统文字内部已做局部翻转，在上述坐标系下正向显示。
///
/// `time` 为自主题载入起的绝对秒数：内部由相邻帧 time 差推导 dt（钳制 [0.001, 0.06]，
/// 同 Java render(Canvas, State, dt)）。首帧 time 较大（如封面传 4.0）时快进模拟到该时刻
/// （跳过开机近黑帧并预热状态 bank）；time 倒退视为归零重播，自动重走开机动画 prog0。
/// 另有 dt 版 render(in:dt:) / render(in:state:dt:) 与 Java 一一对应，勿与 time 版混用。
/// 精灵/字形 alpha mask 懒构建 tinted CGImage，按 RGB 缓存（每 mask 最多 16 色，LRU 淘汰，
/// 与网页版 tinted() / 安卓版一致）。

// MARK: - Java 语义小工具（文件私有）

/// 网页版 clamp(x)：非有限返回 lo。
private func clamp01(_ x: Double) -> Double { clampD(x, 0, 1) }

private func clampD(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
    if !x.isFinite { return lo }
    return x < lo ? lo : (x > hi ? hi : x)
}

/// Java (long) 强转：截断、NaN->0、饱和。
private func castI64(_ x: Double) -> Int64 {
    if x.isNaN { return 0 }
    if x >= 9223372036854775807.0 { return Int64.max }
    if x <= -9223372036854775808.0 { return Int64.min }
    return Int64(x)
}

/// Java Math.round(double)：floor(x+0.5)，NaN->0、饱和（与 Swift rounded() 的半值远离零不同）。
private func jround(_ x: Double) -> Int64 { castI64(floor(x + 0.5)) }

/// Java Math.floorDiv(a, 2)。
private func floorDiv2(_ a: Int) -> Int {
    a >= 0 ? a / 2 : -((-a + 1) / 2)
}

/// argbA(argb, a01)：替换 alpha 通道。
private func argbA(_ argb: UInt32, _ a01: Double) -> UInt32 {
    (UInt32(jround(clamp01(a01) * 255)) << 24) | (argb & 0x00FF_FFFF)
}

// 寄存器编号（网页版 R）
private let rDT = 0, rTime = 1, rSpeed = 2, rPower = 3, rPeak = 4
private let rBat = 5, rRange = 6, rNos = 7, rGear = 8, rReady = 9, rNitro = 10
private let rFtp = 11, rRtp = 12, rAmb = 15, rOdo = 16, rTrip = 17, rAvg = 19
private let rMaxK = 20, rHour = 21, rMin = 22, rBt = 23, rCursor = 29, rPopT = 30
private let rCard = 31, rHill = 32, rBeam = 33, rTurnL = 35, rTurnR = 36
private let rBootAct = 37, rBootT = 38, rHazard = 41, rCharging = 42, rChgFull = 43
private let rChgRem = 45, rBat1 = 46, rBat2 = 47

public final class NtmVm {
    public static let W = 854
    public static let H = 480

    // MARK: - 宿主设置数据（固件 k_set_defs：4 分类 20 行，主题 prog9 只负责绘制）

    public static let hostSetCats = ["车辆控制", "声光与屏幕", "设备信息", "仪表设置"]
    public static let hostSetFirst = [0, 9, 0, 14]
    public static let hostSetCount = [9, 5, 0, 6]
    public static let hostRowKinds = [0, 1, 0, 0, 0, 2, 1, 0, 3, 1, 3, 1, 0, 1, 1, 0, 1, 1, 2, 3]
    public static let hostRowTitles = [
        "新国标 25 码", "能量回收", "边撑感应", "坐垫感应", "TCS 牵引力控制",
        "自动关机", "灯光模式", "ABS 防抱死", "自定义按键", "屏幕亮度",
        "音量调节", "提示音风格", "蓝牙媒体", "提示音量", "主题风格",
        "氮气加速动画", "氮气触发延时", "背景风格", "外部主题管理", "退出设置"]
    public static let hostRowDescs = [
        "最高显示速度锁定 25 km/h", "滑行与刹车回收力度", "放下边撑自动切入 P 档",
        "离座防误拧油门保护", "仅查看，请在九号出行 App 中调整",
        "静止超时自动下电时长", "自动感应或手动控制", "仅查看，请在九号出行 App 中调整",
        "点击切换车把自定义功能", "背光等级与自动调光",
        "短按发送一次音量脉冲", "车辆解锁与转向音效", "手机音频连接状态",
        "仪表系统音效音量", "内置默认界面风格",
        "急加速视觉增强开关", "满足条件后等待时长", "驾驶舱氛围灯带样式",
        "切换内置或 /data 外部主题", "返回主驾驶舱界面"]
    private static let hostRowOptsTable: [[String]?] = [
        ["关闭", "开启"], ["关闭", "弱", "强"], ["关闭", "开启"], ["关闭", "开启"],
        ["关闭", "开启"], ["关闭", "1分钟", "3分钟", "5分钟", "10分钟", "15分钟"],
        ["自动", "常开", "常关"], ["关闭", "开启"],
        ["未设置", "定速巡航", "推车助力", "能量回收", "坐桶开启", "大灯切换", "双闪",
         "倒车", "切换模式", "音乐播放", "静音", "一键锁车"],
        ["自动", "20%", "50%", "80%", "100%"], ["音量 +"],
        ["默认", "科技", "运动", "静音"], ["未连接", "已连接"], ["低", "中", "高"],
        ["运动", "极简"], ["关闭", "开启"],
        ["0.0秒", "0.5秒", "1.0秒", "1.5秒", "2.0秒"], ["呼吸光", "纯黑"],
        nil, ["返回"]]
    public static let hostSetDefaults = [0, 1, 1, 1, 1, 2, 0, 1, 1, 3, 0, 0, 1, 1, 0, 1, 2, 0, 1, 0]

    /// 行选项（row 18 依赖当前主题名）；无效行返回 nil。
    public static func hostRowOpts(row: Int, pkgTitle: String?) -> [String]? {
        if row == 18 {
            return ["内置 MiOS", (pkgTitle != nil && !pkgTitle!.isEmpty) ? pkgTitle! : "当前主题"]
        }
        if row < 0 || row >= 20 || hostRowOptsTable[row] == nil { return nil }
        return hostRowOptsTable[row]
    }

    public static func hostRowNopts(row: Int, pkgTitle: String?) -> Int {
        hostRowOpts(row: row, pkgTitle: pkgTitle)?.count ?? 1
    }

    /// 某行某值的选项文本；越界返回 ""。
    public static func hostRowOpt(row: Int, v: Int, pkgTitle: String?) -> String {
        guard let o = hostRowOpts(row: row, pkgTitle: pkgTitle), v >= 0, v < o.count else { return "" }
        return o[v]
    }

    // MARK: - 工具状态（与 Java State / 网页版 st 对应字段；modal=-1 无弹窗，setFocus/setEdit 为 0/1）

    public final class State {
        public var powered = true
        public var speed: Double = 48
        public var speedF: Double = 48
        public var power: Double = 2450
        public var powerF: Double = 2450
        public var bat: Double = 76
        public var throttle: Double = 0
        public var gear = 3
        public var thrHold = false
        public var thrActive = false
        public var nitro = false
        public var hazard = false
        public var turnL = false
        public var turnR = false
        public var charge = false
        public var chargeStandby = false
        public var dockOn = false
        public var beam = true
        public var cruise = false
        public var dock = 2
        public var modal = -1
        public var light = 0
        public var setCat = 0
        public var setRow = 0
        public var setFocus = 0
        public var setEdit = 0
        public var setVals = NtmVm.hostSetDefaults
        public var cruiseSpeed: Double = 0
        public var cruisePower: Double = 0
        public init() {}
    }

    // MARK: - 工具函数（网页版 crc32 / decodeRLE / readCStr）

    private static let crcTable: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            t[i] = c
        }
        return t
    }()

    /// zrStart/zrEnd >=0 时该区间按 0 计算（头 CRC 跳过自身字段）。
    private static func crc32(_ b: [UInt8], _ s: Int, _ e: Int, _ zrStart: Int, _ zrEnd: Int) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        var i = s
        while i < e {
            let v: UInt32 = (zrStart >= 0 && i >= zrStart && i < zrEnd) ? 0 : UInt32(b[i])
            c = crcTable[Int((c ^ v) & 255)] ^ (c >> 8)
            i += 1
        }
        return c ^ 0xFFFF_FFFF
    }

    private static func decodeRLE(_ rle: [UInt8], _ off: Int, _ len: Int, _ expect: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: expect)
        var p = off
        let end = off + len
        var o = 0
        while p < end && o < expect {
            let t = Int(rle[p]); p += 1
            if t < 0x80 {
                o += min(t + 1, expect - o)
            } else if t < 0xC0 {
                let r = min((t & 63) + 1, expect - o)
                for i in 0..<r { out[o + i] = 255 }
                o += r
            } else {
                let r = min(min((t & 63) + 1, expect - o), end - p)
                for _ in 0..<r { out[o] = rle[p]; o += 1; p += 1 }
            }
        }
        return out
    }

    private static func readCStr(_ b: [UInt8], _ off: Int, _ max: Int) -> String {
        if off < 0 || off >= b.count { return "" }
        let lim = max > 0 ? min(b.count, off + max) : b.count
        var e = off
        while e < lim && b[e] != 0 { e += 1 }
        return String(decoding: b[off..<e], as: UTF8.self)
    }

    // 小端读取，越界抛错（等价 DataView 抛错 -> load 失败）
    private enum ParseError: Error { case bad(String) }

    private static func u8(_ b: [UInt8], _ o: Int64) throws -> Int {
        if o < 0 || o >= Int64(b.count) { throw ParseError.bad("oob") }
        return Int(b[Int(o)])
    }

    private static func u16(_ b: [UInt8], _ o: Int64) throws -> Int {
        try u8(b, o) | (u8(b, o + 1) << 8)
    }

    private static func i16(_ b: [UInt8], _ o: Int64) throws -> Int {
        Int(Int16(bitPattern: UInt16(try u16(b, o))))
    }

    private static func u32(_ b: [UInt8], _ o: Int64) throws -> UInt32 {
        let b0 = UInt32(try u8(b, o))
        let b1 = UInt32(try u8(b, o + 1)) << 8
        let b2 = UInt32(try u8(b, o + 2)) << 16
        let b3 = UInt32(try u8(b, o + 3)) << 24
        return b0 | b1 | b2 | b3
    }

    private static func f32(_ b: [UInt8], _ o: Int64) throws -> Float {
        Float(bitPattern: try u32(b, o))
    }

    // MARK: - 包结构

    /// alpha mask：alpha 字节懒构建 tinted CGImage（预乘 RGBA），按 RGB 缓存（上限 16，LRU）。
    private final class Mask {
        let w: Int
        let h: Int
        let alpha: [UInt8]
        private var tint: [UInt32: CGImage] = [:]
        private var tintOrder: [UInt32] = [] // 访问序，尾部为最近使用

        init(w: Int, h: Int, alpha: [UInt8]) {
            self.w = w
            self.h = h
            self.alpha = alpha
        }

        func tinted(_ rgb: UInt32) -> CGImage? {
            if let tc = tint[rgb] {
                if let i = tintOrder.firstIndex(of: rgb) {
                    tintOrder.remove(at: i)
                    tintOrder.append(rgb)
                }
                return tc
            }
            let r = Int((rgb >> 16) & 255)
            let g = Int((rgb >> 8) & 255)
            let bl = Int(rgb & 255)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            for i in 0..<(w * h) {
                let a = Int(alpha[i])
                px[i * 4] = UInt8((r * a + 127) / 255)
                px[i * 4 + 1] = UInt8((g * a + 127) / 255)
                px[i * 4 + 2] = UInt8((bl * a + 127) / 255)
                px[i * 4 + 3] = UInt8(a)
            }
            guard let provider = CGDataProvider(data: Data(px) as CFData),
                  let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true,
                                    intent: .defaultIntent) else {
                return nil
            }
            if tint.count >= 16, let eldest = tintOrder.first {
                tint.removeValue(forKey: eldest)
                tintOrder.removeFirst()
            }
            tint[rgb] = img
            tintOrder.append(rgb)
            return img
        }
    }

    private final class Glyph {
        var adv = 0
        var ox = 0
        var oy = 0
        var mask: Mask? // 可为 nil（gw/gh 为 0）
    }

    private final class Font {
        var lineH = 0
        var ascent = 0
        var glyphs: [Int: Glyph] = [:]
    }

    private final class Pkg {
        var abi = 0
        var flags: UInt32 = 0
        var progCountHdr = 0
        var total: UInt32 = 0
        var slug = ""
        var title = ""
        var hdrOk = false
        var payOk = false
        var palette: [UInt32] = [] // ARGB 打包
        var fonts: [Font] = []
        var sprites: [Mask?] = [] // 元素可为 nil（尺寸为 0）
        var progs: [Int: (start: Int, count: Int)] = [:]
        var op: [UInt8] = []
        var A: [UInt8] = []
        var B: [UInt8] = []
        var C: [UInt8] = []
        var F0: [Float] = []
        var F1: [Float] = []
        var U0: [UInt32] = []
        var alpha: [UInt8] = []
        var strs: [UInt8] = []
        private var strCache: [Int: String] = [:]

        func getStr(_ off: Int) -> String {
            if let s = strCache[off] { return s }
            let s = NtmVm.readCStr(strs, off, 0)
            strCache[off] = s
            return s
        }

        func pal(_ i: Int) -> UInt32 {
            (i >= 0 && i < palette.count) ? palette[i] : 0xFFEA_7E14 // [234,126,20,255]
        }
    }

    /// parseNtm 等价移植；失败抛错由 load()/init?(data:) 捕获。
    private static func parseNtm(_ blob: [UInt8]) throws -> Pkg {
        if blob.count < 128 { throw ParseError.bad("文件太小") }
        if try u32(blob, 0) != 0x314D_544E { throw ParseError.bad("魔数不匹配") }
        let pkg = Pkg()
        let hdrSize = try u16(blob, 4)
        pkg.abi = try u16(blob, 6)
        pkg.total = try u32(blob, 8)
        let payCrc = try u32(blob, 12)
        let hdrCrc = try u32(blob, 16)
        pkg.flags = try u32(blob, 24)
        pkg.slug = readCStr(blob, 28, 20)
        pkg.title = readCStr(blob, 48, 32)
        let fontDir = Int64(try u32(blob, 80))
        let fontCount = try u16(blob, 84)
        let spriteCount = try u16(blob, 86)
        let spriteDir = Int64(try u32(blob, 88))
        let alphaOff = try u32(blob, 92)
        let alphaLen = try u32(blob, 96)
        let strOff = try u32(blob, 100)
        let strLen = try u32(blob, 104)
        let palOff = Int64(try u32(blob, 108))
        let palCount = try u16(blob, 112)
        pkg.progCountHdr = try u16(blob, 114)
        let progDir = Int64(try u32(blob, 116))
        let codeOff = Int64(try u32(blob, 120))
        let codeWordsL = Int64(try u32(blob, 124))
        pkg.hdrOk = crc32(blob, 0, min(hdrSize, blob.count), 16, 20) == hdrCrc
        pkg.payOk = crc32(blob, min(hdrSize, blob.count),
                          Int(min(Int64(pkg.total), Int64(blob.count))), -1, -1) == payCrc
        // alpha/strs 用 subarray 语义：越界截断
        pkg.alpha = slice(blob, Int64(alphaOff), Int64(alphaLen))
        pkg.strs = slice(blob, Int64(strOff), Int64(strLen))
        pkg.palette = [UInt32](repeating: 0, count: palCount)
        for i in 0..<palCount {
            let v = try u32(blob, palOff + Int64(i) * 4)
            pkg.palette[i] = (v & 0xFF00_0000) | ((v & 255) << 16)
                | (((v >> 8) & 255) << 8) | ((v >> 16) & 255)
        }
        pkg.fonts = []
        pkg.fonts.reserveCapacity(fontCount)
        for i in 0..<fontCount {
            let o = fontDir + Int64(i) * 16
            let f = Font()
            f.lineH = try u16(blob, o + 2)
            f.ascent = try i16(blob, o + 4)
            let gcnt = try u16(blob, o + 6)
            let gtbl = Int64(try u32(blob, o + 8))
            let ff = try u32(blob, o + 12)
            for j in 0..<gcnt {
                let go = gtbl + Int64(j) * 20
                let cp = Int(try u32(blob, go))
                let g = Glyph()
                g.adv = try i16(blob, go + 4)
                g.ox = try i16(blob, go + 6)
                g.oy = try i16(blob, go + 8)
                let gw = try u16(blob, go + 10)
                let gh = try u16(blob, go + 12)
                let pad = try u16(blob, go + 14)
                let ao = Int64(try u32(blob, go + 16))
                if gw > 0 && gh > 0 {
                    g.mask = try makeMask(pkg.alpha, gw, gh, ao, Int64(pad), (ff & 2) != 0)
                }
                f.glyphs[cp] = g
            }
            pkg.fonts.append(f)
        }
        pkg.sprites = [Mask?](repeating: nil, count: spriteCount)
        for i in 0..<spriteCount {
            let o = spriteDir + Int64(i) * 16
            let sw = try u16(blob, o)
            let sh = try u16(blob, o + 2)
            let fmt = try u8(blob, o + 4)
            let doff = Int64(try u32(blob, o + 8))
            let dlen = Int64(try u32(blob, o + 12))
            if sw > 0 && sh > 0 {
                pkg.sprites[i] = try makeMask(pkg.alpha, sw, sh, doff, dlen, fmt == 2)
            }
        }
        for i in 0..<pkg.progCountHdr {
            let o = progDir + Int64(i) * 8
            pkg.progs[try u16(blob, o)] = (start: try u16(blob, o + 2), count: try u16(blob, o + 4))
        }
        if codeWordsL > Int64(Int.max) / 16 || codeOff + codeWordsL * 16 > Int64(blob.count) {
            throw ParseError.bad("code 越界")
        }
        let codeWords = Int(codeWordsL)
        pkg.op = [UInt8](repeating: 0, count: codeWords)
        pkg.A = [UInt8](repeating: 0, count: codeWords)
        pkg.B = [UInt8](repeating: 0, count: codeWords)
        pkg.C = [UInt8](repeating: 0, count: codeWords)
        pkg.F0 = [Float](repeating: 0, count: codeWords)
        pkg.F1 = [Float](repeating: 0, count: codeWords)
        pkg.U0 = [UInt32](repeating: 0, count: codeWords)
        for i in 0..<codeWords {
            let o = codeOff + Int64(i) * 16
            pkg.op[i] = UInt8(try u8(blob, o))
            pkg.A[i] = UInt8(try u8(blob, o + 1))
            pkg.B[i] = UInt8(try u8(blob, o + 2))
            pkg.C[i] = UInt8(try u8(blob, o + 3))
            pkg.F0[i] = try f32(blob, o + 4)
            pkg.F1[i] = try f32(blob, o + 8)
            pkg.U0[i] = try u32(blob, o + 12)
        }
        return pkg
    }

    private static func slice(_ b: [UInt8], _ off: Int64, _ len: Int64) -> [UInt8] {
        if off >= Int64(b.count) { return [] }
        let s = Int(max(0, off))
        let e = Int(min(Int64(b.count), off + len))
        return Array(b[s..<max(s, e)])
    }

    /// 从 alpha 区取 w*h mask；RLE 时源长为 srcLen，否则 w*h；源不足补 0（subarray 截断语义）。
    private static func makeMask(_ alpha: [UInt8], _ w: Int, _ h: Int,
                                 _ off: Int64, _ srcLen: Int64, _ rle: Bool) throws -> Mask {
        if Int64(w) * Int64(h) > 8_000_000 { throw ParseError.bad("mask 过大") }
        let expect = w * h
        let raw: [UInt8]
        if rle {
            let s = Int(min(max(0, off), Int64(alpha.count)))
            let len = Int(min(srcLen, Int64(alpha.count - s)))
            raw = decodeRLE(alpha, s, max(0, len), expect)
        } else {
            var buf = [UInt8](repeating: 0, count: expect)
            let s = Int(min(max(0, off), Int64(alpha.count)))
            let len = min(expect, alpha.count - s)
            if len > 0 { buf.replaceSubrange(0..<len, with: alpha[s..<(s + len)]) }
            raw = buf
        }
        return Mask(w: w, h: h, alpha: raw)
    }

    // MARK: - VM 状态

    /// 状态 bank（引用语义，对应 Java double[32]；exec 按 pid 选 bank）。
    private final class Bank {
        var v = [Double](repeating: 0, count: 32)
    }

    private var pkg: Pkg?
    /// 当前工具状态，render(in:time:) 使用它；调用方可直接改字段。
    public var state = State()
    private var reg = [Double](repeating: 0, count: 64)
    private let stateBank = Bank()
    private let chargeState = Bank()
    private let popupState = Bank()
    private var arg = [Double](repeating: 0, count: 8)
    private var bootActive = 0
    private var prevModal = -1
    private var bootTime: Double = 0
    private var timeS: Double = 0
    private var ofsX: Double = 0
    private var ofsY: Double = 0
    private var alphaMul: Double = 1
    // NR_CARD_ANIM 弹窗开合进度（固件约 0.11s 0->1；普通驾驶舱帧恒 0）
    private var cardAnim: Double = 0
    private var curSt: State?
    private var ctx: CGContext!
    // 实时主题帧率监测：只计数不改渲染。默认开启，loadPix/loadInstr 为最近一帧的计数
    // （每帧渲染开始时清零）；endLoadCount() 可关，beginLoadCount() 重开并清零。
    public var loadCounting = true
    public var loadPix: Double = 0
    public var loadInstr: Double = 0
    private var lastRenderTime: Double?

    public func beginLoadCount() { loadPix = 0; loadInstr = 0; loadCounting = true }
    public func endLoadCount() { loadCounting = false }

    private func addPix(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        if !loadCounting { return }
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(Double(NtmVm.W), x + w), y1 = min(Double(NtmVm.H), y + h)
        if x1 > x0 && y1 > y0 { loadPix += (x1 - x0) * (y1 - y0) }
    }

    // 宿主设置动画（网页版 st.setAnim，populate 中平滑推进）
    private var animFocus: Double = 0
    private var animNav: Double = 0
    private var animRow: Double = 0
    private var animSeg: Double = 0
    private var animScroll: Double = 0
    private var animPage: Double = 1
    private var animTog = [Double](repeating: 0, count: 20)
    private var animTogInit = false
    // 路径构建点（opcode 41）
    private struct Pt { var x: Float; var y: Float }
    private var pathPts: [Pt] = []
    // 复用缓存，避免每帧分配
    private var colorCache: [UInt32: CGColor] = [:]
    private var fontCache: [String: UIFont] = [:]

    public init() {}

    /// 解析并载入主题；失败返回 nil。
    public init?(data: Data) {
        guard let p = try? NtmVm.parseNtm([UInt8](data)) else { return nil }
        pkg = p
        bootActive = p.progs[0] != nil ? 1 : 0
    }

    private func reset() {
        reg = [Double](repeating: 0, count: 64)
        stateBank.v = [Double](repeating: 0, count: 32)
        chargeState.v = [Double](repeating: 0, count: 32)
        popupState.v = [Double](repeating: 0, count: 32)
        arg = [Double](repeating: 0, count: 8)
        bootActive = 0
        bootTime = 0
        timeS = 0
        cardAnim = 0
        prevModal = -1
        lastRenderTime = nil
    }

    /// 解析并载入主题；失败返回 false 且保留旧主题（网页版 parse 抛错不换包）。
    @discardableResult
    public func load(data: Data) -> Bool {
        guard let p = try? NtmVm.parseNtm([UInt8](data)) else { return false }
        pkg = p
        reset()
        bootActive = p.progs[0] != nil ? 1 : 0
        return true
    }

    public var title: String { pkg?.title ?? "" }
    public var slug: String { pkg?.slug ?? "" }
    public var hdrOk: Bool { pkg?.hdrOk ?? false }
    public var payOk: Bool { pkg?.payOk ?? false }
    public var progCount: Int { pkg?.progCountHdr ?? 0 }
    public var isLoaded: Bool { pkg != nil }
    public func hasProg(_ id: Int) -> Bool { pkg?.progs[id] != nil }

    /// 跳过开机动画直接进驾驶舱（轮播/详情动态封面用，同网页版 v.bootActive=0；
    /// 小米主题开机帧近黑，不跳过封面看起来就是黑屏）。
    public func skipBoot() { bootActive = 0; bootTime = 0; lastRenderTime = nil }

    /// 如 "123 KB · 3 字库 · 45 精灵 · 16 色"（网页版 mInfo）。
    public var infoText: String {
        guard let pkg = pkg else { return "" }
        return "\(jround(Double(pkg.total) / 1024.0)) KB · \(pkg.fonts.count) 字库 · "
            + "\(pkg.sprites.count) 精灵 · \(pkg.palette.count) 色"
    }

    /// 开机动画 prog0（网页版 bootAnim：清主状态 bank）。
    public func boot() {
        if let pkg = pkg, pkg.progs[0] != nil {
            bootActive = 1
            bootTime = 0
            stateBank.v = [Double](repeating: 0, count: 32)
        }
        lastRenderTime = nil
    }

    /// 静态缩略图 427x240：主画面渲染 36 帧（speed42/power2400/bat86/gear3）后缩放。解析失败返回 nil。
    public static func thumb(data: Data, w: Int = 427, h: Int = 240) -> CGImage? {
        guard let v = NtmVm(data: data) else { return nil }
        v.bootActive = 0
        let st = State()
        st.modal = -1
        st.chargeStandby = false
        st.speed = 42
        st.power = 2400
        st.bat = 86
        st.gear = 3
        st.dockOn = false
        guard let big = makeBitmapContext(W, H) else { return nil }
        big.translateBy(x: 0, y: CGFloat(H))
        big.scaleBy(x: 1, y: -1)
        for _ in 0..<36 { v.render(in: big, state: st, dt: 1.0 / 60) }
        guard let img = big.makeImage() else { return nil }
        if w == W && h == H { return img }
        let sw = max(1, w), sh = max(1, h)
        guard let small = makeBitmapContext(sw, sh) else { return nil }
        small.interpolationQuality = .high
        small.draw(img, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        return small.makeImage()
    }

    public func renderThumb(data: Data, w: Int, h: Int) -> CGImage? {
        NtmVm.thumb(data: data, w: w, h: h)
    }

    private static func makeBitmapContext(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // MARK: - 基础绘制

    private func cgColor(_ argb: UInt32) -> CGColor {
        if let c = colorCache[argb] { return c }
        let c = CGColor(srgbRed: CGFloat((argb >> 16) & 255) / 255,
                        green: CGFloat((argb >> 8) & 255) / 255,
                        blue: CGFloat(argb & 255) / 255,
                        alpha: CGFloat(argb >> 24) / 255)
        if colorCache.count > 8192 { colorCache.removeAll() }
        colorCache[argb] = c
        return c
    }

    private func fillPath(_ path: CGPath, _ argb: UInt32) {
        ctx.setFillColor(cgColor(argb))
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func strokePath(_ path: CGPath, _ argb: UInt32, _ lw: Double,
                            _ cap: CGLineCap = .butt, _ join: CGLineJoin = .miter) {
        ctx.setStrokeColor(cgColor(argb))
        ctx.setLineWidth(CGFloat(lw))
        ctx.setLineCap(cap)
        ctx.setLineJoin(join)
        ctx.addPath(path)
        ctx.strokePath()
    }

    /// Android clipRect(left,top,right,bottom) 等价；空/负尺寸裁剪为空。
    private func clipRect(_ l: Double, _ t: Double, _ r: Double, _ b: Double) {
        if r <= l || b <= t {
            ctx.clip(to: .zero)
        } else {
            ctx.clip(to: CGRect(x: l, y: t, width: r - l, height: b - t))
        }
    }

    private func fillRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ argb: UInt32) {
        addPix(x, y, w, h)
        if w <= 0 || h <= 0 { return }
        ctx.setFillColor(cgColor(argb))
        ctx.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    private func strokeRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double,
                            _ argb: UInt32, _ lw: Double) {
        if w < 0 || h < 0 { return }
        ctx.setStrokeColor(cgColor(argb))
        ctx.setLineWidth(CGFloat(lw))
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.miter)
        ctx.stroke(CGRect(x: x, y: y, width: w, height: h))
    }

    private func fillCircle(_ cx: Double, _ cy: Double, _ r: Double, _ argb: UInt32) {
        ctx.setFillColor(cgColor(argb))
        ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    private func drawLinearGradient(colors: [UInt32], locations: [CGFloat]? = nil,
                                    start: CGPoint, end: CGPoint, clip: CGRect) {
        guard clip.width > 0, clip.height > 0 else { return }
        let gr: CGGradient?
        if let locations = locations {
            gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: colors.map { cgColor($0) } as CFArray,
                            locations: locations)
        } else {
            gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: colors.map { cgColor($0) } as CFArray,
                            locations: nil)
        }
        guard let gr = gr else { return }
        ctx.saveGState()
        ctx.clip(to: clip)
        ctx.drawLinearGradient(gr, start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    private func drawRadialGradient(color0: UInt32, color1: UInt32,
                                    center: CGPoint, radius: Double, clip: CGRect) {
        guard clip.width > 0, clip.height > 0, radius > 0,
              let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [cgColor(color0), cgColor(color1)] as CFArray,
                                  locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: clip)
        ctx.drawRadialGradient(gr, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: CGFloat(radius),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// blit(mask,x,y,col[,w,h])：alpha = col.a/255 * alphaMul，坐标取整。
    private func blit(_ mask: Mask?, _ x: Double, _ y: Double, _ col: UInt32,
                      _ w: Double = -1, _ h: Double = -1) {
        guard let mask = mask else { return }
        let ca = col >> 24
        if ca <= 1 { return }
        let a = (Double(ca) / 255.0) * alphaMul
        if a <= 0.004 { return }
        let img = mask.tinted(col & 0x00FF_FFFF)
        let dx = Double(jround(x)), dy = Double(jround(y))
        addPix(dx, dy, w >= 0 ? w : Double(mask.w), w >= 0 ? h : Double(mask.h))
        let dw = w >= 0 ? w : Double(mask.w)
        let dh = w >= 0 ? h : Double(mask.h)
        if w >= 0 && (w <= 0 || h <= 0) { return }
        guard let img = img else { return }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(clamp01(a)))
        ctx.interpolationQuality = .medium
        // y 向下坐标系里局部翻转，使图像正向
        ctx.translateBy(x: CGFloat(dx), y: CGFloat(dy + dh))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: dw, height: dh))
        ctx.restoreGState()
    }

    private func measure(_ fi: Int, _ s: String) -> Int {
        guard let pkg = pkg, fi >= 0, fi < pkg.fonts.count else { return 0 }
        let f = pkg.fonts[fi]
        var w = 0
        for scalar in s.unicodeScalars {
            if let g = f.glyphs[Int(scalar.value)] { w += g.adv }
        }
        return w
    }

    /// text(fi,x,y,col,align,s)：align 0 左 1 中 2 右，y 为行高中线。
    private func text(_ fi: Int, _ x: Double, _ y: Double, _ col: UInt32, _ align: Int, _ s: String) {
        guard let pkg = pkg, fi >= 0, fi < pkg.fonts.count, !s.isEmpty else { return }
        let f = pkg.fonts[fi]
        var cx = Int(clamping: jround(x + ofsX))
        let baseY = Int(clamping: jround(y + ofsY)) - f.lineH / 2 + f.ascent
        let tw = measure(fi, s)
        if align == 1 { cx -= floorDiv2(tw) }
        else if align == 2 { cx -= tw }
        for scalar in s.unicodeScalars {
            guard let g = f.glyphs[Int(scalar.value)] else {
                cx += f.lineH / 3
                continue
            }
            if let m = g.mask { blit(m, Double(cx + g.ox), Double(baseY + g.oy), col) }
            cx += g.adv
        }
    }

    private static func pad2(_ v: Int64) -> String {
        let s = String(v)
        return s.count >= 2 ? s : "0" + s
    }

    private func fmtVal(_ fmt: Int, _ v: Double) -> String {
        let loc = Locale(identifier: "en_US_POSIX")
        switch fmt {
        case 1: return String(format: "%.1f", locale: loc, v)
        case 2: return "\(jround(v))%"
        case 3: return String(format: "%.1f%%", locale: loc, v)
        case 4:
            let hh = castI64(floor(v / 60)) % 24
            let mm = castI64(floor(v)) % 60
            return NtmVm.pad2(hh) + ":" + NtmVm.pad2(mm)
        case 5:
            let s = max(0, castI64(floor(v)))
            return NtmVm.pad2(s / 60) + ":" + NtmVm.pad2(s % 60)
        case 6: return "\(max(0, jround(v))) km"
        case 7: return (v >= 0 ? "+" : "") + String(format: "%.1f", locale: loc, v)
        case 8: return NtmVm.pad2(max(0, jround(v)))
        case 9: return "\(jround(v)) km"
        case 10, 15, 18:
            return String(format: "%.1f", locale: loc, v / 1000) + (fmt == 18 ? "" : " kW")
        case 11: return String(format: "%.1f bar", locale: loc, v)
        case 12: return "\(jround(v))°C"
        case 13: return String(format: "%.1f km", locale: loc, v)
        case 14: return "\(jround(v)) km/h"
        case 20: return String(format: "%.1f%%", locale: loc, v)
        case 21: return String(format: "%.2f", locale: loc, v)
        default: return String(jround(v))
        }
    }

    private func setValsOf(_ st: State?) -> [Int] {
        if let st = st, st.setVals.count >= 20 { return st.setVals }
        return NtmVm.hostSetDefaults
    }

    /// dynText(src,idx,sub)：宿主动态文本。工具旧设置无对应 State 字段处取默认值
    /// （tireWarn 开；蓝牙/音量由 setVals[12]/[13] 同步，与网页版 syncHostRowToTool 一致）。
    private func dynText(_ src: Int, _ idx: Int, _ sub: Int) -> String {
        let st = curSt
        let vals = setValsOf(st)
        switch src {
        case 0: return "60%的日常 · 街区混音"
        case 1: return "Random Play · 磁带电台"
        case 2: return "深南大道"
        case 3: return "在光影交错的街头穿行"
        case 4: return "午夜的风拂过仪表盘"
        case 5: return "右转进入"
        case 6: return "350 m"
        case 7: return "4.2 km"
        case 8: return "12 分钟"
        case 9: return sub == 1 ? "SUNNY" : "晴"
        case 10: return "胎压提醒"
        case 11: return "前轮胎压 2.3 bar 正常"
        case 12: return "138****8888 来电"
        case 13: return "系统提示"
        case 14: return "主题同步完成"
        case 15: return "系统提示"
        case 16: return "主题同步完成"
        case 20:
            let c = idx < 0 ? (st?.setCat ?? 0) : idx
            return (c >= 0 && c < NtmVm.hostSetCats.count) ? NtmVm.hostSetCats[c] : ""
        case 21, 22, 23, 24:
            let row = idx < 0 ? (st?.setRow ?? 0) : idx
            if row < 0 || row >= 20 { return "" }
            let opts = NtmVm.hostRowOpts(row: row, pkgTitle: pkg?.title)
            if src == 21 { return NtmVm.hostRowTitles[row] }
            if src == 22 { return NtmVm.hostRowDescs[row] }
            if src == 24 {
                if let opts = opts, sub >= 0, sub < opts.count { return opts[sub] }
                return ""
            }
            let v = vals[row]
            if NtmVm.hostRowKinds[row] == 0 && sub == 1 { return v != 0 ? "ON" : "OFF" }
            if let opts = opts, v >= 0, v < opts.count { return opts[v] }
            return String(v)
        case 25: return "DEMO-NTM-161"
        case 26: return "MiOS 1.6.1"
        case 27: return "待机 / 未投屏"
        case 28:
            return sub == 2 ? "结论: 推流全速"
                : (sub == 1 ? "总帧 0  丢包 0" : "请在手机九号出行 App 启动导航投屏")
        case 29:
            if sub == 1 {
                return "TCS " + (vals[4] != 0 ? "开启" : "关闭")
                    + "  ABS " + (vals[7] != 0 ? "开启" : "关闭")
            }
            if sub == 2 { return "60 FPS (5+2ms)" }
            return "零内存加速已启用"
        default: return ""
        }
    }

    /// extReg(id,st)：EXT 宿主寄存器。
    private func extReg(_ id: Int, _ st: State) -> Double {
        let vals = setValsOf(st)
        let cat = min(3, max(0, st.setCat))
        let first = NtmVm.hostSetFirst[cat]
        let cnt = NtmVm.hostSetCount[cat]
        let rowInCat = cnt > 0 ? max(0, st.setRow - first) : 0
        if id >= 200 && id < 280 {
            let base = (id - 200) / 20
            let row = (id - 200) % 20
            if base == 0 { return Double(NtmVm.hostRowKinds[row]) }
            if base == 1 { return Double(vals[row]) }
            if base == 2 { return Double(NtmVm.hostRowNopts(row: row, pkgTitle: pkg?.title)) }
            return NtmVm.hostRowKinds[row] == 0 ? animTog[row] : 0
        }
        switch id {
        case 100: return 2
        case 101: return 0
        case 102: return Double(0b01001)
        case 103: return 0
        case 104: return 2
        case 120: return 1
        case 121: return 0
        case 122: return 1
        case 123: return 6
        case 124: return 350
        case 125: return 4200
        case 126: return 720
        case 127: return 12
        case 128: return 0
        case 129: return 1
        case 136: // volume：setVals[13] 同步 [30,65,100]
            let vols = [30, 65, 100]
            let v = vals[13]
            return (v >= 0 && v < 3) ? Double(vols[v]) : 90
        case 137: return 0 // volSeq（State 无此字段）
        case 138: return 0 // volDir
        case 139: return 0
        case 140: return Double(cat)
        case 141: return Double(st.setRow)
        case 142: return Double(rowInCat)
        case 143: return st.setFocus != 0 ? 1 : 0
        case 144: return (st.setFocus != 0 && st.setEdit != 0) ? 1 : 0
        case 145: return Double(first)
        case 146: return Double(cnt)
        case 147: return animScroll
        case 148:
            let maxSc = Double(cnt * 64 - 8 - 358 + 14)
            return maxSc > 1 ? clamp01(animScroll / maxSc) : 0
        case 149: return animFocus
        case 150: return animNav
        case 151: return animRow
        case 152: return animSeg
        case 153: return animPage
        case 154: return Double(vals[18])
        case 155: return 2
        case 160: return 1
        case 161: return 60
        case 162: return 5
        case 163: return 2
        case 164: return Double(vals[4])
        case 165: return Double(vals[7])
        case 180: return st.light == 0 ? 4 : (st.beam ? 1 : 0)
        case 181: return st.beam ? 1 : 0
        case 182: return st.cruise ? 1 : 0
        case 183: return vals[7] != 0 ? 1 : 0
        case 184, 185, 186, 187, 188: return 0
        case 189: return vals[7] != 0 ? 1 : 2
        case 190, 191:
            let mv = max(44000, min(74000,
                jround((48.2 + 0.128 * st.bat - 0.00055 * st.power) * 1000)))
            return id == 191 ? Double(mv) : floor((Double(mv) + 5) / 10.0) * 0.01
        case 192, 193:
            var mv: Int64
            if st.charge {
                mv = 13800
            } else if st.gear != 0 {
                mv = 13200 - min(400, max(0, castI64(floor(st.power / 20))))
            } else {
                mv = 12200 + castI64(floor(st.bat)) * 6
            }
            mv = max(11800, min(14200, mv))
            return id == 193 ? Double(mv) : floor((Double(mv) + 5) / 10.0) * 0.01
        case 194: return st.light == 0 ? 1 : 0
        case 195: return vals[12] != 0 ? 1 : 0
        case 196: return 4
        case 197: return 1
        case 198: return 0
        case 199: return Double(st.gear)
        case 287: return 53.5
        case 288: return Double(jround(st.power / 53.5))
        case 289: return st.power
        case 280: return 1
        case 281: return 0
        case 282: return 20
        case 283: return 1
        case 284: return 0
        default:
            if id >= 110 && id < 115 { return Double([0, 2, -1, -1, -1][id - 110]) }
            if id >= 115 && id < 120 { return Double([2, 1, 0, 0, 0][id - 115]) }
            return 0
        }
    }

    /// populate(st,dt)：宿主设置动画推进 + 寄存器填充。
    private func populate(_ st: State, _ dt: Double) {
        curSt = st
        timeS += dt
        let vals = setValsOf(st)
        do {
            let k = min(1, dt * 14)
            let cat = min(3, max(0, st.setCat))
            let cnt = NtmVm.hostSetCount[cat]
            let curInCat = cnt > 0 ? max(0, st.setRow - NtmVm.hostSetFirst[cat]) : 0
            animFocus += ((st.setFocus != 0 ? 1 : 0) - animFocus) * k
            animNav += (Double(cat) - animNav) * k
            animRow += (Double(curInCat) - animRow) * k
            let row = st.setRow
            if row >= 0 && row < 20 && NtmVm.hostRowKinds[row] == 1 {
                animSeg += (Double(vals[row]) - animSeg) * k
            }
            let maxSc = max(0.0, Double(cnt * 64 - 8 - 358 + 14))
            let tgtSc = (cat == 0 || cat == 3) ? clampD(Double(curInCat * 64 - 120), 0, maxSc) : 0
            animScroll += (tgtSc - animScroll) * k
            animPage += (1 - animPage) * k
            if !animTogInit {
                for i in 0..<20 { animTog[i] = Double(vals[i]) }
                animTogInit = true
            }
            for i in 0..<20 { animTog[i] += (Double(vals[i]) - animTog[i]) * k }
        }
        let now = Date()
        let boot = bootActive == 1
        reg[rDT] = dt
        reg[rTime] = timeS
        reg[rSpeed] = boot ? 0 : st.speed
        reg[rPower] = boot ? 0 : st.power
        reg[rPeak] = max(3200, abs(st.power))
        reg[rBat] = st.bat
        reg[rRange] = Double(jround(st.bat * 0.85))
        reg[rNos] = 88
        reg[rGear] = boot ? 0 : Double(st.gear)
        reg[rReady] = (!boot && st.gear != 0) ? 1 : 0
        reg[rNitro] = st.nitro ? 1 : 0
        reg[rFtp] = 2.3
        reg[rRtp] = 2.5
        reg[13] = 28
        reg[14] = 30
        reg[rAmb] = 24
        reg[rOdo] = 12345
        reg[rTrip] = 28.6
        reg[18] = 2145
        reg[rAvg] = 38
        reg[rMaxK] = 92
        reg[rHour] = Double(Calendar.current.component(.hour, from: now))
        reg[rMin] = Double(Calendar.current.component(.minute, from: now))
        reg[rBt] = vals[12] != 0 ? 1 : 0 // settings.bluetooth 与 setVals[12] 同步
        reg[24] = reg[rBt]
        reg[25] = reg[rBt]
        reg[26] = 84
        reg[27] = 214
        reg[28] = 84.0 / 214
        reg[rCursor] = Double(st.dock)
        // 固件语义（平台手册 r30/r31）：NR_MENU_POP_T>0 = 菜单被滚轮唤出（弹窗打开期间为 0）；
        // NR_CARD_ANIM 只在弹窗期间 0->1，普通驾驶舱帧恒 0。
        // 旧写法两者都按 dockOn||modal 置 1：滚轮一开菜单，主题以为弹窗已开而藏起驾驶舱主画面，
        // 又没有弹窗程序叠加 -> 小米/BMW 主题主页滚动整屏黑（只剩底部条）。切勿合并。
        reg[rPopT] = (st.dockOn && st.modal == -1) ? 3 : 0
        if st.modal != -1 { cardAnim = min(1, cardAnim + dt / 0.11) }
        else { cardAnim = 0 }
        reg[rCard] = cardAnim
        reg[rHill] = 232
        reg[rBeam] = st.beam ? 1 : 0
        reg[34] = 4
        reg[rHazard] = st.hazard ? 1 : 0
        // 双闪与主题同步：真车双闪时左右转向信号同时亮，主题箭头跟着闪
        reg[rTurnL] = (st.hazard || st.turnL) ? 1 : 0
        reg[rTurnR] = (st.hazard || st.turnR) ? 1 : 0
        reg[rBootAct] = Double(bootActive)
        reg[rBootT] = bootTime
        reg[39] = Double(st.dock)
        reg[40] = 1
        reg[rCharging] = st.charge ? 1 : 0
        reg[rChgFull] = st.bat >= 100 ? 1 : 0
        reg[44] = timeS
        reg[rChgRem] = st.charge ? 75 : 0
        reg[rBat1] = st.bat
        reg[rBat2] = -1
    }

    /// opColor(palIdx,alphaReg,fAlpha)：含 alphaMul 的最终色。
    private func opColor(_ palIdx: Int, _ alphaReg: Int, _ fAlpha: Double) -> UInt32 {
        guard let pkg = pkg else { return 0xFFEA_7E14 }
        let p = pkg.pal(palIdx)
        var a = Double(p >> 24) / 255.0
        if alphaReg < 64 { a *= clamp01(reg[alphaReg]) }
        else if fAlpha >= 0 { a *= clamp01(fAlpha) }
        a *= alphaMul
        return argbA(p, a)
    }

    private func chamfer(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ ch: Double,
                         _ fillC: UInt32, _ borderC: UInt32, _ lw: Double, _ mode: Int) {
        addPix(x, y, w, h)
        let c = min(ch, min(w * 0.45, h * 0.45))
        let path = CGMutablePath()
        if mode == 1 {
            path.move(to: CGPoint(x: x + c, y: y))
            path.addLine(to: CGPoint(x: x + w, y: y))
            path.addLine(to: CGPoint(x: x + w, y: y + h - c))
            path.addLine(to: CGPoint(x: x + w - c, y: y + h))
            path.addLine(to: CGPoint(x: x, y: y + h))
            path.addLine(to: CGPoint(x: x, y: y + c))
        } else if mode == 2 {
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + w - c, y: y))
            path.addLine(to: CGPoint(x: x + w, y: y + c))
            path.addLine(to: CGPoint(x: x + w, y: y + h))
            path.addLine(to: CGPoint(x: x + c, y: y + h))
            path.addLine(to: CGPoint(x: x, y: y + h - c))
        } else {
            path.move(to: CGPoint(x: x + c, y: y))
            path.addLine(to: CGPoint(x: x + w - c, y: y))
            path.addLine(to: CGPoint(x: x + w, y: y + c))
            path.addLine(to: CGPoint(x: x + w, y: y + h - c))
            path.addLine(to: CGPoint(x: x + w - c, y: y + h))
            path.addLine(to: CGPoint(x: x + c, y: y + h))
            path.addLine(to: CGPoint(x: x, y: y + h - c))
            path.addLine(to: CGPoint(x: x, y: y + c))
        }
        path.closeSubpath()
        if (fillC >> 24) > 0 { fillPath(path, fillC) }
        if lw > 0 && (borderC >> 24) > 0 { strokePath(path, borderC, lw) }
    }

    /// rrect(x,y,w,h,rad,fill,stroke,lw)：fill/stroke 为 ARGB，0 表示不画（alpha 0 亦不画，等价 rgba 透明）。
    private func rrect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rad: Double,
                       _ fill: UInt32, _ stroke: UInt32, _ lw: Double) {
        addPix(x, y, w, h)
        let r = min(max(0, rad), min(w / 2, h / 2))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x + r, y: y))
        path.addLine(to: CGPoint(x: x + w - r, y: y))
        path.addQuadCurve(to: CGPoint(x: x + w, y: y + r), control: CGPoint(x: x + w, y: y))
        path.addLine(to: CGPoint(x: x + w, y: y + h - r))
        path.addQuadCurve(to: CGPoint(x: x + w - r, y: y + h), control: CGPoint(x: x + w, y: y + h))
        path.addLine(to: CGPoint(x: x + r, y: y + h))
        path.addQuadCurve(to: CGPoint(x: x, y: y + h - r), control: CGPoint(x: x, y: y + h))
        path.addLine(to: CGPoint(x: x, y: y + r))
        path.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x, y: y))
        path.closeSubpath()
        if fill != 0 { fillPath(path, fill) }
        if stroke != 0 { strokePath(path, stroke, lw != 0 ? lw : 1.5) }
    }

    private static let hexGridPath: CGPath = {
        let p = CGMutablePath()
        var row = 0
        var gy = 20
        while gy < H + 30 {
            var gx = (row & 1) * 28 - 20
            while gx < W + 40 {
                for k in 0..<6 {
                    let ang = Double.pi / 3 * Double(k) + Double.pi / 6
                    let px = Double(gx) + 24 * cos(ang)
                    let py = Double(gy) + 24 * sin(ang)
                    if k == 0 { p.move(to: CGPoint(x: px, y: py)) }
                    else { p.addLine(to: CGPoint(x: px, y: py)) }
                }
                p.closeSubpath()
                gx += 56
            }
            gy += 48
            row += 1
        }
        return p
    }()

    /// exec(pid,st)：执行一个程序，返回是否正常结束（fuel 未耗尽）。
    @discardableResult
    private func exec(_ pid: Int, _ st: State) -> Bool {
        guard let pkg = pkg, let info = pkg.progs[pid] else { return false }
        ofsX = 0
        ofsY = 0
        alphaMul = 1
        pathPts.removeAll(keepingCapacity: true)
        let bank = pid == 8 ? chargeState : (pid == 10 ? popupState : stateBank)
        var callStk = [Int](repeating: 0, count: 8)
        var callSp = 0
        var clipDepth = 0
        var pc = info.start
        let end = info.start + info.count
        var fuel = 16384
        var aborted = false
        while pc < end {
            let fuelOk = fuel > 0
            fuel -= 1
            if !fuelOk { break }
            if loadCounting { loadInstr += 1 }
            if pc < 0 || pc >= pkg.op.count { break }
            let op = Int(pkg.op[pc])
            let a = Int(pkg.A[pc])
            let b = Int(pkg.B[pc])
            let c = Int(pkg.C[pc])
            let f0 = Double(pkg.F0[pc])
            let f1 = Double(pkg.F1[pc])
            let u0 = pkg.U0[pc]
            var next = pc + 1
            let ra = a & 63, rb = b & 63, rc = c & 63
            let canW = ra >= 48
            switch op {
            case 0: // RET / END
                if callSp > 0 {
                    callSp -= 1
                    next = callStk[callSp]
                } else {
                    while clipDepth > 0 { ctx.restoreGState(); clipDepth -= 1 }
                    return true
                }
            case 1: if canW { reg[ra] = f0 }
            case 2: if canW { reg[ra] = reg[rb] }
            case 3: if canW { reg[ra] = reg[rb] + reg[rc] + f0 }
            case 4: if canW { reg[ra] = reg[rb] - reg[rc] }
            case 5: if canW { reg[ra] = reg[rb] * reg[rc] * (f0 == 0 ? 1 : f0) }
            case 6: if canW { reg[ra] = abs(reg[rc]) < 1e-4 ? f0 : reg[rb] / reg[rc] }
            case 7: if canW { reg[ra] = clampD(reg[rb], f0, f1) }
            case 8:
                if canW {
                    let t = f0 > 0 ? f0 : reg[Int(u0 & 63)]
                    reg[ra] = reg[rb] + (reg[rc] - reg[rb]) * clamp01(t)
                }
            case 9: if canW { reg[ra] = sin(clampD(reg[rb] * f0 + f1, -1e6, 1e6)) }
            case 10: // 平滑趋近（状态 bank）
                let si = a & 31
                let tgt = clampD(reg[rb], -1e6, 1e6)
                var cur = bank.v[si]
                let dt = reg[rDT]
                cur = cur < tgt ? min(tgt, cur + f0 * dt) : max(tgt, cur - f1 * dt)
                bank.v[si] = cur
                if rc >= 48 { reg[rc] = cur }
            case 11: if canW { reg[ra] = bank.v[b & 31] }
            case 12: bank.v[a & 31] = reg[rb] + f0
            case 13: // 条件跳过 u0 条
                let lhs = reg[ra]
                let rhs = b >= 64 ? f0 : reg[rb]
                let cm = c & 7
                let ok: Bool
                if cm == 0 { ok = lhs < rhs }
                else if cm == 1 { ok = lhs > rhs }
                else if cm == 2 { ok = abs(lhs - rhs) < 0.01 }
                else if cm == 3 { ok = abs(lhs - rhs) >= 0.01 }
                else if cm == 4 { ok = lhs <= rhs }
                else { ok = lhs >= rhs }
                if !ok { next = min(end, pc + 1 + Int(u0)) }
            case 14:
                if Int64(u0) < Int64(info.count) { next = info.start + Int(u0) }
            case 15: if a < 7 { arg[a] = f0; arg[a + 1] = f1 }
            case 16: if a < 7 { arg[a] = reg[rb]; arg[a + 1] = reg[rc] }
            case 17: // 全屏填充（不透明 rgb）
                let cc = pkg.pal(a)
                fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000 | (cc & 0x00FF_FFFF))
            case 18: // 横向裁剪带 / 恢复
                if a >= 64 {
                    if clipDepth > 0 { ctx.restoreGState(); clipDepth -= 1 }
                } else {
                    let fv = clamp01(reg[ra])
                    let hh = max(1.5, f1 * 0.5 * fv)
                    ctx.saveGState()
                    let top = max(0, f0 - hh)
                    clipRect(0, top, Double(NtmVm.W), top + min(Double(NtmVm.H), hh * 2))
                    clipDepth += 1
                    let cc = pkg.pal(b)
                    fillRect(128, f0 - hh, 598, 2, cc)
                    fillRect(128, f0 + hh - 2, 598, 2, cc)
                }
            case 19: // 矩形填充 arg[0..3]
                let cc = pkg.pal(a)
                let al = (f0 >= 0 ? clamp01(f0) : (b < 64 ? clamp01(reg[b]) : 1)) * alphaMul
                fillRect(arg[0] + ofsX, arg[1] + ofsY, arg[2], arg[3], argbA(cc, al))
            case 20: // 矩形描边（可圆角）
                let cc = pkg.pal(a)
                let al = clamp01(f1 * alphaMul)
                let x = arg[0] + ofsX, y = arg[1] + ofsY, w = arg[2], h = arg[3]
                let rad = Int(u0 & 255)
                let lw = clampD(f0, 0.5, 16)
                if Double(rad) > 0.5 {
                    rrect(x, y, w, h, Double(rad), 0, argbA(cc, al), lw)
                } else {
                    strokeRect(x, y, w, h, argbA(cc, al), lw)
                }
            case 21: // 切角面板
                let fl = pkg.pal(a), br = pkg.pal(b)
                let fc = argbA(fl, clamp01(f1 * alphaMul))
                chamfer(arg[0] + ofsX, arg[1] + ofsY, arg[2], arg[3],
                        clampD(f0, 0, 64), fc, br, Double(u0 & 15), Int((u0 >> 4) & 3))
            case 22: // 斜纹条带
                let cc = pkg.pal(a)
                let stp = (u0 >= 4 && u0 <= 128) ? Double(u0) : 12
                let x0 = (b != 0 ? arg[0] : 0) + ofsX
                let x1 = (b != 0 ? arg[1] : Double(NtmVm.W)) + ofsX
                let yy = f0 + ofsY
                let hh = clampD(f1, 1, 64)
                let scr = (c > 0 && c < 64) ? reg[c] : 0
                ctx.saveGState()
                clipRect(x0, yy, x1, yy + hh)
                let fillC = argbA(cc, (Double(cc >> 24) / 255.0) * alphaMul)
                let shift = scr.truncatingRemainder(dividingBy: stp)
                let shiftPos = (shift + stp).truncatingRemainder(dividingBy: stp)
                var sx = x0 - stp * 2 - shiftPos
                while sx < x1 + stp * 2 {
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: sx, y: yy + hh))
                    path.addLine(to: CGPoint(x: sx + hh * 0.6, y: yy))
                    path.addLine(to: CGPoint(x: sx + hh * 0.6 + stp * 0.45, y: yy))
                    path.addLine(to: CGPoint(x: sx + stp * 0.45, y: yy + hh))
                    path.closeSubpath()
                    fillPath(path, fillC)
                    sx += stp
                }
                ctx.restoreGState()
            case 23: // 六边形
                let fl = pkg.pal(a), br = pkg.pal(b)
                let cx = arg[0] + ofsX, cy = arg[1] + ofsY
                let rad = clampD(f0, 2, 240)
                let path = CGMutablePath()
                for i in 0..<6 {
                    let ang = Double.pi / 180 * (60 * Double(i) + ((c & 1) != 0 ? 0 : 30))
                    let px = cx + rad * cos(ang)
                    let py = cy + rad * sin(ang)
                    if i == 0 { path.move(to: CGPoint(x: px, y: py)) }
                    else { path.addLine(to: CGPoint(x: px, y: py)) }
                }
                path.closeSubpath()
                fillPath(path, argbA(fl, clamp01(f1)))
                strokePath(path, br, 2)
            case 24: // 蜂窝底纹
                let col = pkg.pal(b)
                let inten = clamp01(f0)
                if inten > 0.01 {
                    strokePath(NtmVm.hexGridPath, argbA(col, inten * 0.16), 1)
                }
            case 25: // 斜置警示带
                let yL = arg[0], yR = arg[1]
                let thick = clampD(arg[2], 4, 96)
                let scroll = arg[3]
                let ang = atan2(yR - yL, Double(NtmVm.W))
                let len = hypot(Double(NtmVm.W), yR - yL)
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(ofsX), y: CGFloat(yL + ofsY))
                ctx.rotate(by: CGFloat(ang))
                clipRect(-40, -thick / 2, len + 40, thick / 2)
                fillRect(-40, -thick / 2, len + 80, thick, pkg.pal(a))
                let fillC = pkg.pal(b)
                let period = thick * 1.4
                let shift = scroll.truncatingRemainder(dividingBy: period)
                let shiftPos = (shift + period).truncatingRemainder(dividingBy: period)
                var sx = -period * 2 - shiftPos
                while sx < len + period * 2 {
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: sx, y: -thick / 2))
                    path.addLine(to: CGPoint(x: sx + period / 2, y: -thick / 2))
                    path.addLine(to: CGPoint(x: sx + period / 2 - thick, y: thick / 2))
                    path.addLine(to: CGPoint(x: sx - thick, y: thick / 2))
                    path.closeSubpath()
                    fillPath(path, fillC)
                    sx += period
                }
                ctx.restoreGState()
            case 26: // 分段条
                let x = arg[0] + ofsX, y = arg[1] + ofsY, w = arg[2], h = arg[3]
                let n = c
                if n > 0 && w > 0 && h > 0 {
                    let ratio = clamp01(reg[ra])
                    let slant = clampD(f0, -32, 32)
                    let onC = pkg.pal(b)
                    let offA = clamp01(f1)
                    let gradC = pkg.pal(Int(u0 & 127))
                    let gap = max(2, min(5, w / (Double(n) * 5)))
                    let sw = (w - gap * Double(n - 1)) / Double(n)
                    for i in 0..<n {
                        let t = n > 1 ? Double(i) / Double(n - 1) : 0
                        let sx = x + Double(i) * (sw + gap)
                        let lit = clamp01(ratio * Double(n) - Double(i))
                        let bc = NtmVm.lerpColor(onC, gradC, t)
                        let path = CGMutablePath()
                        path.move(to: CGPoint(x: sx + slant, y: y))
                        path.addLine(to: CGPoint(x: sx + sw + slant, y: y))
                        path.addLine(to: CGPoint(x: sx + sw, y: y + h))
                        path.addLine(to: CGPoint(x: sx, y: y + h))
                        path.closeSubpath()
                        fillPath(path, argbA(bc, (Double(bc >> 24) / 255.0)
                            * (offA + (1 - offA) * lit) * alphaMul))
                    }
                }
            case 27: // 三位大数字
                let fi = Int((u0 >> 8) & 255)
                let f: Font? = fi < pkg.fonts.count ? pkg.fonts[fi]
                    : (pkg.fonts.count > 0 ? pkg.fonts[0] : nil)
                if let f = f, let g0 = f.glyphs[48] {
                    let scale = clampD(arg[0], 0.1, 3)
                    let v = Int(clampD(Double(jround(reg[ra])), 0, 199))
                    let digs = [v / 100, (v / 10) % 10, v % 10]
                    let act = [v >= 100, v >= 10, true]
                    let adv = Double(g0.adv) * scale
                    let startX = f0 + ofsX - adv * 1.5
                    let baseY = f1 + ofsY - Double(f.lineH) * scale / 2 + Double(f.ascent) * scale
                    for i in 0..<3 {
                        guard let g = f.glyphs[48 + (act[i] ? digs[i] : 0)],
                              let m = g.mask else { continue }
                        blit(m, startX + Double(i) * adv + Double(g.ox) * scale,
                             baseY + Double(g.oy) * scale,
                             pkg.pal(act[i] ? c : b),
                             max(1, Double(m.w) * scale), max(1, Double(m.h) * scale))
                    }
                }
            case 28, 29: // 波形线
                let x = arg[0] + ofsX, y = arg[1] + ofsY, w = arg[2], h = arg[3]
                let path = CGMutablePath()
                for i in 0...40 {
                    let tx = Double(i) / 40.0
                    let py = op == 28
                        ? y + h / 2 + sin(tx * 12 + reg[ra]) * h * 0.35 * clampD(reg[rb], 0, 2)
                        : y + h * (0.85 - sin(tx * 9 + timeS) * 0.3)
                    let px = x + tx * w
                    if i == 0 { path.move(to: CGPoint(x: px, y: py)) }
                    else { path.addLine(to: CGPoint(x: px, y: py)) }
                }
                strokePath(path, pkg.pal(op == 28 ? c : a), 2)
            case 30: // 图标框：精灵居中 + 描边框
                let fx = arg[0] + ofsX, fy = arg[1] + ofsY, fw = arg[2], fh = arg[3]
                if a < pkg.sprites.count, let sp = pkg.sprites[a] {
                    blit(sp, fx + (fw - Double(sp.w)) / 2, fy + (fh - Double(sp.h)) / 2, pkg.pal(c))
                }
                strokeRect(fx, fy, fw, fh, pkg.pal(b), 1.8)
            case 31: // 静态字符串
                text(a, f0, f1, pkg.pal(b), c, pkg.getStr(u0 > 0x7FFF_FFFF ? -1 : Int(u0)))
            case 32: // 数值文本
                let v = reg[Int(u0 & 63)]
                if c == 6 || c == 19 {
                    let iv = max(0, jround(v))
                    let sMain = c == 6 ? "\(iv) km" : String(iv)
                    text(a, f0, f1, pkg.pal(b), 2, sMain)
                    let z = max(0, 8 - String(iv).count)
                    if z > 0 {
                        let mc = pkg.pal(b)
                        let zeros = String(repeating: "0", count: z)
                        text(a, f0 - Double(measure(a, sMain)), f1,
                             argbA(mc, (Double(mc >> 24) / 255.0) * 0.2), 2, zeros)
                    }
                } else {
                    text(a, f0, f1, pkg.pal(b), Int((u0 >> 8) & 3), fmtVal(c, v))
                }
            case 33: // HOST_DYN_TEXT 系统字体
                var idx = -1
                let sub: Int
                if (u0 & 0x40) != 0 {
                    idx = Int(clamping: max(-10000, min(10000, jround(reg[Int(u0 & 63)]))))
                } else if (u0 & 0x80) != 0 {
                    idx = Int(u0 & 63)
                }
                if (u0 & 0x4000) != 0 {
                    sub = Int(clamping: max(-10000, min(10000, jround(reg[Int((u0 >> 8) & 63)]))))
                } else {
                    sub = Int((u0 >> 8) & 63)
                }
                var txt = dynText(a, idx, sub)
                if !txt.isEmpty {
                    let sz = arg[1] > 6 ? Int(clamping: max(1, min(512, jround(arg[1])))) : 16
                    let col = pkg.pal(b)
                    let font = sysFont(weight: 700, size: Double(sz))
                    let maxW = arg[0]
                    if maxW > 12 && measureSysText(txt, font) > maxW {
                        while txt.count > 1 && measureSysText(txt + "...", font) > maxW {
                            txt.removeLast()
                        }
                        txt += "..."
                    }
                    let align: Align = c == 1 ? .center : (c == 2 ? .right : .left)
                    // Java baseY = f1+ofsY - (fm.ascent+fm.descent)/2，fm.ascent 为负
                    let baseY = f1 + ofsY + (Double(font.ascender) + Double(font.descender)) / 2
                    drawSysText(txt, x: f0 + ofsX, baselineY: baseY, font: font,
                                argb: argbA(col, (Double(col >> 24) / 255.0) * alphaMul),
                                align: align)
                }
            case 34: // 精灵（左上角）
                if a < pkg.sprites.count, let sp = pkg.sprites[a] {
                    let cc = pkg.pal(b)
                    let al = c < 64 ? clamp01(reg[rc]) : Double(cc >> 24) / 255.0
                    blit(sp, f0 + ofsX, f1 + ofsY, argbA(cc, al))
                }
            case 35: // 偏移 / 全局 alpha
                ofsX = a < 64 ? reg[a] : f0
                ofsY = b < 64 ? reg[b] : f1
                alphaMul = c < 64 ? clamp01(reg[c]) : 1
            case 36: // 内置图标（a==2 转向箭头）
                if a == 2 {
                    let cx = arg[0] + ofsX, cy = arg[1] + ofsY
                    let sz = arg[2] != 0 ? arg[2] : 36
                    ctx.saveGState()
                    ctx.translateBy(x: CGFloat(cx), y: CGFloat(cy))
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: -sz * 0.18, y: sz * 0.36))
                    path.addLine(to: CGPoint(x: -sz * 0.18, y: -sz * 0.12))
                    path.addLine(to: CGPoint(x: sz * 0.28, y: -sz * 0.12))
                    path.move(to: CGPoint(x: sz * 0.08, y: -sz * 0.32))
                    path.addLine(to: CGPoint(x: sz * 0.28, y: -sz * 0.12))
                    path.addLine(to: CGPoint(x: sz * 0.08, y: sz * 0.08))
                    strokePath(path, pkg.pal(b), max(3, sz * 0.14), .round, .round)
                    ctx.restoreGState()
                }
            case 37: // 矩形裁剪 / 恢复
                if a >= 64 {
                    if clipDepth > 0 { ctx.restoreGState(); clipDepth -= 1 }
                } else if clipDepth < 7 {
                    ctx.saveGState()
                    let cx0 = arg[0] + ofsX, cy0 = arg[1] + ofsY
                    clipRect(cx0, cy0, cx0 + max(0, arg[2]), cy0 + max(0, arg[3]))
                    clipDepth += 1
                }
            case 38: // 线段
                let col = opColor(a, c, f1)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: arg[0] + ofsX, y: arg[1] + ofsY))
                path.addLine(to: CGPoint(x: arg[2] + ofsX, y: arg[3] + ofsY))
                strokePath(path, col, clampD(f0 > 0 ? f0 : arg[4], 0.5, 48), .round)
            case 39: // ARC：b&3==3 实心圆，否则圆弧描边
                let col = opColor(a, c, f1)
                let cx = arg[0] + ofsX, cy = arg[1] + ofsY
                let rad = clampD(arg[2], 0.5, 800)
                if (b & 3) == 3 {
                    ctx.setFillColor(cgColor(col))
                    ctx.fillEllipse(in: CGRect(x: cx - rad, y: cy - rad,
                                               width: rad * 2, height: rad * 2))
                } else {
                    let diff = arg[4] - arg[3]
                    var sweep = diff.truncatingRemainder(dividingBy: 360)
                    if sweep < 0 { sweep += 360 }
                    if sweep == 0 && diff != 0 { sweep = 360 }
                    // y 向下坐标系：角度递增即视觉顺时针，与安卓 drawArc 一致
                    let path = CGMutablePath()
                    path.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(rad),
                                startAngle: CGFloat(arg[3] * Double.pi / 180),
                                endAngle: CGFloat((arg[3] + sweep) * Double.pi / 180),
                                clockwise: false)
                    strokePath(path, col, clampD(f0 > 0 ? f0 : arg[5], 0.5, 48), .round)
                }
            case 40: // 多边形（顶点在 alpha 区 int16 定点）
                let ang = clampD(arg[4], -1e4, 1e4)
                arg[4] = 0
                let voff = Int(u0 & 0xFF_FFFF)
                let vcnt = Int((u0 >> 24) & 255)
                let col = opColor(a, c, f1)
                if vcnt >= 2 && vcnt <= 48 && (col >> 24) > 2
                    && voff + vcnt * 4 <= pkg.alpha.count {
                    let cx = arg[0] + ofsX, cy = arg[1] + ofsY
                    let sx = clampD(arg[2], -64, 64), sy = clampD(arg[3], -64, 64)
                    let ca = cos(ang), sa = sin(ang)
                    let path = CGMutablePath()
                    for i in 0..<vcnt {
                        let o = voff + i * 4
                        let xq = Int(Int16(bitPattern: UInt16(pkg.alpha[o])
                            | (UInt16(pkg.alpha[o + 1]) << 8)))
                        let yq = Int(Int16(bitPattern: UInt16(pkg.alpha[o + 2])
                            | (UInt16(pkg.alpha[o + 3]) << 8)))
                        let vx = Double(xq) * 0.0625 * sx
                        let vy = Double(yq) * 0.0625 * sy
                        let px = cx + vx * ca - vy * sa
                        let py = cy + vx * sa + vy * ca
                        if i == 0 { path.move(to: CGPoint(x: px, y: py)) }
                        else { path.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    let mode = b & 3
                    if mode == 0 {
                        path.closeSubpath()
                        fillPath(path, col)
                    } else {
                        if mode == 1 { path.closeSubpath() }
                        strokePath(path, col, clampD(f0, 0.5, 48),
                                   mode == 3 ? .butt : .round)
                    }
                }
            case 41: // 路径构建/填充/描边
                let px0 = arg[0] + ofsX, py0 = arg[1] + ofsY
                if b == 0 {
                    pathPts.removeAll(keepingCapacity: true)
                    pushPt(px0, py0)
                } else if b == 1 {
                    pushPt(px0, py0)
                } else if b == 2 && !pathPts.isEmpty {
                    let sx = Double(pathPts[pathPts.count - 1].x)
                    let sy = Double(pathPts[pathPts.count - 1].y)
                    let ex = arg[2] + ofsX, ey = arg[3] + ofsY
                    for k in 1...8 {
                        let t = Double(k) / 8.0, u = 1 - t
                        pushPt(u * u * sx + 2 * u * t * px0 + t * t * ex,
                               u * u * sy + 2 * u * t * py0 + t * t * ey)
                    }
                } else if b == 3 && pathPts.count >= 3 {
                    let path = buildPath()
                    path.closeSubpath()
                    fillPath(path, opColor(a, c, f1))
                } else if b == 4 && pathPts.count >= 2 {
                    let path = buildPath()
                    if (u0 & 1) != 0 { path.closeSubpath() }
                    strokePath(path, opColor(a, c, f1), clampD(f0, 0.5, 48))
                }
            case 42: // 精灵（中心/旋转/缩放）
                let sid64: Int64 = (b & 0x80) != 0 ? jround(reg[ra]) : Int64(a)
                if sid64 >= 0 && sid64 < Int64(pkg.sprites.count),
                   let sp = pkg.sprites[Int(sid64)] {
                    let cc = pkg.pal(Int(u0 & 127))
                    let al = c < 64 ? clamp01(reg[rc]) : Double(cc >> 24) / 255.0
                    let cx = arg[0] + ofsX, cy = arg[1] + ofsY, ang = arg[2]
                    let sx = clampD(arg[3] != 0 ? arg[3] : 1, 0.05, 8)
                    var sy = clampD(arg[4] != 0 ? arg[4] : sx, 0.05, 8)
                    if (b & 1) != 0 { sy = sx }
                    ctx.saveGState()
                    ctx.translateBy(x: CGFloat(cx), y: CGFloat(cy))
                    ctx.rotate(by: CGFloat(ang))
                    blit(sp, -Double(sp.w) * sx / 2, -Double(sp.h) * sy / 2,
                         argbA(cc, al), Double(sp.w) * sx, Double(sp.h) * sy)
                    ctx.restoreGState()
                    arg[5] = 0
                    arg[6] = 0
                }
            case 43: // 渐变 / 圆角填充
                let mode = c & 3
                let aEff = (u0 < 64 ? clamp01(reg[Int(u0)])
                            : (f1 >= 0 ? clamp01(f1) : 1)) * alphaMul
                let p0 = pkg.pal(a), p1 = pkg.pal(b)
                let x = arg[0] + ofsX, y = arg[1] + ofsY
                if mode == 0 {
                    let rad = clampD(f0 > 0 ? f0 : arg[2], 1, 600)
                    drawRadialGradient(color0: argbA(p0, (Double(p0 >> 24) / 255.0) * aEff),
                                       color1: argbA(p0, 0),
                                       center: CGPoint(x: x, y: y), radius: rad,
                                       clip: CGRect(x: x - rad, y: y - rad,
                                                    width: rad * 2, height: rad * 2))
                } else if mode == 3 {
                    rrect(x, y, max(0, arg[2]), max(0, arg[3]), clampD(f0, 0, 240),
                          argbA(p0, (Double(p0 >> 24) / 255.0) * aEff), 0, 0)
                } else {
                    let w = max(0, arg[2]), h = max(0, arg[3])
                    let start = CGPoint(x: x, y: y)
                    let end = mode == 1 ? CGPoint(x: x, y: y + h) : CGPoint(x: x + w, y: y)
                    drawLinearGradient(colors: [argbA(p0, (Double(p0 >> 24) / 255.0) * aEff),
                                                argbA(p1, (Double(p1 >> 24) / 255.0) * aEff)],
                                       start: start, end: end,
                                       clip: CGRect(x: x, y: y, width: w, height: h))
                }
            case 44: // 数学 / EXT
                if canW {
                    let vb = reg[rb]
                    let vc = c < 64 ? reg[rc] : f0
                    let sub = Int(u0 & 15)
                    var res: Double = 0
                    if sub == 0 { res = cos(clampD(vb * f0 + f1, -1e6, 1e6)) }
                    else if sub == 1 { res = vb > 0 ? sqrt(vb) : 0 }
                    else if sub == 2 { res = atan2(vb, vc) }
                    else if sub == 3 { res = abs(vb) }
                    else if sub == 4 { res = min(vb, vc) }
                    else if sub == 5 { res = max(vb, vc) }
                    else if sub == 6 {
                        let d = abs(vc)
                        res = d > 1e-4 ? (vb - floor(vb / d) * d) : 0
                    } else if sub == 7 { res = floor(vb) }
                    else if sub == 8 {
                        let hv = sin((clampD(vb, -1e6, 1e6) + f0) * 12.9898 + 78.233) * 43758.5453
                        res = hv - floor(hv)
                    } else if sub == 9 {
                        let u = 1 - clamp01(vb)
                        res = 1 - pow(u * u, 2)
                    } else if sub == 10 {
                        let u = clamp01(vb)
                        res = u * u * (3 - 2 * u)
                    } else if sub == 11 {
                        let id64 = Int64((u0 >> 8) & 0xFFFF) + (b < 64 ? jround(reg[b]) : 0)
                        res = (id64 >= -1000 && id64 <= 100000) ? extReg(Int(id64), st) : 0
                    }
                    reg[ra] = res.isFinite ? res : 0
                }
            case 45: // CALL
                if callSp >= 8 || Int64(u0) >= Int64(info.count) {
                    aborted = true
                    fuel = -1
                } else {
                    callStk[callSp] = next
                    callSp += 1
                    next = info.start + Int(u0)
                }
            default:
                break
            }
            pc = next
            if aborted { break }
        }
        while clipDepth > 0 { ctx.restoreGState(); clipDepth -= 1 }
        return fuel >= 0 && !aborted
    }

    private static func lerpColor(_ c0: UInt32, _ c1: UInt32, _ t: Double) -> UInt32 {
        func ch(_ s0: UInt32, _ s1: UInt32) -> UInt32 {
            UInt32(clamping: jround(Double(s0) + (Double(s1) - Double(s0)) * t)) & 255
        }
        return (ch(c0 >> 24, c1 >> 24) << 24)
            | (ch((c0 >> 16) & 255, (c1 >> 16) & 255) << 16)
            | (ch((c0 >> 8) & 255, (c1 >> 8) & 255) << 8)
            | ch(c0 & 255, c1 & 255)
    }

    private func pushPt(_ x: Double, _ y: Double) {
        pathPts.append(Pt(x: Float(x), y: Float(y)))
    }

    private func buildPath() -> CGMutablePath {
        let path = CGMutablePath()
        for (i, p) in pathPts.enumerated() {
            let pt = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        return path
    }

    // MARK: - 系统字体文本（CoreText）/ 固件原生设置页 / 占位页

    private enum Align { case left, center, right }

    /// weight >=700 bold，>=500 medium，否则 regular（与 Java TF_BOLD/TF_MEDIUM/TF_NORMAL 对应）。
    private func sysFont(weight: Int, size: Double) -> UIFont {
        let key = "\(weight)-\(size)"
        if let f = fontCache[key] { return f }
        let w: UIFont.Weight = weight >= 700 ? .bold : (weight >= 500 ? .medium : .regular)
        let f = UIFont.systemFont(ofSize: CGFloat(size), weight: w)
        fontCache[key] = f
        return f
    }

    private func makeLine(_ s: String, _ font: UIFont, _ argb: UInt32) -> CTLine {
        let attr = NSAttributedString(string: s, attributes: [
            .font: font,
            .foregroundColor: UIColor(cgColor: cgColor(argb)),
        ])
        return CTLineCreateWithAttributedString(attr)
    }

    private func measureSysText(_ s: String, _ font: UIFont) -> Double {
        let line = makeLine(s, font, 0xFF00_0000)
        return Double(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// 在 (x, baselineY) 按 align 绘制一行系统文字（y 向下坐标系，内部局部翻转）。
    private func drawSysText(_ s: String, x: Double, baselineY: Double,
                             font: UIFont, argb: UInt32, align: Align) {
        let line = makeLine(s, font, argb)
        let w = Double(CTLineGetTypographicBounds(line, nil, nil, nil))
        var dx = x
        if align == .center { dx -= w / 2 }
        else if align == .right { dx -= w }
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(dx), y: CGFloat(baselineY))
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func sysText(_ s: String, _ x: Double, _ y: Double, _ weight: Int, _ size: Double,
                         _ argb: UInt32, _ align: Align) {
        drawSysText(s, x: x, baselineY: y, font: sysFont(weight: weight, size: size),
                    argb: argb, align: align)
    }

    private func rrPath(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
               cornerWidth: CGFloat(r), cornerHeight: CGFloat(r), transform: nil)
    }

    private func rrFill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ argb: UInt32) {
        fillPath(rrPath(x, y, w, h, r), argb)
    }

    private func nativeSettingsPage(_ st: State) {
        let vals = setValsOf(st)
        let cat = min(3, max(0, st.setCat))
        ctx.saveGState()
        drawLinearGradient(colors: [0xFF0D_1219, 0xFF0A_0E14, 0xFF0E_141D],
                           locations: [0, 0.55, 1],
                           start: CGPoint(x: 0, y: 0),
                           end: CGPoint(x: NtmVm.W, y: NtmVm.H),
                           clip: CGRect(x: 0, y: 0, width: NtmVm.W, height: NtmVm.H))
        drawRadialGradient(color0: 0x292E_E6A8, color1: 0x002E_E6A8,
                           center: CGPoint(x: 760, y: -40), radius: 420,
                           clip: CGRect(x: 0, y: 0, width: NtmVm.W, height: NtmVm.H))
        // 顶栏
        sysText("设置", 36, 54, 700, 34, 0xFFF2_F6FB, .left)
        let bw = measureSysText("固件原生设置页 · 模拟", sysFont(weight: 500, size: 17)) + 28
        rrFill(128, 24, bw, 34, 17, 0x242E_E6A8)
        strokePath(rrPath(128, 24, bw, 34, 17), 0x8C2E_E6A8, 1.5)
        sysText("固件原生设置页 · 模拟", 142, 47, 600, 17, 0xFF2E_E6A8, .left)
        sysText(pkg != nil ? ("该主题未内置设置页 · " + pkg!.title) : "未导入主题 · 原生页演示",
                818, 47, 400, 17, 0xFF8F_A1B8, .right)
        let line = CGMutablePath()
        line.move(to: CGPoint(x: 36, y: 76))
        line.addLine(to: CGPoint(x: 818, y: 76))
        strokePath(line, 0x1AFF_FFFF, 1)
        // 左侧分类栏
        for i in 0..<NtmVm.hostSetCats.count {
            let y = 100 + Double(i) * 82
            let sel = i == cat
            rrFill(36, y, 188, 66, 16, sel ? 0x292E_E6A8 : 0x0BFF_FFFF)
            if sel {
                strokePath(rrPath(36, y, 188, 66, 16), 0xBF2E_E6A8, 2)
                rrFill(36, y + 14, 5, 38, 2.5, 0xFF2E_E6A8)
            }
            sysText(NtmVm.hostSetCats[i], 62, y + 42, sel ? 700 : 500, 25,
                    sel ? 0xFFFF_FFFF : 0xFFAE_BCCF, .left)
            if sel && st.setFocus == 0 {
                sysText("›", 208, y + 42, 700, 24, 0xFF2E_E6A8, .right)
            }
        }
        sysText(st.setFocus != 0 ? "滚轮选择 · 按下确认" : "滚轮上下切换分类",
                36, 452, 400, 15, 0xFF68_788E, .left)
        // 右侧条目
        let px = 248.0, pw = 570.0, py = 100.0, rowH = 66.0, gap = 10.0
        let vis = 5
        if cat == 2 {
            let rows: [[String]] = [
                ["固件版本", "MiOS 1.6.1"],
                ["设备编号", "DEMO-NTM-161"],
                ["TCS / ABS", "TCS " + (vals[4] != 0 ? "开启" : "关闭")
                    + " · ABS " + (vals[7] != 0 ? "开启" : "关闭")],
                ["投屏状态", "待机 / 未投屏"],
                ["性能", "零内存加速已启用 · 60 FPS"]]
            for i in 0..<rows.count {
                let y = py + Double(i) * (rowH + gap)
                rrFill(px, y, pw, rowH, 16, 0x0BFF_FFFF)
                sysText(rows[i][0], px + 24, y + 42, 600, 24, 0xFFE8_EDF5, .left)
                sysText(rows[i][1], px + pw - 24, y + 42, 500, 21, 0xFF9F_B0C6, .right)
            }
        } else {
            let first = NtmVm.hostSetFirst[cat]
            let cnt = NtmVm.hostSetCount[cat]
            let cur = max(0, st.setRow - first)
            let start = min(max(0, cur - 2), max(0, cnt - vis))
            for vi in 0..<min(vis, cnt) {
                let ri = start + vi
                let row = first + ri
                let y = py + Double(vi) * (rowH + gap)
                let sel = st.setFocus != 0 && row == st.setRow
                let edit = sel && st.setEdit != 0
                rrFill(px, y, pw, rowH, 16, sel ? 0x212E_E6A8 : 0x0BFF_FFFF)
                if sel {
                    strokePath(rrPath(px, y, pw, rowH, 16),
                               edit ? 0xFFFF_B02E : 0xCC2E_E6A8, 2)
                }
                sysText(NtmVm.hostRowTitles[row], px + 24, y + 32, 600, 24,
                        sel ? 0xFFFF_FFFF : 0xFFDB_E4F0, .left)
                sysText(NtmVm.hostRowDescs[row], px + 24, y + 55, 400, 16, 0xFF7E_8FA8, .left)
                let opts = NtmVm.hostRowOpts(row: row, pkgTitle: pkg?.title)
                let v = vals[row]
                let vt: String
                if let opts = opts, v >= 0, v < opts.count { vt = opts[v] } else { vt = String(v) }
                if NtmVm.hostRowKinds[row] == 0 { // 开关
                    let tw = 58.0, th = 32.0
                    let tx = px + pw - 24 - tw, ty = y + 17
                    rrFill(tx, ty, tw, th, 16, v != 0 ? 0xFF2E_E6A8 : 0x29FF_FFFF)
                    fillCircle(tx + (v != 0 ? tw - 16 : 16), ty + 16, 12, 0xFFFF_FFFF)
                    sysText(vt, tx - 14, y + 42, 600, 20,
                            v != 0 ? 0xFF2E_E6A8 : 0xFF8F_A1B8, .right)
                } else {
                    sysText((edit ? "‹ " : "") + vt + " ›", px + pw - 24, y + 42, 700, 23,
                            edit ? 0xFFFF_B02E : 0xFF2E_E6A8, .right)
                    if let opts = opts, opts.count > 1, opts.count <= 6 { // 分段点
                        let n = opts.count
                        let dx = px + pw - 24 - Double(n - 1) * 16
                        for d in 0..<n {
                            fillCircle(dx + Double(d) * 16, y + 56, 3.5,
                                       d == v ? 0xFF2E_E6A8 : 0x38FF_FFFF)
                        }
                    }
                }
            }
            if cnt > vis { // 滚动条
                let th = Double(vis) / Double(cnt) * 370
                let ty = py + (Double(start) / Double(max(1, cnt - vis))) * (370 - th)
                rrFill(px + pw + 8, py, 5, 370, 2.5, 0x1FFF_FFFF)
                rrFill(px + pw + 8, ty, 5, th, 2.5, 0xB32E_E6A8)
            }
        }
        sysText(st.setEdit != 0 ? "滚轮/左右推调值 · 按下完成" : "左推返回 · 返回键回驾驶舱",
                818, 452, 400, 15, 0xFF68_788E, .right)
        ctx.restoreGState()
    }

    /// placeholderPage(pid)：主题没有该页程序时的近似占位页。
    private func placeholderPage(_ pid: Int) {
        let name: String
        switch pid {
        case 3: name = "功率"
        case 4: name = "音乐"
        case 5: name = "行程"
        case 6: name = "消息"
        case 7: name = "导航"
        case 9: name = "设置"
        default: name = "页面"
        }
        ctx.saveGState()
        rrFill(150, 84, 554, 312, 22, 0xF710_151F)
        strokePath(rrPath(150, 84, 554, 312, 22), 0x59FF_FFFF, 2)
        sysText(name + (pid == 9 ? "" : "页"), 427, 150, 700, 40, 0xFFE8_EDF5, .center)
        if pid == 9 {
            sysText("该主题未内置设置页程序（prog9）", 427, 230, 400, 21, 0xFF9F_B0C6, .center)
            sysText("装到仪表上将使用固件原生设置页", 427, 268, 400, 21, 0xFF9F_B0C6, .center)
            sysText("此为工具占位 · 返回键回驾驶舱", 427, 306, 400, 21, 0xFF9F_B0C6, .center)
        } else {
            sysText("该主题未内置此页程序，此为工具近似占位", 427, 245, 400, 21, 0xFF9F_B0C6, .center)
            sysText("返回键回驾驶舱", 427, 285, 400, 21, 0xFF9F_B0C6, .center)
        }
        ctx.restoreGState()
    }

    // MARK: - 渲染入口

    /// render(in:time:)：854x480 坐标系（调用方已变换为原点左上、y 向下并 scale）。
    /// time 为自主题载入起的绝对秒数，使用 self.state。dt 由相邻帧 time 差推导；
    /// 首帧/大跳跃快进模拟（最多模拟 5 秒，超出部分只推进时钟相位），
    /// time 倒退视为归零重播开机动画。
    public func render(in ctx: CGContext, time: Double) {
        if !time.isFinite {
            render(in: ctx, state: state, dt: 1.0 / 60)
            return
        }
        if let last = lastRenderTime {
            if time < last - 0.001 {
                boot()
                lastRenderTime = time
                render(in: ctx, state: state, dt: 1.0 / 60)
                return
            }
            let gap = time - last
            lastRenderTime = time
            if gap <= 0.25 {
                render(in: ctx, state: state, dt: gap)
            } else {
                fastForward(in: ctx, gap: gap)
            }
            return
        }
        lastRenderTime = time
        if time <= 0.25 {
            render(in: ctx, state: state, dt: time > 0 ? time : 1.0 / 60)
        } else {
            fastForward(in: ctx, gap: time)
        }
    }

    /// 快进模拟 gap 秒（步长 0.05，最多模拟 5 秒；超出部分只推进 timeS 相位，
    /// 开机动画在模拟段内正常走完）。中间帧画在同一 ctx 上，末帧为最终画面。
    private func fastForward(in ctx: CGContext, gap: Double) {
        let sim = min(gap, 5.0)
        var remaining = sim
        while remaining > 0 {
            let step = min(0.05, remaining)
            render(in: ctx, state: state, dt: step)
            remaining -= step
        }
        if gap > sim { timeS += gap - sim }
    }

    public func render(in ctx: CGContext, dt: Double) {
        render(in: ctx, state: state, dt: dt)
    }

    /// render(st,dt) 等价：含 tick 寄存器填充、modal 页、dock（prog1 读 CURSOR/POPT/CARD）、
    /// 待机充电 prog8、弹窗（modal=10 走 popupState bank）、开机动画 prog0、
    /// native settings 兜底、missingPage 占位。dt 钳制到 [0.001,0.06]。
    public func render(in c: CGContext, state st: State, dt rawDt: Double) {
        ctx = c
        defer { ctx = nil }
        if loadCounting { loadPix = 0; loadInstr = 0 }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        let dt = clampD(rawDt, 0.001, 0.06)
        // 进入设置页时重置宿主动画（网页版 enterSettings）
        if st.modal == 9 && prevModal != 9 {
            animFocus = 0
            animNav = 0
            animRow = 0
            animScroll = 0
            animPage = 0
        }
        prevModal = st.modal
        guard let pkg = pkg else {
            fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
            if st.modal == 9 {
                curSt = st
                nativeSettingsPage(st)
            }
            return
        }
        populate(st, dt)
        if st.chargeStandby && pkg.progs[8] != nil {
            fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
            exec(8, st)
            return
        }
        if !st.powered { // 网页版 powerVeil 遮罩等价
            fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
            return
        }
        if st.modal != -1 {
            bootActive = 0
            fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
            exec(1, st)
            // 主题自己的页面（尤其 prog9 设置）多为半透明卡片叠驾驶舱，遮罩太重会整页发暗像打不开
            fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H),
                     (st.modal == 9 && pkg.progs[9] != nil) ? 0x3812_050C : 0x7312_050C)
            if st.modal == 9 {
                if pkg.progs[9] != nil { exec(9, st) }
                else { nativeSettingsPage(st) }
            } else if pkg.progs[st.modal] != nil {
                exec(st.modal, st)
            } else {
                placeholderPage(st.modal)
            }
            return
        }
        if bootActive != 0 && pkg.progs[0] != nil {
            if bootTime >= 2.8 {
                bootActive = 0
                bootTime = 0
            } else {
                fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
                exec(0, st)
                bootTime += dt
                return
            }
        }
        fillRect(0, 0, Double(NtmVm.W), Double(NtmVm.H), 0xFF00_0000)
        exec(1, st)
        if (pkg.flags & 2) != 0 && pkg.progs[2] != nil { exec(2, st) }
    }
}
