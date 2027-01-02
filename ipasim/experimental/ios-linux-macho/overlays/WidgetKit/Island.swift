import SwiftUI

public struct DynamicIslandExpandedRegion<Content: View> {
    let position: DynamicIslandExpandedRegionPosition
    let priority: Double
    let content: Content
    public init(_ position: DynamicIslandExpandedRegionPosition, priority: Double = 0, @ViewBuilder content: () -> Content) {
        self.position = position
        self.priority = priority
        self.content = content()
    }
    public var _viewRepresentation: some View { RegionView(region: self) }
}

private struct RegionView<Content: View>: View {
    let region: DynamicIslandExpandedRegion<Content>
    var body: Content { region.content }
}

public struct DynamicIslandExpandedContent<Content: View> {
    public let content: Content
    public init(content: () -> Content) { self.content = content() }
}

@resultBuilder public struct DynamicIslandExpandedContentBuilder {
    public static func buildPartialBlock<Content: View>(first region: DynamicIslandExpandedRegion<Content>) -> DynamicIslandExpandedContent<some View> {
        DynamicIslandExpandedContent { region._viewRepresentation }
    }
    public static func buildPartialBlock<Previous: View, Content: View>(
        accumulated: DynamicIslandExpandedContent<Previous>, next: DynamicIslandExpandedRegion<Content>
    ) -> DynamicIslandExpandedContent<some View> {
        DynamicIslandExpandedContent { TupleView((accumulated.content, next._viewRepresentation)) }
    }
}

public struct DynamicIsland {
    // Keep builders lazy. Constructing the configuration must not run the app's views.
    private let expanded, leading, trailing, minimal: Any
    private var tint: Color?
    public init<Expanded: View, Leading: View, Trailing: View, Minimal: View>(
        @DynamicIslandExpandedContentBuilder expanded: @escaping () -> DynamicIslandExpandedContent<Expanded>,
        @ViewBuilder compactLeading: @escaping () -> Leading,
        @ViewBuilder compactTrailing: @escaping () -> Trailing,
        @ViewBuilder minimal: @escaping () -> Minimal) {
        self.expanded = expanded
        leading = compactLeading
        trailing = compactTrailing
        self.minimal = minimal
    }
    public func keylineTint(_ color: Color?) -> DynamicIsland {
        var copy = self
        copy.tint = color
        return copy
    }
}
