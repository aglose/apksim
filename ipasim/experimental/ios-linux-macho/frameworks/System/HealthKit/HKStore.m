// The store: a log of what was saved and deleted, in the app's container, read when an app first asks for something.
#import "HK_Private.h"
#include <unistd.h>

enum { kDeletedKept = 1000 };  // of the deleted objects, the last ones
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableArray<HKSample *> *> *gSamples;  // by type, oldest saving first; nil: not read
static NSMutableDictionary<NSUUID *, HKSample *> *gByID;
static NSMutableDictionary<NSString *, HKSample *> *gBySync;  // by type, source and sync identifier
static NSMutableArray<NSArray *> *gDeleted;  // [HKDeletedObject, anchor, type]
static NSMutableArray<ApxHKEffort *> *gEfforts;
static NSUInteger gAnchor;
static int gFile = -1;
static NSMapTable *gObservers;

// ---- The file: records of a length (4 bytes, big endian) and a binary property list ----
static NSString *path(void) { return [NSHomeDirectory() stringByAppendingString:@"/Library/.apksim/health.log"]; }
static NSData *recordOf(NSDictionary *record) {
  NSError *error;
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
  if (!d) {
    apx_log([NSString stringWithFormat:@"HealthKit: cannot write %@: %@", record, error].UTF8String);
    return nil;
  }
  uint32_t n = CFSwapInt32HostToBig((uint32_t)d.length);
  NSMutableData *all = [NSMutableData dataWithBytes:&n length:4];
  [all appendData:d];
  return all;
}
static BOOL append(NSData *data) {
  if (gFile < 0) {
    [[NSFileManager defaultManager] createDirectoryAtPath:path().stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    gFile = open(path().fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
  }
  return gFile >= 0 && write(gFile, data.bytes, data.length) == (ssize_t)data.length;
}

static NSString *syncKey(HKSample *s) {
  NSString *id = s.metadata[HKMetadataKeySyncIdentifier];
  return id ? [NSString stringWithFormat:@"%@ %@ %@", s.sampleType.identifier, s.source.bundleIdentifier, id] : nil;
}
// A correlation holds the store's own objects, and each of those knows the first one that it is in.
static void hold(HKCorrelation *c, NSSet<HKSample *> *parts) {
  for (HKSample *part in c.objects)
    if (part->_apxCorrelation == c) part->_apxCorrelation = nil;
  [c _apxSetObjects:parts];
  for (HKSample *part in parts)
    if (!part->_apxCorrelation) part->_apxCorrelation = c;
}
static void insert(HKSample *s, NSUInteger anchor) {
  if (gByID[s.UUID]) return;  // a part of a correlation that was saved by itself before
  s->_apxAnchor = anchor;
  gByID[s.UUID] = s;
  NSString *key = syncKey(s), *type = s.sampleType.identifier;
  if (key) gBySync[key] = s;
  if (!gSamples[type]) gSamples[type] = [NSMutableArray array];
  [gSamples[type] addObject:s];
  if (![s isKindOfClass:[HKCorrelation class]]) return;
  NSMutableSet *parts = [NSMutableSet set];
  for (HKSample *part in ((HKCorrelation *)s).objects) {
    insert(part, anchor);
    [parts addObject:gByID[part.UUID]];
  }
  hold((HKCorrelation *)s, parts);
}
// Other parts for a correlation. The app may have the one that is there, which does not change: another takes its place.
static void change(HKCorrelation *c, HKSample *without, HKSample *with) {
  NSMutableSet *parts = [c.objects mutableCopy];
  if (without) [parts removeObject:without];
  if (with) [parts addObject:with];
  HKCorrelation *new = [HKCorrelation _apxFromPlist:[c _apxPlist]];
  new->_apxAnchor = c->_apxAnchor;
  [new _apxSetObjects:nil];
  for (HKSample *part in c.objects)
    if (part->_apxCorrelation == c) part->_apxCorrelation = nil;
  hold(new, parts);
  NSString *key = syncKey(c);
  if (key && gBySync[key] == c) gBySync[key] = new;
  gByID[c.UUID] = new;
  NSMutableArray *all = gSamples[c.sampleType.identifier];
  NSUInteger at = [all indexOfObjectIdenticalTo:c];
  if (at != NSNotFound) all[at] = new;
}
static HKCorrelation *correlationOf(HKSample *s) {
  HKCorrelation *c = s->_apxCorrelation;
  return c && gByID[c.UUID] == c ? c : nil;
}
static void removeSample(HKSample *s, NSUInteger anchor) {  // one that is there
  if (correlationOf(s))
    for (NSString *type in @[ HKCorrelationTypeIdentifierBloodPressure, HKCorrelationTypeIdentifierFood ])
      for (HKCorrelation *c in [gSamples[type] copy])
        if ([c.objects containsObject:s]) change(c, s, nil);
  if ([s isKindOfClass:[HKCorrelation class]])
    for (HKSample *part in ((HKCorrelation *)s).objects)
      if (part->_apxCorrelation == s) part->_apxCorrelation = nil;
  NSString *key = syncKey(s);
  if (key && gBySync[key] == s) [gBySync removeObjectForKey:key];
  [gByID removeObjectForKey:s.UUID];
  [gSamples[s.sampleType.identifier] removeObjectIdenticalTo:s];
  [gDeleted addObject:@[ [[HKDeletedObject alloc] _initApx:s], @(anchor), s.sampleType.identifier ]];
  if (gDeleted.count > 2 * kDeletedKept) [gDeleted removeObjectsInRange:NSMakeRange(0, gDeleted.count - kDeletedKept)];
}
static NSData *deletionOf(NSArray *one) {
  return recordOf(@{@"deleted" : [one[0] _apxPlist], @"anchor" : one[1], @"type" : one[2]});
}
@implementation ApxHKEffort
@end
static void relate(NSString *workout, NSString *activity, NSString *sample, BOOL on, NSUInteger anchor) {
  ApxHKEffort *new = [ApxHKEffort new];  // whoever has a list of them keeps what was so
  new.workout = workout, new.activity = activity, new.sample = sample, new.on = on, new.anchor = anchor;
  for (NSUInteger i = 0; i < gEfforts.count; i++) {
    ApxHKEffort *e = gEfforts[i];
    if (![e.workout isEqual:workout] || ![e.sample isEqual:sample] || (e.activity != activity && ![e.activity isEqual:activity])) continue;
    gEfforts[i] = new;
    return;
  }
  [gEfforts addObject:new];
}
static NSData *effortOf(ApxHKEffort *e) {
  return recordOf(@{@"effort" : @[ e.workout, e.activity ?: @"", e.sample, @(e.on) ], @"anchor" : @(e.anchor)});
}
static void take(NSDictionary *r, NSUInteger anchor) {  // one record; it raises for one that is damaged
  if (r[@"saved"]) {
    HKSample *s = [HKSample _apxFromPlist:r[@"saved"]];
    if (!s) ApxHKRaise(@"a sample of an unknown type, %@", r[@"saved"][@"type"]);
    insert(s, anchor);
  } else if (r[@"deleted"]) {
    HKDeletedObject *d = [HKDeletedObject _apxFromPlist:r[@"deleted"]];
    if (!d || !r[@"type"]) ApxHKRaise(@"a deletion of nothing");
    HKSample *s = gByID[d.UUID];
    if (s) removeSample(s, anchor);
    else [gDeleted addObject:@[ d, @(anchor), r[@"type"] ]];
  } else if (r[@"workout"]) {
    HKSample *w = gByID[[[NSUUID alloc] initWithUUIDString:r[@"workout"]]];
    if ([w isKindOfClass:[HKWorkout class]]) [(HKWorkout *)w _apxAddSampleIDs:r[@"samples"]];
  } else if (r[@"effort"]) {
    NSArray *e = r[@"effort"];
    if (![e isKindOfClass:[NSArray class]] || e.count != 4 || ![e[0] isKindOfClass:[NSString class]] || ![e[1] isKindOfClass:[NSString class]] ||
        ![e[2] isKindOfClass:[NSString class]] || ![e[3] isKindOfClass:[NSNumber class]]) ApxHKRaise(@"no effort of a workout");
    relate(e[0], [e[1] length] ? e[1] : nil, e[2], [e[3] boolValue], anchor);
  } else if (r[@"correlation"]) {  // one of its parts has another in its place
    HKSample *c = gByID[[[NSUUID alloc] initWithUUIDString:r[@"correlation"]]], *s = gByID[[[NSUUID alloc] initWithUUIDString:r[@"sample"]]];
    if (s && [c isKindOfClass:[HKCorrelation class]]) change((HKCorrelation *)c, nil, s);
  }
}
static void load(void) {  // with the lock held
  if (gFile >= 0) close(gFile);
  gFile = -1;
  gSamples = [NSMutableDictionary dictionary];
  gByID = [NSMutableDictionary dictionary];
  gBySync = [NSMutableDictionary dictionary];
  gDeleted = [NSMutableArray array];
  gEfforts = [NSMutableArray array];
  gAnchor = 0;
  NSData *file = [NSData dataWithContentsOfFile:path()];
  NSMutableArray<NSData *> *unread = [NSMutableArray array];  // of a newer runner, perhaps: they stay in the file
  const uint8_t *b = file.bytes;
  NSUInteger at = 0, records = 0;
  while (at + 4 <= file.length) {
    uint32_t n = CFSwapInt32BigToHost(*(const uint32_t *)memcpy(&(uint32_t){0}, b + at, 4));
    if (n > file.length - at - 4) break;  // the process ended while it wrote this one
    @autoreleasepool {
      NSData *one = [NSData dataWithBytesNoCopy:(void *)(b + at + 4) length:n freeWhenDone:NO];
      NSDictionary *r = [NSPropertyListSerialization propertyListWithData:one options:0 format:NULL error:NULL];
      @try {
        if (![r isKindOfClass:[NSDictionary class]] || ![r[@"anchor"] ?: @0 isKindOfClass:[NSNumber class]]) ApxHKRaise(@"no record");
        NSUInteger anchor = [r[@"anchor"] unsignedIntegerValue];
        gAnchor = MAX(gAnchor, anchor);
        take(r, anchor);
      } @catch (NSException *e) {
        apx_log([NSString stringWithFormat:@"HealthKit: record %lu of the store cannot be read and is left out: %@", records, e.reason].UTF8String);
        [unread addObject:[NSData dataWithBytes:b + at length:4 + n]];
      }
    }
    at += 4 + n;
    records++;
  }
  if (at < file.length) apx_log([NSString stringWithFormat:@"HealthKit: the last %lu bytes of the store are no whole record and are left out", file.length - at].UTF8String);
  if (at == file.length && records < 2 * (gByID.count + gDeleted.count + gEfforts.count + unread.count) + 100) return;
  // Half of it is about what is no longer there (or its end is not whole): write it anew.
  NSMutableData *fresh = [recordOf(@{@"anchor" : @(gAnchor)}) mutableCopy];  // the last change may have left nothing that has it
  NSMutableArray<HKSample *> *all = [gByID.allValues mutableCopy];
  // By their anchors, and a correlation behind its parts: one of them may be newer, and would be read with the correlation's anchor.
  [all sortUsingComparator:^NSComparisonResult(HKSample *a, HKSample *b) {
    BOOL ca = [a isKindOfClass:[HKCorrelation class]], cb = [b isKindOfClass:[HKCorrelation class]];
    if (ca != cb) return ca ? NSOrderedDescending : NSOrderedAscending;
    return a->_apxAnchor < b->_apxAnchor ? NSOrderedAscending : a->_apxAnchor > b->_apxAnchor ? NSOrderedDescending : NSOrderedSame;
  }];
  for (HKSample *s in all) [fresh appendData:recordOf(@{@"saved" : [s _apxPlist], @"anchor" : @(s->_apxAnchor)})];
  for (NSArray *one in gDeleted) [fresh appendData:deletionOf(one)];
  for (ApxHKEffort *e in gEfforts) {
    NSUUID *w = [[NSUUID alloc] initWithUUIDString:e.workout], *s = [[NSUUID alloc] initWithUUIDString:e.sample];
    if (w && s && gByID[w] && gByID[s]) [fresh appendData:effortOf(e)];
  }
  for (NSData *one in unread) [fresh appendData:one];
  [fresh writeToFile:path() options:NSDataWritingAtomic error:NULL];
}
static void ready(void) {
  if (!gSamples) load();
}
// Also when import-data has put another file there; before anybody has asked there is nothing to read again.
static void reload(void) {
  if (gSamples) load();
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, reload); }

// ---- What was put in with --health, once ----
void ApxHealthBegin(void) {
  static BOOL begun;
  @synchronized([HKHealthStore class]) {  // the commands come back here
    if (begun) return;
    begun = YES;
    const char *p = apx_param("health");
    if (!p) return;
    // Once for a container: an app that is started again with the same option finds what it found before.
    NSMutableDictionary *d = [ApxStoreRead(@"health") mutableCopy] ?: [NSMutableDictionary dictionary];
    if ([d[@"option"] isEqual:@(p)]) return;
    d[@"option"] = @(p);
    ApxStoreWrite(@"health", d);
    for (NSString *one in [@(p) componentsSeparatedByString:@";"]) {
      char *reply = ApxHealthCommand([one stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].UTF8String);
      if (!strncmp(reply, "error", 5)) apx_log([NSString stringWithFormat:@"--health %@: %s", one, reply].UTF8String);
      free(reply);
    }
    apx_set_param("health", NULL);
  }
}

// ---- Rights ----
static NSInteger answer(NSString *verb, HKObjectType *type) {
  ApxHealthBegin();
  return ApxPermission([NSString stringWithFormat:@"health/%@/%@", verb, type.identifier]);
}
static BOOL anyMedication(void) {
  for (HKUserAnnotatedMedication *m in ApxHKMedications()) if ([m _apxReadable]) return YES;
  return NO;
}
HKErrorCode ApxHKReadError(HKObjectType *type) {
  if ([type requiresPerObjectAuthorization]) return 0;  // whoever asks sees what it has saved, and what it was given
  if ([type isKindOfClass:[HKMedicationDoseEventType class]] && anyMedication()) return 0;
  // A correlation is read with the rights to its parts, and never asked for itself.
  if ([type isKindOfClass:[HKCorrelationType class]]) {
    if (![type.identifier isEqual:HKCorrelationTypeIdentifierBloodPressure]) return 0;
    type = [HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierBloodPressureSystolic];
  }
  return answer(@"read", type) ? 0 : HKErrorAuthorizationNotDetermined;
}
static NSError *notDetermined(void) { return ApxHKError(HKErrorAuthorizationNotDetermined, @"Authorization not determined"); }
// An app is not told that it may not read something: it sees only what it has saved itself.
static NSArray<HKSample *> *readable(NSArray<HKSample *> *samples) {
  NSMutableDictionary<NSString *, NSNumber *> *may = [NSMutableDictionary dictionary];
  HKSource *mine = [HKSourceRevision _apxMine].source;
  BOOL (^allowed)(HKSample *) = ^(HKSample *s) {
    if ([s.sampleType requiresPerObjectAuthorization])
      return (BOOL)([s.source isEqual:mine] || ApxPermission([@"health/read/object:" stringByAppendingString:s.UUID.UUIDString]) > 0);
    // UNDOCUMENTED: with a medication come its doses.
    if ([s isKindOfClass:[HKMedicationDoseEvent class]] && [(HKMedicationDoseEvent *)s _apxReadable]) return YES;
    NSString *id = s.sampleType.identifier;
    if (!may[id]) may[id] = @([s isKindOfClass:[HKCorrelation class]] || answer(@"read", s.sampleType) > 0);
    return (BOOL)(may[id].boolValue || [s.source isEqual:mine]);
  };
  NSMutableArray *out = [NSMutableArray array];
  for (HKSample *__strong s in samples) {
    if (!allowed(s)) continue;
    if ([s isKindOfClass:[HKCorrelation class]]) {
      NSSet *all = ((HKCorrelation *)s).objects;
      NSSet *some = [all objectsPassingTest:^BOOL(HKSample *part, BOOL *stop) { return allowed(part); }];
      if (!some.count) continue;
      if (some.count < all.count) {
        NSUInteger anchor = s->_apxAnchor;
        s = [HKSample _apxFromPlist:[s _apxPlist]];
        s->_apxAnchor = anchor;
        [(HKCorrelation *)s _apxSetObjects:some];
      }
    }
    [out addObject:s];
  }
  return out;
}

// ---- Reading ----
NSUInteger ApxHKAnchor(void) {
  ApxHealthBegin();
  os_unfair_lock_lock(&gLock);
  ready();
  NSUInteger a = gAnchor;
  os_unfair_lock_unlock(&gLock);
  return a;
}
NSArray<__kindof HKSample *> *ApxHKSamples(HKSampleType *type, NSPredicate *predicate, NSUInteger anchor) {
  ApxHealthBegin();
  os_unfair_lock_lock(&gLock);
  ready();
  NSArray<HKSample *> *all = [gSamples[type.identifier] copy] ?: @[];
  os_unfair_lock_unlock(&gLock);
  if (anchor) {
    NSUInteger i = all.count;
    while (i && all[i - 1]->_apxAnchor > anchor) i--;
    all = [all subarrayWithRange:NSMakeRange(i, all.count - i)];
  }
  all = readable(all);
  return predicate ? [all filteredArrayUsingPredicate:predicate] : all;
}
NSArray<HKDeletedObject *> *ApxHKDeleted(HKSampleType *type, NSUInteger anchor) {
  NSMutableArray *out = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  ready();
  for (NSArray *one in gDeleted)
    if ([one[1] unsignedIntegerValue] > anchor && [one[2] isEqual:type.identifier]) [out addObject:one[0]];
  os_unfair_lock_unlock(&gLock);
  return out;
}
NSArray<HKSample *> *ApxHKSamplesOf(HKWorkout *workout, HKSampleType *type) {
  NSMutableArray *out = [NSMutableArray array];
  os_unfair_lock_lock(&gLock);
  ready();
  for (NSString *id in [workout _apxSampleIDs]) {
    HKSample *s = gByID[[[NSUUID alloc] initWithUUIDString:id]];
    if (s && (!type || [s.sampleType isEqual:type])) [out addObject:s];
  }
  os_unfair_lock_unlock(&gLock);
  return out;
}

NSArray<HKSample *> *ApxHKAll(HKSampleType *type) {
  ApxHealthBegin();
  os_unfair_lock_lock(&gLock);
  ready();
  NSArray *all = [gSamples[type.identifier] copy] ?: @[];
  os_unfair_lock_unlock(&gLock);
  return all;
}
HKSample *ApxHKSampleOf(NSUUID *identifier) {
  if (!identifier) return nil;
  os_unfair_lock_lock(&gLock);
  ready();
  HKSample *s = gByID[identifier];
  os_unfair_lock_unlock(&gLock);
  return s;
}
NSArray<ApxHKEffort *> *ApxHKEfforts(void) {
  os_unfair_lock_lock(&gLock);
  ready();
  NSArray *all = [gEfforts copy];
  os_unfair_lock_unlock(&gLock);
  return all;
}

HKWorkout *ApxHKWorkoutOf(HKObject *object) {
  NSString *id = object.UUID.UUIDString;
  HKWorkout *found = nil;
  os_unfair_lock_lock(&gLock);
  ready();
  for (HKSample *w in gSamples[HKWorkoutTypeIdentifier])
    if ([(HKWorkout *)w _apxHasSampleID:id]) {
      found = (HKWorkout *)w;
      break;
    }
  os_unfair_lock_unlock(&gLock);
  return found;
}

// ---- Changes ----
void ApxHKObserve(id owner, void (^changed)(NSSet<HKSampleType *> *)) {
  os_unfair_lock_lock(&gLock);
  if (!gObservers) gObservers = [NSMapTable weakToStrongObjectsMapTable];
  [gObservers setObject:[changed copy] forKey:owner];
  os_unfair_lock_unlock(&gLock);
}
void ApxHKUnobserve(id owner) {
  os_unfair_lock_lock(&gLock);
  [gObservers removeObjectForKey:owner];
  os_unfair_lock_unlock(&gLock);
}
static void tell(NSSet<HKSampleType *> *types) {
  if (!types.count) return;
  os_unfair_lock_lock(&gLock);
  NSArray *all = gObservers.objectEnumerator.allObjects;
  os_unfair_lock_unlock(&gLock);
  for (void (^changed)(NSSet *) in all) changed(types);
}
static NSDate *earliest(void) { return [NSDate dateWithTimeIntervalSince1970:0]; }  // UNDOCUMENTED: any date will do
static BOOL fail(NSError **error, HKErrorCode code, NSString *format, ...) NS_FORMAT_FUNCTION(3, 4);
static BOOL fail(NSError **error, HKErrorCode code, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  if (error) *error = ApxHKError(code, [[NSString alloc] initWithFormat:format arguments:args]);
  va_end(args);
  return NO;
}
// These are for a change, with the lock held and gAnchor counted on; they write what they do to `log`.
static void takeOut(HKSample *s, NSMutableData *log, NSMutableSet *types) {
  if (!(s = gByID[s.UUID])) return;
  NSUUID *in = correlationOf(s).UUID;
  removeSample(s, gAnchor);
  [log appendData:deletionOf(gDeleted.lastObject)];
  [types addObject:s.sampleType];
  HKCorrelation *left = in ? (HKCorrelation *)gByID[in] : nil;
  if (!left) return;
  [types addObject:left.sampleType];
  if (!left.objects.count) takeOut(left, log, types);
}
// Returns the one that is in the store afterwards: that itself, or one that is there already or has a version as great.
static HKSample *put(HKSample *s, NSMutableData *log, NSMutableSet *types) {
  if (gByID[s.UUID]) return gByID[s.UUID];
  NSString *key = syncKey(s);
  HKSample *old = key ? gBySync[key] : nil;
  if (old && [s.metadata[HKMetadataKeySyncVersion] compare:old.metadata[HKMetadataKeySyncVersion]] != NSOrderedDescending) return old;
  NSSet<HKSample *> *parts = [s isKindOfClass:[HKCorrelation class]] ? ((HKCorrelation *)s).objects : nil;
  NSUUID *in = old ? correlationOf(old).UUID : nil;
  if (old) {
    removeSample(old, gAnchor);
    [log appendData:deletionOf(gDeleted.lastObject)];
    if ([old isKindOfClass:[HKCorrelation class]])  // with what came into the store as a part of it
      for (HKSample *part in ((HKCorrelation *)old).objects)
        if (part->_apxAnchor >= old->_apxAnchor && ![parts containsObject:part]) takeOut(part, log, types);
  }
  if (parts) {
    NSMutableSet *there = [NSMutableSet set];
    for (HKSample *part in parts) [there addObject:put(part, log, types)];
    [(HKCorrelation *)s _apxSetObjects:there];
  }
  insert(s, gAnchor);
  [types addObject:s.sampleType];
  [log appendData:recordOf(@{@"saved" : [s _apxPlist], @"anchor" : @(gAnchor)})];
  if (!old) return s;
  // It takes the old one's place in a correlation and in workouts (documented for HKMetadataKeySyncIdentifier).
  HKCorrelation *c = in ? (HKCorrelation *)gByID[in] : nil;
  if (c) {
    change(c, nil, s);
    [types addObject:c.sampleType];
    [log appendData:recordOf(@{@"correlation" : in.UUIDString, @"sample" : s.UUID.UUIDString, @"anchor" : @(gAnchor)})];
  }
  for (HKSample *w in gSamples[HKWorkoutTypeIdentifier])
    if ([(HKWorkout *)w _apxHasSampleID:old.UUID.UUIDString]) {
      [(HKWorkout *)w _apxAddSampleIDs:@[ s.UUID.UUIDString ]];
      [log appendData:recordOf(@{@"workout" : w.UUID.UUIDString, @"samples" : @[ s.UUID.UUIDString ], @"anchor" : @(gAnchor)})];
    }
  return s;
}
BOOL ApxHKSave(NSArray<HKObject *> *objects, HKSourceRevision *source, HKWorkout *workout, NSError **error) {
  ApxHealthBegin();
  NSMutableArray<HKSample *> *copies = [NSMutableArray array];  // the app's own objects do not change
  for (HKSample *s in objects) {
    if (![s isKindOfClass:[HKSample class]])
      return fail(error, HKErrorInvalidArgument, @"%@ cannot be saved", [s class]);
    if ([s.startDate compare:earliest()] == NSOrderedAscending)
      return fail(error, HKErrorInvalidArgument, @"The start date %@ is before the earliest permitted date", s.startDate);
    HKSample *copy = [HKSample _apxFromPlist:[s _apxPlist]];
    if (!copy) return fail(error, HKErrorInvalidArgument, @"%@ cannot be saved", s);
    [copy _apxSetSource:source];
    if ([copy isKindOfClass:[HKCorrelation class]])
      for (HKSample *part in ((HKCorrelation *)copy).objects) [part _apxSetSource:source];
    [copies addObject:copy];
  }
  NSMutableSet *types = [NSMutableSet set];
  NSMutableData *log = [NSMutableData data];
  NSString *problem = nil;
  os_unfair_lock_lock(&gLock);
  ready();
  NSMutableSet *ids = [NSMutableSet set];
  for (HKSample *s in copies) {
    // What a workout gets may have been saved before.
    if ((gByID[s.UUID] && !workout) || [ids containsObject:s.UUID])
      problem = [NSString stringWithFormat:@"An object with the UUID %@ is in the store", s.UUID.UUIDString];
    [ids addObject:s.UUID];
  }
  HKWorkout *stored = workout ? (HKWorkout *)gByID[workout.UUID] : nil;
  if (workout && !stored) problem = @"The workout is not in the store";
  if (!problem) {
    gAnchor++;
    NSMutableSet<NSString *> *added = [NSMutableSet set];
    for (HKSample *s in copies) [added addObject:put(s, log, types).UUID.UUIDString];
    if (stored) {
      NSArray *ids = [added.allObjects sortedArrayUsingSelector:@selector(compare:)];
      [stored _apxAddSampleIDs:ids];
      [log appendData:recordOf(@{@"workout" : stored.UUID.UUIDString, @"samples" : ids, @"anchor" : @(gAnchor)})];
      [types addObject:stored.sampleType];
    }
    if (!log.length) gAnchor--;  // nothing was new
    if (!append(log)) apx_log("HealthKit: cannot write the store: this is kept only until the app ends");
  }
  os_unfair_lock_unlock(&gLock);
  if (problem) return fail(error, HKErrorInvalidArgument, @"%@", problem);
  tell(types);
  return YES;
}
BOOL ApxHKRelate(HKSample *sample, HKWorkout *workout, HKWorkoutActivity *activity, BOOL on, NSError **error) {
  NSString *problem = nil, *part = activity.UUID.UUIDString;
  NSMutableSet *types = [NSMutableSet set];
  HKSample *kept = ApxHKSampleOf(workout.UUID);
  BOOL has = !activity;
  if ([kept isKindOfClass:[HKWorkout class]])  // before the lock: a workout looks its activities up in the store
    for (HKWorkoutActivity *a in ((HKWorkout *)kept).workoutActivities) has |= [a.UUID.UUIDString isEqual:part];
  os_unfair_lock_lock(&gLock);
  ready();
  HKSample *s = gByID[sample.UUID], *w = gByID[workout.UUID];
  BOOL before = NO;
  for (ApxHKEffort *e in gEfforts)
    before |= e.on && [e.workout isEqual:w.UUID.UUIDString] && [e.sample isEqual:s.UUID.UUIDString] && (e.activity == part || [e.activity isEqual:part]);
  if (!s) problem = @"The sample is not in the store";
  else if (![w isKindOfClass:[HKWorkout class]]) problem = @"The workout is not in the store";
  else if (!has) problem = @"The activity is not one of the workout's";
  else if (!on && !before) problem = @"The sample is not related to the workout";
  else if (on != before) {
    relate(w.UUID.UUIDString, part, s.UUID.UUIDString, on, ++gAnchor);
    for (ApxHKEffort *e in gEfforts) if (e.anchor == gAnchor) append(effortOf(e));
    [types addObjectsFromArray:@[ s.sampleType, w.sampleType ]];
  }
  os_unfair_lock_unlock(&gLock);
  if (problem) return fail(error, HKErrorInvalidArgument, @"%@", problem);
  tell(types);
  return YES;
}
static NSInteger removeAll(NSArray<HKSample *> *(^which)(void), NSError **error) {
  NSMutableSet *types = [NSMutableSet set];
  os_unfair_lock_lock(&gLock);
  ready();
  NSArray<HKSample *> *all = which();
  if (all.count) {
    NSMutableData *log = [NSMutableData data];
    gAnchor++;
    for (HKSample *s in all) takeOut(s, log, types);
    append(log);
  }
  os_unfair_lock_unlock(&gLock);
  tell(types);
  return all ? all.count : -1;
}

// ---- The class ----
static BOOL mayShareTypes(NSSet<HKObjectType *> *types, NSError **error) {
  for (HKObjectType *t in types) {
    NSInteger a = answer(@"share", t);
    if (!a) return error ? *error = notDetermined(), NO : NO;
    if (a < 0) return fail(error, HKErrorAuthorizationDenied, @"Not authorized");
  }
  return YES;
}
BOOL ApxHKMayShare(NSArray<HKObject *> *objects, NSError **error) {
  NSMutableSet<HKObjectType *> *types = [NSMutableSet set];
  for (HKSample *s in objects) {
    if (![s isKindOfClass:[HKSample class]]) continue;
    if ([s isKindOfClass:[HKCorrelation class]])
      for (HKSample *part in ((HKCorrelation *)s).objects) [types addObject:part.sampleType];
    else [types addObject:s.sampleType];
  }
  return mayShareTypes(types, error);
}
typedef void (^Done)(BOOL success, NSError *error);
static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), block); }
static void finish(Done completion, BOOL ok, NSError *error) {
  if (completion) completion(ok, ok ? nil : error);
}

