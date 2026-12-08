import Foundation

/// Events the app cares about, found in a guest terminal's output stream.
nonisolated enum TerminalStreamEvent: Equatable, Sendable {
    /// OSC 133;A: the shell is about to draw a prompt (previous command finished).
    case promptStart
    /// OSC 133;B: the prompt is drawn; the user is typing a command.
    case promptEnd
    /// OSC 133;D: the previous command ended, optionally with an exit code.
    case commandFinished(Int?)
    /// OSC 6464;open;<url>: a guest program asked to open a URL.
    case openURL(String)
    /// DECCKM (ESC [ ? 1 h / l): arrow keys must use SS3 (application) or CSI form.
    case applicationCursor(Bool)
}

/// Incremental scanner for the output of a guest terminal. It is fed raw
/// chunks (which can split escape sequences anywhere), reports events, and
/// returns emulator input with private Pocketbox sequences removed and
/// optional progress removal before each prompt start.
nonisolated struct TerminalStreamScanner: Sendable {
    private enum State: Sendable { case ground, escape, csi, osc, oscEscape }

    private var state: State = .ground
    private var sequence: [UInt8] = []   // bytes of the sequence being collected (after ESC)
    private static let maxSequence = 8192

    init() {}

    mutating func scan(_ input: some Collection<UInt8>, endsProgressAtPrompt: Bool = false)
        -> (output: [UInt8], events: [TerminalStreamEvent]) {
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var events: [TerminalStreamEvent] = []

        for byte in input {
            switch state {
            case .ground:
                if byte == 0x1B {
                    state = .escape
                    sequence = []
                } else {
                    output.append(byte)
                }
            case .escape:
                scanEscapeByte(byte, into: &output)
            case .csi:
                sequence.append(byte)
                if (0x40...0x7E).contains(byte) {
                    if let event = Self.csiEvent(sequence) { events.append(event) }
                    flush(&output)
                } else if sequence.count > 64 {
                    flush(&output)
                }
            case .osc, .oscEscape:
                if byte == 0x18 || byte == 0x1A {
                    // Forward the cancellation without a pending ESC that could end the OSC first.
                    sequence.append(byte)
                    flush(&output)
                } else if state == .oscEscape {
                    if byte == UInt8(ascii: "\\") {
                        finishOSC(&output, &events, terminator: [0x1B, byte], endsProgressAtPrompt: endsProgressAtPrompt)
                    } else {
                        // The pending ESC begins a new sequence.
                        flush(&output)
                        state = .escape
                        scanEscapeByte(byte, into: &output)
                    }
                } else if byte == 0x07 {
                    finishOSC(&output, &events, terminator: [byte], endsProgressAtPrompt: endsProgressAtPrompt)
                } else if byte == 0x1B {
                    state = .oscEscape
                } else {
                    sequence.append(byte)
                    if sequence.count > Self.maxSequence { flush(&output) }
                }
            }
        }
        return (output, events)
    }

    private mutating func scanEscapeByte(_ byte: UInt8, into output: inout [UInt8]) {
        if byte == 0x1B {
            output.append(0x1B)
        } else {
            sequence.append(byte)
            switch byte {
            case UInt8(ascii: "]"): state = .osc
            case UInt8(ascii: "["): state = .csi
            default: flush(&output)
            }
        }
    }

    private mutating func flush(_ output: inout [UInt8]) {
        output.append(0x1B)
        output.append(contentsOf: sequence)
        sequence = []
        state = .ground
    }

    private mutating func finishOSC(_ output: inout [UInt8], _ events: inout [TerminalStreamEvent],
                                    terminator: [UInt8], endsProgressAtPrompt: Bool) {
        // sequence = "]" + payload
        let payload = sequence.dropFirst()
        let text = String(decoding: payload, as: UTF8.self)
        var swallow = false
        if text.hasPrefix("6464;") {
            swallow = true
            let parts = text.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count == 3, parts[1] == "open" {
                let url = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !url.isEmpty { events.append(.openURL(url)) }
            }
        } else if text.hasPrefix("133;") {
            let fields = text.dropFirst(4).split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
            let kind = fields.first
            if kind == "A" {
                events.append(.promptStart)
                if endsProgressAtPrompt {
                    // Queue the removal in stream order with SwiftTerm's other progress reports.
                    output.append(contentsOf: "\u{1b}]9;4;0\u{07}".utf8)
                }
            } else if kind == "B" {
                events.append(.promptEnd)
            } else if kind == "D" {
                let code = fields.count > 1 ? Int(fields[1]) : nil
                events.append(.commandFinished(code))
            }
        }
        if !swallow {
            output.append(0x1B)
            output.append(contentsOf: sequence)
            output.append(contentsOf: terminator)
        }
        sequence = []
        state = .ground
    }

    private static func csiEvent(_ sequence: [UInt8]) -> TerminalStreamEvent? {
        // sequence = "[" params final
        guard sequence.count >= 4, sequence[1] == UInt8(ascii: "?"),
              let final = sequence.last, final == UInt8(ascii: "h") || final == UInt8(ascii: "l") else { return nil }
        let params = String(decoding: sequence[2..<(sequence.count - 1)], as: UTF8.self).split(separator: ";")
        guard params.contains("1") else { return nil }
        return .applicationCursor(final == UInt8(ascii: "h"))
    }
}

