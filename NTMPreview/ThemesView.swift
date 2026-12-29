import SwiftUI
import UIKit
import AVFoundation

// MARK: - 实时动态封面（独立 VM 渲染，速度/功率随时间起伏，同安卓 LiveThumb）

struct LiveThumbView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    var theme: PlazaTheme
    var active: Bool = true

    @State private var vm: NtmVm? = nil
    @State private var startTime = CACurrentMediaTime()

    var body: some View {
        ZStack {
            Color(hex: 0x0D1626)
            if let vm = vm {
                liveCanvas(vm: vm)
            } else if let img = plaza.thumb(for: theme) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Text("加载中…")
                    .font(.system(size: 12))
                    .foregroundColor(store.pal.sub)
            }
        }
        .aspectRatio(854 / 480, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(store.pal.clean ? Color(hex: 0xE5E5EA) : Palette.goldMain.opacity(0.35), lineWidth: 1)
        )
        .task(id: theme.file) {
            if vm != nil { return }
            var data = plaza.cachedData(theme.file)
            if data == nil { data = try? await plaza.download(theme) }
            if let data = data, let newVm = NtmVm(data: data) {
                newVm.skipBoot()   // 封面跳过近黑开机帧（同安卓 LiveThumb）
                ThemeRender.configureCruiseState(newVm.state)
                startTime = CACurrentMediaTime()
                vm = newVm
            }
        }
    }

    // 独立函数显式标注 some View，避免 TimelineView 的 Content 泛型推断失败
    private func liveCanvas(vm: NtmVm) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !active)) { timeline in
            Canvas(opaque: true) { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let st = vm.state
                st.speed = 42 + 26 * sin(t * 0.55)
                st.speedF = st.speed
                st.power = 2400 + 1500 * sin(t * 0.55 + 0.4)
                st.powerF = st.power
                context.withCGContext { cg in
                    ThemeRender.draw(vm: vm, in: cg, size: size,
                                     time: CACurrentMediaTime() - startTime + 4.0)
                }
            }
        }
    }
}

