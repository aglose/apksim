// Passes for Wallet. A pass is a ZIP archive with pass.json, images, texts per language, manifest.json (the SHA-1 of every other file)
// and a signature. They are kept in the app's container: an app sees the passes that it added itself, no other app's.
#import <PassKit/PassKit.h>
#include <CommonCrypto/CommonDigest.h>
#include "ApxSystem_Private.h"

// UNDOCUMENTED: what these say.
NSErrorDomain const PKPassKitErrorDomain = @"PKPassKitErrorDomain";
PKPassLibraryNotificationName const PKPassLibraryDidChangeNotification = @"PKPassLibraryDidChangeNotification";
PKPassLibraryNotificationName const PKPassLibraryRemotePaymentPassesDidChangeNotification = @"PKPassLibraryRemotePaymentPassesDidChangeNotification";
PKPassLibraryNotificationKey const PKPassLibraryAddedPassesUserInfoKey = @"PKPassLibraryAddedPasses";
PKPassLibraryNotificationKey const PKPassLibraryReplacementPassesUserInfoKey = @"PKPassLibraryReplacementPasses";
PKPassLibraryNotificationKey const PKPassLibraryRemovedPassInfosUserInfoKey = @"PKPassLibraryRemovedPassInfos";
PKPassLibraryNotificationKey const PKPassLibraryPassTypeIdentifierUserInfoKey = @"PKPassLibraryPassTypeIdentifier";
PKPassLibraryNotificationKey const PKPassLibrarySerialNumberUserInfoKey = @"PKPassLibrarySerialNumber";
PKPassLibraryNotificationKey const PKPassLibraryRecoveredPassesUserInfoKey = @"PKPassLibraryRecoveredPasses";

static NSDictionary *json(NSData *data) {
  id d = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  return [d isKindOfClass:NSDictionary.class] ? d : nil;
}
static id typed(NSDictionary *d, NSString *key, Class class) { return [d[key] isKindOfClass:class] ? d[key] : nil; }
#define TEXT(d, key) ((NSString *)typed(d, key, NSString.class))

static NSDate *date(NSString *s) {  // W3C's: the seconds may be missing
  if (!s) return nil;
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  for (NSString *format in @[@"yyyy-MM-dd'T'HH:mm:ssXXXXX", @"yyyy-MM-dd'T'HH:mmXXXXX", @"yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"]) {
    f.dateFormat = format;
    NSDate *d = [f dateFromString:s];
    if (d) return d;
  }
  return nil;
}

@interface PKPassRelevantDate ()
@property(nonatomic, copy) NSDateInterval *interval;
@property(nonatomic, copy) NSDate *date;
@end
@implementation PKPassRelevantDate
@end
@implementation PKObject
@end

static NSError *passError(PKPassKitErrorCode code, NSString *text) {
  return [NSError errorWithDomain:PKPassKitErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: text}];
}

@interface PKPass () {
 @package
  NSData *_data;
  NSDictionary<NSString *, NSData *> *_files;
  NSDictionary *_json, *_strings;
}
@end
@implementation PKPass
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
  NSError *wrong = nil;
  if ((self = [super init])) {
    _data = [data copy];
    _files = ApxUnzip(_data);
    _json = json(_files[@"pass.json"]);
    NSDictionary *manifest = json(_files[@"manifest.json"]);
    if (!TEXT(_json, @"passTypeIdentifier") || !TEXT(_json, @"serialNumber") || !TEXT(_json, @"organizationName") || !TEXT(_json, @"description"))
      wrong = passError(PKInvalidDataError, @"The pass cannot be read because it isn’t valid.");
    else if ([typed(_json, @"formatVersion", NSNumber.class) integerValue] != 1)
      wrong = passError(PKUnsupportedVersionError, @"The pass has a version that isn’t supported.");
    else if (!_files[@"signature"] || ![self _apxMatches:manifest])
      wrong = passError(PKInvalidSignature, @"The pass cannot be read because it isn’t signed as it should be.");
    else apx_gap("PassKit: who signed a pass is not checked");
  }
  if (error) *error = wrong;
  return wrong ? nil : self;
}
- (BOOL)_apxMatches:(NSDictionary *)manifest {
  for (NSString *name in _files) {
    if ([name isEqual:@"manifest.json"] || [name isEqual:@"signature"]) continue;
    uint8_t sum[CC_SHA1_DIGEST_LENGTH];
    char hex[2 * CC_SHA1_DIGEST_LENGTH + 1];
    CC_SHA1(_files[name].bytes, (CC_LONG)_files[name].length, sum);
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", sum[i]);
    if ([TEXT(manifest, name) caseInsensitiveCompare:@(hex)] || !TEXT(manifest, name)) return NO;
  }
  return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithData:[coder decodeObjectOfClass:NSData.class forKey:@"data"] error:NULL]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_data forKey:@"data"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return self.serialNumber.hash; }
