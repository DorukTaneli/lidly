import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import SQLite3

let home = FileManager.default.homeDirectoryForCurrentUser
let defaults = UserDefaults.standard
let loginLabel = "local.tane.lidly"
let login = home.appendingPathComponent("Library/LaunchAgents/\(loginLabel).plist")
let brewExecutable = Bundle.main.object(forInfoDictionaryKey:"LidlyLoginExecutable") as? String

func writeLoginItem(_ file: URL, executable: String) throws {
    let plist: [String:Any] = ["Label":loginLabel, "ProgramArguments":[executable],
                               "RunAtLoad":true, "ProcessType":"Interactive"]
    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(), withIntermediateDirectories:true)
    try PropertyListSerialization.data(fromPropertyList:plist, format:.xml, options:0).write(to:file, options:.atomic)
}

// Only migrate lidly's original manual install. Never opt a user into login on launch.
func migrateLoginItem(_ file: URL, to executable: String) throws {
    guard FileManager.default.fileExists(atPath:file.path) else { return }
    let data = try Data(contentsOf:file)
    let old = home.appendingPathComponent("Applications/lidly.app/Contents/MacOS/lidly").path
    guard var plist = try PropertyListSerialization.propertyList(from:data, format:nil) as? [String:Any],
          plist["Label"] as? String == loginLabel,
          plist["ProgramArguments"] as? [String] == [old],
          plist["RunAtLoad"] as? Bool == true else { return }
    plist["ProgramArguments"] = [executable]
    try PropertyListSerialization.data(fromPropertyList:plist, format:.xml, options:0).write(to:file, options:.atomic)
}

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
    static let grace: Double = 30 * 60
    var manualUntil = 0.0
    var automaticUntil = 0.0
    private var wasWorking = false
    private var suppressUntilIdle = false
    var until: Double { max(manualUntil, automaticUntil) }
    var active: Bool { until > 0 }

    mutating func allowRestart() { suppressUntilIdle = false }

    mutating func resetTimers() {
        manualUntil = 0
        automaticUntil = 0
        wasWorking = false
    }

    mutating func end(busy: Bool?) {
        self = Session()
        // An explicitly ended session must not restart on the next poll.
        suppressUntilIdle = busy != false
    }

    mutating func update(_ now: Double, ac: Bool, automatic: Bool, busy: Bool?) {
        if busy == false { suppressUntilIdle = false }
        if !ac || now >= manualUntil { manualUntil = 0 }
        guard ac && automatic else {
            automaticUntil = 0
            wasWorking = false
            return
        }
        if !suppressUntilIdle && (busy == true || wasWorking) {
            automaticUntil = now + Self.grace
        }
        // A missing database must not renew a hold indefinitely.
        wasWorking = busy == true
        if now >= automaticUntil { automaticUntil = 0 }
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
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = directory.appendingPathComponent("login.plist")
    let target = "/opt/test/lidly"
    try migrateLoginItem(file, to:target)
    precondition(!FileManager.default.fileExists(atPath:file.path))
    try writeLoginItem(file, executable:home.appendingPathComponent("Applications/lidly.app/Contents/MacOS/lidly").path)
    try migrateLoginItem(file, to:target)
    try migrateLoginItem(file, to:"/other")
    let contents = try PropertyListSerialization.propertyList(from:Data(contentsOf:file), format:nil) as? [String:Any]
    precondition(contents?["ProgramArguments"] as? [String] == [target])
    try FileManager.default.removeItem(at:directory)
    var s = Session()
    func sample(_ now: Double, _ busy: Bool?, ac: Bool = true, automatic: Bool = true) {
        s.update(now, ac: ac, automatic: automatic, busy: busy)
    }
    sample(0, false); precondition(!s.active)
    sample(1, true); precondition(s.until == 1801)
    sample(1700, true); sample(1701, false); precondition(s.until == 3501)
    sample(3500, false); precondition(s.active)
    sample(3501, false); precondition(!s.active)
    sample(3600, true); s.end(busy: true)
    sample(3601, nil); sample(3602, true); precondition(!s.active)
    sample(3603, false); sample(3604, true); precondition(s.active)
    sample(3605, true, automatic: false); precondition(!s.active)
    s.manualUntil = .infinity
    sample(3606, true, automatic: false); precondition(s.until.isInfinite)
    sample(3607, true, ac: false); precondition(!s.active)
    sample(3608, true); precondition(s.active)
    sample(3609, nil); sample(5409, nil); precondition(!s.active)
    s.automaticUntil = 7210
    sample(5410, false); precondition(s.active)
    sample(7210, false); precondition(!s.active)
    precondition(!magicPacket("wifibt"))
    precondition(magicPacket("<0842ffffffffffff010203040506010203040506>"))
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
    var verifying = 0.0, generation = 0
    var powerSource: CFRunLoopSource?
    var last = defaults.string(forKey:"last") ?? "Ready"
    var failure = false
    var timer: Timer?
    var previous = ""
    var tracking = false
    func menuWillOpen(_ menu:NSMenu) { tracking = true }
    func menuDidClose(_ menu:NSMenu) { tracking = false }
    func applicationDidFinishLaunching(_ note: Notification) {
        item.menu = menu; menu.delegate = self
        if CommandLine.arguments.contains("--menu-test") {
            automatic = true
            menuNeedsUpdate(menu)
            precondition(item.button?.image?.isTemplate == true && menu.items.count == 14)
            precondition(LidlyIcon.status(failed: false, holding: false) == .crescent)
            precondition(LidlyIcon.status(failed: false, holding: true) == .sun)
            precondition(LidlyIcon.status(failed: true, holding: false) == .warning)
            if ac && busy == true { precondition(session.active && hold.id != 0) }
            print("Startup:", menu.items[1].title, menu.items[2].title)
            choose(menu.item(withTag:2)!)
            precondition(!session.active && hold.id == 0)
            if ac {
                choose(menu.item(withTag:30)!)
                precondition(session.active && hold.id != 0)
                choose(menu.item(withTag:1)!)
                precondition(!session.active && hold.id == 0)
            }
            choose(menu.item(withTag:2)!)
            if ac && busy == true {
                precondition(session.active && hold.id != 0)
                choose(menu.item(withTag:1)!)
                tick()
                precondition(!session.active && hold.id == 0)
            }
            print("Pause, manual controls, resume and end OK")
            exit(0)
        }
        if let brewExecutable {
            do { try migrateLoginItem(login, to:brewExecutable) }
            catch { NSLog("Could not update lidly login item: %@", error.localizedDescription) }
        }
        // Preserve an active timed session when explicitly relaunched for an upgrade.
        if CommandLine.arguments.contains("--resume-session") && plugged() {
            session.automaticUntil = timeNow() + Session.grace
        }
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<Lidly>.fromOpaque(context).takeUnretainedValue().tick()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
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
    func cancelVerification() {
        generation += 1
        verifying = 0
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
                        self.verifying = 0
                        self.session.automaticUntil = timeNow() + Session.grace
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
        ac = plugged()
        if verifying > 0 && (woke || !ac || !automatic) { cancelVerification() }
        if woke {
            session.resetTimers()
            if ac && automatic && wakeReason().contains("wifibt") { checkWake(now) }
        }
        if verifying > 0 && now >= verifying { cancelVerification(); record("Wake unconfirmed") }
        busy = (ac && automatic) || tracking ? t3Busy() : nil
        let wasActive = session.active
        session.update(now, ac: ac, automatic: automatic, busy: busy)
        if !wasActive && session.active { record("T3 session") }
        if wasActive && !session.active { record(ac ? "Timer ended" : "Power disconnected") }
        failure = !hold.set(session.active || verifying > 0)
        render(now)
    }
    func render(_ now: Double) {
        let icon = LidlyIcon.status(failed: failure, holding: hold.id != 0)
        var label = "", title = automatic ? "Standby" : "Automation paused"
        if failure { title = "Sleep prevention failed" }
        else if !ac { title = "On battery · paused" }
        else if verifying > 0 { title = "Checking Wi-Fi wake…" }
        else if session.active {
            if automatic && busy == true && session.automaticUntil > 0 { label = " T3"; title = "T3 working · sleep prevented" }
            else if session.until.isInfinite { label = " ∞"; title = "Awake until stopped" }
            else { label = " \(Int(ceil((session.until-now)/60)))m"; title = "Awake ·\(label) remaining" }
        }
        let status = "T3 Code · " + (busy.map { $0 ? "working" : "idle" } ?? "status unavailable")
        let key = title + status + last + label
        if previous != key {
            previous = key
            let image = icon.menuImage(description: title)
            item.button?.image = image
            item.button?.imagePosition = .imageLeading
            item.button?.title = label
            item.button?.toolTip = "lidly · " + title
        }
        if menu.items.count >= 4 {
            menu.items[1].title = title; menu.items[2].title = status; menu.items[3].title = last
            menu.item(withTag:1)?.isEnabled = session.active || verifying > 0
            for tag in [30,60,99] { menu.item(withTag:tag)?.isEnabled = ac }
        }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        tracking = true
        ac = plugged()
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
        _ = row(automatic ? "Pause Automation" : "Resume Automation",2)
        row("Launch at Login",3).state = FileManager.default.fileExists(atPath:login.path) ? .on : .off
        menu.addItem(.separator())
        _ = row("Quit lidly",4)
        tick()
    }
    @objc func choose(_ sender:NSMenuItem) {
        switch sender.tag {
        case 1:
            cancelVerification()
            session.end(busy: t3Busy())
            record("Session ended")
        case 2:
            automatic.toggle()
            if automatic { session.allowRestart() }
            if !CommandLine.arguments.contains("--menu-test") {
                defaults.set(!automatic,forKey:"disabled")
            }
            if !automatic {
                cancelVerification()
                session.automaticUntil = 0
                record("Automation paused")
            }
        case 3:
            do {
                if FileManager.default.fileExists(atPath:login.path) { try FileManager.default.removeItem(at:login) }
                else { try writeLoginItem(login, executable:brewExecutable ?? Bundle.main.executablePath!) }
            } catch { NSAlert(error:error).runModal() }
        case 4: NSApp.terminate(nil)
        default:
            cancelVerification()
            session = Session()
            session.manualUntil = sender.tag == 99 ? .infinity : timeNow() + Double(sender.tag * 60)
            record("Manual session")
        }
        tick()
    }
}
let app = NSApplication.shared
// A login launch and a manual launch must not create two menu items or sleep holds.
if !CommandLine.arguments.contains("--menu-test"), let id = Bundle.main.bundleIdentifier {
    let me = ProcessInfo.processInfo.processIdentifier
    if NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where: {
        $0.processIdentifier != me && !$0.isTerminated && ($0.isFinishedLaunching || $0.processIdentifier < me)
    }) { exit(0) }
}
let delegate = Lidly()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
