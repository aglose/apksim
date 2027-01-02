# Intent, widget and Live Activity support

The runner keeps the app's own values and can call an app's `perform()` directly. It does not register system
shortcuts, run intent extensions or provide Siri. The public interfaces follow Apple's documentation for
[AppIntent](https://developer.apple.com/documentation/appintents/appintent),
[INInteraction](https://developer.apple.com/documentation/intents/ininteraction),
[WidgetCenter](https://developer.apple.com/documentation/widgetkit/widgetcenter) and
[Activity](https://developer.apple.com/documentation/activitykit/activity).

- App Intents run (`Run.swift`) from a SwiftUI button or toggle, from a control and from the runner's `intent` command: a required value that is
  missing is asked for in an alert of ours, with the parameter's dialog (a number again until it is in its range; an enum, a `Bool`, an entity of
  `suggestedEntities` or an option as a list; a date as text), then `perform` runs. `requestValue`, `requestDisambiguation`, `requestConfirmation`,
  `needsValueError`, `needsDisambiguationError` and `requestToContinueInForeground` work, Cancel throws out of the intent, `opensIntent` runs next.
  A dialog, or an error with a `localizedStringResource`, is shown for the command and a control, not for a view's button.
  A result with a view (`ShowsSnippetView`), or one that names a `SnippetIntent` (`ShowsSnippetIntent`), is shown on a card with the dialog's
  `supporting` text until Done is tapped; a snippet intent's view is made again after each intent of its own buttons and after `reload()`.
  What such a button's intent answers with a view comes on a card of its own above; in the app's own views it shows nothing.
  `intent result` then ends in `view` or `view of NAME`. `result(actionButtonIntent:...)` and `requestConfirmation(..., snippetIntent:)` are supported.
  **`intent`** lists the app's intents with their parameters (`?` for one that may stay empty), `intent NAME key=value ...` starts one (an entity
  by its identifier or title, an enum by its raw value or title), and `intent result` says `running`, `ok value: ... dialog: ...` or `failed: ...`.
  Each run has parameters of its own (`copy` in `Run.swift`), so what a button's intent was asked for is asked for again with the next tap.
  Only types of the app's own files are found, by Swift's records of conformances. Parameter resolvers (`Resolver`, `ResolverSpecificationBuilder`, built-in
  converters and range checks) run when reading parameter values. There is no Siri, no Shortcuts app and no Spotlight, donations go
  nowhere, and files, places, people and currencies are no parameters yet. UNDOCUMENTED: what the questions look like,
  that a requested value becomes the parameter's, and the texts of `AppIntentError`. `swift/fixtures/CheckIntents` checks it.
- Intents has Objective-C values for interactions, shortcuts, people, messages, media and resolution results.
  Siri authorization is restricted. Donations and deletions report a gap and complete with an unsupported
  feature error. Deferred localization reports a gap and resolves in the app. There is no image rendering,
  Siri vocabulary, media service or intent routing.
- WidgetKit keeps entries, dates, policies, provider protocols and relevance values. There are no configured
  widgets. Requests to reload timelines report gaps. See [WidgetKit](../WidgetKit/README.md)
  for configuration builders, Dynamic Island regions, controls and view modifiers.
- ActivityKit reports that Live Activities are disabled and has no active activities. A request reports a gap
  and throws `ActivityAuthorizationError.unsupported`. There is no activity or push delivery service.

`swift/fixtures/CheckActivities` builds locally and with Xcode. It constructs and changes app intent parameters,
calls the app's intent, builds a shortcut, uses SiriKit media values, builds a timeline and checks the disabled
service paths. The expected gaps are in its `check.py`. The Swift symbol lists in `build/swift/symbols` show
which imports can bind. A matching name alone says nothing about whether the operation is implemented.
