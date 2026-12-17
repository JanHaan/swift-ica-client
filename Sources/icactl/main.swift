import CoreMedia
import CryptoKit
import Foundation
import ICAKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
if CommandLine.arguments.dropFirst().first == "direct-plan" {
    print("HTTPS store URL > ", terminator: "")
    guard let site = readLine() else { fail("Missing store") }
    print("User > ", terminator: "")
    guard let user = readLine() else { fail("Missing user") }
    var buffer = [CChar](repeating: 0, count: 4096)
    guard readpassphrase("Password > ", &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
        fail("Password entry requires a terminal")
    }
    let password = String(cString: buffer)
    buffer.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    do {
        let plan = try DirectPlanner.plan(helper: root.appendingPathComponent("rust/target/debug/direct"),
                                          site: site, user: user, password: password) { names in
            for (index, name) in names.enumerated() {
                print(index + 1, name.unicodeScalars.map { $0.escaped(asASCII: true) }.joined())
            }
            print("Resource number > ", terminator: "")
            guard let line = readLine(), let number = Int(line), number > 0 else { return nil }
            return number - 1
        }
        print(plan.description)
        exit(0)
    } catch { fail("Direct planning failed") }
}

let envPath = ProcessInfo.processInfo.environment["ICA_ENV"] ?? root.appendingPathComponent(".env").path
let sessionDir = root.appendingPathComponent(".session")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

/// Hides token-like runs (long base64/hex) and known secret XML elements in a response body.
func redact(_ text: String) -> String {
    var out = text
    for element in ["StateContext", "Ticket", "Token", "Password"] {
        out = out.replacingOccurrences(
            of: "(<[^>/]*\(element)[^>]*>)[^<]+", with: "$1<redacted>", options: .regularExpression)
    }
    return out.replacingOccurrences(of: "[A-Za-z0-9+/_=%-]{40,}", with: "<long>", options: .regularExpression)
}

func printResponse(_ response: HTTPClient.Response, limit: Int) {
    print("status \(response.status)  final \(response.url.host ?? "")\(response.url.path)")
    let shown = ["Location", "Content-Type", "CitrixWebReceiver-Authenticate", "X-Citrix-ExplicitAuthProtocol",
                 "X-Citrix-GatewayLoginWithoutPassword", "X-Citrix-AM-GatewayAuthType"]
    for name in shown { if let value = response.header(name) { print("\(name): \(redact(value))") } }
    for (name, value) in response.headers where name.lowercased().hasPrefix("x-citrix") && !shown.contains(name) {
        print("\(name): \(redact(value))")
    }
    print("---")
    if let ica = ICAFile(text: response.text), response.text.contains("=") {
        print(ica.redactedDescription)
    } else {
        let body = redact(response.text)
        print(body.count > limit ? String(body.prefix(limit)) + "\n… (\(body.count) chars)" : body)
    }
}

let env: Env
do { env = try Env(path: envPath) } catch { fail("cannot read \(envPath)") }
// 0700 even when it exists: cookie jars, TOTP state, ICA files and the lab scripts' logs live here (security review L-12).
PrivateFile.ensureDirectory(sessionDir)
let http = HTTPClient()
/// Direct mode (docs/16): CITRIX_STOREFRONT_URL names the store (its Receiver for Web site, e.g.
/// https://storefront.example/Citrix/StoreWeb/, or just the server, which is probed); no gateway. It wins over
/// CITRIX_GATEWAY_URL. `gateway` is then the StoreFront origin (for `req` and the native API).
let storeFront: URL? = await {
    guard let text = env["CITRIX_STOREFRONT_URL"] else { return nil }
    guard let url = LoginSettings.storeFrontURL(from: text) else { fail("bad CITRIX_STOREFRONT_URL (expected http(s)://<host>/Citrix/<Store>Web/)") }
    if url.path.lowercased().contains("/citrix/") { return url }
    do {
        let found = try await AccountProbe(http: http).probe(url)
        guard found.kind == .storeFront else { fail("CITRIX_STOREFRONT_URL points at a NetScaler Gateway; set CITRIX_GATEWAY_URL instead") }
        FileHandle.standardError.write(Data("store: \(found.url.path)\n".utf8))
        return found.url
    } catch {
        fail("\(error)")
    }
}()
let gateway: URL
if let storeFront {
    gateway = AccountProbe.root(of: storeFront)
} else {
    guard let gatewayText = env["CITRIX_GATEWAY_URL"], !gatewayText.isEmpty else {
        fail("CITRIX_GATEWAY_URL is not set: add CITRIX_GATEWAY_URL=https://<your gateway> (or CITRIX_STOREFRONT_URL=<store URL> "
             + "for a store without a gateway) to \(envPath)")
    }
    guard let url = URL(string: gatewayText + "/"), url.scheme == "https", url.host != nil else {
        fail("bad CITRIX_GATEWAY_URL (expected https://<host>)")
    }
    gateway = url
}
/// A direct store keeps its own cookie jar and device id next to the gateway's (D107): `cookies-<host>.plist`,
/// `device-id-<host>.plist`. The gateway files keep their names.
let hostSuffix = storeFront?.host.map { "-" + $0 } ?? ""
/// A direct store's jar is also per user (`cookies-<host>-<user>.plist`, D111): two lab users (labuser1, labuser2)
/// must not share a store session. The device id stays per host: it is one client device.
let userSuffix: String = {
    guard storeFront != nil, let user = env["CITRIX_USERNAME"], !user.isEmpty else { return "" }
    return "-" + String(user.lowercased().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" ? $0 : "_" })
}()
let cookiePath = sessionDir.appendingPathComponent("cookies\(hostSuffix)\(userSuffix).plist").path
try? http.loadCookies(from: cookiePath)
// The store's device id cookie survives the empty-jar gateway logon (docs/90 §8.6); ICA_NO_DEVICE_ID=1
// turns that off (§11 item 7: is the id new after an empty-jar logon?).
if ProcessInfo.processInfo.environment["ICA_NO_DEVICE_ID"] != "1" {
    StoreClient.deviceIdentity = FileDeviceIdentity(path: sessionDir.appendingPathComponent("device-id\(hostSuffix).plist").path)
}

var args = Array(CommandLine.arguments.dropFirst())
let command = args.isEmpty ? "help" : args.removeFirst()

/// Native store mode (docs/15): `icactl native …`, or ICA_STORE_MODE=native for login and cliptest-files.
/// It implies a native User-Agent for every gateway and store request unless ICA_GATEWAY_UA sets one.
let nativeMode = command == "native" || ProcessInfo.processInfo.environment["ICA_STORE_MODE"] == "native"
if nativeMode && http.userAgent == nil { http.userAgent = NativeStoreClient.defaultUserAgent }

switch command {
case "login" where storeFront != nil:
    // Direct mode: explicit logon at the store (docs/16 §2); the native API logs on per token request instead.
    if nativeMode {
        print("direct native mode: no login step; `icactl native …` logs on with CITRIX_USERNAME/CITRIX_PASSWORD")
        break
    }
    do {
        try await StoreFrontLogon(http: http, base: storeFront!).logon(envCredentials())
        try http.saveCookies(to: cookiePath)
        print("logged on at the store; cookies: \(http.cookieNames.joined(separator: ", "))")
    } catch {
        fail("\(error)")
    }

case "login":
    guard let user = env["CITRIX_USERNAME"], let password = env["CITRIX_PASSWORD"] else {
        fail("CITRIX_USERNAME and CITRIX_PASSWORD must be set in .env")
    }
    let username = env["CITRIX_DOMAIN"].map { "\($0)\\\(user)" } ?? user
    let totp = env["CITRIX_TOTP_SECRET"].flatMap {
        TOTP(base32Secret: $0, digits: Int(env["CITRIX_TOTP_DIGITS"] ?? "") ?? 6,
             period: Int(env["CITRIX_TOTP_PERIOD"] ?? "") ?? 30,
             algorithm: TOTP.Algorithm(rawValue: (env["CITRIX_TOTP_ALGORITHM"] ?? "SHA1").uppercased()) ?? .sha1)
    }
    let passcode: () -> String? = {
        if let totp {
            return totp.freshCode(statePath: sessionDir.appendingPathComponent("totp-last").path)
        }
        print("Passcode: ", terminator: "")
        return readLine()
    }
    do {
        var logon = GatewayLogon(http: http, base: gateway)
        // Native mode needs /cgi/setclient?wica too: until it is called the gateway answers 404 for every
        // /Citrix/… path (docs/15 §1.1, live 2026-11-13). ICA_SKIP_SETCLIENT=1 skips it (GatewayLogon default).
        print("gateway logon: User-Agent \(http.userAgent == nil ? "system default" : "set")"
            + ", setclient \(logon.selectWebClient ? "on" : "skipped")")
        try await logon.logon(.init(username: username, password: password, passcode: passcode))
        try http.saveCookies(to: cookiePath)
        print("logged on; cookies: \(http.cookieNames.joined(separator: ", "))")
    } catch {
        fail("\(error)")
    }

case "req":
    // icactl req GET|POST <path-or-url> [key=value ...] [--limit N]
    guard args.count >= 2 else { fail("usage: icactl req GET|POST <path> [key=value ...]") }
    let method = args.removeFirst().uppercased()
    let target = args.removeFirst()
    var limit = 4000
    var form: [(String, String)] = []
    var iterator = args.makeIterator()
    while let arg = iterator.next() {
        if arg == "--limit", let n = iterator.next().flatMap(Int.init) { limit = n; continue }
        guard let eq = arg.firstIndex(of: "=") else { fail("bad field \(arg)") }
        form.append((String(arg[..<eq]), String(arg[arg.index(after: eq)...])))
    }
    guard let url = URL(string: target, relativeTo: gateway) else { fail("bad path") }
    var headers = ["X-Citrix-IsUsingHTTPS": "Yes", "X-Requested-With": "XMLHttpRequest", "Accept": "*/*"]
    if let csrf = http.cookie("CsrfToken", for: url) { headers["Csrf-Token"] = csrf }
    do {
        let response = try await http.send(method, url, headers: headers, form: form.isEmpty ? nil : form)
        try http.saveCookies(to: cookiePath)
        printResponse(response, limit: limit)
    } catch {
        fail("\(error)")
    }

case "list":
    let store = storeClient()
    do {
        let resources = try await store.resources()
        try http.saveCookies(to: cookiePath)
        for resource in resources.sorted(by: { $0.name < $1.name }) {
            let flags = (resource.disabled == true ? " (disabled)" : "")
                + (resource.clienttypes.map { " [\($0.joined(separator: ","))]" } ?? "")
            print("\(resource.name)\(flags)")
        }
        print("\(resources.count) resources")
    } catch {
        fail("\(error)")
    }

case "signout":
    // Security review L-04: server-side sign-out (Authentication/Logoff, /cgi/logout), then the jar (SignOut.swift).
    await runSignOut(args)

case "launch":
    // icactl launch <resource name>  — saves the ICA file to .session/last.ica and prints it redacted. The saved file is
    // the full, single-use file for a stock-client run: its consumer deletes it after use (security review L-12).
    guard let name = args.first ?? env["CITRIX_RESOURCE"] else { fail("usage: icactl launch <resource name>") }
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name })
            ?? resources.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
            fail("no resource named \(name)")
        }
        let text = try await store.launchICA(resource)
        try http.saveCookies(to: cookiePath)
        let path = sessionDir.appendingPathComponent("last\(hostSuffix).ica").path
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        print("saved \(path) for \(resource.name)")
        print(ICAFile(text: text)?.redactedDescription ?? "(not an ICA file)")
    } catch {
        fail("\(error)")
    }

case "connect", "session":
    // icactl session [resource] — full ICA session: logon, capture channel data to .session/last/, then logoff.
    // ICA_CAPTURE_REPLAY=1 writes the captures to .session/replay/ instead (the set the replay tests read).
    // ICA_DUMP_SECONDS (default 20) keeps it up; ICA_CREDS_IN_UI=1 skips cap 0x12 (logon strings in the UI module).
    let name = args.first ?? env["CITRIX_RESOURCE"] ?? "Calculator"
    guard name == "Calculator" || ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else {
        fail("live tests are limited to \"Calculator\"")
    }
    let seconds = Double(ProcessInfo.processInfo.environment["ICA_DUMP_SECONDS"] ?? "") ?? 20
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        let replay = ProcessInfo.processInfo.environment["ICA_CAPTURE_REPLAY"] == "1"
        let dir = sessionDir.appendingPathComponent(replay ? "replay" : "last")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        say("captures go to \(dir.path)")
        try await runSession(ica: ica, seconds: seconds, captureDir: dir)
    } catch {
        fail("\(error)")
    }

case "acrtest":
    // icactl acrtest — auto client reconnect (docs/30 §15.6), "Calculator" only, headless, no input. Fresh logon with cap
    // 0x0A advertised, wait for Thinwire INIT, the app window and the ACR cookie; then a simulated long outage: the TCP/TLS
    // connection is dropped hard (no FINISH) and every resume attempt is suppressed, so SR gives up at T_sr as after a real
    // outage; then an ACR connect (fresh TLS + non-resume CGP bind with the reconnect ticket, WD flag 0x10, cookie answer),
    // retried every 3 s within the ACR budget. Then a logoff. Refuses to start unless Sessions/List shows 0 sessions.
    // ICA_ACR_TICKET_TYPE=<n> sends the ticket with type byte n instead of the server's.
    await runACRTest(name: "Calculator")

case "droptest":
    // icactl droptest [resource] — like `session`, but drops the TCP connection once after
    // ICA_TEST_DROP_AFTER s (alias ICA_DROP_AFTER; default 15, no FINISH), lets CGP session reliability resume (docs/20 §3.12),
    // logs the resume details, and logs off ICA_DUMP_SECONDS (default 60) after the start.
    // ICA_TEST_BLACKHOLE_AFTER=<s>[:<d>] instead stalls the socket to exercise the liveness path.
    let name = args.first ?? env["CITRIX_RESOURCE"] ?? "Calculator"
    guard name == "Calculator" || name == "Notepad" || ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else {
        fail("drop tests are limited to \"Calculator\" and \"Notepad\" (ICA_ALLOW_ANY_RESOURCE=1: any, e.g. a lab app)")
    }
    let seconds = Double(ProcessInfo.processInfo.environment["ICA_DUMP_SECONDS"] ?? "") ?? 60
    let blackhole = ProcessInfo.processInfo.environment["ICA_TEST_BLACKHOLE_AFTER"] != nil
    let dropEnv = ProcessInfo.processInfo.environment["ICA_TEST_DROP_AFTER"] ?? ProcessInfo.processInfo.environment["ICA_DROP_AFTER"]
    let dropAfter = blackhole ? nil : dropEnv.flatMap(Double.init) ?? 15
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        // Captures go to .session/droptest/, so the replay set (.session/ch9-*) stays as it is.
        let dir = sessionDir.appendingPathComponent("droptest")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await runSession(ica: ica, seconds: seconds, dropAfter: dropAfter, captureDir: dir)
    } catch {
        fail("\(error)")
    }

case "cliptest":
    // icactl cliptest [resource] — clipboard channel test, Notepad only (docs/70 §8): handshake and the
    // host's format names; Mac → host (announce a test string, Ctrl+V into Notepad) and host → Mac
    // (Ctrl+A, Ctrl+C, compare). Input only in a session this run logged on itself; never saves.
    // ICA_ALLOW_ANY_RESOURCE=1: a Notepad of lab/apps.conf instead ("Notepad", D110).
    let name = args.first ?? "Notepad"
    let notepadApp = testApp(name, builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "cliptest")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runClipTest(ica: ica, app: notepadApp)
    } catch {
        fail("\(error)")
    }

case "cliptest-rich":
    // icactl cliptest-rich html|rtf|image — HTML/RTF in "Word 2016 - TEST", images in "Paint ABC" (docs/70 §10), both
    // directions; fresh logon only, nothing saved (the logoff discards the document).
    // `icactl cliptest-rich <kind> <resource>` with ICA_ALLOW_ANY_RESOURCE=1: an app of lab/apps.conf (D110).
    guard let kind = args.first.flatMap(RichClipKind.init(rawValue:)) else { fail("usage: icactl cliptest-rich html|rtf|image [resource]") }
    let richApp = testApp(args.dropFirst().first ?? kind.builtIn.resource, builtIn: kind.builtIn, command: "cliptest-rich \(kind.rawValue)")
    do {
        let store = storeClient()
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == richApp.resource }) else { fail("no resource named \(richApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runClipRichTest(ica: ica, kind: kind, app: richApp)
    } catch {
        fail("\(error)")
    }

case "cliptest-word":
    // icactl cliptest-word [text,rtf,image,html-image] — rich text with an image into "Microsoft Word ABC" and back
    // (D96, docs/70 §10.4): fresh logon only, one new blank document, Ctrl+A/V/C only, nothing saved, logoff.
    let names = (args.first ?? WordClipCase.allCases.map(\.rawValue).joined(separator: ",")).split(separator: ",").map(String.init)
    let cases = names.compactMap(WordClipCase.init(rawValue:))
    guard cases.count == names.count, !cases.isEmpty else {
        fail("usage: icactl cliptest-word [\(WordClipCase.allCases.map(\.rawValue).joined(separator: ","))]")
    }
    // `icactl cliptest-word <cases> <resource>` with ICA_ALLOW_ANY_RESOURCE=1: WordPad or LibreOffice Writer (D113).
    let wordApp = testApp(args.dropFirst().first ?? WordClipCase.resource, builtIn: WordClipCase.builtIn, command: "cliptest-word")
    do {
        let store = storeClient()
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == wordApp.resource }) else { fail("no resource named \(wordApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runClipWordTest(ica: ica, cases: cases, app: wordApp)
    } catch {
        fail("\(error)")
    }

case "cliptest-files":
    // icactl cliptest-files — clipboard file copy discovery (docs/75 §10 E2/E3), "Explorer Citrix ABC" only, fresh
    // logon only. Mac → session: two known files pasted into %TEMP%\ica-cliptest-<run> (created by this run);
    // session → Mac: Ctrl+A, Ctrl+C there and SHA-256 compare; then that folder (only) is deleted and the session
    // logged off. ICA_CLIP_VERSION=4 answers 4; every CTXCLIP byte is traced to .session/clipfiles/. ICA_GDT=1 also
    // announces CTXGDT (ch 29, docs/76 §6) and hex-logs every host GDT write to .session/gdt/<run>.log.
    // ICA_ALLOW_ANY_RESOURCE=1: an Explorer of lab/apps.conf instead ("File Explorer", D110; web store only).
    let explorerApp = testApp(args.first ?? "Explorer Citrix ABC", builtIn: TestApp(resource: "Explorer Citrix ABC", executables: ["explorer.exe"]),
                              command: "cliptest-files")
    do {
        let text: String
        if ProcessInfo.processInfo.environment["ICA_STORE_MODE"] == "native" {
            // Native store launch (docs/15 §7.4 T3); the ICA file is also kept as .session/last-native.ica.
            let store = nativeStoreClient()
            let resources = try await store.resources()
            guard let resource = resources.first(where: { $0.title == explorerApp.resource }) else { fail("no resource named \(explorerApp.resource)") }
            text = try await store.launchICA(resource)
            saveICA(text, as: "last-native\(hostSuffix).ica")
            say("store mode native (protocol \(store.lastProtocol ?? "cached"), launcher \(store.launcher ?? "not sent"))")
        } else {
            let store = storeClient()
            let resources = try await store.resources()
            guard let resource = resources.first(where: { $0.name == explorerApp.resource }) else { fail("no resource named \(explorerApp.resource)") }
            text = try await testLaunchICA(store, resource)
        }
        say("User-Agent \(http.userAgent == nil ? "system default" : "set"); Launcher key \(ICAFile(text: text)?["Launcher"] ?? "absent")")
        guard let ica = ICAFile(text: text) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runClipFilesTest(ica: ica, app: explorerApp)
    } catch {
        fail("\(error)")
    }

case "fetch-file":
    // icactl fetch-file "Explorer Citrix ABC" 'H:\path\file' [destDir] — one named file, session → Mac over CTXGDT
    // (FetchFile.swift). Fresh logon only; input: Ctrl+L, folder, Enter, file name, Ctrl+C; then logoff.
    await fetchFileCommand(args, store: storeClient())

case "cdmtest":
    // icactl cdmtest [resource] — client drive mapping test, Notepad only (docs/95 "To verify live"): maps a
    // fresh temp folder as drive M and records what the host sends. In a session this run logged on itself:
    // Notepad opens \\Client\M$\cdmtest-probe.txt via Ctrl+O; with ICA_CDMTEST_SAVE=1 also Save As
    // \\Client\M$\cdmtest-saved.txt. Only paths on the mapped drive are ever typed.
    let name = args.first ?? "Notepad"
    guard name == "Notepad" else { fail("cdmtest is limited to \"Notepad\"") }
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runCDMTest(ica: ica, save: ProcessInfo.processInfo.environment["ICA_CDMTEST_SAVE"] == "1")
    } catch {
        fail("\(error)")
    }

case "cdmtest-explorer":
    // icactl cdmtest-explorer [resource] — client drive mapping with File Explorer (backlog 1.1, CDMExplorerTest.swift): a
    // temp folder as M:, Explorer lists it, copies a file inside it, makes a folder, deletes both, and tries the links
    // that lead outside; checked on the Mac (bytes, quarantine, the outside folder untouched). Lab apps only
    // (ICA_ALLOW_ANY_RESOURCE=1, default "File Explorer"): the company farm maps no drives (D73).
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("cdmtest-explorer needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let cdmApp = testApp(args.first ?? "File Explorer", builtIn: TestApp(resource: "Explorer Citrix ABC", executables: ["explorer.exe"]),
                         command: "cdmtest-explorer")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == cdmApp.resource }) else { fail("no resource named \(cdmApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runCDMExplorerTest(ica: ica, app: cdmApp)
    } catch {
        fail("\(error)")
    }

case "kbdtest":
    // icactl kbdtest <klid hex> [resource] — keyboard layout announced at logon reaches the session (D141, KbdTest.swift):
    // fixed scancodes in Notepad, read back through the clipboard; ICA_KBDTEST_TEXT=1 types German-Mac key strokes through
    // the app's KeyTranslator in text mode instead (D160); ICA_KBDTEST_KEYS=1 probes shortcut keys in "Command Prompt"
    // (KeyProbe.swift, D167). Lab only (ICA_ALLOW_ANY_RESOURCE=1).
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("kbdtest needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    guard let klidText = args.first, let klid = UInt32(klidText, radix: 16) else { fail("usage: icactl kbdtest <klid hex, e.g. 00000407> [resource]") }
    let keysMode = ProcessInfo.processInfo.environment["ICA_KBDTEST_KEYS"] == "1"
    let kbdApp = testApp(args.count > 1 ? args[1] : keysMode ? "Command Prompt" : "Notepad", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "kbdtest")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == kbdApp.resource }) else { fail("no resource named \(kbdApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        if keysMode { try await runKeyProbe(ica: ica, app: kbdApp, klid: klid) }
        else { try await runKbdTest(ica: ica, app: kbdApp, klid: klid, text: ProcessInfo.processInfo.environment["ICA_KBDTEST_TEXT"] == "1") }
    } catch {
        fail("\(error)")
    }

case "bulkprobe":
    // icactl bulkprobe [seconds] — bulk throughput, independent of GDT (D135, BulkProbe.swift): a noise window in the lab's
    // Command Prompt; transport bytes per second; logoff. Lab only (ICA_ALLOW_ANY_RESOURCE=1). EDT as the ICA file says;
    // ICA_EDT=0 for TCP.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("bulkprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let bulkSeconds = args.first.flatMap(Int.init) ?? 30
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == "Command Prompt" }) else { fail("no resource named Command Prompt") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runBulkProbe(ica: ica, seconds: bulkSeconds)
    } catch {
        fail("\(error)")
    }

case "edtprobe":
    // icactl edtprobe <vda-ipv4> [port] [seconds] — EDT handshake only (D130, EDTProbe.swift).
    if args.first == "--dtls" {
        // icactl edtprobe --dtls <server name> <vda-ipv4> [port] [seconds] — EDT inside DTLS (D148).
        guard args.count >= 3 else { fail("usage: icactl edtprobe --dtls <server name> <vda-ipv4> [port, default 443] [seconds, default 3]") }
        await runEDTDTLSProbe(serverName: args[1], peer: args[2], port: args.count > 3 ? UInt16(args[3]) ?? 443 : 443,
                              seconds: args.count > 4 ? Double(args[4]) ?? 3 : 3)
        break
    }
    guard let host = args.first else { fail("usage: icactl edtprobe <vda-ipv4> [port, default 2598] [seconds, default 3]") }
    runEDTProbe(host: host, port: args.count > 1 ? UInt16(args[1]) ?? 2598 : 2598, seconds: args.count > 2 ? Double(args[2]) ?? 3 : 3)

case "htmlprobe":
    // icactl htmlprobe [resource] — does "HTML Format" cross CTXCLIP (D130, HTMLClipProbe.swift): PowerShell in the lab's
    // Command Prompt sets and reads HTML on the session clipboard; logoff. Lab only (ICA_ALLOW_ANY_RESOURCE=1).
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("htmlprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let htmlApp = testApp(args.first ?? "Command Prompt", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "htmlprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == htmlApp.resource }) else { fail("no resource named \(htmlApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runHTMLClipProbe(ica: ica, app: htmlApp)
    } catch {
        fail("\(error)")
    }

case "tzprobe":
    // icactl tzprobe [resource] — the client time zone in the session (docs/30 §4.4, TZProbe.swift): caps 0x08/0x26 with
    // this process's zone (TZ=… for another), tz-show.ps1 in the lab's Command Prompt reports the session's zone over the
    // clipboard; logoff. ICA_TZPROBE_EXPECT=client|server, ICA_TZPROBE_SEND=0. Lab only (ICA_ALLOW_ANY_RESOURCE=1).
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("tzprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let tzApp = testApp(args.first ?? "Command Prompt", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "tzprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == tzApp.resource }) else { fail("no resource named \(tzApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runTZProbe(ica: ica, app: tzApp)
    } catch {
        fail("\(error)")
    }

case "policyprobe":
    // icactl policyprobe [resource] — which redirections the host opens for this user (backlog 1.9, PolicyProbe.swift):
    // clipboard, drives (empty read-only folder), printers, audio playback announced; no input; logoff. Lab only
    // (ICA_ALLOW_ANY_RESOURCE=1, default "Notepad"). ICA_POLICYPROBE_EXPECT=on|off makes it a pass/fail check.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("policyprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let probeApp = testApp(args.first ?? "Notepad", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "policyprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == probeApp.resource }) else { fail("no resource named \(probeApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runPolicyProbe(ica: ica, app: probeApp)
    } catch {
        fail("\(error)")
    }

