import Cocoa
import Darwin

struct IgnoreRules: Codable {
    var packages: Set<String> = []
    var versions: [String: String] = [:]
    static var url: URL { support.appendingPathComponent("ignored.json") }
    static func load() throws -> IgnoreRules {
        guard FileManager.default.fileExists(atPath: url.path) else { return IgnoreRules() }
        return try JSONDecoder().decode(IgnoreRules.self, from: Data(contentsOf: url))
    }
    func save() throws { try JSONEncoder().encode(self).write(to: Self.url, options: .atomic) }
    func reason(for package: Package) -> String? {
        if packages.contains(package.id) { return "paketti ohitettu" }
        if versions[package.id] == package.next { return "versio ohitettu" }
        return nil
    }
}

struct HistoryEntry: Codable {
    let time: Date
    let package: String
    let from: [String]
    let target: String
    let automatic: Bool
    let succeeded: Bool
    let detail: String
    // Optional so history written before removal support remains readable.
    var action: String? = nil
    var actionLabel: String { action ?? "Päivitys" }
    static var url: URL { support.appendingPathComponent("history.jsonl") }
    func append() throws {
        let fd = open(support.appendingPathComponent("history.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw Failure(message: "Historian lukitus epäonnistui.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw Failure(message: "Historian lukitus epäonnistui.") }
        if !FileManager.default.fileExists(atPath: Self.url.path) {
            guard FileManager.default.createFile(atPath: Self.url.path, contents: nil) else {
                throw Failure(message: "Historiatiedoston luominen epäonnistui.")
            }
        }
        let file = try FileHandle(forWritingTo: Self.url)
        defer { try? file.close() }
        try file.seekToEnd()
        var data = try JSONEncoder().encode(self)
        data.append(0x0a)
        try file.write(contentsOf: data)
    }
    static func read() throws -> ([HistoryEntry], Int) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], 0) }
        let fd = open(support.appendingPathComponent("history.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw Failure(message: "Historian lukitus epäonnistui.") }
        defer { close(fd) }
        guard flock(fd, LOCK_SH) == 0 else { throw Failure(message: "Historian lukitus epäonnistui.") }
        let text = try String(contentsOf: url, encoding: .utf8)
        var entries: [HistoryEntry] = []
        var skipped = 0
        for line in text.split(separator: "\n") {
            if let entry = try? JSONDecoder().decode(HistoryEntry.self, from: Data(line.utf8)) {
                entries.append(entry)
            } else { skipped += 1 }
        }
        return (entries.sorted { $0.time > $1.time }, skipped)
    }
}

struct UpgradeResult: Codable {
    let time: Date
    let error: String?
    static var url: URL { support.appendingPathComponent("upgrade-result.json") }
}

func upgradeIsRunning() -> Bool {
    let fd = open(support.appendingPathComponent("upgrade.lock").path, O_RDWR)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    if flock(fd, LOCK_EX | LOCK_NB) == 0 { return false }
    return errno == EWOULDBLOCK || errno == EAGAIN
}

final class HistoryWindow: NSWindowController, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let body = NSTextView()
    private var entries: [HistoryEntry] = []
    private var skipped = 0
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "BrewUpdater – tapahtumahistoria"
        window.minSize = NSSize(width: 580, height: 320)
        window.center()
        let content = window.contentView!
        search.placeholderString = "Hae pakettia, tulosta tai virhettä"
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(search)
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        body.isEditable = false
        body.isRichText = false
        body.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        body.textColor = .textColor
        body.backgroundColor = .textBackgroundColor
        body.autoresizingMask = [.width]
        body.textContainer?.widthTracksTextView = true
        scroll.documentView = body
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refresh() {
        do { (entries, skipped) = try HistoryEntry.read(); render() }
        catch { body.string = "Historian luku epäonnistui: \(error.localizedDescription)" }
    }
    func controlTextDidChange(_ obj: Notification) { render() }
    private func render() {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = entries.filter { query.isEmpty || "\($0.package) \($0.actionLabel) \($0.succeeded ? "onnistui" : "epäonnistui") \($0.detail)".localizedCaseInsensitiveContains(query) }
        let header = "\(rows.count) / \(entries.count) tapahtumaa\(skipped > 0 ? " · \(skipped) vioittunutta riviä ohitettu" : "")\nTavoite on pyydetty versio. Onnistuminen perustuu Homebrewn paluukoodiin.\n\n"
        body.string = header + (rows.isEmpty ? "Ei tapahtumia." : rows.map {
            "\(formatter.string(from: $0.time)) · \($0.actionLabel) · \($0.succeeded ? "Onnistui" : "Epäonnistui") · \($0.automatic ? "Automaattinen" : "Käsin käynnistetty")\n\($0.package)  \($0.from.joined(separator: ", ")) → \($0.actionLabel == "Poisto" ? "poisto" : $0.target)\n\($0.detail)"
        }.joined(separator: "\n\n"))
    }
}

struct RemovalRequest: Codable {
    let name: String
    let cask: Bool
    let versions: [String]
    var id: String { "\(cask ? "cask" : "formula"):\(name)" }
    func installedVersions() throws -> [String] {
        guard name.range(of: #"^[A-Za-z0-9][A-Za-z0-9@+_./-]*$"#, options: .regularExpression) != nil,
              !name.split(separator: "/").contains("..") else {
            throw Failure(message: "Virheellinen pakettitunniste.")
        }
        let data = try run(["info", "--json=v2", cask ? "--cask" : "--formula", name], capture: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root[cask ? "casks" : "formulae"] as? [[String: Any]], rows.count == 1,
              let row = rows.first else { throw Failure(message: "Paketin asennustietoja ei voitu varmistaa.") }
        let identifiers = (cask ? ["token", "full_token"] : ["name", "full_name"]).compactMap { row[$0] as? String }
        guard identifiers.contains(name) else {
            throw Failure(message: "Paketin tunniste muuttui. Tarkista lista ja vahvista poisto uudelleen.")
        }
        guard row["pinned"] as? Bool != true else {
            throw Failure(message: "Lukittua pakettia ei poisteta tämän sovelluksen kautta.")
        }
        if cask {
            if let values = row["installed"] as? [String] { return values }
            if let value = row["installed"] as? String { return value.isEmpty ? [] : [value] }
            if row["installed"] is NSNull { return [] }
        } else if let values = row["installed"] as? [[String: Any]] {
            let versions = values.compactMap { $0["version"] as? String }
            guard versions.count == values.count else { throw Failure(message: "Asennettujen versioiden tiedot ovat puutteelliset.") }
            return versions
        }
        throw Failure(message: "Paketin asennustietojen muoto on tuntematon.")
    }
}

struct SingleUpgradeRequest: Codable {
    let package: RemovalRequest
    let target: String
}
