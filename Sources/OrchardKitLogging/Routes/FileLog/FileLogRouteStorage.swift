import Foundation

/// Owns one route's handle on its serial queue, independently of the route's lifetime.
final class FileLogRouteStorage {
    /// Serializes the size decision and write even when different paths alias the same file.
    private static let writerLock = NSLock()

    /// The destination whose current target must match the cached descriptor.
    private let logFileURL: URL
    /// Setup operations run outside the shared write lock.
    private let fileSystem: FileLogRouteFileSystem
    /// Identity comes from the open descriptor, not a separate lookup of a mutable path.
    private typealias OpenFile = (handle: FileHandle, device: dev_t, inode: ino_t)
    /// Only the route's serial queue touches this cache after initialization.
    private var file: OpenFile?

    /// Validates the destination synchronously so setup errors reach the route's caller.
    init(
        fileURL: URL,
        fileSystem: FileLogRouteFileSystem
    ) throws {
        self.logFileURL = fileURL
        self.fileSystem = fileSystem
        self.file = try prepareFile()
    }

    /// Appends one complete record, dropping oversized records without disturbing existing data.
    func append(
        _ data: Data,
        maxBytes: Int
    ) {
        if data.count > maxBytes {
            return
        }

        do {
            // Reopening can itself race with rotation. Bound retries if the path keeps changing.
            for _ in 0..<3 {
                let candidate = try file ?? prepareFile()
                file = candidate
                let written = try Self.writerLock.withLock {
                    if !matchesDestination(candidate) {
                        return false
                    }
                    let handle = candidate.handle
                    let size = try handle.seekToEnd()
                    if size > UInt64(maxBytes - data.count) {
                        try handle.truncate(atOffset: 0)
                        try handle.seek(toOffset: 0)
                    }
                    try handle.write(contentsOf: data)
                    return true
                }
                if written {
                    return
                }
                file = nil
            }
        } catch {
            // Background failures drop this record; retry setup on the next accepted write.
            file = nil
        }
    }

    /// Check the current target after acquiring the write lock, following symlinks.
    private func matchesDestination(_ file: OpenFile) -> Bool {
        var target = stat()
        return stat(logFileURL.path, &target) == 0
            && target.st_dev == file.device
            && target.st_ino == file.inode
    }

    /// Creates missing paths and checks that the writable file supports seeking.
    private func prepareFile() throws -> OpenFile {
        try createParentDirectoryIfNeeded()
        try createFileIfNeeded()

        do {
            let handle = try fileSystem.openFileHandle(forWritingTo: logFileURL)
            try handle.seekToEnd()
            var identity = stat()
            if fstat(handle.fileDescriptor, &identity) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return (handle, identity.st_dev, identity.st_ino)
        } catch {
            throw FileLogRouteError.failedToOpenFile(
                fileURL: logFileURL,
                underlyingError: error
            )
        }
    }

    /// Distinguishes a conflicting file from a directory creation failure.
    private func createParentDirectoryIfNeeded() throws {
        let parentDirectory = logFileURL.deletingLastPathComponent()
        var isDirectory = ObjCBool(false)

        if fileSystem.fileManager.fileExists(
            atPath: parentDirectory.path,
            isDirectory: &isDirectory
        ) {
            if isDirectory.boolValue {
                return
            }

            throw FileLogRouteError.parentPathIsNotDirectory(
                parentDirectoryURL: parentDirectory
            )
        }

        do {
            try fileSystem.createDirectory(
                at: parentDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            throw FileLogRouteError.failedToCreateParentDirectory(
                parentDirectoryURL: parentDirectory,
                underlyingError: error
            )
        }
    }

    /// Ensures a concurrent creator cannot replace an already active log.
    private func createFileIfNeeded() throws {
        if fileSystem.fileManager.fileExists(atPath: logFileURL.path) {
            return
        }

        let created = fileSystem.createFile(
            atPath: logFileURL.path,
            contents: Data()
        )
        if created || fileSystem.fileManager.fileExists(atPath: logFileURL.path) {
            return
        }

        throw FileLogRouteError.failedToCreateFile(fileURL: logFileURL)
    }
}
