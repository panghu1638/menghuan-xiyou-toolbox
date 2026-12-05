import Foundation
import CoreGraphics
import Vision
import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import Darwin

// MARK: - Models

struct WindowBounds: Codable {
    let wid: UInt32
    let x: Double
    let y: Double
    let w: Double
    let h: Double
}

struct OCRItem {
    let text: String
    let rx: Double
    let ry: Double
}

enum GameState: String, Codable {
    case charSelect = "char_select"
    case enterGate = "enter_gate"
    case ingame = "ingame"
    case merchantDialog = "merchant_dialog"
    case shopOpen = "shop_open"
    case sysMenu = "sys_menu"
    case exitConfirm = "exit_confirm"
    case shareOverlay = "share_overlay"
    case mirrorDisconnected = "mirror_disconnected"
    case unknown = "unknown"
}

struct ParsedPriceInfo {
    let unitPrice: Int?
    let totalPrice: Int?
    let cash: Int?
    let stock: Int?
    let itemVerified: Bool
}

struct BuyGuardResult: Equatable {
    let allowed: Bool
    let reason: String
}

struct Timings: Codable {
    var login: Double?
    var merchant: Double?
    var buy: Double?
    var logout: Double?
}

struct PersistedState: Codable {
    var paused: Bool = false
    var pause_reason: String? = nil
    var paused_at: String? = nil
    var consecutive_errors: Int = 0
    var last_price: Int? = nil
    var last_cash: Int? = nil
    var last_stock: Int? = nil
    var last_run_at: String? = nil
}

struct HistoryRecord: Codable {
    let ts: String
    let ok: Bool
    let unit_price: Int?
    let cash: Int?
    let stock: Int?
    let bought_count: Int
    let buy_prices: [Int]
    let pause_task: Bool
    let pause_reason: String?
    let error: String?
    let elapsed_sec: Double
}

struct WatchStatusFile: Codable {
    var running: Bool
    var pid: Int32?
    var auto_buy: Bool
    var min_price: Int
    var max_price: Int
    var max_qty: Int
    var character: String
    var started_at: String?
    var next_login_at: String?
    var next_refresh_at: String?
    var last_event: String?
    var updated_at: String
}

struct RunOutput: Codable {
    var ok: Bool
    var skipped_due_to_pause: Bool
    var item: String
    var unit_price: Int?
    var price_delta: Int?
    var total_price: Int?
    var min_price: Int
    var max_price: Int
    var auto_buy: Bool
    var max_qty: Int
    var should_buy: Bool
    var bought_count: Int
    var buy_prices: [Int]
    var buy_stop_reason: String?
    var pause_task: Bool
    var pause_reason: String?
    var next_interval_min: Int?
    var next_check_at: String?
    var next_refresh_at: String?
    var waited_offline_sec: Double?
    var report_text: String
    var cash_before: Int?
    var cash_after: Int?
    var cash: Int?
    var stock: Int?
    var item_verified: Bool
    var billing_stopped: Bool
    var final_state: String
    var capture_count: Int
    var elapsed_sec: Double
    var error: String?
    var timings: Timings
    var screenshot: String?
}

struct StatusOutput: Codable {
    var ok: Bool
    var state: String
    var paused: Bool
    var pause_reason: String?
    var watch_running: Bool
    var window: WindowBounds?
    var ocr_count: Int
    var ocr_sample: [String]
    var error: String?
}

struct LogoutOutput: Codable {
    var ok: Bool
    var billing_stopped: Bool
    var final_state: String
    var capture_count: Int
    var elapsed_sec: Double
    var error: String?
}

struct PauseControlOutput: Codable {
    var ok: Bool
    var paused: Bool
    var pause_reason: String?
    var consecutive_errors: Int
    var report_text: String
}

struct WatchControlOutput: Codable {
    var ok: Bool
    var running: Bool
    var pid: Int32?
    var paused: Bool
    var pause_reason: String?
    var next_login_at: String?
    var next_refresh_at: String?
    var last_event: String?
    var report_text: String
    var error: String?
}

struct StatsOutput: Codable {
    var ok: Bool
    var days: Int
    var paused: Bool
    var pause_reason: String?
    var watch_running: Bool
    var consecutive_errors: Int
    var total_runs: Int
    var ok_runs: Int
    var min_seen_price: Int?
    var max_seen_price: Int?
    var latest_price: Int?
    var latest_cash: Int?
    var total_bought: Int
    var total_spent: Int
    var last_run_at: String?
    var report_text: String
}

// MARK: - Formatting & Storage Helpers

func isoNow(_ date: Date = Date()) -> String {
    let f = ISO8601DateFormatter()
    f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    return f.string(from: date)
}

func formatNum(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}

