#import "ApxSystem_Private.h"
#import "EventKit_Private.h"
#import <objc/runtime.h>

NSString *const EKErrorDomain = @"EKErrorDomain";
NSString *const EKEventStoreChangedNotification = @"EKEventStoreChangedNotification";

// Every object can be written as a dictionary of a property list, which is what the store keeps, and set from one. So
// what has changed is the difference between two of them.
@interface EKObject () {
 @package
  NSDictionary *_kept;  // as it was fetched or saved last, nil: never
  __weak EKEventStore *_store;
}
- (NSDictionary *)_apxRecord;
- (void)_apxTake:(NSDictionary *)record;
- (NSDictionary *)_apxStored;  // as the store has it now
@end
@interface EKEventStore ()
- (NSDictionary *)_apxRecordOf:(NSString *)identifier;
@end
static NSString *textOf(id v) { return [v isKindOfClass:[NSString class]] ? v : nil; }
static NSDate *dateOf(id v) { return [v isKindOfClass:[NSDate class]] ? v : nil; }
static double numberOf(id v) { return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0; }

@implementation EKObject
- (NSDictionary *)_apxRecord { return @{}; }
- (void)_apxTake:(NSDictionary *)record {}
- (NSDictionary *)_apxStored { return [_store _apxRecordOf:_kept[@"id"]]; }
- (BOOL)hasChanges { return ![[self _apxRecord] isEqual:_kept]; }
- (BOOL)isNew { return !_kept; }
- (void)rollback { if (_kept) [self _apxTake:_kept]; }
- (void)reset {
  if (!_kept) return;
  _kept = [self _apxStored] ?: _kept;
  [self _apxTake:_kept];
}
- (BOOL)refresh {
  NSDictionary *now = _kept ? [self _apxStored] : nil;
  if (!now) return NO;
  NSDictionary *mine = [self _apxRecord];
  NSMutableDictionary *merged = [now mutableCopy];
  for (NSString *key in [NSSet setWithArray:[mine.allKeys arrayByAddingObjectsFromArray:_kept.allKeys]])
    if (mine[key] != _kept[key] && ![mine[key] isEqual:_kept[key]]) merged[key] = mine[key];
  _kept = now;
  [self _apxTake:merged];
  return YES;
}
@end
@implementation EKSource
- (NSString *)sourceIdentifier { return @"local"; }
- (NSString *)title { return @"On My iPhone"; }
- (EKSourceType)sourceType { return EKSourceTypeLocal; }
- (NSSet *)calendarsForEntityType:(EKEntityType)type { return [NSSet setWithArray:[_store calendarsForEntityType:type]]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[EKSource class]]; }
- (NSUInteger)hash { return 1; }
@end
@implementation EKCalendar
+ (EKCalendar *)calendarForEntityType:(EKEntityType)type eventStore:(EKEventStore *)store {
  EKCalendar *c = [self new];
  c->_calendarIdentifier = [NSUUID UUID].UUIDString;
  c->_allowedEntityTypes = 1u << type;
  c->_store = store;
  return c;
}
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [@{@"id" : _calendarIdentifier, @"types" : @(_allowedEntityTypes)} mutableCopy];
  r[@"title"] = _title;
  CGFloat red, green, blue, alpha;
  if (_CGColor && [[UIColor colorWithCGColor:_CGColor] getRed:&red green:&green blue:&blue alpha:&alpha])
    r[@"color"] = @[ @(red), @(green), @(blue), @(alpha) ];
  return r;
}
- (void)_apxTake:(NSDictionary *)r {
  _calendarIdentifier = textOf(r[@"id"]);
  _allowedEntityTypes = (EKEntityMask)numberOf(r[@"types"]);
  _title = textOf(r[@"title"]);
  NSArray *c = r[@"color"];
  self.CGColor = [c isKindOfClass:[NSArray class]] && c.count == 4
                     ? [UIColor colorWithRed:numberOf(c[0]) green:numberOf(c[1]) blue:numberOf(c[2]) alpha:numberOf(c[3])].CGColor
                     : NULL;
}
- (BOOL)allowsContentModifications { return YES; }
- (EKCalendarType)type { return EKCalendarTypeLocal; }
- (UIColor *)color { return _CGColor ? [UIColor colorWithCGColor:_CGColor] : nil; }
- (void)setColor:(UIColor *)color { self.CGColor = color.CGColor; }
- (void)setCGColor:(CGColorRef)color {
  CGColorRetain(color);
  CGColorRelease(_CGColor);
  _CGColor = color;
}
- (void)dealloc { CGColorRelease(_CGColor); }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[EKCalendar class]] && [((EKCalendar *)o)->_calendarIdentifier isEqual:_calendarIdentifier];
}
- (NSUInteger)hash { return _calendarIdentifier.hash; }
@end
@implementation EKAlarm
+ (EKAlarm *)alarmWithAbsoluteDate:(NSDate *)date {
  EKAlarm *a = [self new];
  a.absoluteDate = date;
  return a;
}
+ (EKAlarm *)alarmWithRelativeOffset:(NSTimeInterval)offset {
  EKAlarm *a = [self new];
  a.relativeOffset = offset;
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  EKAlarm *a = [EKAlarm new];
  a.absoluteDate = _absoluteDate;
  a.relativeOffset = _relativeOffset;
  a.structuredLocation = _structuredLocation;
  a.proximity = _proximity;
  return a;
}
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [_absoluteDate ? @{@"date" : _absoluteDate} : @{@"offset" : @(_relativeOffset)} mutableCopy];
  r[@"place"] = _structuredLocation._apxRecord;
  if (_proximity) r[@"proximity"] = @(_proximity);
  return r;
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[EKAlarm class]] && [[o _apxRecord] isEqual:[self _apxRecord]]; }
- (NSUInteger)hash { return _absoluteDate.hash ^ (NSUInteger)(NSInteger)_relativeOffset; }
@end