- (BOOL)isEqual:(PKPass *)o { return [o isKindOfClass:PKPass.class] && [_data isEqual:o->_data]; }

- (PKPassType)passType { return PKPassTypeBarcode; }
- (PKSecureElementPass *)secureElementPass { return nil; }
- (PKPaymentPass *)paymentPass { return nil; }
- (BOOL)isRemotePass { return NO; }
- (NSURL *)passURL { return nil; }  // there is no Wallet to open it
- (NSString *)deviceName { return UIDevice.currentDevice.model; }
- (NSString *)serialNumber { return TEXT(_json, @"serialNumber"); }
- (NSString *)passTypeIdentifier { return TEXT(_json, @"passTypeIdentifier"); }
- (NSString *)authenticationToken { return TEXT(_json, @"authenticationToken"); }
- (NSDictionary *)userInfo { return typed(_json, @"userInfo", NSDictionary.class); }
- (NSURL *)webServiceURL {
  NSString *s = TEXT(_json, @"webServiceURL");
  return s ? [NSURL URLWithString:s] : nil;
}

// A file of the user's language, else the one for all.
- (NSData *)_apxFile:(NSString *)name {
  NSMutableOrderedSet *languages = [NSMutableOrderedSet new];
  for (NSString *path in _files)
    if ([path.lastPathComponent isEqual:name] && [path.stringByDeletingLastPathComponent hasSuffix:@".lproj"])
      [languages addObject:path.stringByDeletingLastPathComponent.stringByDeletingPathExtension];
  [languages sortUsingComparator:^(NSString *a, NSString *b) { return [a compare:b]; }];
  NSString *best = [NSBundle preferredLocalizationsFromArray:languages.array forPreferences:NSLocale.preferredLanguages].firstObject;
  return (best ? _files[[NSString stringWithFormat:@"%@.lproj/%@", best, name]] : nil) ?: _files[name];
}
- (NSString *)_apxText:(NSString *)s {
  if (!s) return nil;
  if (!_strings) {
    NSData *file = [self _apxFile:@"pass.strings"];
    id d = file ? [NSPropertyListSerialization propertyListWithData:file options:0 format:NULL error:NULL] : nil;
    _strings = [d isKindOfClass:NSDictionary.class] ? d : @{};
  }
  return TEXT(_strings, s) ?: s;
}
- (NSString *)organizationName { return [self _apxText:TEXT(_json, @"organizationName")]; }
- (NSString *)localizedDescription { return [self _apxText:TEXT(_json, @"description")]; }
static NSString *const kStyles[][2] = {{@"boardingPass", @"Boarding Pass"}, {@"coupon", @"Coupon"}, {@"eventTicket", @"Event Ticket"}, {@"storeCard", @"Store Card"}, {@"generic", @"Pass"}};
- (NSString *)localizedName {
  for (int i = 0; i < 5; i++) if (_json[kStyles[i][0]]) return kStyles[i][1];
  return @"Pass";
}
- (id)localizedValueForFieldKey:(NSString *)key {
  for (int i = 0; i < 5; i++) {
    NSDictionary *style = typed(_json, kStyles[i][0], NSDictionary.class);
    for (NSString *group in @[@"headerFields", @"primaryFields", @"secondaryFields", @"auxiliaryFields", @"backFields", @"additionalInfoFields"])
      for (NSDictionary *field in typed(style, group, NSArray.class)) {
        if (![field isKindOfClass:NSDictionary.class] || ![field[@"key"] isEqual:key]) continue;
        id value = field[@"value"];
        return [value isKindOfClass:NSString.class] ? [self _apxText:value] : value;
      }
  }
  return nil;
}
- (UIImage *)icon {
  for (int scale = (int)UIScreen.mainScreen.scale, i = 0; i < 4; i++) {
    int s = i ? 4 - i : scale;
    NSData *data = [self _apxFile:s == 1 ? @"icon.png" : [NSString stringWithFormat:@"icon@%dx.png", s]];
    UIImage *image = data ? [UIImage imageWithData:data scale:s] : nil;
    if (image) return image;
  }
  return [UIImage new];
}
- (NSArray<PKPassRelevantDate *> *)relevantDates {
  NSMutableArray *all = [NSMutableArray new];
  for (NSDictionary *d in typed(_json, @"relevantDates", NSArray.class)) {
    if (![d isKindOfClass:NSDictionary.class]) continue;
    PKPassRelevantDate *r = [PKPassRelevantDate new];
    NSDate *start = date(TEXT(d, @"startDate")), *end = date(TEXT(d, @"endDate"));
    r.date = date(TEXT(d, @"date"));
    if (start && end && [end compare:start] != NSOrderedAscending) r.interval = [[NSDateInterval alloc] initWithStartDate:start endDate:end];
    if (r.date || r.interval) [all addObject:r];
  }
  return all;
}
- (NSDate *)relevantDate {
  PKPassRelevantDate *first = self.relevantDates.firstObject;
  return date(TEXT(_json, @"relevantDate")) ?: first.date ?: first.interval.startDate;
}
@end
@implementation PKSecureElementPass
@end
@implementation PKPaymentPass
@end

