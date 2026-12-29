import Foundation
import UIKit

// MARK: - 主题广场
//
// 读走 Gitee 公开 raw 直链（index.json / counts.json / 主题本体）；
// 上传、反馈、使用次数回写、打开统计走 PlazaWrite.swift，与安卓同通道。
// 数据格式与安卓 PlazaNet.java / 网页版商城一致，字段解析做同样的容错。

struct PlazaTheme: Identifiable, Equatable {
    var name: String
    var author: String
    var file: String
    var desc: String
    var cat: String          // anime / race / minimal / tech / other
    var sizeKb: Int
    var downloads: Int       // index.json 里的旧计数，counts.json 缺失时兜底
    var ts: Double           // 上架时间（毫秒）
    var featured: Bool

    var id: String { file }
}

struct UseCount: Equatable {
    var use: Int = 0
    var save: Int = 0
    var flash: Int = 0
}

// 60帧专区静态名单（2026-12-27 离线检测 31 个候选，未经实车校准；
// 与安卓 Core.kt FPS60_CANDIDATES / FPS_NON60 完全一致，界面只写估算/待确认）
let FPS60_CANDIDATES: Set<String> = [
    "user-1798181719938.ntm", "eva_system01.ntm", "ktm_track_big.ntm",
    "xiaomi_os.ntm", "user-1798180129568.ntm", "user-1798285138979.ntm",
    "user-1798217020132.ntm", "user-1798217493581.ntm", "user-1798176081914.ntm",
    "user-1798184813561.ntm", "user-1798186990594.ntm", "user-1798193631279.ntm",
    "user-1798270621459.ntm", "user-1798179828890.ntm", "user-1798262569196.ntm",
    "user-1798299918382.ntm", "user-1798175549380.ntm", "user-1798217407290.ntm",
    "user-1798217469274.ntm", "user-1798217072111.ntm", "bmw_id8.ntm",
    "user-1798217380512.ntm", "user-1798188819901.ntm", "user-1798188806546.ntm",
    "user-1798177844514.ntm", "user-1798186940446.ntm", "user-1798176060772.ntm",
    "user-1798206215872.ntm", "one_take_road.ntm", "user-1798176144186.ntm",
    "user-1798175600268.ntm"
]
let FPS_NON60: Set<String> = [
    "user-1798188789352.ntm", "crimson_glitch.ntm", "user-1798206179411.ntm",
    "user-1798294221845.ntm", "user-1798202873947.ntm", "user-1798178413757.ntm"
]

func isFps60(_ file: String) -> Bool {
    !file.isEmpty && FPS60_CANDIDATES.contains(file) && !FPS_NON60.contains(file)
}

final class PlazaStore: ObservableObject {
    static let rawBase = "https://gitee.com/shan-you-lun/ntm-themes/raw/master/"

    @Published var themes: [PlazaTheme] = []
    @Published var counts: [String: UseCount] = [:]
    @Published var loaded = false
    @Published var loadError = false
    @Published var loading = false
    /// 封面图缓存（file -> UIImage），渲染好后发布，卡片据此刷新
    @Published var thumbs: [String: UIImage] = [:]

    private var bytesCache: [String: Data] = [:]
    private let cacheLock = NSLock()   // 封面后台任务与主线程都会碰字节缓存
    private var thumbInFlight: Set<String> = []
    private var thumbFailed: Set<String> = []   // 失败后不反复重试（下拉刷新时清）
    private var loadTask: Task<Void, Never>?

    /// 内置资源（与安卓一致全打包）：44 个主题本体 + index/counts 快照进包，
    /// 打开即有列表、离线可预览/保存/刷入；联网后用线上最新数据刷新。
    init() {
        if let url = Bundle.main.url(forResource: "bundled_index", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            themes = Self.parseIndex(data)
            loaded = !themes.isEmpty
        }
        if let url = Bundle.main.url(forResource: "bundled_counts", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            counts = Self.parseCounts(data)
        }
    }

    static func bundledData(_ file: String) -> Data? {
        let base = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext,
                                        subdirectory: "themes") else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: 计数（真实使用次数，保存+刷入回写见 PlazaWrite；界面只显示「使用n次」）

    func useCount(_ t: PlazaTheme) -> Int {
        counts[t.file]?.use ?? t.downloads
    }

    // MARK: 拉取列表

