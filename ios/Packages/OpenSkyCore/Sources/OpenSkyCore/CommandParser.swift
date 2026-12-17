// Ports the deterministic local commands of saadkamal/opensky
// (app/commands.js `spoken`, `withoutCommandPrefix`, `local`, `LocalCommands`;
// app/shortcuts.js `shortcut`; app/controls/map.js `pointTarget`;
// app/speech.js and app/gemini-wire.js endpointing constants),
// commit 555e011, MIT licence. Desktop-only commands (key chords, tabs,
// folders, screen recording) are not ported; "stop", "pause" and "resume"
// are additions for iOS.
import Foundation

/// Silence endpointing used by opensky. Blocks are 20 ms of mono PCM16.
public enum SpeechEndpointing {
    public static let blockMilliseconds = 20
    /// Server VAD silence sent to the realtime providers (gemini-wire.js).
    public static let serverVADSilenceMilliseconds = 260
    /// Local endpointing with on-device transcription: 13 blocks = 260 ms.
    public static let onDevicePauseBlocks = 13
    /// Local endpointing with remote transcription: 18 blocks = 360 ms.
    public static let remotePauseBlocks = 18
    /// The value to use with on-device SpeechAnalyzer.
    public static let silenceMilliseconds = onDevicePauseBlocks * blockMilliseconds
}

/// Apps a command or a model action may open. The app target maps each case
/// to an App Intent, Shortcut or universal link.
public enum AppTarget: String, Sendable, Equatable, CaseIterable {
    case calendar
    case mail
    case calculator
    case notes
    case files
    case browser
    case settings
    case music
    case camera

    private static let aliases: [String: AppTarget] = [
        "safari": .browser,
        "web browser": .browser,
        "default browser": .browser,
        "finder": .files,
        "file explorer": .files,
        "system settings": .settings,
        "system preferences": .settings,
        "photo booth": .camera,
        "apple music": .music,
    ]

    /// "Safari", "Calculator.app" and "system  settings" resolve to listed apps.
    public static func resolve(_ text: String) -> AppTarget? {
        var name = text.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if name.hasSuffix(".app") {
            name.removeLast(4)
        }
        return AppTarget(rawValue: name) ?? aliases[name]
    }
}

/// Actions the in-app WKWebView browser performs. Plain values, no WebKit types.
public enum WebViewAction: Sendable, Equatable {
    /// Positive scrolls down. Same units as opensky (600 default, 200 "a little").
    case scrollBy(dy: Int)
    case scrollToTop
    case scrollToBottom
    case pageUp
    case pageDown
    case goBack
    case goForward
    case zoomIn
    case zoomOut
    case resetZoom
    case findOnPage
    case insertText(String)
    case highlight(label: String)
}

/// Actions performed through App Intents, Shortcuts or universal links.
public enum SystemIntent: Sendable, Equatable {
    case openApp(AppTarget)
}

public enum SessionControl: Sendable, Equatable {
    case stop
    case pause
    case resume
}

/// A Tier 0 command: resolved on device, costs 0 LLM tokens.
public enum LocalCommand: Sendable, Equatable {
    case webView(WebViewAction)
    case intent(SystemIntent)
    case session(SessionControl)
}

/// Exact-match command parser. It never fuzzy-matches: anything that is not
/// a whole known command returns nil and goes to the model untouched.
public struct CommandParser: Sendable {
    /// A short follow-up ("a little more") is only honoured this long after a
    /// completed local scroll.
    public static let followUpWindow: TimeInterval = 15
    public static let maxScroll = 3000
    public static let maxHighlightLabelLength = 96

    private var lastScrollAt: TimeInterval?
    private var lastScrollDirection = 0

    public init() {}

    public mutating func reset() {
        lastScrollAt = nil
        lastScrollDirection = 0
    }

    /// `now` is any monotonic clock in seconds.
    public mutating func match(_ input: String, now: TimeInterval) -> LocalCommand? {
        let previousAt = lastScrollAt
        let previousDirection = lastScrollDirection
        reset()
        if let previousAt,
           now - previousAt < Self.followUpWindow,
           Self.followUps.contains(Self.spoken(input)) {
            return .webView(.scrollBy(dy: previousDirection * 200))
        }
        return Self.parse(input)
    }

    /// Call after a local command ran successfully.
    public mutating func completed(_ command: LocalCommand, now: TimeInterval) {
        if case .webView(.scrollBy(dy: let dy)) = command, dy != 0 {
            lastScrollAt = now
            lastScrollDirection = dy < 0 ? -1 : 1
        }
    }

    // MARK: - Stateless parsing

    private static let followUps: Set<String> = [
        "a little more", "a bit more", "scroll a little more",
    ]

    private static let littleAmounts: Set<String> = [
        "a little", "a little bit", "a bit",
        "a little more", "a little bit more", "a bit more",
    ]

