import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore

    @State private var showAppearance = false
    @State private var showAbout = false
    @State private var showCrash = false
    @State private var showFeedback = false
    @State private var showHomePicker = false
    @State private var showAdvanced = false
    @State private var updateMessage: String? = nil

    var body: some View {
        let pal = store.pal
        ScrollView {
            VStack(spacing: 0) {
                PageTitle(pal: pal, title: "设置", sub: "更新 · 音效 · 反馈")

                SectionTitle(pal: pal, text: "软件")
                AppCard(pal: pal, opaque: true) {
                    VStack(spacing: 8) {
                        setRow(pal: pal, icon: "arrow.triangle.2.circlepath",
                               iconBg: Color(hex: 0x16A34A), label: "检查更新",
                               value: "v\(appVersion)") {
                            checkUpdate()
                        }
                        setRow(pal: pal, icon: "music.note",
                               iconBg: Color(hex: 0xF5A623), label: "音效",
                               value: store.soundOn ? "开" : "关") {
                            store.soundOn.toggle()
                            if store.soundOn { store.sound.confirm() } else { store.sound.hornStop() }
                        }
                        setRow(pal: pal, icon: "slider.horizontal.3",
                               iconBg: Color(hex: 0x2563EB), label: "固件功能模拟",
                               value: "原生设置/车辆状态") {
                            store.goPage(0)
                            store.moreAction("9")
                            store.toast("固件模拟：原生设置与车辆状态由工具宿主数据驱动")
                        }
                        setRow(pal: pal, icon: "rectangle.on.rectangle",
                               iconBg: Color(hex: 0x7C3AED), label: "车机互联 CarPlay / CarLife 投屏",
                               value: "即将上线") {
                            store.toast("车机互联即将上线 · CarPlay / CarLife 投屏")
                        }
                        setRow(pal: pal, icon: "power",
                               iconBg: Color(hex: 0x059669), label: "首页主题",
                               value: store.homeThemeName.isEmpty ? "上次主题" : store.homeThemeName) {
                            showHomePicker = true
                        }
                        setRow(pal: pal, icon: "circle.lefthalf.filled",
                               iconBg: Color(hex: 0xF59E0B), label: "外观",
                               value: store.appearance.label) {
                            showAppearance = true
                        }
                        setRow(pal: pal, icon: "exclamationmark.triangle.fill",
                               iconBg: Color(hex: 0xE11D48), label: "免责声明",
                               value: "刷主题前必读") {
                            store.disclaimerFirst = false
                            store.showDisclaimer = true
                        }
                        setRow(pal: pal, icon: "envelope.fill",
                               iconBg: Color(hex: 0xC9184A), label: "在线反馈",
                               value: "苹果版说明") {
                            showFeedback = true
                        }
                        setRow(pal: pal, icon: "house.fill",
                               iconBg: Color(hex: 0x334155), label: "抖音找我",
                               value: "咫尺") {
                            openDouyin()
                        }
                        setRow(pal: pal, icon: "slider.horizontal.3",
                               iconBg: Color(hex: 0xB45309), label: "高级模式",
                               value: store.advancedMode ? "已开启 · 发烧友" : "关 · 发烧友刷自制固件") {
                            if store.advancedMode {
                                store.advancedMode = false
                                store.toast("高级模式已关，本地文件入口已隐藏")
                            } else {
                                showAdvanced = true
                            }
                        }
                        setRow(pal: pal, icon: "exclamationmark.triangle.fill",
                               iconBg: Color(hex: 0xB45309), label: "崩溃日志",
                               value: "查看/清除") {
                            showCrash = true
                        }
                    }
                }

                SectionTitle(pal: pal, text: "关于")
                AppCard(pal: pal, opaque: true) {
                    setRow(pal: pal, icon: "info.circle.fill",
                           iconBg: Color(hex: 0x334155), label: "关于",
                           value: "v\(appVersion)") {
                        showAbout = true
                    }
                }

                Spacer().frame(height: 96)
            }
            .pageWidthCap()
        }
        .sheet(isPresented: $showAppearance) { AppearanceSheet(store: store) }
        .sheet(isPresented: $showAbout) { AboutSheet(store: store) }
        .sheet(isPresented: $showCrash) { CrashLogSheet(store: store) }
        .sheet(isPresented: $showFeedback) { FeedbackSheet(store: store) }
        .sheet(isPresented: $showHomePicker) { HomePickerSheet(store: store, plaza: plaza) }
        .sheet(isPresented: $showAdvanced) { AdvancedModeSheet(store: store) }
        .alert("检查更新", isPresented: Binding(
            get: { updateMessage != nil },
            set: { if !$0 { updateMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { updateMessage = nil }
        } message: {
            Text(updateMessage ?? "")
        }
    }

    private func setRow(pal: Palette, icon: String, iconBg: Color,
                        label: String, value: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(colors: [iconBg.opacity(0.82), iconBg],
                                                 startPoint: .top, endPoint: .bottom))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    )
                Text(label)
                    .font(.system(size: 16))
                    .foregroundColor(pal.txt)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                Text(value)
                    .font(.system(size: 14))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("›")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(pal.sub.opacity(0.65))
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(pal.pure ? Color.white.opacity(0.92)
                          : pal.card.opacity(pal.light ? 0.45 : 0.35))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(pal.pure ? Color(hex: 0xD7DEE8)
                                  : (pal.light ? Color(hex: 0x5B6B82).opacity(0.38)
                                     : Color.white.opacity(0.22)), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func openDouyin() {
        if let url = URL(string: "https://v.douyin.com/yVC-KYzq6vY/") {
            UIApplication.shared.open(url) { ok in
                if !ok { store.toast("打不开抖音") }
            }
        }
    }

    /// 与安卓同规则：远端 versionCode 严格高于本机 build 才提示新版，
    /// 等于/低于一律不提示（最新版不推送，只提示低于最新版的）。
    /// 苹果版不能自动更新，提示后仍靠下载新 ipa 重新签名覆盖安装。
    private func checkUpdate() {
        let fallback = "当前版本 v\(appVersion)。苹果版不能自动更新：有新版时下载新 ipa 重新签名覆盖安装（免费账号 7 天过期，数据一般保留）。"
        guard let url = URL(string: PlazaStore.rawBase + "version.json?t=\(Int(Date().timeIntervalSince1970))") else {
            updateMessage = fallback
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var message = fallback
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let remote = obj["versionCode"] as? Int {
                if shouldPromptUpdate(remoteCode: remote, localCode: appBuild) {
                    let name = obj["versionName"] as? String ?? ""
                    message = "有新版本\(name.isEmpty ? "" : " v\(name)")。苹果版不能自动更新：请下载新 ipa 重新签名覆盖安装（免费账号 7 天过期，数据一般保留）。"
                } else {
                    message = "已经是最新版 v\(appVersion)。"
                }
            }
            DispatchQueue.main.async { updateMessage = message }
        }.resume()
    }
}

// MARK: - 设置子页通用壳（毛玻璃居中卡，同安卓 ExpandSheet 观感）

struct SettingsSheetShell<Content: View>: View {
    @ObservedObject var store: ThemeStore
    var title: String
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Button("‹ 返回") { dismiss() }
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(pal.acc)
                        Text(title)
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundColor(pal.txt)
                        Spacer()
                    }
                    Spacer().frame(height: 14)
                    content()
                }
                .padding(.horizontal, 20).padding(.vertical, 18)
                .glass(pal, radius: 28, opaque: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 28)
            }
        }
    }
}

