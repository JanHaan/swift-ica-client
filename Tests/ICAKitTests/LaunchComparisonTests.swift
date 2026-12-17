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

private func checkLaunchCases(rust: PlanFunction? = nil) throws {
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
        if let rust {
            let input = Array((parts[1] + "|" + parts[2]).utf8)
            var output = [UInt8](repeating: 0, count: 4096)
            let capacity = UInt(output.count)
            let count = rust(input, UInt(input.count), &output, capacity)
            try #require((0...output.count).contains(count), "\(parts[0])")
            #expect(output.prefix(count).elementsEqual(actual.utf8), "\(parts[0])")
        }
        #expect(actual.utf8.elementsEqual(parts[3].utf8), "\(parts[0])")
    }
}

@Test func sharedLaunchRouting() throws {
    try checkLaunchCases()
}

// Matches rust/examples/planner.rs. Pointers are borrowed only during the call.
private typealias PlanFunction = @convention(c) (
    UnsafePointer<UInt8>?, UInt, UnsafeMutablePointer<UInt8>?, UInt
) -> Int

@Test(.enabled(if: ProcessInfo.processInfo.environment["ICA_TEST_PLANNER"] != nil))
func rustPlannerIntegration() throws {
    let path = try #require(ProcessInfo.processInfo.environment["ICA_TEST_PLANNER"])
    for _ in 0..<2 {
        let handle = try #require(dlopen(path, RTLD_NOW | RTLD_LOCAL))
        defer {
            let result = dlclose(handle)
            #expect(result == 0)
        }
        let symbol = try #require(dlsym(handle, "ica_test_plan"))
        let rust = unsafeBitCast(symbol, to: PlanFunction.self)
        var sentinel: UInt8 = 42
        let invalid: [UInt8] = [0xff, 124]
        let malformed = Array("Address|".utf8)
        let valid = Array("Address=vda|".utf8)
        let encodingError = rust(invalid, UInt(invalid.count), &sentinel, 1)
        let syntaxError = rust(malformed, UInt(malformed.count), &sentinel, 1)
        let capacityError = rust(valid, UInt(valid.count), &sentinel, 1)
        #expect(encodingError == -1)
        #expect(syntaxError == -1)
        #expect(capacityError == -2)
        #expect(sentinel == 42)
        try checkLaunchCases(rust: rust)
    }
    // A gate filter matching zero tests can otherwise exit successfully.
    try Data().write(to: URL(fileURLWithPath: path + ".exercised"))
}
