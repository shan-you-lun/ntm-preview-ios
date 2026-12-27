import SwiftUI

// MARK: - 连接页
//
// 苹果版限制（与网页版一致，如实标注）：受 iOS 系统限制，拿不到车辆蓝牙
// 配对密钥通道，也不能 Wi-Fi Direct 直连车机，所以连接车辆、刷主题、
// 已刷入槽位管理都请用安卓版。本页保留完整分步流程、红色「刷当前主题」
// 格子与日志，点按钮如实提示，不假装能连。

struct ConnectView: View {
    @ObservedObject var store: ThemeStore

    @State private var showHelp = false
    @State private var confirmClear = false
    @State private var confirmFlash = false
    @State private var showLimit = false
    @State private var limitMessage = ""
    @State private var open1 = true
    @State private var open2 = true
    @State private var open3 = true
    @State private var logShown = false
    @AppStorage("vehicleIP") private var ipText = "192.168.1.1"

    var body: some View {
        let pal = store.pal
        ScrollView {
            VStack(spacing: 0) {
                PageTitle(pal: pal, title: "连接车辆", sub: "手动分步 · 只刷主题，不刷固件") {
                    Button {
                        showHelp = true
                    } label: {
                        Text("!")
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundColor(pal.gold)
                            .frame(width: 36, height: 36)
                            .glass(pal, radius: 18)
                    }
                    .buttonStyle(.plain)
                }

                // 苹果版说明
                AppCard(pal: pal, opaque: true) {
                    Text("苹果版说明")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(pal.txt)
                    Spacer().frame(height: 6)
                    Text("受 iOS 系统限制，苹果版不能做蓝牙配对（拿不到车辆配对密钥通道），也不能做 Wi-Fi Direct 直连车机，所以连接车辆、刷主题到仪表、已刷入槽位管理都请用安卓版完成。苹果版可以逛主题广场、预览、保存主题和导出演示。本页保留完整流程供查看，点下面按钮会如实提示。")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)
                        .lineSpacing(4)
                }

                // 步骤指示（iOS 无法推进，始终停在第 1 步）
                HStack(spacing: 0) {
                    stepDot(pal: pal, n: 1, label: "蓝牙配对", current: true, done: false)
                    stepLine(pal: pal, done: false)
                    stepDot(pal: pal, n: 2, label: "Wi-Fi直连", current: false, done: false)
                    stepLine(pal: pal, done: false)
                    stepDot(pal: pal, n: 3, label: "测试连通", current: false, done: false)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                // 上次的车
                AppCard(pal: pal) {
                    Text("上次的车")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(pal.txt)
                    Spacer().frame(height: 4)
                    Text("苹果版还没连过车（也不能连），配对记录在安卓版上")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)
                    Spacer().frame(height: 8)
                    BigButton(pal: pal, title: "一键重连", bg: pal.acc,
                              fg: pal.light ? Color.white : Color.black) {
                        limit("一键重连", "苹果版不能蓝牙配对车辆，一键重连请用安卓版（配对密钥保存在安卓手机本机）。")
                    }
                }

                // 状态行
                HStack {
                    Text(store.connectStatus)
                        .font(.system(size: 14))
                        .foregroundColor(pal.light ? pal.txt : Color(hex: 0xE8F4FF))
                        .lineSpacing(4)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .glass(pal, radius: 12)
                .padding(.horizontal, 14).padding(.vertical, 6)

                // 第 1 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "1. 蓝牙连接与配对", open: open1) { open1.toggle() }
                    if open1 {
                        Spacer().frame(height: 8)
                        HStack(spacing: 8) {
                            BigButton(pal: pal, title: "扫描车辆", bg: pal.acc,
                                      fg: pal.light ? Color.white : Color.black) {
                                store.connectStatus = "苹果版不能扫描配对车辆，请用安卓版从第1步蓝牙配对开始"
                                store.appendConnectLog("扫描车辆：iOS 限制，未执行")
                                limit("扫描车辆", "iOS 拿不到车辆配对密钥通道，蓝牙扫描配对请用安卓版：仪表开机、车辆静止，手机靠近车把，选你的车，首次配对按车把绿色键确认。")
                            }
                            BigButton(pal: pal, title: "清除配对密钥", bg: pal.card2, fg: pal.txt) {
                                confirmClear = true
                            }
                        }
                        Spacer().frame(height: 8)
                        Text("默认优先显示九号车辆，车名多是序列号样式，认准信号最强的（安卓版扫描时）")
                            .font(.system(size: 13))
                            .foregroundColor(pal.sub)
                    }
                }

                // 第 2 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "2. Wi-Fi Direct 直连车机", open: open2) { open2.toggle() }
                    if open2 {
                        Spacer().frame(height: 8)
                        BigButton(pal: pal, title: "搜索车机 Wi-Fi", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black) {
                            store.connectStatus = "苹果版不能 Wi-Fi Direct 直连车机，请用安卓版"
                            store.appendConnectLog("搜索车机 Wi-Fi：iOS 限制，未执行")
                            limit("搜索车机 Wi-Fi", "iOS 不开放 Wi-Fi Direct 直连车机。安卓版认证成功会自动读车机 Wi-Fi 并直连；搜不到时划掉九号 App 后台、打开定位、仪表重启再试。")
                        }
                    }
                }

                // 第 3 步
                AppCard(pal: pal) {
                    stepHead(pal: pal, title: "3. 测试连通", open: open3) { open3.toggle() }
                    if open3 {
                        Spacer().frame(height: 8)
                        HStack(spacing: 8) {
                            Text("车机IP")
                                .font(.system(size: 14))
                                .foregroundColor(pal.sub)
                            TextField("如 192.168.1.1", text: $ipText)
                                .font(.system(size: 15))
                                .foregroundColor(pal.txt)
                                .keyboardType(.decimalPad)
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .glass(pal, radius: 12)

                        if !store.pendingFlashName.isEmpty {
                            Text("待刷主题：「\(store.pendingFlashName)」，连通后点刷当前主题（安卓版）")
                                .font(.system(size: 13))
                                .foregroundColor(pal.sub)
                                .padding(.vertical, 6)
                        }
                        Spacer().frame(height: 8)
                        BigButton(pal: pal, title: "测试连通", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black) {
                            store.connectStatus = "苹果版未直连车机，无法测试连通，请用安卓版"
                            store.appendConnectLog("测试连通 \(ipText)：iOS 未直连，未执行")
                            limit("测试连通", "苹果版没有直连车机，测不了连通。安卓版连上后在这里填车机 IP（如 192.168.1.1）点测试连通。")
                        }
                    }
                }

                // 红色刷当前主题格子（单独一格，同安卓）
                Button {
                    if store.currentData == nil && store.pendingFlashName.isEmpty {
                        store.toast("先在主页选择或预览一个主题，或在主题详情里点「刷入仪表」")
                    } else {
                        confirmFlash = true
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("刷当前主题")
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundColor(.white)
                        Text(flashSubtitle)
                            .font(.system(size: 12))
                            .foregroundColor(Color.white.opacity(0.88))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Color(hex: 0xFF6B5E), Color(hex: 0xE53935), Color(hex: 0xB71C1C)],
                                startPoint: .top, endPoint: .bottom))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(LinearGradient(
                                colors: [Color.white.opacity(0.65), Color.white.opacity(0.10)],
                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    )
                    .shadow(color: Color(hex: 0xE53935).opacity(0.35), radius: 10, x: 0, y: 5)
                }
                .buttonStyle(PressScaleStyle())
                .padding(.horizontal, 14).padding(.vertical, 4)

                // 日志
                HStack {
                    Button(logShown ? "收起详情 ▴" : "查看详情 ▾") {
                        withAnimation(.easeInOut(duration: 0.2)) { logShown.toggle() }
                    }
                    .font(.system(size: 14))
                    .foregroundColor(pal.acc)
                    Spacer()
                    if !store.connectLog.isEmpty {
                        Button("清除日志") {
                            store.clearConnectLog()
                            store.toast("日志已清除")
                        }
                        .font(.system(size: 14))
                        .foregroundColor(pal.red)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glass(pal, radius: 10)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)

                if logShown {
                    HStack {
                        Text(store.connectLog.isEmpty ? "（暂无日志）" : store.connectLog)
                            .font(.system(size: 12))
                            .foregroundColor(pal.sub)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }

                Spacer().frame(height: 96)
            }
        }
        .alert("连接说明", isPresented: $showHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("第一次连接（安卓版）：仪表开机、车辆静止，手机靠近车把。点扫描后选你的车；首次配对仪表弹出确认时，按一下车把绿色键确认（60秒内），密钥保存在本机，下次自动登录。认证成功会自动读车机 Wi-Fi 并直连。车名多是序列号样式，认准信号最强的。\n连上后若第2步搜不到车机 Wi-Fi：划掉九号 App 后台、打开手机定位开关、仪表重启再试；也可以手填 IP 到第3步。以前连过的车可直接点「一键重连」。\n苹果版受 iOS 限制不能连接刷入，请用安卓版。只刷主题，不刷固件。")
        }
        .alert("清除配对密钥", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("确定") {
                store.appendConnectLog("清除配对密钥：苹果版无配对密钥，未执行")
                limit("清除配对密钥", "苹果版没有保存车辆配对密钥，无需清除。安卓版清除后下次连接要重新临时配对（按绿键确认）。")
            }
        } message: {
            Text("清除本机保存的配对密钥？下次连接要重新临时配对（按绿键确认）。")
        }
        .alert("刷入主题", isPresented: $confirmFlash) {
            Button("取消", role: .cancel) {}
            Button("确定") {
                let name = store.pendingFlashName.isEmpty ? store.currentName : store.pendingFlashName
                store.connectStatus = "主题「\(name)」已就绪，苹果版不能刷入，请用安卓版连接车辆后点红色「刷当前主题」"
                store.appendConnectLog("刷当前主题「\(name)」：iOS 限制，未刷入")
                limit("苹果版不能刷入仪表", "主题「\(name)」已就绪。受 iOS 蓝牙配对与 Wi-Fi Direct 限制，刷入请用安卓版：连接车辆后在主题详情点「刷入仪表」，或在连接页点红色「刷当前主题」。车辆保持静止、仪表供电。也可以先在主页「保存主题」把文件存下来。")
            }
        } message: {
            Text("刷入主题「\(store.pendingFlashName.isEmpty ? store.currentName : store.pendingFlashName)」？车辆保持静止、仪表供电。")
        }
        .alert("iOS 限制", isPresented: $showLimit) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(limitMessage)
        }
    }

    private var flashSubtitle: String {
        if !store.pendingFlashName.isEmpty {
            return "待刷：「\(store.pendingFlashName)」 · 苹果版不能刷入，请用安卓版"
        }
        if !store.currentName.isEmpty {
            return "当前：「\(store.currentName)」 · 苹果版不能刷入，请用安卓版"
        }
        return "先在主题商店选一个主题点「刷入仪表」"
    }

    private func limit(_ title: String, _ message: String) {
        limitMessage = message
        showLimit = true
        _ = title
    }

    private func stepDot(pal: Palette, n: Int, label: String, current: Bool, done: Bool) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(done ? pal.green : (current ? Palette.goldMain : pal.card2))
                    .frame(width: 30, height: 30)
                Text(done ? "✓" : "\(n)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(done || current ? Color.black : pal.sub)
            }
            Text(label)
                .font(.system(size: 11, weight: current ? .bold : .regular))
                .foregroundColor(current ? (pal.pure ? pal.acc : Palette.goldLight) : pal.sub)
        }
    }

    private func stepLine(pal: Palette, done: Bool) -> some View {
        Rectangle()
            .fill(done ? pal.green : pal.card2)
            .frame(height: 3)
            .padding(.horizontal, 6)
            .padding(.bottom, 18)
    }

    private func stepHead(pal: Palette, title: String, open: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(pal.txt)
                Spacer()
                Text(open ? "▴" : "▾")
                    .font(.system(size: 16))
                    .foregroundColor(pal.sub)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
