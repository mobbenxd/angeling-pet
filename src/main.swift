// Angeling — a floating desktop pet that reports Claude Code task status (Codex-pet style).
// Reads per-session JSON written by ~/.claude/angeling-pet/hook.sh.
//
// Interaction (modelled on the Codex pet overlay):
//   click pet          hop + jump to the latest session
//   ⌄ / ⌃ on bubble    collapse to the two rows that matter most / show every session
//   click a row        jump to that session (Claude desktop / Terminal / iTerm / VS Code …)
//   right-click row    dismiss that row until the session does something new
//   drag pet           move (runs left/right while dragging)
//   right-click pet    menu: hide activity, hide Angeling, …
//   menu bar icon      always there; shows/hides Angeling, lists sessions
//   ⌥⌘A                show / hide Angeling
//   LINE row           unread count (Dock badge); click opens LINE
//   Discord row        unread DMs + @mentions (Dock badge count); click opens Discord
//   ⌥⌘R                set a reminder (also added to Calendar); Angeling chimes at the time
//   update row         a newer GitHub release exists; click to install it
//   quiet mode         no sounds and no bubble during a call, a Calendar meeting or screen mirroring (off until turned on)
//   limit row / label  Claude's, Codex's and AGY's weekly and 5-hour usage: the bubble's top rows, labels under the pet, or both
import AppKit
import Carbon.HIToolbox
import CoreAudio
import EventKit
import SwiftUI

let home = FileManager.default.homeDirectoryForCurrentUser
let baseDir = home.appendingPathComponent(".claude/angeling-pet")
// Debug: ANGELING_STATE_DIR points snapshots at fake session files instead of the real ones.
let stateDir = ProcessInfo.processInfo.environment["ANGELING_STATE_DIR"].map { URL(fileURLWithPath: $0) }
    ?? baseDir.appendingPathComponent("state")

// MARK: - Character sizing
// Values are independent per character; existing characters retain their original size.
enum CharacterSizing {
    static func clamp(_ value: Double) -> Double { value.isFinite ? min(2.5, max(1, value)) : 1 }
    static func defaultValue(_ id: String) -> Double { id == "chawee-majing" ? 1.5 : 1 }
    static func value(_ id: String, defaults: UserDefaults = .standard) -> Double {
        guard let saved = defaults.object(forKey: "characterScale." + id) as? Double else { return defaultValue(id) }
        return clamp(saved)
    }
    static func set(_ value: Double, for id: String, defaults: UserDefaults = .standard) {
        defaults.set(clamp(value), forKey: "characterScale." + id)
    }
    static func reset(_ id: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: "characterScale." + id)
    }
}

// MARK: - Sprite sheet (Codex pet format v2: 8 cols x 11 rows, 192x208 cells)

struct Anim {
    let row: Int
    let durations: [Double] // ms per frame
    let loops: Bool
}

func strip(_ row: Int, _ count: Int, _ dur: Double, _ last: Double, loops: Bool = true) -> Anim {
    Anim(row: row, durations: Array(repeating: dur, count: count - 1) + [last], loops: loops)
}

/// A character's artwork: frames on rows of 192x208 cells, plus which row and timing each animation uses.
protocol Sprite: AnyObject {
    var anims: [String: Anim] { get }
    func frame(row: Int, col: Int) -> NSImage?
}

let cellSize = NSSize(width: 192, height: 208)

let codexAnims: [String: Anim] = [
    "idle": Anim(row: 0, durations: [1400, 110, 110, 140, 140, 320, 900], loops: true),
    "running-right": strip(1, 8, 120, 220),
    "running-left": strip(2, 8, 120, 220),
    "waving": strip(3, 4, 140, 280),
    "jumping": strip(4, 5, 140, 280, loops: false),
    "failed": strip(5, 8, 140, 240),
    "waiting": strip(6, 6, 150, 260),
    "running": strip(7, 6, 120, 220),
    "review": strip(8, 6, 150, 280),
]

final class SpriteSheet: Sprite {
    private var cache: [String: NSImage] = [:]
    let image: CGImage
    let anims: [String: Anim]

    init?(url: URL, anims: [String: Anim] = codexAnims) {
        guard let img = NSImage(contentsOf: url),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        image = cg
        self.anims = anims
    }

    func frame(row: Int, col: Int) -> NSImage? {
        let key = "\(row)-\(col)"
        if let c = cache[key] { return c }
        let rect = CGRect(x: CGFloat(col) * cellSize.width, y: CGFloat(row) * cellSize.height, width: cellSize.width, height: cellSize.height)
        guard let cg = image.cropping(to: rect) else { return nil }
        let img = NSImage(cgImage: cg, size: cellSize)
        cache[key] = img
        return img
    }
}

/// Extra Codex v2 pets in ~/.claude/angeling-pet/pets/<id>/ (pet.json + sheet), made by scripts/import-pet.swift.
struct CodexPet: Decodable {
    let id: String
    let displayName: String
    let spritesheetPath: String?
    /// Optional, Angeling only: more or fewer frames for an animation, e.g. {"idle": {"frames": 16, "ms": 90}}.
    /// The frames sit left to right on that animation's usual row, so a sheet can be up to 16 cells wide.
    let animations: [String: PetAnim]?
    var sheetURL: URL { petsDir.appendingPathComponent(id).appendingPathComponent(spritesheetPath ?? "spritesheet.webp") }

    struct PetAnim: Decodable {
        let frames: Int
        let ms: Double
    }

    /// The Codex timings with this pet's overrides applied.
    var anims: [String: Anim] {
        var out = codexAnims
        for (name, o) in animations ?? [:] {
            guard let base = codexAnims[name], (1...16).contains(o.frames), o.ms > 0 else { continue }
            out[name] = Anim(row: base.row, durations: Array(repeating: o.ms, count: o.frames), loops: base.loops)
        }
        return out
    }
}

let petsDir = baseDir.appendingPathComponent("pets")
let codexPets: [CodexPet] = {
    let fm = FileManager.default
    guard let dirs = try? fm.contentsOfDirectory(at: petsDir, includingPropertiesForKeys: nil) else { return [] }
    return dirs.compactMap { dir -> CodexPet? in
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("pet.json")),
              let p = try? JSONDecoder().decode(CodexPet.self, from: data),
              p.id == dir.lastPathComponent, p.id != "angeling", fm.fileExists(atPath: p.sheetURL.path) else { return nil }
        return p
    }.sorted { $0.displayName < $1.displayName }
}()

// MARK: - Bomber characters (assets/characters, made by scripts/import-characters.py)

/// One frame: a rect on one of the character's sheets. Stored as [file, x, y, w, h].
struct BomberFrame: Decodable {
    let file: String
    let rect: CGRect
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        file = try c.decode(String.self)
        rect = CGRect(x: try c.decode(Double.self), y: try c.decode(Double.self),
                      width: try c.decode(Double.self), height: try c.decode(Double.self))
    }
}

/// Rows: walk down, walk left, walk right, walk up, place, hurt; 4 frames each.
struct BomberCharacter: Decodable {
    let id: String
    let name: String
    let rows: [[BomberFrame]]
    let flip: [Int]   // rows drawn mirrored
}

let charactersDir = baseDir.appendingPathComponent("characters")
let bomberCharacters: [BomberCharacter] = {
    guard let data = try? Data(contentsOf: charactersDir.appendingPathComponent("characters.json")),
          let all = try? JSONDecoder().decode([BomberCharacter].self, from: data) else { return [] }
    let fm = FileManager.default
    return all.filter { c in c.rows.count == 6 && c.rows.allSatisfy { $0.count == 4 }
        && c.rows.joined().allSatisfy { fm.fileExists(atPath: charactersDir.appendingPathComponent($0.file).path) } }
}()

let bomberAnims: [String: Anim] = [
    "idle": Anim(row: 0, durations: [1600, 180, 180, 180], loops: true),
    "running-right": strip(2, 4, 130, 130),
    "running-left": strip(1, 4, 130, 130),
    "waving": strip(4, 4, 150, 220),
    "jumping": strip(4, 4, 130, 200, loops: false),
    "failed": strip(5, 4, 140, 220),
    "waiting": strip(4, 4, 180, 400),
    "running": strip(0, 4, 140, 140),
    "review": strip(0, 4, 220, 220),
]

/// Draws a Bomber character's frames into Angeling-sized cells, so the rest of the app treats it
/// like a Codex sheet. Sheets differ in resolution, so each sheet gets one scale that fits its
/// largest frame; the figure stands on the cell's bottom edge.
final class BomberSprite: Sprite {
    let character: BomberCharacter
    private var sheets: [String: CGImage] = [:]
    private var scales: [String: CGFloat] = [:]
    private var cache: [String: NSImage] = [:]
    var anims: [String: Anim] { bomberAnims }

    init?(_ character: BomberCharacter) {
        self.character = character
        let box = NSSize(width: 184, height: 196)
        for f in character.rows.joined() where sheets[f.file] == nil {
            guard let img = NSImage(contentsOf: charactersDir.appendingPathComponent(f.file)),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            sheets[f.file] = cg
            let same = character.rows.joined().filter { $0.file == f.file }
            scales[f.file] = min(box.width / same.map(\.rect.width).max()!, box.height / same.map(\.rect.height).max()!)
        }
    }

    func frame(row: Int, col: Int) -> NSImage? {
        let key = "\(row)-\(col)"
        if let c = cache[key] { return c }
        guard character.rows.indices.contains(row), character.rows[row].indices.contains(col) else { return nil }
        let f = character.rows[row][col]
        guard let cg = sheets[f.file]?.cropping(to: f.rect), let scale = scales[f.file] else { return nil }
        let size = NSSize(width: f.rect.width * scale, height: f.rect.height * scale)
        let img = NSImage(size: cellSize)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        if character.flip.contains(row) {
            let t = NSAffineTransform()
            t.translateX(by: cellSize.width, yBy: 0)
            t.scaleX(by: -1, yBy: 1)
            t.concat()
        }
        // Hurt frames blink, as in the game.
        NSImage(cgImage: cg, size: size).draw(in: NSRect(x: (cellSize.width - size.width) / 2, y: 4, width: size.width, height: size.height),
                                              from: .zero, operation: .sourceOver, fraction: row == 5 && col % 2 == 1 ? 0.35 : 1)
        img.unlockFocus()
        cache[key] = img
        return img
    }
}

// MARK: - Session state

struct PlanItem: Decodable { let c: String; let s: String }

struct SessionState: Decodable {
    let session: String?
    let cwd: String?
    let project: String?
    let task: String?
    let state: String?
    let text: String?
    let updated: Double?
    let plan: [PlanItem]?
    // Where the session lives, for click-to-open.
    let host: String?   // Claude desktop session id (local_…)
    let app: String?    // bundle id of the hosting app
    let term: String?
    let tty: String?
    let iterm: String?
    let herdr: String?      // herdr pane id (w4S:p1) when the session runs inside herdr
    let herdrBin: String?
    let herdrSock: String?
    let hcTerm: String?     // herdr-core terminal (t9) when the session runs in the Herdr desktop app
    let kittyWin: String?    // KITTY_WINDOW_ID when the session runs straight in kitty
    let kittyListen: String? // KITTY_LISTEN_ON (set only when kitty.conf has listen_on)
    let root: String?        // CLAUDE_PROJECT_DIR: where the session started, unlike cwd it never moves
    let transcript: String?  // Claude's session log, the only trace of a cancelled prompt
}

func loadSessions() -> [SessionState] {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil) else { return [] }
    let now = Date().timeIntervalSince1970
    var out: [SessionState] = []
    for f in files where f.pathExtension == "json" {
        guard let data = try? Data(contentsOf: f),
              let s = try? JSONDecoder().decode(SessionState.self, from: data) else { continue }
        // Forget sessions that went silent for 6 hours (crashed / closed without SessionEnd).
        if now - (s.updated ?? 0) > 6 * 3600 { try? fm.removeItem(at: f); continue }
        out.append(s)
    }
    return out
}

/// Esc on a permission prompt fires no hook and only adds this line to the transcript. A later
/// assistant line means a new turn, so an old marker can't hide a real prompt.
/// ponytail: matches Claude Code's own text; if that changes, the row just stays red until the next prompt.
func promptCancelled(_ s: SessionState) -> Bool {
    guard let path = s.transcript, let f = FileHandle(forReadingAtPath: path),
          let mod = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
          mod.timeIntervalSince1970 > s.updated ?? 0, let end = try? f.seekToEnd() else { return false }
    try? f.seek(toOffset: end > 8192 ? end - 8192 : 0)
    let tail = String(decoding: (try? f.readToEnd()) ?? Data(), as: UTF8.self)
    guard let mark = tail.range(of: "[Request interrupted by user for tool use]", options: .backwards) else { return false }
    return !tail[mark.upperBound...].contains("\"type\":\"assistant\"")
}

/// What a session means right now, after aging out transient states.
func effective(_ s: SessionState, now: Double) -> String {
    if s.state == "waiting" && promptCancelled(s) { return "idle" }
    let age = now - (s.updated ?? 0)
    switch s.state ?? "idle" {
    case "running", "review": return age > 600 ? "idle" : s.state!
    case "failed": return age > 20 ? "running" : "failed"
    case "done": return age > 1800 ? "idle" : "done"
    // Hold the alert briefly: someone already on that session answers first. Which window is in
    // front needs Accessibility, and these sessions often share one app.
    case "waiting": return age > 5 ? "waiting" : "running"
    default: return "idle"
    }
}

func priority(_ st: String) -> Int {
    switch st {
    case "waiting": return 5
    case "failed": return 4
    case "running", "review": return 3
    case "done": return 2
    default: return 1
    }
}

let alarmOrange = NSColor(calibratedRed: 0.93, green: 0.48, blue: 0.08, alpha: 1)
let alertRed = NSColor(calibratedRed: 0.86, green: 0.15, blue: 0.2, alpha: 1)
let discordBlurple = NSColor(calibratedRed: 0.35, green: 0.4, blue: 0.95, alpha: 1)
let lineGreen = NSColor(calibratedRed: 0.02, green: 0.66, blue: 0.3, alpha: 1)

// MARK: - Permission prompts (answered from the pet)
//   hooks/angeling-permit.sh writes permits/<id>.json and waits for permits/<id>.answer.
//   Claude Code's own prompt shows at the same time; whichever is answered first wins, and
//   answering in the terminal stops the hook, which deletes its request.

// Debug: ANGELING_PERMIT_DIR points snapshots at fake requests (pid 0 skips the liveness check).
let permitDir = ProcessInfo.processInfo.environment["ANGELING_PERMIT_DIR"].map { URL(fileURLWithPath: $0) }
    ?? baseDir.appendingPathComponent("permits")

struct PermitRequest: Decodable {
    let id: String
    let pid: Int32
    let created: Double
    let session: String?
    let project: String?
    let tool: String?
    let title: String?
    let detail: String?
    let note: String?
    let canAlways: Bool?
    let questions: [PermitQuestion]?   // AskUserQuestion
    let path: String?                  // file an edit touches
    let old: String?                   // text the edit replaces (nil for Write: read the file)
    let new: String?                   // text the edit puts in
}

struct PermitQuestion: Decodable {
    struct Option: Decodable { let label: String; let description: String? }
    let question: String
    let header: String?
    let multiSelect: Bool?
    let options: [Option]
}

/// Pending requests, oldest first. Requests whose hook is gone (killed without its trap) are deleted.
func loadPermits() -> [PermitRequest] {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: permitDir, includingPropertiesForKeys: nil) else { return [] }
    let now = Date().timeIntervalSince1970
    var out: [PermitRequest] = []
    for f in files where f.pathExtension == "json" {
        guard let data = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(PermitRequest.self, from: data) else { continue }
        let dead = p.pid > 0 && kill(p.pid, 0) != 0 && errno == ESRCH
        // The hook's timeout is 10 minutes; anything older lost its hook.
        if dead || now - p.created > 900 {
            try? fm.removeItem(at: f)
            try? fm.removeItem(at: permitDir.appendingPathComponent("\(p.id).answer"))
            continue
        }
        out.append(p)
    }
    return out.sorted { $0.created < $1.created }
}

/// `answer` is allow, always or deny.
func answerPermit(_ p: PermitRequest, _ answer: String) {
    try? answer.write(to: permitDir.appendingPathComponent("\(p.id).answer"), atomically: true, encoding: .utf8)
}

/// AskUserQuestion: question text -> chosen label(s), several joined with ", " as Claude Code does.
func answerQuestions(_ p: PermitRequest, _ answers: [String: String]) {
    guard let data = try? JSONSerialization.data(withJSONObject: answers) else { return }
    try? data.write(to: permitDir.appendingPathComponent("\(p.id).answer"), options: .atomic)
}

/// What an edit changes, line by line: "+" added, "-" removed, "⋯" skipped unchanged lines.
struct EditDiff {
    var added = 0, removed = 0
    var lines: [(mark: Character, text: String)] = []

    init?(_ p: PermitRequest) {
        guard let new = p.new else { return nil }
        var old = p.old ?? ""
        if p.old == nil, let path = p.path, let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int,
           size < 512 * 1024, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            old = text   // Write over an existing file
        }
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        var gone = Set<Int>(), put = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case let .remove(offset, _, _): gone.insert(offset)
            case let .insert(offset, _, _): put.insert(offset)
            }
        }
        removed = gone.count
        added = put.count
        var i = 0, j = 0, skipped = false
        while i < a.count || j < b.count {
            if i < a.count && gone.contains(i) { lines.append(("-", a[i])); i += 1; skipped = false }
            else if j < b.count && put.contains(j) { lines.append(("+", b[j])); j += 1; skipped = false }
            else {
                if !skipped && !lines.isEmpty { lines.append(("⋯", "")) }
                skipped = true
                i += 1; j += 1
            }
        }
        if lines.last?.mark == "⋯" { lines.removeLast() }
    }
}

/// The hook waits only while this file exists, so turning the buttons off costs Claude Code nothing.
func syncPermitFlag(_ on: Bool) {
    let f = permitDir.appendingPathComponent("enabled")
    if on {
        try? FileManager.default.createDirectory(at: permitDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: f.path) { FileManager.default.createFile(atPath: f.path, contents: nil) }
    } else {
        try? FileManager.default.removeItem(at: f)
    }
}

/// While this file exists the hook leaves AskUserQuestion to Claude Code and does not wait.
func syncQuestionFlag(_ on: Bool) {
    let f = permitDir.appendingPathComponent("no-questions")
    if on {
        try? FileManager.default.removeItem(at: f)
    } else {
        try? FileManager.default.createDirectory(at: permitDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: f.path) { FileManager.default.createFile(atPath: f.path, contents: nil) }
    }
}

// MARK: - Session chat (a message typed on the pet)
//   hooks/angeling-inbox.sh waits inside each session (an asyncRewake hook) for
//   inbox/<session>.<ms>.msg and hands the text to Claude, waking the session if it was idle.
//   Nothing is typed into another app's window, so this needs no Accessibility permission.

// Debug: ANGELING_INBOX_DIR points at another inbox, as ANGELING_STATE_DIR does for the sessions.
let inboxDir = ProcessInfo.processInfo.environment["ANGELING_INBOX_DIR"].map { URL(fileURLWithPath: $0) }
    ?? baseDir.appendingPathComponent("inbox")

enum SessionChat {
    /// A message nobody picked up within this long is dropped (the hook does the same).
    static let expiry: Double = 600

    /// Sessions whose hook said they take messages, and those with a message still waiting.
    /// Old messages and the files of sessions that are gone are cleared on the way.
    static func scan(known: Set<String>) -> (capable: Set<String>, queued: Set<String>) {
        let fm = FileManager.default
        var capable = Set<String>(), queued = Set<String>()
        let now = Date().timeIntervalSince1970
        for f in (try? fm.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil)) ?? [] {
            let parts = f.lastPathComponent.split(separator: ".").map(String.init)
            guard parts.count >= 2, let id = parts.first else { continue }
            switch parts.last {
            case "on":
                // A session that ended without its hook hearing of it: no row, nobody on the pipe.
                if known.contains(id) || listening(id) { capable.insert(id) }
                else { for ext in ["on", "pid", "fifo"] { try? fm.removeItem(at: inboxDir.appendingPathComponent("\(id).\(ext)")) } }
            case "msg":
                if parts.count == 3, let ms = Double(parts[1]), now - ms / 1000 < expiry { queued.insert(id) }
                else { try? fm.removeItem(at: f) }
            default: break
            }
        }
        return (capable, queued)
    }

    /// The hook holds inbox/<session>.fifo open while it waits, so a write end opens only then.
    private static func pipe(_ id: String) -> Int32? {
        let fd = open(inboxDir.appendingPathComponent("\(id).fifo").path, O_WRONLY | O_NONBLOCK)
        return fd >= 0 ? fd : nil
    }
    static func listening(_ id: String) -> Bool {
        guard let fd = pipe(id) else { return false }
        close(fd)
        return true
    }

    /// Leaves the message for the session's hook and pokes it. With no hook waiting right now
    /// (it has just delivered one), the message waits for the next, which starts when Claude stops.
    @discardableResult
    static func send(_ text: String, to id: String) -> Bool {
        let f = inboxDir.appendingPathComponent("\(id).\(Int(Date().timeIntervalSince1970 * 1000)).msg")
        guard (try? Data(text.utf8).write(to: f, options: .atomic)) != nil else { return false }
        if let fd = pipe(id) { _ = write(fd, "\n", 1); close(fd) }
        return true
    }

    static func cancel(_ id: String) {
        for f in (try? FileManager.default.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil)) ?? []
        where f.pathExtension == "msg" && f.lastPathComponent.hasPrefix(id + ".") {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// The hooks wait only while this file exists, so turning the feature off leaves nothing running.
    static func syncFlag(_ on: Bool) {
        let f = inboxDir.appendingPathComponent("enabled")
        if on {
            try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !FileManager.default.fileExists(atPath: f.path) { FileManager.default.createFile(atPath: f.path, contents: nil) }
        } else {
            try? FileManager.default.removeItem(at: f)
        }
    }
}

// MARK: - Themes
//   Classic is the original pink bubble. The minimal themes drop emoji and framed rows: a coloured
//   dot marks each row's state, the status sits on the right, and only rows that need you are tinted.
//   Ragnarok draws the bubble as a Ragnarok Online window: blue title bar, grey body, white list box,
//   flat rows with a light-blue highlight and a coloured bar on rows that need you.

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
}

struct Theme {
    let id: String
    let minimal: Bool
    let bubbleFill: NSColor, bubbleStroke: NSColor
    let text: NSColor, secondary: NSColor, project: NSColor, hover: NSColor
    let running: NSColor, done: NSColor, alert: NSColor, alarm: NSColor, gold: NSColor, line: NSColor, discord: NSColor
    var glassTint: NSColor? = nil   // set = the bubble is real Liquid Glass in this tint

    static let classic = Theme(
        id: "classic", minimal: false,
        bubbleFill: NSColor(calibratedRed: 1, green: 0.98, blue: 0.97, alpha: 0.97),
        bubbleStroke: NSColor(calibratedRed: 0.86, green: 0.55, blue: 0.6, alpha: 1),
        text: NSColor(calibratedWhite: 0.15, alpha: 1), secondary: NSColor(calibratedWhite: 0.45, alpha: 1),
        project: NSColor(calibratedRed: 0.72, green: 0.3, blue: 0.4, alpha: 1),
        hover: NSColor(calibratedRed: 1, green: 0.85, blue: 0.88, alpha: 0.7),
        running: NSColor(calibratedWhite: 0.45, alpha: 1), done: NSColor(calibratedRed: 0.2, green: 0.62, blue: 0.33, alpha: 1),
        alert: alertRed, alarm: alarmOrange, gold: NSColor(calibratedRed: 0.8, green: 0.55, blue: 0.05, alpha: 1),
        line: lineGreen, discord: discordBlurple)
    static let light = Theme(
        id: "light", minimal: true, bubbleFill: hex(0xffffff, 0.97), bubbleStroke: hex(0x000000, 0.1),
        text: hex(0x1d1d1f), secondary: hex(0x6e6e73), project: hex(0x1d1d1f), hover: hex(0x000000, 0.05),
        running: hex(0x0a72e0), done: hex(0x1f8a4c), alert: hex(0xd93036), alarm: hex(0xc8650a), gold: hex(0xa66a10),
        line: hex(0x06a84d), discord: hex(0x5865f2))
    static let dark = Theme(
        id: "dark", minimal: true, bubbleFill: hex(0x1c1c1e, 0.96), bubbleStroke: hex(0xffffff, 0.12),
        text: hex(0xf5f5f7), secondary: hex(0xa1a1a6), project: hex(0xf5f5f7), hover: hex(0xffffff, 0.07),
        running: hex(0x3b9eff), done: hex(0x3dd68c), alert: hex(0xff6369), alarm: hex(0xffa94d), gold: hex(0xf5c451),
        line: hex(0x3ddc84), discord: hex(0x8b93ff))
    static let tokyoNight = Theme(
        id: "tokyo", minimal: true, bubbleFill: hex(0x1a1b26, 0.97), bubbleStroke: hex(0x292e42),
        text: hex(0xc0caf5), secondary: hex(0xa9b1d6), project: hex(0xc0caf5), hover: hex(0x292e42),
        running: hex(0x7aa2f7), done: hex(0x9ece6a), alert: hex(0xf7768e), alarm: hex(0xff9e64), gold: hex(0xe0af68),
        line: hex(0x73daca), discord: hex(0xbb9af7))
    /// System colours, so the text follows macOS light / dark. bubbleFill is the pre-macOS 26 fallback
    /// and the hide button's fill; the tint is a faint Angeling pink.
    static let glass = Theme(
        id: "glass", minimal: true, bubbleFill: NSColor.windowBackgroundColor.withAlphaComponent(0.72), bubbleStroke: .separatorColor,
        text: .labelColor, secondary: .secondaryLabelColor, project: .labelColor, hover: hex(0xffffff, 0.14),
        running: .systemBlue, done: .systemGreen, alert: .systemRed, alarm: .systemOrange, gold: .systemYellow,
        line: .systemGreen, discord: .systemIndigo, glassTint: hex(0xff8fb8, 0.16))

    static let ragnarok = Theme(
        id: "ragnarok", minimal: false, bubbleFill: hex(0xf6f6f6), bubbleStroke: hex(0x7d8494),
        text: hex(0x000000), secondary: hex(0x5a5a5a), project: hex(0x000000), hover: hex(0xc9d9fb),
        running: hex(0x5f6066), done: hex(0x2c8a3a), alert: hex(0xd1262e), alarm: hex(0xd8730c), gold: hex(0xb07c08),
        line: hex(0x06a84d), discord: hex(0x5865f2))

    var ragnarok: Bool { id == "ragnarok" }

    /// Menu choices in order: (setting value, menu title). "auto" follows macOS light / dark.
    static let choices = [("auto", "ตามระบบ (Minimal สว่าง / มืด)"), ("light", "Minimal สว่าง"), ("dark", "Minimal มืด"),
                          ("glass", "Liquid Glass"), ("tokyo", "Tokyo Night"), ("ragnarok", "Ragnarok"), ("classic", "Classic (ชมพู)")]

    static func named(_ id: String) -> Theme {
        switch id {
        case "light": return light
        case "dark": return dark
        case "tokyo": return tokyoNight
        case "ragnarok": return ragnarok
        case "glass": return glass
        case "auto":
            return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        default: return classic
        }
    }

    /// Colour of a session state: the dot in minimal themes.
    func color(_ state: String) -> NSColor {
        switch state {
        case "waiting": return alert
        case "failed": return alarm
        case "done": return done
        case "running", "review": return running
        default: return secondary
        }
    }
}

var theme = Theme.classic
let clockTime: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
let icons: [String: String] = ["waiting": "⚠️", "failed": "😣", "running": "⚙️", "review": "🔍", "done": "✨", "idle": "💤"]
let statusLabel: [String: String] = ["waiting": "ต้องดูตอนนี้", "failed": "ติดปัญหา", "running": "กำลังทำ",
                                     "review": "กำลังอ่าน", "done": "เสร็จแล้ว", "idle": "ว่าง"]

// MARK: - Jump to a session's window

enum Focus {
    static func open(_ s: SessionState) {
        let app = s.app ?? ""
        if let host = s.host, host.hasPrefix("local_") {
            openURL("claude://code/continue?session=\(host)&source=desktop_action")
        } else if let t = s.hcTerm,
                  let herdr = NSRunningApplication.runningApplications(withBundleIdentifier: herdrAppBundle).first,
                  let exe = herdr.executableURL {
            // The Herdr desktop app shows herdr-core terminals; its control socket switches the
            // window to the space, tab and pane that show this one.
            DispatchQueue.global().async {
                output(exe.path, ["do", "agent.focus", "--terminal", t], timeout: 5)
                DispatchQueue.main.async { herdr.activate(options: []) }
            }
        } else if let pane = s.herdr {
            // herdr runs the session in a headless server: switch herdr to the pane, then raise
            // the terminal window (kitty, Ghostty, …) that shows a herdr client.
            DispatchQueue.global().async {
                var env = ProcessInfo.processInfo.environment
                if let sock = s.herdrSock { env["HERDR_SOCKET_PATH"] = sock }
                output(s.herdrBin ?? NSHomeDirectory() + "/.local/bin/herdr", ["agent", "focus", pane], env: env)
                guard let c = herdrClient() else { return }
                // ps -E appends the client's environment, where kitty names the window it runs in.
                let vars = (output("/bin/ps", ["-E", "-o", "command=", "-p", "\(c.pid)"]) ?? "").split(separator: " ")
                func v(_ k: String) -> String? { vars.first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) } }
                if c.app.bundleIdentifier == kittyBundle, let win = v("KITTY_WINDOW_ID"), let listen = v("KITTY_LISTEN_ON") {
                    kittyFocus(c.app.bundleURL, window: win, listen: listen)
                }
                DispatchQueue.main.async { c.app.activate(options: []) }
            }
        } else if app == kittyBundle, let win = s.kittyWin, let listen = s.kittyListen {
            DispatchQueue.global().async {
                kittyFocus(NSWorkspace.shared.urlForApplication(withBundleIdentifier: kittyBundle), window: win, listen: listen)
                DispatchQueue.main.async {
                    NSRunningApplication.runningApplications(withBundleIdentifier: kittyBundle).first?.activate(options: [])
                }
            }
        } else if app == "com.apple.Terminal" || s.term == "Apple_Terminal", let tty = s.tty {
            osa("""
            tell application "Terminal"
              repeat with w in windows
                repeat with t in tabs of w
                  if tty of t is "\(tty)" then
                    set selected of t to true
                    set index of w to 1
                  end if
                end repeat
              end repeat
              activate
            end tell
            """)
        } else if app == "com.googlecode.iterm2" || s.term == "iTerm.app", let it = s.iterm,
                  let uuid = it.split(separator: ":").last {
            osa("""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with ss in sessions of t
                    if unique id of ss is "\(uuid)" then
                      select w
                      select t
                      select ss
                    end if
                  end repeat
                end repeat
              end repeat
              activate
            end tell
            """)
        } else if ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf"].contains(app)
                    || s.term == "vscode", let cwd = s.cwd {
            let bid = app.isEmpty ? "com.microsoft.VSCode" : app
            // The project root, not cwd: a session can move into a folder that another window holds.
            if let folder = ideWindowFolder(bundle: bid, path: s.root ?? cwd) {
                // Re-opening a window's own folder focuses it; any other folder would open a new window.
                run("/usr/bin/open", ["-b", bid, folder])
                // Claude's extension reveals the session's tab, or resumes a copy if the URI lands in
                // another window, so it has to follow the focus. Sessions in the IDE's terminal have
                // a TERM_PROGRAM and no tab.
                if s.term == nil, let id = s.session, let scheme = ideSchemes[bid] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        openURL("\(scheme)://anthropic.claude-code/open?session=\(id)")
                    }
                }
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        } else if !app.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static let kittyBundle = "net.kovidgoyal.kitty"
    static let herdrAppBundle = "dev.herdr.app"
    static let ideSchemes = ["com.microsoft.VSCode": "vscode", "com.todesktop.230313mzl4w4u92": "cursor", "com.exafunction.windsurf": "windsurf"]

    /// Root folder of the open IDE window holding `path`, from the lock file Claude's extension keeps
    /// per window in ~/.claude/ide. A dead pid drops stale locks. Multi-root windows are skipped:
    /// opening one of their folders would start a new window.
    static func ideWindowFolder(bundle: String, path: String) -> String? {
        struct Lock: Decodable { let pid: Int32; let workspaceFolders: [String] }
        let files = (try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent(".claude/ide"), includingPropertiesForKeys: nil)) ?? []
        let target = path.lowercased() + "/"
        var best: String?
        for f in files where f.pathExtension == "lock" {
            guard let data = try? Data(contentsOf: f), let lock = try? JSONDecoder().decode(Lock.self, from: data),
                  lock.workspaceFolders.count == 1, let folder = lock.workspaceFolders.first,
                  NSRunningApplication(processIdentifier: lock.pid)?.bundleIdentifier == bundle,
                  target.hasPrefix(folder.lowercased() + "/"), folder.count > (best?.count ?? 0) else { continue }
            best = folder
        }
        return best
    }

    /// A local herdr client and the GUI app it runs in: walk up from each `herdr` process until an
    /// ancestor is a regular app. Skips the server and `herdr --remote` (another machine's herdr).
    static func herdrClient() -> (pid: Int32, app: NSRunningApplication)? {
        var parent: [Int32: Int32] = [:]
        var clients: [Int32] = []
        for line in (output("/bin/ps", ["-axo", "pid=,ppid=,command="]) ?? "").split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int32(f[0]), let ppid = Int32(f[1]) else { continue }
            parent[pid] = ppid
            let cmd = f[2].split(separator: " ")
            if cmd.first.map({ $0.hasSuffix("/herdr") || $0 == "herdr" }) == true,
               !cmd.contains(where: { ["server", "client", "--remote"].contains($0) }) {
                clients.append(pid)
            }
        }
        for c in clients {
            var pid = c
            while let pp = parent[pid], pp > 1 {
                if let a = NSRunningApplication(processIdentifier: pp), a.activationPolicy == .regular { return (c, a) }
                pid = pp
            }
        }
        return nil
    }

    /// Focus one kitty window over kitty's remote-control socket. Needs `allow_remote_control` and
    /// `listen_on` in kitty.conf; without them kitty only comes to the front.
    static func kittyFocus(_ app: URL?, window: String, listen: String) {
        guard let app else { return }
        output(app.appendingPathComponent("Contents/MacOS/kitten").path,
               ["@", "--to", listen, "focus-window", "--match", "id:\(window)"])
    }

    /// Run a tool and wait for it; its stdout, or nil when it could not start.
    @discardableResult
    /// With a timeout, the process is killed if it hasn't finished by then (e.g. a Keychain prompt nobody answers).
    static func output(_ path: String, _ args: [String], env: [String: String]? = nil, timeout: TimeInterval? = nil) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let env { p.environment = env }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func openURL(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    static func osa(_ script: String) {
        DispatchQueue.global().async { run("/usr/bin/osascript", ["-e", script]) }
    }

    static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }
}

