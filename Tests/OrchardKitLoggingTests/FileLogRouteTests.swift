import Foundation
import Testing
@testable import OrchardKitLogging

// Failure modes:
// - Parent directory creation fails
// - Parent path exists as a file
// - Log file creation fails
// - Writable file handle cannot be opened
// - A suspended write outlives its route and leaves a consumed semaphore
// - Independent handles overwrite records or use stale lengths after truncation
// - Unlinked or replaced paths leave the route writing to the wrong inode
// - Symlink attributes do not reflect the writable target's length
// - Atomic replacement requires directory write permission

/// Builds short, reproducible records for byte-exact file comparisons.
private func fileRecord(_ text: String) -> LogMessage {
    LogMessage(
        level: .info,
        privacy: .public,
        message: text,
        fileID: "file",
        function: "log",
        line: 1
    )
}

/// Verifies that accepted work survives teardown without keeping the route alive.
@Test("FileLogRoute drains an accepted write after release on a suspended queue")
func test_fileLogRoute_suspendedRelease_drainsPendingWrite() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let queue = DispatchQueue(label: "FileLogRouteTests.release")
    var route: FileLogRoute? = try FileLogRoute(
        fileURL: url,
        maxPendingWrites: 1,
        writeQueue: queue
    )
    let isReleased = { [weak route] in route == nil }
    let record = fileRecord("accepted")

    queue.suspend()
    route?.log(record)
    route = nil
    #expect(isReleased())
    queue.resume()
    queue.sync {}

    #expect(try Data(contentsOf: url) == Data("\(record.renderedMessage)\n".utf8))
}

/// Forces stale offsets by opening both writers before either one appends.
@Test("FileLogRoute shares the current end and byte limit across routes")
func test_fileLogRoute_alternatingWriters_appendAndTruncateAtCurrentEnd() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let first = fileRecord("aaa")
    let second = fileRecord("bbb")
    let pair = Data("\(first.renderedMessage)\n\(second.renderedMessage)\n".utf8)
    let a = try FileLogRoute(
        fileURL: url,
        maxBytes: pair.count
    )
    let b = try FileLogRoute(
        fileURL: url,
        maxBytes: pair.count
    )

    for _ in 0..<2 {
        a.log(first)
        a.flushForTesting()
        b.log(second)
        b.flushForTesting()

        #expect(try Data(contentsOf: url) == pair)
    }
}

/// Verifies complete records from overlapping queues without assuming their relative order.
@Test("FileLogRoute preserves both writers' records during a burst")
func test_fileLogRoute_concurrentQueues_preserveAllRecords() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let routes = try [FileLogRoute(fileURL: url), FileLogRoute(fileURL: url)]
    let records = (0..<128).map { fileRecord("record-\($0)") }

    for (index, record) in records.enumerated() {
        routes[index % routes.count].log(record)
    }
    for route in routes {
        route.flushForTesting()
    }

    let contents = try String(
        contentsOf: url,
        encoding: .utf8
    )
    let lines = contents.split(separator: "\n").map(String.init)
    #expect(lines.sorted() == records.map(\.renderedMessage).sorted())
}

/// Checks that queued writes find the current destination, even for a same-size replacement.
@Test("FileLogRoute follows the path after it is unlinked or replaced", arguments: [false, true])
func test_fileLogRoute_changedPath_writesToCurrentFile(replace: Bool) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("old\n".utf8).write(to: url)
    let route = try FileLogRoute(fileURL: url)
    let record = fileRecord("current")
    let prefix = replace ? "new\n" : ""
    if replace {
        try Data(prefix.utf8).write(
            to: url,
            options: .atomic
        )
    } else {
        try FileManager.default.removeItem(at: url)
    }

    route.log(record)
    route.flushForTesting()

    #expect(try Data(contentsOf: url) == Data("\(prefix)\(record.renderedMessage)\n".utf8))
}

