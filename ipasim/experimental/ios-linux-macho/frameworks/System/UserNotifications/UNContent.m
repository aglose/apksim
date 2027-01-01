#import <CoreLocation/CoreLocation.h>
#import "UN_Private.h"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

NSErrorDomain const UNErrorDomain = @"UNErrorDomain";
NSString *const UNNotificationAttachmentOptionsTypeHintKey = @"UNNotificationAttachmentOptionsTypeHintKey",
    *const UNNotificationAttachmentOptionsThumbnailHiddenKey = @"UNNotificationAttachmentOptionsThumbnailHiddenKey",
    *const UNNotificationAttachmentOptionsThumbnailClippingRectKey =
        @"UNNotificationAttachmentOptionsThumbnailClippingRectKey",
    *const UNNotificationAttachmentOptionsThumbnailTimeKey = @"UNNotificationAttachmentOptionsThumbnailTimeKey";
NSString *const UNNotificationDefaultActionIdentifier = @"com.apple.UNNotificationDefaultActionIdentifier",
    *const UNNotificationDismissActionIdentifier = @"com.apple.UNNotificationDismissActionIdentifier";

static NSArray *plists(NSArray *values) {
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:values.count];
  for (id<ApxPlistValue> v in values) [all addObject:[v _apxPlist]];
  return all;
}

@implementation UNNotificationSound {
  NSDictionary *_plist;  // kind, name, volume
}
APX_PLIST_VALUE
- (NSDictionary *)_apxPlist { return _plist; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init])) _plist = [d copy];
  return self;
}
static UNNotificationSound *sound(NSString *kind, NSString *name, float volume) {
  return [[UNNotificationSound alloc] initWithApxPlist:@{@"kind" : kind, @"name" : name ?: @"", @"volume" : @(volume)}];
}
+ (UNNotificationSound *)defaultSound { return sound(@"alert", nil, 1); }
+ (UNNotificationSound *)defaultRingtoneSound { return sound(@"ringtone", nil, 1); }
+ (UNNotificationSound *)defaultCriticalSound { return sound(@"critical", nil, 1); }
+ (instancetype)defaultCriticalSoundWithAudioVolume:(float)volume { return sound(@"critical", nil, volume); }
+ (instancetype)soundNamed:(NSString *)name { return sound(@"alert", name, 1); }
+ (instancetype)ringtoneSoundNamed:(NSString *)name { return sound(@"ringtone", name, 1); }
+ (instancetype)criticalSoundNamed:(NSString *)name { return sound(@"critical", name, 1); }
+ (instancetype)criticalSoundNamed:(NSString *)name withAudioVolume:(float)volume {
  return sound(@"critical", name, volume);
}
@end

