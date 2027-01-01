// Which types may go from one task to another, as the documentation of each says. Sendable leaves no trace in a library: it matters only
// where an app is compiled. The pages give no conditions; where a type is only as safe as what it holds, that is the condition here.
#if canImport(UIKit)
import CoreData
import Foundation

// MARK: State. What a value is read from belongs to the main actor.

extension State: @unchecked Sendable where Value: Sendable {}
extension Binding: @unchecked Sendable where Value: Sendable {}
extension Bindable: @unchecked Sendable where Value: Sendable {}
extension Environment: @unchecked Sendable where Value: Sendable {}
extension AppStorage: @unchecked Sendable where Value: Sendable {}
extension SceneStorage: @unchecked Sendable where Value: Sendable {}
extension ScaledMetric: @unchecked Sendable where Value: Sendable {}
extension GestureState: @unchecked Sendable where Value: Sendable {}
extension AccessibilityFocusState: @unchecked Sendable where Value: Sendable {}
extension StateObject: @unchecked Sendable {}
extension ObservedObject: @unchecked Sendable {}
extension ObservedObject.Wrapper: @unchecked Sendable {}
extension EnvironmentObject: @unchecked Sendable {}
extension EnvironmentObject.Wrapper: @unchecked Sendable {}
extension UIApplicationDelegateAdaptor: @unchecked Sendable {}
extension UIViewRepresentableContext: @unchecked Sendable {}
extension UIViewControllerRepresentableContext: @unchecked Sendable {}
extension FetchRequest: @unchecked Sendable {}
extension FetchRequest.Configuration: @unchecked Sendable {}
extension FetchedResults: @unchecked Sendable {}
extension SectionedFetchResults: @unchecked Sendable {}
extension SectionedFetchResults.Section: @unchecked Sendable {}

// MARK: What holds values of others

extension AnimatablePair: Sendable where First: Sendable, Second: Sendable {}
extension AnimatableValues: @unchecked Sendable where repeat each Value: Sendable {}
extension ModifiedContent: Sendable where Content: Sendable, Modifier: Sendable {}
extension TupleContent: @unchecked Sendable where repeat each Content: Sendable {}
extension Anchor.Source: @unchecked Sendable where Value: Sendable {}
extension SequenceGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
extension SimultaneousGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
extension ExclusiveGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
extension HierarchicalShapeStyleModifier: Sendable {}

// MARK: Actions, which are called on the main actor

extension DismissAction: @unchecked Sendable {}
extension DismissSearchAction: @unchecked Sendable {}
extension DismissWindowAction: @unchecked Sendable {}
extension OpenURLAction: @unchecked Sendable {}
extension OpenURLAction.Result: @unchecked Sendable {}
extension OpenWindowAction: @unchecked Sendable {}
extension RefreshAction: @unchecked Sendable {}
extension FindContext: @unchecked Sendable {}

// MARK: Values, whose objects do not change

extension Text: @unchecked Sendable {}
extension Text.Case: Sendable {}
extension Text.TruncationMode: Sendable {}
extension Image.Scale: Sendable {}
extension ImagePaint: @unchecked Sendable {}
extension AsyncImagePhase: @unchecked Sendable {}
extension Font.Resolved: @unchecked Sendable {}
extension GraphicsContext.Filter: @unchecked Sendable {}
extension GraphicsContext.Shading: @unchecked Sendable {}
extension AnyLayout: @unchecked Sendable {}
extension LayoutSubviews: @unchecked Sendable {}
extension AnimationTimelineSchedule: Sendable {}
extension EveryMinuteTimelineSchedule: Sendable {}
extension PeriodicTimelineSchedule: Sendable {}
extension SystemFormatStyle: Sendable {}
extension AutomaticPresentationSizing: Sendable {}
extension FittedPresentationSizing: Sendable {}
extension FormPresentationSizing: Sendable {}
extension PagePresentationSizing: Sendable {}
extension ScrollTargetBehaviorProperties: Sendable {}
extension NavigationBarItem: Sendable {}
extension NavigationBarItem.TitleDisplayMode: Sendable {}
extension TabViewBottomAccessoryPlacement: Sendable {}
extension TextInputFormattingControlPlacement: Sendable {}
extension AttributedTextFormatting.ValueConstraint: Sendable {}
#endif