// ---- The library ----
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<PKPass *> *kept;
static void load(void) {
  kept = [NSMutableArray new];
  NSArray *all = ApxStoreRead(@"passes");
  for (NSData *data in [all isKindOfClass:NSArray.class] ? all : @[]) {
    PKPass *pass = [data isKindOfClass:NSData.class] ? [[PKPass alloc] initWithData:data error:NULL] : nil;
    if (pass) [kept addObject:pass];
  }
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&lock, load); }
static BOOL same(PKPass *a, PKPass *b) { return [a.serialNumber isEqual:b.serialNumber] && [a.passTypeIdentifier isEqual:b.passTypeIdentifier]; }
static NSArray<PKPass *> *stored(void) {
  os_unfair_lock_lock(&lock);
  if (!kept) load();
  NSArray *all = [kept copy];
  os_unfair_lock_unlock(&lock);
  return all;
}
// Takes the old ones out, puts the new ones in or in the place of theirs, and says so. A pass is known by its type and number.
static void change(NSArray<PKPass *> *in, PKPass *out) {
  NSMutableArray *added = [NSMutableArray new], *replaced = [NSMutableArray new], *removed = [NSMutableArray new];
  stored();
  os_unfair_lock_lock(&lock);
  for (PKPass *pass in in) {
    NSUInteger i = [kept indexOfObjectPassingTest:^(PKPass *p, NSUInteger n, BOOL *stop) { return same(p, pass); }];
    if (i == NSNotFound) [kept addObject:pass], [added addObject:pass];
    else if (![kept[i] isEqual:pass]) kept[i] = pass, [replaced addObject:pass];
  }
  if (out) {
    NSUInteger i = [kept indexOfObjectPassingTest:^(PKPass *p, NSUInteger n, BOOL *stop) { return same(p, out); }];
    if (i != NSNotFound) {
      [kept removeObjectAtIndex:i];
      [removed addObject:@{PKPassLibraryPassTypeIdentifierUserInfoKey: out.passTypeIdentifier, PKPassLibrarySerialNumberUserInfoKey: out.serialNumber}];
    }
  }
  NSMutableArray *data = [NSMutableArray new];
  for (PKPass *pass in kept) [data addObject:pass->_data];
  NSMutableDictionary *info = [NSMutableDictionary new];
  if (added.count) info[PKPassLibraryAddedPassesUserInfoKey] = added;
  if (replaced.count) info[PKPassLibraryReplacementPassesUserInfoKey] = replaced;
  if (removed.count) info[PKPassLibraryRemovedPassInfosUserInfoKey] = removed;
  if (info.count) ApxStoreWrite(@"passes", data);
  os_unfair_lock_unlock(&lock);
  if (info.count) ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:PKPassLibraryDidChangeNotification object:nil userInfo:info]; });
}

