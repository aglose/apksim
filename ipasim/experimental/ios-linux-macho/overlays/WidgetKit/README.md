# WidgetKit

The overlay supports constructing [widget configurations](https://developer.apple.com/documentation/widgetkit/staticconfiguration),
[Live Activity configurations](https://developer.apple.com/documentation/widgetkit/activityconfiguration)
and [controls](https://developer.apple.com/documentation/widgetkit/controlwidgetbutton).
Static, SiriKit and App Intent configurations retain their providers and builder
closures. Configuration modifiers store the name, description, family list and
margin or prompt settings. Dynamic Island regions build their content once and
preserve the position, priority and order. The island holds the presentation
builders and optional keyline tint.

The runner has no widget extension host. Constructing a configuration does not
start a provider or publish a Live Activity. Widget
and bundle entry points and reload requests report a gap. WidgetCenter returns
an empty list of installed configurations. When SwiftUI evaluates a widget view
outside a host, the appearance modifiers report a gap and pass through the base
view. The accessory background reports a gap and yields an empty view.

**Controls** work where the app's own program has them (those of its extensions are not loaded): `control` lists their kinds, `control page` shows them
on a page of ours (`control page off` closes it), `control KIND [on|off]` presses one and `control result` tells how that went. The value comes from the
control's provider, the action is the app's intent, and `reloadControls` asks the provider again. An intent configuration has the values that its
parameters begin with. A program that names its controls nowhere has none: the compiler leaves them out. `CheckIntents` checks them.

A new environment defaults to `.systemMedium`. A small macOS client confirmed
that default and the five system family raw values. The accessory raw values
follow local declaration order and are unverified on a device.

`CheckWidgets` constructs the configurations, chains modifiers, checks a region's
builder call count and verifies the default family and raw-value conversion.
Its control cases require iOS 18. To exercise those cases on a runner that
advertises iOS 17, build the fixture with `--targets 18.0` on a Mac so Xcode
compiles out the availability check. `CheckActivities` exercises timeline
values and the reload gaps.