@interface EKCalendarItem () {
 @package
  NSString *_calendarItemIdentifier;
  NSDate *_creationDate, *_lastModifiedDate;
}
@end
@implementation EKCalendarItem
- (instancetype)init {
  if ((self = [super init])) _calendarItemIdentifier = [NSUUID UUID].UUIDString;
  return self;
}
- (NSString *)calendarItemExternalIdentifier { return _calendarItemIdentifier; }
- (void)addAlarm:(EKAlarm *)alarm { self.alarms = [self.alarms ?: @[] arrayByAddingObject:alarm]; }
- (void)removeAlarm:(EKAlarm *)alarm {
  NSMutableArray *rest = [self.alarms mutableCopy];
  NSUInteger i = [rest indexOfObject:alarm];
  if (rest && i != NSNotFound) [rest removeObjectAtIndex:i];
  self.alarms = rest.count ? rest : nil;
}
- (void)setRecurrenceRules:(NSArray<EKRecurrenceRule *> *)rules { _recurrenceRules = rules.count ? @[ rules.lastObject ] : nil; }
- (void)addRecurrenceRule:(EKRecurrenceRule *)rule { if (rule) self.recurrenceRules = @[ rule ]; }
- (void)removeRecurrenceRule:(EKRecurrenceRule *)rule { if (rule && [_recurrenceRules containsObject:rule]) self.recurrenceRules = nil; }
- (BOOL)hasRecurrenceRules { return _recurrenceRules.count > 0; }
- (BOOL)hasAlarms { return _alarms.count > 0; }
- (BOOL)hasNotes { return _notes.length > 0; }
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [NSMutableDictionary dictionaryWithObject:_calendarItemIdentifier forKey:@"id"];
  r[@"calendar"] = _calendar.calendarIdentifier;
  r[@"title"] = _title;
  r[@"location"] = _location;
  r[@"notes"] = _notes;
  r[@"url"] = _URL.absoluteString;
  r[@"zone"] = _timeZone.name;
  r[@"created"] = _creationDate;
  r[@"modified"] = _lastModifiedDate;
  if (_alarms.count) r[@"alarms"] = [_alarms valueForKey:@"_apxRecord"];
  r[@"rule"] = _recurrenceRules.firstObject._apxRecord;
  return r;
}
- (void)_apxTake:(NSDictionary *)r {
  _calendarItemIdentifier = textOf(r[@"id"]) ?: _calendarItemIdentifier;
  _calendar = [_store calendarWithIdentifier:textOf(r[@"calendar"])];
  _title = textOf(r[@"title"]);
  _location = textOf(r[@"location"]);
  _notes = textOf(r[@"notes"]);
  _URL = textOf(r[@"url"]) ? [NSURL URLWithString:r[@"url"]] : nil;
  _timeZone = textOf(r[@"zone"]) ? [NSTimeZone timeZoneWithName:r[@"zone"]] : nil;
  _creationDate = dateOf(r[@"created"]);
  _lastModifiedDate = dateOf(r[@"modified"]);
  NSMutableArray *alarms = [NSMutableArray array];
  if ([r[@"alarms"] isKindOfClass:[NSArray class]])
    for (NSDictionary *a in r[@"alarms"])
      if ([a isKindOfClass:[NSDictionary class]]) {
        EKAlarm *one = dateOf(a[@"date"]) ? [EKAlarm alarmWithAbsoluteDate:a[@"date"]] : [EKAlarm alarmWithRelativeOffset:numberOf(a[@"offset"])];
        one.structuredLocation = [EKStructuredLocation _apxOf:a[@"place"]];
        one.proximity = (EKAlarmProximity)numberOf(a[@"proximity"]);
        [alarms addObject:one];
      }
  _alarms = alarms.count ? alarms : nil;
  EKRecurrenceRule *rule = [EKRecurrenceRule _apxOf:r[@"rule"]];
  _recurrenceRules = rule ? @[ rule ] : nil;
}
// Two that were fetched apart are the same item.
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[EKCalendarItem class]] &&
         [((EKCalendarItem *)o)->_calendarItemIdentifier isEqual:_calendarItemIdentifier];
}
- (NSUInteger)hash { return _calendarItemIdentifier.hash; }
@end
// An event that repeats is one record, with what is not so any more: "except" has the dates that were taken out of the series. One that was changed alone
// is a record of its own, with "series", the identifier of the whole, and "at", its date in it. What a search hands out has "at" too.
static NSDictionary *occurrence(NSDictionary *whole, NSDate *at) {
  NSMutableDictionary *r = [whole mutableCopy];
  r[@"at"] = at, r[@"start"] = at;
  if (dateOf(whole[@"start"]) && dateOf(whole[@"end"])) r[@"end"] = [at dateByAddingTimeInterval:[whole[@"end"] timeIntervalSinceDate:whole[@"start"]]];
  return r;
}
static BOOL excepted(NSDictionary *whole, NSDate *at) { return [whole[@"except"] isKindOfClass:[NSArray class]] && [whole[@"except"] containsObject:at]; }
static NSTimeZone *zoneOf(NSDictionary *r) { return numberOf(r[@"allDay"]) || !textOf(r[@"zone"]) ? nil : [NSTimeZone timeZoneWithName:r[@"zone"]]; }
// A date of a series that began at `from`, once it begins at `to`: as many days later, at the new time of day, as ApxOccurrences counts them.
static NSDate *moved(NSDate *d, NSDate *from, NSTimeZone *was, NSDate *to, NSTimeZone *zone) {
  NSCalendar *old = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian], *new = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  old.timeZone = was ?: NSTimeZone.defaultTimeZone, new.timeZone = zone ?: NSTimeZone.defaultTimeZone;
  const NSCalendarUnit days = NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay;
  NSCalendar *plain = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];  // days without a zone, to count them
  plain.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  NSDate *a = [plain dateFromComponents:[old components:days fromDate:from]], *b = [plain dateFromComponents:[old components:days fromDate:d]];
  NSDateComponents *c = [new components:days | NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:to];
  c.day += lround([b timeIntervalSinceDate:a] / 86400);
  double rest = to.timeIntervalSinceReferenceDate - floor(to.timeIntervalSinceReferenceDate);
  return [[new dateFromComponents:c] dateByAddingTimeInterval:rest] ?: d;
}
// The dates of the series that are left, from `from` (nil: the first) to before `to`.
static void left(NSDictionary *whole, NSDate *from, NSDate *to, BOOL (^each)(NSDate *at, NSUInteger index)) {
  EKRecurrenceRule *rule = [EKRecurrenceRule _apxOf:whole[@"rule"]];
  if (rule && dateOf(whole[@"start"]))
    ApxOccurrences(rule, whole[@"start"], zoneOf(whole), from, to, ^BOOL(NSDate *at, NSUInteger index) { return excepted(whole, at) || each(at, index); });
}
@interface EKEvent () {
 @package
  NSDate *_at;
  NSString *_series;
}
@end
@implementation EKEvent
+ (EKEvent *)eventWithEventStore:(EKEventStore *)store {
  EKEvent *e = [self new];
  e->_store = store;
  return e;
}
- (NSString *)eventIdentifier { return _kept ? _calendarItemIdentifier : nil; }  // UNDOCUMENTED: none before it is saved
- (NSDate *)occurrenceDate { return _at ?: self.startDate; }
- (BOOL)isDetached { return _series != nil; }
- (NSDictionary *)_apxStored {
  NSDictionary *now = [super _apxStored];
  return now && _at && !_series && now[@"rule"] ? occurrence(now, _at) : now;
}
- (BOOL)isEqual:(id)o { return [super isEqual:o] && [o isKindOfClass:[EKEvent class]] && (((EKEvent *)o)->_at == _at || [((EKEvent *)o)->_at isEqual:_at]); }
- (NSUInteger)hash { return super.hash; }
- (EKEventStatus)status { return EKEventStatusNone; }
- (void)setStructuredLocation:(EKStructuredLocation *)place {
  _structuredLocation = [place copy];
  super.location = place.title;
}
- (void)setLocation:(NSString *)location {  // another text is another place
  if (![location isEqual:_structuredLocation.title]) _structuredLocation = nil;
  super.location = location;
}
- (NSComparisonResult)compareStartDateWithEvent:(EKEvent *)other { return [_startDate compare:other.startDate]; }
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [[super _apxRecord] mutableCopy];
  r[@"start"] = _startDate;
  r[@"end"] = _endDate;
  r[@"at"] = _at;
  r[@"series"] = _series;
  r[@"except"] = _kept[@"except"];
  r[@"allDay"] = @(_allDay);
  r[@"availability"] = @(_availability);
  r[@"place"] = _structuredLocation._apxRecord;
  return r;
}
- (void)_apxTake:(NSDictionary *)r {
  [super _apxTake:r];
  _startDate = dateOf(r[@"start"]);
  _endDate = dateOf(r[@"end"]);
  _at = dateOf(r[@"at"]);
  _series = textOf(r[@"series"]);
  _allDay = numberOf(r[@"allDay"]) != 0;
  _availability = (EKEventAvailability)numberOf(r[@"availability"]);
  _structuredLocation = [EKStructuredLocation _apxOf:r[@"place"]];
}
@end
static const struct { NSCalendarUnit unit; __unsafe_unretained NSString *name; } kUnits[] = {
  {NSCalendarUnitEra, @"era"}, {NSCalendarUnitYear, @"year"}, {NSCalendarUnitMonth, @"month"},
  {NSCalendarUnitDay, @"day"}, {NSCalendarUnitHour, @"hour"}, {NSCalendarUnitMinute, @"minute"},
  {NSCalendarUnitSecond, @"second"}};
