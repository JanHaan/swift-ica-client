import Foundation
import ICAKit
import Testing

@Test func directPlannerIntegration() throws {
    guard let path = ProcessInfo.processInfo.environment["ICA_TEST_WEB"] else { return }
    func run(_ arguments: [String]) throws -> DirectPlanner {
        try DirectPlanner.plan(helper: URL(fileURLWithPath: path), arguments: arguments,
                               site: "https://store.example/Citrix/StoreWeb", user: "example",
                               password: "private-password") { names in
            #expect(names == ["Editor"])
            return 0
        }
    }
    let plan = try run([])
    #expect(plan.host == "app.example")
    #expect(plan.port == 1494)
    #expect(plan.description == "Direct launch plan ready")
    #expect(throws: DirectPlanner.Failure.self) { try run(["reject"]) }
    try Data().write(to: URL(fileURLWithPath: path + ".exercised"))
}
