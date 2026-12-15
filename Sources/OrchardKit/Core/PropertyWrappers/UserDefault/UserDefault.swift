import Foundation

/// Stores a value using a supported `UserDefaults.Key`, including `URL` and `[String]`.
///
/// Convert custom models to a supported representation such as `Data` first.
@propertyWrapper
public struct UserDefault<Value> {
    /// The key that selects the storage representation.
    private let key: UserDefaults.Key<Value>

    /// The backing store shared by reads, writes and deletion.
    private let userDefaults: UserDefaults

    /// The fallback for missing or incompatible values, never persisted implicitly.
    private let defaultValue: Value?

    /// Reads the stored value or fallback. Assigning `nil` removes the entry.
    public var wrappedValue: Value? {
        get {
            userDefaults[key, default: defaultValue]
        }
        set {
            userDefaults[key] = newValue
        }
    }

    /// The wrapper instance used for storage operations such as deletion.
    public var projectedValue: UserDefault<Value> {
        self
    }

    /// Creates a user-default-backed property wrapper.
    ///
    /// - Parameters:
    ///   - key: The typed key used to read and write the stored value.
    ///   - userDefaults: The backing store used by the wrapper.
    ///   - defaultValue: The fallback for missing or incompatible values.
    public init(
        key: UserDefaults.Key<Value>,
        userDefaults: UserDefaults = .standard,
        defaultValue: Value? = nil
    ) {
        self.key = key
        self.userDefaults = userDefaults
        self.defaultValue = defaultValue
    }

    /// Removes the stored value, restoring the fallback on subsequent reads.
    public func delete() {
        userDefaults[key] = nil
    }
}
