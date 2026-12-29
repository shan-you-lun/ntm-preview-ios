import SwiftUI
import UniformTypeIdentifiers

// MARK: - 刷固件向导（4 步卡片，同安卓 UiFirmware.kt）

struct FirmwareWizard: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var fw: FirmwareStore
    var ble: VehicleBle
    var ip: String
    var goThemes: () -> Void

    @State private var showRisk = false
    @State private var showPicker = false
    @State private var logShown = false

    var body: some View {
        let pal = store.pal
        let advanced = store.advancedMode
        let detectOk = fw.probed && (advanced || fw.tftVersion == 0x025F) && fw.battery >= 30
        let fileOk = fw.fileData != nil && (advanced || fw.fileVerified)
        let gate = fw.gateReason(advanced: advanced)

        if !fw.interruptNote.isEmpty {
            AppCard(pal: pal) {
                Text("⚠ 上次刷固件未完成").font(.system(size: 15, weight: .bold))
                    .foregroundColor(pal.red)
                Spacer().frame(height: 4)
                Text(fw.interruptNote).font(.system(size: 13)).foregroundColor(pal.sub)
                    .lineSpacing(4)
                Spacer().frame(height: 8)
                BigButton(pal: pal, title: "仪表已确认正常，知道了", bg: pal.acc,
                          fg: pal.light ? Color.white : Color.black) {
                    fw.interruptNote = ""
                    UserDefaults.standard.removeObject(forKey: "fwFlashState")
                }
            }
        }

        // 第1步 检测仪表
        AppCard(pal: pal) {
            stepHead(pal: pal, title: "1. 检测仪表", done: detectOk)
            Spacer().frame(height: 6)
            Text(versionText(advanced: advanced))
                .font(.system(size: 14))
                .foregroundColor(fw.probed && fw.tftVersion != 0x025F && !advanced
                                 ? pal.red : pal.txt)
                .lineSpacing(4)
            Text(batteryText)
                .font(.system(size: 14))
                .foregroundColor(fw.probed && fw.battery < 30 ? pal.red : pal.txt)
                .lineSpacing(4)
            if !fw.probeDetail.isEmpty {
                Text(fw.probeDetail).font(.system(size: 12)).foregroundColor(pal.sub)
                    .lineSpacing(3)
            }
            Spacer().frame(height: 8)
            BigButton(pal: pal, title: fw.probing ? "检测中…" : "检测仪表", bg: pal.acc,
                      fg: pal.light ? Color.white : Color.black,
                      enabled: !fw.probing && !fw.flashing) {
                probe()
            }
        }

        // 第2步 获取固件
        AppCard(pal: pal) {
            stepHead(pal: pal, title: "2. 获取固件", done: fileOk)
            // 发烧友本地文件入口放卡片顶部：开启高级模式回来第一眼就能看到
            if advanced {
                Spacer().frame(height: 8)
                Text("高级模式 · 本地固件").font(.system(size: 14, weight: .bold))
                    .foregroundColor(pal.red)
                Text("刷自己做的 .bin：可跳过版本检查，电量检查不跳。非官方包只能粗检，风险自担，先备好回滚包。")
                    .font(.system(size: 12)).foregroundColor(pal.sub).lineSpacing(3)
                Spacer().frame(height: 6)
                BigButton(pal: pal, title: "选择本地固件文件", bg: pal.red, fg: .white,
                          enabled: !fw.flashing) { showPicker = true }
                Spacer().frame(height: 10)
            }
            Spacer().frame(height: 6)
            if !fw.listError.isEmpty {
                Text(fw.listError).font(.system(size: 13)).foregroundColor(pal.red)
                Spacer().frame(height: 8)
                BigButton(pal: pal, title: "刷新清单", bg: pal.acc,
                          fg: pal.light ? Color.white : Color.black) { fw.loadList() }
            } else if let entry = fw.fwEntry {
                Text(entry.name).font(.system(size: 15, weight: .bold)).foregroundColor(pal.txt)
                Text(String(format: "大小 %.2f MB · 适用仪表 TFT %@",
                            Double(entry.size) / 1048576, entry.tftRequired))
                    .font(.system(size: 13)).foregroundColor(pal.sub)
                Text("文件从官方发布页下载，下载后自动校验，校验不对不让刷。本软件不内置固件。")
                    .font(.system(size: 12)).foregroundColor(pal.sub).lineSpacing(3)
                Spacer().frame(height: 8)
                if fw.downloading {
                    HStack {
                        Text(fw.dlLabel).font(.system(size: 13, weight: .bold))
                            .foregroundColor(pal.txt)
                        Spacer()
                        Text("\(max(fw.dlPct, 0))%").font(.system(size: 13))
                            .foregroundColor(pal.sub)
                    }
                    Spacer().frame(height: 4)
                    progressBar(pal: pal, pct: max(fw.dlPct, 0), color: pal.acc)
                    Spacer().frame(height: 4)
                    Text(fw.dlText).font(.system(size: 12)).foregroundColor(pal.sub)
                } else {
                    BigButton(pal: pal, title: "一键下载官方固件", bg: pal.acc,
                              fg: pal.light ? Color.white : Color.black,
                              enabled: !fw.flashing) { fw.download(entry) }
                    Spacer().frame(height: 8)
                    HStack(spacing: 8) {
                        BigButton(pal: pal, title: "去官方发布页", bg: .white, fg: .black,
                                  height: 44) { openUrl(entry.releaseUrl) }
                        BigButton(pal: pal, title: "导入已下载文件", bg: .white, fg: .black,
                                  height: 44) { showPicker = true }
                    }
                    Text("导入的文件同样要过官方校验，校验不对普通模式不放行。")
                        .font(.system(size: 12)).foregroundColor(pal.sub)
                }
            } else {
                Text("正在读取固件清单…").font(.system(size: 13)).foregroundColor(pal.sub)
            }

            // 回滚入口
            if let rollback = fw.rollbackEntry {
                Spacer().frame(height: 10)
                Text("刷坏了想回原厂？").font(.system(size: 14, weight: .bold))
                    .foregroundColor(pal.txt)
                Text("一键下载官方回滚包，校验通过后按上面步骤刷回原厂。回滚包在官方刷机工具包里，软件会自动取出来，你不用自己找是哪个文件。")
                    .font(.system(size: 12)).foregroundColor(pal.sub).lineSpacing(3)
                Spacer().frame(height: 6)
                BigButton(pal: pal, title: "一键下载回滚包", bg: pal.acc,
                          fg: pal.light ? Color.white : Color.black,
                          enabled: !fw.downloading && !fw.flashing) { fw.download(rollback) }
                Spacer().frame(height: 8)
                BigButton(pal: pal, title: "去官方发布页", bg: .white, fg: .black,
                          height: 44) { openUrl(rollback.releaseUrl) }
            }

            // 已选文件状态
            if fw.fileData != nil {
                Spacer().frame(height: 10)
                Text("已选文件：\(fw.fileName)").font(.system(size: 13))
                    .foregroundColor(pal.txt).lineLimit(1)
                Text("大小 \(fw.fileSize) 字节 · SHA-256 \(String(fw.fileSha.prefix(16)))…")
                    .font(.system(size: 12)).foregroundColor(pal.sub)
                Text(fw.fileVerified ? "✓ 官方包，校验通过" : "⚠ 非官方包，与官方清单不一致，风险自担")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(fw.fileVerified ? pal.green : pal.red)
            }
        }

        // 第3步 风险确认（短卡片；全文在点「开始刷入」时弹窗）
        AppCard(pal: pal) {
            stepHead(pal: pal, title: "3. 风险确认", done: fw.riskAck)
            Spacer().frame(height: 6)
            Text(fw.riskAck ? "已确认风险，可以刷入 ✓"
                 : "刷固件有变砖风险。点下面「开始刷入」会弹出风险提示，看清、勾选确认后再刷。")
                .font(.system(size: 13)).foregroundColor(pal.sub).lineSpacing(4)
        }

        // 第4步 刷入
        AppCard(pal: pal) {
            stepHead(pal: pal, title: "4. 刷入", done: fw.flashDone == true)
            Spacer().frame(height: 6)
            if let gate = gate, !fw.flashing, fw.flashDone != true {
                Text(gate).font(.system(size: 13)).foregroundColor(pal.red).lineSpacing(4)
                Spacer().frame(height: 8)
            }
            BigButton(pal: pal,
                      title: fw.flashing ? "刷入中，别关软件…"
                          : (fw.flashDone == true ? "刷入完成 ✓" : "开始刷入"),
                      bg: pal.red, fg: .white,
                      enabled: !fw.flashing && gate == nil) { showRisk = true }
            if fw.flashPct >= 0 {
                Spacer().frame(height: 10)
                HStack {
                    Text(fw.flashStage).font(.system(size: 13, weight: .bold))
                        .foregroundColor(pal.txt)
                    Spacer()
                    Text("\(fw.flashPct)%").font(.system(size: 13)).foregroundColor(pal.sub)
                }
                Spacer().frame(height: 4)
                progressBar(pal: pal, pct: fw.flashPct, color: pal.green)
                Spacer().frame(height: 4)
                Text(fw.flashLog.isEmpty ? "准备刷入…" : fw.flashLog)
                    .font(.system(size: 12)).foregroundColor(pal.sub).lineLimit(1)
                Spacer().frame(height: 6)
                Button(logShown ? "收起日志 ▴" : "查看日志 ▾") { logShown.toggle() }
                    .font(.system(size: 13)).foregroundColor(pal.acc)
                if logShown {
                    Text(store.connectLog.isEmpty ? "（暂无日志）" : store.connectLog)
                        .font(.system(size: 12)).foregroundColor(pal.sub).lineSpacing(3)
                        .padding(.top, 6)
                }
            }
            if fw.flashDone == true {
                Spacer().frame(height: 8)
                Text("仪表重启后，重新连接车辆就可以刷主题了。")
                    .font(.system(size: 13)).foregroundColor(pal.sub)
                Spacer().frame(height: 6)
                BigButton(pal: pal, title: "去刷主题", bg: pal.acc,
                          fg: pal.light ? Color.white : Color.black) { goThemes() }
            }
        }

        // 注明来处（页脚醒目位置）
        AppCard(pal: pal) {
            Text("注明来处").font(.system(size: 14, weight: .bold)).foregroundColor(pal.txt)
            Spacer().frame(height: 4)
            Text(fw.attribution.isEmpty ? FW_ATTRIBUTION : fw.attribution)
                .font(.system(size: 13)).foregroundColor(pal.sub).lineSpacing(4)
            Text("本软件与九号公司、小米公司无隶属或授权关系；刷固件风险由操作者自己承担。")
                .font(.system(size: 12)).foregroundColor(pal.sub).lineSpacing(3)
            Spacer().frame(height: 6)
            Button("原作者仓库：\(FW_REPO_URL)") { openUrl(FW_REPO_URL) }
                .font(.system(size: 12)).foregroundColor(pal.acc)
                .multilineTextAlignment(.leading)
        }
        Spacer().frame(height: 96)
    }

    private func versionText(advanced: Bool) -> String {
        if !fw.probed {
            return "先在「刷主题」页完成蓝牙配对连接，再点检测。只读仪表版本和电量，不写任何东西。"
        }
        if fw.tftVersion == 0x025F { return "仪表版本：2.5.15 ✓" }
        if fw.tftVersion > 0 {
            return "仪表版本：\(FirmwareKit.formatVersion(fw.tftVersion))，不是 2.5.15"
                + (advanced ? "（高级模式可跳过版本检查）"
                            : "，不能刷这个固件，先在官方App升级到 2.5.15")
        }
        return "仪表版本：没读到" + (advanced ? "（高级模式可跳过版本检查）" : "，普通模式不能刷")
    }
    private var batteryText: String {
        if !fw.probed { return "车辆电量：还没检测" }
        if fw.battery >= 30 { return "车辆电量：\(fw.battery)% ✓" }
        if fw.battery >= 0 { return "车辆电量：\(fw.battery)%，低于 30% 不能刷，先充电" }
        return "车辆电量：没读到，不能刷"
    }

    private func probe() {
        if fw.probing { return }
        fw.probing = true
        fw.probeDetail = "检测中…（只读寄存器，不写任何东西）"
        ble.probeFirmware { ver, bat, port, detail in
            DispatchQueue.main.async {
                fw.probing = false; fw.probed = true
                fw.tftVersion = ver; fw.battery = bat; fw.otaPort = port
                fw.probeDetail = detail
            }
        }
    }

    private func openUrl(_ s: String) {
        if let url = URL(string: s.isEmpty ? FW_REPO_URL : s) {
            UIApplication.shared.open(url)
        }
    }

    private func stepHead(pal: Palette, title: String, done: Bool) -> some View {
        HStack {
            Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(pal.txt)
            Spacer()
            if done {
                Text("✓ 已完成").font(.system(size: 13, weight: .bold))
                    .foregroundColor(pal.green)
            }
        }
    }
    private func progressBar(pal: Palette, pct: Int, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(pal.card2).frame(height: 10)
                Capsule().fill(color)
                    .frame(width: geo.size.width * CGFloat(min(max(pct, 0), 100)) / 100,
                           height: 10)
            }
        }.frame(height: 10)
    }
}