// MARK: - LINE
//   Unread count = LINE's Dock badge (lsappinfo; no permission needed, LINE must be running).
//   No message is ever read.

enum LineWatch {
    static let bundle = "jp.naver.line.mac"

    static func unread() -> Int {
        if let fake = ProcessInfo.processInfo.environment["ANGELING_LINE_UNREAD"] { return Int(fake) ?? 0 }
        return dockBadge(bundle).flatMap { Int($0.filter(\.isNumber)) } ?? 0
    }

    static func open() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

// MARK: - Discord
//   Unread count = Discord's Dock badge (lsappinfo; no permission needed, Discord must be running).
//   The number counts direct messages and @mentions; a plain "•" (unread server chatter) is ignored.
//   No message is ever read.

enum DiscordWatch {
    static let bundle = "com.hnc.Discord"

    static func unread() -> Int {
        if let fake = ProcessInfo.processInfo.environment["ANGELING_DISCORD_UNREAD"] { return Int(fake) ?? 0 }
        return dockBadge(bundle).flatMap { Int($0.filter(\.isNumber)) } ?? 0
    }

    static func open() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// Dock badge text of a running app ("" when it has none), e.g. `"StatusLabel"={ "label"="676" }`;
/// nil when the app is not running.
func dockBadge(_ bundle: String) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
    p.arguments = ["info", "-only", "StatusLabel", "-app", bundle]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard !text.isEmpty else { return nil }
    guard let r = text.range(of: #""label"="[^"]*""#, options: .regularExpression) else { return "" }
    return String(text[r].dropFirst(9).dropLast())
}

// MARK: - Updates
//   Checks the latest GitHub release at launch and every 6 hours (it can be turned off), and reads
//   a release's notes once to show what is new, before and after updating. Updating runs the one-line installer in the background: it
//   replaces the app, quits this copy and opens the new one.

enum Updater {
    static let repo = "mobbenxd/angeling-pet"
    static var current: String {
        ProcessInfo.processInfo.environment["ANGELING_FAKE_VERSION"]
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
    static let log = baseDir.appendingPathComponent("update.log")

    /// "1.10.0" > "1.9.2"; false for anything that isn't a dotted number (e.g. "dev").
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int]? {
            let p = v.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").map { Int($0) }
            return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 }
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }

    /// Latest release version (without the "v") and its page; nil on any failure.
    /// Reads where github.com/<repo>/releases/latest redirects (…/releases/tag/vX.Y.Z), which isn't
    /// subject to the REST API's 60-requests-per-hour limit per IP; falls back to the API.
    static func fetchLatest(_ done: @escaping (String?, URL?) -> Void) {
        if let fake = ProcessInfo.processInfo.environment["ANGELING_LATEST_VERSION"] {
            return done(fake, URL(string: "https://github.com/\(repo)/releases"))
        }
        func version(_ tag: String) -> String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
        var head = URLRequest(url: URL(string: "https://github.com/\(repo)/releases/latest")!, timeoutInterval: 15)
        head.httpMethod = "HEAD"
        head.setValue("Angeling/\(current)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: head) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200, let url = http.url,
               url.pathComponents.dropLast().last == "tag" {
                let tag = url.lastPathComponent
                return DispatchQueue.main.async { done(version(tag), url) }
            }
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!, timeoutInterval: 15)
            req.setValue("Angeling/\(current)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            URLSession.shared.dataTask(with: req) { data, _, _ in
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let tag = (json?["tag_name"] as? String).map(version)
                let page = (json?["html_url"] as? String).flatMap(URL.init(string:))
                DispatchQueue.main.async { done(tag, page) }
            }.resume()
        }.resume()
    }

    /// The lines of a release's notes worth showing in a row: the bullets under a "มีอะไรใหม่"
    /// heading when the notes have one, otherwise their top-level bullets. Markdown is stripped
    /// and long lines are cut.
    static func highlights(_ body: String) -> [String] {
        let lines = body.components(separatedBy: .newlines)
        func bullets(_ ls: ArraySlice<String>) -> [String] {
            ls.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }.map { line in
                var t = String(line.dropFirst(2))
                t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                t = t.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                return t.count > 90 ? String(t.prefix(89)) + "…" : t
            }.filter { !$0.isEmpty }
        }
        if let h = lines.firstIndex(where: { $0.hasPrefix("#") && $0.contains("มีอะไรใหม่") }) {
            let rest = lines[(h + 1)...]
            let section = bullets(rest.prefix(while: { !$0.hasPrefix("#") }))
            if !section.isEmpty { return section }
        }
        return bullets(lines[...])
    }

    /// Highlights of the release notes of `version` (empty on any failure), from the GitHub API.
    static func fetchNotes(_ version: String, _ done: @escaping ([String]) -> Void) {
        // Debug: ANGELING_RELEASE_NOTES is used as the notes of every version (no network).
        if let fake = ProcessInfo.processInfo.environment["ANGELING_RELEASE_NOTES"] { return done(highlights(fake)) }
        guard ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil,
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases/tags/v\(version)") else { return done([]) }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Angeling/\(current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let lines = highlights(json?["body"] as? String ?? "")
            DispatchQueue.main.async { done(lines) }
        }.resume()
    }

    /// Runs the one-line installer detached, keeping the login item only if it is set up now.
    static func install() {
        let loginItem = FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/LaunchAgents/local.angeling.pet.plist").path)
        let cmd = ProcessInfo.processInfo.environment["ANGELING_UPDATE_CMD"]
            ?? "curl -fsSL https://raw.githubusercontent.com/\(repo)/main/get.sh | bash -s --\(loginItem ? "" : " --no-login")"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "(\(cmd)) > '\(log.path)' 2>&1"]
        try? p.run()
    }
}

// MARK: - Reminders
//   Set from the reminder form (⌥⌘R). Each one is also a 30-min event in Calendar (EventKit);
//   moving or deleting that event in Calendar moves or drops the reminder. At the time,
//   Angeling pops out, chimes, and keeps an alert row until you click it or snooze it.

struct Reminder: Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var date: Double             // event start (unix)
    var eventId: String?         // the Calendar event, when one was added
    var snoozedUntil: Double?
    var firedAt: Double?         // when it started ringing
    var alertAt: Double { snoozedUntil ?? date }
}

let reminderTime: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "th_TH"); f.dateFormat = "d MMM HH:mm"; return f }()
func reminderWhen(_ t: Double) -> String {
    let d = Date(timeIntervalSince1970: t)
    return Calendar.current.isDateInToday(d) ? clockTime.string(from: d) : reminderTime.string(from: d)
}

final class ReminderStore {
    let ek = EKEventStore()
    /// Notes of the Calendar events Angeling adds.
    static let eventNote = "ตั้งเตือนจาก Angeling"
    private(set) var items: [Reminder] = []
    let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ANGELING_REMINDERS"]
                  ?? baseDir.appendingPathComponent("reminders.json").path)

    init() {
        items = (try? JSONDecoder().decode([Reminder].self, from: Data(contentsOf: url))) ?? []
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: ek, queue: .main) { [weak self] _ in
            self?.syncWithCalendar()
        }
    }

    private func save() {
        items.sort { $0.alertAt < $1.alertAt }
        try? JSONEncoder().encode(items).write(to: url, options: .atomic)
    }

    var calendarAccess: Bool {
        // .fullAccess (macOS 14+) and the older .authorized share raw value 3.
        EKEventStore.authorizationStatus(for: .event).rawValue == 3
    }
    var accessUndetermined: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        let finish: (Bool, Error?) -> Void = { ok, _ in DispatchQueue.main.async { done(ok) } }
        if #available(macOS 14, *) { ek.requestFullAccessToEvents(completion: finish) }
        else { ek.requestAccess(to: .event, completion: finish) }
    }

    var writableCalendars: [EKCalendar] {
        calendarAccess ? ek.calendars(for: .event).filter(\.allowsContentModifications) : []
    }

    /// Saves the reminder, adding a Calendar event when `calendar` is given. Returns an error message on failure.
    func add(title: String, date: Date, calendar: EKCalendar?) -> String? {
        var r = Reminder(title: title, date: date.timeIntervalSince1970)
        if let cal = calendar {
            let ev = EKEvent(eventStore: ek)
            ev.title = title
            ev.startDate = date
            ev.endDate = date.addingTimeInterval(1800)
            ev.calendar = cal
            ev.notes = ReminderStore.eventNote
            do { try ek.save(ev, span: .thisEvent); r.eventId = ev.eventIdentifier }
            catch { return "เพิ่มลงปฏิทินไม่สำเร็จ: \(error.localizedDescription)" }
        }
        items.append(r)
        save()
        return nil
    }

    func remove(_ id: String, deleteEvent: Bool = false) {
        guard let r = items.first(where: { $0.id == id }) else { return }
        if deleteEvent, let eid = r.eventId, let ev = ek.event(withIdentifier: eid) { try? ek.remove(ev, span: .thisEvent) }
        items.removeAll { $0.id == id }
        save()
    }

    func update(_ id: String, _ change: (inout Reminder) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    /// Follow edits made in Calendar: a moved event moves the reminder, a deleted one drops it.
    func syncWithCalendar() {
        guard calendarAccess else { return }
        var changed = false
        items = items.compactMap { r in
            guard let eid = r.eventId, r.firedAt == nil else { return r }
            guard let ev = ek.event(withIdentifier: eid) else { changed = true; return nil }
            var n = r
            n.title = ev.title ?? r.title
            n.date = ev.startDate.timeIntervalSince1970
            if n != r { changed = true }
            return n
        }
        if changed { save() }
    }
}

/// Reads the date and time out of a reminder typed as one phrase, Thai or simple English:
/// "พรุ่งนี้ 10 โมง ส่งรายงาน", "ศุกร์หน้า บ่ายสาม ประชุม", "อีก 15 นาที โทรหาแม่", "25/12 9:30 จ่ายบิล".
/// Returns the time and what is left of the phrase as the title; nil when it names no time.
enum ReminderParser {
    static let words: [String: Int] = ["หนึ่ง": 1, "นึง": 1, "สอง": 2, "สาม": 3, "สี่": 4, "ห้า": 5, "หก": 6, "เจ็ด": 7, "แปด": 8,
                                      "เก้า": 9, "สิบ": 10, "สิบเอ็ด": 11, "สิบสอง": 12]
    static let num = #"(\d{1,2}|สิบเอ็ด|สิบสอง|สิบ|หนึ่ง|นึง|สอง|สาม|สี่|ห้า|หก|เจ็ด|แปด|เก้า)"#
    static let months = ["ม.ค.|มกราคม|มกรา", "ก.พ.|กุมภาพันธ์|กุมภา", "มี.ค.|มีนาคม|มีนา", "เม.ย.|เมษายน|เมษา", "พ.ค.|พฤษภาคม|พฤษภา",
                         "มิ.ย.|มิถุนายน|มิถุนา", "ก.ค.|กรกฎาคม|กรกฎา", "ส.ค.|สิงหาคม|สิงหา", "ก.ย.|กันยายน|กันยา", "ต.ค.|ตุลาคม|ตุลา",
                         "พ.ย.|พฤศจิกายน|พฤศจิกา", "ธ.ค.|ธันวาคม|ธันวา"]
    static let weekdays = ["อาทิตย์", "จันทร์", "อังคาร", "พุธ", "พฤหัส", "ศุกร์", "เสาร์"]  // Calendar weekday 1…7
    static let partOfDay = ["เช้า": 9, "สาย": 10, "เที่ยง": 12, "บ่าย": 13, "เย็น": 17, "ค่ำ": 19, "คืน": 20, "ดึก": 22]

    static func parse(_ text: String, now: Date = Date()) -> (date: Date, title: String)? {
        var s = text
        // Gregorian on purpose: years are worked out in C.E. here, and the Mac's own calendar may be Buddhist.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        /// The first match of `pattern`, cut out of `s`; its capture groups (nil where a group took no part).
        func take(_ pattern: String) -> [String?]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let whole = Range(m.range, in: s) else { return nil }
            let groups = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } }
            s.replaceSubrange(whole, with: " ")
            return groups
        }
        func n(_ t: String?) -> Int? { t.flatMap { Int($0) ?? words[$0] } }
        func title() -> String {
            s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }

        // "อีก 10 นาที", "อีกครึ่งชั่วโมง", "อีก 2 ชม. ครึ่ง", "in 20 min": counted from now.
        var dayOffset: Int?
        if let g = take(#"อีก\s*(ครึ่ง)?\s*"# + num + #"?\s*(นาที|ชั่วโมง|ชม\.?|วัน|สัปดาห์|อาทิตย์)\s*(ครึ่ง)?"#) {
            let half = g[1] != nil, unit = g[3] ?? "", plusHalf = g[4] != nil
            var count = Double(n(g[2]) ?? (half ? 0 : 1))
            if half { count += 0.5 }
            if plusHalf { count += 0.5 }
            switch unit {
            case "นาที": return (now.addingTimeInterval(count * 60), title())
            case "วัน": dayOffset = Int(count)
            case "สัปดาห์", "อาทิตย์": dayOffset = Int(count) * 7
            default: return (now.addingTimeInterval(count * 3600), title())
            }
        } else if let g = take(#"\bin\s+(\d{1,3})\s*(minutes?|mins?|hours?|hrs?)\b"#), let c = Double(g[1] ?? "") {
            return (now.addingTimeInterval(c * ((g[2] ?? "").lowercased().hasPrefix("m") ? 60 : 3600)), title())
        }

        // The time of day.
        var hour: Int?, minute = 0, fallbackHour: Int?
        if let g = take(#"(?:ตอน|เวลา)?\s*(\d{1,2})[:.](\d{2})\s*(am|pm)?(?:\s*น\.)?"#), let h = Int(g[1] ?? ""), let m = Int(g[2] ?? ""), h < 24, m < 60 {
            let pm = (g[3] ?? "").lowercased()
            hour = pm == "pm" && h < 12 ? h + 12 : pm == "am" && h == 12 ? 0 : h
            minute = m
        } else if take("เที่ยงคืน") != nil {
            hour = 24
        } else if let g = take(#"(?:ตอน)?(เช้า|บ่าย|เย็น|ค่ำ)?\s*"# + num + #"\s*โมง(ครึ่ง)?\s*(เช้า|เย็น)?(ครึ่ง)?(?:\s*(\d{1,2})\s*นาที)?"#), let h = n(g[2]) {
            let part = g[4] ?? g[1]
            if part == "เช้า" { hour = h <= 5 ? h + 6 : h }                 // 1 โมงเช้า = 07:00
            else if part != nil { hour = h <= 6 ? h + 12 : h }               // บ่าย 3 โมง, 5 โมงเย็น
            else { hour = h <= 6 ? h + 12 : h }                              // plain "4 โมง" is the afternoon, "10 โมง" the morning
            minute = g[3] != nil || g[5] != nil ? 30 : Int(g[6] ?? "") ?? 0
        } else if let g = take(num + #"\s*ทุ่ม(ครึ่ง)?"#), let h = n(g[1]), h <= 6 {
            (hour, minute) = (18 + h, g[2] != nil ? 30 : 0)
        } else if let g = take(#"ทุ่ม(?:นึง|หนึ่ง)?(ครึ่ง)?"#) {
            (hour, minute) = (19, g[1] != nil ? 30 : 0)
        } else if let g = take(#"ตี\s*"# + num + "(ครึ่ง)?"), let h = n(g[1]), h <= 5 {
            (hour, minute) = (h, g[2] != nil ? 30 : 0)
        } else if let g = take(#"(\d{1,2})\s*(am|pm)\b"#), let h = Int(g[1] ?? ""), h <= 12 {
            hour = (g[2] ?? "").lowercased() == "pm" ? (h == 12 ? 12 : h + 12) : (h == 12 ? 0 : h)
        }

        // The day.
        var day: Date?, bareWeekday = false
        let today = cal.startOfDay(for: now)
        func plus(_ days: Int) -> Date { cal.date(byAdding: .day, value: days, to: today)! }
        /// The day for these components; nil for one that doesn't exist (31/2).
        func real(_ c: DateComponents) -> Date? { cal.date(from: c).flatMap { cal.component(.day, from: $0) == c.day ? $0 : nil } }
        if let off = dayOffset { day = plus(off) }
        if let g = take(#"(เช้า|เที่ยง|บ่าย|เย็น|คืน)นี้|\b(tonight)\b"#) {
            day = today
            fallbackHour = g[2] != nil ? 20 : partOfDay[g[1] ?? ""]
        } else if let g = take(#"(มะรืนนี้|มะรืน|พรุ่งนี้|วันนี้|tomorrow|today)\s*(เช้า|สาย|เย็น|ค่ำ|ดึก)?"#) {
            let w = (g[1] ?? "").lowercased()
            day = plus(w.hasPrefix("มะรืน") ? 2 : w == "พรุ่งนี้" || w == "tomorrow" ? 1 : 0)
            fallbackHour = partOfDay[g[2] ?? ""]
        } else if let g = take(#"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?"#), let d = Int(g[1] ?? ""), let m = Int(g[2] ?? ""), (1...31).contains(d), (1...12).contains(m) {
            var y = Int(g[3] ?? "")
            if let v = y { y = v > 2400 ? v - 543 : v >= 100 ? v : v >= 50 ? 1957 + v : 2000 + v }  // 2569, 69 (B.E.) and 26 all mean 2026
            var c = DateComponents(year: y ?? cal.component(.year, from: now), month: m, day: d)
            if y == nil, let t = cal.date(from: c), t < today { c.year! += 1 }
            day = real(c)
        } else if let g = take(#"(?:วันที่\s*)?(\d{1,2})\s*("# + months.joined(separator: "|").replacingOccurrences(of: ".", with: #"\."#) + ")"),
                  let d = Int(g[1] ?? ""), let m = months.firstIndex(where: { $0.split(separator: "|").contains(Substring(g[2] ?? "")) }) {
            var c = DateComponents(year: cal.component(.year, from: now), month: m + 1, day: d)
            if let t = cal.date(from: c), t < today { c.year! += 1 }
            day = real(c)
        } else if let g = take(#"วันที่\s*(\d{1,2})"#), let d = Int(g[1] ?? ""), (1...31).contains(d) {
            var c = cal.dateComponents([.year, .month], from: now)
            c.day = d
            if let t = cal.date(from: c), t < today { c.month! += 1 }
            day = real(c)
        } else if take("(?:สัปดาห์|อาทิตย์)หน้า") != nil {
            day = plus(7)
        } else if let g = take("(วัน)?(" + weekdays.joined(separator: "|") + ")(?:บดี)?(นี้|หน้า)?"), let w = weekdays.firstIndex(of: g[2] ?? ""),
                  w != 0 || g[1] != nil {                                   // "อาทิตย์" alone is not a day
            let ahead = (w + 1 - cal.component(.weekday, from: now) + 7) % 7
            if g[3] == "หน้า" {
                // The one in next week (weeks start on Monday).
                let toMonday = (9 - cal.component(.weekday, from: now)) % 7
                day = plus((toMonday == 0 ? 7 : toMonday) + (w + 6) % 7)
            } else {
                day = plus(ahead)
                bareWeekday = true
            }
        }

        // "บ่าย 3", "บ่ายโมง", "เที่ยงครึ่ง", and a time of day named after "ตอน".
        if hour == nil {
            if let g = take(#"(?:ตอน)?บ่าย\s*"# + num + #"?\s*(?:โมง)?(ครึ่ง)?"#) {
                let h = n(g[1]) ?? 1
                if h <= 6 { (hour, minute) = (12 + h, g[2] != nil ? 30 : 0) }
            } else if let g = take(#"(?:ตอน)?เที่ยง(ครึ่ง)?"#) {
                (hour, minute) = (12, g[1] != nil ? 30 : 0)
            } else if let g = take(#"ตอน\s*(เช้า|สาย|เย็น|ค่ำ|ดึก)"#) {
                fallbackHour = partOfDay[g[1] ?? ""]
            }
        }

        guard day != nil || hour != nil || fallbackHour != nil else { return nil }
        let h = hour ?? fallbackHour ?? 9
        guard var date = cal.date(bySettingHour: h % 24, minute: minute, second: 0, of: day ?? today) else { return nil }
        if h == 24 { date = cal.date(byAdding: .day, value: 1, to: date)! }
        // A time alone that has passed today means tomorrow; a weekday named today, next week.
        if date <= now, day == nil || bareWeekday { date = cal.date(byAdding: .day, value: day == nil ? 1 : 7, to: date)! }
        return (date, title())
    }
}

/// Small window: what, when, which calendar.
final class ReminderForm: NSObject, NSTextFieldDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 282),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let titleField = NSTextField()
    let picker = NSDatePicker()
    let addToCalendar = NSButton(checkboxWithTitle: "เพิ่มลงปฏิทิน", target: nil, action: nil)
    let calendarPopup = NSPopUpButton()
    let note = NSTextField(labelWithString: "")
    /// Under the title: the time read out of what was typed.
    let understood = NSTextField(labelWithString: "")
    let store: ReminderStore
    var onSaved: (() -> Void)?
    var calendars: [EKCalendar] = []

    init(store: ReminderStore) {
        self.store = store
        super.init()
        window.title = "ตั้งเตือนกับ Angeling"
        window.isReleasedWhenClosed = false
        window.level = .floating
        let v = window.contentView!
        func label(_ t: String, y: CGFloat) {
            let l = NSTextField(labelWithString: t)
            l.font = .boldSystemFont(ofSize: 12)
            l.frame = NSRect(x: 20, y: y, width: 340, height: 17)
            v.addSubview(l)
        }
        label("จะทำอะไร (พิมพ์เวลาไปด้วยก็ได้)", y: 250)
        titleField.placeholderString = "เช่น พรุ่งนี้ 10 โมง ส่งรายงาน"
        titleField.frame = NSRect(x: 20, y: 222, width: 340, height: 24)
        titleField.delegate = self
        v.addSubview(titleField)
        understood.font = .systemFont(ofSize: 11)
        understood.textColor = .systemBlue
        understood.lineBreakMode = .byTruncatingTail
        understood.frame = NSRect(x: 20, y: 200, width: 340, height: 16)
        v.addSubview(understood)

        label("เมื่อไร", y: 174)
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.frame = NSRect(x: 20, y: 146, width: 200, height: 24)
        v.addSubview(picker)
        var x: CGFloat = 20
        for (t, sel) in [("+15 นาที", #selector(plus15)), ("+1 ชม.", #selector(plus60)), ("พรุ่งนี้ 9:00", #selector(tomorrow9))] {
            let b = NSButton(title: t, target: self, action: sel)
            b.controlSize = .small
            b.font = .systemFont(ofSize: 11)
            b.sizeToFit()
            b.frame.origin = NSPoint(x: x, y: 116)
            v.addSubview(b)
            x += b.frame.width + 6
        }

        addToCalendar.frame = NSRect(x: 20, y: 80, width: 120, height: 20)
        addToCalendar.target = self
        addToCalendar.action = #selector(calendarToggled)
        v.addSubview(addToCalendar)
        calendarPopup.frame = NSRect(x: 140, y: 76, width: 220, height: 26)
        v.addSubview(calendarPopup)

        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 2
        note.frame = NSRect(x: 20, y: 44, width: 340, height: 28)
        v.addSubview(note)

        let cancel = NSButton(title: "ยกเลิก", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 176, y: 10, width: 90, height: 30)
        v.addSubview(cancel)
        let ok = NSButton(title: "ตั้งเตือน", target: self, action: #selector(save))
        ok.keyEquivalent = "\r"
        ok.frame = NSRect(x: 270, y: 10, width: 90, height: 30)
        v.addSubview(ok)
    }

    /// As you type: a phrase that names a time sets the date picker and shows how it was read.
    func controlTextDidChange(_ obj: Notification) { readPhrase() }
    func readPhrase() {
        guard let p = ReminderParser.parse(titleField.stringValue) else { understood.stringValue = ""; return }
        picker.dateValue = p.date
        understood.stringValue = "⏰ \(Self.phraseTime.string(from: p.date))" + (p.title.isEmpty ? "" : " · \(p.title)")
    }
    static let phraseTime: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "th_TH"); f.dateFormat = "EEE d MMM HH:mm"; return f }()

    func show() {
        titleField.stringValue = ""
        understood.stringValue = ""
        note.stringValue = ""
        // Next half hour.
        let now = Date().timeIntervalSince1970
        picker.dateValue = Date(timeIntervalSince1970: (floor(now / 1800) + 1) * 1800)
        addToCalendar.state = UserDefaults.standard.object(forKey: "reminderAddToCalendar") as? Bool ?? true ? .on : .off
        reloadCalendars()
        if store.accessUndetermined && ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil { store.requestAccess { [weak self] _ in self?.reloadCalendars() } }
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(titleField)
    }

    func reloadCalendars() {
        calendars = store.writableCalendars
        calendarPopup.removeAllItems()
        for c in calendars { calendarPopup.addItem(withTitle: c.title) }
        let saved = UserDefaults.standard.string(forKey: "reminderCalendar")
        let def = store.calendarAccess ? store.ek.defaultCalendarForNewEvents?.calendarIdentifier : nil
        if let i = calendars.firstIndex(where: { $0.calendarIdentifier == saved }) ?? calendars.firstIndex(where: { $0.calendarIdentifier == def }) {
            calendarPopup.selectItem(at: i)
        }
        addToCalendar.isEnabled = !calendars.isEmpty
        calendarToggled()
        if !store.calendarAccess && !store.accessUndetermined {
            note.stringValue = "Angeling ยังไม่ได้รับสิทธิ์เข้าถึงปฏิทิน จะเตือนใน Angeling อย่างเดียว (ให้สิทธิ์ได้ที่เมนู → ให้สิทธิ์ปฏิทิน…)"
        }
    }

    @objc func calendarToggled() { calendarPopup.isEnabled = addToCalendar.isEnabled && addToCalendar.state == .on }
    @objc func plus15() { picker.dateValue = picker.dateValue.addingTimeInterval(900) }
    @objc func plus60() { picker.dateValue = picker.dateValue.addingTimeInterval(3600) }
    @objc func tomorrow9() {
        let cal = Calendar.current
        let t = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        picker.dateValue = cal.date(bySettingHour: 9, minute: 0, second: 0, of: t)!
    }
    @objc func cancel() { window.close() }

    @objc func save() {
        // The time words go to the date picker (already set while typing), the rest is the title.
        let typed = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = ReminderParser.parse(typed)?.title ?? typed
        guard !title.isEmpty else { note.stringValue = "ใส่ก่อนว่าจะทำอะไรนะ~"; NSSound.beep(); return }
        guard picker.dateValue.timeIntervalSinceNow > -60 else { note.stringValue = "เวลานี้ผ่านไปแล้ว เลือกเวลาใหม่นะ"; NSSound.beep(); return }
        let useCalendar = addToCalendar.isEnabled && addToCalendar.state == .on
        let cal = useCalendar && calendarPopup.indexOfSelectedItem >= 0 ? calendars[calendarPopup.indexOfSelectedItem] : nil
        if let err = store.add(title: title, date: picker.dateValue, calendar: cal) { note.stringValue = err; NSSound.beep(); return }
        UserDefaults.standard.set(addToCalendar.state == .on, forKey: "reminderAddToCalendar")
        if let c = cal { UserDefaults.standard.set(c.calendarIdentifier, forKey: "reminderCalendar") }
        window.close()
        onSaved?()
    }
}

// MARK: - Meetings (the next events in Calendar)
//   Read-only, through the reminders' EventKit store, so it needs the same Calendar access and
//   nothing else. A row shows shortly before an event starts; clicking it opens the meeting link
//   found in the event (URL, location or notes), or Calendar when there is none.

struct Meeting: Equatable {
    var id: String               // event identifier + start, so each occurrence of a repeating event is its own
    var title: String
    var start: Double
    var end: Double
    var link: URL?
    var service: String?         // "Zoom", "Google Meet", … for `link`
}

enum MeetingWatch {
    /// A row stays this long after the start, for joining late.
    static let lateFor: Double = 10 * 60
    static let services: [(host: String, name: String)] = [
        ("zoom.us", "Zoom"), ("zoomgov.com", "Zoom"), ("meet.google.com", "Google Meet"),
        ("teams.microsoft.com", "Teams"), ("teams.live.com", "Teams"), ("webex.com", "Webex"),
        ("whereby.com", "Whereby"), ("meet.goto.com", "GoTo"), ("gotomeeting.com", "GoTo"), ("chime.aws", "Chime"),
        ("meet.jit.si", "Jitsi"), ("facetime.apple.com", "FaceTime"), ("discord.gg", "Discord"), ("discord.com", "Discord"),
        ("slack.com", "Slack"), ("line.me", "LINE"), ("lin.ee", "LINE"),
    ]

    /// The first link to a known meeting service in the given texts.
    static func link(in texts: [String?]) -> (URL, String)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = m.url, url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased() else { continue }
                if let s = services.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) { return (url, s.name) }
            }
        }
        return nil
    }

    /// Timed events from now to the end of tomorrow, soonest first. Leaves out all-day events,
    /// cancelled ones, ones you declined, and the events Angeling's own reminders added.
    static func load(_ store: ReminderStore) -> [Meeting] {
        let now = Date()
        // Debug: ANGELING_MEETINGS="title|minutes from now|link;…" fakes the calendar.
        if let fake = ProcessInfo.processInfo.environment["ANGELING_MEETINGS"] {
            return fake.split(separator: ";").enumerated().compactMap { i, item in
                let f = item.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 2, let mins = Double(f[1]) else { return nil }
                let start = now.timeIntervalSince1970 + mins * 60
                let found = link(in: [f.count > 2 ? f[2] : nil])
                return Meeting(id: "fake\(i)", title: f[0], start: start, end: start + 1800, link: found?.0, service: found?.1)
            }
        }
        guard store.calendarAccess, ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil else { return [] }
        let cal = Calendar.current
        let until = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now))!
        let own = Set(store.items.compactMap(\.eventId))
        let pred = store.ek.predicateForEvents(withStart: now.addingTimeInterval(-lateFor), end: until, calendars: nil)
        return store.ek.events(matching: pred).compactMap { ev -> Meeting? in
            guard !ev.isAllDay, ev.status != .canceled, !own.contains(ev.eventIdentifier ?? ""),
                  ev.notes != ReminderStore.eventNote,
                  ev.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
            let found = link(in: [ev.url?.absoluteString, ev.location, ev.notes])
            return Meeting(id: "\(ev.eventIdentifier ?? ev.title ?? "")|\(Int(ev.startDate.timeIntervalSince1970))",
                           title: ev.title ?? "(ไม่มีชื่อ)", start: ev.startDate.timeIntervalSince1970,
                           end: ev.endDate.timeIntervalSince1970, link: found?.0, service: found?.1)
        }.sorted { $0.start < $1.start }
    }
}

// MARK: - Breaks (rest and water nudges)
//   Counts how long you have been at the Mac without a real pause, from the system's idle time
//   (seconds since the last key press or mouse move; needs no permission). Both nudges are off
//   until turned on in the settings.

enum BreakWatch {
    /// Seconds since the last keyboard or mouse input.
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
    static let dayStamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
}

// MARK: - Quiet mode (no sounds and no bubble while you are in a call, a meeting or mirroring the screen)
//   A call is "some app has the microphone open", asked of CoreAudio; that needs no permission and
//   hears nothing. Mirroring is a display in a mirror set. Meetings come from the Meetings section.

enum QuietWatch {
    private static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func objects(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(sel, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &out) == noErr else { return [] }
        return out
    }
    private static func flag(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Bool {
        var a = address(sel, kAudioObjectPropertyScopeGlobal)
        var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr && v != 0
    }
    private static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel, kAudioObjectPropertyScopeGlobal)
        var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }
    private static func code(_ s: String) -> AudioObjectPropertySelector { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    /// Siri and dictation listen without it being a call.
    private static let notCalls = ["corespeech", "siri", "assistant", "dictation", "speechrecognition"]

    /// The bundle id of an app recording from a microphone, "" when one is but its name is unknown, nil when none is.
    static func micUser() -> String? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        // macOS 14 lists audio per process ('prs#', 'piri' = is running input, 'pbid' = bundle id);
        // spelled as codes because the SDK constants are unavailable to a macOS 13 target.
        let processes = objects(system, code("prs#"))
        if !processes.isEmpty {
            let own = Bundle.main.bundleIdentifier ?? ""
            for p in processes where flag(p, code("piri")) {
                let id = string(p, code("pbid")) ?? ""
                if id == own || notCalls.contains(where: { id.lowercased().contains($0) }) { continue }
                return id
            }
            return nil
        }
        // macOS 13: a running input-only device (one with outputs too also runs while it plays sound).
        for dev in objects(system, kAudioHardwarePropertyDevices) where flag(dev, kAudioDevicePropertyDeviceIsRunningSomewhere) {
            if !objects(dev, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty
                && objects(dev, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty { return "" }
        }
        return nil
    }

    /// The running app a bundle id belongs to: "com.hnc.Discord.helper.Renderer" is Discord.
    static func appName(_ id: String) -> String? {
        guard !id.isEmpty else { return nil }
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .first { app in app.bundleIdentifier.map { id == $0 || id.hasPrefix($0 + ".") } ?? false }?.localizedName
    }

    /// Whether a display mirrors another (a projector, AirPlay mirroring).
    static func mirroring() -> Bool {
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &n) == .success, n > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        guard CGGetOnlineDisplayList(n, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsInMirrorSet($0) != 0 }
    }
}

