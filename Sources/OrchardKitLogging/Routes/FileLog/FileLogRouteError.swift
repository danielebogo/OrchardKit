import Foundation

/// Errors thrown while preparing file-backed logging.
public enum FileLogRouteError: Error {
    /// The route could not create the directory that should contain the log file.
    ///
    /// - Parameters:
    ///   - parentDirectoryURL: The directory URL that could not be created.
    ///   - underlyingError: The filesystem error reported by `FileManager`.
    case failedToCreateParentDirectory(
        parentDirectoryURL: URL,
        underlyingError: any Error
    )

    /// The path that should contain the log file already exists as a non-directory item.
    ///
    /// - Parameter parentDirectoryURL: The existing non-directory item URL.
    case parentPathIsNotDirectory(parentDirectoryURL: URL)

    /// The route could not create the log file.
    ///
    /// - Parameter fileURL: The log file URL that could not be created.
    case failedToCreateFile(fileURL: URL)

    /// The route could not open the log file for writing.
    ///
    /// - Parameters:
    ///   - fileURL: The log file URL that could not be opened.
    ///   - underlyingError: The filesystem error reported while opening the file.
    case failedToOpenFile(
        fileURL: URL,
        underlyingError: any Error
    )
}

/// Preserves the unlabeled constructors used by clients of OrchardKit 0.1.
public extension FileLogRouteError {
    /// Wraps the parent directory creation failure without dropping its original cause.
    @available(*, deprecated, renamed: "failedToCreateParentDirectory(parentDirectoryURL:underlyingError:)")
    static func failedToCreateParentDirectory(
        _ url: URL,
        _ error: any Error
    ) -> Self {
        .failedToCreateParentDirectory(parentDirectoryURL: url, underlyingError: error)
    }

    /// Identifies the path blocking directory creation.
    @available(*, deprecated, renamed: "parentPathIsNotDirectory(parentDirectoryURL:)")
    static func parentPathIsNotDirectory(_ url: URL) -> Self {
        .parentPathIsNotDirectory(parentDirectoryURL: url)
    }

    /// Identifies the file the route could not create.
    @available(*, deprecated, renamed: "failedToCreateFile(fileURL:)")
    static func failedToCreateFile(_ url: URL) -> Self {
        .failedToCreateFile(fileURL: url)
    }

    /// Preserves the underlying file opening failure.
    @available(*, deprecated, renamed: "failedToOpenFile(fileURL:underlyingError:)")
    static func failedToOpenFile(
        _ url: URL,
        _ error: any Error
    ) -> Self {
        .failedToOpenFile(fileURL: url, underlyingError: error)
    }
}
