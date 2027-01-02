#import <CoreSpotlight/CoreSpotlight.h>
#import "ApxSystem_Private.h"

// Every item of the app's indexes that has not expired, as records: index, id, domain, expires and attributes, a
// dictionary of what a property list can hold.
NSArray<NSDictionary *> *ApxIndexed(void);
CSSearchableItem *ApxIndexedItem(NSDictionary *record, NSSet<NSString *> *attributes);  // with only those attributes
// Tells of the attributes whether an item matches. nil: the text is no query.
BOOL (^ApxSearchTest(NSString *query))(NSDictionary *attributes);
