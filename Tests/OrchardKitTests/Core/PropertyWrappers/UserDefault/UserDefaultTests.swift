import Foundation
import Testing
@testable import OrchardKit

@Suite("UserDefault")
struct UserDefaultTests {
    @Test("UserDefault reads a stored value")
    func userDefaultReadsStoredValue() throws {
        let userDefaults = try #require(makeUserDefaults())
        userDefaults[.userDefaultTestValue] = "stored"

        let subject = UserDefaultTestSubject(userDefaults: userDefaults)

        #expect(subject.value == "stored")
    }

    @Test("UserDefault returns its default value")
    func userDefaultReturnsDefaultValue() throws {
        let userDefaults = try #require(makeUserDefaults())
        let subject = UserDefaultTestSubject(
            userDefaults: userDefaults,
            defaultValue: "fallback"
        )

        #expect(subject.value == "fallback")
    }

    @Test("UserDefault writes through to UserDefaults")
    func userDefaultWritesThroughToUserDefaults() throws {
        let userDefaults = try #require(makeUserDefaults())
        var subject = UserDefaultTestSubject(userDefaults: userDefaults)

        subject.value = "updated"

        #expect(userDefaults[.userDefaultTestValue] == "updated")
    }

    @Test("Projected value can delete the stored value")
    func projectedValueDeletesStoredValue() throws {
        let userDefaults = try #require(makeUserDefaults())
        var subject = UserDefaultTestSubject(userDefaults: userDefaults)
        subject.value = "stored"

        subject.$value.delete()

        #expect(userDefaults[.userDefaultTestValue] == nil)
    }

    @Test("UserDefaults stores supported scalar values")
    func userDefaultsStoresSupportedScalarValues() throws {
        let userDefaults = try #require(makeUserDefaults())
        let date = Date(timeIntervalSince1970: 1_234)
        let data = Data([1, 2, 3])

        userDefaults[.userDefaultTestValue] = "stored"
        userDefaults[.boolTestValue] = true
        userDefaults[.intTestValue] = 42
        userDefaults[.floatTestValue] = 1.5
        userDefaults[.doubleTestValue] = 2.5
        userDefaults[.dateTestValue] = date
        userDefaults[.dataTestValue] = data

        #expect(userDefaults[.userDefaultTestValue] == "stored")
        #expect(userDefaults[.boolTestValue] == true)
        #expect(userDefaults[.intTestValue] == 42)
        #expect(userDefaults[.floatTestValue] == 1.5)
        #expect(userDefaults[.doubleTestValue] == 2.5)
        #expect(userDefaults[.dateTestValue] == date)
        #expect(userDefaults[.dataTestValue] == data)
    }

    // Failure modes:
    // - Generic callers cannot use a supported key without concrete overloads.
    // - URL storage bypasses Foundation's URL representation.
    // - Invalid stored values bypass the fallback, or nil leaves a value behind.
    // - A public initializer admits unsupported model types.

    /// Checks that a caller needs only a typed key to use either API.
    @Test("Generic access shares storage between the wrapper and subscript")
    func test_genericAccess_supportedKeys_shareStorage() throws {
        let defaults = try #require(makeUserDefaults())

        try checkSharedStorage(
            key: UserDefaults.Key<URL>(name: "link"),
            value: #require(URL(string: "https://example.com/path?q=1")),
            defaults: defaults
        )
        checkSharedStorage(
            key: UserDefaults.Key<[String]>(name: "names"),
            value: ["first", "second"],
            defaults: defaults
        )
    }

    /// Exercises both directions without knowing the key's concrete value type.
    private func checkSharedStorage<Value: Equatable>(
        key: UserDefaults.Key<Value>,
        value: Value,
        defaults: UserDefaults
    ) {
        var wrapper = UserDefault(
            key: key,
            userDefaults: defaults
        )

        wrapper.wrappedValue = value

        #expect(defaults[key] == value)
        wrapper.delete()
        #expect(defaults.object(forKey: key.name) == nil)
        defaults[key] = value
        #expect(wrapper.wrappedValue == value)
    }

    /// Ensures URL writes use Foundation's URL overload, including for non-file URLs.
    @Test("Foundation can read URLs stored with a typed key")
    func test_subscript_urlWrite_foundationReadsURL() throws {
        let defaults = try #require(makeUserDefaults())
        let key = UserDefaults.Key<URL>(name: "link")
        let link = try #require(URL(string: "https://example.com/a%20b?q=1"))

        defaults[key] = link

        #expect(defaults.url(forKey: key.name) == link)
    }

    /// Verifies that existing Foundation file URLs need no conversion.
    @Test("Typed keys can read file URLs stored by Foundation")
    func test_subscript_foundationFileURL_readsURL() throws {
        let defaults = try #require(makeUserDefaults())
        let key = UserDefaults.Key<URL>(name: "file")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("a file")

        defaults.set(
            file,
            forKey: key.name
        )

        #expect(defaults[key] == defaults.url(forKey: key.name))
        #expect(defaults[key] != nil)
    }

