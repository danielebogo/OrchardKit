import Foundation

/// Adds typed key access to `UserDefaults`.
public extension UserDefaults {
    /// Reads and writes a value using its key's storage representation.
    ///
    /// The fallback is evaluated only when the stored value is missing or
    /// incompatible. Assigning `nil` removes the entry without storing the fallback.
    subscript<Value>(
        key: Key<Value>,
        default defaultProvider: @autoclosure () -> Value? = nil
    ) -> Value? {
        get {
            key.read(self) ?? defaultProvider()
        }
        set {
            if let newValue {
                key.write(
                    self,
                    newValue
                )
            } else {
                removeObject(forKey: key.name)
            }
        }
    }
}
