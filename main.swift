// Smolder: a small game about your Claude Code usage.
// Reads token counts from ~/.claude/projects/**/*.jsonl. Nothing leaves this Mac.
// Build: ./install.sh (or: swiftc -O -swift-version 5 -parse-as-library main.swift -o Smolder)
import AppKit
import SwiftUI

let env = ProcessInfo.processInfo.environment
let home = FileManager.default.homeDirectoryForCurrentUser
let dataDir = env["SMOLDER_DATA"].map { URL(fileURLWithPath: $0) }
    ?? home.appendingPathComponent("Library/Application Support/Smolder")
let stateFile = dataDir.appendingPathComponent("state.json")
let limitsFile = dataDir.appendingPathComponent("limits.json")
let logsDir = home.appendingPathComponent(".claude/projects")

// MARK: Days

let dayFormat: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
}()
func dayKey(_ offset: Int, from now: Date = Date()) -> String {
    dayFormat.string(from: Calendar.current.date(byAdding: .day, value: offset, to: now)!)
}
func short(_ n: Int) -> String {
    let d = Double(n)
    func f(_ x: Double, _ s: String) -> String { String(format: x < 100 ? "%.1f" : "%.0f", x) + s }
    if d >= 999.5e6 { return f(d / 1e9, "B") }
    if d >= 999.5e3 { return f(d / 1e6, "M") }
    if d >= 1e3 { return f(d / 1e3, "K") }
    return "\(n)"
}

/// For estimates: no decimals above 10.
func about(_ n: Int) -> String {
    for (size, unit) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where Double(n) >= 9.95 * size {
        return "\(Int((Double(n) / size).rounded()))" + unit
    }
    return short(n)
}

// MARK: Token store

/// `fresh` = input + output + cache writes. `reread` = cache reads.
struct Msg: Codable { var day: String; var out: Int; var fresh: Int; var reread: Int; var t: Double? }
struct Total: Codable { var fresh = 0; var reread = 0 }
struct Room {
    var left: Int    // this week
    var today: Int   // still to burn today to use the whole week evenly; below zero = over
    var energy: Limit   // how much of today's share is used
}
struct Store: Codable {
    var offsets: [String: UInt64] = [:]
    var msgs: [String: Msg] = [:]       // recent, by message id: the logs repeat each message
    var folded: [String: Total] = [:]   // older days, kept after Claude Code deletes its logs
    var foldedBefore = ""
    var version: Int?                   // 2 added message times; older stores are read again once

    mutating func add(_ id: String, _ m: Msg) {
        if m.day < foldedBefore { return }
        if let old = msgs[id] {
            if m.out < old.out { return }
            // Same reply logged across midnight: keep the first day.
            if m.out == old.out, old.t != nil, old.day <= m.day { return }
        }
        msgs[id] = m
    }
    mutating func fold() {
        let cut = dayKey(-60)
        for (id, m) in msgs where m.day < cut {
            folded[m.day, default: Total()].fresh += m.fresh
            folded[m.day, default: Total()].reread += m.reread
            msgs[id] = nil
        }
        foldedBefore = max(foldedBefore, cut)
    }
    func burned(from a: Double, to b: Double) -> Int {
        msgs.values.reduce(0) { n, m in m.t.map { $0 >= a && $0 < b } == true ? n + m.fresh : n }
    }
    /// Tokens left before the weekly limit, judged by what each 1% has cost this week.
    func room(_ limits: Limits?) -> Room? {
        guard let l = limits, let w = l.week else { return nil }
        let now = Date().timeIntervalSince1970
        guard w.resets > now, w.used >= 3 else { return nil }   // too early in the week to judge
        let spent = burned(from: w.resets - 7 * 86400, to: l.at)
        guard spent > 0 else { return nil }
        let left = Double(spent) / w.used * max(0, 100 - w.used) - Double(burned(from: l.at, to: .infinity))
        // Share what was left this morning evenly over the days until the refill.
        let morning = max(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970, w.resets - 7 * 86400)
        let done = Double(burned(from: morning, to: .infinity))
        let target = (max(0, left) + done) / max(1, (w.resets - morning) / 86400)
        let midnight = Calendar.current.startOfDay(for: Date())
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: midnight)!.timeIntervalSince1970
        return Room(left: max(0, Int(left)), today: Int(target - done),
                    energy: Limit(used: target > 0 ? min(100, 100 * done / target) : 100, resets: min(tomorrow, w.resets)))
    }
    var days: [String: Total] {
        var d = folded
        for m in msgs.values {
            d[m.day, default: Total()].fresh += m.fresh
            d[m.day, default: Total()].reread += m.reread
        }
        return d
    }
}

