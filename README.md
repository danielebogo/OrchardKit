# OrchardKit

OrchardKit is a Swift Package that groups reusable modules for Apple-platform apps.

Current library products:
- `OrchardKit`
- `OrchardKitLogging`

Supported platforms:
- iOS 15+
- tvOS 15+
- macOS 12+

## Requirements

OrchardKit requires Swift 6.2 or newer. When building with Xcode, use Xcode 26 or newer.

## OrchardKitLogging

`OrchardKitLogging` is a simple route-based logger.

The logger itself does one job:
- build a `LogMessage`
- send it to every route enabled for that level

A route decides:
- whether a level should be handled
- where the message should go

Out of the box the package includes:
- `OSLogRoute` for Apple unified logging
- `FileLogRoute` for writing support logs to a text file

## Add The Package

OrchardKit is distributed through SemVer tags. Depend on a versioned release
instead of a mutable branch so package resolution stays predictable.
During the `0.x` series, use an up-to-next-minor requirement so minor-version
API changes require an explicit package update.

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyApp",
    platforms: [.iOS(.v15), .tvOS(.v15), .macOS(.v12)],
    dependencies: [
        .package(
            url: "https://github.com/danielebogo/OrchardKit.git",
            .upToNextMinor(from: "0.2.0")
        )
    ],
    targets: [
        .target(
            name: "MyApp",
            dependencies: [
                .product(
                    name: "OrchardKitLogging",
                    package: "OrchardKit"
                )
            ]
        )
    ]
)
```

Import the logging module where you need it:

```swift
import OrchardKitLogging
```

## Migrating from 0.1

- **Private by default:** both `Logger.log` and direct `LogMessage` construction replace the text with `<private>` and discard metadata before any route sees the event. Level, timestamp and source location remain available. Do not put secrets in source fields. Use `privacy: .public` only for text and metadata safe to persist in full.
- **Existing logs are not sanitized.** Rotate or remove old files according to your retention policy before sharing support logs. Upgrading only changes new entries.
- Ordinary calls still compile. Stored references to `Logger.log` or `LogMessage.init` must include the new privacy parameter or use a closure that supplies the intended policy.
- Custom routes can implement either filter, both or neither. The logger requires both filters to pass. The default level filter accepts all levels; the default verbosity filter accepts only `.default`. A direct call to one filter no longer implies the other.
- The first-file helpers now return the first file-backed route, including custom routes. Use `logFileURL(for: .file)` to select only the default kind.
- Prefer labeled error constructors such as `.failedToCreateFile(fileURL: url)`. The unlabeled forms are deprecated.
- For typed defaults add the `OrchardKit` product and import Foundation and OrchardKit. Create concrete keys for `String`, `Bool`, `Int`, `Float`, `Double`, `Data`, `Date`, `URL` or `[String]`. Generic helpers can receive a key and use the subscript or `UserDefault`. Encode other models explicitly as `Data` and migrate existing values before changing representation.

## Create A Logger

```swift
import OrchardKitLogging

let fileRoute = try FileLogRoute(
    fileName: "support.log"
)

let logger = Logger(
    routes: [
        OSLogRoute(
            subsystem: "com.example.myapp",
            category: "app"
        ),
        fileRoute
    ]
)
```

You can also start empty and add routes later:

```swift
let logger = Logger()