func dataDirURL() -> URL {
    if let custom = ProcessInfo.processInfo.environment["MHXY_WATCHER_DATA_DIR"], !custom.isEmpty {
        return URL(fileURLWithPath: custom, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/share/mhxy-watcher", isDirectory: true)
}

func stateFileURL() -> URL { dataDirURL().appendingPathComponent("state.json") }
func historyFileURL() -> URL { dataDirURL().appendingPathComponent("history.jsonl") }
func watchPidFileURL() -> URL { dataDirURL().appendingPathComponent("watch.pid") }
func watchStatusFileURL() -> URL { dataDirURL().appendingPathComponent("watch.json") }
func watchLogFileURL() -> URL { dataDirURL().appendingPathComponent("watch.log") }
func lastErrorImageURL() -> URL { dataDirURL().appendingPathComponent("last_error.png") }

func loadState() -> PersistedState {
    let url = stateFileURL()
    guard let data = try? Data(contentsOf: url),
          let st = try? JSONDecoder().decode(PersistedState.self, from: data) else {
        return PersistedState()
    }
    return st
}

func saveState(_ st: PersistedState) {
    let dir = dataDirURL()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let data = try? enc.encode(st) {
        try? data.write(to: stateFileURL(), options: .atomic)
    }
}

func loadWatchStatusFile() -> WatchStatusFile? {
    guard let data = try? Data(contentsOf: watchStatusFileURL()),
          let ws = try? JSONDecoder().decode(WatchStatusFile.self, from: data) else {
        return nil
    }
    return ws
}

func saveWatchStatusFile(_ ws: WatchStatusFile) {
    let dir = dataDirURL()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    if let data = try? enc.encode(ws) {
        try? data.write(to: watchStatusFileURL(), options: .atomic)
    }
}

func readActiveWatchPid() -> Int32? {
    guard let raw = try? String(contentsOf: watchPidFileURL(), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
          let pid = Int32(raw), pid > 1 else {
        return nil
    }
    if kill(pid, 0) == 0 {
        return pid
    }
    return nil
}

func appendHistory(_ rec: HistoryRecord) {
    let dir = dataDirURL()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.withoutEscapingSlashes]
    guard var data = try? enc.encode(rec) else { return }
    data.append(0x0A)
    let url = historyFileURL()
    if FileManager.default.fileExists(atPath: url.path),
       let fh = try? FileHandle(forWritingTo: url) {
        _ = try? fh.seekToEnd()
        try? fh.write(contentsOf: data)
        try? fh.close()
    } else {
        try? data.write(to: url, options: .atomic)
    }
}

func loadHistory(days: Int) -> [HistoryRecord] {
    let url = historyFileURL()
    guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    let cutoff = Date().addingTimeInterval(-Double(max(1, days)) * 86400.0)
    let parser = ISO8601DateFormatter()
    var out: [HistoryRecord] = []
    for line in raw.split(separator: "\n") {
        guard let data = line.data(using: .utf8),
              let rec = try? JSONDecoder().decode(HistoryRecord.self, from: data) else { continue }
        if let dt = parser.date(from: rec.ts), dt >= cutoff {
            out.append(rec)
        }
    }
    return out
}

func sendMacNotification(title: String, body: String, sound: Bool = false) {
    let escTitle = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    let escBody = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    let soundPart = sound ? " sound name \"Glass\"" : ""
    let script = "display notification \"\(escBody)\" with title \"\(escTitle)\"\(soundPart)"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", script]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
}

// MARK: - Pure Functions (Unit Tested)

func detectState(_ items: [OCRItem]) -> GameState {
    let joined = items.map { $0.text }.joined(separator: "\n")
    if joined.contains("个人空间") && (joined.contains("朋友圈") || joined.contains("易信") || joined.contains("微信")) {
        return .shareOverlay
    }
    if joined.contains("确定退出游戏") || joined.contains("停止计费") {
        return .exitConfirm
    }
    if joined.contains("系统设置") {
        return .sysMenu
    }
    if joined.contains("奇珍异品") && joined.contains("单价") {
        return .shopOpen
    }
    if joined.contains("我想购买你那些珍品") || joined.contains("请选择要做的事") {
        return .merchantDialog
    }
    if joined.contains("角色选择") || joined.contains("快速选择登录") {
        return .charSelect
    }
    if joined.contains("进入互通版") {
        return .enterGate
    }
    if joined.contains("长安城") {
        return .ingame
    }
    let disconnectKeywords = ["重新连接", "已锁定", "解锁 iPhone", "解锁iPhone", "无法连接", "正在连接", "iPhone 未连接", "点按以重试", "点击以重试", "正在使用 iPhone", "触控 ID", "输入密码以解锁"]
    for kw in disconnectKeywords {
        if joined.contains(kw) {
            return .mirrorDisconnected
        }
    }
    return .unknown
}

func detectBuyBlocker(_ items: [OCRItem]) -> String? {
    let centerText = items
        .filter { $0.rx >= 0.25 && $0.rx <= 0.85 && $0.ry >= 0.18 && $0.ry <= 0.76 }
        .map { $0.text }
        .joined(separator: "\n")

    let blockers: [(String, String)] = [
        ("安全锁", "触发游戏安全锁，已停止购买"),
        ("物品锁", "触发游戏物品锁，已停止购买"),
        ("全面解锁", "触发游戏解锁校验，已停止购买"),
        ("输入密码", "触发密码弹窗，已停止购买"),
        ("道具栏已满", "道具栏已满，已停止购买"),
        ("物品栏已满", "物品栏已满，已停止购买"),
        ("背包已满", "背包已满，已停止购买"),
        ("空间不足", "背包空间不足，已停止购买"),
        ("现金不足", "现金不足，已停止购买"),
        ("银两不足", "银两不足，已停止购买"),
    ]
    for (kw, msg) in blockers {
        if centerText.contains(kw) {
            return msg
        }
    }
    return nil
}

func extractDigitRuns(_ text: String) -> [String] {
    let cleaned = text
        .replacingOccurrences(of: ",", with: "")
        .replacingOccurrences(of: "，", with: "")
        .replacingOccurrences(of: " ", with: "")
    var runs: [String] = []
    var current = ""
    for ch in cleaned {
        if ch.isASCII && ch.isNumber {
            current.append(ch)
        } else if !current.isEmpty {
            runs.append(current)
            current = ""
        }
    }
    if !current.isEmpty {
        runs.append(current)
    }
    return runs
}

func parsePriceInfo(_ items: [OCRItem]) -> ParsedPriceInfo {
    var unitPrice: Int? = nil
    var totalPrice: Int? = nil
    var cash: Int? = nil
    var stock: Int? = nil
    var itemVerified = false

    for it in items {
        if it.rx >= 0.35 && it.rx <= 0.65 && it.ry >= 0.24 && it.ry <= 0.56 {
            if it.text.contains("神兽涎") || it.text.contains("仙露丸子") || it.text.contains("源自神兽") {
                itemVerified = true
                break
            }
        }
    }

    for it in items where it.rx >= 0.64 && it.rx <= 0.80 && it.ry >= 0.75 && it.ry <= 0.82 {
        for run in extractDigitRuns(it.text) where run.count >= 5 {
            if let val = Int(run), val >= 100_000 && val <= 50_000_000 {
                unitPrice = val
                break
            }
        }
        if unitPrice != nil { break }
    }

    for it in items where it.rx >= 0.64 && it.rx <= 0.80 && it.ry >= 0.82 && it.ry <= 0.88 {
        for run in extractDigitRuns(it.text) where run.count >= 5 {
            if let val = Int(run), val >= 100_000 && val <= 50_000_000 {
                totalPrice = val
                break
            }
        }
        if totalPrice != nil { break }
    }

    for it in items where it.rx >= 0.83 && it.rx <= 0.93 && it.ry >= 0.83 && it.ry <= 0.87 {
        for run in extractDigitRuns(it.text) where run.count >= 4 {
            if let val = Int(run) {
                cash = val
                break
            }
        }
        if cash != nil { break }
    }

    for it in items where it.rx >= 0.64 && it.rx <= 0.70 && it.ry >= 0.37 && it.ry <= 0.43 {
        for run in extractDigitRuns(it.text) where (1...3).contains(run.count) {
            if let val = Int(run) {
                stock = val
                break
            }
        }
        if stock != nil { break }
    }

    return ParsedPriceInfo(unitPrice: unitPrice, totalPrice: totalPrice, cash: cash, stock: stock, itemVerified: itemVerified)
}

/// Extracts (x, y) coordinates shown under "长安城" (e.g. "（499,140）" at rx in [0.08, 0.23], ry in [0.12, 0.21]).
func parseChanganCoords(_ items: [OCRItem]) -> (x: Int, y: Int)? {
    for it in items where it.rx >= 0.08 && it.rx <= 0.23 && it.ry >= 0.12 && it.ry <= 0.21 {
        var nums: [Int] = []
        var cur = ""
        for ch in it.text {
            if ch.isASCII && ch.isNumber {
                cur.append(ch)
            } else if !cur.isEmpty {
                if let v = Int(cur) { nums.append(v) }
                cur = ""
            }
        }
        if !cur.isEmpty, let v = Int(cur) { nums.append(v) }
        if nums.count >= 2, (1...600).contains(nums[0]), (1...600).contains(nums[1]) {
            return (nums[0], nums[1])
        }
    }
    return nil
}

func isNearGemMerchant(_ coords: (x: Int, y: Int)?) -> Bool {
    guard let c = coords else { return true } // if OCR missed coords, don't false-block
    return abs(c.x - 499) <= 18 && abs(c.y - 140) <= 18
}

/// Resolves the live post-purchase unit price.
/// Real-world gem merchant rises by +1,350 per unit bought; if OCR already shows the refreshed price, use it directly,
/// otherwise estimate `boughtPrice + 1_350` so hitting `--max-qty` never falsely thinks price stayed below threshold.
func resolvePostBuyUnitPrice(boughtPrice: Int, refreshedPrice: Int?) -> Int {
    if let p = refreshedPrice, p != boughtPrice {
        return p
    }
    return boughtPrice + 1_350
}

func evaluateBuyGuard(
    parsed: ParsedPriceInfo,
    itemVerifiedInSession: Bool,
    autoBuy: Bool,
    minPrice: Int,
    maxPrice: Int,
    boughtCount: Int,
    maxQty: Int,
    blocker: String?
) -> BuyGuardResult {
    if !autoBuy {
        return BuyGuardResult(allowed: false, reason: "只查不买模式（未开启 --auto-buy）")
    }
    if let blk = blocker {
        return BuyGuardResult(allowed: false, reason: blk)
    }
    if boughtCount >= maxQty {
        return BuyGuardResult(allowed: false, reason: "已达单轮购买上限 \(maxQty) 个")
    }
    if !itemVerifiedInSession {
        return BuyGuardResult(allowed: false, reason: "未确认当前选中物品为神兽涎，禁止购买")
    }
    guard let uPrice = parsed.unitPrice else {
        return BuyGuardResult(allowed: false, reason: "未识别到单价，禁止购买")
    }
    if uPrice < minPrice {
        return BuyGuardResult(allowed: false, reason: "单价 \(uPrice) 低于安全下限 \(minPrice)（防 OCR 漏位误买），已拦截")
    }
    if uPrice > maxPrice {
        return BuyGuardResult(allowed: false, reason: "单价 \(uPrice) 高于上限 \(maxPrice)，不买")
    }
    guard let tPrice = parsed.totalPrice, tPrice == uPrice else {
        let tStr = parsed.totalPrice.map(String.init) ?? "nil"
        return BuyGuardResult(allowed: false, reason: "单价(\(uPrice))与总价(\(tStr))不一致，防数量非 1 或 OCR 异常，已拦截")
    }
    guard let c = parsed.cash else {
        return BuyGuardResult(allowed: false, reason: "未识别到现金余额，禁止购买")
    }
    if c < uPrice {
        return BuyGuardResult(allowed: false, reason: "现金 \(c) 低于单价 \(uPrice)，停止购买")
    }
    if let s = parsed.stock, s <= 0 {
        return BuyGuardResult(allowed: false, reason: "库存为 0，停止购买")
    }
    return BuyGuardResult(allowed: true, reason: "ok")
}

func evaluatePauseTask(cash: Int?, unitPrice: Int?, minPrice: Int, maxPrice: Int, blocker: String?, consecutiveErrors: Int = 0) -> (pause: Bool, reason: String?) {
    if let blk = blocker {
        return (true, "\(blk)，请暂停任务")
    }
    if let c = cash {
        let needed = max(minPrice, min(unitPrice ?? maxPrice, maxPrice))
        if c < needed {
            return (true, "剩余现金 \(formatNum(c)) 不足以购买 1 个（门槛 \(formatNum(needed))），请暂停任务并补充银两")
        }
    }
    if consecutiveErrors >= 3 {
        return (true, "连续失败 \(consecutiveErrors) 轮，已自动熔断暂停防浪费点卡，请排查后执行 resume 恢复")
    }
    return (false, nil)
}

struct ScheduleSuggestion: Equatable {
    let intervalMin: Int?
    let checkAt: String?     // HH:mm (1 min before target :x0:10 refresh, for external cron)
    let refreshAt: String?   // HH:mm:ss (exact :x0:10 refresh tick)
    let targetRefreshDate: Date?
    let exactLoginDate: Date? // targetRefresh - 5s (for local precision daemon)
}

func nextRefreshTickAfter(_ now: Date) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
    let minVal = comps.minute ?? 0
    let blockMin = (minVal / 10) * 10
    var baseComps = DateComponents()
    baseComps.year = comps.year
    baseComps.month = comps.month
    baseComps.day = comps.day
    baseComps.hour = comps.hour
    baseComps.minute = blockMin
    baseComps.second = 10
    let blockTick = cal.date(from: baseComps) ?? now
    if blockTick > now {
        return blockTick
    }
    return blockTick.addingTimeInterval(600)
}

func preLoginWaitSeconds(now: Date, alignRefresh: Bool, leadSec: Int = 12) -> Double {
    guard alignRefresh else { return 0 }
    let nextTick = nextRefreshTickAfter(now)
    let delta = nextTick.timeIntervalSince(now)
    let lead = Double(max(5, min(60, leadSec)))
    if delta > lead && delta <= 125.0 {
        return delta - lead
    }
    return 0
}

/// If we are about to open the shop slightly before the :x0:10 refresh (within 25s before tick),
/// wait until :x0:12 BEFORE clicking "我想购买你那些珍品" so the client fetches the fresh post-refresh price snapshot!
func merchantWaitForRefreshSeconds(now: Date) -> Double {
    let nextTick = nextRefreshTickAfter(now)
    let delta = nextTick.timeIntervalSince(now)
    if delta > 0 && delta <= 25.0 {
        return delta + 2.0
    }
    return 0
}

func formatClockHM(_ date: Date) -> String {
    let f = DateFormatter()
    f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    f.dateFormat = "HH:mm"
    return f.string(from: date)
}

func formatClockHMS(_ date: Date) -> String {
    let f = DateFormatter()
    f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    f.dateFormat = "HH:mm:ss"
    return f.string(from: date)
}

func computeScheduleSuggestion(
    now: Date = Date(),
    unitPrice: Int?,
    maxPrice: Int,
    boughtCount: Int,
    pauseTask: Bool,
    ok: Bool,
    decayPer10Min: Int = 7_500,
    leadSec: Int = 12
) -> ScheduleSuggestion {
    let lead = Double(max(5, min(60, leadSec)))
    if pauseTask {
        return ScheduleSuggestion(intervalMin: nil, checkAt: nil, refreshAt: nil, targetRefreshDate: nil, exactLoginDate: nil)
    }
    if !ok || unitPrice == nil {
        // Align error retry to the next :x0:10 refresh tick (instead of arbitrary +10m drift)
        let nextTick = nextRefreshTickAfter(now)
        let exactLogin = nextTick.addingTimeInterval(-lead)
        let rawWake = nextTick.addingTimeInterval(-60.0)
        let wake = rawWake > now.addingTimeInterval(30.0) ? rawWake : nextTick
        let mins = max(1, Int((wake.timeIntervalSince(now) / 60.0).rounded()))
        return ScheduleSuggestion(
            intervalMin: mins,
            checkAt: formatClockHM(wake),
            refreshAt: formatClockHMS(nextTick),
            targetRefreshDate: nextTick,
            exactLoginDate: exactLogin > now.addingTimeInterval(15.0) ? exactLogin : nextTick.addingTimeInterval(600.0 - lead)
        )
    }
    let gap = unitPrice! - maxPrice
    if gap <= 0 {
        let wake = now.addingTimeInterval(60)
        return ScheduleSuggestion(intervalMin: 1, checkAt: formatClockHM(wake), refreshAt: nil, targetRefreshDate: nil, exactLoginDate: wake)
    }
    let ticks = min(24, max(1, Int(ceil(Double(gap) / Double(max(1, decayPer10Min))))))
    let firstTick = nextRefreshTickAfter(now)
    let targetRefresh = firstTick.addingTimeInterval(Double(ticks - 1) * 600.0)
    let exactLogin = targetRefresh.addingTimeInterval(-lead)
    let rawWake = targetRefresh.addingTimeInterval(-60.0)
    let wake = rawWake > now.addingTimeInterval(30.0) ? rawWake : targetRefresh
    let mins = max(1, Int((wake.timeIntervalSince(now) / 60.0).rounded()))
    return ScheduleSuggestion(
        intervalMin: mins,
        checkAt: formatClockHM(wake),
        refreshAt: formatClockHMS(targetRefresh),
        targetRefreshDate: targetRefresh,
        exactLoginDate: exactLogin
    )
}

func buildReportText(
    ok: Bool,
    skippedDueToPause: Bool,
    unitPrice: Int?,
    priceDelta: Int?,
    maxPrice: Int,
    boughtCount: Int,
    buyPrices: [Int],
    cash: Int?,
    billingStopped: Bool,
    pauseTask: Bool,
    pauseReason: String?,
    schedule: ScheduleSuggestion,
    error: String?
) -> String {
    let billingStr = billingStopped ? "计费已停" : "⚠️未确认停计费（请立刻排查！）"
    if skippedDueToPause {
        return "⏸️ 任务当前已暂停（\(pauseReason ?? "手动暂停")），本轮未登录、零点卡消耗。恢复请执行 resume。"
    }
    var parts: [String] = []
    if boughtCount > 0 {
        let pList = buyPrices.map(formatNum).joined(separator: " / ")
        parts.append("🎉 已买入 \(boughtCount) 个神兽涎（成交价 \(pList)）")
        if let p = unitPrice {
            parts.append("买后最新单价 \(formatNum(p))")
        }
    } else if let p = unitPrice {
        var deltaStr = ""
        if let d = priceDelta {
            deltaStr = d > 0 ? "（较上轮 +\(formatNum(d))）" : (d < 0 ? "（较上轮 \(formatNum(d))）" : "（与上轮持平）")
        }
        let gap = p - maxPrice
        let cmp = gap <= 0 ? "≤ 上限 \(formatNum(maxPrice))" : "距上限 \(formatNum(maxPrice)) 还差 \(formatNum(gap)) 未买"
        parts.append("神兽涎单价 \(formatNum(p))\(deltaStr)，\(cmp)")
    } else if let err = error {
        parts.append("❌ 本轮异常：\(err)")
    }

    if let c = cash {
        parts.append("现金 \(formatNum(c))")
    }
    parts.append(billingStr)

    if pauseTask {
        parts.append("⏸️ 已触发自动暂停：\(pauseReason ?? "请人工检查")")
    } else if let ref = schedule.refreshAt, let loginDt = schedule.exactLoginDate {
        let hint = (schedule.intervalMin ?? 0) >= 15 ? "，中间免登录省点卡" : ""
        parts.append("预计 \(ref) 刷新到价，下次精准登录 \(formatClockHMS(loginDt))\(hint)")
    } else if let at = schedule.checkAt, let mins = schedule.intervalMin {
        parts.append("建议 \(mins) 分钟后（\(at)）继续")
    }
    return parts.joined(separator: "；")
}

func isPurchaseConfirmed(prevCash: Int, newCash: Int?, unitPrice: Int) -> Bool {
    guard let nc = newCash else { return false }
    let delta = prevCash - nc
    guard delta > 0 else { return false }
    let lo = Int(Double(unitPrice) * 0.85)
    let hi = Int(Double(unitPrice) * 1.15)
    return delta >= lo && delta <= hi
}

func findBox(_ items: [OCRItem], containing keyword: String) -> OCRItem? {
    return items.first { $0.text.contains(keyword) }
}

// MARK: - Window, Silent In-Memory ScreenCaptureKit & Click Helpers

var gCaptureCount = 0

func logErr(_ msg: String) {
    if let data = ("[mhxy-watcher \(formatClockHMS(Date()))] " + msg + "\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

func findMirroringWindow() -> WindowBounds? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let layer = w[kCGWindowLayer as String] as? Int ?? -1
        if (owner == "iPhone镜像" || owner == "iPhone Mirroring") && layer == 0 {
            guard let wid = w[kCGWindowNumber as String] as? UInt32,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? Double,
                  let y = b["Y"] as? Double,
                  let width = b["Width"] as? Double,
                  let height = b["Height"] as? Double else { continue }
            return WindowBounds(wid: wid, x: x, y: y, w: width, h: height)
        }
    }
    return nil
}

func activateMirroringApp() {
    for app in NSWorkspace.shared.runningApplications {
        if let name = app.localizedName, (name == "iPhone镜像" || name == "iPhone Mirroring") {
            app.activate()
            usleep(220_000)
            return
        }
    }
}

func clickRel(_ win: WindowBounds, rx: Double, ry: Double) {
    let px = Int((win.x + rx * win.w).rounded())
    let py = Int((win.y + ry * win.h).rounded())
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/cliclick")
    p.arguments = ["m:\(px),\(py)", "w:55", "c:\(px),\(py)"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
}

func sleepSec(_ seconds: Double) {
    usleep(UInt32(max(0, seconds) * 1_000_000))
}

func saveCGImagePNG(_ cg: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
    }
}

func captureWindowInMemory(_ wid: UInt32) throws -> CGImage {
    let _ = CGMainDisplayID()
    let sem = DispatchSemaphore(value: 0)
    var captured: CGImage?
    var capturedErr: Error?

    Task {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scWin = content.windows.first(where: { $0.windowID == wid })
                    ?? content.windows.first(where: {
                        let name = $0.owningApplication?.applicationName ?? ""
                        return (name == "iPhone镜像" || name == "iPhone Mirroring") && $0.windowLayer == 0
                    }) else {
                throw NSError(domain: "mhxy-watcher", code: 11, userInfo: [NSLocalizedDescriptionKey: "ScreenCaptureKit 未找到「iPhone镜像」窗口"])
            }
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let cfg = SCStreamConfiguration()
            cfg.width = Int(scWin.frame.width * 2)
            cfg.height = Int(scWin.frame.height * 2)
            cfg.showsCursor = false
            captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            capturedErr = error
        }
        sem.signal()
    }
    sem.wait()

    if let err = capturedErr {
        throw err
    }
    guard let img = captured else {
        throw NSError(domain: "mhxy-watcher", code: 12, userInfo: [NSLocalizedDescriptionKey: "内存采图失败，请确认屏幕录制权限"])
    }
    return img
}

