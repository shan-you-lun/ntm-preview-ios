import Foundation
import CoreBluetooth
import Network
import NetworkExtension
import CommonCrypto
import Security
import UIKit

// MARK: - iOS 真连接层
//
// 蓝牙：CoreBluetooth 扫描/连接 Nordic UART 服务，Protocol2/Encryption2
// 认证（同安卓：Precomm → 缓存密钥登录/临时配对按绿键 → 读 TFT 寄存器
// 拿车机 Wi-Fi SSID/密码/IP，读 SSID 同时唤醒车机 Wi-Fi）。
// Wi-Fi：iOS 无 Wi-Fi Direct API，改 NEHotspotConfiguration 申请加入车机
// 热点（系统弹确认，用户点加入）；无权限/失败则引导去系统设置手动连。
// 刷主题：连上车机 Wi-Fi 后 UDP MTH1（16869，刷主题通道）：
// HELLO/LIST/BEGIN/DATA/COMMIT/SELECT/DELETE，同安卓协议与重试逻辑。

enum LinkError: Error, LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let s) = self { return s }; return nil }
}

// MARK: Encryption2（同安卓 Encryption2.java 独立实现）

final class Encryption2 {
    private static let fwData = Data(hex: "97CFB802844143DE56002B3B34780A5D")
    private let pairingPassword: Data
    private let initialMask: Data
    private var sessionKey: Data?
    private var authParameter: Data?

    init(bluetoothName: String) {
        let name = Data(bluetoothName.unicodeScalars.map { $0.value <= 0x7F ? UInt8($0.value) : UInt8(ascii: "?") })
        var first16 = Data(count: 16)
        first16.replaceSubrange(0..<min(16, name.count), with: name.prefix(16))
        pairingPassword = name.count > 16 ? name.suffix(16) : first16
        initialMask = Self.aes(key: Self.keyFromSha1(first16 + Self.fwData), block: Self.fwData)
    }

    func establish(password16: Data, auth16: Data) throws {
        guard password16.count == 16, auth16.count == 16 else { throw LinkError.msg("配对密码/auth 参数长度不对") }
        sessionKey = Self.keyFromSha1(password16 + auth16)
        authParameter = auth16
    }
    func establishPairing(auth16: Data) throws { try establish(password16: pairingPassword, auth16: auth16) }

    func encryptInitial(_ plain: Data) throws -> Data {
        try requirePlain(plain)
        var body = Data(); var sum = 0
        for i in 3..<plain.count {
            let v = plain[i]
            body.append(v ^ initialMask[(i - 3) & 15])
            sum = (sum + Int(v)) & 0xFFFF
        }
        let chk = (~sum) & 0xFFFF
        return plain.prefix(3) + body + Data([0, 0, UInt8(chk & 0xFF), UInt8(chk >> 8), 0, 0])
    }
    func decryptInitial(_ wire: Data) throws -> Data {
        guard wire.count >= 9 else { throw LinkError.msg("初始响应帧太短") }
        var plain = wire.dropLast(6)
        for i in 3..<plain.count { plain[i] ^= initialMask[(i - 3) & 15] }
        return Data(plain)
    }
    func encryptFrame(counter: Int, plain: Data) throws -> Data {
        try requirePlain(plain)
        guard counter >= 1, counter <= 0xFFFF else { throw LinkError.msg("Encryption2 计数器越界，请重新连接") }
        return plain.prefix(3) + (try counterXor(counter, Data(plain.dropFirst(3))))
            + (try mac(counter, plain)) + Data([UInt8(counter >> 8), UInt8(counter & 0xFF)])
    }
    struct Decoded { var counter: Int; var macOk: Bool; var plain: Data }
    func decryptFrame(_ wire: Data) throws -> Decoded {
        guard wire.count >= 9 else { throw LinkError.msg("会话响应帧太短") }
        let counter = (Int(wire[wire.count - 2]) << 8) | Int(wire[wire.count - 1])
        let body = try counterXor(counter, Data(wire[3..<(wire.count - 6)]))
        let plain = Data(wire.prefix(3)) + body
        let expect = try mac(counter, plain)
        var ok = true
        for i in 0..<4 { ok = ok && expect[i] == wire[wire.count - 6 + i] }
        return Decoded(counter: counter, macOk: ok, plain: plain)
    }
    private func counterXor(_ counter: Int, _ body: Data) throws -> Data {
        guard let key = sessionKey else { throw LinkError.msg("Encryption2 会话还没建立") }
        let nonce = makeNonce(counter)
        var out = Data(count: body.count)
        var off = 0, blk = 1
        while off < body.count {
            var block = Data(count: 16)
            block[0] = 1
            block.replaceSubrange(1..<14, with: nonce)
            block[15] = UInt8(blk)
            let mask = Self.aes(key: key, block: block)
            let n = min(16, body.count - off)
            for i in 0..<n { out[off + i] = body[off + i] ^ mask[i] }
            off += 16; blk += 1
        }
        return out
    }
    private func mac(_ counter: Int, _ plain: Data) throws -> Data {
        guard let key = sessionKey else { throw LinkError.msg("Encryption2 会话还没建立") }
        let nonce = makeNonce(counter)
        var block = Data(count: 16)
        block[0] = 0x59
        block.replaceSubrange(1..<14, with: nonce)
        block[15] = UInt8(plain.count - 3)
        var state = Self.aes(key: key, block: block)
        var headPad = Data(count: 16); headPad.replaceSubrange(0..<3, with: plain.prefix(3))
        state = Self.aes(key: key, block: Self.xor(state, headPad))
        var off = 3
        while off < plain.count {
            var b = Data(count: 16)
            let n = min(16, plain.count - off)
            b.replaceSubrange(0..<n, with: plain[off..<(off + n)])
            state = Self.aes(key: key, block: Self.xor(state, b))
            off += 16
        }
        block[0] = 1; block[15] = 0
        let mask = Self.aes(key: key, block: block)
        return Data((0..<4).map { state[$0] ^ mask[$0] })
    }
    private func makeNonce(_ counter: Int) -> Data {
        var n = Data(count: 13)
        n[2] = UInt8(counter >> 8); n[3] = UInt8(counter & 0xFF)
        if let auth = authParameter { n.replaceSubrange(4..<12, with: auth.prefix(8)) }
        return n
    }
    private func requirePlain(_ f: Data) throws {
        guard f.count >= 3, f[0] == 0x5A, f[1] == 0xA5 else { throw LinkError.msg("明文帧格式不对") }
    }
    private static func xor(_ a: Data, _ b: Data) -> Data { Data(zip(a, b).map { $0 ^ $1 }) }
    private static func keyFromSha1(_ data: Data) -> Data {
        var digest = Data(count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = digest.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { inp in CC_SHA1(inp.baseAddress, CC_LONG(data.count), out.bindMemory(to: UInt8.self).baseAddress) }
        }
        return digest.prefix(16)
    }
    private static func aes(key: Data, block: Data) -> Data {
        var out = Data(count: 16)
        var moved = 0
        _ = out.withUnsafeMutableBytes { o in
            block.withUnsafeBytes { b in
                key.withUnsafeBytes { k in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode), k.baseAddress, key.count, nil,
                            b.baseAddress, block.count, o.baseAddress, 16, &moved)
                }
            }
        }
        return out
    }
    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }
}