@implementation UNNotificationAttachment
APX_PLIST_VALUE
- (NSDictionary *)_apxPlist { return @{@"id" : _identifier, @"url" : _URL.absoluteString, @"type" : _type}; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init])) {
    _identifier = [d[@"id"] copy];
    _URL = [NSURL URLWithString:d[@"url"]];
    _type = [d[@"type"] copy];
  }
  return self;
}
+ (instancetype)attachmentWithIdentifier:(NSString *)identifier
                                     URL:(NSURL *)URL
                                 options:(NSDictionary *)options
                                   error:(NSError **)error {
  static NSDictionary *types;
  if (!types)
    types = @{
      @"png" : @"public.png",
      @"jpg" : @"public.jpeg",
      @"jpeg" : @"public.jpeg",
      @"gif" : @"com.compuserve.gif",
      @"aif" : @"public.aiff-audio",
      @"aiff" : @"public.aiff-audio",
      @"wav" : @"com.microsoft.waveform-audio",
      @"mp3" : @"public.mp3",
      @"m4a" : @"public.mpeg-4-audio",
      @"mp4" : @"public.mpeg-4",
      @"m4v" : @"com.apple.m4v-video",
      @"mpg" : @"public.mpeg",
      @"mpeg" : @"public.mpeg",
      @"mov" : @"com.apple.quicktime-movie",
      @"avi" : @"public.avi"
    };
  NSInteger code = 0;
  NSString *type =
      options[UNNotificationAttachmentOptionsTypeHintKey] ?: types[URL.pathExtension.lowercaseString ?: @""];
  BOOL folder = NO;
  if (!URL.isFileURL || ![[NSFileManager defaultManager] fileExistsAtPath:URL.path isDirectory:&folder] || folder)
    code = UNErrorCodeAttachmentInvalidURL;
  else if (!type)
    code = UNErrorCodeAttachmentUnrecognizedType;
  if (code) {
    NSString *text =
        code == UNErrorCodeAttachmentInvalidURL ? @"Invalid attachment file URL" : @"Unrecognized attachment file type";
    if (error) *error = [NSError errorWithDomain:UNErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
    return nil;
  }
  if (!identifier.length) identifier = [NSUUID UUID].UUIDString;
  return [[self alloc] initWithApxPlist:@{@"id" : identifier, @"url" : URL.absoluteString, @"type" : type}];
}
@end

@implementation UNNotificationContent
APX_PLIST_VALUE_BUT_COPY
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) {
    _body = _categoryIdentifier = _launchImageName = _subtitle = _threadIdentifier = _title = _summaryArgument = @"";
    _attachments = @[];
    _userInfo = @{};
    _interruptionLevel = UNNotificationInterruptionLevelActive;
  }
  return self;
}
- (void)_apxCopyFrom:(UNNotificationContent *)c {
  _attachments = c->_attachments;
  _badge = c->_badge;
  _body = c->_body;
  _categoryIdentifier = c->_categoryIdentifier;
  _launchImageName = c->_launchImageName;
  _sound = c->_sound;
  _subtitle = c->_subtitle;
  _threadIdentifier = c->_threadIdentifier;
  _title = c->_title;
  _userInfo = c->_userInfo;
  _summaryArgument = c->_summaryArgument;
  _summaryArgumentCount = c->_summaryArgumentCount;
  _targetContentIdentifier = c->_targetContentIdentifier;
  _interruptionLevel = c->_interruptionLevel;
  _relevanceScore = c->_relevanceScore;
  _filterCriteria = c->_filterCriteria;
}
- (id)copyWithZone:(NSZone *)zone {
  if ([self class] == [UNNotificationContent class]) return self;
  UNNotificationContent *c = [[UNNotificationContent alloc] init];
  [c _apxCopyFrom:self];
  return c;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  UNMutableNotificationContent *c = [[UNMutableNotificationContent alloc] init];
  [c _apxCopyFrom:self];
  return c;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"attachments"] = plists(_attachments);
  d[@"badge"] = _badge;
  d[@"body"] = _body;
  d[@"category"] = _categoryIdentifier;
  d[@"launchImage"] = _launchImageName;
  d[@"sound"] = [_sound _apxPlist];
  d[@"subtitle"] = _subtitle;
  d[@"thread"] = _threadIdentifier;
  d[@"title"] = _title;
  d[@"userInfo"] = _userInfo;
  d[@"summary"] = _summaryArgument;
  d[@"summaryCount"] = @(_summaryArgumentCount);
  d[@"target"] = _targetContentIdentifier;
  d[@"level"] = @(_interruptionLevel);
  d[@"relevance"] = @(_relevanceScore);
  d[@"filter"] = _filterCriteria;
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [self init])) {
    NSMutableArray *attachments = [NSMutableArray array];
    for (NSDictionary *a in d[@"attachments"])
      [attachments addObject:[[UNNotificationAttachment alloc] initWithApxPlist:a]];
    _attachments = attachments;
    _badge = d[@"badge"];
    _body = d[@"body"] ?: @"";
    _categoryIdentifier = d[@"category"] ?: @"";
    _launchImageName = d[@"launchImage"] ?: @"";
    _sound = d[@"sound"] ? [[UNNotificationSound alloc] initWithApxPlist:d[@"sound"]] : nil;
    _subtitle = d[@"subtitle"] ?: @"";
    _threadIdentifier = d[@"thread"] ?: @"";
    _title = d[@"title"] ?: @"";
    _userInfo = [d[@"userInfo"] copy] ?: @{};
    _summaryArgument = d[@"summary"] ?: @"";
    _summaryArgumentCount = [d[@"summaryCount"] unsignedIntegerValue];
    _targetContentIdentifier = d[@"target"];
    _interruptionLevel = [d[@"level"] unsignedIntegerValue];
    _relevanceScore = [d[@"relevance"] doubleValue];
    _filterCriteria = d[@"filter"];
  }
  return self;
}
- (NSArray<UNNotificationAttachment *> *)attachments { return _attachments; }
- (NSNumber *)badge { return _badge; }
- (NSString *)body { return _body; }
- (NSString *)categoryIdentifier { return _categoryIdentifier; }
- (NSString *)launchImageName { return _launchImageName; }
- (UNNotificationSound *)sound { return _sound; }
- (NSString *)subtitle { return _subtitle; }
- (NSString *)threadIdentifier { return _threadIdentifier; }
- (NSString *)title { return _title; }
- (NSDictionary *)userInfo { return _userInfo; }
- (NSString *)summaryArgument { return _summaryArgument; }
- (NSUInteger)summaryArgumentCount { return _summaryArgumentCount; }
- (NSString *)targetContentIdentifier { return _targetContentIdentifier; }
- (UNNotificationInterruptionLevel)interruptionLevel { return _interruptionLevel; }
- (double)relevanceScore { return _relevanceScore; }
- (NSString *)filterCriteria { return _filterCriteria; }
@end
@implementation UNMutableNotificationContent
@dynamic attachments, badge, body, categoryIdentifier, launchImageName, sound, subtitle, threadIdentifier, title,
    userInfo, summaryArgument, summaryArgumentCount, targetContentIdentifier, interruptionLevel, relevanceScore,
    filterCriteria;