var gLastCapturedCG: CGImage? = nil

func captureAndOCR(_ win: WindowBounds, saveTo: String? = nil) throws -> [OCRItem] {
    gCaptureCount += 1
    let cg = try captureWindowInMemory(win.wid)
    gLastCapturedCG = cg
    if let path = saveTo {
        saveCGImagePNG(cg, to: path)
    }

    let req = VNRecognizeTextRequest()
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    req.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])

    var results: [OCRItem] = []
    for obs in req.results ?? [] {
        if let top = obs.topCandidates(1).first {
            let b = obs.boundingBox
            results.append(OCRItem(text: top.string, rx: b.midX, ry: 1.0 - b.midY))
        }
    }
    return results
}

func waitForState(_ win: WindowBounds, targets: Set<GameState>, initialDelay: Double, maxChecks: Int, checkInterval: Double = 0.9) throws -> (GameState, [OCRItem]) {
    if initialDelay > 0 {
        sleepSec(initialDelay)
    }
    var lastState: GameState = .unknown
    var lastItems: [OCRItem] = []
    for i in 0..<max(1, maxChecks) {
        let items = try captureAndOCR(win)
        let state = detectState(items)
        lastState = state
        lastItems = items
        if state == .shareOverlay {
            clickRel(win, rx: 0.920, ry: 0.125)
            sleepSec(0.35)
            continue
        }
        if targets.contains(state) {
            return (state, items)
        }
        if i + 1 < maxChecks {
            sleepSec(checkInterval)
        }
    }
    return (lastState, lastItems)
}

func fastLogoutFromShop(_ win: WindowBounds) -> (stopped: Bool, finalState: GameState) {
    clickRel(win, rx: 0.935, ry: 0.105)
    sleepSec(0.42)
    clickRel(win, rx: 0.432, ry: 0.900)
    sleepSec(0.65)
    clickRel(win, rx: 0.771, ry: 0.855)
    sleepSec(0.38)
    clickRel(win, rx: 0.589, ry: 0.603)

    if let (st, _) = try? waitForState(win, targets: [.charSelect, .enterGate], initialDelay: 2.8, maxChecks: 3, checkInterval: 1.0) {
        if st == .charSelect || st == .enterGate {
            return (true, st)
        }
        return (false, st)
    }
    return (false, .unknown)
}

func ensureLogout(_ win: WindowBounds, startFromShop: Bool = false) -> (stopped: Bool, finalState: GameState) {
    activateMirroringApp()

    if startFromShop {
        let fast = fastLogoutFromShop(win)
        if fast.stopped {
            return fast
        }
        logErr("fast logout landed in \(fast.finalState.rawValue), running recovery...")
    }

    var lastState: GameState = .unknown
    for attempt in 1...3 {
        logErr("logout recovery attempt \(attempt)")
        guard let currentWin = findMirroringWindow() ?? Optional(win) else { break }
        guard let items = try? captureAndOCR(currentWin) else {
            sleepSec(0.5)
            continue
        }
        let state = detectState(items)
        lastState = state

        if state == .charSelect || state == .enterGate {
            return (true, state)
        }
        if state == .shareOverlay {
            clickRel(currentWin, rx: 0.920, ry: 0.125)
            sleepSec(0.35)
            continue
        }
        if state == .exitConfirm {
            clickRel(currentWin, rx: 0.589, ry: 0.603)
            if let (st, _) = try? waitForState(currentWin, targets: [.charSelect, .enterGate], initialDelay: 2.8, maxChecks: 3, checkInterval: 1.0) {
                lastState = st
                if st == .charSelect || st == .enterGate { return (true, st) }
            }
            continue
        }

        if state == .shopOpen {
            clickRel(currentWin, rx: 0.935, ry: 0.105)
            sleepSec(0.42)
        } else if state == .merchantDialog {
            clickRel(currentWin, rx: 0.931, ry: 0.746)
            sleepSec(0.38)
        }

        if state != .sysMenu {
            clickRel(currentWin, rx: 0.432, ry: 0.900)
            sleepSec(0.65)
        }

        clickRel(currentWin, rx: 0.771, ry: 0.855)
        sleepSec(0.38)
        clickRel(currentWin, rx: 0.589, ry: 0.603)

        if let (st, _) = try? waitForState(currentWin, targets: [.charSelect, .enterGate], initialDelay: 3.0, maxChecks: 3, checkInterval: 1.0) {
            lastState = st
            if st == .charSelect || st == .enterGate {
                return (true, st)
            }
        }
    }
    return (false, lastState)
}

func printJSON<T: Encodable>(_ value: T) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.withoutEscapingSlashes]
    if let data = try? enc.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func round2(_ v: Double) -> Double {
    return (v * 100).rounded() / 100
}

// MARK: - Local Precision Watch Daemon (watch-start / watch-stop / watch-status / watch-loop)

func stopExistingWatchDaemon() -> Bool {
    guard let pid = readActiveWatchPid() else {
        try? FileManager.default.removeItem(at: watchPidFileURL())
        return false
    }
    kill(pid, SIGTERM)
    for _ in 0..<20 {
        if kill(pid, 0) != 0 { break }
        usleep(100_000)
    }
    if kill(pid, 0) == 0 {
        kill(pid, SIGKILL)
        usleep(100_000)
    }
    try? FileManager.default.removeItem(at: watchPidFileURL())
    if var ws = loadWatchStatusFile() {
        ws.running = false
        ws.pid = nil
        ws.updated_at = isoNow()
        ws.last_event = "已停止本机值守"
        saveWatchStatusFile(ws)
    }
    return true
}

