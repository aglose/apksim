#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const PLWeekendDecorationKind;

/// Seven columns that share the width exactly, a row of weekday names above, and a tint behind the weekend's columns.
@interface PLMonthLayout : UICollectionViewFlowLayout

@property (copy, nonatomic) NSIndexSet *weekendColumns;

@end