@implementation HKHealthStore
@synthesize authorizationViewControllerPresenter = _presenter, workoutSessionMirroringStartHandler = _mirroring;
+ (BOOL)isHealthDataAvailable { return YES; }
// "True if ... clinical records are supported, or if the user already has clinical records". UNDOCUMENTED: which regions support them; here it is the records alone.
- (BOOL)supportsHealthRecords {
  ApxHealthBegin();
  BOOL some = NO;
  os_unfair_lock_lock(&gLock);
  ready();
  for (NSString *type in gSamples) some |= [type hasPrefix:@"HKClinicalTypeIdentifier"] && gSamples[type].count;
  os_unfair_lock_unlock(&gLock);
  return some;
}
- (HKAuthorizationStatus)authorizationStatusForType:(HKObjectType *)type {
  NSInteger a = answer(@"share", type);
  return a > 0 ? HKAuthorizationStatusSharingAuthorized : a ? HKAuthorizationStatusSharingDenied : HKAuthorizationStatusNotDetermined;
}
- (NSDate *)earliestPermittedSampleDate { return earliest(); }
- (void)getEarliestAuthorizedSampleDateForTypes:(NSSet<HKObjectType *> *)types
                                     completion:(void (^)(NSDictionary<HKObjectType *, NSDate *> *, NSError *))completion {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (HKObjectType *t in types)
    if (answer(@"read", t)) d[t] = earliest();
  later(^{ completion(d, nil); });
}
- (void)handleAuthorizationForExtensionWithCompletion:(Done)completion { later(^{ finish(completion, YES, nil); }); }

