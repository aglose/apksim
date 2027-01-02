// The forms of background and overlay that are made of others (Layout/Overlay.swift), and what a view's background is drawn with.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

extension View {
  nonisolated public func background(ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { background(BackgroundStyle(), ignoresSafeAreaEdges: edges) }
  nonisolated public func background<S: Shape>(in shape: S, fillStyle: FillStyle = FillStyle()) -> some View { background(BackgroundStyle(), in: shape, fillStyle: fillStyle) }
  nonisolated public func background<S: InsettableShape>(in shape: S, fillStyle: FillStyle = FillStyle()) -> some View { background(BackgroundStyle(), in: shape, fillStyle: fillStyle) }
  nonisolated public func overlay<S: ShapeStyle>(_ style: S, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { modifier(_OverlayStyleModifier(style: style, ignoresSafeAreaEdges: edges)) }
  nonisolated public func overlay<S: ShapeStyle, T: Shape>(_ style: S, in shape: T, fillStyle: FillStyle = FillStyle()) -> some View { modifier(_OverlayShapeModifier(style: style, shape: shape, fillStyle: fillStyle)) }
  nonisolated public func border<S: ShapeStyle>(_ content: S, width: CGFloat = 1) -> some View { overlay(Rectangle().strokeBorder(content, lineWidth: width)) }
  nonisolated public func backgroundStyle<S: ShapeStyle>(_ style: S) -> some View { environment(\.backgroundStyle, AnyShapeStyle(style)) }
}
#endif