static NSDictionary *recordOfComponents(NSDateComponents *c) {
  if (!c) return nil;
  NSMutableDictionary *r = [NSMutableDictionary dictionary];
  for (size_t i = 0; i < sizeof kUnits / sizeof *kUnits; i++) {
    NSInteger v = [c valueForComponent:kUnits[i].unit];
    if (v != NSDateComponentUndefined) r[kUnits[i].name] = @(v);
  }
  r[@"calendar"] = c.calendar.calendarIdentifier;
  r[@"zone"] = c.timeZone.name;
  return r;
}
static NSDateComponents *componentsOf(NSDictionary *r) {
  if (![r isKindOfClass:[NSDictionary class]]) return nil;
  NSDateComponents *c = [NSDateComponents new];
  for (size_t i = 0; i < sizeof kUnits / sizeof *kUnits; i++)
    if ([r[kUnits[i].name] isKindOfClass:[NSNumber class]])
      [c setValue:[r[kUnits[i].name] integerValue] forComponent:kUnits[i].unit];
  if (textOf(r[@"calendar"])) c.calendar = [NSCalendar calendarWithIdentifier:r[@"calendar"]];
  if (textOf(r[@"zone"])) c.timeZone = [NSTimeZone timeZoneWithName:r[@"zone"]];
  return c;
}
@implementation EKReminder
+ (EKReminder *)reminderWithEventStore:(EKEventStore *)store {
  EKReminder *r = [self new];
  r->_store = store;
  return r;
}
- (void)setCompletionDate:(NSDate *)date {
  _completionDate = [date copy];
  _completed = date != nil;
}
- (void)setCompleted:(BOOL)completed { self.completionDate = completed ? _completionDate ?: [NSDate date] : nil; }
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [[super _apxRecord] mutableCopy];
  r[@"starts"] = recordOfComponents(_startDateComponents);
  r[@"due"] = recordOfComponents(_dueDateComponents);
  r[@"completed"] = _completionDate;
  r[@"priority"] = @(_priority);
  return r;
}
- (void)_apxTake:(NSDictionary *)r {
  [super _apxTake:r];
  _startDateComponents = componentsOf(r[@"starts"]);
  _dueDateComponents = componentsOf(r[@"due"]);
  self.completionDate = dateOf(r[@"completed"]);
  _priority = (NSUInteger)numberOf(r[@"priority"]);
}
@end