logger.addRoute(
    OSLogRoute(
        subsystem: "com.example.myapp",
        category: "network"
    )
)
```

## Write Logs

```swift
logger.log(.notice, "App launched", privacy: .public)
logger.log(.info, "Sync started")
logger.log(.debug, "Prepared request payload")
logger.log(.trace, "Entered refresh pipeline")
logger.log(.warning, "Retrying request")
logger.log(.error, "Download failed")
logger.log(.fault, "Database corruption detected")
logger.log(.critical, "Startup aborted")
```

Logs use `.default` verbosity unless you mark a call as `.low`.

```swift
logger.log(
    .debug,
    "Prepared request payload",
    verbosity: .low
)
```

Routes also have a verbosity setting:
- `.default` routes receive only default logs
- `.low` routes receive default and low logs

You can attach metadata too. This example explicitly allows every route to see both the message and the retry count:

```swift
logger.log(
    .error,
    "Upload failed",
    privacy: .public,
    metadata: [
        "retry": "1"
    ]
)
```

Each log becomes a `LogMessage` with:
- level
- message
- metadata
- `fileID`
- `function`
- `line`
- timestamp

Those values are filled automatically unless you override them.

## File Logging

`FileLogRoute` is intended for support-style logs.

Current behavior:
- writes only `.info` and `.error`
- writes on a background utility queue
- stores logs as UTF-8 text
- truncates the file if the next write would exceed `maxBytes`
- drops individual records larger than `maxBytes` and new writes beyond `maxPendingWrites`
- serializes writes within this process, follows file replacement on subsequent writes, and truncates in place
- lets accepted writes finish after route release; background I/O failures can drop a record and the next write retries setup

Create a file route with the default location:

```swift
let fileRoute = try FileLogRoute(
    fileName: "support.log",
    maxBytes: 262_144,
    maxPendingWrites: 256
)
```

Or provide the full URL yourself:

```swift
let fileURL = FileManager.default
    .temporaryDirectory
    .appendingPathComponent("support.log")

let fileRoute = try FileLogRoute(
    fileURL: fileURL,
    routeType: .custom("support-upload")
)
```

`FileLogRoute` initialization is fallible because the route verifies its parent directory, file creation, and writable file handle up front.

Default filename:
- `orchardkit-logs.txt`

Default directory:
- caches directory when available
- temporary directory as fallback

## Retrieve The File Path

If you need to upload or share the file later, ask the logger for the path of a specific route type:

```swift
let logger = Logger(routes: [fileRoute])

let defaultPath = logger.logFilePath(for: .file)
let customPath = logger.logFilePath(for: .custom("support-upload"))
let firstPath = logger.firstLogFilePath()
```

Use custom route types when you have more than one file route.

## OSLog Route

`OSLogRoute` forwards logs to Apple unified logging.

```swift
let route = OSLogRoute(
    subsystem: "com.example.myapp",
    category: "playback"
)
```

Level mapping:
- `notice` -> `.default`
- `info` -> `.info`
- `debug` -> `.debug`
- `trace` -> `.debug`
- `warning` -> `.error`
- `error` -> `.error`
- `fault` -> `.fault`
- `critical` -> `.fault`

## Create A Custom Route

Conform to `LogRoute` to send messages somewhere else.

```swift
struct ConsoleRoute: LogRoute {
    let routeType: LogRouteType = .custom("console")

    func isEnabled(for level: LogLevel) -> Bool {
        level != .trace
    }

    func log(_ message: LogMessage) {
        print(message.renderedMessage)
    }
}
```

Then use it like any other route:

```swift
let logger = Logger(
    routes: [
        ConsoleRoute()
    ]
)
```

## Performance Notes

A few design points help keep the logger lightweight:
- the logger only builds a `LogMessage` if at least one route is enabled for that level
- routes are evaluated from a snapshot, so adding routes does not interfere with log fan-out
- file I/O stays off the caller thread
- the router itself stays simple and does not coordinate routes with each other

## Testing

Run the package tests with:

```bash
swift test
```

## Release Checklist

Use SemVer for every public release. Keep the installation example aligned with the latest release.

1. Confirm the package is ready:

```bash
swift test
```

2. Choose the next version:
   - Patch for compatible fixes.
   - Minor for compatible new API or `0.x` breaking API changes.
   - Major for breaking API changes after `1.0.0`.

3. Create an annotated tag from the reviewed commit:

Replace `v0.2.0` with the chosen version.

```bash
git tag -a v0.2.0 -m "Release v0.2.0"
git push origin v0.2.0
```

4. Create a GitHub release from the tag and include:
   - Supported platforms.
   - Notable changes.
   - Migration notes for breaking changes.