// MARK: - 风险确认弹窗 + 文件选择（挂在向导外层修饰）

extension FirmwareWizard {
    /// 在 ConnectView 里给向导套上弹窗与文件选择器。
    func withFirmwareSheets() -> some View {
        self
            .sheet(isPresented: $showRisk) {
                FwRiskSheet(store: store) {
                    fw.riskAck = true
                    fw.startFlash(ip: ip, advanced: store.advancedMode)
                }
            }
            .fileImporter(isPresented: $showPicker,
                          allowedContentTypes: [.data, .item],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        fw.accept(data: data, name: url.lastPathComponent,
                                  fromOfficial: false)
                    } else {
                        store.toast("文件读不出来，换个文件再试")
                    }
                case .failure:
                    store.toast("没选文件")
                }
            }
    }
}

/// 风险确认弹窗：点「开始刷入」才弹。全文 + 勾选 + 10 秒倒计时，确认后开始刷。
struct FwRiskSheet: View {
    @ObservedObject var store: ThemeStore
    var onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var countdown = 10
    @State private var ack = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("刷固件风险提示").font(.system(size: 20, weight: .heavy))
                        .foregroundColor(pal.txt)
                    Spacer().frame(height: 12)
                    Text(FW_DISCLAIMER).font(.system(size: 14)).foregroundColor(pal.txt)
                        .lineSpacing(5)
                    Spacer().frame(height: 12)
                    Button { ack.toggle() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: ack ? "checkmark.square.fill" : "square")
                                .font(.system(size: 22))
                                .foregroundColor(ack ? pal.acc : pal.sub)
                            Text("我已确认仪表版本与电量，风险自己承担")
                                .font(.system(size: 14)).foregroundColor(pal.txt)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Spacer().frame(height: 16)
                    BigButton(pal: pal,
                              title: countdown > 0 ? "我知道了，开始刷（\(countdown)）"
                                  : (!ack ? "勾选确认后才能刷" : "我知道了，开始刷"),
                              bg: pal.red, fg: .white,
                              enabled: ack && countdown == 0) {
                        dismiss()
                        onConfirm()
                    }
                    Spacer().frame(height: 8)
                    BigButton(pal: pal, title: "取消", bg: .white, fg: .black,
                              height: 44) { dismiss() }
                }
                .padding(.horizontal, 20).padding(.vertical, 18)
                .glass(pal, radius: 28, opaque: true)
                .padding(.horizontal, 16).padding(.vertical, 28)
            }
        }
        .onReceive(timer) { _ in if countdown > 0 { countdown -= 1 } }
    }
}