func cmdWatchStart(minPrice: Int, maxPrice: Int, autoBuy: Bool, maxQty: Int, leadSec: Int, character: String, immediate: Bool) {
    let st = loadState()
    if st.paused {
        printJSON(WatchControlOutput(
            ok: false, running: false, pid: nil, paused: true, pause_reason: st.pause_reason,
            next_login_at: nil, next_refresh_at: nil, last_event: nil,
            report_text: "⏸️ 当前处于暂停态（\(st.pause_reason ?? "手动暂停")），请先执行 mhxy-watcher resume 解除暂停后再启动值守。",
            error: "paused"
        ))
        exit(1)
    }

    _ = stopExistingWatchDaemon()
    try? FileManager.default.createDirectory(at: dataDirURL(), withIntermediateDirectories: true)

    let exePath = CommandLine.arguments[0]
    let resolvedExe = URL(fileURLWithPath: exePath).resolvingSymlinksInPath().path
    var loopArgs = [
        "watch-loop",
        "--min-price", "\(minPrice)",
        "--max-price", "\(maxPrice)",
        "--max-qty", "\(maxQty)",
        "--lead-sec", "\(leadSec)",
        "--character", character,
    ]
    if autoBuy { loopArgs.append("--auto-buy") }
    if immediate { loopArgs.append("--immediate") }

    // Spawn fully detached daemon using /usr/bin/nohup via sh so it survives parent shell exit
    let logPath = watchLogFileURL().path
    let escapedExe = "'" + resolvedExe.replacingOccurrences(of: "'", with: "'\\''") + "'"
    let escapedArgs = loopArgs.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    let escapedLog = "'" + logPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
    let shCmd = "nohup \(escapedExe) \(escapedArgs) >> \(escapedLog) 2>&1 < /dev/null & echo $!"

    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", shCmd]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do {
        try p.run()
        p.waitUntilExit()
    } catch {
        printJSON(WatchControlOutput(
            ok: false, running: false, pid: nil, paused: false, pause_reason: nil,
            next_login_at: nil, next_refresh_at: nil, last_event: nil,
            report_text: "❌ 启动本机值守失败：\(error.localizedDescription)",
            error: error.localizedDescription
        ))
        exit(1)
    }

    let pidData = pipe.fileHandleForReading.readDataToEndOfFile()
    let pidStr = String(data: pidData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let spawnedPid = Int32(pidStr)

    // Wait briefly for watch-loop to write watch.pid & watch.json
    sleepSec(0.5)
    let activePid = readActiveWatchPid() ?? spawnedPid
    let ws = loadWatchStatusFile()
    let alive = activePid != nil && kill(activePid!, 0) == 0

    let nextLogin = ws?.next_login_at
    let nextRef = ws?.next_refresh_at
    var msg = alive
        ? "✅ 本机精准值守已启动（PID \(activePid!)，误差<1秒，单轮上限 \(maxQty) 个，阈值 \(formatNum(minPrice))~\(formatNum(maxPrice))）"
        : "❌ 本机值守启动后未能保活，请查看 ~/.local/share/mhxy-watcher/watch.log"
    if alive, let nl = nextLogin, let nr = nextRef {
        msg += "；下次精准登录 \(nl)（对齐 \(nr) 刷新）"
    } else if alive && immediate {
        msg += "；正在立即执行首轮检查"
    }

    printJSON(WatchControlOutput(
        ok: alive,
        running: alive,
        pid: alive ? activePid : nil,
        paused: false,
        pause_reason: nil,
        next_login_at: nextLogin,
        next_refresh_at: nextRef,
        last_event: ws?.last_event,
        report_text: msg,
        error: alive ? nil : "daemon failed to stay alive"
    ))
    exit(alive ? 0 : 1)
}

func cmdWatchStop() {
    let stopped = stopExistingWatchDaemon()
    let st = loadState()
    printJSON(WatchControlOutput(
        ok: true,
        running: false,
        pid: nil,
        paused: st.paused,
        pause_reason: st.pause_reason,
        next_login_at: nil,
        next_refresh_at: nil,
        last_event: stopped ? "已停止本机值守" : "本机值守本就未在运行",
        report_text: stopped ? "⏹️ 已停止本机精准值守进程。" : "ℹ️ 本机精准值守当前未运行。",
        error: nil
    ))
    exit(0)
}

func cmdWatchStatus() {
    let st = loadState()
    let pid = readActiveWatchPid()
    let ws = loadWatchStatusFile()
    let running = (pid != nil)
    var msg: String
    if running {
        let nl = ws?.next_login_at ?? "计算中"
        let nr = ws?.next_refresh_at ?? "-"
        let ev = ws?.last_event ?? "等待中"
        msg = "🟢 本机精准值守运行中（PID \(pid!)）；下次精准登录 \(nl)（刷新点 \(nr)）；最近状态：\(ev)"
    } else if st.paused {
        msg = "⏸️ 本机值守未运行（任务已暂停：\(st.pause_reason ?? "手动暂停")）"
    } else {
        msg = "⚪ 本机值守未运行（可随时执行 watch-start 启动）"
    }
    printJSON(WatchControlOutput(
        ok: true,
        running: running,
        pid: pid,
        paused: st.paused,
        pause_reason: st.pause_reason,
        next_login_at: running ? ws?.next_login_at : nil,
        next_refresh_at: running ? ws?.next_refresh_at : nil,
        last_event: ws?.last_event,
        report_text: msg,
        error: nil
    ))
    exit(0)
}

var gShouldStopLoop = false

func invokeChildRun(exe: String, minPrice: Int, maxPrice: Int, autoBuy: Bool, maxQty: Int, leadSec: Int, character: String) -> RunOutput? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    var args = [
        "run",
        "--min-price", "\(minPrice)",
        "--max-price", "\(maxPrice)",
        "--max-qty", "\(maxQty)",
        "--lead-sec", "\(leadSec)",
        "--character", character,
        "--no-align-refresh",
    ]
    if autoBuy { args.append("--auto-buy") }
    p.arguments = args
    let outPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = FileHandle.standardError
    do {
        try p.run()
        p.waitUntilExit()
    } catch {
        logErr("watch-loop child launch failed: \(error.localizedDescription)")
        return nil
    }
    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
    guard let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
          let lastLine = raw.split(separator: "\n").last,
          let lineData = String(lastLine).data(using: .utf8),
          let decoded = try? JSONDecoder().decode(RunOutput.self, from: lineData) else {
        logErr("watch-loop failed to decode child JSON")
        return nil
    }
    return decoded
}

func cmdWatchLoop(minPrice: Int, maxPrice: Int, autoBuy: Bool, maxQty: Int, leadSec: Int, character: String, immediate: Bool) {
    let myPid = getpid()
    try? FileManager.default.createDirectory(at: dataDirURL(), withIntermediateDirectories: true)
    try? "\(myPid)\n".write(to: watchPidFileURL(), atomically: true, encoding: .utf8)

    signal(SIGTERM) { _ in gShouldStopLoop = true }
    signal(SIGINT) { _ in gShouldStopLoop = true }

    // Prevent idle Mac sleep while local sniper daemon is actively watching
    let activity = ProcessInfo.processInfo.beginActivity(
        options: [.idleSystemSleepDisabled, .suddenTerminationDisabled],
        reason: "mhxy-watcher local precision sniper"
    )
    defer {
        ProcessInfo.processInfo.endActivity(activity)
        if readActiveWatchPid() == myPid {
            try? FileManager.default.removeItem(at: watchPidFileURL())
        }
    }

    let resolvedExe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
    let startedAt = isoNow()
    var ws = WatchStatusFile(
        running: true, pid: myPid, auto_buy: autoBuy, min_price: minPrice, max_price: maxPrice,
        max_qty: maxQty, character: character, started_at: startedAt,
        next_login_at: nil, next_refresh_at: nil, last_event: "值守启动", updated_at: isoNow()
    )

    // Determine initial target login time from recent state.json (unless --immediate)
    var nextLoginDate: Date = Date()
    var nextRefreshStr: String? = nil
    let initState = loadState()
    if !immediate,
       let lastRunStr = initState.last_run_at,
       let lastRunDate = ISO8601DateFormatter().date(from: lastRunStr),
       Date().timeIntervalSince(lastRunDate) < 3600,
       let lp = initState.last_price {
        let sched = computeScheduleSuggestion(now: lastRunDate, unitPrice: lp, maxPrice: maxPrice, boughtCount: 0, pauseTask: false, ok: true, leadSec: leadSec)
        if let loginDt = sched.exactLoginDate, loginDt > Date() {
            nextLoginDate = loginDt
            nextRefreshStr = sched.refreshAt
            ws.next_login_at = formatClockHMS(loginDt)
            ws.next_refresh_at = nextRefreshStr
            ws.last_event = "已衔接上轮价 \(formatNum(lp))，待命至 \(formatClockHMS(loginDt))（提前 \(leadSec) 秒）"
        }
    }
    saveWatchStatusFile(ws)
    logErr("watch-loop started pid=\(myPid), autoBuy=\(autoBuy), range=\(minPrice)...\(maxPrice), maxQty=\(maxQty), leadSec=\(leadSec), nextLogin=\(formatClockHMS(nextLoginDate))")

    while !gShouldStopLoop {
        // Precision wall-clock sleep loop (checks every 0.5s, resilient to clock drift & pause signal)
        var lastPauseCheck = Date.distantPast
        while !gShouldStopLoop && Date() < nextLoginDate {
            if Date().timeIntervalSince(lastPauseCheck) >= 5.0 {
                lastPauseCheck = Date()
                let curState = loadState()
                if curState.paused {
                    logErr("detected local pause state, exiting watch-loop cleanly")
                    ws.running = false
                    ws.pid = nil
                    ws.next_login_at = nil
                    ws.last_event = "检测到暂停锁：\(curState.pause_reason ?? "手动暂停")"
                    ws.updated_at = isoNow()
                    saveWatchStatusFile(ws)
                    return
                }
            }
            let remain = nextLoginDate.timeIntervalSinceNow
            if remain <= 0 { break }
            sleepSec(min(0.5, remain))
        }
        if gShouldStopLoop { break }

        ws.last_event = "正在执行查价抢购..."
        ws.updated_at = isoNow()
        saveWatchStatusFile(ws)
        logErr("woke up on schedule, executing mhxy-watcher run...")

        let res = invokeChildRun(exe: resolvedExe, minPrice: minPrice, maxPrice: maxPrice, autoBuy: autoBuy, maxQty: maxQty, leadSec: leadSec, character: character)
        if gShouldStopLoop { break }

        guard let out = res else {
            nextLoginDate = Date().addingTimeInterval(300)
            ws.next_login_at = formatClockHMS(nextLoginDate)
            ws.next_refresh_at = nil
            ws.last_event = "子进程返回异常，5 分钟后重试"
            ws.updated_at = isoNow()
            saveWatchStatusFile(ws)
            continue
        }

        logErr("run result: \(out.report_text)")

        // Notifications on key events (sound for buy/pause/error, silent banner for normal skips so user sees next scheduled jump)
        if !out.billing_stopped {
            sendMacNotification(title: "🚨 梦幻西游未确认停计费", body: out.report_text, sound: true)
        } else if out.pause_task {
            sendMacNotification(title: "⏸️ 神兽涎任务已暂停（需处理）", body: out.pause_reason ?? out.report_text, sound: true)
        } else if out.bought_count > 0 {
            sendMacNotification(title: "🎉 抢到 \(out.bought_count) 个神兽涎！", body: out.report_text, sound: true)
        } else if out.ok {
            sendMacNotification(title: "👀 神兽涎查价完成（已自动跳表）", body: out.report_text, sound: false)
        } else {
            sendMacNotification(title: "⚠️ 神兽涎本轮跳过", body: out.report_text, sound: false)
        }

        if out.pause_task || out.skipped_due_to_pause {
            logErr("pause_task=true (\(out.pause_reason ?? "")), stopping watch-loop cleanly")
            ws.running = false
            ws.pid = nil
            ws.next_login_at = nil
            ws.next_refresh_at = nil
            ws.last_event = out.report_text
            ws.updated_at = isoNow()
            saveWatchStatusFile(ws)
            return
        }

        // Compute exact next login time directly from this run's final price!
        let nextSched = computeScheduleSuggestion(
            now: Date(),
            unitPrice: out.unit_price,
            maxPrice: maxPrice,
            boughtCount: out.bought_count,
            pauseTask: false,
            ok: out.ok,
            leadSec: leadSec
        )
        nextLoginDate = nextSched.exactLoginDate ?? Date().addingTimeInterval(Double(nextSched.intervalMin ?? 10) * 60.0)
        ws.next_login_at = formatClockHMS(nextLoginDate)
        ws.next_refresh_at = nextSched.refreshAt
        ws.last_event = out.report_text
        ws.updated_at = isoNow()
        saveWatchStatusFile(ws)
        logErr("next precision login scheduled at \(formatClockHMS(nextLoginDate)) (refresh \(nextSched.refreshAt ?? "-"))")
    }

    ws.running = false
    ws.pid = nil
    ws.next_login_at = nil
    ws.last_event = "收到停止信号，已退出本机值守"
    ws.updated_at = isoNow()
    saveWatchStatusFile(ws)
    logErr("watch-loop stopped cleanly")
}