/// A rotation during reopening must not allow truncation of the archived descriptor.
@Test func test_fileLogRoute_rotationDuringReopen_preservesArchive() throws {
    let manager = FileManager.default
    let url = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let archive = url.appendingPathExtension("old")
    defer {
        try? manager.removeItem(at: url)
        try? manager.removeItem(at: archive)
    }
    let record = fileRecord("current")
    let expected = Data("\(record.renderedMessage)\n".utf8)
    let original = Data(repeating: 65, count: expected.count)
    var rotate = false
    let system = FileLogRouteFileSystem(openFileHandle: { path in
        let handle = try FileHandle(forWritingTo: path)
        if rotate {
            rotate = false
            try manager.moveItem(at: path, to: archive)
            try Data().write(to: path)
        }
        return handle
    })
    let route = try FileLogRoute(
        fileURL: url,
        maxBytes: expected.count,
        fileSystem: system,
        writeQueue: DispatchQueue(label: "rotation")
    )

    try original.write(to: url, options: .atomic)
    rotate = true
    route.log(record)
    route.flushForTesting()

    #expect(try Data(contentsOf: archive) == original)
    #expect(try Data(contentsOf: url) == expected)
}

/// Makes the link shorter than the available space while its target fills the limit.
@Test("FileLogRoute measures and truncates the symlink target")
func test_fileLogRoute_symlink_boundsTargetWithoutReplacingLink() throws {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(
        at: directory,
        withIntermediateDirectories: true
    )
    defer { try? manager.removeItem(at: directory) }
    let target = directory.appendingPathComponent("log")
    let link = directory.appendingPathComponent("link")
    let record = fileRecord("target")
    let expected = Data("\(record.renderedMessage)\n".utf8)
    let limit = expected.count + 4
    let fullFile = Data(
        repeating: 65,
        count: limit
    )
    try fullFile.write(to: target)
    try manager.createSymbolicLink(
        atPath: link.path,
        withDestinationPath: "log"
    )
    let route = try FileLogRoute(
        fileURL: link,
        maxBytes: limit
    )

    route.log(record)
    route.flushForTesting()

    #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == "log")
    #expect(try Data(contentsOf: target) == expected)
}

/// A second hard link also detects replacement when running with elevated privileges.
@Test("FileLogRoute truncates a writable file in a read-only directory")
func test_fileLogRoute_readOnlyParent_truncatesInPlace() throws {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(
        at: directory,
        withIntermediateDirectories: true
    )
    defer {
        try? manager.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path
        )
        try? manager.removeItem(at: directory)
    }
    let url = directory.appendingPathComponent("log")
    let alias = directory.appendingPathComponent("alias")
    let record = fileRecord("next")
    let expected = Data("\(record.renderedMessage)\n".utf8)
    try Data("old".utf8).write(to: url)
    try manager.linkItem(
        at: url,
        to: alias
    )
    try manager.setAttributes(
        [.posixPermissions: 0o555],
        ofItemAtPath: directory.path
    )
    let route = try FileLogRoute(
        fileURL: url,
        maxBytes: expected.count
    )

    route.log(record)
    route.flushForTesting()

    #expect(try Data(contentsOf: url) == expected)
    #expect(try Data(contentsOf: alias) == expected)
}

@Test("FileLogRoute writes only info and error logs")
func fileLogRouteWritesOnlyInfoAndErrorLogs() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        maxBytes: 4_096,
        fileManager: fileManager
    )
    let logger = OrchardKitLogging.Logger(routes: [fileRoute])

    logger.log(
        .debug,
        "debug",
        privacy: .public
    )
    logger.log(
        .info,
        "info",
        privacy: .public
    )
    logger.log(
        .error,
        "error",
        privacy: .public
    )
    logger.log(
        .warning,
        "warning",
        privacy: .public
    )
    fileRoute.flushForTesting()

    let contents = try String(
        contentsOf: fileURL,
        encoding: .utf8
    )

    #expect(contents.contains("[INFO] info"))
    #expect(contents.contains("[ERROR] error"))
    #expect(!contents.contains("[DEBUG]"))
    #expect(!contents.contains("[WARNING]"))
}

@Test("FileLogRoute skips low verbosity logs by default")
func fileLogRouteSkipsLowVerbosityLogsByDefault() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        maxBytes: 4_096,
        fileManager: fileManager
    )
    let logger = OrchardKitLogging.Logger(routes: [fileRoute])

    logger.log(
        .info,
        "default info",
        privacy: .public
    )
    logger.log(
        .info,
        "low info",
        verbosity: .low,
        privacy: .public
    )
    fileRoute.flushForTesting()

    let contents = try String(
        contentsOf: fileURL,
        encoding: .utf8
    )

    #expect(contents.contains("[INFO] default info"))
    #expect(!contents.contains("[INFO] low info"))
}