extension Data {
    init(hex: String) {
        var d = Data(); var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            d.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
            idx = next
        }
        self = d
    }
    func u32le(_ off: Int) -> UInt32 {
        UInt32(self[off]) | UInt32(self[off + 1]) << 8 | UInt32(self[off + 2]) << 16 | UInt32(self[off + 3]) << 24
    }
    func cstr(_ off: Int, _ len: Int) -> String {
        var end = off
        while end < off + len, end < count, self[end] != 0 { end += 1 }
        return String(bytes: self[off..<end], encoding: .utf8) ?? ""
    }
}

func crc32(_ data: Data, _ range: Range<Int>? = nil) -> UInt32 {
    let slice = range.map { data[$0] } ?? data[...]
    var table: [UInt32] = []
    for i in 0..<256 {
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        table.append(c)
    }
    var crc: UInt32 = 0xFFFFFFFF
    for b in slice { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
    return crc ^ 0xFFFFFFFF
}

// MARK: 配对密钥存 Keychain（同安卓 PairingStore）

enum PairingKeychain {
    private static let service = "com.zhichi.ntmpreview.pairing"
    static func save(key: String, data: Data) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load(key: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
    static func clearAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service] as CFDictionary)
    }
}

// MARK: - 蓝牙车辆连接（CoreBluetooth）

struct BleDevice: Identifiable {
    var id: String          // peripheral UUID
    var name: String
    var rssi: Int
    var ninebot: Bool
}

