#import <UIKit/UIFindInteraction.h>
#import <UIKit/UIKeyCommand.h>
@interface UITextSearchingFindSession ()
- (void)_apxAgain;  // the same search, in a text that has changed
@end
@interface UIView (ApxFind)
- (void)_apxFindShown:(BOOL)shown;  // told the view of the interaction, which may be SwiftUI's
@end
// Command-F, Command-G and Command-Shift-G; the first of them only `withFind`.
NSArray<UIKeyCommand *> *apx_find_commands(BOOL withFind);
