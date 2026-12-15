/// Controls disclosure before an event reaches any route, including custom sinks.
public enum LogPrivacy: Sendable {
    /// Replace the message and remove metadata. Source location remains visible.
    case `private`

    /// Allow all routes to persist the message and metadata verbatim.
    case `public`
}
