import Foundation

enum BuildError: LocalizedError {
    case toolNotFound(String)
    case cancelled
    case timedOut

    var errorDescription: String? {
        switch self {
        case .toolNotFound(let tool):
            "Could not find \(tool). Install MacTeX (tug.org/mactex) or add it to /Library/TeX/texbin."
        case .cancelled: "Build stopped"
        case .timedOut: "Build timed out"
        }
    }
}

/// Runs one TeX tool at a time, streams its output, and can be stopped.
final class BuildService {
    private var current: RunningProcess?
    private var stopReason: BuildError?

    var timeout: Duration = .seconds(300)

    func run(_ tool: String, _ arguments: [String], in directory: URL,
             onOutput: @escaping @MainActor @Sendable (String) -> Void) async throws -> Int32 {
        guard let executable = TeXEnvironment.find(tool) else { throw BuildError.toolNotFound(tool) }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = TeXEnvironment.processEnvironment
        // No stdin: if TeX ever asks for input it gets EOF instead of hanging.
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in onOutput(text) }
        }

        let running = RunningProcess(process)
        current = running
        stopReason = nil

        let watchdog = Task { [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.stop(reason: .timedOut)
        }
        defer {
            watchdog.cancel()
            current = nil
        }

        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }

        // Give the pipe a moment to flush the last output.
        try? await Task.sleep(for: .milliseconds(50))
        if let stopReason { throw stopReason }
        return status
    }

    func stop() {
        stop(reason: .cancelled)
    }

    private func stop(reason: BuildError) {
        guard let current, current.process.isRunning else { return }
        stopReason = reason
        current.terminateTree()
    }
}

/// Wraps a `Process` so it can be terminated together with its children (latexmk spawns the engine).
private nonisolated final class RunningProcess: @unchecked Sendable {
    let process: Process

    init(_ process: Process) { self.process = process }

    func terminateTree() {
        let pid = process.processIdentifier
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-TERM", "-P", String(pid)]
        try? pkill.run()
        pkill.waitUntilExit()
        process.terminate()

        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
