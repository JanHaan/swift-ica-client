import Foundation
import Testing
@testable import ICAKit

@Test func directSessionWireParity() throws {
    let url = try #require(Bundle.module.url(forResource: "direct-session", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode([String: [UInt8]].self, from: Data(contentsOf: url))
    let cgp = CGPSession()
    #expect(Array(cgp.bindRequestWithoutTicket()) == vectors["bind"])
    #expect(Array(cgp.channelOpenRequest()) == vectors["open"])
    #expect(WDBuild.scancode(30, up: false) == vectors["key"])
    let (x, y) = WDBuild.normalise(x: 512, y: 384, width: 1024, height: 768)
    #expect(WDBuild.mouse([.init(x: x, y: y, state: .leftDown)]) == vectors["click"])
    let sink = ThinwireTestSink()
    let engine = ThinwireEngine()
    sink.attach(engine)
    for name in ["init", "fill"] {
        engine.receive(Data(try #require(vectors[name])))
    }
    let fb = try #require(engine.framebuffer)
    #expect(fb.pixel(x: 15, y: 15) == 0xffff0000)
    #expect(fb.pixel(x: 30, y: 15) == 0xff000000)
}