- (void)setAttachments:(NSArray<UNNotificationAttachment *> *)v { _attachments = [v copy] ?: @[]; }
- (void)setBadge:(NSNumber *)v { _badge = [v copy]; }
- (void)setBody:(NSString *)v { _body = [v copy] ?: @""; }
- (void)setCategoryIdentifier:(NSString *)v { _categoryIdentifier = [v copy] ?: @""; }
- (void)setLaunchImageName:(NSString *)v { _launchImageName = [v copy] ?: @""; }
- (void)setSound:(UNNotificationSound *)v { _sound = [v copy]; }
- (void)setSubtitle:(NSString *)v { _subtitle = [v copy] ?: @""; }
- (void)setThreadIdentifier:(NSString *)v { _threadIdentifier = [v copy] ?: @""; }
- (void)setTitle:(NSString *)v { _title = [v copy] ?: @""; }
- (void)setUserInfo:(NSDictionary *)v { _userInfo = [v copy] ?: @{}; }
- (void)setSummaryArgument:(NSString *)v { _summaryArgument = [v copy] ?: @""; }
- (void)setSummaryArgumentCount:(NSUInteger)v { _summaryArgumentCount = v; }
- (void)setTargetContentIdentifier:(NSString *)v { _targetContentIdentifier = [v copy]; }
- (void)setInterruptionLevel:(UNNotificationInterruptionLevel)v { _interruptionLevel = v; }
- (void)setRelevanceScore:(double)v { _relevanceScore = v; }
- (void)setFilterCriteria:(NSString *)v { _filterCriteria = [v copy]; }
@end
@implementation NSString (UNUserNotificationCenterSupport)
+ (NSString *)localizedUserNotificationStringForKey:(NSString *)key arguments:(NSArray *)arguments {
  NSString *format = [[NSBundle mainBundle] localizedStringForKey:key value:key table:nil];
  NSMutableString *out = [NSMutableString string];
  NSUInteger next = 0, n = format.length;
  for (NSUInteger i = 0; i < n; i++) {
    unichar c = [format characterAtIndex:i];
    if (c != '%' || i + 1 == n) {
      [out appendFormat:@"%C", c];
      continue;
    }
    NSUInteger at = i + 1, number = 0;
    while (at < n && isdigit([format characterAtIndex:at])) number = number * 10 + [format characterAtIndex:at++] - '0';
    if (number && at < n && [format characterAtIndex:at] == '$') at++;
    if (at < n && [format characterAtIndex:at] == '@') {
      NSUInteger which = number ? number - 1 : next++;
      [out appendString:which < arguments.count ? [arguments[which] description] : @""];
      i = at;
    } else {
      [out appendString:@"%"];
      if ([format characterAtIndex:i + 1] == '%') i++;
    }
  }
  return out;
}
@end