/// 静态封面（网格卡片，渲染一帧缓存）
struct ThumbImageView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    var theme: PlazaTheme

    var body: some View {
        ZStack {
            Color(hex: 0x0D1626)
            if let img = plaza.thumb(for: theme) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Text("加载中…")
                    .font(.system(size: 12))
                    .foregroundColor(store.pal.sub)
            }
        }
        .aspectRatio(854 / 480, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(store.pal.clean ? Color(hex: 0xE5E5EA) : Palette.goldMain.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - 主题页（商城）

struct ThemesView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore

    @State private var seg = 0          // 0 推荐 1 我的
    @State private var sizeZone = 5     // 5寸专区 / 7寸专区（即将上线）
    @State private var mineMode = 0     // 0 下载的 1 已刷入
    @State private var query = ""
    @State private var cat = "all"
    @State private var tab = "hot"      // hot / new / fps60 / all
    @State private var carouselPage = 0
    @State private var showUpload = false
    @State private var showSlotLimit = false
    @State private var removeTarget: MyThemeRecord? = nil

    private let catOptions: [(String, String)] = [
        ("all", "全部"), ("anime", "二次元"), ("race", "性能竞速"),
        ("minimal", "极简"), ("tech", "科技"), ("other", "其他")
    ]
    private let tabOptions: [(String, String)] = [
        ("hot", "热榜"), ("new", "最新"), ("fps60", "60帧"), ("all", "全部")
    ]

    private var hot: [PlazaTheme] {
        plaza.themes.sorted {
            if $0.featured != $1.featured { return $0.featured }
            let a = plaza.useCount($0), b = plaza.useCount($1)
            if a != b { return a > b }
            return $0.name < $1.name
        }.prefix(4).map { $0 }
    }

    private var filtered: [PlazaTheme] {
        let indexed = plaza.themes.enumerated().filter { (_, t) in
            (cat == "all" || cat == t.cat)
                && (tab != "fps60" || isFps60(t.file))
                && (query.isEmpty
                    || (t.name + t.author + t.desc).lowercased().contains(query.lowercased()))
        }
        switch tab {
        case "hot", "fps60":
            return indexed.sorted {
                if $0.element.featured != $1.element.featured { return $0.element.featured }
                let a = plaza.useCount($0.element), b = plaza.useCount($1.element)
                if a != b { return a > b }
                return $0.element.name < $1.element.name
            }.map { $0.element }
        case "new":
            return indexed.sorted {
                if $0.element.ts != $1.element.ts { return $0.element.ts > $1.element.ts }
                return $0.offset > $1.offset
            }.map { $0.element }
        default:
            return indexed.map { $0.element }
        }
    }

    var body: some View {
        let pal = store.pal
        ScrollView {
            VStack(spacing: 0) {
                PageTitle(pal: pal, title: "主题管理") {
                    Button {
                        showUpload = true
                    } label: {
                        Text("＋ 上传主题")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(pal.acc)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .glass(pal, radius: 16)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    SegButton(pal: pal, title: "推荐", on: seg == 0) { seg = 0 }
                    SegButton(pal: pal, title: "我的", on: seg == 1) { seg = 1 }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)

                if seg == 0 {
                    // 5寸/7寸专区紧凑分段条：字体不改小，条做矮、间距收紧，净增高度小
                    HStack(spacing: 8) {
                        SegButton(pal: pal, title: "5寸专区", on: sizeZone == 5, height: 36) { sizeZone = 5 }
                        SegButton(pal: pal, title: "7寸专区", on: sizeZone == 7, height: 36) { sizeZone = 7 }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                    if sizeZone == 7 {
                        sevenZoneSection(pal: pal)
                    } else {
                        recommendSection(pal: pal)
                    }
                } else {
                    mineSection(pal: pal)
                }

                Spacer().frame(height: 96)
            }
            .pageWidthCap()
        }
        .refreshable { plaza.load(force: true) }
        .sheet(isPresented: $showUpload) {
            UploadSheet(store: store, plaza: plaza)
        }
        .alert("已刷入管理在连接页", isPresented: $showSlotLimit) {
            Button("去连接页") { store.goPage(2) }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("连接车辆并测试连通后，连接页下方会列出车机已装主题，可启用/删除/切回内置。")
        }
        .alert("移除下载记录", isPresented: Binding(
            get: { removeTarget != nil },
            set: { if !$0 { removeTarget = nil } }
        )) {
            Button("取消", role: .cancel) { removeTarget = nil }
            Button("确定", role: .destructive) {
                if let t = removeTarget { store.removeMyTheme(file: t.file) }
                removeTarget = nil
            }
        } message: {
            Text("从「我的下载」移除「\(removeTarget?.name ?? "")」？（不删已保存的文件）")
        }
    }

    // MARK: 7寸专区（即将上线占位，同安卓）

    @ViewBuilder
    private func sevenZoneSection(pal: Palette) -> some View {
        VStack(spacing: 0) {
            Text("7寸专区")
                .font(.system(size: 22, weight: .heavy))
                .foregroundColor(pal.txt)
            Spacer().frame(height: 8)
            Text("即将上线")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(pal.acc)
            Spacer().frame(height: 10)
            Text("大屏仪表主题正在准备中，敬请期待。\n先去5寸专区逛逛吧。")
                .font(.system(size: 14))
                .foregroundColor(pal.sub)
                .multilineTextAlignment(.center)
                .lineSpacing(7)
            Spacer().frame(height: 18)
            BigButton(pal: pal, title: "回5寸专区", bg: pal.acc, fg: Color.white, height: 44) {
                sizeZone = 5
            }
            .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 36)
        .glass(pal, radius: 20)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: 推荐

    @ViewBuilder
    private func recommendSection(pal: Palette) -> some View {
        SectionTitle(pal: pal, text: "热门精选")
        if !hot.isEmpty {
            carousel(pal: pal)
        } else if plaza.loadError {
            VStack(spacing: 10) {
                Text("广场加载失败，检查网络后重试")
                    .font(.system(size: 14)).foregroundColor(pal.sub)
                Button("重新加载") { plaza.load(force: true) }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(pal.acc)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        } else {
            Text("正在加载主题…")
                .font(.system(size: 14)).foregroundColor(pal.sub)
                .padding(.horizontal, 18).padding(.vertical, 10)
        }

        // 搜索
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(pal.sub)
            TextField("搜索主题、作者…", text: $query)
                .font(.system(size: 15))
                .foregroundColor(pal.txt)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(pal.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .glass(pal, radius: 14)
        .padding(.horizontal, 14).padding(.vertical, 8)

        // 分类
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(catOptions.indices, id: \.self) { i in
                    let key = catOptions[i].0, label = catOptions[i].1
                    SegButton(pal: pal, title: label, on: cat == key) { cat = key }
                        .frame(width: 84)
                }
            }
            .padding(.horizontal, 14)
        }

        Spacer().frame(height: 6)

        // 热榜 / 最新 / 60帧 / 全部
        HStack(spacing: 6) {
            ForEach(tabOptions.indices, id: \.self) { i in
                let key = tabOptions[i].0, label = tabOptions[i].1
                SegButton(pal: pal, title: label, on: tab == key) { tab = key }
            }
        }
        .padding(.horizontal, 14)

        if filtered.isEmpty && plaza.loaded && !plaza.loadError {
            Text(plaza.themes.isEmpty ? "正在加载主题…"
                 : (tab == "fps60" ? "60帧专区暂无主题" : "没有符合的主题，换个分类或关键词"))
                .font(.system(size: 14)).foregroundColor(pal.sub)
                .padding(.horizontal, 18).padding(.vertical, 12)
        }

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(filtered) { theme in
                themeCard(pal: pal, theme: theme)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func carousel(pal: Palette) -> some View {
        VStack(spacing: 8) {
            TabView(selection: $carouselPage) {
                ForEach(hot.indices, id: \.self) { i in
                    let theme = hot[i]
                    Button {
                        store.sound.click()
                        store.detailTheme = theme
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            if theme.file == "one_take_road.ntm" || theme.name == "一体式公路" {
                                OneTakeVideoView(active: store.page == 1 && carouselPage == i
                                                 && store.detailTheme == nil)
                            } else {
                                LiveThumbView(store: store, plaza: plaza, theme: theme,
                                              active: store.page == 1 && carouselPage == i
                                                  && store.detailTheme == nil)
                            }
                            HStack(alignment: .center) {
                                Text(theme.name)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(pal.txt)
                                    .lineLimit(1)
                                Spacer()
                                if theme.featured {
                                    // 热门精选：去掉蓝色色块，只保留黄色文字
                                    Text("热门精选")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(Color(hex: 0xF2B705))
                                        .padding(.horizontal, 4).padding(.vertical, 3)
                                }
                            }
                            Text("\(theme.author) · 使用\(plaza.useCount(theme))次")
                                .font(.system(size: 12))
                                .foregroundColor(pal.sub)
                        }
                        .padding(10)
                        .glass(pal, radius: 20)
                        .padding(.horizontal, 26)
                    }
                    .buttonStyle(.plain)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 300)

            HStack(spacing: 6) {
                ForEach(0..<hot.count, id: \.self) { i in
                    Capsule()
                        .fill(carouselPage == i ? (pal.clean ? Color(hex: 0x1D1D1F) : pal.acc) : pal.card2)
                        .frame(width: carouselPage == i ? 18 : 7, height: 7)
                        .animation(.easeInOut(duration: 0.25), value: carouselPage)
                }
            }
        }
        .onReceive(Timer.publish(every: 3.5, on: .main, in: .common).autoconnect()) { _ in
            guard store.page == 1, store.detailTheme == nil, hot.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.65)) {
                carouselPage = (carouselPage + 1) % hot.count
            }
        }
    }

    private func themeCard(pal: Palette, theme: PlazaTheme) -> some View {
        Button {
            store.sound.click()
            store.detailTheme = theme
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ThumbImageView(store: store, plaza: plaza, theme: theme)
                Text(theme.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(pal.txt)
                    .lineLimit(1)
                Text("创作By：\(theme.author)")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                    Text("使用\(plaza.useCount(theme))次 · \(theme.sizeKb) KB")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(pal, radius: 16)
        }
        .buttonStyle(PressScaleStyle())
    }

    // MARK: 我的

    @ViewBuilder
    private func mineSection(pal: Palette) -> some View {
        // 「我的」里补上传入口（同安卓），免审核直达广场
        HStack(spacing: 8) {
            BigButton(pal: pal, title: "＋ 上传主题", bg: pal.acc, fg: Color.white, height: 44) {
                showUpload = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        HStack(spacing: 8) {
            SegButton(pal: pal, title: "下载的 (\(store.myThemes.count))", on: mineMode == 0) { mineMode = 0 }
            SegButton(pal: pal, title: "已刷入 (0/8)", on: mineMode == 1) { mineMode = 1 }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)

        if mineMode == 0 {
            if store.myThemes.isEmpty {
                Text("还没有下载的主题，去广场保存一个")
                    .font(.system(size: 14)).foregroundColor(pal.sub)
                    .padding(.horizontal, 18).padding(.vertical, 14)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(store.myThemes) { record in
                        myCard(pal: pal, record: record)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
        } else {
            AppCard(pal: pal) {
                Text("已刷入车机的主题（最多8个槽位）")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(pal.txt)
                Spacer().frame(height: 8)
                Text("去连接页连通车机后，下方列出已装主题，可启用/删除。")
                    .font(.system(size: 13))
                    .foregroundColor(pal.sub)
                    .lineSpacing(4)
                Spacer().frame(height: 12)
                HStack(spacing: 8) {
                    BigButton(pal: pal, title: "刷新车机主题", bg: pal.acc,
                              fg: pal.light ? Color.white : Color.black) {
                        showSlotLimit = true
                    }
                    BigButton(pal: pal, title: "切回内置默认主题", bg: pal.card2, fg: pal.txt) {
                        showSlotLimit = true
                    }
                }
            }
        }
    }

    private func myCard(pal: Palette, record: MyThemeRecord) -> some View {
        let theme = plaza.themes.first { $0.file == record.file }
        return Button {
            store.sound.click()
            if let theme = theme {
                store.detailTheme = theme
            } else if let data = plaza.cachedData(record.file) {
                if store.load(data: data, file: record.file, name: record.name, boot: true) {
                    store.goPage(0)
                }
            } else {
                store.toast("本地缓存已不在，去广场重新保存")
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let theme = theme {
                    ThumbImageView(store: store, plaza: plaza, theme: theme)
                } else {
                    ZStack {
                        Color(hex: 0x0D1626)
                        Image(systemName: "paintpalette")
                            .foregroundColor(pal.sub)
                    }
                    .aspectRatio(854 / 480, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Text(record.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(pal.txt)
                    .lineLimit(1)
                Text("已下载 · 点开预览")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(pal, radius: 16)
        }
        .buttonStyle(PressScaleStyle())
        .contextMenu {
            Button(role: .destructive) {
                removeTarget = record
            } label: {
                Label("移除下载记录", systemImage: "trash")
            }
        }
    }
}

// MARK: - 主题详情（介绍在前，预览 / 保存 / 刷入一排）

struct ThemeDetailView: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    var theme: PlazaTheme
    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var showSave = false
    @State private var saveData: Data? = nil

    var body: some View {
        let pal = store.pal
        ZStack {
            AppBackground(pal: pal)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        store.detailTheme = nil
                        dismiss()
                    } label: {
                        Text("‹ 返回")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(pal.acc)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)

                    LiveThumbView(store: store, plaza: plaza, theme: theme, active: true)
                        .padding(.top, 6)

                    HStack(alignment: .center) {
                        Text(theme.name)
                            .font(.system(size: 23, weight: .heavy))
                            .foregroundColor(pal.txt)
                        Spacer()
                        if theme.featured {
                            // 热门精选：去掉蓝色色块，只保留黄色文字
                            Text("热门精选")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(hex: 0xF2B705))
                                .padding(.horizontal, 4).padding(.vertical, 4)
                        }
                    }
                    .padding(.top, 14)

                    Text("创作By：\(theme.author) · \(theme.sizeKb) KB · 使用\(plaza.useCount(theme))次")
                        .font(.system(size: 13))
                        .foregroundColor(pal.sub)
                        .padding(.top, 4)

                    if !theme.desc.isEmpty {
                        Text(theme.desc)
                            .font(.system(size: 15))
                            .foregroundColor(pal.txt)
                            .lineSpacing(5)
                            .padding(.top, 10)
                    }

                    HStack(spacing: 8) {
                        BigButton(pal: pal, title: "一键预览", bg: pal.acc,
                                  fg: pal.light ? Color.white : Color.black) {
                            fetch { data in
                                if store.load(data: data, file: theme.file, name: theme.name, boot: false) {
                                    store.detailTheme = nil
                                    dismiss()
                                    store.goPage(0)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                        store.startAuto()
                                    }
                                }
                            }
                        }
                        BigButton(pal: pal, title: "保存主题", bg: pal.green,
                                  fg: pal.light ? Color.white : Color.black) {
                            fetch { data in
                                saveData = data
                                showSave = true
                            }
                        }
                        BigButton(pal: pal, title: "刷入仪表", bg: pal.card2, fg: pal.txt) {
                            fetch { data in
                                if store.load(data: data, file: theme.file, name: theme.name, boot: false) {
                                    store.setPendingFlash(name: theme.name, file: theme.file)
                                    store.appendConnectLog("待刷主题「\(theme.name)」已载入")
                                    store.detailTheme = nil
                                    dismiss()
                                    store.goPage(2)
                                    if store.vehicleLinked {
                                        store.connectStatus = "主题「\(theme.name)」已就绪，点红色「刷当前主题」刷入"
                                        store.toast("已连通，点红色「刷当前主题」")
                                    } else {
                                        store.connectStatus = "主题「\(theme.name)」已就绪，先连接车辆：从第1步蓝牙配对开始"
                                        store.toast("先连接车辆，再刷主题")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 18)

                    HStack(spacing: 16) {
                        Button("设为首页主题") {
                            fetch { data in
                                store.setHomeTheme(file: theme.file, name: theme.name)
                                plaza.storeCache(file: theme.file, data: data)
                                store.toast("已设为首页主题")
                            }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.acc)
                        Spacer()
                    }
                    .padding(.top, 16)

                    Text("使用次数为真实计数：保存成功、刷入成功各计一次。")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                        .lineSpacing(4)
                        .padding(.top, 14)

                    Spacer().frame(height: 40)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }

            if busy {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white))
                        Text("下载中…").font(.system(size: 14)).foregroundColor(.white)
                    }
                    .padding(22)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.75)))
                }
            }
        }
        .fileExporter(isPresented: $showSave,
                      document: ThemeDocument(data: saveData ?? Data()),
                      contentType: .data,
                      defaultFilename: theme.file) { result in
            switch result {
            case .success:
                store.addMyTheme(file: theme.file, name: theme.name)
                PlazaWrite.recordUse(file: theme.file, kind: "save")
                store.toast("主题已保存")
            case .failure(let err):
                let ns = err as NSError
                if !(ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError) {
                    store.toast("保存失败")
                }
            }
        }
    }

    private func fetch(_ done: @escaping (Data) -> Void) {
        if let data = plaza.cachedData(theme.file) {
            done(data)
            return
        }
        busy = true
        Task {
            do {
                let data = try await plaza.download(theme)
                await MainActor.run {
                    busy = false
                    done(data)
                }
            } catch {
                await MainActor.run {
                    busy = false
                    store.toast("下载失败，检查网络")
                }
            }
        }
    }
}


// MARK: - 一体式公路精选视频（内置 one_take_preview.mp4，同安卓轮播：静音循环，
// 只在轮播当前页播放，滑走/开详情暂停；不吃点击）

struct OneTakeVideoView: UIViewRepresentable {
    var active: Bool

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var player: AVPlayer?
        var endObserver: NSObjectProtocol?
        deinit {
            if let o = endObserver { NotificationCenter.default.removeObserver(o) }
            player?.pause()
        }
    }

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.backgroundColor = UIColor(red: 0.05, green: 0.09, blue: 0.15, alpha: 1)
        v.isUserInteractionEnabled = false
        v.layer.cornerRadius = 12
        v.layer.masksToBounds = true
        if let url = Bundle.main.url(forResource: "one_take_preview", withExtension: "mp4") {
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            v.player = player
            v.playerLayer.player = player
            v.playerLayer.videoGravity = .resizeAspectFill
            v.endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
            if active { player.play() }
        }
        return v
    }

    func updateUIView(_ v: PlayerUIView, context: Context) {
        guard let player = v.player else { return }
        if active {
            if player.rate == 0 { player.play() }
        } else {
            player.pause()
        }
    }

    @available(iOS 16.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerUIView,
                      context: Context) -> CGSize? {
        let w = proposal.width ?? 340
        return CGSize(width: w, height: w * 480.0 / 854.0)
    }
}

// MARK: - 上传主题（免审核直达广场，同安卓）

struct UploadSheet: View {
    @ObservedObject var store: ThemeStore
    @ObservedObject var plaza: PlazaStore
    @Environment(\.dismiss) private var dismiss

    @State private var showPicker = false
    @State private var data: Data? = nil
    @State private var fileName = ""
    @State private var name = ""
    @State private var author = ""
    @State private var desc = ""
    @State private var busy = false
    @State private var result = ""

    var body: some View {
        let pal = store.pal
        SettingsSheetShell(store: store, title: "上传主题") {
            VStack(alignment: .leading, spacing: 12) {
                Text("选一个 .ntm 主题文件，填好名字直接上架广场，大家都能下载。重复主题（同名或内容一样）会被拦下。")
                    .font(.system(size: 13)).foregroundColor(pal.sub).lineSpacing(4)
                BigButton(pal: pal,
                          title: data == nil ? "选择 .ntm 文件" : "已选：\(fileName)（点此重选）",
                          bg: pal.card2, fg: pal.txt) { showPicker = true }
                field(pal: pal, label: "主题名字", text: $name, hint: "比如：极简光域")
                field(pal: pal, label: "作者", text: $author, hint: "选填，不填显示匿名")
                field(pal: pal, label: "介绍", text: $desc, hint: "选填，一句话介绍这个主题")
                if !result.isEmpty {
                    Text(result).font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.txt).lineSpacing(4)
                }
                BigButton(pal: pal, title: busy ? "上传中…" : "上传到广场",
                          bg: pal.acc, fg: pal.light ? Color.white : Color.black,
                          enabled: !busy) { submit() }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { res in
            guard case .success(let urls) = res, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else {
                result = "文件读不出来，换个文件再试"; return
            }
            if d.count > 1048576 { result = "主题超过1MB，传不了"; return }
            if NtmVm(data: d) == nil { result = "这不是有效的 .ntm 主题文件"; return }
            data = d
            fileName = url.lastPathComponent
            if name.isEmpty {
                name = fileName.replacingOccurrences(of: ".ntm", with: "")
                    .replacingOccurrences(of: ".bin", with: "")
            }
            result = ""
        }
    }

    private func field(pal: Palette, label: String, text: Binding<String>,
                       hint: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 14)).foregroundColor(pal.sub)
                .frame(width: 64, alignment: .leading)
            TextField(hint, text: text)
                .font(.system(size: 15)).foregroundColor(pal.txt)
                .autocapitalization(.none).disableAutocorrection(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .glass(pal, radius: 12)
    }

    private func submit() {
        guard let d = data else { result = "先选 .ntm 文件"; return }
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            result = "先填主题名字"; return
        }
        busy = true; result = "上传中…"
        Task {
            let msg = await PlazaWrite.upload(data: d, name: name,
                                              author: author, desc: desc)
            await MainActor.run {
                busy = false
                result = msg
                store.toast(msg)
                if msg.hasPrefix("上传成功") {
                    plaza.load(force: true)
                    dismiss()
                }
            }
        }
    }
}
