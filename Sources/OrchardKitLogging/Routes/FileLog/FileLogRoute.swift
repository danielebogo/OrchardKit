import Foundation

/// A route that writes selected log messages to a UTF-8 text file.
///
/// The route writes on a background utility queue, accepts `.info` and `.error` messages, truncates the file when the
/// next write would exceed `maxBytes`, and drops new messages when `maxPendingWrites` are already queued.
public final class FileLogRoute: LogRoute, LogFileLocationProviding, CombinedFilterRoute {
    /// The file URL where messages are written.
    public let logFileURL: URL
    /// The route identity used for logger lookups.
    public let routeType: LogRouteType
    /// The maximum file size in bytes before truncation is attempted.
    ///
    /// This value must be greater than zero; invalid values trigger a precondition failure.
    public let maxBytes: Int
    /// The maximum number of queued writes allowed before new messages are dropped.
    ///
    /// This value must be greater than zero; invalid values trigger a precondition failure.
    public let maxPendingWrites: Int
    /// The maximum verbosity this route accepts.
    public let verbosity: LogVerbosity

    /// Retained by accepted writes until they finish, even after the route is released.
    private let storage: FileLogRouteStorage
    private let writeQueue: DispatchQueue
    private let writeQueueKey = DispatchSpecificKey<Void>()
    private let pendingWrites: DispatchSemaphore

    /// Creates a file route that writes to a specific URL.
    ///
    /// The initializer creates the parent directory and log file when needed, opens the file for appending, and throws if
    /// those setup steps fail. `maxBytes` and `maxPendingWrites` must be greater than zero; invalid values trigger a
    /// precondition failure rather than throwing.
    ///
    /// - Parameters:
    ///   - fileURL: The file URL to write.
    ///   - routeType: The identity used to find this route later.
    ///   - verbosity: The maximum verbosity this route accepts.
    ///   - maxBytes: The maximum file size in bytes before truncation is attempted.
    ///   - maxPendingWrites: The maximum number of queued writes allowed before new messages are dropped.
    ///   - fileManager: The file manager used for directory and file operations.
    /// - Throws: A `FileLogRouteError` when the parent directory, log file, or writable file handle cannot be prepared.
    public convenience init(
        fileURL: URL,
        routeType: LogRouteType = .file,
        verbosity: LogVerbosity = .default,
        maxBytes: Int = 262_144,
        maxPendingWrites: Int = 256,
        fileManager: FileManager = .default
    ) throws {
        try self.init(
            fileURL: fileURL,
            routeType: routeType,
            verbosity: verbosity,
            maxBytes: maxBytes,
            maxPendingWrites: maxPendingWrites,
            fileManager: fileManager,
            writeQueue: Self.makeWriteQueue()
        )
    }

    convenience init(
        fileURL: URL,
        routeType: LogRouteType = .file,
        verbosity: LogVerbosity = .default,
        maxBytes: Int = 262_144,
        maxPendingWrites: Int = 256,
        fileManager: FileManager = .default,
        writeQueue: DispatchQueue
    ) throws {
        try self.init(
            fileURL: fileURL,
            routeType: routeType,
            verbosity: verbosity,
            maxBytes: maxBytes,
            maxPendingWrites: maxPendingWrites,
            fileSystem: FileLogRouteFileSystem(fileManager: fileManager),
            writeQueue: writeQueue
        )
    }

    init(
        fileURL: URL,
        routeType: LogRouteType = .file,
        verbosity: LogVerbosity = .default,
        maxBytes: Int = 262_144,
        maxPendingWrites: Int = 256,
        fileSystem: FileLogRouteFileSystem,
        writeQueue: DispatchQueue
    ) throws {
        precondition(maxBytes > 0, "maxBytes must be greater than zero.")
        precondition(
            maxPendingWrites > 0,
            "maxPendingWrites must be greater than zero."
        )

        self.logFileURL = fileURL
        self.routeType = routeType
        self.verbosity = verbosity
        self.maxBytes = maxBytes
        self.maxPendingWrites = maxPendingWrites
        self.storage = try FileLogRouteStorage(
            fileURL: fileURL,
            fileSystem: fileSystem
        )
        self.writeQueue = writeQueue
        self.pendingWrites = DispatchSemaphore(value: maxPendingWrites)
        self.writeQueue.setSpecific(
            key: writeQueueKey,
            value: ()
        )
    }