struct AppearanceSheet: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "外观") {
            VStack(spacing: 10) {
                ForEach(AppearanceMode.allCases, id: \.rawValue) { mode in
                    Button {
                        store.appearance = mode
                        store.toast("外观：\(mode.label)")
                        dismiss()
                    } label: {
                        HStack {
                            Text(mode.label)
                                .font(.system(size: 16))
                                .foregroundColor(pal.txt)
                            Spacer()
                            if store.appearance == mode {
                                Text("✓")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(pal.pure ? pal.acc : Palette.goldMain)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 16)
                        .glass(pal, radius: 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
        }
    }
}

struct AboutSheet: View {
    @ObservedObject var store: ThemeStore

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "关于") {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 4) {
                    Text("智联表显")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundColor(pal.txt)
                    Text("SMARTLINK · 仪表主题预览与刷入")
                        .font(.system(size: 14))
                        .foregroundColor(pal.sub)
                    Text("版本 v\(appVersion)（原生版）")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)

                aboutSection(pal: pal, title: "简介",
                             body: "预览主题的真实渲染效果，浏览主题广场（5寸专区，7寸专区即将上线），连接车辆后刷主题、刷固件一站式：刷前自动检测仪表版本与电量，官方固件一键下载自动校验，回滚包一键下载刷回原厂。")
                aboutSection(pal: pal, title: "固件来源（注明来处）",
                             body: "\(FW_ATTRIBUTION)\n原作者仓库：\(FW_REPO_URL)\n本软件与九号公司、小米公司无隶属或授权关系；刷固件有变砖风险，风险由操作者自己承担。")
                aboutSection(pal: pal, title: "开发者", body: "抖音：咫尺")
                aboutSection(pal: pal, title: "联系方式",
                             body: "抖音：咫尺（设置页「抖音找我」）\n问题反馈：设置页「在线反馈」")
                aboutSection(pal: pal, title: "隐私说明",
                             body: "车辆配对密钥加密保存在本机钥匙串；主题广场支持直接上传、在线反馈直达后台、使用次数真实计数（保存+刷入）与打开统计，匿名设备号只用于去重统计。外观、首页主题、下载记录和崩溃日志只存在本机。本软件为第三方工具，与九号公司无隶属或授权关系。")
            }
        }
    }

    private func aboutSection(pal: Palette, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(pal.txt)
            Text(body)
                .font(.system(size: 14))
                .foregroundColor(pal.sub)
                .lineSpacing(5)
        }
        .padding(.bottom, 14)
    }
}