// An archive of passes: a file whose files are passes.
NSArray<NSData *> *ApxPassesIn(NSData *archive) {
  NSDictionary<NSString *, NSData *> *files = ApxUnzip(archive);
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *name in [files.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if (![name.pathExtension caseInsensitiveCompare:@"pkpass"] && ![name hasPrefix:@"__MACOSX/"]) [all addObject:files[name]];
  return all;
}

@implementation PKPassLibrary
+ (BOOL)isPassLibraryAvailable { return YES; }
- (NSArray *)passes { return stored(); }
- (NSArray *)passesOfType:(PKPassType)type { return type == PKPassTypeSecureElement ? @[] : stored(); }
- (PKPass *)passWithPassTypeIdentifier:(NSString *)identifier serialNumber:(NSString *)number {
  for (PKPass *p in stored()) if ([p.serialNumber isEqual:number] && [p.passTypeIdentifier isEqual:identifier]) return p;
  return nil;
}
- (BOOL)containsPass:(PKPass *)pass { return pass && [self passWithPassTypeIdentifier:pass.passTypeIdentifier serialNumber:pass.serialNumber]; }
- (BOOL)replacePassWithPass:(PKPass *)pass {
  if (![self containsPass:pass]) return NO;
  change(@[pass], nil);
  return YES;
}
- (void)removePass:(PKPass *)pass { if (pass) change(nil, pass); }
- (void)addPasses:(NSArray<PKPass *> *)passes withCompletionHandler:(void (^)(PKPassLibraryAddPassesStatus))completion {
  passes = [passes copy];
  if (passes.count && ApxPermission(@"wallet") > 0) {
    change(passes, nil);
    if (completion) ApxOnMain(^{ completion(PKPassLibraryDidAddPasses); });
    return;
  }
  NSString *title = passes.count == 1 ? @"Add Pass to Wallet?" : [NSString stringWithFormat:@"Add %d Passes to Wallet?", (int)passes.count];
  ApxOnMain(^{
    ApxSystemAlert(title, passes.count == 1 ? passes[0].localizedDescription : nil, @[@"Cancel", @"Review", @"Add"], ^(NSInteger i) {
      if (i == 2) change(passes, nil);
      if (completion) completion(i == 2 ? PKPassLibraryDidAddPasses : i == 1 ? PKPassLibraryShouldReviewPasses : PKPassLibraryDidCancelAddPasses);
    });
  });
}

// Cards need a chip that is not there.
- (NSArray *)remoteSecureElementPasses { return @[]; }
- (BOOL)isSecureElementPassActivationAvailable { return NO; }
- (BOOL)canAddSecureElementPassWithPrimaryAccountIdentifier:(NSString *)identifier { return NO; }
- (BOOL)canAddFelicaPass { return NO; }
- (void)activateSecureElementPass:(PKSecureElementPass *)pass withActivationData:(NSData *)data completion:(void (^)(BOOL, NSError *))completion {
  if (completion) ApxOnMain(^{ completion(NO, passError(PKNotEntitledError, @"There is no card to activate.")); });
}
- (void)presentSecureElementPass:(PKSecureElementPass *)pass {}
- (void)openPaymentSetup { apx_gap("PassKit: payment authorization unavailable"); }
+ (PKSuppressionRequestToken)requestAutomaticPassPresentationSuppressionWithResponseHandler:(void (^)(PKAutomaticPassPresentationSuppressionResult))handler {
  if (handler) ApxOnMain(^{ handler(PKAutomaticPassPresentationSuppressionResultNotSupported); });
  return 0;
}
+ (void)endAutomaticPassPresentationSuppressionWithRequestToken:(PKSuppressionRequestToken)token {}
+ (BOOL)isSuppressingAutomaticPassPresentation { return NO; }
@end

// ---- What the user sees ----
static UIView *card(PKPass *pass) {
  UIView *card = [UIView new];
  card.backgroundColor = UIColor.secondarySystemBackgroundColor;
  card.layer.cornerRadius = 12;
  UIImageView *icon = [[UIImageView alloc] initWithImage:pass.icon];
  icon.contentMode = UIViewContentModeScaleAspectFit;
  UILabel *name = [UILabel new], *text = [UILabel new];
  name.text = pass.organizationName;
  name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  text.text = pass.localizedDescription;
  text.numberOfLines = 0;
  UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[name, text]];
  texts.axis = UILayoutConstraintAxisVertical;
  UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, texts]];
  row.spacing = 12;
  row.alignment = UIStackViewAlignmentCenter;
  row.layoutMargins = UIEdgeInsetsMake(16, 16, 16, 16);
  row.layoutMarginsRelativeArrangement = YES;
  row.frame = card.bounds;
  row.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [card addSubview:row];
  [icon.widthAnchor constraintEqualToConstant:40].active = YES;
  [icon.heightAnchor constraintEqualToConstant:40].active = YES;
  [card.heightAnchor constraintGreaterThanOrEqualToConstant:100].active = YES;
  return card;
}

