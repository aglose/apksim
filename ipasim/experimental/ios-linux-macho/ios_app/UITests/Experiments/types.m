// The type encodings the compiler puts into our own object. See run.sh.
#import <XCTest/XCTest.h>
#define TYPE(t) const char *type_##t = @encode(t)
TYPE(XCTAttachmentLifetime);
TYPE(XCTImageQuality);
TYPE(XCTIssueType);
TYPE(XCUIAccessibilityAuditType);
TYPE(XCUIApplicationState);
TYPE(XCUIDeviceAppearance);
TYPE(XCUIDeviceButton);
TYPE(XCUIElementType);
TYPE(XCUIGestureVelocity);
TYPE(XCUIKeyModifierFlags);
TYPE(XCUIProtectedResource);
TYPE(XCUIUserInterfaceSizeClass);