case "audioprobe":
    // icactl audioprobe [resource] — audio playback (and with ICA_AUDIOPROBE_MIC=1 the microphone) end to end in the lab's
    // "Command Prompt" (backlog 1.6, AudioProbe.swift): PowerShell plays a 1 kHz WAV (and records our 440 Hz capture
    // tone and plays it back); the decoded audio is checked for the tones. Lab only.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("audioprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let audioApp = testApp(args.first ?? "Command Prompt", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "audioprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == audioApp.resource }) else { fail("no resource named \(audioApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runAudioProbe(ica: ica, app: audioApp)
    } catch {
        fail("\(error)")
    }

case "camprobe":
    // icactl camprobe [resource] — HDX webcam redirection end to end in the lab's "Command Prompt" (backlog 1.10,
    // CamProbe.swift): the synthetic test pattern only (never a camera); the VDA checker cam-grab.ps1 opens the HDX
    // camera with 32-bit VLC for 6 s. Lab only.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("camprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let camApp = testApp(args.first ?? "Command Prompt", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "camprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == camApp.resource }) else { fail("no resource named \(camApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runCamProbe(ica: ica, app: camApp)
    } catch {
        fail("\(error)")
    }

case "chromaprobe":
    // icactl chromaprobe [seconds] [noise|scroll] — 4:2:0 vs 4:4:4 H.264 on moving content (backlog 1.4, ChromaProbe.swift): mac-D's
    // noise window in the lab's "Command Prompt"; chroma inside vs across 2×2 blocks; logoff. Lab only.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("chromaprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let chromaSeconds = args.first.flatMap(Int.init) ?? 24
    let chromaPattern = args.dropFirst().first ?? "noise"   // noise | scroll (scripts/vda/edt-noise.ps1)
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == "Command Prompt" }) else { fail("no resource named Command Prompt") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runChromaProbe(ica: ica, seconds: chromaSeconds, pattern: chromaPattern)
    } catch {
        fail("\(error)")
    }

case "renderprobe":
    // icactl renderprobe [resource] — H.264 vs Thinwire rendering in a lab Paint (backlog 1.4, RenderProbe.swift): the
    // test pattern pasted, found in the framebuffer and compared; bytes and CPU per full redraw; logoff. Lab only.
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("renderprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let renderApp = testApp(args.first ?? "Paint", builtIn: TestApp(resource: "Paint ABC", executables: ["mspaint.exe"]), command: "renderprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == renderApp.resource }) else { fail("no resource named \(renderApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runRenderProbe(ica: ica, app: renderApp)
    } catch {
        fail("\(error)")
    }

case "typeprobe":
    // icactl typeprobe [resource] — typing latency in a lab Notepad (backlog 1.7, TypeProbe.swift): key → first
    // non-caret screen update; median/p90/max; logoff. Lab only (ICA_ALLOW_ANY_RESOURCE=1, default "Notepad").
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else { fail("typeprobe needs ICA_ALLOW_ANY_RESOURCE=1 (lab)") }
    let typeApp = testApp(args.first ?? "Notepad", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "typeprobe")
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == typeApp.resource }) else { fail("no resource named \(typeApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runTypeProbe(ica: ica, app: typeApp)
    } catch {
        fail("\(error)")
    }

case "printtest":
    // icactl printtest [resource] — client printing test, Notepad only (docs/97 §10 L1–L5): announces the PDF-mode
    // CTXCPM module and logs every host command. In a session this run logged on itself: types a test line in
    // Notepad, Ctrl+P, saves a framebuffer screenshot of the print dialog to .session/printtest-dialog.png; only
    // with ICA_PRINTTEST_CONFIRM=1 and .session/printtest-confirm-<runid> created after that screenshot (the run id is
    // logged) presses Enter and saves the job to .session/printtest.pdf, otherwise Esc. No Ctrl+P at all unless the
    // host sent an ENUM and a *PDF* printer/driver name over CTXCPM (PrintTestGate). Never saves the document.
    // Lab (D114): `printtest WordPad` with ICA_ALLOW_ANY_RESOURCE=1; ICA_PRINTTEST_CONFIRM=lab confirms by itself after the
    // screenshot, only against a direct store.
    let printApp = testApp(args.first ?? "Notepad", builtIn: TestApp(resource: "Notepad", executables: ["notepad.exe"]), command: "printtest")
    let confirmValue = ProcessInfo.processInfo.environment["ICA_PRINTTEST_CONFIRM"]
    let labConfirm = PrintTestGate.labAutoConfirm(confirmValue: confirmValue, directStore: storeFront != nil)
    if confirmValue == "lab", !labConfirm { fail("ICA_PRINTTEST_CONFIRM=lab only against a direct (lab) store") }
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == printApp.resource }) else { fail("no resource named \(printApp.resource)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runPrintTest(ica: ica, confirm: confirmValue == "1" || labConfirm, labConfirm: labConfirm, app: printApp)
    } catch {
        fail("\(error)")
    }

case "audiotest":
    // icactl audiotest [resource] — client audio test, Notepad only (docs/98 §14 L1–L5, §13): announces the
    // 55-byte CTXCAM module (playback only, caps 0x10; the microphone is never opened) and logs everything on
    // ch 19: INIT, the credits we send, the host's format list and our reply. In a session this run logged on
    // itself it makes Notepad play the "cannot find" sound with keys only (Ctrl+F, "zzqxj", Enter, then Esc,
    // Esc) and writes the decoded audio to .session/audiotest.wav. Plays nothing aloud unless
    // ICA_AUDIOTEST_PLAY=1. Never saves the document; logs off only its own fresh session.
    // "Sound ABC" / "Sound XYZ" (the Windows Sound control panel): screenshot of its window to
    // .session/audiotest-sound-0.png; only with ICA_AUDIOTEST_KEYS (e.g. "ctrl+tab,tab,alt+t") exactly those keys,
    // 1.5 s apart, a screenshot after each (-<n>.png). No other input; Enter/Space only if written in the sequence.
    let name = args.first ?? "Notepad"
    let soundApps = ["Sound ABC", "Sound XYZ"]
    guard name == "Notepad" || soundApps.contains(name) else {
        fail("audiotest is limited to \"Notepad\", \"Sound ABC\" and \"Sound XYZ\"")
    }
    let keysText = soundApps.contains(name) ? ProcessInfo.processInfo.environment["ICA_AUDIOTEST_KEYS"] : nil
    if !soundApps.contains(name), ProcessInfo.processInfo.environment["ICA_AUDIOTEST_KEYS"] != nil {
        fail("ICA_AUDIOTEST_KEYS applies only to the Sound apps")
    }
    let store = storeClient()
    do {
        // Validate the sequence before anything is launched (layout-independent check; the real parse uses the
        // session's layout below).
        if let keysText { _ = try AudioTestKeys.parse(keysText, keyboardLayout: 0x0409) }
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        let keys = try keysText.map { try AudioTestKeys.parse($0, keyboardLayout: WDLogon(ica: ica).keyboardLayout) }
        try await runAudioTest(ica: ica, play: ProcessInfo.processInfo.environment["ICA_AUDIOTEST_PLAY"] == "1",
                               soundApp: soundApps.contains(name) ? name : nil, keys: keys)
    } catch {
        fail("\(error)")
    }

case "camtest":
    // icactl camtest [resource] — webcam channel test, "Notepad" or "Sound ABC" only (docs/98b §14 L1–L2, §13): announces
    // the 50-byte CTXMM module and logs everything on ch 18 (BIND_REQUEST capability list, our BIND_RESPONSE,
    // BIND_COMMIT, any CREATE_CONTEXT/CONTROL). Frames come only from the synthetic test pattern: icactl has no camera
    // path. Sends no input at all. Before connecting it encodes a few pattern frames offline (VideoToolbox, Annex B
    // check). The synthetic H.264 stream goes to .session/camtest.h264. Logs off only its own fresh session.
    let name = args.first ?? "Notepad"
    guard ["Notepad", "Sound ABC"].contains(name) else { fail("camtest is limited to \"Notepad\" and \"Sound ABC\"") }
    if let v = ProcessInfo.processInfo.environment["ICA_WEBCAM_SOURCE"], v.lowercased() != "synthetic" {
        fail("icactl has no camera path: ICA_WEBCAM_SOURCE may only be \"synthetic\"")
    }
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let ica = ICAFile(text: try await testLaunchICA(store, resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runCamTest(ica: ica, resource: name)
    } catch {
        fail("\(error)")
    }

case "sharetest":
    // icactl sharetest — session sharing test (docs/55 §11 items 1–3): "Notepad" with CTXCTL announced, in a session
    // this run logs on itself; then, if both ICA files share endpoint, TWIMode and SessionsharingKey (equality logged,
    // never the key), "Calculator" is started inside that session over CTXCTL 0x03. The second ICA file is only read,
    // never connected (its tickets just expire). Logs the handshake, the request bytes, the status and the new app's
    // window. No input. Logs off only its own fresh session; a reconnect is only disconnected and nothing is launched.
    guard args.isEmpty else { fail("sharetest takes no arguments (Notepad, then Calculator)") }
    let store = storeClient()
    do {
        let resources = try await store.resources()
        guard let first = resources.first(where: { $0.name == "Notepad" }) else { fail("no resource named Notepad") }
        guard let second = resources.first(where: { $0.name == "Calculator" }) else { fail("no resource named Calculator") }
        guard let ica = ICAFile(text: try await store.launchICA(first)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        try await runShareTest(ica: ica) {
            let text = try await store.launchICA(second)
            try? http.saveCookies(to: cookiePath)
            return ICAFile(text: text)
        }
    } catch {
        fail("\(error)")
    }

case "launch-after-idle":
    // icactl launch-after-idle <minutes> [resource] [--first list|launch] [--polls N] [--hold S] — an expired sign-in
    // renewed silently, once, for concurrent requests (docs/10 D.6.8; IdleLaunchTest.swift).
    await runLaunchAfterIdle(args)

case "gateway-keepalive-probe":
    // icactl gateway-keepalive-probe <interval-min> <max-min> — absolute or idle gateway timeout (docs/10 D.6.9).
    await runGatewayKeepAliveProbe(args)

case "keepalive-check":
    // icactl keepalive-check <interval-s> <wait-s> session|none [resource] — lab check of the session keep-alive (D.6.9).
    await runKeepAliveCheck(args)

case "sessions":
    // icactl sessions list|probe|disconnect|logoff|reconnect|disconnect-device|logoff-device (docs/90)
    await sessionsCommand(args)

case "resources":
    // icactl resources [filter] — read-only store resource list (names, optionally filtered, case-insensitive).
    let filter = args.first?.lowercased()
    let store = storeClient()
    do {
        let resources = try await store.resources()
        let names = resources.map(\.name).filter { filter == nil || $0.lowercased().contains(filter!) }.sorted()
        print("\(names.count) of \(resources.count) resources")
        names.forEach { print("  \($0)") }
    } catch {
        fail("\(error)")
    }

case "relay-decode":
    // icactl relay-decode <dir> — offline decode of a scripts/cgp-relay.py recording (see RelayDecode.swift).
    guard let dir = args.first else { fail("usage: icactl relay-decode <dir>") }
    relayDecode(dir)

case "pcap-decode":
    // icactl pcap-decode <capture.pcap(ng)> [outdir] — TCP 1494/2598 reassembled and decoded per connection as
    // relay-decode does, UDP listed with timing (see PcapDecode.swift).
    guard let file = args.first else { fail("usage: icactl pcap-decode <capture.pcapng> [outdir]") }
    pcapDecode(file, outdir: args.count > 1 ? args[1] : nil)

case "relay-modules":
    // icactl relay-modules <wd-C.log> <out> — the stock client's INIT_RESPONSE modules from a relay-decode log as an
    // ICA_STOCK_MODULES file (docs/76 §7.14). The UI module (it carries the recorded session's logon ticket) is written
    // as the placeholder line `UI`, never as bytes. Private: write it under .session/ only.
    guard args.count == 2 else { fail("usage: icactl relay-modules <wd-C.log> <out>") }
    guard let log = try? String(contentsOfFile: args[0], encoding: .utf8) else { fail("cannot read \(args[0])") }
    var recorded: [[UInt8]] = []
    for line in log.split(separator: "\n") where line.hasPrefix("HS type 0x01 ") {
        let fields = line.split(separator: " ")
        guard fields.count == 6, let bytes = GDTEngine.parseHex(String(fields[5])) else { fail("bad HS line: \(line.prefix(40))") }
        recorded.append(bytes)
    }
    let text = WDStockReplay.fileText(modules: recorded, comment: "stock INIT_RESPONSE modules from \(args[0]) (private; UI = our own UI module)")
    let replay: WDStockReplay
    do { replay = try WDStockReplay.parse(text) } catch { fail("recorded module list does not parse: \(error)") }
    FileManager.default.createFile(atPath: args[1], contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
    print("\(replay.slots.count) slots (\(replay.modules.count) modules + UI) → \(args[1])")
    for slot in replay.slots {
        if case .module(let m) = slot { print("  \(replay.key(of: m)) \(m.count) B") } else { print("  UI (ours)") }
    }
    if let wd = replay.wdLayout {
        print("  WD: powers \(wd.reducerPower)/\(wd.expanderPower), max reducer \(wd.maxReducerVersion), product \(wd.productID), caps " +
              wd.capabilities.map { String(format: "0x%02x", $0.id) + "[\($0.body.count + 4)]" }.joined(separator: " "))
        print("  bind: " + wd.bindTable.map { "\(WDModuleOverride.key($0.name))=\($0.number)" }.joined(separator: " "))
    }

case "cookies":
    print(http.cookieNames.joined(separator: "\n"))

case "native":
    // icactl native discover|list|launch <name>|keys — Store Services API through the gateway (docs/15).
    // Needs a gateway logon with the same User-Agent (ICA_STORE_MODE=native icactl login). Never prints tokens.
    let sub = args.isEmpty ? "discover" : args.removeFirst()
    let store = nativeStoreClient()
    do {
        switch sub {
        case "discover":
            let urls = try await store.discover()
            print("store \(store.storePath ?? "?")  (User-Agent \(http.userAgent == nil ? "system default" : "set"))")
            print("discovery URLs (paths):")
            urls.forEach { print("  \($0.path)") }
            print("endpoints (\(store.endpoints.count)):")
            store.endpoints.sorted { $0.key < $1.key }.forEach { print("  \($0.key)  \($0.value.path)") }
            print("auth: protocol \(store.lastProtocol ?? "none needed"); offered \(store.offeredProtocols.joined(separator: ", "))")
        case "list":
            let resources = try await store.resources()
            for resource in resources.sorted(by: { $0.title < $1.title }) {
                print(resource.title + (resource.enabled ? "" : " (disabled)")
                    + (resource.clientTypes.isEmpty ? "" : " [\(resource.clientTypes.joined(separator: ","))]"))
            }
            print("\(resources.count) resources; auth protocol \(store.lastProtocol ?? "?")")
        case "launch":
            // Saves .session/last-native.ica (0600) without connecting, like `icactl launch` (D3c).
            guard let name = args.first else { fail("usage: icactl native launch <resource name>") }
            let resources = try await store.resources()
            guard let resource = resources.first(where: { $0.title == name })
                ?? resources.first(where: { $0.title.localizedCaseInsensitiveContains(name) }) else { fail("no resource named \(name)") }
            let text = try await store.launchICA(resource)
            saveICA(text, as: "last-native\(hostSuffix).ica")
            print("saved .session/last-native.ica for \(resource.title)")
            print(ICAFile(text: text)?.redactedDescription ?? "(not an ICA file)")
        case "keys":
            // Offline: key names of the last web (.session/last.ica) and native (.session/last-native.ica) files.
            func load(_ file: String) -> ICAFile {
                let path = sessionDir.appendingPathComponent(file).path
                guard let text = try? String(contentsOfFile: path, encoding: .utf8), let ica = ICAFile(text: text) else {
                    fail("no ICA file at .session/\(file)")
                }
                return ica
            }
            ICAKeyDiff.lines(web: load("last\(hostSuffix).ica"), native: load("last-native\(hostSuffix).ica")).forEach { print($0) }
        default:
            fail("usage: icactl native discover|list|launch <name>|keys")
        }
        try http.saveCookies(to: cookiePath)
    } catch {
        fail("\(error)")
    }

default:
    print("""
    usage:
      icactl signout [--verify]          end the store and gateway sessions at the servers, delete the jar; --verify:
                                         the old cookies must be refused afterwards (security review L-04)
      icactl login                       nFactor logon at the gateway, saves cookies in .session/; with
                                         CITRIX_STOREFRONT_URL (no gateway, docs/16): explicit logon at the store
                                         (CITRIX_USERNAME, CITRIX_PASSWORD, CITRIX_DOMAIN); http:// allowed for a lab
      icactl req GET|POST <path> [k=v]   request with saved cookies (bodies redacted)
      icactl cookies                     list saved cookie names
      icactl session [resource]          launch, logon, capture to .session/last/ (ICA_CAPTURE_REPLAY=1: .session/replay/), log off
      icactl droptest [resource]         session with one link drop after ICA_TEST_DROP_AFTER s and a CGP resume
      icactl cliptest [resource]         clipboard test in "Notepad" (Notepad): paste in, copy out, never saves
                                         (ICA_CLIP_VERSION=4: answer v4 and trace CTXCLIP to .session/clipfiles/;
                                         ICA_CLIPTEST_MIXED=1: offer text + HTML + RTF in one list)
      icactl cliptest-rich html|rtf|image [resource]  HTML/RTF in "Word 2016 - TEST", an image in "Paint ABC": paste
                                         in, copy out, compare; fresh logon only, never saves (ICA_CLIPRICH_START_KEYS=…)
      icactl cliptest-word [cases]       "Microsoft Word ABC", one blank document: text, rtf, image (RTFD → RTF \\pict and
                                         back as RTFD), html-image (data URI, informational); Ctrl+A/V/C only, logoff
      icactl fetch-file "Explorer Citrix ABC" 'H:\\dir\\file' [destDir] [--max-mb N] [--stall S]
                                         [--select-all: Ctrl+A in the folder instead of typing the name]
                                         copy one file from the session to destDir (default ~/Downloads/citrix-lab)
                                         over CTXGDT: fresh logon only (refused while an ABC session exists), input
                                         Ctrl+L, folder, Enter, file name, Ctrl+C only; exactly that one file or
                                         nothing; size + SHA-256; logoff (ICA_GDT_READSIZE=N)
      icactl cliptest-files [resource]   clipboard files in "Explorer Citrix ABC": paste 2 files into a new %TEMP% folder,
                                         copy them back (SHA-256), delete only that folder, log off (fresh logon only)
                                         (ICA_GDT=1: also announce CTXGDT, log host GDT writes to .session/gdt/;
                                         ICA_GDT_ECHO_INIT=1|inc|inc@N|hex:…, ICA_GDT_HELLO=<hex>, ICA_GDT_VERSION=N|L-H,
                                         ICA_GDT_VDDATA=<hex>, ICA_WD_HT=1, ICA_CLIP_REPLY_WORD2/_TAIL, ICA_CTXCTL=1,
                                         ICA_CTL_ACCEPT=09[,..], ICA_GDT_CDM=1, ICA_STUB_VCS=NAME[:l-h],..,
                                         ICA_STOCK_VCS=1, ICA_WD_PRODUCT=N, ICA_WD_TAIL=<hex>,
                                         ICA_GDT_MAXPACKET=N, ICA_WD_CREDVER=N, ICA_WD_EUKS=V[:M];
                                         ICA_STOCK_MODULES=<file>, ICA_STOCK_OURS=KEY,.., ICA_STOCK_UI=stock,
                                         ICA_STOCK_COMPRESS=0, ICA_STOCK_DROPCAPS=id,.., ICA_STUB_REPLY=NAME:hex,..,
                                         ICA_NO_INPUT=1; with ICA_GDT=1 the files go over CTXGDT both ways,
                                         ICA_GDT_FILES=0 = log only, ICA_GDT_READSIZE=N; docs/76 §6-7, §7.17)
      icactl relay-modules <wd-C.log> <out>  recorded stock INIT_RESPONSE modules as an ICA_STOCK_MODULES file
                                         (UI module never written; keep the file in .session/)
                                         (ICA_STORE_MODE=native: launch through the native store API, docs/15)
      icactl native discover|list        native Store Services API through the gateway (docs/15); log on first with
                                         ICA_STORE_MODE=native icactl login (native User-Agent; setclient as for web)
      icactl native launch <name>        native launch, saves .session/last-native.ica (no connect)
      icactl native keys                 offline key-name diff .session/last.ica (web) vs last-native.ica
                                         ICA_NATIVE_STORE=/Citrix/<Store>/, ICA_NATIVE_LAUNCHER=<s> (launcher param),
                                         ICA_NATIVE_TRACE=1 (token-flow trace: paths, realms, reasons)
    ICA_GATEWAY_UA=<string>              User-Agent for all gateway and store requests of the run
    ICA_SKIP_SETCLIENT=1                 login: skip /cgi/setclient?wica (native mode needs it too, docs/15 §1.1)
      icactl cdmtest                     drive mapping test in "Notepad": temp folder as M:, Notepad opens a file
                                         from it (ICA_CDMTEST_SAVE=1: also Save As into it); fresh session only
      icactl cdmtest-explorer [resource] drive mapping in a lab Explorer ("File Explorer"): temp folder as M:, list, copy
                                         a file inside it, mkdir, delete both, links leading outside; Mac-side checks
      icactl audioprobe [resource]       lab: PowerShell plays a 1 kHz WAV (ICA_AUDIOPROBE_MIC=1: records our 440 Hz capture
                                         tone and plays it back); the decoded audio is checked for the tones
      icactl renderprobe [resource]      lab: test pattern pasted into Paint, compared in the framebuffer; bytes/CPU per redraw
      icactl typeprobe [resource]        lab: typing latency in Notepad (key → first non-caret update), median/p90/max
      icactl policyprobe [resource]      lab: which redirections the host opens (clipboard, drives, printers, audio), no
                                         input, logoff; ICA_POLICYPROBE_EXPECT=on|off for pass/fail
      icactl printtest [resource]        printing test in "Notepad": host commands, Ctrl+P, dialog screenshot to
                                         .session/printtest-dialog.png, then Esc; ICA_PRINTTEST_CONFIRM=1: Enter only once
                                         .session/printtest-confirm-<runid> appears (120 s), job to .session/printtest.pdf;
                                         lab: a lab app (WordPad) and ICA_PRINTTEST_CONFIRM=lab (direct store only)
      icactl audiotest [resource]        audio test in "Notepad": CTXCAM log (INIT, credits, formats), Notepad's
                                         "cannot find" sound via keys, decoded audio to .session/audiotest.wav; never
                                         opens the microphone; ICA_AUDIOTEST_PLAY=1 also plays it aloud
                                         "Sound ABC"/"Sound XYZ": window screenshot .session/audiotest-sound-0.png; keys
                                         only from ICA_AUDIOTEST_KEYS="ctrl+tab,tab,alt+t" (1.5 s apart, screenshot each)
                                         ICA_AUDIOTEST_MIC=tone: also announce the capture device, fed by a 440 Hz sine
      icactl camprobe [resource]         lab: HDX webcam end to end in "Command Prompt" with the synthetic test pattern; the
                                         VDA checker cam-grab.ps1 (32-bit VLC) grabs 6 s; ch 18 log, §13 verdict, logoff
      icactl tzprobe [resource]          lab: the client time zone in the session (caps 0x08/0x26, TZ=… for another zone);
                                         tz-show.ps1 in "Command Prompt" reports the session's zone; PASS/FAIL; logoff
      icactl camtest [resource]          webcam channel test in "Notepad" or "Sound ABC": CTXMM module, BIND exchange,
                                         contexts on ch 18 (ICA_CAMTEST_OBSERVE s after connect, default 90); no input;
                                         synthetic test pattern only (never the camera), H.264 to .session/camtest.h264
                                         ICA_CAMTEST_VERSIONS=3/3: the §13 W6 module-version variant
      icactl sharetest                   session sharing: "Notepad" with CTXCTL (fresh logon), then "Calculator"
                                         started in that session over CTXCTL if the keys match; no input; logs the
                                         handshake, request bytes, status and the new window; logs off only its session
      icactl sessions list [--names]     store sessions (Sessions/List + ListAvailable), read-only; ids as fingerprints
      icactl sessions probe              read-only live checks of docs/90 §11 items 1, 2, 4–7 (keys, counts, states)
      icactl sessions disconnect <id>    Sessions/DisconnectSessions; only sessions whose apps are all test resources
      icactl sessions logoff <id>        Sessions/LogOffSessions; same gate
      icactl sessions reconnect <id>     launch the session's ListAvailable entry (excludeActive) and run it like `session`
      icactl sessions disconnect-device  device-wide Sessions/Disconnect (ICA_ALLOW_DEVICE_WIDE=1, every session of
      icactl sessions logoff-device        this device must be a test session); …/Logoff likewise

    ICA_TEST_RESOURCES=<name>[,<name>]   apps the sessions commands may act on: "Calculator,Notepad"; another
                                         list only together with ICA_ALLOW_ANY_RESOURCE=1
    ICA_ALLOW_ANY_RESOURCE=1             also: cliptest, cliptest-rich and cliptest-files take a lab app of
                                         lab/apps.conf (ICA_LAB_APPS=<file>) as [resource] (D110)
    ICA_NO_STORE_ATTEST=1                test launches: skip the Sessions/List check before the launch, so only the
                                         timing rule tells a fresh logon from a reconnect (D110)
    ICA_SESSION_END=disconnect           session/droptest/reconnect: end with CGP FINISH (disconnect), never log off
    ICA_TEST_EARLY_LED=1                 session: SET_LED right behind INIT_CONNECT_RESPONSE (early-drop A/B test)

    ICA_LOGOFF_IF_ONLY=<exe>[,<exe>]     session: also log off a reconnected session, but only if every window
                                         seen belongs to one of these executables (or logonui.exe/cmd.exe)
    """)
}

// MARK: - Session command

/// Saves every payload of one channel to <dir>/ch<N>-<seq>.bin (0600, first `limit`).
final class ChannelCapture {
    let number: UInt8
    let name: String
    let dir: URL
    var writes = 0
    var bytes = 0
    var saved = 0
    let limit = 300

    init(number: UInt8, name: String, dir: URL) {
        self.number = number
        self.name = name
        self.dir = dir
    }

    func record(_ data: [UInt8]) {
        if writes == 0 {
            // First payload of this run: drop this channel's files from an earlier run.
            let prefix = "ch\(number)-"
            for file in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            where file.hasPrefix(prefix) && file.hasSuffix(".bin") {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
            }
        }
        writes += 1
        bytes += data.count
        if saved < limit {
            saved += 1
            let path = dir.appendingPathComponent(String(format: "ch%d-%04d.bin", number, saved)).path
            FileManager.default.createFile(atPath: path, contents: Data(data), attributes: [.posixPermissions: 0o600])
        }
    }
}

/// Session-info tags whose values are safe to print (server/VDA identity, not user or session secrets).
/// (Statics, not globals: top-level globals declared below the command switch are not yet initialised.)
enum SessionTags { static let printable: Set<String> = ["CTXSRVR", "CTXVERS", "CTXTYPE", "CTXDG00", "CTXDG01", "CTXDG02", "CTXDG03", "CTXDG04"] }

enum Clock { static let start = Date() }
/// Log line with seconds since the first log line.
func say(_ text: String) { print(String(format: "%6.2f ", Date().timeIntervalSince(Clock.start)) + text) }

func hexLine(_ bytes: [UInt8], limit: Int = 48) -> String {
    bytes.prefix(limit).map { String(format: "%02x", $0) }.joined(separator: " ") + (bytes.count > limit ? " … (\(bytes.count)B)" : "")
}

func runSession(ica: ICAFile, seconds: Double, dropAfter: Double? = nil, captureDir: URL) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    if ProcessInfo.processInfo.environment["ICA_CREDS_IN_UI"] == "1" { config.policy.credentialRequest = false }
    if let flags = ProcessInfo.processInfo.environment["ICA_REDUCER_FLAGS"].flatMap({ UInt16($0, radix: 16) }) {
        config.policy.reducerFlags = flags
    }
    let width = Int(ProcessInfo.processInfo.environment["ICA_WIDTH"] ?? "") ?? 1920
    let height = Int(ProcessInfo.processInfo.environment["ICA_HEIGHT"] ?? "") ?? 1080
    config.display = WDDisplay(width: width, height: height)
    // docs/90 §11 item 3: key only, never the value.
    say("ICA file: ClientName key \(ica["ClientName"].map { $0.isEmpty ? "empty" : "present" } ?? "absent")")
    let session = try ICASession(ica: ica, configuration: config)
    if let dropAfter { session.transport.testDropAfter = dropAfter }
    let seamless = session.seamless
    let thinwire = session.thinwire

    var windowLines: [String] = []
    // ICA_LOGOFF_IF_ONLY (guarded logoff of a reconnect): every window's process id and app key, and
    // when the host last (re-)enumerated its windows: a TWI host init, or a PAUSE/RESUME that was really
    // sent (ICASession.lastPauseResumeSent). Session queue only.
    let guardList = ProcessInfo.processInfo.environment["ICA_LOGOFF_IF_ONLY"].map(GuardedLogoff.parseList)
    var windowsSeen = SeenWindows()
    var lastHostInit: Date?
    // Log off only a session this run logged on itself; a reconnect (maybe the user's own session,
    // shared by the store) is only disconnected (same rule as ICAViewer, D18/D20).
    var logon = newLogonDetector()
    func logonVerdict(_ gap: TimeInterval?, _ what: String) {
        guard let gap else { return }
        say(freshVerdict(logon, gap, what))
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady(let host):
            lastHostInit = Date()
            say("TWI host init: flags 0x\(String(host.flags.rawValue, radix: 16))")
            logonVerdict(logon.hostInit(), "host init")
        case .seamlessStateChanged(let active): say("TWI seamless active: \(active)")
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            let line = "window \(w.id) \(w.kind) \"\(w.title)\" \(w.windowRect.width)x\(w.windowRect.height)"
            windowLines.append(line)
            say("TWI " + line)
        case .windowRemoved(let w): say("TWI window \(w.id) removed")
        case .windowChanged(let w, _): windowsSeen.note(w)
        default: break
        }
    }
    var frames = 0
    thinwire.log = { say($0) }
    session.onThinwireInit = { info in
        say("Thinwire INIT \(info.width)x\(info.height) profile \(info.profile)")
        logonVerdict(logon.thinwireInit(), "Thinwire INIT")
    }
    thinwire.onUpdate = { _ in frames += 1 }
    let captures = [ChannelCapture(number: 9, name: "CTXTW", dir: captureDir), ChannelCapture(number: 12, name: "CTXTWI", dir: captureDir)]

    var packetCounts: [String: (count: Int, bytes: Int)] = [:]
    var dropped: [UInt8: Int] = [:]
    var keepalives = 0
    var connectedAt: Date?
    var terminateReason: UInt8?
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .cgpBound(let caps): say("← CGP bind response: \(caps.map(\.description).joined(separator: ", "))")
        case .channelOpened(let status): say("← CGP channel open: status \(status)")
        case .detect: say("← ICA detect, replied")
        case .keepalive(let raw):
            keepalives += 1
            if keepalives == 1 { say("← CGP keepalive [\(hexLine([UInt8](raw)))] (further ones counted)") }
        case .closed(let reason): say("session closed: \(reason)")
        case .suspended(let info):
            let s = session.transport.status
            say("CGP suspended: \(info.reason); deadline in \(Int(info.deadline.timeIntervalSinceNow)) s, dimming \(info.dimming.map(String.init) ?? "-"); " +
                "sent \(s.sent), acked \(s.acknowledged), queue \(s.queued) packets / \(s.queuedBytes) B, received sequenced \(s.receivedSequenced)")
        case .resuming(let attempt): say("CGP resume attempt \(attempt)")
        case .resumed(let r):
            let s = session.transport.status
            say("CGP resumed: nextSeq sent \(r.sentNextSeq), received \(r.serverNextSeq); queue \(r.queueBefore) → dropped \(r.dropped), " +
                "retransmitted \(r.retransmitted); now sent \(s.sent), acked \(s.acknowledged), queue \(s.queued), ack overrun \(s.ackOverrun)")
            say("   check §3.12.12 #4: server nextSeq \(r.serverNextSeq) vs our sent+1 before retransmit \(s.sent + 1) (equal when nothing was lost)")
        case .gaveUp(let g):
            say("CGP gave up: \(g.message) (\(g.cause)); relaunch \(g.offerRelaunch ? "offered" : "not offered")" +
                (g.relaunchNotBefore.map { ", not before \(Int($0.timeIntervalSinceNow)) s" } ?? ""))
        case .wd(let e):
            switch e {
            case .initRequest(let r):
                say("← INIT_REQUEST level \(r.level), \(r.capabilities.count) caps, host OS \(r.hostOS.map(String.init) ?? "?"), wheel \(r.extendedMouse)")
                for cap in r.capabilities { say("     " + cap.description) }
            case .initResponseSent(let modules, let negotiated):
                say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
                say("     negotiated: \(negotiated.map(\.description).joined(separator: ", "))")
            case .initConnect(let remaining, let moduleClass, let payload):
                // Hex only for WD/PD/VD modules; other classes may echo client data.
                let shown = [2, 3, 4].contains(moduleClass) ? " [\(hexLine(payload, limit: 40))]" : " (\(payload.count)B)"
                say("← INIT_CONNECT remaining \(remaining) class \(moduleClass)" + shown)
                let path = captureDir.appendingPathComponent("initconnect-\(remaining).bin").path
                FileManager.default.createFile(atPath: path, contents: Data(payload), attributes: [.posixPermissions: 0o600])
            case .connected(let version, let rp, let ep, let caps):
                connectedAt = Date()
                if ProcessInfo.processInfo.environment["ICA_TEST_EARLY_LED"] == "1" {
                    // A/B test (notes/early-drop-analysis.md H1): SET_LED right behind INIT_CONNECT_RESPONSE,
                    // as the old viewer did. Inline on the session queue, so it shares the flush.
                    session.send { wd, _ in wd.setLED(0x20) }
                    say("led: sent right after INIT_CONNECT_RESPONSE (ICA_TEST_EARLY_LED=1)")
                }
                say("→ INIT_CONNECT_RESPONSE; connected (reducer v\(version), powers \(rp)/\(ep)); final caps: \(caps.map(\.description).joined(separator: ", "))")
            case .encryption(let mode): say("encryption established: \(mode)")
            case .sessionInfo(let tag, let value):
                if SessionTags.printable.contains(tag) {
                    let text = String(decoding: value.filter { $0 != 0 }, as: UTF8.self)
                    say("← session info \(tag) = \(text)")
                } else {
                    say("← session info \(tag) (\(value.count)B, not shown)")
                }
            case .credentialRequest(let answered): say("← credential request 0x44; answered: \(answered) (strings not shown)")
            case .setLED(let mask): say("← LED 0x\(String(mask, radix: 16))")
            case .mousePosition(let x, let y): say("← mouse position \(x),\(y)")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason); acked")
            case .acrCookie(let length): say("← ACR cookie (0x41 sub 1): \(length) B stored in memory (not shown)")
            case .acrQuery(let length): say("← ACR query (0x41 sub 2) → answered with the stored cookie (\(length) B, not shown)")
            case .acrOther(let sub, let length): say("← 0x41 sub \(sub) (\(length) B, not shown)")
            case .packet(let p):
                if let ch = p.channel, let capture = captures.first(where: { $0.number == ch }) { capture.record(p.payload) }
                let key = p.channel.map { "VC ch\($0)" } ?? WDPacketType.name(p.type)
                packetCounts[key, default: (0, 0)].count += 1
                packetCounts[key, default: (0, 0)].bytes += p.payload.count
                if p.channel == nil, ![0x00, 0x02, 0x05, 0x3B, 0x44, 0x3F].contains(p.type), packetCounts[key]!.count <= 3 {
                    say("← \(key) (\(p.payload.count)B)")
                }
            case .droppedChannelData(let channel, let bytes): dropped[channel, default: 0] += bytes
            case .failure(let text): say("WD failure: \(text)")
            }
        }
    }

    try await session.start()
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }

    var ending = "session ended before the dump time was over"
    if session.isClosed, let reason = terminateReason { ending = "ended by server before the dump time was over (TERMINATE reason \(reason))" }
    let fresh: Bool = await withCheckedContinuation { c in session.perform { c.resume(returning: logon.isFresh) } }
    var mayLogoff = fresh
    if !session.isClosed, session.isEstablished, !fresh, let guardList {
        // Reconnect: windows are re-announced after the PAUSE/RESUME; give them at least 10 s (at most 30 s more).
        let waitUntil = Date().addingTimeInterval(30)
        while !session.isClosed, Date() < waitUntil {
            let since: Date? = await withCheckedContinuation { c in
                session.perform { c.resume(returning: [lastHostInit, session.lastPauseResumeSent].compactMap { $0 }.max()) }
            }
            if let since, Date().timeIntervalSince(since) >= 10 { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        let decision: GuardedLogoff.Decision = await withCheckedContinuation { c in
            session.perform {
                c.resume(returning: GuardedLogoff.decide(allowList: guardList, windowExecutables: windowsSeen.executables(seamless.model)))
            }
        }
        switch decision {
        case .allowed(let seen):
            say("guarded logoff: allowed (windows: \(seen.joined(separator: ", ")))")
            mayLogoff = true
        case .refused(let seen):
            say("guarded logoff refused: \(seen.isEmpty ? "no window seen" : seen.joined(separator: ", "))")
        }
    }
    if !session.isClosed, ProcessInfo.processInfo.environment["ICA_SESSION_END"] == "disconnect" {
        say("ICA_SESSION_END=disconnect: disconnecting (CGP FINISH), no logoff")
        await session.close()
        ending = "disconnected (CGP FINISH, ICA_SESSION_END=disconnect)"
    } else if !session.isClosed, !session.isEstablished {
        say("session never got past the handshake: disconnecting")
        await session.close()
        ending = "disconnected before the session was established"
    } else if !session.isClosed, !mayLogoff {
        say("not a fresh logon by this run: disconnecting without logoff")
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else if !session.isClosed {
        let canLogoff: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if canLogoff {
            say("→ TWI LOGOFF")
            let logoffDeadline = Date().addingTimeInterval(25)
            while Date() < logoffDeadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
            ending = !session.isClosed ? "logoff sent, server did not end the session in 25 s"
                : terminateReason.map { "logged off (server ended the session: TERMINATE reason \($0))" } ?? "logged off (server ended the session)"
        } else {
            ending = "no TWI channel to log off; disconnect only"
        }
        if !session.isClosed { await session.close() }
    }

    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
        session.perform {
            say("\n=== summary ===")
            say("connected: \(connectedAt.map { _ in "yes" } ?? "no"), terminate reason: \(terminateReason.map(String.init) ?? "none"), CGP keepalives: \(keepalives)")
            let t = session.transport.status
            say("  CGP: resumes \(t.resumes), attempts \(t.attempts), sent \(t.sent), acked \(t.acknowledged), queue \(t.queued), " +
                "received sequenced \(t.receivedSequenced), our keepalives \(t.keepalivesSent), acks \(t.acksSent), ack overrun \(t.ackOverrun)")
            say("  received on the wire: \(t.bytesReceived) B (TLS payload, CGP included); compression offer \(config.expanderPowerOffer)")
            for (key, value) in packetCounts.sorted(by: { $0.key < $1.key }) {
                say(String(format: "  %-18@ %6d packets %9d bytes", key as NSString, value.count, value.bytes))
            }
            for (channel, bytes) in dropped.sorted(by: { $0.key < $1.key }) { say("  dropped ch\(channel): \(bytes) bytes") }
            for capture in captures {
                say("  ch\(capture.number) \(capture.name): \(capture.writes) writes, \(capture.bytes) bytes, \(capture.saved) files saved")
            }
            say("  Thinwire: \(thinwire.stats.commands) commands, \(frames) updates, \(thinwire.stats.errors) errors, \(thinwire.stats.resyncs) resyncs")
            if let fb = thinwire.framebuffer, let png = ProcessInfo.processInfo.environment["ICA_PNG"] {
                let url = URL(fileURLWithPath: png)
                if fb.writePNG(to: url) { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
            }
            say("  TWI messages: \(seamless.messageCounts.sorted { $0.key < $1.key }.map { String(format: "0x%02x×%d", $0.key, $0.value) }.joined(separator: " ")), malformed \(seamless.malformedCount)")
            for line in windowLines { say("  " + line) }
            say("early drop: \(session.earlyDrop.map(\.summary) ?? "none (established or not closed early)")")
            say("end: \(ending)")
            c.resume()
        }
    }
}

/// TWI windows seen in a run (session queue): process id and app key per window, for the guarded logoff.
struct SeenWindows {
    private var windows: [UInt32: (pid: UInt32?, appKey: String)] = [:]

    mutating func note(_ w: TWIWindow) {
        let old = windows[w.id]
        windows[w.id] = (w.processId ?? old?.pid, w.appKey)
    }

    /// Executable path per window: from the TWI process table, else an `exe:` app key; nil if unknown.
    func executables(_ model: WindowModel) -> [String?] { windows.keys.map { single($0, model) } }

    func appKey(_ id: UInt32) -> String? { windows[id]?.appKey }

    /// Executable path of one window, if known.
    func single(_ id: UInt32, _ model: WindowModel) -> String? {
        guard let entry = windows[id] else { return nil }
        if let pid = entry.pid, let p = model.processes[pid], !p.executablePath.isEmpty { return p.executablePath }
        return entry.appKey.hasPrefix("exe:") ? String(entry.appKey.dropFirst(4)) : nil
    }

    func basenames(_ model: WindowModel) -> [String] { executables(model).map { $0.map(GuardedLogoff.basename) ?? GuardedLogoff.unknown } }
}

// MARK: - Clipboard test (docs/70 §8)

/// Runs `body` on the session queue and returns its result.
func onSession<T>(_ session: ICASession, _ body: @escaping () -> T) async -> T {
    await withCheckedContinuation { c in session.perform { c.resume(returning: body()) } }
}

/// Polls `condition` (on the session queue) every 100 ms for up to `seconds`.
func waitFor(_ session: ICASession, _ seconds: Double, _ condition: @escaping () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline, !session.isClosed {
        if await onSession(session, condition) { return true }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    return await onSession(session, condition)
}

func runClipTest(ica: ICAFile, app: TestApp) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    // Umlauts, a non-BMP character and a line break: exercises UTF-16, surrogates and CRLF ↔ LF.
    let testText = "CTXCLIP-Test äöü ß € 😀\nZeile 2"
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    // E1 (docs/75 §10): ICA_CLIP_VERSION=4 answers CLIP_INIT with 4 and traces every CTXCLIP byte.
    let clipConfig = clipTestConfig()
    let trace = ClipTrace(enabled: clipConfig.traceWire, name: "cliptest")
    let session = try ICASession(ica: ica, configuration: config, clipboard: clipConfig)
    guard let clip = session.clipboard else { fail("no clipboard engine") }
    let seamless = session.seamless

    // Session-queue state.
    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var ready = false
    var namesCount = 0
    var pasteServed: Int?
    var hostText: (equal: Bool, units: Int, echo: Bool)?
    var terminateReason: UInt8?

    clip.onEvent = { event in
        if case .trace(let line) = event { return trace.write(line) }
        say("clip: \(event)")
        trace.write(event.description)
        switch event {
        case .ready: ready = true
        case .formatNames(let entries):
            namesCount = entries.count
            for e in entries { say(String(format: "clip:   name 0x%04X \"%@\" (%ld B)", e.id, e.name, e.raw.count)) }
        case .hostRequest(let format, let served, let bytes) where format == ClipboardFormat.unicodeText && served:
            pasteServed = bytes
        case .hostClipboard(let content, _, let echo):
            if let text = content.text { hostText = (text == testText, text.utf16.count, echo) }
        default: break
        }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            say("TWI host init")
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, _): windowsSeen.note(w)
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
            say("TWI window \(w.id) removed")
        default: break
        }
    }
    session.onThinwireInit = { info in
        say("Thinwire INIT \(info.width)x\(info.height)")
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .suspended(let info): say("CGP suspended: \(info.reason)")
        case .resumed: say("CGP resumed")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _): say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .connected: say("WD connected")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .droppedChannelData(let channel, let bytes): if channel == ClipboardWire.channelNumber { say("dropped clipboard data \(bytes) B") }
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    // Ctrl+<key> as scancodes (left Ctrl 0x1D). Input is dropped while suspended.
    func ctrl(_ key: UInt8) {
        session.sendInput { wd in
            wd.keyScancode(0x1D, up: false)
            wd.keyScancode(key, up: false)
            wd.keyScancode(key, up: true)
            wd.keyScancode(0x1D, up: true)
        }
    }

    try await session.start()
    let start = Date()
    let gotReady = await waitFor(session, 90) { ready }
    say(gotReady ? "clipboard channel ready" : "clipboard channel NOT ready after 90 s (no CLIP_INIT, or the module was refused)")
    // The Notepad window, in a session this run logged on itself.
    let notepad: () -> UInt32? = {
        // Notepad by executable, else by the published app's key ("app:Notepad").
        appWindows.first { app.matches(executable: windowsSeen.single($0, seamless.model), appKey: windowsSeen.appKey($0)) }
    }
    let found = await waitFor(session, max(5, 120 - Date().timeIntervalSince(start))) { logon.isFresh && notepad() != nil }
    let fresh = await onSession(session) { logon.isFresh }
    let target = await onSession(session) { notepad() }
    var steps: [String] = []
    if !fresh {
        say("not a fresh logon by this run: no input is sent (this may be an existing session)")
    } else if !gotReady || !found || target == nil {
        say("no Notepad window or no clipboard channel: no input is sent")
    } else if let target {
        say("Notepad window \(target): activating; waiting 3 s")
        let scratch = NotepadScratch(session: session, target: target)
        if try await scratch.open() {

            // (a) Mac → host: announce the test string, then paste with Ctrl+V.
            await onSession(session) { pasteServed = nil }
            say("(a) announcing the test string (\(testText.utf16.count) UTF-16 units), then Ctrl+V")
            // ICA_CLIPTEST_MIXED=1: text, HTML and RTF at once (a browser-style Mac copy; the multi-format list).
            let mixed = ProcessInfo.processInfo.environment["ICA_CLIPTEST_MIXED"] == "1"
            let offered = mixed
                ? ClipboardContent(text: testText, html: "<p><b>CTXCLIP-Test</b></p>", rtf: Data("{\\rtf1\\ansi \\b CTXCLIP-Test\\b0\\par}".utf8))
                : ClipboardContent(text: testText)
            if mixed { say("ICA_CLIPTEST_MIXED=1: offering \(offered.summary)") }
            session.clipboardAnnounce(ClipboardSnapshot(content: offered))
            try await Task.sleep(nanoseconds: 300_000_000)
            ctrl(0x2F)
            scratch.markTyped()
            let served = await waitFor(session, 8) { pasteServed != nil }
            let bytes = await onSession(session) { pasteServed }
            steps.append(served ? "paste: host fetched CF_UNICODETEXT (\(bytes ?? 0) B)" : "paste: host did NOT request CF_UNICODETEXT within 8 s")
            say(steps.last!)
            try await Task.sleep(nanoseconds: 1_500_000_000)

            // (b) Host → Mac: select all and copy; the eager fetch delivers the text.
            await onSession(session) { hostText = nil }
            say("(b) Ctrl+A, Ctrl+C")
            ctrl(0x1E)
            try await Task.sleep(nanoseconds: 300_000_000)
            ctrl(0x2E)
            _ = await waitFor(session, 10) { hostText != nil }
            if let result = await onSession(session, { hostText }) {
                steps.append("copy: host → client text \(result.equal ? "EQUALS" : "does NOT equal") the test string (\(result.units) units, expected \(testText.utf16.count))\(result.echo ? ", flagged as echo" : "")")
            } else {
                steps.append("copy: no host text within 10 s")
            }
            say(steps.last!)
            steps.append(try await scratch.clear())
            say(steps.last!)
        } else {
            steps.append("Ctrl+N: an unexpected window appeared; Esc, no further input")
            say(steps.last!)
        }
    }

    // End: log off only a fresh session (the unsaved Notepad text is discarded by the logoff; no keys are
    // sent to any "save changes?" prompt). Otherwise disconnect with CGP FINISH.
    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF")
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            let names = await onSession(session) { windowsSeen.basenames(seamless.model) }
            say("logoff did not end the session in 25 s (windows seen: \(Set(names).sorted().joined(separator: ", "))); disconnecting")
            await session.close()
            ending = sent ? "logoff sent but the session did not end (maybe a save prompt); disconnected" : "TWI not ready; disconnected"
        }
    }
    let summary = await onSession(session) { (clip.version, namesCount, clip.hostFormats) }
    say("\n=== cliptest summary ===")
    say("clipboard ready: \(gotReady), version \(summary.0), host format names: \(summary.1), last host list: \(summary.2.map { clip.label($0) })")
    say("fresh logon: \(fresh)")
    for step in steps { say("  " + step) }
    say("end: \(ending)")
    let (served, equal) = await onSession(session) { (pasteServed != nil, hostText?.equal ?? false) }
    let pass = fresh && served && equal && ending.hasPrefix("logged off")
    say("RESULT: \(pass ? "PASS" : "FAIL") cliptest: fresh \(fresh), Mac → session \(served), session → Mac equal \(equal), end: \(ending)")
}

