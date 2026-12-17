import Foundation
import XCTest
@testable import OpenSkyCore

final class SSEParserTests: XCTestCase {
    private func parseAll(_ chunks: [Data]) -> [SSEEvent] {
        var parser = SSEParser()
        var events: [SSEEvent] = []
        for chunk in chunks {
            events.append(contentsOf: parser.feed(chunk))
        }
        events.append(contentsOf: parser.finish())
        return events
    }

    private func parseAll(_ text: String) -> [SSEEvent] {
        parseAll([Data(text.utf8)])
    }

    func testSingleEvent() {
        XCTAssertEqual(parseAll("data: {\"a\":1}\n\n"), [.data("{\"a\":1}")])
    }

    func testMultipleEventsAndDone() {
        XCTAssertEqual(
            parseAll("data: one\n\ndata: two\n\ndata: [DONE]\n\n"),
            [.data("one"), .data("two"), .done]
        )
    }

    func testCRLFLineEndings() {
        XCTAssertEqual(
            parseAll("data: one\r\n\r\ndata: [DONE]\r\n\r\n"),
            [.data("one"), .done]
        )
    }

    func testCommentsAndKeepAlivesAreIgnored() {
        let text = ": keep-alive\n\n:\n\n: OPENROUTER PROCESSING\ndata: one\n\n: ping\n\ndata: two\n\n"
        XCTAssertEqual(parseAll(text), [.data("one"), .data("two")])
    }

    func testOtherFieldsAreIgnored() {
        let text = "event: message\nid: 7\nretry: 1000\ndata: one\n\nevent: ping\n\n"
        XCTAssertEqual(parseAll(text), [.data("one")])
    }

    func testDataWithoutSpaceAndMultiLineData() {
        XCTAssertEqual(parseAll("data:tight\n\n"), [.data("tight")])
        XCTAssertEqual(parseAll("data: line1\ndata: line2\n\n"), [.data("line1\nline2")])
        // Only one leading space is removed.
        XCTAssertEqual(parseAll("data:  two spaces\n\n"), [.data(" two spaces")])
    }

    func testEventWithoutTrailingBlankLineIsFlushedByFinish() {
        XCTAssertEqual(parseAll("data: one\n\ndata: last"), [.data("one"), .data("last")])
        XCTAssertEqual(parseAll("data: last\n"), [.data("last")])
        XCTAssertEqual(parseAll("data: last\r"), [.data("last")])
        XCTAssertEqual(parseAll(""), [])
    }

    func testChunksSplitAtEveryByte() {
        let text = ": hi\r\n\r\ndata: {\"text\":\"h\u{00E9}llo \u{1F600}\"}\r\n\r\ndata: two\n\ndata: [DONE]\n\n"
        let expected: [SSEEvent] = [.data("{\"text\":\"h\u{00E9}llo \u{1F600}\"}"), .data("two"), .done]
        let bytes = Array(text.utf8)
        XCTAssertEqual(parseAll(bytes.map { Data([$0]) }), expected)
        // Every possible two-way split, including inside "data:", inside
        // CRLF and inside multi-byte characters.
        for index in 0...bytes.count {
            let head = Data(bytes[0..<index])
            let tail = Data(bytes[index..<bytes.count])
            XCTAssertEqual(parseAll([head, tail]), expected, "split at \(index)")
        }
    }

    func testFeedReturnsEventsAsSoonAsTheyAreComplete() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed(Data("data: o".utf8)), [])
        XCTAssertEqual(parser.feed(Data("ne\n".utf8)), [])
        XCTAssertEqual(parser.feed(Data("\ndata: [DO".utf8)), [.data("one")])
        XCTAssertEqual(parser.feed(Data("NE]\n\n".utf8)), [.done])
        XCTAssertEqual(parser.finish(), [])
    }

    // MARK: - Chunk accumulation

    func testAccumulatorJoinsContentAndReadsFinalUsageChunk() throws {
        var accumulator = ChatStreamAccumulator()
        try accumulator.consume("{\"choices\":[{\"delta\":{\"role\":\"assistant\",\"content\":null}}],\"usage\":null}")
        try accumulator.consume("{\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}")
        try accumulator.consume("{\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}")
        XCTAssertNil(accumulator.usage)
        try accumulator.consume("{\"choices\":[],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}")
        XCTAssertEqual(accumulator.text, "Hello")
        XCTAssertEqual(accumulator.chunkCount, 4)
        XCTAssertEqual(accumulator.usage, TokenUsage(promptTokens: 5, completionTokens: 2, totalTokens: 7))
        XCTAssertTrue(accumulator.toolCalls.isEmpty)
    }

    func testAccumulatorAssemblesParallelToolCalls() throws {
        var accumulator = ChatStreamAccumulator()
        try accumulator.consume("{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"b\",\"function\":{\"name\":\"second\",\"arguments\":\"{\"}}]}}]}")
        try accumulator.consume("{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"a\",\"function\":{\"name\":\"first\",\"arguments\":\"{}\"}}]}}]}")
        try accumulator.consume("{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"function\":{\"arguments\":\"}\"}}]}}]}")
        XCTAssertEqual(accumulator.toolCalls, [
            ToolCall(id: "a", name: "first", arguments: "{}"),
            ToolCall(id: "b", name: "second", arguments: "{}"),
        ])
    }

    func testAccumulatorRejectsMalformedChunks() {
        var accumulator = ChatStreamAccumulator()
        XCTAssertThrowsError(try accumulator.consume("{not json")) { error in
            XCTAssertEqual(error as? InferenceError, .malformedResponse)
        }
        XCTAssertThrowsError(try accumulator.consume("{\"choices\":\"nope\"}")) { error in
            XCTAssertEqual(error as? InferenceError, .malformedResponse)
        }
        XCTAssertEqual(accumulator.chunkCount, 0)
    }

    func testExchangeStopsAtDoneAndRejectsEmptyStreams() async throws {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"kept\"}}]}\n\ndata: [DONE]\n\ndata: {\"choices\":[{\"delta\":{\"content\":\" dropped\"}}]}\n\n"
        let transport = MockTransport([
            .response(HTTPResponse(status: 200, body: Data(body.utf8))),
            .response(HTTPResponse(status: 200, body: Data("data: [DONE]\n\n".utf8))),
        ])
        let request = HTTPRequest(
            url: try XCTUnwrap(URL(string: "https://surplus.test/zdr/min50/v1/chat/completions")),
            method: "POST",
            headers: [:],
            body: Data(),
            timeout: 1
        )
        let payload = try await ChatCompletionExchange.send(request, over: transport)
        XCTAssertEqual(payload.text, "kept")
        XCTAssertNil(payload.usage)
        await expectError(InferenceError.malformedResponse) {
            try await ChatCompletionExchange.send(request, over: transport)
        }
    }
}