// ---- Triggers ----
static const struct { __unsafe_unretained NSString *name; NSCalendarUnit unit;
} kUnits[] = {{@"era", NSCalendarUnitEra},
              {@"year", NSCalendarUnitYear},
              {@"month", NSCalendarUnitMonth},
              {@"day", NSCalendarUnitDay},
              {@"hour", NSCalendarUnitHour},
              {@"minute", NSCalendarUnitMinute},
              {@"second", NSCalendarUnitSecond},
              {@"nanosecond", NSCalendarUnitNanosecond},
              {@"weekday", NSCalendarUnitWeekday},
              {@"weekdayOrdinal", NSCalendarUnitWeekdayOrdinal},
              {@"quarter", NSCalendarUnitQuarter},
              {@"weekOfMonth", NSCalendarUnitWeekOfMonth},
              {@"weekOfYear", NSCalendarUnitWeekOfYear},
              {@"yearForWeekOfYear", NSCalendarUnitYearForWeekOfYear}};
enum { UnitCount = sizeof kUnits / sizeof *kUnits };

@implementation UNNotificationTrigger
APX_PLIST_VALUE
- (instancetype)initApx { return [super init]; }
- (BOOL)repeats { return _repeats; }
- (NSDate *)_apxNextAfter:(NSDate *)date { return nil; }
- (NSDate *)_apxNextFor:(NSDate *)added after:(NSDate *)date { return [self _apxNextAfter:date]; }
- (NSDictionary *)_apxPlist { return @{@"class" : NSStringFromClass([self class]), @"repeats" : @(_repeats)}; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [self initApx])) _repeats = [d[@"repeats"] boolValue];
  return self;
}
+ (UNNotificationTrigger *)_apxTriggerWithPlist:(NSDictionary *)d {
  Class c = NSClassFromString(d[@"class"] ?: @"");
  return [c isSubclassOfClass:[UNNotificationTrigger class]] ? [[c alloc] initWithApxPlist:d] : nil;
}
@end
@implementation UNPushNotificationTrigger
@end
@implementation UNTimeIntervalNotificationTrigger
+ (instancetype)triggerWithTimeInterval:(NSTimeInterval)seconds repeats:(BOOL)repeats {
  if (!(seconds > 0))
    [NSException raise:NSInternalInconsistencyException format:@"time interval must be greater than 0"];
  if (repeats && seconds < 60)
    [NSException raise:NSInternalInconsistencyException format:@"time interval must be at least 60 if repeating"];
  return [[self alloc] initWithApxPlist:@{@"seconds" : @(seconds), @"repeats" : @(repeats)}];
}
- (NSDictionary *)_apxPlist {
  return @{@"class" : @"UNTimeIntervalNotificationTrigger", @"repeats" : @(_repeats), @"seconds" : @(_timeInterval)};
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super initWithApxPlist:d])) _timeInterval = [d[@"seconds"] doubleValue];
  return self;
}
- (NSDate *)nextTriggerDate { return [NSDate dateWithTimeIntervalSinceNow:_timeInterval]; }
- (NSDate *)_apxNextAfter:(NSDate *)date { return [date dateByAddingTimeInterval:_timeInterval]; }
- (NSDate *)_apxNextFor:(NSDate *)added after:(NSDate *)date {
  double passed = [date timeIntervalSinceDate:added];
  if (passed < 0) passed = 0;
  if (!_repeats) return passed < _timeInterval ? [added dateByAddingTimeInterval:_timeInterval] : nil;
  return [added dateByAddingTimeInterval:(floor(passed / _timeInterval) + 1) * _timeInterval];
}
@end
@implementation UNCalendarNotificationTrigger
+ (instancetype)triggerWithDateMatchingComponents:(NSDateComponents *)components repeats:(BOOL)repeats {
  if (!components)
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: dateComponents"];
  UNCalendarNotificationTrigger *t = [[self alloc] initWithApxPlist:@{@"repeats" : @(repeats)}];
  t->_dateComponents = [components copy];
  return t;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"class"] = @"UNCalendarNotificationTrigger";
  d[@"repeats"] = @(_repeats);
  d[@"calendar"] = _dateComponents.calendar.calendarIdentifier;
  d[@"timeZone"] = _dateComponents.timeZone.name;
  for (int i = 0; i < UnitCount; i++) {
    NSInteger v = [_dateComponents valueForComponent:kUnits[i].unit];
    if (v != NSDateComponentUndefined) d[kUnits[i].name] = @(v);
  }
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super initWithApxPlist:d])) {
    NSDateComponents *c = [[NSDateComponents alloc] init];
    if (d[@"calendar"]) c.calendar = [NSCalendar calendarWithIdentifier:d[@"calendar"]];
    if (d[@"timeZone"]) c.timeZone = [NSTimeZone timeZoneWithName:d[@"timeZone"]];
    for (int i = 0; i < UnitCount; i++)
      if (d[kUnits[i].name]) [c setValue:[d[kUnits[i].name] integerValue] forComponent:kUnits[i].unit];
    _dateComponents = c;
  }
  return self;
}
- (NSDate *)nextTriggerDate { return [self _apxNextAfter:[NSDate date]]; }
- (NSDate *)_apxNextAfter:(NSDate *)date {
  NSCalendar *calendar = [_dateComponents.calendar ?: [NSCalendar currentCalendar] copy];
  if (_dateComponents.timeZone) calendar.timeZone = _dateComponents.timeZone;
  NSDateComponents *c = [[NSDateComponents alloc] init];
  BOOL any = NO;
  for (int i = 0; i < UnitCount; i++) {
    NSInteger v = [_dateComponents valueForComponent:kUnits[i].unit];
    if (v == NSDateComponentUndefined) continue;
    any = YES;
    [c setValue:v forComponent:kUnits[i].unit];
  }
  return any ? [calendar nextDateAfterDate:date matchingComponents:c options:NSCalendarMatchNextTime] : nil;
}
@end
@implementation UNLocationNotificationTrigger
+ (instancetype)triggerWithRegion:(CLRegion *)region repeats:(BOOL)repeats {
  UNLocationNotificationTrigger *t = [[self alloc] initWithApxPlist:@{@"repeats" : @(repeats)}];
  t->_region = [region copy];
  if (![region isKindOfClass:[CLCircularRegion class]]) apx_gap("UNLocationNotificationTrigger: a region that is no circle (never fires)");
  return t;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [[super _apxPlist] mutableCopy];
  d[@"region"] = _region.identifier;
  d[@"entry"] = @(_region.notifyOnEntry);
  d[@"exit"] = @(_region.notifyOnExit);
  if ([_region isKindOfClass:[CLCircularRegion class]]) {
    CLCircularRegion *r = (CLCircularRegion *)_region;
    d[@"latitude"] = @(r.center.latitude);
    d[@"longitude"] = @(r.center.longitude);
    d[@"radius"] = @(r.radius);
  }
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super initWithApxPlist:d]) && d[@"radius"]) {
    CLLocationCoordinate2D center = {[d[@"latitude"] doubleValue], [d[@"longitude"] doubleValue]};
    double radius = [d[@"radius"] doubleValue];
    _region = [[CLCircularRegion alloc] initWithCenter:center radius:radius identifier:d[@"region"]];
    _region.notifyOnEntry = [d[@"entry"] boolValue];
    _region.notifyOnExit = [d[@"exit"] boolValue];
  }
  return self;
}
@end