final class VehicleBle: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices: [BleDevice] = []
    @Published var scanning = false
    @Published var busy = false
    @Published var authed = false
    @Published var ssid = ""
    @Published var wifiPass = ""
    @Published var vehicleIP = "192.168.1.1"
    @Published var lastVehicleName = UserDefaults.standard.string(forKey: "lastVehicleName") ?? ""

    var onEvent: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onAuthed: ((_ ssid: String, _ pass: String, _ ip: String) -> Void)?

    private var central: CBCentralManager!
    private let queue = DispatchQueue(label: "vehicle.ble")
    private var peripherals: [String: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var txChar: CBCharacteristic?
    private var rxChar: CBCharacteristic?
    private var enc: Encryption2?
    private var counter = 2
    private var highest = -1
    private var rxBuf = Data()
    private var scanTimer: DispatchWorkItem?

    private static let svcNordic = CBUUID(string: "6e400001-b5a3-f393-e0a9-e50e24dcca9e")
    private static let txNordic = CBUUID(string: "6e400002-b5a3-f393-e0a9-e50e24dcca9e")
    private static let rxNordic = CBUUID(string: "6e400003-b5a3-f393-e0a9-e50e24dcca9e")
    private static let svcNb = CBUUID(string: "6e400001-0000-0000-006e-696e65626f74")
    private static let txNb = CBUUID(string: "6e400002-0000-0000-006e-696e65626f74")
    private static let rxNb = CBUUID(string: "6e400003-0000-0000-006e-696e65626f74")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    private func event(_ s: String) { DispatchQueue.main.async { self.onEvent?(s); self.onStatus?(s) } }
    private func logOnly(_ s: String) { DispatchQueue.main.async { self.onEvent?(s) } }

    static func isNinebot(_ n: String?) -> Bool {
        guard let n = n?.trimmingCharacters(in: .whitespaces).uppercased(), !n.isEmpty else { return false }
        if n.hasPrefix("NB") || n.hasPrefix("NINEBOT") || n.hasPrefix("SEGWAY") || n.contains("MIOS") { return true }
        for c in ["4LDA","4LDB","4LDC","4LDD","2LDA","2LDB","1LDA","1LDB","3LDA","3LDB","5LDA","5LDB"] where n.hasPrefix(c) { return true }
        return n.range(of: "^[0-9][A-Z]{3}[0-9A-Z]{6,}", options: .regularExpression) != nil
    }

    func scan() {
        guard central.state == .poweredOn else {
            event(central.state == .unauthorized
                  ? "没有蓝牙权限：去系统设置允许本 App 使用蓝牙后再扫"
                  : "蓝牙未开启，请先打开手机蓝牙")
            return
        }
        DispatchQueue.main.async { self.devices = []; self.scanning = true }
        peripherals = [:]
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stopScan() }
        scanTimer = work
        queue.asyncAfter(deadline: .now() + 12, execute: work)
        event("正在扫描车辆（优先显示九号车辆，认准信号最强的）…")
    }
    func stopScan() {
        central.stopScan()
        DispatchQueue.main.async { self.scanning = false }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {}
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let id = p.identifier.uuidString
        peripherals[id] = p
        let dev = BleDevice(id: id, name: name, rssi: RSSI.intValue, ninebot: Self.isNinebot(name))
        DispatchQueue.main.async {
            if let i = self.devices.firstIndex(where: { $0.id == id }) {
                if self.devices[i].name.isEmpty || !name.isEmpty { self.devices[i] = dev }
            } else { self.devices.append(dev) }
            self.devices.sort { ($0.ninebot ? 0 : 1, -$0.rssi) < ($1.ninebot ? 0 : 1, -$1.rssi) }
        }
    }

    // 待响应帧（后台线程同步等，同安卓 PendingBle）
    private final class Pending {
        var pred: (Data) -> Bool; var initial: Bool; var ignoreMac: Bool
        var interim: ((Data) -> Void)?
        var frame: Data?; var error: String?
        let sem = DispatchSemaphore(value: 0)
        init(pred: @escaping (Data) -> Bool, initial: Bool, ignoreMac: Bool) {
            self.pred = pred; self.initial = initial; self.ignoreMac = ignoreMac
        }
    }
    private var pending: Pending?
    private var readySem: DispatchSemaphore?
    private var readyError: String?
    private var servicesFound: [CBService] = []

    func connect(device: BleDevice) { pair(id: device.id, name: device.name, attempt: 0) }
    func reconnectLast() {
        let id = UserDefaults.standard.string(forKey: "lastVehicleId") ?? ""
        guard !id.isEmpty, let uuid = UUID(uuidString: id),
              let p = central.retrievePeripherals(withIdentifiers: [uuid]).first else {
            event("没有上次的车记录，先扫描选车配对一次")
            return
        }
        peripherals[id] = p
        pair(id: id, name: lastVehicleName, attempt: 0)
    }
    func clearPairing() {
        PairingKeychain.clearAll()
        event("已清除本机保存的配对密钥，下次连接需重新临时配对（按绿键确认）")
    }
    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil; txChar = nil; rxChar = nil
        DispatchQueue.main.async { self.authed = false }
    }

    private func pair(id: String, name: String, attempt: Int) {
        guard !busy else { return }
        stopScan()
        DispatchQueue.main.async { self.busy = true }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var stage = "蓝牙连接"
            do {
                guard let p = self.peripherals[id] else { throw LinkError.msg("设备已不在扫描列表，重新扫描选车") }
                self.peripheral = p; p.delegate = self
                self.txChar = nil; self.rxChar = nil; self.readyError = nil
                let sem = DispatchSemaphore(value: 0); self.readySem = sem
                self.central.connect(p, options: nil)
                self.event("蓝牙连接已发起，等车辆回应…（最长20秒）")
                guard sem.wait(timeout: .now() + 20) == .success else {
                    throw LinkError.msg("蓝牙连接超时（20秒）：确认仪表开机、靠近车辆、九号App后台已划掉，再扫一次")
                }
                if let e = self.readyError { throw LinkError.msg(e) }

                stage = "识别车辆(Precomm)"
                let devName = name.isEmpty ? (p.name ?? "") : name
                self.enc = Encryption2(bluetoothName: devName)
                self.event("正在识别车辆（Precomm握手）…")
                var idf = try self.precomm(stage)
                let savedKey = idf[6] != 0
                var authParam = Data(idf[7..<23])
                var serialBytes = Data(idf[23..<37])
                let serial = (String(bytes: serialBytes, encoding: .ascii) ?? "")
                    .replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespaces).uppercased()
                guard serial.range(of: "^[A-Z0-9]{14}$", options: .regularExpression) != nil else {
                    throw LinkError.msg("车辆没返回有效序列号，可能选错设备或固件不支持Encryption2。重新扫描选自己的车")
                }
                self.event("车辆已识别（序列号尾号\(serial.suffix(4))，\(savedKey ? "车上已有配对密码" : "车上暂无配对密码")）")

                let devKey = id + "|" + serial
                let cached = PairingKeychain.load(key: devKey)
                var authedOk = false
                if savedKey, let cached = cached {
                    stage = "缓存密钥登录"
                    self.event("本机有保存的配对密钥，自动登录认证…")
                    do {
                        try self.authenticate(key16: cached, authParam: authParam, serialBytes: serialBytes, resetCounter: true)
                        authedOk = true; self.event("自动登录认证成功 ✓")
                    } catch {
                        self.event("缓存密钥登录没过（\(error.localizedDescription)），重新识别车辆后改走临时配对…")
                        idf = try self.precomm("重新识别车辆")
                        authParam = Data(idf[7..<23]); serialBytes = Data(idf[23..<37])
                    }
                }
                if !authedOk {
                    stage = "临时配对"
                    if savedKey && cached == nil {
                        self.event("车上已有配对密码但本机没存密钥（换手机/清过数据），走临时配对重新拿密钥")
                    }
                    let key16 = try self.temporaryPair(authParam: authParam, serialBytes: serialBytes)
                    PairingKeychain.save(key: devKey, data: key16)
                    self.event("临时配对成功，密钥已加密保存在本机，下次自动登录 ✓")
                }

                stage = "读取车机Wi-Fi信息"
                var ssid = "", pass = "", ip = "192.168.1.1"
                do {
                    ssid = try self.readTftReg(0xE3, 16)
                    pass = (try? self.readTftReg(0xEB, 8)) ?? ""
                    if let rip = self.readTftRegIp() { ip = rip }
                    self.event("车机Wi-Fi已读到：\(ssid)，车机IP \(ip)\(pass.isEmpty ? "" : "（密码已读到，加入热点不用手填）")")
                } catch {
                    self.event("认证成功，但读车机Wi-Fi信息失败（\(error.localizedDescription)）。手动连车机Wi-Fi，或手填IP 192.168.1.1 到第3步")
                }
                UserDefaults.standard.set(id, forKey: "lastVehicleId")
                UserDefaults.standard.set(devName, forKey: "lastVehicleName")
                DispatchQueue.main.async {
                    self.authed = true; self.ssid = ssid; self.wifiPass = pass
                    self.vehicleIP = ip; self.lastVehicleName = devName; self.busy = false
                    self.onAuthed?(ssid, pass, ip)
                }
            } catch {
                let msg = error.localizedDescription
                if attempt == 0 && stage == "蓝牙连接" {
                    self.event("连接没建立（\(msg)），1秒后自动重试…")
                    self.disconnect()
                    DispatchQueue.main.async { self.busy = false }
                    Thread.sleep(forTimeInterval: 1.2)
                    self.pair(id: id, name: name, attempt: 1)
                    return
                }
                self.event("第1步失败[\(stage)]：\(msg)")
                DispatchQueue.main.async { self.busy = false }
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Self.svcNordic, Self.svcNb])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        readyError = "蓝牙连接失败：\(error?.localizedDescription ?? "未知")，关开一次手机蓝牙再选车"
        readySem?.signal()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        DispatchQueue.main.async { self.authed = false }
        if readySem != nil, txChar == nil {
            readyError = "蓝牙连接断开：确认仪表开机、靠近车辆再试"
            readySem?.signal()
        }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        servicesFound = p.services ?? []
        if servicesFound.isEmpty {
            readyError = "没找到车辆蓝牙服务，可能选错设备，重新扫描选自己的车"
            readySem?.signal(); return
        }
        for s in servicesFound { p.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for ch in service.characteristics ?? [] {
            if ch.uuid == Self.txNordic || ch.uuid == Self.txNb { if txChar == nil { txChar = ch } }
            if ch.uuid == Self.rxNordic || ch.uuid == Self.rxNb { if rxChar == nil { rxChar = ch } }
        }
        if let rx = rxChar, txChar != nil {
            p.setNotifyValue(true, for: rx)
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if error != nil {
            // 换另一套服务通道再试（同安卓兜底）
            if let alt = servicesFound.flatMap({ $0.characteristics ?? [] })
                .first(where: { ($0.uuid == Self.rxNordic || $0.uuid == Self.rxNb) && $0.uuid != ch.uuid }) {
                rxChar = alt
                if let altTx = servicesFound.flatMap({ $0.characteristics ?? [] })
                    .first(where: { $0.uuid == Self.txNordic || $0.uuid == Self.txNb }) { txChar = altTx }
                p.setNotifyValue(true, for: alt)
                return
            }
            readyError = "车辆蓝牙通知通道开启失败，断开重连再试"
        }
        readySem?.signal(); readySem = nil
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let value = ch.value else { return }
        onNotify(value)
    }

    private func onNotify(_ value: Data) {
        var frames: [Data] = []
        rxBuf.append(value)
        var off = 0
        while rxBuf.count - off >= 3 {
            if rxBuf[off] != 0x5A || rxBuf[off + 1] != 0xA5 { off += 1; continue }
            let wireLen = Int(rxBuf[off + 2]) + 13
            if rxBuf.count - off < wireLen { break }
            frames.append(Data(rxBuf[off..<(off + wireLen)])); off += wireLen
        }
        rxBuf = off < rxBuf.count ? Data(rxBuf[off...]) : Data()
        for wire in frames {
            guard let pb = pending, let enc = enc else { continue }
            do {
                let plain: Data
                if pb.initial {
                    plain = try enc.decryptInitial(wire)
                } else {
                    let dec = try enc.decryptFrame(wire)
                    if !dec.macOk {
                        if pb.ignoreMac { logOnly("忽略一条旧会话响应（校验不匹配，配对切换密钥期间正常）"); continue }
                        pb.error = "车辆响应校验失败（MAC不匹配），断开重连再试"; pb.sem.signal(); continue
                    }
                    if dec.counter <= highest { continue }
                    highest = dec.counter
                    if dec.counter + 1 > counter { counter = dec.counter + 1 }
                    plain = dec.plain
                }
                if plain.count < 7 || plain.count != Int(plain[2]) + 7 { continue }
                if pb.pred(plain) { pb.frame = plain; pb.sem.signal() }
                else { pb.interim?(plain) }
            } catch {
                logOnly("处理车辆蓝牙响应异常：\(error.localizedDescription)")
            }
        }
    }

    private func bleWrite(_ wire: Data) throws {
        guard let p = peripheral, let tx = txChar else { throw LinkError.msg("蓝牙写入通道不可用，重新连接") }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let chunk = max(20, p.maximumWriteValueLength(for: type))
        var off = 0
        while off < wire.count {
            let part = Data(wire[off..<min(wire.count, off + chunk)])
            p.writeValue(part, for: tx, type: type)
            off += chunk
            if off < wire.count { Thread.sleep(forTimeInterval: 0.02) }
        }
    }
    private func bleExchange(initial: Bool, ignoreMac: Bool, pred: @escaping (Data) -> Bool,
                             wire: Data, timeout: TimeInterval, stage: String,
                             interim: ((Data) -> Void)? = nil) throws -> Data {
        let pb = Pending(pred: pred, initial: initial, ignoreMac: ignoreMac)
        pb.interim = interim
        pending = pb
        defer { if pending === pb { pending = nil } }
        try bleWrite(wire)
        guard pb.sem.wait(timeout: .now() + timeout) == .success else {
            throw LinkError.msg("\(stage)超时（\(Int(timeout))秒车机没回应）：确认仪表开机、靠近车把、九号App后台划掉后重试")
        }
        if let e = pb.error { throw LinkError.msg(e) }
        guard let f = pb.frame else { throw LinkError.msg("\(stage)无响应") }
        return f
    }
    private func sendEncrypted(_ plain: Data) throws -> Data {
        let c = counter; counter += 1
        if c > 0xFFFF { throw LinkError.msg("认证计数器用完，断开重连") }
        return try enc!.encryptFrame(counter: c, plain: plain)
    }
    private func precomm(_ stage: String) throws -> Data {
        do {
            return try bleExchange(initial: true, ignoreMac: true,
                                   pred: { $0.count >= 37 && $0[3] == 0x04 && $0[5] == 0x5B },
                                   wire: enc!.encryptInitial(Data(hex: "5AA5003E045B00")),
                                   timeout: 6, stage: stage)
        } catch {
            if !error.localizedDescription.contains("超时") { throw error }
            event("识别车辆没回应，重发一次…")
            return try bleExchange(initial: true, ignoreMac: true,
                                   pred: { $0.count >= 37 && $0[3] == 0x04 && $0[5] == 0x5B },
                                   wire: enc!.encryptInitial(Data(hex: "5AA5003E045B00")),
                                   timeout: 6, stage: stage)
        }
    }
    private func authenticate(key16: Data, authParam: Data, serialBytes: Data, resetCounter: Bool) throws {
        try enc!.establish(password16: key16, auth16: authParam)
        if resetCounter { counter = 2; highest = -1 }
        rxBuf = Data()
        let plain = Data(hex: "5AA50E3E045D00") + serialBytes
        for attempt in 0..<2 {
            do {
                let resp = try bleExchange(initial: false, ignoreMac: true,
                                           pred: { $0.count >= 7 && $0[3] == 0x04 && $0[5] == 0x5D },
                                           wire: sendEncrypted(plain), timeout: 6, stage: "认证")
                if resp[6] != 1 { throw LinkError.msg("车辆拒绝认证（回码\(resp[6])）") }
                return
            } catch {
                if !error.localizedDescription.contains("超时") || attempt == 1 { throw error }
                event("认证没回应，重发一次…")
            }
        }
    }
    private func temporaryPair(authParam: Data, serialBytes: Data) throws -> Data {
        let secret = Encryption2.randomBytes(32)
        let key16 = Data(secret.prefix(16))
        try enc!.establish(password16: key16, auth16: authParam)
        counter = 2; highest = -1
        event("准备临时配对…")
        let authPlain = Data(hex: "5AA50E3E045D00") + serialBytes
        for _ in 0..<3 { try bleWrite(sendEncrypted(authPlain)); Thread.sleep(forTimeInterval: 0.51) }
        try enc!.establishPairing(auth16: authParam)
        rxBuf = Data(); highest = -1
        let pb = Pending(pred: { $0.count >= 7 && $0[3] == 0x04 && $0[5] == 0x5C && $0[6] != 0 },
                         initial: false, ignoreMac: true)
        var sawWaiting = false
        pb.interim = { [weak self] f in
            if f[6] == 0 { sawWaiting = true; self?.event("👉 请按一下车把绿色键确认配对（60秒内，车辆保持静止）") }
        }
        pending = pb
        defer { if pending === pb { pending = nil } }
        let pairPlain = Data(hex: "5AA5203E045C00") + secret
        try bleWrite(sendEncrypted(pairPlain))
        event("配对请求已发送，等仪表弹出确认后按车把绿色键（最多等60秒）…")
        var done = false
        for seg in 0..<4 where !done {
            done = pb.sem.wait(timeout: .now() + 15) == .success
            if !done && !sawWaiting && seg < 3 {
                event("车机还没进配对等待，重发配对请求…")
                try bleWrite(sendEncrypted(pairPlain))
            }
        }
        guard done else { throw LinkError.msg("等绿键确认超时（60秒）：仪表弹确认时要按车把绿色键。重新点选车辆再配对一次") }
        if let e = pb.error { throw LinkError.msg(e) }
        guard let frame = pb.frame, frame[6] == 1 else {
            throw LinkError.msg("车辆拒绝临时配对（回码\(pb.frame?[6] ?? 0)）：确认车辆静止、没被九号App占着，再试")
        }
        event("绿键确认通过，用新密钥完成认证…")
        try authenticate(key16: key16, authParam: authParam, serialBytes: serialBytes, resetCounter: false)
        return key16
    }
    private func readTftReg(_ reg: UInt8, _ len: UInt8) throws -> String {
        let plain = Data([0x5A, 0xA5, 1, 0x3E, 0x23, 1, reg, len])
        let resp = try bleExchange(initial: false, ignoreMac: false,
                                   pred: { $0.count >= 7 && $0[3] == 0x23 && $0[4] == 0x3E && $0[5] == 4 && $0[6] == reg },
                                   wire: sendEncrypted(plain), timeout: 3.5, stage: "读车机Wi-Fi寄存器")
        let n = min(Int(resp[2]), resp.count - 7)
        return resp.cstr(7, n).trimmingCharacters(in: .whitespaces)
    }
    private func readTftRegIp() -> String? {
        let plain = Data([0x5A, 0xA5, 1, 0x3E, 0x23, 1, 0xEF, 4])
        guard let resp = try? bleExchange(initial: false, ignoreMac: false,
                                          pred: { $0.count >= 11 && $0[3] == 0x23 && $0[4] == 0x3E && $0[5] == 4 && $0[6] == 0xEF },
                                          wire: sendEncrypted(plain), timeout: 2.5, stage: "读车机IP") else { return nil }
        let b = [resp[7], resp[8], resp[9], resp[10]]
        if b.allSatisfy({ $0 == 0 }) { return nil }
        return (b[0] == 192 && b[1] == 168) ? "\(b[0]).\(b[1]).\(b[2]).\(b[3])" : "\(b[3]).\(b[2]).\(b[1]).\(b[0])"
    }

    // MARK: 固件向导第1步只读检测（同安卓 VehicleLink.probeFirmware）
    //
    // TFT版本：TFT板(0x23) reg 0x01 主读，读不到回退 reg 26；2.5.15=0x025F。
    // DIS板(0x01) reg 26 是 DIS 固件版本（如 0x0D41=13.4.1），只作信息显示，
    // 绝不参与门控。电量 DIS reg181 百分比。OTA端口 TFT reg243。
    // 读不到一律 -1，上层普通模式拦截，绝不猜。

    private func readReg(board: UInt8, reg: UInt8, len: UInt8) throws -> Data {
        let plain = Data([0x5A, 0xA5, 1, 0x3E, board, 1, reg, len])
        let resp = try bleExchange(
            initial: false, ignoreMac: false,
            pred: { $0.count >= 7 && $0[3] == board && $0[4] == 0x3E && $0[5] == 4 && $0[6] == reg },
            wire: sendEncrypted(plain), timeout: 2.5, stage: "读寄存器")
        let n = min(Int(resp[2]), resp.count - 7)
        return n > 0 ? Data(resp[7..<(7 + n)]) : Data()
    }
    private func readRegU16(board: UInt8, reg: UInt8) -> Int {
        guard let v = try? readReg(board: board, reg: reg, len: 2), v.count >= 2 else { return -1 }
        return Int(v[0]) | (Int(v[1]) << 8)   // 寄存器值小端
    }

    func probeFirmware(done: @escaping (_ tftVersion: Int, _ battery: Int,
                                        _ otaPort: Int, _ detail: String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard self.authed else {
                done(-1, -1, -1, "蓝牙还没认证：先在「刷主题」页完成第1步蓝牙配对")
                return
            }
            var version = -1, battery = -1, port = -1
            var detail = ""
            let vTft = self.readRegU16(board: 0x23, reg: 1)
            if vTft > 0 {
                version = vTft
                detail += "TFT版本寄存器=0x\(String(vTft, radix: 16).uppercased()) "
            } else {
                let vFb = self.readRegU16(board: 0x23, reg: 26)
                if vFb > 0 {
                    version = vFb
                    detail += "TFT版本寄存器(回退)=0x\(String(vFb, radix: 16).uppercased()) "
                }
            }
            let vDis = self.readRegU16(board: 0x01, reg: 26)
            if vDis > 0 { detail += "DIS版本=\(FirmwareKit.formatVersion(vDis)) " }
            let bat = self.readRegU16(board: 0x01, reg: 181)
            if bat >= 0 && bat <= 100 {
                battery = bat; detail += "电量寄存器=\(bat)% "
            } else if bat > 100 {
                detail += "电量寄存器异常值=\(bat) "
            }
            let p = self.readRegU16(board: 0x23, reg: 243)
            if p > 0 && p < 65536 { port = p; detail += "OTA端口=\(p)" }
            done(version, battery, port,
                 detail.trimmingCharacters(in: .whitespaces))
        }
    }
}

