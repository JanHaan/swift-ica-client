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
    let literal = try #require(vectors["literalEnd"])
    let bitmap = try literal.withUnsafeBufferPointer { buf throws -> TWBitmap in
        var reader = TWReader(buf)
        return try TWBitmapCodec.decode(format: 0x15, width: 4, height: 3, reader: &reader)
    }
    guard case .rgb(let pixels) = bitmap.pixels else { Issue.record("expected RGB"); return }
    #expect(pixels == [UInt32](repeating: 0x112233, count: 12))
    let sink = ThinwireTestSink()
    let engine = ThinwireEngine()
    sink.attach(engine)
    for name in ["init", "fill"] {
        engine.receive(Data(try #require(vectors[name])))
    }
    let fb = try #require(engine.framebuffer)
    #expect(fb.pixel(x: 15, y: 15) == 0xffff0000)
    #expect(fb.pixel(x: 30, y: 15) == 0xff000000)

    // A resumed virtual write carries INIT, a cached clip and a pattern fill.
    var parser = WDStreamParser()
    let packets = parser.feed(try #require(vectors["resumePattern"])).packets
    let packet = try #require(packets.first)
    #expect(packet.channel == 9)
    engine.receive(Data(packet.payload))
    let painted = try #require(engine.framebuffer)
    #expect(painted.pixel(x: 1, y: 0) == 0xffffffff)
    #expect(painted.pixel(x: 2, y: 0) == 0xff000000)
    #expect(painted.pixel(x: 3, y: 0) == 0xffffffff)
}

@Test func directCachedRLEBoundaries() throws {
    let url = try #require(Bundle.module.url(forResource: "direct-session", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode([String: [UInt8]].self, from: Data(contentsOf: url))
    // Each cache object is drawn via 0xA1. The last run crosses the bitmap end.
    let red: UInt32 = 0xffff0000, black: UInt32 = 0xff000000
    let cases: [(String, [[UInt32]])] = [
        // V1 BGR literal and an escaped fill.
        ("terminalFill", Array(repeating: Array(repeating: 0xff112233, count: 6), count: 2)),
        // V2 new colour and odd cache hit, then copy above across rows.
        ("terminalCopy", Array(repeating: [0xff123456, 0xffb8b8b8, 0xffb8b8b8, black], count: 3)),
        // V2 RGB555. A non-explicit fill emits a break pixel before the copy.
        ("terminalBreak", [Array(repeating: red, count: 8), [red, black, red, red, red, red, red, red]])
    ]
    for (name, rows) in cases {
        let sink = ThinwireTestSink()
        let engine = ThinwireEngine()
        sink.attach(engine)
        engine.receive(Data(try #require(vectors["init"])))
        engine.receive(Data(try #require(vectors[name])))
        #expect(engine.stats.errors == 0)
        let fb = try #require(engine.framebuffer)
        for (y, row) in rows.enumerated() {
            for (x, pixel) in row.enumerated() {
                #expect(fb.pixel(x: x, y: y) == pixel)
            }
            #expect(fb.pixel(x: row.count, y: y) == black)
        }
        #expect(fb.pixel(x: 0, y: rows.count) == black)
    }
}