@Test("FileLogRoute can include low verbosity logs")
func fileLogRouteCanIncludeLowVerbosityLogs() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        verbosity: .low,
        maxBytes: 4_096,
        fileManager: fileManager
    )
    let logger = OrchardKitLogging.Logger(routes: [fileRoute])

    logger.log(
        .info,
        "default info",
        privacy: .public
    )
    logger.log(
        .info,
        "low info",
        verbosity: .low,
        privacy: .public
    )
    fileRoute.flushForTesting()

    let contents = try String(
        contentsOf: fileURL,
        encoding: .utf8
    )

    #expect(contents.contains("[INFO] default info"))
    #expect(contents.contains("[INFO] low info"))
}

@Test("FileLogRoute caps file size")
func fileLogRouteCapsFileSize() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let maxBytes = 128
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        maxBytes: maxBytes,
        fileManager: fileManager
    )
    let logger = OrchardKitLogging.Logger(routes: [fileRoute])

    for index in 0..<30 {
        logger.log(
            .info,
            "payload-\(index)-abcdefghijklmnopqrstuvwxyz",
            privacy: .public
        )
    }
    fileRoute.flushForTesting()

    let attributes = try #require(
        try? fileManager.attributesOfItem(atPath: fileURL.path)
    )
    let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
    #expect(fileSize <= maxBytes)
}

@Test(
    "FileLogRoute keeps the next writable message after truncation",
    .bug("https://github.com/danielebogo/OrchardKit/issues/4")
)
func fileLogRouteKeepsNextWritableMessageAfterTruncation() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    func readLogContents() throws -> String {
        try String(
            contentsOf: fileURL,
            encoding: .utf8
        )
    }

    let firstMessage = LogMessage(
        level: .info,
        privacy: .public,
        message: "before-truncation-marker-abcdefghijklmnopqrstuvwxyz",
        fileID: "FileLogRouteTests.swift",
        function: "fileLogRouteKeepsNextWritableMessageAfterTruncation()",
        line: 1
    )
    let sentinelMessage = LogMessage(
        level: .info,
        privacy: .public,
        message: "after-truncation-sentinel",
        fileID: "FileLogRouteTests.swift",
        function: "fileLogRouteKeepsNextWritableMessageAfterTruncation()",
        line: 2
    )
    let firstByteCount = "\(firstMessage.renderedMessage)\n".utf8.count
    let sentinelByteCount = "\(sentinelMessage.renderedMessage)\n".utf8.count
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        maxBytes: firstByteCount + sentinelByteCount - 1,
        fileManager: fileManager
    )

    fileRoute.log(firstMessage)
    fileRoute.flushForTesting()

    let initialContents = try readLogContents()

    #expect(initialContents.contains("before-truncation-marker"))

    fileRoute.log(sentinelMessage)
    fileRoute.flushForTesting()

    let truncatedContents = try readLogContents()

    #expect(truncatedContents.contains("after-truncation-sentinel"))
    #expect(truncatedContents.contains("before-truncation-marker") == false)
}

@Test("FileLogRoute fails when parent path is not a directory")
func fileLogRouteFailsWhenParentPathIsNotDirectory() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let parentFileURL = directoryURL.appendingPathComponent("not-a-directory")
    _ = fileManager.createFile(
        atPath: parentFileURL.path,
        contents: Data()
    )
    let fileURL = parentFileURL.appendingPathComponent("orchardkit-file-route.log")
    let expectedURL = fileURL.deletingLastPathComponent()
    expectFileLogRouteInitializationFailure(
        expectedDescription: "parentPathIsNotDirectory for \(expectedURL.path)"
    ) {
        _ = try FileLogRoute(
            fileURL: fileURL,
            maxBytes: 4_096,
            fileManager: fileManager
        )
    } matches: { error in
        if case .parentPathIsNotDirectory(parentDirectoryURL: let url) = error {
            return url == expectedURL
        }

        return false
    }
}

@Test("FileLogRoute fails when parent directory creation fails")
func fileLogRouteFailsWhenParentDirectoryCreationFails() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let expectedURL = fileURL.deletingLastPathComponent()
    let fileSystem = FileLogRouteFileSystem(
        fileManager: fileManager,
        createDirectory: { _, _ in
            throw CocoaError(.fileWriteNoPermission)
        }
    )

    expectFileLogRouteInitializationFailure(
        expectedDescription: "failedToCreateParentDirectory for \(expectedURL.path)"
    ) {
        _ = try FileLogRoute(
            fileURL: fileURL,
            maxBytes: 4_096,
            fileSystem: fileSystem,
            writeQueue: DispatchQueue(label: "FileLogRouteTests.parent-directory-failure")
        )
    } matches: { error in
        if case .failedToCreateParentDirectory(parentDirectoryURL: let url, underlyingError: _) = error {
            return url == expectedURL
        }

        return false
    }
}