@implementation PKAddPassesViewController {
  NSArray<PKPass *> *_passes;
}
+ (BOOL)canAddPasses { return YES; }
- (instancetype)initWithPass:(PKPass *)pass { return [self initWithPasses:pass ? @[pass] : @[]]; }
- (instancetype)initWithPasses:(NSArray<PKPass *> *)passes {
  if (!passes.count) return nil;
  if ((self = [super initWithNibName:nil bundle:nil])) _passes = [passes copy];
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIScrollView *scroll = [UIScrollView new];
  UIStackView *stack = [UIStackView new];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 12;
  for (PKPass *pass in _passes) [stack addArrangedSubview:card(pass)];
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [scroll addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
    [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16],
    [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
    [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
    [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32],
  ]];
  __weak PKAddPassesViewController *weak = self;
  UINavigationItem *item = ApxPlaceholder(self, _passes.count == 1 ? @"Add Pass" : @"Add Passes", @"Cancel", scroll, nil, ^{ [weak _apxFinish]; });
  item.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:_passes.count == 1 ? @"Add" : @"Add All" style:UIBarButtonItemStyleDone target:self action:@selector(_apxAdd)];
}
- (void)_apxAdd {
  change(_passes, nil);
  [self _apxFinish];
}
// The delegate dismisses it; without one that answers it goes by itself.
- (void)_apxFinish {
  if ([_delegate respondsToSelector:@selector(addPassesViewControllerDidFinish:)]) [_delegate addPassesViewControllerDidFinish:self];
  else ApxDismiss(self);
}
@end

@implementation PKAddPassButton
+ (instancetype)addPassButtonWithStyle:(PKAddPassButtonStyle)style { return [[self alloc] initWithAddPassButtonStyle:style]; }
- (instancetype)initWithAddPassButtonStyle:(PKAddPassButtonStyle)style {
  if ((self = [super initWithFrame:CGRectMake(0, 0, 170, 44)])) {  // UNDOCUMENTED: the size it wants
    [self setTitle:@"Add to Wallet" forState:UIControlStateNormal];
    [self setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    self.backgroundColor = UIColor.blackColor;
    self.layer.cornerRadius = 8;
    self.addPassButtonStyle = style;
  }
  return self;
}
- (void)setAddPassButtonStyle:(PKAddPassButtonStyle)style {
  _addPassButtonStyle = style;
  self.layer.borderWidth = style == PKAddPassButtonStyleBlackOutline ? 1 : 0;
  self.layer.borderColor = UIColor.lightGrayColor.CGColor;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(170, 44); }
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
@end