- (void)executeQuery:(HKQuery *)query { [query _apxExecute]; }
- (void)stopQuery:(HKQuery *)query { [query _apxStop]; }

- (void)saveObject:(HKObject *)object withCompletion:(Done)completion { [self saveObjects:@[ object ] withCompletion:completion]; }
- (void)saveObjects:(NSArray<HKObject *> *)objects withCompletion:(Done)completion {
  objects = [objects copy];
  later(^{
    NSError *error;
    BOOL ok = objects.count ? ApxHKMayShare(objects, &error) && ApxHKSave(objects, [HKSourceRevision _apxMine], nil, &error)
                            : fail(&error, HKErrorInvalidArgument, @"There is nothing to save");
    finish(completion, ok, error);
  });
}
- (void)addSamples:(NSArray<HKSample *> *)samples toWorkout:(HKWorkout *)workout completion:(Done)completion {
  samples = [samples copy];
  later(^{
    NSError *error;
    BOOL ok = ApxHKMayShare([samples arrayByAddingObject:workout], &error) &&
              ApxHKSave(samples, [HKSourceRevision _apxMine], workout, &error);
    finish(completion, ok, error);
  });
}
- (void)deleteObject:(HKObject *)object withCompletion:(Done)completion { [self deleteObjects:@[ object ] withCompletion:completion]; }
- (void)deleteObjects:(NSArray<HKObject *> *)objects withCompletion:(Done)completion {
  objects = [objects copy];
  later(^{
    NSError *error;
    BOOL ok = ApxHKMayShare(objects, &error);
    if (ok) {
      HKSource *mine = [HKSourceRevision _apxMine].source;
      ok = objects.count && removeAll(^NSArray *{
             NSMutableArray *found = [NSMutableArray array];
             for (HKObject *o in objects) {
               HKSample *s = gByID[o.UUID];
               if (![s.source isEqual:mine]) return nil;
               [found addObject:s];
             }
             return found;
           }, &error) > 0;
      if (!ok) fail(&error, HKErrorInvalidArgument, @"The object is not in the store, or this app has not saved it");
    }
    finish(completion, ok, error);
  });
}
- (void)deleteObjectsOfType:(HKObjectType *)type predicate:(NSPredicate *)predicate
             withCompletion:(void (^)(BOOL, NSUInteger, NSError *))completion {
  later(^{
    NSError *error;
    NSInteger n = 0;
    HKSource *mine = [HKSourceRevision _apxMine].source;
    NSArray *all = [ApxHKSamples((HKSampleType *)type, predicate, 0)
        filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(HKSample *s, NSDictionary *b) { return [s.source isEqual:mine]; }]];
    // Nobody is asked about a correlation: the rights to its parts count.
    if ([type isKindOfClass:[HKCorrelationType class]] ? ApxHKMayShare(all, &error) : mayShareTypes([NSSet setWithObject:type], &error))
      n = removeAll(^NSArray *{ return all; }, NULL);
    if (completion) completion(!error, n, error);
  });
}