// MARK: - Clipboard file discovery (docs/75 §10)

/// Clipboard config of the icactl clipboard tests: ICA_CLIP_VERSION (1–4, default 3; 4 also traces),
/// ICA_CLIP_TRACE=1 (trace at any version), files for `cliptest-files`.
func clipTestConfig(files: Bool = false) -> ClipboardEngine.Config {
    let env = ProcessInfo.processInfo.environment
    var c = ClipboardEngine.Config()
    if let text = env["ICA_CLIP_VERSION"] {
        guard let v = UInt16(text), (1...4).contains(v) else { fail("ICA_CLIP_VERSION must be 1…4") }
        c.maxVersion = v
    }
    c.traceWire = c.maxVersion >= 4 || env["ICA_CLIP_TRACE"] == "1" || files
    c.files = files
    // docs/76 §7.1 V5: CLIP_INIT_REPLY u16 at offset 2 and the 6-byte tail (discovery only).
    if let text = env["ICA_CLIP_REPLY_WORD2"] {
        guard let v = text.hasPrefix("0x") ? UInt16(text.dropFirst(2), radix: 16) : UInt16(text) else { fail("ICA_CLIP_REPLY_WORD2 must be a u16") }
        c.initReplyWord2 = v
    }
    if let text = env["ICA_CLIP_REPLY_TAIL"] {
        guard let bytes = GDTEngine.parseHex(text), bytes.count == 6 else { fail("ICA_CLIP_REPLY_TAIL must be 6 hex bytes") }
        c.initReplyTail = bytes
    }
    return c
}

/// Raw CTXCLIP trace file `.session/clipfiles/<name>-<run>.log` (0600). Test data only: these runs carry nothing
/// but the test's own strings and files.
final class ClipTrace: @unchecked Sendable {
    let url: URL?
    private let handle: FileHandle?
    private let lock = NSLock()

    init(enabled: Bool, name: String, runID: String = String(format: "%06x", UInt32.random(in: 0...0xFF_FFFF))) {
        guard enabled else { url = nil; handle = nil; return }
        let dir = sessionDir.appendingPathComponent("clipfiles")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = dir.appendingPathComponent("\(name)-\(runID).log")
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        url = file
        handle = try? FileHandle(forWritingTo: file)
        say("CTXCLIP trace: \(file.path)")
    }

    func write(_ line: String) {
        guard let handle else { return }
        lock.lock()
        defer { lock.unlock() }
        handle.write(Data((String(format: "%7.3f ", Date().timeIntervalSince(Clock.start)) + line + "\n").utf8))
    }
}

func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

