import Foundation

/// Finds and runs command-line tools. An app started from Finder does not get the shell's PATH.
public enum Tool {
    public struct Result { public let status: Int32; public let output: String }

    static func find(_ name: String, home: String = NSHomeDirectory()) -> String? {
        var folders = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/Library/pnpm", "\(home)/Library/pnpm/bin", "\(home)/.local/bin",
                       "\(home)/.volta/bin", "\(home)/.bun/bin", "\(home)/.cargo/bin"]
        let versions = "\(home)/.nvm/versions/node"
        let installed = (try? FileManager.default.contentsOfDirectory(atPath: versions)) ?? []
        folders += installed.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(versions)/\($0)/bin" }
        return folders.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Waits for the tool to end. A tool still running after `timeout` seconds is stopped.
    static func run(_ path: String, _ arguments: [String], timeout: Double) -> Result {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        var environment = ProcessInfo.processInfo.environment
        // `pnpm` is a script that needs the `node` next to it.
        environment["PATH"] = (path as NSString).deletingLastPathComponent + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        environment["CI"] = "1"   // no questions, no progress bars
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return Result(status: -1, output: error.localizedDescription) }
        let deadline = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}
