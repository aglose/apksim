// One menu-bar item for independent simulator windows in the login session.
// Called on AppKit's thread. Only a user's choice in the menu requests activation.
#import <Cocoa/Cocoa.h>

void canvasJoin(NSString *label, void (^show)(BOOL));
void canvasAttention(BOOL waiting);
NSString *canvasState(void);