// MARK: - 加入车机 Wi-Fi（NEHotspotConfiguration，系统弹确认）

enum VehicleWifi {
    static func join(ssid: String, pass: String, done: @escaping (Bool, String) -> Void) {
        guard !ssid.isEmpty else { done(false, "还没读到车机Wi-Fi名称，先完成第1步蓝牙认证"); return }
        let cfg = pass.isEmpty
            ? NEHotspotConfiguration(ssid: ssid)
            : NEHotspotConfiguration(ssid: ssid, passphrase: pass, isWEP: false)
        cfg.joinOnce = false
        NEHotspotConfigurationManager.shared.apply(cfg) { error in
            if let e = error as NSError? {
                if e.domain == NEHotspotConfigurationErrorDomain,
                   e.code == NEHotspotConfigurationError.alreadyAssociated.rawValue {
                    done(true, "已连上车机Wi-Fi「\(ssid)」")
                } else {
                    done(false, "自动加入车机Wi-Fi没成（\(e.localizedDescription)）：去系统设置→无线局域网，手动连「\(ssid)」\(pass.isEmpty ? "" : "，密码已读到不用手填可回第2步重试")，连上后回第3步测试连通")
                }
            } else {
                done(true, "已加入车机Wi-Fi「\(ssid)」，接着第3步测试连通")
            }
        }
    }
    static func openWifiSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - MTH1 主题协议（UDP 16869）

struct SlotInfo: Identifiable {
    var id: Int { slot }
    var slot: Int; var used: Bool; var verified: Bool
    var size: UInt32; var crc: UInt32; var slug: String; var title: String
}
struct SlotList { var active: Int; var seq: UInt32; var slots: [SlotInfo]; var free: UInt32? }

final class Mth1 {
    let ip: String
    var onEvent: ((String) -> Void)?
    var onProgress: ((Int, String) -> Void)?
    private var reqSeq = UInt32(1000 + Int.random(in: 0..<60000))
    private var udp: NWConnection?
    private var tcpConn: NWConnection?
    private var useTcp = false
    private(set) var maxSize: UInt32 = 0
    private var curSlot = -1
    private let queue = DispatchQueue(label: "vehicle.mth1")