func runClipFilesTest(ica: ICAFile, app: TestApp) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let env = ProcessInfo.processInfo.environment
    let runID = String(format: "%06x", UInt32.random(in: 0...0xFF_FFFF))
    let folder = "ica-cliptest-\(runID)"
    let clipConfig = clipTestConfig(files: true)
    let trace = ClipTrace(enabled: true, name: "cliptest-files", runID: runID)
    let shots = sessionDir.appendingPathComponent("clipfiles")
    say("run \(runID): CTXCLIP max version \(clipConfig.maxVersion), session folder %TEMP%\\\(folder)")
    // CTXGDT discovery (docs/76 §6): off unless ICA_GDT=1; then every host write is hex-logged and nothing is answered
    // unless ICA_GDT_ECHO_INIT asks for it.
    let gdtConfig = GDTEngine.Config.fromEnvironment(env)
    let gdtHello: [UInt8]? = env["ICA_GDT_HELLO"].map { text in
        guard let bytes = GDTEngine.parseHex(text), !bytes.isEmpty else { fail("ICA_GDT_HELLO must be hex bytes") }
        return bytes
    }
    let gdtLog: GDTLogFile? = try gdtConfig.map { _ in
        try GDTLogFile(directory: sessionDir.appendingPathComponent("gdt"), runID: "cliptest-files-\(runID)", start: Clock.start)
    }
    if let gdtConfig, let gdtLog {
        say("CTXGDT discovery: versions \(gdtConfig.versionLow)…\(gdtConfig.versionHigh), init reply " +
            (gdtConfig.initReply.map { "\($0)" } ?? "none") + (gdtHello.map { ", hello \($0.count) B" } ?? "") + "; log \(gdtLog.url.path)")
    }

    // Mac side: two known files (1 KB text, 70 KB u32 counter pattern) in a fresh temp dir, or ICA_CLIP_FILES_TEST.
    var macDir: URL
    var createdMacDir = false
    if let given = env["ICA_CLIP_FILES_TEST"] {
        macDir = URL(fileURLWithPath: given, isDirectory: true)
    } else {
        macDir = URL(fileURLWithPath: "/tmp/ica-clipfiles-\(runID)", isDirectory: true)
        try FileManager.default.createDirectory(at: macDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        createdMacDir = true
        let line = "ICA clipboard file test \(runID): the quick brown fox jumps over the lazy dog.\r\n"
        var text = Data(String(repeating: line, count: 1024 / line.utf8.count + 1).utf8.prefix(1024))
        text.replaceSubrange(1022..<1024, with: Data("\r\n".utf8))
        var counter = Data(capacity: 70 * 1024)
        for i in 0..<(70 * 1024 / 4) { withUnsafeBytes(of: UInt32(i).littleEndian) { counter.append(contentsOf: $0) } }
        try text.write(to: macDir.appendingPathComponent("a.txt"))
        try counter.write(to: macDir.appendingPathComponent("b.bin"))
    }
    defer { if createdMacDir { try? FileManager.default.removeItem(at: macDir) } }
    let files = ClipboardLocalFile.load(directory: macDir)
    guard !files.isEmpty else { fail("no regular files in \(macDir.path)") }
    var originals: [String: String] = [:]
    for f in files {
        guard let data = f.read() else { fail("cannot read \(f.entry.name)") }
        originals[f.entry.name] = sha256(data)
        say("Mac file \"\(f.entry.name)\" \(data.count) B sha256 \(originals[f.entry.name]!)")
    }

    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    // docs/76 §7.1 V2: negotiate WD cap 0x10 (high throughput) and use the HT frame header.
    config.policy.highThroughput = env["ICA_WD_HT"] == "1"
    // docs/76 §7.2 V6/V7: announce CTXCTL (no app is launched over it: no own app, no launch call) and optionally echo
    // host capability ids it otherwise skips (ICA_CTL_ACCEPT=09 or a comma list of hex ids).
    var controlConfig: ControlEngine.Config?
    if env["ICA_CTXCTL"] == "1" {
        var c = ControlEngine.Config()
        for item in (env["ICA_CTL_ACCEPT"] ?? "").split(separator: ",") {
            let text = item.trimmingCharacters(in: .whitespaces)
            guard let id = UInt16(text.hasPrefix("0x") ? String(text.dropFirst(2)) : text, radix: 16) else { fail("ICA_CTL_ACCEPT: \(text) is not a hex id") }
            c.acceptCapabilities.insert(id)
        }
        controlConfig = c
    } else if env["ICA_CTL_ACCEPT"] != nil {
        fail("ICA_CTL_ACCEPT needs ICA_CTXCTL=1")
    } else if env["ICA_STOCK_MODULES"] != nil {
        controlConfig = ControlEngine.Config()  // the replayed list announces CTXCTL: answer it with our engine
    }
    // docs/76 §7.4 V10: CTXCDM with an empty read-only temp folder as M: (created and removed by this run).
    var cdmConfig: CDMEngine.Config?
    var cdmDir: URL?
    // §7.14 round 9: ICA_STOCK_MODULES=<file from `icactl relay-modules`> replays the stock client's recorded module list
    // (our UI module in its slot) and implies the stock channel set (ICA_STOCK_VCS) with our engines on the recorded
    // bind table's numbers.
    let replayPath = env["ICA_STOCK_MODULES"]
    if env["ICA_GDT_CDM"] == "1" || env["ICA_STOCK_VCS"] == "1" || replayPath != nil {
        let dir = URL(fileURLWithPath: "/tmp/ica-gdt-cdm-\(runID)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        cdmDir = dir
        let fs = try CDMPOSIXFileSystem(root: dir, readOnly: true)
        fs.quarantineAgent = "icactl"
        cdmConfig = CDMEngine.Config(fileSystem: fs, letter: "M", label: "gdttest")
        say("CTXCDM: \(dir.path) as M: (read-only, empty)")
    }
    defer { if let cdmDir { try? FileManager.default.removeItem(at: cdmDir) } }
    // §7.4 V11: announced-only stubs (ICA_STUB_VCS=CTXFILE[:low-high],…). V12 (ICA_STOCK_VCS=1): every stock channel
    // with the stock client's numbers; ours where we have an engine (+ CTXCPM PDF printer, CTXCAM playback without a
    // sink, CTXMM without a frame source), stubs for the rest.
    var stubs: [StubChannelEngine] = []
    for item in (env["ICA_STUB_VCS"] ?? "").split(separator: ",") {
        guard let stub = StubChannelEngine.parse(String(item)) else { fail("ICA_STUB_VCS: \(item) is not NAME[:low-high]") }
        stubs.append(stub)
    }
    let stock = env["ICA_STOCK_VCS"] == "1" || replayPath != nil
    if stock {
        stubs = StockChannels.stubs() + stubs.filter { s in !StockChannels.all.contains { $0.name == s.channelName } }
        config.channelOverrides = StockChannels.channelMap
    }
    if let replayPath {
        guard let text = try? String(contentsOfFile: replayPath, encoding: .utf8) else { fail("ICA_STOCK_MODULES: cannot read \(replayPath)") }
        let replay: WDStockReplay
        do { replay = try WDStockReplay.parse(text) } catch { fail("ICA_STOCK_MODULES: \(error)") }
        config.stockReplay = replay
        guard let wd = replay.wdLayout else { fail("ICA_STOCK_MODULES: no WD module") }
        // Engines and stubs on the recorded bind table's numbers; a recorded name without an engine of ours gets a stub.
        config.channelOverrides = Dictionary(wd.bindTable.map { ($0.name, $0.number) }, uniquingKeysWith: { a, _ in a })
        let known = Set(StockChannels.engineBacked).union(stubs.map(\.channelName))
        for entry in wd.bindTable where !known.contains(entry.name) { stubs.append(StubChannelEngine(name: entry.name)) }
        config.v3Decompression = true
        config.credentialsV2 = true
        config.stockOurs = Set((env["ICA_STOCK_OURS"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty })
        config.stockFormUI = env["ICA_STOCK_UI"] == "stock"
        // Fallback if the compressed path fails: offer no compression and no HT (an explicitly logged deviation).
        if env["ICA_STOCK_COMPRESS"] == "0" {
            config.stockPowers = (0, 0)
            config.stockDropCaps.insert(WDCapability.highThroughput)
        }
        for item in (env["ICA_STOCK_DROPCAPS"] ?? "").split(separator: ",") {
            guard let id = UInt16(item.trimmingCharacters(in: .whitespaces), radix: 16) else { fail("ICA_STOCK_DROPCAPS: \(item) is not a hex id") }
            config.stockDropCaps.insert(id)
        }
        let patched = config.stockWDDescription
        say("stock replay: \(replay.slots.count) slots from \(replayPath); ours for [\(config.stockOurs.sorted().joined(separator: ","))]; UI " +
            (config.stockFormUI ? "ours in the stock layout" : "ours (reference layout)") + "; WD \(patched)")
        say("stock replay: bind " + wd.bindTable.map { "\(WDModuleOverride.key($0.name))=\($0.number)" }.joined(separator: " "))
        say("stock replay: date fields as recorded (WD module 2026-11-13 20:57:16, VD headers DOS date of the same day); not patched")
    }
    // ICA_STUB_REPLY=NAME:hex[,NAME:hex]: the stub answers the host's first write with these bytes (the stock client's
    // observed answer, e.g. CTXTUI 04 00 80 00 04 00 00 00; docs/76 §7.14).
    for item in (env["ICA_STUB_REPLY"] ?? "").split(separator: ",") {
        let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let bytes = GDTEngine.parseHex(parts[1]), !bytes.isEmpty,
              let stub = stubs.first(where: { $0.label.uppercased() == parts[0].uppercased() }) else { fail("ICA_STUB_REPLY: \(item) is not NAME:hex of an announced stub") }
        stub.firstReply = bytes
    }
    // §7.6 V14–V17: module-header names/versions (ICA_MODNAME_<VC>, ICA_MODVER_<VC>; ICA_STOCK_NAMES=1 = the stock
    // client's list for every announced module, explicit variables win). ICA_GDT_AUDIO=1 announces CTXCAM (playback,
    // no sink).
    let modEnv = WDModuleOverride.fromEnvironment(env)
    if let error = modEnv.errors.first { fail(error) }
    var moduleOverrides = env["ICA_STOCK_NAMES"] == "1" ? StockChannels.moduleNames : [:]
    for (key, value) in modEnv.overrides {
        var merged = moduleOverrides[key] ?? WDModuleOverride()
        if let name = value.name { merged.name = name }
        if let host = value.hostName { merged.hostName = host }
        if value.versionLow != nil { merged.versionLow = value.versionLow; merged.versionHigh = value.versionHigh }
        moduleOverrides[key] = merged
    }
    config.moduleOverrides = moduleOverrides
    if !moduleOverrides.isEmpty {
        say("module overrides: " + moduleOverrides.sorted { $0.key < $1.key }.map { key, o in
            "\(key)=\"\(o.name.map { String($0.utf8.prefix(12))! } ?? "")\" \(o.versionLow.map(String.init) ?? "-")-\(o.versionHigh.map(String.init) ?? "-")"
        }.joined(separator: ", "))
    }
    // §7.8 V18: client identity as the stock client reports it (UI module version string and build; product name, "-"
    // = empty; cap 0x0D with a client OS value).
    if let v = env["ICA_UI_VERSION"] { config.logon.clientVersion = v }
    if let text = env["ICA_UI_BUILD"] {
        guard let b = UInt16(text) else { fail("ICA_UI_BUILD must be a u16") }
        config.logon.clientBuild = b
    }
    if let p = env["ICA_UI_PRODUCT"] { config.logon.productName = p == "-" ? "" : p }
    if let text = env["ICA_WD_OSCAP"] {
        guard let os = UInt16(text) else { fail("ICA_WD_OSCAP must be a u16") }
        config.policy.hostOSReply = os
    }
    // §7.9 V21: no cap 0x21, so every VD module carries `1 << channel` (docs/30 §5.5 mask form); V22: echo the
    // server's caps 0x2A and 0x2C (12 × ff, purpose unknown) verbatim (ICA_WD_ECHO_CAPS=2a,2c).
    config.policy.vcCountCapability = env["ICA_WD_VCMASK"] != "1"
    for item in (env["ICA_WD_ECHO_CAPS"] ?? "").split(separator: ",") {
        let text = item.trimmingCharacters(in: .whitespaces)
        guard let id = UInt16(text.hasPrefix("0x") ? String(text.dropFirst(2)) : text, radix: 16) else { fail("ICA_WD_ECHO_CAPS: \(text) is not a hex id") }
        config.policy.echoCapabilities.insert(id)
    }
    // §7.12: cap 0x1E as the reference negotiates it (docs/30 §4.3), not echoed verbatim.
    config.policy.capability1E = env["ICA_WD_CAP1E"] == "1"
    // §7.13: caps 0x12 / 0x14 with the stock client's versions (credential passing 2, EUKS 3) [B].
    if let text = env["ICA_WD_CREDVER"] {
        guard let v = UInt16(text) else { fail("ICA_WD_CREDVER must be a u16") }
        config.policy.credentialVersion = v
    }
    if let text = env["ICA_WD_EUKS"] {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { UInt16($0) }
        guard (1...2).contains(parts.count), let v = parts[0], parts.count == 1 || parts[1] != nil else {
            fail("ICA_WD_EUKS must be V or V:M (u16)")
        }
        config.policy.unicodeKeyboardReply = (v, parts.count == 2 ? parts[1]! : 1)
    }
    // §7.11 V23+: the WD module's u16 @66 (reference 0x0101 = 257, read as the client product ID [I]); decimal or 0x hex.
    if let text = env["ICA_WD_PRODUCT"] {
        let value = text.hasPrefix("0x") ? UInt16(text.dropFirst(2), radix: 16) : UInt16(text)
        guard let value else { fail("ICA_WD_PRODUCT must be a u16 (decimal or 0x hex)") }
        config.wdProductID = value
    }
    // §7.11: bytes after the WD module's 86-byte fixed part (the stock module's fixed part is 88 bytes [B][I]).
    if let text = env["ICA_WD_TAIL"] {
        guard let bytes = GDTEngine.parseHex(text), !bytes.isEmpty, bytes.count <= 16 else { fail("ICA_WD_TAIL must be 1-16 hex bytes") }
        config.wdFixedTail = bytes
    }
    // §7.12 V29+: the client address in the TD module (D76: the broker shows 0.0.0.0 for us, the LAN IP for the stock
    // client). auto = the default-route IPv4; or a.b.c.d[:port] (port default: the connect port).
    if let text = env["ICA_TD_ADDR"] {
        if text == "auto" {
            guard let ip = WDClientIdentity.primaryIPv4() else { fail("ICA_TD_ADDR=auto: no IPv4 on the default route") }
            config.tdClientIPv4 = ip
        } else {
            guard let parsed = WDClientIdentity.parseAddress(text) else { fail("ICA_TD_ADDR must be auto or a.b.c.d[:port]") }
            config.tdClientIPv4 = parsed.ipv4
            config.tdClientPort = parsed.port
        }
    }
    // §7.12: the client name (UI module). auto = the computer name in the stock client's form (spaces → "_") [B].
    if let text = env["ICA_CLIENT_NAME"] {
        let name = text == "auto" ? WDClientIdentity.clientName(computerName: Host.current().localizedName ?? "") : text
        guard !name.isEmpty, name.utf16.count <= 20 else { fail("ICA_CLIENT_NAME must give 1-20 characters") }
        config.logon.clientName = name
    }
    say("client: name \"\(config.logon.clientName)\" TD address " + config.tdClientIPv4.map(String.init).joined(separator: ".") +
        (config.tdClientPort.map { " port \($0)" } ?? " port = connect port"))
    say("identity: version \"\(config.logon.clientVersion)\" build \(config.logon.clientBuild) product \"\(config.logon.productName)\" " +
        "cap 0x0D \(config.policy.hostOSReply.map(String.init) ?? "not sent")" + String(format: " WD product id 0x%04x", config.wdProductID) +
        (config.wdFixedTail.isEmpty ? "" : " WD tail " + GDTHexLog.hex(config.wdFixedTail)))
    let announceAudio = stock || env["ICA_GDT_AUDIO"] == "1"
    let variant = (["ICA_GDT", "ICA_GDT_VERSION", "ICA_GDT_VDDATA", "ICA_GDT_ECHO_INIT", "ICA_GDT_HELLO", "ICA_WD_HT", "ICA_CLIP_VERSION",
                   "ICA_CLIP_REPLY_WORD2", "ICA_CLIP_REPLY_TAIL", "ICA_CTXCTL", "ICA_CTL_ACCEPT", "ICA_GDT_CDM", "ICA_STUB_VCS", "ICA_STOCK_VCS",
        "ICA_STOCK_NAMES", "ICA_GDT_AUDIO", "ICA_UI_VERSION", "ICA_UI_BUILD", "ICA_UI_PRODUCT", "ICA_WD_OSCAP", "ICA_WD_VCMASK",
        "ICA_WD_ECHO_CAPS", "ICA_WD_PRODUCT", "ICA_WD_TAIL", "ICA_TD_ADDR", "ICA_CLIENT_NAME", "ICA_WD_CAP1E",
        "ICA_GDT_MAXPACKET", "ICA_WD_CREDVER", "ICA_WD_EUKS", "ICA_STOCK_MODULES", "ICA_STOCK_OURS", "ICA_STOCK_UI",
        "ICA_STOCK_COMPRESS", "ICA_STOCK_DROPCAPS", "ICA_STUB_REPLY", "ICA_NO_INPUT", "ICA_GDT_FILES", "ICA_GDT_READSIZE"]
        + env.keys.filter { $0.hasPrefix("ICA_MODNAME_") || $0.hasPrefix("ICA_MODVER_") || $0.hasPrefix("ICA_MODHOST_") }.sorted()).compactMap { key in env[key].map { "\(key)=\($0)" } }
    say("variant: " + (variant.isEmpty ? "(defaults)" : variant.joined(separator: " ")) +
        String(format: "; CLIP_INIT_REPLY word2 0x%04x tail %@", clipConfig.initReplyWord2, GDTHexLog.hex(clipConfig.initReplyTail)))
    let session = try ICASession(ica: ica, configuration: config, clipboard: clipConfig, cdm: cdmConfig,
                                 printing: stock ? PrinterEngine.Config() : nil, audio: announceAudio ? AudioEngine.Config() : nil,
                                 webcam: stock ? WebcamEngine.Config() : nil, control: controlConfig, gdt: gdtConfig,
                                 extraEngines: stubs)
    guard let clip = session.clipboard else { fail("no clipboard engine") }
    for stub in stubs { stub.onEvent = { say("stub: \($0)") } }
    var cdmConnect = false
    var channelWrites: [UInt8: Int] = [:]
    session.cdm?.onEvent = { event in
        if event.description.hasPrefix("CONNECT") { cdmConnect = true }
        say("cdm: \(event)")
    }
    session.printer?.onEvent = { say("cpm: \($0)") }
    session.webcam?.onEvent = { say("cam: \($0)") }
    // CTXCTL: every event, and the full capability request / response / commit in hex (test data: host capabilities).
    func controlHex(_ label: String, _ bytes: [UInt8]?) {
        guard let bytes else { return say("ctl: \(label): none") }
        say("ctl: \(label) \(bytes.count) B: " + GDTHexLog.hex(bytes))
        gdtLog?.write("CTXCTL \(label) \(bytes.count) B: " + GDTHexLog.hex(bytes))
    }
    if let control = session.control {
        control.onEvent = { event in
            say("ctl: \(event)")
            if case .ready = event {
                controlHex("capability request payload", control.diagnostics.capabilityRequest)
                controlHex("capability response", control.diagnostics.capabilityResponse)
                controlHex("capability commit payload", control.diagnostics.capabilityCommit)
            }
        }
    }
    let seamless = session.seamless
    let layout = config.logon.keyboardLayout
    var gdtLastHost: Date?
    // E3 over CTXGDT: the host's descriptor and the files read into gdtInDir (removed at the end).
    var gdtGroup: [ClipboardFileEntry]?
    var gdtContents: [(index: UInt32, name: String?, sha: String, bytes: Int)] = []
    var gdtFetchEnded = false
    var gdtE3Armed = false
    let gdtInDir = URL(fileURLWithPath: "/tmp/ica-clipfiles-\(runID)-in", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: gdtInDir) }
    if let gdt = session.gdt {
        let limit = gdt.config.logLimit
        // docs/76 §7.17: the file protocol answers the host's requests from the Mac files offered before Ctrl+V (E2)
        // and reads the host's files into gdtInDir on E3. ICA_GDT_READSIZE=N: our Read count (default 65536).
        if let text = env["ICA_GDT_READSIZE"] {
            guard let n = Int(text), n > 0 else { fail("ICA_GDT_READSIZE must be a positive integer") }
            gdt.files.readSize = n
        }
        gdt.onEvent = { event in
            switch event {
            case .hostWrite(let w):
                gdtLastHost = Date()
                gdtLog?.write(GDTHexLog.dump(w, limit: limit))
            case .sent(let w, let reason):
                gdtLog?.write(GDTHexLog.dump(w, direction: "→", limit: limit) + ["    (\(reason))"])
            case .module, .log:
                gdtLog?.write(event.description)
            case .file(let e):
                gdtLog?.write(event.description)
                switch e {
                case .fileGroup(let entries): gdtGroup = entries
                case .receivedFile(let i, let name, let url, let n):
                    let sha = (try? Data(contentsOf: url)).map(sha256) ?? "unreadable"
                    gdtContents.append((UInt32(i), name, sha, n))
                case .fetchDone, .fetchFailed: gdtFetchEnded = true
                default: break
                }
            }
            say("gdt: \(event)")
        }
    }

    // Session-queue state.
    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var ready = false
    var fileRequests = 0
    var fileServed = 0
    var hostGroup: [ClipboardFileEntry]?
    var hostContents: [(index: UInt32, name: String?, sha: String, bytes: Int)] = []
    var hostText: String?
    var protocolErrors = 0
    var terminateReason: UInt8?
    var wdTypes: [UInt8: Int] = [:]

    clip.onEvent = { event in
        if case .trace(let line) = event { return trace.write(line) }
        trace.write(event.description)
        switch event {
        case .hostFileContents(let i, let name, let data):
            hostContents.append((i, name, sha256(data), data.count))
            say("clip: \(event) sha256 \(sha256(data))")
            return
        case .hostClipboard(let content, _, _):
            hostText = content.text   // only the test's own folder name is ever copied as text; compared, not logged
            say("clip: host clipboard: \(content.summary)")
            return
        default:
            break
        }
        say("clip: \(event)")
        switch event {
        case .ready: ready = true
        case .hostFormats(let ids):
            if gdtE3Armed, let gdt = session.gdt, gdt.config.fileTransfer, let id = clip.registeredId(ClipboardFileFormat.groupDescriptorName), ids.contains(id) {
                gdtE3Armed = false
                gdt.files.fetch(systemFormat: UInt32(id), into: gdtInDir)
            }
        case .hostFileRequest(_, _, _, let served, _, _):
            fileRequests += 1
            if served { fileServed += 1 }
        case .hostFileGroup(let entries): hostGroup = entries
        case .protocolError: protocolErrors += 1
        default: break
        }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, let changes):
            windowsSeen.note(w)
            if changes.contains(.title) { say("TWI window \(w.id) title \"\(w.title)\"") }
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
            say("TWI window \(w.id) removed")
        default: break
        }
    }
    session.onThinwireInit = { _ in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(.terminate(let reason)):
            terminateReason = reason
            say("← TERMINATE reason \(reason)")
        case .wd(.initRequest(let r)):
            // Server cap ids with their full lengths (incl. the 4-byte header), for matching the stock client's cap lengths
            // (docs/76 §7.11/§7.12). Host data, no secrets.
            say("← INIT_REQUEST level \(r.level), \(r.capabilities.count) caps: " +
                r.capabilities.map { String(format: "0x%02x", $0.id) + "[\($0.body.count + 4)]" }.joined(separator: " "))
        case .wd(.initResponseSent(let modules, let negotiated)):
            say("→ INIT_RESPONSE modules \(modules.joined(separator: ", ")); caps " +
                negotiated.map { String(format: "0x%02x", $0.id) + "[\($0.body.count + 4)]" }.joined(separator: " ") +
                " (\(WDCapabilityBlock.serialize(negotiated).count) B)")
        case .wd(.packet(let p)):
            if let channel = p.channel { channelWrites[channel, default: 0] += 1; break }
            // Non-VC WD packets (docs/76 §7.14: the stock recording has 0x38 0f01 0f02 1301 1302 right before the host's
            // GDT Syn). Session info (0x3B) only by tag; it carries user data.
            wdTypes[p.type, default: 0] += 1
            if wdTypes[p.type]! <= 6 {
                let body = p.type == WDPacketType.sessionInfo ? String(decoding: p.payload.prefix(7), as: UTF8.self) : GDTHexLog.hex(p.payload.prefix(16))
                say(String(format: "← WD 0x%02x ", p.type) + "\(p.payload.count) B: " + body)
            }
        case .wd(.connected(let rv, let rp, let ep, _)):
            say("WD connected, HT header \(session.wd.highThroughput ? "on" : "off"), reducer v\(rv) powers \(rp)/\(ep)")
        case .wd(.failure(let text)): say("WD failure: \(text)")
        default: break
        }
    }

    try await session.start()
    let start = Date()
    let gotReady = await waitFor(session, 90) { ready }
    say(gotReady ? "clipboard channel ready" : "clipboard channel NOT ready after 90 s")
    if let gdt = session.gdt, let gdtHello { await onSession(session) { gdt.send(gdtHello, reason: "ICA_GDT_HELLO") } }
    let explorer: () -> UInt32? = {
        appWindows.first { app.matches(executable: windowsSeen.single($0, seamless.model), appKey: windowsSeen.appKey($0)) }
    }
    _ = await waitFor(session, max(5, 120 - Date().timeIntervalSince(start))) { logon.isFresh && explorer() != nil }
    let fresh = await onSession(session) { logon.isFresh }
    let target = await onSession(session) { explorer() }

    // Helpers. Every key step and typed text is followed by a screenshot of the Explorer window.
    var shot = 0
    var steps: [String] = []
    func note(_ line: String) { steps.append(line); say(line) }
    func title() async -> String { await onSession(session) { target.flatMap { seamless.model.windows[$0]?.title } ?? "" } }
    func appWindowIDs() async -> Set<UInt32> { await onSession(session) { Set(seamless.model.windows.filter { $0.value.kind == .appWindow }.keys) } }
    func screenshot(_ label: String) async {
        guard let target else { return }
        shot += 1
        say("[\(label)] " + (await audioTestScreenshot(session, target: target, index: shot, file: "cliptest-files-\(runID)", dir: shots)))
    }
    func keys(_ sequence: String, wait: Double = 1.5) async throws {
        let parsed = try AudioTestKeys.parse(sequence, keyboardLayout: layout)
        say("keys: \(sequence)")
        for step in parsed {
            session.sendInput { wd in
                for m in step.modifiers { wd.keyScancode(m, up: false) }
                if step.extended {
                    wd.keyScancodes([0xE0, step.scancode], up: false)
                    wd.keyScancodes([0xE0, step.scancode], up: true)
                } else {
                    wd.keyScancode(step.scancode, up: false)
                    wd.keyScancode(step.scancode, up: true)
                }
                for m in step.modifiers.reversed() { wd.keyScancode(m, up: true) }
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        await screenshot(sequence)
    }
    func type(_ text: String) async throws {
        say("type: \(text)")
        session.sendInput { wd in
            for unit in text.utf16 {
                wd.keyUnicode(unit, flags: [])
                wd.keyUnicode(unit, flags: .up)
            }
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await screenshot("typed")
    }
    /// Text the focused control copies: `prefix` keys (e.g. Ctrl+A), Ctrl+C, then the host's text through the
    /// clipboard channel (no screenshot reading). Nil if no text arrived within 8 s.
    func copiedText(_ prefix: String? = nil) async throws -> String? {
        await onSession(session) { hostText = nil; clip.fetchFileContents = false }
        if let prefix { try await keys(prefix, wait: 0.5) }
        try await keys("ctrl+c", wait: 0.5)
        _ = await waitFor(session, 8) { hostText != nil }
        return await onSession(session) { hostText }
    }
    /// The name of the item selected in the file list, via F2 (rename box), Ctrl+C, Esc: nothing is renamed.
    func selectedName() async throws -> String? {
        try await keys("f2", wait: 1)
        let name = try await copiedText()
        try await keys("esc", wait: 1)
        return name
    }
    /// The address bar's text: Ctrl+L (language-independent; German Alt+D opens the "Datei" menu), Ctrl+C, Esc.
    func addressBar() async throws -> String? {
        try await keys("ctrl+l", wait: 1)
        let text = try await copiedText()
        try await keys("esc", wait: 1)
        return text
    }
    /// Focus the address bar (Ctrl+L, else F4), type `text`, and check it is really there (Ctrl+A, Ctrl+C).
    func typeIntoAddressBar(_ text: String) async throws -> Bool {
        for focus in ["ctrl+l", "f4"] {
            try await keys(focus, wait: 1)
            if focus == "f4" { try await keys("ctrl+a", wait: 0.5) }
            try await type(text)
            if try await copiedText("ctrl+a") == text { note("address bar holds \"\(text)\" (\(focus))"); return true }
            note("address bar check after \(focus): the typed text is not there")
            try await keys("esc", wait: 1)
        }
        return false
    }
    func leaf(_ path: String) -> String { String(path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "") }
    /// Stop: Esc (closes a dialog or rename box), no further input.
    func abort(_ why: String) async throws {
        note("STOP: \(why); Esc, no further input")
        try await keys("esc", wait: 1)
    }

    var pasted = false, compared = false, deleted = false
    let noInput = env["ICA_NO_INPUT"] == "1"
    if noInput {
        // §7.14: no keyboard or mouse input at all. The stock host opens GDT at connect time (with CLIP_INIT), so wait for
        // host GDT packets: up to 30 s after the clipboard became ready; once some came, until 10 s quiet (max 60 s).
        say("ICA_NO_INPUT=1: no input is sent; waiting for host GDT traffic")
        let waitStart = Date()
        _ = await waitFor(session, 60) {
            let n = session.gdt?.statistics.packets ?? 0
            if n == 0 { return Date().timeIntervalSince(waitStart) >= 30 }
            return gdtLastHost.map { Date().timeIntervalSince($0) >= 10 } ?? false
        }
        let n = await onSession(session) { session.gdt?.statistics.packets ?? 0 }
        say("no-input wait over after \(Int(Date().timeIntervalSince(waitStart))) s: \(n) host GDT packets")
    } else if !fresh {
        say("not a fresh logon by this run: no input is sent (this may be an existing session)")
    } else if !gotReady || target == nil {
        say("no Explorer window or no clipboard channel: no input is sent")
    } else if let target {
        session.send { _, twi in twi.activate(windowId: target) }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        await screenshot("start, title \"\(await title())\"")
        // 1. %TEMP% via the address bar; success = the title is the leaf of the path the address bar then shows
        // (TEMP may be "…\Temp" or a numbered session subfolder "…\Temp\2"). Only the leaf is logged.
        var tempLeaf = ""
        var atTemp = false
        if try await typeIntoAddressBar("%TEMP%") {
            try await keys("enter", wait: 2.5)
            let path = try await addressBar() ?? ""
            tempLeaf = leaf(path)
            let inTemp = path.split(whereSeparator: { $0 == "\\" }).contains { $0.lowercased() == "temp" }
            let shown = await title()
            atTemp = inTemp && !tempLeaf.isEmpty && shown.lowercased() == tempLeaf.lowercased()
            note("after Enter: title \"\(shown)\", address-bar leaf \"\(tempLeaf)\", Temp in the path: \(inTemp)")
        }
        if !atTemp {
            try await abort("not in the TEMP folder (address bar or title check failed)")
        } else {
            // 2. A new folder with this run's name (checked in the rename box and as the selection), then open it.
            try await keys("ctrl+shift+n", wait: 2)
            try await type(folder)
            let typed = try await copiedText("ctrl+a")
            var inside = ""
            if typed != folder {
                try await abort("the new folder's rename box does not hold \"\(folder)\"")
            } else {
                try await keys("enter", wait: 1.5)
                if try await selectedName() != folder {
                    try await abort("the selected item after renaming is not \"\(folder)\"")
                } else {
                    try await keys("enter", wait: 2.5)
                    inside = await title()
                    if inside != folder { try await abort("Explorer title is \"\(inside)\" after opening the new folder, expected \"\(folder)\"") }
                }
            }
            if inside == folder {
                note("in %TEMP%\\\(folder)")
                // 3. E2: Mac → session paste of the files.
                await onSession(session) {
                    fileRequests = 0; fileServed = 0
                    session.gdt?.files.offer(GDTFileSource(files: files))
                }
                session.clipboardAnnounce(ClipboardSnapshot(content: ClipboardContent(files: files)))
                try await Task.sleep(nanoseconds: 500_000_000)
                let gdtBefore = await onSession(session) { session.gdt?.statistics.packets ?? 0 }
                try await keys("ctrl+v", wait: 1)
                if session.gdt != nil {
                    // GDT discovery: collect host GDT traffic for up to 60 s; stop early once it has been quiet for 15 s.
                    _ = await waitFor(session, 60) {
                        let quiet = gdtLastHost.map { Date().timeIntervalSince($0) >= 15 } ?? false
                        let seen = (session.gdt?.statistics.packets ?? 0) > gdtBefore
                        let gdtServed = session.gdt?.files.servedFiles.count ?? 0
                        return fileServed >= files.count + 1 || gdtServed >= files.count || protocolErrors > 0 || (seen && quiet)
                    }
                } else {
                    _ = await waitFor(session, 30) { fileServed >= files.count + 1 || protocolErrors > 0 }
                }
                try await Task.sleep(nanoseconds: 3_000_000_000)
                await screenshot("after paste")
                let (requested, served) = await onSession(session) { (fileRequests, fileServed) }
                note("E2 paste: \(requested) file-format requests from the host, \(served) served (descriptor + \(files.count) files expected)")
                if let gdt = session.gdt {
                    let stats = await onSession(session) { gdt.statistics }
                    note("E2 GDT: \(stats.packets - gdtBefore) host GDT packets after Ctrl+V; run so far: \(stats.summary)")
                    let servedFiles = await onSession(session) { gdt.files.servedFiles }
                    note("E2 GDT: \(servedFiles.count) of \(files.count) files served completely over CTXGDT")
                    if servedFiles.count == files.count { pasted = true }
                }
                pasted = pasted || served > 1
                // 4. E3: session → Mac copy of the folder's contents, with SHA-256 compare.
                // With the GDT file protocol the descriptor and contents come over CTXGDT (as the stock client does), not
                // CTXCLIP: the host list with FileGroupDescriptorW starts gdt.files.fetch.
                let overGDT = session.gdt?.config.fileTransfer ?? false
                await onSession(session) {
                    hostGroup = nil; hostContents = []; clip.fetchFileContents = true
                    gdtGroup = nil; gdtContents = []; gdtFetchEnded = false
                    if overGDT { clip.fetchFileGroup = false; gdtE3Armed = true }
                }
                try await keys("ctrl+a", wait: 1)
                try await keys("ctrl+c", wait: 1)
                if overGDT {
                    _ = await waitFor(session, 60) { gdtFetchEnded }
                    await onSession(session) {
                        gdtE3Armed = false; clip.fetchFileGroup = true
                        if !gdtFetchEnded { session.gdt?.files.cancelFetch() }
                        hostGroup = gdtGroup; hostContents = gdtContents
                    }
                } else {
                    _ = await waitFor(session, 30) { hostGroup != nil && hostContents.count >= (hostGroup?.filter { !$0.isDirectory }.count ?? 1) }
                }
                let (group, contents) = await onSession(session) { (hostGroup, hostContents) }
                if let group {
                    note("E3 descriptor: " + group.map { "\"\($0.name)\" \($0.size) B" }.joined(separator: ", "))
                    for c in contents {
                        let name = c.name ?? "?"
                        let match = originals[name].map { $0 == c.sha } ?? false
                        note("E3 FileContents index \(c.index) \"\(name)\" \(c.bytes) B: SHA-256 \(match ? "EQUALS" : "does NOT equal") the Mac original")
                        if match { compared = true }
                    }
                } else {
                    note("E3: no FileGroupDescriptorW from the host" + (overGDT ? " over CTXGDT within 60 s" : " within 30 s"))
                }
                // 5. Cleanup: up to %TEMP%, select this run's folder by name, check the selection, Shift+Del, confirm.
                try await keys("backspace", wait: 2.5)
                let up = await title()
                if up.lowercased() != tempLeaf.lowercased() {
                    try await abort("Explorer title is \"\(up)\" after Backspace, expected \"\(tempLeaf)\"; the test folder stays")
                } else {
                    try await type(folder)
                    let selected = try await selectedName()
                    if selected != folder {
                        try await abort("the selected item is not \"\(folder)\" (\(selected == nil ? "no name copied" : "another name")); nothing deleted")
                    } else {
                        note("selected item checked: \"\(folder)\"")
                        let before = await appWindowIDs()
                        try await keys("shift+delete", wait: 2)
                        let dialogs = await onSession(session) {
                            seamless.model.windows.values.filter { $0.kind == .appWindow && !before.contains($0.id) }.map(\.title)
                        }
                        let confirm = dialogs.count == 1 && ["lösch", "delet", "entfern"].contains { dialogs[0].lowercased().contains($0) }
                        if !confirm {
                            try await abort("expected one delete confirmation, got \(dialogs.map { "\"\($0)\"" })")
                        } else {
                            note("confirmation \"\(dialogs[0])\": Enter (deletes only \(folder))")
                            try await keys("enter", wait: 3)
                            try await keys("f5", wait: 2)
                            try await type(folder)
                            let after = try await selectedName()
                            deleted = after != folder
                            note(deleted ? "the test folder is gone" : "the test folder is STILL there")
                        }
                    }
                }
            }
        }
    }

    // End: log off only this run's fresh session; otherwise disconnect (CGP FINISH).
    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF")
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = sent ? "logoff sent but the session did not end; disconnected" : "TWI not ready; disconnected"
        }
    }
    let version = await onSession(session) { clip.version }
    say("\n=== cliptest-files summary (run \(runID)) ===")
    say("clipboard ready: \(gotReady), version \(version), fresh logon: \(fresh), protocol errors: \(protocolErrors)")
    for step in steps { say("  " + step) }
    say("E2 pasted: \(pasted), E3 compared equal: \(compared), test folder deleted: \(deleted)")
    if let gdt = session.gdt {
        let (stats, sent) = await onSession(session) { (gdt.statistics, gdt.sentCount) }
        say("CTXGDT: \(stats.summary); our GDT writes: \(sent)")
        gdtLog?.write("summary: \(stats.summary); our GDT writes: \(sent)")
        if let gdtLog { say("GDT log: \(gdtLog.url.path)") }
    }
    if let url = trace.url { say("trace: \(url.path)") }
    say("end: \(ending)")
    // One line for scripts/gdt-matrix.sh.
    let (gdtPackets, requests, served) = await onSession(session) { (session.gdt?.statistics.packets, fileRequests, fileServed) }
    let (gdtServedFiles, gdtReceived) = await onSession(session) { (session.gdt?.files.servedFiles.count, gdtContents.count) }
    let ctl = await onSession(session) { () -> String in
        guard let d = session.control?.diagnostics else { return "off" }
        func ids(_ caps: [ControlCapability]) -> String { caps.map { String(format: "%02x", $0.id) }.joined(separator: ",") }
        return "req[\(ids(d.hostCapabilities))] resp[\(ids(d.answeredCapabilities))] commit[\(d.capabilityCommit == nil ? "none" : ids(d.commitCapabilities))]"
    }
    if let d = await onSession(session, { session.control?.diagnostics }), d.readyAt == nil {
        // No commit: still show what came and went.
        controlHex("capability request payload", d.capabilityRequest)
        controlHex("capability response", d.capabilityResponse)
    }
    let stubWrites = await onSession(session) {
        stubs.filter { $0.hostWrites > 0 }.map { "\($0.label):\($0.hostWrites)/\($0.hostBytes)B" }.joined(separator: ",")
    }
    say("MATRIX gdt_host_packets=\(gdtPackets.map(String.init) ?? "off") gdt_served=\(gdtServedFiles.map(String.init) ?? "off") gdt_received=\(gdtReceived) file_requests=\(requests) file_served=\(served) ctl=\(ctl) " +
        "cdm=\(cdmConfig == nil ? "off" : "on") cdm_connect=\(await onSession(session) { cdmConnect }) " +
        "ch_writes=[\(await onSession(session) { channelWrites.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",") })] " +
        "stubs=\(stubs.count) stub_writes=[\(stubWrites)] " +
        "wd_types=[\(await onSession(session) { wdTypes.sorted { $0.key < $1.key }.map { String(format: "%02x", $0.key) + ":\($0.value)" }.joined(separator: ",") })] " +
        "clip_version=\(version) fresh=\(fresh) pasted=\(pasted) deleted=\(deleted) protocol_errors=\(protocolErrors) end=\"\(ending)\"")
    let filesPass = fresh && pasted && compared && deleted && ending.hasPrefix("logged off")
    say("RESULT: \(filesPass ? "PASS" : "FAIL") cliptest-files run \(runID): fresh \(fresh), E2 pasted \(pasted), E3 equal \(compared), "
        + "test folder deleted \(deleted), end: \(ending)")
}

