import Foundation

/// Adds typed keys for values stored in `UserDefaults`.
public extension UserDefaults {
    /// A typed key for a value stored in `UserDefaults`.
    ///
    /// Public initializers support only `String`, `Bool`, `Int`, `Float`, `Double`,
    /// `Data`, `Date`, `URL` and `[String]`. A key carries its storage behavior
    /// so generic callers can use it without admitting arbitrary model types.
    struct Key<Value> {
        /// The raw key name used by the backing `UserDefaults` store.
        public let name: String

        /// Reads this entry from the supplied store, returning nil if unavailable.
        let read: (UserDefaults) -> Value?

        /// Persists a non-nil value using this key's Foundation representation.
        let write: (UserDefaults, Value) -> Void

        /// Diagnoses unsupported value types at the key's creation site.
        @available(
            *,
            unavailable,
            message: "UserDefaults.Key supports only String, Bool, Int, Float, Double, Data, Date, URL, and [String] values."
        )
        public init(name: String) {
            fatalError("Unsupported UserDefaults value type.")
        }

        /// Shares direct property-list storage only among the overloads in this file.
        fileprivate init(supportedName name: String) {
            self.name = name
            read = { $0.object(forKey: name) as? Value }
            write = { defaults, value in
                defaults.set(
                    value,
                    forKey: name
                )
            }
        }
    }
}

public extension UserDefaults.Key where Value == String {
    /// Creates a typed user-defaults key for a `String` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Bool {
    /// Creates a typed user-defaults key for a `Bool` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Int {
    /// Creates a typed user-defaults key for an `Int` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Float {
    /// Creates a typed user-defaults key for a `Float` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Double {
    /// Creates a typed user-defaults key for a `Double` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Data {
    /// Creates a typed user-defaults key for a `Data` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == Date {
    /// Creates a typed user-defaults key for a `Date` value.
    ///
    /// - Parameter name: The raw key name used by the backing store.
    init(name: String) {
        self.init(supportedName: name)
    }
}

public extension UserDefaults.Key where Value == URL {
    /// Uses Foundation's URL accessors for compatibility with existing URL entries.
    init(name: String) {
        self.name = name
        read = { $0.url(forKey: name) }
        write = { defaults, value in
            defaults.set(
                value,
                forKey: name
            )
        }
    }
}

public extension UserDefaults.Key where Value == [String] {
    /// Stores a property-list array of strings, preserving order and duplicates.
    init(name: String) {
        self.init(supportedName: name)
    }
}