// ---- Requests, notifications, responses ----
@implementation UNNotificationRequest
APX_PLIST_VALUE
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(UNNotificationContent *)content
                              trigger:(UNNotificationTrigger *)trigger {
  if (!identifier)
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: identifier != nil"];
  if (!content)
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: content != nil"];
  UNNotificationRequest *r = [[self alloc] initWithApxPlist:nil];
  r->_identifier = [identifier copy];
  r->_content = [content copy];
  r->_trigger = [trigger copy];
  return r;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"id"] = _identifier;
  d[@"content"] = [_content _apxPlist];
  d[@"trigger"] = [_trigger _apxPlist];
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init]) && d) {
    _identifier = [d[@"id"] copy];
    _content = [[UNNotificationContent alloc] initWithApxPlist:d[@"content"]];
    _trigger = d[@"trigger"] ? [UNNotificationTrigger _apxTriggerWithPlist:d[@"trigger"]] : nil;
  }
  return self;
}
@end
@implementation UNNotification
APX_PLIST_VALUE
- (instancetype)initWithApxRequest:(UNNotificationRequest *)request date:(NSDate *)date {
  if ((self = [super init])) {
    _request = request;
    _date = [date copy];
  }
  return self;
}
- (NSDictionary *)_apxPlist { return @{@"date" : _date, @"request" : [_request _apxPlist]}; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  return [self initWithApxRequest:[[UNNotificationRequest alloc] initWithApxPlist:d[@"request"]] date:d[@"date"]];
}
@end
@implementation UNNotificationResponse {
 @protected
  NSString *_text;
}
APX_PLIST_VALUE
+ (instancetype)_apxResponseTo:(UNNotification *)notification action:(NSString *)action text:(NSString *)text {
  UNNotificationResponse *r = [(text ? [UNTextInputNotificationResponse class] : [UNNotificationResponse class]) alloc];
  r = [r initWithApxPlist:nil];
  r->_notification = notification;
  r->_actionIdentifier = [action copy];
  r->_text = [text copy];
  r->_targetScene = [UIApplication sharedApplication].connectedScenes.anyObject;
  return r;
}
- (NSDictionary *)_apxPlist {
  return @{@"notification" : [_notification _apxPlist], @"action" : _actionIdentifier, @"text" : _text ?: @""};
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init]) && d) {
    _notification = [[UNNotification alloc] initWithApxPlist:d[@"notification"]];
    _actionIdentifier = [d[@"action"] copy];
    _text = [d[@"text"] copy];
  }
  return self;
}
@end
@implementation UNTextInputNotificationResponse
- (NSString *)userText { return _text; }
@end