// MARK: - Sessions command (docs/90)

/// Native store client (docs/15 §7.2): our own device id in .session/native-device-id, the WD client name,
/// store path from ICA_NATIVE_STORE or CITRIX_STORE_PATH (else found via /Citrix/Roaming/Accounts),
/// optional `launcher` launch parameter from ICA_NATIVE_LAUNCHER (T4 bisection).
func nativeStoreClient() -> NativeStoreClient {
    let environment = ProcessInfo.processInfo.environment
    let store = NativeStoreClient(
        http: http, gateway: gateway, clientName: SessionDirectory.defaultClientName,
        deviceId: NativeDeviceId.loadOrCreate(path: sessionDir.appendingPathComponent("native-device-id").path),
        storePath: environment["ICA_NATIVE_STORE"].flatMap { $0.isEmpty ? nil : $0 } ?? env["CITRIX_STORE_PATH"])
    store.launcher = environment["ICA_NATIVE_LAUNCHER"].flatMap { $0.isEmpty ? nil : $0 }
    if storeFront != nil {
        // Direct (docs/16 §2.4): ExplicitForms with the .env credentials instead of the gateway session.
        store.direct = true
        store.explicitCredentials = envCredentials()
    }
    // ICA_NATIVE_TRACE=1: token-flow trace on stderr (paths, realms, reasons; never tokens).
    if environment["ICA_NATIVE_TRACE"] == "1" {
        store.trace = { FileHandle.standardError.write(Data(("native: " + $0 + "\n").utf8)) }
    }
    return store
}

/// Writes an ICA file into .session/ with 0600, tickets and other secrets redacted (security review L-12).
func saveICA(_ text: String, as name: String) {
    let path = sessionDir.appendingPathComponent(name).path
    FileManager.default.createFile(atPath: path, contents: Data(ICAFile.redactedText(text).utf8), attributes: [.posixPermissions: 0o600])
}

/// D110 store attestation: whether the store's Sessions/List showed no session at all for this user right before
/// this run's launch (set by `testLaunchICA`; false when not checked or unreadable). With it, the fresh-logon
/// detector takes the logon UI plus the post-logon INIT as a fresh logon whatever the gap (the lab logs on in
/// 1–4 s, which the timing rule took for a reconnect, D107). ICA_NO_STORE_ATTEST=1 turns the check off.
nonisolated(unsafe) var noPriorSession = false

/// Launches `resource` for a live test, after the Sessions/List check of `noPriorSession`.
func testLaunchICA(_ store: StoreClient, _ resource: StoreClient.Resource) async throws -> String {
    noPriorSession = false
    if ProcessInfo.processInfo.environment["ICA_NO_STORE_ATTEST"] == "1" {
        say("store check off (ICA_NO_STORE_ATTEST=1): the timing rule decides fresh logon vs reconnect")
    } else {
        do {
            let list = try await store.sessions.list()
            noPriorSession = list.sessions.isEmpty
            say("store check: Sessions/List has \(list.sessions.count) session(s) before the launch"
                + (noPriorSession ? ": nothing to reconnect to, a logon UI means a fresh logon" : ": the timing rule decides"))
        } catch {
            say("store check: Sessions/List failed (\(error)): the timing rule decides")
        }
    }
    return try await store.launchICA(resource)
}

/// A fresh-logon detector with this run's store attestation.
func newLogonDetector() -> FreshLogonDetector { FreshLogonDetector(noPriorSession: noPriorSession) }

/// The log line for a decided fresh-logon verdict.
func freshVerdict(_ logon: FreshLogonDetector, _ gap: TimeInterval, _ what: String) -> String {
    switch logon.basis {
    case .timing?: return "fresh logon (logon UI, then \(what) after \(Int(gap)) s)"
    case .store?: return String(format: "fresh logon (logon UI, then \(what) %.1f s later; the store listed no session before the launch)", gap)
    case nil: return String(format: "reconnect pattern (\(what) %.1f s after the logon UI)", gap)
    }
}

/// The app a live test drives: the built-in company app, or with ICA_ALLOW_ANY_RESOURCE=1 an app of
/// lab/apps.conf (D110).
func testApp(_ name: String, builtIn: TestApp, command: String) -> TestApp {
    if name == builtIn.resource { return builtIn }
    guard ProcessInfo.processInfo.environment["ICA_ALLOW_ANY_RESOURCE"] == "1" else {
        fail("\(command) is limited to \"\(builtIn.resource)\" (ICA_ALLOW_ANY_RESOURCE=1: an app of lab/apps.conf)")
    }
    let path = LabConfig.defaultPath(root: root)
    let config: LabConfig
    do { config = try LabConfig.load(path: path) } catch { fail("cannot read \(path): \(error)") }
    guard let app = config.app(name), !app.executables.isEmpty else { fail("no app with executables named \"\(name)\" in \(path)") }
    return app
}

/// The web store: behind the gateway under /welcome/, or the direct store (docs/16), which logs on again with the
/// `.env` credentials when its session has expired.
/// A direct store renews an expired session through `signInRenewal`; through the gateway only with `renewGatewaySignIn`
/// (IdleLaunchTest.swift, docs/10 D.6).
func storeClient() -> StoreClient {
    guard let storeFront else {
        var store = StoreClient(http: http, base: URL(string: "welcome/", relativeTo: gateway)!.absoluteURL)
        if renewGatewaySignIn { store.renewal = signInRenewal }
        return store
    }
    var store = StoreClient(http: http, directBase: storeFront) {
        try await StoreFrontLogon(http: http, base: storeFront).logon(envCredentials())
        try? http.saveCookies(to: cookiePath)
    }
    store.renewal = signInRenewal
    return store
}

/// CITRIX_USERNAME, CITRIX_PASSWORD and CITRIX_DOMAIN for an explicit store logon (docs/16 §2.3): the user name as
/// `DOMAIN\user` unless it already has a domain or is a UPN; a separate domain field gets CITRIX_DOMAIN.
func envCredentials() -> GatewayLogon.Credentials {
    guard let user = env["CITRIX_USERNAME"], let password = env["CITRIX_PASSWORD"] else {
        fail("CITRIX_USERNAME and CITRIX_PASSWORD must be set in .env")
    }
    let domain = env["CITRIX_DOMAIN"]
    let qualified = user.contains("\\") || user.contains("@") ? user : domain.map { "\($0)\\\(user)" } ?? user
    return GatewayLogon.Credentials(username: qualified, password: password, domain: domain)
}

/// Client names our sessions report to the VDA: the WD default, and the last saved ICA file's.
func ourClientNames() -> Set<String> {
    var names: Set<String> = [SessionDirectory.defaultClientName]
    let last = sessionDir.appendingPathComponent("last\(hostSuffix).ica").path
    if let text = try? String(contentsOfFile: last, encoding: .utf8), let ica = ICAFile(text: text) {
        names.insert(WDLogon(ica: ica).clientName)
    }
    return names
}

func describe(_ s: StoreSessionInfo, list: StoreSessionList, names: Bool) -> String {
    let where_: String = switch SessionDirectory.state(of: s, deviceId: list.deviceId, clientNames: ourClientNames()) {
    case .connectedHere: "this device"
    case .connectedElsewhere(let client, let type):
        (names ? (client ?? "?") : "other device") + (type.map { " (\($0))" } ?? "")
    case .disconnected: names ? "last on \(s.clientName ?? "?")" : "-"
    case .unknown: "?"
    }
    let started = s.sessionStartTime.map { ISO8601DateFormatter().string(from: $0) } ?? "?"
    return "\(s.shortId)  \(s.connectionState.name.padding(toLength: 12, withPad: " ", startingAt: 0))  \(where_)  "
        + "apps: \(s.appNames.joined(separator: ", "))  started \(started)  \(s.userSessionType ?? "")"
}

/// The one session whose id or fingerprint is `key`.
func findSession(_ key: String, in list: StoreSessionList) -> StoreSessionInfo {
    let matches = list.sessions.filter { $0.sessionId == key || $0.shortId == key.lowercased() }
    guard matches.count == 1 else { fail(matches.isEmpty ? "no session \(key) (see icactl sessions list)" : "\(key) is ambiguous") }
    return matches[0]
}

func sessionsCommand(_ args: [String]) async {
    var args = args
    let sub = args.isEmpty ? "list" : args.removeFirst()
    let store = storeClient()
    let api = store.sessions
    api.log = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    let allowed = TestSessionGate.allowedNames()
    do {
        switch sub {
        case "list":
            let names = args.contains("--names")
            // Resources/List first: it signs in to the store if needed (and learns the session paths).
            _ = try await store.resources()
            let list: StoreSessionList?
            do { list = try await api.list() } catch {
                print("Sessions/List: \(error)")
                list = nil
            }
            let all = try await api.available(excludeActive: false)
            let safe = try? await api.available(excludeActive: true)
            try http.saveCookies(to: cookiePath)
            if let list {
                print("Sessions/List: \(list.sessions.count) session(s), device \(list.deviceId.map(StoreSessionInfo.fingerprint) ?? "none")")
                for s in list.sessions { print("  " + describe(s, list: list, names: names)) }
            }
            print("ListAvailable: \(all.count) entr\(all.count == 1 ? "y" : "ies"), \(safe.map { "\($0.count)" } ?? "?") excluding active")
            for row in SessionDirectory.merge(list: list, available: all, excludingActive: safe, clientNames: ourClientNames())
            where row.reconnect != nil || row.takeOver != nil || row.joinAmbiguous {
                let entry = row.reconnect ?? row.takeOver
                print("  \(entry.map { StoreSessionInfo.fingerprint($0.launchId) } ?? "-")  \(row.initialApp ?? "?")  "
                      + (row.reconnect != nil ? "reconnect" : row.takeOver != nil ? "take over (open elsewhere)" : "")
                      + (row.joinAmbiguous ? " (join ambiguous: reconnect all only)" : "")
                      + "  → session \(row.id.map(StoreSessionInfo.fingerprint) ?? "not in Sessions/List")")
            }

        case "probe":
            try await probe(store: store, api: api)

        case "disconnect", "logoff":
            guard let key = args.first else { fail("usage: icactl sessions \(sub) <id>") }
            let resources = try await store.resources()
            let list = try await api.list()
            let target = findSession(key, in: list)
            // ICA_LOGOFF_EMPTY_OURS=1 (logoff only, on the user's explicit request): a disconnected
            // session with no apps left (its last window was closed before the disconnect) that
            // carries this device's id. The store then offers no reconnect, and the gate below
            // can't name its apps.
            let emptyOurs = sub == "logoff" && ProcessInfo.processInfo.environment["ICA_LOGOFF_EMPTY_OURS"] == "1"
                && target.applications.isEmpty && target.connectionState == .disconnected
                && ((list.deviceId.map { !$0.isEmpty && target.deviceId == $0 } ?? false)
                    // The user named this exact disconnected, empty session for logoff (e.g. one their stock client left).
                    || ProcessInfo.processInfo.environment["ICA_LOGOFF_USER_APPROVED"]?.lowercased() == target.shortId.lowercased())
            guard emptyOurs || TestSessionGate.allows(target, allowed: allowed, resources: resources) else {
                fail("refused: session \(target.shortId) has apps [\(TestSessionGate.resolvedNames(target, resources: resources).joined(separator: ", "))]; "
                     + "only sessions whose apps are all in ICA_TEST_RESOURCES (\(allowed.joined(separator: ","))) may be touched")
            }
            print("\(sub) \(target.shortId) (\(target.connectionState.name), apps \(target.appNames.joined(separator: ", ")))")
            let results = sub == "disconnect" ? try await api.disconnect(ids: [target.sessionId]) : try await api.logOff(ids: [target.sessionId])
            for r in results {
                print("  result \(StoreSessionInfo.fingerprint(r.sessionId)): isSuccess \(r.isSuccess)\(r.failureReason.map { ", failureReason \($0)" } ?? "")")
            }
            if results.isEmpty { print("  result: no entries") }
            let after = try await api.list()
            let now = after.sessions.first { $0.sessionId == target.sessionId }
            print("  now: \(now.map(\.connectionState.name) ?? "gone from Sessions/List")")
            try http.saveCookies(to: cookiePath)

        case "reconnect":
            guard let key = args.first else { fail("usage: icactl sessions reconnect <id>") }
            let resources = try await store.resources()
            let list = try await api.list()
            let target = findSession(key, in: list)
            guard TestSessionGate.allows(target, allowed: allowed, resources: resources) else {
                fail("refused: session \(target.shortId) is not a test session (apps \(target.appNames.joined(separator: ", ")))")
            }
            // excludeActive: never take a session away from another device (docs/90 §4.1).
            let safe = try await api.available(excludeActive: true)
            let all = try await api.available(excludeActive: false)
            let rows = SessionDirectory.merge(list: list, available: all, excludingActive: safe, clientNames: ourClientNames())
            guard let row = rows.first(where: { $0.id == target.sessionId }) else { fail("session vanished") }
            if row.joinAmbiguous { fail("refused: several sessions match its ListAvailable entry (docs/90 §7.2)") }
            guard let entry = row.reconnect else {
                fail(row.takeOver != nil ? "refused: the session is open on another device; icactl never takes over"
                                         : "no ListAvailable entry for this session (connected here, or not joinable)")
            }
            guard TestSessionGate.allows(entry, allowed: allowed) else { fail("refused: entry's initial app is not a test resource") }
            print("reconnecting \(target.shortId) via entry \(StoreSessionInfo.fingerprint(entry.launchId)) (\(entry.initialapp ?? "?"))")
            guard let ica = ICAFile(text: try await store.launchICA(entry.resource)) else { fail("not an ICA file") }
            try http.saveCookies(to: cookiePath)
            let seconds = Double(ProcessInfo.processInfo.environment["ICA_DUMP_SECONDS"] ?? "") ?? 20
            let dir = sessionDir.appendingPathComponent("reconnect")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try await runSession(ica: ica, seconds: seconds, captureDir: dir)

        case "disconnect-device", "logoff-device":
            guard ProcessInfo.processInfo.environment["ICA_ALLOW_DEVICE_WIDE"] == "1" else {
                fail("device-wide calls need ICA_ALLOW_DEVICE_WIDE=1 (docs/90 §11 item 14: only after items 7 and 8)")
            }
            let resources = try await store.resources()
            let isOurs: (StoreSessionInfo) -> Bool = { TestSessionGate.allows($0, allowed: allowed, resources: resources) }
            let status = sub == "disconnect-device"
                ? try await api.disconnectDevice(clientNames: ourClientNames(), isOurs: isOurs)
                : try await api.logOffDevice(clientNames: ourClientNames(), isOurs: isOurs)
            print("\(sub): status \(status)")
            try http.saveCookies(to: cookiePath)

        default:
            fail("usage: icactl sessions list|probe|disconnect <id>|logoff <id>|reconnect <id>|disconnect-device|logoff-device")
        }
    } catch {
        fail("\(error)")
    }
}

