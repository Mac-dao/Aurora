import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CryptoKit
import Security
import UserNotifications

enum AuroraKeychain {
    private static let service = "com.aurora.sign.appleid"
    private static let legacyAccount = "password"

    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    @discardableResult
    private static func saveRaw(_ password: String, account: String) -> Bool {
        let q = query(account: account)
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrLabel as String] = "Aurora — Apple ID password"
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            appendKeychainError("save", status)
            return false
        }
        return true
    }

    private static func appendKeychainError(_ op: String, _ status: OSStatus) {
        FileHandle.standardError.write(Data("[Aurora] Keychain \(op) failed: \(status)\n".utf8))
    }

    private static func loadRaw(account: String) -> String? {
        var q = query(account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            if status != errSecItemNotFound { appendKeychainError("load", status) }
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func deleteRaw(account: String) -> Bool {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            appendKeychainError("delete", status)
            return false
        }
        return true
    }

    @discardableResult
    static func save(_ password: String, for email: String) -> Bool {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return false }
        return saveRaw(password, account: key)
    }

    static func load(for email: String) -> String? {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return loadRaw(account: key)
    }

    @discardableResult
    static func delete(for email: String) -> Bool {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return false }
        return deleteRaw(account: key)
    }

    // Legacy single-account entry (migrated on next successful login).
    @discardableResult
    static func save(_ password: String) -> Bool { saveRaw(password, account: legacyAccount) }
    static func load() -> String? { loadRaw(account: legacyAccount) }
    @discardableResult
    static func delete() -> Bool { deleteRaw(account: legacyAccount) }
}

final class AuroraNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AuroraNotificationCenter()
    private var configured = false

    func configure() {
        guard !configured else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(title: String, body: String) {
        guard !title.isEmpty || !body.isEmpty else { return }
        configure()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

struct AuroraHistoryItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var fileName: String
    var kind: String
    var sourcePath: String
    var outputPath: String?
    var email: String
    var date: Date
    var expiry: Date
}

func auroraGlassAvailable() -> Bool {
    if UserDefaults.standard.bool(forKey: "simulateNoGlass") { return false }
    if #available(macOS 26.0, *) { return true }
    return false
}

struct AuroraGlassPanel: ViewModifier {
    let radius: CGFloat
    var interactive: Bool = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: RoundedRectangle(cornerRadius: radius))
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder func auroraGlassPanel(enabled: Bool, radius: CGFloat, interactive: Bool = false) -> some View {
        if enabled { self.modifier(AuroraGlassPanel(radius: radius, interactive: interactive)) } else { self }
    }
}

struct AuroraModalCard<Content: View>: View {
    @AppStorage("glassUI") private var glassUI = false
    @Environment(\.colorScheme) private var colorScheme
    var radius: CGFloat = 16
    @ViewBuilder var content: () -> Content
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    var body: some View {
        ZStack {
            Color.black.opacity(0.30)
                .ignoresSafeArea()
            content()
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(glassActive ? Color.clear : auroraPanel(colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(colorScheme == .dark ? 0.06 : 0), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 30, y: 10)
                .auroraGlassPanel(enabled: glassActive, radius: radius)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class AuroraScrollerStyleView: NSView {
    var grayKnob = false {
        didSet { scheduleApply() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleApply()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        scheduleApply()
    }
    private func scheduleApply() {
        DispatchQueue.main.async { [weak self] in self?.applyStyle() }
    }
    private func applyStyle() {
        guard let scroller = enclosingScrollView?.verticalScroller else { return }
        scroller.knobStyle = .default
        scroller.alphaValue = grayKnob ? 0.48 : 1.0
        scroller.needsDisplay = true
    }
}

struct AuroraScrollerStyler: NSViewRepresentable {
    var grayKnob: Bool
    func makeNSView(context: Context) -> AuroraScrollerStyleView {
        let view = AuroraScrollerStyleView()
        view.grayKnob = grayKnob
        return view
    }
    func updateNSView(_ nsView: AuroraScrollerStyleView, context: Context) {
        nsView.grayKnob = grayKnob
    }
}

extension View {
    @ViewBuilder func auroraGlassSheet(enabled: Bool, radius: CGFloat = 22) -> some View {
        if enabled && auroraGlassAvailable() {
            if #available(macOS 26.0, *) {
                // Use a rectangle and let the sheet window mask provide the one real rounded corner.
                // (A second RoundedRectangle here produced a double rim at the sheet’s corners.)
                self
                    .glassEffect(.regular, in: Rectangle())
                    .presentationBackground(.clear)
            } else { self }
        } else { self }
    }

    @ViewBuilder func auroraButtonStyle(glass: Bool, prominent: Bool, plain: Bool = false, borderless: Bool = false) -> some View {
        if glass && auroraGlassAvailable() {
            if #available(macOS 26.0, *) {
                if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
            } else { self }
        } else {
            if plain { self.buttonStyle(.plain) }
            else if borderless { self.buttonStyle(.borderless) }
            else if prominent { self.buttonStyle(.borderedProminent) }
            else { self.buttonStyle(.bordered) }
        }
    }

    @ViewBuilder func auroraDefaultGlassButtonStyle(enabled: Bool) -> some View {
        if enabled && auroraGlassAvailable() {
            if #available(macOS 26.0, *) { self.buttonStyle(.glass) } else { self }
        } else { self }
    }
}

func auroraPanel(_ scheme: ColorScheme) -> Color {
    if scheme == .dark {
        return Color(red: 0.075, green: 0.095, blue: 0.17)
    }
    return Color(NSColor.windowBackgroundColor)
}

@ViewBuilder func auroraMainBackground(_ scheme: ColorScheme) -> some View {
    AuroraBackdrop(scheme: scheme)
}

struct AuroraBackdrop: View {
    let scheme: ColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifting = false

    var body: some View {
        let drift: CGFloat = reduceMotion ? 0 : (drifting ? 1 : -1)
        ZStack {
            auroraBackground(scheme)
            Circle()
                .fill(Color(red: 0.28, green: 0.55, blue: 1.0).opacity(scheme == .dark ? 0.12 : 0.14))
                .frame(width: 520, height: 520)
                .blur(radius: 120)
                .offset(x: 330 + drift * 12, y: -300 - drift * 10)
                .animation(reduceMotion ? nil : .easeInOut(duration: 18).repeatForever(autoreverses: true), value: drifting)
            Circle()
                .fill(Color(red: 0.62, green: 0.38, blue: 0.98).opacity(scheme == .dark ? 0.09 : 0.10))
                .frame(width: 420, height: 420)
                .blur(radius: 120)
                .offset(x: -350 - drift * 12, y: 300 + drift * 10)
                .animation(reduceMotion ? nil : .easeInOut(duration: 22).repeatForever(autoreverses: true), value: drifting)
        }
        .ignoresSafeArea()
        .onAppear {
            if !reduceMotion { drifting = true }
        }
    }
}

func auroraBackground(_ scheme: ColorScheme) -> LinearGradient {
    if scheme == .dark {
        return LinearGradient(colors: [Color(red: 0.045, green: 0.06, blue: 0.11), Color(red: 0.07, green: 0.075, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    return LinearGradient(colors: [Color(red: 0.95, green: 0.97, blue: 1.0), Color(red: 0.985, green: 0.975, blue: 1.0)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct IPAInfo: Equatable {
    let name: String
    let bundleID: String
    let version: String
    let minOS: String
    let sizeBytes: Int64
    let iconData: Data?
    let hasExtensions: Bool

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

func auroraRunData(_ path: String, _ args: [String]) -> Data? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do {
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    } catch { return nil }
}

let auroraMaxIPAFileBytes: Int64 = 8 * 1024 * 1024 * 1024
let auroraMaxIPAUncompressedBytes: Int64 = 16 * 1024 * 1024 * 1024
let auroraMaxZipEntries = 50_000
let auroraMaxZipListingBytes = 16 * 1024 * 1024
let auroraMaxPlistBytes = 4 * 1024 * 1024
let auroraMaxIconBytes = 8 * 1024 * 1024

func auroraRunDataLimited(_ path: String, _ args: [String], maxBytes: Int) -> Data? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["LC_ALL"] = "C"
    p.environment = env
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do {
        try p.run()
        var data = Data()
        let h = pipe.fileHandleForReading
        while true {
            let chunk = try h.read(upToCount: 64 * 1024) ?? nil
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
            if data.count > maxBytes {
                p.terminate()
                p.waitUntilExit()
                return nil
            }
        }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    } catch { return nil }
}

func auroraZipEntryIsSafe(_ entry: String) -> Bool {
    guard !entry.hasPrefix("/"), !entry.contains("\\") else { return false }
    let comps = entry.split(separator: "/", omittingEmptySubsequences: true)
    return !comps.isEmpty && !comps.contains("..") && !comps.contains(".")
}

func auroraZipUncompressedSize(_ url: URL) -> Int64? {
    guard let data = auroraRunDataLimited("/usr/bin/unzip", ["-l", url.path], maxBytes: auroraMaxZipListingBytes),
          let text = String(data: data, encoding: .utf8) else { return nil }
    var total: Int64 = 0
    var inTable = false
    var sawTable = false
    for raw in text.split(separator: "\n") {
        let line = String(raw)
        if line.hasPrefix("---------") {
            if inTable { inTable = false } else if !sawTable { inTable = true; sawTable = true }
            continue
        }
        if inTable {
            let parts = line.split(whereSeparator: { $0 == " " }).map(String.init)
            if parts.count >= 4, let n = Int64(parts[0]) {
                total += n
                if total > auroraMaxIPAUncompressedBytes { return total }
            }
        }
    }
    return sawTable ? total : nil
}

func auroraIPAEntries(_ url: URL) -> [String]? {
    guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
          vals.isRegularFile == true,
          let size = vals.fileSize, size > 0, Int64(size) <= auroraMaxIPAFileBytes else { return nil }
    guard let listData = auroraRunDataLimited("/usr/bin/unzip", ["-Z1", url.path], maxBytes: auroraMaxZipListingBytes),
          let list = String(data: listData, encoding: .utf8) else { return nil }
    let entries = list.split(separator: "\n").map(String.init)
    guard !entries.isEmpty, entries.count <= auroraMaxZipEntries else { return nil }
    guard entries.allSatisfy({ auroraZipEntryIsSafe($0) }) else { return nil }
    guard let total = auroraZipUncompressedSize(url), total <= auroraMaxIPAUncompressedBytes else { return nil }
    return entries
}

func auroraReadIPAInfo(_ url: URL) -> IPAInfo? {
    guard let entries = auroraIPAEntries(url) else { return nil }
    guard let entry = entries.first(where: {
        $0.hasPrefix("Payload/") && $0.hasSuffix("/Info.plist") && $0.split(separator: "/").count == 3
    }) else { return nil }
    guard let data = auroraRunDataLimited("/usr/bin/unzip", ["-p", url.path, entry], maxBytes: auroraMaxPlistBytes),
          let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
          let d = obj as? [String: Any] else { return nil }
    let name = (d["CFBundleDisplayName"] as? String) ?? (d["CFBundleName"] as? String) ?? "?"
    let bundleID = (d["CFBundleIdentifier"] as? String) ?? "?"
    let version = (d["CFBundleShortVersionString"] as? String) ?? "?"
    let minOS = (d["MinimumOSVersion"] as? String) ?? "?"
    let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    let appRoot = String(entry.dropLast("Info.plist".count)).lowercased()
    let hasExtensions = entries.contains { candidate in
        let lower = candidate.lowercased()
        return lower.hasPrefix(appRoot) && (lower.contains("/plugins/") || lower.contains("/extensions/") || lower.contains(".appex/") || lower.hasSuffix(".appex"))
    }
    let iconBases = auroraIconNames(d).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    var bestIcon: Data? = nil
    var iconAttempts = 0
    if !iconBases.isEmpty {
        for candidate in entries {
            let lower = candidate.lowercased()
            guard lower.hasPrefix(appRoot), lower.hasSuffix(".png") else { continue }
            let stem = ((candidate as NSString).lastPathComponent as NSString).deletingPathExtension
            guard iconBases.contains(where: { stem == $0 || stem.hasPrefix($0 + "@") || stem.hasPrefix($0 + "~") }) else { continue }
            iconAttempts += 1
            if iconAttempts > 12 { break }
            if let data = auroraRunDataLimited("/usr/bin/unzip", ["-p", url.path, candidate], maxBytes: auroraMaxIconBytes),
               data.count > (bestIcon?.count ?? 0) {
                bestIcon = data
            }
        }
    }
    return IPAInfo(name: name, bundleID: bundleID, version: version, minOS: minOS, sizeBytes: size, iconData: bestIcon, hasExtensions: hasExtensions)
}

func auroraSystemLanguageCode() -> String {
    let p = (Locale.preferredLanguages.first ?? "en").lowercased().replacingOccurrences(of: "_", with: "-")
    if p.hasPrefix("zh") {
        if p.contains("hans") { return "zh" }
        if p.contains("-hk") || p.contains("-mo") { return "zh-HK" }
        if p.contains("hant") { return "zh-Hant" }
        return "zh-Hant"
    }
    for code in ["ja", "ko", "es", "fr", "de", "ru", "pt", "it", "ar", "hi", "id"] {
        if p == code || p.hasPrefix(code + "-") { return code }
    }
    return "en"
}

struct AuroraDevice: Identifiable, Equatable {
    let name: String
    let udid: String
    let osVersion: String
    let raw: String
    var id: String { udid.isEmpty ? raw : udid }
    var display: String { osVersion.isEmpty ? name : name + " · iOS " + osVersion }
}

func auroraParseDevices(_ output: String) -> [AuroraDevice] {
    var result: [AuroraDevice] = []
    for rawLine in output.split(separator: "\n") {
        var s = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { continue }
        if let r = s.range(of: "Device connected: ") { s = String(s[r.upperBound...]) }
        var name = s
        var udid = ""
        var os = ""
        if let r = s.range(of: " (UDID: ") {
            name = String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let rest = String(s[r.upperBound...])
            if let c = rest.firstIndex(of: ",") {
                udid = String(rest[..<c]).trimmingCharacters(in: .whitespaces)
                let tail = String(rest[rest.index(after: c)...])
                if let rr = tail.range(of: "iOS ", options: .caseInsensitive) {
                    os = String(tail[rr.upperBound...]).replacingOccurrences(of: ")", with: "").trimmingCharacters(in: .whitespaces)
                }
            } else {
                udid = rest.replacingOccurrences(of: ")", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        result.append(AuroraDevice(name: name, udid: udid, osVersion: os, raw: s))
    }
    return result
}

struct AuroraPatchError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func auroraRunQuiet(_ path: String, _ args: [String], cwd: URL? = nil) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    if let cwd = cwd { p.currentDirectoryURL = cwd }
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
}

func auroraCaptureWindowSnapshot() -> NSImage? {
    guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return nil }
    let windowID = CGWindowID(window.windowNumber)
    guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, [.boundsIgnoreFraming, .bestResolution]) else { return nil }
    let scale = window.backingScaleFactor
    return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
}

func auroraIconNames(_ info: [String: Any]) -> [String] {
    var names: [String] = []
    func add(_ v: Any?) {
        if let s = v as? String { names.append(s) }
        else if let a = v as? [String] { names.append(contentsOf: a) }
    }
    add(info["CFBundleIconFiles"])
    add(info["CFBundleIconFile"])
    for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
        if let d = info[key] as? [String: Any], let p = d["CFBundlePrimaryIcon"] as? [String: Any] {
            add(p["CFBundleIconFiles"])
        }
    }
    var seen = Set<String>()
    return names.filter { seen.insert($0).inserted }
}

func auroraReplaceIcons(in app: URL, info: [String: Any], iconURL: URL) -> Bool {
    guard let src = NSImage(contentsOf: iconURL) else { return false }
    let names = auroraIconNames(info)
    guard !names.isEmpty else { return false }
    let files = (try? FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)) ?? []
    let pngs = files.filter { $0.pathExtension.lowercased() == "png" }
    var changed = false
    for name in names {
        let base = (name as NSString).deletingPathExtension
        for f in pngs {
            let stem = f.deletingPathExtension().lastPathComponent
            guard stem == base || stem.hasPrefix(base + "@") || stem.hasPrefix(base + "~") else { continue }
            guard let tiff = src.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { continue }
            let w = rep.pixelsWide, h = rep.pixelsHigh
            guard w > 0, h > 0 else { continue }
            let out = NSImage(size: NSSize(width: w, height: h))
            out.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            src.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1.0)
            out.unlockFocus()
            if let outTiff = out.tiffRepresentation, let outRep = NSBitmapImageRep(data: outTiff),
               let png = outRep.representation(using: .png, properties: [:]) {
                do { try png.write(to: f); changed = true } catch {}
            }
        }
    }
    return changed
}

enum AuroraLoginState: Equatable {
    case unknown
    case checking
    case valid
    case invalid
    case unreachable
}

final class AuroraLimitedDownloader: NSObject, URLSessionDownloadDelegate {
    typealias Completion = (_ file: URL?, _ statusCode: Int, _ error: Error?) -> Void
    private let maxBytes: Int64
    private let tempPrefix: String
    private let progress: ((Double) -> Void)?
    private let completion: Completion
    private var session: URLSession?
    private var savedFile: URL?
    private var exceeded = false
    private var finished = false
    private var copyError: Error?

    static func start(url: URL, maxBytes: Int64, tempPrefix: String, progress: ((Double) -> Void)? = nil, completion: @escaping Completion) {
        _ = AuroraLimitedDownloader(url: url, maxBytes: maxBytes, tempPrefix: tempPrefix, progress: progress, completion: completion)
    }

    private init(url: URL, maxBytes: Int64, tempPrefix: String, progress: ((Double) -> Void)?, completion: @escaping Completion) {
        self.maxBytes = maxBytes
        self.tempPrefix = tempPrefix
        self.progress = progress
        self.completion = completion
        super.init()
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: url).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maxBytes {
            exceeded = true
            downloadTask.cancel()
            return
        }
        if let progress, totalBytesExpectedToWrite > 0 {
            progress(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !exceeded else { return }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(tempPrefix)-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.copyItem(at: location, to: dest)
            savedFile = dest
        } catch {
            copyError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if finished { return }
        finished = true
        session.finishTasksAndInvalidate()
        self.session = nil
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? -1
        if exceeded {
            if let file = savedFile { try? FileManager.default.removeItem(at: file) }
            let err = NSError(domain: "AuroraUpdate", code: -2, userInfo: [NSLocalizedDescriptionKey: "Update download exceeded its size limit."])
            completion(nil, status, err)
            return
        }
        if let error {
            if let file = savedFile { try? FileManager.default.removeItem(at: file) }
            completion(nil, status, error)
            return
        }
        if let copyError {
            completion(nil, status, copyError)
            return
        }
        guard status == 200 else {
            if let file = savedFile { try? FileManager.default.removeItem(at: file) }
            completion(nil, status, nil)
            return
        }
        guard let file = savedFile else {
            let err = NSError(domain: "AuroraUpdate", code: -3, userInfo: [NSLocalizedDescriptionKey: "Update download produced no file."])
            completion(nil, status, err)
            return
        }
        savedFile = nil
        completion(file, status, nil)
    }
}

final class AuroraModel: ObservableObject {
    @Published var ipaURL: URL?
    @Published var ipaInfo: IPAInfo? = nil
    @Published var batchURLs: [URL] = []
    @Published var log = ""
    @Published var loggedIn = false
    @Published var loginState: AuroraLoginState = .unknown
    @Published var busy = false
    @Published var waiting2FA = false
    @Published var showLogin = false
    @Published var showHistory = false
    @Published var history: [AuroraHistoryItem] = []
    @Published var savedAccounts: [String] = UserDefaults.standard.stringArray(forKey: "savedAccounts") ?? []
    @Published var showAccountSwitcher = false
    @Published var loginForNewAccount = false
    @Published var email = ""
    @Published var password = ""
    @Published var server = "mac-ani.jkcoxson.com"
    @Published var code = ""
    @Published var success = false
    @Published var signingActive = false
    @Published var signingCancelled = false
    @Published var failedBatchURLs: [URL] = []
    private var cancelRequested = false
    @Published var deviceName = ""
    @Published var deviceConnected = false
    @Published var devices: [AuroraDevice] = []
    @Published var selectedDeviceUDID = ""
    @Published var lang = UserDefaults.standard.string(forKey: "lang") ?? "en"
    @Published var rememberPassword: Bool = (UserDefaults.standard.object(forKey: "rememberPassword") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(rememberPassword, forKey: "rememberPassword")
            if !rememberPassword {
                var failed = !AuroraKeychain.delete()
                for account in savedAccounts {
                    if !AuroraKeychain.delete(for: account) { failed = true }
                }
                if failed {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, !self.rememberPassword else { return }
                        self.rememberPassword = true
                        self.appendLog("\n" + self.t("无法从钥匙串删除已保存的密码，已重新开启「记住密码」。", "Could not delete the saved password from the Keychain; Remember Password was turned back on.") + "\n")
                    }
                }
            }
        }
    }
    @Published var outputDir = UserDefaults.standard.string(forKey: "outputDir") ?? (NSHomeDirectory() + "/Documents")
    @Published var devMode = UserDefaults.standard.bool(forKey: "devMode")
    @Published var simulateUnsupported = false
    @Published var overrideSystem = UserDefaults.standard.bool(forKey: "overrideSystem")
    @Published var deviceUnsupported = false
    @Published var deviceOSVersion = ""
    @Published var simulatedDevice = false

    var systemSupported: Bool {
        if simulateUnsupported { return false }
        if overrideSystem { return true }
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 14
    }

    func allowUnsupportedSystem() {
        simulateUnsupported = false
        overrideSystem = true
        UserDefaults.standard.set(true, forKey: "overrideSystem")
    }

    var resolvedLang: String { lang == "system" ? auroraSystemLanguageCode() : lang }

    func t(_ zh: String, _ en: String) -> String {
        translated(zh, en, using: resolvedLang)
    }

    func tsys(_ zh: String, _ en: String) -> String {
        translated(zh, en, using: auroraSystemLanguageCode())
    }

    func translated(_ zh: String, _ en: String, using code: String) -> String {
        switch code {
        case "zh": return zh
        case "en": return en
        case "zh-Hant": return auroraZhHantTranslations[zh] ?? zh.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? zh
        case "zh-HK": return auroraZhHKTranslations[zh] ?? auroraZhHantTranslations[zh] ?? zh.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? zh
        default: return auroraTranslations[code]?[en] ?? auroraTemplateTranslations[code]?[en] ?? auroraNewTranslations[code]?[en] ?? auroraNewTemplateTranslations[code]?[en] ?? auroraOnboardingTranslations[code]?[en] ?? auroraCopyTranslations[code]?[en] ?? auroraFeatureTranslations[code]?[en] ?? auroraKeychainTranslations[code]?[en] ?? auroraLoginStateTranslations[code]?[en] ?? auroraSignControlTranslations[code]?[en] ?? auroraRetryVerificationTranslations[code]?[en] ?? auroraSimFailureTranslations[code]?[en] ?? auroraSimSignedOutTranslations[code]?[en] ?? auroraOnboardingExtraTranslations[code]?[en] ?? auroraDevExtraTranslations[code]?[en] ?? auroraFollowSystemTranslations[code]?[en] ?? auroraChooserTitleTranslations[code]?[en] ?? auroraMiscTranslations[code]?[en] ?? auroraNewFeatureTranslations[code]?[en] ?? auroraNewFeatureTemplateTranslations[code]?[en] ?? auroraUpdateTranslations[code]?[en] ?? en
        }
    }
    func tf(_ zhTemplate: String, _ enTemplate: String, _ args: String...) -> String {
        var s = t(zhTemplate, enTemplate)
        for (i, arg) in args.enumerated() {
            s = s.replacingOccurrences(of: "{{\(i)}}", with: arg)
        }
        return s
    }
    func setDev(_ on: Bool) {
        devMode = on
        UserDefaults.standard.set(on, forKey: "devMode")
    }

    func setLang(_ s: String) {
        lang = s
        UserDefaults.standard.set(s, forKey: "lang")
        log = t("Aurora 就绪。\n", "Aurora ready.\n")
    }

    var deviceMajorVersion: Int {
        Int(deviceOSVersion.split(separator: ".").first ?? "") ?? 16
    }

    var deviceUsable: Bool {
        guard deviceConnected else { return false }
        return deviceMajorVersion >= 9
    }

    var deviceText: String {
        if deviceConnected {
            let name = deviceName.isEmpty ? t("已连接", "Connected") : deviceName
            if !deviceUsable { return name + "\n" + t("此设备不支持", "This device is not supported") }
            return name
        }
        return t("未检测到设备", "No device detected")
    }
    private var deviceTimer: Timer?
    private var checkingDevices = false

    private var inputHandle: FileHandle?
    private var loginProc: Process?
    private var loginCheckProc: Process?
    private var sideloadProc: Process?
    private var cancelFileURL: URL?
    private let fm = FileManager.default
    private var lastBatchWasInstall = false
    private var lastBatchWasInstallOnly = false
    private var verificationGeneration = UUID()

    let workDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Aurora", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    var stateDir: URL { workDir.appendingPathComponent("isideload-state", isDirectory: true) }
    var tokenPath: String { stateDir.appendingPathComponent("token").path }

    var binaryURL: URL {
        if let u = Bundle.main.url(forResource: "aurora", withExtension: nil) { return u }
        return URL(fileURLWithPath: "/usr/local/bin/aurora")
    }

    init() {
        loggedIn = fm.fileExists(atPath: tokenPath)
        email = ""
        if let saved = try? String(contentsOfFile: workDir.appendingPathComponent("isideload-state/apple_id").path, encoding: .utf8) {
            email = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if email.isEmpty { email = UserDefaults.standard.string(forKey: "email") ?? "" }
        server = UserDefaults.standard.string(forKey: "server") ?? "mac-ani.jkcoxson.com"
        loginState = loggedIn ? .checking : .unknown
        history = loadHistoryItems()
        if !email.isEmpty { addSavedAccount(email) }
        AuroraNotificationCenter.shared.configure()
        restrictPermissions(workDir)
        recoverAccountDirectories()
        appendLog(t("Aurora 就绪。\n", "Aurora ready.\n"))
        checkDevices()
        deviceTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.checkDevices()
        }
        NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.lang == "system" { self?.objectWillChange.send() }
        }
        DispatchQueue.main.async { [weak self] in self?.verifyLoginStatus() }
    }

    func simulateLoginUnreachable() {
        loggedIn = true
        loginState = .unreachable
    }

    func simulateSignedOut() {
        // Developer test: stop any verification that is still in flight, but keep
        // the real token file untouched so restarting restores the session.
        loginCheckProc?.terminate()
        loginCheckProc = nil
        verificationGeneration = UUID()
        loggedIn = false
        loginState = .unknown
    }

    func verifyLoginStatus() {
        guard loginCheckProc == nil else { return }
        guard loggedIn else { loginState = .unknown; return }
        guard !busy else { return }
        if let data = fm.contents(atPath: tokenPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let n = obj["expiry"] as? NSNumber {
            let raw = n.doubleValue
            let expiry = raw > 100_000_000_000 ? raw / 1000 : raw
            if Date().timeIntervalSince1970 >= expiry {
                loggedIn = false
                loginState = .invalid
                return
            }
        }
        loginState = .checking
        let myGeneration = UUID()
        verificationGeneration = myGeneration
        let p = Process()
        p.executableURL = binaryURL
        p.arguments = ["-L", "error", "account", "list-certificates", "-s", server]
        p.currentDirectoryURL = workDir
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        loginCheckProc = p
        p.terminationHandler = { [weak self] proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                guard let self = self, self.verificationGeneration == myGeneration else { return }
                self.loginCheckProc = nil
                if proc.terminationStatus == 0 {
                    self.loggedIn = true
                    self.loginState = .valid
                } else {
                    let lower = out.lowercased()
                    let definitelyInvalid = lower.contains("no valid session") || lower.contains("no existing session") || lower.contains("not authenticated") || lower.contains("unauthorized") || lower.contains("session expired")
                    if definitelyInvalid {
                        self.loggedIn = false
                        self.loginState = .invalid
                    } else {
                        self.loginState = .unreachable
                    }
                }
            }
        }
        do { try p.run() } catch {
            if verificationGeneration == myGeneration {
                loginCheckProc = nil
                loginState = .unreachable
            }
        }
    }

    func checkDevices() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.checkDevices() }
            return
        }
        if simulatedDevice { return }
        if checkingDevices { return }
        checkingDevices = true
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = self.binaryURL
            p.arguments = ["device", "list"]
            p.currentDirectoryURL = self.workDir
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            var out = ""
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } catch {}
            DispatchQueue.main.async {
                let wasConnected = self.deviceConnected
                let parsed = auroraParseDevices(out)
                self.devices = parsed
                if !parsed.contains(where: { $0.id == self.selectedDeviceUDID }) {
                    self.selectedDeviceUDID = parsed.first?.id ?? ""
                }
                let chosen = parsed.first(where: { $0.id == self.selectedDeviceUDID }) ?? parsed.first
                let nowConnected = chosen != nil
                self.deviceConnected = nowConnected
                self.deviceName = chosen?.name ?? ""
                let ver = chosen?.osVersion ?? ""
                self.deviceOSVersion = ver
                if nowConnected && !wasConnected {
                    self.appendLog("\n" + self.t("检测到设备：", "Device connected: ") + self.deviceName + "\n")
                    NSSound(named: NSSound.Name("Glass"))?.play()
                    if self.deviceMajorVersion < 15 {
                        self.deviceUnsupported = true
                    }
                } else if wasConnected && !nowConnected {
                    self.appendLog("\n" + self.t("设备已断开。", "Device disconnected.") + "\n")
                }
                self.checkingDevices = false
            }
        }
    }

    func appendLog(_ s: String) {
        if Thread.isMainThread {
            log += s
        } else {
            DispatchQueue.main.async { [weak self] in self?.log += s }
        }
    }

    private func attach(_ p: Process) {
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { return }
            let s = String(data: d, encoding: .utf8) ?? ""
            self?.appendLog(s)
            if s.contains("2FA code") {
                DispatchQueue.main.async { self?.waiting2FA = true }
            }
        }
    }

    /// Give an install/sideload child a per-process cancel marker path. The CLI
    /// polls for the file and then cleans up device-side staging before exiting.
    private func configureCancelFile(for p: Process) -> URL {
        let file = fm.temporaryDirectory.appendingPathComponent("aurora-cancel-\(UUID().uuidString)")
        var env = ProcessInfo.processInfo.environment
        env["AURORA_CANCEL_FILE"] = file.path
        p.environment = env
        return file
    }

    private func clearCancelFile() {
        if let url = cancelFileURL {
            try? fm.removeItem(at: url)
        }
        cancelFileURL = nil
    }

    func loadSavedPasswordIfNeeded() {
        guard password.isEmpty, rememberPassword else { return }
        if !email.isEmpty, let saved = AuroraKeychain.load(for: email) {
            password = saved
            return
        }
        if !email.isEmpty, email.caseInsensitiveCompare(activeAccountEmail) == .orderedSame,
           let legacy = AuroraKeychain.load() {
            password = legacy
        }
    }

    // MARK: - Apple ID accounts

    var activeAccountEmail: String {
        if let saved = try? String(contentsOfFile: stateDir.appendingPathComponent("apple_id").path, encoding: .utf8) {
            let e = saved.trimmingCharacters(in: .whitespacesAndNewlines)
            if !e.isEmpty { return e }
        }
        return UserDefaults.standard.string(forKey: "email") ?? ""
    }

    private func accountKey(_ email: String) -> String {
        SHA256.hash(data: Data(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private func accountStateDir(_ email: String) -> URL {
        workDir.appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(accountKey(email), isDirectory: true)
            .appendingPathComponent("state", isDirectory: true)
    }

    private func restrictPermissions(_ root: URL) {
        guard fm.fileExists(atPath: root.path) else { return }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let url as URL in en {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                try? fm.setAttributes([.posixPermissions: isDir ? 0o700 : 0o600], ofItemAtPath: url.path)
            }
        }
    }

    func recordHealthyLaunch() {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
        let marker = workDir.appendingPathComponent("update-health")
        let text = "version=\(short) build=\(build) time=\(Int(Date().timeIntervalSince1970))\n"
        if (try? text.write(to: marker, atomically: true, encoding: .utf8)) != nil {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
        }
    }

    private func recoverAccountDirectories() {
        let accountsRoot = workDir.appendingPathComponent("accounts", isDirectory: true)
        guard let dirs = try? fm.contentsOfDirectory(
            at: accountsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return }
        for dir in dirs {
            guard ((try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) == true else { continue }
            let state = dir.appendingPathComponent("state", isDirectory: true)
            let children = (try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
            let backups = children
                .filter { $0.lastPathComponent.hasPrefix(".aurora-backup-") }
                .sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da < db
                }
            if !fm.fileExists(atPath: state.path), let newest = backups.last {
                try? fm.moveItem(at: newest, to: state)
            }
            if fm.fileExists(atPath: state.path) {
                for backup in backups { try? fm.removeItem(at: backup) }
            }
            for child in children where child.lastPathComponent.hasPrefix(".aurora-staging-") {
                try? fm.removeItem(at: child)
            }
        }
        restrictPermissions(accountsRoot)
    }

    private func replaceDirectory(at target: URL, withSource source: URL) -> Bool {
        let parent = target.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".aurora-staging-\(UUID().uuidString)", isDirectory: true)
        let backup = parent.appendingPathComponent(".aurora-backup-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: staging)
            if fm.fileExists(atPath: target.path) {
                try fm.moveItem(at: target, to: backup)
            }
            do {
                try fm.moveItem(at: staging, to: target)
            } catch {
                if fm.fileExists(atPath: backup.path) {
                    try? fm.moveItem(at: backup, to: target)
                }
                throw error
            }
            // The new directory is in place; the old backup is no longer needed.
            try? fm.removeItem(at: backup)
            return true
        } catch {
            try? fm.removeItem(at: staging)
            if !fm.fileExists(atPath: target.path), fm.fileExists(atPath: backup.path) {
                // If this restore fails, keep the backup for startup recovery instead of deleting it.
                try? fm.moveItem(at: backup, to: target)
            }
            if fm.fileExists(atPath: target.path) {
                try? fm.removeItem(at: backup)
            }
            return false
        }
    }

    private func addSavedAccount(_ email: String) {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.isEmpty else { return }
        if !savedAccounts.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) {
            savedAccounts.append(e)
            UserDefaults.standard.set(savedAccounts, forKey: "savedAccounts")
        }
    }

    func snapshotAccountState(_ email: String) {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.isEmpty, fm.fileExists(atPath: stateDir.path) else { return }
        let dest = accountStateDir(e)
        let accountsRoot = workDir.appendingPathComponent("accounts", isDirectory: true)
        try? fm.createDirectory(at: accountsRoot, withIntermediateDirectories: true)
        guard replaceDirectory(at: dest, withSource: stateDir) else {
            appendLog("\n" + t("保存 Apple ID 状态失败。", "Could not save the Apple ID state.") + "\n")
            return
        }
        restrictPermissions(accountsRoot)
        addSavedAccount(e)
    }

    @discardableResult
    func restoreAccountState(_ email: String) -> Bool {
        let src = accountStateDir(email)
        guard fm.fileExists(atPath: src.path) else { return false }
        guard replaceDirectory(at: stateDir, withSource: src) else { return false }
        restrictPermissions(stateDir)
        return true
    }

    func switchAccount(_ target: String) {
        guard !busy, !waiting2FA else { return }
        let current = activeAccountEmail
        if target.caseInsensitiveCompare(current) == .orderedSame {
            email = current
            showAccountSwitcher = false
            return
        }
        if loggedIn && !current.isEmpty { snapshotAccountState(current) }
        guard restoreAccountState(target) else {
            appendLog("\n" + t("找不到该 Apple ID 的保存状态。", "Could not find the saved state for this Apple ID.") + "\n")
            return
        }
        loginCheckProc?.terminate()
        loginCheckProc = nil
        verificationGeneration = UUID()
        email = target
        password = ""
        UserDefaults.standard.set(target, forKey: "email")
        loggedIn = fm.fileExists(atPath: tokenPath)
        loginState = loggedIn ? .checking : .unknown
        showAccountSwitcher = false
        if rememberPassword, let saved = AuroraKeychain.load(for: target) { password = saved }
        appendLog("\n" + tf("已切换 Apple ID：{{0}}", "Switched Apple ID: {{0}}", target) + "\n")
        if loggedIn {
            verifyLoginStatus()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.openLogin() }
        }
    }

    func openLogin() {
        loginForNewAccount = false
        showLogin = true
    }

    func beginAddAccount() {
        showAccountSwitcher = false
        loginForNewAccount = true
        email = activeAccountEmail
        password = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.showLogin = true
        }
    }

    func loginSheetDismissed() {
        guard !busy else { return }
        loginForNewAccount = false
        let active = activeAccountEmail
        if !active.isEmpty { email = active }
        password = ""
        if rememberPassword { loadSavedPasswordIfNeeded() }
    }

    // MARK: - History

    private var historyURL: URL { workDir.appendingPathComponent("history.json") }

    private func loadHistoryItems() -> [AuroraHistoryItem] {
        guard fm.fileExists(atPath: historyURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: historyURL)
            let items = try JSONDecoder().decode([AuroraHistoryItem].self, from: data)
            return Array(items.prefix(200))
        } catch {
            appendLog("\n" + t("无法读取签名历史。", "Could not read signing history.") + "\n")
            return []
        }
    }

    private func saveHistory() {
        do {
            let data = try JSONEncoder().encode(history)
            try data.write(to: historyURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyURL.path)
        } catch {
            appendLog("\n" + t("无法保存签名历史。", "Could not save signing history.") + "\n")
        }
    }

    func recordHistory(kind: String, ipa: URL, output: URL?) {
        let now = Date()
        let item = AuroraHistoryItem(
            name: ipa.deletingPathExtension().lastPathComponent,
            fileName: ipa.lastPathComponent,
            kind: kind,
            sourcePath: ipa.path,
            outputPath: output?.path,
            email: activeAccountEmail,
            date: now,
            expiry: now.addingTimeInterval(7 * 24 * 60 * 60)
        )
        history.insert(item, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        saveHistory()
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    func clearLog() {
        log = ""
    }

    func cancelSigning() {
        guard signingActive else { return }
        cancelRequested = true
        // Install/sideload runs cooperatively: the CLI watches this marker and
        // unwinds through its cleanup path instead of dying mid-upload.
        if let cancelFile = cancelFileURL,
           (try? Data().write(to: cancelFile)) != nil {
            return
        }
        if let p = sideloadProc, p.isRunning { p.terminate() }
    }

    func retryFailedBatch() {
        guard !busy, !failedBatchURLs.isEmpty else { return }
        batchURLs = failedBatchURLs
        failedBatchURLs = []
        if lastBatchWasInstallOnly {
            batchInstallOnly()
        } else if lastBatchWasInstall {
            batchSideload()
        } else {
            batchSignOnly()
        }
    }

    func login() {
        guard !busy else { return }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else { return }
        email = trimmedEmail
        UserDefaults.standard.set(trimmedEmail, forKey: "email")
        UserDefaults.standard.set(server, forKey: "server")
        waiting2FA = false
        success = false
        let previousEmail = activeAccountEmail
        let wasLoggedIn = loggedIn
        if wasLoggedIn && !previousEmail.isEmpty { snapshotAccountState(previousEmail) }
        loginCheckProc?.terminate()
        loginCheckProc = nil
        verificationGeneration = UUID()
        appendLog(tf("\n== 登录 {{0}} ==\n", "\n== Signing in {{0}} ==\n", trimmedEmail))
        let usedPassword = password
        let usedEmail = trimmedEmail
        let p = Process()
        p.executableURL = binaryURL
        var env = ProcessInfo.processInfo.environment
        env["APPLE_ID"] = usedEmail
        env["APPLE_PASSWORD"] = usedPassword
        env["ANISETTE_SERVER"] = server
        p.environment = env
        p.arguments = ["-L", "debug", "auth", "login"]
        p.currentDirectoryURL = workDir
        let inPipe = Pipe()
        p.standardInput = inPipe
        inputHandle = inPipe.fileHandleForWriting
        attach(p)
        loginProc = p
        busy = true
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loginProc = nil
                self.busy = false
                self.waiting2FA = false
                if proc.terminationStatus == 0 {
                    self.email = usedEmail
                    self.loggedIn = true
                    self.loginState = .valid
                    self.loginForNewAccount = false
                    self.showLogin = false
                    self.restrictPermissions(self.workDir)
                    self.snapshotAccountState(usedEmail)
                    if self.rememberPassword == true {
                        let saved = AuroraKeychain.save(usedPassword, for: usedEmail)
                        AuroraKeychain.delete()
                        if !saved {
                            self.appendLog("\n" + self.t("密码未能保存到钥匙串。", "Could not save the password to Keychain.") + "\n")
                        }
                    } else {
                        AuroraKeychain.delete(for: usedEmail)
                        AuroraKeychain.delete()
                    }
                    self.appendLog(self.t("\n登录成功。\n", "\nSigned in.\n"))
                } else {
                    if wasLoggedIn && !previousEmail.isEmpty && self.restoreAccountState(previousEmail) {
                        self.email = previousEmail
                        UserDefaults.standard.set(previousEmail, forKey: "email")
                        self.loggedIn = self.fm.fileExists(atPath: self.tokenPath)
                        self.loginState = self.loggedIn ? .checking : .unknown
                        if self.rememberPassword { self.loadSavedPasswordIfNeeded() }
                    }
                    self.appendLog(self.tf("\n登录失败（退出码 {{0}}）。\n", "\nSign-in failed (exit code {{0}}).\n", "\(proc.terminationStatus)"))
                    if self.loggedIn { self.verifyLoginStatus() }
                }
            }
        }
        do { try p.run() } catch {
            appendLog(tf("无法启动: {{0}}\n", "Could not launch: {{0}}\n", "\(error)"))
            busy = false
            signingActive = false
            if wasLoggedIn && !previousEmail.isEmpty {
                email = previousEmail
                UserDefaults.standard.set(previousEmail, forKey: "email")
                loggedIn = fm.fileExists(atPath: tokenPath)
                loginState = loggedIn ? .checking : .unknown
                if loggedIn { verifyLoginStatus() }
            }
        }
        password = ""
    }

    func submitCode() {
        guard let h = inputHandle, !code.isEmpty else { return }
        let s = code.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        h.write(Data(s.utf8))
        code = ""
        waiting2FA = false
    }

    func signOnly() {
        guard !busy, !waiting2FA else { return }
        guard loggedIn else {
            appendLog("\n" + t("先点「登录 Apple ID」.", "Click 'Sign in with Apple ID' first.") + "\n")
            openLogin()
            return
        }
        if !batchURLs.isEmpty {
            batchSignOnly()
            return
        }
        guard let ipa = ipaURL else { appendLog("\n" + t("先选一个 .ipa 文件。", "Choose a .ipa file first.") + "\n"); return }
        cancelRequested = false
        signingCancelled = false
        success = false
        signOne(ipa) { _ in
            if self.cancelRequested {
                self.signingCancelled = true
                self.success = false
                self.cancelRequested = false
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
            }
        }
    }

    private func signOne(_ ipa: URL, revealAfter: Bool = true, notifyOnFinish: Bool = true, done: @escaping (URL?) -> Void) {
        clearCancelFile()
        success = false
        signingActive = true
        appendLog("\n" + tf("== 仅签名 {{0}} ==", "== Sign only {{0}} ==", ipa.lastPathComponent) + "\n")
        let p = Process()
        p.executableURL = binaryURL
        var argsA = ["sign", "-s", server, ipa.path, "-x", "reuse-main", "--output-dir", outputDir]
        if deviceConnected { argsA += ["-r", "-d"] }
        if !selectedDeviceUDID.isEmpty { argsA += ["-u", selectedDeviceUDID] }
        p.arguments = argsA
        let resultFile = fm.temporaryDirectory.appendingPathComponent("aurora-sign-result-\(UUID().uuidString)")
        var env = ProcessInfo.processInfo.environment
        env["AURORA_RESULT_PATH"] = resultFile.path
        p.environment = env
        p.currentDirectoryURL = workDir
        attach(p)
        sideloadProc = p
        busy = true
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.sideloadProc = nil
                self.busy = false
                self.signingActive = false
                let actual = self.readSignResult(resultFile)
                if proc.terminationStatus == 0 {
                    self.success = true
                    self.appendLog("\n" + self.t("仅签名完成 ✅", "Sign only finished ✅") + "\n")
                    self.recordHistory(kind: "sign", ipa: ipa, output: actual)
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("签名完成", "Signing finished"),
                            body: self.tf("✅ {{0}} 已签好", "✅ {{0}} is signed", ipa.lastPathComponent)
                        )
                    }
                    if revealAfter, let out = actual {
                        NSWorkspace.shared.activateFileViewerSelecting([out])
                    }
                    done(actual)
                } else if self.cancelRequested != true {
                    self.appendLog("\n" + self.tf("仅签名失败（退出码 {{0}}）。", "Sign only failed (exit code {{0}}).", "\(proc.terminationStatus)") + "\n")
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("签名失败", "Signing failed"),
                            body: self.tf("❌ {{0}} 签名失败", "❌ {{0}} failed to sign", ipa.lastPathComponent)
                        )
                    }
                    done(nil)
                } else {
                    done(nil)
                }
            }
        }
        do { try p.run() } catch {
            try? FileManager.default.removeItem(at: resultFile)
            appendLog("无法启动: \(error)\n")
            busy = false
            signingActive = false
            if notifyOnFinish {
                AuroraNotificationCenter.shared.notify(
                    title: t("签名失败", "Signing failed"),
                    body: tf("❌ {{0}} 签名失败", "❌ {{0}} failed to sign", ipa.lastPathComponent)
                )
            }
            done(nil)
        }
    }

    private func readSignResult(_ url: URL) -> URL? {
        defer { try? fm.removeItem(at: url) }
        guard let data = fm.contents(atPath: url.path),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        guard let last = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let path = last.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, fm.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    func batchSignOnly() {
        guard !busy, !waiting2FA else { return }
        guard loggedIn else {
            appendLog("\n" + t("先点「登录 Apple ID」.", "Click 'Sign in with Apple ID' first.") + "\n")
            openLogin()
            return
        }
        var queue = batchURLs
        guard !queue.isEmpty else { return }
        cancelRequested = false
        signingCancelled = false
        failedBatchURLs = []
        lastBatchWasInstall = false
        lastBatchWasInstallOnly = false
        appendLog("\n" + tf("== 批量仅签名：{{0}} 个 IPA ==", "== Batch sign-only: {{0}} IPAs ==", String(queue.count)) + "\n")
        busy = true
        signingActive = true
        var allOK = true
        var successCount = 0
        var signedOutputs: [URL] = []
        var failedURLs: [URL] = []
        var inFlight: URL? = nil
        func next() {
            if self.cancelRequested {
                self.busy = false
                self.signingActive = false
                self.signingCancelled = true
                self.success = false
                self.cancelRequested = false
                var pending = failedURLs
                if let inflight = inFlight { pending.append(inflight) }
                pending.append(contentsOf: queue)
                self.failedBatchURLs = pending
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
                if !signedOutputs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(signedOutputs)
                }
                return
            }
            guard !queue.isEmpty else {
                self.busy = false
                self.signingActive = false
                self.success = allOK
                self.failedBatchURLs = failedURLs
                if allOK {
                    self.appendLog("\n" + self.t("批量仅签名完成 ✅", "Batch sign-only finished ✅") + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("✅ {{0}} 个成功", "✅ {{0}} succeeded", String(successCount))
                    )
                } else {
                    self.appendLog("\n" + self.t("批量仅签名结束，有失败项。", "Batch sign-only finished with errors.") + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("{{0}} 个成功，{{1}} 个失败", "{{0}} succeeded, {{1}} failed", String(successCount), String(failedURLs.count))
                    )
                }
                if !signedOutputs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(signedOutputs)
                }
                return
            }
            let one = queue.removeFirst()
            inFlight = one
            self.busy = true
            self.signingActive = true
            self.signOne(one, revealAfter: false, notifyOnFinish: false) { out in
                inFlight = nil
                if self.success {
                    successCount += 1
                    if let out = out { signedOutputs.append(out) }
                } else {
                    allOK = false
                    failedURLs.append(one)
                    self.failedBatchURLs = failedURLs
                }
                next()
            }
        }
        next()
    }

    func sideload() {
        guard !busy, !waiting2FA else { return }
        if !batchURLs.isEmpty { batchSideload(); return }
        guard loggedIn else {
            appendLog(t("\n先点「登录 Apple ID」.\n", "\nClick 'Sign in with Apple ID' first.\n"))
            openLogin()
            return
        }
        guard let ipa = ipaURL else { appendLog(t("\n先选一个 .ipa 文件。\n", "\nChoose a .ipa file first.\n")); return }
        guard deviceConnected else { appendLog(t("\n先连接设备。\n", "\nConnect a device first.\n")); return }
        success = false
        cancelRequested = false
        signingCancelled = false
        lastBatchWasInstall = false
        lastBatchWasInstallOnly = false
        sideloadOne(ipa, notifyOnFinish: true) { [weak self] _ in
            guard let self = self else { return }
            if self.cancelRequested {
                self.success = false
                self.signingCancelled = true
                self.cancelRequested = false
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
            }
        }
    }

    func installOnly() {
        guard !busy, !waiting2FA else { return }
        if !batchURLs.isEmpty { batchInstallOnly(); return }
        guard let ipa = ipaURL else {
            appendLog(t("\n先选一个 .ipa 文件。\n", "\nChoose a .ipa file first.\n"))
            return
        }
        guard deviceConnected else {
            appendLog(t("\n先连接设备。\n", "\nConnect a device first.\n"))
            return
        }
        success = false
        cancelRequested = false
        signingCancelled = false
        lastBatchWasInstall = false
        lastBatchWasInstallOnly = false
        installOnlyOne(ipa, notifyOnFinish: true) { [weak self] _ in
            guard let self = self else { return }
            if self.cancelRequested {
                self.success = false
                self.signingCancelled = true
                self.cancelRequested = false
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
            }
        }
    }

    private func installOnlyOne(_ ipa: URL, notifyOnFinish: Bool, done: @escaping (Bool) -> Void) {
        clearCancelFile()
        success = false
        signingActive = true
        appendLog("\n" + tf("== 仅安装 {{0}} ==", "== Install only {{0}} ==", ipa.lastPathComponent) + "\n")
        let p = Process()
        p.executableURL = binaryURL
        var argsI = ["install", ipa.path]
        if !selectedDeviceUDID.isEmpty { argsI += ["-u", selectedDeviceUDID] }
        p.arguments = argsI
        p.currentDirectoryURL = workDir
        self.cancelFileURL = self.configureCancelFile(for: p)
        attach(p)
        sideloadProc = p
        busy = true
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.clearCancelFile()
                self.sideloadProc = nil
                self.busy = false
                self.signingActive = false
                if proc.terminationStatus == 0 {
                    self.success = true
                    self.appendLog(self.t("\n安装成功 ✅\n", "\nInstalled ✅\n"))
                    self.appendLog(self.t("\n提示：首次打开若提示「需要启用开发者模式」，\n请到 设置 → 隐私与安全性 → 开发者模式 打开并重启。\n", "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n"))
                    self.recordHistory(kind: "install", ipa: ipa, output: nil)
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("安装完成", "Install finished"),
                            body: self.tf("✅ {{0}} 已安装", "✅ {{0}} installed", ipa.lastPathComponent)
                        )
                    }
                    done(true)
                } else if self.cancelRequested {
                    self.success = false
                    done(false)
                } else {
                    self.appendLog("\n" + self.tf("仅安装失败（退出码 {{0}}）。", "Install only failed (exit code {{0}}).", "\(proc.terminationStatus)") + "\n")
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("安装失败", "Install failed"),
                            body: self.tf("❌ {{0}} 安装失败", "❌ {{0}} failed to install", ipa.lastPathComponent)
                        )
                    }
                    done(false)
                }
            }
        }
        do { try p.run() } catch {
            clearCancelFile()
            appendLog(tf("无法启动: {{0}}\n", "Could not launch: {{0}}\n", "\(error)")); busy = false; signingActive = false
            if notifyOnFinish {
                AuroraNotificationCenter.shared.notify(
                    title: t("安装失败", "Install failed"),
                    body: tf("❌ {{0}} 安装失败", "❌ {{0}} failed to install", ipa.lastPathComponent)
                )
            }
            done(false)
        }
    }

    private func sideloadOne(_ ipa: URL, notifyOnFinish: Bool, done: @escaping (Bool) -> Void) {
        clearCancelFile()
        success = false
        signingActive = true
        appendLog(tf("\n== 签名安装 {{0}} ==\n", "\n== Signing & installing {{0}} ==\n", ipa.lastPathComponent))
        let p = Process()
        p.executableURL = binaryURL
        var argsS = ["sideload", "-s", server, ipa.path, "-x", "reuse-main"]
        if !selectedDeviceUDID.isEmpty { argsS += ["-u", selectedDeviceUDID] }
        p.arguments = argsS
        p.currentDirectoryURL = workDir
        self.cancelFileURL = self.configureCancelFile(for: p)
        attach(p)
        sideloadProc = p
        busy = true
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.clearCancelFile()
                self.sideloadProc = nil
                self.busy = false
                self.signingActive = false
                if proc.terminationStatus == 0 {
                    self.success = true
                    self.appendLog(self.t("\n安装成功 ✅\n", "\nInstalled ✅\n"))
                    self.appendLog(self.t("\n提示：首次打开若提示「需要启用开发者模式」，\n请到 设置 → 隐私与安全性 → 开发者模式 打开并重启。\n", "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n"))
                    self.recordHistory(kind: "install", ipa: ipa, output: nil)
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("安装完成", "Install finished"),
                            body: self.tf("✅ {{0}} 已安装", "✅ {{0}} installed", ipa.lastPathComponent)
                        )
                    }
                    done(true)
                } else if self.cancelRequested {
                    self.success = false
                    self.signingCancelled = true
                    done(false)
                } else {
                    self.appendLog(self.tf("\n安装失败（退出码 {{0}}）。\n", "\nInstall failed (exit code {{0}}).\n", "\(proc.terminationStatus)"))
                    if notifyOnFinish {
                        AuroraNotificationCenter.shared.notify(
                            title: self.t("安装失败", "Install failed"),
                            body: self.tf("❌ {{0}} 安装失败", "❌ {{0}} failed to install", ipa.lastPathComponent)
                        )
                    }
                    done(false)
                }
            }
        }
        do { try p.run() } catch {
            clearCancelFile()
            appendLog(tf("无法启动: {{0}}\n", "Could not launch: {{0}}\n", "\(error)")); busy = false; signingActive = false
            if notifyOnFinish {
                AuroraNotificationCenter.shared.notify(
                    title: t("安装失败", "Install failed"),
                    body: tf("❌ {{0}} 安装失败", "❌ {{0}} failed to install", ipa.lastPathComponent)
                )
            }
            done(false)
        }
    }

    func batchSideload() {
        guard !busy, !waiting2FA else { return }
        guard loggedIn else {
            appendLog("\n" + t("先点「登录 Apple ID」.", "Click 'Sign in with Apple ID' first.") + "\n")
            openLogin()
            return
        }
        guard deviceConnected else {
            appendLog(t("\n先连接设备。\n", "\nConnect a device first.\n"))
            return
        }
        var queue = batchURLs
        guard !queue.isEmpty else { return }
        cancelRequested = false
        signingCancelled = false
        failedBatchURLs = []
        lastBatchWasInstall = true
        lastBatchWasInstallOnly = false
        appendLog("\n" + tf("== 批量安装：{{0}} 个 IPA ==", "== Batch install: {{0}} IPAs ==", String(queue.count)) + "\n")
        busy = true
        signingActive = true
        var allOK = true
        var successCount = 0
        var failedURLs: [URL] = []
        var inFlight: URL? = nil
        func next() {
            if self.cancelRequested {
                self.busy = false
                self.signingActive = false
                self.signingCancelled = true
                self.success = false
                self.cancelRequested = false
                var pending = failedURLs
                if let inflight = inFlight { pending.append(inflight) }
                pending.append(contentsOf: queue)
                self.failedBatchURLs = pending
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
                return
            }
            guard !queue.isEmpty else {
                self.busy = false
                self.signingActive = false
                self.success = allOK
                self.failedBatchURLs = failedURLs
                if allOK {
                    let msg = self.tf("批量安装完成：{{0}} 个成功", "Batch install finished: {{0}} succeeded", String(successCount))
                    self.appendLog("\n" + msg + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("✅ {{0}} 个成功", "✅ {{0}} succeeded", String(successCount))
                    )
                } else {
                    let msg = self.tf("批量安装结束：{{0}} 个成功，{{1}} 个失败", "Batch install finished: {{0}} succeeded, {{1}} failed", String(successCount), String(failedURLs.count))
                    self.appendLog("\n" + msg + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("{{0}} 个成功，{{1}} 个失败", "{{0}} succeeded, {{1}} failed", String(successCount), String(failedURLs.count))
                    )
                }
                return
            }
            let one = queue.removeFirst()
            inFlight = one
            self.busy = true
            self.signingActive = true
            self.sideloadOne(one, notifyOnFinish: false) { ok in
                inFlight = nil
                if ok {
                    successCount += 1
                } else {
                    allOK = false
                    failedURLs.append(one)
                    self.failedBatchURLs = failedURLs
                }
                next()
            }
        }
        next()
    }

    func batchInstallOnly() {
        guard !busy, !waiting2FA else { return }
        guard deviceUsable else {
            appendLog(t("\n先连接设备。\n", "\nConnect a device first.\n"))
            return
        }
        var queue = batchURLs
        guard !queue.isEmpty else { return }
        cancelRequested = false
        signingCancelled = false
        failedBatchURLs = []
        lastBatchWasInstall = false
        lastBatchWasInstallOnly = true
        appendLog("\n" + tf("== 批量仅安装：{{0}} 个 IPA ==", "== Batch install only: {{0}} IPAs ==", String(queue.count)) + "\n")
        busy = true
        signingActive = true
        var allOK = true
        var successCount = 0
        var failedURLs: [URL] = []
        var inFlight: URL? = nil
        func next() {
            if self.cancelRequested {
                self.busy = false
                self.signingActive = false
                self.signingCancelled = true
                self.success = false
                self.cancelRequested = false
                var pending = failedURLs
                if let inflight = inFlight { pending.append(inflight) }
                pending.append(contentsOf: queue)
                self.failedBatchURLs = pending
                self.appendLog("\n" + self.t("已取消", "Cancelled") + "\n")
                return
            }
            guard !queue.isEmpty else {
                self.busy = false
                self.signingActive = false
                self.success = allOK
                self.failedBatchURLs = failedURLs
                if allOK {
                    self.appendLog("\n" + self.t("批量仅安装完成 ✅", "Batch install only finished ✅") + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("✅ {{0}} 个成功", "✅ {{0}} succeeded", String(successCount))
                    )
                } else {
                    self.appendLog("\n" + self.t("批量仅安装结束，有失败项。", "Batch install only finished with errors.") + "\n")
                    AuroraNotificationCenter.shared.notify(
                        title: self.t("批量完成", "Batch finished"),
                        body: self.tf("{{0}} 个成功，{{1}} 个失败", "{{0}} succeeded, {{1}} failed", String(successCount), String(failedURLs.count))
                    )
                }
                return
            }
            let one = queue.removeFirst()
            inFlight = one
            self.busy = true
            self.signingActive = true
            self.installOnlyOne(one, notifyOnFinish: false) { ok in
                inFlight = nil
                if ok {
                    successCount += 1
                } else {
                    allOK = false
                    failedURLs.append(one)
                    self.failedBatchURLs = failedURLs
                }
                next()
            }
        }
        next()
    }

    private func extractIPASafely(_ ipa: URL, to destination: URL) -> Bool {
        let p = Process()
        p.executableURL = binaryURL
        p.arguments = ["extract", "-o", destination.path, ipa.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    func applyIPAPatch(displayName: String, bundleID: String, iconURL: URL?, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let src = ipaURL else {
            completion(.failure(AuroraPatchError(t("先选一个 .ipa 文件。", "Choose a .ipa file first."))))
            return
        }
        let nm = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bid.isEmpty && bid.range(of: "^[A-Za-z0-9]([A-Za-z0-9.-]+)$", options: .regularExpression) == nil {
            completion(.failure(AuroraPatchError(t("Bundle ID 格式不对（只能字母、数字、点和短横线）。", "Invalid Bundle ID (letters, digits, dots and hyphens only)."))))
            return
        }
        guard let entries = auroraIPAEntries(src) else {
            completion(.failure(AuroraPatchError(self.t("这个文件已损坏，或者不是有效的 IPA 文件。", "This file is damaged or not a valid IPA file."))))
            return
        }
        let work = fm.temporaryDirectory.appendingPathComponent("AuroraPatch-\(UUID().uuidString)", isDirectory: true)
        let out = fm.temporaryDirectory.appendingPathComponent("AuroraPatched-\(UUID().uuidString).ipa")
        DispatchQueue.global().async {
            do {
                guard let infoEntry = entries.first(where: {
                    $0.hasPrefix("Payload/") && $0.hasSuffix("/Info.plist") && $0.split(separator: "/").count == 3
                }) else {
                    throw AuroraPatchError(self.t("IPA 里没有找到 Info.plist，可能不是有效的 App。", "No Info.plist found inside the IPA — it may not be a valid app."))
                }
                guard let preflightPlist = auroraRunDataLimited("/usr/bin/unzip", ["-p", src.path, infoEntry], maxBytes: auroraMaxPlistBytes),
                      let _ = try? PropertyListSerialization.propertyList(from: preflightPlist, options: [], format: nil) as? [String: Any] else {
                    throw AuroraPatchError(self.t("读取 Info.plist 失败。", "Could not read Info.plist."))
                }
                try self.fm.createDirectory(at: work, withIntermediateDirectories: true)
                guard self.extractIPASafely(src, to: work) else {
                    throw AuroraPatchError(self.t("解压 IPA 失败。", "Could not unzip the IPA."))
                }
                let payload = work.appendingPathComponent("Payload")
                let contents = (try? self.fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
                guard let app = contents.first(where: { $0.pathExtension == "app" }) else {
                    throw AuroraPatchError(self.t("找不到 Payload 里的 .app。", "No .app found in Payload."))
                }
                let plistURL = app.appendingPathComponent("Info.plist")
                let plistAttrs = try self.fm.attributesOfItem(atPath: plistURL.path)
                guard let plistSize = (plistAttrs[.size] as? NSNumber)?.intValue,
                      plistSize > 0, plistSize <= auroraMaxPlistBytes else {
                    throw AuroraPatchError(self.t("读取 Info.plist 失败。", "Could not read Info.plist."))
                }
                let pdata = try Data(contentsOf: plistURL, options: .mappedIfSafe)
                guard var dict = try PropertyListSerialization.propertyList(from: pdata, options: [], format: nil) as? [String: Any] else {
                    throw AuroraPatchError(self.t("读取 Info.plist 失败。", "Could not read Info.plist."))
                }
                if !nm.isEmpty {
                    dict["CFBundleDisplayName"] = nm
                    dict["CFBundleName"] = nm
                }
                if !bid.isEmpty { dict["CFBundleIdentifier"] = bid }
                if let ic = iconURL {
                    guard auroraReplaceIcons(in: app, info: dict, iconURL: ic) else {
                        throw AuroraPatchError(self.t("这个 App 没有可替换的图标文件（可能使用了 Assets.car）。", "This app has no replaceable icon files (it may use Assets.car)."))
                    }
                }
                let newPlist = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
                try newPlist.write(to: plistURL)
                try? self.fm.removeItem(at: app.appendingPathComponent("_CodeSignature"))
                try? self.fm.removeItem(at: app.appendingPathComponent("embedded.mobileprovision"))
                try? self.fm.removeItem(at: out)
                guard auroraRunQuiet("/usr/bin/zip", ["-qry", out.path, "Payload"], cwd: work) else {
                    throw AuroraPatchError(self.t("重新打包 IPA 失败。", "Could not repack the IPA."))
                }
                try? self.fm.removeItem(at: work)
                DispatchQueue.main.async { completion(.success(out)) }
            } catch {
                try? self.fm.removeItem(at: work)
                try? self.fm.removeItem(at: out)
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func setIPA(_ u: URL) {
        batchURLs = []
        failedBatchURLs = []
        signingCancelled = false
        ipaURL = u
        ipaInfo = nil
        appendLog("\n" + t("导入：", "Import: ") + u.lastPathComponent + t(" 成功", " succeeded") + "\n")
        DispatchQueue.global().async {
            let info = auroraReadIPAInfo(u)
            DispatchQueue.main.async {
                if self.ipaURL == u { self.ipaInfo = info }
            }
        }
    }

    func setIPAs(_ urls: [URL]) {
        if urls.count == 1 { setIPA(urls[0]); return }
        guard !urls.isEmpty else { return }
        ipaURL = nil
        ipaInfo = nil
        batchURLs = urls
        failedBatchURLs = []
        signingCancelled = false
        appendLog("\n" + tf("已选择 {{0}} 个 IPA", "Selected {{0}} IPAs", String(urls.count)) + "\n")
    }

    func appendIPAs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var combined = batchURLs
        if combined.isEmpty, let cur = ipaURL { combined = [cur] }
        for u in urls {
            if !combined.contains(where: { $0.standardizedFileURL.path == u.standardizedFileURL.path }) {
                combined.append(u)
            }
        }
        if combined.count == 1 {
            setIPA(combined[0])
            return
        }
        if combined.count == batchURLs.count && ipaURL == nil { return }
        ipaURL = nil
        ipaInfo = nil
        batchURLs = combined
        failedBatchURLs = []
        signingCancelled = false
        appendLog("\n" + tf("已选择 {{0}} 个 IPA", "Selected {{0}} IPAs", String(combined.count)) + "\n")
    }

    func clearIPA() {
        ipaURL = nil
        ipaInfo = nil
        batchURLs = []
        failedBatchURLs = []
        signingCancelled = false
    }

    func removeBatchURL(_ u: URL) {
        guard !busy else { return }
        let before = batchURLs.count
        batchURLs.removeAll { $0.standardizedFileURL.path == u.standardizedFileURL.path }
        guard batchURLs.count < before else { return }
        failedBatchURLs = []
        signingCancelled = false
        if batchURLs.count == 1 {
            let last = batchURLs[0]
            batchURLs = []
            setIPA(last)
        } else if batchURLs.isEmpty {
            ipaURL = nil
            ipaInfo = nil
        } else {
            appendLog("\n" + tf("已选择 {{0}} 个 IPA", "Selected {{0}} IPAs", String(batchURLs.count)) + "\n")
        }
    }

    func validateIPA(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return t("找不到这个 IPA 文件。", "IPA file not found.")
        }
        guard let entries = auroraIPAEntries(url) else {
            return t("这个文件已损坏，或者不是有效的 IPA 文件。", "This file is damaged or not a valid IPA file.")
        }
        guard let entry = entries.first(where: { $0.hasPrefix("Payload/") && $0.hasSuffix("/Info.plist") && $0.split(separator: "/").count == 3 }) else {
            return t("IPA 里没有找到 Info.plist，可能不是有效的 App。", "No Info.plist found inside the IPA — it may not be a valid app.")
        }
        guard let plistData = auroraRunDataLimited("/usr/bin/unzip", ["-p", url.path, entry], maxBytes: auroraMaxPlistBytes),
              let obj = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let d = obj as? [String: Any], d["CFBundleIdentifier"] is String else {
            return t("无法读取这个 IPA 的 Info.plist，文件可能已损坏。", "Could not read the IPA's Info.plist — it may be damaged.")
        }
        return nil
    }

    func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(log, forType: .string)
    }

    func exportLog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "aurora-log.txt"
        if panel.runModal() == .OK, let u = panel.url {
            try? log.write(to: u, atomically: true, encoding: .utf8)
        }
    }

    func chooseOutputDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let u = panel.url {
            outputDir = u.path
            UserDefaults.standard.set(u.path, forKey: "outputDir")
        }
    }

    func chooseIPA() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = t("可多选：选多个时进入批量模式", "Multiple selection: batch mode")
        if panel.runModal() == .OK { setIPAs(panel.urls) }
    }

    func chooseMoreIPAs() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = t("选择要添加的 IPA（可多选）", "Choose IPA files to add (multiple selection)")
        if panel.runModal() == .OK, !panel.urls.isEmpty { appendIPAs(panel.urls) }
    }

    func simulate() {
        guard !busy else { return }
        busy = true
        success = false
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        func line(_ module: String, _ msg: String) -> String {
            return "\(f.string(from: Date()))  INFO \(module): \(msg)"
        }
        var lines = [t("== 模拟签名 ==", "== Simulated signing ==")]
        lines.append(line("isideload::anisette::remote_v3", "Loaded existing anisette state"))
        lines.append(line("isideload::dev::devices", "Registering development device"))
        lines.append(line("isideload::sideload::cert_identity", "Requesting new certificate"))
        lines.append(line("isideload::sideload::cert_identity", "Successfully obtained certificate"))
        lines.append(line("isideload::sideload::application", "Registered app IDs"))
        lines.append(line("isideload::dev::app_groups", "Adding application group"))
        lines.append(line("isideload::dev::v1::capabilities", "Enabling capabilities: [\"INCREASED_MEMORY_LIMIT\"]"))
        lines.append(line("isideload::sideloader", "App IDs configured"))
        lines.append(line("isideload::sideloader", "Acquired provisioning profile"))
        lines.append(line("isideload::sideloader", "App signed!"))
        lines.append(line("isideload::sideloader", "Transferring App..."))
        for pct in stride(from: 10, through: 100, by: 10) {
            lines.append(line("isideload::sideloader", "Installing: \(pct)%"))
        }
        lines.append("App installed successfully")
        for (i, l) in lines.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.25) {
                self.appendLog(l + "\n")
                if i == lines.count - 1 {
                    self.busy = false
                    self.success = true
                }
            }
        }
    }

    func simulateSignOnly() {
        guard !busy else { return }
        busy = true
        success = false
        ipaURL = URL(fileURLWithPath: "/Applications/Demo.ipa")
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        func line(_ module: String, _ msg: String) -> String {
            return "\(f.string(from: Date()))  INFO \(module): \(msg)"
        }
        var lines = [t("== 模拟仅签名 ==", "== Simulated sign only ==")]
        lines.append(line("isideload::anisette::remote_v3", "Loaded existing anisette state"))
        lines.append(line("isideload::sideload::cert_identity", "Requesting new certificate"))
        lines.append(line("isideload::sideload::cert_identity", "Successfully obtained certificate"))
        lines.append(line("isideload::sideload::application", "Registered app IDs"))
        lines.append(line("isideload::dev::app_groups", "Adding application group"))
        lines.append(line("isideload::dev::v1::capabilities", "Enabling capabilities: [\"INCREASED_MEMORY_LIMIT\"]"))
        lines.append(line("isideload::sideloader", "App IDs configured"))
        lines.append(line("isideload::sideloader", "Acquired provisioning profile"))
        lines.append(line("isideload::sideloader", "App signed!"))
        lines.append("Signed IPA: \(outputDir)/Demo-signed.ipa")
        lines.append("App signed successfully")
        for (i, l) in lines.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.25) {
                self.appendLog(l + "\n")
                if i == lines.count - 1 {
                    self.busy = false
                    self.success = true
                }
            }
        }
    }

    func selectDevice(_ id: String) {
        selectedDeviceUDID = id
        if let d = devices.first(where: { $0.id == id }) {
            deviceConnected = true
            deviceName = d.name
            deviceOSVersion = d.osVersion
        }
    }

    func clearSimulatedDevice() {
        simulatedDevice = false
        deviceConnected = false
        deviceUnsupported = false
        deviceName = ""
        deviceOSVersion = ""
        devices = []
        selectedDeviceUDID = ""
    }

    func simulateLogin() {
        guard !busy else { return }
        busy = true
        let lines = [
            t("== 模拟登录（测试）==", "== Simulated login (test) =="),
            "Logging in to Apple ID: ***",
            "Login step 1 completed",
            "Login step 2 completed",
            "Successfully logged in to Apple ID",
            "Successfully retrieved app token for com.apple.gs.xcode.auth",
            "Successfully logged in as Mac 岛",
            t("登录成功。", "Signed in."),
        ]
        for (i, l) in lines.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.3) {
                self.appendLog(l + "\n")
                if i == lines.count - 1 {
                    self.busy = false
                    self.loggedIn = true
                    self.loginState = .valid
                }
            }
        }
    }

    func simulateDevice() {
        let was = deviceConnected
        simulatedDevice = true
        let d = AuroraDevice(name: "iPad", udid: "SIMULATED", osVersion: "27.3.1", raw: "iPad (UDID: SIMULATED, iOS 27.3.1)")
        devices = [d]
        selectedDeviceUDID = d.id
        deviceName = "iPad"
        deviceOSVersion = "27.3.1"
        deviceConnected = true
        if !was { NSSound(named: NSSound.Name("Glass"))?.play() }
        appendLog(t("\n== 模拟插入设备（测试）==\niPad (UDID: SIMULATED)\n", "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n"))
    }

    func simulateMultipleDevices() {
        simulatedDevice = true
        let ds = [
            AuroraDevice(name: "iPad Air 5", udid: "SIMULATED-001", osVersion: "27.3.1", raw: "iPad Air 5"),
            AuroraDevice(name: "iPhone 16 Pro", udid: "SIMULATED-002", osVersion: "27.3.1", raw: "iPhone 16 Pro"),
            AuroraDevice(name: "iPad mini 4", udid: "SIMULATED-003", osVersion: "15.8", raw: "iPad mini 4")
        ]
        devices = ds
        selectedDeviceUDID = ds[0].id
        deviceName = ds[0].name
        deviceOSVersion = ds[0].osVersion
        deviceConnected = true
        deviceUnsupported = false
        NSSound(named: NSSound.Name("Glass"))?.play()
        appendLog(t("\n== 模拟多设备连接（3 台）==\n", "\n== Simulated multiple devices (3) ==\n"))
    }

    func simulateBatchSignOnly() {
        guard !busy else { return }
        let urls = ["Demo-1.ipa", "Demo-2.ipa", "Demo-3.ipa"].map { URL(fileURLWithPath: "/Applications/" + $0) }
        ipaURL = nil
        ipaInfo = nil
        batchURLs = urls
        success = false
        busy = true
        appendLog("\n" + tf("== 模拟批量仅签名：{{0}} 个 IPA ==", "== Simulated batch sign-only: {{0}} IPAs ==", String(urls.count)) + "\n")
        for (i, u) in urls.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i + 1) * 0.7) {
                self.appendLog(self.tf("== 仅签名 {{0}} ==", "== Sign only {{0}} ==", u.lastPathComponent) + "\n")
                self.appendLog("App signed successfully\n")
                self.appendLog(self.t("仅签名完成 ✅", "Sign only finished ✅") + "\n")
                if i == urls.count - 1 {
                    self.busy = false
                    self.success = true
                    self.appendLog("\n" + self.t("批量仅签名完成 ✅", "Batch sign-only finished ✅") + "\n")
                }
            }
        }
    }

    func testRevealSignedIPAInFinder() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AuroraFinderTest", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Demo-1-signed.ipa")
        try? Data("Aurora signed IPA Finder test file".utf8).write(to: url)
        appendLog("\n" + t("测试：已在 Finder 中定位 Demo-1-signed.ipa", "Test: revealed Demo-1-signed.ipa in Finder") + "\n")
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func simulateImportIPA() {
        ipaURL = URL(fileURLWithPath: "/Applications/Demo.ipa")
        appendLog("\n" + t("模拟导入：Demo.ipa (1.2 GB) 成功", "Simulated import: Demo.ipa (1.2 GB) succeeded") + "\n")
    }

    // MARK: - Auto update (launch check, 3-button prompt)

    @Published var updateAvailable = false
    @Published var updateVersion = ""
    @Published var updateReleaseURL: URL? = nil
    @Published var updateZipURL: URL? = nil
    @Published var updateSigURL: URL? = nil
    @Published var updateDownloading = false
    @Published var updateProgress: Double = 0
    @Published var updateError = ""
    @Published var showUpdateError = false
    private var didCheckLaunchUpdate = false
    @Published var supporters: [String] = auroraSupporters

    struct UpdateInfo {
        let version: String
        let zipURL: URL?
        let sigURL: URL?
        let releaseURL: URL?
    }

    static func parseUpdateInfo(_ json: [String: Any]) -> UpdateInfo? {
        guard let tag = json["tag_name"] as? String else { return nil }
        let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        var zip: URL? = nil
        var zipName = ""
        var sig: URL? = nil
        if let assets = json["assets"] as? [[String: Any]] {
            for a in assets {
                if let name = a["name"] as? String, name.lowercased().hasSuffix(".zip"),
                   let us = a["browser_download_url"] as? String, let u = URL(string: us) {
                    zip = u
                    zipName = name
                    break
                }
            }
            let sigs = assets.compactMap { a -> (String, URL)? in
                guard let name = a["name"] as? String,
                      name.lowercased().hasSuffix(".sig"),
                      let us = a["browser_download_url"] as? String,
                      let u = URL(string: us) else { return nil }
                return (name, u)
            }
            sig = sigs.first(where: { $0.0 == zipName + ".sig" })?.1 ?? sigs.first?.1
        }
        let release = (json["html_url"] as? String).flatMap { URL(string: $0) }
        return UpdateInfo(version: latest, zipURL: zip, sigURL: sig, releaseURL: release)
    }

    func presentUpdate(_ info: UpdateInfo) {
        guard !updateDownloading else { return }
        updateVersion = info.version
        updateZipURL = info.zipURL
        updateSigURL = info.sigURL
        updateReleaseURL = info.releaseURL
        updateAvailable = true
    }

    func checkUpdateOnLaunch() {
        if didCheckLaunchUpdate { return }
        didCheckLaunchUpdate = true
        guard let url = URL(string: "https://api.github.com/repos/Mac-dao/Aurora/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Aurora-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            guard err == nil, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let info = Self.parseUpdateInfo(json) else { return }
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            guard Self.isVersion(info.version, newerThan: current) else { return }
            if UserDefaults.standard.string(forKey: "ignoredUpdateVersion") == info.version { return }
            DispatchQueue.main.async {
                self.presentUpdate(info)
            }
        }.resume()
    }

    private static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func simulateAddSupporters() {
        for i in 1...20 {
            supporters.append(tf("测试支持者 {{0}}", "Test supporter {{0}}", String(i)))
        }
    }

    func simulateUpdateAvailable() {
        updateVersion = "9.9.9"
        updateZipURL = nil
        updateSigURL = nil
        updateReleaseURL = URL(string: "https://github.com/Mac-dao/Aurora/releases")
        updateAvailable = true
    }

    func ignoreCurrentUpdate() {
        UserDefaults.standard.set(updateVersion, forKey: "ignoredUpdateVersion")
        updateAvailable = false
    }

    func installCurrentUpdate() {
        guard !updateDownloading else { return }
        updateAvailable = false
        guard let zipURL = updateZipURL else {
            if let rel = updateReleaseURL { NSWorkspace.shared.open(rel) }
            return
        }
        guard let sigURL = updateSigURL else {
            updateError = self.t("更新包缺少签名文件（.sig），已拒绝安装。", "The update has no signature file (.sig); installation was refused.")
            showUpdateError = true
            return
        }
        updateDownloading = true
        updateProgress = 0
        let maxZipBytes: Int64 = 512 * 1024 * 1024
        AuroraLimitedDownloader.start(url: zipURL, maxBytes: maxZipBytes, tempPrefix: "AuroraUpdateZip", progress: { [weak self] value in
            DispatchQueue.main.async { self?.updateProgress = value }
        }) { [weak self] zipTmp, status, error in
            guard let self = self else {
                if let zipTmp { try? FileManager.default.removeItem(at: zipTmp) }
                return
            }
            if let error = error {
                let ns = error as NSError
                DispatchQueue.main.async {
                    self.updateDownloading = false
                    if ns.domain == "AuroraUpdate" && ns.code == -2 {
                        self.updateError = self.t("更新包大小异常，已拒绝安装。", "The update archive has an invalid size; installation was refused.")
                    } else {
                        self.updateError = error.localizedDescription
                    }
                    self.showUpdateError = true
                }
                if let zipTmp { try? FileManager.default.removeItem(at: zipTmp) }
                return
            }
            guard status == 200, let zipTmp = zipTmp else {
                if let zipTmp { try? FileManager.default.removeItem(at: zipTmp) }
                DispatchQueue.main.async {
                    self.updateDownloading = false
                    self.updateError = self.tf("更新下载失败（HTTP {{0}}）。", "Update download failed (HTTP {{0}}).", String(status))
                    self.showUpdateError = true
                }
                return
            }
            let cleanupZip = { try? FileManager.default.removeItem(at: zipTmp) }
            DispatchQueue.main.async { self.updateProgress = 1 }
            AuroraLimitedDownloader.start(url: sigURL, maxBytes: 8 * 1024, tempPrefix: "AuroraUpdateSig") { [weak self] sigTmp, status2, error2 in
                guard let self = self else {
                    if let sigTmp { try? FileManager.default.removeItem(at: sigTmp) }
                    cleanupZip()
                    return
                }
                if let error2 = error2 {
                    DispatchQueue.main.async {
                        self.updateDownloading = false
                        self.updateError = error2.localizedDescription
                        self.showUpdateError = true
                    }
                    if let sigTmp { try? FileManager.default.removeItem(at: sigTmp) }
                    cleanupZip()
                    return
                }
                guard status2 == 200,
                      let sigTmp = sigTmp,
                      let sigData = try? Data(contentsOf: sigTmp),
                      !sigData.isEmpty, sigData.count <= 8 * 1024,
                      let sig = String(data: sigData, encoding: .utf8),
                      !sig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    if let sigTmp { try? FileManager.default.removeItem(at: sigTmp) }
                    cleanupZip()
                    DispatchQueue.main.async {
                        self.updateDownloading = false
                        self.updateError = self.tf("签名下载失败（HTTP {{0}}）。", "Signature download failed (HTTP {{0}}).", String(status2))
                        self.showUpdateError = true
                    }
                    return
                }
                try? FileManager.default.removeItem(at: sigTmp)
                DispatchQueue.global().async { self.verifyThenInstall(zip: zipTmp, sig: sig) }
            }
        }
    }

    private func verifyThenInstall(zip: URL, sig: String) {
        defer { try? FileManager.default.removeItem(at: zip) }
        do {
            guard let pubB64 = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                  let pubData = Data(base64Encoded: pubB64) else {
                throw NSError(domain: "AuroraUpdate", code: 4, userInfo: [NSLocalizedDescriptionKey: "missing public key"])
            }
            let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: pubData)
            let clean = sig.filter { !$0.isWhitespace }
            guard let sigData = Data(base64Encoded: clean), sigData.count == 64 else {
                throw NSError(domain: "AuroraUpdate", code: 5, userInfo: [NSLocalizedDescriptionKey: "bad signature format"])
            }
            let data = try Data(contentsOf: zip, options: .mappedIfSafe)
            guard publicKey.isValidSignature(sigData, for: data) else {
                throw NSError(domain: "AuroraUpdate", code: 6, userInfo: [NSLocalizedDescriptionKey: "更新签名验证失败，已拒绝安装。"])
            }
            self.installDownloadedUpdate(zip)
        } catch {
            DispatchQueue.main.async {
                self.updateDownloading = false
                self.updateError = error.localizedDescription
                self.showUpdateError = true
            }
        }
    }

    private func installDownloadedUpdate(_ tmp: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AuroraUpdate-\(UUID().uuidString)")
        var handedOff = false
        defer {
            // Once the replacement script starts, it owns cleanup of this
            // directory. Before that, every failure path must remove it here.
            if !handedOff { try? fm.removeItem(at: root) }
        }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let zip = root.appendingPathComponent("Aurora.zip")
            try fm.copyItem(at: tmp, to: zip)
            let out = root.appendingPathComponent("unzipped")
            guard self.extractIPASafely(zip, to: out) else {
                throw NSError(domain: "AuroraUpdate", code: 1, userInfo: [NSLocalizedDescriptionKey: "unzip failed"])
            }
            var newApp: URL? = nil
            if let en = fm.enumerator(at: out, includingPropertiesForKeys: [.isDirectoryKey]) {
                for case let u as URL in en {
                    if u.pathExtension.lowercased() == "app" { newApp = u; break }
                }
            }
            guard let newApp = newApp else { throw NSError(domain: "AuroraUpdate", code: 2, userInfo: [NSLocalizedDescriptionKey: "Aurora.app not found in zip"]) }
            let appPath = Bundle.main.bundleURL.path
            let parentPath = (appPath as NSString).deletingLastPathComponent
            guard fm.isWritableFile(atPath: appPath), fm.isWritableFile(atPath: parentPath) else {
                throw NSError(domain: "AuroraUpdate", code: 3, userInfo: [NSLocalizedDescriptionKey: "app folder is not writable"])
            }
            func shq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            let script = """
            #!/bin/bash
            set -u
            APP=\(shq(appPath))
            NEW=\(shq(newApp.path))
            OLD=\(shq(appPath + ".old"))
            ROOT=\(shq(root.path))
            PID=\(ProcessInfo.processInfo.processIdentifier)
            MARKER="$HOME/Library/Application Support/Aurora/update-health"
            COMMIT="$ROOT/committed"
            # Independent watchdog: if this update script is killed before the
            # new app is fully confirmed healthy, restore the old app bundle.
            (
              while kill -0 "$$" 2>/dev/null; do sleep 0.5; done
              if [ -f "$COMMIT" ]; then
                rm -rf "$OLD" "$ROOT"
                exit 0
              fi
              if [ -d "$OLD" ]; then
                pkill -f "$APP/Contents/MacOS/Aurora" 2>/dev/null || true
                sleep 0.3
                rm -rf "$APP"
                if mv "$OLD" "$APP" 2>/dev/null; then
                  open "$APP" >/dev/null 2>&1 || true
                fi
              fi
              rm -rf "$ROOT"
            ) >/dev/null 2>&1 &
            while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
            rm -rf "$OLD"
            if ! mv "$APP" "$OLD"; then
              open "$APP" >/dev/null 2>&1 || true
              rm -rf "$ROOT"
              exit 1
            fi
            if ! mv "$NEW" "$APP"; then
              mv "$OLD" "$APP" || true
              open "$APP" >/dev/null 2>&1 || true
              rm -rf "$ROOT"
              exit 1
            fi
            xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
            SHORT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true)
            BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || true)
            EXPECT="version=$SHORT build=$BUILD"
            rm -f "$MARKER"
            open "$APP" >/dev/null 2>&1 || true
            HEALTHY=0
            i=0
            while [ "$i" -lt 40 ]; do
              if [ -f "$MARKER" ] && /usr/bin/grep -qF "$EXPECT" "$MARKER" 2>/dev/null; then
                HEALTHY=1
                break
              fi
              sleep 0.5
              i=$((i+1))
            done
            if [ "$HEALTHY" -eq 1 ]; then
              : > "$COMMIT"
              rm -rf "$OLD"
              rm -rf "$ROOT"
              exit 0
            fi
            # The new version did not confirm a healthy launch: stop it and restore the old one.
            pkill -f "$APP/Contents/MacOS/Aurora" 2>/dev/null || true
            sleep 0.5
            rm -rf "$APP"
            if mv "$OLD" "$APP"; then
              open "$APP" >/dev/null 2>&1 || true
            fi
            rm -rf "$ROOT"
            exit 1
            """
            let scriptURL = root.appendingPathComponent("replace.sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            let s = Process()
            s.executableURL = URL(fileURLWithPath: "/bin/bash")
            s.arguments = [scriptURL.path]
            try s.run()
            handedOff = true
            DispatchQueue.main.async { NSApp.terminate(nil) }
        } catch {
            DispatchQueue.main.async {
                self.updateDownloading = false
                self.updateError = error.localizedDescription
                self.showUpdateError = true
            }
        }
    }
}

let auroraTranslations: [String: [String: String]] = [
    "ja": [
        "Aurora ready.\n": "Auroraの準備ができました。\n",
        "Connected": "接続済み",
        "This device is not supported": "このデバイスはサポートされていません",
        "No device detected": "デバイスが検出されませんでした",
        "Device connected: ": "接続されたデバイス： ",
        "Device disconnected.": "デバイスが切断されました。",
        "\nSigned in.\n": "\nサインインしました。\n",
        "Click 'Sign in with Apple ID' first.": "最初に「Apple IDでサインイン」をクリックしてください。",
        "Choose a .ipa file first.": "最初に.ipaファイルを選択してください。",
        "Sign only finished ✅": "署名のみが完了しました✅",
        "\nClick 'Sign in with Apple ID' first.\n": "\n最初に「Apple IDでサインイン」をクリックしてください。\n",
        "\nChoose a .ipa file first.\n": "\n最初に.ipaファイルを選択してください。\n",
        "\nInstalled ✅\n": "\nインストール済み✅\n",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "\nヒント：アプリが開発者モードを要求する場合は、次の手順に従ってください。\n設定 → プライバシーとセキュリティ → 開発者モード → オンにする → 再起動。\n",
        "Import: ": "インポート： ",
        " succeeded": " 成功しました",
        "== Simulated signing ==": "== シミュレートされた署名 ==",
        "== Simulated sign only ==": "== 署名のみをシミュレート ==",
        "== Simulated login (test) ==": "== シミュレートされたログイン（テスト） ==",
        "Signed in.": "サインインしました。",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "\n== シミュレートされたデバイスが接続されています（テスト） ==\niPad（UDID：シミュレート済み）\n",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "シミュレートされたインポート：Demo.ipa（1.2 GB）が成功しました",
        "The update has no signature file (.sig); installation was refused.": "アップデートに署名ファイル（.sig）がありません。インストールは拒否されました。",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "無料のApple ID開発署名（開発者モードが必要）· iPhone / iPadアプリ",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "iOS / iPadOS 15以降のiPhoneおよびiPadに対応 · Appleシリコン搭載Mac（macOS 14以降）のみ",
        "Device": "デバイス",
        "Signed in ✓": "サインイン済み ✓",
        "Not signed in": "サインインしていません",
        "Change…": "変更…",
        "Cancel": "キャンセル",
        "Drop your .ipa here": ".ipaをここにドロップしてください",
        "or click to choose a file": "またはクリックしてファイルを選択",
        "Sign in with Apple ID": "Apple IDでサインイン",
        "Sign & Install": "署名してインストール",
        "Sign only": "署名のみ",
        "✅ Done": "✅ 完了",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "無料のApple ID署名 · 有効期間7日間 · 有効期限が切れたら再署名、データはそのまま",
        "My device is actually supported — continue": "私のデバイスは実際にサポートされています — 続行する",
        "OK": "OK",
        "Update failed": "更新に失敗しました",
        "Apple ID (email or phone)": "Apple ID（メールアドレスまたは電話番号）",
        "Password": "パスワード",
        "Your password is sent only to Apple.": "パスワードはAppleにのみ送信されます。",
        "Advanced": "詳細設定",
        "Anisette server (usually no need to change)": "Anisetteサーバー（通常は変更する必要はありません）",
        "Enter the 6-digit code sent to your devices:": "お使いのデバイスに送信された6桁のコードを入力してください。",
        "6-digit code": "6桁のコード",
        "Submit code": "コードを送信",
        "Close": "閉じる",
        "Sign in": "サインイン",
        "Update check failed.": "アップデートの確認に失敗しました。",
        "Wrong password.": "パスワードが間違っています。",
        "Settings": "設定",
        "Language": "言語",
        "Sign-only save location": "署名のみの保存場所",
        "Check for updates": "アップデートを確認",
        "Developer": "開発者",
        "Feedback? Contact:": "フィードバックがありますか？お問い合わせ先：",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "私は学生です。嫌がらせはやめてください。建設的なフィードバックをお待ちしています🙏",
        "Open the author's GitHub profile": "作成者のGitHubプロフィールを開く",
        "❤️ Support the author": "❤️ 作者をサポートする",
        "Thank-you list": "お礼リスト",
        "Based on isideload by nab138 · MIT License": "nab138によるisideloadに基づいています · MITライセンス",
        "Enter developer password": "デベロッパーパスワードを入力してください",
        "Unlock": "ロック解除",
        "Download": "ダウンロード",
        "← Back": "← 戻る",
        "Simulate signing": "署名をシミュレート",
        "Simulate sign only": "署名のみをシミュレート",
        "Simulate login": "ログインをシミュレート",
        "Simulate device": "デバイスをシミュレート",
        "Simulate IPA import": "IPAインポートをシミュレート",
        "Simulate unsupported system": "サポートされていないシステムをシミュレート",
        "Simulate update available": "利用可能なアップデートをシミュレート",
        "Simulate unsupported device (iOS 8)": "サポートされていないデバイスをシミュレート（iOS 8）",
        "Simulate possibly unsupported device (iOS 14)": "サポートされていない可能性があるデバイスをシミュレート（iOS 14）",
        "Clear simulated device": "シミュレートされたデバイスをクリアする",
        "Test: add 20 to thank-you list": "テスト：お礼リストに20件追加",
        "Show the user guide again": "ユーザーガイドをもう一度表示",
        "Choose language again": "もう一度言語を選択する",
        "Turn off developer mode": "デベロッパーモードをオフにする",
        "Welcome to Aurora": "Auroraへようこそ",
        "① Connect your device": "1 デバイスを接続する",
        "② Sign in with Apple ID": "2 Apple IDでサインイン",
        "③ Pick an IPA → Sign & Install": "3 IPAを選択 → 署名してインストール",
        "④ First launch of a self-signed app": "4 自分で署名したアプリの初回起動",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "ご自身のApple IDで.ipaに署名し、iPhone/iPadにインストールします。\n\n3つのステップ：デバイスを接続 → サインイン → IPAをドロップ。",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "iPhone／iPadをUSBケーブルでMacに接続し、デバイス上で[信頼]をタップします。\n\n接続されると、デバイスカードにデバイス名が表示され、音が鳴ります🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "「Apple IDでサインイン」をクリックし、メールアドレスとパスワードを入力します。\n\nコードが他のAppleデバイス（iPhone/iPad）に表示されます。「許可」をタップし、6桁の数字を読み取ってダイアログに入力します。",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": ".ipaファイルをウィンドウの中央にドロップ（またはクリックして選択）します。\n\n「署名してインストール」をクリックし、アプリが正常にインストールされるのを待ちます。\n\n無料のApple ID署名は7日間有効です。有効期限が切れたら再署名してください。アプリを削除しないでください。\n\nインストールせずに署名済みファイルのみが必要ですか？[署名のみ]をクリックすると、xxx-signed.ipaが作成されます（デフォルトではドキュメントに保存されます）。",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "自分で署名したアプリを初めて開くと「開発者モードが必要です」と表示される場合があります。\n\n修正方法：設定 → プライバシーとセキュリティ → 開発者モード → オンにする → 再起動 → 再度確認。\n\n開発者モードが設定にない場合：\n1）USBケーブルでデバイスをMacに接続します。\n2）ターミナルを開き、以下を実行します。\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3）次に、設定 → プライバシーとセキュリティ → 開発者モードに戻ります。",
        "Getting started": "はじめに",
        "Skip": "スキップ",
        "Back": "戻る",
        "Next": "次へ",
        "Get started": "はじめる",
        "Sorry, this system is not supported": "申し訳ありませんが、このシステムはサポートされていません",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "macOS 14以降が必要です（Appleシリコン搭載Macのみ）",
        "My system is actually supported — continue": "私のシステムは実際にサポートされています — 続行する",
        "Back (test)": "戻る（テスト）",
        "In no particular order — thank you for every bit of support ❤️": "順不同 — すべてのサポートに感謝します❤️",
        "No names yet — thanks for stopping by 👀": "まだ名前はありません — お立ち寄りいただきありがとうございます 👀",
        "A new Aurora version is available. Update now?": "新しいAuroraバージョンが利用可能です。今すぐアップデートしますか？",
        "Update now": "今すぐアップデート",
        "Remind Me Later": "後で通知する",
        "Skip This Version": "このバージョンをスキップ",
    ],
    "ko": [
        "Aurora ready.\n": "Aurora 준비 완료.\n",
        "Connected": "연결됨",
        "This device is not supported": "이 기기는 지원되지 않습니다.",
        "No device detected": "장치를 감지하지 못했습니다.",
        "Device connected: ": "기기 연결됨: ",
        "Device disconnected.": "장치 연결이 해제되었습니다.",
        "\nSigned in.\n": "\n로그인했습니다.\n",
        "Click 'Sign in with Apple ID' first.": "먼저 'Apple ID로 로그인'을 클릭하세요.",
        "Choose a .ipa file first.": "먼저 .ipa 파일을 선택하세요.",
        "Sign only finished ✅": "서명만 완료됨 ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "\n먼저 'Apple ID로 로그인'을 클릭하세요.\n",
        "\nChoose a .ipa file first.\n": "\n먼저 .ipa 파일을 선택하세요.\n",
        "\nInstalled ✅\n": "\n설치됨 ✅\n",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "\n팁: 앱에서 개발자 모드를 요청하는 경우:\n설정 → 개인정보 보호 및 보안 → 개발자 모드 → 켜기 → 다시 시작.\n",
        "Import: ": "가져오기: ",
        " succeeded": " 성공",
        "== Simulated signing ==": "== 시뮬레이션 서명 ==",
        "== Simulated sign only ==": "== 시뮬레이션 서명만 ==",
        "== Simulated login (test) ==": "== 시뮬레이션 로그인(테스트) ==",
        "Signed in.": "로그인 완료.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "\n== 시뮬레이션된 장치 연결됨(테스트) ==\niPad(UDID: 시뮬레이션됨)\n",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "시뮬레이션된 가져오기: Demo.ipa(1.2GB) 성공",
        "The update has no signature file (.sig); installation was refused.": "업데이트에 서명 파일(.sig)이 없습니다. 설치가 거부되었습니다.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "무료 Apple ID 개발 서명(개발자 모드 필요) · iPhone/iPad 앱",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "iOS/iPadOS 15+의 iPhone 및 iPad 지원 · Apple Silicon Mac(macOS 14+)만 지원",
        "Device": "기기",
        "Signed in ✓": "로그인됨 ✓",
        "Not signed in": "로그인하지 않음",
        "Change…": "변경…",
        "Cancel": "취소",
        "Drop your .ipa here": "여기에 .ipa 파일을 놓으세요.",
        "or click to choose a file": "또는 클릭하여 파일 선택",
        "Sign in with Apple ID": "Apple ID로 로그인",
        "Sign & Install": "서명 및 설치",
        "Sign only": "서명만",
        "✅ Done": "✅ 완료",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "무료 Apple ID 서명 · 7일 동안 유효 · 만료 시 다시 서명, 데이터는 유지됨",
        "My device is actually supported — continue": "내 기기가 실제로 지원됩니다. 계속합니다.",
        "OK": "확인",
        "Update failed": "업데이트 실패",
        "Apple ID (email or phone)": "Apple ID(이메일 또는 전화번호)",
        "Password": "비밀번호",
        "Your password is sent only to Apple.": "비밀번호는 Apple에만 전송됩니다.",
        "Advanced": "고급",
        "Anisette server (usually no need to change)": "Anisette 서버(일반적으로 변경할 필요 없음)",
        "Enter the 6-digit code sent to your devices:": "기기로 전송된 6자리 코드를 입력하세요.",
        "6-digit code": "6자리 코드",
        "Submit code": "코드 제출",
        "Close": "닫기",
        "Sign in": "로그인",
        "Update check failed.": "업데이트 확인에 실패했습니다.",
        "Wrong password.": "잘못된 비밀번호입니다.",
        "Settings": "설정",
        "Language": "언어",
        "Sign-only save location": "서명 전용 저장 위치",
        "Check for updates": "업데이트 확인",
        "Developer": "개발자",
        "Feedback? Contact:": "피드백이 있으신가요? 연락처:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "저는 학생입니다. 괴롭히지 말아 주세요. 우호적인 피드백을 환영합니다 🙏",
        "Open the author's GitHub profile": "작성자의 GitHub 프로필 열기",
        "❤️ Support the author": "❤️ 작성자 지원하기",
        "Thank-you list": "감사 목록",
        "Based on isideload by nab138 · MIT License": "nab138의 isideload 기반 · MIT 라이선스",
        "Enter developer password": "개발자 비밀번호 입력",
        "Unlock": "잠금 해제",
        "Download": "다운로드",
        "← Back": "← 뒤로",
        "Simulate signing": "서명 시뮬레이션",
        "Simulate sign only": "서명만 시뮬레이션",
        "Simulate login": "로그인 시뮬레이션",
        "Simulate device": "장치 시뮬레이션",
        "Simulate IPA import": "IPA 가져오기 시뮬레이션",
        "Simulate unsupported system": "지원되지 않는 시스템 시뮬레이션",
        "Simulate update available": "사용 가능한 업데이트 시뮬레이션",
        "Simulate unsupported device (iOS 8)": "지원되지 않는 기기 시뮬레이션(iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "지원되지 않을 수 있는 기기 시뮬레이션(iOS 14)",
        "Clear simulated device": "시뮬레이션된 장치 지우기",
        "Test: add 20 to thank-you list": "테스트: 감사 목록에 20명 추가",
        "Show the user guide again": "사용 설명서 다시 표시",
        "Choose language again": "언어를 다시 선택하세요.",
        "Turn off developer mode": "개발자 모드 끄기",
        "Welcome to Aurora": "Aurora에 오신 것을 환영합니다",
        "① Connect your device": "1 기기 연결",
        "② Sign in with Apple ID": "2 Apple ID로 로그인",
        "③ Pick an IPA → Sign & Install": "3 IPA 선택 → 서명 및 설치",
        "④ First launch of a self-signed app": "4 직접 서명한 앱의 첫 실행",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "자신의 Apple ID로 .ipa에 서명하고 iPhone/iPad에 설치하세요.\n\n세 단계: 기기 연결 → 로그인 → IPA 드롭.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "USB 케이블로 iPhone/iPad를 Mac에 연결한 다음, 기기에서 '신뢰'를 누릅니다.\n\n연결되면 기기 카드에 기기 이름이 표시되고 소리가 재생됩니다. 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "'Apple ID로 로그인'을 클릭하고 이메일과 비밀번호를 입력하세요.\n\n코드가 다른 Apple 기기(iPhone/iPad)에 표시됩니다. '허용'을 누르고 6자리 숫자를 읽은 후 대화 상자에 입력하세요.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": ".ipa 파일을 창 중앙에 놓거나(또는 클릭하여 선택)하세요.\n\n'서명 및 설치'를 클릭하고 앱이 성공적으로 설치될 때까지 기다리세요.\n\n무료 Apple ID 서명은 7일 동안 유효합니다. 만료되면 다시 서명하세요. 앱을 삭제하지 마세요.\n\n설치하지 않고 서명된 파일만 원하시나요? '서명만'을 클릭하면 xxx-signed.ipa 파일이 생성됩니다(기본적으로 '문서'에 저장됨).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "직접 서명한 앱을 처음 열면 '개발자 모드 필요'가 표시될 수 있습니다.\n\n해결 방법: 설정 → 개인정보 보호 및 보안 → 개발자 모드 → 켜기 → 다시 시작 → 다시 확인.\n\n개발자 모드가 설정에 없는 경우:\n1) USB 케이블로 기기를 Mac에 연결합니다.\n2) 터미널을 열고 다음을 실행합니다.\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) 그런 다음 설정 → 개인정보 보호 및 보안 → 개발자 모드로 돌아갑니다.",
        "Getting started": "시작하기",
        "Skip": "건너뛰기",
        "Back": "뒤로",
        "Next": "다음",
        "Get started": "시작하기",
        "Sorry, this system is not supported": "죄송합니다. 이 시스템은 지원되지 않습니다.",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "macOS 14 이상 필요(Apple Silicon Mac만 해당)",
        "My system is actually supported — continue": "제 시스템은 실제로 지원됩니다 — 계속하기",
        "Back (test)": "뒤로(테스트)",
        "In no particular order — thank you for every bit of support ❤️": "순서와 상관없이 모든 지원에 감사드립니다 ❤️",
        "No names yet — thanks for stopping by 👀": "아직 이름이 없습니다. 방문해 주셔서 감사합니다 👀",
        "A new Aurora version is available. Update now?": "새로운 Aurora 버전이 출시되었습니다. 지금 업데이트하시겠어요?",
        "Update now": "지금 업데이트",
        "Remind Me Later": "나중에 다시 알림",
        "Skip This Version": "이 버전 건너뛰기",
    ],
    "es": [
        "Aurora ready.\n": "Aurora lista.\n",
        "Connected": "Conectado",
        "This device is not supported": "Este dispositivo no es compatible",
        "No device detected": "No se ha detectado ningún dispositivo",
        "Device connected: ": "Dispositivo conectado: ",
        "Device disconnected.": "Dispositivo desconectado.",
        "\nSigned in.\n": "\nSesión iniciada.\n",
        "Click 'Sign in with Apple ID' first.": "Primero, haga clic en «Iniciar sesión con el ID de Apple».",
        "Choose a .ipa file first.": "Primero, elija un archivo .ipa.",
        "Sign only finished ✅": "Solo firmar: completado ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "\nHaga clic primero en «Iniciar sesión con el ID de Apple».\n",
        "\nChoose a .ipa file first.\n": "\nPrimero, elija un archivo .ipa.\n",
        "\nInstalled ✅\n": "\nInstalado ✅\n",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "\nConsejo: Si la aplicación solicita el modo desarrollador:\nAjustes → Privacidad y seguridad → Modo desarrollador → Activar → Reiniciar.\n",
        "Import: ": "Importación: ",
        " succeeded": " correcta",
        "== Simulated signing ==": "== Firma simulada ==",
        "== Simulated sign only ==": "== Solo firma simulada ==",
        "== Simulated login (test) ==": "== Inicio de sesión simulado (prueba) ==",
        "Signed in.": "Sesión iniciada.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "\n== Dispositivo simulado conectado (prueba) ==\niPad (UDID: SIMULADO)\n",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Importación simulada: Demo.ipa (1,2 GB) correcta",
        "The update has no signature file (.sig); installation was refused.": "La actualización no tiene archivo de firma (.sig); se ha rechazado la instalación.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Firma de desarrollo gratuita con ID de Apple (se requiere el modo desarrollador) · Aplicaciones para iPhone/iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Compatible con iPhone y iPad con iOS/iPadOS 15 o versiones posteriores · Solo Mac con chip Apple (macOS 14 o versiones posteriores)",
        "Device": "Dispositivo",
        "Signed in ✓": "Sesión iniciada ✓",
        "Not signed in": "No has iniciado sesión",
        "Change…": "Cambiar…",
        "Cancel": "Cancelar",
        "Drop your .ipa here": "Suelte su archivo .ipa aquí",
        "or click to choose a file": "o haga clic para elegir un archivo",
        "Sign in with Apple ID": "Iniciar sesión con el ID de Apple",
        "Sign & Install": "Firmar e instalar",
        "Sign only": "Solo firmar",
        "✅ Done": "✅ Listo",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Firma gratuita con el ID de Apple · válida durante 7 días · vuelve a firmar cuando caduque, los datos se conservan",
        "My device is actually supported — continue": "Mi dispositivo es compatible. Continuar",
        "OK": "Aceptar",
        "Update failed": "Error en la actualización",
        "Apple ID (email or phone)": "ID de Apple (correo electrónico o teléfono)",
        "Password": "Contraseña",
        "Your password is sent only to Apple.": "Tu contraseña solo se envía a Apple.",
        "Advanced": "Avanzado",
        "Anisette server (usually no need to change)": "Servidor Anisette (normalmente no es necesario cambiarlo)",
        "Enter the 6-digit code sent to your devices:": "Introduzca el código de 6 dígitos enviado a sus dispositivos:",
        "6-digit code": "Código de 6 dígitos",
        "Submit code": "Enviar código",
        "Close": "Cerrar",
        "Sign in": "Iniciar sesión",
        "Update check failed.": "Error en la comprobación de actualizaciones",
        "Wrong password.": "Contraseña incorrecta.",
        "Settings": "Ajustes",
        "Language": "Idioma",
        "Sign-only save location": "Ubicación de guardado solo para firmas",
        "Check for updates": "Buscar actualizaciones",
        "Developer": "Desarrollador",
        "Feedback? Contact:": "¿Algún comentario? Contacto:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Soy estudiante. Por favor, no me acoses. Agradecemos los comentarios amables 🙏",
        "Open the author's GitHub profile": "Abrir el perfil de GitHub del autor",
        "❤️ Support the author": "❤️ Apoya al autor",
        "Thank-you list": "Lista de agradecimientos",
        "Based on isideload by nab138 · MIT License": "Basado en isideload de nab138 · Licencia MIT",
        "Enter developer password": "Introducir la contraseña de desarrollador",
        "Unlock": "Desbloquear",
        "Download": "Descargar",
        "← Back": "← Volver",
        "Simulate signing": "Simular la firma",
        "Simulate sign only": "Simular solo la firma",
        "Simulate login": "Simular inicio de sesión",
        "Simulate device": "Simular dispositivo",
        "Simulate IPA import": "Simular importación de IPA",
        "Simulate unsupported system": "Simular un sistema no compatible",
        "Simulate update available": "Simular actualización disponible",
        "Simulate unsupported device (iOS 8)": "Simular un dispositivo no compatible (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Simular un dispositivo posiblemente no compatible (iOS 14)",
        "Clear simulated device": "Borrar dispositivo simulado",
        "Test: add 20 to thank-you list": "Prueba: añadir 20 a la lista de agradecimientos",
        "Show the user guide again": "Mostrar la guía del usuario de nuevo",
        "Choose language again": "Elegir el idioma de nuevo",
        "Turn off developer mode": "Desactivar el modo desarrollador",
        "Welcome to Aurora": "Le damos la bienvenida a Aurora",
        "① Connect your device": "1 Conecta tu dispositivo",
        "② Sign in with Apple ID": "2 Inicia sesión con tu ID de Apple",
        "③ Pick an IPA → Sign & Install": "3 Elige un IPA → Firma e instala",
        "④ First launch of a self-signed app": "4 Primer inicio de una app firmada por ti",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Firma un archivo .ipa con tu propio ID de Apple e instálalo en tu iPhone/iPad.\n\nTres pasos: conecta tu dispositivo → inicia sesión → suelta el IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Conecta tu iPhone/iPad al Mac con un cable USB y, a continuación, pulsa en «Confiar» en el dispositivo.\n\nCuando se conecte, la tarjeta del dispositivo mostrará el nombre de tu dispositivo y se reproducirá un sonido 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Haz clic en «Iniciar sesión con el ID de Apple» e introduce tu correo electrónico y tu contraseña.\n\nEl código aparecerá en tu otro dispositivo Apple (iPhone/iPad): pulsa en «Permitir», lee los 6 dígitos e introdúcelos en el cuadro de diálogo.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Arrastra el archivo .ipa al centro de la ventana (o haz clic para seleccionarlo).\n\nHaz clic en «Firmar e instalar» y espera a que la aplicación se instale correctamente.\n\nUna firma gratuita con ID de Apple dura 7 días. Vuelva a firmar cuando caduque; no elimine la aplicación.\n\n¿Solo quiere el archivo firmado, sin instalarlo? Haz clic en «Solo firmar» → se creará un archivo xxx-signed.ipa (guardado en «Documentos» de forma predeterminada).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "La primera vez que abras una app firmada por ti, puede aparecer «Se requiere el modo desarrollador».\n\nSolución: Ajustes → Privacidad y seguridad → Modo desarrollador → Actívalo → Reinicia → Confirma de nuevo.\n\nSi el modo desarrollador no aparece en Ajustes:\n1) Conecta el dispositivo al Mac con un cable USB\n2) Abre Terminal y ejecuta:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Luego, vuelve a Ajustes → Privacidad y seguridad → Modo desarrollador",
        "Getting started": "Primeros pasos",
        "Skip": "Omitir",
        "Back": "Atrás",
        "Next": "Siguiente",
        "Get started": "Empezar",
        "Sorry, this system is not supported": "Lo sentimos, este sistema no es compatible",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Requiere macOS 14 o una versión posterior (solo Mac con Apple Silicon)",
        "My system is actually supported — continue": "En realidad, mi sistema es compatible — continuar",
        "Back (test)": "Volver (prueba)",
        "In no particular order — thank you for every bit of support ❤️": "Sin ningún orden en particular: gracias por todo vuestro apoyo ❤️",
        "No names yet — thanks for stopping by 👀": "Todavía no hay nombres. Gracias por pasarte 👀",
        "A new Aurora version is available. Update now?": "Hay una nueva versión de Aurora disponible. ¿Desea actualizar ahora?",
        "Update now": "Actualizar ahora",
        "Remind Me Later": "Recordármelo más tarde",
        "Skip This Version": "Omitir esta versión",
    ],
    "fr": [
        "Aurora ready.\n": "Aurore prête.",
        "Connected": "Connecté",
        "This device is not supported": "Cet appareil n'est pas pris en charge",
        "No device detected": "Aucun appareil détecté",
        "Device connected: ": "Appareil connecté : ",
        "Device disconnected.": "Appareil déconnecté.",
        "\nSigned in.\n": "Connecté.",
        "Click 'Sign in with Apple ID' first.": "Cliquez d'abord sur « Se connecter avec un identifiant Apple ».",
        "Choose a .ipa file first.": "Choisissez d'abord un fichier .ipa.",
        "Sign only finished ✅": "Panneau seulement terminé ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Cliquez d'abord sur « Se connecter avec un identifiant Apple ».",
        "\nChoose a .ipa file first.\n": "Choisissez d'abord un fichier .ipa.",
        "\nInstalled ✅\n": "Installé ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Astuce : si l'application demande le mode développeur :\nParamètres → Confidentialité et sécurité → Mode développeur → allumer → redémarrer.",
        "Import: ": "Importer : ",
        " succeeded": " réussi",
        "== Simulated signing ==": "== Signature simulée ==",
        "== Simulated sign only ==": "== Signe simulé uniquement ==",
        "== Simulated login (test) ==": "== Connexion simulée (test) ==",
        "Signed in.": "Connecté.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Appareil simulé branché (test) ==\niPad (UDID : SIMULÉ)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Import simulé : Demo.ipa (1,2 Go) a réussi",
        "The update has no signature file (.sig); installation was refused.": "La mise à jour n'a pas de fichier de signature (.sig) ; l'installation a été refusée.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Signature de développement d'identifiant Apple gratuite (mode développeur requis) · Applications iPhone / iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Prend en charge iPhone et iPad sur iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) uniquement",
        "Device": "Appareil",
        "Signed in ✓": "Connecté ✓",
        "Not signed in": "Non connecté",
        "Change…": "Changer…",
        "Cancel": "Annuler",
        "Drop your .ipa here": "Déposez votre .ipa ici",
        "or click to choose a file": "ou cliquez pour choisir un fichier",
        "Sign in with Apple ID": "Connectez-vous avec l'identifiant Apple",
        "Sign & Install": "Signer et installer",
        "Sign only": "Signer seulement",
        "✅ Done": "✅ Terminé",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Signature gratuite de l'identifiant Apple · valable 7 jours · re-signez une fois expiré, les données restent",
        "My device is actually supported — continue": "Mon appareil est réellement pris en charge – continuer",
        "OK": "D'accord",
        "Update failed": "La mise à jour a échoué",
        "Apple ID (email or phone)": "Identifiant Apple (e-mail ou téléphone)",
        "Password": "Mot de passe",
        "Your password is sent only to Apple.": "Votre mot de passe est envoyé uniquement à Apple.",
        "Advanced": "Avancé",
        "Anisette server (usually no need to change)": "Serveur Anisette (généralement pas besoin de changer)",
        "Enter the 6-digit code sent to your devices:": "Saisissez le code à 6 chiffres envoyé à vos appareils :",
        "6-digit code": "Code à 6 chiffres",
        "Submit code": "Soumettre le code",
        "Close": "Fermer",
        "Sign in": "Connectez-vous",
        "Update check failed.": "La vérification de la mise à jour a échoué.",
        "Wrong password.": "Mauvais mot de passe.",
        "Settings": "Paramètres",
        "Language": "Langue",
        "Sign-only save location": "Emplacement d'enregistrement pour la signature uniquement",
        "Check for updates": "Vérifier les mises à jour",
        "Developer": "Développeur",
        "Feedback? Contact:": "Des commentaires ? Contacter :",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Je suis étudiant, s'il vous plaît, ne me harcèlez pas. Les commentaires amicaux sont les bienvenus 🙏",
        "Open the author's GitHub profile": "Ouvrez le profil GitHub de l'auteur",
        "❤️ Support the author": "❤️ Soutenez l'auteur",
        "Thank-you list": "liste de remerciement",
        "Based on isideload by nab138 · MIT License": "Basé sur isideload par nab138 · Licence MIT",
        "Enter developer password": "Entrez le mot de passe du développeur",
        "Unlock": "Déverrouiller",
        "Download": "Télécharger",
        "← Back": "← Retour",
        "Simulate signing": "Simuler la signature",
        "Simulate sign only": "Simuler le signe uniquement",
        "Simulate login": "Simuler la connexion",
        "Simulate device": "Simuler un appareil",
        "Simulate IPA import": "Simuler l'importation IPA",
        "Simulate unsupported system": "Simuler un système non pris en charge",
        "Simulate update available": "Mise à jour de simulation disponible",
        "Simulate unsupported device (iOS 8)": "Simuler un appareil non pris en charge (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Simuler un appareil peut-être non pris en charge (iOS 14)",
        "Clear simulated device": "Effacer l'appareil simulé",
        "Test: add 20 to thank-you list": "Test : ajoutez 20 à la liste de remerciements",
        "Show the user guide again": "Afficher à nouveau le guide de l'utilisateur",
        "Choose language again": "Choisir à nouveau la langue",
        "Turn off developer mode": "Désactiver le mode développeur",
        "Welcome to Aurora": "Bienvenue à Aurora",
        "① Connect your device": "① Connectez votre appareil",
        "② Sign in with Apple ID": "② Connectez-vous avec l'identifiant Apple",
        "③ Pick an IPA → Sign & Install": "③ Choisissez une IPA → Signez et installez",
        "④ First launch of a self-signed app": "④ Premier lancement d’une app signée par vous",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Signez un .ipa avec votre propre identifiant Apple et installez-le sur votre iPhone/iPad.\n\nTrois étapes : connectez votre appareil → connectez-vous → déposez l'IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Connectez votre iPhone/iPad au Mac avec un câble USB, puis appuyez sur Confiance sur l'appareil.\n\nLorsqu'il se connecte, la carte Appareil affiche le nom de votre appareil et un son est émis 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Cliquez sur Connectez-vous avec l'identifiant Apple et entrez votre e-mail et votre mot de passe.\n\nLe code apparaît sur votre autre appareil Apple (iPhone / iPad) : appuyez sur Autoriser, lisez les 6 chiffres, saisissez-les dans la boîte de dialogue.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Déposez le fichier .ipa au milieu de la fenêtre (ou cliquez pour choisir).\n\nCliquez sur Signer et installer et attendez que l'application soit installée avec succès.\n\nUne signature Apple ID gratuite dure 7 jours. Signez à nouveau à son expiration ; ne supprimez pas l'application.\n\nVous voulez uniquement le fichier signé, sans l'installer ? Cliquez sur Signer uniquement → crée un fichier xxx-signed.ipa (enregistré dans Documents par défaut).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "Le lancement initial d’une app signée par vous-même peut afficher « Mode développeur requis ».\n\nCorrectif : Paramètres → Confidentialité et sécurité → Mode développeur → allumez-le → redémarrez → confirmez à nouveau.\n\nSi le mode développeur n'est pas dans les paramètres :\n1) Connectez l'appareil au Mac avec un câble USB\n2) Ouvrez le Terminal et exécutez :\npython3 -m pip installer pymobiledevice3\npython3 -m pymobiledevice3 amfi révéler-mode développeur\n3) Revenez ensuite à Paramètres → Confidentialité et sécurité → Mode développeur",
        "Getting started": "Commencer",
        "Skip": "Sauter",
        "Back": "Retour",
        "Next": "Suivant",
        "Get started": "Commencez",
        "Sorry, this system is not supported": "Désolé, ce système n'est pas pris en charge",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Nécessite macOS 14 ou version ultérieure (Apple Silicon Mac uniquement)",
        "My system is actually supported — continue": "Mon système est réellement pris en charge — continuer",
        "Back (test)": "Retour (test)",
        "In no particular order — thank you for every bit of support ❤️": "Sans ordre particulier — merci pour chaque soutien ❤️",
        "No names yet — thanks for stopping by 👀": "Pas encore de noms — merci d'être passé 👀",
        "A new Aurora version is available. Update now?": "Une nouvelle version d'Aurora est disponible. Mettre à jour maintenant ?",
        "Update now": "Mettre à jour maintenant",
        "Remind Me Later": "Rappelez-moi plus tard",
        "Skip This Version": "Passer cette version",
    ],
    "de": [
        "Aurora ready.\n": "Aurora bereit.",
        "Connected": "Verbunden",
        "This device is not supported": "Dieses Gerät wird nicht unterstützt",
        "No device detected": "Kein Gerät erkannt",
        "Device connected: ": "Gerät angeschlossen: ",
        "Device disconnected.": "Gerät getrennt.",
        "\nSigned in.\n": "Angemeldet.",
        "Click 'Sign in with Apple ID' first.": "Klicken Sie zunächst auf „Mit Apple ID anmelden“.",
        "Choose a .ipa file first.": "Wählen Sie zunächst eine IPA-Datei aus.",
        "Sign only finished ✅": "Schild erst fertig ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Klicken Sie zunächst auf „Mit Apple ID anmelden“.",
        "\nChoose a .ipa file first.\n": "Wählen Sie zunächst eine IPA-Datei aus.",
        "\nInstalled ✅\n": "Installiert ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Tipp: Wenn die App nach dem Entwicklermodus fragt:\nEinstellungen → Datenschutz und Sicherheit → Entwicklermodus → Einschalten → Neustart.",
        "Import: ": "Importieren: ",
        " succeeded": " gelungen",
        "== Simulated signing ==": "== Simuliertes Signieren ==",
        "== Simulated sign only ==": "== Nur simuliertes Zeichen ==",
        "== Simulated login (test) ==": "== Simulierter Login (Test) ==",
        "Signed in.": "Angemeldet.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Simuliertes Gerät angeschlossen (Test) ==\niPad (UDID: SIMULIERT)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Simulierter Import: Demo.ipa (1,2 GB) erfolgreich",
        "The update has no signature file (.sig); installation was refused.": "Das Update hat keine Signaturdatei (.sig); Die Installation wurde abgelehnt.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Kostenlose Signierung der Apple-ID-Entwicklung (Entwicklermodus erforderlich) · iPhone-/iPad-Apps",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Unterstützt iPhone und iPad nur auf iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+).",
        "Device": "Gerät",
        "Signed in ✓": "Angemeldet in ✓",
        "Not signed in": "Nicht angemeldet",
        "Change…": "Ändern…",
        "Cancel": "Abbrechen",
        "Drop your .ipa here": "Geben Sie Ihre .ipa hier ab",
        "or click to choose a file": "oder klicken Sie, um eine Datei auszuwählen",
        "Sign in with Apple ID": "Melden Sie sich mit der Apple-ID an",
        "Sign & Install": "Signieren und installieren",
        "Sign only": "Nur signieren",
        "✅ Done": "✅ Fertig",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Kostenlose Apple-ID-Signierung · 7 Tage gültig · Nach Ablauf erneut signieren, Daten bleiben erhalten",
        "My device is actually supported — continue": "Mein Gerät wird tatsächlich unterstützt – fortfahren",
        "OK": "Okay",
        "Update failed": "Update fehlgeschlagen",
        "Apple ID (email or phone)": "Apple-ID (E-Mail oder Telefon)",
        "Password": "Passwort",
        "Your password is sent only to Apple.": "Ihr Passwort wird nur an Apple gesendet.",
        "Advanced": "Fortschrittlich",
        "Anisette server (usually no need to change)": "Anis-Server (normalerweise kein Wechsel erforderlich)",
        "Enter the 6-digit code sent to your devices:": "Geben Sie den 6-stelligen Code ein, der an Ihre Geräte gesendet wurde:",
        "6-digit code": "6-stelliger Code",
        "Submit code": "Code senden",
        "Close": "Schließen",
        "Sign in": "Anmelden",
        "Update check failed.": "Die Aktualisierungsprüfung ist fehlgeschlagen.",
        "Wrong password.": "Falsches Passwort.",
        "Settings": "Einstellungen",
        "Language": "Sprache",
        "Sign-only save location": "Nur signierbarer Speicherort",
        "Check for updates": "Nach Updates suchen",
        "Developer": "Entwickler",
        "Feedback? Contact:": "Feedback? Kontakt:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Ich bin Student – bitte belästigen Sie mich nicht. Freundliches Feedback ist willkommen 🙏",
        "Open the author's GitHub profile": "Öffnen Sie das GitHub-Profil des Autors",
        "❤️ Support the author": "❤️ Unterstützen Sie den Autor",
        "Thank-you list": "Dankesliste",
        "Based on isideload by nab138 · MIT License": "Basierend auf isideload von nab138 · MIT-Lizenz",
        "Enter developer password": "Geben Sie das Entwicklerpasswort ein",
        "Unlock": "Entsperren",
        "Download": "Herunterladen",
        "← Back": "← Zurück",
        "Simulate signing": "Simulieren Sie das Signieren",
        "Simulate sign only": "Nur Schild simulieren",
        "Simulate login": "Anmeldung simulieren",
        "Simulate device": "Gerät simulieren",
        "Simulate IPA import": "IPA-Import simulieren",
        "Simulate unsupported system": "Simulieren Sie ein nicht unterstütztes System",
        "Simulate update available": "Simuliertes Update verfügbar",
        "Simulate unsupported device (iOS 8)": "Nicht unterstütztes Gerät simulieren (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Möglicherweise nicht unterstütztes Gerät simulieren (iOS 14)",
        "Clear simulated device": "Klares simuliertes Gerät",
        "Test: add 20 to thank-you list": "Test: 20 zur Dankesliste hinzufügen",
        "Show the user guide again": "Benutzerhandbuch erneut anzeigen",
        "Choose language again": "Wählen Sie erneut die Sprache",
        "Turn off developer mode": "Schalten Sie den Entwicklermodus aus",
        "Welcome to Aurora": "Willkommen bei Aurora",
        "① Connect your device": "① Schließen Sie Ihr Gerät an",
        "② Sign in with Apple ID": "② Melden Sie sich mit der Apple-ID an",
        "③ Pick an IPA → Sign & Install": "③ Wählen Sie ein IPA aus → Signieren und installieren",
        "④ First launch of a self-signed app": "④ Erster Start einer selbst signierten App",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Signieren Sie ein .ipa mit Ihrer eigenen Apple-ID und installieren Sie es auf Ihrem iPhone/iPad.\n\nDrei Schritte: Gerät anschließen → Anmelden → IPA löschen.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Verbinden Sie Ihr iPhone/iPad über ein USB-Kabel mit dem Mac und tippen Sie dann auf dem Gerät auf „Vertrauen“.\n\nWenn eine Verbindung hergestellt wird, zeigt die Gerätekarte den Namen Ihres Geräts an und es ertönt ein Ton 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Klicken Sie auf „Mit Apple ID anmelden“ und geben Sie Ihre E-Mail-Adresse und Ihr Passwort ein.\n\nDer Code wird auf Ihrem anderen Apple-Gerät (iPhone/iPad) angezeigt: Tippen Sie auf „Zulassen“, lesen Sie die 6 Ziffern und geben Sie sie in das Dialogfeld ein.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Legen Sie die IPA-Datei in der Mitte des Fensters ab (oder klicken Sie, um sie auszuwählen).\n\nKlicken Sie auf „Signieren und installieren“ und warten Sie, bis die App erfolgreich installiert wurde.\n\nEine kostenlose Apple-ID-Signatur ist 7 Tage lang gültig. Nach Ablauf erneut unterschreiben; Löschen Sie die App nicht.\n\nMöchten Sie nur die signierte Datei, ohne sie zu installieren? Klicken Sie auf „Nur signieren“ → erstellt eine xxx-signed.ipa (standardmäßig in „Dokumente“ gespeichert).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "Beim ersten Öffnen einer selbst signierten App wird möglicherweise „Entwicklermodus erforderlich“ angezeigt.\n\nFix: Einstellungen → Datenschutz und Sicherheit → Entwicklermodus → einschalten → neu starten → erneut bestätigen.\n\nWenn sich der Entwicklermodus nicht in den Einstellungen befindet:\n1) Verbinden Sie das Gerät mit einem USB-Kabel mit dem Mac\n2) Öffnen Sie das Terminal und führen Sie Folgendes aus:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi Reveal-Developer-Mode\n3) Gehen Sie dann zurück zu Einstellungen → Datenschutz und Sicherheit → Entwicklermodus",
        "Getting started": "Erste Schritte",
        "Skip": "Überspringen",
        "Back": "Zurück",
        "Next": "Als nächstes",
        "Get started": "Fangen Sie an",
        "Sorry, this system is not supported": "Leider wird dieses System nicht unterstützt",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Erfordert macOS 14 oder höher (nur Apple Silicon Mac)",
        "My system is actually supported — continue": "Mein System wird tatsächlich unterstützt – fortfahren",
        "Back (test)": "Zurück (Test)",
        "In no particular order — thank you for every bit of support ❤️": "In keiner bestimmten Reihenfolge – vielen Dank für jede Unterstützung ❤️",
        "No names yet — thanks for stopping by 👀": "Noch keine Namen – vielen Dank für Ihren Besuch 👀",
        "A new Aurora version is available. Update now?": "Eine neue Aurora-Version ist verfügbar. Jetzt aktualisieren?",
        "Update now": "Jetzt aktualisieren",
        "Remind Me Later": "Erinnere mich später daran",
        "Skip This Version": "Überspringen Sie diese Version",
    ],
    "ru": [
        "Aurora ready.\n": "Aurora готова.",
        "Connected": "Подключено",
        "This device is not supported": "Это устройство не поддерживается",
        "No device detected": "Устройство не обнаружено",
        "Device connected: ": "Устройство подключено: ",
        "Device disconnected.": "Устройство отключено.",
        "\nSigned in.\n": "Выполнен вход.",
        "Click 'Sign in with Apple ID' first.": "Сначала нажмите «Войти с помощью Apple ID».",
        "Choose a .ipa file first.": "Сначала выберите файл .ipa.",
        "Sign only finished ✅": "Подписать только готово ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Сначала нажмите «Войти с помощью Apple ID».",
        "\nChoose a .ipa file first.\n": "Сначала выберите файл .ipa.",
        "\nInstalled ✅\n": "Установлен ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Совет: если приложение запрашивает режим разработчика:\nНастройки → Конфиденциальность и безопасность → Режим разработчика → включить → перезагрузить.",
        "Import: ": "Импорт: ",
        " succeeded": " удалось",
        "== Simulated signing ==": "== Имитация подписи ==",
        "== Simulated sign only ==": "== Только имитация знака ==",
        "== Simulated login (test) ==": "== Имитация входа (тест) ==",
        "Signed in.": "Выполнен вход.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Имитированное устройство подключено (тест) ==\niPad (UDID: МОДЕЛИРОВАННЫЙ)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Имитированный импорт: Demo.ipa (1,2 ГБ) выполнен успешно.",
        "The update has no signature file (.sig); installation was refused.": "В обновлении отсутствует файл подписи (.sig); в установке было отказано.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Бесплатная подпись разработки Apple ID (требуется режим разработчика) · Приложения для iPhone/iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Поддерживает iPhone и iPad на iOS/iPadOS 15+ · Только Apple Silicon Mac (macOS 14+)",
        "Device": "Устройство",
        "Signed in ✓": "Выполнен вход ✓",
        "Not signed in": "Не авторизован",
        "Change…": "Изменить…",
        "Cancel": "Отмена",
        "Drop your .ipa here": "Перекиньте сюда свой .ipa",
        "or click to choose a file": "или нажмите, чтобы выбрать файл",
        "Sign in with Apple ID": "Войдите с помощью Apple ID",
        "Sign & Install": "Подпишите и установите",
        "Sign only": "Только подпись",
        "✅ Done": "✅ Готово",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Бесплатная подпись Apple ID · действителен 7 дней · повторно подпишите по истечении срока, данные остаются",
        "My device is actually supported — continue": "Мое устройство действительно поддерживается — продолжить",
        "OK": "ОК",
        "Update failed": "Обновление не выполнено",
        "Apple ID (email or phone)": "Apple ID (электронная почта или телефон)",
        "Password": "Пароль",
        "Your password is sent only to Apple.": "Ваш пароль отправляется только в Apple.",
        "Advanced": "Передовой",
        "Anisette server (usually no need to change)": "Анисовый сервер (обычно менять не нужно)",
        "Enter the 6-digit code sent to your devices:": "Введите 6-значный код, отправленный на ваши устройства:",
        "6-digit code": "6-значный код",
        "Submit code": "Отправить код",
        "Close": "Закрыть",
        "Sign in": "Войти",
        "Update check failed.": "Проверка обновлений не удалась.",
        "Wrong password.": "Неправильный пароль.",
        "Settings": "Настройки",
        "Language": "Язык",
        "Sign-only save location": "Место сохранения, доступное только для входа",
        "Check for updates": "Проверьте наличие обновлений",
        "Developer": "Разработчик",
        "Feedback? Contact:": "Обратная связь? Контакт:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Я студент, пожалуйста, не оскорбляйте меня. Дружеская обратная связь приветствуется 🙏",
        "Open the author's GitHub profile": "Откройте профиль автора на GitHub.",
        "❤️ Support the author": "❤️Поддержите автора",
        "Thank-you list": "Список благодарностей",
        "Based on isideload by nab138 · MIT License": "На основе isideload от nab138 · Лицензия MIT",
        "Enter developer password": "Введите пароль разработчика",
        "Unlock": "Разблокировать",
        "Download": "Скачать",
        "← Back": "← Назад",
        "Simulate signing": "Имитировать подписание",
        "Simulate sign only": "Имитировать только знак",
        "Simulate login": "Имитировать вход",
        "Simulate device": "Имитировать устройство",
        "Simulate IPA import": "Имитировать импорт IPA",
        "Simulate unsupported system": "Имитировать неподдерживаемую систему",
        "Simulate update available": "Доступно обновление моделирования",
        "Simulate unsupported device (iOS 8)": "Имитировать неподдерживаемое устройство (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Имитировать возможно неподдерживаемое устройство (iOS 14)",
        "Clear simulated device": "Очистить смоделированное устройство",
        "Test: add 20 to thank-you list": "Тест: добавьте 20 в список благодарностей.",
        "Show the user guide again": "Показать руководство пользователя ещё раз",
        "Choose language again": "Выбрать язык еще раз",
        "Turn off developer mode": "Выключить режим разработчика",
        "Welcome to Aurora": "Добро пожаловать в Aurora",
        "① Connect your device": "① Подключите ваше устройство",
        "② Sign in with Apple ID": "② Войдите с помощью Apple ID.",
        "③ Pick an IPA → Sign & Install": "③ Выберите IPA → Подпишите и установите.",
        "④ First launch of a self-signed app": "④ Первый запуск самостоятельно подписанного приложения",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Подпишите .ipa со своим Apple ID и установите его на свой iPhone/iPad.\n\nТри шага: подключите устройство → войдите в систему → отключите IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Подключите iPhone/iPad к Mac с помощью USB-кабеля, затем нажмите «Доверять» на устройстве.\n\nПри подключении на карточке устройства отображается имя вашего устройства и воспроизводится звук 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Нажмите «Войти с помощью Apple ID» и введите свой адрес электронной почты и пароль.\n\nКод появится на другом вашем устройстве Apple (iPhone/iPad): нажмите «Разрешить», прочитайте 6 цифр и введите их в диалоговое окно.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Перетащите файл .ipa в середину окна (или щелкните, чтобы выбрать).\n\nНажмите «Подписать и установить» и дождитесь успешной установки приложения.\n\nБесплатная подпись Apple ID действует 7 дней. Переподписать по истечении срока действия; не удаляйте приложение.\n\nХотите только подписанный файл без установки? Нажмите «Только подписать» → создаст файл xxx-signed.ipa (по умолчанию сохраняется в «Документах»).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "При первом открытии самостоятельно подписанного приложения может появиться сообщение «Требуется режим разработчика».\n\nИсправление: Настройки → Конфиденциальность и безопасность → Режим разработчика → включите его → перезагрузите → подтвердите еще раз.\n\nЕсли режима разработчика нет в настройках:\n1) Подключите устройство к Mac с помощью USB-кабеля.\n2) Откройте терминал и запустите:\npython3 -m pip установить pymobiledevice3\npython3 -m pymobiledevice3 amfi режим раскрытия-разработчика\n3) Затем вернитесь в «Настройки» → «Конфиденциальность и безопасность» → «Режим разработчика».",
        "Getting started": "Начало работы",
        "Skip": "Пропустить",
        "Back": "Назад",
        "Next": "Далее",
        "Get started": "Начать",
        "Sorry, this system is not supported": "Извините, эта система не поддерживается",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Требуется macOS 14 или новее (только Apple Silicon Mac)",
        "My system is actually supported — continue": "Моя система действительно поддерживается — продолжить",
        "Back (test)": "Назад (тест)",
        "In no particular order — thank you for every bit of support ❤️": "В произвольном порядке — спасибо за каждую частичку поддержки ❤️",
        "No names yet — thanks for stopping by 👀": "Имен пока нет — спасибо, что заглянули 👀",
        "A new Aurora version is available. Update now?": "Доступна новая версия Aurora. Обновить сейчас?",
        "Update now": "Обновить сейчас",
        "Remind Me Later": "Напомни мне позже",
        "Skip This Version": "Пропустить эту версию",
    ],
    "pt": [
        "Aurora ready.\n": "Aurora pronta.",
        "Connected": "Conectado",
        "This device is not supported": "Este dispositivo não é compatível",
        "No device detected": "Nenhum dispositivo detectado",
        "Device connected: ": "Dispositivo conectado: ",
        "Device disconnected.": "Dispositivo desconectado.",
        "\nSigned in.\n": "Conectado.",
        "Click 'Sign in with Apple ID' first.": "Clique primeiro em ‘Fazer login com ID Apple’.",
        "Choose a .ipa file first.": "Escolha um arquivo .ipa primeiro.",
        "Sign only finished ✅": "Assinatura apenas finalizada ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Clique primeiro em ‘Fazer login com ID Apple’.",
        "\nChoose a .ipa file first.\n": "Escolha um arquivo .ipa primeiro.",
        "\nInstalled ✅\n": "Instalado ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Dica: se o aplicativo solicitar o modo de desenvolvedor:\nConfigurações → Privacidade e segurança → Modo de desenvolvedor → ativar → reiniciar.",
        "Import: ": "Importar: ",
        " succeeded": " sucesso",
        "== Simulated signing ==": "== Assinatura simulada ==",
        "== Simulated sign only ==": "== Apenas sinal simulado ==",
        "== Simulated login (test) ==": "== Login simulado (teste) ==",
        "Signed in.": "Conectado.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Dispositivo simulado conectado (teste) ==\niPad (UDID: SIMULADO)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Importação simulada: Demo.ipa (1,2 GB) bem-sucedida",
        "The update has no signature file (.sig); installation was refused.": "A atualização não possui arquivo de assinatura (.sig); a instalação foi recusada.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Assinatura gratuita de desenvolvimento de ID Apple (requer modo de desenvolvedor) · Aplicativos para iPhone/iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Compatível com iPhone e iPad em iOS/iPadOS 15+ · Apenas Apple Silicon Mac (macOS 14+)",
        "Device": "Dispositivo",
        "Signed in ✓": "Conectado ✓",
        "Not signed in": "Não conectado",
        "Change…": "Mudar…",
        "Cancel": "Cancelar",
        "Drop your .ipa here": "Deixe seu .ipa aqui",
        "or click to choose a file": "ou clique para escolher um arquivo",
        "Sign in with Apple ID": "Faça login com ID Apple",
        "Sign & Install": "Assine e instale",
        "Sign only": "Assine apenas",
        "✅ Done": "✅ Concluído",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Assinatura gratuita do ID Apple · válida por 7 dias · assinar novamente quando expirar, os dados permanecem",
        "My device is actually supported — continue": "Meu dispositivo é realmente compatível — continue",
        "OK": "OK",
        "Update failed": "Falha na atualização",
        "Apple ID (email or phone)": "ID Apple (e-mail ou telefone)",
        "Password": "Senha",
        "Your password is sent only to Apple.": "Sua senha é enviada apenas para a Apple.",
        "Advanced": "Avançado",
        "Anisette server (usually no need to change)": "Servidor Anisette (geralmente não há necessidade de alteração)",
        "Enter the 6-digit code sent to your devices:": "Digite o código de 6 dígitos enviado para seus dispositivos:",
        "6-digit code": "Código de 6 dígitos",
        "Submit code": "Enviar código",
        "Close": "Fechar",
        "Sign in": "Faça login",
        "Update check failed.": "A verificação de atualização falhou.",
        "Wrong password.": "Senha errada.",
        "Settings": "Configurações",
        "Language": "Idioma",
        "Sign-only save location": "Local de salvamento somente de assinatura",
        "Check for updates": "Verifique se há atualizações",
        "Developer": "Desenvolvedor",
        "Feedback? Contact:": "Comentários? Contato:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Sou estudante – por favor, não me incomode. Feedback amigável é bem-vindo 🙏",
        "Open the author's GitHub profile": "Abra o perfil GitHub do autor",
        "❤️ Support the author": "❤️ Apoie o autor",
        "Thank-you list": "Lista de agradecimento",
        "Based on isideload by nab138 · MIT License": "Baseado em isideload por nab138 · Licença MIT",
        "Enter developer password": "Digite a senha do desenvolvedor",
        "Unlock": "Desbloquear",
        "Download": "Baixar",
        "← Back": "← Voltar",
        "Simulate signing": "Simular assinatura",
        "Simulate sign only": "Simular apenas sinal",
        "Simulate login": "Simular login",
        "Simulate device": "Simular dispositivo",
        "Simulate IPA import": "Simular importação de IPA",
        "Simulate unsupported system": "Simular sistema não suportado",
        "Simulate update available": "Simular atualização disponível",
        "Simulate unsupported device (iOS 8)": "Simular dispositivo não suportado (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Simular dispositivo possivelmente não suportado (iOS 14)",
        "Clear simulated device": "Limpar dispositivo simulado",
        "Test: add 20 to thank-you list": "Teste: adicione 20 à lista de agradecimento",
        "Show the user guide again": "Mostrar o guia do usuário novamente",
        "Choose language again": "Escolha o idioma novamente",
        "Turn off developer mode": "Desligue o modo de desenvolvedor",
        "Welcome to Aurora": "Bem vindo a Aurora",
        "① Connect your device": "① Conecte seu dispositivo",
        "② Sign in with Apple ID": "② Faça login com ID Apple",
        "③ Pick an IPA → Sign & Install": "③ Escolha um IPA → Assine e instale",
        "④ First launch of a self-signed app": "④ Primeira abertura de um app assinado por você",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Assine um .ipa com seu próprio ID Apple e instale-o no seu iPhone/iPad.\n\nTrês etapas: conecte seu dispositivo → faça login → descarte o IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Conecte seu iPhone/iPad ao Mac com um cabo USB e toque em Confiar no dispositivo.\n\nQuando conectado, o cartão do dispositivo mostra o nome do seu dispositivo e um som é reproduzido 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Clique em Entrar com ID Apple e digite seu e-mail e senha.\n\nO código aparece no seu outro dispositivo Apple (iPhone/iPad): toque em Permitir, leia os 6 dígitos e digite-os na caixa de diálogo.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Solte o arquivo .ipa no meio da janela (ou clique para escolher).\n\nClique em Assinar e instalar e aguarde o aplicativo ser instalado com sucesso.\n\nUma assinatura gratuita do ID Apple dura 7 dias. Assine novamente quando expirar; não exclua o aplicativo.\n\nQuer apenas o arquivo assinado, sem instalar? Clique em Assinar apenas → cria um xxx-signed.ipa (salvo em Documentos por padrão).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "Na primeira vez que você abrir um app assinado por você, pode aparecer ‘Modo de desenvolvedor necessário’.\n\nCorreção: Configurações → Privacidade e segurança → Modo de desenvolvedor → ligue → reinicie → confirme novamente.\n\nSe o modo de desenvolvedor não estiver nas configurações:\n1) Conecte o dispositivo ao Mac com um cabo USB\n2) Abra o Terminal e execute:\npython3 -m pip instalar pymobiledevice3\npython3 -m pymobiledevice3 amfi revelar-desenvolvedor-modo\n3) Em seguida, volte para Configurações → Privacidade e segurança → Modo de desenvolvedor",
        "Getting started": "Primeiros passos",
        "Skip": "Pular",
        "Back": "Voltar",
        "Next": "Próximo",
        "Get started": "Comece",
        "Sorry, this system is not supported": "Desculpe, este sistema não é compatível",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Requer macOS 14 ou posterior (somente Apple Silicon Mac)",
        "My system is actually supported — continue": "Meu sistema é realmente compatível — continue",
        "Back (test)": "Voltar (teste)",
        "In no particular order — thank you for every bit of support ❤️": "Sem nenhuma ordem específica - obrigado por todo apoio ❤️",
        "No names yet — thanks for stopping by 👀": "Ainda sem nomes – obrigado pela visita 👀",
        "A new Aurora version is available. Update now?": "Uma nova versão do Aurora está disponível. Atualizar agora?",
        "Update now": "Atualizar agora",
        "Remind Me Later": "Lembre-me mais tarde",
        "Skip This Version": "Pular esta versão",
    ],
    "it": [
        "Aurora ready.\n": "Aurora pronta.",
        "Connected": "Connesso",
        "This device is not supported": "Questo dispositivo non è supportato",
        "No device detected": "Nessun dispositivo rilevato",
        "Device connected: ": "Dispositivo connesso: ",
        "Device disconnected.": "Dispositivo disconnesso.",
        "\nSigned in.\n": "Effettuato l'accesso.",
        "Click 'Sign in with Apple ID' first.": "Fai prima clic su \"Accedi con ID Apple\".",
        "Choose a .ipa file first.": "Scegli prima un file .ipa.",
        "Sign only finished ✅": "Firma solo terminata ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Fai prima clic su \"Accedi con ID Apple\".",
        "\nChoose a .ipa file first.\n": "Scegli prima un file .ipa.",
        "\nInstalled ✅\n": "Installato ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Suggerimento: se l'app richiede la modalità sviluppatore:\nImpostazioni → Privacy e sicurezza → Modalità sviluppatore → attiva → riavvia.",
        "Import: ": "Importazione: ",
        " succeeded": " riuscito",
        "== Simulated signing ==": "== Firma simulata ==",
        "== Simulated sign only ==": "== Solo segno simulato ==",
        "== Simulated login (test) ==": "== Accesso simulato (test) ==",
        "Signed in.": "Effettuato l'accesso.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Dispositivo simulato collegato (test) ==\niPad (UDID: SIMULATO)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Importazione simulata: Demo.ipa (1,2 GB) riuscita",
        "The update has no signature file (.sig); installation was refused.": "L'aggiornamento non ha un file di firma (.sig); l'installazione è stata rifiutata.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Firma gratuita per lo sviluppo dell'ID Apple (è richiesta la modalità sviluppatore) · App per iPhone/iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Supporta iPhone e iPad su iOS/iPadOS 15+ · Solo Apple Silicon Mac (macOS 14+).",
        "Device": "Dispositivo",
        "Signed in ✓": "Accesso effettuato ✓",
        "Not signed in": "Non ho effettuato l'accesso",
        "Change…": "Cambia…",
        "Cancel": "Annulla",
        "Drop your .ipa here": "Rilascia qui il tuo file .ipa",
        "or click to choose a file": "oppure fare clic per scegliere un file",
        "Sign in with Apple ID": "Accedi con l'ID Apple",
        "Sign & Install": "Firma e installa",
        "Sign only": "Solo firmare",
        "✅ Done": "✅ Fatto",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Firma gratuita dell'ID Apple · valido 7 giorni · firma nuovamente alla scadenza, i dati rimangono",
        "My device is actually supported — continue": "Il mio dispositivo è attualmente supportato: continua",
        "OK": "Va bene",
        "Update failed": "Aggiornamento non riuscito",
        "Apple ID (email or phone)": "ID Apple (e-mail o telefono)",
        "Password": "Parola d'ordine",
        "Your password is sent only to Apple.": "La tua password viene inviata solo ad Apple.",
        "Advanced": "Avanzato",
        "Anisette server (usually no need to change)": "Server Anisette (di solito non è necessario cambiare)",
        "Enter the 6-digit code sent to your devices:": "Inserisci il codice di 6 cifre inviato ai tuoi dispositivi:",
        "6-digit code": "Codice a 6 cifre",
        "Submit code": "Invia codice",
        "Close": "Chiudi",
        "Sign in": "Accedi",
        "Update check failed.": "Il controllo dell'aggiornamento non è riuscito.",
        "Wrong password.": "Password errata.",
        "Settings": "Impostazioni",
        "Language": "Lingua",
        "Sign-only save location": "Posizione di salvataggio di sola firma",
        "Check for updates": "Controlla gli aggiornamenti",
        "Developer": "Sviluppatore",
        "Feedback? Contact:": "Feedback? Contatto:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Sono uno studente, per favore non molestarmi. Un feedback amichevole è il benvenuto 🙏",
        "Open the author's GitHub profile": "Apri il profilo GitHub dell'autore",
        "❤️ Support the author": "❤️ Sostieni l'autore",
        "Thank-you list": "Lista dei ringraziamenti",
        "Based on isideload by nab138 · MIT License": "Basato su isideload di nab138 · Licenza MIT",
        "Enter developer password": "Inserisci la password dello sviluppatore",
        "Unlock": "Sblocca",
        "Download": "Scarica",
        "← Back": "← Indietro",
        "Simulate signing": "Simulare la firma",
        "Simulate sign only": "Simula solo il segno",
        "Simulate login": "Simulare l'accesso",
        "Simulate device": "Simulare il dispositivo",
        "Simulate IPA import": "Simula l'importazione IPA",
        "Simulate unsupported system": "Simulare un sistema non supportato",
        "Simulate update available": "Simula aggiornamento disponibile",
        "Simulate unsupported device (iOS 8)": "Simula dispositivo non supportato (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Simula dispositivo possibilmente non supportato (iOS 14)",
        "Clear simulated device": "Dispositivo simulato trasparente",
        "Test: add 20 to thank-you list": "Test: aggiungi 20 all'elenco dei ringraziamenti",
        "Show the user guide again": "Mostra di nuovo la guida per l'utente",
        "Choose language again": "Scegli di nuovo la lingua",
        "Turn off developer mode": "Disattiva la modalità sviluppatore",
        "Welcome to Aurora": "Benvenuti ad Aurora",
        "① Connect your device": "① Collega il tuo dispositivo",
        "② Sign in with Apple ID": "② Accedi con l'ID Apple",
        "③ Pick an IPA → Sign & Install": "③ Scegli un IPA → Firma e installa",
        "④ First launch of a self-signed app": "④ Primo avvio di un'app firmata da te",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Firma un .ipa con il tuo ID Apple e installalo sul tuo iPhone/iPad.\n\nTre passaggi: collega il tuo dispositivo → accedi → rilascia l'IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Collega il tuo iPhone/iPad al Mac con un cavo USB, quindi tocca Affidabilità sul dispositivo.\n\nQuando si connette, la scheda Dispositivo mostra il nome del tuo dispositivo e viene riprodotto un suono 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Fai clic su Accedi con ID Apple e inserisci la tua email e la password.\n\nIl codice appare sull'altro tuo dispositivo Apple (iPhone/iPad): tocca Consenti, leggi le 6 cifre, digitale nella finestra di dialogo.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Rilascia il file .ipa al centro della finestra (o fai clic per scegliere).\n\nFai clic su Accedi e installa e attendi che l'app venga installata correttamente.\n\nUna firma ID Apple gratuita dura 7 giorni. Firmare nuovamente alla scadenza; non eliminare l'app.\n\nVuoi solo il file firmato, senza installarlo? Fai clic su Solo firma → crea un file xxx-signed.ipa (salvato in Documenti per impostazione predefinita).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "La prima volta che apri un'app firmata da te, potrebbe essere visualizzata la dicitura \"Modalità sviluppatore richiesta\".\n\nCorrezione: Impostazioni → Privacy e sicurezza → Modalità sviluppatore → attiva → riavvia → conferma di nuovo.\n\nSe la Modalità sviluppatore non è nelle Impostazioni:\n1) Collega il dispositivo al Mac con un cavo USB\n2) Apri Terminale ed esegui:\npython3 -m pip installa pymobiledevice3\npython3 -m pymobiledevice3 amfi rivela-modalità sviluppatore\n3) Quindi torna a Impostazioni → Privacy e sicurezza → Modalità sviluppatore",
        "Getting started": "Iniziare",
        "Skip": "Salta",
        "Back": "Indietro",
        "Next": "Avanti",
        "Get started": "Inizia",
        "Sorry, this system is not supported": "Siamo spiacenti, questo sistema non è supportato",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Richiede macOS 14 o successivo (solo Apple Silicon Mac)",
        "My system is actually supported — continue": "Il mio sistema è effettivamente supportato: continua",
        "Back (test)": "Indietro (prova)",
        "In no particular order — thank you for every bit of support ❤️": "In nessun ordine particolare: grazie per ogni piccolo supporto ❤️",
        "No names yet — thanks for stopping by 👀": "Ancora nessun nome: grazie per essere passato di qui 👀",
        "A new Aurora version is available. Update now?": "È disponibile una nuova versione Aurora. Aggiornare adesso?",
        "Update now": "Aggiorna ora",
        "Remind Me Later": "Ricordamelo più tardi",
        "Skip This Version": "Salta questa versione",
    ],
    "ar": [
        "Aurora ready.\n": "أورورا جاهزة.",
        "Connected": "متصل",
        "This device is not supported": "هذا الجهاز غير مدعوم",
        "No device detected": "لم يتم اكتشاف أي جهاز",
        "Device connected: ": "الجهاز متصل: ",
        "Device disconnected.": "تم قطع اتصال الجهاز.",
        "\nSigned in.\n": "تم تسجيل الدخول.",
        "Click 'Sign in with Apple ID' first.": "انقر فوق \"تسجيل الدخول باستخدام معرف Apple\" أولاً.",
        "Choose a .ipa file first.": "اختر ملف .ipa أولاً.",
        "Sign only finished ✅": "التوقيع انتهى فقط ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "انقر فوق \"تسجيل الدخول باستخدام معرف Apple\" أولاً.",
        "\nChoose a .ipa file first.\n": "اختر ملف .ipa أولاً.",
        "\nInstalled ✅\n": "تم التثبيت ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "نصيحة: إذا طلب التطبيق وضع المطور:\nالإعدادات ← الخصوصية والأمان ← وضع المطور ← تشغيل ← إعادة التشغيل.",
        "Import: ": "استيراد: ",
        " succeeded": " نجح",
        "== Simulated signing ==": "== محاكاة التوقيع ==",
        "== Simulated sign only ==": "== علامة محاكاة فقط ==",
        "== Simulated login (test) ==": "== تسجيل الدخول المحاكى (اختبار) ==",
        "Signed in.": "تم تسجيل الدخول.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== جهاز محاكاة متصل (اختبار) ==\nآيباد (UDID: مقلد)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "محاكاة الاستيراد: نجح Demo.ipa (1.2 جيجابايت).",
        "The update has no signature file (.sig); installation was refused.": "لا يحتوي التحديث على ملف توقيع (.sig)؛ تم رفض التثبيت.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "توقيع مجاني لتطوير معرف Apple (يتطلب وضع المطور) · تطبيقات iPhone / iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "يدعم iPhone وiPad على iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) فقط",
        "Device": "الجهاز",
        "Signed in ✓": "تم تسجيل الدخول ✓",
        "Not signed in": "لم يتم تسجيل الدخول",
        "Change…": "تغيير…",
        "Cancel": "إلغاء",
        "Drop your .ipa here": "قم بإسقاط .ipa الخاص بك هنا",
        "or click to choose a file": "أو انقر لاختيار ملف",
        "Sign in with Apple ID": "قم بتسجيل الدخول باستخدام معرف Apple",
        "Sign & Install": "التوقيع والتثبيت",
        "Sign only": "التوقيع فقط",
        "✅ Done": "✅ تم",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "توقيع مجاني لمعرف Apple · صالح لمدة 7 أيام · إعادة التوقيع عند انتهاء الصلاحية، وتبقى البيانات",
        "My device is actually supported — continue": "جهازي مدعوم بالفعل - تابع",
        "OK": "حسنًا",
        "Update failed": "فشل التحديث",
        "Apple ID (email or phone)": "معرف Apple (البريد الإلكتروني أو الهاتف)",
        "Password": "كلمة المرور",
        "Your password is sent only to Apple.": "يتم إرسال كلمة المرور الخاصة بك إلى Apple فقط.",
        "Advanced": "متقدم",
        "Anisette server (usually no need to change)": "خادم أنيسيت (عادة لا يحتاج للتغيير)",
        "Enter the 6-digit code sent to your devices:": "أدخل الرمز المكون من 6 أرقام الذي تم إرساله إلى أجهزتك:",
        "6-digit code": "رمز مكون من 6 أرقام",
        "Submit code": "إرسال الرمز",
        "Close": "إغلاق",
        "Sign in": "تسجيل الدخول",
        "Update check failed.": "فشل التحقق من التحديث.",
        "Wrong password.": "كلمة مرور خاطئة.",
        "Settings": "الإعدادات",
        "Language": "اللغة",
        "Sign-only save location": "تسجيل الدخول فقط حفظ الموقع",
        "Check for updates": "التحقق من وجود تحديثات",
        "Developer": "المطور",
        "Feedback? Contact:": "ردود الفعل؟ الاتصال:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "أنا طالب - من فضلك لا تضايقني. ردود الفعل الودية هي موضع ترحيب 🙏",
        "Open the author's GitHub profile": "افتح الملف الشخصي للمؤلف على GitHub",
        "❤️ Support the author": "❤️ ادعم المؤلف",
        "Thank-you list": "قائمة الشكر",
        "Based on isideload by nab138 · MIT License": "استنادًا إلى isideload بواسطة nab138 · ترخيص MIT",
        "Enter developer password": "أدخل كلمة مرور المطور",
        "Unlock": "فتح",
        "Download": "تحميل",
        "← Back": "← العودة",
        "Simulate signing": "محاكاة التوقيع",
        "Simulate sign only": "محاكاة الإشارة فقط",
        "Simulate login": "محاكاة تسجيل الدخول",
        "Simulate device": "محاكاة الجهاز",
        "Simulate IPA import": "محاكاة استيراد IPA",
        "Simulate unsupported system": "محاكاة نظام غير معتمد",
        "Simulate update available": "محاكاة التحديث متاح",
        "Simulate unsupported device (iOS 8)": "محاكاة جهاز غير مدعوم (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "محاكاة جهاز قد لا يكون مدعومًا (iOS 14)",
        "Clear simulated device": "مسح جهاز محاكاة",
        "Test: add 20 to thank-you list": "اختبار: أضف 20 إلى قائمة الشكر",
        "Show the user guide again": "عرض دليل المستخدم مرة أخرى",
        "Choose language again": "اختر اللغة مرة أخرى",
        "Turn off developer mode": "قم بإيقاف تشغيل وضع المطور",
        "Welcome to Aurora": "مرحبا بكم في أورورا",
        "① Connect your device": "① قم بتوصيل جهازك",
        "② Sign in with Apple ID": "② قم بتسجيل الدخول باستخدام معرف Apple",
        "③ Pick an IPA → Sign & Install": "③ اختر IPA → التوقيع والتثبيت",
        "④ First launch of a self-signed app": "④ أول تشغيل لتطبيق موقّع منك",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "قم بتسجيل .ipa باستخدام معرف Apple الخاص بك وقم بتثبيته على جهاز iPhone / iPad الخاص بك.\n\nثلاث خطوات: قم بتوصيل جهازك ← تسجيل الدخول ← قم بإسقاط IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "قم بتوصيل جهاز iPhone / iPad بجهاز Mac باستخدام كابل USB، ثم اضغط على Trust (الوثوق) على الجهاز.\n\nعند الاتصال، تعرض بطاقة الجهاز اسم جهازك ويتم تشغيل صوت 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "انقر فوق تسجيل الدخول باستخدام معرف Apple وأدخل البريد الإلكتروني وكلمة المرور.\n\nيظهر الرمز على جهاز Apple الآخر (iPhone / iPad): اضغط على \"السماح\"، واقرأ الأرقام الستة، واكتبها في مربع الحوار.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "قم بإسقاط ملف .ipa في منتصف النافذة (أو انقر للاختيار).\n\nانقر فوق تسجيل وتثبيت وانتظر حتى يتم تثبيت التطبيق بنجاح.\n\nيستمر توقيع معرف Apple المجاني لمدة 7 أيام. إعادة التوقيع عند انتهاء صلاحيته؛ لا تحذف التطبيق.\n\nهل تريد الملف الموقع فقط، بدون تثبيت؟ انقر فوق تسجيل فقط → إنشاء xxx-signed.ipa (المحفوظ في المستندات بشكل افتراضي).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "قد يُظهر فتح تطبيق موقّع منك لأول مرة \"وضع المطور مطلوب\".\n\nالإصلاح: الإعدادات ← الخصوصية والأمان ← وضع المطور ← تشغيله ← إعادة التشغيل ← التأكيد مرة أخرى.\n\nإذا لم يكن وضع المطور في الإعدادات:\n1) قم بتوصيل الجهاز بجهاز Mac باستخدام كابل USB\n2) افتح الطرفية وقم بتشغيل:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi تكشف عن وضع المطور\n3) ثم ارجع إلى الإعدادات → الخصوصية والأمان → وضع المطور",
        "Getting started": "البدء",
        "Skip": "تخطي",
        "Back": "العودة",
        "Next": "التالي",
        "Get started": "ابدأ",
        "Sorry, this system is not supported": "عذرًا، هذا النظام غير مدعوم",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "يتطلب نظام التشغيل macOS 14 أو الأحدث (Apple Silicon Mac فقط)",
        "My system is actually supported — continue": "نظامي مدعوم بالفعل - تابع",
        "Back (test)": "العودة (اختبار)",
        "In no particular order — thank you for every bit of support ❤️": "بدون ترتيب معين — شكرًا لكم على كل جزء من الدعم ❤️",
        "No names yet — thanks for stopping by 👀": "لا توجد أسماء بعد — شكرًا على مرورك 👀",
        "A new Aurora version is available. Update now?": "يتوفر إصدار جديد من Aurora. التحديث الآن؟",
        "Update now": "قم بالتحديث الآن",
        "Remind Me Later": "ذكرني لاحقا",
        "Skip This Version": "تخطي هذا الإصدار",
    ],
    "hi": [
        "Aurora ready.\n": "Aurora तैयार.",
        "Connected": "जुड़ा हुआ",
        "This device is not supported": "यह डिवाइस समर्थित नहीं है",
        "No device detected": "कोई उपकरण नहीं मिला",
        "Device connected: ": "डिवाइस कनेक्ट किया गया: ",
        "Device disconnected.": "डिवाइस डिसकनेक्ट हो गया.",
        "\nSigned in.\n": "साइन इन किया गया.",
        "Click 'Sign in with Apple ID' first.": "सबसे पहले 'Apple ID से साइन इन करें' पर क्लिक करें।",
        "Choose a .ipa file first.": "पहले एक .ipa फ़ाइल चुनें.",
        "Sign only finished ✅": "साइन केवल समाप्त ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "सबसे पहले 'Apple ID से साइन इन करें' पर क्लिक करें।",
        "\nChoose a .ipa file first.\n": "पहले एक .ipa फ़ाइल चुनें.",
        "\nInstalled ✅\n": "स्थापित ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "युक्ति: यदि ऐप डेवलपर मोड मांगता है:\nसेटिंग्स → गोपनीयता और सुरक्षा → डेवलपर मोड → चालू करें → पुनरारंभ करें।",
        "Import: ": "आयात: ",
        " succeeded": " सफल हुआ",
        "== Simulated signing ==": "== नकली हस्ताक्षर ==",
        "== Simulated sign only ==": "== केवल नकली चिह्न ==",
        "== Simulated login (test) ==": "== सिम्युलेटेड लॉगिन (परीक्षण) ==",
        "Signed in.": "साइन इन किया गया.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== सिम्युलेटेड डिवाइस प्लग इन (परीक्षण) ==\nआईपैड (यूडीआईडी: सिम्युलेटेड)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "सिम्युलेटेड आयात: डेमो.आईपीए (1.2 जीबी) सफल हुआ",
        "The update has no signature file (.sig); installation was refused.": "अद्यतन में कोई हस्ताक्षर फ़ाइल (.sig) नहीं है; स्थापना से इनकार कर दिया गया था.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "निःशुल्क ऐप्पल आईडी विकास हस्ताक्षर (डेवलपर मोड आवश्यक) · आईफोन/आईपैड ऐप्स",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "केवल iOS/iPadOS 15+ · Apple सिलिकॉन Mac (macOS 14+) पर iPhone और iPad को सपोर्ट करता है",
        "Device": "युक्ति",
        "Signed in ✓": "साइन इन ✓",
        "Not signed in": "साइन इन नहीं है",
        "Change…": "बदलें...",
        "Cancel": "रद्द करें",
        "Drop your .ipa here": "अपना .ipa यहां छोड़ें",
        "or click to choose a file": "या फ़ाइल चुनने के लिए क्लिक करें",
        "Sign in with Apple ID": "Apple ID से साइन इन करें",
        "Sign & Install": "हस्ताक्षर करें और स्थापित करें",
        "Sign only": "केवल हस्ताक्षर करें",
        "✅ Done": "✅ हो गया",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "नि:शुल्क ऐप्पल आईडी हस्ताक्षर · वैध 7 दिन · समाप्त होने पर पुनः हस्ताक्षर करें, डेटा रहता है",
        "My device is actually supported — continue": "मेरा उपकरण वास्तव में समर्थित है - जारी रखें",
        "OK": "ठीक है",
        "Update failed": "अद्यतन विफल रहा",
        "Apple ID (email or phone)": "एप्पल आईडी (ईमेल या फोन)",
        "Password": "पासवर्ड",
        "Your password is sent only to Apple.": "आपका पासवर्ड केवल Apple को भेजा जाता है।",
        "Advanced": "विकसित",
        "Anisette server (usually no need to change)": "अनिसेट सर्वर (आमतौर पर बदलने की कोई आवश्यकता नहीं)",
        "Enter the 6-digit code sent to your devices:": "आपके डिवाइस पर भेजा गया 6-अंकीय कोड दर्ज करें:",
        "6-digit code": "6 अंकीय कोड",
        "Submit code": "कोड सबमिट करें",
        "Close": "बंद करें",
        "Sign in": "साइन इन करें",
        "Update check failed.": "अद्यतन जांच विफल रही.",
        "Wrong password.": "ग़लत पासवर्ड.",
        "Settings": "सेटिंग्स",
        "Language": "भाषा",
        "Sign-only save location": "केवल साइन-स्थान सहेजें",
        "Check for updates": "अपडेट के लिए जांचें",
        "Developer": "डेवलपर",
        "Feedback? Contact:": "प्रतिक्रिया? संपर्क करें:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "मैं एक छात्र हूं - कृपया मुझे परेशान न करें। मैत्रीपूर्ण प्रतिक्रिया का स्वागत है 🙏",
        "Open the author's GitHub profile": "लेखक की GitHub प्रोफ़ाइल खोलें",
        "❤️ Support the author": "❤️ लेखक का समर्थन करें",
        "Thank-you list": "धन्यवाद सूची",
        "Based on isideload by nab138 · MIT License": "nab138 · MIT लाइसेंस द्वारा isideload पर आधारित",
        "Enter developer password": "डेवलपर पासवर्ड दर्ज करें",
        "Unlock": "अनलॉक",
        "Download": "डाउनलोड करें",
        "← Back": "← वापस",
        "Simulate signing": "हस्ताक्षर का अनुकरण करें",
        "Simulate sign only": "केवल चिह्न का अनुकरण करें",
        "Simulate login": "लॉगिन अनुकरण करें",
        "Simulate device": "डिवाइस का अनुकरण करें",
        "Simulate IPA import": "आईपीए आयात का अनुकरण करें",
        "Simulate unsupported system": "असमर्थित सिस्टम का अनुकरण करें",
        "Simulate update available": "अनुकरण अद्यतन उपलब्ध है",
        "Simulate unsupported device (iOS 8)": "असमर्थित डिवाइस का अनुकरण करें (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "संभावित असमर्थित डिवाइस का अनुकरण करें (iOS 14)",
        "Clear simulated device": "स्पष्ट सिम्युलेटेड डिवाइस",
        "Test: add 20 to thank-you list": "परीक्षण: धन्यवाद सूची में 20 जोड़ें",
        "Show the user guide again": "उपयोगकर्ता गाइड फिर से दिखाएँ",
        "Choose language again": "भाषा फिर से चुनें",
        "Turn off developer mode": "डेवलपर मोड बंद करें",
        "Welcome to Aurora": "Aurora में आपका स्वागत है",
        "① Connect your device": "① अपना डिवाइस कनेक्ट करें",
        "② Sign in with Apple ID": "② Apple ID से साइन इन करें",
        "③ Pick an IPA → Sign & Install": "③ एक आईपीए चुनें → साइन करें और इंस्टॉल करें",
        "④ First launch of a self-signed app": "④ स्वयं-हस्ताक्षरित ऐप का पहला लॉन्च",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "अपनी स्वयं की Apple ID से .ipa पर हस्ताक्षर करें और इसे अपने iPhone/iPad पर इंस्टॉल करें।\n\nतीन चरण: अपना डिवाइस कनेक्ट करें → साइन इन करें → आईपीए छोड़ें।",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "अपने iPhone/iPad को USB केबल से Mac से कनेक्ट करें, फिर डिवाइस पर Trust टैप करें।\n\nजब यह कनेक्ट होता है, तो डिवाइस कार्ड आपके डिवाइस का नाम दिखाता है और एक ध्वनि बजती है 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "ऐप्पल आईडी से साइन इन पर क्लिक करें और अपना ईमेल और पासवर्ड दर्ज करें।\n\nकोड आपके अन्य Apple डिवाइस (iPhone/iPad) पर दिखाई देता है: अनुमति दें टैप करें, 6 अंक पढ़ें, उन्हें संवाद में टाइप करें।",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": ".ipa फ़ाइल को विंडो के मध्य में छोड़ें (या चुनने के लिए क्लिक करें)।\n\nसाइन एंड इंस्टॉल पर क्लिक करें और ऐप के सफलतापूर्वक इंस्टॉल होने की प्रतीक्षा करें।\n\nएक निःशुल्क Apple ID हस्ताक्षर 7 दिनों तक चलता है। समाप्त होने पर पुनः हस्ताक्षर करें; ऐप को डिलीट न करें.\n\nक्या आप केवल हस्ताक्षरित फ़ाइल चाहते हैं, इंस्टॉल किए बिना? केवल हस्ताक्षर पर क्लिक करें → एक xxx-signed.ipa बनाता है (डिफ़ॉल्ट रूप से दस्तावेज़ों में सहेजा जाता है)।",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "पहली बार स्वयं-हस्ताक्षरित ऐप खोलने पर 'डेवलपर मोड आवश्यक' दिख सकता है।\n\nठीक करें: सेटिंग्स → गोपनीयता और सुरक्षा → डेवलपर मोड → इसे चालू करें → पुनरारंभ करें → फिर से पुष्टि करें।\n\nयदि डेवलपर मोड सेटिंग्स में नहीं है:\n1) डिवाइस को USB केबल से Mac से कनेक्ट करें\n2) टर्मिनल खोलें और चलाएं:\nPython3 -m पिप इंस्टाल pymobiledevice3\nPython3 -m pymobiledevice3 amfi रिवील-डेवलपर-मोड\n3) फिर सेटिंग्स → गोपनीयता और सुरक्षा → डेवलपर मोड पर वापस जाएं",
        "Getting started": "आरंभ करना",
        "Skip": "छोड़ें",
        "Back": "वापस",
        "Next": "अगला",
        "Get started": "आरंभ करें",
        "Sorry, this system is not supported": "क्षमा करें, यह सिस्टम समर्थित नहीं है",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "macOS 14 या उसके बाद के संस्करण की आवश्यकता है (केवल Apple सिलिकॉन Mac)",
        "My system is actually supported — continue": "मेरा सिस्टम वास्तव में समर्थित है - जारी रखें",
        "Back (test)": "वापस (परीक्षण)",
        "In no particular order — thank you for every bit of support ❤️": "किसी विशेष क्रम में नहीं - हर तरह के समर्थन के लिए धन्यवाद ❤️",
        "No names yet — thanks for stopping by 👀": "अभी तक कोई नाम नहीं - 👀 पर रुकने के लिए धन्यवाद",
        "A new Aurora version is available. Update now?": "एक नया अरोरा संस्करण उपलब्ध है। अभी अद्यतन करें?",
        "Update now": "अभी अपडेट करें",
        "Remind Me Later": "मुझे बाद में याद दिलाना",
        "Skip This Version": "इस संस्करण को छोड़ें",
    ],
    "id": [
        "Aurora ready.\n": "Aurora siap.",
        "Connected": "Terhubung",
        "This device is not supported": "Perangkat ini tidak didukung",
        "No device detected": "Tidak ada perangkat yang terdeteksi",
        "Device connected: ": "Perangkat terhubung: ",
        "Device disconnected.": "Perangkat terputus.",
        "\nSigned in.\n": "Masuk.",
        "Click 'Sign in with Apple ID' first.": "Klik 'Masuk dengan ID Apple' terlebih dahulu.",
        "Choose a .ipa file first.": "Pilih file .ipa terlebih dahulu.",
        "Sign only finished ✅": "Tanda tangan baru selesai ✅",
        "\nClick 'Sign in with Apple ID' first.\n": "Klik 'Masuk dengan ID Apple' terlebih dahulu.",
        "\nChoose a .ipa file first.\n": "Pilih file .ipa terlebih dahulu.",
        "\nInstalled ✅\n": "Terpasang ✅",
        "\nTip: if the app asks for Developer Mode:\nSettings → Privacy & Security → Developer Mode → turn on → restart.\n": "Tip: jika aplikasi meminta Mode Pengembang:\nPengaturan → Privasi & Keamanan → Mode Pengembang → nyalakan → mulai ulang.",
        "Import: ": "Impor: ",
        " succeeded": " berhasil",
        "== Simulated signing ==": "== Simulasi penandatanganan ==",
        "== Simulated sign only ==": "== Tanda simulasi saja ==",
        "== Simulated login (test) ==": "== Simulasi login (tes) ==",
        "Signed in.": "Masuk.",
        "\n== Simulated device plugged in (test) ==\niPad (UDID: SIMULATED)\n": "== Perangkat simulasi terpasang (pengujian) ==\niPad (UDID: SIMULASI)",
        "Simulated import: Demo.ipa (1.2 GB) succeeded": "Impor simulasi: Demo.ipa (1,2 GB) berhasil",
        "The update has no signature file (.sig); installation was refused.": "Pembaruan tidak memiliki file tanda tangan (.sig); pemasangan ditolak.",
        "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps": "Penandatanganan pengembangan ID Apple gratis (diperlukan Mode Pengembang) · Aplikasi iPhone / iPad",
        "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only": "Mendukung iPhone & iPad di iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) saja",
        "Device": "Perangkat",
        "Signed in ✓": "Masuk ✓",
        "Not signed in": "Tidak masuk",
        "Change…": "Ubah…",
        "Cancel": "Batalkan",
        "Drop your .ipa here": "Letakkan .ipa Anda di sini",
        "or click to choose a file": "atau klik untuk memilih file",
        "Sign in with Apple ID": "Masuk dengan ID Apple",
        "Sign & Install": "Tanda tangani & pasang",
        "Sign only": "Hanya tanda tangan",
        "✅ Done": "✅ Selesai",
        "Free Apple ID signing · valid 7 days · re-sign when expired, data stays": "Penandatanganan ID Apple gratis · berlaku 7 hari · tanda tangan ulang jika habis masa berlakunya, data tetap ada",
        "My device is actually supported — continue": "Perangkat saya sebenarnya didukung — lanjutkan",
        "OK": "Oke",
        "Update failed": "Pembaruan gagal",
        "Apple ID (email or phone)": "ID Apple (email atau telepon)",
        "Password": "Kata sandi",
        "Your password is sent only to Apple.": "Kata sandi Anda hanya dikirimkan ke Apple.",
        "Advanced": "Canggih",
        "Anisette server (usually no need to change)": "Server Anisette (biasanya tidak perlu diubah)",
        "Enter the 6-digit code sent to your devices:": "Masukkan kode 6 digit yang dikirimkan ke perangkat Anda:",
        "6-digit code": "kode 6 digit",
        "Submit code": "Kirimkan kode",
        "Close": "Tutup",
        "Sign in": "Masuk",
        "Update check failed.": "Pemeriksaan pembaruan gagal.",
        "Wrong password.": "Kata sandi salah.",
        "Settings": "Pengaturan",
        "Language": "Bahasa",
        "Sign-only save location": "Lokasi penyimpanan hanya tanda tangan",
        "Check for updates": "Periksa pembaruan",
        "Developer": "Pengembang",
        "Feedback? Contact:": "Umpan balik? Hubungi:",
        "I'm a student — please don't harass me. Friendly feedback is welcome 🙏": "Saya seorang pelajar — tolong jangan melecehkan saya. Umpan balik yang ramah diterima 🙏",
        "Open the author's GitHub profile": "Buka profil GitHub penulis",
        "❤️ Support the author": "❤️ Dukung penulisnya",
        "Thank-you list": "Daftar terima kasih",
        "Based on isideload by nab138 · MIT License": "Berdasarkan isideload oleh nab138 · Lisensi MIT",
        "Enter developer password": "Masukkan kata sandi pengembang",
        "Unlock": "Buka kunci",
        "Download": "Unduh",
        "← Back": "← Kembali",
        "Simulate signing": "Simulasikan penandatanganan",
        "Simulate sign only": "Simulasikan tanda saja",
        "Simulate login": "Simulasikan masuk",
        "Simulate device": "Simulasikan perangkat",
        "Simulate IPA import": "Simulasikan impor IPA",
        "Simulate unsupported system": "Simulasikan sistem yang tidak didukung",
        "Simulate update available": "Simulasikan pembaruan yang tersedia",
        "Simulate unsupported device (iOS 8)": "Simulasikan perangkat yang tidak didukung (iOS 8)",
        "Simulate possibly unsupported device (iOS 14)": "Simulasikan perangkat yang mungkin tidak didukung (iOS 14)",
        "Clear simulated device": "Hapus perangkat simulasi",
        "Test: add 20 to thank-you list": "Tes: tambahkan 20 ke daftar terima kasih",
        "Show the user guide again": "Tampilkan Panduan Pengguna lagi",
        "Choose language again": "Pilih bahasa lagi",
        "Turn off developer mode": "Matikan mode pengembang",
        "Welcome to Aurora": "Selamat datang di Aurora",
        "① Connect your device": "① Hubungkan perangkat Anda",
        "② Sign in with Apple ID": "② Masuk dengan ID Apple",
        "③ Pick an IPA → Sign & Install": "③ Pilih IPA → Masuk & Instal",
        "④ First launch of a self-signed app": "④ Peluncuran pertama aplikasi yang ditandatangani sendiri",
        "Sign an .ipa with your own Apple ID and install it on your iPhone / iPad.\n\nThree steps: connect your device → sign in → drop the IPA.": "Tanda tangani .ipa dengan ID Apple Anda sendiri dan instal di iPhone / iPad Anda.\n\nTiga langkah: sambungkan perangkat Anda → masuk → lepaskan IPA.",
        "Connect your iPhone / iPad to the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows your device's name and a sound plays 🔔": "Hubungkan iPhone/iPad Anda ke Mac dengan kabel USB, lalu ketuk Percayai pada perangkat.\n\nSaat tersambung, kartu Perangkat menampilkan nama perangkat Anda dan suara diputar 🔔",
        "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.": "Klik Masuk dengan ID Apple dan masukkan email dan kata sandi Anda.\n\nKode muncul di perangkat Apple Anda yang lain (iPhone / iPad): ketuk Izinkan, baca 6 digit, ketikkan ke dalam dialog.",
        "Drop the .ipa file into the middle of the window (or click to choose).\n\nClick Sign & Install and wait for App installed successfully.\n\nA free Apple ID signature lasts 7 days. Re-sign when it expires; don't delete the app.\n\nOnly want the signed file, without installing? Click Sign only → creates a xxx-signed.ipa (saved to Documents by default).": "Letakkan file .ipa ke tengah jendela (atau klik untuk memilih).\n\nKlik Masuk & Instal dan tunggu Aplikasi berhasil diinstal.\n\nTanda tangan ID Apple gratis berlaku selama 7 hari. Menandatangani kembali bila habis masa berlakunya; jangan hapus aplikasinya.\n\nHanya ingin file yang ditandatangani, tanpa menginstal? Klik Sign only → membuat xxx-signed.ipa (disimpan ke Dokumen secara default).",
        "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode": "Saat pertama kali membuka aplikasi yang Anda tandatangani sendiri, mungkin muncul 'Diperlukan Mode Pengembang'.\n\nPerbaiki: Pengaturan → Privasi & Keamanan → Mode Pengembang → nyalakan → mulai ulang → konfirmasi lagi.\n\nJika Mode Pengembang tidak ada di Pengaturan:\n1) Hubungkan perangkat ke Mac dengan kabel USB\n2) Buka Terminal dan jalankan:\npython3 -m pip instal pymobiledevice3\npython3 -m pymobiledevice3 amfi mode pengungkapan-pengembang\n3) Lalu kembali ke Pengaturan → Privasi & Keamanan → Mode Pengembang",
        "Getting started": "Memulai",
        "Skip": "Lewati",
        "Back": "Kembali",
        "Next": "Selanjutnya",
        "Get started": "Mulailah",
        "Sorry, this system is not supported": "Maaf, sistem ini tidak didukung",
        "Requires macOS 14 or later (Apple Silicon Mac only)": "Memerlukan macOS 14 atau lebih baru (khusus Apple Silicon Mac)",
        "My system is actually supported — continue": "Sistem saya sebenarnya didukung — lanjutkan",
        "Back (test)": "Kembali (tes)",
        "In no particular order — thank you for every bit of support ❤️": "Tanpa urutan tertentu — terima kasih atas setiap dukungannya ❤️",
        "No names yet — thanks for stopping by 👀": "Belum ada nama — terima kasih sudah mampir 👀",
        "A new Aurora version is available. Update now?": "Versi Aurora baru telah tersedia. Perbarui sekarang?",
        "Update now": "Perbarui sekarang",
        "Remind Me Later": "Ingatkan Saya Nanti",
        "Skip This Version": "Lewati Versi Ini",
    ],
]


let auroraSimFailureTranslations: [String: [String: String]] = [
    "ja": ["Simulate verification failure": "検証不能をシミュレート"],
    "ko": ["Simulate verification failure": "확인 불가 시뮬레이션"],
    "es": ["Simulate verification failure": "Simular fallo de verificación"],
    "fr": ["Simulate verification failure": "Simuler l'échec de la vérification"],
    "de": ["Simulate verification failure": "Überprüfungsfehler simulieren"],
    "ru": ["Simulate verification failure": "Имитировать ошибку проверки"],
    "pt": ["Simulate verification failure": "Simular falha de verificação"],
    "it": ["Simulate verification failure": "Simula errore di verifica"],
    "ar": ["Simulate verification failure": "محاكاة فشل التحقق"],
    "hi": ["Simulate verification failure": "सत्यापन विफलता का अनुकरण करें"],
    "id": ["Simulate verification failure": "Simulasikan kegagalan verifikasi"],
]

let auroraSimSignedOutTranslations: [String: [String: String]] = [
    "ja": ["Simulate signed out": "サインアウトをシミュレート"],
    "ko": ["Simulate signed out": "로그아웃 시뮬레이션"],
    "es": ["Simulate signed out": "Simular cierre de sesión"],
    "fr": ["Simulate signed out": "Simuler la déconnexion"],
    "de": ["Simulate signed out": "Abmeldung simulieren"],
    "ru": ["Simulate signed out": "Имитировать выход из учётной записи"],
    "pt": ["Simulate signed out": "Simular saída da conta"],
    "it": ["Simulate signed out": "Simula disconnessione"],
    "ar": ["Simulate signed out": "محاكاة تسجيل الخروج"],
    "hi": ["Simulate signed out": "साइन आउट का अनुकरण करें"],
    "id": ["Simulate signed out": "Simulasikan keluar akun"],
]

let auroraOnboardingExtraTranslations: [String: [String: String]] = [
    "ja": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "サインインは保存され、起動時にオンラインで確認されます。検証できなかった場合は、カードの右側にある更新アイコンをクリックして再試行してください。",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "IPA カードにはアプリのアイコンが表示され、アプリの拡張機能が検出された場合はパッチ適用のリスクを警告します。",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "署名中は「署名をキャンセルする」をクリックできます。失敗した項目がある場合は「失敗項目を再試行」で失敗したファイルだけを再実行します。",
    ],
    "ko": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "로그인 상태는 저장되며, 앱을 시작할 때 온라인으로 확인합니다. 확인할 수 없으면 카드 오른쪽의 새로고침 아이콘을 눌러 다시 시도하세요.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "IPA 카드에 앱 아이콘이 표시되며, 앱 확장이 감지되면 패치 시 문제가 발생할 수 있다고 경고합니다.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "작업 중에는 \"서명 취소\"를 누를 수 있습니다. 실패한 항목이 있으면 \"실패한 항목 다시 시도\"로 실패한 파일만 다시 실행합니다.",
    ],
    "es": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "El inicio de sesión se guarda y se verifica en línea al iniciar la app. Si no se pudo verificar, haz clic en el icono de actualizar a la derecha de la tarjeta para volver a intentarlo.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "La tarjeta del IPA muestra el icono de la app y avisa del riesgo al parchear si detecta extensiones de la app.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Puedes pulsar «Cancelar firma» mientras la tarea está en curso. Si hay elementos fallidos, «Reintentar los fallidos» vuelve a ejecutar solo esos archivos.",
    ],
    "fr": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "La connexion est enregistrée et vérifiée en ligne au démarrage. Si elle n'a pas pu être vérifiée, cliquez sur l'icône d'actualisation à droite de la carte pour réessayer.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "La fiche IPA affiche l'icône de l'app et signale un risque de patch si des extensions d'app sont détectées.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Vous pouvez cliquer sur « Annuler la signature » pendant une tâche. En cas d’échecs, « Réessayer les éléments échoués » relance uniquement ces fichiers.",
    ],
    "de": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "Die Anmeldung wird gespeichert und beim Start online überprüft. Konnte sie nicht überprüft werden, klicke auf das Aktualisierungssymbol rechts in der Karte, um es erneut zu versuchen.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "Die IPA-Karte zeigt das App-Symbol und warnt vor einem Patch-Risiko, wenn App-Erweiterungen erkannt werden.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Während einer Aufgabe kannst du „Signieren abbrechen“ wählen. Bei fehlgeschlagenen Elementen startet „Fehlgeschlagene erneut versuchen“ nur diese Dateien erneut.",
    ],
    "ru": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "Данные входа сохраняются и проверяются онлайн при запуске. Если проверить не удалось, нажмите значок обновления справа на карточке, чтобы повторить попытку.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "В карточке IPA отображается значок приложения, а при обнаружении расширений приложения появляется предупреждение о риске патча.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Во время задачи можно нажать «Отменить подписание». При ошибках «Повторить неудавшиеся» запустит повторно только эти файлы.",
    ],
    "pt": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "O login é salvo e verificado on-line ao iniciar. Se não for possível verificar, clique no ícone de atualizar à direita do cartão para tentar novamente.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "O cartão do IPA mostra o ícone do app e avisa sobre risco de patch quando extensões do app são detectadas.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Use “Cancelar assinatura” durante uma tarefa. Se houver falhas, “Tentar novamente os falhos” executa de novo apenas esses arquivos.",
    ],
    "it": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "L'accesso viene salvato e verificato online all'avvio. Se non è stato possibile verificarlo, fai clic sull'icona di aggiornamento a destra della scheda per riprovare.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "La scheda IPA mostra l'icona dell'app e avvisa del rischio di patch quando vengono rilevate estensioni dell'app.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Durante un’attività puoi usare «Annulla la firma». In caso di elementi falliti, «Riprova i falliti» esegue di nuovo solo quei file.",
    ],
    "ar": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "يتم حفظ تسجيل الدخول والتحقق منه عبر الإنترنت عند بدء التشغيل. إذا تعذر التحقق، فانقر على أيقونة التحديث في يمين البطاقة لإعادة المحاولة.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "تعرض بطاقة IPA أيقونة التطبيق وتحذر من خطر التعديل عند اكتشاف ملحقات للتطبيق.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "يمكنك استخدام «إلغاء التوقيع» أثناء تنفيذ مهمة. عند وجود عناصر فاشلة، يعيد «أعد محاولة العناصر الفاشلة» تشغيل هذه الملفات فقط.",
    ],
    "hi": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "साइन-इन सहेजा जाता है और ऐप शुरू होने पर ऑनलाइन सत्यापित किया जाता है। यदि सत्यापित नहीं हो सके, तो फिर से प्रयास करने के लिए कार्ड के दाईं ओर रीफ़्रेश आइकन पर क्लिक करें।",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "IPA कार्ड ऐप का आइकन दिखाता है और ऐप एक्सटेंशन मिलने पर पैच जोखिम की चेतावनी देता है।",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "कार्य चल रहा हो तो \"हस्ताक्षर रद्द करें\" दबा सकते हैं। असफल आइटम होने पर \"विफल आइटम फिर से आज़माएँ\" केवल वही फ़ाइलें दोबारा चलाता है।",
    ],
    "id": [
        "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.": "Login disimpan dan diverifikasi online saat aplikasi dimulai. Jika tidak dapat diverifikasi, klik ikon refresh di kanan kartu untuk mencoba lagi.",
        "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.": "Kartu IPA menampilkan ikon aplikasi dan memperingatkan risiko patch bila ekstensi aplikasi terdeteksi.",
        "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.": "Saat tugas berjalan, klik \"Batalkan penandatanganan\". Jika ada yang gagal, \"Coba lagi yang gagal\" hanya menjalankan ulang file tersebut.",
    ],
]

let auroraRetryVerificationTranslations: [String: [String: String]] = [
    "ja": ["Retry verification": "認証を再試行"],
    "ko": ["Retry verification": "인증 다시 시도"],
    "es": ["Retry verification": "Reintentar verificación"],
    "fr": ["Retry verification": "Réessayer la vérification"],
    "de": ["Retry verification": "Überprüfung erneut versuchen"],
    "ru": ["Retry verification": "Повторить проверку"],
    "pt": ["Retry verification": "Tentar novamente a verificação"],
    "it": ["Retry verification": "Riprova la verifica"],
    "ar": ["Retry verification": "إعادة محاولة التحقق"],
    "hi": ["Retry verification": "सत्यापन फिर से आज़माएँ"],
    "id": ["Retry verification": "Coba verifikasi lagi"],
]

let auroraSignControlTranslations: [String: [String: String]] = [
    "ja": [
        "Cancel signing": "署名をキャンセルする",
        "Cancelled": "キャンセル",
        "Contains app extensions · patching may fail": "アプリの拡張機能が含まれているため、パッチ適用が失敗する可能性があります",
        "Retry failed": "再試行に失敗しました",
        "Retry failed items": "失敗項目を再試行",
    ],
    "ko": [
        "Cancel signing": "서명 취소",
        "Cancelled": "취소",
        "Contains app extensions · patching may fail": "앱 확장 포함 · 패치가 실패할 수 있음",
        "Retry failed": "재시도 실패",
        "Retry failed items": "실패한 항목 다시 시도",
    ],
    "es": [
        "Cancel signing": "Cancelar firma",
        "Cancelled": "Cancelado",
        "Contains app extensions · patching may fail": "Contiene extensiones de aplicación · la aplicación de parches puede fallar",
        "Retry failed": "Reintentar falló",
        "Retry failed items": "Reintentar los fallidos",
    ],
    "fr": [
        "Cancel signing": "Annuler la signature",
        "Cancelled": "Annulé",
        "Contains app extensions · patching may fail": "Contient des extensions d'application · L'application des correctifs peut échouer",
        "Retry failed": "La nouvelle tentative a échoué",
        "Retry failed items": "Réessayer les éléments échoués",
    ],
    "de": [
        "Cancel signing": "Signieren abbrechen",
        "Cancelled": "Abgesagt",
        "Contains app extensions · patching may fail": "Enthält App-Erweiterungen. Das Patchen schlägt möglicherweise fehl",
        "Retry failed": "Wiederholungsversuch fehlgeschlagen",
        "Retry failed items": "Fehlgeschlagene erneut versuchen",
    ],
    "ru": [
        "Cancel signing": "Отменить подписание",
        "Cancelled": "Отменено",
        "Contains app extensions · patching may fail": "Содержит расширения приложений · установка исправлений может завершиться неудачно.",
        "Retry failed": "Повторная попытка не удалась",
        "Retry failed items": "Повторить неудавшиеся",
    ],
    "pt": [
        "Cancel signing": "Cancelar assinatura",
        "Cancelled": "Cancelado",
        "Contains app extensions · patching may fail": "Contém extensões de aplicativos · a correção pode falhar",
        "Retry failed": "Falha na nova tentativa",
        "Retry failed items": "Tentar novamente os falhos",
    ],
    "it": [
        "Cancel signing": "Annulla la firma",
        "Cancelled": "Annullato",
        "Contains app extensions · patching may fail": "Contiene estensioni dell'app · l'applicazione delle patch potrebbe non riuscire",
        "Retry failed": "Nuovo tentativo fallito",
        "Retry failed items": "Riprova i falliti",
    ],
    "ar": [
        "Cancel signing": "إلغاء التوقيع",
        "Cancelled": "تم الإلغاء",
        "Contains app extensions · patching may fail": "يحتوي على ملحقات التطبيق · قد يفشل التصحيح",
        "Retry failed": "فشلت إعادة المحاولة",
        "Retry failed items": "أعد محاولة العناصر الفاشلة",
    ],
    "hi": [
        "Cancel signing": "हस्ताक्षर रद्द करें",
        "Cancelled": "रद्द कर दिया गया",
        "Contains app extensions · patching may fail": "ऐप एक्सटेंशन शामिल हैं · पैचिंग विफल हो सकती है",
        "Retry failed": "पुनः प्रयास विफल रहा",
        "Retry failed items": "विफल आइटम फिर से आज़माएँ",
    ],
    "id": [
        "Cancel signing": "Batalkan penandatanganan",
        "Cancelled": "Dibatalkan",
        "Contains app extensions · patching may fail": "Berisi ekstensi aplikasi · patching mungkin gagal",
        "Retry failed": "Coba lagi gagal",
        "Retry failed items": "Coba lagi yang gagal",
    ],
]

let auroraLoginStateTranslations: [String: [String: String]] = [
    "ja": [
        "Verifying sign-in…": "サインインを確認しています…",
        "Signed in (couldn't verify)": "サインインしました (確認できませんでした)",
        "Sign-in expired": "サインインの有効期限が切れました",
    ],
    "ko": [
        "Verifying sign-in…": "로그인 확인 중…",
        "Signed in (couldn't verify)": "로그인됨(인증할 수 없음)",
        "Sign-in expired": "로그인이 만료되었습니다",
    ],
    "es": [
        "Verifying sign-in…": "Verificando el inicio de sesión...",
        "Signed in (couldn't verify)": "Iniciado sesión (no se pudo verificar)",
        "Sign-in expired": "El inicio de sesión expiró",
    ],
    "fr": [
        "Verifying sign-in…": "Vérification de la connexion…",
        "Signed in (couldn't verify)": "Connecté (impossible de vérifier)",
        "Sign-in expired": "Connexion expirée",
    ],
    "de": [
        "Verifying sign-in…": "Anmeldung wird überprüft…",
        "Signed in (couldn't verify)": "Angemeldet (konnte nicht bestätigt werden)",
        "Sign-in expired": "Anmeldung abgelaufen",
    ],
    "ru": [
        "Verifying sign-in…": "Проверка входа…",
        "Signed in (couldn't verify)": "Выполнен вход (не удалось проверить)",
        "Sign-in expired": "Срок действия входа истек",
    ],
    "pt": [
        "Verifying sign-in…": "Verificando login…",
        "Signed in (couldn't verify)": "Conectado (não foi possível verificar)",
        "Sign-in expired": "O login expirou",
    ],
    "it": [
        "Verifying sign-in…": "Verifica dell'accesso…",
        "Signed in (couldn't verify)": "Accesso effettuato (impossibile verificare)",
        "Sign-in expired": "Accesso scaduto",
    ],
    "ar": [
        "Verifying sign-in…": "جارٍ التحقق من تسجيل الدخول…",
        "Signed in (couldn't verify)": "تم تسجيل الدخول (تعذر التحقق)",
        "Sign-in expired": "انتهت صلاحية تسجيل الدخول",
    ],
    "hi": [
        "Verifying sign-in…": "साइन-इन सत्यापित किया जा रहा है...",
        "Signed in (couldn't verify)": "साइन इन किया गया (सत्यापित नहीं किया जा सका)",
        "Sign-in expired": "साइन-इन समाप्त हो गया",
    ],
    "id": [
        "Verifying sign-in…": "Memverifikasi masuk…",
        "Signed in (couldn't verify)": "Masuk (tidak dapat memverifikasi)",
        "Sign-in expired": "Masa masuk sudah habis",
    ],
]

let auroraKeychainTranslations: [String: [String: String]] = [
    "ja": [
        "Remember password (encrypted)": "パスワードを記憶する（暗号化）",
        "Your password is stored encrypted in the macOS Keychain.": "パスワードは macOS キーチェーンに暗号化して保存されます。",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "保存されたパスワードをキーチェーンから削除できませんでした。「パスワードを記憶する」を再びオンにしました。",
    ],
    "ko": [
        "Remember password (encrypted)": "비밀번호 기억(암호화됨)",
        "Your password is stored encrypted in the macOS Keychain.": "비밀번호는 macOS 키체인에 암호화되어 저장됩니다.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "저장된 비밀번호를 키체인에서 삭제하지 못했습니다. “비밀번호 기억”이 다시 켜졌습니다.",
    ],
    "es": [
        "Remember password (encrypted)": "Recordar contraseña (cifrada)",
        "Your password is stored encrypted in the macOS Keychain.": "La contraseña se guarda cifrada en el llavero de macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "No se pudo eliminar la contraseña guardada del llavero; «Recordar contraseña» se volvió a activar.",
    ],
    "fr": [
        "Remember password (encrypted)": "Mémoriser le mot de passe (chiffré)",
        "Your password is stored encrypted in the macOS Keychain.": "Le mot de passe est stocké chiffré dans le trousseau macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Impossible de supprimer le mot de passe enregistré du trousseau ; « Mémoriser le mot de passe » a été réactivé.",
    ],
    "de": [
        "Remember password (encrypted)": "Passwort merken (verschlüsselt)",
        "Your password is stored encrypted in the macOS Keychain.": "Das Passwort wird verschlüsselt im macOS-Schlüsselbund gespeichert.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Das gespeicherte Passwort konnte nicht aus dem Schlüsselbund gelöscht werden; „Passwort merken“ wurde wieder aktiviert.",
    ],
    "ru": [
        "Remember password (encrypted)": "Запомнить пароль (зашифровано)",
        "Your password is stored encrypted in the macOS Keychain.": "Пароль сохраняется в зашифрованном виде в связке ключей macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Не удалось удалить сохранённый пароль из связки ключей; «Запомнить пароль» снова включён.",
    ],
    "pt": [
        "Remember password (encrypted)": "Lembrar senha (criptografada)",
        "Your password is stored encrypted in the macOS Keychain.": "A senha é armazenada criptografada no Keychain do macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Não foi possível excluir a senha salva do Keychain; “Lembrar senha” foi reativado.",
    ],
    "it": [
        "Remember password (encrypted)": "Ricorda password (crittografata)",
        "Your password is stored encrypted in the macOS Keychain.": "La password viene salvata crittografata nel Portachiavi di macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Impossibile eliminare la password salvata dal Portachiavi; «Ricorda password» è stato riattivato.",
    ],
    "ar": [
        "Remember password (encrypted)": "تذكر كلمة المرور (مشفرة)",
        "Your password is stored encrypted in the macOS Keychain.": "يتم تخزين كلمة المرور مشفرة في سلسلة مفاتيح macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "تعذر حذف كلمة المرور المحفوظة من سلسلة المفاتيح؛ تمت إعادة تفعيل «تذكر كلمة المرور».",
    ],
    "hi": [
        "Remember password (encrypted)": "पासवर्ड याद रखें (एन्क्रिप्टेड)",
        "Your password is stored encrypted in the macOS Keychain.": "आपका पासवर्ड macOS कीचेन में एन्क्रिप्टेड रूप में संचित किया जाता है।",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "सहेजा गया पासवर्ड कीचेन से हटाया नहीं जा सका; “पासवर्ड याद रखें” फिर से चालू कर दिया गया।",
    ],
    "id": [
        "Remember password (encrypted)": "Ingat kata sandi (terenkripsi)",
        "Your password is stored encrypted in the macOS Keychain.": "Kata sandi Anda disimpan terenkripsi di Keychain macOS.",
        "Could not delete the saved password from the Keychain; Remember Password was turned back on.": "Kata sandi tersimpan tidak dapat dihapus dari Keychain; “Ingat kata sandi” diaktifkan kembali.",
    ],
]

let auroraFeatureTranslations: [String: [String: String]] = [
    "ja": [
        "Could not read the IPA's Info.plist — it may be damaged.": "IPA の Info.plist を読み取れませんでした。破損している可能性があります。",
        "Batch sign-only finished with errors.": "バッチ署名のみがエラーで終了しました。",
        "Could not connect to GitHub. Check your network and try again.": "GitHub に接続できませんでした。ネットワークを確認して、もう一度試してください。",
        "Could not read this IPA file.": "この IPA ファイルを読み取れませんでした。",
        "Couldn't check for updates. Please try again later.": "更新を確認できませんでした。後でもう一度試してください。",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub はリクエストのレート制限を行っています。後でもう一度試してください。",
        "GitHub rejected the request. Please try again later.": "GitHub はリクエストを拒否しました。後でもう一度試してください。",
        "No Info.plist found inside the IPA — it may not be a valid app.": "IPA 内に Info.plist が見つかりません - 有効なアプリではない可能性があります。",
        "IPA file not found.": "IPA ファイルが見つかりません。",
        "Remove from list": "リストから削除",
        "GitHub's server is temporarily unavailable. Please try again later.": "GitHub のサーバーが一時的に利用できなくなりました。後でもう一度試してください。",
        "Update check timed out. Check your network and try again.": "更新チェックがタイムアウトしました。ネットワークを確認して、もう一度試してください。",
        "This file is damaged or not a valid IPA file.": "この IPA ファイルは破損しているか、有効な IPA ファイルではありません。",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "更新を確認できませんでした (HTTP {{0}})。後でもう一度試してください。",
    ],
    "ko": [
        "Batch sign-only finished with errors.": "일괄 서명만 완료되었지만 오류가 발생했습니다.",
        "Could not read this IPA file.": "이 IPA 파일을 읽을 수 없습니다.",
        "Could not connect to GitHub. Check your network and try again.": "GitHub에 연결할 수 없습니다. 네트워크를 확인하고 다시 시도하세요.",
        "Could not read the IPA's Info.plist — it may be damaged.": "IPA의 Info.plist를 읽을 수 없습니다. 손상되었을 수 있습니다.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "업데이트를 확인할 수 없습니다(HTTP {{0}}). 나중에 다시 시도해 주세요.",
        "Couldn't check for updates. Please try again later.": "업데이트를 확인할 수 없습니다. 나중에 다시 시도해 주세요.",
        "GitHub's server is temporarily unavailable. Please try again later.": "GitHub 서버를 일시적으로 사용할 수 없습니다. 나중에 다시 시도해 주세요.",
        "GitHub rejected the request. Please try again later.": "GitHub가 요청을 거부했습니다. 나중에 다시 시도해 주세요.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub의 요청 속도가 제한되었습니다. 잠시 후 다시 시도하세요.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "IPA 내에 Info.plist가 없습니다. 유효한 앱이 아닐 수 있습니다.",
        "IPA file not found.": "IPA 파일을 찾을 수 없습니다.",
        "This file is damaged or not a valid IPA file.": "이 IPA 파일이 손상되었거나 유효한 IPA 파일이 아닙니다.",
        "Remove from list": "목록에서 제거",
        "Update check timed out. Check your network and try again.": "업데이트 확인 시간이 초과되었습니다. 네트워크를 확인하고 다시 시도하세요.",
    ],
    "es": [
        "Batch sign-only finished with errors.": "Firma por lotes finalizada con errores.",
        "Could not read the IPA's Info.plist — it may be damaged.": "No se pudo leer el archivo Info.plist de IPA; puede que esté dañado.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "No se pudieron buscar actualizaciones (HTTP {{0}}). Inténtelo de nuevo más tarde.",
        "Could not read this IPA file.": "No se pudo leer este archivo IPA.",
        "Couldn't check for updates. Please try again later.": "No se pudieron buscar actualizaciones. Inténtelo de nuevo más tarde.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub limita la tasa de solicitudes. Inténtelo de nuevo más tarde.",
        "Could not connect to GitHub. Check your network and try again.": "No se pudo conectar a GitHub. Verifique su red e inténtelo nuevamente.",
        "GitHub rejected the request. Please try again later.": "GitHub rechazó la solicitud. Inténtelo de nuevo más tarde.",
        "GitHub's server is temporarily unavailable. Please try again later.": "El servidor de GitHub no está disponible temporalmente. Inténtelo de nuevo más tarde.",
        "This file is damaged or not a valid IPA file.": "Este archivo IPA está dañado o no es un archivo IPA válido.",
        "Remove from list": "Eliminar de la lista",
        "IPA file not found.": "Archivo IPA no encontrado.",
        "Update check timed out. Check your network and try again.": "Se agotó el tiempo de espera para la verificación de actualización. Verifique su red e inténtelo nuevamente.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "No se encontró ningún archivo Info.plist dentro de la IPA; puede que no sea una aplicación válida.",
    ],
    "fr": [
        "Batch sign-only finished with errors.": "Signature par lots terminée avec des erreurs.",
        "Could not read the IPA's Info.plist — it may be damaged.": "Impossible de lire l'Info.plist de l'IPA : il est peut-être endommagé.",
        "Could not read this IPA file.": "Impossible de lire ce fichier IPA.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Impossible de vérifier les mises à jour (HTTP {{0}}). Veuillez réessayer plus tard.",
        "Could not connect to GitHub. Check your network and try again.": "Impossible de se connecter à GitHub. Vérifiez votre réseau et réessayez.",
        "GitHub rejected the request. Please try again later.": "GitHub a rejeté la demande. Veuillez réessayer plus tard.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub limite le débit des requêtes. Veuillez réessayer plus tard.",
        "GitHub's server is temporarily unavailable. Please try again later.": "Le serveur de GitHub est temporairement indisponible. Veuillez réessayer plus tard.",
        "Couldn't check for updates. Please try again later.": "Impossible de vérifier les mises à jour. Veuillez réessayer plus tard.",
        "IPA file not found.": "Fichier IPA introuvable.",
        "Remove from list": "Supprimer de la liste",
        "This file is damaged or not a valid IPA file.": "Ce fichier IPA est endommagé ou n'est pas un fichier IPA valide.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Aucun Info.plist trouvé dans l'IPA - ce n'est peut-être pas une application valide.",
        "Update check timed out. Check your network and try again.": "La vérification de la mise à jour a expiré. Vérifiez votre réseau et réessayez.",
    ],
    "de": [
        "Could not read the IPA's Info.plist — it may be damaged.": "Die Info.plist der IPA konnte nicht gelesen werden – sie ist möglicherweise beschädigt.",
        "Batch sign-only finished with errors.": "Batch-Signierung mit Fehlern abgeschlossen.",
        "Could not connect to GitHub. Check your network and try again.": "Es konnte keine Verbindung zu GitHub hergestellt werden. Überprüfen Sie Ihr Netzwerk und versuchen Sie es erneut.",
        "Could not read this IPA file.": "Diese IPA-Datei konnte nicht gelesen werden.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Es konnte nicht nach Updates gesucht werden (HTTP {{0}}). Bitte versuchen Sie es später noch einmal.",
        "Couldn't check for updates. Please try again later.": "Es konnte nicht nach Updates gesucht werden. Bitte versuchen Sie es später noch einmal.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub begrenzt Anfragen. Bitte versuchen Sie es später noch einmal.",
        "IPA file not found.": "IPA-Datei nicht gefunden.",
        "GitHub's server is temporarily unavailable. Please try again later.": "Der GitHub-Server ist vorübergehend nicht verfügbar. Bitte versuchen Sie es später noch einmal.",
        "GitHub rejected the request. Please try again later.": "GitHub lehnte die Anfrage ab. Bitte versuchen Sie es später noch einmal.",
        "Remove from list": "Aus Liste entfernen",
        "This file is damaged or not a valid IPA file.": "Diese IPA-Datei ist beschädigt oder keine gültige IPA-Datei.",
        "Update check timed out. Check your network and try again.": "Zeitüberschreitung beim Update-Check. Überprüfen Sie Ihr Netzwerk und versuchen Sie es erneut.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Im IPA wurde keine Info.plist gefunden – es handelt sich möglicherweise nicht um eine gültige App.",
    ],
    "ru": [
        "Batch sign-only finished with errors.": "Пакетная подпись завершена с ошибками.",
        "Could not read the IPA's Info.plist — it may be damaged.": "Не удалось прочитать Info.plist IPA — возможно, он поврежден.",
        "Could not read this IPA file.": "Не удалось прочитать этот файл IPA.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Не удалось проверить наличие обновлений (HTTP {{0}}). Пожалуйста, повторите попытку позже.",
        "Could not connect to GitHub. Check your network and try again.": "Не удалось подключиться к GitHub. Проверьте свою сеть и повторите попытку.",
        "Couldn't check for updates. Please try again later.": "Не удалось проверить наличие обновлений. Пожалуйста, повторите попытку позже.",
        "GitHub rejected the request. Please try again later.": "GitHub отклонил запрос. Пожалуйста, повторите попытку позже.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub ограничивает скорость запросов. Пожалуйста, повторите попытку позже.",
        "GitHub's server is temporarily unavailable. Please try again later.": "Сервер GitHub временно недоступен. Пожалуйста, повторите попытку позже.",
        "Remove from list": "Удалить из списка",
        "IPA file not found.": "IPA-файл не найден.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Внутри IPA не найден Info.plist — возможно, это недопустимое приложение.",
        "Update check timed out. Check your network and try again.": "Время проверки обновлений истекло. Проверьте свою сеть и повторите попытку.",
        "This file is damaged or not a valid IPA file.": "Этот IPA-файл поврежден или не является допустимым IPA-файлом.",
    ],
    "pt": [
        "Batch sign-only finished with errors.": "Assinatura em lote concluída com erros.",
        "Could not connect to GitHub. Check your network and try again.": "Não foi possível conectar-se ao GitHub. Verifique sua rede e tente novamente.",
        "Could not read this IPA file.": "Não foi possível ler este arquivo IPA.",
        "Could not read the IPA's Info.plist — it may be damaged.": "Não foi possível ler o Info.plist do IPA — ele pode estar danificado.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub limita solicitações de taxa. Por favor, tente novamente mais tarde.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Não foi possível verificar atualizações (HTTP {{0}}). Por favor, tente novamente mais tarde.",
        "Couldn't check for updates. Please try again later.": "Não foi possível verificar se há atualizações. Por favor, tente novamente mais tarde.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Nenhum Info.plist encontrado dentro do IPA – pode não ser um aplicativo válido.",
        "GitHub's server is temporarily unavailable. Please try again later.": "O servidor do GitHub está temporariamente indisponível. Por favor, tente novamente mais tarde.",
        "GitHub rejected the request. Please try again later.": "GitHub rejeitou a solicitação. Por favor, tente novamente mais tarde.",
        "IPA file not found.": "Arquivo IPA não encontrado.",
        "Update check timed out. Check your network and try again.": "A verificação de atualização expirou. Verifique sua rede e tente novamente.",
        "Remove from list": "Remover da lista",
        "This file is damaged or not a valid IPA file.": "Este arquivo IPA está danificado ou não é um arquivo IPA válido.",
    ],
    "it": [
        "Could not connect to GitHub. Check your network and try again.": "Impossibile connettersi a GitHub. Controlla la tua rete e riprova.",
        "Batch sign-only finished with errors.": "Firma batch terminata con errori.",
        "Could not read the IPA's Info.plist — it may be damaged.": "Impossibile leggere il file Info.plist dell'IPA: potrebbe essere danneggiato.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub limita la velocità delle richieste. Per favore riprova più tardi.",
        "Could not read this IPA file.": "Impossibile leggere questo file IPA.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Impossibile verificare la disponibilità di aggiornamenti (HTTP {{0}}). Per favore riprova più tardi.",
        "Couldn't check for updates. Please try again later.": "Impossibile verificare la presenza di aggiornamenti. Per favore riprova più tardi.",
        "IPA file not found.": "File IPA non trovato.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Nessun Info.plist trovato nell'IPA: potrebbe non essere un'app valida.",
        "GitHub rejected the request. Please try again later.": "GitHub ha rifiutato la richiesta. Per favore riprova più tardi.",
        "GitHub's server is temporarily unavailable. Please try again later.": "Il server di GitHub è temporaneamente non disponibile. Per favore riprova più tardi.",
        "Remove from list": "Rimuovi dall'elenco",
        "Update check timed out. Check your network and try again.": "Il controllo degli aggiornamenti è scaduto. Controlla la tua rete e riprova.",
        "This file is damaged or not a valid IPA file.": "Questo file IPA è danneggiato o non è un file IPA valido.",
    ],
    "ar": [
        "Batch sign-only finished with errors.": "انتهى توقيع الدفعة فقط مع وجود أخطاء.",
        "Could not read this IPA file.": "لا يمكن قراءة ملف IPA هذا.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "تعذر التحقق من وجود تحديثات (HTTP {{0}}). يرجى المحاولة مرة أخرى في وقت لاحق.",
        "Could not connect to GitHub. Check your network and try again.": "تعذر الاتصال بـ GitHub. تحقق من شبكتك وحاول مرة أخرى.",
        "Could not read the IPA's Info.plist — it may be damaged.": "تعذرت قراءة ملف Info.plist الخاص بـ IPA — ربما يكون تالفًا.",
        "GitHub rejected the request. Please try again later.": "رفض جيثب الطلب. يرجى المحاولة مرة أخرى في وقت لاحق.",
        "Couldn't check for updates. Please try again later.": "تعذر التحقق من وجود تحديثات. يرجى المحاولة مرة أخرى في وقت لاحق.",
        "GitHub is rate-limiting requests. Please try again later.": "يقيد GitHub معدل الطلبات. يرجى المحاولة لاحقًا.",
        "GitHub's server is temporarily unavailable. Please try again later.": "خادم GitHub غير متاح مؤقتًا. يرجى المحاولة مرة أخرى في وقت لاحق.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "لم يتم العثور على Info.plist داخل IPA - ربما لا يكون تطبيقًا صالحًا.",
        "IPA file not found.": "لم يتم العثور على ملف IPA.",
        "Update check timed out. Check your network and try again.": "انتهت مهلة التحقق من التحديث. تحقق من شبكتك وحاول مرة أخرى.",
        "Remove from list": "إزالة من القائمة",
        "This file is damaged or not a valid IPA file.": "ملف IPA هذا تالف أو ليس ملف IPA صالحًا.",
    ],
    "hi": [
        "Batch sign-only finished with errors.": "बैच साइन-ओनली त्रुटियों के साथ समाप्त हुआ।",
        "Could not read the IPA's Info.plist — it may be damaged.": "IPA की Info.plist नहीं पढ़ सका - यह क्षतिग्रस्त हो सकता है।",
        "Could not read this IPA file.": "इस IPA फ़ाइल को पढ़ा नहीं जा सका.",
        "Could not connect to GitHub. Check your network and try again.": "GitHub से कनेक्ट नहीं हो सका. अपना नेटवर्क जाँचें और पुनः प्रयास करें।",
        "Couldn't check for updates. Please try again later.": "अद्यतनों की जाँच नहीं की जा सकी. कृपया बाद में पुन: प्रयास करें।",
        "GitHub rejected the request. Please try again later.": "GitHub ने अनुरोध अस्वीकार कर दिया. कृपया बाद में पुन: प्रयास करें।",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub अनुरोधों की दर सीमित कर रहा है। कृपया बाद में पुनः प्रयास करें।",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "अपडेट की जांच नहीं की जा सकी (HTTP {{0}})। कृपया बाद में पुन: प्रयास करें।",
        "GitHub's server is temporarily unavailable. Please try again later.": "GitHub का सर्वर अस्थायी रूप से अनुपलब्ध है. कृपया बाद में पुन: प्रयास करें।",
        "IPA file not found.": "आईपीए फ़ाइल नहीं मिली.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "आईपीए के अंदर कोई Info.plist नहीं मिली - यह एक वैध ऐप नहीं हो सकता है।",
        "Remove from list": "सूची से हटाएँ",
        "This file is damaged or not a valid IPA file.": "यह IPA फ़ाइल क्षतिग्रस्त है या एक वैध IPA फ़ाइल नहीं है।",
        "Update check timed out. Check your network and try again.": "अद्यतन जांच का समय समाप्त हो गया. अपना नेटवर्क जाँचें और पुनः प्रयास करें।",
    ],
    "id": [
        "Batch sign-only finished with errors.": "Penandatanganan batch selesai dengan kesalahan.",
        "Could not connect to GitHub. Check your network and try again.": "Tidak dapat terhubung ke GitHub. Periksa jaringan Anda dan coba lagi.",
        "Could not read the IPA's Info.plist — it may be damaged.": "Tidak dapat membaca Info.plist IPA — mungkin rusak.",
        "GitHub is rate-limiting requests. Please try again later.": "GitHub membatasi laju permintaan. Silakan coba lagi nanti.",
        "Couldn't check for updates (HTTP {{0}}). Please try again later.": "Tidak dapat memeriksa pembaruan (HTTP {{0}}). Silakan coba lagi nanti.",
        "Could not read this IPA file.": "Tidak dapat membaca file IPA ini.",
        "Couldn't check for updates. Please try again later.": "Tidak dapat memeriksa pembaruan. Silakan coba lagi nanti.",
        "No Info.plist found inside the IPA — it may not be a valid app.": "Tidak ada Info.plist yang ditemukan di dalam IPA — ini mungkin bukan aplikasi yang valid.",
        "GitHub's server is temporarily unavailable. Please try again later.": "Server GitHub untuk sementara tidak tersedia. Silakan coba lagi nanti.",
        "GitHub rejected the request. Please try again later.": "GitHub menolak permintaan tersebut. Silakan coba lagi nanti.",
        "Remove from list": "Hapus dari daftar",
        "IPA file not found.": "Berkas IPA tidak ditemukan.",
        "This file is damaged or not a valid IPA file.": "File IPA ini rusak atau bukan file IPA yang valid.",
        "Update check timed out. Check your network and try again.": "Waktu pemeriksaan pembaruan telah habis. Periksa jaringan Anda dan coba lagi.",
    ],
]

let auroraCopyTranslations: [String: [String: String]] = [
    "ja": [
        "Copy password": "パスワードをコピー",
        "Copied ✓": "コピーしました ✓",
    ],
    "ko": [
        "Copy password": "비밀번호 복사",
        "Copied ✓": "복사됨 ✓",
    ],
    "es": [
        "Copy password": "Copiar contraseña",
        "Copied ✓": "Copiado ✓",
    ],
    "fr": [
        "Copy password": "Copier le mot de passe",
        "Copied ✓": "Copié ✓",
    ],
    "de": [
        "Copy password": "Passwort kopieren",
        "Copied ✓": "Kopiert ✓",
    ],
    "ru": [
        "Copy password": "Копировать пароль",
        "Copied ✓": "Скопировано ✓",
    ],
    "pt": [
        "Copy password": "Copiar senha",
        "Copied ✓": "Copiado ✓",
    ],
    "it": [
        "Copy password": "Copia password",
        "Copied ✓": "Copiato ✓",
    ],
    "ar": [
        "Copy password": "نسخ كلمة المرور",
        "Copied ✓": "تم النسخ ✓",
    ],
    "hi": [
        "Copy password": "पासवर्ड कॉपी करें",
        "Copied ✓": "कॉपी हो गया ✓",
    ],
    "id": [
        "Copy password": "Salin kata sandi",
        "Copied ✓": "Tersalin ✓",
    ],
]

let auroraDevExtraTranslations: [String: [String: String]] = [
    "ja": [
        "Simulate macOS below 26 (no Liquid Glass)": "macOS 26 未満をシミュレート（Liquid Glass を無効化）",
        "Restore Liquid Glass availability": "Liquid Glass を再び有効にする",
    ],
    "ko": [
        "Simulate macOS below 26 (no Liquid Glass)": "macOS 26 미만 시뮬레이션(Liquid Glass 비활성화)",
        "Restore Liquid Glass availability": "Liquid Glass 다시 사용",
    ],
    "es": [
        "Simulate macOS below 26 (no Liquid Glass)": "Simular macOS anterior a 26 (desactivar Liquid Glass)",
        "Restore Liquid Glass availability": "Restaurar disponibilidad de Liquid Glass",
    ],
    "fr": [
        "Simulate macOS below 26 (no Liquid Glass)": "Simuler macOS < 26 (désactiver Liquid Glass)",
        "Restore Liquid Glass availability": "Rétablir Liquid Glass",
    ],
    "de": [
        "Simulate macOS below 26 (no Liquid Glass)": "macOS unter 26 simulieren (Liquid Glass deaktivieren)",
        "Restore Liquid Glass availability": "Liquid Glass wieder verfügbar machen",
    ],
    "ru": [
        "Simulate macOS below 26 (no Liquid Glass)": "Имитировать macOS ниже 26 (отключить Liquid Glass)",
        "Restore Liquid Glass availability": "Восстановить доступность Liquid Glass",
    ],
    "pt": [
        "Simulate macOS below 26 (no Liquid Glass)": "Simular macOS anterior ao 26 (desativar Liquid Glass)",
        "Restore Liquid Glass availability": "Restaurar disponibilidade do Liquid Glass",
    ],
    "it": [
        "Simulate macOS below 26 (no Liquid Glass)": "Simula macOS precedente alla 26 (disattiva Liquid Glass)",
        "Restore Liquid Glass availability": "Ripristina disponibilità di Liquid Glass",
    ],
    "ar": [
        "Simulate macOS below 26 (no Liquid Glass)": "محاكاة macOS الأقدم من 26 (تعطيل Liquid Glass)",
        "Restore Liquid Glass availability": "استعادة توفر Liquid Glass",
    ],
    "hi": [
        "Simulate macOS below 26 (no Liquid Glass)": "macOS 26 से पुराना अनुकरण करें (Liquid Glass बंद करें)",
        "Restore Liquid Glass availability": "Liquid Glass उपलब्धता पुनः बहाल करें",
    ],
    "id": [
        "Simulate macOS below 26 (no Liquid Glass)": "Simulasikan macOS di bawah 26 (nonaktifkan Liquid Glass)",
        "Restore Liquid Glass availability": "Pulihkan ketersediaan Liquid Glass",
    ],
]

let auroraOnboardingTranslations: [String: [String: String]] = [
    "ja": [
        "If an update is interrupted": "アップデートが中断された場合",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "アップデート中に電源が切れたり、強制終了された場合は「Finder」→「アプリケーション」を開きます。\n\nAurora.app.old だけが見えて Aurora.app がない場合：Aurora.app.old を右クリック →「名称変更…」→ Aurora.app に変更して開きます。\n\n「ターミナル」で次を実行してもOKです：\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nAurora.app がまだある場合は、そのまま使って .old は無視してください。",
        "Pick an IPA & sign": "IPAを選んで署名する",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora は、自分の Apple ID を使用して .ipa ファイルに署名し、iPhone / iPad にインストールします。\n\nデバイスを接続します。iPhone / iPad を USB ケーブルで Mac に接続し、デバイスで [信頼] をタップします。\n\n接続すると、デバイス カードにその名前が表示され、サウンドが再生されます 🔔",
        "More features": "その他の機能",
        "Batch signing & multiple devices": "バッチ署名と複数のデバイス",
        "First launch of a self-signed app": "自分で署名したアプリの初回起動",
        "User Guide": "ユーザーガイド",
        "Confirm": "確認",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "バッチ: 複数の .ipa ファイルを一度にドロップするか、[追加…] をクリックしてさらに選択します。バッチ モードは署名のみで、1 つずつ署名します。\n\n複数のデバイス: 複数のデバイスが接続されている場合、デバイス カードはターゲットを選択するメニューになります。\n\n問題を報告するときは、ログの上にある [ログのコピー/ログのエクスポート] を使用します。",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": ".ipa を選択すると、カードにアプリ名、バージョン、バンドル ID、サイズ、最小 iOS が表示されます。\n\n[署名してインストール] をクリックし、アプリがログに正常にインストールされるまで待ちます。\n\n署名のみですか? 「署名のみ」をクリック → xxx-signed.ipa が作成され、Finder に表示されます。\n\n無料の署名の有効期間は 7 日間です。有効期限が切れる前に再署名し、アプリを削除しないでください。",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "パッチ: IPA → パッチ…を選択して、その表示名、バンドル ID、またはアイコンを変更します。一部のアプリはパッチ適用後に機能しなくなる可能性があります。\n\n設定では、言語、外観、液体ガラス、署名専用フォルダーを変更し、アップデートを確認できます。\n\n設定の下部にあるバージョンを 10 回クリックして、開発者ページのロックを解除します (パスワード: auroradeveloppermode)。",
    ],
    "ko": [
        "If an update is interrupted": "업데이트가 중단되었다면?",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "업데이트 중에 전원이 꺼지거나 강제 종료된 경우 「Finder」→「응용 프로그램」을 엽니다.\n\nAurora.app.old만 보이고 Aurora.app이 없다면: Aurora.app.old를 오른쪽 클릭 →「이름 변경…」→ Aurora.app으로 바꾸고 엽니다.\n\n「터미널」에서 다음을 실행해도 됩니다:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nAurora.app이 아직 있으면 그대로 사용하고 .old는 무시하세요.",
        "More features": "더 많은 기능",
        "Pick an IPA & sign": "IPA 선택 및 서명",
        "First launch of a self-signed app": "직접 서명한 앱의 첫 실행",
        "Batch signing & multiple devices": "일괄 서명 및 여러 장치",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora는 귀하의 Apple ID로 .ipa 파일에 서명하고 iPhone/iPad에 설치합니다.\n\n기기를 연결합니다. USB 케이블을 사용하여 iPhone/iPad를 Mac에 연결한 다음 기기에서 신뢰를 탭합니다.\n\n연결되면 기기 카드에 이름이 표시되고 사운드가 재생됩니다 🔔",
        "User Guide": "사용 설명서",
        "Confirm": "확인",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "패치: IPA → 패치…를 선택하여 표시 이름, 번들 ID 또는 아이콘을 변경합니다. 패치 후 일부 앱이 중단될 수 있습니다.\n\n설정을 사용하면 언어, 모양, Liquid Glass, 서명 전용 폴더를 변경하고 업데이트를 확인할 수 있습니다.\n\n개발자 페이지의 잠금을 해제하려면 설정 하단에 있는 버전을 10번 클릭하세요. 비밀번호: auroradeveloppermode.",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "일괄 처리: 여러 개의 .ipa 파일을 한 번에 끌어다 놓거나 추가…를 클릭하여 더 많은 파일을 선택합니다. 배치 모드는 서명 전용이며 하나씩 서명합니다.\n\n여러 장치: 여러 대가 연결된 경우 장치 카드는 대상을 선택하는 메뉴가 됩니다.\n\n문제를 보고할 때 로그 위의 로그 복사/로그 내보내기…를 사용하세요.",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": ".ipa를 선택하면 카드에 앱 이름, 버전, 번들 ID, 크기 및 최소 iOS가 표시됩니다.\n\n서명 및 설치를 클릭하고 로그에서 앱이 성공적으로 설치될 때까지 기다립니다.\n\n서명만 하시겠습니까? 서명만 클릭 → xxx-signed.ipa를 생성하고 Finder에 표시합니다.\n\n무료 서명은 7일 동안 지속됩니다. 만료되기 전에 다시 서명하고 앱을 삭제하지 마세요.",
    ],
    "es": [
        "If an update is interrupted": "¿Se interrumpió la actualización?",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Si se corta la luz o se fuerza el cierre durante la actualización, abre Finder → Aplicaciones.\n\nSi solo ves Aurora.app.old y no Aurora.app: haz clic derecho en Aurora.app.old → Renombrar…, cámbialo a Aurora.app y ábrelo.\n\nTambién puedes abrir Terminal y ejecutar:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nSi Aurora.app sigue ahí, úsalo y no te preocupes por .old.",
        "More features": "Más funciones",
        "First launch of a self-signed app": "Primer inicio de una app firmada por ti",
        "Pick an IPA & sign": "Elige una IPA y firma",
        "Batch signing & multiple devices": "Firma por lotes y múltiples dispositivos",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Después de elegir un .ipa, la tarjeta muestra el nombre de la aplicación, la versión, el ID del paquete, el tamaño y el iOS mínimo.\n\nHaga clic en Firmar e instalar y espere a que la aplicación se instale correctamente en el registro.\n\n¿Solo firmar? Haga clic en Firmar únicamente → crea xxx-signed.ipa y lo muestra en Finder.\n\nUna firma gratuita dura 7 días; vuelva a firmar antes de que caduque y no elimine la aplicación.",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Lote: suelte varios archivos .ipa a la vez o haga clic en Agregar... para seleccionar más. El modo por lotes es de solo firma y los firma uno por uno.\n\nMúltiples dispositivos: con varios conectados, la tarjeta del Dispositivo se convierte en un menú donde usted elige el destino.\n\nUtilice Copiar registro/Exportar registro… encima del registro cuando informe un problema.",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Parche: seleccione una IPA → Parche… para cambiar su nombre para mostrar, ID de paquete o ícono. Algunas aplicaciones pueden fallar después de aplicar el parche.\n\nLa configuración le permite cambiar el idioma, la apariencia, Liquid Glass, la carpeta de solo firma y buscar actualizaciones.\n\nHaga clic en la versión en la parte inferior de Configuración 10 veces para desbloquear la página del desarrollador; contraseña: auroradeveloppermode.",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora firma archivos .ipa con su propio ID de Apple y los instala en su iPhone/iPad.\n\nConecte su dispositivo: conecte su iPhone/iPad a la Mac con un cable USB, luego toque Confiar en el dispositivo.\n\nCuando se conecta, la tarjeta del dispositivo muestra su nombre y se reproduce un sonido 🔔",
        "User Guide": "Guía del usuario",
        "Confirm": "Confirmar",
    ],
    "fr": [
        "If an update is interrupted": "Si la mise à jour est interrompue",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Si une coupure de courant ou un arrêt forcé survient pendant la mise à jour, ouvrez le Finder → Applications.\n\nSi vous ne voyez que Aurora.app.old et pas Aurora.app : faites un clic droit sur Aurora.app.old → Renommer…, renommez-le en Aurora.app, puis ouvrez-le.\n\nVous pouvez aussi ouvrir le Terminal et exécuter :\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nSi Aurora.app est toujours là, utilisez-le et ignorez .old.",
        "Batch signing & multiple devices": "Signature par lots et plusieurs appareils",
        "More features": "Plus de fonctionnalités",
        "Pick an IPA & sign": "Choisissez une IPA et signez",
        "First launch of a self-signed app": "Premier lancement d’une app signée par vous",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora signe les fichiers .ipa avec votre propre identifiant Apple et les installe sur votre iPhone/iPad.\n\nConnectez votre appareil : branchez votre iPhone/iPad au Mac avec un câble USB, puis appuyez sur Faire confiance sur l'appareil.\n\nLorsqu'il se connecte, la carte de l'appareil affiche son nom et un son est émis 🔔",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Après avoir choisi un .ipa, la carte affiche le nom de l'application, la version, l'ID du bundle, la taille et l'iOS minimum.\n\nCliquez sur Signer et installer et attendez que l'application soit installée avec succès dans le journal.\n\nSigner uniquement ? Cliquez sur Signer uniquement → crée xxx-signed.ipa et l'affiche dans le Finder.\n\nUne signature gratuite dure 7 jours : signez à nouveau avant son expiration et ne supprimez pas l'application.",
        "User Guide": "Guide de l'utilisateur",
        "Confirm": "Confirmer",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Lot : déposez plusieurs fichiers .ipa à la fois ou cliquez sur Ajouter… pour en sélectionner d'autres. Le mode batch est en mode signature uniquement et les signe un par un.\n\nPlusieurs appareils : avec plusieurs connectés, la fiche Appareil devient un menu dans lequel vous choisissez la cible.\n\nUtilisez Copier le journal / Exporter le journal… au-dessus du journal pour signaler un problème.",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Patch : sélectionnez une IPA → Patch… pour modifier son nom d'affichage, son ID de bundle ou son icône. Certaines applications peuvent tomber en panne après l'application du correctif.\n\nLes paramètres vous permettent de modifier la langue, l'apparence, Liquid Glass, le dossier de signature uniquement et de vérifier les mises à jour.\n\nCliquez 10 fois sur la version en bas des paramètres pour déverrouiller la page Développeur — mot de passe : auroradeveloppermode.",
    ],
    "de": [
        "If an update is interrupted": "Wenn ein Update unterbrochen wird",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Wenn während des Updates der Strom ausfällt oder es gewaltsam beendet wird, öffne Finder → Programme.\n\nWenn du nur Aurora.app.old siehst und kein Aurora.app: Aurora.app.old mit Rechtsklick anklicken → Umbenennen… → in Aurora.app umbenennen und öffnen.\n\nAlternativ Terminal öffnen und ausführen:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nWenn Aurora.app noch da ist, benutze es einfach und ignoriere .old.",
        "More features": "Weitere Funktionen",
        "First launch of a self-signed app": "Erster Start einer selbst signierten App",
        "Batch signing & multiple devices": "Batch-Signierung und mehrere Geräte",
        "Pick an IPA & sign": "Wählen Sie ein IPA und signieren",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora signiert .ipa-Dateien mit Ihrer eigenen Apple-ID und installiert sie auf Ihrem iPhone/iPad.\n\nVerbinden Sie Ihr Gerät: Schließen Sie Ihr iPhone/iPad mit einem USB-Kabel an den Mac an und tippen Sie dann auf dem Gerät auf „Vertrauen“.\n\nWenn die Verbindung hergestellt wird, zeigt die Gerätekarte ihren Namen an und es ertönt ein Ton 🔔",
        "User Guide": "Benutzerhandbuch",
        "Confirm": "Bestätigen",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Nachdem Sie eine IPA-Datei ausgewählt haben, werden auf der Karte der App-Name, die Version, die Bundle-ID, die Größe und das Mindest-iOS angezeigt.\n\nKlicken Sie auf „Signieren und installieren“ und warten Sie, bis die App im Protokoll erfolgreich installiert wurde.\n\nNur signieren? Klicken Sie auf „Nur signieren“ → erstellt xxx-signed.ipa und zeigt es im Finder an.\n\nEine kostenlose Signatur ist 7 Tage gültig – signieren Sie vor Ablauf erneut und löschen Sie die App nicht.",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Stapelverarbeitung: Legen Sie mehrere .ipa-Dateien gleichzeitig ab oder klicken Sie auf „Hinzufügen…“, um weitere auszuwählen. Der Batch-Modus ist nur signieren und signiert sie einzeln.\n\nMehrere Geräte: Wenn mehrere Geräte verbunden sind, wird die Gerätekarte zu einem Menü, in dem Sie das Ziel auswählen.\n\nVerwenden Sie Protokoll kopieren/Protokoll exportieren… über dem Protokoll, wenn Sie ein Problem melden.",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Patch: Wählen Sie einen IPA → Patch… aus, um dessen Anzeigenamen, Bundle-ID oder Symbol zu ändern. Einige Apps funktionieren nach dem Patchen möglicherweise nicht mehr.\n\nMit den Einstellungen können Sie die Sprache, das Erscheinungsbild, Liquid Glass und den Nur-Sign-Ordner ändern und nach Updates suchen.\n\nKlicken Sie zehnmal auf die Version unten in den Einstellungen, um die Entwicklerseite zu entsperren – Passwort: auroradeveloppermode.",
    ],
    "ru": [
        "If an update is interrupted": "Если обновление прервалось",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Если во время обновления пропало питание или процесс был принудительно завершён, откройте Finder → Программы.\n\nЕсли виден только Aurora.app.old и нет Aurora.app: нажмите на Aurora.app.old правой кнопкой → «Переименовать…», измените имя на Aurora.app и откройте.\n\nМожно также открыть Терминал и выполнить:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nЕсли Aurora.app на месте, просто пользуйтесь им, а .old не трогайте.",
        "Pick an IPA & sign": "Выберите IPA и подпишите",
        "More features": "Дополнительные возможности",
        "First launch of a self-signed app": "Первый запуск самостоятельно подписанного приложения",
        "Batch signing & multiple devices": "Пакетное подписание и несколько устройств",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora подписывает файлы .ipa вашим собственным Apple ID и устанавливает их на ваш iPhone/iPad.\n\nПодключите устройство: подключите iPhone/iPad к Mac с помощью USB-кабеля, затем нажмите «Доверять» на устройстве.\n\nПри подключении на карточке устройства отображается его имя и воспроизводится звук 🔔",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "После выбора .ipa на карточке отображаются имя приложения, версия, идентификатор пакета, размер и минимальная версия iOS.\n\nНажмите «Подписать и установить» и дождитесь, пока приложение будет успешно установлено в журнале.\n\nТолько подписать? Нажмите «Только подписать» → создаст файл xxx-signed.ipa и отобразит его в Finder.\n\nБесплатная подпись действует 7 дней — подпишите повторно, пока срок ее действия не истечет, и не удаляйте приложение.",
        "User Guide": "Руководство пользователя",
        "Confirm": "Подтвердить",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Пакетная обработка: перетащите несколько файлов .ipa одновременно или нажмите «Добавить…», чтобы выбрать больше. Пакетный режим предназначен только для подписи и подписывает их одно за другим.\n\nНесколько устройств: если подключено несколько устройств, карточка устройства становится меню, в котором вы выбираете цель.\n\nИспользуйте Копировать журнал / Экспортировать журнал... над журналом, когда сообщаете о проблеме.",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Патч: выберите IPA → Патч…, чтобы изменить его отображаемое имя, идентификатор пакета или значок. Некоторые приложения могут не работать после установки исправлений.\n\nНастройки позволяют изменить язык, внешний вид, Liquid Glass, папку, доступную только для подписи, а также проверить наличие обновлений.\n\nНажмите версию в нижней части настроек 10 раз, чтобы разблокировать страницу разработчика — пароль: auroradeveloppermode.",
    ],
    "pt": [
        "If an update is interrupted": "Se a atualização for interrompida",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Se houver falta de energia ou o encerramento forçado durante a atualização, abra o Finder → Aplicativos.\n\nSe aparecer apenas Aurora.app.old e não Aurora.app: clique com o botão direito em Aurora.app.old → Renomear…, mude para Aurora.app e abra.\n\nTambém pode abrir o Terminal e executar:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nSe Aurora.app ainda estiver lá, use-o normalmente e ignore o .old.",
        "Pick an IPA & sign": "Escolha um IPA e assine",
        "More features": "Mais recursos",
        "Batch signing & multiple devices": "Assinatura em lote e vários dispositivos",
        "First launch of a self-signed app": "Primeira abertura de um app assinado por você",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora assina arquivos .ipa com seu próprio ID Apple e os instala em seu iPhone/iPad.\n\nConecte seu dispositivo: conecte seu iPhone/iPad ao Mac com um cabo USB e toque em Confiar no dispositivo.\n\nQuando ele se conecta, o cartão do dispositivo mostra seu nome e um som é reproduzido 🔔",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Depois de escolher um .ipa, o cartão mostra o nome do aplicativo, versão, ID do pacote, tamanho e iOS mínimo.\n\nClique em Assinar e instalar e aguarde o aplicativo ser instalado com sucesso no log.\n\nSó assinar? Clique em Somente assinar → cria xxx-signed.ipa e o revela no Finder.\n\nUma assinatura gratuita dura sete dias. Assine novamente antes que expire e não exclua o aplicativo.",
        "User Guide": "Guia do usuário",
        "Confirm": "Confirmar",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Lote: solte vários arquivos .ipa de uma vez ou clique em Adicionar… para escolher mais. O modo em lote é somente de assinatura e os assina um por um.\n\nVários dispositivos: com vários dispositivos conectados, o cartão Dispositivo se torna um menu onde você escolhe o alvo.\n\nUse Copiar registro / Exportar registro… acima do registro ao relatar um problema.",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Patch: selecione um IPA → Patch… para alterar seu nome de exibição, ID do pacote ou ícone. Alguns apps podem falhar após a aplicação do patch.\n\nAs configurações permitem alterar o idioma, a aparência, o Liquid Glass, a pasta somente para assinatura e verificar se há atualizações.\n\nClique na versão na parte inferior das Configurações 10 vezes para desbloquear a página do desenvolvedor. Senha: auroradeveloppermode.",
    ],
    "it": [
        "If an update is interrupted": "Se l'aggiornamento si interrompe",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Se durante l'aggiornamento manca la corrente o viene forzata la chiusura, apri Finder → Applicazioni.\n\nSe vedi solo Aurora.app.old e non Aurora.app: fai clic destro su Aurora.app.old → Rinomina…, rinominalo in Aurora.app e aprilo.\n\nPuoi anche aprire Terminale ed eseguire:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nSe Aurora.app c'è ancora, usalo e ignora .old.",
        "More features": "Più funzionalità",
        "Batch signing & multiple devices": "Firma batch e dispositivi multipli",
        "First launch of a self-signed app": "Primo avvio di un'app firmata da te",
        "Pick an IPA & sign": "Scegli un IPA e firma",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Dopo aver scelto un file .ipa, la scheda mostra il nome dell'app, la versione, l'ID del pacchetto, le dimensioni e l'iOS minimo.\n\nFai clic su Firma e installa e attendi che l'app venga installata correttamente nel registro.\n\nSolo firmare? Fai clic su Solo firma → crea xxx-signed.ipa e lo rivela nel Finder.\n\nUna firma gratuita dura 7 giorni: firma nuovamente prima della scadenza e non eliminare l'app.",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora firma i file .ipa con il tuo ID Apple e li installa sul tuo iPhone/iPad.\n\nCollega il tuo dispositivo: collega il tuo iPhone/iPad al Mac con un cavo USB, quindi tocca Trust sul dispositivo.\n\nQuando si connette, la scheda Dispositivo mostra il suo nome e viene riprodotto un suono 🔔",
        "Confirm": "Conferma",
        "User Guide": "Guida per l'utente",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Patch: selezionare un IPA → Patch… per modificarne il nome visualizzato, l'ID pacchetto o l'icona. Alcune app potrebbero rompersi dopo l'applicazione delle patch.\n\nLe impostazioni ti consentono di modificare la lingua, l'aspetto, il vetro liquido, la cartella di sola firma e controllare gli aggiornamenti.\n\nFai clic sulla versione nella parte inferiore delle Impostazioni 10 volte per sbloccare la pagina dello sviluppatore: password: auroradeveloppermode.",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Batch: rilascia più file .ipa contemporaneamente o fai clic su Aggiungi... per sceglierne altri. La modalità batch è di sola firma e li firma uno per uno.\n\nDispositivi multipli: con diversi dispositivi collegati, la scheda Dispositivo diventa un menu in cui si sceglie la destinazione.\n\nUtilizza Copia registro/Esporta registro... sopra il registro quando si segnala un problema.",
    ],
    "ar": [
        "If an update is interrupted": "ماذا تفعل إذا انقطع التحديث؟",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "إذا انقطعت الكهرباء أو أُغلقت العملية قسريًا أثناء التحديث، افتح Finder ← التطبيقات.\n\nإذا رأيت Aurora.app.old فقط ولا يوجد Aurora.app: انقر بزر الفأرة الأيمن على Aurora.app.old ← إعادة تسمية…، غيّره إلى Aurora.app ثم افتحه.\n\nيمكنك أيضًا فتح Terminal وتشغيل:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nإذا كان Aurora.app موجودًا، استخدمه وتجاهل .old.",
        "Batch signing & multiple devices": "توقيع الدفعة وأجهزة متعددة",
        "Pick an IPA & sign": "اختر IPA وقم بالتوقيع",
        "More features": "المزيد من الميزات",
        "First launch of a self-signed app": "أول تشغيل لتطبيق موقّع منك",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "الدفعة: قم بإسقاط عدة ملفات .ipa مرة واحدة، أو انقر فوق \"إضافة\" لاختيار المزيد. الوضع الدفعي للتوقيع فقط ويوقّعها واحداً تلو الآخر.\n\nأجهزة متعددة: مع اتصال عدة أجهزة، تصبح بطاقة الجهاز قائمة حيث تختار الهدف.\n\nاستخدم «نسخ السجل» / «تصدير السجل...» أعلى السجل عند الإبلاغ عن مشكلة.",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "تقوم Aurora بتوقيع ملفات ‎.ipa باستخدام معرف Apple الخاص بك وتثبيتها على جهاز iPhone / iPad الخاص بك.\n\nقم بتوصيل جهازك: قم بتوصيل جهاز iPhone / iPad بجهاز Mac باستخدام كابل USB، ثم اضغط على \"الوثوق\" على الجهاز.\n\nعند الاتصال، تعرض بطاقة الجهاز اسمها ويتم تشغيل صوت 🔔",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "بعد اختيار .ipa، تعرض البطاقة اسم التطبيق وإصداره ومعرف الحزمة وحجمه والحد الأدنى لنظام التشغيل iOS.\n\nانقر فوق «التوقيع والتثبيت» وانتظر حتى يتم تثبيت التطبيق بنجاح في السجل.\n\nهل تريد التوقيع فقط؟ انقر على «التوقيع فقط» → إنشاء xxx-signed.ipa وإظهاره في Finder.\n\nيستمر التوقيع المجاني لمدة 7 أيام - أعد التوقيع قبل انتهاء صلاحيته، ولا تحذف التطبيق.",
        "Confirm": "تأكيد",
        "User Guide": "دليل المستخدم",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "تعديل: حدد IPA → تعديل... لتغيير اسم العرض أو معرف الحزمة أو الرمز الخاص به. قد تتعطل بعض التطبيقات بعد التصحيح.\n\nتتيح لك الإعدادات تغيير اللغة والمظهر وLiquid Glass ومجلد التوقيع فقط والتحقق من وجود تحديثات.\n\nانقر فوق الإصدار الموجود أسفل الإعدادات 10 مرات لإلغاء قفل صفحة المطور - كلمة المرور: auroradeveloppermode.",
    ],
    "hi": [
        "If an update is interrupted": "अपडेट बीच में रुक गया हो तो?",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "अगर अपडेट के दौरान बिजली चली जाए या उसे ज़बरदस्ती बंद किया गया हो, तो Finder → Applications खोलें।\n\nअगर सिर्फ़ Aurora.app.old दिखे और Aurora.app न हो: Aurora.app.old पर राइट क्लिक करें → Rename… → उसे Aurora.app करें और खोलें।\n\nआप Terminal खोलकर यह भी चला सकते हैं:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nअगर Aurora.app अभी भी मौजूद है, तो उसी का उपयोग करें और .old को छोड़ दें।",
        "More features": "अधिक सुविधाएँ",
        "Pick an IPA & sign": "एक आईपीए चुनें और हस्ताक्षर करें",
        "Batch signing & multiple devices": "बैच हस्ताक्षर और एकाधिक डिवाइस",
        "First launch of a self-signed app": "स्वयं-हस्ताक्षरित ऐप का पहला लॉन्च",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "ऑरोरा आपकी स्वयं की ऐप्पल आईडी के साथ .ipa फ़ाइलों पर हस्ताक्षर करता है और उन्हें आपके आईफोन/आईपैड पर इंस्टॉल करता है।\n\nअपने डिवाइस को कनेक्ट करें: अपने आईफोन/आईपैड को यूएसबी केबल के साथ मैक में प्लग करें, फिर डिवाइस पर ट्रस्ट टैप करें।\n\nजब यह कनेक्ट होता है, तो डिवाइस कार्ड अपना नाम दिखाता है और एक ध्वनि बजती है 🔔",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "बैच: एक साथ कई .ipa फ़ाइलें छोड़ें, या अधिक चुनने के लिए Add… पर क्लिक करें। बैच मोड केवल साइन-ओनली है और उन्हें एक-एक करके साइन करता है।\n\nएकाधिक डिवाइस: कई डिवाइस कनेक्ट होने पर, डिवाइस कार्ड एक मेनू बन जाता है जहां आप लक्ष्य चुनते हैं।\n\nकिसी समस्या की रिपोर्ट करते समय लॉग के ऊपर कॉपी लॉग / एक्सपोर्ट लॉग... का उपयोग करें।",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": ".ipa चुनने के बाद, कार्ड ऐप का नाम, संस्करण, बंडल आईडी, आकार और न्यूनतम iOS दिखाता है।\n\nसाइन एंड इंस्टॉल पर क्लिक करें और लॉग में ऐप के सफलतापूर्वक इंस्टॉल होने की प्रतीक्षा करें।\n\nकेवल साइन करें? केवल साइन पर क्लिक करें → xxx-signed.ipa बनाता है और इसे फाइंडर में प्रकट करता है।\n\nएक निःशुल्क हस्ताक्षर 7 दिनों तक चलता है - समाप्त होने से पहले पुनः हस्ताक्षर करें, और ऐप को न हटाएं।",
        "Confirm": "पुष्टि करें",
        "User Guide": "उपयोगकर्ता गाइड",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "पैच: इसका प्रदर्शन नाम, बंडल आईडी या आइकन बदलने के लिए आईपीए → पैच… का चयन करें। पैचिंग के बाद कुछ ऐप्स खराब हो सकते हैं।\n\nसेटिंग्स आपको भाषा, उपस्थिति, लिक्विड ग्लास, साइन-ओनली फ़ोल्डर बदलने और अपडेट की जांच करने देती है।\n\nडेवलपर पेज को अनलॉक करने के लिए सेटिंग्स के नीचे संस्करण पर 10 बार क्लिक करें - पासवर्ड: auroradeveloppermode।",
    ],
    "id": [
        "If an update is interrupted": "Jika pembaruan terputus?",
        "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.": "Jika listrik padam atau update dipaksa berhenti, buka Finder → Applications.\n\nJika hanya muncul Aurora.app.old dan tidak ada Aurora.app: klik kanan Aurora.app.old → Ganti Nama…, ubah menjadi Aurora.app, lalu buka.\n\nAnda juga bisa membuka Terminal dan menjalankan:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nJika Aurora.app masih ada, gunakan saja dan abaikan .old.",
        "More features": "Fitur lainnya",
        "Pick an IPA & sign": "Pilih IPA & tanda tangani",
        "Batch signing & multiple devices": "Penandatanganan batch & beberapa perangkat",
        "First launch of a self-signed app": "Peluncuran pertama aplikasi yang ditandatangani sendiri",
        "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.": "Batch: letakkan beberapa file .ipa sekaligus, atau klik Tambah… untuk memilih lebih banyak. Mode batch bersifat hanya tanda tangan dan menandatanganinya satu per satu.\n\nBeberapa perangkat: dengan beberapa perangkat terhubung, kartu Perangkat menjadi menu tempat Anda memilih target.\n\nGunakan Salin log / Ekspor log… di atas log saat melaporkan masalah.",
        "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔": "Aurora menandatangani file .ipa dengan ID Apple Anda sendiri dan menginstalnya di iPhone / iPad Anda.\n\nHubungkan perangkat Anda: colokkan iPhone / iPad Anda ke Mac dengan kabel USB, lalu ketuk Percayai pada perangkat.\n\nSaat terhubung, kartu Perangkat menampilkan namanya dan suara diputar 🔔",
        "User Guide": "Panduan Pengguna",
        "Confirm": "Konfirmasi",
        "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.": "Patch: pilih IPA → Patch… untuk mengubah nama tampilan, ID Paket, atau ikonnya. Beberapa aplikasi mungkin rusak setelah dipatch.\n\nPengaturan memungkinkan Anda mengubah bahasa, tampilan, Liquid Glass, folder sign-only, dan memeriksa pembaruan.\n\nKlik versi di bagian bawah Pengaturan 10 kali untuk membuka kunci halaman Pengembang — kata sandi: auroradeveloppermode.",
        "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.": "Setelah memilih .ipa, kartu akan menampilkan nama aplikasi, versi, ID Paket, ukuran, dan iOS minimum.\n\nKlik Tanda tangani & pasang dan tunggu hingga Aplikasi berhasil diinstal di log.\n\nHanya tanda tangan? Klik Tanda tangani saja → buat xxx-signed.ipa dan tampilkan di Finder.\n\nTanda tangan gratis berlaku selama 7 hari — tanda tangan ulang sebelum habis masa berlakunya, dan jangan hapus aplikasi.",
    ],
]

let auroraZhHKTranslations: [String: String] = [
    "\n== 模拟多设备连接（3 台）==\n": "\n== 模擬多設備連接（3 台）==\n",
    "\n== 模拟插入设备（测试）==\niPad (UDID: SIMULATED)\n": "\n== 模擬插入設備（測試）==\niPad (UDID: SIMULATED)\n",
    "\n== 登录 \\(email) ==\n": "\n== 登錄 \\(email) ==\n",
    "\n== 签名安装 {{0}} ==\n": "\n== 簽名安裝 {{0}} ==\n",
    "\n先点「登录 Apple ID」.\n": "\n先點「登錄 Apple ID」.\n",
    "\n先选一个 .ipa 文件。\n": "\n先選一個 .ipa 文件。\n",
    "\n安装失败（退出码 {{0}}）。\n": "\n安裝失敗（退出碼 {{0}}）。\n",
    "\n安装成功 ✅\n": "\n安裝成功 ✅\n",
    "\n提示：首次打开若提示「需要启用开发者模式」，\n请到 设置 → 隐私与安全性 → 开发者模式 打开并重启。\n": "\n提示：首次打開若提示「需要啓用開發者模式」，\n請到 設置 → 隱私與安全性 → 開發者模式 打開並重啓。\n",
    "\n登录失败（退出码 {{0}}）。\n": "\n登錄失敗（退出碼 {{0}}）。\n",
    "\n登录成功。\n": "\n登錄成功。\n",
    " 成功": " 成功",
    "6 位验证码": "6 位驗證碼",
    "== 仅签名 {{0}} ==": "== 僅簽名 {{0}} ==",
    "== 批量仅签名：{{0}} 个 IPA ==": "== 批量僅簽名：{{0}} 個 IPA ==",
    "== 模拟仅签名 ==": "== 模擬僅簽名 ==",
    "== 模拟批量仅签名：{{0}} 个 IPA ==": "== 模擬批量僅簽名：{{0}} 個 IPA ==",
    "== 模拟登录（测试）==": "== 模擬登錄（測試）==",
    "== 模拟签名 ==": "== 模擬簽名 ==",
    "Anisette 服务器（一般不用改，保持默认即可）": "Anisette 服務器（一般不用改，保持默認即可）",
    "Apple ID（邮箱或手机号）": "Apple ID（郵箱或手機號）",
    "App：": "App：",
    "Aurora 就绪。\n": "Aurora 就緒。\n",
    "Bundle ID 格式不对（只能字母、数字、点和短横线）。": "Bundle ID 格式不對（只能字母、數字、點和短橫線）。",
    "Bundle ID（留空不改）": "Bundle ID（留空不改）",
    "① 连接设备": "① 連接設備",
    "② 登录 Apple ID": "② 登錄 Apple ID",
    "③ 选 IPA → 开始签名": "③ 選 IPA → 開始簽名",
    "④ 首次打开自签App": "④ 首次打開自簽App",
    "⚠️ 部分 App 改包后可能会出错。": "⚠️ 部分 App 改包後可能會出錯。",
    "✅ 完成": "✅ 完成",
    "❤️ 支持作者": "❤️ 支持作者",
    "上一步": "上一步",
    "下一步": "下一步",
    "仅签名": "僅簽名",
    "仅签名保存位置": "僅簽名保存位置",
    "仅签名失败（退出码 {{0}}）。": "僅簽名失敗（退出碼 {{0}}）。",
    "仅签名完成 ✅": "僅簽名完成 ✅",
    "以下排名不分先后，谢谢每一份支持 ❤️": "以下排名不分先後，謝謝每一份支持 ❤️",
    "先点「登录 Apple ID」.": "先點「登錄 Apple ID」.",
    "先选一个 .ipa 文件。": "先選一個 .ipa 文件。",
    "免费 Apple ID 开发签名（需开启开发者模式）· 给 iPhone / iPad 应用签名": "免費 Apple ID 開發簽名（需開啓開發者模式）· 給 iPhone / iPad 應用簽名",
    "免费 Apple ID 签名 · 7 天有效 · 到期重签，数据不丢": "免費 Apple ID 簽名 · 7 天有效 · 到期重簽，數據不丟",
    "关闭": "關閉",
    "关闭开发者模式": "關閉開發者模式",
    "前往下载": "前往下載",
    "发现新版本 v{{0}}": "發現新版本 v{{0}}",
    "发现新版本 v{{0}}！\n当前版本 v{{1}}": "發現新版本 v{{0}}！\n當前版本 v{{1}}",
    "取消": "取消",
    "可多选：选多个时只支持批量仅签名": "可多選：選多個時只支持批量僅簽名",
    "图标：未选": "圖標：未選",
    "基于 isideload（nab138）· MIT License": "基於 isideload（nab138）· MIT License",
    "复制日志": "複製日誌",
    "外观": "外觀",
    "好": "好",
    "如有反馈请联系：": "如有反饋請聯繫：",
    "密码": "密碼",
    "密码不对。": "密碼不對。",
    "密码只发送给 Apple，不会上传到别处。": "密碼只發送給 Apple，不會上傳到別處。",
    "导入：": "導入：",
    "导出日志…": "導出日誌…",
    "已登录 ✓": "已登錄 ✓",
    "已连接": "已連接",
    "已选择 {{0}} 个 IPA": "已選擇 {{0}} 個 IPA",
    "已选择 {{0}} 个 IPA（批量仅签名）。": "已選擇 {{0}} 個 IPA（批量僅簽名）。",
    "应用改包": "應用改包",
    "开发": "開發",
    "开始使用": "開始使用",
    "开始签名安装": "開始簽名安裝",
    "当前已是最新版本（v{{0}}）。": "當前已是最新版本（v{{0}}）。",
    "当前版本：v{{0}}": "當前版本：v{{0}}",
    "忽略更新": "忽略更新",
    "感谢名单": "感謝名單",
    "我是个学生，请勿骚扰；友善的建议欢迎 🙏": "我是個學生，請勿騷擾；友善的建議歡迎 🙏",
    "我的系统其实支持，继续使用": "我的系統其實支持，繼續使用",
    "我的设备其实支持，继续使用": "我的設備其實支持，繼續使用",
    "或者点击选择文件": "或者點擊選擇文件",
    "打开作者 GitHub 主页": "打開作者 GitHub 主頁",
    "批量仅签名完成 ✅": "批量僅簽名完成 ✅",
    "批量仅签名（按顺序）": "批量僅簽名（按順序）",
    "批量选择时只支持仅签名。": "批量選擇時只支持僅簽名。",
    "找不到 Payload 里的 .app。": "找不到 Payload 裏的 .app。",
    "把 .ipa 拖到这里": "把 .ipa 拖到這裏",
    "把 .ipa 文件拖到窗口中间（或点一下选）。\n\n点「开始签名安装」，等黑框滚到 App installed successfully。\n\n免费 Apple ID 7 天有效，到期重签，别删 App。\n\n只想签名、不安装？点「仅签名」→ 会生成一个 xxx-signed.ipa（默认存到文稿）。": "把 .ipa 文件拖到窗口中間（或點一下選）。\n\n點「開始簽名安裝」，等黑框滾到 App installed successfully。\n\n免費 Apple ID 7 天有效，到期重簽，別刪 App。\n\n只想簽名、不安裝？點「僅簽名」→ 會生成一個 xxx-signed.ipa（默認存到文稿）。",
    "抱歉，此系统不支持此软件": "抱歉，此系統不支持此軟件",
    "提交验证码": "提交驗證碼",
    "支持 iOS / iPadOS 15+ 的 iPhone、iPad · 仅限 Apple Silicon 的 Mac（macOS 14+）": "支持 iOS / iPadOS 15+ 的 iPhone、iPad · 僅限 Apple Silicon 的 Mac（macOS 14+）",
    "改包": "改包",
    "改包…": "改包…",
    "新手教程": "新手教程",
    "无法启动: {{0}}\n": "無法啓動: {{0}}\n",
    "日志": "日誌",
    "显示名（留空不改）": "顯示名（留空不改）",
    "更换…": "更換…",
    "更改…": "更改…",
    "更新包缺少签名文件（.sig），已拒绝安装。": "更新包缺少簽名文件（.sig），已拒絕安裝。",
    "更新失败": "更新失敗",
    "有新的 Aurora 版本可以更新，要现在更新吗？": "有新的 Aurora 版本可以更新，要現在更新嗎？",
    "未检测到设备": "未檢測到設備",
    "未登录": "未登錄",
    "检查更新": "檢查更新",
    "检查更新失败。": "檢查更新失敗。",
    "检查更新失败：{{0}}": "檢查更新失敗：{{0}}",
    "检测到 iOS {{0}}，需要 iOS / iPadOS 15 或更高版本。": "檢測到 iOS {{0}}，需要 iOS / iPadOS 15 或更高版本。",
    "检测到 iOS {{0}}，需要 iOS 9 或更高版本。": "偵測到 iOS {{0}}，需要 iOS 9 或更高版本。",
    "检测到设备：": "檢測到設備：",
    "模拟不支持的系统": "模擬不支持的系統",
    "模拟不支持设备（iOS 8）": "模擬不支持設備（iOS 8）",
    "模拟可能不支持设备（iOS 14）": "模擬可能不受支援的設備（iOS 14）",
    "模拟仅签名": "模擬僅簽名",
    "模拟多设备连接": "模擬多設備連接",
    "模拟导入 IPA": "模擬導入 IPA",
    "模拟导入：Demo.ipa (1.2 GB) 成功": "模擬導入：Demo.ipa (1.2 GB) 成功",
    "模拟批量签名（3 个 IPA）": "模擬批量簽名（3 個 IPA）",
    "模拟插设备": "模擬插設備",
    "模拟有更新": "模擬有更新",
    "模拟登录": "模擬登錄",
    "模拟签名": "模擬簽名",
    "欢迎使用 Aurora": "歡迎使用 Aurora",
    "此设备不支持": "此設備不支持",
    "此设备可能不支持": "此設備可能不受支援",
    "浅色": "淺色",
    "测试支持者 {{0}}": "測試支持者 {{0}}",
    "测试：Finder 显示签好的 IPA": "測試：Finder 顯示簽好的 IPA",
    "测试：已在 Finder 中定位 Demo-1-signed.ipa": "測試：已在 Finder 中定位 Demo-1-signed.ipa",
    "测试：感谢名单 +20 人": "測試：感謝名單 +20 人",
    "液态玻璃界面": "液態玻璃界面",
    "深色": "深色",
    "添加…": "添加…",
    "清除": "清除",
    "清除模拟设备": "清除模擬設備",
    "点「登录 Apple ID」，填邮箱和密码。\n\n验证码会弹在你的其他 Apple 设备（iPhone / iPad）上：点「允许 / Allow」，看 6 位数字，填进弹窗。": "點「登錄 Apple ID」，填郵箱和密碼。\n\n驗證碼會彈在你的其他 Apple 設備（iPhone / iPad）上：點「允許 / Allow」，看 6 位數字，填進彈窗。",
    "用 USB 线把 iPhone / iPad 连到 Mac，并在设备上点「信任」。\n\n连接成功时，设备栏会显示你的设备名字，还会响一声 🔔": "用 USB 線把 iPhone / iPad 連到 Mac，並在設備上點「信任」。\n\n連接成功時，設備欄會顯示你的設備名字，還會響一聲 🔔",
    "用你自己的 Apple ID，把 .ipa 签名并装进 iPhone / iPad。\n\n三步：连接设备 → 登录 → 拖入 IPA。": "用你自己的 Apple ID，把 .ipa 簽名並裝進 iPhone / iPad。\n\n三步：連接設備 → 登錄 → 拖入 IPA。",
    "登录": "登錄",
    "登录 Apple ID": "登錄 Apple ID",
    "登录成功。": "登錄成功。",
    "知道了": "知道了",
    "稍后更新": "稍後更新",
    "立即更新": "立即更新",
    "第一次打开自签App可能弹「需要启用开发者模式」。\n\n解决：设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启 → 再确认一次。\n\n如果设置里找不到「开发者模式」：\n① 用 USB 线把设备连到 Mac\n② 打开「终端」，运行这两行：\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n③ 再去 设置 → 隐私与安全性 → 开发者模式": "第一次打開自簽App可能彈「需要啓用開發者模式」。\n\n解決：設置 → 隱私與安全性 → 開發者模式 → 打開 → 重啓 → 再確認一次。\n\n如果設置裏找不到「開發者模式」：\n① 用 USB 線把設備連到 Mac\n② 打開「終端」，運行這兩行：\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n③ 再去 設置 → 隱私與安全性 → 開發者模式",
    "解压 IPA 失败。": "解壓 IPA 失敗。",
    "解锁": "解鎖",
    "设备": "設備",
    "设备已断开。": "設備已斷開。",
    "设置": "設置",
    "语言": "語言",
    "读取 Info.plist 失败。": "讀取 Info.plist 失敗。",
    "跟随系统": "跟隨系統",
    "跳过": "跳過",
    "输入开发者密码": "輸入開發者密碼",
    "返回（测试）": "返回（測試）",
    "还没有名单，感谢你的关注 👀": "還沒有名單，感謝你的關注 👀",
    "这个 App 没有可替换的图标文件（可能使用了 Assets.car）。": "這個 App 沒有可替換的圖標文件（可能使用了 Assets.car）。",
    "选择图标…": "選擇圖標…",
    "选择要添加的 IPA（可多选）": "選擇要添加的 IPA（可多選）",
    "重新打包 IPA 失败。": "重新打包 IPA 失敗。",
    "重新显示使用说明": "重新顯示使用說明",
    "重新选择语言": "重新選擇語言",
    "需要 macOS 14 或更高版本（仅支持 Apple Silicon 的 Mac）": "需要 macOS 14 或更高版本（僅支持 Apple Silicon 的 Mac）",
    "验证码已发到你的设备，输入 6 位码：": "驗證碼已發到你的設備，輸入 6 位碼：",
    "高级设置": "高級設置",
    "（模拟 26 以下会隐藏液态玻璃选项并切回经典界面）": "（模擬 26 以下會隱藏液態玻璃選項並切回經典界面）",
    "选择 IPA 并签名": "選擇 IPA 並簽名",
    "批量签名与多设备": "批量簽名與多設備",
    "更多功能": "更多功能",
    "首次打开自签App": "首次打開自簽App",
    "Aurora 用你自己的 Apple ID，把 .ipa 签名并装进 iPhone / iPad。\n\n连接设备：用 USB 线把 iPhone / iPad 连到 Mac，并在设备上点「信任」。\n\n连接成功时，设备栏会显示设备名字，还会响一声 🔔": "Aurora 用你自己的 Apple ID，把 .ipa 簽名並裝進 iPhone / iPad。\n\n連接設備：用 USB 線把 iPhone / iPad 連到 Mac，並在設備上點「信任」。\n\n連接成功時，設備欄會顯示設備名字，還會響一聲 🔔",
    "选好 .ipa 后，卡片会显示 App 名、版本、Bundle ID、大小和最低 iOS。\n\n点「开始签名安装」，等日志出现 App installed successfully。\n\n只想签名？点「仅签名」→ 生成 xxx-signed.ipa，并自动在 Finder 中定位。\n\n免费签名 7 天有效，到期重签，别删 App。": "選好 .ipa 後，卡片會顯示 App 名、版本、Bundle ID、大小和最低 iOS。\n\n點「開始簽名安裝」，等日誌出現 App installed successfully。\n\n只想簽名？點「僅簽名」→ 生成 xxx-signed.ipa，並自動在 Finder 中定位。\n\n免費簽名 7 天有效，到期重簽，別刪 App。",
    "批量：一次拖入多个 .ipa，或点「添加…」多选。批量只支持「仅签名」，会按顺序逐个签完。\n\n多设备：连接多台时，设备卡片会变成下拉菜单，可以选择要装到哪台。\n\n日志右上角可以「复制日志」或「导出日志…」，方便反馈问题。": "批量：一次拖入多個 .ipa，或點「添加…」多選。批量只支持「僅簽名」，會按順序逐個簽完。\n\n多設備：連接多台時，設備卡片會變成下拉菜單，可以選擇要裝到哪台。\n\n日誌右上角可以「複製日誌」或「導出日誌…」，方便反饋問題。",
    "改包：选中 IPA →「改包…」，可以改显示名、Bundle ID 和图标。部分 App 改包后可能会出错。\n\n设置里可以改语言、外观、液态玻璃、仅签名保存位置，并检查更新。\n\n设置最底部点版本号 10 下可解锁开发页；密码 auroradeveloppermode。": "改包：選中 IPA →「改包…」，可以改顯示名、Bundle ID 和圖標。部分 App 改包後可能會出錯。\n\n設置裏可以改語言、外觀、液態玻璃、僅簽名保存位置，並檢查更新。\n\n設置最底部點版本號 10 下可解鎖開發頁；密碼 auroradeveloppermode。",
    "使用说明": "使用説明",
    "确认": "確認",
    "GitHub 请求太频繁，请稍后再试。": "GitHub 請求太頻繁，請稍後再試。",
    "检查更新超时，请检查网络后再试。": "檢查更新超時，請檢查網絡後再試。",
    "从列表移除": "從列表移除",
    "无法连接到 GitHub，请检查网络后再试。": "無法連接到 GitHub，請檢查網絡後再試。",
    "GitHub 服务器暂时不可用，请稍后再试。": "GitHub 服務器暫時不可用，請稍後再試。",
    "检查更新失败（HTTP {{0}}），请稍后再试。": "檢查更新失敗（HTTP {{0}}），請稍後再試。",
    "IPA 里没有找到 Info.plist，可能不是有效的 App。": "IPA 裏沒有找到 Info.plist，可能不是有效的 App。",
    "GitHub 拒绝了请求，请稍后再试。": "GitHub 拒絕了請求，請稍後再試。",
    "找不到这个 IPA 文件。": "找不到這個 IPA 文件。",
    "无法读取这个 IPA 的 Info.plist，文件可能已损坏。": "無法讀取這個 IPA 的 Info.plist，文件可能已損壞。",
    "这个文件已损坏，或者不是有效的 IPA 文件。": "這個文件已損壞，或者不是有效的 IPA 文件。",
    "检查更新失败，请稍后再试。": "檢查更新失敗，請稍後再試。",
    "无法读取这个 IPA 文件。": "無法讀取這個 IPA 文件。",
    "批量仅签名结束，有失败项。": "批量僅簽名結束，有失敗項。",
    "记住密码（加密）": "記住密碼（加密）",
    "密码会加密保存在 macOS 钥匙串中。": "密碼會加密保存在 macOS 鑰匙串中。",
    "无法从钥匙串删除已保存的密码，已重新开启「记住密码」。": "無法從鑰匙串刪除已儲存的密碼，已重新開啟「記住密碼」。",
    "正在验证登录…": "正在驗證登錄…",
    "已登录（无法验证）": "已登錄（無法驗證）",
    "登录已失效": "登錄已失效",
    "取消签名": "取消簽名",
    "已取消": "已取消",
    "含 App 扩展 · 改包可能出现问题": "含 App 擴展 · 改包可能出現問題",
    "重试失败项": "重試失敗項",
    "重试验证登录": "重試驗證登錄",
    "模拟无法验证": "模擬無法驗證",
    "模拟未登录": "模擬未登入",
    "\n\n登录状态会保存，启动时会联网验证；若显示无法验证，点卡片右侧的刷新图标重试。": "\n\n登錄狀態會保存，啓動時會聯網驗證；若顯示無法驗證，點卡片右側的刷新圖標重試。",
    "\n\n信息卡会显示 App 图标；含 App 扩展时会提示改包风险。": "\n\n信息卡會顯示 App 圖標；含 App 擴展時會提示改包風險。",
    "\n\n签名中可以点「取消签名」；有失败项时点「重试失败项」。": "\n\n簽名中可以點「取消簽名」；有失敗項時點「重試失敗項」。",
    "仅安装": "僅安裝",
    "仅安装完成 ✅": "僅安裝完成 ✅",
    "批量仅安装完成 ✅": "批量僅安裝完成 ✅",
    "批量仅安装结束，有失败项。": "批量僅安裝結束，有失敗項。",
    "== 仅安装 {{0}} ==": "== 僅安裝 {{0}} ==",
    "仅安装失败（退出码 {{0}}）。": "僅安裝失敗（退出碼 {{0}}）。",
    "== 批量仅安装：{{0}} 个 IPA ==": "== 批量僅安裝：{{0}} 個 IPA ==",
    "正在更新 Aurora…": "正在更新 Aurora…",
    "请稍候，更新完成后会自动重启。": "請稍候，更新完成後會自動重新啟動。",
    "\n先连接设备。\n": "\n請先連接裝置。\n",
    "\n== 登录 {{0}} ==\n": "\n== 登入 {{0}} ==\n",
]

let auroraZhHantTranslations: [String: String] = [
    "\n== 模拟多设备连接（3 台）==\n": "\n== 模擬多裝置連線（3 臺）==\n",
    "\n== 模拟插入设备（测试）==\niPad (UDID: SIMULATED)\n": "\n== 模擬插入裝置（測試）==\niPad (UDID: SIMULATED)\n",
    "\n== 登录 \\(email) ==\n": "\n== 登入 \\(email) ==\n",
    "\n== 签名安装 {{0}} ==\n": "\n== 簽名安裝 {{0}} ==\n",
    "\n先点「登录 Apple ID」.\n": "\n先點「登入 Apple ID」.\n",
    "\n先选一个 .ipa 文件。\n": "\n先選一個 .ipa 檔案。\n",
    "\n安装失败（退出码 {{0}}）。\n": "\n安裝失敗（退出碼 {{0}}）。\n",
    "\n安装成功 ✅\n": "\n安裝成功 ✅\n",
    "\n提示：首次打开若提示「需要启用开发者模式」，\n请到 设置 → 隐私与安全性 → 开发者模式 打开并重启。\n": "\n提示：首次開啟若提示「需要啟用開發者模式」，\n請到 設定 → 隱私與安全性 → 開發者模式 開啟並重啟。\n",
    "\n登录失败（退出码 {{0}}）。\n": "\n登入失敗（退出碼 {{0}}）。\n",
    "\n登录成功。\n": "\n登入成功。\n",
    " 成功": " 成功",
    "6 位验证码": "6 位驗證碼",
    "== 仅签名 {{0}} ==": "== 僅簽名 {{0}} ==",
    "== 批量仅签名：{{0}} 个 IPA ==": "== 批次僅簽名：{{0}} 個 IPA ==",
    "== 模拟仅签名 ==": "== 模擬僅簽名 ==",
    "== 模拟批量仅签名：{{0}} 个 IPA ==": "== 模擬批次僅簽名：{{0}} 個 IPA ==",
    "== 模拟登录（测试）==": "== 模擬登入（測試）==",
    "== 模拟签名 ==": "== 模擬簽名 ==",
    "Anisette 服务器（一般不用改，保持默认即可）": "Anisette 伺服器（一般不用改，保持預設即可）",
    "Apple ID（邮箱或手机号）": "Apple ID（郵箱或手機號）",
    "App：": "App：",
    "Aurora 就绪。\n": "Aurora 就緒。\n",
    "Bundle ID 格式不对（只能字母、数字、点和短横线）。": "Bundle ID 格式不對（只能字母、數字、點和短橫線）。",
    "Bundle ID（留空不改）": "Bundle ID（留空不改）",
    "① 连接设备": "① 連線裝置",
    "② 登录 Apple ID": "② 登入 Apple ID",
    "③ 选 IPA → 开始签名": "③ 選 IPA → 開始簽名",
    "④ 首次打开自签App": "④ 首次開啟自簽App",
    "⚠️ 部分 App 改包后可能会出错。": "⚠️ 部分 App 改包後可能會出錯。",
    "✅ 完成": "✅ 完成",
    "❤️ 支持作者": "❤️ 支援作者",
    "上一步": "上一步",
    "下一步": "下一步",
    "仅签名": "僅簽名",
    "仅签名保存位置": "僅簽名儲存位置",
    "仅签名失败（退出码 {{0}}）。": "僅簽名失敗（退出碼 {{0}}）。",
    "仅签名完成 ✅": "僅簽名完成 ✅",
    "以下排名不分先后，谢谢每一份支持 ❤️": "以下排名不分先後，謝謝每一份支援 ❤️",
    "先点「登录 Apple ID」.": "先點「登入 Apple ID」.",
    "先选一个 .ipa 文件。": "先選一個 .ipa 檔案。",
    "免费 Apple ID 开发签名（需开启开发者模式）· 给 iPhone / iPad 应用签名": "免費 Apple ID 開發簽名（需開啟開發者模式）· 給 iPhone / iPad 應用簽名",
    "免费 Apple ID 签名 · 7 天有效 · 到期重签，数据不丢": "免費 Apple ID 簽名 · 7 天有效 · 到期重簽，資料不丟",
    "关闭": "關閉",
    "关闭开发者模式": "關閉開發者模式",
    "前往下载": "前往下載",
    "发现新版本 v{{0}}": "發現新版本 v{{0}}",
    "发现新版本 v{{0}}！\n当前版本 v{{1}}": "發現新版本 v{{0}}！\n當前版本 v{{1}}",
    "取消": "取消",
    "可多选：选多个时只支持批量仅签名": "可多選：選多個時只支援批次僅簽名",
    "图标：未选": "圖示：未選",
    "基于 isideload（nab138）· MIT License": "基於 isideload（nab138）· MIT License",
    "复制日志": "複製日誌",
    "外观": "外觀",
    "好": "好",
    "如有反馈请联系：": "如有反饋請聯絡：",
    "密码": "密碼",
    "密码不对。": "密碼不對。",
    "密码只发送给 Apple，不会上传到别处。": "密碼只傳送給 Apple，不會上傳到別處。",
    "导入：": "匯入：",
    "导出日志…": "匯出日誌…",
    "已登录 ✓": "已登入 ✓",
    "已连接": "已連線",
    "已选择 {{0}} 个 IPA": "已選擇 {{0}} 個 IPA",
    "已选择 {{0}} 个 IPA（批量仅签名）。": "已選擇 {{0}} 個 IPA（批次僅簽名）。",
    "应用改包": "應用改包",
    "开发": "開發",
    "开始使用": "開始使用",
    "开始签名安装": "開始簽名安裝",
    "当前已是最新版本（v{{0}}）。": "當前已是最新版本（v{{0}}）。",
    "当前版本：v{{0}}": "當前版本：v{{0}}",
    "忽略更新": "忽略更新",
    "感谢名单": "感謝名單",
    "我是个学生，请勿骚扰；友善的建议欢迎 🙏": "我是個學生，請勿騷擾；友善的建議歡迎 🙏",
    "我的系统其实支持，继续使用": "我的系統其實支援，繼續使用",
    "我的设备其实支持，继续使用": "我的裝置其實支援，繼續使用",
    "或者点击选择文件": "或者點擊選擇檔案",
    "打开作者 GitHub 主页": "開啟作者 GitHub 主頁",
    "批量仅签名完成 ✅": "批次僅簽名完成 ✅",
    "批量仅签名（按顺序）": "批次僅簽名（按順序）",
    "批量选择时只支持仅签名。": "批次選擇時只支援僅簽名。",
    "找不到 Payload 里的 .app。": "找不到 Payload 裡的 .app。",
    "把 .ipa 拖到这里": "把 .ipa 拖到這裡",
    "把 .ipa 文件拖到窗口中间（或点一下选）。\n\n点「开始签名安装」，等黑框滚到 App installed successfully。\n\n免费 Apple ID 7 天有效，到期重签，别删 App。\n\n只想签名、不安装？点「仅签名」→ 会生成一个 xxx-signed.ipa（默认存到文稿）。": "把 .ipa 檔案拖到視窗中間（或點一下選）。\n\n點「開始簽名安裝」，等黑框滾到 App installed successfully。\n\n免費 Apple ID 7 天有效，到期重簽，別刪 App。\n\n只想簽名、不安裝？點「僅簽名」→ 會生成一個 xxx-signed.ipa（預設存到文稿）。",
    "抱歉，此系统不支持此软件": "抱歉，此系統不支援此軟體",
    "提交验证码": "提交驗證碼",
    "支持 iOS / iPadOS 15+ 的 iPhone、iPad · 仅限 Apple Silicon 的 Mac（macOS 14+）": "支援 iOS / iPadOS 15+ 的 iPhone、iPad · 僅限 Apple Silicon 的 Mac（macOS 14+）",
    "改包": "改包",
    "改包…": "改包…",
    "新手教程": "新手教學",
    "无法启动: {{0}}\n": "無法啟動: {{0}}\n",
    "日志": "日誌",
    "显示名（留空不改）": "顯示名（留空不改）",
    "更换…": "更換…",
    "更改…": "更改…",
    "更新包缺少签名文件（.sig），已拒绝安装。": "更新包缺少簽名檔案（.sig），已拒絕安裝。",
    "更新失败": "更新失敗",
    "有新的 Aurora 版本可以更新，要现在更新吗？": "有新的 Aurora 版本可以更新，要現在更新嗎？",
    "未检测到设备": "未偵測到裝置",
    "未登录": "未登入",
    "检查更新": "檢查更新",
    "检查更新失败。": "檢查更新失敗。",
    "检查更新失败：{{0}}": "檢查更新失敗：{{0}}",
    "检测到 iOS {{0}}，需要 iOS / iPadOS 15 或更高版本。": "偵測到 iOS {{0}}，需要 iOS / iPadOS 15 或更高版本。",
    "检测到 iOS {{0}}，需要 iOS 9 或更高版本。": "偵測到 iOS {{0}}，需要 iOS 9 或更高版本。",
    "检测到设备：": "偵測到裝置：",
    "模拟不支持的系统": "模擬不支援的系統",
    "模拟不支持设备（iOS 8）": "模擬不支援裝置（iOS 8）",
    "模拟可能不支持设备（iOS 14）": "模擬可能不支援的裝置（iOS 14）",
    "模拟仅签名": "模擬僅簽名",
    "模拟多设备连接": "模擬多裝置連線",
    "模拟导入 IPA": "模擬匯入 IPA",
    "模拟导入：Demo.ipa (1.2 GB) 成功": "模擬匯入：Demo.ipa (1.2 GB) 成功",
    "模拟批量签名（3 个 IPA）": "模擬批次簽名（3 個 IPA）",
    "模拟插设备": "模擬插裝置",
    "模拟有更新": "模擬有更新",
    "模拟登录": "模擬登入",
    "模拟签名": "模擬簽名",
    "欢迎使用 Aurora": "歡迎使用 Aurora",
    "此设备不支持": "此裝置不支援",
    "此设备可能不支持": "此裝置可能不支援",
    "浅色": "淺色",
    "测试支持者 {{0}}": "測試支持者 {{0}}",
    "测试：Finder 显示签好的 IPA": "測試：Finder 顯示簽好的 IPA",
    "测试：已在 Finder 中定位 Demo-1-signed.ipa": "測試：已在 Finder 中定位 Demo-1-signed.ipa",
    "测试：感谢名单 +20 人": "測試：感謝名單 +20 人",
    "液态玻璃界面": "液態玻璃介面",
    "深色": "深色",
    "添加…": "新增…",
    "清除": "清除",
    "清除模拟设备": "清除模擬裝置",
    "点「登录 Apple ID」，填邮箱和密码。\n\n验证码会弹在你的其他 Apple 设备（iPhone / iPad）上：点「允许 / Allow」，看 6 位数字，填进弹窗。": "點「登入 Apple ID」，填郵箱和密碼。\n\n驗證碼會彈在你的其他 Apple 裝置（iPhone / iPad）上：點「允許 / Allow」，看 6 位數字，填進彈窗。",
    "用 USB 线把 iPhone / iPad 连到 Mac，并在设备上点「信任」。\n\n连接成功时，设备栏会显示你的设备名字，还会响一声 🔔": "用 USB 線把 iPhone / iPad 連到 Mac，並在裝置上點「信任」。\n\n連線成功時，裝置欄會顯示你的裝置名字，還會響一聲 🔔",
    "用你自己的 Apple ID，把 .ipa 签名并装进 iPhone / iPad。\n\n三步：连接设备 → 登录 → 拖入 IPA。": "用你自己的 Apple ID，把 .ipa 簽名並裝進 iPhone / iPad。\n\n三步：連線裝置 → 登入 → 拖入 IPA。",
    "登录": "登入",
    "登录 Apple ID": "登入 Apple ID",
    "登录成功。": "登入成功。",
    "知道了": "知道了",
    "稍后更新": "稍後更新",
    "立即更新": "立即更新",
    "第一次打开自签App可能弹「需要启用开发者模式」。\n\n解决：设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启 → 再确认一次。\n\n如果设置里找不到「开发者模式」：\n① 用 USB 线把设备连到 Mac\n② 打开「终端」，运行这两行：\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n③ 再去 设置 → 隐私与安全性 → 开发者模式": "第一次開啟自簽App可能彈「需要啟用開發者模式」。\n\n解決：設定 → 隱私與安全性 → 開發者模式 → 開啟 → 重啟 → 再確認一次。\n\n如果設定裡找不到「開發者模式」：\n① 用 USB 線把裝置連到 Mac\n② 開啟「終端」，執行這兩行：\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n③ 再去 設定 → 隱私與安全性 → 開發者模式",
    "解压 IPA 失败。": "解壓 IPA 失敗。",
    "解锁": "解鎖",
    "设备": "裝置",
    "设备已断开。": "裝置已斷開。",
    "设置": "設定",
    "语言": "語言",
    "读取 Info.plist 失败。": "讀取 Info.plist 失敗。",
    "跟随系统": "跟隨系統",
    "跳过": "跳過",
    "输入开发者密码": "輸入開發者密碼",
    "返回（测试）": "返回（測試）",
    "还没有名单，感谢你的关注 👀": "還沒有名單，感謝你的關注 👀",
    "这个 App 没有可替换的图标文件（可能使用了 Assets.car）。": "這個 App 沒有可替換的圖示檔案（可能使用了 Assets.car）。",
    "选择图标…": "選擇圖示…",
    "选择要添加的 IPA（可多选）": "選擇要新增的 IPA（可多選）",
    "重新打包 IPA 失败。": "重新打包 IPA 失敗。",
    "重新显示使用说明": "重新顯示使用說明",
    "重新选择语言": "重新選擇語言",
    "需要 macOS 14 或更高版本（仅支持 Apple Silicon 的 Mac）": "需要 macOS 14 或更高版本（僅支援 Apple Silicon 的 Mac）",
    "验证码已发到你的设备，输入 6 位码：": "驗證碼已發到你的裝置，輸入 6 位碼：",
    "高级设置": "進階設定",
    "（模拟 26 以下会隐藏液态玻璃选项并切回经典界面）": "（模擬 26 以下會隱藏液態玻璃選項並切回經典介面）",
    "选择 IPA 并签名": "選擇 IPA 並簽名",
    "批量签名与多设备": "批次簽名與多裝置",
    "更多功能": "更多功能",
    "首次打开自签App": "首次開啟自簽App",
    "Aurora 用你自己的 Apple ID，把 .ipa 签名并装进 iPhone / iPad。\n\n连接设备：用 USB 线把 iPhone / iPad 连到 Mac，并在设备上点「信任」。\n\n连接成功时，设备栏会显示设备名字，还会响一声 🔔": "Aurora 用你自己的 Apple ID，把 .ipa 簽名並裝進 iPhone / iPad。\n\n連線裝置：用 USB 線把 iPhone / iPad 連到 Mac，並在裝置上點「信任」。\n\n連線成功時，裝置欄會顯示裝置名字，還會響一聲 🔔",
    "选好 .ipa 后，卡片会显示 App 名、版本、Bundle ID、大小和最低 iOS。\n\n点「开始签名安装」，等日志出现 App installed successfully。\n\n只想签名？点「仅签名」→ 生成 xxx-signed.ipa，并自动在 Finder 中定位。\n\n免费签名 7 天有效，到期重签，别删 App。": "選好 .ipa 後，卡片會顯示 App 名、版本、Bundle ID、大小和最低 iOS。\n\n點「開始簽名安裝」，等日誌出現 App installed successfully。\n\n只想簽名？點「僅簽名」→ 生成 xxx-signed.ipa，並自動在 Finder 中定位。\n\n免費簽名 7 天有效，到期重簽，別刪 App。",
    "批量：一次拖入多个 .ipa，或点「添加…」多选。批量只支持「仅签名」，会按顺序逐个签完。\n\n多设备：连接多台时，设备卡片会变成下拉菜单，可以选择要装到哪台。\n\n日志右上角可以「复制日志」或「导出日志…」，方便反馈问题。": "批次：一次拖入多個 .ipa，或點「新增…」多選。批次只支援「僅簽名」，會按順序逐個簽完。\n\n多裝置：連線多臺時，裝置卡片會變成下拉選單，可以選擇要裝到哪臺。\n\n日誌右上角可以「複製日誌」或「匯出日誌…」，方便反饋問題。",
    "改包：选中 IPA →「改包…」，可以改显示名、Bundle ID 和图标。部分 App 改包后可能会出错。\n\n设置里可以改语言、外观、液态玻璃、仅签名保存位置，并检查更新。\n\n设置最底部点版本号 10 下可解锁开发页；密码 auroradeveloppermode。": "改包：選中 IPA →「改包…」，可以改顯示名、Bundle ID 和圖示。部分 App 改包後可能會出錯。\n\n設定裡可以改語言、外觀、液態玻璃、僅簽名儲存位置，並檢查更新。\n\n設定最底部點版本號 10 下可解鎖開發頁；密碼 auroradeveloppermode。",
    "使用说明": "使用說明",
    "确认": "確認",
    "GitHub 请求太频繁，请稍后再试。": "GitHub 請求太頻繁，請稍後再試。",
    "检查更新超时，请检查网络后再试。": "檢查更新超時，請檢查網路後再試。",
    "从列表移除": "從列表移除",
    "无法连接到 GitHub，请检查网络后再试。": "無法連線到 GitHub，請檢查網路後再試。",
    "GitHub 服务器暂时不可用，请稍后再试。": "GitHub 伺服器暫時不可用，請稍後再試。",
    "检查更新失败（HTTP {{0}}），请稍后再试。": "檢查更新失敗（HTTP {{0}}），請稍後再試。",
    "IPA 里没有找到 Info.plist，可能不是有效的 App。": "IPA 裡沒有找到 Info.plist，可能不是有效的 App。",
    "GitHub 拒绝了请求，请稍后再试。": "GitHub 拒絕了請求，請稍後再試。",
    "找不到这个 IPA 文件。": "找不到這個 IPA 檔案。",
    "无法读取这个 IPA 的 Info.plist，文件可能已损坏。": "無法讀取這個 IPA 的 Info.plist，檔案可能已損壞。",
    "这个文件已损坏，或者不是有效的 IPA 文件。": "這個檔案已損壞，或者不是有效的 IPA 檔案。",
    "检查更新失败，请稍后再试。": "檢查更新失敗，請稍後再試。",
    "无法读取这个 IPA 文件。": "無法讀取這個 IPA 檔案。",
    "批量仅签名结束，有失败项。": "批次僅簽名結束，有失敗項。",
    "记住密码（加密）": "記住密碼（加密）",
    "密码会加密保存在 macOS 钥匙串中。": "密碼會加密儲存在 macOS 鑰匙串中。",
    "无法从钥匙串删除已保存的密码，已重新开启「记住密码」。": "無法從鑰匙串刪除已儲存的密碼，已重新開啟「記住密碼」。",
    "正在验证登录…": "正在驗證登入…",
    "已登录（无法验证）": "已登入（無法驗證）",
    "登录已失效": "登入已失效",
    "取消签名": "取消簽名",
    "已取消": "已取消",
    "含 App 扩展 · 改包可能出现问题": "含 App 擴充套件 · 改包可能出現問題",
    "重试失败项": "重試失敗項",
    "重试验证登录": "重試驗證登入",
    "模拟无法验证": "模擬無法驗證",
    "模拟未登录": "模擬未登錄",
    "\n\n登录状态会保存，启动时会联网验证；若显示无法验证，点卡片右侧的刷新图标重试。": "\n\n登入狀態會儲存，啟動時會聯網驗證；若顯示無法驗證，點卡片右側的重新整理圖示重試。",
    "\n\n信息卡会显示 App 图标；含 App 扩展时会提示改包风险。": "\n\n資訊卡會顯示 App 圖示；含 App 擴充套件時會提示改包風險。",
    "\n\n签名中可以点「取消签名」；有失败项时点「重试失败项」。": "\n\n簽名中可以點「取消簽名」；有失敗項時點「重試失敗項」。",
    "仅安装": "僅安裝",
    "仅安装完成 ✅": "僅安裝完成 ✅",
    "批量仅安装完成 ✅": "批量僅安裝完成 ✅",
    "批量仅安装结束，有失败项。": "批量僅安裝結束，有失敗項。",
    "== 仅安装 {{0}} ==": "== 僅安裝 {{0}} ==",
    "仅安装失败（退出码 {{0}}）。": "僅安裝失敗（退出碼 {{0}}）。",
    "== 批量仅安装：{{0}} 个 IPA ==": "== 批量僅安裝：{{0}} 個 IPA ==",
    "更新中断了怎么办？": "更新中斷了怎麼辦？",
    "更新时如果断电或被强制退出，打开「访达」→「应用程序」。\n\n如果只看到 Aurora.app.old、没有 Aurora.app：右键 Aurora.app.old →「重新命名」，改成 Aurora.app，然后打开即可。\n\n也可以在「终端」运行：\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\n如果 Aurora.app 还在，就直接用它，不用管 .old。": "更新時如果斷電或被強制退出，打開「訪達」→「應用程式」。\n\n如果只看到 Aurora.app.old、沒有 Aurora.app：右鍵 Aurora.app.old →「重新命名」，改成 Aurora.app，然後打開即可。\n\n也可以在「終端機」運行：\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\n如果 Aurora.app 還在，就直接用它，不用管 .old。",
    "正在更新 Aurora…": "正在更新 Aurora…",
    "请稍候，更新完成后会自动重启。": "請稍候，更新完成後會自動重新啟動。",
    "\n先连接设备。\n": "\n請先連接裝置。\n",
    "\n== 登录 {{0}} ==\n": "\n== 登入 {{0}} ==\n",
]

let auroraNewTemplateTranslations: [String: [String: String]] = [
    "ja": [
        "== Install only {{0}} ==": "== インストールのみ {{0}} ==",
        "Install only failed (exit code {{0}}).": "インストールのみに失敗しました（終了コード {{0}}）。",
        "== Batch install only: {{0}} IPAs ==": "== 一括インストールのみ：{{0}} 個の IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== 一括署名のみ：{{0}} 個の IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} 個の IPA ファイルを選択（一括署名のみ）。",
        "Selected {{0}} IPAs": "{{0}} 個の IPA を選択",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== シミュレートした一括署名のみ：{{0}} 個の IPA ==",
    ],
    "ko": [
        "== Install only {{0}} ==": "== 설치만 {{0}} ==",
        "Install only failed (exit code {{0}}).": "설치만 실패했습니다(종료 코드 {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== 일괄 설치만: IPA {{0}}개 ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}}개 IPA 파일 선택됨(일괄 서명만).",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== 일괄 서명 시뮬레이션: {{0}}개 IPA ==",
        "Selected {{0}} IPAs": "{{0}}개 IPA 선택됨",
        "== Batch sign-only: {{0}} IPAs ==": "== 일괄 서명만: {{0}}개 IPA ==",
    ],
    "es": [
        "== Install only {{0}} ==": "== Solo instalar {{0}} ==",
        "Install only failed (exit code {{0}}).": "Solo instalación falló (código de salida {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Solo instalación por lotes: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Solo firma por lotes: {{0}} IPA ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Firma por lotes simulada: {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} archivos IPA seleccionados (solo firma por lotes).",
        "Selected {{0}} IPAs": "{{0}} IPA seleccionadas",
    ],
    "fr": [
        "== Install only {{0}} ==": "== Installer uniquement {{0}} ==",
        "Install only failed (exit code {{0}}).": "Échec de l’installation uniquement (code de sortie {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Installation par lots uniquement : {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Signature par lots uniquement : {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} fichiers IPA sélectionnés (signature par lots uniquement).",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Signature par lots simulée : {{0}} IPA ==",
        "Selected {{0}} IPAs": "{{0}} IPA sélectionnées",
    ],
    "de": [
        "== Install only {{0}} ==": "== Nur installieren {{0}} ==",
        "Install only failed (exit code {{0}}).": "Nur Installation fehlgeschlagen (Exit-Code {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Nur Batch-Installation: {{0}} IPAs ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Nur Batch-Signierung: {{0}} IPAs ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Simulierte Batch-Signierung: {{0}} IPAs ==",
        "Selected {{0}} IPA files (batch sign-only).": "Ausgewählte {{0}} IPA-Dateien (nur Batch-Signierung).",
        "Selected {{0}} IPAs": "Ausgewählte {{0}} IPAs",
    ],
    "ru": [
        "== Install only {{0}} ==": "== Только установка {{0}} ==",
        "Install only failed (exit code {{0}}).": "Ошибка установки (код выхода {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Пакетная установка: {{0}} IPA ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Имитация пакетной подписи: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Пакетная подпись: {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "Выбрано {{0}} IPA-файлов (только пакетное подписание).",
        "Selected {{0}} IPAs": "Выбрано {{0}} IPA",
    ],
    "pt": [
        "== Install only {{0}} ==": "== Apenas instalar {{0}} ==",
        "Install only failed (exit code {{0}}).": "Apenas falhou a instalação (código de saída {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Apenas instalação em lote: {{0}} IPAs ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} arquivos IPA selecionados (somente assinatura em lote).",
        "== Batch sign-only: {{0}} IPAs ==": "== Assinatura em lote: {{0}} IPAs ==",
        "Selected {{0}} IPAs": "{{0}} IPAs selecionados",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Assinatura em lote simulada: {{0}} IPAs ==",
    ],
    "it": [
        "== Install only {{0}} ==": "== Solo installa {{0}} ==",
        "Install only failed (exit code {{0}}).": "Solo installazione non riuscita (codice di uscita {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Solo installazione batch: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Solo firma batch: {{0}} IPA ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Solo firma batch simulata: {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} file IPA selezionati (solo firma batch).",
        "Selected {{0}} IPAs": "{{0}} IPA selezionati",
    ],
    "ar": [
        "== Install only {{0}} ==": "== تثبيت فقط {{0}} ==",
        "Install only failed (exit code {{0}}).": "فشل التثبيت فقط (رمز الخروج {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== التثبيت الدفعي فقط: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== توقيع الدفعة فقط: {{0}} IPA ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== محاكاة توقيع الدفعة فقط: {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "تم تحديد {{0}} ملف IPA (توقيع الدفعة فقط).",
        "Selected {{0}} IPAs": "تم تحديد {{0}} IPA",
    ],
    "hi": [
        "== Install only {{0}} ==": "== केवल इंस्टॉल करें {{0}} ==",
        "Install only failed (exit code {{0}}).": "केवल इंस्टॉल विफल (निकास कोड {{0}})।",
        "== Batch install only: {{0}} IPAs ==": "== केवल बैच इंस्टॉल: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== बैच साइन-ओनली: {{0}} IPA ==",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== सिम्युलेटेड बैच साइन-ओनली: {{0}} IPA ==",
        "Selected {{0}} IPA files (batch sign-only).": "चयनित {{0}} IPA फ़ाइलें (केवल बैच साइन)।",
        "Selected {{0}} IPAs": "चयनित {{0}} IPA",
    ],
    "id": [
        "== Install only {{0}} ==": "== Hanya pasang {{0}} ==",
        "Install only failed (exit code {{0}}).": "Hanya pemasangan gagal (kode keluar {{0}}).",
        "== Batch install only: {{0}} IPAs ==": "== Hanya pemasangan massal: {{0}} IPA ==",
        "== Batch sign-only: {{0}} IPAs ==": "== Hanya tanda tangan massal: {{0}} IPA ==",
        "Selected {{0}} IPAs": "{{0}} IPA dipilih",
        "Selected {{0}} IPA files (batch sign-only).": "{{0}} file IPA dipilih (hanya tanda tangan massal).",
        "== Simulated batch sign-only: {{0}} IPAs ==": "== Simulasi hanya tanda tangan massal: {{0}} IPA ==",
    ],
]

let auroraNewTranslations: [String: [String: String]] = [
    "ja": [
        "Install only": "インストールのみ",
        "Install only finished ✅": "インストールのみ完了 ✅",
        "Batch install only finished ✅": "一括インストールのみ完了 ✅",
        "Batch install only finished with errors.": "一括インストールのみが終了しました（失敗あり）。",
        "Log": "ログ",
        "Patch IPA": "IPA を変更",
        "\n== Simulated multiple devices (3) ==\n": "== 複数のデバイスをシミュレート (3) ==",
        "Copy log": "コピーログ",
        "Add…": "追加…",
        "Could not read Info.plist.": "Info.plist を読み取れませんでした。",
        "Simulate multiple devices": "複数のデバイスをシミュレートする",
        "App: ": "アプリ：",
        "Batch sign-only finished ✅": "バッチ署名のみ完了 ✅",
        "No .app found in Payload.": "ペイロードに .app が見つかりません。",
        "Export log…": "ログをエクスポート…",
        "Choose IPA files to add (multiple selection)": "追加する IPA ファイルを選択してください (複数選択)",
        "This app has no replaceable icon files (it may use Assets.car).": "このアプリには、置き換え可能なアイコン ファイルがありません (Assets.car を使用する場合があります)。",
        "Batch selection only supports sign-only.": "バッチ選択では署名のみに対応しています。",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "無効なバンドル ID (文字、数字、ドット、ハイフンのみ)。",
        "Apply patch": "変更を適用",
        "Test: revealed Demo-1-signed.ipa in Finder": "テスト: Finder で Demo-1-signed.ipa が明らかになりました",
        "Choose icon…": "アイコンを選択してください…",
        "Clear": "クリア",
        "Patch…": "変更…",
        "⚠️ Some apps may break after patching.": "⚠️ 一部のアプリは変更後に動作しなくなる場合があります。",
        "Display name (leave blank to keep)": "表示名 (空白のままにしておきます)",
        "Icon: none": "アイコン: なし",
        "Test: reveal signed IPA in Finder": "テスト: Finder で署名済み IPA を表示",
        "Could not repack the IPA.": "IPAを再梱包できませんでした。",
        "Bundle ID (leave blank to keep)": "バンドル ID (保持する場合は空白のままにします)",
        "Batch sign-only (sequentially)": "バッチ署名のみ (順次)",
        "Could not unzip the IPA.": "IPAを解凍できませんでした。",
        "Liquid Glass interface": "液体ガラスインターフェース",
        "Multiple selection: batch sign-only only": "複数選択: バッチ署名のみ",
        "Simulate batch signing (3 IPAs)": "バッチ署名をシミュレートする (3 つの IPA)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(26 より前のシミュレートでは、液体ガラス オプションが非表示になり、クラシック UI に切り替わります)",
    ],
    "ko": [
        "Install only": "설치만",
        "Install only finished ✅": "설치만 완료 ✅",
        "Batch install only finished ✅": "일괄 설치만 완료 ✅",
        "Batch install only finished with errors.": "일괄 설치만 종료되었습니다(실패 항목 있음).",
        "Log": "로그",
        "\n== Simulated multiple devices (3) ==\n": "== 시뮬레이션된 여러 장치(3) ==",
        "Could not repack the IPA.": "IPA를 재포장할 수 없습니다.",
        "Patch IPA": "IPA 수정",
        "Add…": "추가…",
        "Copy log": "로그 복사",
        "Could not read Info.plist.": "Info.plist를 읽을 수 없습니다.",
        "No .app found in Payload.": "페이로드에 .app이 없습니다.",
        "Simulate multiple devices": "여러 장치 시뮬레이션",
        "App: ": "앱:",
        "Export log…": "로그 내보내기…",
        "Batch sign-only finished ✅": "일괄 서명만 완료 ✅",
        "⚠️ Some apps may break after patching.": "⚠️ 일부 앱은 수정 후 작동하지 않을 수 있습니다.",
        "Choose IPA files to add (multiple selection)": "추가할 IPA 파일 선택(다중 선택)",
        "This app has no replaceable icon files (it may use Assets.car).": "이 앱에는 교체 가능한 아이콘 파일이 없습니다(Assets.car를 사용할 수 있음).",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "잘못된 번들 ID(문자, 숫자, 점, 하이픈만)",
        "Batch selection only supports sign-only.": "일괄 선택은 서명만 지원합니다.",
        "Test: revealed Demo-1-signed.ipa in Finder": "테스트: Finder에 Demo-1-signed.ipa 공개",
        "Clear": "지우기",
        "Apply patch": "수정 적용",
        "Choose icon…": "아이콘을 선택하세요…",
        "Patch…": "수정…",
        "Test: reveal signed IPA in Finder": "테스트: Finder에서 서명된 IPA 보기",
        "Display name (leave blank to keep)": "표시 이름(유지하려면 비워두세요)",
        "Multiple selection: batch sign-only only": "다중 선택: 일괄 서명 전용",
        "Icon: none": "아이콘: 없음",
        "Could not unzip the IPA.": "IPA의 압축을 풀 수 없습니다.",
        "Batch sign-only (sequentially)": "일괄 서명 전용(순차적)",
        "Bundle ID (leave blank to keep)": "번들 ID(유지하려면 비워두세요)",
        "Simulate batch signing (3 IPAs)": "일괄 서명 시뮬레이션(IPA 3개)",
        "Liquid Glass interface": "액체 유리 인터페이스",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(26 이전 시뮬레이션에서는 Liquid Glass 옵션을 숨기고 클래식 UI로 전환합니다)",
    ],
    "es": [
        "Install only": "Solo instalar",
        "Install only finished ✅": "Solo instalación completada ✅",
        "Batch install only finished ✅": "Solo instalación por lotes completada ✅",
        "Batch install only finished with errors.": "Solo instalación por lotes finalizada con errores.",
        "Log": "Registro",
        "Could not repack the IPA.": "No se pudo volver a empaquetar la IPA.",
        "\n== Simulated multiple devices (3) ==\n": "== Múltiples dispositivos simulados (3) ==",
        "Could not read Info.plist.": "No se pudo leer Info.plist.",
        "Simulate multiple devices": "Simular múltiples dispositivos",
        "Patch IPA": "Modificar IPA",
        "Add…": "Agregar…",
        "Copy log": "Copiar registro",
        "App: ": "Aplicación:",
        "Batch sign-only finished ✅": "Firma por lotes (solo) completada ✅",
        "No .app found in Payload.": "No se encontró ninguna aplicación en Payload.",
        "Export log…": "Exportar registro…",
        "⚠️ Some apps may break after patching.": "⚠️ Algunas aplicaciones pueden fallar después de la modificación.",
        "Choose IPA files to add (multiple selection)": "Elija archivos IPA para agregar (selección múltiple)",
        "This app has no replaceable icon files (it may use Assets.car).": "Esta aplicación no tiene archivos de íconos reemplazables (puede usar Assets.car).",
        "Test: revealed Demo-1-signed.ipa in Finder": "Prueba: Demo-1-signed.ipa revelado en Finder",
        "Batch selection only supports sign-only.": "La selección por lotes solo admite firma.",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "ID de paquete no válido (solo letras, dígitos, puntos y guiones).",
        "Clear": "Borrar",
        "Choose icon…": "Elija el ícono…",
        "Patch…": "Modificar…",
        "Apply patch": "Aplicar cambios",
        "Display name (leave blank to keep)": "Nombre para mostrar (déjelo en blanco para conservarlo)",
        "Icon: none": "Icono: ninguno",
        "Batch sign-only (sequentially)": "Solo firma por lotes (secuencialmente)",
        "Multiple selection: batch sign-only only": "Selección múltiple: solo firma por lotes",
        "Bundle ID (leave blank to keep)": "ID del paquete (déjelo en blanco para conservarlo)",
        "Test: reveal signed IPA in Finder": "Prueba: mostrar IPA firmada en Finder",
        "Could not unzip the IPA.": "No se pudo descomprimir la IPA.",
        "Simulate batch signing (3 IPAs)": "Simular firma por lotes (3 IPA)",
        "Liquid Glass interface": "Interfaz de vidrio líquido",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(La simulación anterior al 26 oculta la opción Liquid Glass y cambia a la interfaz de usuario clásica)",
    ],
    "fr": [
        "Install only": "Installer uniquement",
        "Install only finished ✅": "Installation uniquement terminée ✅",
        "Batch install only finished ✅": "Installation par lots uniquement terminée ✅",
        "Batch install only finished with errors.": "Installation par lots uniquement terminée avec des erreurs.",
        "Log": "Journal",
        "Could not repack the IPA.": "Impossible de reconditionner l'IPA.",
        "\n== Simulated multiple devices (3) ==\n": "== Plusieurs appareils simulés (3) ==",
        "Simulate multiple devices": "Simuler plusieurs appareils",
        "Add…": "Ajouter…",
        "Patch IPA": "Modifier l’IPA",
        "Copy log": "Copier le journal",
        "Could not read Info.plist.": "Impossible de lire Info.plist.",
        "No .app found in Payload.": "Aucun .app trouvé dans Payload.",
        "Batch sign-only finished ✅": "Signature par lots (uniquement) terminée ✅",
        "Export log…": "Exporter le journal…",
        "App: ": "Application :",
        "Choose IPA files to add (multiple selection)": "Choisissez les fichiers IPA à ajouter (sélection multiple)",
        "Batch selection only supports sign-only.": "La sélection par lots prend uniquement en charge la signature seule.",
        "⚠️ Some apps may break after patching.": "⚠️ Certaines apps peuvent ne plus fonctionner après modification.",
        "This app has no replaceable icon files (it may use Assets.car).": "Cette application n'a pas de fichiers d'icônes remplaçables (elle peut utiliser Assets.car).",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "ID de bundle non valide (lettres, chiffres, points et traits d’union uniquement).",
        "Apply patch": "Appliquer les modifications",
        "Clear": "Effacer",
        "Patch…": "Modifier…",
        "Test: revealed Demo-1-signed.ipa in Finder": "Test : révélé Demo-1-signed.ipa dans le Finder",
        "Test: reveal signed IPA in Finder": "Test : afficher l’IPA signée dans le Finder",
        "Display name (leave blank to keep)": "Nom d'affichage (laisser vide pour conserver)",
        "Choose icon…": "Choisissez l'icône…",
        "Multiple selection: batch sign-only only": "Sélection multiple : signature par lots uniquement",
        "Icon: none": "Icône : aucun",
        "Bundle ID (leave blank to keep)": "ID de bundle (laisser vide pour conserver)",
        "Batch sign-only (sequentially)": "Signature par lots uniquement (séquentiellement)",
        "Liquid Glass interface": "Interface en verre liquide",
        "Could not unzip the IPA.": "Impossible de décompresser l'IPA.",
        "Simulate batch signing (3 IPAs)": "Simuler la signature par lots (3 IPA)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(La simulation pré-26 masque l'option Liquid Glass et passe à l'interface utilisateur classique)",
    ],
    "de": [
        "Install only": "Nur installieren",
        "Install only finished ✅": "Nur Installation abgeschlossen ✅",
        "Batch install only finished ✅": "Nur Batch-Installation abgeschlossen ✅",
        "Batch install only finished with errors.": "Nur Batch-Installation mit Fehlern abgeschlossen.",
        "Log": "Protokoll",
        "Could not repack the IPA.": "Das IPA konnte nicht neu gepackt werden.",
        "\n== Simulated multiple devices (3) ==\n": "== Simulierte mehrere Geräte (3) ==",
        "Patch IPA": "IPA ändern",
        "Simulate multiple devices": "Simulieren Sie mehrere Geräte",
        "Could not read Info.plist.": "Info.plist konnte nicht gelesen werden.",
        "Add…": "Hinzufügen…",
        "Copy log": "Protokoll kopieren",
        "App: ": "App:",
        "Choose IPA files to add (multiple selection)": "Wählen Sie IPA-Dateien zum Hinzufügen aus (Mehrfachauswahl)",
        "Batch sign-only finished ✅": "Batch-Signierung (nur) abgeschlossen ✅",
        "Export log…": "Protokoll exportieren…",
        "Batch selection only supports sign-only.": "Die Stapelauswahl unterstützt nur das Nur-Signieren.",
        "This app has no replaceable icon files (it may use Assets.car).": "Diese App verfügt über keine austauschbaren Symboldateien (sie verwendet möglicherweise Assets.car).",
        "⚠️ Some apps may break after patching.": "⚠️ Einige Apps funktionieren nach der Änderung möglicherweise nicht mehr.",
        "Test: revealed Demo-1-signed.ipa in Finder": "Test: Demo-1-signed.ipa im Finder angezeigt",
        "Apply patch": "Änderungen anwenden",
        "No .app found in Payload.": "Keine .app in Payload gefunden.",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "Ungültige Bundle-ID (nur Buchstaben, Ziffern, Punkte und Bindestriche).",
        "Clear": "Löschen",
        "Patch…": "Ändern…",
        "Choose icon…": "Symbol auswählen…",
        "Test: reveal signed IPA in Finder": "Test: Signiertes IPA im Finder anzeigen",
        "Display name (leave blank to keep)": "Anzeigename (zum Behalten leer lassen)",
        "Icon: none": "Symbol: keines",
        "Batch sign-only (sequentially)": "Nur Batch-Signatur (sequentiell)",
        "Multiple selection: batch sign-only only": "Mehrfachauswahl: Nur Batch-Signatur",
        "Bundle ID (leave blank to keep)": "Bundle-ID (zum Behalten leer lassen)",
        "Liquid Glass interface": "Flüssigglas-Schnittstelle",
        "Could not unzip the IPA.": "Das IPA konnte nicht entpackt werden.",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(Simulierte Version vor 26 verbirgt die Option „Liquid Glass“ und wechselt zur klassischen Benutzeroberfläche.)",
        "Simulate batch signing (3 IPAs)": "Stapelsignierung simulieren (3 IPAs)",
    ],
    "ru": [
        "Install only": "Только установка",
        "Install only finished ✅": "Установка завершена ✅",
        "Batch install only finished ✅": "Пакетная установка завершена ✅",
        "Batch install only finished with errors.": "Пакетная установка завершена с ошибками.",
        "Log": "Журнал",
        "Simulate multiple devices": "Имитировать несколько устройств",
        "\n== Simulated multiple devices (3) ==\n": "== Имитация нескольких устройств (3) ==",
        "Could not repack the IPA.": "Не удалось перепаковать IPA.",
        "Patch IPA": "Изменить IPA",
        "Copy log": "Копировать журнал",
        "Batch sign-only finished ✅": "Пакетная подпись (только) завершена ✅",
        "App: ": "Приложение:",
        "No .app found in Payload.": "В Payload не найдено .app.",
        "Add…": "Добавить…",
        "Export log…": "Экспортировать журнал…",
        "Choose IPA files to add (multiple selection)": "Выберите файлы IPA для добавления (множественный выбор)",
        "Could not read Info.plist.": "Не удалось прочитать Info.plist.",
        "This app has no replaceable icon files (it may use Assets.car).": "В этом приложении нет заменяемых файлов значков (оно может использовать Assets.car).",
        "⚠️ Some apps may break after patching.": "⚠️ Некоторые приложения могут сломаться после изменения.",
        "Test: revealed Demo-1-signed.ipa in Finder": "Тест: обнаружен Demo-1-signed.ipa в Finder",
        "Batch selection only supports sign-only.": "Пакетный выбор поддерживает только подпись.",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "Неверный идентификатор пакета (только буквы, цифры, точки и дефисы).",
        "Choose icon…": "Выберите значок…",
        "Apply patch": "Применить изменения",
        "Clear": "Очистить",
        "Patch…": "Изменить…",
        "Display name (leave blank to keep)": "Отображаемое имя (оставьте пустым, чтобы оставить)",
        "Icon: none": "Значок: нет",
        "Test: reveal signed IPA in Finder": "Тест: показать подписанный IPA в Finder",
        "Bundle ID (leave blank to keep)": "Идентификатор пакета (оставьте пустым, чтобы сохранить)",
        "Multiple selection: batch sign-only only": "Множественный выбор: только пакетная подпись",
        "Batch sign-only (sequentially)": "Пакетная подпись (последовательно)",
        "Liquid Glass interface": "Интерфейс жидкого стекла",
        "Could not unzip the IPA.": "Не удалось разархивировать IPA.",
        "Simulate batch signing (3 IPAs)": "Имитация пакетного подписания (3 IPA)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(Имитация версии до 26 скрывает опцию Liquid Glass и переключается на классический интерфейс)",
    ],
    "pt": [
        "Install only": "Apenas instalar",
        "Install only finished ✅": "Apenas instalação concluída ✅",
        "Batch install only finished ✅": "Apenas instalação em lote concluída ✅",
        "Batch install only finished with errors.": "Apenas instalação em lote concluída com erros.",
        "Log": "Registro",
        "Patch IPA": "Modificar IPA",
        "Could not repack the IPA.": "Não foi possível reembalar o IPA.",
        "\n== Simulated multiple devices (3) ==\n": "== Vários dispositivos simulados (3) ==",
        "Simulate multiple devices": "Simule vários dispositivos",
        "Add…": "Adicionar…",
        "Copy log": "Copiar registro",
        "No .app found in Payload.": "Nenhum .app encontrado no Payload.",
        "Could not read Info.plist.": "Não foi possível ler o Info.plist.",
        "Batch sign-only finished ✅": "Assinatura em lote concluída ✅",
        "App: ": "Aplicativo:",
        "Export log…": "Exportar registro…",
        "Choose IPA files to add (multiple selection)": "Escolha os arquivos IPA para adicionar (seleção múltipla)",
        "⚠️ Some apps may break after patching.": "⚠️ Alguns aplicativos podem falhar após a modificação.",
        "This app has no replaceable icon files (it may use Assets.car).": "Este aplicativo não possui arquivos de ícone substituíveis (pode usar Assets.car).",
        "Apply patch": "Aplicar alterações",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "ID do pacote inválido (somente letras, dígitos, pontos e hifens).",
        "Batch selection only supports sign-only.": "A seleção em lote oferece suporte apenas para assinatura.",
        "Test: revealed Demo-1-signed.ipa in Finder": "Teste: revelou Demo-1-signed.ipa no Finder",
        "Clear": "Limpar",
        "Patch…": "Modificar…",
        "Choose icon…": "Escolha o ícone…",
        "Display name (leave blank to keep)": "Nome de exibição (deixe em branco para manter)",
        "Multiple selection: batch sign-only only": "Seleção múltipla: somente assinatura em lote",
        "Bundle ID (leave blank to keep)": "ID do pacote (deixe em branco para manter)",
        "Test: reveal signed IPA in Finder": "Teste: mostrar IPA assinado no Finder",
        "Icon: none": "Ícone: nenhum",
        "Could not unzip the IPA.": "Não foi possível descompactar o IPA.",
        "Liquid Glass interface": "Interface de vidro líquido",
        "Batch sign-only (sequentially)": "Somente assinatura em lote (sequencialmente)",
        "Simulate batch signing (3 IPAs)": "Simular assinatura em lote (3 IPAs)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(A simulação pré-26 oculta a opção Liquid Glass e muda para a UI clássica)",
    ],
    "it": [
        "Install only": "Solo installa",
        "Install only finished ✅": "Solo installazione completata ✅",
        "Batch install only finished ✅": "Solo installazione batch completata ✅",
        "Batch install only finished with errors.": "Solo installazione batch terminata con errori.",
        "Log": "Registro",
        "Patch IPA": "Modifica IPA",
        "\n== Simulated multiple devices (3) ==\n": "== Dispositivi multipli simulati (3) ==",
        "Could not read Info.plist.": "Impossibile leggere Info.plist.",
        "Simulate multiple devices": "Simula più dispositivi",
        "Could not repack the IPA.": "Impossibile reimballare l'IPA.",
        "Add…": "Aggiungi…",
        "Copy log": "Copia registro",
        "Batch sign-only finished ✅": "Firma batch (solo) completata ✅",
        "No .app found in Payload.": "Nessuna .app trovata in Payload.",
        "App: ": "Applicazione:",
        "Export log…": "Esporta registro...",
        "Choose IPA files to add (multiple selection)": "Scegli i file IPA da aggiungere (selezione multipla)",
        "This app has no replaceable icon files (it may use Assets.car).": "Questa app non ha file icona sostituibili (potrebbe utilizzare Assets.car).",
        "⚠️ Some apps may break after patching.": "⚠️ Alcune app potrebbero non funzionare più dopo la modifica.",
        "Batch selection only supports sign-only.": "La selezione batch supporta solo la firma.",
        "Test: revealed Demo-1-signed.ipa in Finder": "Test: rivelato Demo-1-signed.ipa nel Finder",
        "Choose icon…": "Scegli l'icona...",
        "Apply patch": "Applica modifiche",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "ID pacchetto non valido (solo lettere, cifre, punti e trattini).",
        "Clear": "Rimuovi",
        "Patch…": "Modifica…",
        "Icon: none": "Icona: nessuna",
        "Multiple selection: batch sign-only only": "Selezione multipla: solo firma batch",
        "Display name (leave blank to keep)": "Nome visualizzato (lascia vuoto per mantenerlo)",
        "Test: reveal signed IPA in Finder": "Test: mostra l’IPA firmato nel Finder",
        "Could not unzip the IPA.": "Impossibile decomprimere l'IPA.",
        "Liquid Glass interface": "Interfaccia in vetro liquido",
        "Batch sign-only (sequentially)": "Solo firma batch (in sequenza)",
        "Bundle ID (leave blank to keep)": "ID pacchetto (lascia vuoto per mantenerlo)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(La simulazione precedente alla 26 nasconde l'opzione Vetro liquido e passa all'interfaccia utente classica)",
        "Simulate batch signing (3 IPAs)": "Simulare la firma batch (3 IPA)",
    ],
    "ar": [
        "Install only": "تثبيت فقط",
        "Install only finished ✅": "اكتمل التثبيت فقط ✅",
        "Batch install only finished ✅": "اكتمل التثبيت الدفعي فقط ✅",
        "Batch install only finished with errors.": "اكتمل التثبيت الدفعي فقط مع أخطاء.",
        "Log": "سجل",
        "Could not repack the IPA.": "لا يمكن إعادة حزم IPA.",
        "\n== Simulated multiple devices (3) ==\n": "== محاكاة أجهزة متعددة (3) ==",
        "Patch IPA": "تعديل IPA",
        "Simulate multiple devices": "محاكاة أجهزة متعددة",
        "Add…": "إضافة…",
        "Could not read Info.plist.": "لا يمكن قراءة Info.plist.",
        "App: ": "برنامج:",
        "Batch sign-only finished ✅": "اكتمل توقيع الدفعة ✅",
        "No .app found in Payload.": "لم يتم العثور على ‎.app في Payload.",
        "Copy log": "نسخ السجل",
        "Export log…": "تصدير السجل...",
        "This app has no replaceable icon files (it may use Assets.car).": "لا يحتوي هذا التطبيق على ملفات أيقونات قابلة للاستبدال (قد يستخدم Assets.car).",
        "Batch selection only supports sign-only.": "تحديد الدفعة يدعم التوقيع فقط.",
        "⚠️ Some apps may break after patching.": "⚠️ قد تتعطل بعض التطبيقات بعد التعديل.",
        "Choose IPA files to add (multiple selection)": "اختر ملفات IPA لإضافتها (اختيار متعدد)",
        "Apply patch": "تطبيق التعديلات",
        "Choose icon…": "اختر أيقونة…",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "معرف الحزمة غير صالح (الأحرف والأرقام والنقاط والواصلات فقط).",
        "Clear": "مسح",
        "Patch…": "تعديل…",
        "Test: revealed Demo-1-signed.ipa in Finder": "الاختبار: تم الكشف عن Demo-1-signed.ipa في Finder",
        "Icon: none": "الأيقونة: لا يوجد",
        "Bundle ID (leave blank to keep)": "معرف الحزمة (اتركه فارغًا للاحتفاظ به)",
        "Multiple selection: batch sign-only only": "الاختيار المتعدد: توقيع الدفعة فقط",
        "Test: reveal signed IPA in Finder": "اختبار: إظهار IPA الموقعة في Finder",
        "Display name (leave blank to keep)": "اسم العرض (اتركه فارغًا للاحتفاظ به)",
        "Batch sign-only (sequentially)": "توقيع الدفعة فقط (بالتسلسل)",
        "Simulate batch signing (3 IPAs)": "محاكاة توقيع الدفعة (3 IPAs)",
        "Liquid Glass interface": "واجهة الزجاج السائل",
        "Could not unzip the IPA.": "لا يمكن فك ضغط IPA.",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(تخفي محاكاة ما قبل 26 خيار Liquid Glass وتتحول إلى واجهة المستخدم الكلاسيكية)",
    ],
    "hi": [
        "Install only": "केवल इंस्टॉल करें",
        "Install only finished ✅": "केवल इंस्टॉल पूर्ण ✅",
        "Batch install only finished ✅": "केवल बैच इंस्टॉल पूर्ण ✅",
        "Batch install only finished with errors.": "केवल बैच इंस्टॉल त्रुटियों के साथ संपन्न।",
        "Log": "लॉग",
        "Patch IPA": "IPA संशोधित करें",
        "\n== Simulated multiple devices (3) ==\n": "== सिम्युलेटेड एकाधिक डिवाइस (3) ==",
        "Could not repack the IPA.": "आईपीए को दोबारा पैक नहीं किया जा सका.",
        "Add…": "जोड़ें…",
        "Copy log": "लॉग कॉपी करें",
        "Could not read Info.plist.": "Info.plist नहीं पढ़ सका.",
        "No .app found in Payload.": "पेलोड में कोई .app नहीं मिला.",
        "Simulate multiple devices": "अनेक डिवाइसों का अनुकरण करें",
        "App: ": "अनुप्रयोग:",
        "Batch sign-only finished ✅": "बैच साइन-ओनली समाप्त ✅",
        "Export log…": "लॉग निर्यात करें...",
        "Choose IPA files to add (multiple selection)": "जोड़ने के लिए IPA फ़ाइलें चुनें (एकाधिक चयन)",
        "⚠️ Some apps may break after patching.": "⚠️ बदलाव के बाद कुछ ऐप्स काम नहीं कर सकते।",
        "Batch selection only supports sign-only.": "बैच चयन केवल साइन-ओनली का समर्थन करता है।",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "अमान्य बंडल आईडी (केवल अक्षर, अंक, बिंदु और हाइफ़न)।",
        "Test: revealed Demo-1-signed.ipa in Finder": "परीक्षण: फाइंडर में डेमो-1-signed.ipa का पता चला",
        "Apply patch": "बदलाव लागू करें",
        "Clear": "हटाएँ",
        "Choose icon…": "आइकन चुनें...",
        "Display name (leave blank to keep)": "प्रदर्शन नाम (रखने के लिए खाली छोड़ें)",
        "Patch…": "संशोधित करें…",
        "Test: reveal signed IPA in Finder": "परीक्षण: Finder में हस्ताक्षरित IPA दिखाएँ",
        "Multiple selection: batch sign-only only": "एकाधिक चयन: केवल बैच साइन",
        "Icon: none": "चिह्न: कोई नहीं",
        "Batch sign-only (sequentially)": "बैच साइन-ओनली (क्रमिक रूप से)",
        "Bundle ID (leave blank to keep)": "बंडल आईडी (रखने के लिए खाली छोड़ें)",
        "Could not unzip the IPA.": "IPA को अनज़िप नहीं किया जा सका.",
        "Liquid Glass interface": "तरल ग्लास इंटरफ़ेस",
        "Simulate batch signing (3 IPAs)": "बैच हस्ताक्षर का अनुकरण करें (3 आईपीए)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(सिम्युलेटेड प्री-26 लिक्विड ग्लास विकल्प को छुपाता है और क्लासिक यूआई पर स्विच करता है)",
        "This app has no replaceable icon files (it may use Assets.car).": "इस ऐप में कोई बदली जाने योग्य आइकन फ़ाइलें नहीं हैं (यह Assets.car का उपयोग कर सकता है)।",
    ],
    "id": [
        "Install only": "Hanya pasang",
        "Install only finished ✅": "Hanya pemasangan selesai ✅",
        "Batch install only finished ✅": "Hanya pemasangan massal selesai ✅",
        "Batch install only finished with errors.": "Hanya pemasangan massal selesai dengan kesalahan.",
        "Log": "Catatan",
        "Could not repack the IPA.": "Tidak dapat mengemas ulang IPA.",
        "\n== Simulated multiple devices (3) ==\n": "== Simulasi beberapa perangkat (3) ==",
        "Simulate multiple devices": "Simulasikan beberapa perangkat",
        "Patch IPA": "Ubah IPA",
        "Add…": "Tambah…",
        "Copy log": "Salin catatan",
        "No .app found in Payload.": "Tidak ada .app yang ditemukan di Payload.",
        "Could not read Info.plist.": "Tidak dapat membaca Info.plist.",
        "App: ": "Aplikasi:",
        "Export log…": "Ekspor log…",
        "Choose IPA files to add (multiple selection)": "Pilih file IPA untuk ditambahkan (pilihan ganda)",
        "Batch sign-only finished ✅": "Hanya tanda tangan massal selesai ✅",
        "This app has no replaceable icon files (it may use Assets.car).": "Aplikasi ini tidak memiliki file ikon yang dapat diganti (mungkin menggunakan Assets.car).",
        "Batch selection only supports sign-only.": "Pilihan batch hanya mendukung tanda tangan saja.",
        "⚠️ Some apps may break after patching.": "⚠️ Beberapa aplikasi mungkin rusak setelah diubah.",
        "Apply patch": "Terapkan perubahan",
        "Choose icon…": "Pilih ikon…",
        "Test: revealed Demo-1-signed.ipa in Finder": "Tes: terungkap Demo-1-signed.ipa di Finder",
        "Clear": "Hapus",
        "Patch…": "Ubah…",
        "Test: reveal signed IPA in Finder": "Tes: tampilkan IPA bertanda tangan di Finder",
        "Display name (leave blank to keep)": "Nama tampilan (biarkan kosong agar tetap ada)",
        "Icon: none": "Ikon: tidak ada",
        "Bundle ID (leave blank to keep)": "ID Paket (kosongkan untuk mempertahankan)",
        "Multiple selection: batch sign-only only": "Pilihan ganda: hanya tanda batch",
        "Invalid Bundle ID (letters, digits, dots and hyphens only).": "ID Paket tidak valid (hanya huruf, angka, titik, dan tanda hubung).",
        "Liquid Glass interface": "Antarmuka Kaca Cair",
        "Could not unzip the IPA.": "Tidak dapat mengekstrak IPA.",
        "Batch sign-only (sequentially)": "Hanya tanda tangan massal (berurutan)",
        "Simulate batch signing (3 IPAs)": "Simulasikan penandatanganan batch (3 IPA)",
        "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)": "(Simulasi pra-26 menyembunyikan opsi Liquid Glass dan beralih ke UI klasik)",
    ],
]

let auroraTemplateTranslations: [String: [String: String]] = [
    "ja": [
        "== Sign only {{0}} ==": "== {{0}} のみに署名 ==",
        "\nSign-in failed (exit code {{0}}).\n": "サインインに失敗しました (終了コード {{0}})。",
        "\n== Signing in {{0}} ==\n": "== {{0}} にサインインしています ==",
        "\nInstall failed (exit code {{0}}).\n": "インストールに失敗しました (終了コード {{0}})。",
        "\n== Signing & installing {{0}} ==\n": "== {{0}} の署名とインストール ==",
        "Test supporter {{0}}": "テストサポーター {{0}}",
        "Update check failed: {{0}}": "更新チェックに失敗しました: {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS {{0}} が検出されました。 iOS/iPadOS 15以降が必要です。",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS {{0}} が検出されました。 iOS 9以降が必要です。",
        "Could not launch: {{0}}\n": "起動できませんでした: {{0}}",
        "Sign only failed (exit code {{0}}).": "署名のみが失敗しました (終了コード {{0}})。",
        "New version v{{0}} is available!\nYou have v{{1}}.": "新しいバージョン v{{0}} が利用可能になりました。\nあなたは v{{1}} を持っています。",
        "You already have the latest version (v{{0}}).": "すでに最新バージョン (v{{0}}) がインストールされています。",
        "Version: v{{0}}": "バージョン: v{{0}}",
        "New version v{{0}} is available": "新しいバージョン v{{0}} が利用可能です",
    ],
    "ko": [
        "\nSign-in failed (exit code {{0}}).\n": "로그인에 실패했습니다(종료 코드 {{0}}).",
        "\n== Signing in {{0}} ==\n": "== {{0}}에 로그인 중 ==",
        "Could not launch: {{0}}\n": "실행할 수 없습니다: {{0}}",
        "== Sign only {{0}} ==": "== 서명만 {{0}} ==",
        "Sign only failed (exit code {{0}}).": "서명에만 실패했습니다(종료 코드 {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== {{0}} 서명 및 설치 ==",
        "\nInstall failed (exit code {{0}}).\n": "설치에 실패했습니다(종료 코드 {{0}}).",
        "Update check failed: {{0}}": "업데이트 확인 실패: {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS {{0}}을(를) 감지했습니다. iOS/iPadOS 15 이상이 필요합니다.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS {{0}}을(를) 감지했습니다. iOS 9 이상이 필요합니다.",
        "Test supporter {{0}}": "테스트 후원자 {{0}}",
        "You already have the latest version (v{{0}}).": "이미 최신 버전(v{{0}})이 있습니다.",
        "New version v{{0}} is available!\nYou have v{{1}}.": "새 버전 v{{0}}을(를) 사용할 수 있습니다!\nv{{1}}이 있습니다.",
        "New version v{{0}} is available": "새 버전 v{{0}}을(를) 사용할 수 있습니다.",
        "Version: v{{0}}": "버전: v{{0}}",
    ],
    "es": [
        "== Sign only {{0}} ==": "== Firmar solo {{0}} ==",
        "Could not launch: {{0}}\n": "No se pudo iniciar: {{0}}",
        "\n== Signing in {{0}} ==\n": "== Iniciar sesión {{0}} ==",
        "\nSign-in failed (exit code {{0}}).\n": "Error al iniciar sesión (código de salida {{0}}).",
        "Test supporter {{0}}": "Partidario de prueba {{0}}",
        "\nInstall failed (exit code {{0}}).\n": "La instalación falló (código de salida {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Firmar e instalar {{0}} ==",
        "Sign only failed (exit code {{0}}).": "Sólo se produjo un error al iniciar sesión (código de salida {{0}}).",
        "You already have the latest version (v{{0}}).": "Ya tienes la última versión (v{{0}}).",
        "Update check failed: {{0}}": "Error en la comprobación de actualización: {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS detectado {{0}}. Se requiere iOS/iPadOS 15 o posterior.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS detectado {{0}}. Se requiere iOS 9 o posterior.",
        "Version: v{{0}}": "Versión: v{{0}}",
        "New version v{{0}} is available!\nYou have v{{1}}.": "¡La nueva versión v{{0}} está disponible!\nTienes v{{1}}.",
        "New version v{{0}} is available": "Nueva versión v{{0}} está disponible",
    ],
    "fr": [
        "\nSign-in failed (exit code {{0}}).\n": "Échec de la connexion (code de sortie {{0}}).",
        "\n== Signing in {{0}} ==\n": "== Connexion {{0}} ==",
        "Could not launch: {{0}}\n": "Impossible de lancer : {{0}}",
        "Sign only failed (exit code {{0}}).": "Échec de la signature uniquement (code de sortie {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Signature et installation {{0}} ==",
        "\nInstall failed (exit code {{0}}).\n": "Échec de l'installation (code de sortie {{0}}).",
        "== Sign only {{0}} ==": "== Signer uniquement {{0}} ==",
        "Test supporter {{0}}": "Supporteur du test {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS {{0}} détecté. iOS/iPadOS 15 ou version ultérieure est requis.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS {{0}} détecté. iOS 9 ou version ultérieure est requis.",
        "Update check failed: {{0}}": "Échec de la vérification de la mise à jour : {{0}}",
        "Version: v{{0}}": "Version : v{{0}}",
        "You already have the latest version (v{{0}}).": "Vous disposez déjà de la dernière version (v{{0}}).",
        "New version v{{0}} is available": "La nouvelle version v{{0}} est disponible",
        "New version v{{0}} is available!\nYou have v{{1}}.": "La nouvelle version v{{0}} est disponible !\nVous avez v{{1}}.",
    ],
    "de": [
        "\n== Signing in {{0}} ==\n": "== Anmelden {{0}} ==",
        "== Sign only {{0}} ==": "== Nur signieren {{0}} ==",
        "Could not launch: {{0}}\n": "Konnte nicht gestartet werden: {{0}}",
        "\nSign-in failed (exit code {{0}}).\n": "Die Anmeldung ist fehlgeschlagen (Exit-Code {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Signieren und Installieren von {{0}} ==",
        "Sign only failed (exit code {{0}}).": "Nur das Signieren ist fehlgeschlagen (Exitcode {{0}}).",
        "Test supporter {{0}}": "Testunterstützer {{0}}",
        "\nInstall failed (exit code {{0}}).\n": "Die Installation ist fehlgeschlagen (Exitcode {{0}}).",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS {{0}} erkannt. iOS/iPadOS 15 oder höher ist erforderlich.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS {{0}} erkannt. iOS 9 oder höher ist erforderlich.",
        "Version: v{{0}}": "Version: v{{0}}",
        "You already have the latest version (v{{0}}).": "Sie haben bereits die neueste Version (v{{0}}).",
        "New version v{{0}} is available!\nYou have v{{1}}.": "Neue Version v{{0}} ist verfügbar!\nDu hast v{{1}}.",
        "New version v{{0}} is available": "Neue Version v{{0}} ist verfügbar",
        "Update check failed: {{0}}": "Aktualisierungsprüfung fehlgeschlagen: {{0}}",
    ],
    "ru": [
        "\n== Signing in {{0}} ==\n": "== Вход {{0}} ==",
        "\nSign-in failed (exit code {{0}}).\n": "Не удалось войти в систему (код выхода {{0}}).",
        "== Sign only {{0}} ==": "== Только подпись {{0}} ==",
        "Could not launch: {{0}}\n": "Не удалось запустить: {{0}}",
        "Sign only failed (exit code {{0}}).": "Не удалось только войти (код выхода {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Подписание и установка {{0}} ==",
        "\nInstall failed (exit code {{0}}).\n": "Установка не удалась (код выхода {{0}}).",
        "Update check failed: {{0}}": "Проверка обновлений не удалась: {{0}}",
        "Test supporter {{0}}": "Сторонник тестирования {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "Обнаружена iOS {{0}}. Требуется iOS/iPadOS 15 или новее.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "Обнаружена iOS {{0}}. Требуется iOS 9 или новее.",
        "Version: v{{0}}": "Версия: v{{0}}",
        "New version v{{0}} is available!\nYou have v{{1}}.": "Доступна новая версия v{{0}}!\nУ вас есть v{{1}}.",
        "New version v{{0}} is available": "Доступна новая версия v{{0}}.",
        "You already have the latest version (v{{0}}).": "У вас уже установлена ​​последняя версия (v{{0}}).",
    ],
    "pt": [
        "\nSign-in failed (exit code {{0}}).\n": "Falha no login (código de saída {{0}}).",
        "Could not launch: {{0}}\n": "Não foi possível iniciar: {{0}}",
        "== Sign only {{0}} ==": "== Assine apenas {{0}} ==",
        "\n== Signing in {{0}} ==\n": "== Fazendo login {{0}} ==",
        "\nInstall failed (exit code {{0}}).\n": "Falha na instalação (código de saída {{0}}).",
        "Sign only failed (exit code {{0}}).": "Falha apenas no sinal (código de saída {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Assinando e instalando {{0}} ==",
        "Test supporter {{0}}": "Apoiador do teste {{0}}",
        "Update check failed: {{0}}": "Falha na verificação de atualização: {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS detectado {{0}}. É necessário iOS/iPadOS 15 ou posterior.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS detectado {{0}}. É necessário iOS 9 ou posterior.",
        "You already have the latest version (v{{0}}).": "Você já tem a versão mais recente (v{{0}}).",
        "Version: v{{0}}": "Versão: v{{0}}",
        "New version v{{0}} is available": "Nova versão v{{0}} está disponível",
        "New version v{{0}} is available!\nYou have v{{1}}.": "A nova versão v{{0}} está disponível!\nVocê tem v{{1}}.",
    ],
    "it": [
        "Could not launch: {{0}}\n": "Impossibile avviare: {{0}}",
        "== Sign only {{0}} ==": "== Firma solo {{0}} ==",
        "\n== Signing in {{0}} ==\n": "== Accesso a {{0}} ==",
        "Sign only failed (exit code {{0}}).": "Solo l'accesso non è riuscito (codice di uscita {{0}}).",
        "\nInstall failed (exit code {{0}}).\n": "Installazione non riuscita (codice di uscita {{0}}).",
        "\nSign-in failed (exit code {{0}}).\n": "Accesso non riuscito (codice di uscita {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== Firma e installazione di {{0}} ==",
        "Update check failed: {{0}}": "Controllo aggiornamento non riuscito: {{0}}",
        "You already have the latest version (v{{0}}).": "Hai già la versione più recente (v{{0}}).",
        "Test supporter {{0}}": "Sostenitore del test {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS rilevato {{0}}. È richiesto iOS/iPadOS 15 o versione successiva.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS rilevato {{0}}. È richiesto iOS 9 o versione successiva.",
        "Version: v{{0}}": "Versione: v{{0}}",
        "New version v{{0}} is available": "È disponibile la nuova versione v{{0}}",
        "New version v{{0}} is available!\nYou have v{{1}}.": "La nuova versione v{{0}} è disponibile!\nHai v{{1}}.",
    ],
    "ar": [
        "\n== Signing in {{0}} ==\n": "== تسجيل الدخول {{0}} ==",
        "\nSign-in failed (exit code {{0}}).\n": "فشل تسجيل الدخول (رمز الخروج {{0}}).",
        "Sign only failed (exit code {{0}}).": "فشل التسجيل فقط (رمز الخروج {{0}}).",
        "\nInstall failed (exit code {{0}}).\n": "فشل التثبيت (رمز الخروج {{0}}).",
        "\n== Signing & installing {{0}} ==\n": "== التوقيع والتثبيت {{0}} ==",
        "Could not launch: {{0}}\n": "تعذر التشغيل: {{0}}",
        "== Sign only {{0}} ==": "== قم بالتسجيل فقط {{0}} ==",
        "Test supporter {{0}}": "اختبار الداعم {{0}}",
        "You already have the latest version (v{{0}}).": "لديك بالفعل أحدث إصدار (الإصدار {{0}}).",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "تم اكتشاف iOS {{0}}. مطلوب iOS / iPadOS 15 أو أحدث.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "تم اكتشاف iOS {{0}}. مطلوب iOS 9 أو أحدث.",
        "Update check failed: {{0}}": "فشل التحقق من التحديث: {{0}}",
        "Version: v{{0}}": "الإصدار: الخامس{{0}}",
        "New version v{{0}} is available": "الإصدار الجديد v{{0}} متاح",
        "New version v{{0}} is available!\nYou have v{{1}}.": "الإصدار الجديد v{{0}} متاح!\nلديك v{{1}}.",
    ],
    "hi": [
        "\n== Signing in {{0}} ==\n": "== साइन इन करना {{0}} ==",
        "Sign only failed (exit code {{0}}).": "केवल साइन विफल (निकास कोड {{0}})।",
        "\nSign-in failed (exit code {{0}}).\n": "साइन-इन विफल (निकास कोड {{0}})।",
        "== Sign only {{0}} ==": "== केवल हस्ताक्षर करें {{0}} ==",
        "\nInstall failed (exit code {{0}}).\n": "इंस्टॉल विफल (निकास कोड {{0}})।",
        "Test supporter {{0}}": "परीक्षण समर्थक {{0}}",
        "\n== Signing & installing {{0}} ==\n": "==हस्ताक्षर करना और स्थापित करना {{0}} ==",
        "Update check failed: {{0}}": "अद्यतन जांच विफल: {{0}}",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "आईओएस {{0}} का पता चला। iOS/iPadOS 15 या बाद का संस्करण आवश्यक है।",
        "Detected iOS {{0}}. iOS 9 or later is required.": "आईओएस {{0}} का पता चला। iOS 9 या बाद का संस्करण आवश्यक है।",
        "You already have the latest version (v{{0}}).": "आपके पास पहले से ही नवीनतम संस्करण (v{{0}}) है।",
        "Version: v{{0}}": "संस्करण: v{{0}}",
        "New version v{{0}} is available!\nYou have v{{1}}.": "नया संस्करण v{{0}} उपलब्ध है!\nआपके पास v{{1}} है।",
        "Could not launch: {{0}}\n": "लॉन्च नहीं हो सका: {{0}}",
        "New version v{{0}} is available": "नया संस्करण v{{0}} उपलब्ध है",
    ],
    "id": [
        "\n== Signing in {{0}} ==\n": "== Masuk {{0}} ==",
        "== Sign only {{0}} ==": "== Tanda tangani saja {{0}} ==",
        "Sign only failed (exit code {{0}}).": "Hanya penandatanganan yang gagal (kode keluar {{0}}).",
        "Could not launch: {{0}}\n": "Tidak dapat diluncurkan: {{0}}",
        "\nSign-in failed (exit code {{0}}).\n": "Gagal masuk (kode keluar {{0}}).",
        "Test supporter {{0}}": "Pendukung tes {{0}}",
        "\nInstall failed (exit code {{0}}).\n": "Pemasangan gagal (kode keluar {{0}}).",
        "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.": "iOS terdeteksi {{0}}. iOS / iPadOS 15 atau lebih baru diperlukan.",
        "Detected iOS {{0}}. iOS 9 or later is required.": "iOS terdeteksi {{0}}. iOS 9 atau lebih baru diperlukan.",
        "\n== Signing & installing {{0}} ==\n": "== Menandatangani & memasang {{0}} ==",
        "Update check failed: {{0}}": "Pemeriksaan pembaruan gagal: {{0}}",
        "You already have the latest version (v{{0}}).": "Anda sudah memiliki versi terbaru (v{{0}}).",
        "New version v{{0}} is available!\nYou have v{{1}}.": "Versi baru v{{0}} telah tersedia!\nAnda punya v{{1}}.",
        "Version: v{{0}}": "Versi: v{{0}}",
        "New version v{{0}} is available": "Versi baru v{{0}} tersedia",
    ],
]

let auroraChooserTitleTranslations: [String: [String: String]] = [
    "ja": ["Choose your language": "言語を選択"],
    "ko": ["Choose your language": "언어 선택"],
    "es": ["Choose your language": "Elige tu idioma"],
    "fr": ["Choose your language": "Choisissez votre langue"],
    "de": ["Choose your language": "Wählen Sie Ihre Sprache"],
    "ru": ["Choose your language": "Выберите язык"],
    "pt": ["Choose your language": "Escolha seu idioma"],
    "it": ["Choose your language": "Scegli la lingua"],
    "ar": ["Choose your language": "اختر لغتك"],
    "hi": ["Choose your language": "अपनी भाषा चुनें"],
    "id": ["Choose your language": "Pilih bahasa Anda"],
]

let auroraFollowSystemTranslations: [String: [String: String]] = [
    "ja": ["Follow System": "システムに従う"],
    "ko": ["Follow System": "시스템 설정 따르기"],
    "es": ["Follow System": "Seguir el sistema"],
    "fr": ["Follow System": "Suivre le système"],
    "de": ["Follow System": "Systemeinstellung folgen"],
    "ru": ["Follow System": "Как в системе"],
    "pt": ["Follow System": "Seguir o sistema"],
    "it": ["Follow System": "Segui il sistema"],
    "ar": ["Follow System": "اتباع النظام"],
    "hi": ["Follow System": "सिस्टम का अनुसरण करें"],
    "id": ["Follow System": "Ikuti sistem"],
]

let auroraMiscTranslations: [String: [String: String]] = [
    "ja": ["Appearance": "外観", "System": "システム", "Light": "ライト", "Dark": "ダーク", "This device may not be supported": "このデバイスはサポートされていない可能性があります"],
    "ko": ["Appearance": "외관", "System": "시스템", "Light": "라이트", "Dark": "다크", "This device may not be supported": "이 기기는 지원되지 않을 수 있습니다."],
    "es": ["Appearance": "Apariencia", "System": "Sistema", "Light": "Claro", "Dark": "Oscuro", "This device may not be supported": "Es posible que este dispositivo no sea compatible"],
    "fr": ["Appearance": "Apparence", "System": "Système", "Light": "Clair", "Dark": "Sombre", "This device may not be supported": "Cet appareil n'est peut-être pas pris en charge"],
    "de": ["Appearance": "Darstellung", "System": "System", "Light": "Hell", "Dark": "Dunkel", "This device may not be supported": "Dieses Gerät wird möglicherweise nicht unterstützt"],
    "ru": ["Appearance": "Внешний вид", "System": "Система", "Light": "Светлая", "Dark": "Тёмная", "This device may not be supported": "Возможно, это устройство не поддерживается"],
    "pt": ["Appearance": "Aparência", "System": "Sistema", "Light": "Claro", "Dark": "Escuro", "This device may not be supported": "Talvez este dispositivo não seja compatível"],
    "it": ["Appearance": "Aspetto", "System": "Sistema", "Light": "Chiaro", "Dark": "Scuro", "This device may not be supported": "Questo dispositivo potrebbe non essere supportato"],
    "ar": ["Appearance": "المظهر", "System": "النظام", "Light": "فاتح", "Dark": "داكن", "This device may not be supported": "قد لا يكون هذا الجهاز مدعومًا"],
    "hi": ["Appearance": "रूप", "System": "सिस्टम", "Light": "लाइट", "Dark": "डार्क", "This device may not be supported": "हो सकता है कि यह डिवाइस समर्थित न हो"],
    "id": ["Appearance": "Tampilan", "System": "Sistem", "Light": "Terang", "Dark": "Gelap", "This device may not be supported": "Perangkat ini mungkin tidak didukung"],
]

let auroraNewFeatureTranslations: [String: [String: String]] = [
    "ja": [
        "Clear log": "ログを消去",
        "Signing history": "署名履歴",
        "Clear history": "履歴を消去",
        "No signing history yet": "署名履歴はまだありません",
        "Expired": "期限切れ",
        "Install": "インストール",
        "Show in Finder": "Finderで表示",
        "Switch Apple ID": "Apple IDを切り替える",
        "Sign in with another Apple ID": "別のApple IDでサインイン",
        "Current": "現在",
        "Batch: sign only or install (sequentially)": "バッチ：署名のみ／インストール（順番に処理）",
        "Signing finished": "署名が完了しました",
        "Signing failed": "署名に失敗しました",
        "Install finished": "インストールが完了しました",
        "Install failed": "インストールに失敗しました",
        "Batch finished": "バッチ処理が完了しました",
        "Multiple selection: batch mode": "複数選択：バッチモード",
        "Could not find the saved state for this Apple ID.": "このApple IDの保存済み状態が見つかりませんでした。",
        "Test: send notification": "テスト：通知を送信",
        "Could not save the Apple ID state.": "Apple IDの状態を保存できませんでした。",
        "Could not save the password to Keychain.": "パスワードをキーチェーンに保存できませんでした。",
        "Could not read signing history.": "署名履歴を読み込めませんでした。",
        "Could not save signing history.": "署名履歴を保存できませんでした。",
        "The update archive has an invalid size; installation was refused.": "更新ファイルのサイズが異常なため、インストールを拒否しました。",
    ],
    "ko": [
        "Clear log": "로그 지우기",
        "Signing history": "서명 기록",
        "Clear history": "기록 지우기",
        "No signing history yet": "아직 서명 기록이 없습니다",
        "Expired": "만료됨",
        "Install": "설치",
        "Show in Finder": "Finder에서 보기",
        "Switch Apple ID": "Apple ID 전환",
        "Sign in with another Apple ID": "다른 Apple ID로 로그인",
        "Current": "현재",
        "Batch: sign only or install (sequentially)": "일괄 처리: 서명만 또는 설치(순차적으로)",
        "Signing finished": "서명 완료",
        "Signing failed": "서명 실패",
        "Install finished": "설치 완료",
        "Install failed": "설치 실패",
        "Batch finished": "일괄 처리 완료",
        "Multiple selection: batch mode": "여러 개 선택: 일괄 모드",
        "Could not find the saved state for this Apple ID.": "이 Apple ID의 저장된 상태를 찾을 수 없습니다.",
        "Test: send notification": "테스트: 알림 보내기",
        "Could not save the Apple ID state.": "Apple ID 상태를 저장할 수 없습니다.",
        "Could not save the password to Keychain.": "비밀번호를 키체인에 저장하지 못했습니다.",
        "Could not read signing history.": "서명 기록을 읽을 수 없습니다.",
        "Could not save signing history.": "서명 기록을 저장할 수 없습니다.",
        "The update archive has an invalid size; installation was refused.": "업데이트 패키지 크기가 비정상적이어서 설치를 거부했습니다.",
    ],
    "es": [
        "Clear log": "Borrar registro",
        "Signing history": "Historial de firmas",
        "Clear history": "Borrar historial",
        "No signing history yet": "Aún no hay historial de firmas",
        "Expired": "Expirado",
        "Install": "Instalar",
        "Show in Finder": "Mostrar en Finder",
        "Switch Apple ID": "Cambiar de ID de Apple",
        "Sign in with another Apple ID": "Iniciar sesión con otro ID de Apple",
        "Current": "Actual",
        "Batch: sign only or install (sequentially)": "Lote: solo firmar o instalar (en orden)",
        "Signing finished": "Firma completada",
        "Signing failed": "Error de firma",
        "Install finished": "Instalación completada",
        "Install failed": "Error de instalación",
        "Batch finished": "Lote completado",
        "Multiple selection: batch mode": "Selección múltiple: modo por lotes",
        "Could not find the saved state for this Apple ID.": "No se encontró el estado guardado de este ID de Apple.",
        "Test: send notification": "Probar: enviar notificación",
        "Could not save the Apple ID state.": "No se pudo guardar el estado del ID de Apple.",
        "Could not save the password to Keychain.": "No se pudo guardar la contraseña en el llavero.",
        "Could not read signing history.": "No se pudo leer el historial de firmas.",
        "Could not save signing history.": "No se pudo guardar el historial de firmas.",
        "The update archive has an invalid size; installation was refused.": "El tamaño del paquete de actualización no es válido; se rechazó la instalación.",
    ],
    "fr": [
        "Clear log": "Effacer le journal",
        "Signing history": "Historique des signatures",
        "Clear history": "Effacer l’historique",
        "No signing history yet": "Aucun historique de signature pour l’instant",
        "Expired": "Expiré",
        "Install": "Installer",
        "Show in Finder": "Afficher dans le Finder",
        "Switch Apple ID": "Changer d’identifiant Apple",
        "Sign in with another Apple ID": "Se connecter avec un autre identifiant Apple",
        "Current": "Actuel",
        "Batch: sign only or install (sequentially)": "Lot : signer uniquement ou installer (séquentiellement)",
        "Signing finished": "Signature terminée",
        "Signing failed": "Échec de la signature",
        "Install finished": "Installation terminée",
        "Install failed": "Échec de l’installation",
        "Batch finished": "Lot terminé",
        "Multiple selection: batch mode": "Sélection multiple : mode lot",
        "Could not find the saved state for this Apple ID.": "Impossible de trouver l’état enregistré pour cet identifiant Apple.",
        "Test: send notification": "Tester : envoyer une notification",
        "Could not save the Apple ID state.": "Impossible d’enregistrer l’état de l’identifiant Apple.",
        "Could not save the password to Keychain.": "Le mot de passe n’a pas pu être enregistré dans le trousseau.",
        "Could not read signing history.": "Impossible de lire l’historique des signatures.",
        "Could not save signing history.": "Impossible d’enregistrer l’historique des signatures.",
        "The update archive has an invalid size; installation was refused.": "La taille du paquet de mise à jour est invalide ; installation refusée.",
    ],
    "de": [
        "Clear log": "Protokoll leeren",
        "Signing history": "Signaturverlauf",
        "Clear history": "Verlauf löschen",
        "No signing history yet": "Noch kein Signaturverlauf vorhanden",
        "Expired": "Abgelaufen",
        "Install": "Installieren",
        "Show in Finder": "Im Finder anzeigen",
        "Switch Apple ID": "Apple ID wechseln",
        "Sign in with another Apple ID": "Mit anderer Apple ID anmelden",
        "Current": "Aktuell",
        "Batch: sign only or install (sequentially)": "Stapel: nur signieren oder installieren (nacheinander)",
        "Signing finished": "Signieren abgeschlossen",
        "Signing failed": "Signieren fehlgeschlagen",
        "Install finished": "Installation abgeschlossen",
        "Install failed": "Installation fehlgeschlagen",
        "Batch finished": "Stapel abgeschlossen",
        "Multiple selection: batch mode": "Mehrfachauswahl: Stapelmodus",
        "Could not find the saved state for this Apple ID.": "Der gespeicherte Status für diese Apple ID wurde nicht gefunden.",
        "Test: send notification": "Test: Benachrichtigung senden",
        "Could not save the Apple ID state.": "Der Status der Apple ID konnte nicht gespeichert werden.",
        "Could not save the password to Keychain.": "Das Passwort konnte nicht im Schlüsselbund gespeichert werden.",
        "Could not read signing history.": "Der Signaturverlauf konnte nicht gelesen werden.",
        "Could not save signing history.": "Der Signaturverlauf konnte nicht gespeichert werden.",
        "The update archive has an invalid size; installation was refused.": "Die Größe des Update-Pakets ist ungültig; die Installation wurde abgelehnt.",
    ],
    "ru": [
        "Clear log": "Очистить журнал",
        "Signing history": "История подписей",
        "Clear history": "Очистить историю",
        "No signing history yet": "История подписей пока пуста",
        "Expired": "Истёк срок",
        "Install": "Установка",
        "Show in Finder": "Показать в Finder",
        "Switch Apple ID": "Сменить Apple ID",
        "Sign in with another Apple ID": "Войти с другим Apple ID",
        "Current": "Текущий",
        "Batch: sign only or install (sequentially)": "Пакет: только подпись или установка (по очереди)",
        "Signing finished": "Подпись завершена",
        "Signing failed": "Ошибка подписи",
        "Install finished": "Установка завершена",
        "Install failed": "Ошибка установки",
        "Batch finished": "Пакетная обработка завершена",
        "Multiple selection: batch mode": "Множественный выбор: пакетный режим",
        "Could not find the saved state for this Apple ID.": "Не удалось найти сохранённое состояние для этого Apple ID.",
        "Test: send notification": "Тест: отправить уведомление",
        "Could not save the Apple ID state.": "Не удалось сохранить состояние Apple ID.",
        "Could not save the password to Keychain.": "Не удалось сохранить пароль в связке ключей.",
        "Could not read signing history.": "Не удалось прочитать историю подписей.",
        "Could not save signing history.": "Не удалось сохранить историю подписей.",
        "The update archive has an invalid size; installation was refused.": "Размер пакета обновления недопустим; установка отклонена.",
    ],
    "pt": [
        "Clear log": "Limpar registo",
        "Signing history": "Histórico de assinaturas",
        "Clear history": "Limpar histórico",
        "No signing history yet": "Ainda não há histórico de assinaturas",
        "Expired": "Expirado",
        "Install": "Instalar",
        "Show in Finder": "Mostrar no Finder",
        "Switch Apple ID": "Mudar de ID Apple",
        "Sign in with another Apple ID": "Iniciar sessão com outro ID Apple",
        "Current": "Atual",
        "Batch: sign only or install (sequentially)": "Lote: apenas assinar ou instalar (em sequência)",
        "Signing finished": "Assinatura concluída",
        "Signing failed": "Falha na assinatura",
        "Install finished": "Instalação concluída",
        "Install failed": "Falha na instalação",
        "Batch finished": "Lote concluído",
        "Multiple selection: batch mode": "Seleção múltipla: modo de lote",
        "Could not find the saved state for this Apple ID.": "Não foi possível encontrar o estado guardado deste ID Apple.",
        "Test: send notification": "Testar: enviar notificação",
        "Could not save the Apple ID state.": "Não foi possível guardar o estado do ID Apple.",
        "Could not save the password to Keychain.": "Não foi possível guardar a palavra-passe no Keychain.",
        "Could not read signing history.": "Não foi possível ler o histórico de assinaturas.",
        "Could not save signing history.": "Não foi possível guardar o histórico de assinaturas.",
        "The update archive has an invalid size; installation was refused.": "O tamanho do pacote de atualização é inválido; instalação recusada.",
    ],
    "it": [
        "Clear log": "Cancella registro",
        "Signing history": "Cronologia delle firme",
        "Clear history": "Cancella cronologia",
        "No signing history yet": "Ancora nessuna cronologia delle firme",
        "Expired": "Scaduto",
        "Install": "Installa",
        "Show in Finder": "Mostra nel Finder",
        "Switch Apple ID": "Cambia ID Apple",
        "Sign in with another Apple ID": "Accedi con un altro ID Apple",
        "Current": "Attuale",
        "Batch: sign only or install (sequentially)": "Lotto: sola firma o installazione (in sequenza)",
        "Signing finished": "Firma completata",
        "Signing failed": "Firma non riuscita",
        "Install finished": "Installazione completata",
        "Install failed": "Installazione non riuscita",
        "Batch finished": "Lotto completato",
        "Multiple selection: batch mode": "Selezione multipla: modalità lotto",
        "Could not find the saved state for this Apple ID.": "Impossibile trovare lo stato salvato per questo ID Apple.",
        "Test: send notification": "Test: invia notifica",
        "Could not save the Apple ID state.": "Impossibile salvare lo stato dell’ID Apple.",
        "Could not save the password to Keychain.": "Impossibile salvare la password nel Portachiavi.",
        "Could not read signing history.": "Impossibile leggere la cronologia delle firme.",
        "Could not save signing history.": "Impossibile salvare la cronologia delle firme.",
        "The update archive has an invalid size; installation was refused.": "La dimensione del pacchetto di aggiornamento non è valida; installazione rifiutata.",
    ],
    "ar": [
        "Clear log": "مسح السجل",
        "Signing history": "سجل التوقيعات",
        "Clear history": "مسح السجل",
        "No signing history yet": "لا يوجد سجل توقيعات بعد",
        "Expired": "منتهي الصلاحية",
        "Install": "تثبيت",
        "Show in Finder": "إظهار في Finder",
        "Switch Apple ID": "تبديل Apple ID",
        "Sign in with another Apple ID": "تسجيل الدخول بمعرّف Apple آخر",
        "Current": "الحالي",
        "Batch: sign only or install (sequentially)": "دفعة: توقيع فقط أو تثبيت (بالتتابع)",
        "Signing finished": "اكتمل التوقيع",
        "Signing failed": "فشل التوقيع",
        "Install finished": "اكتمل التثبيت",
        "Install failed": "فشل التثبيت",
        "Batch finished": "اكتملت الدفعة",
        "Multiple selection: batch mode": "تحديد متعدد: وضع الدفعات",
        "Could not find the saved state for this Apple ID.": "تعذّر العثور على الحالة المحفوظة لمعرّف Apple هذا.",
        "Test: send notification": "اختبار: إرسال إشعار",
        "Could not save the Apple ID state.": "تعذّر حفظ حالة Apple ID.",
        "Could not save the password to Keychain.": "تعذّر حفظ كلمة المرور في سلسلة المفاتيح.",
        "Could not read signing history.": "تعذّرت قراءة سجل التوقيعات.",
        "Could not save signing history.": "تعذّر حفظ سجل التوقيعات.",
        "The update archive has an invalid size; installation was refused.": "حجم حزمة التحديث غير صالح؛ تم رفض التثبيت.",
    ],
    "hi": [
        "Clear log": "लॉग साफ़ करें",
        "Signing history": "साइनिंग इतिहास",
        "Clear history": "इतिहास साफ़ करें",
        "No signing history yet": "अभी तक कोई साइनिंग इतिहास नहीं",
        "Expired": "समाप्त",
        "Install": "इंस्टॉल करें",
        "Show in Finder": "Finder में दिखाएँ",
        "Switch Apple ID": "Apple ID बदलें",
        "Sign in with another Apple ID": "दूसरी Apple ID से साइन इन करें",
        "Current": "वर्तमान",
        "Batch: sign only or install (sequentially)": "बैच: केवल साइन या इंस्टॉल (क्रम से)",
        "Signing finished": "साइनिंग पूरी हुई",
        "Signing failed": "साइनिंग विफल",
        "Install finished": "इंस्टॉल पूरा हुआ",
        "Install failed": "इंस्टॉल विफल",
        "Batch finished": "बैच पूरा हुआ",
        "Multiple selection: batch mode": "एकाधिक चयन: बैच मोड",
        "Could not find the saved state for this Apple ID.": "इस Apple ID की सहेजी गई स्थिति नहीं मिली।",
        "Test: send notification": "परीक्षण: सूचना भेजें",
        "Could not save the Apple ID state.": "Apple ID की स्थिति सहेजी नहीं जा सकी।",
        "Could not save the password to Keychain.": "पासवर्ड Keychain में सहेजा नहीं जा सका।",
        "Could not read signing history.": "साइनिंग इतिहास पढ़ा नहीं जा सका।",
        "Could not save signing history.": "साइनिंग इतिहास सहेजा नहीं जा सका।",
        "The update archive has an invalid size; installation was refused.": "अपडेट पैकेज का आकार अमान्य है; इंस्टॉलेशन अस्वीकार कर दिया गया।",
    ],
    "id": [
        "Clear log": "Hapus log",
        "Signing history": "Riwayat penandatanganan",
        "Clear history": "Hapus riwayat",
        "No signing history yet": "Belum ada riwayat penandatanganan",
        "Expired": "Kedaluwarsa",
        "Install": "Instal",
        "Show in Finder": "Tampilkan di Finder",
        "Switch Apple ID": "Ganti Apple ID",
        "Sign in with another Apple ID": "Masuk dengan Apple ID lain",
        "Current": "Saat ini",
        "Batch: sign only or install (sequentially)": "Batch: hanya tanda tangani atau instal (berurutan)",
        "Signing finished": "Penandatanganan selesai",
        "Signing failed": "Penandatanganan gagal",
        "Install finished": "Pemasangan selesai",
        "Install failed": "Pemasangan gagal",
        "Batch finished": "Batch selesai",
        "Multiple selection: batch mode": "Pilih banyak: mode batch",
        "Could not find the saved state for this Apple ID.": "Tidak dapat menemukan status tersimpan untuk Apple ID ini.",
        "Test: send notification": "Tes: kirim notifikasi",
        "Could not save the Apple ID state.": "Tidak dapat menyimpan status Apple ID.",
        "Could not save the password to Keychain.": "Tidak dapat menyimpan kata sandi ke Keychain.",
        "Could not read signing history.": "Tidak dapat membaca riwayat penandatanganan.",
        "Could not save signing history.": "Tidak dapat menyimpan riwayat penandatanganan.",
        "The update archive has an invalid size; installation was refused.": "Ukuran paket pembaruan tidak valid; pemasangan ditolak.",
    ],
]

let auroraNewFeatureTemplateTranslations: [String: [String: String]] = [
    "ja": [
        "{{0}} days left": "残り {{0}} 日",
        "Switched Apple ID: {{0}}": "Apple IDを切り替えました：{{0}}",
        "✅ {{0}} is signed": "✅ {{0}} の署名が完了しました",
        "❌ {{0}} failed to sign": "❌ {{0}} の署名に失敗しました",
        "✅ {{0}} installed": "✅ {{0}} をインストールしました",
        "❌ {{0}} failed to install": "❌ {{0}} のインストールに失敗しました",
        "✅ {{0}} succeeded": "✅ {{0}} 件成功",
        "{{0}} succeeded, {{1}} failed": "{{0}} 件成功、{{1}} 件失敗",
        "== Batch install: {{0}} IPAs ==": "== バッチインストール：{{0}} 個のIPA ==",
        "Batch install finished: {{0}} succeeded": "バッチインストール完了：{{0}} 件成功",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "バッチインストール終了：{{0}} 件成功、{{1}} 件失敗",
        "Update download failed (HTTP {{0}}).": "更新のダウンロードに失敗しました（HTTP {{0}}）。",
        "Signature download failed (HTTP {{0}}).": "署名のダウンロードに失敗しました（HTTP {{0}}）。",
    ],
    "ko": [
        "{{0}} days left": "{{0}}일 남음",
        "Switched Apple ID: {{0}}": "Apple ID를 전환했습니다: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} 서명 완료",
        "❌ {{0}} failed to sign": "❌ {{0}} 서명 실패",
        "✅ {{0}} installed": "✅ {{0}} 설치 완료",
        "❌ {{0}} failed to install": "❌ {{0}} 설치 실패",
        "✅ {{0}} succeeded": "✅ {{0}}개 성공",
        "{{0}} succeeded, {{1}} failed": "성공 {{0}}개, 실패 {{1}}개",
        "== Batch install: {{0}} IPAs ==": "== 일괄 설치: IPA {{0}}개 ==",
        "Batch install finished: {{0}} succeeded": "일괄 설치 완료: {{0}}개 성공",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "일괄 설치 종료: 성공 {{0}}개, 실패 {{1}}개",
        "Update download failed (HTTP {{0}}).": "업데이트 다운로드 실패 (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "서명 다운로드 실패 (HTTP {{0}}).",
    ],
    "es": [
        "{{0}} days left": "Quedan {{0}} días",
        "Switched Apple ID: {{0}}": "ID de Apple cambiado: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} se ha firmado",
        "❌ {{0}} failed to sign": "❌ Error al firmar {{0}}",
        "✅ {{0}} installed": "✅ {{0}} instalado",
        "❌ {{0}} failed to install": "❌ Error al instalar {{0}}",
        "✅ {{0}} succeeded": "✅ {{0}} correctos",
        "{{0}} succeeded, {{1}} failed": "{{0}} correctos, {{1}} fallidos",
        "== Batch install: {{0}} IPAs ==": "== Instalación por lotes: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "Instalación por lotes completada: {{0}} correctos",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Instalación por lotes finalizada: {{0}} correctos, {{1}} fallidos",
        "Update download failed (HTTP {{0}}).": "Error al descargar la actualización (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Error al descargar la firma (HTTP {{0}}).",
    ],
    "fr": [
        "{{0}} days left": "{{0}} jours restants",
        "Switched Apple ID: {{0}}": "Identifiant Apple changé : {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} a été signé",
        "❌ {{0}} failed to sign": "❌ Impossible de signer {{0}}",
        "✅ {{0}} installed": "✅ {{0}} installé",
        "❌ {{0}} failed to install": "❌ Impossible d’installer {{0}}",
        "✅ {{0}} succeeded": "✅ {{0}} réussis",
        "{{0}} succeeded, {{1}} failed": "{{0}} réussis, {{1}} échoués",
        "== Batch install: {{0}} IPAs ==": "== Installation par lot : {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "Installation par lot terminée : {{0}} réussis",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Installation par lot terminée : {{0}} réussis, {{1}} échoués",
        "Update download failed (HTTP {{0}}).": "Échec du téléchargement de la mise à jour (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Échec du téléchargement de la signature (HTTP {{0}}).",
    ],
    "de": [
        "{{0}} days left": "Noch {{0}} Tage",
        "Switched Apple ID: {{0}}": "Apple ID gewechselt: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} wurde signiert",
        "❌ {{0}} failed to sign": "❌ Signieren von {{0}} fehlgeschlagen",
        "✅ {{0}} installed": "✅ {{0}} installiert",
        "❌ {{0}} failed to install": "❌ Installieren von {{0}} fehlgeschlagen",
        "✅ {{0}} succeeded": "✅ {{0}} erfolgreich",
        "{{0}} succeeded, {{1}} failed": "{{0}} erfolgreich, {{1}} fehlgeschlagen",
        "== Batch install: {{0}} IPAs ==": "== Stapelinstallation: {{0}} IPAs ==",
        "Batch install finished: {{0}} succeeded": "Stapelinstallation abgeschlossen: {{0}} erfolgreich",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Stapelinstallation beendet: {{0}} erfolgreich, {{1}} fehlgeschlagen",
        "Update download failed (HTTP {{0}}).": "Update-Download fehlgeschlagen (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Signatur-Download fehlgeschlagen (HTTP {{0}}).",
    ],
    "ru": [
        "{{0}} days left": "Осталось {{0}} дн.",
        "Switched Apple ID: {{0}}": "Apple ID изменён: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} подписан",
        "❌ {{0}} failed to sign": "❌ Не удалось подписать {{0}}",
        "✅ {{0}} installed": "✅ {{0}} установлено",
        "❌ {{0}} failed to install": "❌ Не удалось установить {{0}}",
        "✅ {{0}} succeeded": "✅ Успешно: {{0}}",
        "{{0}} succeeded, {{1}} failed": "Успешно: {{0}}, ошибок: {{1}}",
        "== Batch install: {{0}} IPAs ==": "== Пакетная установка: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "Пакетная установка завершена: успешно {{0}}",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Пакетная установка завершена: успешно {{0}}, ошибок {{1}}",
        "Update download failed (HTTP {{0}}).": "Не удалось загрузить обновление (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Не удалось загрузить подпись (HTTP {{0}}).",
    ],
    "pt": [
        "{{0}} days left": "Faltam {{0}} dias",
        "Switched Apple ID: {{0}}": "ID Apple alterado: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} foi assinado",
        "❌ {{0}} failed to sign": "❌ Falha ao assinar {{0}}",
        "✅ {{0}} installed": "✅ {{0}} instalado",
        "❌ {{0}} failed to install": "❌ Falha ao instalar {{0}}",
        "✅ {{0}} succeeded": "✅ {{0}} com sucesso",
        "{{0}} succeeded, {{1}} failed": "{{0}} com sucesso, {{1}} falharam",
        "== Batch install: {{0}} IPAs ==": "== Instalação em lote: {{0}} IPAs ==",
        "Batch install finished: {{0}} succeeded": "Instalação em lote concluída: {{0}} com sucesso",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Instalação em lote terminada: {{0}} com sucesso, {{1}} falharam",
        "Update download failed (HTTP {{0}}).": "Falha ao transferir a atualização (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Falha ao transferir a assinatura (HTTP {{0}}).",
    ],
    "it": [
        "{{0}} days left": "{{0}} giorni rimasti",
        "Switched Apple ID: {{0}}": "ID Apple cambiato: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} è stato firmato",
        "❌ {{0}} failed to sign": "❌ Impossibile firmare {{0}}",
        "✅ {{0}} installed": "✅ {{0}} installato",
        "❌ {{0}} failed to install": "❌ Impossibile installare {{0}}",
        "✅ {{0}} succeeded": "✅ {{0}} riusciti",
        "{{0}} succeeded, {{1}} failed": "{{0}} riusciti, {{1}} falliti",
        "== Batch install: {{0}} IPAs ==": "== Installazione in lotto: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "Installazione in lotto completata: {{0}} riusciti",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Installazione in lotto terminata: {{0}} riusciti, {{1}} falliti",
        "Update download failed (HTTP {{0}}).": "Download dell’aggiornamento non riuscito (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Download della firma non riuscito (HTTP {{0}}).",
    ],
    "ar": [
        "{{0}} days left": "باقي {{0}} يوم",
        "Switched Apple ID: {{0}}": "تم تبديل Apple ID: {{0}}",
        "✅ {{0}} is signed": "✅ تم توقيع {{0}}",
        "❌ {{0}} failed to sign": "❌ فشل توقيع {{0}}",
        "✅ {{0}} installed": "✅ تم تثبيت {{0}}",
        "❌ {{0}} failed to install": "❌ فشل تثبيت {{0}}",
        "✅ {{0}} succeeded": "✅ نجح {{0}}",
        "{{0}} succeeded, {{1}} failed": "نجح {{0}} وفشل {{1}}",
        "== Batch install: {{0}} IPAs ==": "== تثبيت دفعة: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "اكتمل التثبيت الدفعي: نجح {{0}}",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "انتهى التثبيت الدفعي: نجح {{0}} وفشل {{1}}",
        "Update download failed (HTTP {{0}}).": "فشل تنزيل التحديث (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "فشل تنزيل التوقيع (HTTP {{0}}).",
    ],
    "hi": [
        "{{0}} days left": "{{0}} दिन शेष",
        "Switched Apple ID: {{0}}": "Apple ID बदल गई: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} साइन हो गया",
        "❌ {{0}} failed to sign": "❌ {{0}} साइन नहीं हो सका",
        "✅ {{0}} installed": "✅ {{0}} इंस्टॉल हो गया",
        "❌ {{0}} failed to install": "❌ {{0}} इंस्टॉल नहीं हो सका",
        "✅ {{0}} succeeded": "✅ {{0}} सफल",
        "{{0}} succeeded, {{1}} failed": "{{0}} सफल, {{1}} विफल",
        "== Batch install: {{0}} IPAs ==": "== बैच इंस्टॉल: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "बैच इंस्टॉल पूरा: {{0}} सफल",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "बैच इंस्टॉल समाप्त: {{0}} सफल, {{1}} विफल",
        "Update download failed (HTTP {{0}}).": "अपडेट डाउनलोड विफल (HTTP {{0}})।",
        "Signature download failed (HTTP {{0}}).": "हस्ताक्षर डाउनलोड विफल (HTTP {{0}})।",
    ],
    "id": [
        "{{0}} days left": "Sisa {{0}} hari",
        "Switched Apple ID: {{0}}": "Apple ID diganti: {{0}}",
        "✅ {{0}} is signed": "✅ {{0}} telah ditandatangani",
        "❌ {{0}} failed to sign": "❌ Gagal menandatangani {{0}}",
        "✅ {{0}} installed": "✅ {{0}} telah dipasang",
        "❌ {{0}} failed to install": "❌ Gagal memasang {{0}}",
        "✅ {{0}} succeeded": "✅ {{0}} berhasil",
        "{{0}} succeeded, {{1}} failed": "{{0}} berhasil, {{1}} gagal",
        "== Batch install: {{0}} IPAs ==": "== Instal batch: {{0}} IPA ==",
        "Batch install finished: {{0}} succeeded": "Instal batch selesai: {{0}} berhasil",
        "Batch install finished: {{0}} succeeded, {{1}} failed": "Instal batch selesai: {{0}} berhasil, {{1}} gagal",
        "Update download failed (HTTP {{0}}).": "Gagal mengunduh pembaruan (HTTP {{0}}).",
        "Signature download failed (HTTP {{0}}).": "Gagal mengunduh tanda tangan (HTTP {{0}}).",
    ],
]

let auroraUpdateTranslations: [String: [String: String]] = [
    "ja": [
        "Updating Aurora…": "Auroraを更新中…",
        "Please wait. Aurora will restart automatically when the update is ready.": "しばらくお待ちください。アップデートの準備ができ次第、Aurora は自動的に再起動します。",
        "\nConnect a device first.\n": "\n先にデバイスを接続してください。\n",
    ],
    "ko": [
        "Updating Aurora…": "Aurora 업데이트 중…",
        "Please wait. Aurora will restart automatically when the update is ready.": "잠시만 기다려 주세요. 업데이트가 준비되면 Aurora가 자동으로 다시 시작됩니다.",
        "\nConnect a device first.\n": "\n먼저 기기를 연결하세요.\n",
    ],
    "es": [
        "Updating Aurora…": "Actualizando Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Espera un momento. Aurora se reiniciará automáticamente cuando la actualización esté lista.",
        "\nConnect a device first.\n": "\nPrimero conecta un dispositivo.\n",
    ],
    "fr": [
        "Updating Aurora…": "Mise à jour d’Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Veuillez patienter. Aurora redémarrera automatiquement dès que la mise à jour sera prête.",
        "\nConnect a device first.\n": "\nConnectez d’abord un appareil.\n",
    ],
    "de": [
        "Updating Aurora…": "Aurora wird aktualisiert…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Bitte warten. Aurora startet automatisch neu, sobald das Update bereit ist.",
        "\nConnect a device first.\n": "\nVerbinde zuerst ein Gerät.\n",
    ],
    "ru": [
        "Updating Aurora…": "Обновление Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Подождите. Aurora автоматически перезапустится, когда обновление будет готово.",
        "\nConnect a device first.\n": "\nСначала подключите устройство.\n",
    ],
    "pt": [
        "Updating Aurora…": "Atualizando o Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Aguarde. O Aurora será reiniciado automaticamente quando a atualização estiver pronta.",
        "\nConnect a device first.\n": "\nConecte um dispositivo primeiro.\n",
    ],
    "it": [
        "Updating Aurora…": "Aggiornamento di Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Attendere. Aurora si riavvierà automaticamente quando l’aggiornamento sarà pronto.",
        "\nConnect a device first.\n": "\nCollega prima un dispositivo.\n",
    ],
    "ar": [
        "Updating Aurora…": "جارٍ تحديث Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "يُرجى الانتظار. ستعيد Aurora التشغيل تلقائيًا بمجرد أن يصبح التحديث جاهزًا.",
        "\nConnect a device first.\n": "\nاربط جهازًا أولًا.\n",
    ],
    "hi": [
        "Updating Aurora…": "Aurora अपडेट हो रहा है…",
        "Please wait. Aurora will restart automatically when the update is ready.": "कृपया प्रतीक्षा करें। अपडेट तैयार होने पर Aurora अपने आप फिर से शुरू हो जाएगा।",
        "\nConnect a device first.\n": "\nपहले एक डिवाइस कनेक्ट करें।\n",
    ],
    "id": [
        "Updating Aurora…": "Memperbarui Aurora…",
        "Please wait. Aurora will restart automatically when the update is ready.": "Harap tunggu. Aurora akan dimulai ulang secara otomatis setelah pembaruan siap.",
        "\nConnect a device first.\n": "\nHubungkan perangkat terlebih dahulu.\n",
    ],
]

// Edit this list and ship a new app version to update the thank-you list.
let auroraSupporters: [String] = [
    // "Example supporter",
]

struct AuroraLanguageRow: View {
    let name: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("✓")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.clear)
                    .frame(width: 10)
                Text(name)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 4)
            .frame(width: 138, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    selected
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.14)
                        : (hovering ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06) : Color.clear)
                )
        )
        .onHover { hovering = $0 }
    }
}

struct AuroraGlassSegmentedControl: View {
    @Binding var selection: String
    let options: [(String, String)]
    let glass: Bool
    @Namespace private var selectionNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, label in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selection = value
                    }
                } label: {
                    Text(label)
                        .font(.system(size: 13, weight: selection == value ? .semibold : .regular))
                        .foregroundStyle(selection == value ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selection == value {
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.72))
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.0 : 0.10), radius: 4, x: 0, y: 1)
                                    .matchedGeometryEffect(id: "appearance-selection", in: selectionNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(label))
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            if !glass {
                Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
            }
        }
        .overlay(
            Capsule().stroke(
                Color.white.opacity(glass ? (colorScheme == .dark ? 0.20 : 0.60) : (colorScheme == .dark ? 0.08 : 0.15)),
                lineWidth: 1
            )
        )
        .auroraGlassPanel(enabled: glass, radius: 22, interactive: true)
    }
}

struct AuroraMetaChip: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.primary.opacity(0.78))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.08)))
            .overlay(Capsule().stroke(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10), lineWidth: 1))
    }
}

struct StatusCard: View {
    @ObservedObject var model: AuroraModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    private var appleIDValue: String {
        if model.loggedIn {
            switch model.loginState {
            case .checking: return model.t("正在验证登录…", "Verifying sign-in…")
            case .unreachable: return model.t("已登录（无法验证）", "Signed in (couldn't verify)")
            default: return model.t("已登录 ✓", "Signed in ✓")
            }
        }
        return model.loginState == .invalid ? model.t("登录已失效", "Sign-in expired") : model.t("未登录", "Not signed in")
    }

    private var appleIDText: Text {
        let value = appleIDValue
        if let markRange = value.range(of: "✓", options: .backwards) {
            return Text(String(value[..<markRange.lowerBound])).foregroundColor(.primary)
                + Text(String(value[markRange.lowerBound...])).foregroundColor(.green)
        }
        return Text(value).foregroundColor(.primary)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(model.deviceConnected ? (model.deviceUsable ? Color.accentColor : Color.red) : Color.secondary.opacity(0.7))
                        .animation(.easeInOut(duration: 0.22), value: model.deviceConnected)
                    Text(model.t("设备", "Device")).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                if model.devices.count > 1 {
                    Picker("", selection: Binding(get: { model.selectedDeviceUDID }, set: { model.selectDevice($0) })) {
                        ForEach(model.devices) { d in
                            Text(d.display).tag(d.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .font(.system(size: 18))
                } else {
                    Text(model.deviceText).font(.system(size: 20)).foregroundStyle(.primary).lineLimit(1)
                }
                if model.deviceConnected && !model.deviceUsable {
                    Text(model.t("此设备不支持", "This device is not supported")).font(.caption).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(LinearGradient(
                    colors: [Color.primary.opacity(0.02), Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11), Color.primary.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .frame(width: 1, height: 56)
                .padding(.top, 2)

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.loggedIn ? Color.accentColor : Color.secondary.opacity(0.7))
                            .animation(.easeInOut(duration: 0.22), value: model.loggedIn)
                        Text("Apple ID").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    }
                    appleIDText.font(.system(size: 20)).lineLimit(1)
                    if model.loggedIn && !model.email.isEmpty {
                        Text(model.email).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if model.loginState == .unreachable && !model.busy {
                    Button { model.verifyLoginStatus() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(model.t("重试验证登录", "Retry verification"))
                    .accessibilityLabel(model.t("重试验证登录", "Retry verification"))
                }
                Button { model.showAccountSwitcher = true } label: {
                    Image(systemName: "person.2")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(model.t("切换 Apple ID", "Switch Apple ID"))
                .accessibilityLabel(model.t("切换 Apple ID", "Switch Apple ID"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background {
            if !glassActive {
                RoundedRectangle(cornerRadius: 16)
                    .fill(auroraPanel(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color.white.opacity(0.035), Color.clear]
                                    : [Color.white.opacity(0.65), Color(red: 0.95, green: 0.97, blue: 1.0).opacity(0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                    )
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.15 : 0.85),
                            Color.white.opacity(colorScheme == .dark ? 0.03 : 0.25)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.07), radius: 14, x: 0, y: 5)
        .auroraGlassPanel(enabled: glassActive, radius: 16)
    }
}

struct ContentView: View {
    @StateObject var model = AuroraModel()
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("glassUI") private var glassUI = false
    @State private var showSettings = false
    @AppStorage("onboardingDone") private var onboardingDone = false
    @AppStorage("langChosen") private var langChosen = false
    @State private var showOnboarding = false
    @State private var showLangPicker = false
    @State private var showPatch = false
    @State private var isDropTargeted = false
    @State private var isHoveringDropZone = false
    @State private var glassTransitionSnapshot: NSImage?
    @State private var glassTransitionOpacity: Double = 0
    @State private var glassTransitionID = UUID()

    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    private var isDropHighlighted: Bool { isDropTargeted || (isIPAEmpty && isHoveringDropZone) }

    private var hasIPA: Bool { model.ipaURL != nil || !model.batchURLs.isEmpty }
    private var canInstall: Bool { !model.busy && hasIPA && model.deviceUsable }
    private var canSignOnly: Bool { !model.busy && hasIPA }
    private var canInstallOnly: Bool { !model.busy && hasIPA && model.deviceUsable }
    private var isIPAEmpty: Bool { model.ipaURL == nil && model.batchURLs.isEmpty }
    private var isMainInteractionBlocked: Bool {
        showSettings || model.updateAvailable || model.updateDownloading || model.deviceUnsupported
    }

    private var headerIcon: NSImage {
        if let u = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: u) { return img }
        return NSApp.applicationIconImage
    }

    private func applyAppearance() {
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    @ViewBuilder private var actionButtons: some View {
        Button { model.openLogin() } label: {
            Label(model.t("登录 Apple ID", "Sign in with Apple ID"), systemImage: "person.crop.circle")
        }
        .auroraButtonStyle(glass: glassActive, prominent: false)
        .controlSize(.large)
        Button { if canInstall { model.sideload() } } label: {
            Label(model.t("开始签名安装", "Sign & Install"), systemImage: "play.fill")
        }
        .auroraButtonStyle(glass: glassActive, prominent: true)
        .controlSize(.large)
        .allowsHitTesting(canInstall)
        .opacity(canInstall ? 1.0 : 0.55)
        .animation(.easeInOut(duration: 0.18), value: canInstall)
        Button { model.signOnly() } label: {
            Label(model.t("仅签名", "Sign only"), systemImage: "square.and.pencil")
        }
        .auroraButtonStyle(glass: glassActive, prominent: false)
        .controlSize(.large)
        .disabled(!canSignOnly)
        Button { model.installOnly() } label: {
            Label(model.t("仅安装", "Install only"), systemImage: "arrow.down.circle")
        }
        .auroraButtonStyle(glass: glassActive, prominent: false)
        .controlSize(.large)
        .disabled(!canInstallOnly)
        if !model.busy && !model.failedBatchURLs.isEmpty {
            Button { model.retryFailedBatch() } label: {
                Label(model.t("重试失败项", "Retry failed items"), systemImage: "arrow.clockwise.circle")
            }
            .auroraButtonStyle(glass: glassActive, prominent: false)
            .controlSize(.large)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
        if model.signingCancelled {
            Text(model.t("已取消", "Cancelled"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        } else if model.success {
            Text(model.t("✅ 完成", "✅ Done"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.green.opacity(0.12)))
                .overlay(Capsule().stroke(Color.green.opacity(0.18), lineWidth: 1))
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    var body: some View {
        Group {
            if model.systemSupported {
                mainBody
            } else {
                UnsupportedSystemView(model: model)
            }
        }
        .overlay {
            if let snapshot = glassTransitionSnapshot {
                Image(nsImage: snapshot)
                    .resizable()
                    .interpolation(.high)
                    .opacity(glassTransitionOpacity)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AuroraGlassToggleSnapshot"))) { note in
            guard let snapshot = note.object as? NSImage else { return }
            let token = UUID()
            glassTransitionID = token
            glassTransitionSnapshot = snapshot
            glassTransitionOpacity = 1
            DispatchQueue.main.async {
                guard glassTransitionID == token else { return }
                withAnimation(.easeInOut(duration: 0.24)) {
                    glassTransitionOpacity = 0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
                if glassTransitionID == token {
                    glassTransitionSnapshot = nil
                }
            }
        }
        .onAppear { applyAppearance() }
        .onChange(of: appearance) { _ in applyAppearance() }
        .auroraDefaultGlassButtonStyle(enabled: glassActive)
    }

    var mainBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: headerIcon)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 4)
                    .offset(y: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aurora").font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(LinearGradient(colors: colorScheme == .dark ? [Color(red: 0.55, green: 0.75, blue: 1.0), Color(red: 0.78, green: 0.6, blue: 1.0)] : [Color(red: 0.20, green: 0.45, blue: 1.0), Color(red: 0.55, green: 0.35, blue: 0.95)], startPoint: .leading, endPoint: .trailing))
                    Text(model.t("免费 Apple ID 开发签名（需开启开发者模式）· 给 iPhone / iPad 应用签名", "Free Apple ID development signing (Developer Mode required) · iPhone / iPad apps")).foregroundStyle(.secondary)
                    Text(model.t("支持 iOS / iPadOS 15+ 的 iPhone、iPad · 仅限 Apple Silicon 的 Mac（macOS 14+）", "Supports iPhone & iPad on iOS / iPadOS 15+ · Apple Silicon Mac (macOS 14+) only")).font(.system(size: 12)).foregroundStyle(.tertiary)
                }
                Spacer()
                if model.busy || model.loginState == .checking { ProgressView().scaleEffect(0.7) }
                if model.signingActive {
                    Button { model.cancelSigning() } label: {
                        Label(model.t("取消签名", "Cancel signing"), systemImage: "xmark.circle")
                    }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .controlSize(.small)
                }
                Button { model.showHistory = true } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                .font(.system(size: 16))
                .help(model.t("签名历史", "Signing history"))
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape")
                }
                .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                .font(.system(size: 18))
            }

            StatusCard(model: model)

            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(
                        isDropHighlighted
                            ? Color.accentColor.opacity(isDropTargeted ? 0.15 : 0.055)
                            : (glassActive ? Color.clear : (colorScheme == .dark ? Color.white.opacity(0.07) : Color(red: 0.95, green: 0.97, blue: 1.0)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(
                                Color.accentColor.opacity(isDropTargeted ? 1.0 : (isDropHighlighted ? 0.72 : (isIPAEmpty ? 0.45 : 0.7))),
                                style: StrokeStyle(
                                    lineWidth: isDropTargeted ? 3 : (isIPAEmpty ? 1.5 : 2),
                                    dash: (isIPAEmpty && !isDropTargeted) ? [8, 6] : []
                                )
                            )
                    )
                    .shadow(color: Color.accentColor.opacity(isDropTargeted ? 0.20 : 0.0), radius: 22, x: 0, y: 8)
                    .auroraGlassPanel(enabled: glassActive, radius: 16)
                VStack(spacing: 8) {
                    if !model.batchURLs.isEmpty {
                        HStack(spacing: 14) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.tf("已选择 {{0}} 个 IPA", "Selected {{0}} IPAs", String(model.batchURLs.count)))
                                    .font(.system(size: 22, weight: .semibold))
                                Text(model.t("批量：仅签名或安装（按顺序）", "Batch: sign only or install (sequentially)"))
                                    .font(.caption).foregroundStyle(.secondary)
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 3) {
                                        ForEach(model.batchURLs, id: \.self) { u in
                                            HStack(spacing: 6) {
                                                Text(u.lastPathComponent)
                                                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                                Button { model.removeBatchURL(u) } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                }
                                                .buttonStyle(.plain)
                                                .foregroundStyle(.secondary)
                                                .help(model.t("从列表移除", "Remove from list"))
                                                .disabled(model.busy)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxWidth: 280, maxHeight: 62)
                            }
                            Spacer()
                            Button(model.t("更换…", "Change…")) { model.chooseIPA() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            Button(model.t("添加…", "Add…")) { model.chooseMoreIPAs() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            Button(model.t("取消", "Cancel")) { model.clearIPA() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else if let u = model.ipaURL {
                        HStack(spacing: 14) {
                            Group {
                                if let iconData = model.ipaInfo?.iconData, let icon = NSImage(data: iconData) {
                                    Image(nsImage: icon).resizable()
                                } else {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable()
                                }
                            }
                            .frame(width: 50, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.10), radius: 6, x: 0, y: 3)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(model.ipaInfo?.name ?? u.lastPathComponent)
                                    .font(.system(size: 21, weight: .semibold))
                                    .lineLimit(1)
                                    .help(u.path)
                                Text(u.lastPathComponent)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if let info = model.ipaInfo {
                                    HStack(spacing: 6) {
                                        AuroraMetaChip(text: "v" + info.version)
                                        AuroraMetaChip(text: "iOS " + info.minOS + "+")
                                        AuroraMetaChip(text: info.sizeText)
                                    }
                                    Text("Bundle ID: " + info.bundleID)
                                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    if info.hasExtensions {
                                        Label(model.t("含 App 扩展 · 改包可能出现问题", "Contains app extensions · patching may fail"), systemImage: "exclamationmark.triangle.fill")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.orange)
                                            .lineLimit(1)
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Capsule().fill(Color.orange.opacity(0.10)))
                                    }
                                } else {
                                    Text(u.path)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer()
                            Button(model.t("改包…", "Patch…")) { showPatch = true }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            Button(model.t("更换…", "Change…")) { model.chooseIPA() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            Button(model.t("添加…", "Add…")) { model.chooseMoreIPAs() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            Button(model.t("取消", "Cancel")) { model.clearIPA() }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "tray.and.arrow.down")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.bottom, 2)
                                .symbolEffect(.bounce, options: .nonRepeating, value: isDropTargeted)
                            Text(model.t("把 .ipa 拖到这里", "Drop your .ipa here"))
                                .font(.system(size: 26, weight: .semibold))
                            Text(model.t("或者点击选择文件", "or click to choose a file"))
                                .foregroundStyle(.secondary)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    }
                }
                .padding(20)
            }
            .frame(height: isIPAEmpty ? 196 : 195)
            .scaleEffect(isDropTargeted ? 1.015 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isDropTargeted)
            .animation(.easeInOut(duration: 0.18), value: isHoveringDropZone)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: model.ipaURL)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: model.batchURLs)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isIPAEmpty)
            .animation(.easeInOut(duration: 0.22), value: model.ipaInfo)
            .onHover { hovering in
                isHoveringDropZone = hovering && isIPAEmpty
            }
            .onTapGesture { if model.ipaURL == nil && model.batchURLs.isEmpty { model.chooseIPA() } }
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
                guard !isMainInteractionBlocked, !providers.isEmpty else { return false }
                let group = DispatchGroup()
                let lock = NSLock()
                var urls: [URL] = []
                for provider in providers {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        var url: URL?
                        if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                        else if let u = item as? URL { url = u }
                        if let u = url, u.pathExtension.lowercased() == "ipa" {
                            lock.lock(); urls.append(u); lock.unlock()
                        }
                        group.leave()
                    }
                }
                group.notify(queue: .main) {
                    if !urls.isEmpty { model.appendIPAs(urls) }
                }
                return true
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actionButtons }
                VStack(alignment: .leading, spacing: 8) { actionButtons }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: model.busy)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: model.success)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: model.signingCancelled)

            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(model.t("日志", "Log")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.t("清空日志", "Clear log")) { model.clearLog() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .controlSize(.small)
                Button(model.t("复制日志", "Copy log")) { model.copyLog() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .controlSize(.small)
                Button(model.t("导出日志…", "Export log…")) { model.exportLog() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .controlSize(.small)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(model.log)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color(red: 0.85, green: 0.87, blue: 0.9))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .id("bottom")
                }
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(LinearGradient(colors: colorScheme == .dark
                                             ? [Color(red: 0.063, green: 0.082, blue: 0.133), Color(red: 0.043, green: 0.063, blue: 0.125)]
                                             : [Color(red: 0.090, green: 0.112, blue: 0.169), Color(red: 0.063, green: 0.082, blue: 0.133)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.10), lineWidth: 1))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.08), radius: 10, x: 0, y: 4)
                .onChange(of: model.log) { _ in
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            Text(model.t("免费 Apple ID 签名 · 7 天有效 · 到期重签，数据不丢", "Free Apple ID signing · valid 7 days · re-sign when expired, data stays"))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(minWidth: 820, minHeight: 640)
        .background(auroraMainBackground(colorScheme))
        .allowsHitTesting(!isMainInteractionBlocked)
        .overlay {
            if model.showLogin {
                AuroraModalCard { LoginView(model: model) }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: model.showLogin)
        .overlay {
            if model.showAccountSwitcher {
                AuroraModalCard { AccountSwitcherView(model: model) }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: model.showAccountSwitcher)
        .overlay {
            if model.showHistory {
                AuroraModalCard { HistoryView(model: model) }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: model.showHistory)
        .overlay {
            if showPatch {
                AuroraModalCard { IPAPatchView(model: model, onClose: { showPatch = false }) }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showPatch)
        .onChange(of: model.showLogin) { newValue in
            if !newValue { model.loginSheetDismissed() }
        }
        .overlay {
            if model.updateAvailable {
                UpdatePromptView(model: model)
            }
        }
        .overlay {
            if showSettings {
                SettingsView(model: model, onClose: { showSettings = false })
                    .transition(.opacity)
            }
        }
        .overlay {
            if model.deviceUnsupported {
                DeviceUnsupportedPrompt(model: model)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showSettings)
        .overlay {
            if showOnboarding {
                AuroraModalCard {
                    OnboardingView(model: model) {
                        onboardingDone = true
                        showOnboarding = false
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showOnboarding)
        .onAppear {
            for arg in CommandLine.arguments.dropFirst() where arg.lowercased().hasSuffix(".ipa") && FileManager.default.fileExists(atPath: arg) {
                model.setIPA(URL(fileURLWithPath: arg))
                break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                model.recordHealthyLaunch()
            }
            model.checkUpdateOnLaunch()
            if !langChosen {
                showLangPicker = true
            } else if !onboardingDone {
                showOnboarding = true
            }
        }
        .overlay {
            if showLangPicker {
                AuroraModalCard {
                    LanguageChoiceView(model: model) { code in
                        model.setLang(code)
                        langChosen = true
                        showLangPicker = false
                        DispatchQueue.main.async {
                            if !onboardingDone { showOnboarding = true }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showLangPicker)
        .overlay {
            if model.updateDownloading {
                UpdateProgressView(model: model)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AuroraShowOnboarding"))) { _ in
            onboardingDone = false
            showOnboarding = true
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("AuroraShowLangPicker"))) { _ in
            langChosen = false
            showLangPicker = true
        }
        .alert(model.t("更新失败", "Update failed"), isPresented: $model.showUpdateError) {
            Button(model.t("好", "OK"), role: .cancel) { }
        } message: {
            Text(model.updateError)
        }
    }
}

struct DeviceUnsupportedPrompt: View {
    @ObservedObject var model: AuroraModel
    @AppStorage("glassUI") private var glassUI = false
    @Environment(\.colorScheme) private var colorScheme
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).ignoresSafeArea()
            VStack(spacing: 14) {
                if model.deviceMajorVersion < 9 {
                    Text(model.t("此设备不支持", "This device is not supported"))
                        .font(.system(size: 20, weight: .semibold))
                    Text(model.tf("检测到 iOS {{0}}，需要 iOS 9 或更高版本。", "Detected iOS {{0}}. iOS 9 or later is required.", model.deviceOSVersion))
                        .font(.system(size: 14))
                        .multilineTextAlignment(.center)
                } else {
                    Text(model.t("此设备可能不支持", "This device may not be supported"))
                        .font(.system(size: 20, weight: .semibold))
                    Text(model.tf("检测到 iOS {{0}}，需要 iOS / iPadOS 15 或更高版本。", "Detected iOS {{0}}. iOS / iPadOS 15 or later is required.", model.deviceOSVersion))
                        .font(.system(size: 14))
                        .multilineTextAlignment(.center)
                }
                Button(model.t("知道了", "OK")) { model.deviceUnsupported = false }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
            }
            .padding(24)
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 16).fill(glassActive ? Color.clear : auroraPanel(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(colorScheme == .dark ? 0.06 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 10)
            .auroraGlassPanel(enabled: glassActive, radius: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct IPAPatchView: View {
    @ObservedObject var model: AuroraModel
    var onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("glassUI") private var glassUI = false
    @State private var displayName = ""
    @State private var bundleID = ""
    @State private var iconURL: URL?
    @State private var working = false
    @State private var errorText = ""

    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("改包", "Patch IPA")).font(.title2)
            if let info = model.ipaInfo {
                Text(info.name + " · v" + info.version + " · " + info.bundleID)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(model.t("显示名（留空不改）", "Display name (leave blank to keep)")).font(.caption).foregroundStyle(.secondary)
            TextField(model.ipaInfo?.name ?? "", text: $displayName)
                .textFieldStyle(.roundedBorder)
            Text(model.t("Bundle ID（留空不改）", "Bundle ID (leave blank to keep)")).font(.caption).foregroundStyle(.secondary)
            TextField(model.ipaInfo?.bundleID ?? "", text: $bundleID)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text(iconURL?.lastPathComponent ?? model.t("图标：未选", "Icon: none"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Button(model.t("选择图标…", "Choose icon…")) { chooseIcon() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .controlSize(.small)
                if iconURL != nil {
                    Button(model.t("清除", "Clear")) { iconURL = nil }
                        .auroraButtonStyle(glass: glassActive, prominent: false)
                        .controlSize(.small)
                }
            }
            Text(model.t("⚠️ 部分 App 改包后可能会出错。", "⚠️ Some apps may break after patching."))
                .font(.system(size: 11)).foregroundStyle(.orange)
            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 11)).foregroundStyle(.red)
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button(model.t("取消", "Cancel")) { onClose() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .disabled(working)
                Button(model.t("应用改包", "Apply patch")) { apply() }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
                    .disabled(working)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            displayName = model.ipaInfo?.name ?? ""
            bundleID = model.ipaInfo?.bundleID ?? ""
        }
    }

    private func chooseIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { iconURL = panel.url }
    }

    private func apply() {
        working = true
        errorText = ""
        model.applyIPAPatch(displayName: displayName, bundleID: bundleID, iconURL: iconURL) { result in
            DispatchQueue.main.async {
                working = false
                switch result {
                case .success(let url):
                    model.setIPA(url)
                    onClose()
                case .failure(let err):
                    errorText = err.localizedDescription
                }
            }
        }
    }
}

struct LoginView: View {
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("登录 Apple ID", "Sign in with Apple ID")).font(.title2)
            TextField(model.t("Apple ID（邮箱或手机号）", "Apple ID (email or phone)"), text: $model.email)
                .textFieldStyle(.roundedBorder)
            SecureField(model.t("密码", "Password"), text: $model.password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if !model.busy { model.login() } }
            Toggle(model.t("记住密码（加密）", "Remember password (encrypted)"), isOn: $model.rememberPassword)
                .toggleStyle(.checkbox)
            Text(model.t("密码会加密保存在 macOS 钥匙串中。", "Your password is stored encrypted in the macOS Keychain."))
                .font(.caption).foregroundStyle(.secondary)
            Text(model.t("密码只发送给 Apple，不会上传到别处。", "Your password is sent only to Apple."))
                .font(.caption).foregroundStyle(.secondary)
            Button(action: { showAdvanced.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                    Text(model.t("高级设置", "Advanced"))
                }
                .contentShape(Rectangle())
            }
            .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
            .font(.system(size: 13))
            if showAdvanced {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.t("Anisette 服务器（一般不用改，保持默认即可）", "Anisette server (usually no need to change)"))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("mac-ani.jkcoxson.com", text: $model.server)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.top, 4)
            }
            if model.waiting2FA {
                Divider()
                Text(model.t("验证码已发到你的设备，输入 6 位码：", "Enter the 6-digit code sent to your devices:")).foregroundStyle(.orange)
                TextField(model.t("6 位验证码", "6-digit code"), text: $model.code)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.submitCode() }
                Button(model.t("提交验证码", "Submit code")) { model.submitCode() }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
            }
            HStack {
                Spacer()
                Button(model.t("关闭", "Close")) { model.showLogin = false }
                Button(model.t("登录", "Sign in")) { model.login() }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
                    .disabled(model.busy)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            if model.loginForNewAccount { model.password = "" } else { model.loadSavedPasswordIfNeeded() }
        }
        .onChange(of: model.email) { newValue in
            let active = model.activeAccountEmail
            if !active.isEmpty && newValue.caseInsensitiveCompare(active) != .orderedSame {
                model.password = ""
            }
        }
    }
}

struct AccountSwitcherView: View {
    @ObservedObject var model: AuroraModel
    @AppStorage("glassUI") private var glassUI = false
    @Environment(\.colorScheme) private var colorScheme
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.t("切换 Apple ID", "Switch Apple ID")).font(.title2)
            if model.savedAccounts.isEmpty {
                Text(model.t("未登录", "Not signed in")).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.savedAccounts, id: \.self) { account in
                            let isCurrent = account.caseInsensitiveCompare(model.activeAccountEmail) == .orderedSame
                            Button { model.switchAccount(account) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isCurrent ? Color.green : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                        if isCurrent {
                                            Text(model.t("当前", "Current")).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(RoundedRectangle(cornerRadius: 16))
                                .background(RoundedRectangle(cornerRadius: 16).fill(glassActive ? Color.clear : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))))
                            }
                            .buttonStyle(.plain)
                            .auroraGlassPanel(enabled: glassActive, radius: 16, interactive: true)
                            .disabled(model.busy)
                        }
                    }
                    .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
                }
                .frame(maxHeight: 180)
            }
            HStack {
                Button(model.t("登录其他 Apple ID", "Sign in with another Apple ID")) { model.beginAddAccount() }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
                Spacer()
                Button(model.t("关闭", "Close")) { model.showAccountSwitcher = false }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

struct HistoryView: View {
    @ObservedObject var model: AuroraModel
    @AppStorage("glassUI") private var glassUI = false
    @Environment(\.colorScheme) private var colorScheme
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    private func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = Locale.current
        return f.string(from: d)
    }

    private func expiryText(_ item: AuroraHistoryItem) -> String? {
        // Install-only records do not carry a 7-day signing expiry; the
        // original IPA's provisioning profile decides how long it lasts.
        guard item.kind != "install" else { return nil }
        let days = Int(ceil(item.expiry.timeIntervalSinceNow / 86400))
        if days > 0 { return model.tf("剩余 {{0}} 天", "{{0}} days left", String(days)) }
        return model.t("已过期", "Expired")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.t("签名历史", "Signing history")).font(.title2)
                Spacer()
                Button(model.t("清空历史", "Clear history")) { model.clearHistory() }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
                    .disabled(model.history.isEmpty)
            }
            if model.history.isEmpty {
                Spacer()
                Text(model.t("暂无签名记录", "No signing history yet"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.history) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(item.kind == "sign" ? model.t("仅签名", "Sign only") : model.t("安装", "Install"))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                                    Spacer()
                                    Text(dateText(item.date)).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 8) {
                                    Text(item.email).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if let expiry = expiryText(item) {
                                        Text(expiry).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                    }
                                    if let out = item.outputPath, FileManager.default.fileExists(atPath: out) {
                                        Button(model.t("在 Finder 中显示", "Show in Finder")) {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: out)])
                                        }
                                        .auroraButtonStyle(glass: glassActive, prominent: false)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(glassActive ? Color.clear : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))))
                            .auroraGlassPanel(enabled: glassActive, radius: 10)
                        }
                    }
                    .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
                }
            }
            HStack {
                Spacer()
                Button(model.t("关闭", "Close")) { model.showHistory = false }
                    .auroraButtonStyle(glass: glassActive, prominent: false)
            }
        }
        .padding(24)
        .frame(width: 520, height: 420)
    }
}

@main
struct AuroraApp: App {
    var body: some Scene {
        WindowGroup("Aurora") {
            ContentView()
        }
    }
}


private struct LanguageButtonFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let candidate = nextValue()
        if candidate.width > 0 && candidate.height > 0 {
            value = candidate
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AuroraModel
    var onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDeveloper = false
    @State private var backdropClicks = 0
    @State private var showDevPassword = false
    @State private var showLanguageMenu = false
    @State private var languageButtonFrame: CGRect = .zero
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("glassUI") private var glassUI = false
    @State private var devPassword = ""
    @State private var devPasswordError = ""
    @State private var showThanks = false
    @State private var checkingUpdate = false
    @State private var updateStatusText = ""
    @AppStorage("devUnlocked") private var devUnlocked = false

    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    private func backdropTapped() {
        guard !devUnlocked else { return }
        backdropClicks += 1
        if backdropClicks >= 10 {
            backdropClicks = 0
            devPassword = ""
            devPasswordError = ""
            showDevPassword = true
        }
    }

    private static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private func friendlyUpdateError(_ error: Error?, response: URLResponse?) -> String {
        if let err = error as NSError? {
            if err.domain == NSURLErrorDomain {
                switch err.code {
                case NSURLErrorTimedOut:
                    return model.t("检查更新超时，请检查网络后再试。", "Update check timed out. Check your network and try again.")
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                     NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCannotConnectToHost:
                    return model.t("无法连接到 GitHub，请检查网络后再试。", "Could not connect to GitHub. Check your network and try again.")
                default: break
                }
            }
            return model.t("检查更新失败，请稍后再试。", "Couldn't check for updates. Please try again later.")
        }
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 403 || http.statusCode == 429 {
                if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                    return model.t("GitHub 请求太频繁，请稍后再试。", "GitHub is rate-limiting requests. Please try again later.")
                }
                return model.t("GitHub 拒绝了请求，请稍后再试。", "GitHub rejected the request. Please try again later.")
            }
            if http.statusCode >= 500 {
                return model.t("GitHub 服务器暂时不可用，请稍后再试。", "GitHub's server is temporarily unavailable. Please try again later.")
            }
            if http.statusCode != 200 {
                return model.tf("检查更新失败（HTTP {{0}}），请稍后再试。", "Couldn't check for updates (HTTP {{0}}). Please try again later.", String(http.statusCode))
            }
        }
        return model.t("检查更新失败，请稍后再试。", "Couldn't check for updates. Please try again later.")
    }

    private func checkForUpdates() {
        guard let url = URL(string: "https://api.github.com/repos/Mac-dao/Aurora/releases/latest") else { return }
        updateStatusText = ""
        checkingUpdate = true
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Aurora-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { data, resp, err in
            var inlineStatus = ""
            var newUpdate: AuroraModel.UpdateInfo? = nil
            let cur = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            if let err = err {
                inlineStatus = self.friendlyUpdateError(err, response: resp)
            } else if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                inlineStatus = self.model.tf("当前已是最新版本（v{{0}}）。", "You already have the latest version (v{{0}}).", cur)
            } else if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                inlineStatus = self.friendlyUpdateError(nil, response: resp)
            } else if let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let info = AuroraModel.parseUpdateInfo(json) {
                if Self.isVersion(info.version, newerThan: cur) {
                    newUpdate = info
                } else {
                    inlineStatus = self.model.tf("当前已是最新版本（v{{0}}）。", "You already have the latest version (v{{0}}).", cur)
                }
            } else {
                inlineStatus = self.friendlyUpdateError(nil, response: resp)
            }
            DispatchQueue.main.async {
                self.checkingUpdate = false
                if let info = newUpdate {
                    self.updateStatusText = ""
                    self.model.presentUpdate(info)
                    self.onClose()
                } else {
                    self.updateStatusText = inlineStatus
                }
            }
        }.resume()
    }

    private func unlockDev() {
        if devPassword == "auroradeveloppermode" {
            devUnlocked = true
            showDevPassword = false
            devPassword = ""
            showDeveloper = true
        } else {
            devPasswordError = model.t("密码不对。", "Wrong password.")
        }
    }

    private var languageOptions: [(String, String)] {
        [
            ("system", model.tsys("跟随系统", "Follow System")),
            ("zh", "简体中文"),
            ("zh-Hant", "繁體中文"),
            ("zh-HK", "繁體中文（香港）"),
            ("en", "English"),
            ("ja", "日本語"),
            ("ko", "한국어"),
            ("es", "Español"),
            ("fr", "Français"),
            ("de", "Deutsch"),
            ("ru", "Русский"),
            ("pt", "Português"),
            ("it", "Italiano"),
            ("ar", "العربية"),
            ("hi", "हिन्दी"),
            ("id", "Bahasa Indonesia")
        ]
    }

    private var currentLanguageName: String {
        languageOptions.first(where: { $0.0 == model.lang })?.1 ?? model.lang
    }

    private var languageMenu: some View {
        Button {
            showLanguageMenu.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(currentLanguageName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: 150, height: 32, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: LanguageButtonFrameKey.self,
                        value: geo.frame(in: .named("AuroraSettings"))
                    )
                }
            )
            .background {
                if !glassActive {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(glassActive ? (colorScheme == .dark ? 0.18 : 0.45) : 0), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .auroraGlassPanel(enabled: glassActive, radius: 10, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(currentLanguageName))
    }

    private var languagePopoverList: some View {
        VStack(spacing: 1) {
            ForEach(languageOptions, id: \.0) { code, name in
                AuroraLanguageRow(name: name, selected: model.lang == code) {
                    model.setLang(code)
                    showLanguageMenu = false
                }
            }
        }
        .padding(6)
        .frame(width: 150)
    }

    private var languageDropdown: some View {
        languagePopoverList
            .background {
                if !glassActive {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(auroraPanel(colorScheme))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(glassActive ? 0.18 : 0.08), Color.white.opacity(0.02)]
                                : (glassActive ? [Color.white.opacity(0.55), Color.white.opacity(0.20)] : [Color.black.opacity(0.06), Color.black.opacity(0.02)]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.16), radius: 18, x: 0, y: 8)
            .auroraGlassPanel(enabled: glassActive, radius: 16, interactive: true)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.30)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { if showDeveloper { showDeveloper = false } else { onClose() } }
            ZStack(alignment: .topLeading) {
                DeveloperView(model: model, onBack: { showDeveloper = false }, onClose: onClose, onLock: { devUnlocked = false; showDeveloper = false })
                    .frame(width: 360, height: 520)
                    .offset(x: showDeveloper ? 0 : 360)
                    .allowsHitTesting(showDeveloper)
                    .accessibilityHidden(!showDeveloper)
                VStack(alignment: .leading, spacing: 7) {
                        Text(model.t("设置", "Settings")).font(.title2)
                        Text(model.t("外观", "Appearance")).font(.system(size: 13)).foregroundStyle(.secondary)
                        AuroraGlassSegmentedControl(
                            selection: $appearance,
                            options: [
                                ("system", model.t("跟随系统", "System")),
                                ("light", model.t("浅色", "Light")),
                                ("dark", model.t("深色", "Dark"))
                            ],
                            glass: glassActive
                        )
                        Text(model.t("语言", "Language")).font(.system(size: 13)).foregroundStyle(.secondary)
                        languageMenu
                        if auroraGlassAvailable() {
                            Toggle(model.t("液态玻璃界面", "Liquid Glass interface"), isOn: Binding(
                                get: { glassUI },
                                set: { newValue in
                                    guard newValue != glassUI else { return }
                                    if let snapshot = auroraCaptureWindowSnapshot() {
                                        glassUI = newValue
                                        NotificationCenter.default.post(
                                            name: Notification.Name("AuroraGlassToggleSnapshot"),
                                            object: snapshot
                                        )
                                    } else {
                                        glassUI = newValue
                                    }
                                }
                            ))
                            .toggleStyle(.switch)
                        }
                        Text(model.t("仅签名保存位置", "Sign-only save location")).font(.system(size: 13)).foregroundStyle(.secondary)
                        HStack {
                            Text(model.outputDir).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(model.t("更改…", "Change…")) { model.chooseOutputDir() }
                        }
                        HStack(spacing: 8) {
                            Button(model.t("检查更新", "Check for updates")) { checkForUpdates() }
                                .disabled(checkingUpdate || model.updateDownloading)
                            if checkingUpdate {
                                ProgressView().controlSize(.small)
                            } else if !updateStatusText.isEmpty {
                                Text(updateStatusText).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        if devUnlocked {
                            Button(action: { showDeveloper = true }) {
                                HStack {
                                    Text(model.t("开发", "Developer"))
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                            .frame(height: 24)
                        }
                        Divider()
                        Text(model.t("如有反馈请联系：", "Feedback? Contact:"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            if model.resolvedLang == "en" {
                                Text("X:").foregroundStyle(.secondary)
                                Link("Macdao0", destination: URL(string: "https://x.com/Macdao0")!)
                            } else {
                                Text("微信：").foregroundStyle(.secondary)
                                Text("lzn1zh")
                            }
                        }
                        .font(.system(size: 12))
                        Text(model.t("我是个学生，请勿骚扰；友善的建议欢迎 🙏", "I'm a student — please don't harass me. Friendly feedback is welcome 🙏"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            if let ghUrl = Bundle.main.url(forResource: "github-mark", withExtension: "png"),
                               let ghImg = NSImage(contentsOf: ghUrl) {
                                Link(destination: URL(string: "https://github.com/Mac-dao")!) {
                                    HStack(spacing: 6) {
                                        Image(nsImage: ghImg).resizable().frame(width: 14, height: 14)
                                        Text(model.t("打开作者 GitHub 主页", "Open the author's GitHub profile"))
                                    }
                                }
                                .auroraButtonStyle(glass: glassActive, prominent: false)
                                .controlSize(.small)
                            } else {
                                Link(model.t("打开作者 GitHub 主页", "Open the author's GitHub profile"),
                                     destination: URL(string: "https://github.com/Mac-dao")!)
                            }
                            Link(destination: URL(string: "https://ifdian.net/a/macdao/plan")!) {
                                Text(model.t("❤️ 支持作者", "❤️ Support the author"))
                            }
                            .auroraButtonStyle(glass: glassActive, prominent: true)
                            .controlSize(.small)
                        }
                        Button(model.t("感谢名单", "Thank-you list")) { showThanks = true }
                            .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                            .font(.system(size: 11))
                            .foregroundStyle(.blue)
                            .frame(height: 24)
                        HStack {
                            Text(model.tf("当前版本：v{{0}}", "Version: v{{0}}", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                                .onTapGesture { backdropTapped() }
                            Spacer()
                            Button(model.t("关闭", "Close")) { onClose() }
                        }
                        Link(destination: URL(string: "https://github.com/nab138/isideload")!) {
                            Text(model.t("基于 isideload（nab138）· MIT License", "Based on isideload by nab138 · MIT License"))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                        .frame(height: 21)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(width: 360, height: 520)
                    .onPreferenceChange(LanguageButtonFrameKey.self) { languageButtonFrame = $0 }
                    .offset(x: showDeveloper ? -360 : 0)
                    .allowsHitTesting(!showDeveloper)
                    .accessibilityHidden(showDeveloper)
            }
            .frame(width: 360, height: 520)
            .clipped()
            .animation(.easeInOut(duration: 0.30), value: showDeveloper)
            .background(RoundedRectangle(cornerRadius: 16).fill(glassActive ? Color.clear : auroraPanel(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(colorScheme == .dark ? 0.06 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 10)
            .auroraGlassPanel(enabled: glassActive, radius: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "AuroraSettings")
        .overlay {
            ZStack(alignment: .topLeading) {
                if showLanguageMenu {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { showLanguageMenu = false }
                }
                languageDropdown
                    .offset(
                        x: languageButtonFrame.minX,
                        y: languageButtonFrame.maxY + 4 + (showLanguageMenu ? 0 : -12)
                    )
                    .opacity(showLanguageMenu ? 1 : 0)
                    .animation(.spring(response: 0.32, dampingFraction: 0.76), value: showLanguageMenu)
                    .allowsHitTesting(showLanguageMenu)
                    .accessibilityHidden(!showLanguageMenu)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(showLanguageMenu)
        }
        .onExitCommand {
            if showLanguageMenu {
                showLanguageMenu = false
            } else {
                onClose()
            }
        }
        .overlay {
            if showThanks {
                AuroraModalCard {
                    ThanksView(model: model, onClose: { showThanks = false })
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showThanks)
        .overlay {
            if showDevPassword {
                AuroraModalCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.t("输入开发者密码", "Enter developer password")).font(.title3)
                        SecureField(model.t("密码", "Password"), text: $devPassword)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { unlockDev() }
                        if !devPasswordError.isEmpty {
                            Text(devPasswordError).foregroundStyle(.red).font(.caption)
                        }
                        HStack {
                            Spacer()
                            Button(model.t("取消", "Cancel")) { showDevPassword = false }
                            Button(model.t("解锁", "Unlock")) { unlockDev() }
                                .auroraButtonStyle(glass: glassActive, prominent: true)
                        }
                    }
                    .padding(24)
                    .frame(width: 360)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: showDevPassword)
    }
}

struct DeveloperView: View {
    @AppStorage("glassUI") private var glassUI = false
    @AppStorage("simulateNoGlass") private var simulateNoGlass = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    var onBack: () -> Void
    var onClose: () -> Void
    var onLock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { onBack() } label: {
                    Label(model.t("返回", "Back"), systemImage: "chevron.left")
                }
                .auroraButtonStyle(glass: glassActive, prominent: false)
                .controlSize(.small)
                Text(model.t("开发", "Developer")).font(.title2)
                Spacer()
            }
            Divider()
            ScrollView {
            VStack(alignment: .leading, spacing: 12) {
            Button(model.t("模拟签名", "Simulate signing")) { model.simulate() }
                .controlSize(.large).disabled(model.busy)
            Button(model.t("模拟仅签名", "Simulate sign only")) { model.simulateSignOnly() }
                .controlSize(.large).disabled(model.busy)
            Button(model.t("模拟登录", "Simulate login")) { model.simulateLogin() }
                .controlSize(.large).disabled(model.busy)
            Button(model.t("模拟插设备", "Simulate device")) { model.simulateDevice() }
                .controlSize(.large).disabled(model.busy)
            Button(model.t("模拟导入 IPA", "Simulate IPA import")) { model.simulateImportIPA() }
                .controlSize(.large).disabled(model.busy)
            Button(model.t("模拟批量签名（3 个 IPA）", "Simulate batch signing (3 IPAs)")) {
                model.simulateBatchSignOnly()
                onClose()
            }
            .controlSize(.large)
            Button(model.t("测试：Finder 显示签好的 IPA", "Test: reveal signed IPA in Finder")) {
                model.testRevealSignedIPAInFinder()
                onClose()
            }
            .controlSize(.large)
            Button(model.t("测试：发送通知", "Test: send notification")) {
                AuroraNotificationCenter.shared.configure()
                AuroraNotificationCenter.shared.notify(
                    title: model.t("签名完成", "Signing finished"),
                    body: model.tf("✅ {{0}} 已签好", "✅ {{0}} is signed", "Demo.ipa")
                )
            }
            .controlSize(.large)
            Button(model.t("模拟不支持的系统", "Simulate unsupported system")) {
                model.simulateUnsupported = true
                onClose()
            }
            .controlSize(.large)
            Button(model.t("模拟有更新", "Simulate update available")) {
                model.simulateUpdateAvailable()
                onClose()
            }
            .controlSize(.large)
            Button(model.t("模拟无法验证", "Simulate verification failure")) {
                model.simulateLoginUnreachable()
                onClose()
            }
            .controlSize(.large)
            Button(model.t("模拟未登录", "Simulate signed out")) {
                model.simulateSignedOut()
                onClose()
            }
            .controlSize(.large)
            .disabled(model.busy)
            Button(model.t("模拟不支持设备（iOS 8）", "Simulate unsupported device (iOS 8)")) {
                model.simulatedDevice = true
                let sd = AuroraDevice(name: "iPad", udid: "SIMULATED", osVersion: "8.4", raw: "iPad (UDID: SIMULATED, iOS 8.4)")
                model.devices = [sd]
                model.selectedDeviceUDID = sd.id
                model.deviceConnected = true
                model.deviceName = "iPad"
                model.deviceOSVersion = "8.4"
                model.deviceUnsupported = true
                onClose()
            }
            .controlSize(.large)
            Button(model.t("模拟可能不支持设备（iOS 14）", "Simulate possibly unsupported device (iOS 14)")) {
                model.simulatedDevice = true
                let sd = AuroraDevice(name: "iPad", udid: "SIMULATED", osVersion: "14.8", raw: "iPad (UDID: SIMULATED, iOS 14.8)")
                model.devices = [sd]
                model.selectedDeviceUDID = sd.id
                model.deviceConnected = true
                model.deviceName = "iPad"
                model.deviceOSVersion = "14.8"
                model.deviceUnsupported = true
                onClose()
            }
            .controlSize(.large)
            Button(model.t("模拟多设备连接", "Simulate multiple devices")) {
                model.simulateMultipleDevices()
                onClose()
            }
            .controlSize(.large)
            Button(model.t(simulateNoGlass ? "恢复液态玻璃可用" : "模拟 macOS 26 以下（禁用液态玻璃）", simulateNoGlass ? "Restore Liquid Glass availability" : "Simulate macOS below 26 (no Liquid Glass)")) {
                simulateNoGlass.toggle()
                glassUI = !simulateNoGlass
                onClose()
            }
            .controlSize(.large)
            Text(model.t("（模拟 26 以下会隐藏液态玻璃选项并切回经典界面）", "(Simulated pre-26 hides the Liquid Glass option and switches to classic UI)"))
                .font(.system(size: 10)).foregroundStyle(.secondary)
            Button(model.t("清除模拟设备", "Clear simulated device")) {
                model.clearSimulatedDevice()
                onClose()
            }
            .controlSize(.large)
            Button(model.t("测试：感谢名单 +20 人", "Test: add 20 to thank-you list")) {
                model.simulateAddSupporters()
            }
            .controlSize(.large)
            Divider()
            Button(model.t("重新显示使用说明", "Show the user guide again")) {
                onClose()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NotificationCenter.default.post(name: Notification.Name("AuroraShowOnboarding"), object: nil)
                }
            }
            Button(model.t("重新选择语言", "Choose language again")) {
                onClose()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NotificationCenter.default.post(name: Notification.Name("AuroraShowLangPicker"), object: nil)
                }
            }
            Divider()
            Button(model.t("关闭开发者模式", "Turn off developer mode")) { onLock() }
                .foregroundStyle(.red)
            }
            .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
            }
        }
        .padding(24)
        .frame(width: 360, height: 520)
    }
}

struct OnboardingView: View {
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    var onDone: () -> Void
    @State private var page = 0
    @State private var copiedPassword = false
    private let total = 7

    private var title: String {
        switch page {
        case 0: return model.t("开始使用", "Getting started")
        case 1: return model.t("登录 Apple ID", "Sign in with Apple ID")
        case 2: return model.t("选择 IPA 并签名", "Pick an IPA & sign")
        case 3: return model.t("批量签名与多设备", "Batch signing & multiple devices")
        case 4: return model.t("更多功能", "More features")
        case 5: return model.t("首次打开自签App", "First launch of a self-signed app")
        default: return model.t("更新中断了怎么办？", "If an update is interrupted")
        }
    }

    private var bodyText: String {
        switch page {
        case 0: return model.t("Aurora 用你自己的 Apple ID，把 .ipa 签名并装进 iPhone / iPad。\n\n连接设备：用 USB 线把 iPhone / iPad 连到 Mac，并在设备上点「信任」。\n\n连接成功时，设备栏会显示设备名字，还会响一声 🔔", "Aurora signs .ipa files with your own Apple ID and installs them on your iPhone / iPad.\n\nConnect your device: plug your iPhone / iPad into the Mac with a USB cable, then tap Trust on the device.\n\nWhen it connects, the Device card shows its name and a sound plays 🔔")
        case 1: return model.t("点「登录 Apple ID」，填邮箱和密码。\n\n验证码会弹在你的其他 Apple 设备（iPhone / iPad）上：点「允许 / Allow」，看 6 位数字，填进弹窗。", "Click Sign in with Apple ID and enter your email and password.\n\nThe code appears on your other Apple device (iPhone / iPad): tap Allow, read the 6 digits, type them into the dialog.")
        case 2: return model.t("选好 .ipa 后，卡片会显示 App 名、版本、Bundle ID、大小和最低 iOS。\n\n点「开始签名安装」，等日志出现 App installed successfully。\n\n只想签名？点「仅签名」→ 生成 xxx-signed.ipa，并自动在 Finder 中定位。\n\n免费签名 7 天有效，到期重签，别删 App。", "After choosing an .ipa, the card shows the app name, version, Bundle ID, size and minimum iOS.\n\nClick Sign & Install and wait for App installed successfully in the log.\n\nSign only? Click Sign only → creates xxx-signed.ipa and reveals it in Finder.\n\nA free signature lasts 7 days — re-sign before it expires, and don't delete the app.")
        case 3: return model.t("批量：一次拖入多个 .ipa，或点「添加…」多选。批量只支持「仅签名」，会按顺序逐个签完。\n\n多设备：连接多台时，设备卡片会变成下拉菜单，可以选择要装到哪台。\n\n日志右上角可以「复制日志」或「导出日志…」，方便反馈问题。", "Batch: drop several .ipa files at once, or click Add… to pick more. Batch mode is sign-only and signs them one by one.\n\nMultiple devices: with several connected, the Device card becomes a menu where you choose the target.\n\nUse Copy log / Export log… above the log when reporting a problem.")
        case 4: return model.t("改包：选中 IPA →「改包…」，可以改显示名、Bundle ID 和图标。部分 App 改包后可能会出错。\n\n设置里可以改语言、外观、液态玻璃、仅签名保存位置，并检查更新。\n\n设置最底部点版本号 10 下可解锁开发页；密码 auroradeveloppermode。", "Patch: select an IPA → Patch… to change its display name, Bundle ID or icon. Some apps may break after patching.\n\nSettings lets you change language, appearance, Liquid Glass, the sign-only folder, and check for updates.\n\nClick the version at the bottom of Settings 10 times to unlock the Developer page — password: auroradeveloppermode.")
        case 5: return model.t("第一次打开自签App可能弹「需要启用开发者模式」。\n\n解决：设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启 → 再确认一次。\n\n如果设置里找不到「开发者模式」：\n① 用 USB 线把设备连到 Mac\n② 打开「终端」，运行这两行：\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n③ 再去 设置 → 隐私与安全性 → 开发者模式", "The first time you open a self-signed app, it may show ‘Developer Mode Required’.\n\nFix: Settings → Privacy & Security → Developer Mode → turn it on → restart → confirm again.\n\nIf Developer Mode is not in Settings:\n1) Connect the device to the Mac with a USB cable\n2) Open Terminal and run:\npython3 -m pip install pymobiledevice3\npython3 -m pymobiledevice3 amfi reveal-developer-mode\n3) Then go back to Settings → Privacy & Security → Developer Mode")
        default: return model.t("更新时如果断电或被强制退出，打开「访达」→「应用程序」。\n\n如果只看到 Aurora.app.old、没有 Aurora.app：右键 Aurora.app.old →「重新命名」，改成 Aurora.app，然后打开即可。\n\n也可以在「终端」运行：\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\n如果 Aurora.app 还在，就直接用它，不用管 .old。", "If power is lost or the update is force-quit, open Finder → Applications.\n\nIf you only see Aurora.app.old and no Aurora.app: right-click Aurora.app.old → Rename…, change it to Aurora.app, then open it.\n\nOr open Terminal and run:\nmv \"/Applications/Aurora.app.old\" \"/Applications/Aurora.app\"\n\nIf Aurora.app is still there, just use it and ignore .old.")
        }
    }

    private var extraText: String {
        switch page {
        case 1: return model.t("\n\n登录状态会保存，启动时会联网验证；若显示无法验证，点卡片右侧的刷新图标重试。", "\n\nSign-in is saved and checked online at startup. If it couldn't be verified, click the refresh icon on the right of the card to retry.")
        case 3: return model.t("\n\n签名中可以点「取消签名」；有失败项时点「重试失败项」。", "\n\nUse Cancel signing while a task runs; use Retry failed items to rerun only failed files.")
        case 4: return model.t("\n\n信息卡会显示 App 图标；含 App 扩展时会提示改包风险。", "\n\nThe IPA card shows the app icon and warns about patch risk when app extensions are detected.")
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(model.t("使用说明", "User Guide")).font(.title2)
                Spacer()
                Text("\(page + 1) / \(total)").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title).font(.system(size: 26, weight: .semibold))
                    Text(bodyText + extraText).font(.system(size: 16)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if page == 4 {
                        HStack(spacing: 8) {
                            Button(model.t("复制密码", "Copy password")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("auroradeveloppermode", forType: .string)
                                copiedPassword = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedPassword = false }
                            }
                            .auroraButtonStyle(glass: glassActive, prominent: false)
                            .controlSize(.small)
                            if copiedPassword {
                                Text(model.t("已复制 ✓", "Copied ✓")).font(.system(size: 11)).foregroundStyle(.green)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
            }
            HStack {
                Button(model.t("跳过", "Skip")) { onDone() }
                Spacer()
                if page > 0 {
                    Button(model.t("上一步", "Back")) { page -= 1 }
                }
                if page < total - 1 {
                    Button(model.t("下一步", "Next")) { page += 1 }.auroraButtonStyle(glass: glassActive, prominent: true)
                } else {
                    Button(model.t("开始使用", "Get started")) { onDone() }.auroraButtonStyle(glass: glassActive, prominent: true)
                }
            }
        }
        .padding(28)
        .frame(width: 620, height: 440)
    }
}


struct LanguageChoiceView: View {
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    var onPick: (String) -> Void
    @State private var selected: String? = nil

    private var options: [(String, String)] {
        [
            ("system", model.tsys("跟随系统", "Follow System")),
            ("en", "English"),
            ("zh", "简体中文"),
            ("zh-Hant", "繁體中文"),
            ("zh-HK", "繁體中文（香港）"),
            ("ja", "日本語"),
            ("ko", "한국어"),
            ("es", "Español"),
            ("fr", "Français"),
            ("de", "Deutsch"),
            ("ru", "Русский"),
            ("pt", "Português"),
            ("it", "Italiano"),
            ("ar", "العربية"),
            ("hi", "हिन्दी"),
            ("id", "Bahasa Indonesia")
        ]
    }

    var body: some View {
        VStack(spacing: 14) {
            if let sel = selected {
                let code = sel == "system" ? auroraSystemLanguageCode() : sel
                Text(model.translated("选择语言", "Choose your language", using: code)).font(.title2)
            } else {
                Text("Choose your language").font(.title2)
                Text("选择语言").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(options, id: \.0) { opt in
                        Button(opt.1) { selected = opt.0 }
                            .auroraButtonStyle(glass: glassActive, prominent: selected == opt.0)
                            .controlSize(.large)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.leading, 16)
                .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
            }
            .frame(maxWidth: .infinity, maxHeight: 250)
            HStack {
                Spacer()
                Button(model.t("确认", "Confirm")) {
                    if let s = selected { onPick(s) }
                }
                .auroraButtonStyle(glass: glassActive, prominent: true)
                .controlSize(.large)
                .allowsHitTesting(selected != nil)
                .opacity(selected == nil ? 0.55 : 1.0)
            }
        }
        .padding(30)
        .frame(width: 360, height: 450)
    }
}


struct UnsupportedSystemView: View {
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            auroraBackground(colorScheme)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.orange)
                Text(model.t("抱歉，此系统不支持此软件", "Sorry, this system is not supported"))
                    .font(.system(size: 22, weight: .semibold))
                Text(model.t("需要 macOS 14 或更高版本（仅支持 Apple Silicon 的 Mac）", "Requires macOS 14 or later (Apple Silicon Mac only)"))
                    .foregroundStyle(.secondary)
                Text(ProcessInfo.processInfo.operatingSystemVersionString)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Button(model.t("我的系统其实支持，继续使用", "My system is actually supported — continue")) {
                    model.allowUnsupportedSystem()
                }
                .auroraButtonStyle(glass: glassActive, prominent: false, plain: true)
                .foregroundStyle(.red)
                if model.simulateUnsupported {
                    Button(model.t("返回（测试）", "Back (test)")) { model.simulateUnsupported = false }
                        .padding(.top, 8)
                }
            }
            .multilineTextAlignment(.center)
            .padding(50)
        }
        .frame(minWidth: 820, minHeight: 640)
    }
}


struct ThanksView: View {
    @ObservedObject var model: AuroraModel
    var onClose: () -> Void
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }

    var body: some View {
        VStack(spacing: 14) {
            Text(model.t("感谢名单", "Thank-you list")).font(.title2)
            Text(model.t("以下排名不分先后，谢谢每一份支持 ❤️", "In no particular order — thank you for every bit of support ❤️"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Divider()
            if model.supporters.isEmpty {
                Text(model.t("还没有名单，感谢你的关注 👀", "No names yet — thanks for stopping by 👀"))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.supporters, id: \.self) { name in
                            Text(name).font(.system(size: 15))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(AuroraScrollerStyler(grayKnob: glassActive).frame(width: 0, height: 0))
                }
            }
            Divider()
            Button(model.t("关闭", "Close")) { onClose() }
        }
        .padding(24)
        .frame(width: 320, height: 340)
    }
}


struct UpdatePromptView: View {
    @AppStorage("glassUI") private var glassUI = false
    private var glassActive: Bool { glassUI && auroraGlassAvailable() }
    @ObservedObject var model: AuroraModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).ignoresSafeArea()
            VStack(spacing: 12) {
                Text(model.tf("发现新版本 v{{0}}", "New version v{{0}} is available", model.updateVersion))
                    .font(.system(size: 18, weight: .semibold))
                Text(model.t("有新的 Aurora 版本可以更新，要现在更新吗？", "A new Aurora version is available. Update now?"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(model.t("立即更新", "Update now")) { model.installCurrentUpdate() }
                    .auroraButtonStyle(glass: glassActive, prominent: true)
                    .controlSize(.large)
                Button(model.t("稍后更新", "Remind Me Later")) { model.updateAvailable = false }
                    .controlSize(.large)
                Button(model.t("忽略更新", "Skip This Version")) { model.ignoreCurrentUpdate() }
                    .controlSize(.large)
                    .auroraButtonStyle(glass: glassActive, prominent: false, borderless: true)
                    .foregroundStyle(.red)
            }
            .padding(24)
            .frame(width: 300)
            .background(RoundedRectangle(cornerRadius: 14).fill(auroraPanel(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(colorScheme == .dark ? 0.06 : 0), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.25), radius: 24, y: 8)
        }
    }
}

struct UpdateProgressView: View {
    @ObservedObject var model: AuroraModel
    @Environment(\.colorScheme) private var colorScheme

    private var clampedProgress: Double {
        min(1, max(0, model.updateProgress))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(model.t("正在更新 Aurora…", "Updating Aurora…"))
                    .font(.system(size: 18, weight: .semibold))
                ProgressView(value: clampedProgress, total: 1)
                    .progressViewStyle(.linear)
                    .frame(width: 260)
                Text("\(Int((clampedProgress * 100).rounded()))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(model.t("请稍候，更新完成后会自动重启。", "Please wait. Aurora will restart automatically when the update is ready."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(width: 320)
            .background(RoundedRectangle(cornerRadius: 14).fill(auroraPanel(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(colorScheme == .dark ? 0.06 : 0), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.25), radius: 24, y: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
