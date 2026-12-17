import XCTest
@testable import OpenSkyCore

final class CommandParserTests: XCTestCase {
    func testSilenceEndpointingMatchesOpensky() {
        XCTAssertEqual(SpeechEndpointing.silenceMilliseconds, 260)
        XCTAssertEqual(SpeechEndpointing.serverVADSilenceMilliseconds, 260)
        XCTAssertEqual(SpeechEndpointing.onDevicePauseBlocks * SpeechEndpointing.blockMilliseconds, 260)
        XCTAssertEqual(SpeechEndpointing.remotePauseBlocks * SpeechEndpointing.blockMilliseconds, 360)
    }

    func testScrollCommands() {
        XCTAssertEqual(CommandParser.parse("scroll down"), .webView(.scrollBy(dy: 600)))
        XCTAssertEqual(CommandParser.parse("Scroll up."), .webView(.scrollBy(dy: -600)))
        XCTAssertEqual(CommandParser.parse("scroll down a little"), .webView(.scrollBy(dy: 200)))
        XCTAssertEqual(CommandParser.parse("scroll up a little bit more"), .webView(.scrollBy(dy: -200)))
        XCTAssertEqual(CommandParser.parse("scroll down a bit"), .webView(.scrollBy(dy: 200)))
        XCTAssertEqual(CommandParser.parse("scroll down more"), .webView(.scrollBy(dy: 600)))
        XCTAssertEqual(CommandParser.parse("scroll up again"), .webView(.scrollBy(dy: -600)))
        XCTAssertEqual(CommandParser.parse("scroll down 300"), .webView(.scrollBy(dy: 300)))
        XCTAssertEqual(CommandParser.parse("scroll to the top"), .webView(.scrollToTop))
        XCTAssertEqual(CommandParser.parse("scroll to the bottom"), .webView(.scrollToBottom))
        XCTAssertEqual(CommandParser.parse("page down"), .webView(.pageDown))
        XCTAssertEqual(CommandParser.parse("page up"), .webView(.pageUp))
    }

    func testNavigationAndZoomCommands() {
        XCTAssertEqual(CommandParser.parse("go back"), .webView(.goBack))
        XCTAssertEqual(CommandParser.parse("go forward"), .webView(.goForward))
        XCTAssertEqual(CommandParser.parse("zoom in"), .webView(.zoomIn))
        XCTAssertEqual(CommandParser.parse("zoom out"), .webView(.zoomOut))
        XCTAssertEqual(CommandParser.parse("reset zoom"), .webView(.resetZoom))
        XCTAssertEqual(CommandParser.parse("actual size"), .webView(.resetZoom))
        XCTAssertEqual(CommandParser.parse("find on this page"), .webView(.findOnPage))
    }

    func testSessionCommands() {
        XCTAssertEqual(CommandParser.parse("stop"), .session(.stop))
        XCTAssertEqual(CommandParser.parse("Stop!"), .session(.stop))
        XCTAssertEqual(CommandParser.parse("pause"), .session(.pause))
        XCTAssertEqual(CommandParser.parse("resume"), .session(.resume))
    }

    func testOpenCommands() {
        XCTAssertEqual(CommandParser.parse("open calculator"), .intent(.openApp(.calculator)))
        XCTAssertEqual(CommandParser.parse("Open up Safari"), .intent(.openApp(.browser)))
        XCTAssertEqual(CommandParser.parse("open the calculator app"), .intent(.openApp(.calculator)))
        XCTAssertEqual(CommandParser.parse("open my notes"), .intent(.openApp(.notes)))
        XCTAssertEqual(CommandParser.parse("open system settings"), .intent(.openApp(.settings)))
        XCTAssertEqual(CommandParser.parse("open mail, please"), .intent(.openApp(.mail)))
    }

