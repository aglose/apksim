// Pointers, hovering and shapes: set up and read back (apps/CheckControls resolves shapes). No pointer ever comes, so no delegate is called.
import UIKit

private final class Listener: NSObject, UIPointerInteractionDelegate {
  var asked = 0
  func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
    asked += 1
    return defaultRegion
  }
  func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? { nil }
}

/// The lower half of where it is.
private struct Lower: UIShapeProvider {
  func resolve(in context: Context) -> Resolved {
    context.contentShape.inset(by: UIEdgeInsets(top: context.contentShape.boundingRect.height / 2, left: 0, bottom: 0, right: 0))
  }
}

@MainActor func pointers(_ controller: UIViewController) {
  guard controller.view.window != nil else { return }  // random input went on to another screen meanwhile
  let view = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 40))
  controller.view.addSubview(view)
  let listener = Listener()
  let interaction = UIPointerInteraction(delegate: listener)
  view.addInteraction(interaction)
  expect(interaction.view === view, true)
  expect(interaction.isEnabled, true)
  interaction.isEnabled = false
  interaction.invalidate()
  expect(listener.asked, 0)
  view.removeInteraction(interaction)
  expect(interaction.view == nil, true)

  let region = UIPointerRegion(rect: view.bounds, identifier: "a")
  region.latchingAxes = .vertical
  expect(region.identifier, AnyHashable("a"))
  expect(region.rect, view.bounds)
  expect(region.copy() as? UIPointerRegion, region)
  expect(UIPointerRegion(rect: view.bounds).identifier, nil)

  let preview = UITargetedPreview(view: view)
  let style = UIPointerStyle(effect: .hover(preview, prefersShadow: true), shape: .roundedRect(view.bounds))
  guard case .hover(let p, let mode, true, true)? = style.effect as? UIPointerEffect else { return expect("another effect", "a hover effect") }
  expect(mode, .overlay)
  expect(p.view === view, true)
  expect(UIPointerEffect.lift(preview) == .highlight(preview), false)
  style.accessories = [.arrow(.right), UIPointerAccessory(.verticalBeam(length: 20), position: .init(offset: 3, angle: 1))]
  expect((style.copy() as? UIPointerStyle)?.accessories.count, 2)
  if case .verticalBeam(let length) = style.accessories[1].shape { expect(length, 20) } else { expect("another shape", "a beam") }
  expect(style.accessories[0].orientationMatchesAngle, true)
  expect(UIPointerStyle.hidden() == UIPointerStyle.system(), false)
  expect(UIPointerStyle(shape: .horizontalBeam(length: 5), constrainedAxes: .vertical).isEnabled, true)

  let button = UIButton(type: .system)
  expect(button.pointerStyleProvider == nil, true)
  button.isPointerInteractionEnabled = true
  button.pointerStyleProvider = { _, effect, _ in UIPointerStyle(effect: effect) }
  let made = button.pointerStyleProvider?(button, .lift(preview), .path(UIBezierPath(rect: view.bounds)))
  if case .lift? = made?.effect as? UIPointerEffect { passed += 1 } else { expect("another effect", "lift") }
  expect(button.isHovered, false)
  expect(controller.prefersPointerLocked, false)
  controller.setNeedsUpdateOfPrefersPointerLocked()
  expect(controller.view.window?.windowScene?.pointerLockState == nil, true)

  if #available(iOS 17.0, *) {
    expect(view.hoverStyle == nil, true)
    let hover = UIHoverStyle(effect: .lift, shape: .rect(cornerRadius: 6))
    view.hoverStyle = hover
    expect(view.hoverStyle === hover, false)
    expect(view.hoverStyle, hover)
    expect(view.hoverStyle?.effect is UIHoverLiftEffect, true)
    expect(UIHoverStyle().effect is UIHoverAutomaticEffect, true)
    expect(UIHoverStyle(shape: .capsule).shape, .capsule)
    expect(UIShape.rect(cornerRadius: 6) == .rect(cornerRadius: 7), false)
    expect(UIShape(Lower()), UIShape(Lower()))
  }
  view.removeFromSuperview()
}