/// docs/90 §11 items 1, 2, 4–7: names, keys, counts, states and status codes only.
func probe(store: StoreClient, api: StoreSessions) async throws {
    // 1. Home/Configuration (through the store sign-in, which also records the session paths).
    try await store.signIn()
    let config = try await http.send("POST", URL(string: "Home/Configuration", relativeTo: store.base)!,
                                     headers: ["X-Citrix-IsUsingHTTPS": "Yes", "X-Requested-With": "XMLHttpRequest",
                                               "Accept": "*/*", "Csrf-Token": http.cookie("CsrfToken", for: store.base) ?? ""], form: nil)
    print("1. Home/Configuration \(config.status)")
    for element in ["sessionsProxy", "sessionControlProxy", "workspaceControl", "machinesProxy"] {
        if let range = config.text.range(of: "<\(element)[\\s/>][^>]*>", options: .regularExpression) {
            print("   " + redact(String(config.text[range])))
        } else {
            print("   <\(element)> absent")
        }
    }
    let endpoints = SessionEndpoints(configuration: config.text)
    print("   paths: list \(endpoints.list ?? "none"), available \(endpoints.listAvailable), by-id \(endpoints.disconnectSessions ?? "none")/\(endpoints.logOffSessions ?? "none")")
    // 2. Cookie names.
    let names = http.cookieNames
    print("2. cookies: \(names.joined(separator: ", ")); CtxsDeviceId \(names.contains(DeviceIdentity.cookieName) ? "present" : "absent")")
    print("3. ClientName key: see `ICA file: ClientName key` in the output of `icactl session`")
    // 4. Sessions/List.
    func listCheck(_ label: String) async throws -> StoreSessionList? {
        let (response, method, form) = try await api.probe(.list)
        print("\(label) Sessions/List \(method) → \(response.status), headers \(form?.rawValue ?? "refused")")
        guard response.status == 200 else { return nil }
        print("   keys: \(SessionsJSON.keyPaths(response.body).joined(separator: " "))")
        let list = try SessionsJSON.sessionList(response.body)
        let counts = Dictionary(grouping: list.sessions, by: \.connectionState.name).map { "\($0.key) \($0.value.count)" }.sorted()
        print("   \(list.sessions.count) session(s): \(counts.joined(separator: ", ")); device \(list.deviceId.map(StoreSessionInfo.fingerprint) ?? "none")")
        return list
    }
    let before = try await listCheck("4.")
    // 5. ListAvailable, both forms; no entry is launched.
    for exclude in [true, false] {
        let (response, _, form) = try await api.probe(.available(excludeActive: exclude))
        let count = (try? SessionsJSON.available(response.body).count).map(String.init) ?? "-"
        print("5. ListAvailable\(exclude ? " excludeActive=true" : "") → \(response.status) (\(form?.rawValue ?? "refused")), "
              + "\(response.body.count) B, \(count) entries; keys: \(SessionsJSON.keyPaths(response.body).joined(separator: " "))")
    }
    let after = try await listCheck("5. again:")
    if let before, let after {
        let changed = before.sessions.filter { b in after.sessions.first { $0.sessionId == b.sessionId }?.connectionState != b.connectionState }
        print("   state changes after listing: \(changed.count)")
    }
    // 6. App ids vs resource ids.
    let resources = try await store.resources()
    if let list = after ?? before {
        let apps = list.sessions.flatMap(\.applications)
        let joined = apps.filter { a in a.id.map { id in resources.contains { $0.id == id } } ?? false }
        print("6. applications[].id equal to a Resources/List id: \(joined.count) of \(apps.count)")
    }
    // 7. Device id across a second sign-in in the same jar.
    try await store.signIn()
    let again = try? await api.list()
    let first = (after ?? before)?.deviceId
    print("7. deviceId after a second sign-in: \(first == nil || again?.deviceId == nil ? "not comparable" : first == again?.deviceId ? "same" : "different")"
          + " (fingerprint \(again?.deviceId.map(StoreSessionInfo.fingerprint) ?? "none"); compare after `icactl login`, with ICA_NO_DEVICE_ID=1 for an empty jar)")
    try http.saveCookies(to: cookiePath)
}

// MARK: - Drive mapping test (docs/95 "To verify live")

func runCDMTest(ica: ICAFile, save: Bool) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let probeText = "CTXCDM-Test äöü \(UUID().uuidString)\r\n"
    // A fresh, empty folder: the only thing the session can reach.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ica-cdmtest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try Data(probeText.utf8).write(to: root.appendingPathComponent("cdmtest-probe.txt"))
    say("shared folder: \(root.path) as M:")
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    let fs = try CDMPOSIXFileSystem(root: root, readOnly: false)
    fs.quarantineAgent = "icactl"
    let session = try ICASession(ica: ica, configuration: config, clipboard: nil,
                                 cdm: CDMEngine.Config(fileSystem: fs, letter: "M", label: "cdmtest"))
    guard let cdm = session.cdm else { fail("no CDM engine") }
    let seamless = session.seamless

    // Session-queue state.
    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var operations: [String] = []
    var protocolError: String?
    var terminateReason: UInt8?
    var channelBytes = 0

    cdm.onEvent = { event in
        say("cdm: \(event)")
        switch event {
        case .operation(let line): operations.append(line)
        case .protocolError(let text): protocolError = text
        case .stopped: break
        }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, _):
            windowsSeen.note(w)
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
        default: break
        }
    }
    session.onThinwireInit = { info in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _): say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .connected: say("WD connected")
            case .packet(let p) where p.channel == CDMWire.channelNumber: channelBytes += p.payload.count
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    func key(_ code: UInt8, ctrl: Bool = false, shift: Bool = false) {
        session.sendInput { wd in
            if ctrl { wd.keyScancode(0x1D, up: false) }
            if shift { wd.keyScancode(0x2A, up: false) }
            wd.keyScancode(code, up: false)
            wd.keyScancode(code, up: true)
            if shift { wd.keyScancode(0x2A, up: true) }
            if ctrl { wd.keyScancode(0x1D, up: true) }
        }
    }
    func type(_ text: String) {
        session.sendInput { wd in
            for unit in text.utf16 {
                wd.keyUnicode(unit, flags: [])
                wd.keyUnicode(unit, flags: .up)
            }
        }
    }
    func sawOperation(_ prefix: String, _ name: String) -> () -> Bool {
        { operations.contains { $0.hasPrefix(prefix) && $0.contains(name) } }
    }

    try await session.start()
    let start = Date()
    // Items 1–3: CONNECT and what follows without any user action.
    let connected = await waitFor(session, 90) { operations.contains { $0.hasPrefix("CONNECT") } }
    say(connected ? "CDM CONNECT received" : "no CDM CONNECT within 90 s (module refused, or drive mapping disabled by policy)")
    if connected { try await Task.sleep(nanoseconds: 20_000_000_000) }
    let unprompted = await onSession(session) { operations }
    let notepad: () -> UInt32? = {
        appWindows.first { id in
            if let exe = windowsSeen.single(id, seamless.model) { return GuardedLogoff.basename(exe) == "notepad.exe" }
            let key = windowsSeen.appKey(id)?.lowercased() ?? ""
            return key.contains("notepad") || key == "app:editor abc"
        }
    }
    let found = await waitFor(session, max(5, 150 - Date().timeIntervalSince(start))) { logon.isFresh && notepad() != nil }
    let fresh = await onSession(session) { logon.isFresh }
    let target = await onSession(session) { notepad() }
    var steps: [String] = []
    if !fresh {
        say("not a fresh logon by this run: no input is sent (this may be an existing session)")
    } else if !connected || !found || target == nil {
        say("no Notepad window or no CDM channel: no input is sent")
    } else if let target {
        let scratch = NotepadScratch(session: session, target: target)
        if try await scratch.open() {
            // (a) Open the probe file from the mapped drive (UNC: the letter is not preserved by default, §A.6).
            say("(a) Ctrl+O, \\\\Client\\M$\\cdmtest-probe.txt, Enter")
            key(0x18, ctrl: true)
            try await Task.sleep(nanoseconds: 3_000_000_000)
            type("\\\\Client\\M$\\cdmtest-probe.txt")
            key(0x1C)
            let read = await waitFor(session, 20) { operations.contains { $0.hasPrefix("CLOSE") && $0.contains("cdmtest-probe.txt: read") && !$0.contains("read 0 B") } }
            steps.append(read ? "open: Notepad read the probe file over CDM" : "open: no read of the probe file within 20 s")
            say(steps.last!)
            if !read { key(0x01); key(0x01) }  // Escape any error box and the dialog
            try await Task.sleep(nanoseconds: 2_000_000_000)
            // (b) Save As into the mapped drive (only with ICA_CDMTEST_SAVE=1).
            if save && read {
                say("(b) Ctrl+Shift+S, \\\\Client\\M$\\cdmtest-saved.txt, Enter")
                key(0x1F, ctrl: true, shift: true)
                try await Task.sleep(nanoseconds: 3_000_000_000)
                type("\\\\Client\\M$\\cdmtest-saved.txt")
                key(0x1C)
                _ = await waitFor(session, 20, sawOperation("CLOSE", "cdmtest-saved.txt"))
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let saved = root.appendingPathComponent("cdmtest-saved.txt")
                let text = (try? Data(contentsOf: saved)).map { String(decoding: $0, as: UTF8.self) }
                let quarantined = getxattr(saved.path, CDMPOSIXFileSystem.quarantineName, nil, 0, 0, XATTR_NOFOLLOW) > 0
                steps.append(text == nil ? "save: no file arrived" :
                    "save: file arrived, \(text == probeText ? "content EQUALS the probe" : "content differs (\(text!.utf8.count) B)"), quarantine \(quarantined ? "set" : "MISSING")")
                say(steps.last!)
                if text == nil { key(0x01); key(0x01) }
            }
        } else {
            steps.append("Ctrl+N: an unexpected window appeared; Esc, no further input")
            say(steps.last!)
        }
    }

    // End: log off only a fresh session; otherwise disconnect (CGP FINISH).
    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = "logoff did not end the session in 25 s; disconnected"
        }
    }
    let summary = await onSession(session) { (operations, protocolError, channelBytes, cdm.requestsServed) }
    say("\n=== cdmtest summary ===")
    say("CONNECT: \(connected); requests served: \(summary.3); host bytes on ch 10: \(summary.2)")
    say("unprompted requests (first 20 s): \(unprompted.count)")
    for line in unprompted.prefix(40) { say("  " + line) }
    var counts: [String: Int] = [:]
    for line in summary.0 { counts[String(line.prefix { $0 != " " }), default: 0] += 1 }
    say("by command: " + counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    say("protocol error: \(summary.1 ?? "none")")
    say("fresh logon: \(fresh)")
    for step in steps { say("  " + step) }
    say("end: \(ending)")
    try? FileManager.default.removeItem(at: root)
}

// MARK: - Printing test (docs/97 §10)

func runPrintTest(ica: ICAFile, confirm: Bool, labConfirm: Bool = false, app: TestApp) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let dialogPNG = sessionDir.appendingPathComponent("printtest-dialog.png")
    let jobPDF = sessionDir.appendingPathComponent("printtest.pdf")
    for url in [dialogPNG, jobPDF] { try? FileManager.default.removeItem(at: url) }
    let runID = PrintTestGate.newRunID()
    say("run \(runID); confirm: \(confirm ? "possible (Enter only with \(PrintTestGate.confirmFileName(runID: runID)) created after the screenshot)" : "no (screenshot, then Esc)")")
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    let session = try ICASession(ica: ica, configuration: config, clipboard: nil, cdm: nil, printing: PrinterEngine.Config())
    guard let printer = session.printer else { fail("no printing engine") }
    let seamless = session.seamless

    // Session-queue state.
    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var windowsAdded: [(id: UInt32, kind: TWIWindowKind, title: String)] = []
    var commandLines: [String] = []
    var jobs: [PrintJob] = []
    var refused: [String] = []
    var terminateReason: UInt8?
    var channelBytes = 0
    var channelWrites = 0
    var firstHostCommand: Date?

    printer.onEvent = { event in
        say("cpm: \(event)")
        switch event {
        case .command(let line):
            if firstHostCommand == nil { firstHostCommand = Date() }
            commandLines.append(line)
        case .job(let job): jobs.append(job)
        case .jobRefused(let id, let reason): refused.append("job \(id): \(reason)")
        case .stopped: break
        }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            windowsAdded.append((w.id, w.kind, w.title))
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, _):
            windowsSeen.note(w)
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
        default: break
        }
    }
    session.onThinwireInit = { info in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    let started = Date()
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _): say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .initConnect(let remaining, let moduleClass, let payload):
                say("← INIT_CONNECT remaining \(remaining) class \(moduleClass) (\(payload.count) B)")
            case .connected: say("WD connected")
            case .packet(let p) where p.channel == PrinterWire.channelNumber:
                if channelWrites == 0 { say(String(format: "first host write on ch 4 after %.1f s: %@", Date().timeIntervalSince(started), hexLine(p.payload, limit: 32))) }
                channelWrites += 1
                channelBytes += p.payload.count
            case .droppedChannelData(let channel, let bytes): say("dropped \(bytes) B on unregistered ch \(channel)")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    func key(_ code: UInt8, ctrl: Bool = false) {
        session.sendInput { wd in
            if ctrl { wd.keyScancode(0x1D, up: false) }
            wd.keyScancode(code, up: false)
            wd.keyScancode(code, up: true)
            if ctrl { wd.keyScancode(0x1D, up: true) }
        }
    }
    func type(_ text: String) {
        session.sendInput { wd in
            for unit in text.utf16 {
                wd.keyUnicode(unit, flags: [])
                wd.keyUnicode(unit, flags: .up)
            }
        }
    }
    /// Framebuffer PNG (0600) after a full redraw request.
    func screenshot(_ url: URL) async -> Bool {
        session.send { wd, _ in wd.redraw() }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return await onSession(session) {
            guard let fb = session.thinwire.framebuffer, fb.writePNG(to: url) else { return false }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        }
    }

    try await session.start()
    let notepad: () -> UInt32? = {
        appWindows.first { app.matches(executable: windowsSeen.single($0, seamless.model), appKey: windowsSeen.appKey($0)) }
    }
    // L1/L2: what the host sends on ch 4 without any print (it should speak first, at session start).
    let found = await waitFor(session, 150) { logon.isFresh && notepad() != nil }
    try await Task.sleep(nanoseconds: 5_000_000_000)
    let fresh = await onSession(session) { logon.isFresh }
    let target = await onSession(session) { notepad() }
    let atStart = await onSession(session) { commandLines }
    say("host commands before any print: \(atStart.count)")
    var steps: [String] = []
    if !fresh {
        say("not a fresh logon by this run: no input is sent (this may be an existing session)")
    } else if !found || target == nil {
        say("no \(app.resource) window: no input is sent")
    } else if let target, !labConfirm, case .refuse(let why) = await onSession(session, {
        PrintTestGate.mayOpenDialog(enumCount: printer.commandCounts["ENUM"] ?? 0, hostNames: printer.hostNames)
    }) {
        // (Lab: no paper printers, and the VDA creates its PDF printer itself without naming it on CTXCPM before a job,
        // live 2026-11-17; so gate 1 does not apply there.)
        // Gate 1: without the host's PDF printer on CTXCPM, Enter in a dialog could print on paper: no Ctrl+P at all.
        steps.append("gate: \(why); no Ctrl+P, Esc only")
        say(steps.last!)
        session.send { _, twi in twi.activate(windowId: target) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        key(0x01)
    } else if let target {
        // Notepad: a scratch tab of this run (NotepadScratch); other apps (WordPad): the blank document of the fresh logon.
        let scratch: NotepadScratch? = app.executables.contains("notepad.exe") ? NotepadScratch(session: session, target: target) : nil
        var ready = true
        if let scratch {
            ready = try await scratch.open()
        } else {
            session.send { _, twi in twi.activate(windowId: target) }
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let others = await onSession(session) { seamless.model.windows.values.filter { $0.kind == .appWindow && $0.id != target }.map(\.title) }
            let title = await onSession(session) { seamless.model.windows[target]?.title ?? "" }
            ready = others.isEmpty && app.isDocumentTitle(title)
            say("\(app.resource) window \(target) \"\(title)\"; other windows \(others)\(ready ? "" : ": no input")")
        }
        if ready {
            let line = "CTXCPM printtest " + ISO8601DateFormatter().string(from: Date())
            say("(a) type a test line (\(line.count) chars), Ctrl+P")
            type(line)
            scratch?.markTyped()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let before = await onSession(session) { Set(windowsAdded.map(\.id)) }
            key(0x19, ctrl: true)
            let dialog = await waitFor(session, 20) { windowsAdded.contains { !before.contains($0.id) && $0.kind == .appWindow } }
            let added = await onSession(session) { windowsAdded.filter { !before.contains($0.id) } }
            say("windows after Ctrl+P: " + added.map { "\($0.id) \($0.kind) \"\($0.title)\"" }.joined(separator: ", "))
            if !dialog {
                steps.append("dialog: no new window within 20 s after Ctrl+P; nothing pressed")
                say(steps.last!)
            } else {
                try await Task.sleep(nanoseconds: 4_000_000_000)   // let the dialog load its printer list and paint
                let shot = await screenshot(dialogPNG) ? Date() : nil
                steps.append(shot != nil ? "dialog: screenshot saved to \(dialogPNG.path)" : "dialog: screenshot FAILED (no framebuffer)")
                say(steps.last!)
                // Gate 2: a confirmation file for THIS run, created after the orchestrator viewed THIS screenshot.
                let confirmFile = sessionDir.appendingPathComponent(PrintTestGate.confirmFileName(runID: runID))
                var created: Date?
                if labConfirm, let shot {
                    say("lab: confirmed by ICA_PRINTTEST_CONFIRM=lab (direct store, no paper printers)")
                    created = shot
                } else if confirm, shot != nil {
                    say("waiting up to \(Int(PrintTestGate.confirmTimeout)) s for \(confirmFile.path) (run \(runID)); create it only after checking "
                        + "that \(dialogPNG.lastPathComponent) shows the client PDF printer selected")
                    let deadline = Date().addingTimeInterval(PrintTestGate.confirmTimeout)
                    while Date() < deadline, !session.isClosed {
                        if let date = PrintTestGate.confirmationDate(at: confirmFile) { created = date; break }
                        try await Task.sleep(nanoseconds: 500_000_000)
                    }
                }
                let dialogGate = labConfirm ? .proceed : await onSession(session) {
                    PrintTestGate.mayOpenDialog(enumCount: printer.commandCounts["ENUM"] ?? 0, hostNames: printer.hostNames)
                }
                let decision = PrintTestGate.mayConfirm(confirmEnv: confirm, dialogGate: dialogGate, screenshotSaved: shot, confirmCreated: created)
                if decision == .proceed {
                    if labConfirm {
                        // Lab: the session's default is "Microsoft Print to PDF" (a Save dialog); Home selects the first
                        // printer of the list, "Citrix PDF Printer (from <client>) in session N" (live 2026-11-17).
                        say("(b0) lab: Home in the printer list (Citrix PDF Printer sorts first)")
                        session.sendInput { wd in
                            wd.keyScancodes([0xE0, 0x47], up: false)
                            wd.keyScancodes([0xE0, 0x47], up: true)
                        }
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                        let selected = sessionDir.appendingPathComponent("printtest-dialog-selected.png")
                        if await screenshot(selected) { say("dialog after Home: \(selected.path)") }
                    }
                    say("(b) Enter in the print dialog (confirmed for run \(runID))")
                    key(0x1C)
                    let got = await waitFor(session, 90) { !jobs.isEmpty || !refused.isEmpty }
                    if let job = await onSession(session, { jobs.first }) {
                        FileManager.default.createFile(atPath: jobPDF.path, contents: job.data, attributes: [.posixPermissions: 0o600])
                        switch PrintDocument.inspect(job.data) {
                        case .success(let info):
                            steps.append("job \(job.id): \(job.data.count) B in \(job.writes) writes, printer \"\(job.printerName)\"; PDF \(info.pageCount) page(s), "
                                         + "%%EOF \(info.hasEOF ? "yes" : "no"), title \(info.title?.count ?? 0) chars, producer \(info.producerLength) chars; saved to \(jobPDF.path)")
                        case .failure(let why):
                            steps.append("job \(job.id): \(job.data.count) B, NOT a usable PDF (\(why)); head \(hexLine([UInt8](job.data.prefix(16)), limit: 16)); saved to \(jobPDF.path)")
                        }
                    } else {
                        steps.append(got ? "job: refused (\(await onSession(session) { refused }.joined(separator: "; ")))" : "job: none within 90 s")
                        key(0x01)   // close a dialog that may still be open
                    }
                    say(steps.last!)
                } else {
                    if case .refuse(let why) = decision { say("not confirmed: \(why)") }
                    say("(b) Esc (no print)")
                    key(0x01)
                }
                try? FileManager.default.removeItem(at: confirmFile)
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            if let scratch {
                steps.append(try await scratch.clear())
                say(steps.last!)
            }
        } else {
            steps.append(scratch != nil ? "Ctrl+N: an unexpected window appeared; Esc, no further input" : "\(app.resource): not a blank document alone; no input")
            say(steps.last!)
        }
    }

    // End: log off only a fresh session (the unsaved Notepad text is discarded by the logoff); otherwise
    // disconnect with CGP FINISH.
    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF")
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = sent ? "logoff sent but the session did not end in 25 s (maybe a save prompt); disconnected" : "TWI not ready; disconnected"
        }
    }
    let summary = await onSession(session) {
        (commandLines, printer.commandCounts, printer.bytesAcknowledged, channelBytes, channelWrites, refused, firstHostCommand)
    }
    say("\n=== printtest summary ===")
    say("CTXCPM: host writes \(summary.4), \(summary.3) B; acknowledged \(summary.2) B; first command "
        + (summary.6.map { String(format: "after %.1f s", $0.timeIntervalSince(started)) } ?? "never"))
    say("by command: " + summary.1.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    for line in summary.0.prefix(60) { say("  " + line) }
    for line in summary.5 { say("  dropped " + line) }
    say("fresh logon: \(fresh)")
    for step in steps { say("  " + step) }
    say("end: \(ending)")
    // PASS: one job that is a usable PDF, and the logoff.
    let pdfOK = await onSession(session) { jobs.first.map { if case .success = PrintDocument.inspect($0.data) { true } else { false } } ?? false }
    let pass = fresh && pdfOK && ending.hasPrefix("logged off")
    say("RESULT: \(pass ? "PASS" : "FAIL") printtest \(app.resource): fresh \(fresh), PDF job \(pdfOK), end: \(ending)")
}

// MARK: - Audio test (docs/98 §14)

