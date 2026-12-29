import Foundation
import CryptoKit

// MARK: - 广场直写（与安卓 PlazaNet 同通道）
//
// 上传免审核直达广场、在线反馈直达后台、使用次数真实回写（保存+刷入）、
// 打开广场 ping 统计。令牌与安卓版同一把、分片拼法一致，运行时拼出；
// 不要打印、不要写日志。用户已确认该风险（与安卓一致，可随时作废换新）。

enum PlazaWrite {
    private static let apiThemes = "https://gitee.com/api/v5/repos/shan-you-lun/ntm-themes/contents/"
    private static let apiStats = "https://gitee.com/api/v5/repos/shan-you-lun/ntm-stats/contents/"
    private static let keyParts = ["97ce8698", "c3527e0c", "bc8c741a", "01e456e4"]
    private static var key: String { keyParts.joined() }

    /// 本机匿名设备号（反馈/统计用，存 UserDefaults，同安卓 devId）
    static var deviceId: String {
        let d = UserDefaults.standard
        if let v = d.string(forKey: "devId"), !v.isEmpty { return v }
        let v = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        d.set(v, forKey: "devId")
        return v
    }

    private struct Resp { var code: Int; var body: Data
        var ok: Bool { (200..<300).contains(code) } }

    private static func request(_ method: String, _ url: String,
                                json: [String: Any]? = nil) async throws -> Resp {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("NTMPreview/1.0.2 (iOS)", forHTTPHeaderField: "User-Agent")
        if let json = json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        return Resp(code: (resp as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    private static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    private static func b64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    private static func jsonText(_ obj: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// contents API 读 JSON 文件：返回 (对象, sha)；文件不存在（200+[] 或 404）返回 nil
    private static func fetchJson(_ path: String) async throws -> (obj: [String: Any], sha: String)? {
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let r = try await request("GET", apiThemes + encodePath(path) + "?access_token=\(key)&t=\(ts)")
        let text = String(data: r.body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if r.code == 404 || (r.ok && (text.isEmpty || text.hasPrefix("["))) { return nil }
        guard r.ok,
              let wrap = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        let content = (wrap["content"] as? String ?? "").filter { !$0.isWhitespace }
        let decoded = Data(base64Encoded: content) ?? Data()
        let obj = (try? JSONSerialization.jsonObject(with: decoded)) as? [String: Any] ?? [:]
        return (obj, wrap["sha"] as? String ?? "")
    }

    private static func putJson(_ path: String, _ obj: [String: Any],
                                sha: String?, message: String) async -> Bool {
        var body: [String: Any] = ["access_token": key, "content": b64(jsonText(obj)),
                                   "message": message]
        if let sha = sha, !sha.isEmpty { body["sha"] = sha }
        let r = try? await request(sha == nil || sha!.isEmpty ? "POST" : "PUT",
                                   apiThemes + encodePath(path), json: body)
        return r?.ok ?? false
    }

    private static func serverMsg(_ r: Resp) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
              var m = (o["message"] as? String)?.trimmingCharacters(in: .whitespaces),
              !m.isEmpty else { return "" }
        if m.count > 80 { m = String(m.prefix(80)) }
        return "：" + m
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: 上传主题（免审核，查重后直接上架；返回可直接展示的文案，同安卓）

    static func upload(data: Data, name: String, author: String, desc: String) async -> String {
        if data.isEmpty { return "上传失败：主题文件为空" }
        if data.count > 1048576 { return "主题超过1MB，传不了" }
        var themeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for ext in [".ntm", ".bin"] where themeName.lowercased().hasSuffix(ext) {
            themeName = String(themeName.dropLast(ext.count)).trimmingCharacters(in: .whitespaces)
        }
        if themeName.isEmpty { return "上传失败：主题名字不能为空" }
        let themeAuthor = author.trimmingCharacters(in: .whitespaces).isEmpty
            ? "匿名" : author.trimmingCharacters(in: .whitespaces)
        let themeDesc = desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "用户上传" : desc.trimmingCharacters(in: .whitespacesAndNewlines)

        let index: [String: Any]
        do {
            guard let got = try await fetchJson("index.json") else {
                return "上传失败：读取广场列表失败，检查网络后重试"
            }
            index = got.obj
        } catch { return "上传失败：读取广场列表失败，检查网络后重试" }
        let themes = index["themes"] as? [[String: Any]] ?? []

        // 查重一：同名（忽略大小写与空格）
        func norm(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespaces).lowercased().filter { !$0.isWhitespace }
        }
        for t in themes where norm(t["name"] as? String ?? "") == norm(themeName) {
            return "广场已有同名主题《\(t["name"] as? String ?? themeName)》，重复上传已拦截。换个名字或先确认不是同一个。"
        }
        // 查重二：内容哈希相同（大小接近候选最多 12 个）
        let myHash = sha256Hex(data)
        let myKb = Int((Double(data.count) / 1024.0).rounded())
        var checked = 0
        for t in themes where checked < 12 {
            let kb = (t["size_kb"] as? NSNumber)?.intValue ?? 0
            guard abs(kb - myKb) <= 1, let file = t["file"] as? String, !file.isEmpty,
                  let url = PlazaStore.rawURL(file) else { continue }
            checked += 1
            if let (cand, _) = try? await URLSession.shared.data(from: url),
               cand.count == data.count, sha256Hex(cand) == myHash {
                return "这个主题和广场已有的《\(t["name"] as? String ?? "")》内容一模一样，重复上传已拦截。"
            }
        }

        // 上传文件本体
        let fname = "user-\(Int(Date().timeIntervalSince1970 * 1000)).ntm"
        let upBody: [String: Any] = ["access_token": key,
                                     "content": data.base64EncodedString(),
                                     "message": "广场上传 \(themeName)"]
        guard let up = try? await request("POST", apiThemes + fname, json: upBody) else {
            return "上传失败，检查网络后重试"
        }
        if !up.ok { return "上传失败（HTTP \(up.code)）" + serverMsg(up) }

        // 更新 index.json 上架；sha 冲突重读重试一次
        for attempt in 0..<2 {
            do {
                guard let got = try await fetchJson("index.json") else {
                    if attempt == 1 { return "主题文件已上传，但上架失败，稍后再试" }
                    continue
                }
                var idx = got.obj
                var arr = idx["themes"] as? [[String: Any]] ?? []
                arr.append(["id": String(fname.dropLast(4)), "name": themeName,
                            "author": themeAuthor, "desc": themeDesc, "file": fname,
                            "size_kb": myKb, "ts": Int(Date().timeIntervalSince1970 * 1000),
                            "cat": PlazaStore.inferCat(name: themeName, desc: themeDesc, tags: "")])
                idx["themes"] = arr
                if await putJson("index.json", idx, sha: got.sha, message: "广场上架 \(themeName)") {
                    return "上传成功！大家都能在广场下载了"
                }
                if attempt == 1 { return "主题文件已上传，但上架失败，稍后再试" }
            } catch {
                if attempt == 1 { return "主题文件已上传，但上架失败，检查网络后稍后再试" }
            }
        }
        return "主题文件已上传，但上架失败，稍后再试"
    }

    // MARK: 在线反馈（直达后台私有仓库，同安卓）

    static func feedback(cat: String, text: String, contact: String, version: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let payload: [String: Any] = ["v": 1, "ts": fmt.string(from: Date()),
                                      "dev": deviceId, "app": version, "cat": cat,
                                      "text": trimmed,
                                      "contact": contact.trimmingCharacters(in: .whitespaces)]
        let url = apiStats + "feedback/\(deviceId)_\(Int(Date().timeIntervalSince1970 * 1000)).json"
        let body: [String: Any] = ["access_token": key, "content": b64(jsonText(payload)),
                                   "message": "feedback"]
        return (try? await request("POST", url, json: body))?.ok ?? false
    }

    /// 打开广场私有统计 ping，失败静默（同安卓）
    static func ping() {
        Task {
            let url = apiStats + "pings/\(deviceId)_\(Int(Date().timeIntervalSince1970 * 1000)).json"
            _ = try? await request("POST", url,
                                   json: ["access_token": key, "content": b64("{}"),
                                          "message": "ping"])
        }
    }

    // MARK: 真实使用计数（保存+刷入，离线队列+事件号防重复，同安卓 bumpUse）

    private static let queueLock = NSLock()
    private static var flushing = false

    /// 记录一次真实使用：先落本机队列（唯一事件号），联网补报，失败留队列下次补。
    static func recordUse(file: String, kind: String) {
        if file.isEmpty { return }
        queueLock.lock()
        var q = loadQueue()
        q.append(["id": UUID().uuidString, "file": file, "kind": kind,
                  "ts": Int(Date().timeIntervalSince1970 * 1000)])
        saveQueue(q)
        queueLock.unlock()
        flushQueue()
    }

    static func flushQueue() {
        queueLock.lock()
        if flushing { queueLock.unlock(); return }
        flushing = true
        queueLock.unlock()
        Task {
            while true {
                queueLock.lock()
                let ev = loadQueue().first
                queueLock.unlock()
                guard let ev = ev,
                      let file = ev["file"] as? String,
                      let kind = ev["kind"] as? String,
                      let id = ev["id"] as? String else { break }
                let ok = await bumpUse(file: file, kind: kind, eventId: id)
                if !ok { break }
                queueLock.lock()
                saveQueue(loadQueue().filter { ($0["id"] as? String) != id })
                queueLock.unlock()
            }
            queueLock.lock(); flushing = false; queueLock.unlock()
        }
    }

    private static func loadQueue() -> [[String: Any]] {
        guard let raw = UserDefaults.standard.data(forKey: "useQueue"),
              let arr = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]]
        else { return [] }
        return arr
    }

    private static func saveQueue(_ q: [[String: Any]]) {
        if let raw = try? JSONSerialization.data(withJSONObject: q) {
            UserDefaults.standard.set(raw, forKey: "useQueue")
        }
    }

    private static func bumpUse(file: String, kind: String, eventId: String) async -> Bool {
        let isFlash = kind == "flash"
        for _ in 0..<3 {
            do {
                // 1) counts.json 旧总数（算 base）
                var legacyTotal = 0
                var counts: [String: Any] = [:]
                var countsSha: String? = nil
                if let got = try await fetchJson("counts.json") {
                    counts = got.obj; countsSha = got.sha.isEmpty ? nil : got.sha
                    if let o = counts[file] as? [String: Any] {
                        legacyTotal = (o["use"] as? NSNumber)?.intValue ?? 0
                    } else {
                        legacyTotal = (counts[file] as? NSNumber)?.intValue ?? 0
                    }
                }
                // 2) usage_detail.json 明细+事件号
                var detail: [String: Any] = [:]
                var detailSha: String? = nil
                if let got = try await fetchJson("usage_detail.json") {
                    detail = got.obj; detailSha = got.sha.isEmpty ? nil : got.sha
                }
                var themes = detail["themes"] as? [String: Any] ?? [:]
                var events = detail["events"] as? [String] ?? []
                let seen = events.contains(eventId)
                var entry = themes[file] as? [String: Any] ?? [:]
                var save = (entry["save"] as? NSNumber)?.intValue ?? 0
                var flash = (entry["flash"] as? NSNumber)?.intValue ?? 0
                let base = entry["base"] != nil
                    ? ((entry["base"] as? NSNumber)?.intValue ?? 0)
                    : max(0, legacyTotal - save - flash)
                if !seen {
                    if isFlash { flash += 1 } else { save += 1 }
                    entry["base"] = base; entry["save"] = save; entry["flash"] = flash
                    themes[file] = entry
                    events.append(eventId)
                    if events.count > 4000 { events.removeFirst(events.count - 4000) }
                    detail["themes"] = themes; detail["events"] = events
                    let wrote = await putJson("usage_detail.json", detail, sha: detailSha,
                                              message: "使用计数")
                    if !wrote { continue }
                }
                // 3) counts.json 总数对齐
                let target = max(legacyTotal, base + save + flash)
                if (counts[file] as? NSNumber)?.intValue == target, countsSha != nil { return true }
                counts[file] = target
                if await putJson("counts.json", counts, sha: countsSha, message: "使用计数") {
                    return true
                }
            } catch { continue }
        }
        return false
    }
}