struct CrashLogSheet: View {
    @ObservedObject var store: ThemeStore
    @State private var logText = ""

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "崩溃日志") {
            VStack(alignment: .leading, spacing: 12) {
                Text("记录本机启动与错误信息，只存在这台手机上，不上传。反馈问题时可以复制发给开发者。")
                    .font(.system(size: 13))
                    .foregroundColor(pal.sub)
                    .lineSpacing(4)
                ScrollView {
                    Text(logText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(pal.sub)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 360)
                .padding(12)
                .glass(pal, radius: 14)
                HStack(spacing: 8) {
                    BigButton(pal: pal, title: "复制日志", bg: pal.card2, fg: pal.txt) {
                        UIPasteboard.general.string = logText
                        store.toast("日志已复制")
                    }
                    BigButton(pal: pal, title: "清除日志", bg: pal.red, fg: .white) {
                        store.clearCrashLog()
                        logText = store.crashLogText()
                        store.toast("日志已清除")
                    }
                }
            }
            .onAppear { logText = store.crashLogText() }
        }
    }
}

struct FeedbackSheet: View {
    @ObservedObject var store: ThemeStore
    @AppStorage("feedbackCat") private var cat = "连不上车辆"
    @AppStorage("feedbackText") private var text = ""
    @AppStorage("feedbackContact") private var contact = ""
    @State private var sending = false