// MARK: - Usage limits (Claude's, Codex's and AGY's 5-hour and weekly rate limits)
// Two sources, each with its own file in the status line's shape:
// - limits-api.json: Claude's usage API (what /usage shows), every 5 minutes, with Claude Code's own login token
//   read through /usr/bin/security, renewed here once expired (see `renewLogin`). Works from any
//   Claude app, so it wins while it is fresh.
// - limits.json: Claude Code passes rate_limits to the status line, not to hooks. Turning the feature on points
//   settings.json's statusLine at a small wrapper that saves the status JSON and then runs the user's own
//   status line, if they had one. Turning it off puts theirs back.

struct LimitWindow {
    let used: Double      // percent, 0…100
    let resetsAt: Date?
}

/// A weekly limit of its own for one model, e.g. Fable (the usage API's "weekly_scoped" limits).
struct ScopedLimit {
    let name: String
    let window: LimitWindow
}

enum LimitState: Equatable {
    case off, waiting, noData
    case data(week: LimitWindow?, five: LimitWindow?, scoped: [ScopedLimit] = [])
    static func == (a: LimitState, b: LimitState) -> Bool { a.signature == b.signature }
    var signature: String {
        switch self {
        case .off: return "off"
        case .waiting: return "wait"
        case .noData: return "none"
        case let .data(w, f, scoped):
            func s(_ x: LimitWindow?) -> String { x.map { "\(Int($0.used.rounded()))@\(Int($0.resetsAt?.timeIntervalSince1970 ?? 0))" } ?? "-" }
            return "w\(s(w))f\(s(f))" + scoped.map { "|\($0.name)\(s($0.window))" }.joined()
        }
    }
}

/// Bar and number colour: blue, then orange from 60%, red above 85% (always by the share used).
func limitColor(_ used: Double) -> NSColor {
    used < 60 ? NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.94, alpha: 1) : used <= 85 ? alarmOrange : alertRed
}

/// The same scale, lighter, for the dark label under the pet.
func limitBarColor(_ used: Double) -> NSColor {
    used < 60 ? NSColor(calibratedRed: 0.55, green: 0.75, blue: 1, alpha: 1)
        : used <= 85 ? NSColor(calibratedRed: 1, green: 0.66, blue: 0.3, alpha: 1) : NSColor(calibratedRed: 1, green: 0.42, blue: 0.45, alpha: 1)
}

let thaiDays = ["อา.", "จ.", "อ.", "พ.", "พฤ.", "ศ.", "ส."]

/// "พฤ. 14:00" (or just "16:30" today).
func limitResetText(_ d: Date) -> String {
    let time = clockTime.string(from: d)
    return Calendar.current.isDateInToday(d) ? time : "\(thaiDays[Calendar.current.component(.weekday, from: d) - 1]) \(time)"
}

/// "อีก 2 วัน 5 ชม." / "อีก 1 ชม. 20 นาที" / "อีก 12 นาที".
func limitCountdown(_ d: Date) -> String {
    let m = max(0, Int(d.timeIntervalSinceNow / 60))
    if m >= 1440 { return "อีก \(m / 1440) วัน \(m % 1440 / 60) ชม." }
    if m >= 60 { return "อีก \(m / 60) ชม. \(m % 60) นาที" }
    return "อีก \(m) นาที"
}

enum UsageLimits {
    static let file = baseDir.appendingPathComponent("limits.json")
    static let apiFile = baseDir.appendingPathComponent("limits-api.json")
    /// How long the API's numbers beat the status line's.
    static let apiFresh: TimeInterval = 15 * 60
    static let wrapper = baseDir.appendingPathComponent("statusline.sh")
    static let origJSON = baseDir.appendingPathComponent("statusline-orig.json")
    static let origCmd = baseDir.appendingPathComponent("statusline-orig.cmd")
    static var settings: URL { home.appendingPathComponent(".claude/settings.json").resolvingSymlinksInPath() }
    static var command: String { "bash \"\(wrapper.path)\"" }

    static let script = """
    #!/bin/bash
    # Claude Code status line wrapper, written by Angeling (menu: 📊 แสดง limit การใช้งาน).
    # Saves the status JSON so Angeling can read rate_limits, then runs your own status line, if any.
    # A new session has no rate_limits until its first reply, so that doesn't replace numbers already saved.
    DIR="$(cd "$(dirname "$0")" && pwd)"
    input=$(cat)
    has() { grep -Eq '"rate_limits"[[:space:]]*:[[:space:]]*[{][[:space:]]*"'; }
    if printf '%s' "$input" | has || ! has 2>/dev/null < "$DIR/limits.json"; then
      tmp=$(mktemp "$DIR/.limits.XXXXXX") && printf '%s' "$input" > "$tmp" && mv -f "$tmp" "$DIR/limits.json"
    fi
    if [ -s "$DIR/statusline-orig.cmd" ]; then
      printf '%s' "$input" | bash -c "$(cat "$DIR/statusline-orig.cmd")"
    fi

    """

    struct Failure: LocalizedError { let errorDescription: String? }

    /// What limits.json says now. Debug: ANGELING_LIMITS="62,40" (week,5h), "71" (week only), "none", "wait".
    static func read() -> LimitState { current().state }

    /// The limits and when they were saved: the API's while fresh, otherwise whichever source is newer.
    static func current() -> (state: LimitState, asOf: Date?) {
        let env = ProcessInfo.processInfo.environment
        if let fake = env["ANGELING_LIMITS"] { return (self.fake(fake), fakeAsOf()) }
        let fm = FileManager.default
        let api = windows(apiFile), status = windows(file)
        let apiDate = modified(apiFile), statusDate = modified(file)
        if let api, let d = apiDate, -d.timeIntervalSinceNow < apiFresh { return (api, d) }
        switch (api, status) {
        case let (a?, s?): return (apiDate ?? .distantPast) >= (statusDate ?? .distantPast) ? (a, apiDate) : (s, statusDate)
        case let (a?, nil): return (a, apiDate)
        case let (nil, s?): return (s, statusDate)
        default: return (fm.fileExists(atPath: file.path) || fm.fileExists(atPath: apiFile.path) ? .noData : .waiting, nil)
        }
    }

    /// Debug: ANGELING_LIMIT_AGE="900" makes faked limits that many minutes old.
    static func fakeAsOf() -> Date? {
        ProcessInfo.processInfo.environment["ANGELING_LIMIT_AGE"].flatMap(Double.init).map { Date().addingTimeInterval(-$0 * 60) }
    }

    /// A debug fake: "62,40" (week,5h), "62,40,50" (week,5h,Fable), "71" (week only), "none", "wait".
    static func fake(_ s: String) -> LimitState {
        if s == "none" { return .noData }
        if s == "wait" { return .waiting }
        let p = s.split(separator: ",").compactMap { Double($0) }
        let week = p.first.map { LimitWindow(used: $0, resetsAt: Date().addingTimeInterval(3 * 86400 + 5 * 3600)) }
        let five = p.count > 1 ? LimitWindow(used: p[1], resetsAt: Date().addingTimeInterval(80 * 60)) : nil
        let scoped = p.count > 2 ? [ScopedLimit(name: "Fable", window: LimitWindow(used: p[2], resetsAt: week?.resetsAt))] : []
        return .data(week: week, five: five, scoped: scoped)
    }

    /// The windows in one saved file, or nil when it has none.
    static func windows(_ url: URL) -> LimitState? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rl = root["rate_limits"] as? [String: Any] else { return nil }
        return state(rl)
    }

    /// {"seven_day": {"used_percentage": 62, "resets_at": 1793…}, "five_hour": {…}}, the status line's shape,
    /// plus our own "scoped": [{"name": "Fable", "used_percentage": 50, "resets_at": …}] from the usage API.
    static func state(_ rl: [String: Any]) -> LimitState? {
        func window(_ key: String) -> LimitWindow? { parse(rl[key]) }
        func parse(_ any: Any?) -> LimitWindow? {
            guard let w = any as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
            var reset: Date?
            if let n = w["resets_at"] as? NSNumber {
                let t = n.doubleValue
                reset = Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t)
            } else if let s = w["resets_at"] as? String {
                reset = isoDate(s)
            }
            // Past its reset and nothing newer yet: the window starts over.
            if let r = reset, r < Date() { return LimitWindow(used: 0, resetsAt: nil) }
            return LimitWindow(used: min(max(used, 0), 100), resetsAt: reset)
        }
        let week = window("seven_day"), five = window("five_hour")
        let scoped = (rl["scoped"] as? [[String: Any]] ?? []).compactMap { w in
            (w["name"] as? String).flatMap { name in parse(w).map { ScopedLimit(name: name, window: $0) } }
        }
        return week == nil && five == nil && scoped.isEmpty ? nil : .data(week: week, five: five, scoped: scoped)
    }

    private static func loadSettings() throws -> [String: Any] {
        guard let data = try? Data(contentsOf: settings), !data.isEmpty else { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(errorDescription: "อ่าน \(settings.path) ไม่ได้ (ไม่ใช่ JSON ที่ถูกต้อง)")
        }
        return obj
    }

    private static func saveSettings(_ root: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw Failure(errorDescription: "สร้าง settings.json ใหม่ไม่สำเร็จ") }
        let fm = FileManager.default
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let backup = URL(fileURLWithPath: settings.path + ".angeling-backup")
        if fm.fileExists(atPath: settings.path) {
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: settings, to: backup)
        }
        try data.write(to: settings, options: .atomic)
    }

    /// Whether settings.json still runs our wrapper (the user may have replaced it, or uninstalled).
    static func installed() -> Bool {
        guard let data = try? Data(contentsOf: settings),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return isOurs(root["statusLine"])
    }

    static func isOurs(_ statusLine: Any?) -> Bool {
        ((statusLine as? [String: Any])?["command"] as? String)?.contains("angeling-pet/statusline.sh") ?? false
    }

    /// Fetch the usage API and save it as limits-api.json, then call `done` (false after a 429, to back off).
    /// Reads the Keychain synchronously: call it off the main thread.
    static func fetchFromAPI(_ done: @escaping (Bool) -> Void) {
        guard let token = loginToken(), let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else { return done(true) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("claude-cli/2.1.0 (external, cli)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { cachedToken = nil }  // Claude Code renewed it; read the new one next time
            if status == 200, let data { save(data) }
            done(status != 429)
        }.resume()
    }

    /// {"five_hour": {"utilization": 2.0, "resets_at": "2026-11-02T12:20:00.37+00:00"}, "seven_day": {…},
    ///  "limits": [… {"kind": "weekly_scoped", "percent": 50, "resets_at": "…", "scope": {"model": {"display_name": "Fable"}}}]}
    private static func save(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var rl: [String: Any] = [:]
        func win(_ w: [String: Any], _ usedKey: String) -> [String: Any]? {
            guard let used = (w[usedKey] as? NSNumber)?.doubleValue else { return nil }
            var win: [String: Any] = ["used_percentage": used]
            // Resets come as e.g. 12:19:59.99, so round to the minute for the clock shown.
            if let s = w["resets_at"] as? String, let d = isoDate(s) { win["resets_at"] = Int((d.timeIntervalSince1970 / 60).rounded() * 60) }
            return win
        }
        for key in ["five_hour", "seven_day"] {
            if let w = root[key] as? [String: Any], let win = win(w, "utilization") { rl[key] = win }
        }
        // A model with a weekly limit of its own (Fable).
        let scoped: [[String: Any]] = (root["limits"] as? [[String: Any]] ?? []).compactMap { l in
            guard l["kind"] as? String == "weekly_scoped",
                  let name = ((l["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String,
                  var win = win(l, "percent") else { return nil }
            win["name"] = name
            return win
        }
        if !scoped.isEmpty { rl["scoped"] = scoped }
        write(rl, to: apiFile)
    }

    /// Save windows in the status line's shape, which `windows` reads back.
    static func write(_ rl: [String: Any], to url: URL) {
        guard !rl.isEmpty, let out = try? JSONSerialization.data(withJSONObject: ["rate_limits": rl]) else { return }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? out.write(to: url, options: .atomic)
    }

    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static let iso = ISO8601DateFormatter()

    /// "2026-11-02T12:20:00.372910+00:00": ISO8601DateFormatter doesn't take six fraction digits, so drop
    /// the fraction of a second before the zone. The rounding in `save` makes up for it.
    static func isoDate(_ s: String) -> Date? {
        iso.date(from: s.replacingOccurrences(of: #"\.\d+(?=(Z|[+-]\d{2}:?\d{2})$)"#, with: "", options: .regularExpression))
    }

    /// Kept until it expires or gets a 401, so the Keychain is read once per token, not every 5 minutes.
    private static var cachedToken: (token: String, expires: Date)?

    static let keychainService = "Claude Code-credentials"
    /// Claude Code's own OAuth client and token endpoint, the ones its CLI renews with.
    static let oauthClient = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!

    /// Claude Code's access token, from its Keychain item (macOS) or ~/.claude/.credentials.json.
    /// An expired Keychain token is renewed here and written back, the way Claude Code does it: the Claude desktop app
    /// signs in on its own and never renews the CLI's token, so without this the limits stop once it expires.
    static func loginToken() -> String? {
        if let c = cachedToken, c.expires > Date().addingTimeInterval(60) { return c.token }
        cachedToken = nil
        let keychain = Focus.output("/usr/bin/security", ["find-generic-password", "-s", keychainService, "-w"], timeout: 20)
        let sources: [(Data?, Bool)] = [(keychain.flatMap { $0.data(using: .utf8) }, true),
                                        (try? Data(contentsOf: home.appendingPathComponent(".claude/.credentials.json")), false)]
        for (data, inKeychain) in sources {
            guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let oauth = root["claudeAiOauth"] as? [String: Any], let token = oauth["accessToken"] as? String else { continue }
            let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? .distantFuture
            guard expires <= Date().addingTimeInterval(60) else {
                cachedToken = (token, expires)
                return token
            }
            return inKeychain ? renewLogin(root, oauth) : nil
        }
        return nil
    }

    /// Renew the login with its refresh token and save the new tokens to the same Keychain item, keeping every
    /// other field. Refresh tokens rotate, so the new one must be saved or Claude Code would have to sign in again.
    private static func renewLogin(_ root: [String: Any], _ oauth: [String: Any]) -> String? {
        guard let refresh = oauth["refreshToken"] as? String else { return nil }
        if let r = (oauth["refreshTokenExpiresAt"] as? NSNumber)?.doubleValue, r / 1000 < Date().timeIntervalSince1970 { return nil }
        var body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refresh,
                                   "client_id": oauth["clientId"] as? String ?? oauthClient]
        if let scopes = oauth["scopes"] as? [String], !scopes.isEmpty { body["scope"] = scopes.joined(separator: " ") }
        var req = URLRequest(url: tokenURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("claude-cli/2.1.0 (external, cli)", forHTTPHeaderField: "User-Agent")
        var reply: [String: Any]?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data { reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
            done.signal()
        }.resume()
        done.wait()
        guard let reply, let token = reply["access_token"] as? String,
              let lifetime = (reply["expires_in"] as? NSNumber)?.doubleValue else {
            FileHandle.standardError.write("Angeling: renewing Claude Code's login failed\n".data(using: .utf8)!)
            return nil
        }
        let now = Date().timeIntervalSince1970
        var fresh = oauth
        fresh["accessToken"] = token
        fresh["refreshToken"] = reply["refresh_token"] as? String ?? refresh
        fresh["expiresAt"] = Int64((now + lifetime) * 1000)
        if let r = (reply["refresh_token_expires_in"] as? NSNumber)?.doubleValue { fresh["refreshTokenExpiresAt"] = Int64((now + r) * 1000) }
        if let s = reply["scope"] as? String, !s.isEmpty { fresh["scopes"] = s.split(separator: " ").map(String.init) }
        var newRoot = root
        newRoot["claudeAiOauth"] = fresh
        if !saveKeychain(newRoot) {
            FileHandle.standardError.write("Angeling: saving Claude Code's renewed login to the Keychain failed\n".data(using: .utf8)!)
        }
        cachedToken = (token, Date(timeIntervalSince1970: now + lifetime))
        return token
    }

    /// Overwrite Claude Code's Keychain item, under the account it already has, through `security -i` on stdin
    /// (as Claude Code does) so the secret never shows in the process list.
    private static func saveKeychain(_ root: [String: Any]) -> Bool {
        guard let json = try? JSONSerialization.data(withJSONObject: root, options: [.withoutEscapingSlashes]),
              let attrs = Focus.output("/usr/bin/security", ["find-generic-password", "-s", keychainService], timeout: 20),
              let range = attrs.range(of: #""acct"<blob>="[^"\n]*""#, options: .regularExpression) else { return false }
        let account = String(attrs[range].dropFirst(#""acct"<blob>=""#.count).dropLast())
        let hex = json.map { String(format: "%02x", $0) }.joined()
        let line = "add-generic-password -U -a \"\(account)\" -s \"\(keychainService)\" -X \"\(hex)\"\n"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]
        let input = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        input.fileHandleForWriting.write(line.data(using: .utf8)!)
        try? input.fileHandleForWriting.close()
        p.waitUntilExit()
        // `security -i` exits 0 even when a command fails, so read the item back to be sure.
        let saved = Focus.output("/usr/bin/security", ["find-generic-password", "-s", keychainService, "-w"], timeout: 20)
        return saved.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { ($0["claudeAiOauth"] as? [String: Any])?["accessToken"] as? String } == (root["claudeAiOauth"] as? [String: Any])?["accessToken"] as? String
    }

    /// Rewrite the wrapper when an update changed it; settings.json already points at it.
    static func refreshWrapper() {
        guard installed(), (try? String(contentsOf: wrapper, encoding: .utf8)) != script else { return }
        try? script.write(to: wrapper, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
    }

    /// Point statusLine at the wrapper, keeping the user's own command to run after it.
    static func enable() throws {
        var root = try loadSettings()
        let fm = FileManager.default
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try script.write(to: wrapper, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        if isOurs(root["statusLine"]) { return }
        if let sl = root["statusLine"] as? [String: Any] {
            try JSONSerialization.data(withJSONObject: sl, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: origJSON, options: .atomic)
            try ((sl["command"] as? String) ?? "").write(to: origCmd, atomically: true, encoding: .utf8)
            var mine = sl
            mine["type"] = "command"
            mine["command"] = command
            root["statusLine"] = mine
        } else {
            try? fm.removeItem(at: origJSON)
            try? fm.removeItem(at: origCmd)
            root["statusLine"] = ["type": "command", "command": command]
        }
        try saveSettings(root)
    }

    /// Put the user's status line back (or remove ours). A status line they changed since is left alone.
    static func disable() throws {
        var root = try loadSettings()
        let fm = FileManager.default
        // limits.json stays: it only refreshes when a Claude Code status line redraws, so deleting it
        // left the limits blank after turning them back on until the next CLI session.
        defer {
            try? fm.removeItem(at: origJSON)
            try? fm.removeItem(at: origCmd)
        }
        guard isOurs(root["statusLine"]) else { return }
        if let d = try? Data(contentsOf: origJSON), let orig = try? JSONSerialization.jsonObject(with: d) {
            root["statusLine"] = orig
        } else {
            root.removeValue(forKey: "statusLine")
        }
        try saveSettings(root)
    }
}

/// Whose limits. Claude's come from UsageLimits; Codex and AGY (Antigravity CLI) each have their own source.
enum LimitProvider: String, CaseIterable {
    case claude, codex, agy
    var name: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .agy: return "AGY"
        }
    }
    /// Debug fake in ANGELING_LIMITS's format: ANGELING_CODEX_LIMITS, ANGELING_AGY_LIMITS.
    var fakeKey: String { self == .claude ? "ANGELING_LIMITS" : "ANGELING_\(rawValue.uppercased())_LIMITS" }
    var defaultsKey: String { self == .claude ? "showLimits" : "show\(name.capitalized)Limits" }

    /// The installed app's own icon (no brand artwork is shipped), or a drawn badge when it isn't installed.
    var icon: NSImage {
        if let cached = LimitProvider.icons[self] { return cached }
        let apps: [String] = {
            switch self {
            case .claude: return ["com.anthropic.claudefordesktop"]
            case .codex: return ["com.openai.codex", "com.openai.chat"]
            case .agy: return ["com.google.antigravity", "com.google.Antigravity"]
            }
        }()
        // A logo file of your own wins: ~/.claude/angeling-pet/icons/<claude|codex|agy>.{pdf,svg,png}.
        // A flat vector logo stays sharp at chip size, where an app icon's detail turns to mush.
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/angeling-pet/icons")
        let custom = ["pdf", "svg", "png"].lazy.compactMap { NSImage(contentsOf: dir.appendingPathComponent("\(self.rawValue).\($0)")) }.first
        let image = custom ?? apps.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            .map { NSWorkspace.shared.icon(forFile: $0.path) } ?? badge
        LimitProvider.icons[self] = image
        return image
    }
    private static var icons: [LimitProvider: NSImage] = [:]

    /// A rounded square in the provider's colour with a white symbol.
    private var badge: NSImage {
        let (top, bottom, symbol): (NSColor, NSColor, String) = {
            switch self {
            case .claude: return (NSColor(calibratedRed: 0.89, green: 0.52, blue: 0.4, alpha: 1), NSColor(calibratedRed: 0.8, green: 0.4, blue: 0.3, alpha: 1), "asterisk")
            case .codex: return (NSColor(white: 0.25, alpha: 1), NSColor(white: 0.05, alpha: 1), "chevron.left.forwardslash.chevron.right")
            case .agy: return (NSColor(calibratedRed: 0.3, green: 0.55, blue: 1, alpha: 1), NSColor(calibratedRed: 0.55, green: 0.3, blue: 0.95, alpha: 1), "sparkles")
            }
        }()
        return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
            let shape = NSBezierPath(roundedRect: r.insetBy(dx: 4, dy: 4), xRadius: 14, yRadius: 14)
            NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: -90)
            let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .bold).applying(.init(paletteColors: [.white]))
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                s.draw(in: NSRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
    }

    /// The limits and, where known, when they were saved (Codex's sources don't keep that so far).
    func read() -> (state: LimitState, asOf: Date?) {
        switch self {
        case .claude: return UsageLimits.current()
        case .codex: return (CodexLimits.read(), nil)
        case .agy: return AgyLimits.read()
        }
    }
    /// Off the main thread: may read the Keychain.
    func fetch(_ done: @escaping (Bool) -> Void) {
        switch self {
        case .claude: UsageLimits.fetchFromAPI(done)
        case .codex: CodexLimits.fetch(done)
        case .agy: AgyLimits.fetch(done)
        }
    }
}

/// Codex's 5-hour and weekly limits. Two sources:
/// - limits-codex.json: ChatGPT's usage API (what Codex's /status shows), with the token in ~/.codex/auth.json.
///   An expired token is skipped, not refreshed: Codex renews it the next time it runs.
/// - the newest session log in ~/.codex/sessions: Codex writes rate_limits there after each reply.
enum CodexLimits {
    static let apiFile = baseDir.appendingPathComponent("limits-codex.json")
    static var codexHome: URL {
        ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
    }

    static func read() -> LimitState {
        if let fake = ProcessInfo.processInfo.environment[LimitProvider.codex.fakeKey] { return UsageLimits.fake(fake) }
        let api = UsageLimits.windows(apiFile), apiDate = UsageLimits.modified(apiFile) ?? .distantPast
        if let api, -apiDate.timeIntervalSinceNow < UsageLimits.apiFresh { return api }
        if let log = latestLog(), api == nil || log.date > apiDate { return log.state }
        if let api { return api }
        return FileManager.default.fileExists(atPath: codexHome.appendingPathComponent("sessions").path) ? .noData : .waiting
    }

    /// One window from either source; the window's length says whether it is the 5-hour one or the week.
    private static func add(_ w: [String: Any]?, seconds: Double?, resetsAt: Any?, to rl: inout [String: Any]) {
        guard let used = (w?["used_percent"] as? NSNumber)?.doubleValue, let seconds else { return }
        var win: [String: Any] = ["used_percentage": used]
        if let r = resetsAt { win["resets_at"] = r }
        rl[seconds <= 6 * 3600 ? "five_hour" : "seven_day"] = win
    }

    static func fetch(_ done: @escaping (Bool) -> Void) {
        guard let (token, account) = loginToken(), let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else { return done(true) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let account { req.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id") }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("codex_cli_rs", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200, let data { save(data) }
            done(status != 429)
        }.resume()
    }

    /// {"rate_limit": {"primary_window": {"used_percent": 12, "limit_window_seconds": 18000, "reset_at": 1793…}, "secondary_window": {…}}}
    private static func save(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limit = root["rate_limit"] as? [String: Any] else { return }
        var rl: [String: Any] = [:]
        for key in ["primary_window", "secondary_window"] {
            let w = limit[key] as? [String: Any]
            add(w, seconds: (w?["limit_window_seconds"] as? NSNumber)?.doubleValue, resetsAt: w?["reset_at"], to: &rl)
        }
        UsageLimits.write(rl, to: apiFile)
    }

    /// The access token and account from auth.json, while the token's JWT hasn't expired.
    static func loginToken() -> (String, String?)? {
        guard let data = try? Data(contentsOf: codexHome.appendingPathComponent("auth.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any], let token = tokens["access_token"] as? String else { return nil }
        let parts = token.split(separator: ".")
        if parts.count == 3 {
            var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
            if let p = Data(base64Encoded: b64), let claims = try? JSONSerialization.jsonObject(with: p) as? [String: Any],
               let exp = (claims["exp"] as? NSNumber)?.doubleValue, exp < Date().timeIntervalSince1970 { return nil }
        }
        return (token, tokens["account_id"] as? String)
    }

    private static var logCache: (path: String, modified: Date, state: LimitState?)?

    /// The last rate_limits in the newest session log (sessions/YYYY/MM/DD/rollout-….jsonl), read every 3 s,
    /// so a log that hasn't changed isn't read again.
    static func latestLog() -> (state: LimitState, date: Date)? {
        let fm = FileManager.default
        var day = codexHome.appendingPathComponent("sessions")
        for _ in 0..<3 {
            guard let next = (try? fm.contentsOfDirectory(atPath: day.path))?.filter({ Int($0) != nil }).max() else { return nil }
            day.appendPathComponent(next)
        }
        let logs = ((try? fm.contentsOfDirectory(atPath: day.path)) ?? []).filter { $0.hasSuffix(".jsonl") }
            .map { day.appendingPathComponent($0) }
            .compactMap { url in UsageLimits.modified(url).map { (url, $0) } }
            .sorted { $0.1 > $1.1 }
        // A session that hasn't had a reply yet has none, so look a few sessions back.
        for (url, date) in logs.prefix(5) {
            let state: LimitState?
            if let c = logCache, c.path == url.path, c.modified == date {
                state = c.state
            } else {
                state = rateLimits(in: url)
                logCache = (url.path, date, state)
            }
            if let state { return (state, date) }
        }
        return nil
    }

    /// {"type":"event_msg","payload":{"type":"token_count",…,"rate_limits":{"limit_id":"codex","primary":{"used_percent":40,
    /// "window_minutes":300,"resets_at":1793…},"secondary":{…}}}}, searched from the end of the log's last 512 KB.
    private static func rateLimits(in url: URL) -> LimitState? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 512 * 1024 ? size - 512 * 1024 : 0)
        guard let data = try? fh.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let limits = (obj["payload"] as? [String: Any])?["rate_limits"] as? [String: Any],
                  (limits["limit_id"] as? String ?? "codex") == "codex" else { continue }
            var rl: [String: Any] = [:]
            for key in ["primary", "secondary"] {
                let w = limits[key] as? [String: Any]
                add(w, seconds: (w?["window_minutes"] as? NSNumber).map { $0.doubleValue * 60 }, resetsAt: w?["resets_at"], to: &rl)
            }
            if let s = UsageLimits.state(rl) { return s }
        }
        return nil
    }
}

/// AGY's (Antigravity CLI's) 5-hour and weekly limits, saved as limits-agy.json. Asked of AGY itself (`agy usage
/// --json`), so a change in Google's quota API is AGY's to follow; the API read directly is only the fallback.
/// Its login token is in the Keychain (service "gemini", account "antigravity"); like Claude's, it is only read.
enum AgyLimits {
    static let apiFile = baseDir.appendingPathComponent("limits-agy.json")
    static let tokenFile = home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")

    /// The limits and when they were saved, so numbers that stopped updating (AGY not run, its API changed) show their age.
    static func read() -> (state: LimitState, asOf: Date?) {
        if let fake = ProcessInfo.processInfo.environment[LimitProvider.agy.fakeKey] { return (UsageLimits.fake(fake), UsageLimits.fakeAsOf()) }
        if let s = UsageLimits.windows(apiFile) { return (s, UsageLimits.modified(apiFile)) }
        return (FileManager.default.fileExists(atPath: apiFile.path) ? .noData : .waiting, nil)
    }

    /// AGY itself talks to the "daily" host, which is where its usage is counted. The other host answers 200 too, but
    /// with per-model buckets that have no windows and don't count what AGY used, so it is only a fallback.
    static let hosts = ["daily-cloudcode-pa.googleapis.com", "cloudcode-pa.googleapis.com"]

    /// AGY's own answer when it gives one; otherwise the API, read directly.
    static func fetch(_ done: @escaping (Bool) -> Void) {
        if let rl = fromCLI() {
            if !rl.isEmpty { UsageLimits.write(rl, to: apiFile) }
            return done(true)
        }
        fetchFromAPI(done)
    }

    /// Where AGY's installer puts `agy`, then Homebrew's prefixes.
    static var cli: String? {
        [home.appendingPathComponent(".local/bin/agy").path, "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    private static var lastCLIRun = Date.distantPast

    /// `agy usage --json`, AGY's own reading of its quota: {"command": {"data": {"groups": [{"name": "Gemini Models",
    /// "buckets": [{"window": "weekly", "remaining_fraction": 0.71, "reset_time": "2026-12-20T04:33:44Z"}, {"window":
    /// "5h", …}]}, …]}}}. Each group of models has its own windows; the most used one counts. A bucket without
    /// remaining_fraction is one AGY itself shows as "quota info unavailable", so it is left out.
    /// Each run starts AGY's language server for a few seconds, so with no `agy` running it runs every 15 minutes
    /// (an empty result: nothing to write) instead of every 5. `--log-file` keeps the runs out of AGY's own logs.
    /// Nil when AGY can't answer: not installed, not logged in (it could open a browser to log in), or an error.
    private static func fromCLI() -> [String: Any]? {
        guard let cli, hasLogin() else { return nil }
        let busy = Focus.output("/usr/bin/pgrep", ["-x", "agy"], timeout: 10).map { !$0.isEmpty } ?? true
        if !busy, -lastCLIRun.timeIntervalSinceNow < 15 * 60, FileManager.default.fileExists(atPath: apiFile.path) { return [:] }
        guard let out = Focus.output(cli, ["--log-file", "/dev/null", "usage", "--json"], timeout: 60),
              let root = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let groups = ((root["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]]
        else { return nil }
        var rl: [String: Any] = [:]
        for bucket in groups.flatMap({ $0["buckets"] as? [[String: Any]] ?? [] }) {
            guard let key = ["5h": "five_hour", "weekly": "seven_day"][bucket["window"] as? String ?? ""],
                  let left = bucket["remaining_fraction"] as? NSNumber else { continue }
            keep(window(["remainingFraction": left, "resetTime": bucket["reset_time"] ?? ""]), as: key, in: &rl)
        }
        guard !rl.isEmpty else { return nil }
        lastCLIRun = Date()
        return rl
    }

    /// A saved login, expired or not: `agy usage` renews an expired one itself.
    private static func hasLogin() -> Bool {
        FileManager.default.fileExists(atPath: tokenFile.path)
            || !(Focus.output("/usr/bin/security", ["find-generic-password", "-s", "gemini", "-a", "antigravity"], timeout: 20) ?? "").isEmpty
    }

    /// The quota summary covers only the Claude and GPT models for a client other than AGY; the Gemini models' window
    /// comes from the model list AGY fetches. Both are saved together, the most used of each window counting.
    private static func fetchFromAPI(_ done: @escaping (Bool) -> Void) {
        guard let token = loginToken() else { return done(true) }
        summary(token, hosts[...]) { summary, status in
            if status == 401 { cachedToken = nil; return done(true) }
            if status == 429 { return done(false) }
            geminiWindow(token) { gemini in
                var rl = summary
                if let (key, win) = gemini { keep(win, as: key, in: &rl) }
                UsageLimits.write(rl, to: apiFile)
                done(true)
            }
        }
    }

    private static func request(_ host: String, _ method: String, _ token: String) -> URLRequest? {
        guard let url = URL(string: "https://\(host)/v1internal:\(method)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.httpBody = Data("{}".utf8)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("antigravity", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Asks each host in turn until one answers with windows; stops early on a 401 or 429, whose status it passes on.
    private static func summary(_ token: String, _ hosts: ArraySlice<String>, _ done: @escaping ([String: Any], Int) -> Void) {
        guard let host = hosts.first, let req = request(host, "retrieveUserQuotaSummary", token) else { return done([:], 0) }
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 429 { return done([:], status) }
            if status == 200, let data, let rl = windows(data), !rl.isEmpty { return done(rl, status) }
            summary(token, hosts.dropFirst(), done)
        }.resume()
    }

    /// {"groups": [{"displayName": "Claude and GPT models", "buckets": [{"window": "weekly", "remainingFraction": 0.8,
    /// "resetTime": "2026-11-10T09:42:52Z"}, {"window": "5h", …}]}]}. Each group of models has its own windows; the
    /// most used one counts. A remainingFraction of 0 is left out of the JSON.
    private static func windows(_ data: Data) -> [String: Any]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = root["groups"] as? [[String: Any]] else { return nil }
        var rl: [String: Any] = [:]
        for bucket in groups.flatMap({ $0["buckets"] as? [[String: Any]] ?? [] }) {
            guard let key = ["5h": "five_hour", "weekly": "seven_day"][bucket["window"] as? String ?? ""] else { continue }
            keep(window(bucket), as: key, in: &rl)
        }
        return rl
    }

    /// {"remainingFraction": 0.93, "resetTime": "2026-12-17T15:45:29Z"} as a saved window.
    private static func window(_ quota: [String: Any]) -> [String: Any] {
        let used = (1 - ((quota["remainingFraction"] as? NSNumber)?.doubleValue ?? 0)) * 100
        var win: [String: Any] = ["used_percentage": used]
        // An unused window's reset time just moves along with the clock, so it isn't shown.
        if used > 0, let s = quota["resetTime"] as? String, let d = UsageLimits.isoDate(s) { win["resets_at"] = Int(d.timeIntervalSince1970) }
        return win
    }

    /// Keeps the more used of `win` and the window already saved under `key`.
    private static func keep(_ win: [String: Any], as key: String, in rl: inout [String: Any]) {
        let used = win["used_percentage"] as? Double ?? 0
        if let had = (rl[key] as? [String: Any])?["used_percentage"] as? Double, had >= used { return }
        rl[key] = win
    }

    /// {"models": {"gemini-3-flash": {"modelProvider": "MODEL_PROVIDER_GOOGLE", "quotaInfo": {"remainingFraction":
    /// 0.93, "resetTime": "…"}}, …}}: the Gemini models share one quota, which names no window. It starts at first
    /// use and has so far reset five hours later, so a reset within five hours counts as the 5-hour window and a
    /// later one as the week's. Nil when no Gemini model has been used.
    private static func geminiWindow(_ token: String, _ done: @escaping ((String, [String: Any])?) -> Void) {
        guard let req = request(hosts[0], "fetchAvailableModels", token) else { return done(nil) }
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = root["models"] as? [String: [String: Any]] else { return done(nil) }
            let wins = models.values
                .filter { $0["modelProvider"] as? String == "MODEL_PROVIDER_GOOGLE" }
                .compactMap { ($0["quotaInfo"] as? [String: Any]).map(window) }
            guard let win = wins.max(by: { ($0["used_percentage"] as? Double ?? 0) < ($1["used_percentage"] as? Double ?? 0) }),
                  win["used_percentage"] as? Double ?? 0 > 0 else { return done(nil) }
            let reset = (win["resets_at"] as? Int).map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? .distantFuture
            done((reset.timeIntervalSinceNow <= 5 * 3600 + 600 ? "five_hour" : "seven_day", win))
        }.resume()
    }

    private static var cachedToken: (token: String, expires: Date, stamp: String)?

    /// Changes whenever AGY saves a login, so logging in again or into another account drops the cached token at
    /// once instead of reading the old account for up to an hour: the Keychain item's modification date (its
    /// attributes only, not the secret) and the token file's.
    private static func loginStamp() -> String {
        let item = Focus.output("/usr/bin/security", ["find-generic-password", "-s", "gemini", "-a", "antigravity"], timeout: 20)?
            .split(separator: "\n").first { $0.contains("\"mdat\"") }.map(String.init) ?? ""
        let file = (try? FileManager.default.attributesOfItem(atPath: tokenFile.path))?[.modificationDate] as? Date
        return item + "|" + (file.map { "\($0.timeIntervalSince1970)" } ?? "")
    }

    /// {"token": {"access_token": "…", "expiry": "2026-11-03T17:36:17.84+07:00", …}}, which go-keyring stores as
    /// "go-keyring-base64:…". An expired token is skipped: AGY renews it the next time it runs.
    static func loginToken() -> String? {
        let stamp = loginStamp()
        if let c = cachedToken, c.expires > Date(), c.stamp == stamp { return c.token }
        cachedToken = nil
        var stored = Focus.output("/usr/bin/security", ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"], timeout: 20)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = stored, s.hasPrefix("go-keyring-base64:") {
            stored = Data(base64Encoded: String(s.dropFirst("go-keyring-base64:".count))).flatMap { String(data: $0, encoding: .utf8) }
        }
        for data in [stored.flatMap { $0.data(using: .utf8) }, try? Data(contentsOf: tokenFile)] {
            guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let t = root["token"] as? [String: Any], let token = t["access_token"] as? String else { continue }
            let expires = (t["expiry"] as? String).flatMap(UsageLimits.isoDate) ?? .distantFuture
            guard expires > Date() else { continue }
            cachedToken = (token, expires, stamp)
            return token
        }
        return nil
    }
}

/// The limits under the pet while the bubble doesn't show them. Under the pet a power bar: two outlined
/// pills (outline optional) with a 2 px gap, the thicker week on top and the 5-hour window under it, or one pill
/// when there is only one window; under the bar a small dark
/// label with both numbers, "5 ชม. 60%  ·  สัปดาห์ 38%". `style` picks "bar", "text" or "both";
/// `barScale` picks "small", "medium" or "large" (see `dims`).
final class LimitBar: NSView {
    var text = NSAttributedString()
    var week: LimitWindow?
    var five: LimitWindow?
    /// Per-model weekly windows (Fable): thin pills above the week's.
    var scoped: [LimitWindow] = []
    var remaining = false
    var style = "both"
    var outline = true
    var barScale = "small"
    /// "chip" style: the provider's icon and one number in a small pill, laid side by side with the others.
    var icon: NSImage?
    var chipUsed: Double?
    var isChip: Bool { style == "chip" }
    /// A panel that isn't key shows no tooltips, so a hovered chip widens to show every window itself.
    var hoverText: NSAttributedString?
    var onHover: (() -> Void)?
    private var hovering = false
    private var chipText: NSAttributedString { hovering ? hoverText ?? text : text }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with e: NSEvent) { hovering = true; onHover?() }
    override func mouseExited(with e: NSEvent) { hovering = false; onHover?() }
    /// Width, week pill, 5-hour pill, and the single pill's height when only one window shows.
    private var dims: (width: CGFloat, week: CGFloat, five: CGFloat, single: CGFloat) {
        switch barScale {
        case "large": return (72, 7, 5, 8)
        case "medium": return (56, 5, 4, 6)
        default: return (40, 4, 3, 4)
        }
    }
    var barSize: NSSize {
        let d = dims
        let pills = self.pills
        return NSSize(width: d.width, height: pills.count > 1 ? pills.reduce(-2) { $0 + $1.height + 2 } : d.single)
    }
    /// The pills from the bottom up: 5-hour, week, then one per model.
    private var pills: [(window: LimitWindow, height: CGFloat)] {
        let d = dims
        return (five.map { [($0, d.five)] } ?? []) + (week.map { [($0, d.week)] } ?? []) + scoped.map { ($0, d.five) }
    }
    /// No numbers yet (waiting / no data): only the label, which says so.
    var hasBar: Bool { style != "text" && !isChip && !pills.isEmpty }
    var hasText: Bool { style != "bar" || !hasBar }
    var textSize: NSSize { NSSize(width: ceil(text.size().width) + 12, height: 16) }
    private let chipIcon: CGFloat = 16
    var size: NSSize {
        if isChip { return NSSize(width: ceil(chipText.size().width) + (icon == nil ? 12 : chipIcon + 13), height: 20) }
        let t = hasText ? textSize : .zero
        let b = hasBar ? barSize : .zero
        return NSSize(width: max(t.width, b.width), height: t.height + b.height + (hasBar && hasText ? 3 : 0))
    }
    override func draw(_ dirtyRect: NSRect) {
        let sz = size
        if isChip { drawChip(NSRect(origin: .zero, size: sz)); return }
        if hasBar {
            let b = barSize
            drawBar(NSRect(x: round((sz.width - b.width) / 2), y: sz.height - b.height, width: b.width, height: b.height))
        }
        if hasText {
            let t = textSize
            let r = NSRect(x: round((sz.width - t.width) / 2), y: 0, width: t.width, height: t.height)
            NSColor(white: 0, alpha: 0.55).setFill()
            NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            let ts = text.size()
            text.draw(at: NSPoint(x: r.minX + round((r.width - ts.width) / 2), y: round((r.height - ts.height) / 2)))
        }
    }
    private func drawChip(_ r: NSRect) {
        // Dark like the label; tinted orange / red once the window is past 60% / 85% used.
        let used = chipUsed ?? 0
        (used < 60 ? NSColor(white: 0, alpha: 0.55)
            : used <= 85 ? NSColor(calibratedRed: 0.55, green: 0.3, blue: 0.05, alpha: 0.85)
            : NSColor(calibratedRed: 0.55, green: 0.1, blue: 0.12, alpha: 0.85)).setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        var x: CGFloat = 6
        if let icon {
            // Exactly 16 pt on whole pixels: macOS app icons have a hand-tuned 16 px (and 32 px @2x) version,
            // which stays sharp; any other size, or a half-pixel offset, gets resampled and looks blurry.
            let dest = NSRect(x: 3, y: floor((r.height - chipIcon) / 2), width: chipIcon, height: chipIcon)
            var proposed = dest
            let ctx = NSGraphicsContext.current
            if let cg = icon.cgImage(forProposedRect: &proposed, context: ctx, hints: nil), let c = ctx?.cgContext {
                c.interpolationQuality = .high
                c.draw(cg, in: dest)
            } else {
                icon.draw(in: dest)
            }
            x = 3 + chipIcon + 4
        }
        let t = chipText, ts = t.size()
        t.draw(at: NSPoint(x: x, y: round((r.height - ts.height) / 2)))
    }

    private func drawBar(_ r: NSRect) {
        // One pill per window: a dark track with a light outline, filled in the window's colour.
        func pill(_ w: LimitWindow?, y: CGFloat, h: CGFloat) {
            guard let w else { return }
            let track = NSRect(x: r.minX, y: y, width: r.width, height: h)
            let shape = NSBezierPath(roundedRect: track, xRadius: h / 2, yRadius: h / 2)
            NSColor(white: 0.08, alpha: 0.9).setFill()
            shape.fill()
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            let share = remaining ? 100 - w.used : w.used
            // The mockup's stronger colours: the label's lighter ones look washed out as a fill.
            (w.used < 60 ? NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.94, alpha: 1)
                : w.used <= 85 ? NSColor(calibratedRed: 0.95, green: 0.6, blue: 0.23, alpha: 1)
                : NSColor(calibratedRed: 1, green: 0.48, blue: 0.48, alpha: 1)).setFill()
            NSRect(x: track.minX, y: y, width: round(track.width * CGFloat(share / 100)), height: h).fill()
            NSGraphicsContext.restoreGraphicsState()
            guard outline else { return }
            NSColor(white: 1, alpha: 0.35).setStroke()
            let edge = NSBezierPath(roundedRect: track.insetBy(dx: 0.5, dy: 0.5), xRadius: h / 2 - 0.5, yRadius: h / 2 - 0.5)
            edge.lineWidth = 1
            edge.stroke()
        }
        let pills = self.pills
        if pills.count > 1 {
            var y = r.minY
            for p in pills {
                pill(p.window, y: y, h: p.height)
                y += p.height + 2
            }
        } else {
            pill(pills.first?.window, y: r.minY, h: r.height)
        }
    }
}

// MARK: - Activity rows + bubble

/// Pointer for clickable things: the Ragnarok cursor in the Ragnarok theme, a pointing hand otherwise.
/// Returns whether it took the Ragnarok cursor, so the exit releases the same one even if the theme changed.
func pointerEntered() -> Bool {
    if theme.ragnarok { ROCursor.enter(); return true }
    NSCursor.pointingHand.set()
    return false
}
func pointerExited(_ ro: Bool) { if ro { ROCursor.exit() } else { NSCursor.arrow.set() } }

final class RowView: NSView {
    let label = NSTextField(wrappingLabelWithString: "")
    var onClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    /// Set on a session's row, so the message field can find the row it belongs under.
    var sessionID: String?
    private var hovering = false { didSet { needsDisplay = true } }

    var accent: NSColor? { didSet { needsDisplay = true } }
    /// Slowly pulse the accent border (rows that need you now).
    var pulse = false { didSet { syncPulse() } }
    private var pulseTimer: Timer?

    private func syncPulse() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        guard pulse, window != nil else { return }
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.needsDisplay = true }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); syncPulse() }

    /// `footer` reserves room under the text for buttons (see `addButtons`).
    init(text: NSAttributedString, width: CGFloat, clickable: Bool, footer: CGFloat = 0) {
        super.init(frame: .zero)
        label.attributedStringValue = text
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        label.preferredMaxLayoutWidth = width - 16
        // The cell's own measure: fittingSize calls a line that only just overflows a single line, and it got clipped.
        let h = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width - 16, height: 10_000)).height ?? label.fittingSize.height)
        frame = NSRect(x: 0, y: 0, width: width, height: h + 10 + footer)
        label.frame = NSRect(x: 8, y: 5 + footer, width: width - 16, height: h)
        addSubview(label)
        if clickable {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point), hit is PillButton || hit is IconButton { return hit }
        return frame.contains(point) && (onClick != nil || onRightClick != nil) ? self : super.hitTest(point)
    }

    static let buttonRow: CGFloat = 30
    /// Lays buttons out in rows along the bottom, each row sharing the width. Reserve
    /// `buttonRow` points of footer per row.
    func addButtons(_ rows: [[PillButton]], height: CGFloat = 24) {
        let gap: CGFloat = 6, inset: CGFloat = 8
        for (k, buttons) in rows.enumerated() {
            let y = 6 + CGFloat(rows.count - 1 - k) * Self.buttonRow
            let w = (bounds.width - inset * 2 - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
            for (i, b) in buttons.enumerated() {
                b.frame = NSRect(x: inset + CGFloat(i) * (w + gap), y: y, width: w, height: height)
                addSubview(b)
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        if let a = accent {
            // 0…1 on a 1.6 s cycle while pulsing; steady otherwise.
            let p = pulse ? (1 - cos(Date().timeIntervalSinceReferenceDate * 2 * .pi / 1.6)) / 2 : 1
            if theme.ragnarok {
                // Flat tint with a bar on the left, like a selected line in a Ragnarok list.
                (hovering ? theme.hover : a.withAlphaComponent(0.12 + (pulse ? 0.1 * p : 0))).setFill()
                bounds.fill()
                a.withAlphaComponent(pulse ? 0.45 + 0.55 * p : 1).setFill()
                NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
                return
            }
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), xRadius: theme.minimal ? 10 : 8, yRadius: theme.minimal ? 10 : 8)
            if theme.minimal {
                // A tint only, no frame.
                a.withAlphaComponent((hovering ? 0.2 : 0.13) + (pulse ? 0.1 * p : 0)).setFill()
                path.fill()
                return
            }
            a.withAlphaComponent((hovering ? 0.22 : 0.1) + (pulse ? 0.08 * p : 0)).setFill()
            path.fill()
            a.withAlphaComponent(pulse ? 0.35 + 0.65 * p : 1).setStroke()
            path.lineWidth = pulse ? 1.5 + p : 1.5
            path.stroke()
            return
        }
        guard hovering else { return }
        theme.hover.setFill()
        if theme.ragnarok { bounds.fill(); return }
        NSBezierPath(roundedRect: bounds, xRadius: theme.minimal ? 10 : 8, yRadius: theme.minimal ? 10 : 8).fill()
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; roCursor = pointerEntered() }
    override func mouseExited(with e: NSEvent) { hovering = false; pointerExited(roCursor) }
    private var roCursor = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick?() }
    }
    override func rightMouseDown(with e: NSEvent) { onRightClick?(e) }
}

/// A small rounded button for rows in the bubble. The panel never becomes key, so this
/// takes the first click itself instead of relying on NSButton.
final class PillButton: NSView {
    let title: String
    let color: NSColor
    var filled: Bool { didSet { needsDisplay = true } }
    /// Left-aligned text, for answer choices that read as a list.
    var leading = false
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var roCursor = false

    init(_ title: String, color: NSColor, filled: Bool) {
        self.title = title
        self.color = color
        self.filled = filled
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = theme.ragnarok ? 3 : r.height / 2
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        let boost: CGFloat = pressed ? 0.25 : hovering ? 0.12 : 0
        if filled {
            color.blended(withFraction: boost, of: .black)?.setFill()
            path.fill()
        } else {
            color.withAlphaComponent(0.12 + boost).setFill()
            path.fill()
            color.setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }
        let para = NSMutableParagraphStyle()
        para.alignment = leading ? .left : .center
        para.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: filled ? NSColor.white : color, .paragraphStyle: para])
        let h = ceil(text.size().height)
        text.draw(with: NSRect(x: 10, y: (bounds.height - h) / 2, width: bounds.width - 20, height: h),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hovering = true; roCursor = pointerEntered() }
    override func mouseExited(with e: NSEvent) { hovering = false; pointerExited(roCursor) }
    override func mouseDown(with e: NSEvent) { pressed = true }
    override func mouseUp(with e: NSEvent) {
        pressed = false
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick?() }
    }
}

