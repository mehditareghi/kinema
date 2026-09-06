#if os(tvOS)
@preconcurrency import TVServices

/// tvOS Top Shelf placeholder provider.
final class TopShelfContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        nil
    }
}
#endif