    func load(force: Bool = false) {
        PlazaWrite.flushQueue()   // 离线使用计数补报（同安卓 loadPlaza）
        if loading && !force { return }
        if force { thumbFailed.removeAll() }
        loadTask?.cancel()
        loading = true
        loadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                async let indexData = Self.fetchRaw("index.json")
                async let countsData = Self.fetchRaw("counts.json")
                let idx = try await indexData
                let cnt = try? await countsData   // counts 拉不到不挡列表，计数兜底用 index 的 downloads
                let list = Self.parseIndex(idx)
                let cnts = cnt.map { Self.parseCounts($0) } ?? [:]
                await MainActor.run {
                    self.themes = list
                    if !cnts.isEmpty { self.counts = cnts }
                    self.loaded = true
                    self.loadError = false
                    self.loading = false
                }
            } catch {
                await MainActor.run {
                    self.loaded = true
                    self.loadError = self.themes.isEmpty
                    self.loading = false
                }
            }
        }
    }

    private static func fetchRaw(_ path: String) async throws -> Data {
        guard let url = rawURL(path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("NTMPreview/1.0.2 (iOS)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, !data.isEmpty else { throw URLError(.badServerResponse) }
        return data
    }

    static func rawURL(_ path: String) -> URL? {
        // 路径逐段编码（主题文件名可能带中文/空格），斜杠保留
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: rawBase + encoded)
    }

    // MARK: 解析（容错规则同安卓 PlazaNet.fetchIndex / fetchCounts）

    static func parseIndex(_ data: Data) -> [PlazaTheme] {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any],
              let arr = root["themes"] as? [[String: Any]] else { return [] }
        var out: [PlazaTheme] = []
        for o in arr {
            let name = str(o["name"])
            var author = str(o["author"]).trimmingCharacters(in: .whitespaces)
            if author.isEmpty { author = "匿名" }
            let file = str(o["file"])
            if file.isEmpty { continue }
            let desc = str(o["desc"])
            var sizeKb = int(o["size_kb"])
            if sizeKb <= 0 { sizeKb = int(o["sizeKb"]) }
            if sizeKb <= 0, int(o["size"]) > 0 { sizeKb = Int((Double(int(o["size"])) / 1024.0).rounded()) }
            var downloads = int(o["downloads"])
            if downloads <= 0 { downloads = int(o["download"]) }
            if downloads <= 0 { downloads = int(o["count"]) }
            var ts = double(o["ts"])
            if ts <= 0 { ts = double(o["timestamp"]) }
            if ts <= 0 { ts = double(o["createdAt"]) }
            if ts <= 0 { ts = double(o["updatedAt"]) }
            if ts > 0 && ts < 10_000_000_000 { ts *= 1000 }   // 秒级补成毫秒
            let featured = bool(o["featured"]) || bool(o["hot"]) || bool(o["pinned"])
            let cat = normalizeCat(str(o["cat"]).isEmpty ? str(o["category"]) : str(o["cat"]))
                ?? inferCat(name: name, desc: desc, tags: tagsText(o["tags"]))
            out.append(PlazaTheme(name: name, author: author, file: file, desc: desc,
                                  cat: cat, sizeKb: sizeKb, downloads: downloads,
                                  ts: ts, featured: featured))
        }
        // 去重兜底：同 file / 同名只显示一条（同安卓 loadPlaza）
        var seenFile = Set<String>()
        var seenName = Set<String>()
        return out.filter { t in
            let nf = t.file
            let nn = normName(t.name)
            if seenFile.contains(nf) || seenName.contains(nn) { return false }
            seenFile.insert(nf)
            seenName.insert(nn)
            return true
        }
    }

    static func parseCounts(_ data: Data) -> [String: UseCount] {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any] else { return [:] }
        var out: [String: UseCount] = [:]
        for (k, v) in root {
            if let d = v as? [String: Any] {
                let save = int(d["save"]), flash = int(d["flash"])
                let use = d["use"] != nil ? int(d["use"]) : save + flash
                out[k] = UseCount(use: use, save: save, flash: flash)
            } else {
                let n = int(v)
                out[k] = UseCount(use: n, save: n, flash: 0)
            }
        }
        return out
    }

    private static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func int(_ v: Any?) -> Int {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }

    private static func double(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    private static func bool(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        return false
    }

    private static func tagsText(_ v: Any?) -> String {
        if let a = v as? [Any] { return a.map { str($0) }.joined(separator: " ") }
        return str(v)
    }

    static func normName(_ n: String) -> String {
        n.lowercased().filter { !$0.isWhitespace && $0 != "·" && $0 != "-" && $0 != "_" }
    }

    // 分类推断规则与顺序同安卓 PlazaNet.inferCat / 网页版 themeCat
    static func inferCat(name: String, desc: String, tags: String) -> String {
        let s = (name + " " + desc + " " + tags).lowercased()
        func has(_ keys: [String]) -> Bool { keys.contains { s.contains($0) } }
        if has(["初音", "明日香", "绫波", "eva", "signal", "动漫", "二次元", "少女", "萌", "六花", "星际", "miku", "anime"]) { return "anime" }
        if has(["赛道", "竞速", "ktm", "bmw", "赛车", "性能", "race", "sport", "glitch", "故障", "红", "势能"]) { return "race" }
        if has(["极简", "简约", "纯净", "minimal", "光域", "小米", "hyper", "mios", "暮光"]) { return "minimal" }
        if has(["科技", "蜂窝", "战术", "数字", "仪表", "cyber", "tech", "未来", "苍穹", "凌霄"]) { return "tech" }
        return "other"
    }

    static func normalizeCat(_ cat: String) -> String? {
        let c = cat.trimmingCharacters(in: .whitespaces).lowercased()
        if c.isEmpty { return nil }
        if ["anime", "race", "minimal", "tech", "other"].contains(c) { return c }
        if c.contains("动漫") || c.contains("二次元") { return "anime" }
        if c.contains("竞速") || c.contains("赛车") || c.contains("赛道") { return "race" }
        if c.contains("极简") || c.contains("简约") { return "minimal" }
        if c.contains("科技") { return "tech" }
        if c.contains("其他") { return "other" }
        return nil
    }

    // MARK: 主题文件下载 / 本地缓存（Documents/themes/，与安卓 cacheDirThemes 对应）

    static var cacheDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("themes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cacheFileURL(_ file: String) -> URL {
        let safe = file.unicodeScalars.map { s -> Character in
            let ok = (s >= "A" && s <= "Z") || (s >= "a" && s <= "z") || (s >= "0" && s <= "9")
                || s == "." || s == "_" || s == "-"
            return ok ? Character(s) : "_"
        }
        return cacheDir.appendingPathComponent(String(safe))
    }

    func cachedData(_ file: String) -> Data? {
        cacheLock.lock()
        let hit = bytesCache[file]
        cacheLock.unlock()
        if let d = hit { return d }
        if let d = try? Data(contentsOf: Self.cacheFileURL(file)), !d.isEmpty {
            cacheLock.lock()
            bytesCache[file] = d
            cacheLock.unlock()
            return d
        }
        if let d = Self.bundledData(file), !d.isEmpty {
            cacheLock.lock()
            bytesCache[file] = d
            cacheLock.unlock()
            return d
        }
        return nil
    }

    func storeCache(file: String, data: Data) {
        cacheLock.lock()
        bytesCache[file] = data
        cacheLock.unlock()
        try? data.write(to: Self.cacheFileURL(file), options: .atomic)
    }

    /// 下载主题本体（raw 直链）。已有缓存直接返回。
    func download(_ theme: PlazaTheme) async throws -> Data {
        if let d = cachedData(theme.file) { return d }
        let data = try await Self.fetchRaw(theme.file)
        await MainActor.run { self.storeCache(file: theme.file, data: data) }
        return data
    }

    // MARK: 封面（静态渲染一帧缓存；精选轮播/详情另用实时 VM 渲染）

    func thumb(for theme: PlazaTheme) -> UIImage? {
        if let img = thumbs[theme.file] { return img }
        requestThumb(theme)
        return nil
    }

    private func requestThumb(_ theme: PlazaTheme) {
        let file = theme.file
        if thumbInFlight.contains(file) || thumbFailed.contains(file) { return }
        thumbInFlight.insert(file)
        Task { [weak self] in
            guard let self = self else { return }
            var data = self.cachedData(file)
            if data == nil {
                data = try? await Self.fetchRaw(file)
                if let d = data {
                    await MainActor.run { self.storeCache(file: file, data: d) }
                }
            }
            var image: UIImage? = nil
            if let d = data {
                // 渲染放后台队列：独立 VM 实例，不碰主页 VM
                image = await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        cont.resume(returning: ThemeRender.thumbImage(data: d))
                    }
                }
            }
            await MainActor.run {
                self.thumbInFlight.remove(file)
                if let img = image { self.thumbs[file] = img }
                else { self.thumbFailed.insert(file) }
            }
        }
    }
}