/// A small symbol button in a row's top right corner (the speech bubble that opens a session's message field).
final class IconButton: NSView {
    let symbol: String
    var active = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    private var roCursor = false

    init(symbol: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let tint = active ? theme.running : theme.minimal ? theme.secondary : theme.project
        if hovering || active {
            tint.withAlphaComponent(active ? 0.18 : 0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: theme.ragnarok ? 3 : 6, yRadius: theme.ragnarok ? 3 : 6).fill()
        }
        guard let img = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) else { return }
        let tinted = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        let sz = tinted.size
        tinted.draw(in: NSRect(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2, width: sz.width, height: sz.height),
                    from: .zero, operation: .sourceOver, fraction: hovering || active ? 1 : 0.75)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hovering = true; roCursor = pointerEntered() }
    override func mouseExited(with e: NSEvent) { hovering = false; pointerExited(roCursor) }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick?() }
    }
}

/// The one-line field under a session's row for typing it a message: Return sends, Esc closes.
/// It lives in the bubble rather than in the row, so it keeps its text and the keyboard while rows are rebuilt.
final class ChatInput: NSView, NSTextFieldDelegate {
    static let height: CGFloat = 24
    let field = NSTextField()
    var onSend: ((String) -> Void)?
    var onCancel: (() -> Void)?

    init() {
        super.init(frame: .zero)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Colours follow the theme, which can change while the field is open.
    func style() {
        field.textColor = theme.text
        field.placeholderAttributedString = NSAttributedString(string: "พิมพ์ถึง Claude แล้วกด Return · Esc ปิด", attributes: [
            .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: theme.secondary])
        needsDisplay = true
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        field.frame = NSRect(x: 9, y: (s.height - 17) / 2, width: s.width - 18, height: 17)
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = theme.ragnarok ? 3 : r.height / 2
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        (theme.ragnarok ? NSColor.white : theme.bubbleFill).setFill()
        path.fill()
        theme.running.setStroke()
        path.lineWidth = 1.2
        path.stroke()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { NSSound.beep() } else { onSend?(text) }
            return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) { onCancel?(); return true }
        return false
    }
}

/// The pet's window. It takes the keyboard only while a message is being typed in the bubble;
/// being a non-activating panel, it does so without bringing Angeling in front of your app.
final class PetPanel: NSPanel {
    var typing = false
    override var canBecomeKey: Bool { typing }
}

// Swift 6.2 ships with the macOS 26 SDK; source builds on older tools keep the plain fallback.
#if compiler(>=6.2)
@available(macOS 26, *)
final class GlassBackground: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil } // clicks belong to the bubble
}
#endif

final class BubbleView: NSView {
    var onClick: (() -> Void)?
    /// Liquid Glass behind the rows (macOS 26+). The system shapes it, so it has no tail.
    private var glass: NSView?
    private var glassFrame: NSRect { NSRect(x: 0, y: tail, width: bounds.width, height: bounds.height - tail) }

    func syncGlass() {
        #if compiler(>=6.2)
        guard #available(macOS 26, *) else { return }
        glass?.removeFromSuperview()
        glass = nil
        guard let tint = theme.glassTint else { return }
        let g = GlassBackground(frame: glassFrame)
        g.cornerRadius = 16   // rows are 10 and inset 6, so the corners stay concentric
        g.tintColor = tint
        addSubview(g, positioned: .below, relativeTo: nil)
        glass = g
        #endif
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); glass?.frame = glassFrame }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { onClick?() }
    let tail: CGFloat = 9
    let pad: CGFloat = 6
    /// Ragnarok's window title bar sits above the rows.
    var titleBar: CGFloat { theme.ragnarok ? 18 : 0 }

    /// Stays above the rows through every rebuild (the message field); never re-added, so it keeps the keyboard.
    weak var overlay: NSView?

    /// Lays the rows out top-to-bottom and returns the bubble size.
    func set(rows: [RowView], width: CGFloat) -> NSSize {
        subviews.filter { $0 is RowView }.forEach { $0.removeFromSuperview() }
        let gap: CGFloat = 4
        let inner = rows.reduce(0) { $0 + $1.frame.height } + gap * CGFloat(max(0, rows.count - 1))
        let h = inner + pad * 2 + tail + titleBar
        var y = h - titleBar - pad
        for r in rows {
            y -= r.frame.height
            r.frame.origin = NSPoint(x: pad, y: y)
            if let overlay, overlay.superview === self { addSubview(r, positioned: .below, relativeTo: overlay) } else { addSubview(r) }
            y -= gap
        }
        return NSSize(width: width, height: h)
    }

    /// One outline with the tail built into the bottom edge: a separate tail shape leaves the
    /// body's edge drawn across its base and a darker seam where the translucent fills overlap.
    private func outline(_ body: NSRect, radius r: CGFloat, tailHalf w: CGFloat) -> NSBezierPath {
        let mid = bounds.midX
        let path = NSBezierPath()
        path.move(to: NSPoint(x: body.minX + r, y: body.minY))
        path.line(to: NSPoint(x: mid - w, y: body.minY))
        path.line(to: NSPoint(x: mid, y: 1))
        path.line(to: NSPoint(x: mid + w, y: body.minY))
        path.appendArc(from: NSPoint(x: body.maxX, y: body.minY), to: NSPoint(x: body.maxX, y: body.maxY), radius: r)
        path.appendArc(from: NSPoint(x: body.maxX, y: body.maxY), to: NSPoint(x: body.minX, y: body.maxY), radius: r)
        path.appendArc(from: NSPoint(x: body.minX, y: body.maxY), to: NSPoint(x: body.minX, y: body.minY), radius: r)
        path.appendArc(from: NSPoint(x: body.minX, y: body.minY), to: NSPoint(x: mid, y: body.minY), radius: r)
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        guard glass == nil else { return }
        let body = NSRect(x: 1, y: tail, width: bounds.width - 2, height: bounds.height - tail - 1)
        if theme.ragnarok { drawRagnarokWindow(body); return }
        let path = outline(body, radius: theme.minimal ? 14 : 12, tailHalf: 8)
        theme.bubbleFill.setFill()
        path.fill()
        theme.bubbleStroke.setStroke()
        path.lineWidth = theme.minimal ? 1 : 1.5
        path.stroke()
    }

    /// Grey window with a blue gradient title bar and a white list box, as in Ragnarok Online.
    private func drawRagnarokWindow(_ body: NSRect) {
        let path = outline(body, radius: 4, tailHalf: 7)
        theme.bubbleFill.setFill()
        path.fill()

        let bar = NSRect(x: body.minX, y: body.maxY - titleBar, width: body.width, height: titleBar)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4).addClip()
        NSGradient(colors: [hex(0xb4c3dc), hex(0xa9c4ec), hex(0x8296c6), hex(0x93a3d0), hex(0xb9c6e2)])?.draw(in: bar, angle: 90)
        hex(0x8d9ab8).setFill()
        NSRect(x: bar.minX, y: bar.minY, width: bar.width, height: 1).fill()
        NSGraphicsContext.restoreGraphicsState()

        // Round badge at the left of the title, then the title in white with a dark outline.
        let dot = NSRect(x: bar.minX + 5, y: bar.midY - 4.5, width: 9, height: 9)
        hex(0xf4f6fb).setFill()
        NSBezierPath(ovalIn: dot).fill()
        hex(0x4a5d86).setStroke()
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.stroke()
        hex(0x6c86bd).setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: 3, dy: 3)).fill()
        let font = NSFont.boldSystemFont(ofSize: 11)
        let shade = NSAttributedString(string: "Angeling", attributes: [.font: font, .foregroundColor: hex(0x26324d)])
        let title = NSAttributedString(string: "Angeling", attributes: [.font: font, .foregroundColor: NSColor.white])
        let at = NSPoint(x: dot.maxX + 5, y: bar.midY - title.size().height / 2)
        shade.draw(at: NSPoint(x: at.x + 1, y: at.y - 1))
        title.draw(at: at)

        // White list box behind the rows.
        let list = NSRect(x: body.minX + 3, y: body.minY + 3, width: body.width - 6, height: body.height - titleBar - 6)
        NSColor.white.setFill()
        list.fill()
        hex(0xc8c8c8).setStroke()
        NSBezierPath(rect: list.insetBy(dx: 0.5, dy: 0.5)).stroke()

        theme.bubbleStroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// Ragnarok Online emote (animated GIF from iRO wiki) that pops up beside the pet.
final class EmoteView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil } // never steal clicks
}

let emoteDir = baseDir.appendingPathComponent("emotes")
// Ragnarok level-up jingle (fetched by install.sh); used as the reminder chime when present.
let levelUpSound = baseDir.appendingPathComponent("sounds/levelup.mp3")
func alarmSound(_ name: String) -> NSSound? {
    name == "levelup" ? NSSound(contentsOf: levelUpSound, byReference: false) : (NSSound(named: name)?.copy() as? NSSound)
}
let emoteImages: [String: NSImage] = {
    var m: [String: NSImage] = [:]
    for n in ["lv", "heh", "swt", "wah", "omg", "slur"] {
        if let i = NSImage(contentsOf: emoteDir.appendingPathComponent("\(n).gif")) { m[n] = i }
    }
    return m
}()

// Little red count shown on the pet while the activity bubble is hidden (like Codex's badge).
// Small pill beside the pet that hides / shows the activity bubble.
final class ToggleButton: NSView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var shown = true { didSet { needsDisplay = true; toolTip = shown ? "ซ่อนกิจกรรม" : "แสดงกิจกรรม" } }
    private var hovering = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick?() }
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; roCursor = pointerEntered(); onHover?(true) }
    override func mouseExited(with e: NSEvent) { hovering = false; pointerExited(roCursor); onHover?(false) }
    private var roCursor = false

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        if theme.id != "classic" {
            theme.bubbleFill.setFill()
            path.fill()
            if hovering { theme.hover.setFill(); path.fill() }
        } else {
            NSColor(calibratedRed: 1, green: hovering ? 0.9 : 0.97, blue: hovering ? 0.92 : 0.96, alpha: 0.95).setFill()
            path.fill()
        }
        theme.bubbleStroke.setStroke()
        path.lineWidth = 1.2
        path.stroke()
        let name = shown ? "eye.slash" : "text.bubble"
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
            let tinted = NSImage(size: img.size, flipped: false) { rect in
                img.draw(in: rect)
                (theme.minimal ? theme.secondary : theme.project).set()
                rect.fill(using: .sourceAtop)
                return true
            }
            let sz = tinted.size
            tinted.draw(in: NSRect(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2,
                                   width: sz.width, height: sz.height))
        }
    }
}

final class BadgeView: NSView {
    var count = 0 { didSet { isHidden = count == 0; needsDisplay = true } }
    var color = NSColor(calibratedRed: 0.9, green: 0.25, blue: 0.35, alpha: 1)
    var label: String? { didSet { needsDisplay = true } }   // shown instead of the count
    var text: String { label ?? (count > 999 ? "999+" : "\(count)") }
    /// Circle for one digit, pill for more.
    var width: CGFloat { max(18, ceil(NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 11)]).size().width) + 10) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        let r = bounds.insetBy(dx: 1, dy: 1)
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: NSColor.white])
        let sz = s.size()
        s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2))
    }
}

// MARK: - Pet view (click / drag)

/// Ragnarok Online-style pointer: a folded blue arrowhead that spins about its left edge (tip to bottom).
/// Each frame is a shaded 3D render, drawn here rather than shipped as artwork, so nothing © Gravity is needed.
enum ROCursor {
    static let frames: [NSCursor] = (0..<16).map { cursor(angle: CGFloat($0) / 16 * 2 * .pi) }
    private static var frame = 0

    private struct V { var x, y, z: CGFloat }
    private static func cross(_ a: V, _ b: V) -> V { V(x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x) }
    private static func dot(_ a: V, _ b: V) -> CGFloat { a.x * b.x + a.y * b.y + a.z * b.z }

    /// Face colour from how much light it catches: navy in shadow, blue, then white.
    private static func shade(_ b: CGFloat) -> NSColor {
        let stops: [(CGFloat, NSColor)] = [(0, hex(0x2b3f6b)), (0.3, hex(0x4f6aa0)), (0.5, hex(0x678bc6)), (0.68, hex(0xa9bfe6)), (0.8, hex(0xffffff))]
        guard let hi = stops.firstIndex(where: { $0.0 >= b }) else { return stops.last!.1 }
        guard hi > 0 else { return stops[0].1 }
        let (b0, c0) = stops[hi - 1], (b1, c1) = stops[hi]
        return c0.blended(withFraction: (b - b0) / (b1 - b0), of: c1) ?? c1
    }

    private static func cursor(angle: CGFloat) -> NSCursor {
        // Top-left-origin canvas; the spin axis runs from the tip down to the bottom point, so the
        // canvas is wide enough for the arrowhead to swing to either side of it.
        let size = NSSize(width: 52, height: 34), origin = NSPoint(x: 26, y: 2)
        // At angle 0 this is the in-game pose: blue face tip-right-notch, white sliver tip-notch-bottom.
        let bottom = V(x: 1, y: 29, z: 0), right = V(x: 23, y: 20, z: 0), notch = V(x: 7, y: 21, z: 6)
        let len = sqrt(dot(bottom, bottom)), axis = V(x: bottom.x / len, y: bottom.y / len, z: 0)
        func spin(_ v: V) -> V {   // Rodrigues' rotation about the axis through the tip
            let c = cos(angle), s = sin(angle), k = cross(axis, v), d = dot(axis, v) * (1 - c)
            return V(x: v.x * c + k.x * s + axis.x * d, y: v.y * c + k.y * s + axis.y * d, z: v.z * c + k.z * s + axis.z * d)
        }
        let tip = V(x: 0, y: 0, z: 0), r = spin(right), n = spin(notch)
        func pt(_ v: V) -> NSPoint { NSPoint(x: origin.x + v.x, y: origin.y + v.y) }
        let light = { (v: V) -> V in let l = sqrt(dot(v, v)); return V(x: v.x / l, y: v.y / l, z: v.z / l) }(V(x: -0.55, y: -0.35, z: 0.75))
        // Both faces are two-sided; draw the farther one first. The big face stays blue and the
        // sliver stays pale, as in the game, so each keeps its own band of the shading ramp.
        let faces = [([tip, r, n], CGFloat(0), CGFloat(0.6)), ([tip, n, bottom], CGFloat(0.45), CGFloat(1))]
            .sorted { ($0.0[1].z + $0.0[2].z) < ($1.0[1].z + $1.0[2].z) }

        let img = NSImage(size: size, flipped: true) { _ in
            let outline = NSBezierPath()
            outline.move(to: pt(tip)); outline.line(to: pt(r)); outline.line(to: pt(n)); outline.line(to: pt(bottom))
            outline.close()
            outline.lineJoinStyle = .miter
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowOffset = NSSize(width: 1, height: -1)
            shadow.shadowBlurRadius = 1
            shadow.set()
            hex(0x111a26).setFill()
            outline.fill()
            NSGraphicsContext.restoreGraphicsState()
            for (f, lo, hi) in faces {
                var nv = cross(V(x: f[1].x - f[0].x, y: f[1].y - f[0].y, z: f[1].z - f[0].z),
                               V(x: f[2].x - f[0].x, y: f[2].y - f[0].y, z: f[2].z - f[0].z))
                let l = sqrt(dot(nv, nv))
                guard l > 0.01 else { continue }
                nv = V(x: nv.x / l, y: nv.y / l, z: nv.z / l)
                if nv.z < 0 { nv = V(x: -nv.x, y: -nv.y, z: -nv.z) }
                let p = NSBezierPath()
                p.move(to: pt(f[0])); p.line(to: pt(f[1])); p.line(to: pt(f[2])); p.close()
                // Faces turned edge-on to the viewer go dark, so a thin sliver never reads as a hole.
                shade(lo + (hi - lo) * max(0, min(1, dot(nv, light) * (0.35 + 0.65 * nv.z)))).setFill()
                p.fill()
            }
            hex(0x111a26).setStroke()
            outline.lineWidth = 1.1
            outline.stroke()
            return true
        }
        return NSCursor(image: img, hotSpot: origin)
    }

    private static var timer: Timer?
    private static var holders = 0

    /// Callers pair enter / exit; the arrow comes back once nothing holds the cursor.
    static func enter() {
        holders += 1
        frames[frame].set()
        guard timer == nil else { return }
        // Each tick shows the next frame, which also wins back the cursor if something else reset it.
        let t = Timer(timeInterval: 0.07, repeats: true) { _ in
            // A view removed while hovered never gets its exit; let go once the pointer leaves our windows.
            let p = NSEvent.mouseLocation
            guard NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(p) }) else { holders = 1; ROCursor.exit(); return }
            frame = (frame + 1) % frames.count
            frames[frame].set()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    static func exit() {
        holders = max(0, holders - 1)
        guard holders == 0 else { return }
        timer?.invalidate()
        timer = nil
        NSCursor.arrow.set()
    }
}

final class PetView: NSImageView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with e: NSEvent) { ROCursor.enter(); onHover?(true) }
    override func mouseExited(with e: NSEvent) { ROCursor.exit(); onHover?(false) }
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    private var downPoint: NSPoint = .zero
    private var winOrigin: NSPoint = .zero
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        downPoint = NSEvent.mouseLocation
        winOrigin = window?.frame.origin ?? .zero
        dragged = false
    }
    override func mouseDragged(with e: NSEvent) {
        let p = NSEvent.mouseLocation
        let dx = p.x - downPoint.x, dy = p.y - downPoint.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        window?.setFrameOrigin(NSPoint(x: winOrigin.x + dx, y: winOrigin.y + dy))
        onDrag?(e.deltaX)
    }
    override func mouseUp(with e: NSEvent) {
        if dragged { onDragEnd?() } else { onClick?() }
    }
    override func rightMouseDown(with e: NSEvent) {
        if let m = menuProvider?() { NSMenu.popUpContextMenu(m, with: e, for: self) }
    }
}

// MARK: - Controller