@Test("FileLogRoute fails when file creation fails")
func fileLogRouteFailsWhenFileCreationFails() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let fileSystem = FileLogRouteFileSystem(
        fileManager: fileManager,
        createFile: { _, _ in false }
    )

    expectFileLogRouteInitializationFailure(
        expectedDescription: "failedToCreateFile for \(fileURL.path)"
    ) {
        _ = try FileLogRoute(
            fileURL: fileURL,
            maxBytes: 4_096,
            fileSystem: fileSystem,
            writeQueue: DispatchQueue(label: "FileLogRouteTests.file-creation-failure")
        )
    } matches: { error in
        if case .failedToCreateFile(fileURL: let url) = error {
            return url == fileURL
        }

        return false
    }
}

@Test("FileLogRoute fails when file handle cannot open")
func fileLogRouteFailsWhenFileHandleCannotOpen() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let fileSystem = FileLogRouteFileSystem(
        fileManager: fileManager,
        openFileHandle: { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
    )

    expectFileLogRouteInitializationFailure(
        expectedDescription: "failedToOpenFile for \(fileURL.path)"
    ) {
        _ = try FileLogRoute(
            fileURL: fileURL,
            maxBytes: 4_096,
            fileSystem: fileSystem,
            writeQueue: DispatchQueue(label: "FileLogRouteTests.file-open-failure")
        )
    } matches: { error in
        if case .failedToOpenFile(fileURL: let url, underlyingError: _) = error {
            return url == fileURL
        }

        return false
    }
}

@Test("FileLogRoute drops writes when pending limit is reached")
func fileLogRouteDropsWritesWhenPendingLimitIsReached() throws {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fileManager.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
    )
    defer {
        try? fileManager.removeItem(at: directoryURL)
    }

    let fileURL = directoryURL.appendingPathComponent("orchardkit-file-route.log")
    let writeQueue = DispatchQueue(label: "FileLogRouteTests.suspended")
    let fileRoute = try FileLogRoute(
        fileURL: fileURL,
        maxBytes: 4_096,
        maxPendingWrites: 1,
        fileManager: fileManager,
        writeQueue: writeQueue
    )
    let logger = OrchardKitLogging.Logger(routes: [fileRoute])

    writeQueue.suspend()
    logger.log(
        .info,
        "first",
        privacy: .public
    )
    logger.log(
        .info,
        "second",
        privacy: .public
    )
    writeQueue.resume()
    fileRoute.flushForTesting()

    let contents = try String(
        contentsOf: fileURL,
        encoding: .utf8
    )

    #expect(contents.contains("[INFO] first"))
    #expect(!contents.contains("[INFO] second"))
}

@Test("FileLogRoute supports custom file name initializer")
func fileLogRouteSupportsCustomFileNameInitializer() throws {
    let fileManager = FileManager.default
    let fileName = "orchardkit-\(UUID().uuidString).log"
    let fileRoute = try FileLogRoute(
        fileName: fileName,
        maxBytes: 512,
        fileManager: fileManager
    )
    defer {
        try? fileManager.removeItem(at: fileRoute.logFileURL)
    }

    #expect(fileRoute.logFileURL.lastPathComponent == fileName)
}

/// Asserts that `FileLogRoute` initialization fails with the expected route error.
///
/// - Parameters:
///   - expectedDescription: A readable description of the expected error case and context.
///   - operation: The initialization operation expected to throw.
///   - expectedErrorMatches: A matcher that verifies the exact error case and associated values.
private func expectFileLogRouteInitializationFailure(
    expectedDescription: String,
    operation: () throws -> Void,
    matches expectedErrorMatches: (FileLogRouteError) -> Bool
) {
    do {
        try operation()
        Issue.record("Expected \(expectedDescription).")
    } catch let error as FileLogRouteError {
        #expect(
            expectedErrorMatches(error),
            "Expected \(expectedDescription), got \(error)."
        )
    } catch {
        Issue.record("Expected \(expectedDescription), got \(error).")
    }
}
