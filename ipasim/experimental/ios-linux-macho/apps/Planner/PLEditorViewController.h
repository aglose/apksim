#import <UIKit/UIKit.h>
#import "PLEvent.h"

typedef NS_ENUM(NSInteger, PLEditorResult) { PLEditorResultCancelled, PLEditorResultSaved, PLEditorResultDeleted };

@interface PLEditorViewController : UITableViewController

@property (copy, nonatomic) void (^completion)(PLEditorResult result, PLEvent *event);

/// Changes `event`: give it a copy.
- (instancetype)initWithEvent:(PLEvent *)event isNew:(BOOL)isNew;

@end

/// One choice out of a list, with a check mark.
@interface PLChoiceViewController : UITableViewController

- (instancetype)initWithTitle:(NSString *)title
                       values:(NSArray<NSNumber *> *)values
                        names:(NSArray<NSString *> *)names
                     selected:(NSInteger)selected
                      handler:(void (^)(NSInteger value))handler;

@end