    private static let phrases: [String: LocalCommand] = [
        "go back": .webView(.goBack),
        "go forward": .webView(.goForward),
        "scroll to the top": .webView(.scrollToTop),
        "scroll to the bottom": .webView(.scrollToBottom),
        "page up": .webView(.pageUp),
        "page down": .webView(.pageDown),
        "zoom in": .webView(.zoomIn),
        "zoom out": .webView(.zoomOut),
        "reset zoom": .webView(.resetZoom),
        "actual size": .webView(.resetZoom),
        "find on page": .webView(.findOnPage),
        "find on this page": .webView(.findOnPage),
        "stop": .session(.stop),
        "pause": .session(.pause),
        "resume": .session(.resume),
    ]

    public static func parse(_ input: String) -> LocalCommand? {
        // "type hello" keeps the literal text, including case and punctuation.
        var typed = input.drop(while: { $0.isWhitespace })
        if dropPrefix(&typed, ["type "]),
           !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .webView(.insertText(String(typed)))
        }
        if let label = highlightLabel(input) {
            return .webView(.highlight(label: label))
        }
        let text = spoken(input)
        if let app = openTarget(text) {
            return .intent(.openApp(app))
        }
        if let command = phrases[text] {
            return command
        }
        if let dy = scrollAmount(text) {
            return .webView(.scrollBy(dy: dy))
        }
        return nil
    }

    /// Lowercases, collapses whitespace and removes the wake phrase, polite
    /// prefixes, a trailing "please" and final sentence punctuation.
    static func spoken(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while let last = text.last, last == "." || last == "!" || last == "?" {
            text.removeLast()
        }
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        text = withoutCommandPrefix(text)
        if text.hasSuffix(", please") {
            text.removeLast(8)
        } else if text.hasSuffix(" please") {
            text.removeLast(7)
        }
        return text
    }

    /// Expects lowercased text with single spaces.
    static func withoutCommandPrefix(_ text: String) -> String {
        var rest = Substring(text)

        var wake = rest
        _ = dropPrefix(&wake, ["hey, ", "hey "])
        if dropPrefix(&wake, ["open sky", "opensky"]), dropPrefix(&wake, [", ", " "]) {
            rest = wake
        }

        var polite = rest
        _ = dropPrefix(&polite, ["please, ", "please "])
        if dropPrefix(&polite, ["can you ", "could you "]) {
            rest = polite
        }

        _ = dropPrefix(&rest, ["please, ", "please "])
        return String(rest)
    }

    /// Removes the first matching option (compared case-insensitively) from
    /// the front of `text`. Options must be lowercase.
    private static func dropPrefix(_ text: inout Substring, _ options: [String]) -> Bool {
        for option in options where text.prefix(option.count).lowercased() == option {
            text = text.dropFirst(option.count)
            return true
        }
        return false
    }

    /// "open up safari", "open the calculator app", "open my notes".
    private static func openTarget(_ text: String) -> AppTarget? {
        var rest = Substring(text)
        guard dropPrefix(&rest, ["open "]) else { return nil }
        _ = dropPrefix(&rest, ["up "])
        _ = dropPrefix(&rest, ["my ", "the "])
        var name = String(rest)
        if name.hasSuffix(" app") {
            name.removeLast(4)
        }
        guard !name.isEmpty, name.allSatisfy({ $0 == " " || ("a"..."z").contains($0) }) else {
            return nil
        }
        return AppTarget.resolve(name)
    }

    /// "scroll down", "scroll up a little", "scroll down 300", "scroll up again".
    private static func scrollAmount(_ text: String) -> Int? {
        var rest = Substring(text)
        guard dropPrefix(&rest, ["scroll "]) else { return nil }
        let sign: Int
        if dropPrefix(&rest, ["up"]) {
            sign = -1
        } else if dropPrefix(&rest, ["down"]) {
            sign = 1
        } else {
            return nil
        }
        if rest.isEmpty {
            return sign * 600
        }
        guard dropPrefix(&rest, [" "]) else { return nil }
        let amount = String(rest)
        if littleAmounts.contains(amount) {
            return sign * 200
        }
        if amount == "more" || amount == "again" {
            return sign * 600
        }
        guard amount.allSatisfy({ ("0"..."9").contains($0) }),
              let value = Int(amount),
              value <= maxScroll else {
            return nil
        }
        return sign * value
    }

    /// "point to the Save button", "highlight Submit". The label keeps its case.
    private static func highlightLabel(_ input: String) -> String? {
        var rest = Substring(input.trimmingCharacters(in: .whitespacesAndNewlines))
        guard dropPrefix(&rest, ["point to ", "point at ", "highlight "]) else { return nil }
        _ = dropPrefix(&rest, ["the "])
        if let last = rest.last, last == "." || last == "?" {
            rest = rest.dropLast()
        }
        let label = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...maxHighlightLabelLength).contains(label.count) ? label : nil
    }
}