// ---- What is kept ----
// One file: the calendars, the events and the reminders, each by its identifier.
enum { kMostItems = 50000, kMostFound = 200000 };
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSDictionary<NSString *, NSDictionary<NSString *, NSDictionary *> *> *gAll;  // replaced as a whole, never changed
static NSString *const kKinds[] = {@"calendars", @"events", @"reminders"};
static NSString *const kFirst[] = {@"calendar", @"reminders"};  // by EKEntityType, the calendars that are there from the start
static void load(void) {  // with the lock held
  NSDictionary *kept = ApxStoreRead(@"calendar");
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (int i = 0; i < 3; i++) {
    NSDictionary *one = [kept isKindOfClass:[NSDictionary class]] ? kept[kKinds[i]] : nil;
    NSMutableDictionary *good = [NSMutableDictionary dictionary];
    if ([one isKindOfClass:[NSDictionary class]])
      for (NSString *key in one)
        if ([one[key] isKindOfClass:[NSDictionary class]] && [one[key][@"id"] isEqual:key]) good[key] = one[key];
    all[kKinds[i]] = good;
  }
  if (!kept)
    all[@"calendars"] = @{
      kFirst[0] : @{@"id" : kFirst[0], @"title" : @"Calendar", @"types" : @(EKEntityMaskEvent), @"color" : @[ @0, @0.48, @1, @1 ]},
      kFirst[1] : @{@"id" : kFirst[1], @"title" : @"Reminders", @"types" : @(EKEntityMaskReminder), @"color" : @[ @1, @0.58, @0, @1 ]}
    };
  gAll = all;
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
static NSDictionary<NSString *, NSDictionary<NSString *, NSDictionary *> *> *everything(void) {
  os_unfair_lock_lock(&gLock);
  if (!gAll) load();
  NSDictionary *all = gAll;
  os_unfair_lock_unlock(&gLock);
  return all;
}
static NSHashTable<EKEventStore *> *stores(void) {  // under @synchronized of itself
  static NSHashTable *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSHashTable weakObjectsHashTable]; });
  return all;
}

static BOOL refuse(NSError **error, EKErrorCode code, NSString *why) {
  if (error) *error = [NSError errorWithDomain:EKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : why}];
  return NO;
}
@implementation EKEventStore {
  NSMutableArray<NSArray *> *_waiting;  // changes before their commit
}
static NSString *serviceOf(EKEntityType type) { return type == EKEntityTypeReminder ? @"reminders" : @"calendar"; }
+ (EKAuthorizationStatus)authorizationStatusForEntityType:(EKEntityType)type {
  NSInteger all = ApxPermission(serviceOf(type)), add = type == EKEntityTypeEvent ? ApxPermission(@"calendar-add") : 0;
  return all > 0       ? EKAuthorizationStatusFullAccess
         : add > 0     ? EKAuthorizationStatusWriteOnly
         : all || add  ? EKAuthorizationStatusDenied
                       : EKAuthorizationStatusNotDetermined;
}
// The right to add events is a question of its own, and who has it may still be asked for the rest.
static void ask(EKEntityType type, BOOL add, NSString *usageKey,
                EKEventStoreRequestAccessCompletionHandler completion) {
  void (^done)(NSInteger) = ^(NSInteger a) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ if (completion) completion(a > 0, nil); });
  };
  EKAuthorizationStatus now = [EKEventStore authorizationStatusForEntityType:type];
  if (add && now != EKAuthorizationStatusNotDetermined) done(now == EKAuthorizationStatusDenied ? -1 : 1);
  else if (now == EKAuthorizationStatusDenied) done(-1);
  else
    ApxPermissionAskSimple(add ? @"calendar-add" : serviceOf(type), usageKey,
                           add                            ? @"Add to Your Calendar"
                           : type == EKEntityTypeReminder ? @"Access Your Reminders"
                                                          : @"Access Your Calendar", done);
}
- (void)requestAccessToEntityType:(EKEntityType)type completion:(EKEventStoreRequestAccessCompletionHandler)completion {
  NSString *usageKey = type == EKEntityTypeReminder ? @"NSRemindersUsageDescription" : @"NSCalendarsUsageDescription";
  ask(type, NO, usageKey, completion);
}
- (void)requestFullAccessToEventsWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion {
  ask(EKEntityTypeEvent, NO, @"NSCalendarsFullAccessUsageDescription", completion);
}
- (void)requestWriteOnlyAccessToEventsWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion {
  ask(EKEntityTypeEvent, YES, @"NSCalendarsWriteOnlyAccessUsageDescription", completion);
}
- (void)requestFullAccessToRemindersWithCompletion:(EKEventStoreRequestAccessCompletionHandler)completion {
  ask(EKEntityTypeReminder, NO, @"NSRemindersFullAccessUsageDescription", completion);
}

