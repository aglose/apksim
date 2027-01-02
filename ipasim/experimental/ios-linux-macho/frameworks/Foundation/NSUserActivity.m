// A record of what the user does. There is no system to hand it to: it only keeps its values. APX_NO_ARC
#import "Foundation_Private.h"

NSString *const NSUserActivityTypeBrowsingWeb = @"NSUserActivityTypeBrowsingWeb";
@implementation NSUserActivity {
  NSString *_type;
}
@synthesize title, userInfo, requiredUserInfoKeys, needsSave, webpageURL, referrerURL, expirationDate, keywords;
@synthesize targetContentIdentifier, persistentIdentifier, eligibleForHandoff, eligibleForSearch,
    eligibleForPublicIndexing;
@synthesize eligibleForPrediction;
- (id)init {
  APXRaise(NSInvalidArgumentException, @"*** %@: use -initWithActivityType:", APXMethodName(self, _cmd));
}
- (id)initWithActivityType:(NSString *)type {
  if (![type length])
    APXRaise(NSInvalidArgumentException, @"*** %@: activityType cannot be empty", APXMethodName(self, _cmd));
  if ((self = [super init])) {
    _type = [type copy];
    eligibleForHandoff = YES;
    self.keywords = [NSSet set];
  }
  return self;
}
- (void)dealloc {
  self.title = self.targetContentIdentifier = self.persistentIdentifier = nil;
  self.userInfo = nil;
  self.requiredUserInfoKeys = nil;
  [keywords release];
  self.webpageURL = self.referrerURL = nil;
  self.expirationDate = nil;
  self.delegate = nil;
  [_type release];
  [super dealloc];
}
- (NSString *)activityType { return _type; }
// Weak, which @synthesize does not do in a file without ARC.
- (id<NSUserActivityDelegate>)delegate {
  return [(NSPointerArray *)objc_getAssociatedObject(self, @selector(delegate)) pointerAtIndex:0];
}
- (void)setDelegate:(id<NSUserActivityDelegate>)d {
  NSPointerArray *cell = nil;
  if (d) { cell = [NSPointerArray weakObjectsPointerArray]; [cell addPointer:d]; }
  objc_setAssociatedObject(self, @selector(delegate), cell, OBJC_ASSOCIATION_RETAIN);
}
- (void)addUserInfoEntriesFromDictionary:(NSDictionary *)d {
  NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:self.userInfo ?: @{}];
  [all addEntriesFromDictionary:d];
  self.userInfo = all;
}
- (void)becomeCurrent { [self _apxSaveIfNeeded]; }
- (void)_apxSaveIfNeeded {
  if (!self.needsSave) return;
  if ([self.delegate respondsToSelector:@selector(userActivityWillSave:)]) [self.delegate userActivityWillSave:self];
  self.needsSave = NO;
}
- (void)resignCurrent {}
- (void)invalidate {}
@end
