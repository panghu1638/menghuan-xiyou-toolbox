import Foundation
import CoreGraphics
import Vision
import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers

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
    case unknown = "unknown"
}

struct ParsedPriceInfo {
    let unitPrice: Int?
    let cash: Int?
    let stock: Int?
    let itemVerified: Bool
}

struct Timings: Codable {
    var login: Double?
    var merchant: Double?
    var logout: Double?
}

struct RunOutput: Codable {
    var ok: Bool
    var item: String
    var unit_price: Int?
    var max_price: Int
    var should_buy: Bool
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
    return .unknown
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
    var cash: Int? = nil
    var stock: Int? = nil
    var itemVerified = false

    // 1. Verify item tooltip contains 神兽涎 or 仙露丸子 in tooltip region
    for it in items {
        if it.rx >= 0.35 && it.rx <= 0.65 && it.ry >= 0.24 && it.ry <= 0.56 {
            if it.text.contains("神兽涎") || it.text.contains("仙露丸子") || it.text.contains("源自神兽") {
                itemVerified = true
                break
            }
        }
    }

    // 2. Unit price: rx in [0.64, 0.80], ry in [0.75, 0.82]
    for it in items where it.rx >= 0.64 && it.rx <= 0.80 && it.ry >= 0.75 && it.ry <= 0.82 {
        for run in extractDigitRuns(it.text) where run.count >= 5 {
            if let val = Int(run), val >= 100_000 && val <= 50_000_000 {
                unitPrice = val
                break
            }
        }
        if unitPrice != nil { break }
    }

    // Fallback: total price row when qty == 1: rx in [0.64, 0.80], ry in [0.82, 0.88]
    if unitPrice == nil {
        for it in items where it.rx >= 0.64 && it.rx <= 0.80 && it.ry >= 0.82 && it.ry <= 0.88 {
            for run in extractDigitRuns(it.text) where run.count >= 5 {
                if let val = Int(run), val >= 100_000 && val <= 50_000_000 {
                    unitPrice = val
                    break
                }
            }
            if unitPrice != nil { break }
        }
    }

    // 3. Cash: rx in [0.83, 0.93], ry in [0.83, 0.87]
    for it in items where it.rx >= 0.83 && it.rx <= 0.93 && it.ry >= 0.83 && it.ry <= 0.87 {
        for run in extractDigitRuns(it.text) where run.count >= 4 {
            if let val = Int(run) {
                cash = val
                break
            }
        }
        if cash != nil { break }
    }

    // 4. Stock (default tab row 2 col 1): rx in [0.64, 0.70], ry in [0.37, 0.43]
    for it in items where it.rx >= 0.64 && it.rx <= 0.70 && it.ry >= 0.37 && it.ry <= 0.43 {
        for run in extractDigitRuns(it.text) where (1...3).contains(run.count) {
            if let val = Int(run) {
                stock = val
                break
            }
        }
        if stock != nil { break }
    }

    return ParsedPriceInfo(unitPrice: unitPrice, cash: cash, stock: stock, itemVerified: itemVerified)
}

func findBox(_ items: [OCRItem], containing keyword: String) -> OCRItem? {
    return items.first { $0.text.contains(keyword) }
}

// MARK: - Window, Silent In-Memory ScreenCaptureKit & Click Helpers

var gCaptureCount = 0