// MARK: - Subcommands

func cmdHelp() {
    let text = """
    mhxy-watcher — 原生 macOS《梦幻西游互通版》神兽涎极速查价、自动抢购、本机精准卡秒值守与停计费 CLI

    用法:
      mhxy-watcher watch-start [选项]
          启动 Mac 本机定时值守（自动在目标 :x0:10 刷新前 --lead-sec 秒登录，默认提前 12 秒，绕开云端漂移）。
          选项: --auto-buy --max-price 1510000 --min-price 1500000 --max-qty 10 --lead-sec 12 --immediate
      mhxy-watcher watch-status
          查看本机精准值守运行状态、下次精准登录时间与最近一轮结果。
      mhxy-watcher watch-stop
          停止本机精准值守后台进程。
      mhxy-watcher run [选项]
          执行单轮：登录 → 宝石商人 → 查神兽涎单价与现金 → (可选)达标逐个购买 → 一气呵成退出并确认停计费。
          选项:
            --max-price <Int>       最高买入单价阈值（默认 1510000）
            --min-price <Int>       最低安全单价下限（默认 1500000，神兽涎底价防 OCR 误读）
            --auto-buy              开启达标自动购买（默认关闭，只查不买）
            --max-qty <Int>         开启 --auto-buy 时单轮最多购买数量（默认 10，逐个复核单价）
            --character <String>    角色名（默认 专业金牌狗托）
            --no-align-refresh      禁用「临近 :x0:10 刷新前 2 分钟内离线蹲点至 :x0:05 再登录」
            --force                 忽略本地暂停锁强行跑一轮
            --save-screenshot <Path> 保存商店界面截图
      mhxy-watcher stats [--days 1]
          汇总最近 N 天的巡检次数、最低/最高价、累计买入颗数与总花费，秒级返回不登录游戏。
      mhxy-watcher pause [原因]
          手动写入本地暂停锁并停止本机值守（零点卡消耗）。
      mhxy-watcher resume
          解除本地暂停锁并清零连续报错计数。
      mhxy-watcher status
          只读内存采图 OCR 当前界面状态（不点击），stdout 输出 JSON。
      mhxy-watcher logout
          紧急强退并验证回到登录界面停计费，stdout 输出 JSON。
      mhxy-watcher --self-test
          运行内置解析、安全阀、账本与状态机单元测试。
    """
    print(text)
    exit(0)
}

func cmdStatus() {
    let st = loadState()
    let watchRunning = (readActiveWatchPid() != nil)
    guard let win = findMirroringWindow() else {
        printJSON(StatusOutput(ok: false, state: "unknown", paused: st.paused, pause_reason: st.pause_reason, watch_running: watchRunning, window: nil, ocr_count: 0, ocr_sample: [], error: "未找到「iPhone镜像」窗口"))
        exit(1)
    }
    do {
        let items = try captureAndOCR(win)
        let state = detectState(items)
        let sample = items.prefix(15).map { String(format: "[%.2f,%.2f] %@", $0.rx, $0.ry, $0.text) }
        printJSON(StatusOutput(ok: true, state: state.rawValue, paused: st.paused, pause_reason: st.pause_reason, watch_running: watchRunning, window: win, ocr_count: items.count, ocr_sample: sample, error: nil))
    } catch {
        printJSON(StatusOutput(ok: false, state: "unknown", paused: st.paused, pause_reason: st.pause_reason, watch_running: watchRunning, window: win, ocr_count: 0, ocr_sample: [], error: error.localizedDescription))
        exit(1)
    }
}

func cmdPause(reason: String) {
    _ = stopExistingWatchDaemon()
    var st = loadState()
    st.paused = true
    st.pause_reason = reason
    st.paused_at = isoNow()
    saveState(st)
    printJSON(PauseControlOutput(
        ok: true,
        paused: true,
        pause_reason: reason,
        consecutive_errors: st.consecutive_errors,
        report_text: "⏸️ 已暂停梦幻西游神兽涎任务并停止本机值守（原因：\(reason)），后续调用将直接跳过、零点卡消耗。"
    ))
    exit(0)
}

func cmdResume() {
    var st = loadState()
    st.paused = false
    st.pause_reason = nil
    st.paused_at = nil
    st.consecutive_errors = 0
    saveState(st)
    printJSON(PauseControlOutput(
        ok: true,
        paused: false,
        pause_reason: nil,
        consecutive_errors: 0,
        report_text: "▶️ 已解除暂停并清零错误计数，可以执行 watch-start 恢复精准值守。"
    ))
    exit(0)
}

func cmdStats(days: Int) {
    let st = loadState()
    let watchRunning = (readActiveWatchPid() != nil)
    let recs = loadHistory(days: days)
    let okRuns = recs.filter { $0.ok }.count
    let prices = recs.compactMap { $0.unit_price }
    let minP = prices.min()
    let maxP = prices.max()
    let latestP = recs.reversed().compactMap { $0.unit_price }.first ?? st.last_price
    let latestC = recs.reversed().compactMap { $0.cash }.first ?? st.last_cash
    let totalBought = recs.reduce(0) { $0 + $1.bought_count }
    let totalSpent = recs.reduce(0) { $0 + $1.buy_prices.reduce(0, +) }

    var parts: [String] = []
    parts.append("近 \(days) 天共巡检 \(recs.count) 次（成功 \(okRuns) 次）")
    if let lo = minP, let hi = maxP {
        parts.append("神兽涎价格区间 \(formatNum(lo)) ~ \(formatNum(hi))")
    }
    if let lp = latestP {
        parts.append("最新价 \(formatNum(lp))")
    }
    parts.append("累计买入 \(totalBought) 个（花费 \(formatNum(totalSpent))）")
    if let lc = latestC {
        parts.append("最近现金 \(formatNum(lc))")
    }
    if st.paused {
        parts.append("当前状态：⏸️ 已暂停（\(st.pause_reason ?? "手动暂停")）")
    } else if watchRunning {
        let nl = loadWatchStatusFile()?.next_login_at ?? "-"
        parts.append("当前状态：🟢 本机精准值守运行中（下次登录 \(nl)）")
    } else {
        parts.append("当前状态：⚪ 未在值守")
    }

    printJSON(StatsOutput(
        ok: true,
        days: days,
        paused: st.paused,
        pause_reason: st.pause_reason,
        watch_running: watchRunning,
        consecutive_errors: st.consecutive_errors,
        total_runs: recs.count,
        ok_runs: okRuns,
        min_seen_price: minP,
        max_seen_price: maxP,
        latest_price: latestP,
        latest_cash: latestC,
        total_bought: totalBought,
        total_spent: totalSpent,
        last_run_at: st.last_run_at,
        report_text: parts.joined(separator: "；")
    ))
    exit(0)
}

func cmdLogout() {
    let t0 = Date()
    guard let win = findMirroringWindow() else {
        printJSON(LogoutOutput(ok: false, billing_stopped: false, final_state: "unknown", capture_count: gCaptureCount, elapsed_sec: round2(Date().timeIntervalSince(t0)), error: "未找到「iPhone镜像」窗口"))
        exit(1)
    }
    let (stopped, finalState) = ensureLogout(win, startFromShop: false)
    let out = LogoutOutput(
        ok: stopped,
        billing_stopped: stopped,
        final_state: finalState.rawValue,
        capture_count: gCaptureCount,
        elapsed_sec: round2(Date().timeIntervalSince(t0)),
        error: stopped ? nil : "未能确认退回角色选择界面，请人工检查防止继续扣点卡！"
    )
    printJSON(out)
    exit(stopped ? 0 : 2)
}

