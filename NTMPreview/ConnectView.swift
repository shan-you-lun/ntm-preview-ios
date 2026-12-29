import SwiftUI

// MARK: - 连接页（真功能）
//
// 第1步 CoreBluetooth 扫描配对认证（Protocol2，首次按绿键）；
// 第2步 NEHotspotConfiguration 申请加入车机 Wi-Fi（系统弹确认），
// 失败引导去系统设置手动连；iOS 无 Wi-Fi Direct，这是苹果的路。
// 第3步 UDP MTH1 测试连通；红色刷当前主题真刷入；已刷入管理
// LIST/SELECT/DELETE。顶部 [刷主题][刷固件] 分段（默认刷主题），
// 刷固件四步向导见 FirmwareView.swift，与安卓 1.0.2 同步。

struct ConnectView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    @StateObject private var ble = VehicleBle()
    @StateObject private var fw = FirmwareStore()
    @State private var seg = 0   // 0 刷主题（默认） 1 刷固件

    @State private var showHelp = false
    @State private var confirmClear = false
    @State private var confirmFlash = false
    @State private var showSuccess = false
    @State private var open1 = true
    @State private var open2 = true
    @State private var open3 = true
    @State private var logShown = false
    @State private var wifiJoined = false
    @State private var wifiJoining = false
    @State private var linked = false
    @State private var flashPct = -1
    @State private var flashMsg = ""
    @State private var working = false
    @State private var flashCountFile = ""   // 正在刷入的广场 file，成功计一次后清空防重复
    @State private var slotList: SlotList?
    @State private var deleteSlot: SlotInfo?
    @AppStorage("vehicleIP") private var ipText = "192.168.1.1"

    var body: some View {
        let pal = store.pal
        ScrollView {
            VStack(spacing: 0) {
                PageTitle(pal: pal, title: "连接车辆", sub: "手动分步 · 刷主题 / 刷固件一站式") {
                    Button { showHelp = true } label: {
                        Text("!").font(.system(size: 18, weight: .heavy))
                            .foregroundColor(pal.clean ? pal.acc : pal.gold).frame(width: 36, height: 36)
                            .glass(pal, radius: 18)
                    }.buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    SegButton(pal: pal, title: "刷主题", on: seg == 0) { seg = 0 }
                    SegButton(pal: pal, title: "刷固件", on: seg == 1) { seg = 1 }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)

                if seg == 1 {
                    FirmwareWizard(store: store, fw: fw, ble: ble,
                                   ip: ipText.trimmingCharacters(in: .whitespaces)) {
                        seg = 0
                    }
                    .withFirmwareSheets()
                } else {

                HStack(spacing: 0) {
                    stepDot(pal: pal, n: 1, label: "蓝牙配对", current: !ble.authed, done: ble.authed)
                    stepLine(pal: pal, done: ble.authed)
                    stepDot(pal: pal, n: 2, label: "连车机Wi-Fi", current: ble.authed && !wifiJoined, done: wifiJoined)
                    stepLine(pal: pal, done: wifiJoined)
                    stepDot(pal: pal, n: 3, label: "测试连通", current: wifiJoined && !linked, done: linked)
                }
                .padding(.horizontal, 18).padding(.vertical, 8)

                if !ble.lastVehicleName.isEmpty {
                    AppCard(pal: pal) {
                        Text("上次的车").font(.system(size: 16, weight: .bold)).foregroundColor(pal.txt)
                        Spacer().frame(height: 4)
                        Text(ble.lastVehicleName).font(.system(size: 13)).foregroundColor(pal.sub)
                        Spacer().frame(height: 8)
                        BigButton(pal: pal, title: ble.busy ? "连接中…" : "一键重连", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black, enabled: !ble.busy) {
                            ble.reconnectLast()
                        }
                    }
                }

                HStack {
                    Text(store.connectStatus).font(.system(size: 14))
                        .foregroundColor(pal.light ? pal.txt : Color(hex: 0xE8F4FF)).lineSpacing(4)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .glass(pal, radius: 12)
                .padding(.horizontal, 14).padding(.vertical, 6)

                // 第 1 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "1. 蓝牙连接与配对", open: open1, done: ble.authed) { open1.toggle() }
                    if open1 {
                        Spacer().frame(height: 8)
                        HStack(spacing: 8) {
                            BigButton(pal: pal, title: ble.scanning ? "扫描中…" : "扫描车辆", bg: pal.acc,
                                      fg: pal.light ? Color.white : Color.black, enabled: !ble.busy) {
                                ble.scan()
                            }
                            BigButton(pal: pal, title: "清除配对密钥", bg: pal.acc,
                                      fg: pal.light ? Color.white : Color.black) {
                                confirmClear = true
                            }
                        }
                        if !ble.devices.isEmpty {
                            Spacer().frame(height: 8)
                            ForEach(ble.devices.prefix(12)) { d in
                                Button { ble.connect(device: d) } label: {
                                    HStack {
                                        Text(d.name.isEmpty ? "（无名设备）" : d.name)
                                            .font(.system(size: 15, weight: d.ninebot ? .bold : .regular))
                                            .foregroundColor(pal.txt).lineLimit(1)
                                        if d.ninebot {
                                            Text("九号车辆").font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 7).padding(.vertical, 2)
                                                .background(Capsule().fill(pal.green))
                                        }
                                        Spacer()
                                        Text("\(d.rssi) dBm").font(.system(size: 12)).foregroundColor(pal.sub)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .glass(pal, radius: 12)
                                }
                                .buttonStyle(.plain)
                                .disabled(ble.busy)
                                .padding(.vertical, 3)
                            }
                        }
                        if ble.busy {
                            stepProgress(pal: pal, label: ble.scanning ? "扫描车辆中…" : "蓝牙配对认证中…")
                        }
                        Spacer().frame(height: 6)
                        Text("优先显示九号车辆，车名多是序列号样式，认准信号最强的。首次配对仪表弹确认时按车把绿色键（60秒内）。")
                            .font(.system(size: 13)).foregroundColor(pal.sub).lineSpacing(4)
                    }
                }

                // 第 2 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "2. 连接车机 Wi-Fi", open: open2, done: wifiJoined) { open2.toggle() }
                    if open2 {
                        Spacer().frame(height: 8)
                        if !ble.ssid.isEmpty {
                            Text("车机Wi-Fi：\(ble.ssid)").font(.system(size: 14, weight: .semibold))
                                .foregroundColor(pal.txt)
                            Spacer().frame(height: 8)
                        }
                        BigButton(pal: pal, title: "加入车机 Wi-Fi", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black, enabled: !ble.ssid.isEmpty) {
                            joinWifi()
                        }
                        Spacer().frame(height: 8)
                        BigButton(pal: pal, title: "去系统设置手动连", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black) {
                            VehicleWifi.openWifiSettings()
                        }
                        if wifiJoining {
                            stepProgress(pal: pal, label: "加入车机 Wi-Fi 中…")
                        }
                        Spacer().frame(height: 6)
                        Text(ble.ssid.isEmpty
                             ? "先完成第1步蓝牙认证，认证成功会自动读出车机Wi-Fi名称和密码（同时唤醒车机Wi-Fi）。"
                             : "点「加入」后系统会弹确认，点加入即可。没弹或失败就去系统设置→无线局域网手动连上面这个名称，连上回这里做第3步。")
                            .font(.system(size: 13)).foregroundColor(pal.sub).lineSpacing(4)
                    }
                }

                // 第 3 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "3. 测试连通", open: open3, done: linked) { open3.toggle() }
                    if open3 {
                        Spacer().frame(height: 8)
                        HStack(spacing: 8) {
                            Text("车机IP").font(.system(size: 14)).foregroundColor(pal.sub)
                            TextField("如 192.168.1.1", text: $ipText)
                                .font(.system(size: 15)).foregroundColor(pal.txt)
                                .keyboardType(.decimalPad).autocapitalization(.none)
                                .disableAutocorrection(true)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .glass(pal, radius: 12)
                        if !store.pendingFlashName.isEmpty {
                            Text("待刷主题：「\(store.pendingFlashName)」，连通后点下面红色「刷当前主题」")
                                .font(.system(size: 13)).foregroundColor(pal.sub).padding(.vertical, 6)
                        }
                        Spacer().frame(height: 8)
                        BigButton(pal: pal, title: working ? "处理中…" : "测试连通", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black, enabled: !working) {
                            testLink()
                        }
                        if working {
                            stepProgress(pal: pal, label: "测试连通中…")
                        }
                    }
                }

                // 红色刷当前主题
                Button {
                    if store.currentData == nil {
                        store.toast("先在主页选择或预览一个主题，或在主题详情里点「刷入仪表」")
                    } else if !linked {
                        store.toast("先完成上面三步连通车机，再刷")
                    } else {
                        confirmFlash = true
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("刷当前主题").font(.system(size: 17, weight: .heavy)).foregroundColor(.white)
                        Text(flashSubtitle).font(.system(size: 12))
                            .foregroundColor(Color.white.opacity(0.88)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(pal.clean
                              ? LinearGradient(colors: [Color(hex: 0xD70015), Color(hex: 0xD70015)],
                                               startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [Color(hex: 0xFF6B5E), Color(hex: 0xE53935), Color(hex: 0xB71C1C)],
                                               startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(pal.clean
                                      ? LinearGradient(colors: [Color(hex: 0xD70015), Color(hex: 0xD70015)],
                                                       startPoint: .top, endPoint: .bottom)
                                      : LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.10)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: Color(hex: 0xE53935).opacity(pal.clean ? 0.18 : 0.35), radius: 10, x: 0, y: 5)
                }
                .buttonStyle(PressScaleStyle())
                .padding(.horizontal, 14).padding(.vertical, 4)

                if flashPct >= 0 {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(flashMsg).font(.system(size: 13, weight: .semibold)).foregroundColor(pal.txt)
                            Spacer()
                            Text("\(flashPct)%").font(.system(size: 13)).foregroundColor(pal.sub)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(pal.card2).frame(height: 8)
                                Capsule().fill(pal.green)
                                    .frame(width: geo.size.width * CGFloat(flashPct) / 100, height: 8)
                            }
                        }.frame(height: 8)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 6)
                }

                // 已刷入管理
                if let list = slotList {
                    AppCard(pal: pal) {
                        HStack {
                            Text("车机已装主题").font(.system(size: 16, weight: .bold)).foregroundColor(pal.txt)
                            Spacer()
                            Button("刷新") { refreshSlots(manual: true) }
                                .font(.system(size: 14)).foregroundColor(pal.acc)
                        }
                        Spacer().frame(height: 6)
                        ForEach(list.slots.filter { $0.used }) { s in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title.isEmpty ? s.slug : s.title)
                                        .font(.system(size: 15, weight: .semibold)).foregroundColor(pal.txt).lineLimit(1)
                                    Text("槽位\(s.slot) · \(s.size / 1024) KB\(list.active == s.slot ? " · 使用中" : "")")
                                        .font(.system(size: 12)).foregroundColor(pal.sub)
                                }
                                Spacer()
                                if list.active != s.slot {
                                    Button("启用") { slotOp(op: 32, slot: s) }
                                        .font(.system(size: 14, weight: .bold)).foregroundColor(pal.acc)
                                }
                                Button("删除") { deleteSlot = s }
                                    .font(.system(size: 14)).foregroundColor(pal.red)
                            }
                            .padding(.vertical, 7)
                        }
                        if list.slots.allSatisfy({ !$0.used }) {
                            Text("车机里还没有刷入的主题").font(.system(size: 13)).foregroundColor(pal.sub)
                        }
                        Spacer().frame(height: 6)
                        BigButton(pal: pal, title: "切回内置默认主题", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black, enabled: !working) {
                            slotOp(op: 32, slot: SlotInfo(slot: 255, used: true, verified: false, size: 0, crc: 0, slug: "", title: "内置"))
                        }
                    }
                }

                // 日志
                HStack {
                    Button(logShown ? "收起详情 ▴" : "查看详情 ▾") {
                        withAnimation(.easeInOut(duration: 0.2)) { logShown.toggle() }
                    }.font(.system(size: 14)).foregroundColor(pal.acc)
                    Spacer()
                    if !store.connectLog.isEmpty {
                        Button("清除日志") { store.clearConnectLog(); store.toast("日志已清除") }
                            .font(.system(size: 14)).foregroundColor(pal.red)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .glass(pal, radius: 10)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)

                if logShown {
                    HStack {
                        Text(store.connectLog.isEmpty ? "（暂无日志）" : store.connectLog)
                            .font(.system(size: 12)).foregroundColor(pal.sub)
                            .lineSpacing(4).textSelection(.enabled)
                        Spacer()
                    }.padding(.horizontal, 18).padding(.bottom, 16)
                }
                Spacer().frame(height: 96)
                }
            }
            .pageWidthCap()
        }
        .onAppear { wireBle() }
        .alert("连接说明", isPresented: $showHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("第一次连接：仪表开机、车辆静止，手机靠近车把。第1步扫描选你的车，首次配对仪表弹确认时按一下车把绿色键（60秒内），密钥保存在本机，下次自动登录。认证成功自动读出车机Wi-Fi，第2步点加入（系统弹确认点加入），第3步测试连通后点红色「刷当前主题」。\n搜不到车：划掉九号App后台、仪表重启再试。刷固件在顶部「刷固件」页：先完成蓝牙配对和车机Wi-Fi连接，再检测仪表、下载官方固件，版本电量不对软件会拦下。")
        }
        .alert("清除配对密钥", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("确定") { ble.clearPairing() }
        } message: { Text("清除本机保存的配对密钥？下次连接要重新临时配对（按绿键确认）。") }
        .alert("刷入主题", isPresented: $confirmFlash) {
            Button("取消", role: .cancel) {}
            Button("确定") { flash() }
        } message: {
            Text("刷入主题「\(store.pendingFlashName.isEmpty ? store.currentName : store.pendingFlashName)」？车辆保持静止、仪表供电。")
        }
        .alert("🎉 恭喜刷入成功", isPresented: $showSuccess) {
            Button("好的", role: .cancel) {}
        } message: { Text("主题已刷入并启用，看仪表是否切换。已断开与车机的连接。") }
        .alert("删除主题", isPresented: Binding(get: { deleteSlot != nil }, set: { if !$0 { deleteSlot = nil } })) {
            Button("取消", role: .cancel) { deleteSlot = nil }
            Button("删除", role: .destructive) {
                if let s = deleteSlot { slotOp(op: 33, slot: s) }
                deleteSlot = nil
            }
        } message: { Text("删除槽位\(deleteSlot?.slot ?? 0)的主题「\(deleteSlot?.title ?? "")」？") }
    }

    private var flashSubtitle: String {
        let name = store.pendingFlashName.isEmpty ? store.currentName : store.pendingFlashName
        if name.isEmpty { return "先在主题商店选一个主题点「刷入仪表」" }
        return linked ? "待刷：「\(name)」 · 已连通，点这里刷入" : "待刷：「\(name)」 · 先连通车机"
    }

    private func wireBle() {
        fw.onToast = { [weak store] msg in store?.toast(msg) }
        fw.onLog = { [weak store] msg in store?.appendConnectLog(msg) }
        if !fw.listLoaded && fw.listError.isEmpty { fw.loadList() }
        ble.onEvent = { [weak store] msg in store?.appendConnectLog(msg) }
        ble.onStatus = { [weak store] msg in store?.connectStatus = msg }
        // ConnectView 是 struct，不能 [weak self]；闭包捕获值拷贝，
        // @State/@AppStorage 底层存储共享，赋值仍生效
        ble.onAuthed = { ssid, _, ip in
            ipText = ip
            if !ssid.isEmpty { joinWifi() }
        }
    }
    private func joinWifi() {
        wifiJoining = true
        store.connectStatus = "正在加入车机Wi-Fi「\(ble.ssid)」…"
        VehicleWifi.join(ssid: ble.ssid, pass: ble.wifiPass) { ok, msg in
            DispatchQueue.main.async {
                self.wifiJoining = false
                self.wifiJoined = ok
                self.store.connectStatus = msg
                self.store.appendConnectLog(msg)
                if ok { self.testLink() }
            }
        }
    }
    private func makeClient() -> Mth1 {
        let c = Mth1(ip: ipText.trimmingCharacters(in: .whitespaces))
        c.onEvent = { [weak store] msg in
            DispatchQueue.main.async { store?.appendConnectLog(msg) }
        }
        c.onProgress = { pct, msg in
            DispatchQueue.main.async { self.flashPct = pct; self.flashMsg = msg }
        }
        return c
    }
    private func testLink() {
        let ip = ipText.trimmingCharacters(in: .whitespaces)
        guard ip.range(of: "^\\d{1,3}(\\.\\d{1,3}){3}$", options: .regularExpression) != nil else {
            store.connectStatus = "IP格式不对：填车机IP，如 192.168.1.1"; return
        }
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let c = makeClient()
            let ok = c.hello()
            DispatchQueue.main.async {
                working = false
                linked = ok
                store.vehicleLinked = ok
                wifiJoined = wifiJoined || ok
                store.connectStatus = ok ? "连通成功：车机主题服务有响应，可以刷主题了"
                    : "无响应：确认已连上车机Wi-Fi（系统设置里看）、固件是mios-tft、IP正确"
                store.appendConnectLog(store.connectStatus)
            }
            if ok { refreshSlots(manual: false) }
            c.closeAll()
        }
    }
    private func flash() {
        guard let data = store.currentData else { return }
        if let bad = Mth1.validateTheme(data) {
            store.connectStatus = "主题文件校验不过：\(bad)"; return
        }
        // 刷入成功计使用次数：待刷广场主题优先，否则当前广场主题；本地主题不计（同安卓）
        flashCountFile = !store.pendingFlashFile.isEmpty
            && plaza.themes.contains(where: { $0.file == store.pendingFlashFile })
            ? store.pendingFlashFile
            : (plaza.themes.contains(where: { $0.file == store.currentFile })
               ? store.currentFile : "")
        working = true; flashPct = 0; flashMsg = "准备刷入…"
        let name = store.pendingFlashName.isEmpty ? store.currentName : store.pendingFlashName
        DispatchQueue.global(qos: .userInitiated).async {
            let c = makeClient()
            do {
                guard c.hello() else { throw LinkError.msg("车机16869无响应：确认已连车机Wi-Fi、IP正确") }
                try c.upload(data)
                ble.disconnect()
                DispatchQueue.main.async {
                    working = false; flashPct = -1; linked = false; wifiJoined = false
                    store.vehicleLinked = false
                    store.connectStatus = "主题刷入完成：已上传并启用「\(name)」，已断开连接，请看仪表是否切换"
                    store.appendConnectLog(store.connectStatus)
                    if !flashCountFile.isEmpty {
                        PlazaWrite.recordUse(file: flashCountFile, kind: "flash")
                        flashCountFile = ""
                    }
                    showSuccess = true
                }
            } catch {
                c.abort()
                DispatchQueue.main.async {
                    working = false; flashPct = -1
                    store.connectStatus = "刷主题失败：\(error.localizedDescription)。可切回内置主题恢复"
                    store.appendConnectLog(store.connectStatus)
                }
            }
        }
    }
    private func refreshSlots(manual: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            let c = makeClient()
            do {
                guard c.hello() else { throw LinkError.msg("没连上车机") }
                let list = try c.slotList()
                DispatchQueue.main.async { slotList = list }
            } catch {
                if manual {
                    DispatchQueue.main.async {
                        store.connectStatus = "刷新没成：\(error.localizedDescription)"
                        store.appendConnectLog(store.connectStatus)
                    }
                }
            }
            c.closeAll()
        }
    }
    private func slotOp(op: Int, slot: SlotInfo) {
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let c = makeClient()
            do {
                guard c.hello() else { throw LinkError.msg("没连上车机：确认已连车机Wi-Fi") }
                try c.slotOp(op: op, slot: slot.slot, expectedCrc: slot.crc)
                let list = try c.slotList()
                DispatchQueue.main.async {
                    working = false; slotList = list
                    store.connectStatus = op == 33 ? "已删除槽位\(slot.slot)的主题" : "已切换主题，看仪表"
                    store.appendConnectLog(store.connectStatus)
                }
            } catch {
                DispatchQueue.main.async {
                    working = false
                    store.connectStatus = "操作失败：\(error.localizedDescription)"
                    store.appendConnectLog(store.connectStatus)
                }
            }
            c.closeAll()
        }
    }

    private func stepDot(pal: Palette, n: Int, label: String, current: Bool, done: Bool) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(done ? pal.green
                              : (current ? (pal.clean ? pal.acc : Palette.goldMain) : pal.card2))
                    .frame(width: 34, height: 34)
                Text(done ? "✓" : "\(n)").font(.system(size: 15, weight: .bold))
                    .foregroundColor(pal.clean && (done || current) ? Color.white
                                     : (done || current ? Color.black : pal.sub))
            }
            Text(label).font(.system(size: 11, weight: current ? .bold : .regular))
                .foregroundColor(done ? pal.green
                                 : (pal.clean ? (current ? pal.txt : pal.sub)
                                    : (current ? Palette.goldLight : pal.sub)))
        }
    }

    /// 连接步骤线 = 动态进度条：当前步骤持续流动，完成变绿；
    /// 最后一步完成时两条线与三个圆点全部变绿（同安卓 StepLine）。
    private func stepLine(pal: Palette, done: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: done)) { timeline in
            GeometryReader { geo in
                let w = geo.size.width
                let phase = timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 1.1) / 1.1
                let band = w * 0.38
                let x = -band + (w + band) * CGFloat(phase)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(pal.clean ? Color(hex: 0xC7C7CC) : pal.sub.opacity(0.45))
                    if done {
                        Capsule().fill(pal.green)
                    } else {
                        Capsule().fill(pal.acc.opacity(0.18))
                        Capsule()
                            .fill(LinearGradient(
                                colors: [Color.clear, pal.acc.opacity(0.55),
                                         Color.white.opacity(0.95), pal.acc.opacity(0.55),
                                         Color.clear],
                                startPoint: .leading, endPoint: .trailing))
                            .frame(width: band)
                            .offset(x: x)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 6).padding(.bottom, 18)
    }

    /// 每步自己的进度条（放在各自步骤下面）：流动光带表示进行中
    private func stepProgress(pal: Palette, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 13, weight: .bold)).foregroundColor(pal.txt)
            TimelineView(.animation(minimumInterval: 1.0 / 120.0)) { timeline in
                GeometryReader { geo in
                    let w = geo.size.width
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.1) / 1.1
                    let band = w * 0.38
                    let x = -band + (w + band) * CGFloat(phase)
                    ZStack(alignment: .leading) {
                        Capsule().fill(pal.clean ? Color(hex: 0xE5E5EA) : pal.card2)
                        Capsule().fill(pal.acc.opacity(0.25))
                        Capsule()
                            .fill(LinearGradient(
                                colors: [Color.clear, pal.acc.opacity(0.7),
                                         Color.white.opacity(0.95), pal.acc.opacity(0.7),
                                         Color.clear],
                                startPoint: .leading, endPoint: .trailing))
                            .frame(width: band)
                            .offset(x: x)
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
            }
        }
        .padding(.top, 10)
    }

    private func stepHead(pal: Palette, title: String, open: Bool, done: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(pal.txt)
                if done {
                    Text("✓ 已完成").font(.system(size: 13, weight: .bold)).foregroundColor(pal.green)
                }
                Spacer()
                Text(open ? "▴" : "▾").font(.system(size: 16)).foregroundColor(pal.sub)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