final class PetController: NSObject, NSMenuDelegate {
    var characterScale: Double {
        if let raw = ProcessInfo.processInfo.environment["ANGELING_CHARACTER_SCALE"], let v = Double(raw) { return CharacterSizing.clamp(v) }
        return CharacterSizing.value(Self.characterChoice, defaults: d)
    }
    var petSize: NSSize { NSSize(width: 67 * characterScale, height: 73 * characterScale) }
    func setCharacterScale(_ value: Double) {
        CharacterSizing.set(value, for: Self.characterChoice, defaults: d)
        refresh()
    }
    func resetCharacterScale() {
        CharacterSizing.reset(Self.characterChoice, defaults: d)
        refresh()
    }
    let winWidth: CGFloat = 300
    let panel: PetPanel
    let bubble = BubbleView(frame: .zero)
    let chatInput = ChatInput()
    var chatSession: String?              // the session whose message field is open
    var chatCapable: Set<String> = []     // sessions whose inbox hook is in place
    var chatQueued: Set<String> = []      // sessions with a message not picked up yet
    /// A 💬 on each session's row for typing it a message (needs the inbox hook).
    var sessionChat: Bool {
        get { flag("sessionChat") }
        set { d.set(newValue, forKey: "sessionChat"); SessionChat.syncFlag(newValue); if !newValue { endChat() }; refresh() }
    }
    let pet = PetView(frame: .zero)
    let badge = BadgeView(frame: .zero)
    let lineBadge = BadgeView(frame: .zero)
    var lineUnread = 0
    var lineDismissed: Int?  // unread count when the LINE row was hidden
    let discordBadge = BadgeView(frame: .zero)
    var discordUnread = 0
    var discordDismissed: Int?  // unread count when the Discord row was hidden
    let reminders = ReminderStore()
    var meetings: [Meeting] = []
    var meetingDismissed = Set<String>()  // rows hidden by hand, or joined
    var meetingAlerted = Set<String>()
    var workStart = Date().timeIntervalSince1970  // when this stretch of work began
    var breakDue = false
    var breakSnoozedUntil: Double = 0
    var lastWater = Date().timeIntervalSince1970
    var waterDue = false
    var lastBreakTick = Date().timeIntervalSince1970
    var quiet = false               // quiet mode is on right now
    var quietManual = false         // turned on from the menu; stays until turned off there
    var quietSkipped = false        // automatic quiet turned off by hand; lasts until its cause ends
    var callApp: String?            // bundle id of the app using the microphone ("" = unknown app)
    var callSeen: String?           // the last poll's answer; a call counts once two polls agree
    var mirroring = false
    lazy var reminderForm: ReminderForm = {
        let f = ReminderForm(store: reminders)
        f.onSaved = { [weak self] in self?.setOverride("waving", for: 1.2); self?.showEmote("heh", for: 2.5); self?.refresh() }
        return f
    }()
    var lastChime: Double = 0
    var latestVersion: String?
    var releasePage: URL?
    var updating = false
    /// Snapshot runs share the real app's defaults, so they keep the two values below in memory only.
    static let snapshotRun = ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] != nil
    /// Release-note highlights by version, kept across launches.
    var releaseNotes: [String: [String]] = snapshotRun ? [:] : UserDefaults.standard.dictionary(forKey: "releaseNotes") as? [String: [String]] ?? [:] {
        didSet { if !Self.snapshotRun { d.set(releaseNotes, forKey: "releaseNotes") } }
    }
    /// The version whose "what's new" row shows after an update, until it is clicked away.
    var whatsNew: String? = snapshotRun ? nil : UserDefaults.standard.string(forKey: "whatsNew") {
        didSet { if !Self.snapshotRun { d.set(whatsNew, forKey: "whatsNew") } }
    }
    var autoUpdateCheck: Bool { flag("autoUpdateCheck") }
    var updateAvailable: Bool {
        guard let v = latestVersion else { return false }
        return Updater.isNewer(v, than: Updater.current) && v != d.string(forKey: "skippedVersion")
    }
    var reminderSound: String {
        let hasLevelUp = FileManager.default.fileExists(atPath: levelUpSound.path)
        let s = d.string(forKey: "reminderSound") ?? (hasLevelUp ? "levelup" : "Glass")
        return s == "levelup" && !hasLevelUp ? "Glass" : s
    }
    let toggle = ToggleButton(frame: .zero)
    let emote = EmoteView(frame: .zero)
    var emoteName: String?
    var emoteUntil = Date.distantPast
    var prevStates: [String: (String, Double)] = [:]   // session -> (effective state, updated)
    var runningSince: [String: Double] = [:]
    var sweatShown: Set<String> = []
    var lastActive = Date()
    var lastSlur = Date.distantPast
    let angeling: SpriteSheet
    var sheet: Sprite
    var shownCharacter = PetController.characterChoice   // differs from the choice while the menu previews another
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    var animName = "idle"
    var frameIndex = 0
    var frameTimer: Timer?
    var overrideAnim: String?       // transient (jumping, dragging)
    var overrideUntil: Date = .distantPast
    var lastPrimaryKey = ""
    var expanded = UserDefaults.standard.bool(forKey: "expanded")
    var limitStates: [LimitProvider: LimitState] = [:]
    /// When each provider's shown limits were saved, set only once they are older than `limitStaleAfter`.
    var limitStale: [LimitProvider: Date] = [:]
    let limitStaleAfter: TimeInterval = 30 * 60
    var limitInBubble = false   // the bubble's top row shows the limits, so the bar under the pet stays hidden
    let limitBars = Dictionary(uniqueKeysWithValues: LimitProvider.allCases.map { ($0, LimitBar(frame: .zero)) })
    var showLimits: Bool { showsLimits(.claude) }
    func showsLimits(_ p: LimitProvider) -> Bool { ProcessInfo.processInfo.environment[p.fakeKey] != nil || d.bool(forKey: p.defaultsKey) }
    /// The providers turned on, Claude first.
    var limitProviders: [LimitProvider] { LimitProvider.allCases.filter { showsLimits($0) } }
    func limitState(_ p: LimitProvider) -> LimitState { limitStates[p] ?? .off }
    var limitsLeft: Bool { (ProcessInfo.processInfo.environment["ANGELING_LIMIT_MODE"] ?? d.string(forKey: "limitMode")) == "left" }
    /// Where the limits show: "auto" (the bubble's top row, or the bar while that row isn't showing), "both", or "bar".
    /// What sits under the pet: "both" (power bar and numbers), "bar", "text", or "chip" (icon and one number per provider, side by side).
    /// Whether the power bar's pills have a light outline.
    /// How big the power bar is: "small", "medium" or "large".
    var limitBarScale: String { ProcessInfo.processInfo.environment["ANGELING_LIMIT_SIZE"] ?? d.string(forKey: "limitBarScale") ?? "small" }
    var limitOutline: Bool { ProcessInfo.processInfo.environment["ANGELING_LIMIT_OUTLINE"].map { $0 != "0" } ?? (d.object(forKey: "limitOutline") as? Bool ?? true) }
    /// Whether a model's own weekly limit (Fable) shows at all. Off drops it everywhere, the 90% face included.
    var limitModels: Bool { ProcessInfo.processInfo.environment["ANGELING_LIMIT_MODELS"].map { $0 != "0" } ?? (d.object(forKey: "limitModels") as? Bool ?? true) }
    /// Which windows the bubble row and the bar / label show: "both", "five" or "week".
    var limitWindows: String { ProcessInfo.processInfo.environment["ANGELING_LIMIT_WINDOWS"] ?? d.string(forKey: "limitWindows") ?? "both" }
    /// The windows to show; when the chosen one doesn't exist for this account, whatever does.
    func shownLimits(_ week: LimitWindow?, _ five: LimitWindow?) -> (week: LimitWindow?, five: LimitWindow?) {
        let w = limitWindows == "five" ? nil : week, f = limitWindows == "week" ? nil : five
        return w == nil && f == nil ? (week, five) : (w, f)
    }
    var limitStyle: String { ProcessInfo.processInfo.environment["ANGELING_LIMIT_STYLE"] ?? d.string(forKey: "limitStyle") ?? "both" }
    var limitPlace: String { ProcessInfo.processInfo.environment["ANGELING_LIMIT_PLACE"] ?? d.string(forKey: "limitPlace") ?? "auto" }
    var sessions: [(SessionState, String)] = []
    var dismissed: [String: Double] = [:]  // session -> updated stamp at dismissal
    var didFirstRefresh = false
    var lastRowsSig = ""
    var bubbleSize = NSSize.zero
    func flag(_ k: String) -> Bool { d.object(forKey: k) as? Bool ?? true }
    var showTask: Bool { flag("showTask") }
    var showText: Bool { flag("showText") }
    var showPlan: Bool { flag("showPlan") }
    var showLine: Bool { flag("showLine") }
    var showDiscord: Bool { flag("showDiscord") }
    var showMeetings: Bool { flag("showMeetings") }
    var breakReminders: Bool { d.bool(forKey: "breakReminders") }
    /// Minutes of work before the nudge, and minutes away from the Mac that count as a break.
    var breakEvery: Int { d.object(forKey: "breakEvery") as? Int ?? 50 }
    var breakLength: Int { d.object(forKey: "breakLength") as? Int ?? 5 }
    var waterReminders: Bool { d.bool(forKey: "waterReminders") }
    var waterEvery: Int { d.object(forKey: "waterEvery") as? Int ?? 60 }
    /// Glasses clicked off today.
    var waterToday: Int { d.string(forKey: "waterDay") == BreakWatch.dayStamp.string(from: Date()) ? d.integer(forKey: "waterCount") : 0 }
    /// Quiet mode by itself (off until turned on), what sets it off, and whether it tucks the whole pet away.
    var quietAuto: Bool { d.bool(forKey: "quietAuto") }
    var quietOnCall: Bool { flag("quietOnCall") }
    var quietOnMeeting: Bool { flag("quietOnMeeting") }
    var quietOnMirror: Bool { flag("quietOnMirror") }
    var quietHidesPet: Bool { d.bool(forKey: "quietHidesPet") }
    /// Minutes before an event's start that its row appears.
    var meetingLead: Int { d.object(forKey: "meetingLead") as? Int ?? 15 }

    let d = UserDefaults.standard
    var activityHidden: Bool { get { d.bool(forKey: "activityHidden") } set { d.set(newValue, forKey: "activityHidden") } }
    var petHidden: Bool { get { d.bool(forKey: "petHidden") } set { d.set(newValue, forKey: "petHidden") } }
    var popWhenWaiting: Bool { get { d.object(forKey: "popWhenWaiting") as? Bool ?? true } set { d.set(newValue, forKey: "popWhenWaiting") } }
    var waitSound: Bool { flag("waitSound") }
    /// Allow / deny buttons for Claude Code's permission prompts (needs the permit hook).
    var permitButtons: Bool {
        get { flag("permitButtons") }
        set { d.set(newValue, forKey: "permitButtons"); syncPermitFlag(newValue); refresh() }
    }
    /// Claude's own questions (AskUserQuestion) in the bubble; off leaves them to Claude Code alone.
    var permitQuestions: Bool {
        get { flag("permitQuestions") }
        set { d.set(newValue, forKey: "permitQuestions"); syncQuestionFlag(newValue); refresh() }
    }
    var permits: [PermitRequest] = []
    var answeredPermits: Set<String> = []   // answered here; hidden until the hook removes the file
    var questionPicks: [String: [Int: [String]]] = [:]   // request -> question index -> chosen labels
    var questionStep: [String: Int] = [:]                // request -> question on screen (count = summary)
    var questionNudge: Set<String> = []                  // ถัดไป pressed with nothing chosen
    var permitKeysOn = false
    var themeChoice: String { ProcessInfo.processInfo.environment["ANGELING_THEME"] ?? d.string(forKey: "theme") ?? "classic" }
    static var characterChoice: String {
        ProcessInfo.processInfo.environment["ANGELING_CHARACTER"] ?? UserDefaults.standard.string(forKey: "character") ?? "angeling"
    }

    /// The chosen character's artwork; Angeling when it is "angeling" or its files are gone.
    static func sprite(_ id: String, angeling: SpriteSheet) -> Sprite {
        if let p = codexPets.first(where: { $0.id == id }), let s = SpriteSheet(url: p.sheetURL, anims: p.anims) { return s }
        return bomberCharacters.first { $0.id == id }.flatMap { BomberSprite($0) } ?? angeling
    }

    /// Switch to the chosen theme ("auto" follows macOS light / dark, so this runs every refresh).
    func applyTheme() {
        let t = Theme.named(themeChoice)
        guard t.id != theme.id else { return }
        theme = t
        bubble.syncGlass()
        badge.color = t.minimal ? t.alert : NSColor(calibratedRed: 0.9, green: 0.25, blue: 0.35, alpha: 1)
        lineBadge.color = t.line
        discordBadge.color = t.discord
        [badge, lineBadge, discordBadge, toggle, bubble].forEach { $0.needsDisplay = true }
        lastRowsSig = ""   // rebuild the rows in the new colours
    }

    init(sheet: SpriteSheet) {
        angeling = sheet
        self.sheet = PetController.sprite(PetController.characterChoice, angeling: sheet)
        panel = PetPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 140),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false

        let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        panel.contentView = content
        pet.imageScaling = .scaleProportionallyUpOrDown
        pet.onClick = { [weak self] in self?.clicked() }
        pet.onDrag = { [weak self] dx in self?.dragging(dx) }
        pet.onDragEnd = { [weak self] in self?.dragEnded() }
        pet.menuProvider = { [weak self] in self?.makeMenu(forStatusBar: false) ?? NSMenu() }
        content.addSubview(bubble)
        content.addSubview(pet)
        content.addSubview(badge)
        content.addSubview(lineBadge)
        lineBadge.color = lineGreen
        lineBadge.toolTip = "LINE ยังไม่อ่าน"
        content.addSubview(discordBadge)
        discordBadge.color = discordBlurple
        discordBadge.toolTip = "Discord ยังไม่อ่าน (DM และ @mention)"
        content.addSubview(toggle)
        bubble.onClick = { [weak self] in self?.clicked() }
        bubble.overlay = chatInput
        chatInput.onSend = { [weak self] text in self?.sendChat(text) }
        chatInput.onCancel = { [weak self] in self?.endChat(); self?.refresh() }
        emote.animates = true
        emote.imageScaling = .scaleNone
        emote.isHidden = true
        content.addSubview(emote)
        toggle.onClick = { [weak self] in self?.toggleActivity() }
        for p in LimitProvider.allCases {
            content.addSubview(limitBars[p]!)
            limitBars[p]!.isHidden = true
            limitBars[p]!.onHover = { [weak self] in self?.refresh() }
        }
        if d.bool(forKey: "showLimits") { UsageLimits.refreshWrapper() }
        pollLimits()
        fetchLimits()
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.fetchLimits() }
        // The toggle only appears while the pointer is over the pet (or the toggle itself).
        toggle.isHidden = true
        pet.onHover = { [weak self] on in self?.hover(on) }
        toggle.onHover = { [weak self] on in self?.hover(on) }
        badge.count = 0

        if d.object(forKey: "x") != nil {
            panel.setFrameOrigin(NSPoint(x: d.double(forKey: "x"), y: d.double(forKey: "y")))
        } else if let s = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: s.maxX - winWidth - 20, y: s.minY + 20))
        }

        // Menu bar icon: the way back when Angeling is tucked away.
        if let b = statusItem.button {
            b.image = statusIcon()
            b.imagePosition = .imageLeading
        }
        let m = NSMenu()
        m.delegate = self
        statusItem.menu = m

        if !petHidden { panel.orderFrontRegardless() }
        if ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil { syncPermitFlag(permitButtons); syncQuestionFlag(permitQuestions); SessionChat.syncFlag(sessionChat) }
        play("idle")
        refresh()
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        pollLine()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.pollLine(); self?.pollLimits(); self?.pollQuiet() }
        reminders.syncWithCalendar()
        reloadMeetings()
        noteVersionChange()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: reminders.ek, queue: .main) { [weak self] _ in
            self?.reloadMeetings()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.checkForUpdates(manual: false) }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkForUpdates(manual: false) }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.reminders.syncWithCalendar(); self?.reloadMeetings() }
    }

    /// Polls the LINE and Discord Dock badges (every 3 s, off the main thread).
    func pollLine() {
        let (wantLine, wantDiscord) = (showLine, showDiscord)
        DispatchQueue.global(qos: .utility).async {
            let l = wantLine ? LineWatch.unread() : 0
            let dc = wantDiscord ? DiscordWatch.unread() : 0
            DispatchQueue.main.async { [weak self] in
                guard let self, l != self.lineUnread || dc != self.discordUnread else { return }
                // Something new brings a hidden row back.
                if l > self.lineUnread { self.lineDismissed = nil }
                if dc > self.discordUnread {
                    if self.didFirstRefresh { self.showEmote("heh", for: 2.5) }
                    self.discordDismissed = nil
                }
                (self.lineUnread, self.discordUnread) = (l, dc)
                self.refresh()
            }
        }
    }

    var lineVisible: Bool { showLine && lineUnread > 0 && lineDismissed == nil }
    var discordVisible: Bool { showDiscord && discordUnread > 0 && discordDismissed == nil }

    // MARK: updates

    func checkForUpdates(manual: Bool) {
        guard manual || autoUpdateCheck else { return }
        Updater.fetchLatest { [weak self] v, page in
            guard let self else { return }
            let wasAvailable = self.updateAvailable
            if let v { (self.latestVersion, self.releasePage) = (v, page) }
            if self.updateAvailable && !wasAvailable && !manual { self.showEmote("lv", for: 3) }
            if self.updateAvailable, let v { self.loadNotes(v) }
            self.refresh()
            guard manual else { return }
            let alert = NSAlert()
            if v == nil {
                alert.messageText = "ตรวจไม่ได้ตอนนี้"
                alert.informativeText = "เชื่อมต่อ GitHub ไม่ได้ ลองใหม่อีกครั้งภายหลัง"
            } else if Updater.isNewer(v!, than: Updater.current) {
                alert.messageText = "มีเวอร์ชันใหม่ \(v!)"
                alert.informativeText = "ตอนนี้ใช้ \(Updater.current) อยู่ อัปเดตเลยไหม?"
                alert.addButton(withTitle: "อัปเดตเลย")
                alert.addButton(withTitle: "ไว้ทีหลัง")
            } else {
                alert.messageText = "ใช้เวอร์ชันล่าสุดอยู่แล้ว"
                alert.informativeText = "Angeling \(Updater.current) (ล่าสุดบน GitHub: \(v!))"
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn && v != nil && Updater.isNewer(v!, than: Updater.current) { self.runUpdate() }
        }
    }

    @objc func checkUpdatesNow() { checkForUpdates(manual: true) }
    @objc func runUpdate() {
        guard !updating else { return }
        // A snapshot run must never replace the installed app (its settings window can take a stray Return);
        // only the debug command may run there.
        guard !Self.snapshotRun || ProcessInfo.processInfo.environment["ANGELING_UPDATE_CMD"] != nil else { return }
        updating = true
        setOverride("jumping", for: 1.2)
        refresh()
        Updater.install() // the installer quits this copy and opens the new one
        // Still here after 3 minutes: the update failed (offline, GitHub down, …).
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            guard let self, self.updating else { return }
            self.updating = false
            self.refresh()
            let alert = NSAlert()
            alert.messageText = "อัปเดตไม่สำเร็จ"
            alert.informativeText = "ลองใหม่อีกครั้งภายหลัง ดูรายละเอียดได้ที่ ~/.claude/angeling-pet/update.log"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
    @objc func openReleasePage() { if let u = releasePage { NSWorkspace.shared.open(u) } }

    /// Reads a version's release notes once; they stay in the defaults (only the newest two versions).
    func loadNotes(_ version: String) {
        guard releaseNotes[version] == nil else { return }
        Updater.fetchNotes(version) { [weak self] lines in
            guard let self, !lines.isEmpty else { return }
            var all = self.releaseNotes
            all[version] = lines
            let keep = all.keys.sorted { Updater.isNewer($0, than: $1) }.prefix(2)
            self.releaseNotes = all.filter { keep.contains($0.key) }
            self.refresh()
        }
    }

    /// On the first launch of a newer version, turns on the "what's new" row. A copy from before
    /// this was added has no "lastVersion" but has a saved position, which tells it from a new install.
    func noteVersionChange() {
        let env = ProcessInfo.processInfo.environment
        // Debug: ANGELING_WHATS_NEW=1 shows the row in a snapshot; snapshots leave "lastVersion" alone.
        guard !Self.snapshotRun else {
            if env["ANGELING_WHATS_NEW"] != nil { whatsNew = Updater.current; loadNotes(Updater.current) }
            return
        }
        let last = d.string(forKey: "lastVersion")
        let updated = last.map { Updater.isNewer(Updater.current, than: $0) } ?? (d.object(forKey: "x") != nil && Updater.current != "dev")
        if updated { whatsNew = Updater.current }
        if Updater.current != "dev" { d.set(Updater.current, forKey: "lastVersion") }
        if let v = whatsNew {
            if v == Updater.current { loadNotes(v) } else { whatsNew = nil }
        }
    }
    @objc func dismissWhatsNew() { whatsNew = nil; refresh() }
    @objc func openWhatsNewPage() { Focus.openURL("https://github.com/\(Updater.repo)/releases/tag/v\(whatsNew ?? Updater.current)") }

    /// Up to four lines of a version's highlights, as "• …" lines under a row's header.
    func appendNotes(_ version: String, to t: NSMutableAttributedString) {
        guard let lines = releaseNotes[version], !lines.isEmpty else { return }
        for l in lines.prefix(4) { t.append(rowLine("• " + l, size: 11)) }
        if lines.count > 4 { t.append(rowLine("และอีก \(lines.count - 4) อย่าง", size: 11, color: theme.secondary)) }
    }

    /// After an update: what the new version brought. Stays until clicked.
    func whatsNewRow(width w: CGFloat) -> RowView {
        let v = whatsNew ?? Updater.current
        let t = rowHeader(icon: "✨", title: "อัปเดตเป็น \(v) แล้ว", titleColor: theme.gold, dot: theme.gold,
                          status: "มีอะไรใหม่", statusColor: theme.secondary, width: w)
        appendNotes(v, to: t)
        t.append(rowLine("คลิกเพื่อปิด · คลิกขวาเพื่อดูรายละเอียด", size: 11, color: theme.secondary))
        let r = RowView(text: t, width: w, clickable: true)
        r.accent = theme.gold
        r.onClick = { [weak self] in self?.dismissWhatsNew() }
        r.onRightClick = { [weak self] e in
            let m = NSMenu()
            for (title, sel) in [("ดูรายละเอียดทั้งหมดบน GitHub", #selector(PetController.openWhatsNewPage)), ("ปิด", #selector(PetController.dismissWhatsNew))] {
                m.addItem(withTitle: title, action: sel, keyEquivalent: "").target = self
            }
            NSMenu.popUpContextMenu(m, with: e, for: r)
        }
        return r
    }
    @objc func skipVersion() { d.set(latestVersion, forKey: "skippedVersion"); refresh() }
    @objc func toggleAutoUpdateCheck() {
        d.set(!autoUpdateCheck, forKey: "autoUpdateCheck")
        if autoUpdateCheck { checkForUpdates(manual: false) }
    }

    func updateRow(width w: CGFloat) -> RowView {
        let t = rowHeader(icon: "🎁", title: updating ? "กำลังอัปเดตเป็น \(latestVersion ?? "")…" : "มี Angeling เวอร์ชันใหม่ \(latestVersion ?? "")",
                          titleColor: theme.gold, dot: theme.gold, status: "ตอนนี้ \(Updater.current)", statusColor: theme.secondary, width: w)
        if !updating, let v = latestVersion { appendNotes(v, to: t) }
        t.append(rowLine(updating ? "Angeling จะปิดแล้วเปิดใหม่เองในไม่กี่วินาที" : "คลิกเพื่ออัปเดต · คลิกขวาสำหรับตัวเลือก",
                         size: 11, color: theme.secondary))
        let r = RowView(text: t, width: w, clickable: !updating)
        r.accent = theme.gold
        guard !updating else { return r }
        r.onClick = { [weak self] in self?.runUpdate() }
        r.onRightClick = { [weak self] e in
            let m = NSMenu()
            for (title, sel) in [("อัปเดตเลย", #selector(PetController.runUpdate)), ("ดูว่ามีอะไรใหม่", #selector(PetController.openReleasePage)),
                                 ("ข้ามเวอร์ชันนี้", #selector(PetController.skipVersion))] {
                m.addItem(withTitle: title, action: sel, keyEquivalent: "").target = self
            }
            NSMenu.popUpContextMenu(m, with: e, for: r)
        }
        return r
    }

    // MARK: permission prompts

    func answer(_ p: PermitRequest, _ a: String) {
        answerPermit(p, a)
        answeredPermits.insert(p.id)
        if a == "deny" { showEmote("swt", for: 2.5) } else { setOverride("jumping", for: 1.0); showEmote("heh", for: 2.5) }
        refresh()
    }

    /// Questions go one at a time: `questionStep` is the one on screen, and `count` is the
    /// summary before sending. A single plain question answers on its first click.
    func step(_ p: PermitRequest) -> Int { questionStep[p.id] ?? 0 }

    func pick(_ p: PermitRequest, option oi: Int) {
        let at = step(p)
        guard let qs = p.questions, qs.indices.contains(at), qs[at].options.indices.contains(oi) else { return }
        let q = qs[at], label = q.options[oi].label
        var picks = questionPicks[p.id] ?? [:]
        questionNudge.remove(p.id)
        if q.multiSelect == true {
            var chosen = picks[at] ?? []
            if let i = chosen.firstIndex(of: label) { chosen.remove(at: i) } else { chosen.append(label) }
            picks[at] = chosen
            questionPicks[p.id] = picks
        } else {
            picks[at] = [label]
            questionPicks[p.id] = picks
            if qs.count == 1 { sendAnswers(p); return }
            questionStep[p.id] = at + 1
        }
        refresh()
    }

    /// ถัดไป on a multi-select question (or ส่งคำตอบ when it is the only one).
    func nextQuestion(_ p: PermitRequest) {
        let at = step(p)
        guard let qs = p.questions, at < qs.count else { return }
        guard !(questionPicks[p.id]?[at] ?? []).isEmpty else { questionNudge.insert(p.id); refresh(); return }
        questionNudge.remove(p.id)
        if qs.count == 1 { sendAnswers(p); return }
        questionStep[p.id] = at + 1
        refresh()
    }

    func previousQuestion(_ p: PermitRequest) {
        questionNudge.remove(p.id)
        questionStep[p.id] = max(step(p) - 1, 0)
        refresh()
    }

    func sendAnswers(_ p: PermitRequest) {
        guard let qs = p.questions else { return }
        let picks = questionPicks[p.id] ?? [:]
        guard qs.indices.allSatisfy({ !(picks[$0] ?? []).isEmpty }) else { return }
        var answers: [String: String] = [:]
        for (i, q) in qs.enumerated() { answers[q.question] = (picks[i] ?? []).joined(separator: ", ") }
        answerQuestions(p, answers)
        questionPicks[p.id] = nil
        questionStep[p.id] = nil
        answeredPermits.insert(p.id)
        setOverride("jumping", for: 1.0)
        showEmote("heh", for: 2.5)
        refresh()
    }

    /// ⌥⌘Y / ⌥⌘N / ⌥⌘1–4 act on the oldest request, and only exist while one is waiting.
    func permitKey(_ key: String) {
        guard let p = permits.first else { return }
        if let qs = p.questions, !qs.isEmpty {
            switch key {
            case "y": if step(p) >= qs.count { sendAnswers(p) } else { nextQuestion(p) }
            case "n": answer(p, "deny")
            default: if let n = Int(key) { pick(p, option: n - 1) }
            }
        } else if key == "y" { answer(p, "allow") }
        else if key == "n" { answer(p, "deny") }
    }

    func syncPermitKeys() {
        let want = !permits.isEmpty && ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil
        guard want != permitKeysOn else { return }
        permitKeysOn = want
        if want {
            setTransientHotKeys([(kVK_ANSI_Y, { [weak self] in self?.permitKey("y") }), (kVK_ANSI_N, { [weak self] in self?.permitKey("n") }),
                                 (kVK_ANSI_1, { [weak self] in self?.permitKey("1") }), (kVK_ANSI_2, { [weak self] in self?.permitKey("2") }),
                                 (kVK_ANSI_3, { [weak self] in self?.permitKey("3") }), (kVK_ANSI_4, { [weak self] in self?.permitKey("4") })])
        } else {
            setTransientHotKeys([])
        }
    }

    // MARK: reminders

    func ringing(_ now: Double) -> [Reminder] { reminders.items.filter { $0.alertAt <= now } }
    func upcoming(_ now: Double) -> [Reminder] { reminders.items.filter { $0.alertAt > now && $0.alertAt - now <= 15 * 60 } }

    /// Start ringing reminders whose time has come; chime again once a minute for 5 minutes.
    func checkReminders(_ now: Double) {
        for r in reminders.items where r.alertAt <= now && r.firedAt == nil {
            reminders.update(r.id) { $0.firedAt = now }
            popOut()
            setOverride("jumping", for: 1.2)
            showEmote("omg", for: 4)
            chime(3)
        }
        if let latest = ringing(now).compactMap(\.firedAt).max(), now - latest < 300, now - lastChime >= 60 { chime(1) }
    }

    func chime(_ times: Int) {
        lastChime = Date().timeIntervalSince1970
        guard reminderSound != "off", !quiet, ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil else { return }
        let gap = max(1.3, (alarmSound(reminderSound)?.duration ?? 1) + 0.4)
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * gap) { [weak self] in
                guard let self else { return }
                alarmSound(self.reminderSound)?.play()
            }
        }
    }

    @objc func newReminder() { reminderForm.show() }
    @objc func reminderDone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        reminders.remove(id)
        setOverride("waving", for: 1)
        refresh()
    }
    func reminderDone(id: String) { reminders.remove(id); setOverride("waving", for: 1); showEmote("lv", for: 2.5); refresh() }
    @objc func reminderSnooze(_ sender: NSMenuItem) {
        guard let (id, mins) = sender.representedObject as? (String, Int) else { return }
        reminders.update(id) { $0.snoozedUntil = Date().timeIntervalSince1970 + Double(mins * 60); $0.firedAt = nil }
        refresh()
    }
    @objc func reminderDelete(_ sender: NSMenuItem) {
        guard let (id, withEvent) = sender.representedObject as? (String, Bool) else { return }
        reminders.remove(id, deleteEvent: withEvent)
        refresh()
    }
    /// Reminder chimes on offer: (setting value, title). Level Up only when install.sh fetched it.
    var reminderSoundChoices: [(String, String)] {
        var c = [("Glass", "Glass"), ("Ping", "Ping"), ("Hero", "Hero"), ("Submarine", "Submarine"), ("Funk", "Funk"), ("off", "ปิดเสียง")]
        if FileManager.default.fileExists(atPath: levelUpSound.path) { c.insert(("levelup", "Level Up (Ragnarok)"), at: 0) }
        return c
    }
    func setReminderSound(_ name: String) {
        d.set(name, forKey: "reminderSound")
        chime(1)
    }
    @objc func openCalendarPrivacy() {
        if reminders.accessUndetermined { reminders.requestAccess { _ in } }
        else { Focus.openURL("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars") }
    }

    func reminderMenu(_ r: Reminder, ringing: Bool) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector, _ obj: Any) {
            let i = m.addItem(withTitle: title, action: sel, keyEquivalent: "")
            i.target = self
            i.representedObject = obj
        }
        if ringing {
            add("ทำแล้ว ✓", #selector(reminderDone(_:)), r.id)
            for mins in [5, 10, 30, 60] { add("เลื่อนไป \(mins < 60 ? "\(mins) นาที" : "1 ชั่วโมง")", #selector(reminderSnooze(_:)), (r.id, mins)) }
            m.addItem(.separator())
        }
        add("ลบการเตือน (เก็บ event ในปฏิทินไว้)", #selector(reminderDelete(_:)), (r.id, false))
        if r.eventId != nil { add("ลบทั้งการเตือนและ event ในปฏิทิน", #selector(reminderDelete(_:)), (r.id, true)) }
        return m
    }

    // MARK: meetings

    func reloadMeetings() { meetings = showMeetings ? MeetingWatch.load(reminders) : [] }

    /// Meetings to show now: from `meetingLead` minutes before the start (one minute with `soonOnly`)
    /// until 10 minutes in, or the end if that comes first.
    func dueMeetings(_ now: Double, soonOnly: Bool = false) -> [Meeting] {
        meetings.filter { m in
            !meetingDismissed.contains(m.id) && now < min(m.end, m.start + MeetingWatch.lateFor)
                && m.start - now <= (soonOnly ? 60 : Double(meetingLead * 60))
        }
    }

    /// A minute before a meeting starts, Angeling pops out and chimes once.
    func checkMeetings(_ now: Double) {
        for m in dueMeetings(now, soonOnly: true) where !meetingAlerted.contains(m.id) {
            meetingAlerted.insert(m.id)
            guard now < m.start + 60 else { continue }  // already under way when Angeling opened
            popOut()
            setOverride("jumping", for: 1.2)
            showEmote("omg", for: 4)
            chime(1)
        }
    }

    /// Opens the meeting link and puts the row away; without a link, opens Calendar.
    func joinMeeting(_ m: Meeting) {
        if let u = m.link { NSWorkspace.shared.open(u); meetingDismissed.insert(m.id) } else { openCalendarApp() }
        setOverride("waving", for: 0.8)
        refresh()
    }
    @objc func meetingJoin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let m = meetings.first(where: { $0.id == id }) else { return }
        joinMeeting(m)
    }
    @objc func meetingHide(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        meetingDismissed.insert(id)
        refresh()
    }
    @objc func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
    @objc func toggleMeetings() {
        d.set(!showMeetings, forKey: "showMeetings")
        if showMeetings && reminders.accessUndetermined { reminders.requestAccess { [weak self] _ in self?.reloadMeetings(); self?.refresh() } }
        reloadMeetings()
        refresh()
    }
    func setMeetingLead(_ mins: Int) { d.set(mins, forKey: "meetingLead"); refresh() }

    /// "อีก 5 นาที" before the start, "เริ่มแล้ว 3 นาที" after it.
    func meetingCountdown(_ m: Meeting, _ now: Double) -> String {
        let mins = Int(ceil((m.start - now) / 60))
        if mins > 0 { return "อีก \(mins) นาที" }
        let late = Int((now - m.start) / 60)
        return late < 1 ? "เริ่มแล้ว" : "เริ่มแล้ว \(late) นาที"
    }

    func meetingMenu(_ m: Meeting) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ sel: Selector, _ obj: Any? = nil) {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: "")
            i.target = self
            i.representedObject = obj
        }
        if let s = m.service { add("เข้าประชุม (\(s))", #selector(meetingJoin(_:)), m.id) }
        add("เปิด Calendar", #selector(openCalendarApp))
        add("ซ่อนนัดนี้", #selector(meetingHide(_:)), m.id)
        menu.addItem(.separator())
        add("ปิดการแสดงนัดจากปฏิทิน", #selector(toggleMeetings))
        return menu
    }

    /// Meetings about to start or just started; orange from one minute before the start.
    func meetingRows(width w: CGFloat, soonOnly: Bool = false) -> [RowView] {
        let now = Date().timeIntervalSince1970
        return dueMeetings(now, soonOnly: soonOnly).map { m in
            let soon = m.start - now <= 60
            let color = soon ? theme.alarm : theme.running
            let span = clockTime.string(from: Date(timeIntervalSince1970: m.start)) + "–" + clockTime.string(from: Date(timeIntervalSince1970: m.end))
            let t = rowHeader(icon: "📅", title: meetingCountdown(m, now), titleColor: color, dot: color,
                              status: span, statusColor: theme.secondary, width: w)
            t.append(rowLine(m.title, size: 13, bold: soon))
            t.append(rowLine(m.service.map { "คลิกเพื่อเข้าประชุม (\($0))" } ?? "คลิกเพื่อเปิด Calendar", size: 11, color: theme.secondary))
            let row = RowView(text: t, width: w, clickable: true)
            if soon { row.accent = theme.alarm }
            row.toolTip = "คลิกขวาเพื่อซ่อนนัดนี้"
            row.onClick = { [weak self] in self?.joinMeeting(m) }
            row.onRightClick = { [weak self] e in
                guard let self else { return }
                NSMenu.popUpContextMenu(self.meetingMenu(m), with: e, for: row)
            }
            return row
        }
    }

    func meetingSignature(soonOnly: Bool = false) -> String {
        let now = Date().timeIntervalSince1970
        return dueMeetings(now, soonOnly: soonOnly).map { "M\($0.id)\($0.title)\(meetingCountdown($0, now))\($0.start - now <= 60)\($0.service ?? "")\(Int($0.end))" }.joined()
    }

    // MARK: breaks

    func inMeeting(_ now: Double) -> Bool { meetings.contains { $0.start <= now && now < $0.end } }
    func workedMinutes(_ now: Double) -> Int { max(0, Int((now - workStart) / 60)) }

    /// Follows the idle time: a pause of `breakLength` minutes (or the Mac asleep that long) starts
    /// a new stretch of work; `breakEvery` minutes without one brings the nudge. Nothing nudges
    /// during a meeting or in quiet mode; it waits for that to end.
    func checkBreaks(_ now: Double) {
        let env = ProcessInfo.processInfo.environment
        // Debug: ANGELING_BREAK=55 shows the break row after 55 minutes of work, ANGELING_WATER=1 the water row.
        if let fake = env["ANGELING_BREAK"].flatMap(Double.init) { workStart = now - fake * 60; breakDue = true }
        if env["ANGELING_WATER"] != nil { waterDue = true }
        guard !Self.snapshotRun else { return }
        let idle = BreakWatch.idleSeconds()
        let rested = idle >= Double(breakLength * 60) || now - lastBreakTick >= Double(breakLength * 60)
        lastBreakTick = now
        if rested || !breakReminders {
            workStart = now
            breakDue = false
        } else if !breakDue && now - workStart >= Double(breakEvery * 60) && now >= breakSnoozedUntil && !inMeeting(now) && !quiet {
            breakDue = true
            nudge(emote: "swt", sound: true)
        }
        if !waterReminders {
            lastWater = now
            waterDue = false
        } else if !waterDue && now - lastWater >= Double(waterEvery * 60) && idle < 60 && !inMeeting(now) && !quiet {
            waterDue = true
            nudge(emote: "slur", sound: false)
        }
    }

    func nudge(emote: String, sound: Bool) {
        popOut()
        setOverride("waving", for: 1.5)
        showEmote(emote, for: 4)
        if sound { chime(1) }
    }

    @objc func breakDone() {
        workStart = Date().timeIntervalSince1970
        breakDue = false
        setOverride("jumping", for: 1)
        showEmote("lv", for: 2.5)
        refresh()
    }
    @objc func breakSnooze(_ sender: NSMenuItem) {
        guard let mins = sender.representedObject as? Int else { return }
        breakSnoozedUntil = Date().timeIntervalSince1970 + Double(mins * 60)
        breakDue = false
        refresh()
    }
    @objc func waterDone() {
        let today = BreakWatch.dayStamp.string(from: Date())
        d.set(waterToday + 1, forKey: "waterCount")
        d.set(today, forKey: "waterDay")
        lastWater = Date().timeIntervalSince1970
        waterDue = false
        showEmote("heh", for: 2.5)
        refresh()
    }
    @objc func waterSnooze(_ sender: NSMenuItem) {
        guard let mins = sender.representedObject as? Int else { return }
        lastWater = Date().timeIntervalSince1970 - Double((waterEvery - mins) * 60)
        waterDue = false
        refresh()
    }
    @objc func toggleBreakReminders() { d.set(!breakReminders, forKey: "breakReminders"); refresh() }
    @objc func toggleWaterReminders() { d.set(!waterReminders, forKey: "waterReminders"); refresh() }

    /// The rest nudge and the water nudge; each stays until clicked (the rest one also goes once you have rested).
    func breakRows(width w: CGFloat) -> [RowView] {
        let now = Date().timeIntervalSince1970
        var rows: [RowView] = []
        func menu(_ row: RowView, _ event: NSEvent, done: (String, Selector), snooze: Selector, off: (String, Selector)) {
            let m = NSMenu()
            m.addItem(withTitle: done.0, action: done.1, keyEquivalent: "").target = self
            for mins in [5, 10, 15] {
                let i = m.addItem(withTitle: "เตือนอีกครั้งใน \(mins) นาที", action: snooze, keyEquivalent: "")
                i.target = self
                i.representedObject = mins
            }
            m.addItem(.separator())
            m.addItem(withTitle: off.0, action: off.1, keyEquivalent: "").target = self
            NSMenu.popUpContextMenu(m, with: event, for: row)
        }
        if breakDue {
            let t = rowHeader(icon: "☕", title: "พักสักหน่อยนะ", titleColor: theme.alarm, dot: theme.alarm,
                              status: "ทำงานมา \(workedMinutes(now)) นาที", statusColor: theme.secondary, width: w)
            t.append(rowLine("ลุกยืดเส้น พักสายตาสัก \(breakLength) นาที", size: 13, bold: true))
            t.append(rowLine("คลิกเมื่อพักแล้ว · คลิกขวาเพื่อเลื่อน", size: 11, color: theme.secondary))
            let row = RowView(text: t, width: w, clickable: true)
            row.accent = theme.alarm
            row.onClick = { [weak self] in self?.breakDone() }
            row.onRightClick = { e in
                menu(row, e, done: ("พักแล้ว ✓", #selector(PetController.breakDone)), snooze: #selector(PetController.breakSnooze(_:)),
                     off: ("ปิดการเตือนให้พัก", #selector(PetController.toggleBreakReminders)))
            }
            rows.append(row)
        }
        if waterDue {
            let t = rowHeader(icon: "💧", title: "ดื่มน้ำหน่อยนะ", titleColor: theme.running, dot: theme.running,
                              status: "วันนี้ \(waterToday) แก้ว", statusColor: theme.secondary, width: w)
            t.append(rowLine("คลิกเมื่อดื่มแล้ว · คลิกขวาเพื่อเลื่อน", size: 11, color: theme.secondary))
            let row = RowView(text: t, width: w, clickable: true)
            row.accent = theme.running
            row.onClick = { [weak self] in self?.waterDone() }
            row.onRightClick = { e in
                menu(row, e, done: ("ดื่มแล้ว ✓", #selector(PetController.waterDone)), snooze: #selector(PetController.waterSnooze(_:)),
                     off: ("ปิดการเตือนให้ดื่มน้ำ", #selector(PetController.toggleWaterReminders)))
            }
            rows.append(row)
        }
        return rows
    }

    func breakSignature() -> String {
        (breakDue ? "B\(workedMinutes(Date().timeIntervalSince1970))\(breakLength)" : "") + (waterDue ? "W\(waterToday)" : "")
    }

    // MARK: quiet mode

    /// Asks CoreAudio and the displays (every 3 s, off the main thread); a call counts once two polls agree.
    func pollQuiet() {
        guard !Self.snapshotRun, quietAuto else { (callApp, callSeen, mirroring) = (nil, nil, false); return }
        let (wantCall, wantMirror) = (quietOnCall, quietOnMirror)
        DispatchQueue.global(qos: .utility).async {
            let mic = wantCall ? QuietWatch.micUser() : nil
            let mirror = wantMirror && QuietWatch.mirroring()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let call = mic != nil && self.callSeen != nil ? mic : nil
                self.callSeen = mic
                guard call != self.callApp || mirror != self.mirroring else { return }
                (self.callApp, self.mirroring) = (call, mirror)
                self.refresh()
            }
        }
    }

    /// Why automatic quiet applies now, as shown in the menu; nil when nothing sets it off.
    func quietCause(_ now: Double) -> String? {
        // Debug: ANGELING_QUIET=call|meeting|mirror|manual puts a snapshot in quiet mode.
        if let fake = ProcessInfo.processInfo.environment["ANGELING_QUIET"] {
            return ["call": "กำลังคุยสาย", "meeting": "อยู่ในนัด", "mirror": "กำลัง mirror จอ"][fake] ?? "เปิดเอง"
        }
        guard quietAuto else { return nil }
        if quietOnCall, let id = callApp { return "กำลังคุยสาย" + (QuietWatch.appName(id).map { " \($0)" } ?? "") }
        if quietOnMirror && mirroring { return "กำลัง mirror จอ" }
        if quietOnMeeting && inMeeting(now) { return "อยู่ในนัด" }
        return nil
    }
    func quietLabel(_ now: Double) -> String { quietManual ? "เปิดเอง" : quietCause(now) ?? "" }

    /// Turns quiet mode on and off as its causes come and go. Going quiet hides the bubble (and the
    /// pet, when set so); coming back shows them again and calls once for whatever is still waiting.
    func updateQuiet(_ now: Double) {
        let cause = quietCause(now)
        if cause == nil { quietSkipped = false }
        let q = quietManual || (cause != nil && !quietSkipped)
        guard q != quiet else { return }
        quiet = q
        lastRowsSig = ""
        if q {
            if quietHidesPet { panel.orderOut(nil) }
        } else {
            if !petHidden { panel.orderFrontRegardless() }
            let waiting = sessions.contains { $0.1 == "waiting" }
            guard didFirstRefresh, waiting || !ringing(now).isEmpty else { return }
            if waiting ? popWhenWaiting : true { popOut() }
            setOverride("waving", for: 1.5)
            if !ringing(now).isEmpty { chime(1) }
            else if waitSound && !Self.snapshotRun { alarmSound("Funk")?.play() }
        }
    }

    /// The menu's switch: off when quiet (an automatic one stays off until its cause ends), else on by hand.
    @objc func toggleQuiet() {
        if quiet { quietManual = false; quietSkipped = true } else { quietManual = true; quietSkipped = false }
        refresh()
    }
    func setQuietAuto(_ on: Bool) { d.set(on, forKey: "quietAuto"); callSeen = nil; pollQuiet(); refresh() }

    /// A tucked-away Angeling comes back out, except in quiet mode.
    func popOut() {
        guard petHidden, !quiet else { return }
        petHidden = false
        panel.orderFrontRegardless()
    }

    // MARK: themed row text

    /// A row's first line. Minimal themes: "● title ⇥ status" with the status right-aligned;
    /// Classic: "icon title  status".
    func rowHeader(icon: String, title: String, titleColor: NSColor, dot: NSColor, status: String, statusColor: NSColor,
                   statusBold: Bool = false, width: CGFloat) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        let statusFont = statusBold ? NSFont.boldSystemFont(ofSize: 11) : NSFont.systemFont(ofSize: 11)
        if theme.minimal {
            out.append(NSAttributedString(string: dotPrefix, attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: dot, .baselineOffset: 1]))
            let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let tabStop = width - 22
            // Shorten a long title so the right-aligned status stays on the same line
            let statusWidth = status.isEmpty ? 0 : ceil(NSAttributedString(string: status, attributes: [.font: statusFont]).size().width) + 10
            let fitted = fit(title, font: titleFont, maxWidth: tabStop - dotIndent - statusWidth)
            out.append(NSAttributedString(string: fitted, attributes: [.font: titleFont, .foregroundColor: theme.text]))
            if !status.isEmpty { out.append(NSAttributedString(string: "\t" + status, attributes: [.font: statusFont, .foregroundColor: statusColor])) }
            let para = NSMutableParagraphStyle()
            para.tabStops = [NSTextTab(textAlignment: .right, location: tabStop)]
            out.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: out.length))
        } else {
            out.append(NSAttributedString(string: "\(icon) \(title)", attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: titleColor]))
            if !status.isEmpty { out.append(NSAttributedString(string: "  " + status, attributes: [.font: statusFont, .foregroundColor: statusColor])) }
        }
        return out
    }

    /// `s` cut down with a trailing "…" until it fits in `maxWidth` points.
    func fit(_ s: String, font: NSFont, maxWidth: CGFloat) -> String {
        let width = { (t: String) in NSAttributedString(string: t, attributes: [.font: font]).size().width }
        if width(s) <= maxWidth { return s }
        var chars = Array(s)
        while !chars.isEmpty && width(String(chars) + "…") > maxWidth { chars.removeLast() }
        return String(chars) + "…"
    }

    let dotPrefix = "●  "
    /// Width of the dot and its gap, so minimal themes line later lines up under the title.
    lazy var dotIndent: CGFloat = ceil(NSAttributedString(string: dotPrefix, attributes: [.font: NSFont.systemFont(ofSize: 9)]).size().width)

    /// One more line of a row, under its header.
    func rowLine(_ text: String, size: CGFloat = 12, color: NSColor? = nil, bold: Bool = false) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
                                                .foregroundColor: color ?? theme.text]
        if theme.minimal {
            let para = NSMutableParagraphStyle()
            para.firstLineHeadIndent = dotIndent
            para.headIndent = dotIndent
            a[.paragraphStyle] = para
        }
        return NSAttributedString(string: "\n" + text, attributes: a)
    }

    /// Ringing reminders (orange, stay until handled) and ones due within 15 minutes.
    func reminderRows(width w: CGFloat, ringingOnly: Bool = false) -> [RowView] {
        let now = Date().timeIntervalSince1970
        var rows: [RowView] = []
        for r in ringing(now) {
            let t = rowHeader(icon: "⏰", title: "ถึงเวลาแล้ว!", titleColor: theme.alarm, dot: theme.alarm,
                              status: reminderWhen(r.date), statusColor: theme.secondary, width: w)
            t.append(rowLine(r.title, size: 13, bold: true))
            t.append(rowLine("คลิกเมื่อทำแล้ว · คลิกขวาเพื่อเลื่อน", size: 11, color: theme.secondary))
            let row = RowView(text: t, width: w, clickable: true)
            row.accent = theme.alarm
            row.onClick = { [weak self] in self?.reminderDone(id: r.id) }
            row.onRightClick = { [weak self] e in
                guard let self else { return }
                NSMenu.popUpContextMenu(self.reminderMenu(r, ringing: true), with: e, for: row)
            }
            rows.append(row)
        }
        guard !ringingOnly else { return rows }
        for r in upcoming(now) {
            let mins = Int(ceil((r.alertAt - now) / 60))
            let t = rowHeader(icon: "⏰", title: "อีก \(mins) นาที", titleColor: theme.alarm, dot: theme.alarm,
                              status: reminderWhen(r.alertAt), statusColor: theme.secondary, width: w)
            t.append(rowLine(r.title))
            let row = RowView(text: t, width: w, clickable: true)
            row.toolTip = "คลิกขวาเพื่อลบการเตือน"
            row.onRightClick = { [weak self] e in
                guard let self else { return }
                NSMenu.popUpContextMenu(self.reminderMenu(r, ringing: false), with: e, for: row)
            }
            rows.append(row)
        }
        return rows
    }

    func reminderSignature() -> String {
        let now = Date().timeIntervalSince1970
        return ringing(now).map { "R\($0.id)\($0.title)" }.joined() + "|"
            + upcoming(now).map { "U\($0.id)\($0.title)\(Int(ceil(($0.alertAt - now) / 60)))" }.joined()
    }

    func statusIcon() -> NSImage? {
        guard let f = sheet.frame(row: 0, col: 0) else { return nil }
        let img = NSImage(size: NSSize(width: 20, height: 20))
        img.lockFocus()
        f.draw(in: NSRect(x: 0, y: -1, width: 20, height: 21.6))
        img.unlockFocus()
        return img
    }

    // MARK: animation

    func play(_ name: String) {
        guard name != animName || frameTimer == nil else { return }
        animName = name
        frameIndex = 0
        showFrame()
    }

    func showFrame() {
        frameTimer?.invalidate()
        let a = sheet.anims[animName] ?? sheet.anims["idle"]!
        pet.image = sheet.frame(row: a.row, col: frameIndex)
        let dur = a.durations[frameIndex] / 1000
        frameTimer = Timer.scheduledTimer(withTimeInterval: dur, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.frameIndex + 1 < a.durations.count {
                self.frameIndex += 1
            } else if a.loops {
                self.frameIndex = 0
            } else {
                self.overrideAnim = nil
                self.refresh()
                return
            }
            self.showFrame()
        }
    }

    func setOverride(_ name: String, for seconds: Double) {
        overrideAnim = name
        overrideUntil = Date().addingTimeInterval(seconds)
        animName = ""
        play(name)
    }

    // MARK: interaction

    /// Clicking Angeling (or the bubble's background) brings up the most recently active Claude session.
    func clicked() {
        setOverride("jumping", for: 1.0)
        openLatest()
        if sessions.allSatisfy({ $0.1 == "idle" }) { showEmote("slur", for: 2.5) }
        refresh()
    }

    func dragging(_ dx: CGFloat) {
        let name = dx >= 0 ? "running-right" : "running-left"
        overrideAnim = name
        overrideUntil = .distantFuture
        play(name)
    }

    func dragEnded() {
        overrideAnim = nil
        let o = panel.frame.origin
        d.set(o.x, forKey: "x")
        d.set(o.y, forKey: "y")
        refresh()
    }

    func openLatest() {
        // Prefer the newest session that is still working (or waiting on you); else the newest of all.
        let latest = { (xs: [SessionState]) in xs.max(by: { ($0.updated ?? 0) < ($1.updated ?? 0) }) }
        let active = sessions.filter { ["running", "review", "waiting", "failed"].contains($0.1) }.map { $0.0 }
        if let s = latest(active) ?? latest(sessions.map { $0.0 }) {
            Focus.open(s)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func openSession(_ s: SessionState) {
        setOverride("waving", for: 0.8)
        Focus.open(s)
    }

    func dismiss(_ s: SessionState) {
        if let id = s.session { dismissed[id] = s.updated ?? 0 }
        refresh()
    }

    /// The 💬 on a session's row: opens the message field under it, or closes it again.
    func toggleChat(_ s: SessionState) {
        guard let id = s.session else { return }
        let closing = chatSession == id
        endChat()
        guard !closing else { refresh(); return }
        chatSession = id
        refresh()   // the row makes room and the field lands on it
        guard chatSession == id else { return }   // its row isn't on screen
        panel.typing = true
        panel.makeKey()
        panel.makeFirstResponder(chatInput.field)
    }

    func endChat() {
        guard chatSession != nil else { return }
        chatSession = nil
        chatInput.field.stringValue = ""
        let wasKey = panel.isKeyWindow
        panel.makeFirstResponder(nil)
        chatInput.removeFromSuperview()
        panel.typing = false
        // A key window that is ordered out hands the keyboard back to the app in front.
        if wasKey { panel.orderOut(nil); if !petHidden { panel.orderFrontRegardless() } }
    }

    func sendChat(_ text: String) {
        guard let id = chatSession else { return }
        guard SessionChat.send(text, to: id) else { NSSound.beep(); return }
        endChat()
        setOverride("waving", for: 0.8)
        showEmote("heh", for: 2)
        refresh()
    }

    /// Puts the message field over the room its session's row keeps under the text.
    func placeChatInput() {
        guard let id = chatSession else { return }
        guard bubbleSize != .zero, let row = bubble.subviews.compactMap({ $0 as? RowView }).first(where: { $0.sessionID == id }) else {
            endChat()   // its row left the bubble (quiet mode, a hidden list)
            return
        }
        chatInput.style()
        chatInput.frame = NSRect(x: row.frame.minX + 8, y: row.frame.minY + 6, width: row.frame.width - 16, height: ChatInput.height)
        if chatInput.superview !== bubble { bubble.addSubview(chatInput) }
    }

    // Menus: the pet's right-click menu and the menu bar menu share items.
    func makeMenu(forStatusBar: Bool) -> NSMenu {
        let m = NSMenu()
        func item(_ title: String, _ sel: Selector, on: Bool = false, key: String = "") {
            let i = m.addItem(withTitle: title, action: sel, keyEquivalent: key)
            i.target = self
            i.state = on ? .on : .off
        }
        if forStatusBar {
            let live = visibleSessions()
            if live.isEmpty {
                m.addItem(withTitle: "ยังไม่มี session", action: nil, keyEquivalent: "").isEnabled = false
            }
            for (s, st) in live {
                let i = m.addItem(withTitle: "\(icons[st] ?? "") \(s.project ?? "?") — \(statusLabel[st] ?? "")",
                                  action: #selector(menuOpenSession(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = s.session
                i.toolTip = s.text
            }
            m.addItem(.separator())
            if !limitProviders.isEmpty {
                for i in limitMenuItems() { m.addItem(i) }
                m.addItem(.separator())
            }
            item(petHidden ? "แสดง Angeling" : "ซ่อน Angeling", #selector(togglePet))
        } else {
            item(expanded ? "ย่อรายการ" : "ดูทุก session", #selector(toggleExpand))
        }
        if updateAvailable && !updating {
            item("🎁 อัปเดตเป็นเวอร์ชัน \(latestVersion ?? "")", #selector(runUpdate))
            m.addItem(.separator())
        }
        item("⏰ ตั้งเตือน… (⌥⌘R)", #selector(newReminder))
        let list = NSMenu()
        if reminders.items.isEmpty {
            list.addItem(withTitle: "ยังไม่มีการเตือน", action: nil, keyEquivalent: "").isEnabled = false
        }
        let now = Date().timeIntervalSince1970
        for r in reminders.items {
            let i = list.addItem(withTitle: "\(reminderWhen(r.alertAt)) — \(r.title)", action: nil, keyEquivalent: "")
            i.submenu = reminderMenu(r, ringing: r.alertAt <= now)
        }
        m.addItem(withTitle: "การเตือนที่ตั้งไว้ (\(reminders.items.count))", action: nil, keyEquivalent: "").submenu = list
        if showMeetings {
            // Today's and tomorrow's events that haven't ended; click one to join it.
            let next = meetings.filter { $0.end > now }.prefix(10)
            let agenda = NSMenu()
            if next.isEmpty {
                let none = reminders.calendarAccess || !meetings.isEmpty ? "ไม่มีนัดถึงสิ้นวันพรุ่งนี้" : "ยังไม่ได้รับสิทธิ์เข้าถึงปฏิทิน"
                agenda.addItem(withTitle: none, action: nil, keyEquivalent: "").isEnabled = false
            }
            for mt in next {
                let i = agenda.addItem(withTitle: "\(reminderWhen(mt.start)) — \(mt.title)" + (mt.service.map { " (\($0))" } ?? ""),
                                       action: #selector(meetingJoin(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = mt.id
            }
            m.addItem(withTitle: "📅 นัดถัดไป (\(next.count))", action: nil, keyEquivalent: "").submenu = agenda
        }
        if breakReminders { item("☕ พักแล้ว (ทำงานมา \(workedMinutes(now)) จาก \(breakEvery) นาที)", #selector(breakDone)) }
        m.addItem(.separator())
        item(quiet ? "🤫 โหมดเงียบ (\(quietLabel(now))) — คลิกเพื่อปิด" : "🤫 โหมดเงียบ", #selector(toggleQuiet), on: quiet)
        if !forStatusBar { item("ซ่อน Angeling (⌥⌘A)", #selector(togglePet)) }
        item("ล้าง session ที่เสร็จแล้ว", #selector(clearDone))
        m.addItem(.separator())
        item("ตั้งค่า… (⌘,)", #selector(openSettings))
        item("ปิด Angeling", #selector(quit))
        return m
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        for i in makeMenu(forStatusBar: true).items { i.menu?.removeItem(i); menu.addItem(i) }
    }

    func showCharacter(_ id: String) {
        guard id != shownCharacter else { return }
        shownCharacter = id
        sheet = PetController.sprite(id, angeling: angeling)
        frameIndex = 0   // characters differ in frame counts
        showFrame()
    }

    @objc func menuOpenSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let s = sessions.first(where: { $0.0.session == id })?.0 else { return }
        openSession(s)
    }
    @objc func toggleExpand() { expanded.toggle(); d.set(expanded, forKey: "expanded"); activityHidden = false; refresh() }
    var hoverHide: DispatchWorkItem?
    func hover(_ on: Bool) {
        hoverHide?.cancel()
        if on { toggle.isHidden = false; return }
        let w = DispatchWorkItem { [weak self] in self?.toggle.isHidden = true }
        hoverHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w) // time to move onto the toggle
    }

    // The eye button is the bubble's only show / hide control, so showing it again brings back the full list.
    @objc func toggleActivity() { activityHidden.toggle(); expanded = !activityHidden; d.set(expanded, forKey: "expanded"); refresh() }
    @objc func togglePet() {
        // Tucked away by quiet mode rather than by hand: asking for Angeling back ends the quiet.
        if quiet && quietHidesPet && !petHidden { toggleQuiet(); return }
        petHidden.toggle()
        if petHidden { panel.orderOut(nil) } else { panel.orderFrontRegardless(); setOverride("waving", for: 1.2) }
        refresh()
    }
    @objc func toggleShow(_ sender: NSMenuItem) {
        guard let k = sender.representedObject as? String else { return }
        d.set(!flag(k), forKey: k)
        refresh()
    }
    func setTheme(_ id: String) {
        d.set(id, forKey: "theme")
        refresh()
    }
    func setCharacter(_ id: String) {
        d.set(id, forKey: "character")
        showCharacter(id)
        refresh()
        statusItem.button?.image = statusIcon()
        setOverride("waving", for: 1.2)
    }
    @objc func toggleLine() { d.set(!showLine, forKey: "showLine"); lineDismissed = nil; pollLine(); refresh() }
    @objc func openLine() { setOverride("waving", for: 0.8); LineWatch.open() }
    @objc func dismissLine() { lineDismissed = lineUnread; refresh() }
    @objc func toggleDiscord() { d.set(!showDiscord, forKey: "showDiscord"); discordDismissed = nil; pollLine(); refresh() }
    @objc func openDiscord() { setOverride("waving", for: 0.8); DiscordWatch.open() }
    @objc func dismissDiscord() { discordDismissed = discordUnread; refresh() }
    @objc func clearDone() {
        let now = Date().timeIntervalSince1970
        for s in loadSessions() where ["done", "idle"].contains(effective(s, now: now)) {
            if let id = s.session { try? FileManager.default.removeItem(at: stateDir.appendingPathComponent("\(id).json")) }
        }
        refresh()
    }
    @objc func quit() { NSApp.terminate(nil) }
    lazy var settings = SettingsWindow(controller: self)
    @objc func openSettings() { settings.show() }

    // MARK: state -> view

    func visibleSessions() -> [(SessionState, String)] {
        sessions.filter { s, st in
            if st == "idle" { return false }
            guard let id = s.session, let stamp = dismissed[id] else { return true }
            return (s.updated ?? 0) > stamp
        }
    }

    func refresh() {
        applyTheme()
        let now = Date().timeIntervalSince1970
        updateQuiet(now)
        let previouslyWaiting = Set(sessions.filter { $0.1 == "waiting" }.compactMap { $0.0.session })
        sessions = loadSessions().map { ($0, effective($0, now: now)) }
            .sorted { a, b in
                priority(a.1) != priority(b.1) ? priority(a.1) > priority(b.1) : (a.0.updated ?? 0) > (b.0.updated ?? 0)
            }
        // Forget answers once the hook has picked them up and removed its request.
        answeredPermits = answeredPermits.filter { FileManager.default.fileExists(atPath: permitDir.appendingPathComponent("\($0).json").path) }
        // Quiet mode leaves permission prompts to Claude Code: no rows here, so no hotkeys either.
        permits = permitButtons && !quiet ? loadPermits().filter { !answeredPermits.contains($0.id) && (permitQuestions || $0.questions == nil) } : []
        questionPicks = questionPicks.filter { id, _ in permits.contains { $0.id == id } }
        questionStep = questionStep.filter { id, _ in permits.contains { $0.id == id } }
        // Debug: ANGELING_PERMIT_STEP=n shows question n (count = summary), earlier ones answered with their first choice.
        if let raw = ProcessInfo.processInfo.environment["ANGELING_PERMIT_STEP"], let n = Int(raw) {
            for p in permits { if let qs = p.questions {
                questionStep[p.id] = min(n, qs.count)
                for i in 0..<min(n, qs.count) { questionPicks[p.id, default: [:]][i] = qs[i].options.first.map { [$0.label] } ?? [] }
            } }
        }
        syncPermitKeys()
        // Sessions that take a typed message. Debug: ANGELING_CHAT=1 makes every session one.
        if ProcessInfo.processInfo.environment["ANGELING_CHAT"] == "1" {
            chatCapable = Set(sessions.compactMap { $0.0.session })
        } else if sessionChat {
            (chatCapable, chatQueued) = SessionChat.scan(known: Set(sessions.compactMap { $0.0.session }))
        } else {
            (chatCapable, chatQueued) = ([], [])
        }
        if let id = chatSession, !chatCapable.contains(id) { endChat() }
        let live = visibleSessions()
        let primary = live.first
        checkReminders(now)
        checkMeetings(now)
        checkBreaks(now)

        // A tucked-away Angeling pops back out when a session starts waiting on you.
        let newlyWaiting = live.contains { $0.1 == "waiting" && !previouslyWaiting.contains($0.0.session ?? "") }
        if popWhenWaiting && newlyWaiting && didFirstRefresh { popOut() }
        if newlyWaiting && didFirstRefresh && waitSound && !quiet && ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] == nil {
            alarmSound("Funk")?.play()
        }

        // Pet animation
        if let o = overrideAnim, Date() < overrideUntil {
            play(o)
        } else if !ringing(now).isEmpty {
            overrideAnim = nil
            play("waving")
        } else {
            overrideAnim = nil
            var st = primary?.1 ?? "idle"
            let key = "\(primary?.0.session ?? "")|\(primary?.0.state ?? "")|\(primary?.0.updated ?? 0)"
            if st == "done" {
                // Celebrate on arrival, then wave for a bit, then rest.
                if key != lastPrimaryKey && lastPrimaryKey != "" { lastPrimaryKey = key; setOverride("jumping", for: 1.2); layout(live); return }
                let age = now - (primary?.0.updated ?? 0)
                st = age < 8 ? "waving" : "idle"
            }
            lastPrimaryKey = key
            play(st)
        }
        updateEmote(live, now: now)
        didFirstRefresh = true
        layout(live)
    }

    // MARK: emotes
    //   /heh  got a new task        /lv   task finished       /wah  needs your input (stays)
    //   /omg  a tool failed         /swt  still grinding after 5 min
    //   /slur nothing to do for a while (or poked while idle) — hungry for work

    func showEmote(_ name: String, for seconds: Double) {
        guard let img = emoteImages[name] else { return }
        if emoteName != name {
            emoteName = name
            emote.image = img
        }
        emoteUntil = Date().addingTimeInterval(seconds)
        emote.isHidden = false
        placeEmote()
    }

    func placeEmote() { layout(visibleSessions()) }

    func updateEmote(_ live: [(SessionState, String)], now: Double) {
        var pick: (String, Double, Int)?   // name, seconds, priority
        func offer(_ n: String, _ secs: Double, _ pr: Int) { if pick == nil || pr > pick!.2 { pick = (n, secs, pr) } }

        for (s, st) in sessions {
            guard let id = s.session else { continue }
            let prev = prevStates[id]
            let updated = s.updated ?? 0
            if didFirstRefresh, prev?.0 != st || (st == "running" && s.text == "รับงานแล้ว!" && prev?.1 != updated) {
                switch st {
                case "waiting": offer("wah", 4, 5)
                case "failed": offer("omg", 3, 4)
                case "done": offer("lv", 4, 3)
                case "running", "review":
                    if prev == nil || ["idle", "done"].contains(prev!.0) || s.text == "รับงานแล้ว!" { offer("heh", 3, 2) }
                default: break
                }
            }
            // Track continuous work for the sweat drop.
            if st == "running" || st == "review" {
                if runningSince[id] == nil || !["running", "review"].contains(prev?.0 ?? "") {
                    runningSince[id] = now; sweatShown.remove(id)
                }
                if let t0 = runningSince[id], now - t0 > 300, !sweatShown.contains(id) {
                    sweatShown.insert(id); offer("swt", 3, 1)
                }
            } else {
                runningSince[id] = nil
            }
            prevStates[id] = (st, updated)
        }

        let busy = live.contains { ["running", "review", "waiting", "failed"].contains($0.1) }
        if busy { lastActive = Date() }
        // Bored: nothing happening for 10 min -> drool now and then.
        if !busy, Date().timeIntervalSince(lastActive) > 600, Date().timeIntervalSince(lastSlur) > 600 {
            lastSlur = Date(); offer("slur", 3, 0)
        }

        if let p = pick { showEmote(p.0, for: p.1) }
        else if Date() > emoteUntil {
            // Keep calling for help while someone is waiting on you.
            if !ringing(now).isEmpty { showEmote("omg", for: 1) }
            else if live.first?.1 == "waiting" { showEmote("wah", for: 1) }
            else if !emote.isHidden { emote.isHidden = true; emoteName = nil; emote.image = nil; placeEmote() }
        }
    }

    func layout(_ live: [(SessionState, String)]) {
        guard !petHidden else { return }
        // Rebuilding every tick would swallow clicks and hover, so only rebuild on change.
        // A hidden bubble still shows ringing reminders and, unless turned off, sessions that need you.
        let waiting = live.filter { $0.1 == "waiting" }
        let urgent = popWhenWaiting ? waiting : []
        let sig = quiet ? "quiet" : activityHidden ? "hidden|" + reminderSignature() + "|" + meetingSignature(soonOnly: true) + breakSignature() + "|" + rowsSignature(urgent) : rowsSignature(live)
        if sig != lastRowsSig {
            lastRowsSig = sig
            let rows = quiet ? [] : activityHidden ? reminderRows(width: winWidth - bubble.pad * 2, ringingOnly: true)
                                        + meetingRows(width: winWidth - bubble.pad * 2, soonOnly: true) + breakRows(width: winWidth - bubble.pad * 2)
                                        + makeRows(urgent, urgentOnly: true)
                                      : makeRows(live)
            bubbleSize = rows.isEmpty ? .zero : bubble.set(rows: rows, width: winWidth)
            placeChatInput()
        }
        let showBubble = bubbleSize != .zero
        bubble.isHidden = !showBubble
        // "!" whenever a session needs you; otherwise the active count while the bubble is hidden.
        let active = live.filter { ["failed", "running", "review"].contains($0.1) }.count
        badge.label = waiting.isEmpty ? nil : "!"
        badge.count = !waiting.isEmpty ? waiting.count : activityHidden || quiet ? active : 0
        // Menu bar: the same number as the badge, shown even while the bubble is open.
        let count = waiting.isEmpty ? active : waiting.count
        statusItem.button?.title = (quiet ? " 🤫" : "") + (count > 0 ? " \(count)" : "")
        pet.toolTip = quiet ? "โหมดเงียบ (\(quietLabel(Date().timeIntervalSince1970))) · คลิกขวาเพื่อปิด" : nil

        // The limits sit on the bubble's top row; when that row isn't showing, a small bar under the pet does.
        // With more than one provider on, each gets its own bar, Claude on top, and its name on the label.
        let providers = limitProviders
        var shownBars: [LimitBar] = []
        for p in LimitProvider.allCases {
            let bar = limitBars[p]!, state = limitState(p)
            bar.isHidden = true
            guard providers.contains(p), limitPlace != "auto" || !(showBubble && limitInBubble), state != .off else { continue }
            bar.isHidden = false
            shownBars.append(bar)
            bar.style = limitStyle
            bar.outline = limitOutline
            bar.barScale = limitBarScale
            bar.remaining = limitsLeft
            bar.week = nil
            bar.five = nil
            bar.scoped = []
            bar.icon = nil
            bar.chipUsed = nil
            bar.hoverText = nil
            let name = providers.count > 1 ? p.name : nil
            if limitStyle == "chip" {
                // Icon and one number: the 5-hour window when it shows (it runs out sooner); the rest is in the tooltip.
                bar.icon = p.icon
                var label = "…"
                var models: [ScopedLimit] = []
                if case let .data(allWeek, allFive, scoped) = state {
                    models = scoped
                    bar.hoverText = limitBarText(name: nil, week: allWeek, five: allFive, scoped: scoped, stale: limitStale[p])
                    let (week, five) = shownLimits(allWeek, allFive)
                    if let win = five ?? week {
                        label = "\(Int((limitsLeft ? 100 - win.used : win.used).rounded()))"
                        bar.chipUsed = win.used
                    }
                }
                let text = NSMutableAttributedString(string: label, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                                                                                 .foregroundColor: bar.chipUsed.map { $0 < 60 ? NSColor.white : limitBarColor($0) } ?? NSColor(white: 1, alpha: 0.7)])
                // A model's own weekly limit follows, smaller: "88  Fable 50".
                for m in models {
                    text.append(NSAttributedString(string: "  \(m.name) ", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor(white: 1, alpha: 0.7)]))
                    let used = m.window.used
                    text.append(NSAttributedString(string: "\(Int((limitsLeft ? 100 - used : used).rounded()))",
                                                   attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
                                                                .foregroundColor: used < 60 ? NSColor.white : limitBarColor(used)]))
                }
                bar.text = text
            } else if case let .data(allWeek, allFive, allScoped) = state {
                let (week, five) = shownLimits(allWeek, allFive), scoped = allScoped   // a model's own limit always shows
                bar.text = limitBarText(name: name, week: week, five: five, scoped: scoped, stale: limitStale[p])
                bar.week = week
                bar.five = five
                bar.scoped = scoped.map { $0.window }
            } else {
                // Say so rather than show nothing: Claude's limits only arrive when a Claude Code status line redraws.
                bar.text = NSAttributedString(string: "\(name ?? "limit"): " + (state == .waiting ? "รอข้อมูล…" : "ยังไม่มีข้อมูล"),
                                              attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor(white: 1, alpha: 0.8)])
            }
            bar.toolTip = limitTooltip(p)
            bar.needsDisplay = true
        }
        let barGap: CGFloat = 4
        let chips = limitStyle == "chip"   // chips sit side by side; the other styles stack
        let barsHeight = chips ? shownBars.map { $0.size.height }.max() ?? 0
            : shownBars.reduce(0) { $0 + $1.size.height } + barGap * CGFloat(max(shownBars.count - 1, 0))
        let petBase: CGFloat = shownBars.isEmpty ? 0 : barsHeight + 2

        // Emote floats above the head (like in RO); the bubble moves up to make room for it.
        var emoteRect = NSRect.zero
        if !emote.isHidden, let img = emote.image {
            let sz = img.size
            let petX = (winWidth - petSize.width) / 2
            emoteRect = NSRect(x: round(petX + petSize.width / 2 - sz.width / 2 - 12), y: petBase + petSize.height - 12,
                               width: sz.width, height: sz.height)
        }
        let bubbleY = max(petBase + petSize.height - 4, emoteRect.maxY - 12)
        let h = showBubble ? bubbleY + bubbleSize.height : max(petBase + petSize.height, emoteRect.maxY)
        var f = panel.frame
        if f.height != h || f.width != winWidth {
            f.size = NSSize(width: winWidth, height: h) // origin (bottom) stays put, grows upward
            panel.setFrame(f, display: true)
        }
        keepOnScreen()
        pet.frame = NSRect(x: (winWidth - petSize.width) / 2, y: petBase, width: petSize.width, height: petSize.height)
        if chips {
            let total = shownBars.reduce(0) { $0 + $1.size.width } + barGap * CGFloat(max(shownBars.count - 1, 0))
            var x = round((winWidth - total) / 2)
            for bar in shownBars {
                let sz = bar.size
                bar.frame = NSRect(x: x, y: 1, width: sz.width, height: sz.height)
                x += sz.width + barGap
            }
        } else {
            var barY: CGFloat = 1
            for bar in shownBars.reversed() {
                let sz = bar.size
                bar.frame = NSRect(x: round((winWidth - sz.width) / 2), y: barY, width: sz.width, height: sz.height)
                barY += sz.height + barGap
            }
        }
        badge.frame = NSRect(x: pet.frame.maxX - 16, y: pet.frame.maxY - 22, width: 18, height: 18)
        // Collapsed lists leave LINE and Discord out, so their counts go on the pet.
        lineBadge.count = (activityHidden || !expanded) && showLine && !quiet ? lineUnread : 0
        lineBadge.frame = NSRect(x: pet.frame.minX - lineBadge.width + 16, y: pet.frame.maxY - 22, width: lineBadge.width, height: 18)
        discordBadge.count = (activityHidden || !expanded) && showDiscord && !quiet ? discordUnread : 0
        let discordY = lineBadge.count > 0 ? pet.frame.maxY - 42 : pet.frame.maxY - 22  // stacks under LINE's
        discordBadge.frame = NSRect(x: pet.frame.minX - discordBadge.width + 16, y: discordY, width: discordBadge.width, height: 18)
        toggle.frame = NSRect(x: pet.frame.minX - 32, y: petBase + 22, width: 28, height: 22)
        toggle.shown = !activityHidden
        emote.frame = emoteRect
        if showBubble {
            bubble.frame = NSRect(x: 0, y: bubbleY, width: bubbleSize.width, height: bubbleSize.height)
            bubble.needsDisplay = true
        }
    }

    func rowsSignature(_ live: [(SessionState, String)]) -> String {
        let now = Date().timeIntervalSince1970
        let idleQuiet = live.first.map { $0.1 == "idle" && now - ($0.0.updated ?? 0) > 60 } ?? true
        let lineSig = (updateAvailable ? "U\(latestVersion ?? "")\(updating)\(releaseNotes[latestVersion ?? ""]?.count ?? 0)" : "")
            + (whatsNew.map { "W\($0)\(releaseNotes[$0]?.count ?? 0)" } ?? "")
            + (lineVisible ? "L\(lineUnread)" : "-")
            + (discordVisible ? "|D\(discordUnread)" : "")
        let limitSig = limitProviders.map { "\($0.rawValue)\(limitState($0).signature)\(limitStale[$0].map { "~\(Int($0.timeIntervalSince1970))" } ?? "")" }.joined()
        let permitSig = permits.map { p in p.id + "s\(questionStep[p.id] ?? 0)\(questionNudge.contains(p.id))" + (questionPicks[p.id].map { "\($0.sorted { $0.key < $1.key }.map { $0.value })" } ?? "") }.joined(separator: ",")
        let chatSig = "C\(chatSession ?? "")\(chatCapable.sorted().joined())Q\(chatQueued.sorted().joined())"
        return "\(expanded)|\(chatSig)|\(permitSig)|\(limitSig)\(limitsLeft)\(limitPlace)\(limitWindows)|\(showTask)\(showText)\(showPlan)|\(idleQuiet)|\(lineSig)|\(reminderSignature())|\(meetingSignature())\(breakSignature())|" + live.map { s, st in
            "\(s.session ?? "")\(st)\(s.updated ?? 0)"
        }.joined(separator: ",")
    }

    /// Clamp the window into the visible area of whichever screen holds the pet.
    func keepOnScreen() {
        var f = panel.frame
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: f.midX, y: f.minY + 50)) } ?? NSScreen.main
        guard let v = screen?.visibleFrame else { return }
        f.origin.x = min(max(f.origin.x, v.minX), v.maxX - f.width)
        f.origin.y = min(max(f.origin.y, v.minY), v.maxY - f.height)
        if f.origin != panel.frame.origin { panel.setFrameOrigin(f.origin) }
    }

    func makeRows(_ live: [(SessionState, String)], urgentOnly: Bool = false) -> [RowView] {
        let w = winWidth - bubble.pad * 2
        let chatRoom: CGFloat = 24   // kept clear at the right of a session's first line, for its 💬
        let normal = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 12), .foregroundColor: theme.text]
        let dim = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 11), .foregroundColor: theme.secondary]

        func rowText(_ s: SessionState, _ st: String, detailed: Bool) -> NSAttributedString {
            var status = statusLabel[st] ?? ""
            if let plan = s.plan, !plan.isEmpty { status += " · \(plan.filter { $0.s == "completed" }.count)/\(plan.count)" }
            let statusColor = ["waiting", "done"].contains(st) || (theme.minimal && st == "failed") ? theme.color(st) : theme.secondary
            // The header stops short of the 💬 in the row's corner.
            let chat = chatCapable.contains(s.session ?? "")
            let out = rowHeader(icon: icons[st] ?? "", title: s.project ?? "?", titleColor: theme.project, dot: theme.color(st),
                                status: status, statusColor: statusColor, statusBold: ["waiting", "done"].contains(st), width: w - (chat ? chatRoom : 0))
            if chat && !theme.minimal {
                let para = NSMutableParagraphStyle()
                para.tailIndent = -chatRoom
                out.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: out.length))
            }
            if detailed && showTask, let t = s.task, !t.isEmpty { out.append(rowLine("งาน: \(t)", size: 11, color: theme.secondary)) }
            if showText, let t = s.text, !t.isEmpty { out.append(rowLine(t)) }
            if chatQueued.contains(s.session ?? "") { out.append(rowLine("ข้อความรอส่ง: ถึง Claude เมื่องานที่ทำอยู่จบ", size: 11, color: theme.secondary)) }
            if detailed && showPlan, let plan = s.plan, !plan.isEmpty {
                for p in plan {
                    let mark = p.s == "completed" ? "✓" : (p.s == "in_progress" ? "▸" : "○")
                    out.append(rowLine("  \(mark) \(p.c)", size: p.s == "in_progress" ? 12 : 11,
                                       color: p.s == "in_progress" ? theme.text : theme.secondary))
                }
            }
            return out
        }

        func sessionRow(_ s: SessionState, _ st: String, detailed: Bool) -> RowView {
            let id = s.session ?? ""
            let chat = chatCapable.contains(id), chatting = chat && chatSession == id
            let r = RowView(text: rowText(s, st, detailed: detailed), width: w, clickable: true, footer: chatting ? ChatInput.height + 8 : 0)
            r.sessionID = s.session
            if chat {
                let b = IconButton(symbol: "bubble.left")
                b.active = chatting
                b.toolTip = chatting ? "ปิดช่องพิมพ์" : "พิมพ์ข้อความถึง session นี้"
                b.frame = NSRect(x: w - 28, y: r.frame.height - 23, width: 20, height: 18)
                b.onClick = { [weak self] in self?.toggleChat(s) }
                r.addSubview(b)
            }
            r.toolTip = "คลิกเพื่อไปที่ session นี้ · คลิกขวาเพื่อซ่อนแถวนี้"
            if st == "done" {
                // Minimal themes mark a finished row with its green dot alone.
                if !theme.minimal { r.accent = theme.done }
                r.onClick = { [weak self] in self?.openSession(s); self?.dismiss(s) }
            } else if st == "waiting" {
                r.accent = theme.alert
                r.pulse = true
                r.toolTip = "Claude รอคุณอยู่ คลิกเพื่อไปตอบ"
                r.onClick = { [weak self] in self?.openSession(s) }
            } else {
                r.onClick = { [weak self] in self?.openSession(s) }
            }
            r.onRightClick = { [weak self] e in
                let m = NSMenu()
                let open = m.addItem(withTitle: "ไปที่ session นี้", action: #selector(PetController.rowMenuOpen(_:)), keyEquivalent: "")
                open.target = self; open.representedObject = s.session
                let hide = m.addItem(withTitle: "ซ่อนแถวนี้", action: #selector(PetController.rowMenuDismiss(_:)), keyEquivalent: "")
                hide.target = self; hide.representedObject = s.session
                if let self, self.sessionChat {
                    if chat {
                        let type = m.addItem(withTitle: "พิมพ์ข้อความถึง session นี้…", action: #selector(PetController.rowMenuChat(_:)), keyEquivalent: "")
                        type.target = self; type.representedObject = s.session
                        if self.chatQueued.contains(id) {
                            let drop = m.addItem(withTitle: "ยกเลิกข้อความที่รอส่ง", action: #selector(PetController.rowMenuCancelChat(_:)), keyEquivalent: "")
                            drop.target = self; drop.representedObject = s.session
                        }
                    } else {
                        let none = m.addItem(withTitle: "ยังพิมพ์ข้อความถึง session นี้ไม่ได้", action: nil, keyEquivalent: "")
                        none.isEnabled = false
                        none.toolTip = "ต้องใช้ Claude Code 2.1.345 ขึ้นไป · session ที่เปิดอยู่ก่อนติดตั้งจะใช้ได้หลังทำงานจบอีกหนึ่งรอบ"
                    }
                }
                m.addItem(.separator())
                m.addItem(withTitle: "แสดงในบับเบิล", action: nil, keyEquivalent: "").isEnabled = false
                for (title, key) in [("งานที่สั่ง (prompt)", "showTask"), ("ข้อความล่าสุด / สิ่งที่กำลังทำ", "showText"), ("Task list", "showPlan")] {
                    let i = m.addItem(withTitle: title, action: #selector(PetController.toggleShow(_:)), keyEquivalent: "")
                    i.target = self; i.representedObject = key; i.state = (self?.flag(key) ?? true) ? .on : .off
                    i.indentationLevel = 1
                }
                NSMenu.popUpContextMenu(m, with: e, for: r)
            }
            return r
        }

        func lineRow() -> RowView {
            let out = rowHeader(icon: "💬", title: "LINE", titleColor: theme.line, dot: theme.line,
                                status: "ยังไม่อ่าน \(lineUnread) ข้อความ", statusColor: theme.secondary, width: w)
            let r = RowView(text: out, width: w, clickable: true)
            r.accent = theme.line
            r.toolTip = "คลิกเพื่อเปิด LINE · คลิกขวาเพื่อซ่อน"
            r.onClick = { [weak self] in self?.openLine() }
            r.onRightClick = { [weak self] e in
                let m = NSMenu()
                for (title, sel) in [("เปิด LINE", #selector(PetController.openLine)), ("ซ่อนจนกว่าจะมีข้อความใหม่", #selector(PetController.dismissLine)),
                                     ("ปิดแจ้งเตือน LINE", #selector(PetController.toggleLine))] {
                    m.addItem(withTitle: title, action: sel, keyEquivalent: "").target = self
                }
                NSMenu.popUpContextMenu(m, with: e, for: r)
            }
            return r
        }
        func discordRow() -> RowView {
            let out = rowHeader(icon: "🎮", title: "Discord", titleColor: theme.discord, dot: theme.discord,
                                status: "ยังไม่อ่าน \(discordUnread) ข้อความ", statusColor: theme.secondary, width: w)
            if !theme.minimal { out.append(NSAttributedString(string: " (DM / @mention)", attributes: dim)) }
            let r = RowView(text: out, width: w, clickable: true)
            r.accent = theme.discord
            r.toolTip = "คลิกเพื่อเปิด Discord · คลิกขวาเพื่อซ่อน"
            r.onClick = { [weak self] in self?.openDiscord() }
            r.onRightClick = { [weak self] e in
                let m = NSMenu()
                for (title, sel) in [("เปิด Discord", #selector(PetController.openDiscord)), ("ซ่อนจนกว่าจะมีข้อความใหม่", #selector(PetController.dismissDiscord)),
                                     ("ปิดแจ้งเตือน Discord", #selector(PetController.toggleDiscord))] {
                    m.addItem(withTitle: title, action: sel, keyEquivalent: "").target = self
                }
                NSMenu.popUpContextMenu(m, with: e, for: r)
            }
            return r
        }
        // A permission prompt with its answer buttons. It replaces its session's row.
        func indented(_ a: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            guard theme.minimal else { return a }
            var a = a
            let para = NSMutableParagraphStyle()
            para.firstLineHeadIndent = dotIndent
            para.headIndent = dotIndent
            a[.paragraphStyle] = para
            return a
        }
        func diffText(_ d: EditDiff) -> NSAttributedString {
            let out = NSMutableAttributedString()
            let font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            let counts = NSMutableAttributedString(string: "\n+\(d.added)", attributes: indented([.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: theme.done]))
            counts.append(NSAttributedString(string: "  −\(d.removed)", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: theme.alert]))
            out.append(counts)
            let maxLines = 10
            for l in d.lines.prefix(maxLines) {
                let text = l.mark == "⋯" ? "  ⋯" : "\(l.mark) " + fit(l.text.replacingOccurrences(of: "\t", with: "  "), font: font, maxWidth: w - 30)
                let color = l.mark == "+" ? theme.done : l.mark == "-" ? theme.alert : theme.secondary
                var a = indented([.font: font, .foregroundColor: color])
                if l.mark != "⋯" { a[.backgroundColor] = color.withAlphaComponent(0.1) }
                out.append(NSAttributedString(string: "\n" + text, attributes: a))
            }
            if d.lines.count > maxLines {
                out.append(NSAttributedString(string: "\n  …อีก \(d.lines.count - maxLines) บรรทัด", attributes: indented([.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: theme.secondary])))
            }
            return out
        }
        func hint(_ text: String) -> NSAttributedString {
            NSAttributedString(string: "\n" + text, attributes: indented([.font: NSFont.systemFont(ofSize: 10), .foregroundColor: theme.secondary]))
        }
        func permitRows(_ p: PermitRequest) -> [RowView] {
            let session = sessions.first { $0.0.session == p.session }?.0
            let hotkeys = p.id == permits.first?.id
            let header = { (status: String) in
                self.rowHeader(icon: "🔐", title: p.project ?? session?.project ?? "Claude Code", titleColor: theme.project, dot: theme.alert,
                               status: status, statusColor: theme.alert, statusBold: true, width: w)
            }
            func row(_ t: NSAttributedString, buttons: [[PillButton]]) -> RowView {
                let r = RowView(text: t, width: w, clickable: true, footer: RowView.buttonRow * CGFloat(buttons.count))
                r.accent = theme.alert
                r.pulse = true
                r.toolTip = "ตอบได้ทั้งที่นี่และใน Claude Code · คลิกที่ข้อความเพื่อไปที่ session นี้"
                if let session { r.onClick = { [weak self] in self?.openSession(session) } }
                r.addButtons(buttons)
                return r
            }

            if let questions = p.questions, !questions.isEmpty {
                // One question at a time, then a summary to send.
                let n = questions.count, at = min(step(p), n)
                let picks = questionPicks[p.id] ?? [:]
                let progress = n > 1 ? (at < n ? " · ข้อ \(at + 1)/\(n) " : " · ") + String((0..<n).map { $0 <= at ? "●" : "○" }) : ""
                let back = PillButton("← ย้อนกลับ", color: theme.secondary, filled: false)
                back.onClick = { [weak self] in self?.previousQuestion(p) }

                if at == n {
                    let t = header("สรุปคำตอบ" + progress)
                    for (i, q) in questions.enumerated() {
                        t.append(rowLine((q.header.map { "[\($0)] " } ?? "\(i + 1). ") + (picks[i] ?? []).joined(separator: ", "), size: 12))
                    }
                    if hotkeys { t.append(hint("⌥⌘Y ส่ง · ⌥⌘N ไม่ตอบ")) }
                    let send = PillButton("ส่งคำตอบ", color: theme.done, filled: true)
                    send.onClick = { [weak self] in self?.sendAnswers(p) }
                    return [row(t, buttons: [[back, send]])]
                }

                let q = questions[at], multi = q.multiSelect == true
                let t = header("ถามคุณ" + progress)
                t.append(rowLine((q.header.map { "[\($0)] " } ?? "") + q.question, size: 12, bold: true))
                if multi { t.append(hint("เลือกได้หลายข้อ")) }
                if questionNudge.contains(p.id) {
                    t.append(NSAttributedString(string: "\nเลือกอย่างน้อยหนึ่งข้อก่อน", attributes: indented([.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: theme.alert])))
                }
                if hotkeys { t.append(hint("⌥⌘1–\(min(q.options.count, 4)) เลือก" + (multi ? " · ⌥⌘Y ถัดไป" : "") + " · ⌥⌘N ไม่ตอบ")) }
                var rows: [[PillButton]] = q.options.enumerated().map { oi, o in
                    let chosen = picks[at]?.contains(o.label) == true
                    let box = multi ? (chosen ? "☑ " : "☐ ") : ""
                    let b = PillButton("\(oi + 1)  \(box)\(o.label)", color: theme.running, filled: chosen)
                    b.leading = true
                    b.toolTip = o.description
                    b.onClick = { [weak self] in self?.pick(p, option: oi) }
                    return [b]
                }
                var nav: [PillButton] = at > 0 ? [back] : []
                if multi {
                    let next = PillButton(n == 1 ? "ส่งคำตอบ" : at == n - 1 ? "สรุป →" : "ถัดไป →", color: theme.done, filled: n == 1)
                    next.onClick = { [weak self] in self?.nextQuestion(p) }
                    nav.append(next)
                }
                if !nav.isEmpty { rows.append(nav) }
                return [row(t, buttons: rows)]
            }

            let t = header("ขออนุญาต")
            let what = [p.title ?? p.tool ?? "", p.note ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            if !what.isEmpty { t.append(rowLine(what, size: 11, color: theme.secondary)) }
            if let detail = p.detail, !detail.isEmpty {
                t.append(NSAttributedString(string: "\n" + detail, attributes: indented([.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: theme.text])))
            }
            if let d = EditDiff(p) { t.append(diffText(d)) }
            if hotkeys { t.append(hint("⌥⌘Y อนุญาต · ⌥⌘N ปฏิเสธ")) }
            var buttons = [PillButton("อนุญาต", color: theme.done, filled: true)]
            buttons[0].onClick = { [weak self] in self?.answer(p, "allow") }
            if p.canAlways == true {
                let always = PillButton("ไม่ต้องถามอีก", color: theme.done, filled: false)
                always.onClick = { [weak self] in self?.answer(p, "always") }
                always.toolTip = "อนุญาต และจำไว้ตามที่ Claude Code เสนอ (ไม่ถามคำสั่งแบบนี้อีก)"
                buttons.append(always)
            }
            let deny = PillButton("ปฏิเสธ", color: theme.alert, filled: false)
            deny.onClick = { [weak self] in self?.answer(p, "deny") }
            buttons.append(deny)
            return [row(t, buttons: [buttons])]
        }
        let permitRows = permits.flatMap(permitRows)
        let asking = Set(permits.compactMap(\.session))
        let live = live.filter { !asking.contains($0.0.session ?? "") }

        // The top rows: the limits, when shown, one row per provider.
        func withHeader(_ rows: [RowView]) -> [RowView] {
            let header = limitProviders.compactMap { p in limitText(p).map { headerRow($0, p, width: w) } }
            guard !header.isEmpty else { return rows }
            limitInBubble = true
            return header + rows
        }

        limitInBubble = false
        let waiting = live.filter { $0.1 == "waiting" }
        if urgentOnly { return permitRows + waiting.map { sessionRow($0.0, $0.1, detailed: false) } }

        if expanded {
            // Sessions that need you go above everything else, every one of them.
            var rows = permitRows + waiting.map { sessionRow($0.0, $0.1, detailed: true) }
                + reminderRows(width: w) + meetingRows(width: w) + breakRows(width: w) + (updateAvailable ? [updateRow(width: w)] : []) + (whatsNew != nil ? [whatsNewRow(width: w)] : []) + (lineVisible ? [lineRow()] : []) + (discordVisible ? [discordRow()] : [])
                + live.filter { $0.1 != "waiting" }.map { sessionRow($0.0, $0.1, detailed: true) }
            if rows.isEmpty { rows = [RowView(text: NSAttributedString(string: "ยังไม่มีงานที่กำลังทำ~", attributes: normal), width: w, clickable: false)] }
            return withHeader(rows)
        }

        // Collapsed: the two rows that matter most (title and latest message), the rest counted in one line.
        // LINE and Discord show as badges on the pet instead.
        var ranked: [(row: RowView, waiting: Bool)] = permitRows.map { ($0, true) }
        ranked += waiting.map { (sessionRow($0.0, $0.1, detailed: false), true) }
        ranked += live.filter { $0.1 == "failed" }.map { (sessionRow($0.0, $0.1, detailed: false), false) }
        ranked += reminderRows(width: w).map { ($0, false) }
        ranked += meetingRows(width: w).map { ($0, false) }
        ranked += breakRows(width: w).map { ($0, false) }
        if updateAvailable { ranked.append((updateRow(width: w), false)) }
        if whatsNew != nil { ranked.append((whatsNewRow(width: w), false)) }
        ranked += live.filter { ["running", "review"].contains($0.1) }.map { (sessionRow($0.0, $0.1, detailed: false), false) }
        // Finished tasks stay listed in green until opened, dismissed, or 30 min old.
        ranked += live.filter { $0.1 == "done" }.map { (sessionRow($0.0, $0.1, detailed: false), false) }
        guard !ranked.isEmpty else { return [] }
        // The row being typed under stays on screen even when others outrank it.
        if let id = chatSession, let i = ranked.firstIndex(where: { $0.row.sessionID == id }), i > 1 { ranked.insert(ranked.remove(at: i), at: 0) }
        var rows = ranked.prefix(2).map { $0.row }
        let hidden = ranked.dropFirst(2)
        if !hidden.isEmpty {
            // Orange when a session waiting on you is among the hidden ones.
            let urgent = hidden.contains { $0.waiting }
            let text = "+\(hidden.count) อื่น ๆ" + (urgent ? " · มีงานรอคุณ" : "")
            let attrs: [NSAttributedString.Key: Any] = urgent ? [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: theme.color("waiting")] : dim
            let more = RowView(text: NSAttributedString(string: text, attributes: attrs), width: w, clickable: true)
            more.toolTip = "ดูทุก session"
            more.onClick = { [weak self] in self?.toggleExpand() }
            rows.append(more)
        }
        return withHeader(rows)
    }

    // MARK: usage limits

    var limitFetching: Set<LimitProvider> = []
    var limitBackoff: [LimitProvider: Date] = [:]

    /// Asks each provider's usage API (every 5 minutes, and when its limits are turned on); 30 minutes' rest after a 429.
    func fetchLimits() {
        let env = ProcessInfo.processInfo.environment
        guard env["ANGELING_SNAPSHOT"] == nil else { return }
        for p in limitProviders where env[p.fakeKey] == nil && !limitFetching.contains(p) && Date() > limitBackoff[p] ?? .distantPast {
            limitFetching.insert(p)
            DispatchQueue.global(qos: .utility).async {
                p.fetch { ok in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.limitFetching.remove(p)
                        if !ok { self.limitBackoff[p] = Date().addingTimeInterval(1800) }
                        self.pollLimits()
                    }
                }
            }
        }
    }

    func pollLimits() {
        let snapshot = ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] != nil
        for p in LimitProvider.allCases {
            var (s, asOf) = showsLimits(p) ? p.read() : (.off, nil)
            if !limitModels, case let .data(week, five, _) = s { s = week == nil && five == nil ? .noData : .data(week: week, five: five) }
            if s != limitState(p) { limitStates[p] = s }
            let stale = asOf.flatMap { -$0.timeIntervalSinceNow > limitStaleAfter ? $0 : nil }
            if stale != limitStale[p] { limitStale[p] = stale }
            // Crossing 90% gets one surprised face per reset cycle.
            guard case let .data(week, five, scoped) = s, !snapshot else { continue }
            for (window, win) in [("week", week), ("five", five)] + scoped.map({ ("scoped-\($0.name)", Optional($0.window)) }) {
                guard let win, win.used >= 90 else { continue }
                let key = p == .claude ? "limitAlert-\(window)" : "limitAlert-\(p.rawValue)-\(window)"
                let stamp = "\(Int(win.resetsAt?.timeIntervalSince1970 ?? 0))"
                if d.string(forKey: key) != stamp {
                    d.set(stamp, forKey: key)
                    showEmote("omg", for: 4)
                }
            }
        }
    }

    /// "สัปดาห์ 62%  ·  5 ชม. 40%  ·  Fable 50%", or "สัปดาห์ 71%  ·  รีเซ็ต จ. 11:00" with only one window.
    /// With more than one provider on, the row starts with the provider's name: "Codex  สัปดาห์ 12%  ·  5 ชม. 3%".
    func limitText(_ p: LimitProvider) -> NSAttributedString? {
        guard showsLimits(p), limitPlace != "bar", case let .data(allWeek, allFive, scoped) = limitState(p) else { return nil }
        let (week, five) = shownLimits(allWeek, allFive)
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: theme.secondary]
        let out = NSMutableAttributedString()
        func add(_ name: String, _ win: LimitWindow, short: Bool = false) {
            if out.length > 0 { out.append(NSAttributedString(string: "  ·  ", attributes: label)) }
            out.append(NSAttributedString(string: name + (short ? "\u{00a0}" : limitsLeft ? " เหลือ " : " "), attributes: label))
            let v = limitsLeft ? 100 - win.used : win.used
            out.append(NSAttributedString(string: "\(Int(v.rounded()))%",
                                          attributes: [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: limitColor(win.used)]))
        }
        if let w = week { add("สัปดาห์", w) }
        if let f = five { add("5 ชม.", f) }
        for s in scoped { add(s.name, s.window, short: true) }   // no "เหลือ" again, and kept together when the row wraps
        // One window shown: room for its reset time too.
        if (week == nil) != (five == nil), scoped.isEmpty, let r = (week ?? five)?.resetsAt {
            out.append(NSAttributedString(string: "  ·  รีเซ็ต \(limitResetText(r))", attributes: label))
        }
        guard out.length > 0 else { return nil }
        if let d = limitStale[p] { out.append(NSAttributedString(string: "  ·  ข้อมูล \(limitResetText(d))", attributes: label)) }
        if limitProviders.count > 1 {
            out.insert(NSAttributedString(string: p.name + "  ", attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: theme.secondary]), at: 0)
        }
        return out
    }

    /// The label under the pet: the 5-hour window first, since it runs out sooner.
    func limitBarText(name: String?, week: LimitWindow?, five: LimitWindow?, scoped: [ScopedLimit] = [], stale: Date? = nil) -> NSAttributedString {
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor(white: 1, alpha: 0.8)]
        let out = NSMutableAttributedString()
        if let name { out.append(NSAttributedString(string: name + "  ", attributes: [.font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: NSColor.white])) }
        var first = true
        for (window, win) in [("5 ชม.", five), ("สัปดาห์", week)] + scoped.map({ ($0.name, Optional($0.window)) }) {
            guard let win else { continue }
            if !first { out.append(NSAttributedString(string: "  ·  ", attributes: label)) }
            first = false
            out.append(NSAttributedString(string: window + (limitsLeft ? " เหลือ " : " "), attributes: label))
            let v = limitsLeft ? 100 - win.used : win.used
            out.append(NSAttributedString(string: "\(Int(v.rounded()))%",
                                          attributes: [.font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: limitBarColor(win.used)]))
        }
        if let stale { out.append(NSAttributedString(string: "  ·  ข้อมูล \(limitResetText(stale))", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor(white: 1, alpha: 0.55)])) }
        return out
    }

    /// One line per window, with the reset time and how long until it.
    func limitMenuLines(_ p: LimitProvider) -> [String] {
        switch limitState(p) {
        case .off: return []
        case .waiting:
            switch p {
            case .claude: return ["รอข้อมูลจาก Claude…"]
            case .codex: return ["รอข้อมูลจาก Codex… (ใช้ Codex สักครั้ง)"]
            case .agy: return ["รอข้อมูลจาก AGY… (เปิด agy สักครั้งเพื่อต่ออายุ login)"]
            }
        case .noData:
            switch p {
            case .claude: return ["ยังไม่มีข้อมูล limit: ส่งข้อความใน Claude Code สักครั้ง (บัญชี API key ไม่มีข้อมูลนี้)"]
            case .codex: return ["ยังไม่มีข้อมูล limit: ส่งข้อความใน Codex สักครั้ง (บัญชี API key ไม่มีข้อมูลนี้)"]
            case .agy: return ["ยังไม่มีข้อมูล limit ของ AGY"]
            }
        case let .data(week, five, scoped):
            return ([("สัปดาห์นี้", week), ("5 ชม.", five)] + scoped.map { ("\($0.name) (สัปดาห์นี้)", Optional($0.window)) }).compactMap { name, win in
                guard let win else { return nil }
                let v = Int((limitsLeft ? 100 - win.used : win.used).rounded())
                var s = "\(name) \(limitsLeft ? "เหลือ" : "ใช้ไป") \(v)%"
                if let r = win.resetsAt { s += " · รีเซ็ต \(limitResetText(r)) (\(limitCountdown(r)))" }
                return s
            } + limitStaleLines(p)
        }
    }

    /// Old numbers say so, with what renews them.
    func limitStaleLines(_ p: LimitProvider) -> [String] {
        guard let d = limitStale[p] else { return [] }
        return ["ข้อมูลเมื่อ \(limitResetText(d)) อาจไม่ตรงกับตอนนี้"]
            + (p == .claude ? ["ถ้ายังไม่อัปเดต: เปิด claude ใน Terminal สักครั้งเพื่อต่ออายุ login"] : [])
    }

    func limitTooltip(_ p: LimitProvider) -> String {
        ((limitProviders.count > 1 ? [p.name] : []) + limitMenuLines(p)).joined(separator: "\n")
    }

    /// The menu bar menu's limits: per provider a heading with its icon, then one line per window,
    /// "5 ชม.  เหลือ 93%  ·  รีเซ็ต 12:30 (อีก 2 ชม. 49 นาที)", 5-hour first. Clicking opens the limit settings.
    func limitMenuItems() -> [NSMenuItem] {
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        func entry(_ title: NSAttributedString, indent: Int) -> NSMenuItem {
            let i = NSMenuItem(title: title.string, action: #selector(openLimitSettings), keyEquivalent: "")
            i.attributedTitle = title
            i.target = self
            i.indentationLevel = indent
            return i
        }
        var items: [NSMenuItem] = []
        for p in limitProviders {
            let head = entry(NSAttributedString(string: p.name, attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)]), indent: 0)
            let full = p.icon
            head.image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { full.draw(in: $0); return true }
            items.append(head)
            guard case let .data(week, five, scoped) = limitState(p) else {
                items += limitMenuLines(p).map { entry(NSAttributedString(string: $0, attributes: small), indent: 1) }
                continue
            }
            for (name, win) in [("5 ชม.", five), ("สัปดาห์", week)] + scoped.map({ ("\($0.name) (สัปดาห์)", Optional($0.window)) }) {
                guard let win else { continue }
                let line = NSMutableAttributedString(string: name + (limitsLeft ? "  เหลือ " : "  ใช้ไป "), attributes: [.font: NSFont.menuFont(ofSize: 0)])
                let v = limitsLeft ? 100 - win.used : win.used
                line.append(NSAttributedString(string: "\(Int(v.rounded()))%",
                                               attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: limitColor(win.used)]))
                if let r = win.resetsAt { line.append(NSAttributedString(string: "  ·  รีเซ็ต \(limitResetText(r)) (\(limitCountdown(r)))", attributes: small)) }
                items.append(entry(line, indent: 1))
            }
            items += limitStaleLines(p).map { entry(NSAttributedString(string: $0, attributes: small), indent: 1) }
        }
        return items
    }

    @objc func openLimitSettings() { settings.show(.limits) }

    func headerRow(_ limit: NSAttributedString, _ p: LimitProvider, width w: CGFloat) -> RowView {
        let r = RowView(text: limit, width: w, clickable: false)
        r.toolTip = limitTooltip(p)
        return r
    }

    @objc func toggleLimits() {
        let on = !showLimits
        // The usage API needs nothing from settings.json, so a status line that can't be set doesn't stop the limits.
        do {
            if on { try UsageLimits.enable() } else { try UsageLimits.disable() }
        } catch {
            let a = NSAlert()
            a.messageText = on ? "ตั้ง status line ของ Claude Code ไม่สำเร็จ" : "คืนค่า status line เดิมไม่สำเร็จ"
            a.informativeText = error.localizedDescription + (on ? "\n\nยังแสดง limit จาก usage API ของ Claude ได้ตามปกติ" : "")
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
        d.set(on, forKey: "showLimits")
        pollLimits()
        fetchLimits()
        refresh()
    }

    /// Codex and AGY need nothing set up: turning them on only starts reading their usage.
    func setShowsLimits(_ p: LimitProvider, _ on: Bool) {
        if p == .claude { if on != showLimits { toggleLimits() }; return }
        d.set(on, forKey: p.defaultsKey)
        pollLimits()
        fetchLimits()
        refresh()
    }

    func setLimitWindows(_ id: String) {
        d.set(id, forKey: "limitWindows")
        refresh()
    }

    func setLimitBarScale(_ id: String) {
        d.set(id, forKey: "limitBarScale")
        refresh()
    }

    func setLimitModels(_ on: Bool) {
        d.set(on, forKey: "limitModels")
        pollLimits()
        refresh()
    }

    func setLimitOutline(_ on: Bool) {
        d.set(on, forKey: "limitOutline")
        refresh()
    }

    func setLimitStyle(_ id: String) {
        d.set(id, forKey: "limitStyle")
        refresh()
    }

    func setLimitPlace(_ id: String) {
        d.set(id, forKey: "limitPlace")
        refresh()
    }

    func setLimitMode(_ id: String) {
        d.set(id, forKey: "limitMode")
        refresh()
    }

    @objc func rowMenuOpen(_ sender: NSMenuItem) { menuOpenSession(sender) }
    @objc func rowMenuChat(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let s = sessions.first(where: { $0.0.session == id })?.0 else { return }
        if chatSession != id { toggleChat(s) }
    }
    @objc func rowMenuCancelChat(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { SessionChat.cancel(id) }
        refresh()
    }
    @objc func rowMenuDismiss(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let s = sessions.first(where: { $0.0.session == id })?.0 else { return }
        dismiss(s)
    }
}

// MARK: - Settings window (ตั้งค่า… / ⌘,)
// SwiftUI forms in toolbar tabs. Every value is read from and written through PetController,
// so the menu, the pet and this window never disagree. Changes apply at once; there is no Save.

enum SettingsTab: String, CaseIterable {
    case general, look, alerts, limits, updates
    var title: String {
        switch self {
        case .general: return "ทั่วไป"
        case .look: return "หน้าตา"
        case .alerts: return "แจ้งเตือน"
        case .limits: return "limit"
        case .updates: return "อัปเดต"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintpalette"
        case .alerts: return "bell"
        case .limits: return "chart.bar"
        case .updates: return "arrow.down.circle"
        }
    }
    var height: CGFloat {
        // Debug: ANGELING_SETTINGS_HEIGHT=900 makes the window that tall, to capture what is below the fold.
        if let h = ProcessInfo.processInfo.environment["ANGELING_SETTINGS_HEIGHT"].flatMap(Double.init) { return CGFloat(h) }
        switch self {
        case .general: return 450
        case .look: return 560
        case .alerts: return 690
        case .limits: return 720
        case .updates: return 330
        }
    }
}

final class SettingsModel: ObservableObject {
    unowned let c: PetController
    init(_ c: PetController) { self.c = c }

    /// Whether the "meetings from MS Teams" guide is open (debug: ANGELING_TEAMS_GUIDE opens it).
    var teamsGuide = ProcessInfo.processInfo.environment["ANGELING_TEAMS_GUIDE"] != nil
    /// A binding that reads the live value and writes through `set`, then redraws.
    func bind<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: get, set: { [weak self] v in set(v); self?.objectWillChange.send() })
    }
    func flag(_ key: String) -> Binding<Bool> {
        bind({ self.c.flag(key) }, { self.c.d.set($0, forKey: key); self.c.refresh() })
    }

    struct Character: Identifiable {
        let id: String
        let name: String
        let thumb: NSImage?
    }
    /// Angeling and the other Codex pets, then the Bomber characters; each with its first idle frame.
    lazy var characterGroups: [[Character]] = {
        func make(_ id: String, _ name: String) -> Character {
            let s = PetController.sprite(id, angeling: c.angeling)
            return Character(id: id, name: name, thumb: s.frame(row: s.anims["idle"]?.row ?? 0, col: 0))
        }
        return [[make("angeling", "Angeling")] + codexPets.map { make($0.id, $0.displayName) },
                bomberCharacters.map { make($0.id, $0.name) }].filter { !$0.isEmpty }
    }()
}

struct SettingsPane: View {
    let tab: SettingsTab
    @ObservedObject var m: SettingsModel

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .frame(width: 480, height: tab.height)
    }

    @ViewBuilder var content: some View {
        let c = m.c
        switch tab {
        case .general:
            Section {
                Toggle("ซ่อนกิจกรรม", isOn: m.bind({ c.activityHidden }, { if $0 != c.activityHidden { c.toggleActivity() } }))
                Toggle("โผล่ออกมาเมื่อมีงานที่ต้องดู", isOn: m.bind({ c.popWhenWaiting }, { c.popWhenWaiting = $0; c.refresh() }))
                Toggle("เสียงเตือนเมื่อมีงานที่ต้องดู", isOn: m.flag("waitSound"))
            } footer: {
                Text("ซ่อนกิจกรรมแล้ว บับเบิลจะขึ้นเฉพาะงานที่ต้องดูและการเตือนที่กำลังดัง").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("ตอบคำขออนุญาตของ Claude Code จาก Angeling", isOn: m.bind({ c.permitButtons }, { c.permitButtons = $0 }))
                Toggle("แสดงคำถามของ Claude ให้ตอบจาก Angeling", isOn: m.bind({ c.permitQuestions }, { c.permitQuestions = $0 }))
                    .disabled(!c.permitButtons)
            } footer: {
                Text("ปุ่ม อนุญาต / ปฏิเสธ และตัวเลือกคำถามขึ้นในบับเบิลพร้อมกับที่ Claude Code ถาม ตอบที่ไหนก่อนก็ได้ ปิดคำถามแล้วต้องตอบใน Claude Code เอง").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("พิมพ์ข้อความถึง session จากบับเบิล", isOn: m.bind({ c.sessionChat }, { c.sessionChat = $0 }))
            } footer: {
                Text("กด 💬 บนแถวของ session แล้วพิมพ์ได้เลย ข้อความถึง Claude ทันทีโดยไม่ต้องสลับหน้าต่าง ใช้ได้กับ Claude Code 2.1.345 ขึ้นไป").font(.caption).foregroundStyle(.secondary)
            }
            Section("แสดงในบับเบิล") {
                Toggle("งานที่สั่ง (prompt)", isOn: m.flag("showTask"))
                Toggle("ข้อความล่าสุด / สิ่งที่กำลังทำ", isOn: m.flag("showText"))
                Toggle("Task list", isOn: m.flag("showPlan"))
            }
        case .look:
            Section {
                Picker("ธีม", selection: m.bind({ c.themeChoice }, { c.setTheme($0) })) {
                    ForEach(Theme.choices, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            Section {
                HStack {
                    Text("ขนาด")
                    Spacer()
                    Text("\(Int((c.characterScale * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                HStack {
                    Text("100%").font(.caption)
                    Slider(value: m.bind({ c.characterScale }, { c.setCharacterScale($0) }), in: 1...2.5, step: 0.05)
                        .accessibilityLabel("ขนาดตัวละคร")
                    Text("250%").font(.caption)
                }
                HStack {
                    ForEach([100, 150, 200], id: \.self) { percent in
                        Button("\(percent)%") {
                            c.setCharacterScale(Double(percent) / 100)
                            m.objectWillChange.send()
                        }
                    }
                    Spacer()
                    Button("คืนค่า") { c.resetCharacterScale(); m.objectWillChange.send() }
                }
            } header: {
                Text("ขนาดตัวละคร")
            } footer: {
                Text("เปลี่ยนทันทีและจำขนาดแยกแต่ละตัวละคร").font(.caption).foregroundStyle(.secondary)
            }
            if !bomberCharacters.isEmpty || !codexPets.isEmpty {
                Section("ตัวละคร") {
                    ForEach(Array(m.characterGroups.enumerated()), id: \.offset) { _, group in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                            ForEach(group) { ch in characterCell(ch) }
                        }
                    }
                }
            }
        case .alerts:
            Section {
                Toggle("แจ้งเตือน LINE", isOn: m.bind({ c.showLine }, { if $0 != c.showLine { c.toggleLine() } }))
                Toggle("แจ้งเตือน Discord", isOn: m.bind({ c.showDiscord }, { if $0 != c.showDiscord { c.toggleDiscord() } }))
            } footer: {
                Text("แสดงแค่จำนวนที่ยังไม่อ่าน จาก badge บน Dock").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("เงียบเองเมื่อไม่ควรรบกวน", isOn: m.bind({ c.quietAuto }, { c.setQuietAuto($0) }))
                if c.quietAuto {
                    Toggle("ระหว่างคุยสาย (มีแอปใช้ไมค์)", isOn: m.flag("quietOnCall"))
                    Toggle("ระหว่างนัดในปฏิทิน", isOn: m.flag("quietOnMeeting")).disabled(!c.showMeetings)
                    Toggle("ตอน mirror จอ", isOn: m.flag("quietOnMirror"))
                    Toggle("ซ่อน Angeling ทั้งตัวด้วย", isOn: m.flag("quietHidesPet"))
                }
            } header: {
                Text("โหมดเงียบ")
            } footer: {
                Text("ระหว่างโหมดเงียบ: ไม่มีเสียง ไม่โผล่ออกมา และซ่อนบับเบิลกับเลข LINE / Discord เหลือแค่ตัว Angeling กับ badge พอจบแล้วจะเรียกหนึ่งครั้งถ้ามีอะไรค้าง เปิดปิดเองได้จากเมนู 🤫 โหมดเงียบ")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("แสดงนัดถัดไปจากปฏิทิน", isOn: m.bind({ c.showMeetings }, { if $0 != c.showMeetings { c.toggleMeetings() } }))
                if c.showMeetings {
                    Picker("แสดงล่วงหน้า", selection: m.bind({ c.meetingLead }, { c.setMeetingLead($0) })) {
                        ForEach([5, 10, 15, 30, 60], id: \.self) { Text($0 < 60 ? "\($0) นาที" : "1 ชั่วโมง").tag($0) }
                    }
                    // Teams and Outlook meetings live in the work account, which Calendar only shows once it is added to macOS.
                    DisclosureGroup("นัด MS Teams / Outlook ไม่ขึ้น?", isExpanded: m.bind({ m.teamsGuide }, { m.teamsGuide = $0 })) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Angeling อ่านนัดจากแอป Calendar ของ Mac จึงต้องเพิ่มบัญชีงาน Microsoft 365 ให้ Calendar ก่อน")
                                .foregroundStyle(.secondary)
                            ForEach(Array([
                                "กดปุ่ม \"เปิด Internet Accounts…\" ด้านล่าง",
                                "กด Add Account… แล้วเลือก Microsoft Exchange",
                                "ล็อกอินด้วยอีเมลงาน (อันเดียวกับที่ใช้ใน Teams)",
                                "เปิดสวิตช์ Calendars ของบัญชีนั้น",
                                "เปิดแอป Calendar รอให้นัด Teams ขึ้น แล้ว Angeling จะเห็นภายใน 1 นาที",
                            ].enumerated()), id: \.offset) { i, step in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                                    Text(step)
                                }
                            }
                            HStack {
                                Button("เปิด Internet Accounts…") { Focus.openURL("x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") }
                                Button("เปิด Calendar") { c.openCalendarApp() }
                            }
                            Text("ถ้าองค์กรไม่ให้เพิ่มบัญชี: ใน Outlook บนเว็บ ไปที่ Settings → Calendar → Shared calendars → Publish a calendar (เลือก Can view all details) คัดลอกลิงก์ ICS แล้วใส่ในแอป Calendar → File → New Calendar Subscription…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                    }
                }
            } header: {
                Text("นัดจากปฏิทิน")
            } footer: {
                Text("คลิกแถวนัดเพื่อเข้าประชุม (Zoom, Google Meet, Teams ฯลฯ) ก่อนเริ่ม 1 นาที Angeling จะโผล่มาเตือน ใช้สิทธิ์ปฏิทินเดียวกับการเตือน")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("เตือนให้พัก", isOn: m.bind({ c.breakReminders }, { if $0 != c.breakReminders { c.toggleBreakReminders() } }))
                if c.breakReminders {
                    Picker("เมื่อทำงานต่อเนื่อง", selection: m.bind({ c.breakEvery }, { c.d.set($0, forKey: "breakEvery") })) {
                        ForEach([25, 30, 45, 50, 60, 90], id: \.self) { Text("\($0) นาที").tag($0) }
                    }
                    Picker("นับว่าพักเมื่อไม่แตะเครื่อง", selection: m.bind({ c.breakLength }, { c.d.set($0, forKey: "breakLength") })) {
                        ForEach([3, 5, 10, 15], id: \.self) { Text("\($0) นาที").tag($0) }
                    }
                }
                Toggle("เตือนให้ดื่มน้ำ", isOn: m.bind({ c.waterReminders }, { if $0 != c.waterReminders { c.toggleWaterReminders() } }))
                if c.waterReminders {
                    Picker("ทุก", selection: m.bind({ c.waterEvery }, { c.d.set($0, forKey: "waterEvery") })) {
                        ForEach([30, 45, 60, 90, 120], id: \.self) { Text("\($0) นาที").tag($0) }
                    }
                }
            } header: {
                Text("พักและดื่มน้ำ")
            } footer: {
                Text("นับเวลาจากการใช้คีย์บอร์ดและเมาส์ (ไม่ต้องขอสิทธิ์เพิ่ม) เตือนให้พักมีเสียง เตือนดื่มน้ำไม่มีเสียง และไม่เตือนระหว่างนัดในปฏิทิน")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("การเตือน") {
                Picker("เสียงเตือน", selection: m.bind({ c.reminderSound }, { c.setReminderSound($0) })) {
                    ForEach(c.reminderSoundChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                LabeledContent("ปฏิทิน") {
                    if c.reminders.calendarAccess {
                        Text("ได้รับสิทธิ์แล้ว").foregroundStyle(.secondary)
                    } else {
                        Button("ให้สิทธิ์…") { c.openCalendarPrivacy() }
                    }
                }
            }
        case .limits:
            ForEach(LimitProvider.allCases, id: \.self) { p in
                Section {
                    Toggle(isOn: m.bind({ c.showsLimits(p) }, { c.setShowsLimits(p, $0) })) {
                        HStack(spacing: 8) {
                            Image(nsImage: p.icon).resizable().interpolation(.high).frame(width: 22, height: 22)
                            Text("แสดง limit การใช้งาน \(p.name)")
                        }
                    }
                    if c.showsLimits(p) {
                        ForEach(c.limitMenuLines(p), id: \.self) { Text($0).foregroundStyle(.secondary) }
                        if p == .claude {
                            Toggle("แสดง limit ของ Fable", isOn: m.bind({ c.limitModels }, { c.setLimitModels($0) }))
                        }
                    }
                } footer: {
                    Text(limitSourceText(p)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("แสดงเป็น", selection: m.bind({ c.limitsLeft ? "left" : "used" }, { c.setLimitMode($0) })) {
                    Text("ใช้ไปแล้ว").tag("used")
                    Text("เหลืออยู่").tag("left")
                }
                Picker("แสดงที่", selection: m.bind({ c.limitPlace }, { c.setLimitPlace($0) })) {
                    Text("บนบับเบิล (ใต้ Angeling เมื่อซ่อนบับเบิล)").tag("auto")
                    Text("บนบับเบิลและใต้ Angeling").tag("both")
                    Text("ใต้ Angeling อย่างเดียว").tag("bar")
                }
                Picker("ใต้ Angeling", selection: m.bind({ c.limitStyle }, { c.setLimitStyle($0) })) {
                    Text("หลอดพลังและตัวเลข").tag("both")
                    Text("หลอดพลังอย่างเดียว").tag("bar")
                    Text("ตัวเลขอย่างเดียว").tag("text")
                    Text("ไอคอนและตัวเลข (กระชับ)").tag("chip")
                }
                Picker("limit ที่แสดง", selection: m.bind({ c.limitWindows }, { c.setLimitWindows($0) })) {
                    Text("5 ชม. และสัปดาห์").tag("both")
                    Text("5 ชม. อย่างเดียว").tag("five")
                    Text("สัปดาห์อย่างเดียว").tag("week")
                }
                Picker("ขนาดหลอดพลัง", selection: m.bind({ c.limitBarScale }, { c.setLimitBarScale($0) })) {
                    Text("เล็ก").tag("small")
                    Text("กลาง").tag("medium")
                    Text("ใหญ่").tag("large")
                }
                .disabled(c.limitStyle == "text" || c.limitStyle == "chip")
                Toggle("ขอบหลอดพลัง", isOn: m.bind({ c.limitOutline }, { c.setLimitOutline($0) }))
                    .disabled(c.limitStyle == "text" || c.limitStyle == "chip")
            }
            .disabled(c.limitProviders.isEmpty)
        case .updates:
            Section {
                LabeledContent("เวอร์ชันที่ใช้อยู่", value: Updater.current)
                if c.updateAvailable {
                    LabeledContent("มีเวอร์ชันใหม่", value: c.latestVersion ?? "")
                    if let notes = c.releaseNotes[c.latestVersion ?? ""], !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("มีอะไรใหม่").font(.callout.weight(.semibold))
                            ForEach(Array(notes.enumerated()), id: \.offset) { _, n in Text("• " + n).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("ดูว่ามีอะไรใหม่") { c.openReleasePage() }
                        Button(c.updating ? "กำลังอัปเดต…" : "อัปเดตเลย") { c.runUpdate() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(c.updating)
                    }
                }
            }
            Section {
                Toggle("ตรวจอัตโนมัติ (ทุก 6 ชั่วโมง)", isOn: m.bind({ c.autoUpdateCheck }, { if $0 != c.autoUpdateCheck { c.toggleAutoUpdateCheck() } }))
                HStack {
                    Spacer()
                    Button("ตรวจหาเวอร์ชันใหม่ตอนนี้") { c.checkUpdatesNow() }
                }
            }
        }
    }

    func limitSourceText(_ p: LimitProvider) -> String {
        switch p {
        case .claude: return "อ่านจาก usage API ของ Claude ทุก 5 นาที (ใช้ login ของ Claude Code และต่ออายุให้เองเมื่อหมดอายุ) และจาก status line ของ Claude Code"
        case .codex: return "อ่านจาก usage API ของ ChatGPT ทุก 5 นาที (ใช้ login ของ Codex) และจาก log session ล่าสุดของ Codex"
        case .agy: return "ถาม agy เอง (agy usage) ทุก 5 นาทีตอนเปิด agy อยู่ ไม่งั้นทุก 15 นาที ถ้าไม่มี agy จะอ่าน quota API ของ Antigravity แทน"
        }
    }

    func characterCell(_ ch: SettingsModel.Character) -> some View {
        let on = PetController.characterChoice == ch.id
        return Button {
            m.c.setCharacter(ch.id)
            m.objectWillChange.send()
        } label: {
            VStack(spacing: 2) {
                if let t = ch.thumb {
                    Image(nsImage: t).resizable().interpolation(.none).aspectRatio(contentMode: .fit).frame(height: 52)
                } else {
                    Color.clear.frame(height: 52)
                }
                Text(ch.name).font(.caption2).lineLimit(1).truncationMode(.tail)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.2) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ch.name)
    }
}

/// Toolbar tabs that resize the window to each pane and remember the last one.
final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        guard let item, let tab = SettingsTab(rawValue: item.identifier as? String ?? "") else { return }
        UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab")
        guard let w = view.window else { return }
        let content = NSSize(width: 480, height: tab.height)
        var f = w.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        f.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - f.height)   // keep the top edge still
        w.setFrame(f, display: true, animate: w.isVisible)
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    let model: SettingsModel
    let tabs = SettingsTabs()
    let window: NSWindow
    var timer: Timer?

    init(controller: PetController) {
        model = SettingsModel(controller)
        tabs.tabStyle = .toolbar
        for t in SettingsTab.allCases {
            let h = NSHostingController(rootView: SettingsPane(tab: t, m: model))
            let item = NSTabViewItem(viewController: h)
            item.identifier = t.rawValue
            item.label = t.title
            item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
            tabs.addTabViewItem(item)
        }
        window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
    }

    func show(_ tab: SettingsTab? = nil) {
        let pick = tab ?? SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settingsTab") ?? "") ?? .general
        if !window.isVisible {
            tabs.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: pick) ?? 0
            tabs.tabView(tabs.tabView, didSelect: tabs.tabView.selectedTabViewItem)
            window.center()
        } else if let tab {
            tabs.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: tab) ?? 0
        }
        // Accessory apps don't come forward on their own; without this the window opens behind the front app.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // Keep live values fresh (limits, update status, changes made from the menu or the pet).
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.model.objectWillChange.send() }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - Global hotkeys ⌥⌘A / ⌥⌘R (Carbon; needs no Accessibility permission)

var hotKeyRefs: [EventHotKeyRef?] = []
var hotKeyActions: [UInt32: () -> Void] = [:]
func registerHotKeys(_ keys: [(Int, () -> Void)]) {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var hk = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
        hotKeyActions[hk.id]?()
        return noErr
    }, 1, &spec, nil, nil)
    for (i, (code, action)) in keys.enumerated() {
        let id = UInt32(i + 1)
        hotKeyActions[id] = action
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey), EventHotKeyID(signature: OSType(0x414E474C), id: id), // 'ANGL'
                            GetApplicationEventTarget(), 0, &ref)
        hotKeyRefs.append(ref)
    }
}

/// Hot keys that exist only for a while (⌥⌘Y / ⌥⌘N / ⌥⌘1–4 while a permission request waits),
/// so they never take those keys from other apps the rest of the time. Pass [] to drop them.
var transientHotKeyRefs: [EventHotKeyRef] = []
func setTransientHotKeys(_ keys: [(Int, () -> Void)]) {
    transientHotKeyRefs.forEach { UnregisterEventHotKey($0) }
    transientHotKeyRefs = []
    for (i, (code, action)) in keys.enumerated() {
        let id = UInt32(100 + i)
        hotKeyActions[id] = action
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey), EventHotKeyID(signature: OSType(0x414E474C), id: id),
                               GetApplicationEventTarget(), 0, &ref) == noErr, let ref { transientHotKeyRefs.append(ref) }
    }
}

// MARK: - App entry

// Debug: ANGELING_PARSE="พรุ่งนี้ 10 โมง ส่งรายงาน;บ่ายสาม ประชุม" prints how each phrase is read as a reminder, then quits.
if let phrases = ProcessInfo.processInfo.environment["ANGELING_PARSE"] {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.dateFormat = "EEE yyyy-MM-dd HH:mm"
    for p in phrases.split(separator: ";").map(String.init) {
        print(p, "=>", ReminderParser.parse(p).map { "\(f.string(from: $0.date)) | \($0.title)" } ?? "-")
    }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
guard let sheet = SpriteSheet(url: baseDir.appendingPathComponent("spritesheet.webp")) else {
    FileHandle.standardError.write("Cannot load spritesheet.webp\n".data(using: .utf8)!)
    exit(1)
}
let controller = PetController(sheet: sheet)
registerHotKeys([(kVK_ANSI_A, { controller.togglePet() }), (kVK_ANSI_R, { controller.newReminder() })])

// Never shown (accessory app), but its key equivalents work while one of Angeling's windows has focus:
// ⌘, opens the settings, ⌘W closes a window, and the Edit items give text fields copy and paste.
NSApp.mainMenu = {
    let main = NSMenu()
    func sub(_ title: String, _ items: [(String, Selector, String, AnyObject?)]) {
        let menu = NSMenu(title: title)
        for (t, sel, key, target) in items { menu.addItem(withTitle: t, action: sel, keyEquivalent: key).target = target }
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
    sub("Angeling", [("ตั้งค่า…", #selector(PetController.openSettings), ",", controller)])
    sub("แก้ไข", [("เลิกทำ", Selector(("undo:")), "z", nil), ("ตัด", #selector(NSText.cut(_:)), "x", nil),
                  ("คัดลอก", #selector(NSText.copy(_:)), "c", nil), ("วาง", #selector(NSText.paste(_:)), "v", nil),
                  ("เลือกทั้งหมด", #selector(NSText.selectAll(_:)), "a", nil)])
    sub("หน้าต่าง", [("ปิด", #selector(NSWindow.performClose(_:)), "w", nil)])
    return main
}()

// Debug: ANGELING_UPDATE_NOW=1 starts an update right away (pair with ANGELING_UPDATE_CMD).
if ProcessInfo.processInfo.environment["ANGELING_UPDATE_NOW"] != nil { controller.runUpdate() }

/// Debug: the menu bar menu's items laid out as a plain list (a real NSMenu can't be drawn offscreen).
func menuPreview(_ menu: NSMenu) -> NSView {
    let width: CGFloat = 420
    var rows: [NSView] = []
    for item in menu.items {
        let x = 10 + CGFloat(item.indentationLevel) * 14
        let row = NSView(frame: NSRect(x: 0, y: 0, width: width, height: item.isSeparatorItem ? 11 : 22))
        if item.isSeparatorItem {
            let line = NSBox(frame: NSRect(x: 10, y: 5, width: width - 20, height: 1))
            line.boxType = .separator
            row.addSubview(line)
        } else {
            var textX = x + 14
            if let img = item.image {
                let icon = NSImageView(image: img)
                icon.frame = NSRect(x: textX, y: 3, width: 16, height: 16)
                row.addSubview(icon)
                textX += 22
            }
            let label = NSTextField(labelWithAttributedString: item.attributedTitle ?? NSAttributedString(string: item.title))
            if !item.isEnabled { label.textColor = .disabledControlTextColor }
            label.frame = NSRect(x: textX, y: 2, width: width - textX - 8, height: 18)
            row.addSubview(label)
        }
        rows.append(row)
    }
    let height = rows.reduce(8) { $0 + $1.frame.height }
    let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    view.appearance = NSAppearance(named: .aqua)  // the snapshot fills the background light
    var y = height - 4
    for r in rows { y -= r.frame.height; r.frame.origin.y = y; view.addSubview(r) }
    return view
}

// Debug: ANGELING_SNAPSHOT=/path.png renders the window to a PNG after a moment, then quits.
if let snap = ProcessInfo.processInfo.environment["ANGELING_SNAPSHOT"] {
    let env = ProcessInfo.processInfo.environment
    let savedActivity = controller.activityHidden, savedPet = controller.petHidden
    controller.petHidden = false
    controller.activityHidden = env["ANGELING_HIDE_ACTIVITY"] != nil
    controller.expanded = env["ANGELING_EXPANDED"] != nil
    controller.lineUnread = LineWatch.unread()
    controller.discordUnread = DiscordWatch.unread()
    controller.refresh()
    if env["ANGELING_HOVER"] != nil { controller.toggle.isHidden = false }
    if let e = env["ANGELING_EMOTE"] { controller.showEmote(e, for: 10) }
    // ANGELING_CHAT_OPEN=<session> opens that session's message field, ANGELING_CHAT_TEXT types into it
    // and ANGELING_CHAT_SEND sends what was typed.
    if let id = env["ANGELING_CHAT_OPEN"], let s = controller.sessions.first(where: { $0.0.session == id })?.0 {
        controller.toggleChat(s)
        controller.chatInput.field.stringValue = env["ANGELING_CHAT_TEXT"] ?? ""
        FileHandle.standardError.write("chat: open=\(controller.chatSession == id) key=\(controller.panel.isKeyWindow) editing=\(controller.chatInput.field.currentEditor() != nil)\n".data(using: .utf8)!)
        if env["ANGELING_CHAT_SEND"] != nil, let t = env["ANGELING_CHAT_TEXT"] { controller.sendChat(t) }
    }
    if let a = env["ANGELING_ANIM"] { controller.setOverride(a, for: 10) }
    if env["ANGELING_LATEST_VERSION"] != nil || env["ANGELING_FAKE_VERSION"] != nil { controller.checkForUpdates(manual: false) }
    if let t = env["ANGELING_SETTINGS"] { controller.settings.show(SettingsTab(rawValue: t) ?? .general) }
    if env["ANGELING_FORM"] != nil { controller.reminderForm.window.appearance = NSAppearance(named: .aqua); controller.reminderForm.show(); controller.reminderForm.titleField.stringValue = env["ANGELING_FORM"] == "1" ? "ประชุมทีม" : env["ANGELING_FORM"]!; controller.reminderForm.readPhrase() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        let windowed = env["ANGELING_FORM"] != nil || env["ANGELING_SETTINGS"] != nil || env["ANGELING_MENU"] != nil
        let v = env["ANGELING_MENU"] != nil ? menuPreview(controller.makeMenu(forStatusBar: true))
              : env["ANGELING_SETTINGS"] != nil ? controller.settings.window.contentView!
              : env["ANGELING_FORM"] != nil ? controller.reminderForm.window.contentView! : controller.panel.contentView!
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            let bg = NSImage(size: v.bounds.size)
            bg.lockFocus()
            (windowed ? NSColor.windowBackgroundColor : NSColor(calibratedWhite: 0.35, alpha: 1)).setFill(); v.bounds.fill()
            rep.draw(in: v.bounds)
            bg.unlockFocus()
            if let t = bg.tiffRepresentation, let b = NSBitmapImageRep(data: t),
               let png = b.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: snap))
            }
        }
        controller.activityHidden = savedActivity
        controller.petHidden = savedPet
        exit(0)
    }
}
app.run()
