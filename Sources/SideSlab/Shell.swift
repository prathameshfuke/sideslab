import Foundation

/// Runs the command-line tools the tabs read from.
enum Shell {
    struct Failure: Error { let status: Int32 }

    // Apps opened from Finder get a bare PATH, so look where these tools are usually installed.
    private static let folders = [
        NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
        NSHomeDirectory() + "/.claude/local", "/usr/bin", "/bin", "/usr/sbin",
    ]

    static func find(_ tool: String) -> String? {
        folders.map { $0 + "/" + tool }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 15,
                    extra: [String: String] = [:]) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                // Settings inherited from a Claude session would point claude at the wrong account.
                var environment = ProcessInfo.processInfo.environment
                    .filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") }
                environment.merge(extra) { $1 }
                environment["PATH"] = folders.joined(separator: ":")
                environment["GIT_OPTIONAL_LOCKS"] = "0"
                process.environment = environment
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.currentDirectoryURL = URL(fileURLWithPath: "/")
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { return done.resume(throwing: error) }
                let kill = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                kill.cancel()
                guard process.terminationStatus == 0 else {
                    return done.resume(throwing: Failure(status: process.terminationStatus))
                }
                done.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}