// ---- Reading ----
// Who may only add events sees the calendar that new ones go to, and no event.
static EKAuthorizationStatus may(EKEntityType type) { return [EKEventStore authorizationStatusForEntityType:type]; }
- (instancetype)init {
  if ((self = [super init])) {
    _eventStoreIdentifier = @"local";
    _waiting = [NSMutableArray array];
    @synchronized(stores()) { [stores() addObject:self]; }
  }
  return self;
}
- (NSDictionary *)_apxRecordOf:(NSString *)identifier {
  NSDictionary *all = everything();
  for (int i = 0; i < 3; i++)
    if (all[kKinds[i]][identifier]) return all[kKinds[i]][identifier];
  return nil;
}
- (id)_apxObject:(Class)type of:(NSDictionary *)record {
  EKObject *o = [type new];
  o->_store = self;
  [o _apxTake:record];
  if (type == [EKCalendar class]) ((EKCalendar *)o).source = [self _apxSource];
  o->_kept = record;
  return o;
}
- (EKSource *)_apxSource {
  EKSource *s = [EKSource new];
  s->_store = self;
  return s;
}
- (NSArray *)sources {
  return may(EKEntityTypeEvent) >= EKAuthorizationStatusFullAccess || may(EKEntityTypeReminder) >= EKAuthorizationStatusFullAccess
             ? @[ [self _apxSource] ] : @[];
}
- (EKSource *)sourceWithIdentifier:(NSString *)identifier { return [identifier isEqual:@"local"] ? self.sources.firstObject : nil; }
- (NSArray *)delegateSources { return @[]; }
- (void)refreshSourcesIfNecessary {}
- (NSArray *)calendarsForEntityType:(EKEntityType)type {
  if (may(type) == EKAuthorizationStatusWriteOnly) return self.defaultCalendarForNewEvents ? @[ self.defaultCalendarForNewEvents ] : @[];
  if (may(type) != EKAuthorizationStatusFullAccess) return @[];
  NSMutableArray *found = [NSMutableArray array];
  NSDictionary *all = everything()[@"calendars"];
  for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if ((NSUInteger)numberOf(all[key][@"types"]) & (1u << type)) [found addObject:[self _apxObject:[EKCalendar class] of:all[key]]];
  return [found sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(EKCalendar *a, EKCalendar *b) {
    return [a.title ?: @"" localizedCaseInsensitiveCompare:b.title ?: @""];
  }];
}
// The first calendar of the kind, or if that one was removed any other.
- (EKCalendar *)_apxDefault:(EKEntityType)type {
  if (may(type) < EKAuthorizationStatusFullAccess) return nil;
  NSDictionary *all = everything()[@"calendars"], *first = all[kFirst[type]];
  if (first) return [self _apxObject:[EKCalendar class] of:first];
  for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if ((NSUInteger)numberOf(all[key][@"types"]) & (1u << type)) return [self _apxObject:[EKCalendar class] of:all[key]];
  return nil;
}
- (EKCalendar *)defaultCalendarForNewEvents { return [self _apxDefault:EKEntityTypeEvent]; }
- (EKCalendar *)defaultCalendarForNewReminders { return [self _apxDefault:EKEntityTypeReminder]; }
- (EKCalendar *)calendarWithIdentifier:(NSString *)identifier {
  NSDictionary *r = identifier ? everything()[@"calendars"][identifier] : nil;
  EKEntityType type = (NSUInteger)numberOf(r[@"types"]) & EKEntityMaskReminder ? EKEntityTypeReminder : EKEntityTypeEvent;
  return r && may(type) >= EKAuthorizationStatusFullAccess ? [self _apxObject:[EKCalendar class] of:r] : nil;
}
- (EKEvent *)eventWithIdentifier:(NSString *)identifier {
  NSDictionary *r = identifier && may(EKEntityTypeEvent) == EKAuthorizationStatusFullAccess ? everything()[@"events"][identifier] : nil;
  __block NSDate *first = nil;  // of those that repeat, the first that is left
  if (r[@"rule"]) left(r, nil, NSDate.distantFuture, ^BOOL(NSDate *at, NSUInteger index) { first = at; return NO; });
  return r ? [self _apxObject:[EKEvent class] of:first ? occurrence(r, first) : r] : nil;
}
- (EKCalendarItem *)calendarItemWithIdentifier:(NSString *)identifier {
  EKEvent *event = [self eventWithIdentifier:identifier];
  if (event || !identifier || may(EKEntityTypeReminder) != EKAuthorizationStatusFullAccess) return event;
  NSDictionary *r = everything()[@"reminders"][identifier];
  return r ? [self _apxObject:[EKReminder class] of:r] : nil;
}
- (NSArray *)calendarItemsWithExternalIdentifier:(NSString *)identifier {
  EKCalendarItem *one = [self calendarItemWithIdentifier:identifier];
  return one ? @[ one ] : @[];
}
static NSPredicate *of(Class type, NSArray<EKCalendar *> *calendars, BOOL (^test)(id item)) {
  NSSet *wanted = calendars ? [NSSet setWithArray:[calendars valueForKey:@"calendarIdentifier"]] : nil;
  return [NSPredicate predicateWithBlock:^BOOL(id item, NSDictionary *bindings) {
    return [item isKindOfClass:type] && (!wanted || [wanted containsObject:((EKCalendarItem *)item).calendar.calendarIdentifier ?: @""]) &&
           test(item);
  }];
}
static const char kWindow[] = "window";
- (NSPredicate *)predicateForEventsWithStartDate:(NSDate *)start endDate:(NSDate *)end calendars:(NSArray *)calendars {
  // As documented no more than the first four years are looked at.
  NSDate *last = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] dateByAddingUnit:NSCalendarUnitYear value:4
                                                                                             toDate:start options:0];
  if (last && [end compare:last] == NSOrderedDescending) end = last;
  NSPredicate *p = of([EKEvent class], calendars, ^BOOL(EKEvent *e) {
    if ([e.startDate compare:end] != NSOrderedAscending) return NO;
    NSComparisonResult after = [e.endDate compare:start];  // one without length counts if it is at the start
    return after == NSOrderedDescending || (after == NSOrderedSame && [e.startDate isEqual:e.endDate]);
  });
  if (start && end) objc_setAssociatedObject(p, kWindow, @[ start, end ], OBJC_ASSOCIATION_RETAIN);  // what repeats is looked for between them
  return p;
}
- (NSPredicate *)predicateForRemindersInCalendars:(NSArray *)calendars {
  return of([EKReminder class], calendars, ^BOOL(id r) { return YES; });
}
static BOOL between(NSDate *d, NSDate *start, NSDate *end) {
  if (!start && !end) return YES;
  return d && (!start || [d compare:start] != NSOrderedAscending) && (!end || [d compare:end] != NSOrderedDescending);
}
- (NSPredicate *)predicateForCompletedRemindersWithCompletionDateStarting:(NSDate *)start ending:(NSDate *)end calendars:(NSArray *)calendars {
  return of([EKReminder class], calendars, ^BOOL(EKReminder *r) { return r.completed && between(r.completionDate, start, end); });
}
- (NSPredicate *)predicateForIncompleteRemindersWithDueDateStarting:(NSDate *)start ending:(NSDate *)end calendars:(NSArray *)calendars {
  return of([EKReminder class], calendars, ^BOOL(EKReminder *r) {
    NSDateComponents *due = r.dueDateComponents;
    return !r.completed && between(due ? [due.calendar ?: NSCalendar.currentCalendar dateFromComponents:due] : nil, start, end);
  });
}
- (NSArray *)_apxItems:(Class)type kind:(NSString *)kind matching:(NSPredicate *)predicate {
  if (may(type == [EKEvent class] ? EKEntityTypeEvent : EKEntityTypeReminder) != EKAuthorizationStatusFullAccess) return @[];
  NSMutableArray *found = [NSMutableArray array];
  NSDictionary *all = everything()[kind];
  NSArray<NSDate *> *window = predicate ? objc_getAssociatedObject(predicate, kWindow) : nil;
  for (NSString *key in all) {
    NSDictionary *r = all[key];
    if (type == [EKEvent class] && r[@"rule"] && window) {
      NSDate *from = [window[0] dateByAddingTimeInterval:-fmax(0, [dateOf(r[@"end"]) timeIntervalSinceDate:dateOf(r[@"start"]) ?: NSDate.distantFuture])];
      left(r, from, window[1], ^BOOL(NSDate *at, NSUInteger index) {
        EKEvent *e = [self _apxObject:type of:occurrence(r, at)];
        if ([predicate evaluateWithObject:e]) [found addObject:e];
        return found.count < kMostFound;
      });
      if (found.count >= kMostFound) apx_gap("EventKit: more than 200000 events in one search");
      continue;
    }
    id item = [self _apxObject:type of:r];
    if (!predicate || [predicate evaluateWithObject:item]) [found addObject:item];
  }
  return [found sortedArrayUsingComparator:^NSComparisonResult(EKCalendarItem *a, EKCalendarItem *b) {
    NSDate *x = type == [EKEvent class] ? ((EKEvent *)a).startDate : a->_creationDate,
           *y = type == [EKEvent class] ? ((EKEvent *)b).startDate : b->_creationDate;
    NSComparisonResult r = x && y ? [x compare:y] : NSOrderedSame;
    return r ?: [a->_calendarItemIdentifier compare:b->_calendarItemIdentifier];
  }];
}
- (NSArray *)eventsMatchingPredicate:(NSPredicate *)predicate {
  return [self _apxItems:[EKEvent class] kind:@"events" matching:predicate];
}
- (void)enumerateEventsMatchingPredicate:(NSPredicate *)predicate usingBlock:(void (^)(EKEvent *, BOOL *))block {
  BOOL stop = NO;
  for (EKEvent *e in [self eventsMatchingPredicate:predicate]) {
    block(e, &stop);
    if (stop) return;
  }
}
- (id)fetchRemindersMatchingPredicate:(NSPredicate *)predicate completion:(void (^)(NSArray<EKReminder *> *))completion {
  NSProgress *request = [NSProgress progressWithTotalUnitCount:1];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSArray *found = [self _apxItems:[EKReminder class] kind:@"reminders" matching:predicate];
    if (!request.cancelled) completion(found);
  });
  return request;
}
- (void)cancelFetchRequest:(id)request { if ([request isKindOfClass:[NSProgress class]]) [request cancel]; }

