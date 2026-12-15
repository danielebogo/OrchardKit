import OrchardKitLogging

/// Detects re-entry without crashing the test host on an unbounded filter cycle.
final class DelegatingRoute: LogRoute {
    /// Counts invocations for a single event.
    private(set) var calls = 0

    /// Records whether the default implementation delivered the event.
    private(set) var delivered = false

    /// Reuses the inherited verbosity rule, as allowed in 0.1.
    func isEnabled(for level: LogLevel) -> Bool {
        calls += 1
        return calls == 1 && isEnabled(for: level, verbosity: .default)
    }

    /// Marks the event as delivered without retaining the payload.
    func log(_ message: LogMessage) {
        delivered = true
    }
}
