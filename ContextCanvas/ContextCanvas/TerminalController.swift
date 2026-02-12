import Darwin
import Foundation
import OSLog

@MainActor
final class TerminalController: ObservableObject {
    private static let logger = Logger(subsystem: "ContextCanvas", category: "Terminal")
    @Published private(set) var output = ""
    @Published private(set) var isShellReady = false
    @Published private(set) var isTaskRunning = false

    private struct ActiveCommand {
        let marker: String
        let startOffset: Int
        let completion: (Int, String) -> Void
    }

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stdoutReadSource: DispatchSourceRead?
    private let ioQueue = DispatchQueue(label: "ContextCanvas.TerminalIO")
    private var activeCommand: ActiveCommand?

    init() {
        startShellIfNeeded()
    }

    deinit {
        stdoutReadSource?.cancel()
        stdoutReadSource = nil
        process?.terminate()
    }

    func runCommand(_ command: String, taskId: String, completion: @escaping (Int, String) -> Void)
        -> Bool
    {
        startShellIfNeeded()
        guard isShellReady else {
            Self.logger.error("runCommand aborted: shell not ready")
            return false
        }
        guard activeCommand == nil else {
            Self.logger.error("runCommand aborted: active command already set")
            return false
        }

        let marker = "__CC_TASK_EXIT_\(taskId.replacingOccurrences(of: "-", with: ""))__"
        activeCommand = ActiveCommand(
            marker: marker, startOffset: output.count, completion: completion)
        isTaskRunning = true

        let wrapped = "\(command)\n__cc_exit=$?\nprintf '\\n\(marker):%s\\n' \"$__cc_exit\"\n"
        Self.logger.debug("runCommand start taskId=\(taskId, privacy: .public)")
        appendOutput("$ \(command)\n")
        writeToShell(wrapped)
        return true
    }

    func sendUserInput(_ input: String) {
        Self.logger.debug("sendUserInput called (count=\(input.count, privacy: .public))")
        let text = input.hasSuffix("\n") ? input : "\(input)\n"
        writeToShell(text)
    }

    func appendSystemMessage(_ message: String) {
        appendOutput("\n\(message)\n")
    }

    private func startShellIfNeeded() {
        if process?.isRunning == true { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f"]
        process.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? ""
        let fallbackPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = existingPath.isEmpty ? fallbackPath : "\(existingPath):\(fallbackPath)"
        env["TERM"] = "dumb"
        env["CLICOLOR"] = "0"
        env["NO_COLOR"] = "1"
        process.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stdoutPipe

        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let active = self.activeCommand {
                    let safeStart = max(0, min(active.startOffset, self.output.count))
                    let startIndex = self.output.index(self.output.startIndex, offsetBy: safeStart)
                    let rawOutput = String(self.output[startIndex...])
                    self.activeCommand = nil
                    active.completion(1, rawOutput)
                }
                self.stdoutReadSource?.cancel()
                self.stdoutReadSource = nil
                self.isShellReady = false
                self.isTaskRunning = false
                self.appendOutput("\n[shell exited]\n")
            }
        }

        do {
            try process.run()
            self.process = process
            self.stdinPipe = stdinPipe
            self.stdoutPipe = stdoutPipe
            installStdoutReadSource(from: stdoutPipe.fileHandleForReading.fileDescriptor)
            isShellReady = true
            Self.logger.debug("shell started successfully")
        } catch {
            appendOutput("\nFailed to start shell: \(error.localizedDescription)\n")
            Self.logger.error("shell start failed: \(error.localizedDescription, privacy: .public)")
            isShellReady = false
            isTaskRunning = false
            activeCommand = nil
        }
    }

    private func installStdoutReadSource(from fd: Int32) {
        stdoutReadSource?.cancel()
        stdoutReadSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        stdoutReadSource?.setEventHandler { [weak self] in
            guard let self else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 {
                if count < 0 {
                    Self.logger.error("read error errno=\(errno, privacy: .public)")
                }
                return
            }
            let data = Data(buffer.prefix(count))
            let text =
                String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                Self.logger.debug("read \(count, privacy: .public) bytes")
                self.appendOutput(text)
            }
        }
        stdoutReadSource?.setCancelHandler { [weak self] in
            guard let self else { return }
            if let stdoutPipe = self.stdoutPipe {
                try? stdoutPipe.fileHandleForReading.close()
            }
        }
        stdoutReadSource?.resume()
    }

    private func writeToShell(_ text: String) {
        startShellIfNeeded()
        guard isShellReady else {
            Self.logger.error(
                "writeToShell skipped (isShellReady=\(self.isShellReady, privacy: .public))"
            )
            return
        }
        guard let stdinPipe else {
            Self.logger.error("writeToShell skipped (stdin pipe missing)")
            return
        }

        let data = Data(text.utf8)
        Self.logger.debug("writeToShell bytes=\(data.count, privacy: .public)")
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
            Self.logger.debug("writeToShell success")
        } catch {
            appendOutput("\nFailed to write to shell\n")
            Self.logger.error("writeToShell error: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func appendOutput(_ text: String) {
        guard !text.isEmpty else { return }
        output.append(sanitizeTerminalText(text))
        checkActiveCommandMarker()
    }

    private func sanitizeTerminalText(_ text: String) -> String {
        // Strip ANSI CSI sequences, OSC sequences, and stray carriage returns.
        let csiPattern = #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#
        let oscPattern = #"\u{001B}\][^\u{0007}\u{001B}]*(\u{0007}|\u{001B}\\)"#
        let withoutCSI = text.replacingOccurrences(
            of: csiPattern, with: "", options: .regularExpression)
        let withoutOSC = withoutCSI.replacingOccurrences(
            of: oscPattern, with: "", options: .regularExpression)
        return withoutOSC.replacingOccurrences(of: "\r", with: "")
    }

    private func checkActiveCommandMarker() {
        guard let active = activeCommand else { return }
        guard let markerRange = output.range(of: "\(active.marker):", options: .backwards) else {
            return
        }

        let codeText =
            output[markerRange.upperBound...]
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""

        guard let exitCode = Int(codeText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return
        }

        let safeStart = max(0, min(active.startOffset, output.count))
        let startIndex = output.index(output.startIndex, offsetBy: safeStart)
        let rawOutput = String(output[startIndex..<markerRange.lowerBound])

        activeCommand = nil
        isTaskRunning = false
        active.completion(exitCode, rawOutput)
    }
}