    /// Confirms an invalid array is neither coerced nor replaced by its fallback.
    @Test("Mixed arrays use the wrapper fallback without modifying storage")
    func test_wrappedValue_mixedArray_returnsFallback() throws {
        let defaults = try #require(makeUserDefaults())
        let key = UserDefaults.Key<[String]>(name: "names")
        let wrapper = UserDefault(
            key: key,
            userDefaults: defaults,
            defaultValue: ["fallback"]
        )

        defaults.set(
            ["first", 2] as [Any],
            forKey: key.name
        )

        #expect(defaults[key] == nil)
        #expect(wrapper.wrappedValue == ["fallback"])
        #expect(defaults.array(forKey: key.name)?.count == 2)
    }

    /// Distinguishes an empty array from a missing entry.
    @Test("An empty string array skips the lazy fallback until removed")
    func test_subscript_emptyArray_defersFallbackUntilRemoval() throws {
        let defaults = try #require(makeUserDefaults())
        let key = UserDefaults.Key<[String]>(name: "names")
        var calls = 0
        func fallback() -> [String] {
            calls += 1
            return ["fallback"]
        }

        defaults[key] = []

        #expect(defaults.stringArray(forKey: key.name) == [])
        #expect(defaults[key, default: fallback()] == [])
        #expect(calls == 0)
        defaults[key] = nil
        #expect(defaults[key, default: fallback()] == ["fallback"])
        #expect(calls == 1)
        #expect(defaults.object(forKey: key.name) == nil)
    }

    #if os(macOS)
    @Test("Unsupported UserDefaults values fail to compile")
    func unsupportedUserDefaultsValuesFailToCompile() throws {
        let packageDirectory = try #require(packageDirectoryURL())
        let result = try buildCompileProbe(
            packageDirectory: packageDirectory,
            source: """
            import Foundation
            import OrchardKit

            struct Unsupported {}

            let key = UserDefaults.Key<Unsupported>(
                name: "unsupported"
            )
            _ = key
            """
        )

        #expect(result.exitCode != 0)
        #expect(
            result.output.contains(
                "'init(name:)' is unavailable"
            )
        )
        #expect(result.output.contains("UserDefaults.Key supports only String, Bool, Int, Float, Double, Data, Date, URL, and [String]"))
    }
    #endif

    private func makeUserDefaults() -> UserDefaults? {
        let suiteName = "UserDefaultTests.\(UUID().uuidString)"

        guard let userDefaults = UserDefaults(suiteName: suiteName) else {
            return nil
        }

        userDefaults.removePersistentDomain(forName: suiteName)
        return userDefaults
    }

    #if os(macOS)
    private func buildCompileProbe(
        packageDirectory: URL,
        source: String
    ) throws -> (exitCode: Int32, output: String) {
        let fileManager = FileManager.default
        let probeDirectory = fileManager.temporaryDirectory.appendingPathComponent(
            "OrchardKitCompileProbe-\(UUID().uuidString)"
        )
        let sourcesDirectory = probeDirectory
            .appendingPathComponent("Sources")
            .appendingPathComponent("CompileProbe")

        try fileManager.createDirectory(
            at: sourcesDirectory,
            withIntermediateDirectories: true
        )
        defer {
            try? fileManager.removeItem(at: probeDirectory)
        }

        let packageManifest = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "CompileProbe",
            platforms: [
                .macOS(.v12),
            ],
            dependencies: [
                .package(name: "LocalOrchardKit", path: "\(swiftStringLiteral(packageDirectory.path))"),
            ],
            targets: [
                .executableTarget(
                    name: "CompileProbe",
                    dependencies: [
                        .product(
                            name: "OrchardKit",
                            package: "LocalOrchardKit"
                        ),
                    ]
                ),
            ]
        )
        """

        try packageManifest.write(
            to: probeDirectory.appendingPathComponent("Package.swift"),
            atomically: true,
            encoding: .utf8
        )
        try source.write(
            to: sourcesDirectory.appendingPathComponent("main.swift"),
            atomically: true,
            encoding: .utf8
        )

        let outputPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "build"]
        process.currentDirectoryURL = probeDirectory
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try process.run()
        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let output = String(decoding: outputData, as: UTF8.self)

        return (process.terminationStatus, output)
    }

    private func packageDirectoryURL() -> URL? {
        let fileManager = FileManager.default
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

        while true {
            let packageManifest = directory.appendingPathComponent("Package.swift")
            if fileManager.fileExists(atPath: packageManifest.path) {
                return directory
            }

            let parentDirectory = directory.deletingLastPathComponent()
            if parentDirectory.path == directory.path {
                return nil
            }

            directory = parentDirectory
        }
    }

    private func swiftStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
    #endif
}