/// 高级模式开启确认：风险声明 + 10 秒倒计时。
struct AdvancedModeSheet: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.dismiss) private var dismiss
    @State private var countdown = 10
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("开启高级模式？").font(.system(size: 20, weight: .heavy))
                        .foregroundColor(pal.txt)
                    Spacer().frame(height: 12)
                    Text("""
                    高级模式给发烧友刷自己做的固件：
                    · 可以选本地 .bin 文件，跳过版本检查
                    · 电量低于 30% 仍然不让刷
                    · 自制固件可能让仪表开不了机（变砖），先备好回滚包
                    · 风险自己承担，与九号/小米公司无关
                    普通用户不要开。
                    """)
                    .font(.system(size: 14)).foregroundColor(pal.txt).lineSpacing(5)
                    Spacer().frame(height: 16)
                    BigButton(pal: pal,
                              title: countdown > 0 ? "我知道了（\(countdown)）" : "我知道了，开启",
                              bg: pal.red, fg: .white, enabled: countdown == 0) {
                        store.advancedMode = true
                        dismiss()
                        store.toast("高级模式已开：去连接页「刷固件」第2步顶部选本地文件")
                    }
                    Spacer().frame(height: 8)
                    BigButton(pal: pal, title: "取消", bg: .white, fg: .black,
                              height: 44) { dismiss() }
                }
                .padding(.horizontal, 20).padding(.vertical, 18)
                .glass(pal, radius: 28, opaque: true)
                .padding(.horizontal, 16).padding(.vertical, 28)
            }
        }
        .onReceive(timer) { _ in if countdown > 0 { countdown -= 1 } }
    }
}