// What the user would have set in the Health app: `health set KEY VALUE`.
static id characteristic(HKCharacteristicTypeIdentifier type, NSString *key, NSError **error) {
  ApxHealthBegin();
  if (!answer(@"read", [HKObjectType characteristicTypeForIdentifier:type])) {
    if (error) *error = notDetermined();
    return nil;
  }
  return answer(@"read", [HKObjectType characteristicTypeForIdentifier:type]) > 0 ? ApxStoreRead(@"health")[key] ?: @0 : @0;
}
#define CHARACTERISTIC(method, Class, Type, property)                                     \
  -(Class *)method##WithError : (NSError **)error {                                       \
    NSNumber *v = characteristic(HKCharacteristicTypeIdentifier##Type, @#property, error); \
    return v ? [[Class alloc] _initApxValue:v.integerValue] : nil;                             \
  }
CHARACTERISTIC(biologicalSex, HKBiologicalSexObject, BiologicalSex, biologicalSex)
CHARACTERISTIC(bloodType, HKBloodTypeObject, BloodType, bloodType)
CHARACTERISTIC(fitzpatrickSkinType, HKFitzpatrickSkinTypeObject, FitzpatrickSkinType, skinType)
CHARACTERISTIC(wheelchairUse, HKWheelchairUseObject, WheelchairUse, wheelchairUse)
- (HKActivityMoveModeObject *)activityMoveModeWithError:(NSError **)error {
  return characteristic(HKCharacteristicTypeIdentifierActivityMoveMode, @"", error)
             ? [[HKActivityMoveModeObject alloc] _initApxValue:HKActivityMoveModeActiveEnergy] : nil;
}
- (NSDateComponents *)dateOfBirthComponentsWithError:(NSError **)error {
  id v = characteristic(HKCharacteristicTypeIdentifierDateOfBirth, @"dateOfBirth", error);
  NSArray *p = [v isKindOfClass:[NSString class]] ? [v componentsSeparatedByString:@"-"] : nil;
  if (p.count < 3) {
    if (v) fail(error, HKErrorNoData, @"The date of birth has not been set");
    return nil;
  }
  NSDateComponents *c = [NSDateComponents new];
  c.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  c.era = 1;
  c.year = [p[0] integerValue];
  c.month = [p[1] integerValue];
  c.day = [p[2] integerValue];
  return c;
}
- (NSDate *)dateOfBirthWithError:(NSError **)error { return [self dateOfBirthComponentsWithError:error].date; }

