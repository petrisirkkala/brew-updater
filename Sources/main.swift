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
func coloredText(_ parts: [(String, NSColor)]) -> NSAttributedString {
    let text = NSMutableAttributedString(string: "")
    for (part, color) in parts {
        text.append(NSAttributedString(string: part, attributes: [
            .foregroundColor: color, .font: NSFont.menuFont(ofSize: 0)
        ]))
    }
    return text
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
    guard status == 0 else {
        let detail = status & 0x7f == 0 ? "paluukoodi \((status >> 8) & 0xff)" : "signaali \(status & 0x7f)"
        throw Failure(message: "brew \(args.joined(separator: " ")) päättyi virheeseen (\(detail)).")
    }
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
    if args.first == "uninstall" { env["HOMEBREW_NO_AUTOREMOVE"] = "1" }
    if !capture, CommandLine.arguments.contains("--small") || CommandLine.arguments.contains("--all") || CommandLine.arguments.contains("--remove") || CommandLine.arguments.contains("--one") {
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
    var id: String { "\(cask ? "cask" : "formula"):\(name)" }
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
    var blocksAutomaticUpgrades: Bool { !cask && !small && !pinned }
    var prompt: String {
        """
        Selvitä ja kuvaile suomeksi seuraava macOS:n Homebrew-pakettipäivitys.

        Paketti: \(name)
        Tyyppi: \(cask ? "cask (sovelluspaketti)" : "formula")
        Asennetut versiot: \(versions.isEmpty ? "ei tiedossa" : versions.joined(separator: ", "))
        Saatavilla oleva versio: \(next)
        Homebrew-lukitus (pin): \(pinned ? "kyllä" : "ei")

        Kerro lyhyesti paketin tehtävä ja selvitä juuri asennettujen ja saatavilla olevan version väliset olennaiset muutokset, tietoturvakorjaukset ja mahdolliset yhteensopivuusmuutokset. Huomioi Homebrewn mahdolliset _revision-muutokset erikseen ohjelman omasta versiosta. Kuvaa käytännön vaikutukset macOS:ssa, riippuvuuksiin ja palveluihin sekä mahdolliset käyttäjän toimenpiteet ja sovelluksen tai palvelun uudelleenkäynnistyksen tarve.
        Etsi tiedot verkosta ensisijaisesti virallisista julkaisutiedoista, paketin muutoslokista ja Homebrewn pakettitiedoista. Linkitä lähteet. Erota varmistetut tiedot arvioista; jos tarkkoja versiomuutoksia ei löydy, kerro se äläkä päättele muutoksia tai päivityksen turvallisuutta pelkistä versionumeroista.
        """
    }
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
if CommandLine.arguments.contains("--small") || CommandLine.arguments.contains("--all") || CommandLine.arguments.contains("--remove") || CommandLine.arguments.contains("--one") {
    let fd = open(support.appendingPathComponent("upgrade.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        print("Toinen pakettitoiminto on jo käynnissä."); exit(1)
    }
    var upgradeError: String?
    func performRemoval() throws {
        guard let index = CommandLine.arguments.firstIndex(of: "--remove"),
              CommandLine.arguments.count == index + 2,
              let data = Data(base64Encoded: CommandLine.arguments[index + 1]) else {
            throw Failure(message: "Poistopyynnön tiedot puuttuvat.")
        }
        let request = try JSONDecoder().decode(RemovalRequest.self, from: data)
        let installed = try request.installedVersions()
        guard !installed.isEmpty, installed.sorted() == request.versions.sorted() else {
            throw Failure(message: "\(request.name): asennettu versio muuttui tai pakettia ei enää ole. Tarkista lista ja vahvista poisto uudelleen.")
        }
        print("Poistetaan \(request.id), asennetut versiot: \(installed.joined(separator: ", "))")
        var failure: Error?
        do { _ = try run(["uninstall", request.cask ? "--cask" : "--formula", request.name]) }
        catch { failure = error }
        let entry = HistoryEntry(time: Date(), package: request.id, from: installed, target: "",
                                 automatic: false, succeeded: failure == nil,
                                 detail: failure?.localizedDescription ?? "Homebrewn poistokomento päättyi onnistuneesti.", action: "Poisto")
        do { try entry.append() }
        catch { throw Failure(message: "Poistokomennon tulos oli \(failure == nil ? "onnistui" : "epäonnistui"), mutta historian tallennus epäonnistui: \(error.localizedDescription)") }
        if let failure = failure { throw failure }
        print("Poistokomento valmis.")
    }
    func performBatch() throws {
        _ = try run(["update"])
        let packages = try outdated()
        let rules = try IgnoreRules.load()
        let ignored = packages.filter { rules.reason(for: $0) != nil }
        let automatic = CommandLine.arguments.contains("--automatic")
        let all = CommandLine.arguments.contains("--all")
        var single: Package?
        if let index = CommandLine.arguments.firstIndex(of: "--one") {
            guard CommandLine.arguments.count == index + 2,
                  let data = Data(base64Encoded: CommandLine.arguments[index + 1]) else {
                throw Failure(message: "Päivityspyynnön tiedot puuttuvat.")
            }
            let request = try JSONDecoder().decode(SingleUpgradeRequest.self, from: data)
            let installed = try request.package.installedVersions()
            guard let current = packages.first(where: { $0.id == request.package.id }),
                  !current.pinned, rules.reason(for: current) == nil,
                  current.next == request.target,
                  installed.sorted() == request.package.versions.sorted(),
                  current.versions.sorted() == request.package.versions.sorted() else {
                throw Failure(message: "Paketin versiot tai ohitustila muuttuivat. Tarkista lista ja vahvista päivitys uudelleen.")
            }
            single = current
        }
        let candidates = single.map { [$0] }
            ?? packages.filter { !($0.pinned) && rules.reason(for: $0) == nil && (all || $0.small) }
        guard !candidates.isEmpty else { print("Ei päivitettäviä paketteja."); return }
        // Named upgrades can still upgrade dependencies. Fail closed while an
        // ignored outdated formula, or a cask dependency in a cask run, exists.
        let protected = ignored.filter { !$0.pinned && (!$0.cask || candidates.contains { $0.cask }) }
        guard protected.isEmpty else {
            throw Failure(message: "Ohitus suojaa riippuvuuspäivityksiltä. Palauta ensin: \(protected.map { $0.name }.joined(separator: ", ")).")
        }
        if !all && single == nil {
            // Brew can also upgrade dependencies and dependents. Defer the whole formula
            // batch when any installed formula has a potentially breaking update.
            guard !packages.contains(where: { $0.blocksAutomaticUpgrades }) else {
                throw Failure(message: "Suuri formula-päivitys odottaa. Automaattinen ajo siirrettiin riippuvuuksien suojaamiseksi.")
            }
        }
        for package in candidates {
            // Re-read rules before each command in case the menu changed them.
            let latestRules = try IgnoreRules.load()
            guard !packages.contains(where: { !$0.pinned && latestRules.reason(for: $0) != nil && (!$0.cask || package.cask) }) else {
                throw Failure(message: "Ohitukset muuttuivat ajon aikana. Päivitys keskeytetty ennen seuraavaa pakettia.")
            }
            var failure: Error?
            do { _ = try run(["upgrade", package.cask ? "--cask" : "--formula", package.name]) }
            catch { failure = error }
            let entry = HistoryEntry(time: Date(), package: package.id, from: package.versions,
                                     target: package.next, automatic: automatic, succeeded: failure == nil,
                                     detail: failure?.localizedDescription ?? "Homebrew päättyi onnistuneesti.")
            do { try entry.append() }
            catch { throw Failure(message: "\(package.name): päivityskomennon tulos oli \(failure == nil ? "onnistui" : "epäonnistui"), mutta historian tallennus epäonnistui: \(error.localizedDescription)") }
            if let failure = failure { throw failure }
        }
        print("Päivitys valmis.")
    }
    do {
        if CommandLine.arguments.contains("--remove") { try performRemoval() }
        else { try performBatch() }
    }
    catch { upgradeError = error.localizedDescription; fputs("\(error.localizedDescription)\n", stderr) }
    let result = UpgradeResult(time: Date(), error: upgradeError)
    do {
        try JSONEncoder().encode(result).write(to: UpgradeResult.url, options: .atomic)
        try Data().write(to: support.appendingPathComponent("refresh"), options: .atomic)
    } catch { fputs("Tilatiedon tallennus epäonnistui: \(error.localizedDescription)\n", stderr) }
    close(fd)
    exit(upgradeError == nil ? 0 : 1)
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
    var rules = IgnoreRules()
    var rulesError: String?
    var checkError: String?
    var upgradeError: String?
    var runningUpgrade = false
    var launchPendingUntil = Date.distantPast
    var historyWindow: HistoryWindow?
    var hasSnapshot = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let icon = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: "Brew-päivitykset")
        icon?.isTemplate = true
        item.button?.image = icon
        rebuild()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        tick()
        // Populate the menu even when the previous process checked recently.
        if !busy { check(allowAutomatic: false) }
    }
    func tick() {
        let running = upgradeIsRunning()
        if running != runningUpgrade { runningUpgrade = running; rebuild() }
        if !running, launchPendingUntil != .distantPast, Date() >= launchPendingUntil {
            launchPendingUntil = .distantPast; rebuild()
        }
        if running { return }
        let marker = support.appendingPathComponent("refresh")
        if let date = (try? fm.attributesOfItem(atPath: marker.path)[.modificationDate]) as? Date,
           lastRefresh == nil || date > lastRefresh! {
            lastRefresh = date
            launchPendingUntil = .distantPast
            if let data = try? Data(contentsOf: UpgradeResult.url),
               let result = try? JSONDecoder().decode(UpgradeResult.self, from: data) {
                upgradeError = result.error
            }
            historyWindow?.refresh()
            check(allowAutomatic: false); return
        }
        let next = defaults.object(forKey: "nextCheck") as? Date
            ?? (defaults.object(forKey: "lastCheck") as? Date)?.addingTimeInterval(checkInterval)
            ?? .distantPast
        if Date() >= next { check() }
    }
    @discardableResult
    func add(_ menu: NSMenu, _ title: String, _ action: Selector? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }
    func rebuild() {
        do { rules = try IgnoreRules.load(); rulesError = nil }
        catch { rulesError = "Ohitusten lukeminen epäonnistui: \(error.localizedDescription)" }
        let menu = NSMenu()
        // Informational rows have no action, but still need normal text contrast.
        // AppKit would otherwise disable and dim them automatically.
        menu.autoenablesItems = false
        add(menu, hasSnapshot && checkError == nil
            ? "\(packages.filter { rules.reason(for: $0) == nil }.count) seurattavaa päivitystä"
            : status)
        if runningUpgrade || Date() < launchPendingUntil { add(menu, "Pakettitoiminto käynnissä Terminalissa…") }
        if let error = rulesError ?? upgradeError { add(menu, error) }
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
        let visible = packages.filter { defaults.bool(forKey: "showIgnored") || rules.reason(for: $0) == nil }
        let blockers = visible.filter { $0.blocksAutomaticUpgrades }
        let blocked = !blockers.isEmpty
        let groups: [(String?, [Package])] = blocked
            ? [("Automaattisen ajon estävät päivitykset", blockers),
                ("Muut päivitykset", visible.filter { !$0.blocksAutomaticUpgrades })]
            : [(nil, visible)]
        for (heading, group) in groups where !group.isEmpty {
            if let heading = heading { add(menu, heading) }
            for p in group {
                let prefix = p.blocksAutomaticUpgrades ? "⏸ " : (p.small && !blocked ? "✓ " : "! ")
                let suffix = rules.reason(for: p).map { " — \($0)" }
                    ?? (p.blocksAutomaticUpgrades ? " — estää automaattisen ajon" : "")
                let entry = add(menu, prefix + p.line + suffix)
                entry.attributedTitle = coloredText([
                    (prefix + p.name + ": ", p.blocksAutomaticUpgrades ? .systemOrange : .labelColor),
                    (p.versions.joined(separator: ", "), .systemOrange),
                    (" → ", .labelColor), (p.next, .systemGreen),
                    (p.pinned ? " (lukittu)" : "", .labelColor),
                    (suffix, .systemOrange)
                ])
                entry.representedObject = p.prompt
                entry.toolTip = "Avaa ChatGPT:hen valmis kysymys tästä päivityksestä, kuten RPI-updaterissa."
                if p.blocksAutomaticUpgrades {
                    entry.toolTip = "Suuri tai epäselvä formula-päivitys pysäyttää automaattisen ajon riippuvuuksien suojaamiseksi. Klikkaa avataksesi kysymyksen päivityksestä."
                }
                let actions = NSMenu()
                actions.autoenablesItems = false
                add(actions, "Kysy ChatGPT:ltä", #selector(describePackage(_:))).representedObject = p.prompt
                add(actions, "Muokkaa tai kopioi kehote…", #selector(editPrompt(_:))).representedObject = p.prompt
                actions.addItem(.separator())
                let update = add(actions, "Päivitä tämä paketti…", #selector(updatePackage(_:)))
                let updateRequest = SingleUpgradeRequest(package: RemovalRequest(name: p.name, cask: p.cask, versions: p.versions), target: p.next)
                update.representedObject = try? JSONEncoder().encode(updateRequest)
                update.isEnabled = !p.pinned && rules.reason(for: p) == nil && !p.versions.isEmpty && !busy && !runningUpgrade && Date() >= launchPendingUntil
                if rules.reason(for: p) != nil { update.toolTip = "Palauta paketin ohitus ennen päivittämistä." }
                actions.addItem(.separator())
                if rules.reason(for: p) != nil {
                    add(actions, "Palauta ohitus", #selector(restoreIgnore(_:))).representedObject = p.id
                } else {
                    add(actions, "Ohita tämä versio (\(p.next))", #selector(ignoreVersion(_:))).representedObject = [p.id, p.next]
                    add(actions, "Ohita paketti", #selector(ignorePackage(_:))).representedObject = p.id
                }
                entry.submenu = actions
                actions.addItem(.separator())
                let removal = add(actions, "Poista paketti…", #selector(removePackage(_:)))
                let request = RemovalRequest(name: p.name, cask: p.cask, versions: p.versions)
                removal.representedObject = try? JSONEncoder().encode(request)
                removal.isEnabled = !p.pinned && !p.versions.isEmpty && !busy && !runningUpgrade && Date() >= launchPendingUntil
                if p.pinned { removal.toolTip = "Lukittua pakettia ei poisteta tämän sovelluksen kautta." }
            }
        }
        if blocked { add(menu, "Pienetkin päivitykset odottavat yllä korostettujen päivitysten vuoksi.") }
        let ignored = packages.filter { rules.reason(for: $0) != nil }
        if !ignored.isEmpty {
            add(menu, "\(ignored.count) päivitystä ohitettu")
            if ignored.contains(where: { !$0.cask && !$0.pinned }) {
                add(menu, "Ohitettu formula estää ajon riippuvuuksien suojaamiseksi.")
            }
        }
        menu.addItem(.separator())
        let show = add(menu, "Näytä ohitetut", #selector(toggleIgnored))
        show.state = defaults.bool(forKey: "showIgnored") ? .on : .off
        let restore = add(menu, "Palauta ohituksia")
        let restoreMenu = NSMenu()
        restoreMenu.autoenablesItems = false
        for id in Set(rules.versions.keys).union(rules.packages).sorted() {
            let label = rules.packages.contains(id) ? "\(id) · kaikki versiot" : "\(id) · \(rules.versions[id] ?? "")"
            add(restoreMenu, label, #selector(restoreIgnore(_:))).representedObject = id
        }
        restore.submenu = restoreMenu
        restore.isEnabled = !restoreMenu.items.isEmpty
        add(menu, "Historia…", #selector(showHistory))
        menu.addItem(.separator())
        add(menu, "Tarkista nyt", #selector(checkNow))
        add(menu, "Päivitä pienet Terminalissa", #selector(small))
        add(menu, "Päivitä kaikki…", #selector(all))
        add(menu, defaults.bool(forKey: "paused") ? "Jatka automaattisia päivityksiä" : "Keskeytä automaattiset päivitykset", #selector(pause))
        add(menu, "Lopeta", #selector(quit))
        item.menu = menu
        let count = packages.filter { rules.reason(for: $0) == nil }.count
        item.button?.title = count == 0 ? "" : " \(count)"
        let working = busy || runningUpgrade || Date() < launchPendingUntil
        let error = rulesError ?? checkError ?? upgradeError
        // Let the menu bar choose the same adaptive monochrome appearance as
        // the surrounding system icons, including over a tinted wallpaper.
        item.button?.contentTintColor = nil
        item.button?.toolTip = working ? "Työ käynnissä" : (error ?? (!hasSnapshot ? "Tarkistusta odotetaan" : (count == 0 ? "Ei seurattavia päivityksiä" : "\(count) päivitystä saatavilla")))
    }
    func changeRules(_ change: (inout IgnoreRules) -> Void) {
        do {
            // A running brew command may already be upgrading dependencies.
            let fd = open(support.appendingPathComponent("upgrade.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { throw Failure(message: "Ohitusten lukitus epäonnistui.") }
            defer { close(fd) }
            guard Date() >= launchPendingUntil, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                throw Failure(message: "Odota päivitysajon päättymistä ennen ohitusten muuttamista.")
            }
            var latest = try IgnoreRules.load()
            change(&latest)
            try latest.save()
            rebuild()
        } catch { showError(error.localizedDescription) }
    }
    func showError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "BrewUpdater"
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    @objc func ignorePackage(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        changeRules { $0.packages.insert(id); $0.versions.removeValue(forKey: id) }
    }
    @objc func ignoreVersion(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], values.count == 2 else { return }
        changeRules { $0.versions[values[0]] = values[1] }
    }
    @objc func restoreIgnore(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        changeRules { $0.packages.remove(id); $0.versions.removeValue(forKey: id) }
    }
    @objc func toggleIgnored() {
        defaults.set(!defaults.bool(forKey: "showIgnored"), forKey: "showIgnored")
        rebuild()
    }
    @objc func showHistory() {
        if historyWindow == nil { historyWindow = HistoryWindow() }
        historyWindow?.refresh()
        historyWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func checkNow() { check() }
    @objc func describePackage(_ sender: NSMenuItem) {
        guard let prompt = sender.representedObject as? String else { return }
        if openPrompt(prompt) { return }
        promptEditor(prompt, openingFailed: true)
    }
    func openPrompt(_ prompt: String) -> Bool {
        var components = URLComponents()
        components.scheme = "codex"
        components.host = "new"
        components.queryItems = [URLQueryItem(name: "prompt", value: prompt)]
        guard let url = components.url else { return false }
        return NSWorkspace.shared.open(url)
    }
    @objc func editPrompt(_ sender: NSMenuItem) {
        guard let prompt = sender.representedObject as? String else { return }
        promptEditor(prompt)
    }
    func promptEditor(_ prompt: String, openingFailed: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "ChatGPT-kehote"
        alert.informativeText = openingFailed ? "Avaaminen epäonnistui. Muokkaa tai kopioi kysymys ja liitä se ChatGPT:hen." : "Muokkaa kysymystä ja avaa se tai kopioi leikepöydälle."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isRichText = false
        text.font = .systemFont(ofSize: 13)
        text.textColor = .textColor
        text.backgroundColor = .textBackgroundColor
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.string = prompt
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Kopioi")
        alert.addButton(withTitle: "Avaa ChatGPT:ssä")
        alert.addButton(withTitle: "Sulje")
        NSApp.activate(ignoringOtherApps: true)
        while true {
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text.string, forType: .string)
                return
            }
            if response != .alertSecondButtonReturn { return }
            if openPrompt(text.string) { return }
            alert.informativeText = "Avaaminen epäonnistui. Voit kopioida muokatun kysymyksen ja liittää sen ChatGPT:hen."
        }
    }
    func check(allowAutomatic: Bool = true) {
        guard !busy, !upgradeIsRunning(), Date() >= launchPendingUntil else { return }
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
                    self.hasSnapshot = true
                    self.checkError = nil
                    let now = Date()
                    self.defaults.set(now, forKey: "lastCheck")
                    self.defaults.set(now, forKey: "lastSuccessfulCheck")
                    self.defaults.set(now.addingTimeInterval(self.checkInterval), forKey: "nextCheck")
                    self.packages = list
                    self.status = list.isEmpty ? "Kaikki ajan tasalla" : "\(list.count) päivitystä saatavilla (sisältää ohitetut)"
                    self.rebuild()
                    let blocked = list.contains { $0.blocksAutomaticUpgrades || (!$0.cask && !$0.pinned && self.rules.reason(for: $0) != nil) }
                    if allowAutomatic, self.rulesError == nil, !self.defaults.bool(forKey: "paused"), !blocked,
                       list.contains(where: { $0.small && self.rules.reason(for: $0) == nil }) {
                        self.launch("--small", automatic: true)
                    }
                case .failure(let error):
                    // Retry without replacing the last successful check's timestamp.
                    self.defaults.set(Date().addingTimeInterval(self.retryInterval), forKey: "nextCheck")
                    self.status = error.localizedDescription
                    self.checkError = error.localizedDescription
                }
                self.rebuild()
            }
        }
    }
    func launch(_ mode: String, automatic: Bool = false, arguments: [String] = []) {
        guard !busy, !upgradeIsRunning(), Date() >= launchPendingUntil else { return }
        guard rulesError == nil else { showError(rulesError!); return }
        launchPendingUntil = Date().addingTimeInterval(30)
        rebuild()
        let command = ([Bundle.main.executablePath!, mode] + arguments + (automatic ? ["--automatic"] : [])).map(quote).joined(separator: " ")
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell")?.executeAndReturnError(&error)
        if let error = error {
            launchPendingUntil = .distantPast
            upgradeError = "Terminalin avaus epäonnistui: \(error)"
            status = upgradeError!
            rebuild()
        }
    }
    @objc func small() { launch("--small") }
    @objc func updatePackage(_ sender: NSMenuItem) {
        guard let data = sender.representedObject as? Data,
              let request = try? JSONDecoder().decode(SingleUpgradeRequest.self, from: data) else { return }
        guard !busy, !upgradeIsRunning(), Date() >= launchPendingUntil else {
            showError("Odota nykyisen työn valmistumista ennen päivitystä.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Päivitetäänkö \(request.package.name)?"
        alert.informativeText = "Tunniste: \(request.package.id)\nAsennettu: \(request.package.versions.joined(separator: ", "))\nTavoite: \(request.target)\n\nPäivitys ajetaan Terminalissa vain tälle nimetylle paketille. Homebrew voi samalla päivittää tai asentaa sen riippuvuuksia ja päivittää riippuvaisia paketteja. Ohitusten suojausta ei ohiteta."
        alert.addButton(withTitle: "Peruuta")
        alert.addButton(withTitle: "Päivitä paketti")
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            launch("--one", arguments: [data.base64EncodedString()])
        }
    }
    @objc func removePackage(_ sender: NSMenuItem) {
        guard let data = sender.representedObject as? Data,
              let request = try? JSONDecoder().decode(RemovalRequest.self, from: data) else { return }
        guard !busy, !upgradeIsRunning(), Date() >= launchPendingUntil else {
            showError("Odota nykyisen työn valmistumista ennen poistoa.")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Poistetaanko \(request.name)?"
        alert.informativeText = "Tyyppi: \(request.cask ? "cask-sovellus" : "formula")\nAsennetut versiot: \(request.versions.joined(separator: ", "))\nTunniste: \(request.id)\n\nHomebrewn normaali poisto ajetaan Terminalissa. Poisto voi vaikuttaa sovellusta tai pakettia käyttäviin toimintoihin. Pakettia tarvitsevien riippuvuuksien suojausta ei ohiteta."
        alert.addButton(withTitle: "Peruuta")
        alert.addButton(withTitle: "Poista paketti")
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            launch("--remove", arguments: [data.base64EncodedString()])
        }
    }
    @objc func all() {
        let alert = NSAlert()
        alert.messageText = "Päivitetäänkö seurattavat Homebrew-paketit?"
        alert.informativeText = "Myös suuret versiomuutokset ja sovelluspaketit päivitetään Terminalissa. Ohitetut ja lukitut paketit jätetään pois. Ohitettu formula, tai cask-ajossa ohitettu cask, voi estää koko ajon riippuvuuksien suojaamiseksi."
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
