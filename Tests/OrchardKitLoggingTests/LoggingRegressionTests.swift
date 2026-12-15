import Foundation
import Testing
@testable import OrchardKitLogging

// Failure modes: recursive filters, leaked private content, and missing opt-in output.

/// A level filter can safely reuse the inherited verbosity implementation.
@Test func test_filter_delegatingRoute_deliversOnce() {
    let route = DelegatingRoute()
    let logger = Logger(routes: [route])

    logger.log(.info, "ready")

    #expect(route.calls == 1)
    #expect(route.delivered)
}

/// Directly constructed messages must not bypass the default disclosure policy.
@Test func test_message_privatePayload_dropsSensitiveValues() {
    let event = LogMessage(
        level: .info,
        message: "sensitive",
        metadata: ["secret": "value"],
        fileID: "Source",
        function: "run",
        line: 1
    )

    let output = event.renderedMessage

    #expect(output == "[INFO] <private> (Source:1 run)")
}

/// Redaction must precede fan-out, including custom routes and both built-in sinks.
@Test func test_log_defaultPrivacy_hidesTextAndMetadata() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try FileLogRoute(fileURL: url)
    let writer = RecordingOSLogWriter()
    let spy = SpyRoute()
    let logger = Logger(routes: [file, OSLogRoute(writer: writer), spy])

    logger.log(.info, "sensitive", metadata: ["identifier": "secret"])
    file.flushForTesting()

    let event = try #require(spy.messages.first)
    #expect(event.message == "<private>")
    #expect(event.metadata.isEmpty)
    let output = try #require(writer.entries.first?.message)
    #expect(output.contains("[INFO] <private>"))
    #expect(!output.contains("sensitive"))
    #expect(!output.contains("secret"))
    #expect(try String(contentsOf: url, encoding: .utf8) == output + "\n")
}