- (void)preferredUnitsForQuantityTypes:(NSSet<HKQuantityType *> *)types
                            completion:(void (^)(NSDictionary<HKQuantityType *, HKUnit *> *, NSError *))completion {
  later(^{
    // The units of the region, as people expect them there; there is no Health app in which to choose others.
    BOOL metric = ![[NSLocale currentLocale].countryCode isEqual:@"US"];
    NSDictionary *others = @{@"kg" : @"lb", @"degC" : @"degF", @"m/s" : @"mi/hr"};
    NSMutableDictionary *units = [NSMutableDictionary dictionary];
    NSError *error;
    for (HKQuantityType *t in types) {
      if (!answer(@"read", t) && !answer(@"share", t)) {
        error = notDetermined();
        continue;
      }
      NSString *u = t._apxUnit.unitString, *id = t.identifier;
      if ([u isEqual:@"m"]) u = [id containsString:@"Distance"] ? (metric ? @"km" : @"mi") : metric ? @"cm" : [id hasSuffix:@"Height"] ? @"ft" : @"in";
      else if (!metric && others[u]) u = others[u];
      else if ([id hasSuffix:@"DietaryWater"]) u = metric ? @"mL" : @"fl_oz_us";
      units[t] = [HKUnit unitFromString:u];
    }
    completion(units, error);
  });
}
- (void)enableBackgroundDeliveryForType:(HKObjectType *)type frequency:(HKUpdateFrequency)frequency withCompletion:(Done)completion {
  apx_gap("HealthKit: background delivery (observer queries hear of changes while the app runs, and nothing starts it)");
  later(^{ finish(completion, YES, nil); });
}
- (void)disableBackgroundDeliveryForType:(HKObjectType *)type withCompletion:(Done)completion {
  later(^{ finish(completion, YES, nil); });
}
- (void)disableAllBackgroundDeliveryWithCompletion:(Done)completion { later(^{ finish(completion, YES, nil); }); }
- (void)splitTotalEnergy:(HKQuantity *)total startDate:(NSDate *)start endDate:(NSDate *)end
          resultsHandler:(void (^)(HKQuantity *, HKQuantity *, NSError *))handler {
  // Without the user's measures: the resting rate of a typical adult, 1 kcal a minute. UNDOCUMENTED.
  HKUnit *kcal = [HKUnit kilocalorieUnit];
  double all = [total doubleValueForUnit:kcal], resting = fmin(all, [end timeIntervalSinceDate:start] / 60);
  later(^{
    handler([HKQuantity quantityWithUnit:kcal doubleValue:resting], [HKQuantity quantityWithUnit:kcal doubleValue:all - resting], nil);
  });
}
- (void)recalibrateEstimatesForSampleType:(HKSampleType *)type atDate:(NSDate *)date completion:(Done)completion {
  later(^{ finish(completion, NO, ApxHKError(HKErrorInvalidArgument, @"The type has no estimates to calibrate")); });
}
- (void)recoverActiveWorkoutSessionWithCompletion:(void (^)(HKWorkoutSession *, NSError *))completion {
  later(^{ completion(nil, nil); });  // a session ends with its app here
}
- (void)startWatchAppWithWorkoutConfiguration:(HKWorkoutConfiguration *)configuration completion:(Done)completion {
  later(^{ finish(completion, NO, ApxHKError(HKErrorHealthDataUnavailable, @"There is no paired Apple Watch")); });
}
- (void)startWorkoutSession:(HKWorkoutSession *)session { [session startActivityWithDate:nil]; }
- (void)endWorkoutSession:(HKWorkoutSession *)session { [session end]; }
- (void)pauseWorkoutSession:(HKWorkoutSession *)session { [session pause]; }
- (void)resumeWorkoutSession:(HKWorkoutSession *)session { [session resume]; }
@end

