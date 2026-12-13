import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import SQLite3

let home = FileManager.default.homeDirectoryForCurrentUser
let defaults = UserDefaults.standard
let login = home.appendingPathComponent("Library/LaunchAgents/local.tane.lidly.plist")
func plugged() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
    return source as String == "AC Power"
}
func timeNow() -> Double {
    var t = mach_timebase_info_data_t()
    mach_timebase_info(&t)
    return Double(mach_continuous_time()) * Double(t.numer) / Double(t.denom) / 1e9
}
func sleepClock() -> Double {
    var t = mach_timebase_info_data_t()
    mach_timebase_info(&t)
    return timeNow() - Double(mach_absolute_time()) * Double(t.numer) / Double(t.denom) / 1e9
}
func wakeReason() -> String {
    var bytes = [CChar](repeating: 0, count: 512), length = 512
    guard sysctlbyname("kern.wakereason", &bytes, &length, nil, 0) == 0 else { return "" }
    return String(cString: bytes)
}
func t3Busy() -> Bool? {
    var db: OpaquePointer?, stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt); sqlite3_close(db) }
    let file = home.appendingPathComponent(".t3/userdata/statev2.sqlite").path
    guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
    let sql = """
    SELECT EXISTS(SELECT 1 FROM orchestration_v2_projection_runs r
      JOIN orchestration_v2_projection_threads t ON t.thread_id=r.thread_id
      WHERE r.completed_at IS NULL AND t.deleted_at IS NULL AND t.archived_at IS NULL
      AND r.status IN ('queued','preparing','starting','running'))
    """
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
          sqlite3_step(stmt) == SQLITE_ROW else { return nil }
    return sqlite3_column_int(stmt, 0) != 0
}
func magicPacket(_ log: String) -> Bool {
    log.lowercased().range(of: #"<0842ffffffffffff([0-9a-f]{12})\1"#, options: .regularExpression) != nil
}
func confirmWake(_ range: [String]) -> Bool {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    task.arguments = ["show","--style","compact","--info","--predicate",
        #"process == "kernel" AND eventMessage CONTAINS "updateWoWReasonToIoReg" AND eventMessage CONTAINS "0842ffffffffffff""#] + range
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return false }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return task.terminationStatus == 0 && magicPacket(String(decoding: data, as: UTF8.self))
}
struct Session {
    var until = 0.0
    var active: Bool { until > 0 }
    mutating func update(_ now: Double, ac: Bool, busy: Bool) {
        guard ac && active else { until = 0; return }
        if busy { until = max(until, now + 1800) }
        if now >= until { until = 0 }
    }
}
final class Hold {
    var id: IOPMAssertionID = 0
    func set(_ on: Bool) -> Bool {
        if on && id == 0 {
            var handle: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName("PreventSystemSleep" as CFString, 255,
                "lidly - T3 session" as CFString, &handle) == kIOReturnSuccess else { return false }
            id = handle
        } else if !on && id != 0 { IOPMAssertionRelease(id); id = 0 }
        return true
    }
    deinit { _ = set(false) }
}
if CommandLine.arguments.contains("--check") {
    var s = Session(until: 1800)
    s.update(1799, ac: true, busy: true); precondition(s.until == 3599)
    s.update(3598, ac: true, busy: false); precondition(s.active)
    s.update(3599, ac: true, busy: false); precondition(!s.active)
    s.update(3600, ac: true, busy: true); precondition(!s.active)
    s.until = .infinity; s.update(0, ac: false, busy: true); precondition(!s.active)
    precondition(!magicPacket("wifibt"))
    let h = Hold()
    precondition(h.set(true) && h.id != 0)
    print("Timer, battery, standby OK. AC:", plugged(), "T3 active:", t3Busy() as Any, "assertion:", h.id)
    if CommandLine.arguments.count == 4 {
        print("Recorded Wi-Fi wake:",confirmWake(["--start",CommandLine.arguments[2],"--end",CommandLine.arguments[3]]))
    }
    Thread.sleep(forTimeInterval: 3)
    precondition(h.set(false) && h.id == 0)
    exit(0)
}

final class Lidly: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu(), hold = Hold()
    var session = Session()
    var ac = plugged(), busy: Bool? = nil
    var automatic = !defaults.bool(forKey:"disabled")
    var lastSleep = sleepClock()
    var nextCheck = 0.0, verifying = 0.0, generation = 0
    var last = defaults.string(forKey:"last") ?? "Waiting for first Wi-Fi wake"
    var failure = false
    var timer: Timer?
    var previous = ""
    var tracking = false
    func menuWillOpen(_ menu:NSMenu) { tracking = true }
    func menuDidClose(_ menu:NSMenu) { tracking = false }
    func applicationDidFinishLaunching(_ note: Notification) {
        item.menu = menu; menu.delegate = self
        if CommandLine.arguments.contains("--menu-test") {
            menuNeedsUpdate(menu)
            precondition(item.button?.image != nil && menu.items.count == 14)
            precondition(hold.id == 0)
            choose(menu.item(withTag:30)!)
            precondition(session.active && hold.id != 0 && item.button?.image != nil)
            print("Menu:", menu.items[1].title, menu.items[2].title)
            choose(menu.item(withTag:1)!)
            precondition(!session.active && hold.id == 0)
            print("End session:", menu.items[1].title)
            exit(0)
        }
        // Preserve an active timed session when explicitly relaunched for an upgrade.
        if CommandLine.arguments.contains("--resume-session") && plugged() {
            session.until = timeNow() + 1800
        }
        tick()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func applicationWillTerminate(_ note: Notification) { _ = hold.set(false) }
    func record(_ event: String) {
        last = event + " · " + Date().formatted(date:.abbreviated,time:.shortened)
        if !CommandLine.arguments.contains("--menu-test") { defaults.set(last,forKey:"last") }
        NSLog("%@",event)
    }
    func clear() {
        generation += 1; verifying = 0; session = Session(); _ = hold.set(false)
    }
    func checkWake(_ now: Double) {
        generation += 1
        let token = generation
        verifying = now + 18
        DispatchQueue.global(qos:.userInitiated).async {
            for delay in [1.0,2.0,3.0] {
                Thread.sleep(forTimeInterval: delay)
                let found = confirmWake(["--last","12s"])
                if found {
                    DispatchQueue.main.async {
                        guard self.generation == token, self.verifying > timeNow(), plugged() else { return }
                        self.verifying = 0; self.nextCheck = 0
                        self.session.until = timeNow() + 1800
                        self.record("Wi-Fi wake")
                        self.tick()
                    }
                    break
                }
            }
        }
    }
    func tick() {
        let now = timeNow(), slept = sleepClock()
        let woke = slept - lastSleep > 1
        lastSleep = slept
        if woke { clear(); nextCheck = 0 }
        if now >= nextCheck || verifying > 0 {
            ac = plugged()
            if session.active || tracking || woke { busy = t3Busy() }
            nextCheck = now + (session.active ? 2 : 5)
        }
        if !ac { clear() }
        if woke && ac && automatic && wakeReason().contains("wifibt") { checkWake(now) }
        if verifying > 0 && now >= verifying { clear(); record("Wake unconfirmed") }
        let wasActive = session.active
        session.update(now, ac: ac, busy: busy == true)
        if wasActive && !session.active { record("Timer ended") }
        failure = !hold.set(session.active || verifying > 0)
        render(now)
    }
    func render(_ now: Double) {
        var symbol = "moon.zzz", label = "", title = automatic ? "Standby" : "Automatic wake off"
        if failure { symbol = "exclamationmark.triangle"; title = "Sleep prevention failed" }
        else if !ac { symbol = "battery.50"; title = "On battery · paused" }
        else if verifying > 0 { symbol = "wifi"; title = "Checking Wi-Fi wake…" }
        else if session.active {
            symbol = "bolt.circle.fill"
            if busy == true { label = " T3"; title = "T3 working · sleep prevented" }
            else if session.until.isInfinite { label = " ∞"; title = "Awake until stopped" }
            else { label = " \(Int(ceil((session.until-now)/60)))m"; title = "Awake ·\(label) remaining" }
        } else if !automatic { symbol = "pause.circle" }
        let status = "T3 Code · " + (busy.map { $0 ? "working" : "idle" } ?? "status unavailable")
        let key = title + status + last + symbol + label
        if previous != key {
            previous = key
            let image = NSImage(systemSymbolName:symbol,accessibilityDescription:title)
            item.button?.image = image
            item.button?.imagePosition = .imageLeading
            item.button?.title = label
            item.button?.toolTip = "lidly · " + title
        }
        if menu.items.count >= 4 {
            menu.items[1].title = title; menu.items[2].title = status; menu.items[3].title = last
        }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        ac = plugged(); busy = t3Busy()
        func row(_ title:String,_ tag:Int = 0,_ enabled:Bool = true) -> NSMenuItem {
            let r = NSMenuItem(title:title,action:tag == 0 ? nil : #selector(choose(_:)),keyEquivalent:"")
            r.target = self; r.tag = tag; r.isEnabled = enabled && tag != 0; menu.addItem(r); return r
        }
        menu.autoenablesItems = false
        _ = row("lidly"); _ = row(""); _ = row(""); _ = row("")
        menu.addItem(.separator())
        _ = row("Keep Awake for 30 Minutes",30,ac)
        _ = row("Keep Awake for 1 Hour",60,ac)
        _ = row("Keep Awake Indefinitely",99,ac)
        _ = row("End Session",1,session.active || verifying > 0)
        menu.addItem(.separator())
        row("Automatic Wi-Fi Wake",2).state = automatic ? .on : .off
        row("Launch at Login",3).state = FileManager.default.fileExists(atPath:login.path) ? .on : .off
        menu.addItem(.separator())
        _ = row("Quit lidly",4)
        tick()
    }
    @objc func choose(_ sender:NSMenuItem) {
        switch sender.tag {
        case 1: clear(); record("Session ended")
        case 2:
            automatic.toggle(); defaults.set(!automatic,forKey:"disabled")
            if verifying > 0 { clear() }
        case 3:
            do {
                if FileManager.default.fileExists(atPath:login.path) { try FileManager.default.removeItem(at:login) }
                else {
                    let plist:[String:Any] = ["Label":"local.tane.lidly","ProgramArguments":[Bundle.main.executablePath!],"RunAtLoad":true,"ProcessType":"Interactive"]
                    try FileManager.default.createDirectory(at:login.deletingLastPathComponent(),withIntermediateDirectories:true)
                    try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0).write(to:login,options:.atomic)
                }
            } catch { NSAlert(error:error).runModal() }
        case 4: NSApp.terminate(nil)
        default:
            clear(); nextCheck = 0
            session.until = sender.tag == 99 ? .infinity : timeNow() + Double(sender.tag * 60)
            record("Manual session")
        }
        tick()
    }
}
let app = NSApplication.shared
let delegate = Lidly()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
