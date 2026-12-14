import Cocoa
import Darwin

let fm = FileManager.default
let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BrewUpdater")
try fm.createDirectory(at: support, withIntermediateDirectories: true)
let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { fm.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/brew"

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
func runInTerminal(_ args: [String], environment: [String: String]) throws {
    guard isatty(STDIN_FILENO) == 1, tcgetpgrp(STDIN_FILENO) == getpgrp() else {
        throw Failure(message: "Päivitys täytyy käynnistää Terminalin etualalla.")
    }
    // Foundation Process creates a separate process group on macOS. A child in
    // that group receives SIGTTIN when it reads the controlling terminal, even
    // when standardInput points at the right file descriptor. Spawn without
    // SETPGROUP so brew shares this foreground group and terminal signals.
    var argv = ([brew] + args).map { strdup($0) } + [nil]
    var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
        argv.forEach { free($0) }
        envp.forEach { free($0) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, brew, nil, nil, &argv, &envp)
    guard result == 0 else { throw Failure(message: "Homebrewn käynnistys epäonnistui: \(String(cString: strerror(result)))") }
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1 {
        if errno != EINTR { throw Failure(message: "Homebrewn odottaminen epäonnistui.") }
    }
    guard status == 0 else { throw Failure(message: "brew \(args.joined(separator: " ")) päättyi virheeseen (tila \(status)).") }
}
func run(_ args: [String], capture: Bool = false) throws -> Data {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: brew)
    p.arguments = args
    // Explicit streams for background commands and captured JSON queries.
    // Interactive commands use runInTerminal below to preserve job control too.
    p.standardInput = isatty(STDIN_FILENO) == 1
        ? FileHandle.standardInput : FileHandle.nullDevice
    p.standardOutput = FileHandle.standardOutput
    p.standardError = FileHandle.standardError
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "\(URL(fileURLWithPath: brew).deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin"
    env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    if !capture, CommandLine.arguments.contains("--small") || CommandLine.arguments.contains("--all") {
        try runInTerminal(args, environment: env)
        return Data()
    }
    p.environment = env
    let pipe = Pipe()
    if capture { p.standardOutput = pipe }
    try p.run()
    let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Failure(message: "brew \(args.joined(separator: " ")) epäonnistui (\(p.terminationStatus)).") }
    return data
}
struct Package {
    let name: String
    let versions: [String]
    let next: String
    let cask: Bool
    let pinned: Bool
    var small: Bool {
        guard !cask, !pinned, !versions.isEmpty else { return false }
        // Only plain stable numeric versions qualify; never infer safety from a prefix.
        func parts(_ value: String) -> [Int]? {
            guard value.range(of: #"^\d+\.\d+(\.\d+)*(_\d+)?$"#, options: .regularExpression) != nil else { return nil }
            return value.split(separator: "_")[0].split(separator: ".").compactMap { Int($0) }
        }
        guard let n = parts(next), n[0] > 0 else { return false }
        return versions.allSatisfy { old in
            guard let o = parts(old), o[0] == n[0] else { return false }
            return o.lexicographicallyPrecedes(n) || o == n
        }
    }
    var line: String { "\(name): \(versions.joined(separator: ", ")) → \(next)\(pinned ? " (lukittu)" : "")" }
}
func outdated() throws -> [Package] {
    let data = try run(["outdated", "--json=v2"], capture: true)
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let formulae = root["formulae"] as? [[String: Any]], let casks = root["casks"] as? [[String: Any]] else {
        throw Failure(message: "Homebrew palautti tuntemattoman tietomuodon.")
    }
    return try [(formulae, false), (casks, true)].flatMap { rows, cask in
        try rows.map { row in
            guard let name = row["name"] as? String, let next = row["current_version"] as? String else {
                throw Failure(message: "Paketin versiotiedot puuttuvat.")
            }
            let versions = row["installed_versions"] as? [String] ?? (row["installed_versions"] as? String).map { [$0] } ?? []
            return Package(name: name, versions: versions, next: next, cask: cask, pinned: row["pinned"] as? Bool ?? false)
        }
    }
}
func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

// The CLI runs inside Terminal. flock is released automatically even after a crash.
if CommandLine.arguments.contains("--small") || CommandLine.arguments.contains("--all") {
    let fd = open(support.appendingPathComponent("upgrade.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        print("Toinen päivitys on jo käynnissä."); exit(1)
    }
    defer { close(fd) }
    do {
        _ = try run(["update"])
        let packages = try outdated()
        if CommandLine.arguments.contains("--all") {
            _ = try run(["upgrade"])
        } else {
            // Brew can also upgrade dependencies and dependents. Defer the whole formula
            // batch when any installed formula has a potentially breaking update.
            guard !packages.contains(where: { !$0.cask && !$0.small && !$0.pinned }) else {
                throw Failure(message: "Suuri formula-päivitys odottaa. Automaattinen ajo siirrettiin riippuvuuksien suojaamiseksi.")
            }
            let names = packages.filter { $0.small }.map { $0.name }
            if !names.isEmpty { _ = try run(["upgrade", "--formula"] + names) }
        }
        print("Päivitys valmis.")
        try Data().write(to: support.appendingPathComponent("refresh"), options: .atomic)
        exit(0)
    } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
}

class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var packages: [Package] = []
    var busy = false
    var status = "Ei vielä tarkistettu"
    var timer: Timer?
    var lastRefresh: Date?
    let defaults = UserDefaults.standard
    let checkInterval: TimeInterval = 6 * 60 * 60
    let retryInterval: TimeInterval = 60 * 60
    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.image = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: "Brew-päivitykset")
        rebuild()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }
    func tick() {
        let marker = support.appendingPathComponent("refresh")
        if let date = (try? fm.attributesOfItem(atPath: marker.path)[.modificationDate]) as? Date,
           lastRefresh == nil || date > lastRefresh! {
            lastRefresh = date; check(); return
        }
        let next = defaults.object(forKey: "nextCheck") as? Date
            ?? (defaults.object(forKey: "lastCheck") as? Date)?.addingTimeInterval(checkInterval)
            ?? .distantPast
        if Date() >= next { check() }
    }
    func add(_ menu: NSMenu, _ title: String, _ action: Selector? = nil) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
    }
    func rebuild() {
        let menu = NSMenu()
        // Informational rows have no action, but still need normal text contrast.
        // AppKit would otherwise disable and dim them automatically.
        menu.autoenablesItems = false
        add(menu, status)
        add(menu, defaults.bool(forKey: "paused")
            ? "Tila: tarkistus, ei automaattisia päivityksiä"
            : "Tila: tarkistus ja pienet päivitykset")
        add(menu, "Automaattinen tarkistus 6 tunnin välein")
        if let last = defaults.object(forKey: "lastSuccessfulCheck") as? Date {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            add(menu, "Viimeksi tarkistettu \(formatter.string(from: last))")
        } else {
            add(menu, "Onnistunutta tarkistusta ei vielä kirjattu")
        }
        menu.addItem(.separator())
        let blocked = packages.contains { !$0.cask && !$0.small && !$0.pinned }
        for p in packages {
            add(menu, "\(p.small && !blocked ? "✓" : "!") \(p.line)")
        }
        if blocked { add(menu, "Pienetkin päivitykset odottavat riippuvuuksien vuoksi.") }
        menu.addItem(.separator())
        add(menu, "Tarkista nyt", #selector(checkNow))
        add(menu, "Päivitä pienet Terminalissa", #selector(small))
        add(menu, "Päivitä kaikki…", #selector(all))
        add(menu, defaults.bool(forKey: "paused") ? "Jatka automaattisia päivityksiä" : "Keskeytä automaattiset päivitykset", #selector(pause))
        add(menu, "Lopeta", #selector(quit))
        item.menu = menu
        item.button?.title = packages.isEmpty ? "" : " \(packages.count)"
    }
    @objc func checkNow() { check() }
    func check() {
        guard !busy else { return }
        busy = true; status = "Tarkistetaan…"; rebuild()
        DispatchQueue.global(qos: .utility).async {
            let result = Result { () throws -> [Package] in
                _ = try run(["update"])
                return try outdated()
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let list):
                    let now = Date()
                    self.defaults.set(now, forKey: "lastCheck")
                    self.defaults.set(now, forKey: "lastSuccessfulCheck")
                    self.defaults.set(now.addingTimeInterval(self.checkInterval), forKey: "nextCheck")
                    self.packages = list
                    self.status = list.isEmpty ? "Kaikki ajan tasalla" : "\(list.count) päivitystä saatavilla"
                    let blocked = list.contains { !$0.cask && !$0.small && !$0.pinned }
                    if !self.defaults.bool(forKey: "paused"), !blocked, list.contains(where: { $0.small }) { self.launch("--small") }
                case .failure(let error):
                    // Retry without replacing the last successful check's timestamp.
                    self.defaults.set(Date().addingTimeInterval(self.retryInterval), forKey: "nextCheck")
                    self.status = error.localizedDescription
                }
                self.rebuild()
            }
        }
    }
    func launch(_ mode: String) {
        let command = quote(Bundle.main.executablePath!) + " " + mode
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell")?.executeAndReturnError(&error)
        if let error = error { status = "Terminalin avaus epäonnistui: \(error)"; rebuild() }
    }
    @objc func small() { launch("--small") }
    @objc func all() {
        let alert = NSAlert()
        alert.messageText = "Päivitetäänkö kaikki Homebrew-paketit?"
        alert.informativeText = "Myös suuret versiomuutokset ja sovelluspaketit päivitetään Terminalissa. Lukitut paketit jäävät ennalleen."
        alert.addButton(withTitle: "Päivitä kaikki")
        alert.addButton(withTitle: "Peruuta")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { launch("--all") }
    }
    @objc func pause() { defaults.set(!defaults.bool(forKey: "paused"), forKey: "paused"); rebuild() }
    @objc func quit() { NSApp.terminate(nil) }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()
