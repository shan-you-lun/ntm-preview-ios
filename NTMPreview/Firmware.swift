import Foundation
import CryptoKit
import Compression
import Network
import UIKit

// MARK: - 固件一站式（1.0.2，与安卓 1.0.2-116 同步）
//
// 连接页 [刷主题][刷固件] 分段；固件四步向导：检测仪表 → 获取固件 →
// 风险确认（弹窗）→ 刷入。普通模式只刷官方校验通过的固件，版本不对/
// 读不到、电量<30%/读不到一律拦；发烧友高级模式（设置里开，默认关）
// 可选本地 .bin、可跳版本检查，电量检查永不跳。
// 固件不内置不镜像：官方直链下载 + 大小/SHA-256 硬校验；回滚包在
// 官方刷机工具包里，下载校验后自动取出再校验。
// OTA 通道 TCP 16868 IAP 帧，协议与门控同安卓 FirmwareLink（同一产品移植）。
// 本通道未经真 iPhone + 真车验证。

let FW_ATTRIBUTION = "固件来源：ampm801031-ux 开源项目 ninebot-tft-miui-firmware，感谢原作者开源分享"
let FW_REPO_URL = "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware"
let FW_DISCLAIMER = """
刷固件前先看清这几件事：
1. 刷固件不是刷主题，刷错版本、刷一半断电，仪表可能开不了机（变砖），要去售后修，费用和后果自己承担。
2. 刷之前确认：仪表版本是 2.5.15、电量在 30% 以上、车停稳了。
3. 刷的时候别关软件、别锁屏、别断开连接、别动车，等进度走完仪表自己重启。
4. 固件来自上游开源作者（见下方注明来处），本软件只提供刷入工具，不保证固件本身没有问题；自己找的文件，风险自己担。
5. 本软件与九号公司、小米公司无隶属或授权关系，相关商标归其权利人所有。
看完等 10 秒，才能点「我知道了，开始刷」。
"""

struct FirmwareEntry: Equatable {
    var name = ""
    var kind = ""
    var url = ""
    var size: Int64 = 0
    var sha256 = ""
    var tftRequired = ""
    var releaseUrl = ""
    var containerUrl = ""
    var containerSize: Int64 = 0
    var containerSha256 = ""
    var containerEntry = ""
}

enum FirmwareKit {
    static let otaPort = 16868
    static let window = 32
    static let chunk = 128

    /// 版本半字节编码：0x025F=2.5.15，0x0D41=13.4.1
    static func formatVersion(_ raw: Int) -> String {
        "\((raw >> 8) & 15).\((raw >> 4) & 15).\(raw & 15)"
    }

    /// 门控真值表（同安卓 FirmwareLink.gateReason）：nil=放行。
    static func gateReason(advanced: Bool, tftVersion: Int, batteryPct: Int,
                           fileVerified: Bool, fileChosen: Bool) -> String? {
        if !fileChosen { return "还没有选好固件文件" }
        if !advanced && !fileVerified { return "固件文件还没通过官方校验，不能刷" }
        if !advanced {
            if tftVersion < 0 {
                return "没读到仪表版本，不能刷。确认蓝牙已连接、仪表开机，再点「检测仪表」"
            }
            if tftVersion != 0x025F {
                return "仪表版本是 \(formatVersion(tftVersion))，不是 2.5.15，刷这个固件有变砖风险，已拦下。先在官方App把仪表升级到 2.5.15 再来"
            }
        }
        if batteryPct < 0 { return "没读到车辆电量，不能刷。确认蓝牙已连接，再点「检测仪表」" }
        if batteryPct < 30 { return "车辆电量只有 \(batteryPct)%，低于 30% 不能刷，先充电" }
        return nil
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func md5(_ data: Data) -> Data {
        Data(Insecure.MD5.hash(data: data))
    }

    // IAP 帧：5A A5 len src(0x3E) dst(0x23) cmd index payload ckLo ckHi
    static func frame(dst: UInt8, cmd: UInt8, index: UInt8, payload: Data) -> Data {
        var f = Data([0x5A, 0xA5, UInt8(payload.count), 0x3E, dst, cmd, index])
        f.append(payload)
        let ck = checksum16(f, payloadLen: payload.count)
        f.append(UInt8(ck & 0xFF)); f.append(UInt8((ck >> 8) & 0xFF))
        return f
    }
    static func checksum16(_ buf: Data, payloadLen: Int) -> Int {
        var sum = 0
        let end = min(payloadLen + 7, buf.count)
        for i in 2..<end { sum += Int(buf[i]) }
        return (~sum) & 0xFFFF
    }
    static func verifyFrame(_ f: Data) -> Bool {
        guard f.count >= 9, f[0] == 0x5A, f[1] == 0xA5 else { return false }
        let len = Int(f[2])
        guard f.count == len + 9 else { return false }
        let ck = checksum16(f, payloadLen: len)
        return Int(f[7 + len]) == (ck & 0xFF) && Int(f[8 + len]) == ((ck >> 8) & 0xFF)
    }
    static func iapCrc(_ data: Data) -> UInt32 {
        var sum: UInt64 = 0
        for b in data { sum += UInt64(b) }
        return UInt32(truncatingIfNeeded: ~sum)
    }
    static func u32le(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF),
              UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }

