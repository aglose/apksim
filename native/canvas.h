// One menu-bar item for independent simulator windows in the login session.
// Called on AppKit's thread. Only a user's choice in the popover requests activation.
#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurface.h>

void canvasJoin(NSString *owner, NSWindow *window, BOOL share, void (^show)(BOOL), IOSurfaceRef (^frame)(long *serial));
void canvasChanged(void);
void canvasAttention(BOOL waiting);
NSString *canvasState(void);