/// Reads the complete lines after `offset`; returns messages and the new offset.
func readLog(_ path: String, from start: UInt64) -> ([(String, Msg)], UInt64) {
    guard let h = FileHandle(forReadingAtPath: path) else { return ([], start) }
    defer { try? h.close() }
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let df = dayFormat.copy() as! DateFormatter
    let needle = Array("\"usage\":{".utf8)
    var found: [(String, Msg)] = [], pos = start, rest = Data()
    guard (try? h.seek(toOffset: start)) != nil else { return ([], start) }

    while true {
        let more: Bool = autoreleasepool {
            guard let chunk = try? h.read(upToCount: 8 << 20), !chunk.isEmpty else { return false }
            rest.append(chunk)
            var used = 0
            rest.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let base = raw.baseAddress!
                while used < raw.count, let nl = memchr(base + used, 10, raw.count - used) {
                    let len = UnsafeRawPointer(nl) - (base + used)
                    let line = base + used
                    used += len + 1
                    guard len > 0, memmem(line, len, needle, needle.count) != nil else { continue }
                    autoreleasepool {
                        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: line), count: len, deallocator: .none)
                        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              o["type"] as? String == "assistant",
                              let m = o["message"] as? [String: Any], let id = m["id"] as? String,
                              let u = m["usage"] as? [String: Any],
                              let ts = o["timestamp"] as? String, let date = iso.date(from: ts) else { return }
                        func n(_ k: String) -> Int { u[k] as? Int ?? 0 }
                        let out = n("output_tokens")
                        found.append((id, Msg(day: df.string(from: date), out: out,
                            fresh: n("input_tokens") + out + n("cache_creation_input_tokens"),
                            reread: n("cache_read_input_tokens"), t: date.timeIntervalSince1970)))
                    }
                }
            }
            pos += UInt64(used)
            rest = Data(rest.dropFirst(used))
            return true
        }
        if !more { break }
    }
    return (found, pos)
}

func loadStore() -> Store {
    guard let d = try? Data(contentsOf: stateFile) else { return Store() }
    if let s = try? JSONDecoder().decode(Store.self, from: d) { return s }
    // Unreadable: keep a copy, because it may hold days whose logs are gone.
    try? FileManager.default.copyItem(at: stateFile, to: dataDir.appendingPathComponent("state-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
    return Store()
}
func save(_ s: Store) {
    try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateFile, options: .atomic) }
}
/// Returns true if there was anything new.
@discardableResult func scan(_ s: inout Store) -> Bool {
    if (s.version ?? 1) < 2 { s.offsets = [:]; s.version = 2 }
    var jobs: [(String, UInt64, Int)] = [], alive = Set<String>()
    if let e = FileManager.default.enumerator(at: logsDir, includingPropertiesForKeys: [.fileSizeKey]) {
        for case let u as URL in e where u.pathExtension == "jsonl" {
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            alive.insert(u.path)
            var from = s.offsets[u.path] ?? 0
            if UInt64(size) < from { from = 0 }
            if UInt64(size) > from { jobs.append((u.path, from, size - Int(from))) }
        }
    }
    s.offsets = s.offsets.filter { alive.contains($0.key) }
    if jobs.isEmpty { return false }
    jobs.sort { $0.2 > $1.2 }
    var results: [(String, [(String, Msg)], UInt64)] = []
    let lock = NSLock(), q = OperationQueue()
    q.maxConcurrentOperationCount = 4; q.qualityOfService = .utility
    for j in jobs {
        q.addOperation {
            let (m, end) = readLog(j.0, from: j.1)
            lock.lock(); results.append((j.0, m, end)); lock.unlock()
        }
    }
    q.waitUntilAllOperationsAreFinished()
    for (path, msgs, end) in results {
        for (id, m) in msgs { s.add(id, m) }
        s.offsets[path] = end
    }
    s.fold()
    return true
}