// ---- Actions and categories ----
@interface UNNotificationActionIcon () <ApxPlistValue>
@end
@implementation UNNotificationActionIcon {
  NSDictionary *_plist;
}
APX_PLIST_VALUE
- (NSDictionary *)_apxPlist { return _plist; }
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init])) _plist = [d copy];
  return self;
}
+ (instancetype)iconWithTemplateImageName:(NSString *)name {
  return [[self alloc] initWithApxPlist:@{@"template" : name}];
}
+ (instancetype)iconWithSystemImageName:(NSString *)name { return [[self alloc] initWithApxPlist:@{@"system" : name}]; }
@end

@interface UNNotificationAction () <ApxPlistValue> {
 @package
  NSString *_button, *_placeholder;
}
@end
@implementation UNNotificationAction
APX_PLIST_VALUE
+ (instancetype)_apxAction:(NSString *)identifier title:(NSString *)title options:(UNNotificationActionOptions)options
                      icon:(UNNotificationActionIcon *)icon {
  UNNotificationAction *a = [[self alloc] initWithApxPlist:nil];
  a->_identifier = [identifier copy];
  a->_title = [title copy];
  a->_options = options;
  a->_icon = icon;
  return a;
}
+ (instancetype)actionWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                             options:(UNNotificationActionOptions)options {
  return [self _apxAction:identifier title:title options:options icon:nil];
}
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options icon:(UNNotificationActionIcon *)icon {
  return [self _apxAction:identifier title:title options:options icon:icon];
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"id"] = _identifier;
  d[@"title"] = _title;
  d[@"options"] = @(_options);
  d[@"icon"] = [_icon _apxPlist];
  d[@"button"] = _button;
  d[@"placeholder"] = _placeholder;
  return d;
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init]) && d) {
    _identifier = d[@"id"];
    _title = d[@"title"];
    _options = [d[@"options"] unsignedIntegerValue];
    _icon = d[@"icon"] ? [[UNNotificationActionIcon alloc] initWithApxPlist:d[@"icon"]] : nil;
    _button = d[@"button"];
    _placeholder = d[@"placeholder"];
  }
  return self;
}
@end
@implementation UNTextInputNotificationAction
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options icon:(UNNotificationActionIcon *)icon
                textInputButtonTitle:(NSString *)button textInputPlaceholder:(NSString *)placeholder {
  UNTextInputNotificationAction *a = [self _apxAction:identifier title:title options:options icon:icon];
  a->_button = [button copy];
  a->_placeholder = [placeholder copy];
  return a;
}
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                             options:(UNNotificationActionOptions)options
                textInputButtonTitle:(NSString *)button textInputPlaceholder:(NSString *)placeholder {
  return [self actionWithIdentifier:identifier title:title options:options icon:nil textInputButtonTitle:button
               textInputPlaceholder:placeholder];
}
- (NSString *)textInputButtonTitle { return _button; }
- (NSString *)textInputPlaceholder { return _placeholder; }
@end