func runAudioTest(ica: ICAFile, play: Bool, soundApp: String? = nil, keys: [AudioTestKeyStep]? = nil) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let env = ProcessInfo.processInfo.environment
    let wavURL = sessionDir.appendingPathComponent("audiotest.wav")
    if let old = try? FileManager.default.contentsOfDirectory(at: sessionDir, includingPropertiesForKeys: nil) {
        for url in old where url.lastPathComponent.hasPrefix("audiotest") && ["wav", "png"].contains(url.pathExtension) {
            try? FileManager.default.removeItem(at: url)
        }
    }
    if let soundApp {
        say("resource \(soundApp): " + (keys.map { "keys \($0.map(\.description).joined(separator: ", "))" } ?? "no ICA_AUDIOTEST_KEYS: screenshot only, no input"))
    }
    let observe = env["ICA_AUDIOTEST_OBSERVE"].flatMap(Double.init) ?? 60
    var audioConfig = AudioEngine.Config()
    audioConfig.codecs = AudioSettings.load(env: env).codecs   // ICA_AUDIO_CODECS=pcm limits the CAPINFO reply
    audioConfig.capabilities = AudioWire.Caps.playback
    // The capture device only with a synthetic source: icactl never opens the real microphone (docs/98 §10.3).
    let micMode = env["ICA_AUDIOTEST_MIC"]?.lowercased()
    if let micMode, !["tone", "synthetic"].contains(micMode) { fail("ICA_AUDIOTEST_MIC must be \"tone\" (a 440 Hz sine; there is no real microphone path)") }
    audioConfig.microphone = micMode != nil
    say("audio: codecs \(audioConfig.codecs.map(\.rawValue).sorted().joined(separator: ",")); Opus decoder listed \(OpusSupport.systemDecoderListed), "
        + "decodable subformats [\(audioConfig.opusSubformats.sorted().map { String(format: "0x%02x", $0) }.joined(separator: " "))]; "
        + "caps 0x\(String(audioConfig.announcedCapabilities, radix: 16)) "
        + (audioConfig.microphone ? "(capture: 440 Hz tone, encodable [\(audioConfig.opusEncodeSubformats.sorted().map { String(format: "0x%02x", $0) }.joined(separator: " "))])"
                                  : "(no capture device)")
        + "; playback \(play ? "aloud + WAV" : "WAV only")")
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    let session = try ICASession(ica: ica, configuration: config, clipboard: nil, cdm: nil, printing: nil, audio: audioConfig)
    guard let audio = session.audio else { fail("no audio engine") }
    let writer = AudioWAVWriter(url: wavURL)
    let player: AudioPlayer? = play ? AudioPlayer() : nil
    player?.log = { say("audio out: \($0)") }
    audio.sink = player.map { AudioSinkGroup([writer, $0]) } ?? writer
    if audioConfig.microphone { audio.captureSource = AudioToneSource() }
    let seamless = session.seamless

    // Session-queue state.
    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var windowsAdded: [(id: UInt32, kind: TWIWindowKind, title: String)] = []
    var commandLines: [String] = []
    var terminateReason: UInt8?
    var initResponseAt: Date?
    var connectedAt: Date?
    var vcPriority: [UInt8]?
    var bindEntryInWD = false
    var modulesSent: [String] = []

    audio.onEvent = { event in
        say("cam: \(event)")
        if case .command(let line) = event { commandLines.append(line) }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            windowsAdded.append((w.id, w.kind, w.title))
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, _):
            windowsSeen.note(w)
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
        default: break
        }
    }
    session.onThinwireInit = { _ in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    let started = Date()
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _):
                initResponseAt = Date()
                modulesSent = modules
                say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .initConnect(let remaining, let moduleClass, let payload):
                say("← INIT_CONNECT remaining \(remaining) class \(moduleClass) (\(payload.count) B)")
            case .connected(_, _, _, let caps):
                connectedAt = Date()
                vcPriority = caps.first { $0.id == WDCapability.vcPriority }?.body
                say("WD connected (host accepted the module list); cap 0x05 body: " + (vcPriority.map { hexLine($0, limit: 64) } ?? "none"))
            case .packet(let p) where p.channel == AudioWire.channelNumber:
                if audio.diagnostics.hostWrites == 0 {
                    say(String(format: "first host write on ch 19 after %.1f s: %@", Date().timeIntervalSince(started), hexLine(p.payload, limit: 32)))
                }
            case .droppedChannelData(let channel, let bytes): say("dropped \(bytes) B on unregistered ch \(channel)")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    func key(_ code: UInt8, ctrl: Bool = false) {
        session.sendInput { wd in
            if ctrl { wd.keyScancode(0x1D, up: false) }
            wd.keyScancode(code, up: false)
            wd.keyScancode(code, up: true)
            if ctrl { wd.keyScancode(0x1D, up: true) }
        }
    }
    func type(_ text: String) {
        session.sendInput { wd in
            for unit in text.utf16 {
                wd.keyUnicode(unit, flags: [])
                wd.keyUnicode(unit, flags: .up)
            }
        }
    }

    try await session.start()
    // §13 D7: the WD module's bind table is built from the registered channels (unit tests pin its bytes).
    bindEntryInWD = session.wd.channelNumber(AudioWire.channelName) == AudioWire.channelNumber
    let notepad: () -> UInt32? = {
        appWindows.first { id in
            if let exe = windowsSeen.single(id, seamless.model) { return GuardedLogoff.basename(exe) == "notepad.exe" }
            let key = windowsSeen.appKey(id)?.lowercased() ?? ""
            return key.contains("notepad") || key == "app:editor abc"
        }
    }
    // The Sound app's window: by published app key, executable, or title.
    let soundWindow: () -> UInt32? = {
        appWindows.first { id in
            let key = windowsSeen.appKey(id)?.lowercased() ?? ""
            if let soundApp, key == "app:" + soundApp.lowercased() { return true }
            if let exe = windowsSeen.single(id, seamless.model),
               ["rundll32.exe", "control.exe", "systemsettings.exe"].contains(GuardedLogoff.basename(exe).lowercased()) { return true }
            return seamless.model.windows[id]?.title.lowercased().contains("sound") == true
        }
    }
    let appWindow: () -> UInt32? = soundApp == nil ? notepad : soundWindow
    // L1/L2: what the host sends on ch 19 without any sound (INIT, CAPINFO at session start).
    let found = await waitFor(session, 150) { logon.isFresh && appWindow() != nil }
    try await Task.sleep(nanoseconds: 5_000_000_000)
    let fresh = await onSession(session) { logon.isFresh }
    let target = await onSession(session) { appWindow() }
    let before = await onSession(session) { audio.diagnostics }
    say("before any sound: \(before.hostBytes) B on ch 19, INIT \(before.initVersion.map(String.init) ?? "none"), "
        + "CAPINFO \(before.hostCapInfo.isEmpty ? "none" : "dev \(before.hostCapInfo.keys.sorted())"), OPEN \(before.openCount)")
    var steps: [String] = []
    var soundTriggered = false
    if !fresh {
        say("not a fresh logon by this run: no input is sent (this may be an existing session)")
    } else if !found || target == nil {
        say("no \(soundApp ?? "Notepad") window: no input is sent")
    } else if soundApp != nil, let target {
        steps += try await soundAppSteps(session: session, target: target, keys: keys, observe: observe)
        soundTriggered = keys != nil
    } else if let target {
        // L3: Notepad's "cannot find" message plays the system sound. Keys only, into Notepad only.
        let scratch = NotepadScratch(session: session, target: target)
        if try await scratch.open() {
            let opensBefore = await onSession(session) { audio.diagnostics.openCount }
            let writesBefore = await onSession(session) { audio.diagnostics.writes }
            let windowsBefore = await onSession(session) { Set(windowsAdded.map(\.id)) }
            say("(a) Ctrl+F")
            key(0x21, ctrl: true)
            _ = await waitFor(session, 5) { windowsAdded.contains { !windowsBefore.contains($0.id) } }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let findWindows = await onSession(session) { windowsAdded.filter { !windowsBefore.contains($0.id) } }
            say("windows after Ctrl+F: " + (findWindows.isEmpty ? "none (inline find bar?)" : findWindows.map { "\($0.id) \($0.kind) \"\($0.title)\"" }.joined(separator: ", ")))
            say("(b) type \"zzqxj\", Enter (find next: not found)")
            type("zzqxj")
            scratch.markTyped()
            try await Task.sleep(nanoseconds: 500_000_000)
            key(0x1C)
            soundTriggered = true
            let heard = await waitFor(session, 10) { audio.diagnostics.writes > writesBefore || audio.diagnostics.openCount > opensBefore }
            try await Task.sleep(nanoseconds: 3_000_000_000)   // let the sound finish
            let afterSound = await onSession(session) { (audio.diagnostics.openCount - opensBefore, audio.diagnostics.writes - writesBefore) }
            steps.append(heard ? "sound: \(afterSound.0) OPEN, \(afterSound.1) WRITEs within 13 s of Enter"
                               : "sound: no OPEN/WRITE within 13 s of Enter (silent sound scheme, policy, or format mismatch: see the verdict)")
            say(steps.last!)
            let messageWindows = await onSession(session) { windowsAdded.filter { !windowsBefore.contains($0.id) && !findWindows.map(\.id).contains($0.id) } }
            say("windows after Enter: " + (messageWindows.isEmpty ? "none" : messageWindows.map { "\($0.id) \($0.kind) \"\($0.title)\"" }.joined(separator: ", ")))
            // Esc closes the message box (OK only), Esc again the find dialog/bar; Esc never types into the document.
            say("(c) Esc, Esc")
            key(0x01)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            key(0x01)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            // L4: when does the host CLOSE? Watch the channel for a while.
            say("observing ch 19 for \(Int(observe)) s (L4: CLOSE timing)")
            let deadline = Date().addingTimeInterval(observe)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 500_000_000) }
            steps.append(try await scratch.clear())
            say(steps.last!)
        } else {
            steps.append("Ctrl+N: an unexpected window appeared; Esc, no further input")
            say(steps.last!)
        }
    }

    // End: log off only a fresh session; otherwise disconnect with CGP FINISH.
    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF")
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = sent ? "logoff sent but the session did not end in 25 s (maybe a save prompt); disconnected" : "TWI not ready; disconnected"
        }
    }
    let d = await onSession(session) { audio.diagnostics }
    let lines = await onSession(session) { commandLines }
    let timing = await onSession(session) { (initResponseAt, connectedAt, terminateReason) }
    let sentNames = await onSession(session) { modulesSent }
    writer.finish()
    let files = writer.written

    say("\n=== audiotest summary ===")
    say("module: \(d.moduleBytes.count) B " + hexLine(d.moduleBytes, limit: 64) + "; in INIT_RESPONSE: \(sentNames.contains("CTXCAM ")); bind entry CTXCAM→19: \(bindEntryInWD)")
    if timing.0 != nil, timing.1 == nil, timing.2 == nil {
        say("D1 suspicion: no INIT_CONNECT completed after INIT_RESPONSE and no TERMINATE (module list rejected?); "
            + "compare with a control run without CTXCAM (icactl session, which announces no audio)")
    }
    say("ch 19: host writes \(d.hostWrites), \(d.hostBytes) B; first " + (d.firstHostBytes.map { String(format: "after %.1f s", $0.timeIntervalSince(started)) } ?? "never"))
    say("by command: " + d.commandCounts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    say("INIT: " + (d.initVersion.map { v in "version \(v), byte2 \(d.initReserved.map { String(format: "0x%02x", $0) } ?? "?"), caps "
        + (d.initCaps.map { String(format: "0x%08x", $0) } ?? "none (version < 3)") + ", RW V2 \(d.readWriteV2)" } ?? "none"))
    say("credits sent: initial \(d.initialCreditsSent ? "yes (80 01 00 80 00, 80 02 00 80 00)" : "NO"); totals command \(d.creditsSent[1] ?? 0), buffer \(d.creditsSent[2] ?? 0)")
    for (dev, list) in d.hostCapInfo.sorted(by: { $0.key < $1.key }) {
        say("CAPINFO dev \(dev): host [\(list.map(\.description).joined(separator: ", "))]")
        say("             reply [\((d.replyCapInfo[dev] ?? []).map(\.description).joined(separator: ", "))]")
    }
    say("OPEN: \(d.openCount) (\(d.decodableOpenCount) decodable)" + (d.openCount > d.recentOpens.count ? "; the last \(d.recentOpens.count):" : ""))
    for o in d.recentOpens { say("  OPEN dev \(o.device) \(o.code) → \(o.decoder ? "decoded" : "not decodable")") }
    say("WRITEs \(d.writes), \(d.writeBytes) B; decoded \(d.decodedFrames) frames; decode errors \(d.decodeErrors); V2 sequence gaps \(d.sequenceGaps)")
    if audioConfig.microphone {
        say("capture (tone): OPEN answers [\(d.captureOpenResults.joined(separator: ", "))]; \(d.captureFramesSent) READ_DATA frames, "
            + "\(d.captureBytesSent) B of Opus; encode errors \(d.captureEncodeErrors); "
            + String(format: "%.1f s of audio", Double(d.captureFramesSent) / 100))
    }
    if d.setControlCount > 0 {
        say("SET_CONTROL (ignored): \(d.setControlCount); last: " + d.recentSetControls.map { hexLine($0) }.joined(separator: " | "))
    }
    for f in files {
        say(String(format: "WAV %@: %@, %.2f s, peak %.3f (%@)", f.url.path, f.stream.description, f.seconds, f.peak,
                   f.codes.map(\.description).joined(separator: ", ")))
    }
    if files.isEmpty { say("WAV: none (no decodable OPEN)") }
    for line in lines.prefix(80) { say("  " + line) }
    say("verdict: " + d.verdict(soundTriggered: soundTriggered))
    say("fresh logon: \(fresh)")
    for step in steps { say("  " + step) }
    say("end: \(ending)")
}

// MARK: - Webcam test (docs/98b §14)

/// Encodes `count` test-pattern frames offline and checks the Annex B output (§7.1, §10.3, W13): the first sample a
/// key frame with SPS, PPS and IDR, start codes everywhere, a key frame at least every 2 s.
func camtestEncoderCheck(count: Int, write: (Data) -> Void) -> String {
    let format = WebcamFormat.standard
    let encoder: WebcamH264Encoder
    do { encoder = try WebcamH264Encoder(format: format) } catch { return "encoder check FAILED: \(error)" }
    defer { encoder.invalidate() }
    let pattern = WebcamTestPattern(format: format)
    let lock = NSLock()
    var samples: [WebcamEncodedSample] = []
    for n in 0..<count {
        guard let frame = pattern.frame(n) else { return "encoder check FAILED: no pattern frame" }
        encoder.encode(frame, time: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(format.frameRate)), forceKeyFrame: n == 0) { sample in
            guard let sample else { return }
            lock.lock()
            samples.append(sample)
            lock.unlock()
        }
    }
    encoder.flush()
    lock.lock()
    let out = samples
    lock.unlock()
    out.forEach { write($0.data) }
    guard let first = out.first else { return "encoder check FAILED: no samples" }
    let types = AnnexB.units(first.data).compactMap(AnnexB.nalType)
    let keys = out.filter(\.isKeyFrame).count
    let ok = first.isKeyFrame && Array(first.data.prefix(4)) == AnnexB.startCode && types.prefix(2) == [7, 8] && types.contains(5)
    let bytes = out.reduce(0) { $0 + $1.data.count }
    return "encoder check \(ok ? "ok" : "FAILED"): \(format), low latency \(encoder.lowLatency), refused [\(encoder.refusedProperties.joined(separator: ", "))]; "
        + "\(out.count)/\(count) samples, \(keys) key, \(bytes) B; first \(first.data.count) B NAL types \(types)"
}