func logErr(_ msg: String) {
    if let data = ("[mhxy-watcher] " + msg + "\n").data(using: .utf8) {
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

func captureAndOCR(_ win: WindowBounds, saveTo: String? = nil) throws -> [OCRItem] {
    gCaptureCount += 1
    let cg = try captureWindowInMemory(win.wid)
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
    // Single click X closes the shop (a second click at 0.935,0.105 would hit the character portrait behind X!)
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

        // One-shot exit combo: 退出 -> 0.38s -> 确认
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

// MARK: - Subcommands

func cmdHelp() {
    let text = """
    mhxy-watcher — 原生 macOS《梦幻西游互通版》神兽涎极速查价与停计费 CLI（零 screencapture 弹窗）

    用法:
      mhxy-watcher run [--max-price 1510000] [--character 专业金牌狗托] [--save-screenshot path]
          执行完整一轮：登录 → 宝石商人 → 查神兽涎单价与现金 → 一气呵成退出并确认停计费（只看价不买），stdout 输出单行 JSON。
      mhxy-watcher status
          只读内存采图 OCR 当前界面状态（不点击），stdout 输出 JSON。
      mhxy-watcher logout
          紧急强退并验证回到登录界面停计费，stdout 输出 JSON。
      mhxy-watcher --self-test
          运行内置解析与状态机单元测试。
    """
    print(text)
    exit(0)
}

func cmdStatus() {
    guard let win = findMirroringWindow() else {
        printJSON(StatusOutput(ok: false, state: "unknown", window: nil, ocr_count: 0, ocr_sample: [], error: "未找到「iPhone镜像」窗口"))
        exit(1)
    }
    do {
        let items = try captureAndOCR(win)
        let state = detectState(items)
        let sample = items.prefix(15).map { String(format: "[%.2f,%.2f] %@", $0.rx, $0.ry, $0.text) }
        printJSON(StatusOutput(ok: true, state: state.rawValue, window: win, ocr_count: items.count, ocr_sample: sample, error: nil))
    } catch {
        printJSON(StatusOutput(ok: false, state: "unknown", window: win, ocr_count: 0, ocr_sample: [], error: error.localizedDescription))
        exit(1)
    }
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

func cmdRun(maxPrice: Int, character: String, saveScreenshot: String?) {
    let tAll = Date()
    var timings = Timings()
    var unitPrice: Int? = nil
    var cash: Int? = nil
    var stock: Int? = nil
    var itemVerified = false
    var runError: String? = nil
    var enteredGame = false
    var endedInShop = false

    guard let win = findMirroringWindow() else {
        printJSON(RunOutput(
            ok: false, item: "神兽涎", unit_price: nil, max_price: maxPrice, should_buy: false,
            cash: nil, stock: nil, item_verified: false, billing_stopped: false,
            final_state: "unknown", capture_count: gCaptureCount,
            elapsed_sec: round2(Date().timeIntervalSince(tAll)),
            error: "未找到「iPhone镜像」窗口", timings: timings, screenshot: nil
        ))
        exit(1)
    }

    activateMirroringApp()

    do {
        // Step 1: Login (single capture at start + single verify after load)
        let tLogin = Date()
        var items = try captureAndOCR(win)
        var state = detectState(items)

        if state == .shareOverlay {
            clickRel(win, rx: 0.920, ry: 0.125)
            sleepSec(0.35)
            items = try captureAndOCR(win)
            state = detectState(items)
        }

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
                // Retry once in case first click only focused iPhone Mirroring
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
            throw NSError(domain: "mhxy-watcher", code: 20, userInfo: [NSLocalizedDescriptionKey: "登录超时或停留在未知界面: \(state.rawValue)"])
        }

        // Step 2: One-shot Merchant -> Shop -> 神兽涎 combo (only 1 capture on happy path!)
        let tMerch = Date()
        if state == .ingame {
            clickRel(win, rx: 0.500, ry: 0.450)
            sleepSec(0.75)
            clickRel(win, rx: 0.760, ry: 0.268)
            sleepSec(0.70)
            clickRel(win, rx: 0.678, ry: 0.425)
            sleepSec(0.45)
        } else if state == .merchantDialog {
            clickRel(win, rx: 0.760, ry: 0.268)
            sleepSec(0.70)
            clickRel(win, rx: 0.678, ry: 0.425)
            sleepSec(0.45)
        } else if state == .shopOpen {
            clickRel(win, rx: 0.678, ry: 0.425)
            sleepSec(0.45)
        }

        for attempt in 0...2 {
            let shopItems = try captureAndOCR(win, saveTo: saveScreenshot)
            let st = detectState(shopItems)
            if st == .shopOpen {
                endedInShop = true
                let parsed = parsePriceInfo(shopItems)
                unitPrice = parsed.unitPrice
                cash = parsed.cash
                stock = parsed.stock
                itemVerified = parsed.itemVerified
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
            } else if st == .merchantDialog && attempt < 2 {
                clickRel(win, rx: 0.760, ry: 0.268)
                sleepSec(0.70)
                clickRel(win, rx: 0.678, ry: 0.425)
                sleepSec(0.45)
            } else if st == .ingame && attempt < 2 {
                clickRel(win, rx: 0.500, ry: 0.480)
                sleepSec(0.75)
                clickRel(win, rx: 0.760, ry: 0.268)
                sleepSec(0.70)
                clickRel(win, rx: 0.678, ry: 0.425)
                sleepSec(0.45)
            } else {
                break
            }
        }
        timings.merchant = round2(Date().timeIntervalSince(tMerch))

        if unitPrice == nil {
            runError = "未识别到神兽涎单价"
        } else if !itemVerified {
            runError = "读到单价但未确认悬浮窗为神兽涎，请核对截图"
        }
    } catch {
        runError = error.localizedDescription
    }

    // Step 3: ALWAYS ensure logout if we entered the game (1 capture on happy path!)
    let tLogout = Date()
    var billingStopped = false
    var finalState: GameState = .unknown
    if enteredGame {
        let res = ensureLogout(win, startFromShop: endedInShop)
        billingStopped = res.stopped
        finalState = res.finalState
    } else if let items = try? captureAndOCR(win) {
        finalState = detectState(items)
        billingStopped = (finalState == .charSelect || finalState == .enterGate)
    }
    timings.logout = round2(Date().timeIntervalSince(tLogout))

    if !billingStopped {
        let warn = "未能确认退回角色选择界面，请人工检查防止继续扣点卡！"
        runError = runError == nil ? warn : "\(runError!)；\(warn)"
    }

    let ok = (runError == nil && unitPrice != nil && itemVerified && billingStopped)
    let shouldBuy = ok && (unitPrice! <= maxPrice)

    let out = RunOutput(
        ok: ok,
        item: "神兽涎",
        unit_price: unitPrice,
        max_price: maxPrice,
        should_buy: shouldBuy,
        cash: cash,
        stock: stock,
        item_verified: itemVerified,
        billing_stopped: billingStopped,
        final_state: finalState.rawValue,
        capture_count: gCaptureCount,
        elapsed_sec: round2(Date().timeIntervalSince(tAll)),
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

    assertEq(detectState([OCRItem(text: "角色选择", rx: 0.5, ry: 0.1)]), .charSelect, "state_char_select")
    assertEq(detectState([OCRItem(text: "进入互通版", rx: 0.5, ry: 0.8)]), .enterGate, "state_enter_gate")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11)]), .ingame, "state_ingame")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "我想购买你那些珍品", rx: 0.81, ry: 0.26)]), .merchantDialog, "state_merchant")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "奇珍异品", rx: 0.89, ry: 0.19), OCRItem(text: "单价", rx: 0.66, ry: 0.78)]), .shopOpen, "state_shop")
    assertEq(detectState([OCRItem(text: "长安城", rx: 0.14, ry: 0.11), OCRItem(text: "系统设置", rx: 0.50, ry: 0.14)]), .sysMenu, "state_sys")
    assertEq(detectState([OCRItem(text: "系统设置", rx: 0.50, ry: 0.14), OCRItem(text: "确定退出游戏并停止计费？", rx: 0.49, ry: 0.45)]), .exitConfirm, "state_exit_confirm")
    assertEq(detectState([OCRItem(text: "个人空间", rx: 0.08, ry: 0.27), OCRItem(text: "朋友圈", rx: 0.08, ry: 0.56), OCRItem(text: "我想购买你那些珍品", rx: 0.72, ry: 0.31)]), .shareOverlay, "state_share_overlay")

    let sample1 = [
        OCRItem(text: "神兽涎", rx: 0.488, ry: 0.303),
        OCRItem(text: "96", rx: 0.664, ry: 0.395),
        OCRItem(text: "单价", rx: 0.664, ry: 0.787),
        OCRItem(text: "1542750", rx: 0.721, ry: 0.787),
        OCRItem(text: "现金", rx: 0.814, ry: 0.849),
        OCRItem(text: "29388731", rx: 0.877, ry: 0.851),
    ]
    let p1 = parsePriceInfo(sample1)
    assertEq(p1.unitPrice, 1542750, "parse_separated_price")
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
    assertEq(p2.cash, 29388731, "parse_merged_cash")
    assertEq(p2.itemVerified, true, "parse_verified_alt")

    let sample3 = [
        OCRItem(text: "神兽涎", rx: 0.488, ry: 0.303),
        OCRItem(text: "1542", rx: 0.721, ry: 0.787),
    ]
    let p3 = parsePriceInfo(sample3)
    assertEq(p3.unitPrice, nil, "parse_reject_short_price")

    struct TestOut: Codable { let ok: Bool; let passed: Int; let failed: Int }
    printJSON(TestOut(ok: failed == 0, passed: passed, failed: failed))
    exit(failed == 0 ? 0 : 1)
}

// MARK: - CLI Entry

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
case "run":
    var maxPrice = 1_510_000
    var character = "专业金牌狗托"
    var saveScreenshot: String? = nil
    var i = 2
    while i < args.count {
        switch args[i] {
        case "--max-price":
            if i + 1 < args.count, let v = Int(args[i + 1]) { maxPrice = v; i += 1 }
        case "--character":
            if i + 1 < args.count { character = args[i + 1]; i += 1 }
        case "--save-screenshot":
            if i + 1 < args.count { saveScreenshot = args[i + 1]; i += 1 }
        default:
            break
        }
        i += 1
    }
    cmdRun(maxPrice: maxPrice, character: character, saveScreenshot: saveScreenshot)
default:
    cmdHelp()
}