@interface UNNotificationCategory () <ApxPlistValue>
@end
@implementation UNNotificationCategory
APX_PLIST_VALUE
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intents
         hiddenPreviewsBodyPlaceholder:(NSString *)placeholder
                 categorySummaryFormat:(NSString *)format
                               options:(UNNotificationCategoryOptions)options {
  UNNotificationCategory *c = [[self alloc] initWithApxPlist:nil];
  c->_identifier = [identifier copy];
  c->_actions = [actions copy] ?: @[];
  c->_intentIdentifiers = [intents copy] ?: @[];
  c->_hiddenPreviewsBodyPlaceholder = [placeholder copy] ?: @"";
  c->_categorySummaryFormat = [format copy] ?: @"";
  c->_options = options;
  return c;
}
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intents
         hiddenPreviewsBodyPlaceholder:(NSString *)placeholder
                               options:(UNNotificationCategoryOptions)options {
  return [self categoryWithIdentifier:identifier actions:actions intentIdentifiers:intents
        hiddenPreviewsBodyPlaceholder:placeholder
                categorySummaryFormat:nil
                              options:options];
}
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intents
                               options:(UNNotificationCategoryOptions)options {
  return [self categoryWithIdentifier:identifier actions:actions intentIdentifiers:intents
        hiddenPreviewsBodyPlaceholder:nil
                categorySummaryFormat:nil
                              options:options];
}
- (NSDictionary *)_apxPlist {
  return @{
    @"id" : _identifier,
    @"actions" : plists(_actions),
    @"intents" : _intentIdentifiers,
    @"options" : @(_options),
    @"placeholder" : _hiddenPreviewsBodyPlaceholder,
    @"format" : _categorySummaryFormat
  };
}
- (instancetype)initWithApxPlist:(NSDictionary *)d {
  if ((self = [super init]) && d) {
    NSMutableArray *actions = [NSMutableArray array];
    for (NSDictionary *a in d[@"actions"])
      [actions addObject:[[a[@"button"] ? [UNTextInputNotificationAction class] : [UNNotificationAction class] alloc]
                             initWithApxPlist:a]];
    _identifier = d[@"id"];
    _actions = actions;
    _intentIdentifiers = d[@"intents"];
    _options = [d[@"options"] unsignedIntegerValue];
    _hiddenPreviewsBodyPlaceholder = d[@"placeholder"];
    _categorySummaryFormat = d[@"format"];
  }
  return self;
}
@end
@implementation UNNotificationServiceExtension
- (void)didReceiveNotificationRequest:(UNNotificationRequest *)request
                   withContentHandler:(void (^)(UNNotificationContent *))handler {
  handler(request.content);
}
- (void)serviceExtensionTimeWillExpire {}
@end