    /// 从 zip（官方刷机工具 APK）里取指定条目。只解析中央目录，
    /// 支持 stored(0) 与 deflate(8，Compression 框架 raw deflate 解压）。
    static func zipExtract(_ zip: Data, entry want: String) -> Data? {
        let b = [UInt8](zip)
        func u16(_ o: Int) -> Int { Int(b[o]) | (Int(b[o + 1]) << 8) }
        func u32(_ o: Int) -> Int {
            Int(b[o]) | (Int(b[o + 1]) << 8) | (Int(b[o + 2]) << 16) | (Int(b[o + 3]) << 24)
        }
        // 找 EOCD（尾部 64KB 内倒序找 50 4B 05 06）
        var eocd = -1
        let start = max(0, b.count - 65557)
        if b.count >= 22 {
            var i = b.count - 22
            while i >= start {
                if b[i] == 0x50, b[i + 1] == 0x4B, b[i + 2] == 0x05, b[i + 3] == 0x06 {
                    eocd = i; break
                }
                i -= 1
            }
        }
        guard eocd >= 0 else { return nil }
        var off = u32(eocd + 16)   // 中央目录偏移
        let count = u16(eocd + 10)
        for _ in 0..<count {
            guard off + 46 <= b.count, b[off] == 0x50, b[off + 1] == 0x4B,
                  b[off + 2] == 0x01, b[off + 3] == 0x02 else { return nil }
            let method = u16(off + 10)
            let compSize = u32(off + 20)
            let rawSize = u32(off + 24)
            let nameLen = u16(off + 28)
            let extraLen = u16(off + 30)
            let commentLen = u16(off + 32)
            let localOff = u32(off + 42)
            let name = String(bytes: b[(off + 46)..<(off + 46 + nameLen)], encoding: .utf8) ?? ""
            if name == want {
                guard localOff + 30 <= b.count, b[localOff] == 0x50, b[localOff + 1] == 0x4B,
                      b[localOff + 2] == 0x03, b[localOff + 3] == 0x04 else { return nil }
                let dataOff = localOff + 30 + u16(localOff + 26) + u16(localOff + 28)
                guard dataOff + compSize <= b.count else { return nil }
                let comp = Data(b[dataOff..<(dataOff + compSize)])
                if method == 0 { return comp }
                guard method == 8 else { return nil }
                return inflate(comp, rawSize: rawSize)
            }
            off += 46 + nameLen + extraLen + commentLen
        }
        return nil
    }

    private static func inflate(_ data: Data, rawSize: Int) -> Data? {
        guard rawSize > 0 else { return nil }
        var dst = Data(count: rawSize)
        let written = dst.withUnsafeMutableBytes { dstPtr -> Int in
            data.withUnsafeBytes { srcPtr -> Int in
                guard let d = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let s = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(d, rawSize, s, data.count, nil,
                                                 COMPRESSION_ZLIB)
            }
        }
        guard written == rawSize else { return nil }
        return dst
    }
}

// MARK: - OTA 刷入（TCP 16868，窗口化发送等 ack，异常停在当前阶段，绝不自动续写）

final class FirmwareOta {
    var onLog: ((String) -> Void)?
    var onProgress: ((Int, String) -> Void)?
    var onDone: ((Bool, String) -> Void)?
    private var running = false
    private var conn: NWConnection?
    private var rxBuf = Data()
    private let rxLock = NSLock()
    private var rxSem: DispatchSemaphore?
    private var connError: String?