#define VALUE(Class, Type, property)                              \
  @implementation Class { Type _##property; }                     \
  -(instancetype)_initApxValue : (NSInteger)value {               \
    if ((self = [super init])) _##property = (Type)value;         \
    return self;                                                  \
  }                                                               \
  -(Type)property { return _##property; }                         \
  @end
VALUE(HKBiologicalSexObject, HKBiologicalSex, biologicalSex)
VALUE(HKBloodTypeObject, HKBloodType, bloodType)
VALUE(HKFitzpatrickSkinTypeObject, HKFitzpatrickSkinType, skinType)
VALUE(HKWheelchairUseObject, HKWheelchairUse, wheelchairUse)
VALUE(HKActivityMoveModeObject, HKActivityMoveMode, activityMoveMode)

// ---- The control command ----
static char *errorOf(NSString *text) { return strdup([@"error: " stringByAppendingString:text].UTF8String); }
static NSDate *dateOf(NSString *text, NSDate *otherwise) {
  if (!text) return otherwise;
  NSScanner *in = [NSScanner scannerWithString:text];
  double seconds;
  if ([in scanDouble:&seconds] && in.atEnd) return [NSDate dateWithTimeIntervalSinceNow:seconds];
  NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
  NSDate *d = [f dateFromString:text];
  if (d) return d;
  f.formatOptions = NSISO8601DateFormatWithFullDate | NSISO8601DateFormatWithTime | NSISO8601DateFormatWithDashSeparatorInDate |
                    NSISO8601DateFormatWithColonSeparatorInTime;
  f.timeZone = [NSTimeZone localTimeZone];
  return [f dateFromString:text];
}
static HKSampleType *typeNamed(NSString *name) {
  for (const ApxHKQuantityInfo *i = kApxHKQuantities; i->name; i++)
    if (!strcasecmp(i->name, name.UTF8String))
      return [HKObjectType quantityTypeForIdentifier:[@"HKQuantityTypeIdentifier" stringByAppendingString:@(i->name)]];
  for (NSString *one in [@(kApxHKCategories) componentsSeparatedByString:@" "])
    if (one.length && ![one caseInsensitiveCompare:name])
      return [HKObjectType categoryTypeForIdentifier:[@"HKCategoryTypeIdentifier" stringByAppendingString:one]];
  return nil;
}
static char *status(void) {
  NSMutableArray *parts = [NSMutableArray array];
  NSInteger a = ApxPermission(@"health");
  [parts addObject:a > 0 ? @"auth=granted" : a ? @"auth=denied" : @"auth=ask"];
  os_unfair_lock_lock(&gLock);
  ready();
  for (NSString *id in [gSamples.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSString *name = [id componentsSeparatedByString:@"TypeIdentifier"].lastObject;
    if ([id isEqual:HKWorkoutTypeIdentifier]) name = @"Workout";
    else if ([id isEqual:HKVisionPrescriptionTypeIdentifier]) name = @"VisionPrescription";
    else if (!name.length) name = id;
    if (gSamples[id].count) [parts addObject:[NSString stringWithFormat:@"%@=%lu", name, gSamples[id].count]];
  }
  os_unfair_lock_unlock(&gLock);
  return strdup([parts componentsJoinedByString:@" "].UTF8String);
}
char *ApxHealthCommand(const char *raw) {
  ApxHealthBegin();  // what --health says came first
  static NSString *const usage = @"health status|steps N|heart-rate BPM|energy KCAL|distance M|grant|deny|"
                                 @"add TYPE VALUE [UNIT] [START [END]]|workout ACTIVITY START END [KCAL [METERS]]|ecg [BPM [CLASSIFICATION]]|"
                                 @"record [dstu2|r4] FHIR_JSON|medication NAME [form=F] [nickname=N] [code=SYSTEM|CODE] [schedule=1] [archived=1]|"
                                 @"dose NAME [status=S] [amount=N] [unit=U] [scheduled=DATE [planned=N]]|"
                                 @"set biologicalSex|bloodType|skinType|wheelchairUse|dateOfBirth VALUE|clear";
  NSMutableArray<NSString *> *w = [[@(raw) componentsSeparatedByString:@" "] mutableCopy];
  [w removeObject:@""];
  NSString *verb = w.firstObject ?: @"status";
  if ([verb isEqual:@"status"]) return status();
  if ([verb isEqual:@"grant"] || [verb isEqual:@"allow"] || [verb isEqual:@"deny"]) {
    ApxPermissionApply();
    apx_set_param("permissions", [verb isEqual:@"deny"] ? "deny health" : "grant health");
    ApxPermissionApply();
    return strdup("ok");
  }
  if ([verb isEqual:@"clear"]) {
    removeAll(^NSArray * { return gByID.allValues; }, NULL);
    NSString *option = ApxStoreRead(@"health")[@"option"];  // still done once
    ApxStoreWrite(@"health", option ? @{@"option" : option} : nil);
    return strdup("ok");
  }
  if ([verb isEqual:@"set"] && w.count > 2) {
    if (![@[ @"biologicalSex", @"bloodType", @"skinType", @"wheelchairUse", @"dateOfBirth" ] containsObject:w[1]]) return errorOf(usage);
    NSMutableDictionary *d = [ApxStoreRead(@"health") mutableCopy] ?: [NSMutableDictionary dictionary];
    d[w[1]] = [w[1] isEqual:@"dateOfBirth"] ? w[2] : @(w[2].integerValue);
    ApxStoreWrite(@"health", d);
    return strdup("ok");
  }
  NSArray<NSString *> *rest = [w subarrayWithRange:NSMakeRange(MIN(1, w.count), w.count - MIN(1, w.count))];
  if ([verb isEqual:@"medication"]) {
    NSString *problem = ApxHKAddMedication(rest);
    return problem ? errorOf(problem) : strdup("ok");
  }
  NSDate *now = [NSDate date];
  HKSample *sample;
  @try {
    NSString *problem = nil;
    if ([verb isEqual:@"record"]) {  // the words as they were said: there may be more than one space in a text
      NSString *said = [@(raw) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      sample = ApxHKClinicalRecord([[said substringFromIndex:6] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], &problem);
    } else if ([verb isEqual:@"dose"]) sample = ApxHKDose(rest, ^(NSString *text) { return dateOf(text, nil); }, &problem);
    if (problem) return errorOf(problem);
    NSDictionary *shortcuts = @{@"steps" : @[ @"StepCount", @"count" ], @"heart-rate" : @[ @"HeartRate", @"count/min" ],
                                @"heartrate" : @[ @"HeartRate", @"count/min" ], @"energy" : @[ @"ActiveEnergyBurned", @"kcal" ],
                                @"distance" : @[ @"DistanceWalkingRunning", @"m" ]};
    if (sample) {
    } else if (shortcuts[verb] && w.count > 1) {
      HKQuantityType *t = (HKQuantityType *)typeNamed(shortcuts[verb][0]);
      BOOL sums = t.aggregationStyle == HKQuantityAggregationStyleCumulative;  // over the last minute
      sample = [HKQuantitySample quantitySampleWithType:t
                                               quantity:[HKQuantity quantityWithUnit:[HKUnit unitFromString:shortcuts[verb][1]]
                                                                         doubleValue:w[1].doubleValue]
                                              startDate:sums ? [now dateByAddingTimeInterval:-60] : now endDate:now];
    } else if ([verb isEqual:@"add"] && w.count > 2) {
      HKSampleType *t = typeNamed(w[1]);
      if (!t) return errorOf([NSString stringWithFormat:@"no quantity or category type is called %@", w[1]]);
      NSUInteger next = 3;
      HKUnit *unit;
      if ([t isKindOfClass:[HKQuantityType class]]) {
        // Without a unit, one of the type's.
        unit = w.count > next && !dateOf(w[next], nil) ? [HKUnit unitFromString:w[next++]] : ((HKQuantityType *)t)._apxUnit;
      }
      NSDate *start = dateOf(w.count > next ? w[next] : nil, now), *end = dateOf(w.count > next + 1 ? w[next + 1] : nil, start);
      if (!start || !end) return errorOf(@"a date is like 2026-01-31T08:00:00Z, or a number of seconds from now, such as -3600");
      sample = unit ? [HKQuantitySample quantitySampleWithType:(HKQuantityType *)t
                                                      quantity:[HKQuantity quantityWithUnit:unit doubleValue:w[2].doubleValue]
                                                     startDate:start endDate:end]
                    : [HKCategorySample categorySampleWithType:(HKCategoryType *)t value:w[2].integerValue startDate:start endDate:end];
    } else if ([verb isEqual:@"workout"] && w.count > 3) {
      NSDate *start = dateOf(w[2], nil), *end = dateOf(w[3], nil);
      if (!start || !end) return errorOf(usage);
      HKQuantity *kcal = w.count > 4 ? [HKQuantity quantityWithUnit:[HKUnit kilocalorieUnit] doubleValue:w[4].doubleValue] : nil;
      HKQuantity *meters = w.count > 5 ? [HKQuantity quantityWithUnit:[HKUnit meterUnit] doubleValue:w[5].doubleValue] : nil;
      sample = [HKWorkout workoutWithActivityType:w[1].integerValue startDate:start endDate:end
                                         duration:[end timeIntervalSinceDate:start] totalEnergyBurned:kcal totalDistance:meters
                                         metadata:nil];
    } else if ([verb isEqual:@"ecg"] && w.count < 4) {
      double rate = 64;
      long classification = HKElectrocardiogramClassificationSinusRhythm;
      if (w.count > 1 && (!ApxNumber(w[1], &rate) || rate < 20 || rate > 300)) return errorOf(@"a heart beats 20 to 300 times a minute");
      if (w.count > 2 && !ApxInteger(w[2], HKElectrocardiogramClassificationNotSet, HKElectrocardiogramClassificationUnrecognized, &classification))
        return errorOf(@"a classification is a number of HKElectrocardiogramClassification");
      sample = ApxHKElectrocardiogram(rate, classification, now);
    } else
      return errorOf(usage);
  } @catch (NSException *e) {
    return errorOf(e.reason);
  }
  NSError *error;
  return ApxHKSave(@[ sample ], [HKSourceRevision _apxHealthApp], nil, &error) ? strdup("ok") : errorOf(error.localizedDescription);
}
