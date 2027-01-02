"""The modules between SwiftUI and AppIntents, AVKit, QuickLook, PhotosUI, MapKit, AuthenticationServices and StoreKit."""
GAPS = {
    "MKMapView draws no map (a grid of coordinates with the app's annotations and overlays)",
    "AuthenticationServices: no credential providers", 'web pages (the plugin "web" is not there: PLUGINS.md)',
    "StoreKit: no App Store service", "StoreKit in SwiftUI: manageSubscriptionsSheet",
}


def check(app):
    app.wait_text("add two")
    media(app)
    places(app)
    web(app)
    intents(app)
    shop(app)


def said(app, line):
    app.wait_for(line, lambda: [s for s in app.log if s.strip() == line])


def media(app):
    app.tap_text("Media")
    app.wait_text("over the video")
    app.tap_text("preview")
    app.wait_text("inside one.txt")
    app.wait_text("previews one.txt")
    app.tap_text(">")
    app.wait_text("inside two.txt")
    app.wait_text("previews two.txt")
    app.settle()
    app.shot("preview")
    app.tap_text("Done")
    app.wait_text("previews nothing")
    app.no_text("inside two.txt")
    app.tap_text("one photo")
    app.wait_text("No Photos")
    app.settle()
    app.tap_text("Cancel")
    app.no_text("No Photos")
    app.settle()
    app.tap_text("pick")
    app.wait_text("picking yes, picked none, 0, loaded nothing")
    app.settle()
    app.tap_text("Cancel")
    app.wait_text("picking no, picked none, 0, loaded nothing")
    app.settle()


def places(app):
    app.tap_text("Map")
    app.wait_text("An own view")
    app.wait_text("Berlin")
    app.wait_text("chosen none, moved yes")
    app.tap_text("where")
    said(app, "the corner is north west, Berlin seen")
    app.tap_text("choose Berlin")
    app.wait_text("chosen Berlin, moved yes")
    app.settle()
    app.shot("map")
    app.tap_text("go south")
    said(app, "the camera is elsewhere")
    app.no_text("Berlin")
    app.tap_text("show all")
    app.wait_text("Berlin")
    app.wait_text("Potsdam")
    app.settle()
    app.shot("map-all")


def web(app):
    app.tap_text("Web")
    app.wait_text("not asked")
    app.tap_text("sign in")
    app.wait_text("error 3")
    app.shot("web")
    app.tap_text("Continue with Apple")
    app.wait_text("not signed in, com.apple.AuthenticationServices.AuthorizationError")


def intents(app):
    app.tap_text("Intents")
    app.tap_text("add two")
    said(app, "the sum is 2")
    app.tap_text("add one")
    said(app, "the sum is 3")
    app.tap_text("add ten")
    said(app, "the sum is 13")
    app.shot("intents")


def shop(app):
    app.tap_text("Store")
    app.wait_text("task unavailable")
    app.wait_text("not for sale")
    app.wait_text("Product Unavailable")
    app.tap_text("manage")
    app.wait_text("not managing")
    app.wait_text("Store Unavailable")
    app.shot("store")
    app.tap_text("subscription")
    app.wait_text("Everything, every month")
    app.wait_text("Subscription Unavailable")
    app.wait_text("Terms of Service")
    app.wait_text("Restore Purchases")
