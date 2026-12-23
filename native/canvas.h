// One menu-bar item for independent simulator windows in the login session.
// Called on AppKit's thread. Only a user's choice in the popover requests activation.
#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurface.h>

// What launched this instance: "harness" and "agent" are names to show, "session" and "home" are the agent's ID for its
// session and the folder it keeps sessions in, to look up the session's name and model.
@interface CanvasLaunch : NSObject
@property(copy) NSString *owner, *harness, *agent, *session, *home;
@end
void canvasJoin(CanvasLaunch *launch, NSWindow *window, BOOL share, void (^show)(BOOL), void (^quit)(void),
                IOSurfaceRef (^frame)(long *serial));
void canvasChanged(void);
void canvasAttention(BOOL waiting);
NSString *canvasState(void);
