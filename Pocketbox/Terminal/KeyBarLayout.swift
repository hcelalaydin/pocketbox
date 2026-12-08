/// The order, labels and fixed input sequences for the terminal key bar.
nonisolated struct KeyBarLayout {
    enum Key: Hashable, Identifiable {
        case escape, tab, control, option, up, down, left, right, interrupt
        case shiftTab, doubleEscape, newline, reverseSearch, endOfInput, redraw, suspend
        case character(String, alternate: String)

        var id: Self { self }

        var label: (title: String, spoken: String, symbol: String?) {
            switch self {
            case .escape: ("esc", "Escape", nil)
            case .tab: ("tab", "Tab", "arrow.right.to.line")
            case .control: ("ctrl", "Control", nil)
            case .option: ("alt", "Option", nil)
            case .up: ("↑", "Up arrow", "arrow.up")
            case .down: ("↓", "Down arrow", "arrow.down")
            case .left: ("←", "Left arrow", "arrow.left")
            case .right: ("→", "Right arrow", "arrow.right")
            case .interrupt: ("^C", "Interrupt, Control C", nil)
            case .shiftTab: ("⇧tab", "Shift Tab", nil)
            case .doubleEscape: ("esc esc", "Escape twice", nil)
            case .newline: ("⏎ newline", "Insert newline", nil)
            case .reverseSearch: ("^R", "Reverse search, Control R", nil)
            case .endOfInput: ("^D", "End of input, Control D", nil)
            case .redraw: ("^L", "Redraw, Control L", nil)
            case .suspend: ("^Z", "Suspend, Control Z", nil)
            case .character("/", _): ("/", "Slash", nil)
            case .character("@", _): ("@", "At sign", nil)
            case .character(let text, _): (text, text, nil)
            }
        }
    }

    let keys: [Key]

    init(codingAgentKeys: Bool) {
        let leadingKeys: [Key] = [.escape, .tab, .control, .option]
        let arrowsAndInterrupt: [Key] = [.up, .down, .left, .right, .interrupt]
        let slash = Key.character("/", alternate: "\\")
        let at = Key.character("@", alternate: "^")
        let characters: [Key] = [
            .character("|", alternate: "&"), slash, .character("-", alternate: "_"),
            .character("~", alternate: "`"), .character("$", alternate: "#"),
            .character("*", alternate: "%"), .character("\"", alternate: "'"),
            .character("{", alternate: "}"), .character("[", alternate: "]"),
            .character("(", alternate: ")"), .character("<", alternate: ">"),
            .character("=", alternate: "+"), .character(";", alternate: ":"),
            .character("!", alternate: "?"), at,
        ]
        if codingAgentKeys {
            let agentKeys: [Key] = [.shiftTab, .doubleEscape, .newline, .reverseSearch, .endOfInput, .redraw, .suspend]
            keys = leadingKeys + [slash, at] + arrowsAndInterrupt + agentKeys + characters.filter { $0 != slash && $0 != at }
        } else {
            keys = leadingKeys + arrowsAndInterrupt + characters
        }
    }

    /// Arrow bytes depend on the current terminal mode. Modifier keys have no input of their own.
    static func bytes(for key: Key) -> [UInt8]? {
        switch key {
        case .escape: [0x1B]
        case .tab: [0x09]
        case .interrupt: [0x03]
        case .shiftTab: [0x1B, 0x5B, 0x5A]
        case .doubleEscape: [0x1B, 0x1B]
        case .newline: [0x1B, 0x0D]
        case .reverseSearch: [0x12]
        case .endOfInput: [0x04]
        case .redraw: [0x0C]
        case .suspend: [0x1A]
        case .character(let text, _): Array(text.utf8)
        case .control, .option, .up, .down, .left, .right: nil
        }
    }

    /// Ctrl + key maps letters to 0x01...0x1A and the usual punctuation to control codes.
    static func control(for scalar: Unicode.Scalar) -> String? {
        let value = scalar.value
        switch scalar {
        case "a"..."z": return String(UnicodeScalar(value - 96)!)
        case "A"..."Z": return String(UnicodeScalar(value - 64)!)
        case "[": return "\u{1b}"
        case "\\": return "\u{1c}"
        case "]": return "\u{1d}"
        case "^", "~": return "\u{1e}"
        case "_", "-", "/": return "\u{1f}"
        case "@", " ": return "\u{00}"
        default: return nil
        }
    }
}