    func flash(ip: String, port: Int, data: Data, name: String) {
        if running { onLog?("正在刷固件中，别重复点"); return }
        running = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                try self.runFlash(ip: ip, port: port, data: data, name: name)
            } catch {
                let m = error.localizedDescription
                self.onLog?("刷固件失败：\(m)")
                self.onDone?(false, m)
            }
            self.conn?.cancel(); self.conn = nil
            self.running = false
        }
    }

    private struct Ack { var cmd = -1; var status = -1; var ackCount = 0; var breakpoint = -1 }

    private func runFlash(ip: String, port: Int, data: Data, name: String) throws {
        let totalPackets = (data.count + FirmwareKit.chunk - 1) / FirmwareKit.chunk
        onLog?("准备刷固件「\(name)」：\(data.count) 字节，共 \(totalPackets) 包")
        onProgress?(1, "连接仪表 OTA 通道…")
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw LinkError.msg("OTA端口不对：\(port)")
        }
        let c = NWConnection(host: NWEndpoint.Host(ip), port: nwPort, using: .tcp)
        conn = c
        rxBuf = Data(); connError = nil
        let readySem = DispatchSemaphore(value: 0)
        var readyErr: String?
        c.stateUpdateHandler = { state in
            switch state {
            case .ready: readySem.signal()
            case .failed(let e):
                readyErr = e.localizedDescription
                self.connError = readyErr
                self.rxSem?.signal(); readySem.signal()
            case .cancelled:
                self.rxSem?.signal()
            default: break
            }
        }
        c.start(queue: DispatchQueue.global(qos: .userInitiated))
        guard readySem.wait(timeout: .now() + 8) == .success, readyErr == nil else {
            throw LinkError.msg("连接仪表 OTA 通道失败：确认已连车机Wi-Fi、IP正确、车辆静止后重试")
        }
        receiveLoop(c)

        // BEGIN
        var beginPayload = FirmwareKit.u32le(UInt32(data.count))
        beginPayload.append(FirmwareKit.md5(data))
        try send(FirmwareKit.frame(dst: 0x23, cmd: 7, index: 0, payload: beginPayload))
        onLog?("已发送 BEGIN（大小+MD5），等仪表确认…")
        let beginAck = try waitAck(wantCmd: 7)
        guard beginAck.status == 0 || beginAck.status == 1 else {
            throw LinkError.msg("仪表拒绝开始刷固件（status=\(beginAck.status)）。确认仪表版本是 2.5.15、车辆静止后重试")
        }
        var packet = 0
        if beginAck.breakpoint > 0 && beginAck.breakpoint < totalPackets {
            packet = beginAck.breakpoint
            onLog?("仪表报告断点在第 \(packet) 包，从断点续传")
        }

        // WRITE 窗口化发送
        var retransmits = 0
        while packet < totalPackets {
            let windowEnd = min(totalPackets, packet + FirmwareKit.window)
            var agg = Data()
            for i in packet..<windowEnd {
                let off = i * FirmwareKit.chunk
                let n = min(FirmwareKit.chunk, data.count - off)
                agg.append(FirmwareKit.frame(dst: 0x23, cmd: 8,
                                             index: UInt8(i % FirmwareKit.window),
                                             payload: data.subdata(in: off..<(off + n))))
            }
            try send(agg)
            let ack = try waitAck(wantCmd: 8)
            if ack.status == 5 {
                retransmits += 1
                if retransmits > 10 {
                    throw LinkError.msg("仪表多次要求重传（status=5），已停止。保持仪表供电、靠近车辆后重新开始")
                }
                let resume = (ack.breakpoint >= 0 && ack.breakpoint < totalPackets)
                    ? ack.breakpoint : packet
                onLog?("仪表要求重传（第 \(retransmits) 次），从第 \(resume) 包续传")
                packet = resume
                continue
            }
            guard ack.status == 0 || ack.status == 1 else {
                throw LinkError.msg("传输被仪表拒绝（status=\(ack.status)，已传 \(packet)/\(totalPackets) 包）。不要断电，查看日志后重试")
            }
            if ack.breakpoint > packet && ack.breakpoint <= windowEnd {
                packet = ack.breakpoint
            } else if ack.ackCount > 0 && packet + ack.ackCount <= windowEnd {
                packet += ack.ackCount
            } else {
                packet = windowEnd
            }
            onProgress?(2 + packet * 93 / totalPackets, "传输中 \(packet)/\(totalPackets) 包")
        }

        // CRC
        onProgress?(96, "全文件校验中…")
        try send(FirmwareKit.frame(dst: 0x23, cmd: 9, index: 0,
                                   payload: FirmwareKit.u32le(FirmwareKit.iapCrc(data))))
        let crcAck = try waitAck(wantCmd: 9)
        guard crcAck.status == 0 || crcAck.status == 1 else {
            throw LinkError.msg("全文件校验没通过（status=\(crcAck.status)），仪表未切换新固件。不要断电，重新刷一次")
        }
        onLog?("全文件校验通过 ✓")

        // RESET
        onProgress?(98, "重启仪表…")
        try send(FirmwareKit.frame(dst: 0x23, cmd: 10, index: 0, payload: Data([0])))
        _ = try? waitAck(wantCmd: 10)   // 重启后通道断开属正常
        Thread.sleep(forTimeInterval: 0.6)
        onProgress?(100, "刷入完成，仪表重启中")
        onLog?("固件刷入完成，仪表重启中。等仪表开机后重新连接车辆，再刷主题")
        onDone?(true, "固件刷入完成，仪表重启中")
    }

    private func send(_ data: Data) throws {
        guard let c = conn else { throw LinkError.msg("OTA连接已断开") }
        let sem = DispatchSemaphore(value: 0)
        var sendErr: String?
        c.send(content: data, completion: .contentProcessed { e in
            sendErr = e?.localizedDescription
            sem.signal()
        })
        guard sem.wait(timeout: .now() + 15) == .success, sendErr == nil else {
            throw LinkError.msg("发送失败：与仪表的连接断开了。不要关仪表电源，重新连接后从头开始")
        }
    }

    private func receiveLoop(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                self.rxLock.lock(); self.rxBuf.append(data); self.rxLock.unlock()
                self.rxSem?.signal()
            }
            if isComplete || error != nil {
                if self.connError == nil { self.connError = "连接关闭" }
                self.rxSem?.signal()
                return
            }
            self.receiveLoop(c)
        }
    }

    /// 从接收缓冲取一帧（5A A5 len 切帧）；没有完整帧返回 nil。
    private func nextFrame() -> Data? {
        rxLock.lock(); defer { rxLock.unlock() }
        var off = 0
        while off + 2 < rxBuf.count && !(rxBuf[off] == 0x5A && rxBuf[off + 1] == 0xA5) { off += 1 }
        guard off + 2 < rxBuf.count else {
            if off > 0 { rxBuf = Data(rxBuf[off...]) }
            return nil
        }
        let total = Int(rxBuf[off + 2]) + 9
        guard rxBuf.count - off >= total else {
            if off > 0 { rxBuf = Data(rxBuf[off...]) }
            return nil
        }
        let frame = Data(rxBuf[off..<(off + total)])
        rxBuf = off + total < rxBuf.count ? Data(rxBuf[(off + total)...]) : Data()
        return frame
    }

    private func waitAck(wantCmd: Int) throws -> Ack {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let f = nextFrame() {
                if !FirmwareKit.verifyFrame(f) {
                    onLog?("收到一帧校验不对的应答，已忽略"); continue
                }
                let cmd = Int(f[5])
                if cmd < 7 || cmd > 11 { continue }
                var a = Ack()
                a.cmd = cmd
                a.status = Int(f[6])
                let len = Int(f[2])
                if len >= 3 { a.ackCount = Int(f[8]) | (Int(f[9]) << 8) }
                if len >= 7 && (f[13] & 0x80) == 0 {
                    a.breakpoint = Int(f[10]) | (Int(f[11]) << 8) | (Int(f[12]) << 16) | (Int(f[13]) << 24)
                }
                if cmd == wantCmd { return a }
                onLog?("收到应答 cmd=\(cmd) status=\(a.status)，继续等 cmd=\(wantCmd)")
                continue
            }
            if connError != nil {
                throw LinkError.msg("与仪表的连接断开了。不要关仪表电源，重新连接后从头开始")
            }
            let sem = DispatchSemaphore(value: 0)
            rxSem = sem
            _ = sem.wait(timeout: .now() + 0.5)
            rxSem = nil
        }
        throw LinkError.msg("等仪表应答超时。确认车辆静止、靠近车辆、Wi-Fi 直连没断，再重试")
    }
}

