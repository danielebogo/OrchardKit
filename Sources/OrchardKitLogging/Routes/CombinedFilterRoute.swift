/// Identifies built-in routes whose verbosity-aware query already checks the level.
/// This keeps the two public filters independent without querying OSLog twice.
protocol CombinedFilterRoute: LogRoute {}