    private let cats = ["连不上车辆", "刷主题失败", "界面/卡顿", "主题问题", "其他"]

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "在线反馈") {
            VStack(alignment: .leading, spacing: 12) {
                Text("选类别、写好问题，点发送直达后台，开发者收集起来一起修。别填密码身份证。")
                    .font(.system(size: 13))
                    .foregroundColor(pal.sub)
                    .lineSpacing(4)

                Menu {
                    ForEach(cats, id: \.self) { c in
                        Button(c) { cat = c }
                    }
                } label: {
                    HStack {
                        Text("类别").font(.system(size: 14)).foregroundColor(pal.sub)
                        Spacer()
                        Text(cat).font(.system(size: 15)).foregroundColor(pal.txt)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12)).foregroundColor(pal.sub)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .glass(pal, radius: 12)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("问题描述")
                        .font(.system(size: 14)).foregroundColor(pal.sub)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text)
                            .font(.system(size: 15))
                            .foregroundColor(pal.txt)
                            .frame(height: 120)
                            .scrollContentBackgroundHiddenCompat()
                        if text.isEmpty {
                            Text("比如：iPhone 15，广场主题加载不出来，仪表已开机…")
                                .font(.system(size: 15))
                                .foregroundColor(pal.sub.opacity(0.7))
                                .padding(.top, 8).padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(8)
                    .glass(pal, radius: 12)
                }

                HStack(spacing: 8) {
                    Text("联系方式")
                        .font(.system(size: 14)).foregroundColor(pal.sub)
                    TextField("选填，抖音号/微信", text: $contact)
                        .font(.system(size: 15))
                        .foregroundColor(pal.txt)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .glass(pal, radius: 12)

                BigButton(pal: pal, title: sending ? "发送中…" : "发送反馈", bg: pal.acc,
                          fg: pal.light ? Color.white : Color.black, enabled: !sending) {
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.toast("先写下问题")
                    } else if Date().timeIntervalSince1970
                                - UserDefaults.standard.double(forKey: "fbLast") < 60 {
                        store.toast("刚发过，等一分钟再发")
                    } else {
                        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "fbLast")
                        sending = true
                        Task {
                            let ok = await PlazaWrite.feedback(
                                cat: cat, text: text, contact: contact,
                                version: appVersion)
                            await MainActor.run {
                                sending = false
                                store.toast(ok ? "反馈已发送，感谢！我们收集起来一起修"
                                               : "发送失败，检查网络后重试")
                                if ok { text = "" }
                            }
                        }
                    }
                }
                BigButton(pal: pal, title: "复制反馈内容", bg: pal.card2, fg: pal.txt) {
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.toast("先写下问题")
                    } else {
                        var out = "【智联表显反馈】类别：\(cat)\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))"
                        if !contact.trimmingCharacters(in: .whitespaces).isEmpty {
                            out += "\n联系方式：\(contact.trimmingCharacters(in: .whitespaces))"
                        }
                        UIPasteboard.general.string = out
                        store.toast("反馈已复制，去抖音发给咫尺吧")
                    }
                }
                BigButton(pal: pal, title: "去抖音找我反馈", bg: pal.card2, fg: pal.txt) {
                    if let url = URL(string: "https://v.douyin.com/yVC-KYzq6vY/") {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }
}

extension View {
    /// TextEditor 背景透明（iOS 16 的 scrollContentBackground，15 上用 appearance 兜底不了就保持默认）
    @ViewBuilder
    func scrollContentBackgroundHiddenCompat() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

struct HomePickerSheet: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    @Environment(\.dismiss) private var dismiss
    @State private var busyFile: String? = nil

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "首页主题") {
            VStack(alignment: .leading, spacing: 8) {
                Text("选一个主题，打开软件就自动开机显示它")
                    .font(.system(size: 13))
                    .foregroundColor(pal.sub)
                Button {
                    store.clearHomeTheme()
                    store.toast("首页主题：上次主题")
                    dismiss()
                } label: {
                    HStack {
                        Text("上次主题（不固定）")
                            .font(.system(size: 16))
                            .foregroundColor(pal.txt)
                        Spacer()
                        if store.homeThemeFileValue.isEmpty {
                            Text("当前").font(.system(size: 13, weight: .bold)).foregroundColor(pal.green)
                        }
                    }
                    .padding(16)
                    .glass(pal, radius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())

                if plaza.themes.isEmpty {
                    Text(plaza.loadError ? "广场加载失败，检查网络后重试" : "正在加载主题…")
                        .font(.system(size: 14)).foregroundColor(pal.sub)
                        .padding(.vertical, 10)
                }

                ForEach(plaza.themes) { theme in
                    Button {
                        pick(theme)
                    } label: {
                        HStack(spacing: 12) {
                            ThumbImageView(store: store, plaza: plaza, theme: theme)
                                .frame(width: 128)
                            Text(theme.name)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(pal.txt)
                                .lineLimit(1)
                            Spacer()
                            if busyFile == theme.file {
                                ProgressView()
                            } else if theme.file == store.homeThemeFileValue {
                                Text("当前").font(.system(size: 13, weight: .bold)).foregroundColor(pal.green)
                            }
                        }
                        .padding(10)
                        .glass(pal, radius: 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
        }
        .onAppear { if plaza.themes.isEmpty { plaza.load() } }
    }

    private func pick(_ theme: PlazaTheme) {
        busyFile = theme.file
        Task {
            do {
                let data = try await plaza.download(theme)
                await MainActor.run {
                    busyFile = nil
                    store.setHomeTheme(file: theme.file, name: theme.name)
                    if store.load(data: data, file: theme.file, name: theme.name, boot: true) {
                        store.goPage(0)
                    }
                    store.toast("已设为首页主题")
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busyFile = nil
                    store.toast("下载失败，检查网络")
                }
            }
        }
    }
}