// MARK: - 固件状态（清单/下载/校验/刷入，中断守卫）

final class FirmwareStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var tftVersion = -1
    @Published var battery = -1
    @Published var otaPort = -1
    @Published var probeDetail = ""
    @Published var probing = false
    @Published var probed = false

    @Published var entries: [FirmwareEntry] = []
    @Published var attribution = ""
    @Published var listError = ""
    @Published var listLoaded = false

    @Published var fileName = ""
    @Published var fileSize: Int64 = 0
    @Published var fileSha = ""
    @Published var fileVerified = false
    private(set) var fileData: Data?

    @Published var downloading = false
    @Published var dlPct = -1
    @Published var dlText = ""
    @Published var dlLabel = "下载官方固件中…"

    @Published var riskAck = false
    @Published var flashPct = -1
    @Published var flashStage = ""
    @Published var flashLog = ""
    @Published var flashing = false
    @Published var flashDone: Bool?
    @Published var interruptNote = ""

    var onToast: ((String) -> Void)?
    var onLog: ((String) -> Void)?
    private let ota = FirmwareOta()
    private var dlEntry: FirmwareEntry?
    private lazy var dlSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 600
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    override init() {
        super.init()
        // 中断守卫：上次刷固件没走完就回来，只提示只读核对，绝不自动续写
        if let s = UserDefaults.standard.string(forKey: "fwFlashState"), !s.isEmpty {
            interruptNote = "上次刷固件没有走完。先确认仪表能正常开机、能连上车辆，再重新检测、重新开始；软件不会自动续刷。"
        }
        ota.onLog = { [weak self] msg in
            DispatchQueue.main.async { self?.flashLog = msg; self?.onLog?(msg) }
        }
        ota.onProgress = { [weak self] pct, stage in
            DispatchQueue.main.async { self?.flashPct = pct; self?.flashStage = stage }
        }
        ota.onDone = { [weak self] ok, msg in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.flashing = false
                self.flashDone = ok
                UIApplication.shared.isIdleTimerDisabled = false
                if ok {
                    UserDefaults.standard.removeObject(forKey: "fwFlashState")
                    self.onToast?("固件刷入完成，仪表重启中")
                } else {
                    self.onToast?("刷固件未完成：\(msg)")
                }
            }
        }
    }

    var fwEntry: FirmwareEntry? { entries.first { $0.kind == "firmware" } }
    var rollbackEntry: FirmwareEntry? { entries.first { $0.kind == "rollback" } }

    func gateReason(advanced: Bool) -> String? {
        FirmwareKit.gateReason(advanced: advanced, tftVersion: tftVersion,
                               batteryPct: battery, fileVerified: fileVerified,
                               fileChosen: fileData != nil)
    }

    func loadList() {
        guard let url = PlazaStore.rawURL("firmware_list.json") else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 20)
        req.setValue("NTMPreview/1.0.2 (iOS)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200, let data = data,
                      let obj = try? JSONSerialization.jsonObject(with: data),
                      let root = obj as? [String: Any],
                      let arr = root["firmware"] as? [[String: Any]], !arr.isEmpty else {
                    self.listError = "固件清单读取失败，检查网络后点「刷新清单」"
                    return
                }
                self.attribution = (root["attribution"] as? String) ?? ""
                self.entries = arr.map { o in
                    var e = FirmwareEntry()
                    e.name = o["name"] as? String ?? ""
                    e.kind = o["kind"] as? String ?? ""
                    e.url = o["url"] as? String ?? ""
                    e.size = (o["size"] as? NSNumber)?.int64Value ?? 0
                    e.sha256 = o["sha256"] as? String ?? ""
                    e.tftRequired = o["tft_required"] as? String ?? ""
                    e.releaseUrl = o["release_url"] as? String ?? ""
                    e.containerUrl = o["container_url"] as? String ?? ""
                    e.containerSize = (o["container_size"] as? NSNumber)?.int64Value ?? 0
                    e.containerSha256 = o["container_sha256"] as? String ?? ""
                    e.containerEntry = o["container_entry"] as? String ?? ""
                    return e
                }
                self.listError = ""
                self.listLoaded = true
            }
        }.resume()
    }

    /// 一键下载官方固件/回滚包：官方直链 + 大小/SHA-256 硬校验。
    /// 回滚包带 container_url：先下官方工具包校验，再取出回滚文件校验。
    func download(_ entry: FirmwareEntry) {
        if downloading { return }
        let urlStr = entry.containerUrl.isEmpty ? entry.url : entry.containerUrl
        guard let url = URL(string: urlStr), !urlStr.isEmpty else {
            onToast?("这个条目没有官方直链，点「去官方发布页」获取"); return
        }
        dlEntry = entry
        downloading = true; dlPct = 0; dlText = "正在连接官方发布页…"
        dlLabel = entry.kind == "rollback" ? "下载官方回滚包中…" : "下载官方固件中…"
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.setValue("NTMPreview/1.0.2 (iOS)", forHTTPHeaderField: "User-Agent")
        dlSession.downloadTask(with: req).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if totalBytesExpectedToWrite > 0 {
                self.dlPct = Int(totalBytesWritten * 100 / totalBytesExpectedToWrite)
                self.dlText = String(format: "%.2f / %.2f MB",
                                     Double(totalBytesWritten) / 1048576,
                                     Double(totalBytesExpectedToWrite) / 1048576)
            } else {
                self.dlPct = 0
                self.dlText = String(format: "已下载 %.2f MB",
                                     Double(totalBytesWritten) / 1048576)
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let data = try? Data(contentsOf: location)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let entry = self.dlEntry else { return }
            guard var data = data else {
                self.downloading = false; self.dlPct = -1
                self.onToast?("下载失败：网络问题可点「去官方发布页」浏览器下载后导入")
                return
            }
            if !entry.containerUrl.isEmpty {
                let cSha = FirmwareKit.sha256Hex(data)
                guard Int64(data.count) == entry.containerSize,
                      cSha.lowercased() == entry.containerSha256.lowercased() else {
                    self.downloading = false; self.dlPct = -1
                    self.onToast?("下载的官方工具包校验不对，已拦下。重新下载一次")
                    return
                }
                self.dlLabel = "校验通过，正在取出回滚包…"; self.dlPct = 100
                guard let found = FirmwareKit.zipExtract(data, entry: entry.containerEntry) else {
                    self.downloading = false; self.dlPct = -1
                    self.onToast?("官方工具包里没找到回滚文件，点「去官方发布页」看看")
                    return
                }
                data = found
            }
            self.accept(data: data, name: entry.name.isEmpty ? "官方固件" : entry.name,
                        fromOfficial: true)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard error != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.downloading else { return }
            self.downloading = false; self.dlPct = -1
            self.onToast?("下载失败：网络问题可点「去官方发布页」浏览器下载后导入")
        }
    }

    /// 接收固件字节（官方下载或本地导入）：与清单比对 SHA-256+大小。
    func accept(data: Data, name: String, fromOfficial: Bool) {
        downloading = false; dlPct = -1
        guard data.count >= 1024 * 1024 && data.count <= 16 * 1024 * 1024 else {
            onToast?("文件大小不对（\(data.count) 字节），不像仪表固件，已拦下"); return
        }
        let sha = FirmwareKit.sha256Hex(data)
        let matched = entries.first {
            $0.sha256.lowercased() == sha && $0.size == Int64(data.count)
        }
        if matched == nil && fromOfficial {
            onToast?("下载的文件校验不对，已删除拦下。重新下载一次"); return
        }
        fileData = data; fileName = name
        fileSize = Int64(data.count); fileSha = sha
        fileVerified = matched != nil
        onToast?(matched != nil ? "校验通过 ✓ 这是官方固件包"
                                 : "非官方包：与官方清单不一致，风险自担")
        riskAck = false; flashDone = nil; flashPct = -1
    }

    func startFlash(ip: String, advanced: Bool) {
        guard let data = fileData else { onToast?("先选好固件文件"); return }
        if let gate = gateReason(advanced: advanced) { onToast?(gate); return }
        guard riskAck else { onToast?("先看完风险确认并勾选"); return }
        if flashing { return }
        let state: [String: Any] = ["name": fileName, "sha": fileSha,
                                    "ts": Date().timeIntervalSince1970 * 1000]
        if let d = try? JSONSerialization.data(withJSONObject: state),
           let s = String(data: d, encoding: .utf8) {
            UserDefaults.standard.set(s, forKey: "fwFlashState")
        }
        flashing = true; flashDone = nil; flashPct = 0
        flashStage = "准备刷入…"; interruptNote = ""
        UIApplication.shared.isIdleTimerDisabled = true   // 刷写中保持屏幕常亮
        let port = (1...65535).contains(otaPort) ? otaPort : FirmwareKit.otaPort
        ota.flash(ip: ip, port: port, data: data, name: fileName)
    }
}