func cmdRun(minPrice: Int, maxPrice: Int, autoBuy: Bool, maxQty: Int, leadSec: Int, character: String, alignRefresh: Bool, force: Bool, saveScreenshot: String?) {
    let tAll = Date()
    var timings = Timings()
    var persisted = loadState()
    var waitedOfflineSec: Double = 0

    if persisted.paused && !force {
        let emptySched = ScheduleSuggestion(intervalMin: nil, checkAt: nil, refreshAt: nil, targetRefreshDate: nil, exactLoginDate: nil)
        let report = buildReportText(
            ok: true, skippedDueToPause: true, unitPrice: persisted.last_price, priceDelta: nil,
            maxPrice: maxPrice, boughtCount: 0, buyPrices: [], cash: persisted.last_cash,
            billingStopped: true, pauseTask: true, pauseReason: persisted.pause_reason,
            schedule: emptySched, error: nil
        )
        printJSON(RunOutput(
            ok: true, skipped_due_to_pause: true, item: "神兽涎",
            unit_price: persisted.last_price, price_delta: nil, total_price: nil,
            min_price: minPrice, max_price: maxPrice, auto_buy: autoBuy, max_qty: maxQty,
            should_buy: false, bought_count: 0, buy_prices: [], buy_stop_reason: persisted.pause_reason,
            pause_task: true, pause_reason: persisted.pause_reason, next_interval_min: nil, next_check_at: nil,
            next_refresh_at: nil, waited_offline_sec: 0,
            report_text: report, cash_before: persisted.last_cash, cash_after: persisted.last_cash,
            cash: persisted.last_cash, stock: persisted.last_stock, item_verified: false,
            billing_stopped: true, final_state: "paused_skipped", capture_count: 0,
            elapsed_sec: round2(Date().timeIntervalSince(tAll)), error: nil,
            timings: timings, screenshot: nil
        ))
        exit(0)
    }

    var unitPrice: Int? = nil
    var totalPrice: Int? = nil
    var cashBefore: Int? = nil
    var cashAfter: Int? = nil
    var stock: Int? = nil
    var itemVerified = false
    var boughtCount = 0
    var buyPrices: [Int] = []
    var buyStopReason: String? = nil
    var detectedBlocker: String? = nil
    var runError: String? = nil
    var enteredGame = false
    var endedInShop = false

    guard let win = findMirroringWindow() else {
        persisted.consecutive_errors += 1
        persisted.last_run_at = isoNow()
        let pauseEval = evaluatePauseTask(cash: persisted.last_cash, unitPrice: nil, minPrice: minPrice, maxPrice: maxPrice, blocker: nil, consecutiveErrors: persisted.consecutive_errors)
        if pauseEval.pause {
            persisted.paused = true
            persisted.pause_reason = pauseEval.reason
            persisted.paused_at = isoNow()
        }
        saveState(persisted)
        let errMsg = "未找到「iPhone镜像」窗口"
        let sched = computeScheduleSuggestion(unitPrice: nil, maxPrice: maxPrice, boughtCount: 0, pauseTask: pauseEval.pause, ok: false)
        let report = buildReportText(
            ok: false, skippedDueToPause: false, unitPrice: nil, priceDelta: nil,
            maxPrice: maxPrice, boughtCount: 0, buyPrices: [], cash: persisted.last_cash,
            billingStopped: true, pauseTask: pauseEval.pause, pauseReason: pauseEval.reason,
            schedule: sched, error: errMsg
        )
        appendHistory(HistoryRecord(ts: isoNow(), ok: false, unit_price: nil, cash: persisted.last_cash, stock: nil, bought_count: 0, buy_prices: [], pause_task: pauseEval.pause, pause_reason: pauseEval.reason, error: errMsg, elapsed_sec: round2(Date().timeIntervalSince(tAll))))
        printJSON(RunOutput(
            ok: false, skipped_due_to_pause: false, item: "神兽涎", unit_price: nil, price_delta: nil, total_price: nil,
            min_price: minPrice, max_price: maxPrice, auto_buy: autoBuy, max_qty: maxQty,
            should_buy: false, bought_count: 0, buy_prices: [], buy_stop_reason: nil,
            pause_task: pauseEval.pause, pause_reason: pauseEval.reason, next_interval_min: sched.intervalMin, next_check_at: sched.checkAt,
            next_refresh_at: sched.refreshAt, waited_offline_sec: 0,
            report_text: report, cash_before: nil, cash_after: nil, cash: persisted.last_cash, stock: nil,
            item_verified: false, billing_stopped: true, final_state: "unknown",
            capture_count: gCaptureCount, elapsed_sec: round2(Date().timeIntervalSince(tAll)),
            error: errMsg, timings: timings, screenshot: nil
        ))
        exit(1)
    }

    activateMirroringApp()

    do {
        var items = try captureAndOCR(win)
        var state = detectState(items)

        if state == .shareOverlay {
            clickRel(win, rx: 0.920, ry: 0.125)
            sleepSec(0.35)
            items = try captureAndOCR(win)
            state = detectState(items)
        }

        // Fast-fail if iPhone Mirroring disconnected or locked (never entered game, zero billing!)
        if state == .mirrorDisconnected {
            if let cg = gLastCapturedCG { saveCGImagePNG(cg, to: lastErrorImageURL().path) }
            throw NSError(domain: "mhxy-watcher", code: 19, userInfo: [NSLocalizedDescriptionKey: "iPhone镜像已断开或手机锁屏，请重新连接 iPhone镜像（现场图已留存至 last_error.png）"])
        }

        if state == .charSelect || state == .enterGate {
            let waitSec = preLoginWaitSeconds(now: Date(), alignRefresh: alignRefresh, leadSec: leadSec)
            if waitSec > 0.5 {
                logErr(String(format: "offline align: waiting %.1fs until %ds before :x0:10 refresh", waitSec, leadSec))
                sleepSec(waitSec)
                waitedOfflineSec = round2(waitSec)
                activateMirroringApp()
            }
        }

        let tLogin = Date()

        if state == .charSelect {
            let charBox = findBox(items, containing: character)
            clickRel(win, rx: charBox?.rx ?? 0.515, ry: charBox?.ry ?? 0.521)
            let (st, nextItems) = try waitForState(win, targets: [.enterGate, .ingame], initialDelay: 0.9, maxChecks: 3, checkInterval: 0.8)
            state = st
            items = nextItems
        }

        if state == .enterGate {
            let enterBox = findBox(items, containing: "进入互通版")
            clickRel(win, rx: enterBox?.rx ?? 0.501, ry: enterBox?.ry ?? 0.801)
            enteredGame = true
            var (st, nextItems) = try waitForState(win, targets: [.ingame, .merchantDialog, .shopOpen], initialDelay: 3.3, maxChecks: 4, checkInterval: 1.0)
            if st == .enterGate {
                clickRel(win, rx: enterBox?.rx ?? 0.501, ry: enterBox?.ry ?? 0.801)
                (st, nextItems) = try waitForState(win, targets: [.ingame, .merchantDialog, .shopOpen], initialDelay: 3.3, maxChecks: 4, checkInterval: 1.0)
            }
            state = st
            items = nextItems
        } else if state == .ingame || state == .merchantDialog || state == .shopOpen || state == .sysMenu {
            enteredGame = true
        }

        timings.login = round2(Date().timeIntervalSince(tLogin))

        guard state == .ingame || state == .merchantDialog || state == .shopOpen else {
            if let cg = gLastCapturedCG { saveCGImagePNG(cg, to: lastErrorImageURL().path) }
            let detail = (!enteredGame && state == .unknown)
                ? "iPhone镜像当前不在梦幻西游界面（可能切到了将军令或其他App），本轮未登录"
                : "登录超时或停留在未知界面: \(state.rawValue)"
            throw NSError(domain: "mhxy-watcher", code: 20, userInfo: [NSLocalizedDescriptionKey: "\(detail)（现场图已留存至 last_error.png）"])
        }

        // Step 2: Strict state-gated Merchant -> Shop -> 神兽涎 (ZERO blind clicks; patient waits absorb UI lag!)
        let tMerch = Date()
        if state == .ingame {
            if let coords = parseChanganCoords(items), !isNearGemMerchant(coords) {
                if let cg = gLastCapturedCG { saveCGImagePNG(cg, to: lastErrorImageURL().path) }
                detectedBlocker = "角色当前坐标(\(coords.x),\(coords.y))已偏离宝石商人(499,140)，请走回宝石商人旁后执行 resume"
                throw NSError(domain: "mhxy-watcher", code: 22, userInfo: [NSLocalizedDescriptionKey: detectedBlocker!])
            }
            // Click Gem Merchant NPC and patiently wait up to ~2.8s (retrying once if needed) so UI lag never skips it
            clickRel(win, rx: 0.500, ry: 0.450)
            var (st, nextItems) = try waitForState(win, targets: [.merchantDialog, .shopOpen], initialDelay: 0.75, maxChecks: 4, checkInterval: 0.55)
            if st == .ingame {
                clickRel(win, rx: 0.500, ry: 0.480)
                (st, nextItems) = try waitForState(win, targets: [.merchantDialog, .shopOpen], initialDelay: 0.75, maxChecks: 4, checkInterval: 0.55)
            }
            state = st
            items = nextItems
        }

        if state == .merchantDialog {
            // CRITICAL: Wait until :x0:12 BEFORE opening the shop window!
            // Opening the shop before :x0:10 caches the previous 10-min price snapshot and does NOT auto-refresh in-place.
            let preShopWait = merchantWaitForRefreshSeconds(now: Date())
            if preShopWait > 0 {
                logErr(String(format: "at merchant dialog early; waiting %.1fs until :x0:12 before opening shop to avoid stale price cache", preShopWait))
                sleepSec(preShopWait)
            }
            // Click left half of "我想购买你那些珍品" and patiently wait up to ~2.8s for shopOpen
            clickRel(win, rx: 0.760, ry: 0.268)
            var (st, nextItems) = try waitForState(win, targets: [.shopOpen], initialDelay: 0.70, maxChecks: 4, checkInterval: 0.55)
            if st == .merchantDialog {
                clickRel(win, rx: 0.760, ry: 0.268)
                (st, nextItems) = try waitForState(win, targets: [.shopOpen], initialDelay: 0.70, maxChecks: 4, checkInterval: 0.55)
            }
            state = st
            items = nextItems
        }

        var latestShopItems: [OCRItem] = []
        var latestParsed = ParsedPriceInfo(unitPrice: nil, totalPrice: nil, cash: nil, stock: nil, itemVerified: false)

        if state == .shopOpen {
            endedInShop = true
            clickRel(win, rx: 0.678, ry: 0.425)
            sleepSec(0.45)
            for attempt in 0...2 {
                let shopItems = try captureAndOCR(win, saveTo: saveScreenshot)
                let st = detectState(shopItems)
                if st == .shopOpen {
                    latestShopItems = shopItems
                    latestParsed = parsePriceInfo(shopItems)
                    unitPrice = latestParsed.unitPrice
                    totalPrice = latestParsed.totalPrice
                    cashBefore = latestParsed.cash
                    cashAfter = latestParsed.cash
                    stock = latestParsed.stock
                    itemVerified = latestParsed.itemVerified
                    if unitPrice != nil && itemVerified {
                        break
                    }
                    if attempt < 2 {
                        clickRel(win, rx: 0.678, ry: 0.425)
                        sleepSec(0.45)
                    }
                } else if st == .shareOverlay {
                    clickRel(win, rx: 0.920, ry: 0.125)
                    sleepSec(0.35)
                } else {
                    break
                }
            }
        }
        timings.merchant = round2(Date().timeIntervalSince(tMerch))

        if unitPrice == nil {
            if let cg = gLastCapturedCG { saveCGImagePNG(cg, to: lastErrorImageURL().path) }
            runError = "未识别到神兽涎单价"
        } else if !itemVerified {
            if let cg = gLastCapturedCG { saveCGImagePNG(cg, to: lastErrorImageURL().path) }
            runError = "读到单价但未确认悬浮窗为神兽涎，请核对截图"
        } else if autoBuy {
            // Step 2.5: Guarded one-by-one Auto-Buy Loop
            let tBuy = Date()
            while true {
                let blocker = detectBuyBlocker(latestShopItems)
                if let blk = blocker { detectedBlocker = blk }
                let guardRes = evaluateBuyGuard(
                    parsed: latestParsed,
                    itemVerifiedInSession: itemVerified,
                    autoBuy: autoBuy,
                    minPrice: minPrice,
                    maxPrice: maxPrice,
                    boughtCount: boughtCount,
                    maxQty: maxQty,
                    blocker: blocker
                )
                if !guardRes.allowed {
                    buyStopReason = guardRes.reason
                    break
                }

                let curPrice = latestParsed.unitPrice!
                let prevCash = latestParsed.cash!

                let buyBtn = findBox(latestShopItems.filter { $0.ry > 0.86 }, containing: "购买")
                let buyRx = buyBtn?.rx ?? 0.794
                let buyRy = buyBtn?.ry ?? 0.912
                clickRel(win, rx: buyRx, ry: buyRy)
                sleepSec(0.55)

                var afterItems = try captureAndOCR(win)
                var afterSt = detectState(afterItems)
                if let blk = detectBuyBlocker(afterItems) {
                    detectedBlocker = blk
                    buyStopReason = blk
                    break
                }
                if afterSt != .shopOpen {
                    endedInShop = false
                    buyStopReason = "点击购买后商店界面变化(\(afterSt.rawValue))，已安全停手"
                    break
                }

                var afterParsed = parsePriceInfo(afterItems)
                var confirmed = isPurchaseConfirmed(prevCash: prevCash, newCash: afterParsed.cash, unitPrice: curPrice)

                if !confirmed && afterParsed.cash == prevCash {
                    let retryBlocker = detectBuyBlocker(afterItems)
                    if let blk = retryBlocker { detectedBlocker = blk }
                    let retryGuard = evaluateBuyGuard(
                        parsed: afterParsed,
                        itemVerifiedInSession: itemVerified,
                        autoBuy: autoBuy,
                        minPrice: minPrice,
                        maxPrice: maxPrice,
                        boughtCount: boughtCount,
                        maxQty: maxQty,
                        blocker: retryBlocker
                    )
                    if !retryGuard.allowed {
                        buyStopReason = retryGuard.reason
                        latestShopItems = afterItems
                        latestParsed = afterParsed
                        break
                    }
                    clickRel(win, rx: buyRx, ry: buyRy)
                    sleepSec(0.55)
                    afterItems = try captureAndOCR(win)
                    afterSt = detectState(afterItems)
                    if let blk = detectBuyBlocker(afterItems) {
                        detectedBlocker = blk
                        buyStopReason = blk
                        break
                    }
                    if afterSt != .shopOpen {
                        endedInShop = false
                        buyStopReason = "二次点击购买后商店界面变化(\(afterSt.rawValue))，已安全停手"
                        break
                    }
                    afterParsed = parsePriceInfo(afterItems)
                    confirmed = isPurchaseConfirmed(prevCash: prevCash, newCash: afterParsed.cash, unitPrice: curPrice)
                }

                if !confirmed {
                    buyStopReason = "点击购买后现金未按预期扣减（前 \(prevCash)，后 \(afterParsed.cash.map(String.init) ?? "nil")），已安全停手"
                    latestShopItems = afterItems
                    latestParsed = afterParsed
                    break
                }

                boughtCount += 1
                buyPrices.append(curPrice)
                cashAfter = afterParsed.cash
                stock = afterParsed.stock ?? stock
                latestShopItems = afterItems
                latestParsed = afterParsed

                // P0 FIX: Always update unitPrice/totalPrice from post-purchase screen BEFORE checking maxQty!
                unitPrice = resolvePostBuyUnitPrice(boughtPrice: curPrice, refreshedPrice: latestParsed.unitPrice)
                if let tp = latestParsed.totalPrice { totalPrice = tp }
                if let s = latestParsed.stock { stock = s }

                if boughtCount >= maxQty {
                    buyStopReason = "已达单轮购买上限 \(maxQty) 个"
                    break
                }

                if latestParsed.unitPrice == nil {
                    clickRel(win, rx: 0.678, ry: 0.425)
                    sleepSec(0.45)
                    latestShopItems = try captureAndOCR(win)
                    latestParsed = parsePriceInfo(latestShopItems)
                    if latestParsed.itemVerified {
                        itemVerified = true
                    }
                    if let p = latestParsed.unitPrice { unitPrice = p }
                    if let tp = latestParsed.totalPrice { totalPrice = tp }
                    if let s = latestParsed.stock { stock = s }
                }
            }
            timings.buy = round2(Date().timeIntervalSince(tBuy))
        }
    } catch {
        runError = error.localizedDescription
    }

    // Step 3: ALWAYS ensure logout if we entered the game
    let tLogout = Date()
    var billingStopped = false
    var finalState: GameState = .unknown
    if enteredGame {
        let res = ensureLogout(win, startFromShop: endedInShop)
        billingStopped = res.stopped
        finalState = res.finalState
    } else if let items = try? captureAndOCR(win) {
        finalState = detectState(items)
        // We never clicked Login and aren't in any active in-game screen -> billing was never started!
        let inGameStates: Set<GameState> = [.ingame, .merchantDialog, .shopOpen, .sysMenu, .exitConfirm]
        billingStopped = !inGameStates.contains(finalState)
    }
    timings.logout = round2(Date().timeIntervalSince(tLogout))

    if !billingStopped {
        let warn = "未能确认退回角色选择界面，请人工检查防止继续扣点卡！"
        runError = runError == nil ? warn : "\(runError!)；\(warn)"
    }

    let ok = (runError == nil && unitPrice != nil && itemVerified && billingStopped)
    let shouldBuy = ok && (unitPrice! >= minPrice && unitPrice! <= maxPrice)
    let finalCash = cashAfter ?? cashBefore
    let prevPrice = persisted.last_price
    let priceDelta: Int? = (unitPrice != nil && prevPrice != nil) ? (unitPrice! - prevPrice!) : nil

    if ok {
        persisted.consecutive_errors = 0
        persisted.last_price = unitPrice
        persisted.last_cash = finalCash
        persisted.last_stock = stock
    } else {
        persisted.consecutive_errors += 1
    }
    persisted.last_run_at = isoNow()

    let pauseEval = evaluatePauseTask(
        cash: finalCash,
        unitPrice: unitPrice,
        minPrice: minPrice,
        maxPrice: maxPrice,
        blocker: detectedBlocker,
        consecutiveErrors: persisted.consecutive_errors
    )
    if pauseEval.pause {
        persisted.paused = true
        persisted.pause_reason = pauseEval.reason
        persisted.paused_at = isoNow()
    } else if force && ok {
        persisted.paused = false
        persisted.pause_reason = nil
        persisted.paused_at = nil
    }
    saveState(persisted)

    let elapsed = round2(Date().timeIntervalSince(tAll))
    let sched = computeScheduleSuggestion(unitPrice: unitPrice, maxPrice: maxPrice, boughtCount: boughtCount, pauseTask: pauseEval.pause, ok: ok, leadSec: leadSec)
    let report = buildReportText(
        ok: ok, skippedDueToPause: false, unitPrice: unitPrice, priceDelta: priceDelta,
        maxPrice: maxPrice, boughtCount: boughtCount, buyPrices: buyPrices, cash: finalCash,
        billingStopped: billingStopped, pauseTask: pauseEval.pause, pauseReason: pauseEval.reason,
        schedule: sched, error: runError
    )

    appendHistory(HistoryRecord(
        ts: isoNow(), ok: ok, unit_price: unitPrice, cash: finalCash, stock: stock,
        bought_count: boughtCount, buy_prices: buyPrices, pause_task: pauseEval.pause,
        pause_reason: pauseEval.reason, error: runError, elapsed_sec: elapsed
    ))

    let out = RunOutput(
        ok: ok,
        skipped_due_to_pause: false,
        item: "神兽涎",
        unit_price: unitPrice,
        price_delta: priceDelta,
        total_price: totalPrice,
        min_price: minPrice,
        max_price: maxPrice,
        auto_buy: autoBuy,
        max_qty: maxQty,
        should_buy: shouldBuy,
        bought_count: boughtCount,
        buy_prices: buyPrices,
        buy_stop_reason: buyStopReason,
        pause_task: pauseEval.pause,
        pause_reason: pauseEval.reason,
        next_interval_min: sched.intervalMin,
        next_check_at: sched.checkAt,
        next_refresh_at: sched.refreshAt,
        waited_offline_sec: waitedOfflineSec,
        report_text: report,
        cash_before: cashBefore,
        cash_after: cashAfter,
        cash: finalCash,
        stock: stock,
        item_verified: itemVerified,
        billing_stopped: billingStopped,
        final_state: finalState.rawValue,
        capture_count: gCaptureCount,
        elapsed_sec: elapsed,
        error: runError,
        timings: timings,
        screenshot: saveScreenshot
    )
    printJSON(out)
    if !billingStopped {
        exit(2)
    }
    exit(ok ? 0 : 1)
}

