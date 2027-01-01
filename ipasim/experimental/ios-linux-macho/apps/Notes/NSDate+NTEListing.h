#import <Foundation/Foundation.h>

@interface NSDate (NTEListing)
/// The time for today, "Yesterday" for yesterday, else a short date.
- (nonnull NSString *)nte_listDescription;
/// The long form above a note's text.
- (nonnull NSString *)nte_fullDescription;
@end
