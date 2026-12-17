import Foundation

/// One Rust helper per direct store. Treat the response as private.
public struct DirectPlanner: Decodable, CustomStringConvertible {
    public let host: String
    public let port: UInt16
    public let framing: String
    public let tls: Bool
    public var description: String { "Direct launch plan ready" }

    public enum Failure: Error { case unavailable }

    public static func plan(helper: URL, arguments: [String] = [], site: String, user: String,
                            password: String, select: ([String]) -> Int?) throws -> DirectPlanner {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw Failure.unavailable
        }
        try process.run()
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            process.waitUntilExit()
        }
        func send<T: Encodable>(_ value: T) throws {
            try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(value) + Data([10]))
        }
        // The helper waits for selection before writing the second line.
        func receive<T: Decodable>() throws -> T {
            var line = Data()
            while line.last != 10 {
                let part = output.fileHandleForReading.availableData
                guard !part.isEmpty else { throw Failure.unavailable }
                line.append(part)
            }
            guard let result = try? JSONDecoder().decode(T.self, from: line) else { throw Failure.unavailable }
            return result
        }
        try send(["site": site, "user": user, "password": password])
        let names: [String] = try receive()
        guard let index = select(names), names.indices.contains(index) else { throw Failure.unavailable }
        try send(index)
        let result: DirectPlanner = try receive()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.unavailable }
        return result
    }
}