    /// Creates a file route using the package default directory and the provided filename.
    ///
    /// `maxBytes` and `maxPendingWrites` must be greater than zero; invalid values trigger a precondition failure rather
    /// than throwing.
    ///
    /// - Parameters:
    ///   - fileName: The filename appended to the default log directory.
    ///   - routeType: The identity used to find this route later.
    ///   - verbosity: The maximum verbosity this route accepts.
    ///   - maxBytes: The maximum file size in bytes before truncation is attempted.
    ///   - maxPendingWrites: The maximum number of queued writes allowed before new messages are dropped.
    ///   - fileManager: The file manager used for directory and file operations.
    /// - Throws: A `FileLogRouteError` when the parent directory, log file, or writable file handle cannot be prepared.
    public convenience init(
        fileName: String = "orchardkit-logs.txt",
        routeType: LogRouteType = .file,
        verbosity: LogVerbosity = .default,
        maxBytes: Int = 262_144,
        maxPendingWrites: Int = 256,
        fileManager: FileManager = .default
    ) throws {
        try self.init(
            fileURL: Self.defaultFileURL(
                fileName: fileName,
                fileManager: fileManager
            ),
            routeType: routeType,
            verbosity: verbosity,
            maxBytes: maxBytes,
            maxPendingWrites: maxPendingWrites,
            fileManager: fileManager
        )
    }

    /// Returns the default URL for a log filename.
    ///
    /// The caches directory is preferred; the file manager's temporary directory is used when no caches directory is
    /// available.
    ///
    /// - Parameters:
    ///   - fileName: The filename to append to the selected base directory.
    ///   - fileManager: The file manager used to locate the base directory.
    public static func defaultFileURL(
        fileName: String = "orchardkit-logs.txt",
        fileManager: FileManager = .default
    ) -> URL {
        let baseDirectory = fileManager.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory

        return baseDirectory.appendingPathComponent(fileName)
    }

    /// Checks whether this level can be logged independently of verbosity.
    public func isEnabled(
        for level: LogLevel
    ) -> Bool {
        level == .info || level == .error
    }

    /// Checks both verbosity and level for direct callers.
    ///
    /// File logging currently accepts `.info` and `.error` messages when the route verbosity includes the requested
    /// verbosity.
    ///
    /// - Parameters:
    ///   - level: The severity of the candidate message.
    ///   - verbosity: The verbosity requested by the log call.
    public func isEnabled(
        for level: LogLevel,
        verbosity: LogVerbosity
    ) -> Bool {
        self.verbosity.includes(verbosity)
            && isEnabled(for: level)
    }

    /// Queues a message for file output.
    ///
    /// If `maxPendingWrites` messages are already queued, the message is dropped instead of blocking the caller.
    /// Accepted writes finish asynchronously even after the route is released.
    public func log(_ message: LogMessage) {
        if pendingWrites.wait(timeout: .now()) == .timedOut {
            return
        }

        let workItem = DispatchWorkItem { [storage, pendingWrites, maxBytes] in
            defer { pendingWrites.signal() }
            storage.append(
                Data("\(message.renderedMessage)\n".utf8),
                maxBytes: maxBytes
            )
        }

        writeQueue.async(execute: workItem)
    }

    func flushForTesting() {
        if DispatchQueue.getSpecific(key: writeQueueKey) != nil {
            return
        }

        writeQueue.sync {}
    }

    private static func makeWriteQueue() -> DispatchQueue {
        DispatchQueue(
            label: "com.orchardkit.logging.file-route",
            qos: .utility
        )
    }
}
