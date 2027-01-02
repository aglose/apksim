// PhotosPicker and photosPicker(isPresented:): PHPickerViewController for SwiftUI.
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

/// What is picked goes into one of two bindings.
struct Request {
    var one: Binding<PhotosPickerItem?>?, many: Binding<[PhotosPickerItem]>?
    var limit: Int? = 1, behavior = PhotosPickerSelectionBehavior.default
    var filter: PHPickerFilter?, encoding: PhotosPickerItem.EncodingDisambiguationPolicy, library: PHPhotoLibrary? = nil

    var configuration: PHPickerConfiguration {
        var c = library.map { PHPickerConfiguration(photoLibrary: $0) } ?? PHPickerConfiguration()
        c.filter = filter
        c.preferredAssetRepresentationMode = encoding.mode
        c.selectionLimit = limit ?? 0
        if library != nil { c.preselectedAssetIdentifiers = (many?.wrappedValue ?? []).compactMap(\.itemIdentifier) }
        if behavior.isContinuous { gap("continuous selection") }
        return c
    }
    /// A cancelled picker leaves the selection. UNDOCUMENTED: how the picker says so, which is by no results here.
    func take(_ results: [PHPickerResult]) {
        if results.isEmpty { return }
        one?.wrappedValue = results.first.map(PhotosPickerItem.init)
        many?.wrappedValue = results.map(PhotosPickerItem.init)
    }
}

@MainActor final class Showing: NSObject, PHPickerViewControllerDelegate {
    private var request: Request?, ended: () -> Void = {}
    private weak var picker: PHPickerViewController?
    nonisolated override init() { super.init() }

    func show(_ r: Request, over w: UIWindow? = nil, ended f: @escaping () -> Void = {}) {
        if picker != nil { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var top = (w ?? windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        let c = PHPickerViewController(configuration: r.configuration)
        c.delegate = self
        request = r; ended = f; picker = c
        top?.present(c, animated: true)
    }
    func hide() { picker?.dismiss(animated: true); picker = nil }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        self.picker = nil
        request?.take(results)
        ended()
    }
}

public struct PhotosPicker<Label: View>: View {
    private let request: Request, label: Label
    @State private var showing = Showing()

    nonisolated init(_ r: Request, _ l: Label) { request = r; label = l }
    @MainActor @preconcurrency public var body: some View { Button { showing.show(request) } label: { label } }

    nonisolated public init(selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic,
                            @ViewBuilder label: () -> Label) { self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding), label()) }
    nonisolated public init(selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic,
                            photoLibrary: PHPhotoLibrary, @ViewBuilder label: () -> Label) {
        self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), label())
    }
    nonisolated public init(selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, @ViewBuilder label: () -> Label) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding), label())
    }
    nonisolated public init(selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary, @ViewBuilder label: () -> Label) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), label())
    }
}

extension PhotosPicker where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) {
        self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding), Text(titleKey))
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding), Text(titleKey))
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) {
        self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), Text(titleKey))
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), Text(titleKey))
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) {
        self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding), Text(title))
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding), Text(title))
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) {
        self.init(Request(one: selection, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), Text(title))
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
                            preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) {
        self.init(Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding, library: photoLibrary), Text(title))
    }
}

/// Presents the picker while the binding is true, and makes it false when the picker is gone.
private struct Presented: ViewModifier {
    @Binding var isPresented: Bool
    let request: Request
    @State private var showing = Showing()
    func body(content: Content) -> some View {
        content.onAppear { follow(isPresented) }.onChange(of: isPresented) { follow($0) }
    }
    private func follow(_ on: Bool) { if on { showing.show(request) { isPresented = false } } else { showing.hide() } }
}
extension View {
    nonisolated public func photosPicker(isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
                                         preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) -> some View {
        modifier(Presented(isPresented: isPresented, request: Request(one: selection, filter: filter, encoding: preferredItemEncoding)))
    }
    nonisolated public func photosPicker(isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default,
                                         matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic) -> some View {
        modifier(Presented(isPresented: isPresented, request: Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding)))
    }
    nonisolated public func photosPicker(isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
                                         preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) -> some View {
        modifier(Presented(isPresented: isPresented, request: Request(one: selection, filter: filter, encoding: preferredItemEncoding, library: photoLibrary)))
    }
    nonisolated public func photosPicker(isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default,
                                         matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, photoLibrary: PHPhotoLibrary) -> some View {
        modifier(Presented(isPresented: isPresented, request: Request(many: selection, limit: maxSelectionCount, behavior: selectionBehavior, filter: filter, encoding: preferredItemEncoding, library: photoLibrary)))
    }
    @available(iOS 17, *) nonisolated public func photosPickerStyle(_ style: PhotosPickerStyle) -> some View { if style != .presentation { gap("photosPickerStyle") }; return self }
    @available(iOS 17, *) nonisolated public func photosPickerAccessoryVisibility(_ visibility: Visibility, edges: Edge.Set = .all) -> some View { gap("photosPickerAccessoryVisibility"); return self }
}
