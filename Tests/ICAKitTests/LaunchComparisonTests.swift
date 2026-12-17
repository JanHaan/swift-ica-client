import Foundation
import Testing
@testable import ICAKit

// This representation includes synthetic SOCKS and ticket data. Keep it test-only.
private func summary(_ file: ICAFile, _ env: [String: String]) throws -> String {
    let plan: ICAConnectPlan
    do {
        plan = try ICAConnectPlan(ica: file, environment: env)
    } catch let error as ICAConnectPlan.Failure {
        switch error {
        case .missingAddress: return "missingAddress"
        case .badAddress: return "badAddress"
        case .unsupportedEncryption: return "unsupportedEncryption"
        }
    }
    #expect((plan.refusal(requireTLS: true) != nil) == !plan.tls)
    #expect(plan.refusal(requireTLS: false) == nil)
    let framing: String
    switch plan.framing {
    case .cgp(let ticket): framing = ticket.map { "ticket=" + $0 } ?? "cgp"
    case .raw(nil): framing = "raw"
    case .raw(let socks?):
        framing = "socks=\(socks.host):\(socks.port)/\(socks.username ?? "-")/\(socks.password ?? "-")"
    }
    let choice = EDTChoice.choose(ica: file, plan: plan, environment: env)
    let target = choice.target.map {
        let ip = $0.peerIPv4?.map(String.init).joined(separator: ".") ?? "-"
        return "\($0.host):\($0.port)/\($0.dtlsServerName ?? "-")/\(ip)"
    }
    return [plan.route.rawValue, "\(plan.host):\(plan.port)", plan.tls ? "tls" : "tcp", framing,
            plan.encryption == .basic ? "basic" : "secure", choice.requested.rawValue,
            choice.mode.rawValue, target ?? "-"].joined(separator: " ")
}

@Test func sharedLaunchRouting() throws {
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../rust/tests/launch.txt")
    let cases = try String(contentsOf: path, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
    #expect(!cases.isEmpty)
    for row in cases {
        let parts = row.components(separatedBy: "|")
        try #require(parts.count == 4)
        let file = try #require(ICAFile(text: "[App]\n" + parts[1].replacingOccurrences(of: ",", with: "\n")))
        var env: [String: String] = [:]
        for pair in parts[2].split(separator: ",") {
            let fields = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            try #require(fields.count == 2)
            env[String(fields[0])] = String(fields[1])
        }
        let actual = try summary(file, env)
        #expect(actual.utf8.elementsEqual(parts[3].utf8), "\(parts[0])")
    }
}