// MARK: Plan limits (written by the status line)

struct Limit: Codable { var used: Double; var resets: Double }
struct Limits: Codable { var five: Limit?; var week: Limit?; var at: Double }

/// Claude Code runs `Smolder --statusline` and pipes in JSON that includes the plan limits.
func statusline() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let o = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return }
    var line = [(o["model"] as? [String: Any])?["display_name"] as? String].compactMap { $0 }
    if let r = o["rate_limits"] as? [String: Any] {
        func get(_ k: String) -> Limit? {
            guard let w = r[k] as? [String: Any], let u = (w["used_percentage"] as? NSNumber)?.doubleValue,
                  let t = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
            return Limit(used: u, resets: t)
        }
        let l = Limits(five: get("five_hour"), week: get("seven_day"), at: Date().timeIntervalSince1970)
        if l.five != nil || l.week != nil {
            try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(l) { try? d.write(to: limitsFile, options: .atomic) }
        }
        if let w = l.week { line.append("week \(Int(w.used.rounded()))% used") }
        if let f = l.five { line.append("5 hours \(Int(f.used.rounded()))% used") }
    }
    print(line.joined(separator: " · "))
}

// MARK: Game rules

let ranks = [(1, "Spark"), (5, "Match"), (10, "Campfire"), (15, "Bonfire"), (20, "Furnace"),
             (30, "Volcano"), (40, "Sun"), (50, "Supernova")]
func need(_ level: Int) -> Int { level <= 1 ? 0 : 500_000 * level * level }

struct Game {
    var today = 0, usual = 0, total = 0, reread = 0, level = 1, streak = 0
    var week: [(label: String, n: Int)] = [], since = "", limits: Limits?, room: Room?
    var rank: String { ranks.last { $0.0 <= level }!.1 }
    var progress: Double { Double(total - need(level)) / Double(need(level + 1) - need(level)) }

    init(_ s: Store, _ limits: Limits?) { self.init(s.days, limits, s.room(limits)) }
    init(_ days: [String: Total], _ limits: Limits?, _ room: Room? = nil) {
        self.limits = limits; self.room = room
        today = days[dayKey(0)]?.fresh ?? 0
        total = days.values.reduce(0) { $0 + $1.fresh }
        reread = days.values.reduce(0) { $0 + $1.reread }
        while total >= need(level + 1) { level += 1 }
        let before = (1...7).compactMap { days[dayKey(-$0)]?.fresh }.filter { $0 > 0 }
        usual = before.isEmpty ? 0 : before.reduce(0, +) / before.count
        var i = today > 0 ? 0 : -1
        while (days[dayKey(i)]?.fresh ?? 0) > 0 { streak += 1; i -= 1 }
        let f = DateFormatter(); f.dateFormat = "EEEEEE"
        week = (-6...0).map { (f.string(from: Calendar.current.date(byAdding: .day, value: $0, to: Date())!), days[dayKey($0)]?.fresh ?? 0) }
        if let first = days.filter({ $0.value.fresh > 0 }).keys.min(), let d = dayFormat.date(from: first) {
            f.dateFormat = "d MMM"; since = f.string(from: d)
        }
    }
}

// MARK: View

let ink = Color(red: 0.10, green: 0.07, blue: 0.05)
let ground = Color(red: 1.0, green: 0.79, blue: 0.18)
let hot = Color(red: 0.80, green: 0.11, blue: 0.07)

// MARK: Characters