nonisolated enum TerminalDirectory {
    static func decodeOSC7(_ value: String) -> String? {
        if value.hasPrefix("/") { return value }
        guard let url = URLComponents(string: value), url.scheme?.lowercased() == "file",
              url.query == nil, url.fragment == nil, url.percentEncodedPath.hasPrefix("/") else { return nil }
        return url.percentEncodedPath.removingPercentEncoding
    }
}

nonisolated enum TerminalPasteInput {
    private static let start = Array("\u{1b}[200~".utf8)
    private static let end = Array("\u{1b}[201~".utf8)

    static func bytes(for text: String, bracketed: Bool) -> [UInt8] {
        guard !text.isEmpty else { return [] }
        if bracketed {
            // An embedded closing marker would expose the remaining bytes as typed input.
            let escaped = text.replacingOccurrences(of: "\u{1b}[201~", with: " [201~")
            return start + escaped.utf8 + end
        }

        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        while lines.last?.isEmpty == true { lines.removeLast() }
        return Array(lines.joined(separator: " ").utf8)
    }

    static func isBracketed(_ bytes: some Collection<UInt8>) -> Bool {
        bytes.starts(with: start) && bytes.suffix(end.count).elementsEqual(end)
    }
}

/// Tracks whether a shell is idle at a prompt or running a command, using the
/// prompt marks above plus the Return key typed at the prompt.
nonisolated struct ShellActivity: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case unknown
        case atPrompt
        case running(since: Date)
    }

    private(set) var state: State = .unknown
    private(set) var lastExitCode: Int?
    /// Set when a command that ran at least `reportThreshold` seconds finishes.
    private(set) var lastFinished: (duration: TimeInterval, at: Date)?
    var reportThreshold: TimeInterval = 10

    init() {}

    static func == (lhs: ShellActivity, rhs: ShellActivity) -> Bool {
        lhs.state == rhs.state && lhs.lastExitCode == rhs.lastExitCode
    }

    var isBusy: Bool { if case .running = state { true } else { false } }

    /// Returns the duration of a command that just finished, if it was long enough to report.
    mutating func handle(_ event: TerminalStreamEvent, now: Date = Date()) -> TimeInterval? {
        switch event {
        case .commandFinished(let code):
            lastExitCode = code
            return finish(now: now)
        case .promptStart:
            if isBusy { lastExitCode = nil }
            return finish(now: now)
        case .promptEnd:
            state = .atPrompt
        default:
            break
        }
        return nil
    }

    private mutating func finish(now: Date) -> TimeInterval? {
        defer { state = .atPrompt }
        guard case .running(let since) = state else { return nil }
        let duration = now.timeIntervalSince(since)
        guard duration >= reportThreshold else { return nil }
        lastFinished = (duration, now)
        return duration
    }

    /// The user typed into the terminal. A Return at the prompt starts a command.
    mutating func userTyped(_ bytes: some Collection<UInt8>, now: Date = Date()) {
        guard state == .atPrompt, !TerminalPasteInput.isBracketed(bytes),
              bytes.contains(0x0D) || bytes.contains(0x0A) else { return }
        state = .running(since: now)
    }
}