// MARK: - Self Test

func runSelfTest() {
    var passed = 0
    var failed = 0

    func assertEq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
        if a == b {
            passed += 1
        } else {
            failed += 1
            logErr("FAIL [\(name)]: got \(a), expected \(b)")
        }
    }

    // 1. State detection (including iPhone Mirroring disconnect/lock)
    assertEq(detectState([OCRItem(text: "角色选择", rx: 0.5, ry: 0.1)]), .charSelect, "state_char_select")
    assertEq(detectState([OCRItem(text: "进入互通版", rx: 0.5, ry: 0.8)]), .enterGate, "state_enter_gate")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11)]), .ingame, "state_ingame")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "我想购买你那些珍品", rx: 0.81, ry: 0.26)]), .merchantDialog, "state_merchant")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "奇珍异品", rx: 0.89, ry: 0.19), OCRItem(text: "单价", rx: 0.66, ry: 0.78)]), .shopOpen, "state_shop")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "系统设置", rx: 0.50, ry: 0.14)]), .sysMenu, "state_sys")
    assertEq(detectState([OCRItem(text: "系统设置", rx: 0.50, ry: 0.14), OCRItem(text: "确定退出游戏并停止计费？", rx: 0.49, ry: 0.45)]), .exitConfirm, "state_exit_confirm")
    assertEq(detectState([OCRItem(text: "个人空间", rx: 0.08, ry: 0.27), OCRItem(text: "朋友圈", rx: 0.08, ry: 0.56), OCRItem(text: "我想购买你那些珍品", rx: 0.72, ry: 0.31)]), .shareOverlay, "state_share_overlay")
    assertEq(detectState([OCRItem(text: "无法连接到 iPhone", rx: 0.5, ry: 0.5), OCRItem(text: "重新连接", rx: 0.5, ry: 0.6)]), .mirrorDisconnected, "state_mirror_disconnected")
    assertEq(detectState([OCRItem(text: "请解锁 iPhone 以继续", rx: 0.5, ry: 0.5)]), .mirrorDisconnected, "state_mirror_locked")

    // 1.5 Coordinate guard (anti-walkaway)
    let cNear = parseChanganCoords([OCRItem(text: "（499,140）", rx: 0.147, ry: 0.159)])
    assertEq(cNear?.x, 499, "coords_near_x")
    assertEq(cNear?.y, 140, "coords_near_y")
    assertEq(isNearGemMerchant(cNear), true, "coords_is_near_true")
    let cFar = parseChanganCoords([OCRItem(text: "(400,208)", rx: 0.147, ry: 0.159)])
    assertEq(isNearGemMerchant(cFar), false, "coords_drifted_400_208_false")

    // 2. Price & totalPrice parsing
    let sample1 = [
        OCRItem(text: "神兽涎", rx: 0.488, ry: 0.303),
        OCRItem(text: "96", rx: 0.664, ry: 0.395),
        OCRItem(text: "单价", rx: 0.664, ry: 0.787),
        OCRItem(text: "1542750", rx: 0.721, ry: 0.787),
        OCRItem(text: "总价", rx: 0.664, ry: 0.849),
        OCRItem(text: "1542750", rx: 0.722, ry: 0.850),
        OCRItem(text: "现金", rx: 0.814, ry: 0.849),
        OCRItem(text: "29388731", rx: 0.877, ry: 0.851),
    ]
    let p1 = parsePriceInfo(sample1)
    assertEq(p1.unitPrice, 1542750, "parse_separated_price")
    assertEq(p1.totalPrice, 1542750, "parse_separated_total")
    assertEq(p1.cash, 29388731, "parse_separated_cash")
    assertEq(p1.stock, 96, "parse_stock")
    assertEq(p1.itemVerified, true, "parse_verified")

    let sample2 = [
        OCRItem(text: "作仙露丸子", rx: 0.449, ry: 0.506),
        OCRItem(text: "单价（1542750", rx: 0.698, ry: 0.786),
        OCRItem(text: "总价［1542750", rx: 0.696, ry: 0.845),
        OCRItem(text: "29388731", rx: 0.877, ry: 0.851),
    ]
    let p2 = parsePriceInfo(sample2)
    assertEq(p2.unitPrice, 1542750, "parse_merged_price")
    assertEq(p2.totalPrice, 1542750, "parse_merged_total")
    assertEq(p2.cash, 29388731, "parse_merged_cash")
    assertEq(p2.itemVerified, true, "parse_verified_alt")

    // 3. Buy safety valves + post-purchase price regression test (P0 fix)
    let goodDeal = ParsedPriceInfo(unitPrice: 1_505_000, totalPrice: 1_505_000, cash: 29_388_731, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: goodDeal, itemVerifiedInSession: true, autoBuy: false, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_readonly")
    assertEq(evaluateBuyGuard(parsed: goodDeal, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, true, "guard_allow_valid")
    let floorDeal = ParsedPriceInfo(unitPrice: 1_500_000, totalPrice: 1_500_000, cash: 29_388_731, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: floorDeal, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, true, "guard_allow_floor_150w")
    assertEq(evaluateBuyGuard(parsed: goodDeal, itemVerifiedInSession: false, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_reject_unverified")
    assertEq(evaluateBuyGuard(parsed: goodDeal, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 10, maxQty: 10, blocker: nil).allowed, false, "guard_reject_max_qty")

    // Regression: after buying at 1,509,750, refreshed price is 1,511,100 -> must NOT stay at 1,509,750!
    assertEq(resolvePostBuyUnitPrice(boughtPrice: 1_509_750, refreshedPrice: 1_511_100), 1_511_100, "postbuy_uses_refreshed")
    assertEq(resolvePostBuyUnitPrice(boughtPrice: 1_509_450, refreshedPrice: nil), 1_510_800, "postbuy_estimates_plus_1350")
    assertEq(resolvePostBuyUnitPrice(boughtPrice: 1_509_450, refreshedPrice: 1_509_450), 1_510_800, "postbuy_stale_frame_plus_1350")

    let ocrDropDigit = ParsedPriceInfo(unitPrice: 1_499_999, totalPrice: 1_499_999, cash: 29_388_731, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: ocrDropDigit, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_reject_below_min")

    let priceMismatch = ParsedPriceInfo(unitPrice: 1_505_000, totalPrice: 3_010_000, cash: 29_388_731, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: priceMismatch, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_reject_mismatch")

    let tooExpensive = ParsedPriceInfo(unitPrice: 1_587_000, totalPrice: 1_587_000, cash: 29_388_731, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: tooExpensive, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_reject_above_max")

    let lowCash = ParsedPriceInfo(unitPrice: 1_505_000, totalPrice: 1_505_000, cash: 1_490_000, stock: 50, itemVerified: true)
    assertEq(evaluateBuyGuard(parsed: lowCash, itemVerifiedInSession: true, autoBuy: true, minPrice: 1_500_000, maxPrice: 1_510_000, boughtCount: 0, maxQty: 10, blocker: nil).allowed, false, "guard_reject_low_cash")

    assertEq(detectBuyBlocker([OCRItem(text: "请解除安全锁后再购买", rx: 0.50, ry: 0.48)]) != nil, true, "blocker_lock_detected")
    assertEq(detectBuyBlocker([OCRItem(text: "世界频道：安全锁", rx: 0.12, ry: 0.85)]) == nil, true, "blocker_ignores_chat")

    // 4. Purchase confirm, circuit breaker
    assertEq(isPurchaseConfirmed(prevCash: 29_388_731, newCash: 27_883_731, unitPrice: 1_505_000), true, "confirm_cash_delta_exact")
    assertEq(isPurchaseConfirmed(prevCash: 29_388_731, newCash: 29_388_731, unitPrice: 1_505_000), false, "confirm_cash_unchanged")
    assertEq(isPurchaseConfirmed(prevCash: 29_388_731, newCash: 10_000_000, unitPrice: 1_505_000), false, "confirm_cash_delta_anomaly")
    assertEq(evaluatePauseTask(cash: 29_388_731, unitPrice: 1_587_000, minPrice: 1_500_000, maxPrice: 1_510_000, blocker: nil).pause, false, "pause_enough_cash")
    assertEq(evaluatePauseTask(cash: 1_499_999, unitPrice: 1_587_000, minPrice: 1_500_000, maxPrice: 1_510_000, blocker: nil).pause, true, "pause_low_cash")
    assertEq(evaluatePauseTask(cash: 29_388_731, unitPrice: 1_500_000, minPrice: 1_500_000, maxPrice: 1_510_000, blocker: "道具栏已满，已停止购买").pause, true, "pause_bag_full")
    assertEq(evaluatePauseTask(cash: 29_388_731, unitPrice: nil, minPrice: 1_500_000, maxPrice: 1_510_000, blocker: nil, consecutiveErrors: 3).pause, true, "pause_3_errors")

    // 5. Exact :x0:10 refresh tick & configurable --lead-sec login date
    let iso = ISO8601DateFormatter()
    let d0232 = iso.date(from: "2026-12-05T02:32:00+08:00")!
    let s1 = computeScheduleSuggestion(now: d0232, unitPrice: 1_598_700, maxPrice: 1_510_000, boughtCount: 0, pauseTask: false, ok: true, leadSec: 12)
    assertEq(s1.refreshAt, "04:30:10", "sched_1598700_refresh_043010")
    assertEq(s1.checkAt, "04:29", "sched_1598700_wake_0429")
    assertEq(formatClockHMS(s1.exactLoginDate!), "04:29:58", "sched_1598700_login_lead12")

    let d123149 = iso.date(from: "2026-12-05T12:31:49+08:00")!
    let postPrice = resolvePostBuyUnitPrice(boughtPrice: 1_509_450, refreshedPrice: 1_510_800)
    let sPost = computeScheduleSuggestion(now: d123149, unitPrice: postPrice, maxPrice: 1_510_000, boughtCount: 5, pauseTask: false, ok: true, leadSec: 15)
    assertEq(sPost.refreshAt, "12:40:10", "sched_postbuy_1510800_waits_124010")
    assertEq(formatClockHMS(sPost.exactLoginDate!), "12:39:55", "sched_postbuy_login_lead15")

    let d051025 = iso.date(from: "2026-12-05T05:10:25+08:00")!
    let s4 = computeScheduleSuggestion(now: d051025, unitPrice: 1_505_000, maxPrice: 1_510_000, boughtCount: 10, pauseTask: false, ok: true)
    assertEq(s4.intervalMin, 1, "sched_still_below_max_1min")

    let s5 = computeScheduleSuggestion(now: d051025, unitPrice: 1_505_000, maxPrice: 1_510_000, boughtCount: 0, pauseTask: true, ok: true)
    assertEq(s5.intervalMin, nil, "sched_paused_nil")

    let d050905 = iso.date(from: "2026-12-05T05:09:05+08:00")!
    assertEq(Int(preLoginWaitSeconds(now: d050905, alignRefresh: true, leadSec: 12).rounded()), 53, "prelogin_wait_050905_lead12")
    let d051005 = iso.date(from: "2026-12-05T05:10:05+08:00")!
    assertEq(Int(merchantWaitForRefreshSeconds(now: d051005).rounded()), 7, "merchant_wait_051005_7s")
    let d051015 = iso.date(from: "2026-12-05T05:10:15+08:00")!
    assertEq(Int(merchantWaitForRefreshSeconds(now: d051015).rounded()), 0, "merchant_wait_051015_0s")

    struct TestOut: Codable { let ok: Bool; let passed: Int; let failed: Int }
    printJSON(TestOut(ok: failed == 0, passed: passed, failed: failed))
    exit(failed == 0 ? 0 : 1)
}

// MARK: - CLI Entry

func parseCommonRunFlags(_ args: [String], startIndex: Int) -> (minPrice: Int, maxPrice: Int, autoBuy: Bool, maxQty: Int, leadSec: Int, character: String, alignRefresh: Bool, force: Bool, immediate: Bool, saveScreenshot: String?) {
    var minPrice = 1_500_000
    var maxPrice = 1_510_000
    var autoBuy = false
    var maxQty = 10
    var leadSec = 12
    var character = "专业金牌狗托"
    var alignRefresh = true
    var force = false
    var immediate = false
    var saveScreenshot: String? = nil
    var i = startIndex
    while i < args.count {
        switch args[i] {
        case "--min-price":
            if i + 1 < args.count, let v = Int(args[i + 1]) { minPrice = v; i += 1 }
        case "--max-price":
            if i + 1 < args.count, let v = Int(args[i + 1]) { maxPrice = v; i += 1 }
        case "--auto-buy":
            autoBuy = true
        case "--max-qty":
            if i + 1 < args.count, let v = Int(args[i + 1]) { maxQty = max(1, min(50, v)); i += 1 }
        case "--lead-sec":
            if i + 1 < args.count, let v = Int(args[i + 1]) { leadSec = max(5, min(60, v)); i += 1 }
        case "--character":
            if i + 1 < args.count { character = args[i + 1]; i += 1 }
        case "--no-align-refresh":
            alignRefresh = false
        case "--force":
            force = true
        case "--immediate":
            immediate = true
        case "--save-screenshot":
            if i + 1 < args.count { saveScreenshot = args[i + 1]; i += 1 }
        default:
            break
        }
        i += 1
    }
    return (minPrice, maxPrice, autoBuy, maxQty, leadSec, character, alignRefresh, force, immediate, saveScreenshot)
}

let args = CommandLine.arguments
if args.contains("--self-test") {
    runSelfTest()
}
if args.contains("--help") || args.contains("-h") || (args.count >= 2 && args[1] == "help") {
    cmdHelp()
}

let sub = args.count >= 2 ? args[1] : "run"
switch sub {
case "status":
    cmdStatus()
case "logout":
    cmdLogout()
case "pause":
    let reason = args.count >= 3 ? args[2...].joined(separator: " ") : "用户手动暂停"
    cmdPause(reason: reason)
case "resume":
    cmdResume()
case "stats":
    var days = 1
    if let idx = args.firstIndex(of: "--days"), idx + 1 < args.count, let v = Int(args[idx + 1]) {
        days = max(1, v)
    }
    cmdStats(days: days)
case "watch-start":
    let f = parseCommonRunFlags(args, startIndex: 2)
    cmdWatchStart(minPrice: f.minPrice, maxPrice: f.maxPrice, autoBuy: f.autoBuy, maxQty: f.maxQty, leadSec: f.leadSec, character: f.character, immediate: f.immediate)
case "watch-stop":
    cmdWatchStop()
case "watch-status":
    cmdWatchStatus()
case "watch-loop":
    let f = parseCommonRunFlags(args, startIndex: 2)
    cmdWatchLoop(minPrice: f.minPrice, maxPrice: f.maxPrice, autoBuy: f.autoBuy, maxQty: f.maxQty, leadSec: f.leadSec, character: f.character, immediate: f.immediate)
case "run":
    let f = parseCommonRunFlags(args, startIndex: 2)
    cmdRun(minPrice: f.minPrice, maxPrice: f.maxPrice, autoBuy: f.autoBuy, maxQty: f.maxQty, leadSec: f.leadSec, character: f.character, alignRefresh: f.alignRefresh, force: f.force, saveScreenshot: f.saveScreenshot)
default:
    cmdHelp()
}