/// One 24x24 pixel character per rank. b and g are the parts of the eyes that vanish in a blink
/// (skin shows instead); 1 and 2 are sparkles that take turns; the top `sway` rows flicker.
struct Character24 { var sway: Int, skin: Character, rows: [String] }
let palette: [Character: Color] = ["1": "#ffde59", "2": "#ff801a", "k": "#1a120d", "R": "#b3200f", "r": "#e63319", "o": "#ff801a", "y": "#ffde59", "w": "#ffffff", "c": "#ff8f7a", "n": "#6b3a1c", "N": "#b06a33", "d": "#3d4450", "s": "#667080", "S": "#97a2b3", "v": "#4a2536", "V": "#7d4458", "p": "#7c3aed", "P": "#ff5fa8", "b": "#1a120d", "g": "#ffffff"].mapValues { (hex: String) in
    let n = Int(hex.dropFirst(), radix: 16)!
    return Color(red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
}
let characters: [String: Character24] = [
    "Spark": Character24(sway: 0, skin: "y", rows: [
        "........................", "........................", "........................",
        "........................", ".................1......", "........................",
        "....1...................", "...........kk...........", "..........kook.....2....",
        ".........kkookk.........", "........kooooook........", ".......koyyyyyyok.......",
        "......kooyyyyyyook......", "....kkkoygbyygbyokkk....", "...kooooybbyybbyooook...",
        "....kkkoykkyykkyokkk....", "......kooyykkyyook......", ".......koyyyyyyok.......",
        "........kooooook........", ".........kkookk.........", ".....2....kook....1.....",
        "...........kk...........", "........................", "........................"]),
    "Match": Character24(sway: 7, skin: "y", rows: [
        "..............k.........", ".............krk........", ".............krk........",
        "............krrk........", "...........krrrk........", "..........krrorrk.......",
        "..........krrorrk.......", ".........krroorrk.......", "........krroooorrk......",
        ".......kryyyyyyrrk......", "......krrgbyygborrk.....", "......krybbyybbyrrk.....",
        "......krykkyykkyork.....", "......kroyykkyyork......", "......kroyyyyyyork......",
        ".......kroooooork.......", "........krrrrrrk........", ".........kNNNnk.........",
        ".........kNNNnk.........", ".........kNNNnk.........", ".........knnnnk.........",
        ".........kNNNnk.........", ".........kNNNnk.........", "..........kkkk.........."]),
    "Campfire": Character24(sway: 9, skin: "y", rows: [
        ".........k..............", "........krk.............", "........krk.............",
        "........krrk............", ".......krrrrk...........", ".......krrrrrk..........",
        ".......krrorrk..........", "......krrrorrrk....k....", "....k.krrooorrrk..krk...",
        "...krkrrroooorrrk.krk...", "...krkrroooyyorrrkrrk...", "...krrrroooyyoorrkrrk...",
        "...krrrgbyyyyyygbrrrk...", "...krrrbbyyyyyybbrrrk...", "..krrrokkykyykykkrrrrk..",
        "..krrrcyyyykkyyyycrrrk..", "..krrroyyyyyyyyyyorrrk..", "..krrrooyyyyyyyyorrrrk..",
        "..kkrrroyyyyyyyyorrrkk..", ".kyyNNNNNNNNNNNNNNNNyyk.", ".kooNNnnnnNNNnnnnnNNook.",
        ".koonnnnnnnnnnnnnnnnook.", ".kyynnnnnnnnnnnnnnnnyyk.", "..kkkkkkkkkkkkkkkkkkkk.."]),
    "Bonfire": Character24(sway: 10, skin: "y", rows: [
        ".............krk........", ".............krk........", "............krrrk.......",
        "...........krrrrk.......", "...........krrrrk....k..", "..k.......krrorrrk..kRk.",
        ".kRk.....krrrorrrk..kRk.", ".kRk....krrrooorrrkkRRk.", ".kRRk..krrroooorrrkkRRk.",
        ".kRRk.krrrrooooorrrrRRk.", ".kRRrkkrrrooyooorrrrRRk.", ".kRRrRrrroooyyooorrrRRk.",
        ".kRRrrrroooyyyooorrrRRk.", "kRRRrrroooyyyyyooorrrRRk", "kRRrrrooyyyyyyyyoorrrrRk",
        "kRRrrrogbyyyyyygboorrrRk", "kRRrroybbyyyyyybbyoorrRk", "kRRroyykkyyyyyykkyyorRRk",
        "kRRrrycyyykwwkyyycyorRRk", "kRRrroyyyyykkyyyyyorrRRk", ".kRRroyyyyyyyyyyyyorRRk.",
        ".kRRrroyyyyyyyyyyorrRk..", "..kkkkroyyyyyyyyorkkk...", "......kkkkkkkkkkkk......"]),
    "Furnace": Character24(sway: 7, skin: "y", rows: [
        "........krk.............", "........krk..kkkkkkk....", ".......krrk.kSSSSSSSk...",
        "......krork.kSSSSSSSk...", "......krork..ksssddk....", ".....kroorrk.ksssddk....",
        ".....krooork.ksssddk....", "...kkkroookkkksssddkk...", "..kSSSSSSSSSSSSSSSSSSk..",
        "..kSSSSSSSSSSSSSSSSSSk..", "..kssssssssssssssssddk..", "..kswskrrrrrrrrrrkswdk..",
        "..kssskyyyyyyyyyyksddk..", "..kssskygbyyyygbyksddk..", "..kssskybbyyyybbyksddk..",
        "..kssskykkyyyykkyksddk..", "..kssskcyyykkyyycksddk..", "..kssskyyyyyyyyyyksddk..",
        "..kswskooooooooookswdk..", "..kssskkkkkkkkkkkksddk..", "..kddddddddddddddddddk..",
        "..kddddddddddddddddddk..", "...kddddkkkkkkkkddddk...", "....kkkk........kkkk...."]),
    "Volcano": Character24(sway: 6, skin: "V", rows: [
        "............krk.........", "............krk.........", ".....k.....krrk...k.....",
        "....1rk...krorrk.krk....", ".....krk.krrorrkkrk.2...", ".....krrkrrooorkrrk.....",
        ".....krrkroooorrrrk.....", ".....krryyyyyyyyrrk.....", "..2..krroooooooorrk.....",
        "......kVroVrVorrvk...1..", "......kVroVVVoVrvk......", ".....kVVVrVVVrVvvvk.....",
        ".....kVVVrVVVVVvvvk.....", "....kVVVVVVVVVVVvvvk....", "....kVVVVVVVVVVVvvvk....",
        "...kVVVgbVVVVVVgbvvvk...", "...kVVVbbVVVVVVbbvvvk...", "..kVVVVkkVVVVVVkkvvvvk..",
        "..kVVVcVVVkwwkVVVcvvvk..", "..kVVVVVVVVkkVVVVvvvvk..", ".kVVVVVVVVVVVVVVVvvvvvk.",
        "kVVVVVVVVVVVVVVVVvvvvvvk", "VVVVVVVVVVVVVVVVVVvvvvvv", "kkkkkkkkkkkkkkkkkkkkkkkk"]),
    "Sun": Character24(sway: 0, skin: "y", rows: [
        "........................", "......k....k.....k......", ".....kok..krk..kkok.....",
        ".....kook.krrkkoook.....", ".....koookkookooook.....", "......kooyyyyyoook......",
        "....kkkyyyyyyyyyokkk....", "...krryyyyyyyyyyyorrk...", "...kroyyyyyyyyyyyyork...",
        "....kkkkkkkkkkkkkkkkk...", ".kkkoykwwkkyykwwkkoookkk", "kooooykwkkkyykwkkkoooooo",
        "oooooykkkkkyykkkkkoooook", "kkkooyyyyyyyyyyyyyookkk.", "...kkoycykyyyykycyok....",
        "...kroyyyykkkkyyyoork...", "...krroyyyyyyyyyoorrk...", "....kkkoyyyyyyyookkk....",
        "......kooooooooook......", ".....kooookookkoook.....", ".....koookkrrk.kook.....",
        ".....kokk..krk..kok.....", "......k.....k....k......", "........................"]),
    "Supernova": Character24(sway: 0, skin: "w", rows: [
        "..........kppk..........", ".......2.kppppk.........", ".........kpPPpk.........",
        "...1....kpPPPPpk....2...", ".....kkkkpPPPPpkkkk.....", "....kpppppyyyypppppk....",
        "....kpPPPwwwwwyPPPpk....", "....kpPywwwwwwwyyPpk....", "...kkpPwwwwwwwwwyPpkk.1.",
        ".kkpppywwwwwwwwwwypppkk.", "kppPPywwgbwwwwgbwyyPPppk", "ppPPPywwbbwwwwbbwyyPPPpp",
        "ppPPPywwkkwwwwkkwyyPPPpp", "kppPPyycwwkwwkwwcyyPPppk", ".kkpppywwwwkkwwwyypppkk.",
        ".1.kkpPywwwwwwwyyPpkk...", "....kpPyyywwwyyyyPpk....", "....kpPPPyyyyyyPPPpk....",
        "....kpppppyyyypppppk....", ".....kkkkpPPPPpkkkk.....", "...2....kpPPPPpk....1...",
        ".........kpPPpk.........", ".........kppppk.........", "..........kppk.........."]),
]

struct Flame: View {
    var rank: String, px: CGFloat, asleep: Bool, still: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.28, paused: still)) { t in
            let tick = still ? 0 : Int(t.date.timeIntervalSinceReferenceDate / 0.28)
            Canvas { c, size in
                guard let who = characters[rank] else { return }
                let x0 = ((size.width - 24 * px) / 2).rounded(), y0 = size.height - 24 * px
                let shut = asleep || (!still && tick % 14 == 0)
                for (y, row) in who.rows.enumerated() {
                    // The fire sways; the face stays put.
                    let sway = asleep || y >= who.sway ? 0 : [0, 1, 0, -1][(tick + y / 3) % 4]
                    for (x, ch) in row.enumerated() where ch != "." {
                        if ch == "1" || ch == "2", asleep || (tick % 2 == 0) != (ch == "1") { continue }
                        let k = shut && (ch == "b" || ch == "g") ? who.skin : ch
                        c.fill(Path(CGRect(x: x0 + CGFloat(x + sway) * px, y: y0 + CGFloat(y) * px, width: px, height: px)), with: .color(palette[k] ?? ink))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Blocks: View {
    var value: Double, color = ink
    var body: some View {
        let n = 20, lit = value <= 0 ? 0 : max(1, Int((min(value, 1) * Double(n)).rounded(.down)))
        HStack(spacing: 2) {
            ForEach(0..<n, id: \.self) { Rectangle().fill($0 < lit ? color : ink.opacity(0.15)) }
        }.frame(height: 10)
    }
}

struct Card: View {
    var g: Game, loading: Bool, still: Bool

    func text(_ s: String, _ size: CGFloat = 12, _ w: Font.Weight = .medium) -> some View {
        Text(s).font(.system(size: size, weight: w, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
    func energy(_ name: String, _ l: Limit) -> some View {
        let reset = l.resets <= Date().timeIntervalSince1970
        let left = reset ? 100 : max(0, 100 - l.used)
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE j:mm")
        return VStack(spacing: 4) {
            HStack {
                text(name, 12, .bold); Spacer()
                text("\(Int(left.rounded()))% left" + (reset ? "" : ", refills \(f.string(from: Date(timeIntervalSince1970: l.resets)))"))
            }
            Blocks(value: left / 100, color: left < 20 ? hot : ink)
        }
    }
    var body: some View {
        let heat = g.usual == 0 ? 1 : Double(g.today) / Double(g.usual)
        let top = max(1, g.week.map(\.n).max() ?? 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 14) {
                Flame(rank: g.rank, px: g.today == 0 || heat < 0.5 ? 3 : 4, asleep: g.today == 0, still: still)
                    .frame(width: 112, height: 100)
                VStack(alignment: .leading, spacing: 1) {
                    text("Level \(g.level)", 34, .heavy)
                    text(g.rank, 17, .bold)
                    text(g.streak == 1 ? "1 day in a row" : "\(g.streak) days in a row", 13).padding(.top, 4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Blocks(value: g.progress, color: hot)
                text(loading ? "Counting your tokens…" : "\(short(need(g.level + 1) - g.total)) tokens to level \(g.level + 1)")
            }
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    text(short(g.today), 34, .heavy)
                    text("tokens burned today", 12, .bold)
                    text(g.usual > 0 && g.today > g.usual ? "\(short(g.today - g.usual)) over your usual day" : "usual day \(short(g.usual))")
                        .help("Your usual day is the average of the 7 days before today.")
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(g.week.enumerated()), id: \.offset) { i, d in
                        VStack(spacing: 3) {
                            Rectangle().fill(i == 6 ? hot : ink).frame(width: 13, height: max(2, 50 * CGFloat(d.n) / CGFloat(top)))
                            text(d.label, 10, i == 6 ? .heavy : .bold).foregroundStyle(i == 6 ? hot : ink).fixedSize().frame(width: 15)
                        }.help(i == 6 ? "Today: \(short(d.n)) tokens" : "\(short(d.n)) tokens")
                    }
                }
            }
            Rectangle().fill(ink).frame(height: 2)
            if let l = g.limits {
                if let w = l.week { energy("Weekly energy", w) }
                if let f = l.five { energy("5-hour energy", f) }
                if let r = g.room {
                    energy("Today's energy", r.energy)
                    let over = r.today <= 0
                    HStack(spacing: 12) {
                        text(over ? "Done" : "~" + about(r.today), 34, .heavy).fixedSize()
                        VStack(alignment: .leading, spacing: 0) {
                            text(over ? "for today, save the rest" : "more to burn today", 13, .bold)
                            text("~\(about(r.left)) left this week")
                        }
                    }.help("Burn this much each day and you use your whole weekly limit by the refill. It is an estimate from what each 1% has cost so far this week.")
                } else if let w = g.limits?.week, w.used < 3 || w.resets <= Date().timeIntervalSince1970 {
                    text("Fresh week. Today's target shows up soon.", 13, .bold)
                }
            } else {
                text("Energy left shows up after your next Claude reply")
            }
            text("\(short(g.total)) burned since \(g.since), plus \(short(g.reread)) re-read", 11)
                .help("Burned = what you sent, what Claude wrote, and context saved to cache. Re-read = saved context Claude read again.")
        }
        .foregroundStyle(ink)
        .padding(18)
        .frame(width: 310)
        .background(ground)
        .environment(\.colorScheme, .light)
    }
}

/// Made-up numbers for the README picture: Smolder --snapshot card.png --demo
func demo() -> Game {
    let n = [5.1, 8.4, 6.0, 3.2, 7.7, 9.6, 4.3, 6.8, 5.5, 8.1, 4.9, 7.2]
    var d: [String: Total] = [:]
    for (i, m) in n.enumerated() { d[dayKey(-i)] = Total(fresh: Int(m * 1e6), reread: Int(m * 55e6)) }
    let now = Date().timeIntervalSince1970
    return Game(d, Limits(five: Limit(used: 35, resets: now + 2 * 3600), week: Limit(used: 42, resets: now + 4 * 86400), at: now),
                Room(left: 28_400_000, today: 3_100_000,
                     energy: Limit(used: 62, resets: Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 + 86400)))
}

// MARK: App

final class Model: ObservableObject {
    @Published var game = Game([:], nil)
    @Published var loading = true
    private let q = DispatchQueue(label: "scan", qos: .utility)
    private var store: Store?, busy = false, unsaved = false, saved = Date.distantPast
    var changed: () -> Void = {}

    func refresh() {
        if busy { return }
        busy = true
        q.async { [self] in
            var s = store ?? loadStore()
            if scan(&s) { unsaved = true }
            store = s
            // The file is a few MB, so write it at most every 5 minutes. A crash only means re-reading a little.
            if unsaved, Date().timeIntervalSince(saved) > 300 { save(s); saved = Date(); unsaved = false }
            let g = Game(s, readLimits())
            DispatchQueue.main.async { self.game = g; self.loading = false; self.busy = false; self.changed() }
        }
    }
}
func readLimits() -> Limits? {
    (try? Data(contentsOf: limitsFile)).flatMap { try? JSONDecoder().decode(Limits.self, from: $0) }
}

struct Live: View {
    @ObservedObject var model: Model
    @ObservedObject var vis: Visibility
    @Environment(\.accessibilityReduceMotion) var calm
    var body: some View { Card(g: model.game, loading: model.loading, still: calm || !vis.on) }
}
final class Visibility: ObservableObject { @Published var on = true }

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    let model = Model(), deskVis = Visibility(), popVis = Visibility()
    var item: NSStatusItem!, panel: NSPanel!, pop = NSPopover(), timer: Timer?
    let prefs = UserDefaults.standard

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "flame.fill", accessibilityDescription: "Tokens burned today")
        item.button?.imagePosition = .imageLeading
        item.button?.target = self; item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        popVis.on = false
        pop.behavior = .transient; pop.delegate = self
        let hc = NSHostingController(rootView: Live(model: model, vis: popVis)); hc.sizingOptions = .preferredContentSize
        pop.contentViewController = hc

        let host = NSHostingController(rootView: Live(model: model, vis: deskVis).clipShape(RoundedRectangle(cornerRadius: 20)))
        host.sizingOptions = .preferredContentSize
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isMovableByWindowBackground = true; panel.hidesOnDeactivate = false; panel.delegate = self
        panel.contentView?.menu = menu()
        host.view.layoutSubtreeIfNeeded(); panel.setContentSize(host.view.fittingSize)
        if !panel.setFrameUsingName("widget"), let s = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: s.maxX - 310 - 24, y: s.maxY - 64))
        }
        panel.setFrameAutosaveName("widget")
        applyLevel()
        if !prefs.bool(forKey: "hidden") { panel.orderFrontRegardless() }

        model.changed = { [weak self] in
            guard let self else { return }
            self.item.button?.title = " " + short(self.model.game.today)
            self.panel.invalidateShadow()
        }
        model.refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.model.refresh() }
        timer?.tolerance = 2
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reload), name: NSWorkspace.didWakeNotification, object: nil)
    }
    func applyLevel() {
        let top = prefs.bool(forKey: "onTop")
        panel.level = top ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = top ? [.canJoinAllSpaces] : [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }
    func windowDidChangeOcclusionState(_ n: Notification) { deskVis.on = panel.occlusionState.contains(.visible) }
    func popoverDidShow(_ n: Notification) { popVis.on = true }
    func popoverDidClose(_ n: Notification) { popVis.on = false }

    func menu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, _ on: Bool = false) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off
        }
        add("Show on desktop", #selector(toggleShown), !prefs.bool(forKey: "hidden"))
        add("Keep on top of windows", #selector(toggleTop), prefs.bool(forKey: "onTop"))
        add("Refresh now", #selector(reload))
        m.addItem(.separator())
        add("Quit Smolder", #selector(quit))
        return m
    }
    @objc func clicked() {
        guard let b = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
        } else if pop.isShown { pop.performClose(nil) } else {
            model.refresh()
            pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
        }
    }
    @objc func toggleShown() {
        let hide = !prefs.bool(forKey: "hidden"); prefs.set(hide, forKey: "hidden")
        if hide { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
        panel.contentView?.menu = menu()
    }
    @objc func toggleTop() {
        prefs.set(!prefs.bool(forKey: "onTop"), forKey: "onTop"); applyLevel()
        if !prefs.bool(forKey: "hidden") { panel.orderFrontRegardless() }
        panel.contentView?.menu = menu()
    }
    @objc func reload() { model.refresh() }
    @objc func quit() { NSApp.terminate(nil) }
}

@main struct Main {
    @MainActor static func main() {
        let a = CommandLine.arguments
        if a.contains("--statusline") { statusline(); return }
        if a.contains("--dump") {
            var s = loadStore(); if scan(&s) { save(s) }
            for (d, t) in s.days.sorted(by: { $0.key < $1.key }) { print(d, t.fresh, t.reread) }
            return
        }
        if let i = a.firstIndex(of: "--snapshot"), a.count > i + 1 {
            var g: Game
            if a.contains("--demo") { g = demo() } else {
                var s = loadStore(); if scan(&s) { save(s) }; g = Game(s, readLimits())
            }
            if let i = a.firstIndex(of: "--level"), a.count > i + 1, let l = Int(a[i + 1]) { g.level = l }
            let r = ImageRenderer(content: Card(g: g, loading: false, still: true)); r.scale = 2
            if let t = r.nsImage?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                try? p.write(to: URL(fileURLWithPath: a[i + 1]))
            }
            return
        }
        let app = NSApplication.shared, d = App()
        app.delegate = d; app.setActivationPolicy(.accessory)
        withExtendedLifetime(d) { app.run() }
    }
}