// ---- Changes ----
static BOOL fine(EKObject *o, EKEventStore *store, NSError **error) {
  if (o && o->_store && o->_store != store)
    [NSException raise:NSInvalidArgumentException format:@"%@ belongs to another event store", o.class];
  if (o) return YES;
  return refuse(error, EKErrorInternalFailure, @"There is nothing to save or remove.");
}
// A change waits for `commit:`, which writes all that wait at once. `record` nil: goes away.
- (BOOL)_apxChange:(NSString *)kind of:(EKObject *)object id:(NSString *)identifier to:(NSDictionary *)record commit:(BOOL)commit error:(NSError **)error {
  NSArray *change = record ? @[ kind, identifier, record ] : @[ kind, identifier ];
  NSDictionary *kept = object->_kept;
  @synchronized(_waiting) { [_waiting addObject:change]; }
  object->_kept = record;
  if (!commit || [self commit:error]) return YES;
  @synchronized(_waiting) { [_waiting removeObjectIdenticalTo:change]; }
  object->_kept = kept;
  return NO;
}
// UNDOCUMENTED: changes that could not be saved wait on, for another `commit:` or a `reset`.
- (BOOL)commit:(NSError **)error {
  NSArray<NSArray *> *changes;
  @synchronized(_waiting) {
    changes = [_waiting copy];
    [_waiting removeAllObjects];
  }
  if (!changes.count) return YES;
  everything();
  os_unfair_lock_lock(&gLock);
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (int i = 0; i < 3; i++) all[kKinds[i]] = [gAll[kKinds[i]] mutableCopy];
  for (NSArray *c in changes) {
    all[c[0]][c[1]] = c.count > 2 ? c[2] : nil;
    if (c.count > 2 || ![c[0] isEqual:@"calendars"]) continue;
    for (NSString *kind in @[ @"events", @"reminders" ])  // what is in a calendar goes with it
      for (NSString *key in [all[kind] allKeys])
        if ([all[kind][key][@"calendar"] isEqual:c[1]]) all[kind][key] = nil;
  }
  BOOL full = [all[@"events"] count] + [all[@"reminders"] count] + [all[@"calendars"] count] > kMostItems;
  BOOL saved = !full && ApxStoreWrite(@"calendar", all);
  if (saved) gAll = all;
  os_unfair_lock_unlock(&gLock);
  if (!saved) {
    @synchronized(_waiting) { [_waiting insertObjects:changes atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, changes.count)]]; }
    return refuse(error, EKErrorInternalFailure, full ? @"There are too many events and reminders." : @"The calendar could not be saved.");
  }
  ApxOnMain(^{
    NSArray *told;
    @synchronized(stores()) { told = stores().allObjects; }
    for (EKEventStore *store in told)
      [NSNotificationCenter.defaultCenter postNotificationName:EKEventStoreChangedNotification object:store];
  });
  return YES;
}
- (void)reset { @synchronized(_waiting) { [_waiting removeAllObjects]; } }
- (BOOL)saveCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error {
  if (!fine(calendar, self, error)) return NO;
  if (!calendar.source) return refuse(error, EKErrorCalendarHasNoSource, @"Calendar has no source");
  if (may(calendar.allowedEntityTypes & EKEntityMaskReminder ? EKEntityTypeReminder : EKEntityTypeEvent) != EKAuthorizationStatusFullAccess)
    return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  return [self _apxChange:@"calendars" of:calendar id:calendar.calendarIdentifier to:[calendar _apxRecord] commit:commit error:error];
}
- (BOOL)removeCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error {
  if (!fine(calendar, self, error)) return NO;
  if (may(calendar.allowedEntityTypes & EKEntityMaskReminder ? EKEntityTypeReminder : EKEntityTypeEvent) != EKAuthorizationStatusFullAccess)
    return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  return [self _apxChange:@"calendars" of:calendar id:calendar.calendarIdentifier to:nil commit:commit error:error];
}
- (BOOL)_apxSave:(EKCalendarItem *)item kind:(NSString *)kind commit:(BOOL)commit error:(NSError **)error {
  NSDate *now = [NSDate date];
  item->_creationDate = item->_creationDate ?: now;
  item->_lastModifiedDate = now;
  item->_store = self;
  return [self _apxChange:kind of:item id:item.calendarItemIdentifier to:[item _apxRecord] commit:commit error:error];
}
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error {
  return [self saveEvent:event span:span commit:YES error:error];
}
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error {
  if (!fine(event, self, error)) return NO;
  if (!event.calendar) return refuse(error, EKErrorNoCalendar, @"No calendar has been set.");
  if (!event.startDate) return refuse(error, EKErrorNoStartDate, @"No start date has been set.");
  if (!event.endDate) return refuse(error, EKErrorNoEndDate, @"No end date has been set.");
  if ([event.endDate compare:event.startDate] == NSOrderedAscending)
    return refuse(error, EKErrorDatesInverted, @"The start date must be before the end date.");
  if (!(event.calendar.allowedEntityTypes & EKEntityMaskEvent))
    return refuse(error, EKErrorCalendarDoesNotAllowEvents, @"That calendar does not support events.");
  if (may(EKEntityTypeEvent) < EKAuthorizationStatusFullAccess) return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  if (event.recurrenceRules.count) {
    __block NSDate *second = nil;
    NSDictionary *r = [event _apxRecord];
    left(r, [event.startDate dateByAddingTimeInterval:1e-3], event.endDate, ^BOOL(NSDate *at, NSUInteger index) { second = at; return NO; });
    if (second) return refuse(error, EKErrorDurationGreaterThanRecurrence, @"The event takes longer than the time to the next one.");
  }
  NSDictionary *whole = event->_at && !event->_series ? [self _apxLatest:event->_calendarItemIdentifier] : nil;
  if (whole[@"rule"]) {
    // UNDOCUMENTED: another rule is for all that follow, whatever the span.
    BOOL first = [event->_at isEqual:whole[@"start"]], alone = span == EKSpanThisEvent && [event.recurrenceRules.firstObject._apxRecord isEqual:whole[@"rule"]];
    if (alone && !event.hasChanges) return YES;
    if (alone) {  // it leaves the series
      [self _apxTake:event->_at from:whole];
      event->_series = event->_calendarItemIdentifier;
      event->_calendarItemIdentifier = [NSUUID UUID].UUIDString;
      event.recurrenceRules = nil;
      event->_kept = nil;
    } else if (!first) {  // a series of its own begins here
      NSUInteger before = [self _apxEnd:whole at:event->_at with:event];
      EKRecurrenceEnd *end = event.recurrenceRules.firstObject.recurrenceEnd;
      if (end.occurrenceCount && [end isEqual:[EKRecurrenceRule _apxOf:whole[@"rule"]].recurrenceEnd])
        event.recurrenceRules = @[ [event.recurrenceRules.firstObject _apxEndingWith:[EKRecurrenceEnd recurrenceEndWithOccurrenceCount:MAX(end.occurrenceCount - before, 1u)]] ];
    } else {
      NSMutableDictionary *kept = [whole mutableCopy];
      NSMutableArray *out = [NSMutableArray array];
      for (NSDate *d in whole[@"except"]) [out addObject:moved(d, whole[@"start"], zoneOf(whole), event.startDate, zoneOf([event _apxRecord]))];
      kept[@"except"] = out.count ? out : nil;
      event->_kept = kept;
      NSDictionary *all = everything()[@"events"];
      for (NSString *key in all) {  // those that left it stand for the dates as they are now
        NSMutableDictionary *one = [all[key][@"series"] isEqual:whole[@"id"]] ? [[self _apxLatest:key] mutableCopy] : nil;
        if (!dateOf(one[@"at"])) continue;
        one[@"at"] = moved(one[@"at"], whole[@"start"], zoneOf(whole), event.startDate, zoneOf([event _apxRecord]));
        [self _apxPut:one as:key];
      }
    }
  }
  if (!event->_series) event->_at = event.recurrenceRules.count ? event.startDate : nil;
  return [self _apxSave:event kind:@"events" commit:commit error:error];
}
// A record as it will be after the changes that wait.
- (NSDictionary *)_apxLatest:(NSString *)identifier {
  @synchronized(_waiting) {
    for (NSArray *c in _waiting.reverseObjectEnumerator) if ([c[1] isEqual:identifier]) return c.count > 2 ? c[2] : nil;
  }
  return everything()[@"events"][identifier];
}
- (void)_apxPut:(NSDictionary *)record as:(NSString *)identifier {
  @synchronized(_waiting) { [_waiting addObject:record ? @[ @"events", identifier, record ] : @[ @"events", identifier ]]; }
}
// One date out of a series, which goes when none is left. The caller commits.
- (void)_apxTake:(NSDate *)at from:(NSDictionary *)whole {
  NSMutableDictionary *r = [whole mutableCopy];
  r[@"except"] = [[whole[@"except"] isKindOfClass:[NSArray class]] ? whole[@"except"] : @[] arrayByAddingObject:at];
  __block BOOL any = NO;
  left(r, nil, NSDate.distantFuture, ^BOOL(NSDate *d, NSUInteger index) { any = YES; return NO; });
  [self _apxPut:any ? r : nil as:whole[@"id"]];
}
// Ends the series before `at`, and gives the number of its dates before that. Those that left it alone, later than that, go; with a heir they are the heir's, and
// so are the dates that were taken out.
- (NSUInteger)_apxEnd:(NSDictionary *)whole at:(NSDate *)at with:(EKEvent *)heir {
  __block NSUInteger before = 0;
  EKRecurrenceRule *rule = [EKRecurrenceRule _apxOf:whole[@"rule"]];
  ApxOccurrences(rule, whole[@"start"], zoneOf(whole), nil, at, ^BOOL(NSDate *d, NSUInteger index) { before = index + 1; return YES; });
  NSMutableDictionary *r = [whole mutableCopy];
  r[@"rule"] = [rule _apxEndingWith:[EKRecurrenceEnd recurrenceEndWithEndDate:[at dateByAddingTimeInterval:-1]]]._apxRecord;
  __block BOOL any = NO;
  left(r, nil, at, ^BOOL(NSDate *d, NSUInteger index) { any = YES; return NO; });
  [self _apxPut:any ? r : nil as:whole[@"id"]];
  NSString *series = whole[@"id"];
  if (heir) {
    heir->_calendarItemIdentifier = [NSUUID UUID].UUIDString;
    NSMutableArray *later = [NSMutableArray array];
    for (NSDate *d in whole[@"except"]) if ([d compare:at] == NSOrderedDescending) [later addObject:moved(d, at, zoneOf(whole), heir.startDate, zoneOf([heir _apxRecord]))];
    heir->_kept = later.count ? @{@"except" : later} : nil;
  }
  NSDictionary *all = everything()[@"events"];
  for (NSString *key in all) {
    NSDictionary *one = [all[key][@"series"] isEqual:series] ? [self _apxLatest:key] : nil;
    if (!one || [dateOf(one[@"at"]) ?: at compare:at] == NSOrderedAscending) continue;
    NSMutableDictionary *other = nil;
    if (heir) {
      other = [one mutableCopy];
      other[@"series"] = heir->_calendarItemIdentifier;
      if (dateOf(one[@"at"])) other[@"at"] = moved(one[@"at"], at, zoneOf(whole), heir.startDate, zoneOf([heir _apxRecord]));
    }
    [self _apxPut:other as:key];
  }
  return before;
}
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error {
  return [self removeEvent:event span:span commit:YES error:error];
}
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error {
  if (!fine(event, self, error)) return NO;
  if (event.isNew) return refuse(error, EKErrorEventNotMutable, @"That event does not belong to that event store.");
  if (may(EKEntityTypeEvent) != EKAuthorizationStatusFullAccess) return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  NSDictionary *whole = event->_at ? [self _apxLatest:event->_series ?: event->_calendarItemIdentifier] : nil;
  if (whole[@"rule"] && (span == EKSpanFutureEvents || !event->_series)) {
    if (span == EKSpanFutureEvents) [self _apxEnd:whole at:event->_at with:nil];
    else [self _apxTake:event->_at from:whole];
    if (!event->_series) {
      event->_kept = nil;
      return !commit || [self commit:error];
    }
  }
  return [self _apxChange:@"events" of:event id:event.calendarItemIdentifier to:nil commit:commit error:error];
}
- (BOOL)saveReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error {
  if (!fine(reminder, self, error)) return NO;
  if (!reminder.calendar) return refuse(error, EKErrorNoCalendar, @"No calendar has been set.");
  if (!(reminder.calendar.allowedEntityTypes & EKEntityMaskReminder))
    return refuse(error, EKErrorCalendarDoesNotAllowReminders, @"That calendar does not support reminders.");
  if (reminder.priority > 9) return refuse(error, EKErrorPriorityIsInvalid, @"The priority is not in range.");
  if (may(EKEntityTypeReminder) != EKAuthorizationStatusFullAccess) return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  if (reminder.recurrenceRules.count && !reminder.dueDateComponents)
    return refuse(error, EKErrorRecurringReminderRequiresDueDate, @"A repeating reminder must have a due date.");
  // Of those that repeat only the first that is not done is there: once it is done the next comes. UNDOCUMENTED: the next one has a new identifier.
  EKRecurrenceRule *rule = reminder.recurrenceRules.firstObject;
  if (rule && reminder.completed && !reminder->_kept[@"completed"]) {
    NSDateComponents *due = reminder.dueDateComponents, *starts = reminder.startDateComponents;
    NSCalendar *cal = due.calendar ?: [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    if (due.timeZone) cal.timeZone = due.timeZone;
    NSDate *now = [cal dateFromComponents:due];
    __block NSDate *next = nil;
    if (now) ApxOccurrences(rule, now, cal.timeZone, [now dateByAddingTimeInterval:1e-3], NSDate.distantFuture, ^BOOL(NSDate *d, NSUInteger index) { next = d; return NO; });
    if (next) {
      EKReminder *other = [EKReminder reminderWithEventStore:self];
      NSMutableDictionary *r = [[reminder _apxRecord] mutableCopy];
      r[@"id"] = other->_calendarItemIdentifier, r[@"completed"] = nil;
      [other _apxTake:r];
      other.calendar = reminder.calendar;
      NSDateComponents * (^moved)(NSDateComponents *) = ^NSDateComponents *(NSDateComponents *c) {
        NSDate *d = c ? [cal dateFromComponents:c] : nil;
        if (!d) return nil;
        NSCalendarUnit units = 0;
        for (size_t i = 0; i < sizeof kUnits / sizeof *kUnits; i++) if ([c valueForComponent:kUnits[i].unit] != NSDateComponentUndefined) units |= kUnits[i].unit;
        NSInteger days = [cal components:NSCalendarUnitDay fromDate:now toDate:next options:0].day;
        NSDateComponents *n = [cal components:units fromDate:[cal dateByAddingUnit:NSCalendarUnitDay value:days toDate:d options:0]];
        n.calendar = c.calendar, n.timeZone = c.timeZone;
        return n;
      };
      other.dueDateComponents = moved(due), other.startDateComponents = moved(starts);
      if (rule.recurrenceEnd.occurrenceCount) other.recurrenceRules = @[ [rule _apxEndingWith:[EKRecurrenceEnd recurrenceEndWithOccurrenceCount:rule.recurrenceEnd.occurrenceCount - 1]] ];
      reminder.recurrenceRules = nil;
      [self _apxSave:other kind:@"reminders" commit:NO error:NULL];
    } else reminder.recurrenceRules = nil;
  }
  return [self _apxSave:reminder kind:@"reminders" commit:commit error:error];
}
- (BOOL)removeReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error {
  if (!fine(reminder, self, error)) return NO;
  if (reminder.isNew) return refuse(error, EKErrorInternalFailure, @"That reminder does not belong to that event store.");
  if (may(EKEntityTypeReminder) != EKAuthorizationStatusFullAccess) return refuse(error, EKErrorEventStoreNotAuthorized, @"Access denied.");
  return [self _apxChange:@"reminders" of:reminder id:reminder.calendarItemIdentifier to:nil commit:commit error:error];
}
@end
