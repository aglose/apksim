#import <UIKit/UIKit.h>
#include "screen.h"

@class TerminalView;

@protocol TerminalViewDelegate <NSObject>
- (void)terminalView:(TerminalView *)view didEnterLine:(NSString *)line;
@end

// Draws a Screen and edits one line below it: a UITextInput of its own, without a text field.
@interface TerminalView : UIView <UITextInput>
@property (nonatomic, readonly) Screen *screen;
@property (nonatomic, weak) id<TerminalViewDelegate> delegate;
@property (nonatomic, copy) NSString *line;
@property (nonatomic, readonly) NSUInteger drawCount;
@property (nonatomic, readwrite, strong) UIView *inputAccessoryView;
- (void)changed;  // draws once before the run loop sleeps, however often it is called
- (void)submit;
@end
