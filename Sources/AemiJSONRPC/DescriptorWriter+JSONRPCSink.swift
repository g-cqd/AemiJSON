public import AemiIO

/// A connection writes to standard output, or any descriptor, through AemiIO's ``DescriptorWriter``: whole messages, serialized, and
/// a reader that has gone as an error rather than a `SIGPIPE`. `DescriptorWriter.standardOutput` is the sink of a stdio server.
extension DescriptorWriter: JSONRPCSink {}