    func testWakePhraseAndPolitePrefixesAreRemoved() {
        XCTAssertEqual(CommandParser.parse("Hey, Open Sky, scroll down"), .webView(.scrollBy(dy: 600)))
        XCTAssertEqual(CommandParser.parse("opensky stop"), .session(.stop))
        XCTAssertEqual(CommandParser.parse("could you scroll up please"), .webView(.scrollBy(dy: -600)))
        XCTAssertEqual(CommandParser.parse("Please, can you go back?"), .webView(.goBack))
        XCTAssertEqual(CommandParser.parse("  please   zoom   in  "), .webView(.zoomIn))
        XCTAssertEqual(CommandParser.spoken("Hey open sky, please Scroll   Down, please."), "scroll down")
    }

    func testTypeKeepsLiteralText() {
        XCTAssertEqual(CommandParser.parse("type Hello, World!"), .webView(.insertText("Hello, World!")))
        XCTAssertEqual(CommandParser.parse("  Type a.b"), .webView(.insertText("a.b")))
        XCTAssertNil(CommandParser.parse("type "))
        XCTAssertNil(CommandParser.parse("typewriter"))
    }

    func testHighlightCommands() {
        XCTAssertEqual(CommandParser.parse("point to the Save button."), .webView(.highlight(label: "Save button")))
        XCTAssertEqual(CommandParser.parse("Highlight Submit"), .webView(.highlight(label: "Submit")))
        XCTAssertEqual(CommandParser.parse("point at Next?"), .webView(.highlight(label: "Next")))
        let long = String(repeating: "a", count: CommandParser.maxHighlightLabelLength + 1)
        XCTAssertNil(CommandParser.parse("highlight " + long))
    }

    func testFreeFormSpeechIsNotShortCircuited() {
        let utterances = [
            "",
            "   ",
            "what is on my screen",
            "scroll down and click the first link",
            "scroll downward",
            "scroll",
            "scroll sideways",
            "scroll down 99999",
            "scroll down -5",
            "don't scroll down",
            "can you help me scroll down this page",
            "stop the music",
            "please stop sending me emails",
            "pause the video",
            "resume my download",
            "open the pod bay doors",
            "open",
            "open sky",
            "open calculator and add two numbers",
            "open my downloads folder",
            "open calculator folder",
            "open chrome",
            "go back to the home page",
            "zoom in on the map",
            "send the email to Sam",
            "delete this message",
            "pay the invoice",
            "click",
            "press enter",
            "how do I go back",
        ]
        for utterance in utterances {
            XCTAssertNil(CommandParser.parse(utterance), "short-circuited: \(utterance)")
        }
    }

    func testFollowUpOnlyAfterCompletedScrollWithinWindow() {
        var parser = CommandParser()
        XCTAssertNil(parser.match("a little more", now: 0))

        let scroll = parser.match("scroll up", now: 0)
        XCTAssertEqual(scroll, .webView(.scrollBy(dy: -600)))
        // Not completed yet: the follow-up is not honoured.
        XCTAssertNil(parser.match("a little more", now: 1))

        parser.completed(.webView(.scrollBy(dy: -600)), now: 2)
        XCTAssertEqual(parser.match("A bit more.", now: 5), .webView(.scrollBy(dy: -200)))
        // The follow-up is consumed by any match.
        XCTAssertNil(parser.match("a little more", now: 6))

        parser.completed(.webView(.scrollBy(dy: 600)), now: 10)
        XCTAssertNil(parser.match("a little more", now: 10 + CommandParser.followUpWindow))

        parser.completed(.webView(.scrollBy(dy: 600)), now: 30)
        XCTAssertEqual(parser.match("scroll a little more", now: 31), .webView(.scrollBy(dy: 200)))

        parser.completed(.webView(.goBack), now: 40)
        XCTAssertNil(parser.match("a little more", now: 41))

        parser.completed(.webView(.scrollBy(dy: 600)), now: 50)
        parser.reset()
        XCTAssertNil(parser.match("a little more", now: 51))
    }

    func testAppTargetResolution() {
        XCTAssertEqual(AppTarget.resolve("Calculator.app"), .calculator)
        XCTAssertEqual(AppTarget.resolve("  System   Settings "), .settings)
        XCTAssertEqual(AppTarget.resolve("Apple Music"), .music)
        XCTAssertNil(AppTarget.resolve("terminal"))
        XCTAssertNil(AppTarget.resolve(""))
    }
}
