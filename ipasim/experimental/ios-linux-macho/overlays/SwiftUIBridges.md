# The modules between SwiftUI and other frameworks

`_X_SwiftUI` holds what framework X has for SwiftUI. Nobody imports it by name: the compiler adds it to a file that imports X and SwiftUI, and an
app asks for it as `/System/Library/Frameworks/_X_SwiftUI.framework`. In `modules.py` such a module says `"swiftui"` (built after SwiftUI, against
its interface for apps) and `"between"`, from which `build.py` writes X's `.swiftcrossimport` folder beside the modules. A framework that has only
C headers here has that folder in `sdk/include`.

Their names come from the import lists in `../swift/wanted` and from the public documentation, whose pages give each symbol's mangled name. What the
documentation lists and is missing here is named below.

| Module | What works | What does not |
|---|---|---|
| `_SwiftData_SwiftUI` | `modelContainer`, `modelContext` on scenes and views, `DocumentGroup(editing:)` and `(viewing:)` with a store for each document, `@Query` in every form with `fetchError`, sections (iOS 27) | `isUndoEnabled` is a gap |
| `_AppIntents_SwiftUI` | buttons and toggles perform an intent in the app; accessibility actions as far as SwiftUI has them | `onAppIntentExecution`; `ShortcutsLink` leads nowhere |
| `_AVKit_SwiftUI` | `VideoPlayer` over `AVPlayerViewController`, with its controls and an overlay | the pictures without the plugin `video` |
| `_AuthenticationServices_SwiftUI` | `webAuthenticationSession` in the environment, over `ASWebAuthenticationSession`; `SignInWithAppleButton`, whose completion gets an error; `authorizationController` for passkeys and security keys (`apps/CheckUIRest`) | custom methods |
| `_MapKit_SwiftUI` | `Map` in all forms, `Marker`, `Annotation`, circles, polygons, lines, `MapContent` of the app's own, camera, selection, `onMapCameraChange`, `MapReader`, the button for the user's place, the forms of iOS 14 | compass, scale and 3D controls, several scopes, bounds of the camera, Look Around, features of the map; heading and pitch; a style that is not a `Color` |
| `_PassKit_SwiftUI` | `PayWithApplePayButton` shows its fallback, as on a device that cannot pay | `AddPassToWalletButton`, the changes of a payment sheet |
| `_PhotosUI_SwiftUI` | `PhotosPicker`, `photosPicker` over `PHPickerViewController`, `PhotosPickerItem.loadTransferable` | continuous selection, inline and compact styles, the additions of iOS 27. The runner's library is empty, so no item was ever loaded |
| `_QuickLook_SwiftUI` | `quickLookPreview` shows images and text, forwards and back | other files are named, with a gap |
| `_StoreKit_SwiftUI` | `StoreView`, `ProductView`, `SubscriptionStoreView` say that nothing is for sale, beside the app's own content; the tasks report products as unavailable and no entitlement; styles of products | control and option styles, as there are never options; the store's sheets close at once with a gap; nothing is ever sold |
| `_WebKit_SwiftUI` | `WebView` (`init(_:)` and `init(url:)`) over `WebPage` and `WKWebView`, with navigation/link-preview modifiers | `WebPage.themeColor` is `nil`; camera/mic/fullscreen/export APIs are not wired |

`@Query` and `@FetchRequest` fetch before the body that shows them, not when a change is announced: several changes are one fetch. A change in another
context of the same container counts when that context saves.
Guesses are marked `UNDOCUMENTED` in the sources: what an unavailable store shows, the camera's angle of 30 degrees, how much is around
the places of a map that looks at them by itself, and the order of a query's sections, which is that of their first models.