func runCamTest(ica: ICAFile, resource: String) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let env = ProcessInfo.processInfo.environment
    let observe = env["ICA_CAMTEST_OBSERVE"].flatMap(Double.init) ?? 90
    let streamURL = sessionDir.appendingPathComponent("camtest.h264")
    try? FileManager.default.removeItem(at: streamURL)
    FileManager.default.createFile(atPath: streamURL.path, contents: nil)
    let stream = try FileHandle(forWritingTo: streamURL)
    defer { try? stream.close() }
    // Offline first: the VideoToolbox path with synthetic frames (the host will likely never send PLAY, §12).
    say(camtestEncoderCheck(count: 45) { stream.write($0) })

    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    var webcamConfig = WebcamEngine.Config()
    // §13 W6 variant: ICA_CAMTEST_VERSIONS=3/3 announces versions 3/3 instead of the reference's 3/0.
    if let v = env["ICA_CAMTEST_VERSIONS"] {
        guard v == "3/3" || v == "3/0" else { fail("ICA_CAMTEST_VERSIONS must be 3/0 (default) or 3/3 (W6 variant)") }
        webcamConfig.moduleVersionHigh = v == "3/3" ? 3 : 0
        say("module versions \(v) (W6 variant run)")
    }
    let session = try ICASession(ica: ica, configuration: config, clipboard: nil, cdm: nil, printing: nil, audio: nil,
                                 webcam: webcamConfig)
    guard let webcam = session.webcam else { fail("no webcam engine") }
    // Synthetic frames only: icactl never creates an AVCaptureSession (docs/98b §10.6).
    webcam.source = WebcamTestPattern()
    webcam.sampleTap = { stream.write($0.data) }
    let seamless = session.seamless

    var logon = newLogonDetector()
    var windowsSeen = SeenWindows()
    var appWindows: [UInt32] = []
    var commandLines: [String] = []
    var terminateReason: UInt8?
    var initResponseAt: Date?
    var connectedAt: Date?
    var modulesSent: [String] = []
    let started = Date()

    webcam.onEvent = { event in
        say("cam: \(event)")
        if case .command(let line) = event { commandLines.append(line) }
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            windowsSeen.note(w)
            if w.kind == .appWindow { appWindows.append(w.id) }
            say("TWI window \(w.id) \(w.kind) \"\(w.title)\" app \(w.appKey)")
        case .windowChanged(let w, _):
            windowsSeen.note(w)
        case .windowRemoved(let w):
            appWindows.removeAll { $0 == w.id }
        default: break
        }
    }
    session.onThinwireInit = { _ in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _):
                initResponseAt = Date()
                modulesSent = modules
                say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .initConnect(let remaining, let moduleClass, let payload):
                say("← INIT_CONNECT remaining \(remaining) class \(moduleClass) (\(payload.count) B)")
            case .connected(_, _, _, let caps):
                connectedAt = Date()
                let priority = caps.first { $0.id == WDCapability.vcPriority }?.body
                say("WD connected (host accepted the module list); cap 0x05 body (W7): " + (priority.map { hexLine($0, limit: 64) } ?? "none"))
            case .packet(let p) where p.channel == WebcamWire.channelNumber:
                if webcam.diagnostics.hostWrites == 0 {
                    say(String(format: "first host write on ch 18 after %.1f s: %@", Date().timeIntervalSince(started), hexLine(p.payload, limit: 32)))
                }
            case .droppedChannelData(let channel, let bytes): say("dropped \(bytes) B on unregistered ch \(channel)")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    try await session.start()
    let bindEntryInWD = session.wd.channelNumber(WebcamWire.channelName) == WebcamWire.channelNumber
    // L1/L2: the host speaks first at logon, whatever the app does; no input is ever sent.
    _ = await waitFor(session, 150) { connectedAt != nil && logon.isFresh && !appWindows.isEmpty }
    let connected = await onSession(session) { connectedAt }
    let deadline = (connected ?? Date()).addingTimeInterval(observe)
    say("observing ch 18 until \(Int(observe)) s after connect (no input is sent)")
    while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 500_000_000) }
    let fresh = await onSession(session) { logon.isFresh }

    var ending: String
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !fresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF")
            let end = Date().addingTimeInterval(25)
            while Date() < end, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = sent ? "logoff sent but the session did not end in 25 s; disconnected" : "TWI not ready; disconnected"
        }
    }
    let d = await onSession(session) { webcam.diagnostics }
    let lines = await onSession(session) { commandLines }
    let timing = await onSession(session) { (initResponseAt, connectedAt, terminateReason) }
    let sentNames = await onSession(session) { modulesSent }

    say("\n=== camtest summary (\(resource)) ===")
    say("module (W6): \(d.moduleBytes.count) B " + hexLine(d.moduleBytes, limit: 64) + "; in INIT_RESPONSE: \(sentNames.contains("CTXMM  ")); "
        + "bind entry CTXMM→18: \(bindEntryInWD)")
    if timing.0 != nil, timing.1 == nil, timing.2 == nil {
        say("W1 suspicion: no INIT_CONNECT completed after INIT_RESPONSE and no TERMINATE (module list rejected?); "
            + "compare with a control run without CTXMM (icactl session announces none)")
    }
    say("ch 18: host writes \(d.hostWrites), \(d.hostBytes) B; first " + (d.firstHostBytes.map { String(format: "after %.1f s", $0.timeIntervalSince(started)) } ?? "never"))
    say("by command: " + d.commandCounts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    say("BIND_REQUEST \(d.bindRequests)×, capabilities [\(d.hostCapabilities.map(\.description).joined(separator: ", "))]")
    say("BIND_RESPONSE answers [\(d.answeredCapabilities.map(\.description).joined(separator: ", "))]: " + hexLine(d.bindResponseSent, limit: 96))
    say("BIND_COMMIT \(d.bindCommits)×" + (d.bindCommitMissing ? " (W4: missing within 10 s)" : ""))
    say("CREATE_CONTEXT \(d.contextRequests) (device \(d.deviceContexts)): 0x81 \(d.rejects), 0x86 success \(d.contextSuccesses), 0x86 error \(d.contextErrors); "
        + String(format: "host encoder bits 0x%x", d.hostEncoderBits))
    for path in d.recentDevicePaths { say("  DEVICE path \"\(path)\"") }
    for block in d.recentFormatBlocks { say("  TYPE format block \(block)") }
    say("CONTROL: " + (d.controls.isEmpty ? "none (PLAY needs a 32-bit host app that opens the camera, §12)"
                                          : d.controls.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
    say("frames: \(d.samplesSent) samples (\(d.keyFramesSent) key), \(d.sampleBytesSent) B in \(d.fragmentsSent) fragments, largest \(d.largestSample) B; "
        + "skipped in flight \(d.framesSkippedInFlight), backlog \(d.framesSkippedBacklog); encode errors \(d.encodeErrors)")
    if d.malformed + d.unknownCommands + d.protocolErrors > 0 {
        say("malformed \(d.malformed), unknown \(d.unknownCommands), protocol errors \(d.protocolErrors)")
    }
    for line in lines.prefix(80) { say("  " + line) }
    say("synthetic H.264 (offline check + any live samples): \(streamURL.path)")
    say("verdict: " + d.verdict())
    say("fresh logon: \(fresh)")
    say("end: \(ending)")
}

// MARK: - Session sharing test (docs/55 §11)

func runShareTest(ica: ICAFile, secondICA: () async throws -> ICAFile?) async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: ProcessInfo.processInfo.environment)
    config.logon = WDLogon(ica: ica)
    config.display = WDDisplay(width: 1920, height: 1080)
    var controlConfig = ControlEngine.Config()
    controlConfig.own = ControlLaunch(ica: ica)
    let session = try ICASession(ica: ica, configuration: config, control: controlConfig)
    guard let control = session.control else { fail("no control engine") }
    let seamless = session.seamless

    var logon = FreshLogonDetector()
    var appWindows: [UInt32: String] = [:]   // id → app key
    var newWindows: [String] = []
    var knownKeys: Set<String>?
    var terminateReason: UInt8?
    var connectedAt: Date?
    var modulesSent: [String] = []
    var controlLines: [String] = []
    let started = Date()

    control.onEvent = { event in
        say("ctl: \(event)")
        controlLines.append("\(event)")
    }
    seamless.onEvent = { event in
        switch event {
        case .channelReady:
            if let gap = logon.hostInit() { say(freshVerdict(logon, gap, "host init")) }
        case .windowAdded(let w):
            logon.windowAdded(appKey: w.appKey)
            // Only the test apps' titles are printed; others by length.
            let title = w.title.hasPrefix("Rechner") ? "\"\(w.title)\"" : "(\(w.title.count) chars)"
            say("TWI window \(String(w.id, radix: 16)) \(w.kind) \(title) app \(w.appKey)")
            if w.kind == .appWindow {
                appWindows[w.id] = w.appKey
                if let known = knownKeys, !known.contains(w.appKey) {
                    newWindows.append("\(String(w.id, radix: 16)) \(title) app \(w.appKey)")
                }
            }
        case .windowRemoved(let w):
            appWindows[w.id] = nil
        case .appAdded(let app):
            say("TWI app added: \(app.key) \"\(app.name)\"" + (app.publishedName.map { " published \"\($0)\"" } ?? ""))
        default: break
        }
    }
    session.onThinwireInit = { _ in
        if let gap = logon.thinwireInit() { say(freshVerdict(logon, gap, "Thinwire INIT")) }
    }
    session.onEvent = { event in
        switch event {
        case .log(let text): say(text)
        case .closed(let reason): say("session closed: \(reason)")
        case .wd(let e):
            switch e {
            case .initResponseSent(let modules, _):
                modulesSent = modules
                say("→ INIT_RESPONSE modules \(modules.joined(separator: ", "))")
            case .connected:
                connectedAt = Date()
                say("WD connected (host accepted the module list)")
            case .packet(let p) where p.channel != nil && p.channel == session.wd.channelNumber(ControlWire.channelName):
                if control.diagnostics.hostWrites == 0 {
                    say(String(format: "first host write on CTXCTL after %.1f s (%@)", Date().timeIntervalSince(started),
                               logon.isFresh ? "after the fresh-logon marker" : "before any logon marker"))
                }
            case .droppedChannelData(let channel, let bytes): say("dropped \(bytes) B on unregistered ch \(channel)")
            case .terminate(let reason):
                terminateReason = reason
                say("← TERMINATE reason \(reason)")
            case .failure(let text): say("WD failure: \(text)")
            default: break
            }
        default: break
        }
    }

    try await session.start()
    let channel = session.wd.channelNumber(ControlWire.channelName)
    say("CTXCTL registered on ch \(channel.map(String.init) ?? "?")")
    _ = await waitFor(session, 150) { connectedAt != nil && logon.isFresh && !appWindows.isEmpty && control.state == .ready }
    let (fresh, ready) = await onSession(session) { (logon.isFresh, control.state == .ready) }

    var outcome = "not attempted"
    if session.isClosed {
        outcome = "the first session ended before the test"
    } else if !fresh {
        outcome = "not a fresh logon (reconnect?): nothing launched into it"
    } else if !ready {
        // Give a late channel a little longer (open question 1: when the host opens CTXCTL).
        _ = await waitFor(session, 30) { control.state == .ready }
        if await onSession(session, { control.state != .ready }) { outcome = "CTXCTL never became ready (no capability commit)" }
    }
    if outcome == "not attempted", !session.isClosed, await onSession(session, { control.state == .ready }) {
        guard let second = try await secondICA() else { fail("Calculator: not an ICA file") }
        let a = SessionShareKey(ica: ica), b = SessionShareKey(ica: second)
        let diff = b.differences(to: a)
        say("share keys: Editor key \(a.sharingKey == nil ? "absent" : "present"), Rechner key \(b.sharingKey == nil ? "absent" : "present"); "
            + "SSL \(a.sslEnabled == b.sslEnabled ? "equal" : "differs"), endpoint \(a.connectHost == b.connectHost && a.connectPort == b.connectPort ? "equal" : "differs"), "
            + "TWIMode \(a.twiMode == b.twiMode ? "equal" : "differs"), SessionsharingKey \(a.sharingKey == b.sharingKey ? "equal" : "differs")")
        if !b.shares(with: a) {
            outcome = "keys do not match (\(diff.isEmpty ? "not shareable" : diff.joined(separator: ", "))): Calculator not launched; its ICA file is dropped"
        } else {
            let launch = ControlLaunch(ica: second)
            say("launch: InitialProgram \"\(launch.initialProgram)\", command line \(launch.commandLine.isEmpty ? "empty" : "\(launch.commandLine.count) chars")")
            await onSession(session) { knownKeys = Set(appWindows.values) }
            let t0 = Date()
            let result: ControlEngine.LaunchResult = await withCheckedContinuation { c in
                session.launchInSession(launch) { c.resume(returning: $0) }
            }
            say(String(format: "launch result after %.1f s: %@", Date().timeIntervalSince(t0), "\(result)"))
            if result == .started {
                let appeared = await waitFor(session, 20) { !newWindows.isEmpty }
                let windows = await onSession(session) { newWindows }
                outcome = "status 0; " + (appeared ? "new app window(s): " + windows.joined(separator: "; ")
                                                   : "no window of a new app within 20 s")
            } else {
                outcome = "\(result); no fallback connection (the host refuses a second session, D51)"
            }
            // The second ICA file is never connected; its tickets expire unused (docs/55 §9.2).
        }
    }

    var ending: String
    let isFresh = await onSession(session) { logon.isFresh }
    if session.isClosed {
        ending = "session ended by the server" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
    } else if !isFresh {
        await session.close()
        ending = "disconnected (CGP FINISH), not logged off"
    } else {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        if sent {
            say("→ TWI LOGOFF (the whole session, both apps)")
            let end = Date().addingTimeInterval(25)
            while Date() < end, !session.isClosed { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        if session.isClosed {
            ending = "logged off" + (terminateReason.map { " (TERMINATE reason \($0))" } ?? "")
        } else {
            await session.close()
            ending = sent ? "logoff sent but the session did not end in 25 s; disconnected" : "TWI not ready; disconnected"
        }
    }
    let d = await onSession(session) { control.diagnostics }
    let sentNames = await onSession(session) { modulesSent }

    say("\n=== sharetest summary ===")
    say("module: \(d.moduleBytes.count) B " + hexLine(d.moduleBytes, limit: 64) + "; in INIT_RESPONSE: \(sentNames.contains(ControlWire.channelName)); "
        + "ch \(channel.map(String.init) ?? "?")")
    say("CTXCTL host writes \(d.hostWrites); first " + (d.firstHostBytes.map { String(format: "after %.1f s", $0.timeIntervalSince(started)) } ?? "never")
        + "; ready " + (d.readyAt.map { String(format: "after %.1f s", $0.timeIntervalSince(started)) } ?? "never"))
    say("0x00 payload: " + (d.capabilityRequest.map { hexLine($0, limit: 96) } ?? "none"))
    say("  caps [\(d.hostCapabilities.map(\.description).joined(separator: ", "))]")
    say("0x01 sent: " + (d.capabilityResponse.map { hexLine($0, limit: 96) } ?? "none"))
    say("0x02 payload: " + (d.capabilityCommit.map { hexLine($0, limit: 96) } ?? "none"))
    say("  caps [\(d.commitCapabilities.map(\.description).joined(separator: ", "))]; own launch sent (cap 5): \(d.ownLaunchSent)")
    for (i, r) in d.launchRequests.enumerated() { say("0x03 #\(i + 1): \(r.count) B " + hexLine(r, limit: 96)) }
    for (i, r) in d.launchResponses.enumerated() {
        say("0x04 #\(i + 1): " + hexLine(r, limit: 32) + (ControlWire.launchStatus(r).map { " → " + ControlWire.statusName($0) } ?? ""))
    }
    if !d.skippedCommands.isEmpty { say("skipped: " + d.skippedCommands.map { String(format: "0x%02X×%d", $0.key, $0.value) }.joined(separator: ", ")) }
    if let guid = d.sessionGuid { say("session GUID received (\(guid.count) chars, not shown)") }
    say("outcome: \(outcome)")
    say("fresh logon: \(isFresh)")
    say("end: \(ending)")
}

// MARK: - Notepad scratch tab (Notepad tests)

/// Test input into Notepad goes only into a tab this run opened itself. Windows 11 Notepad restores earlier
/// tabs, possibly with unsaved text that is not ours, so nothing may be typed into, copied from or deleted in
/// them. `open` activates Notepad and presses Ctrl+N (Windows 11: a new tab; classic Notepad: a new empty
/// document, and the fresh logon's document is empty, so there is no save prompt). If any captioned window
/// appears (a save prompt, a second window, …) it presses Esc and the test sends no further input. `clear`
/// deletes only text this run typed, and only when no dialog the test opened is still open. The tab itself is
/// never saved; the logoff closes it.
final class NotepadScratch {
    let session: ICASession
    let target: UInt32
    private(set) var opened = false
    private(set) var typed = false
    private var baseline: Set<UInt32> = []

    init(session: ICASession, target: UInt32) {
        self.session = session
        self.target = target
    }

    /// Captioned windows now (id → title), from the TWI model.
    private func captioned() async -> [UInt32: String] {
        await onSession(session) { [session] in
            session.seamless.model.windows.filter { $0.value.kind == .appWindow }.mapValues(\.title)
        }
    }

    private func key(_ code: UInt8, ctrl: Bool) {
        session.sendInput { wd in
            if ctrl { wd.keyScancode(0x1D, up: false) }
            wd.keyScancode(code, up: false)
            wd.keyScancode(code, up: true)
            if ctrl { wd.keyScancode(0x1D, up: true) }
        }
    }

    /// Activates Notepad, Ctrl+N; true if the new tab is ready for test input.
    func open() async throws -> Bool {
        let target = self.target
        session.send { _, twi in twi.activate(windowId: target) }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let before = await captioned()
        baseline = Set(before.keys)
        say("Notepad window \(target) \"\(before[target] ?? "?")\": Ctrl+N (test input goes only into this run's new tab)")
        key(0x31, ctrl: true)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let after = await captioned()
        let extra = after.filter { !baseline.contains($0.key) }
        guard extra.isEmpty, after[target] != nil else {
            say("Ctrl+N: unexpected window(s) " + extra.map { "\($0.key) \"\($0.value)\"" }.joined(separator: ", ")
                + (after[target] == nil ? " (the Notepad window is gone)" : "") + "; Esc, no further input")
            key(0x01, ctrl: false)
            return false
        }
        say("Ctrl+N: no new window; Notepad title now \"\(after[target] ?? "?")\"")
        opened = true
        return true
    }

    /// Call right after typing or pasting into the new tab.
    func markTyped() { typed = true }

    /// Ctrl+A, Delete in this run's tab, so a restored copy of it is empty. Returns the log line.
    func clear() async throws -> String {
        guard opened, typed else { return "cleanup: nothing typed by this run, no keys sent" }
        let left = await captioned().filter { !baseline.contains($0.key) }
        guard left.isEmpty else {
            return "cleanup skipped: window(s) still open (" + left.map { "\($0.key) \"\($0.value)\"" }.joined(separator: ", ")
                + "); the logoff discards the tab"
        }
        let target = self.target
        session.send { _, twi in twi.activate(windowId: target) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        key(0x1E, ctrl: true)
        session.sendInput { wd in
            wd.keyScancodes([0xE0, 0x53], up: false)
            wd.keyScancodes([0xE0, 0x53], up: true)
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        return "cleanup: Ctrl+A, Delete in this run's tab (nothing saved)"
    }
}

// MARK: - Audio test with the Sound control panel

/// Framebuffer crop (0600) of `target` (plus the foreground window if another one is in front, e.g. a dialog
/// it opened), after a full redraw request.
func audioTestScreenshot(_ session: ICASession, target: UInt32, index: Int, file: String = "audiotest-sound",
                         dir: URL = sessionDir) async -> String {
    let url = dir.appendingPathComponent("\(file)-\(index).png")
    session.send { wd, _ in wd.redraw() }
    try? await Task.sleep(nanoseconds: 700_000_000)
    return await onSession(session) {
        let model = session.seamless.model
        guard let fb = session.thinwire.framebuffer, let w = model.windows[target] else { return "screenshot \(index): no framebuffer or window" }
        var r = w.windowRect
        var titles = ["\"\(w.title)\""]
        if let front = model.foregroundWindow, front != target, let f = model.windows[front], f.kind == .appWindow {
            r = TWIRect(left: min(r.left, f.windowRect.left), top: min(r.top, f.windowRect.top),
                        right: max(r.right, f.windowRect.right), bottom: max(r.bottom, f.windowRect.bottom))
            titles.append("foreground \(front) \"\(f.title)\"")
        }
        let rect = CGRect(x: Int(r.left), y: Int(r.top), width: Int(r.right - r.left), height: Int(r.bottom - r.top))
        guard fb.writePNG(to: url, rect: rect) else { return "screenshot \(index): FAILED (empty crop \(rect))" }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return "screenshot \(index): \(url.path) (\(Int(rect.width))x\(Int(rect.height)), \(titles.joined(separator: ", ")))"
    }
}

/// The Sound app part of `audiotest`: window title and screenshot 0; then, only if a sequence was given, exactly
/// those keys, 1.5 s apart, a screenshot after each, and the ch 19 activity per step. Returns the step lines.
func soundAppSteps(session: ICASession, target: UInt32, keys: [AudioTestKeyStep]?, observe: Double) async throws -> [String] {
    guard let audio = session.audio else { return ["no audio engine"] }
    var steps: [String] = []
    let title = await onSession(session) { session.seamless.model.windows[target]?.title ?? "?" }
    say("sound app window \(target) \"\(title)\"")
    steps.append("window \(target) \"\(title)\"")
    session.send { _, twi in twi.activate(windowId: target) }
    try await Task.sleep(nanoseconds: 2_000_000_000)
    steps.append(await audioTestScreenshot(session, target: target, index: 0))
    say(steps.last!)
    guard let keys else {
        steps.append("ICA_AUDIOTEST_KEYS not set: no input sent")
        say(steps.last!)
        return steps
    }
    for (n, step) in keys.enumerated() {
        guard !session.isClosed else {
            steps.append("session closed before step \(n + 1)")
            break
        }
        let before = await onSession(session) { (audio.diagnostics.openCount, audio.diagnostics.writes) }
        say("key \(n + 1)/\(keys.count): \(step)")
        session.sendInput { wd in
            for m in step.modifiers { wd.keyScancode(m, up: false) }
            if step.extended {
                wd.keyScancodes([0xE0, step.scancode], up: false)
                wd.keyScancodes([0xE0, step.scancode], up: true)
            } else {
                wd.keyScancode(step.scancode, up: false)
                wd.keyScancode(step.scancode, up: true)
            }
            for m in step.modifiers.reversed() { wd.keyScancode(m, up: true) }
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let shot = await audioTestScreenshot(session, target: target, index: n + 1)
        let after = await onSession(session) { (audio.diagnostics.openCount, audio.diagnostics.writes) }
        steps.append("step \(n + 1) \(step.text): ch 19 +\(after.0 - before.0) OPEN, +\(after.1 - before.1) WRITEs; \(shot)")
        say(steps.last!)
    }
    // A test sound may start late or last a few seconds; L4: when does the host CLOSE?
    say("observing ch 19 for \(Int(observe)) s (L4: CLOSE timing)")
    let deadline = Date().addingTimeInterval(observe)
    while Date() < deadline, !session.isClosed { try await Task.sleep(nanoseconds: 500_000_000) }
    return steps
}

// MARK: - ACR test (docs/30 §15.6)

func hexBytes(_ text: String) -> [UInt8] {
    let digits = Array(text.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}

/// Sessions/List as one line per session; nil if the call failed.
func acrListSessions(_ label: String, api: StoreSessions) async -> StoreSessionList? {
    do {
        let list = try await api.list()
        try? http.saveCookies(to: cookiePath)
        say("Sessions/List (\(label)): \(list.sessions.count) session(s)" + list.sessions.map {
            "; \($0.shortId) \($0.connectionState.name) apps [\($0.appNames.joined(separator: ", "))]"
        }.joined())
        return list
    } catch {
        say("Sessions/List (\(label)) failed: \(error)")
        return nil
    }
}

/// One connection of the ACR test: logs, milestones, window and Thinwire tracking (session queue).
final class ACRTestConnection {
    let label: String
    let session: ICASession
    var monitor = ACRAttemptMonitor()
    var closedReason: String?
    var gaveUp: CGPTransport.GiveUp?
    var windows: [String] = []

    init(label: String, ica: ICAFile, config: WinstationDriver.Configuration, acr: ACRReconnect?) throws {
        self.label = label
        session = try ICASession(ica: ica, configuration: config, acr: acr)
        let session = self.session
        session.thinwire.log = { [label] in say("[\(label)] " + $0) }
        session.onThinwireInit = { [weak self] info in
            self?.monitor.thinwireInit()
            say("[\(label)] Thinwire INIT \(info.width)x\(info.height) profile \(info.profile)")
        }
        session.seamless.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .channelReady(let host):
                self.monitor.hostInit()
                say("[\(label)] TWI host init: flags 0x\(String(host.flags.rawValue, radix: 16))")
            case .windowAdded(let w):
                self.monitor.windowAdded(kind: w.kind, appKey: w.appKey)
                let line = "window \(w.id) \(w.kind) \"\(w.title)\" \(GuardedLogoff.basename(w.appKey))"
                self.windows.append(line)
                say("[\(label)] TWI " + line)
            default: break
            }
        }
        session.onEvent = { [weak self] event in
            guard let self else { return }
            self.monitor.note(event)
            switch event {
            case .log(let text): say("[\(label)] " + text)
            case .cgpBound(let caps): say("[\(label)] ← CGP bind response: \(caps.map(\.description).joined(separator: ", "))")
            case .channelOpened(let status): say("[\(label)] ← CGP channel open: status \(status)")
            case .detect: say("[\(label)] ← ICA detect, replied")
            case .keepalive: break
            case .suspended(let info): say("[\(label)] CGP suspended: \(info.reason); deadline in \(Int(info.deadline.timeIntervalSinceNow)) s")
            case .resuming(let n): say("[\(label)] CGP resume attempt \(n)")
            case .resumed: say("[\(label)] CGP resumed (unexpected in this test)")
            case .gaveUp(let g):
                self.gaveUp = g
                say("[\(label)] CGP gave up: \(g.message) (\(g.cause))")
            case .closed(let reason):
                self.closedReason = reason
                if let r = session.transport.status.serverFinishReason { self.monitor.serverFinished(reason: r) }
                say("[\(label)] session closed: \(reason)")
            case .wd(let e):
                switch e {
                case .initRequest(let r):
                    say("[\(label)] ← INIT_REQUEST level \(r.level), \(r.capabilities.count) caps; server cap 0x0a: " +
                        (r.capability(WDCapability.acrCookie).map(\.description) ?? "none"))
                case .initResponseSent(let modules, let negotiated):
                    say("[\(label)] → INIT_RESPONSE \(modules.joined(separator: ", ")); WD flags 0x\(session.wd.isACRReconnect ? "1f" : "0f")")
                    say("[\(label)]      negotiated: \(negotiated.map(\.description).joined(separator: ", "))")
                case .connected(let v, let rp, let ep, let caps):
                    say("[\(label)] → INIT_CONNECT_RESPONSE; connected (reducer v\(v), powers \(rp)/\(ep)); final cap 0x0a: " +
                        (caps.first { $0.id == WDCapability.acrCookie }.map(\.description) ?? "none") +
                        "; ACR parameters: " + (WDACRParameters(caps).map(\.description) ?? "none"))
                case .credentialRequest(let answered): say("[\(label)] ← credential request 0x44; answered: \(answered) (strings not shown)")
                case .acrCookie(let length): say("[\(label)] ← ACR cookie (0x41 sub 1): \(length) B, kept in memory (not shown)")
                case .acrQuery(let length): say("[\(label)] ← ACR query (0x41 sub 2) → answered with the cookie (\(length) B, not shown)")
                case .acrOther(let sub, let length): say("[\(label)] ← 0x41 sub \(sub) (\(length) B, not shown)")
                case .terminate(let reason): say("[\(label)] ← TERMINATE reason \(reason); acked")
                case .sessionInfo(let tag, _): say("[\(label)] ← session info \(tag)")
                case .failure(let text): say("[\(label)] WD failure: \(text)")
                case .encryption(let mode): say("[\(label)] encryption established: \(mode)")
                default: break
                }
            }
        }
    }

    func on<T>(_ body: @escaping (ACRTestConnection) -> T) async -> T {
        await withCheckedContinuation { c in session.perform { c.resume(returning: body(self)) } }
    }

    /// Polls `condition` on the session queue every 250 ms; true when met, false on close or timeout.
    func wait(_ seconds: Double, _ condition: @escaping (ACRTestConnection) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await on(condition) { return true }
            if session.isClosed { return false }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return await on(condition)
    }

    /// TWI logoff, then wait for the server to end the session; FINISH if it does not.
    func logoff() async -> String {
        let sent: Bool = await withCheckedContinuation { c in session.logoff { c.resume(returning: $0) } }
        guard sent else {
            await session.close()
            return "no TWI channel to log off: disconnected"
        }
        say("[\(label)] → TWI LOGOFF")
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline, !session.isClosed { try? await Task.sleep(nanoseconds: 250_000_000) }
        if !session.isClosed {
            await session.close()
            return "logoff sent, server did not end the session in 25 s: disconnected"
        }
        return "logged off"
    }
}

func runACRTest(name: String) async {
    setvbuf(stdout, nil, _IOLBF, 0)
    let environment = ProcessInfo.processInfo.environment
    let store = storeClient()
    let api = store.sessions
    let ica: ICAFile
    do {
        let resources = try await store.resources()
        guard let before = await acrListSessions("before", api: api) else { fail("cannot list sessions: refusing to start") }
        guard before.sessions.isEmpty else { fail("\(before.sessions.count) session(s) open: refusing to start (touch nothing)") }
        guard let resource = resources.first(where: { $0.name == name }) else { fail("no resource named \(name)") }
        guard let file = ICAFile(text: try await store.launchICA(resource)) else { fail("not an ICA file") }
        try http.saveCookies(to: cookiePath)
        ica = file
    } catch {
        fail("\(error)")
    }
    var config = WinstationDriver.Configuration()
    config.expanderPowerOffer = WinstationDriver.Configuration.expanderPowerOffer(environment: environment)
    config.logon = WDLogon(ica: ica)
    config.policy.acr = true
    if let hex = environment["ICA_ACR_CAP"] {
        // Discovery: the cap 0x0A body as hex ("ref" = the reference's 12 zero bytes).
        config.policy.acrReplyBody = hex == "ref" ? WDCapabilityPolicy.acrReferenceBody : hexBytes(hex)
    }
    if let form = environment["ICA_ACR_REPLY"].flatMap(ACRReplyForm.init(rawValue:)) { config.acrReplyForm = form }
    if environment["ICA_CREDV2"] == "1" {
        // Discovery: cap 0x12 version 2 and its reply, as the stock client (docs/76 §7.13-7.14).
        config.policy.credentialVersion = 2
        config.credentialsV2 = true
    }
    say("0x41 reply form \(config.acrReplyForm.rawValue), credential v2 \(config.credentialsV2)")
    say("cap 0x0a body offered: " + config.policy.acrReplyBody.map { String(format: "%02x", $0) }.joined(separator: " "))
    config.display = WDDisplay(width: 1920, height: 1080)

    // 1. Fresh logon.
    let first: ACRTestConnection
    do { first = try ACRTestConnection(label: "S1", ica: ica, config: config, acr: nil) } catch { fail("\(error)") }
    do {
        try await first.session.start()
        await first.on { $0.monitor.tlsConnected() }
    } catch { fail("first connect: \(error)") }
    // The logon must be over (fresh logon decided: the post-logon Thinwire INIT), not just a logon console window.
    let up = await first.wait(120) { $0.monitor.logon.isFresh && $0.monitor.appWindows > 0 }
    say(up ? "S1: fresh logon complete, app window seen" : "S1: logon not complete within 120 s")
    if up { try? await Task.sleep(nanoseconds: 5_000_000_000) }
    if up { _ = await first.wait(30) { $0.session.acrReconnect != nil } }
    let readiness = first.session.acrReadiness
    let fresh = await first.on { $0.monitor.logon.isFresh }
    say("S1: fresh logon \(fresh); ACR readiness: " + ((try? readiness.get()).map(\.description) ?? "\(readiness)"))
    guard up, case .success(var acr) = readiness else {
        say("ACR not possible on this connection: logging off, no outage simulated")
        if !first.session.isClosed { say("S1: " + (await first.logoff())) }
        _ = await acrListSessions("after", api: api)
        say("=== result: ACR not available (\((try? readiness.get()).map { _ in "S1 failed" } ?? "\(readiness)")) ===")
        return
    }
    if let typeText = environment["ICA_ACR_TICKET_TYPE"], let type = UInt8(typeText) {
        acr = acr.withTicketType(type)
        say("ICA_ACR_TICKET_TYPE: ticket type byte \(type) instead of the server's")
    }
    let srTimeout = first.session.transport.sessionReliabilityTimeout
    let target = await acrListSessions("established", api: api)?.sessions.first

    // 2. Simulated long outage: hard drop, no resume, SR gives up at T_sr.
    say("outage: hard drop now; resume attempts suppressed; SR should give up after \(Int(srTimeout)) s")
    first.session.transport.testDropNow(suppressResume: true)
    let polls = Date()
    // ICA_ACR_EARLY=<s>: discovery variant, ACR while the server still holds SR: close S1 (no FINISH) n s after the drop.
    if let early = environment["ICA_ACR_EARLY"].flatMap(Double.init) {
        try? await Task.sleep(nanoseconds: UInt64(early * 1_000_000_000))
        say("ICA_ACR_EARLY: closing S1 \(Int(early)) s after the drop, without FINISH (server still holds SR)")
        await first.on { $0.gaveUp = CGPTransport.GiveUp.testEarly }
        await first.session.close()
    }
    while !first.session.isClosed, Date().timeIntervalSince(polls) < srTimeout + 60 {
        try? await Task.sleep(nanoseconds: 30_000_000_000)
        if !first.session.isClosed { _ = await acrListSessions("outage +\(Int(Date().timeIntervalSince(polls))) s", api: api) }
    }
    let gaveUp = await first.on { $0.gaveUp }
    guard first.session.isClosed, let gaveUp else {
        say("SR did not give up in time: closing S1 without FINISH")
        await first.session.close()
        _ = await acrListSessions("after", api: api)
        say("=== result: test aborted (SR did not give up) ===")
        return
    }
    let firstSuspend = first.session.transport.firstSuspendedAt ?? polls
    say("SR gave up \(Int(Date().timeIntervalSince(firstSuspend))) s after the drop: \(gaveUp.message)")
    _ = await acrListSessions("after SR give-up", api: api)

    // 3. ACR: countdown min(acrTimeout, T_sr + acrTimeout − elapsed since the first suspend); attempts every 3 s.
    let budgetEnd = firstSuspend.addingTimeInterval(srTimeout + acr.acrTimeout)
    let countdownEnd = min(Date().addingTimeInterval(acr.acrTimeout), budgetEnd)
    say("ACR: \(acr); countdown \(Int(countdownEnd.timeIntervalSinceNow)) s")
    var attempt = 0
    var outcome: ACRAttemptMonitor.Outcome = .failed("no attempt")
    var connection: ACRTestConnection?
    while Date() < countdownEnd {
        attempt += 1
        let c: ACRTestConnection
        do { c = try ACRTestConnection(label: "ACR\(attempt)", ica: ica, config: config, acr: acr) } catch { fail("\(error)") }
        say("ACR attempt \(attempt): connecting")
        do {
            try await c.session.start()
            await c.on { $0.monitor.tlsConnected() }
            let done = await c.wait(90) { $0.monitor.success != nil || $0.closedReason != nil }
            outcome = await c.on { conn in conn.monitor.success ?? conn.closedReason.map { conn.monitor.verdict(closed: $0) } ?? .failed("timeout") }
            if !done, !c.session.isClosed {
                // Not retried: a connection that hangs (e.g. at a logon screen) may have created a session.
                say("ACR attempt \(attempt): no verdict within 90 s; disconnecting, no further attempt")
                await c.session.close()
                outcome = .hostRefused("no verdict within 90 s (" + "\(await c.on { $0.monitor.verdict(closed: "timeout") })" + ")")
            }
        } catch {
            outcome = .failed("connect: \(error)")
        }
        let m = await c.on { $0.monitor }
        say("ACR attempt \(attempt): \(outcome); bound \(m.bound), WD connected \(m.wdConnected), cookie query " +
            (m.cookieAnswered.map { "answered (\($0) B)" } ?? "none") + ", new cookie " + (m.newCookie.map { "\($0) B" } ?? "none") +
            ", credential request \(m.credentialRequested), logon UI \(m.logon.sawLogonUI), Thinwire INITs \(m.thinwireInits), app windows \(m.appWindows)")
        connection = c
        if outcome == .reconnected || outcome == .newLogon || !outcome.isRetryable { break }
        if !c.session.isClosed { await c.session.close() }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
    }

    // 4. Check the store's view, then log off what this run created.
    let after = await acrListSessions("after ACR", api: api)
    if let target, let after {
        let same = after.sessions.count == 1 && after.sessions[0].sessionId == target.sessionId
        say("same session as before the outage: \(same) (before \(target.shortId), now \(after.sessions.map(\.shortId).joined(separator: ", ")))")
    }
    var ending = "nothing to log off"
    if let c = connection, !c.session.isClosed {
        if outcome == .reconnected { _ = await c.wait(10) { _ in false } }
        ending = await c.logoff()
    }
    try? await Task.sleep(nanoseconds: 3_000_000_000)
    _ = await acrListSessions("end", api: api)
    if let c = connection { for line in await c.on({ $0.windows }) { say("  ACR windows: " + line) } }
    say("=== result: \(outcome) after \(attempt) attempt(s); end: \(ending) ===")
}