    init(ip: String) { self.ip = ip }

    struct Resp { var opcode: Int; var slot: Int; var status: Int
                  var req: UInt32; var offset: UInt32; var length: UInt32; var crc: UInt32; var payload: Data }

    private func packet(op: Int, slot: Int, off: UInt32, len: UInt32, crc: UInt32, payload: Data?) -> Data {
        var d = Data()
        d.append(contentsOf: [0x4D, 0x54, 0x48, 0x31, 1, UInt8(op), UInt8(slot & 0xFF), 0])
        for v in [reqSeq, off, len, crc] {
            d.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)])
        }
        if let p = payload { d.append(p) }
        return d
    }
    private func parse(_ d: Data) -> Resp? {
        guard d.count >= 24, d[0] == 0x4D, d[1] == 0x54, d[2] == 0x48, d[3] == 0x31 else { return nil }
        return Resp(opcode: Int(d[5]), slot: Int(d[6]), status: Int(d[7]),
                    req: d.u32le(8), offset: d.u32le(12), length: d.u32le(16), crc: d.u32le(20),
                    payload: Data(d.dropFirst(24)))
    }

    private func udpConn() -> NWConnection {
        if let u = udp { return u }
        let params = NWParameters.udp
        params.requiredInterfaceType = .wifi
        let c = NWConnection(host: NWEndpoint.Host(ip), port: 16869, using: params)
        c.start(queue: queue)
        udp = c
        return c
    }
    private func sendUdp(_ pkt: Data, expectOp: Int, timeout: TimeInterval, tries: Int) -> Resp? {
        let c = udpConn()
        for _ in 0..<tries {
            let sem = DispatchSemaphore(value: 0)
            var result: Resp?
            var finished = false
            c.send(content: pkt, completion: .contentProcessed { _ in })
            func receive() {
                c.receiveMessage { [weak self] data, _, _, _ in
                    guard let self = self, !finished else { return }
                    if let data = data, let r = self.parse(data),
                       r.opcode == (expectOp | 0x80), r.req == self.reqSeq {
                        result = r; finished = true; sem.signal()
                    } else { receive() }
                }
            }
            receive()
            if sem.wait(timeout: .now() + timeout) == .success, let r = result { return r }
            finished = true
        }
        return nil
    }
    private func tcpRequest(_ pkt: Data, expectOp: Int, timeout: TimeInterval, tries: Int) -> Resp? {
        for _ in 0..<max(1, tries) {
            if tcpConn == nil {
                let params = NWParameters.tcp
                params.requiredInterfaceType = .wifi
                let c = NWConnection(host: NWEndpoint.Host(ip), port: 16869, using: params)
                c.start(queue: queue)
                tcpConn = c
            }
            guard let c = tcpConn else { continue }
            var framed = Data()
            let n = UInt32(pkt.count)
            framed.append(contentsOf: [UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 24 & 0xFF)])
            framed.append(pkt)
            let sem = DispatchSemaphore(value: 0)
            var buf = Data(); var result: Resp?; var finished = false
            c.send(content: framed, completion: .contentProcessed { _ in })
            func receive() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
                    guard let self = self, !finished else { return }
                    if let data = data { buf.append(data) }
                    if buf.count >= 4 {
                        let len = Int(buf.u32le(0))
                        if len < 24 || len > 8192 { finished = true; sem.signal(); return }
                        if buf.count >= 4 + len {
                            if let r = self.parse(Data(buf[4..<(4 + len)])),
                               r.opcode == (expectOp | 0x80), r.req == self.reqSeq { result = r }
                            finished = true; sem.signal(); return
                        }
                    }
                    if isComplete || error != nil { finished = true; sem.signal(); return }
                    receive()
                }
            }
            receive()
            if sem.wait(timeout: .now() + timeout) == .success, let r = result { return r }
            finished = true
            c.cancel(); tcpConn = nil
        }
        return nil
    }
    func request(op: Int, slot: Int, off: UInt32, len: UInt32, crc: UInt32,
                 payload: Data?, timeout: TimeInterval, tries: Int) -> Resp? {
        let pkt = packet(op: op, slot: slot, off: off, len: len, crc: crc, payload: payload)
        var r: Resp?
        if !useTcp {
            r = sendUdp(pkt, expectOp: op, timeout: timeout, tries: tries)
            if r == nil && op == 1 { useTcp = true; onEvent?("UDP无响应，改TCP连接16869") }
        }
        if useTcp { r = tcpRequest(pkt, expectOp: op, timeout: timeout, tries: tries) }
        reqSeq += 1
        return r
    }
    func closeAll() { udp?.cancel(); udp = nil; tcpConn?.cancel(); tcpConn = nil }

    func check(_ r: Resp?, _ step: String) throws {
        guard let r = r else { throw LinkError.msg("\(step)没连上车机（无响应，已断开连接）") }
        if r.status != 0 {
            let why = ["", "请求错误", "车速未归零安全锁：停车静止后再刷", "主题槽位已满（最多8个，先在仪表删旧主题）",
                       "车机存储读写失败", "CRC校验失败，传输损坏请重试", "主题包被车机拒绝（格式不兼容）",
                       "车机正在刷固件，等它完成", "车机存储空间不足", "车机内存不足"]
            throw LinkError.msg("\(step)被车机拒绝：\(r.status < why.count ? why[r.status] : "错误码\(r.status)")")
        }
    }
    func hello() -> Bool {
        guard let r = request(op: 1, slot: 0, off: 0, len: 0, crc: 0, payload: nil, timeout: 1.5, tries: 3),
              r.status == 0 else { return false }
        maxSize = r.offset
        onEvent?("车机主题上限 \(r.offset) 字节，ABI v\(r.length)")
        if r.length != 1 { onEvent?("车机ABI版本是 v\(r.length)，不是本工具支持的 v1，刷主题可能被拒") }
        return r.length == 1
    }

    static func validateTheme(_ t: Data) -> String? {
        if t.count < 128 { return "文件太小，不是NTM1主题" }
        if t.count > 1048576 { return "超过1MiB上限" }
        if t[0] != 0x4E || t[1] != 0x54 || t[2] != 0x4D || t[3] != 0x31 { return "魔数不匹配，不是NTM1主题" }
        let hdrSize = Int(t[4]) | Int(t[5]) << 8
        let abi = Int(t[6]) | Int(t[7]) << 8
        if abi != 1 { return "ABI版本不是1（是\(abi)）" }
        if hdrSize < 128 || hdrSize > t.count { return "头长度异常" }
        if Int(t.u32le(8)) != t.count { return "文件长度与头声明不一致（可能下载不完整）" }
        var hdr = Data(t.prefix(hdrSize))
        for i in 16..<20 { hdr[i] = 0 }
        if crc32(hdr) != t.u32le(16) { return "头CRC校验不过，文件已损坏" }
        if crc32(t, hdrSize..<t.count) != t.u32le(12) { return "载荷CRC校验不过，文件已损坏" }
        return nil
    }

    func upload(_ data: Data) throws {
        if maxSize > 0 && UInt32(data.count) > maxSize {
            throw LinkError.msg("主题 \(data.count) 字节超过车机上限 \(maxSize) 字节（大主题需mios-tft v1.4.0+固件）")
        }
        let totalCrc = crc32(data)
        let slug = Data(data[28..<48])
        let begin = request(op: 16, slot: 1, off: 0, len: UInt32(data.count), crc: totalCrc,
                            payload: slug, timeout: 4, tries: 3)
        try check(begin, "开始上传")
        let slot = begin!.slot; curSlot = slot
        guard (0...7).contains(slot) else { throw LinkError.msg("车机分配的槽位异常：\(slot)") }
        onEvent?("车机分配主题槽位 \(slot)，开始传输")
        var off = 0, lastPct = -1
        onProgress?(0, "开始传输主题…")
        while off < data.count {
            var len = min(384, data.count - off)
            var chunk = Data(data[off..<(off + len)])
            var r: Resp?; var attempt = 0
            while true {
                attempt += 1
                r = request(op: 17, slot: slot, off: UInt32(off), len: UInt32(len),
                            crc: crc32(chunk), payload: chunk, timeout: 0.75, tries: 3)
                if let r = r, r.status == 0 { break }
                if let r = r, r.status != 5, r.status != 1 { try check(r, "数据传输") }
                if let r = r, Int(r.offset) > off, Int(r.offset) <= off + len { off = Int(r.offset); break }
                if attempt >= 8 { try check(r, "数据传输") }
                onEvent?("第 \(off / 384 + 1) 块传输校验未过，自动重试（\(attempt)/8）…")
                Thread.sleep(forTimeInterval: min(0.6, 0.12 * Double(attempt)))
                if let r = r, Int(r.offset) < off { off = Int(r.offset) }
                len = min(384, data.count - off)
                chunk = Data(data[off..<(off + len)])
            }
            if let r = r, r.status == 0 {
                if Int(r.offset) > off && Int(r.offset) <= off + len { off = Int(r.offset) }
                else if Int(r.offset) < off { off = Int(r.offset) }
                else { off += len }
            }
            let pct = off * 100 / data.count
            if pct != lastPct { lastPct = pct; onProgress?(pct, "上传主题 \(pct)%（\(off / 1024)/\(data.count / 1024) KB）") }
        }
        onProgress?(100, "传输完成，正在提交启用…")
        let commit = request(op: 18, slot: slot, off: 0, len: 0, crc: totalCrc,
                             payload: nil, timeout: 4, tries: 3)
        try check(commit, "提交启用")
        onEvent?("提交响应：安装槽位 \(commit!.offset)，激活槽位 \(commit!.slot)")
        if commit!.slot != slot {
            onEvent?("主题已安装但未激活，补发启用指令…")
            let sel = request(op: 32, slot: slot, off: 0, len: 0, crc: 0, payload: nil, timeout: 4, tries: 3)
            try check(sel, "启用主题")
            onEvent?("启用指令已确认，激活槽位 \(sel!.slot)")
        }
        var verified = false, foundSlot = -1
        if let list = try? listPaged(), list.status == 0, list.payload.count >= 512 {
            for s in 0..<8 {
                let base = s * 64
                if list.payload[base] != 0 && list.payload.u32le(base + 8) == totalCrc {
                    verified = true; foundSlot = s; break
                }
            }
            onEvent?("目录核验：激活槽位 \(list.slot)，本主题在槽位 \(foundSlot)")
        }
        onEvent?(verified && foundSlot == slot
                 ? "目录核验通过：车机目录里已找到本主题（槽位\(slot)）"
                 : "提交成功，但目录核验没完全对上，请看仪表是否已切换；没切换可重试或切回内置主题")
        closeAll()
    }
    func abort() {
        if curSlot < 0 { return }
        _ = request(op: 19, slot: curSlot, off: 0, len: 0, crc: 0, payload: nil, timeout: 0.6, tries: 1)
        closeAll()
    }
    func listPaged() throws -> Resp {
        guard let r = request(op: 2, slot: 0, off: 0, len: 4, crc: 0, payload: nil, timeout: 2, tries: 3) else {
            throw LinkError.msg("读取车机主题列表没连上车机（无响应）")
        }
        if r.status != 0 || r.payload.count >= 512 { return r }
        if r.payload.count >= 256,
           let r2 = request(op: 2, slot: 0, off: 4, len: 4, crc: 0, payload: nil, timeout: 2, tries: 3),
           r2.status == 0, r2.payload.count >= 256, r2.crc == r.crc, r2.slot == r.slot {
            var merged = r
            merged.payload = Data(r.payload.prefix(256)) + Data(r2.payload.prefix(256))
            return merged
        }
        return r
    }
    func slotList() throws -> SlotList {
        let list = try listPaged()
        try check(list, "读取车机主题列表")
        guard list.payload.count >= 512 else { throw LinkError.msg("车机目录不完整（分页未拼齐），重试或确认固件版本") }
        var slots: [SlotInfo] = []
        for s in 0..<8 {
            let base = s * 64
            slots.append(SlotInfo(slot: s, used: list.payload[base] != 0,
                                  verified: (list.payload[base + 3] & 1) != 0,
                                  size: list.payload.u32le(base + 4), crc: list.payload.u32le(base + 8),
                                  slug: list.payload.cstr(base + 12, 20),
                                  title: list.payload.cstr(base + 32, 32)))
        }
        var free: UInt32?
        if let fs = request(op: 48, slot: 0, off: 0, len: 0, crc: 0, payload: nil, timeout: 2, tries: 2),
           fs.status == 0, fs.payload.count >= 16 {
            free = fs.payload.u32le(4)
        }
        return SlotList(active: list.slot, seq: list.crc, slots: slots, free: free)
    }
    /// 启用/删除（op 32/33），删当前主题先切回内置，防呆参数同安卓
    func slotOp(op: Int, slot: Int, expectedCrc: UInt32) throws {
        if slot == 255 {
            try check(request(op: 32, slot: 255, off: 0, len: 0, crc: 0, payload: nil, timeout: 4, tries: 3), "切换主题")
            onEvent?("已切回内置默认主题")
            return
        }
        guard (0...7).contains(slot) else { throw LinkError.msg("槽位异常") }
        var dir = try listPaged(); try check(dir, "读取车机主题列表")
        guard dir.payload.count >= 512 else { throw LinkError.msg("车机目录不完整，点刷新重试") }
        guard dir.payload[slot * 64] != 0 else { throw LinkError.msg("槽位\(slot)已经没有主题了，列表已刷新") }
        var freshCrc = dir.payload.u32le(slot * 64 + 8)
        if expectedCrc != 0 && expectedCrc != freshCrc {
            throw LinkError.msg("槽位\(slot)的主题已经变了，列表已刷新，确认后再操作")
        }
        if op == 33 && dir.slot == slot {
            onEvent?("槽位\(slot)是当前主题，先切回内置默认再删除…")
            try check(request(op: 32, slot: 255, off: 0, len: 0, crc: 0, payload: nil, timeout: 4, tries: 3), "切回内置默认主题")
            dir = try listPaged(); try check(dir, "读取车机主题列表")
            guard dir.payload.count >= 512, dir.payload[slot * 64] != 0 else {
                throw LinkError.msg("已切回内置，但目录刷新异常，点刷新后再删")
            }
            freshCrc = dir.payload.u32le(slot * 64 + 8)
        }
        let tries: [(UInt32, UInt32, UInt32)] = [(dir.crc, 1, freshCrc), (dir.crc, 0, freshCrc), (0, 0, 0)]
        var r: Resp?
        for (i, t) in tries.enumerated() {
            r = request(op: op, slot: slot, off: t.0, len: t.1, crc: t.2, payload: nil, timeout: 4, tries: 3)
            if r == nil || r!.status != 1 { break }
            if i < tries.count - 1 { onEvent?("\(op == 32 ? "切换" : "删除")被车机拒绝（请求错误），换参数重试…") }
        }
        try check(r, op == 32 ? "切换主题" : "删除主题")
        onEvent?(op == 32 ? "已切换到槽位\(slot)的主题" : "已删除槽位\(slot)的主题")
    }
}
