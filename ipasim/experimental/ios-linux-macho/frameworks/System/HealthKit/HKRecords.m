// Clinical records, medication, files attached to samples, and how hard a workout was. Records and medication come from the control command, as the Health app
// and the hospitals that it asks are what makes them on a phone.
#import "HK_Private.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), block); }
static id kind(id value, Class class) { return [value isKindOfClass:class] ? value : nil; }
static NSString *text(id value) { return kind(value, NSString.class); }

// ---- Clinical records ----
@implementation HKFHIRVersion
APX_HK_VALUE
- (instancetype)_initApx:(NSInteger)major minor:(NSInteger)minor patch:(NSInteger)patch {
  if ((self = [super init])) _majorVersion = major, _minorVersion = minor, _patchVersion = patch;
  return self;
}
+ (instancetype)versionFromVersionString:(NSString *)string error:(NSError **)error {
  NSArray<NSString *> *parts = [string componentsSeparatedByString:@"."];
  long n[3];
  BOOL ok = parts.count == 3;
  for (int i = 0; ok && i < 3; i++) ok = ApxInteger(parts[i], 0, INT_MAX, &n[i]);
  if (ok) return [[self alloc] _initApx:n[0] minor:n[1] patch:n[2]];
  if (error) *error = ApxHKError(HKErrorInvalidArgument, [NSString stringWithFormat:@"%@ is not a version such as 4.0.1", string]);
  return nil;
}
+ (instancetype)primaryDSTU2Version { return [[self alloc] _initApx:1 minor:0 patch:2]; }  // the numbers under which the standard was published
+ (instancetype)primaryR4Version { return [[self alloc] _initApx:4 minor:0 patch:1]; }
- (NSString *)stringRepresentation { return [NSString stringWithFormat:@"%ld.%ld.%ld", _majorVersion, _minorVersion, _patchVersion]; }
- (HKFHIRRelease)FHIRRelease { return _minorVersion ? HKFHIRReleaseUnknown : _majorVersion == 1 ? HKFHIRReleaseDSTU2 : _majorVersion == 4 ? HKFHIRReleaseR4 : HKFHIRReleaseUnknown; }
- (NSDictionary *)_apxPlist { return @{@"version" : self.stringRepresentation}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p { return text(p[@"version"]) ? [self versionFromVersionString:p[@"version"] error:NULL] : nil; }
- (NSString *)description { return self.stringRepresentation; }
@end

@implementation HKFHIRResource
APX_HK_VALUE
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKFHIRResource *r = [self new];
  r->_FHIRVersion = [HKFHIRVersion _apxFromPlist:p], r->_identifier = text(p[@"id"]), r->_resourceType = text(p[@"type"]), r->_data = kind(p[@"data"], NSData.class);
  r->_sourceURL = text(p[@"url"]) ? [NSURL URLWithString:p[@"url"]] : nil;
  return r->_FHIRVersion && r->_identifier && r->_resourceType && r->_data ? r : nil;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *p = [@{@"version" : _FHIRVersion.stringRepresentation, @"id" : _identifier, @"type" : _resourceType, @"data" : _data} mutableCopy];
  p[@"url"] = _sourceURL.absoluteString;
  return p;
}
@end

@implementation HKClinicalRecord
@synthesize displayName = _displayName, FHIRResource = _FHIRResource;
- (HKClinicalType *)clinicalType { return (HKClinicalType *)self.sampleType; }
- (void)_apxWrite:(NSMutableDictionary *)p {
  [super _apxWrite:p];
  p[@"displayName"] = _displayName, p[@"fhir"] = [_FHIRResource _apxPlist];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _displayName = text(p[@"displayName"]) ?: @"", _FHIRResource = kind(p[@"fhir"], NSDictionary.class) ? [HKFHIRResource _apxFromPlist:p[@"fhir"]] : nil;
}
// The words of a CodeableConcept of the standard.
static NSString *concept(id value) {
  NSDictionary *c = kind(value, NSDictionary.class);
  if (text(c[@"text"]).length) return c[@"text"];
  for (NSDictionary *coding in kind(c[@"coding"], NSArray.class))
    if (text(kind(coding, NSDictionary.class)[@"display"]).length) return coding[@"display"];
  return nil;
}
static BOOL isVital(NSDictionary *json) {  // an observation says so in its category: one concept, or since R4 a list of them
  id all = json[@"category"];
  for (NSDictionary *c in kind(all, NSArray.class) ?: all ? @[ all ] : @[])
    for (NSDictionary *coding in kind(kind(c, NSDictionary.class)[@"coding"], NSArray.class))
      if ([kind(coding, NSDictionary.class)[@"code"] isEqual:@"vital-signs"]) return YES;
  return NO;
}
HKSample *ApxHKClinicalRecord(NSString *said, NSString **problem) {
  NSString *release = nil;
  for (NSString *one in @[ @"dstu2 ", @"r4 " ])
    if ([said.lowercaseString hasPrefix:one]) release = one, said = [said substringFromIndex:one.length];
  NSData *data = [said dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *json = kind(data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil, NSDictionary.class);
  NSString *type = text(json[@"resourceType"]);
  NSString *identifier = @{
    HKFHIRResourceTypeAllergyIntolerance : HKClinicalTypeIdentifierAllergyRecord, HKFHIRResourceTypeCondition : HKClinicalTypeIdentifierConditionRecord,
    HKFHIRResourceTypeDiagnosticReport : HKClinicalTypeIdentifierLabResultRecord, HKFHIRResourceTypeDocumentReference : HKClinicalTypeIdentifierClinicalNoteRecord,
    HKFHIRResourceTypeImmunization : HKClinicalTypeIdentifierImmunizationRecord, HKFHIRResourceTypeMedicationOrder : HKClinicalTypeIdentifierMedicationRecord,
    HKFHIRResourceTypeMedicationDispense : HKClinicalTypeIdentifierMedicationRecord, HKFHIRResourceTypeMedicationStatement : HKClinicalTypeIdentifierMedicationRecord,
    HKFHIRResourceTypeMedicationRequest : HKClinicalTypeIdentifierMedicationRecord, HKFHIRResourceTypeProcedure : HKClinicalTypeIdentifierProcedureRecord,
    HKFHIRResourceTypeObservation : isVital(json) ? HKClinicalTypeIdentifierVitalSignRecord : HKClinicalTypeIdentifierLabResultRecord,
    HKFHIRResourceTypeCoverage : HKClinicalTypeIdentifierCoverageRecord,
  }[type ?: @""];
  if (!identifier || !text(json[@"id"]).length) {
    *problem = !json ? @"a record is a FHIR resource in JSON" : !identifier ? @"HealthKit has no records of this resourceType" : @"the resource has no id";
    return nil;
  }
  // Nothing in a resource says which release it follows; orders of medication are only in the older one.
  BOOL old = release ? [release isEqual:@"dstu2 "] : [type isEqual:HKFHIRResourceTypeMedicationOrder];
  NSString *name = nil;
  for (NSString *key in @[ @"code", @"medicationCodeableConcept", @"vaccineCode", @"substance", @"type" ]) name = name ?: concept(json[key]);
  HKClinicalRecord *r = [[HKClinicalRecord alloc] _initApxType:[HKObjectType clinicalTypeForIdentifier:identifier] start:NSDate.date end:NSDate.date];  // when it was downloaded, as documented
  r->_displayName = [name ?: type copy];
  HKFHIRVersion *version = old ? HKFHIRVersion.primaryDSTU2Version : HKFHIRVersion.primaryR4Version;
  r->_FHIRResource = [HKFHIRResource _apxFromPlist:@{
    @"version" : version.stringRepresentation, @"id" : json[@"id"], @"type" : type, @"data" : data,
    @"url" : [NSString stringWithFormat:@"https://health.example/fhir/%@/%@", type, [json[@"id"] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]
  }];
  return r;
}
@end

@implementation HKVerifiableClinicalRecordSubject
APX_HK_VALUE
- (NSDictionary *)_apxPlist { return _fullName ? @{@"name" : _fullName} : @{}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKVerifiableClinicalRecordSubject *s = [self new];
  s->_fullName = text(p[@"name"]);
  return s->_fullName ? s : nil;
}
@end
@implementation HKVerifiableClinicalRecord
@end
@implementation HKVerifiableClinicalRecordQuery {
  void (^_handler)(HKVerifiableClinicalRecordQuery *, NSArray<HKVerifiableClinicalRecord *> *, NSError *);
}
- (instancetype)initWithRecordTypes:(NSArray<NSString *> *)recordTypes sourceTypes:(NSArray<NSString *> *)sourceTypes predicate:(NSPredicate *)predicate
                     resultsHandler:(void (^)(HKVerifiableClinicalRecordQuery *, NSArray<HKVerifiableClinicalRecord *> *, NSError *))handler {
  if ((self = [super _initApx:nil predicate:predicate])) _recordTypes = [recordTypes copy], _sourceTypes = [sourceTypes copy], _handler = [handler copy];
  return self;
}
- (instancetype)initWithRecordTypes:(NSArray<NSString *> *)recordTypes predicate:(NSPredicate *)predicate
                     resultsHandler:(void (^)(HKVerifiableClinicalRecordQuery *, NSArray<HKVerifiableClinicalRecord *> *, NSError *))handler {
  return [self initWithRecordTypes:recordTypes sourceTypes:@[ HKVerifiableClinicalRecordSourceTypeSMARTHealthCard ] predicate:predicate resultsHandler:handler];
}
- (void)_apxStart { _handler(self, nil, ApxHKError(HKErrorAuthorizationDenied, @"This query takes an entitlement of Apple's")); }  // as documented without one
@end

// ---- Medication ----
@implementation HKHealthConceptIdentifier {
  NSString *_name;
}
APX_HK_VALUE
- (NSDictionary *)_apxPlist { return @{@"domain" : _domain, @"name" : _name}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKHealthConceptIdentifier *i = [self new];
  i->_domain = text(p[@"domain"]), i->_name = text(p[@"name"]);
  return i->_domain && i->_name ? i : nil;
}
@end
@implementation HKClinicalCoding
APX_HK_VALUE
- (instancetype)initWithSystem:(NSString *)system version:(NSString *)version code:(NSString *)code {
  if ((self = [super init])) _system = [system copy], _version = [version copy], _code = [code copy];
  return self;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *p = [@{@"system" : _system, @"code" : _code} mutableCopy];
  p[@"version"] = _version;
  return p;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p { return text(p[@"system"]) && text(p[@"code"]) ? [[self alloc] initWithSystem:p[@"system"] version:text(p[@"version"]) code:p[@"code"]] : nil; }
@end
@implementation HKMedicationConcept
APX_HK_VALUE
- (NSDictionary *)_apxPlist {
  return @{@"identifier" : [_identifier _apxPlist], @"text" : _displayText, @"form" : _generalForm, @"codings" : [_relatedCodings.allObjects valueForKey:@"_apxPlist"]};
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKMedicationConcept *c = [self new];
  c->_identifier = kind(p[@"identifier"], NSDictionary.class) ? [HKHealthConceptIdentifier _apxFromPlist:p[@"identifier"]] : nil;
  c->_displayText = text(p[@"text"]), c->_generalForm = text(p[@"form"]) ?: HKMedicationGeneralFormUnknown;
  NSMutableSet *codings = [NSMutableSet set];
  for (NSDictionary *one in kind(p[@"codings"], NSArray.class)) {
    HKClinicalCoding *coding = kind(one, NSDictionary.class) ? [HKClinicalCoding _apxFromPlist:one] : nil;
    if (coding) [codings addObject:coding];
  }
  c->_relatedCodings = [codings copy];
  return c->_identifier && c->_displayText ? c : nil;
}
@end
@implementation HKUserAnnotatedMedication
APX_HK_VALUE
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *p = [@{@"medication" : [_medication _apxPlist], @"schedule" : @(_hasSchedule), @"archived" : @(_isArchived)} mutableCopy];
  p[@"nickname"] = _nickname;
  return p;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKUserAnnotatedMedication *m = [self new];
  m->_medication = kind(p[@"medication"], NSDictionary.class) ? [HKMedicationConcept _apxFromPlist:p[@"medication"]] : nil;
  m->_nickname = text(p[@"nickname"]), m->_hasSchedule = [kind(p[@"schedule"], NSNumber.class) boolValue], m->_isArchived = [kind(p[@"archived"], NSNumber.class) boolValue];
  return m->_medication ? m : nil;
}
- (NSString *)_apxTitle { return _nickname ?: _medication.displayText; }
- (NSString *)_apxName { return [_medication.identifier _apxPlist][@"name"]; }
- (BOOL)_apxReadable { return ApxPermission([@"health/read/medication:" stringByAppendingString:[self _apxName]]) > 0; }
@end
NSArray<HKUserAnnotatedMedication *> *ApxHKMedications(void) {
  ApxHealthBegin();
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *p in kind(ApxStoreRead(@"health")[@"medications"], NSArray.class)) {
    HKUserAnnotatedMedication *m = kind(p, NSDictionary.class) ? [HKUserAnnotatedMedication _apxFromPlist:p] : nil;
    if (m) [all addObject:m];
  }
  return all;
}
@implementation HKUserAnnotatedMedicationQuery {
  NSUInteger _limit;
  void (^_handler)(HKUserAnnotatedMedicationQuery *, HKUserAnnotatedMedication *, BOOL, NSError *);
}
- (instancetype)initWithPredicate:(NSPredicate *)predicate limit:(NSUInteger)limit
                   resultsHandler:(void (^)(HKUserAnnotatedMedicationQuery *, HKUserAnnotatedMedication *, BOOL, NSError *))handler {
  if ((self = [super _initApx:[HKObjectType userAnnotatedMedicationType] predicate:predicate])) _limit = limit, _handler = [handler copy];
  return self;
}
- (void)_apxStart {
  NSMutableArray<HKUserAnnotatedMedication *> *all = [NSMutableArray array];
  for (HKUserAnnotatedMedication *m in ApxHKMedications())
    if ([m _apxReadable] && (!self.predicate || [self.predicate evaluateWithObject:m]) && (!_limit || all.count < _limit)) [all addObject:m];
  if (!all.count) _handler(self, nil, YES, nil);  // UNDOCUMENTED: how it says that there is none
  for (NSUInteger i = 0; i < all.count && ![self _apxStopped]; i++) _handler(self, all[i], i + 1 == all.count, nil);
}
@end

@implementation HKMedicationDoseEvent
@synthesize logStatus = _logStatus, scheduleType = _scheduleType, scheduledDate = _scheduledDate, medicationConceptIdentifier = _medicationConceptIdentifier, doseQuantity = _doseQuantity,
            scheduledDoseQuantity = _scheduledDoseQuantity, unit = _unit;
- (HKMedicationDoseEventType *)medicationDoseEventType { return (HKMedicationDoseEventType *)self.sampleType; }
- (BOOL)_apxReadable { return ApxPermission([@"health/read/medication:" stringByAppendingString:[_medicationConceptIdentifier _apxPlist][@"name"]]) > 0; }
- (void)_apxWrite:(NSMutableDictionary *)p {
  [super _apxWrite:p];
  p[@"medication"] = [_medicationConceptIdentifier _apxPlist], p[@"status"] = @(_logStatus), p[@"scheduleType"] = @(_scheduleType), p[@"scheduled"] = _scheduledDate;
  p[@"dose"] = _doseQuantity, p[@"scheduledDose"] = _scheduledDoseQuantity, p[@"doseUnit"] = _unit.unitString;
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _medicationConceptIdentifier = kind(p[@"medication"], NSDictionary.class) ? [HKHealthConceptIdentifier _apxFromPlist:p[@"medication"]] : nil;
  if (!_medicationConceptIdentifier) ApxHKRaise(@"a dose of nothing");  // a damaged record, which the store leaves out
  _logStatus = [kind(p[@"status"], NSNumber.class) integerValue], _scheduleType = [kind(p[@"scheduleType"], NSNumber.class) integerValue], _scheduledDate = kind(p[@"scheduled"], NSDate.class);
  _doseQuantity = kind(p[@"dose"], NSNumber.class), _scheduledDoseQuantity = kind(p[@"scheduledDose"], NSNumber.class);
  _unit = text(p[@"doseUnit"]) ? [HKUnit unitFromString:p[@"doseUnit"]] : [HKUnit countUnit];
}
+ (HKMedicationDoseEvent *)_apxOf:(HKUserAnnotatedMedication *)m status:(HKMedicationDoseEventLogStatus)status dose:(NSNumber *)dose scheduled:(NSDate *)scheduled of:(NSNumber *)planned unit:(HKUnit *)unit {
  HKMedicationDoseEvent *e = [[self alloc] _initApxType:[HKObjectType medicationDoseEventType] start:NSDate.date end:NSDate.date];
  e->_medicationConceptIdentifier = m.medication.identifier, e->_logStatus = status, e->_doseQuantity = dose, e->_scheduledDate = scheduled, e->_scheduledDoseQuantity = planned, e->_unit = unit;
  e->_scheduleType = scheduled ? HKMedicationDoseEventScheduleTypeSchedule : HKMedicationDoseEventScheduleTypeAsNeeded;
  return e;
}
@end

// `health medication Ibuprofen 200 mg form=tablet nickname=Ibu code=http://…|5640 schedule=1 archived=1` and
// `health dose Ibu status=taken amount=2 scheduled=-600 planned=1 unit=mg`: the words before the first KEY=VALUE are the name.
static NSString *named(NSArray<NSString *> *words, NSMutableDictionary<NSString *, NSString *> *values) {
  NSMutableArray *name = [NSMutableArray array];
  for (NSString *w in words) {
    NSRange r = [w rangeOfString:@"="];
    if (r.length && r.location) values[[w substringToIndex:r.location]] = [w substringFromIndex:r.location + 1];
    else if (!values.count) [name addObject:w];
    else return nil;
  }
  return name.count ? [name componentsJoinedByString:@" "] : nil;
}
NSString *ApxHKAddMedication(NSArray<NSString *> *words) {
  NSMutableDictionary<NSString *, NSString *> *v = [NSMutableDictionary dictionary];
  NSString *name = named(words, v), *form = v[@"form"].lowercaseString ?: HKMedicationGeneralFormUnknown;
  NSArray *forms = @[ HKMedicationGeneralFormCapsule, HKMedicationGeneralFormCream, HKMedicationGeneralFormDevice, HKMedicationGeneralFormDrops, HKMedicationGeneralFormFoam, HKMedicationGeneralFormGel,
                      HKMedicationGeneralFormInhaler, HKMedicationGeneralFormInjection, HKMedicationGeneralFormLiquid, HKMedicationGeneralFormLotion, HKMedicationGeneralFormOintment, HKMedicationGeneralFormPatch,
                      HKMedicationGeneralFormPowder, HKMedicationGeneralFormSpray, HKMedicationGeneralFormSuppository, HKMedicationGeneralFormTablet, HKMedicationGeneralFormTopical, HKMedicationGeneralFormUnknown ];
  if (!name) return @"a medication needs a name before what is said of it, such as form=tablet";
  if (![forms containsObject:form]) return [@"a form is one of " stringByAppendingString:[forms componentsJoinedByString:@", "]];
  NSArray *code = [v[@"code"] componentsSeparatedByString:@"|"];
  if (code && (code.count < 2 || code.count > 3)) return @"a code is SYSTEM|CODE or SYSTEM|CODE|VERSION";
  NSMutableDictionary *coding = code ? [@{@"system" : code[0], @"code" : code[1]} mutableCopy] : nil;
  if (code.count == 3) coding[@"version"] = code[2];
  NSMutableDictionary *p = [@{
    @"medication" : @{@"identifier" : @{@"domain" : HKHealthConceptDomainMedication, @"name" : name}, @"text" : name, @"form" : form, @"codings" : coding ? @[ coding ] : @[]},
    @"schedule" : @(v[@"schedule"].boolValue), @"archived" : @(v[@"archived"].boolValue)
  } mutableCopy];
  p[@"nickname"] = v[@"nickname"];
  NSMutableDictionary *d = [ApxStoreRead(@"health") mutableCopy] ?: [NSMutableDictionary dictionary];
  NSMutableArray *all = [NSMutableArray array];
  for (HKUserAnnotatedMedication *m in ApxHKMedications())
    if (![[m _apxName] isEqual:name]) [all addObject:[m _apxPlist]];  // said again it is changed
  [all addObject:p];
  d[@"medications"] = all;
  ApxStoreWrite(@"health", d);
  return nil;
}
HKSample *ApxHKDose(NSArray<NSString *> *words, NSDate * (^dateOf)(NSString *), NSString **problem) {
  NSMutableDictionary<NSString *, NSString *> *v = [NSMutableDictionary dictionary];
  NSString *name = named(words, v), *status = v[@"status"].lowercaseString ?: @"taken";
  HKUserAnnotatedMedication *of = nil;
  for (HKUserAnnotatedMedication *m in ApxHKMedications())
    if (name && (![[m _apxName] caseInsensitiveCompare:name] || ![m.nickname ?: @"" caseInsensitiveCompare:name])) of = m;
  NSNumber *known = @{
    @"notinteracted" : @(HKMedicationDoseEventLogStatusNotInteracted), @"notlogged" : @(HKMedicationDoseEventLogStatusNotLogged), @"notificationnotsent" : @(HKMedicationDoseEventLogStatusNotificationNotSent),
    @"skipped" : @(HKMedicationDoseEventLogStatusSkipped), @"snoozed" : @(HKMedicationDoseEventLogStatusSnoozed), @"taken" : @(HKMedicationDoseEventLogStatusTaken)
  }[status];
  double amount = 1, planned = 1;
  NSDate *scheduled = v[@"scheduled"] ? dateOf(v[@"scheduled"]) : nil;
  *problem = !of ? @"no medication has this name: `health medication NAME` adds one" : !known ? @"a status is taken, skipped, snoozed, notInteracted, notLogged or notificationNotSent"
             : (v[@"amount"] && !ApxNumber(v[@"amount"], &amount)) || (v[@"planned"] && !ApxNumber(v[@"planned"], &planned)) ? @"an amount is a number" : v[@"scheduled"] && !scheduled ? @"scheduled= takes a date" : nil;
  if (*problem) return nil;
  BOOL taken = known.integerValue == HKMedicationDoseEventLogStatusTaken;
  return [HKMedicationDoseEvent _apxOf:of status:known.integerValue dose:taken ? @(amount) : nil scheduled:scheduled of:scheduled ? @(planned) : nil unit:v[@"unit"] ? [HKUnit unitFromString:v[@"unit"]] : [HKUnit countUnit]];
}

// ---- Files with samples ----
@implementation HKAttachment
APX_HK_VALUE
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *p = [@{@"id" : _identifier.UUIDString, @"name" : _name, @"type" : _contentType.identifier, @"size" : @(_size), @"date" : _creationDate} mutableCopy];
  if (_metadata) p[@"metadata"] = ApxHKEncode(_metadata);
  return p;
}
+ (instancetype)_apxFromPlist:(NSDictionary *)p {
  HKAttachment *a = [self new];
  a->_identifier = text(p[@"id"]) ? [[NSUUID alloc] initWithUUIDString:p[@"id"]] : nil, a->_name = text(p[@"name"]), a->_contentType = text(p[@"type"]) ? [UTType typeWithIdentifier:p[@"type"]] : nil;
  a->_size = [kind(p[@"size"], NSNumber.class) integerValue], a->_creationDate = kind(p[@"date"], NSDate.class), a->_metadata = kind(p[@"metadata"], NSDictionary.class) ? ApxHKDecode(p[@"metadata"]) : nil;
  return a->_identifier && a->_name && a->_contentType && a->_creationDate ? a : nil;
}
@end
static NSString *fileOf(NSString *identifier) { return [NSHomeDirectory() stringByAppendingFormat:@"/Library/.apksim/health-files/%@", identifier]; }
// By the UUID of the sample. What belongs to one that is gone goes too.
static NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *attachments(void) {
  NSMutableDictionary *all = [ApxStoreRead(@"health-files") mutableCopy] ?: [NSMutableDictionary dictionary];
  NSUInteger before = all.count;
  for (NSString *sample in all.allKeys) {
    NSUUID *u = [[NSUUID alloc] initWithUUIDString:sample];
    if (u && ApxHKSampleOf(u) && kind(all[sample], NSArray.class)) continue;
    for (NSDictionary *p in kind(all[sample], NSArray.class)) {
      HKAttachment *a = kind(p, NSDictionary.class) ? [HKAttachment _apxFromPlist:p] : nil;
      if (a) [NSFileManager.defaultManager removeItemAtPath:fileOf(a.identifier.UUIDString) error:NULL];
    }
    [all removeObjectForKey:sample];
  }
  if (all.count != before) ApxStoreWrite(@"health-files", all);
  return all;
}
@implementation HKAttachmentStore
- (instancetype)initWithHealthStore:(HKHealthStore *)store { return [super init]; }
- (void)addAttachmentToObject:(HKObject *)object name:(NSString *)name contentType:(UTType *)type URL:(NSURL *)url metadata:(NSDictionary *)metadata
                   completion:(void (^)(HKAttachment *, NSError *))completion {
  later(^{
    NSString *problem = nil;
    HKSample *sample = ApxHKSampleOf(object.UUID);
    BOOL picture = [type conformsToType:UTTypeImage] && ![type conformsToType:UTTypeGIF];
    if (![sample isKindOfClass:HKVisionPrescription.class]) problem = @"Files can be attached only to a prescription that is in the store";
    else if (![sample.source isEqual:[HKSource defaultSource]]) problem = @"This app has not saved the object";  // UNDOCUMENTED
    else if (!name || !(picture || [type conformsToType:UTTypePDF])) problem = @"An attachment is a picture that does not move, or a PDF";
    else if (!url.isFileURL) problem = @"The URL of an attachment is that of a local file";
    @try {
      if (metadata) [[[HKVisionPrescription alloc] init] _apxSetDevice:nil metadata:metadata];  // refuses what a sample refuses
    } @catch (NSException *e) { problem = e.reason; }
    NSError *error = problem ? ApxHKError(HKErrorInvalidArgument, problem) : nil;
    HKAttachment *made = nil;
    if (!problem) @synchronized(HKAttachmentStore.class) {
      NSString *identifier = NSUUID.UUID.UUIDString, *file = fileOf(identifier);
      [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
      if ([NSFileManager.defaultManager copyItemAtPath:url.path toPath:file error:&error]) {
        NSMutableDictionary *p = [@{@"id" : identifier, @"name" : name, @"type" : type.identifier, @"date" : NSDate.date, @"size" : @([NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL].fileSize)} mutableCopy];
        if (metadata) p[@"metadata"] = ApxHKEncode(metadata);
        NSMutableDictionary *all = attachments();
        all[sample.UUID.UUIDString] = [all[sample.UUID.UUIDString] ?: @[] arrayByAddingObject:p];
        ApxStoreWrite(@"health-files", all);
        made = [HKAttachment _apxFromPlist:p];
      }
    }
    completion(made, made ? nil : error);
  });
}
- (void)getAttachmentsForObject:(HKObject *)object completion:(void (^)(NSArray<HKAttachment *> *, NSError *))completion {
  later(^{
    NSMutableArray *found = [NSMutableArray array];
    HKSample *sample = ApxHKSampleOf(object.UUID);
    BOOL mayRead = sample && ApxHKSamples(sample.sampleType, [HKQuery predicateForObjectWithUUID:object.UUID], 0).count;
    if (mayRead) @synchronized(HKAttachmentStore.class) {
      for (NSDictionary *p in attachments()[object.UUID.UUIDString]) {
        HKAttachment *a = kind(p, NSDictionary.class) ? [HKAttachment _apxFromPlist:p] : nil;
        if (a) [found addObject:a];
      }
    }
    completion(mayRead ? found : nil, mayRead ? nil : ApxHKError(HKErrorInvalidArgument, @"The object is not in the store"));
  });
}
- (NSProgress *)_apxRead:(HKAttachment *)a pieces:(NSUInteger)size into:(void (^)(NSData *, NSError *, BOOL done))handler {
  NSProgress *progress = [NSProgress progressWithTotalUnitCount:MAX(1, a.size)];
  progress.cancellable = YES;
  later(^{
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:fileOf(a.identifier.UUIDString)];
    if (!file) return handler(nil, ApxHKError(HKErrorInvalidArgument, @"The attachment is not in the store"), YES);
    for (NSInteger left = a.size;;) {
      if (progress.cancelled) return handler(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil], YES);
      NSData *d = [file readDataOfLength:size];
      left -= d.length;
      progress.completedUnitCount = a.size - left ?: 1;
      BOOL done = left <= 0 || !d.length;
      handler(d, nil, done);
      if (done) return;
    }
  });
  return progress;
}
- (NSProgress *)getDataForAttachment:(HKAttachment *)a completion:(void (^)(NSData *, NSError *))completion {
  return [self _apxRead:a pieces:MAX(1, a.size) into:^(NSData *d, NSError *e, BOOL done) { completion(d, e); }];
}
- (NSProgress *)streamDataForAttachment:(HKAttachment *)a dataHandler:(void (^)(NSData *, NSError *, BOOL))handler { return [self _apxRead:a pieces:1 << 16 into:handler]; }
- (void)removeAttachment:(HKAttachment *)a fromObject:(HKObject *)object completion:(void (^)(BOOL, NSError *))completion {
  later(^{
    BOOL found = NO;
    if ([ApxHKSampleOf(object.UUID).source isEqual:[HKSource defaultSource]]) @synchronized(HKAttachmentStore.class) {
      NSMutableDictionary *all = attachments();
      NSMutableArray *left = [NSMutableArray array];
      for (NSDictionary *p in all[object.UUID.UUIDString])
        if ([kind(p, NSDictionary.class)[@"id"] isEqual:a.identifier.UUIDString]) found = YES;
        else [left addObject:p];
      if (found) {
        [NSFileManager.defaultManager removeItemAtPath:fileOf(a.identifier.UUIDString) error:NULL];
        all[object.UUID.UUIDString] = left.count ? left : nil;
        ApxStoreWrite(@"health-files", all);
      }
    }
    completion(found, found ? nil : ApxHKError(HKErrorInvalidArgument, @"The object, which this app must have saved, has no such attachment"));
  });
}
@end

// ---- How hard a workout was ----
@implementation HKWorkoutEffortRelationship
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApx:(HKWorkout *)workout activity:(HKWorkoutActivity *)activity samples:(NSArray<HKSample *> *)samples {
  if ((self = [super init])) _workout = workout, _activity = activity, _samples = samples;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_workout forKey:@"workout"];
  [c encodeObject:_activity forKey:@"activity"];
  [c encodeObject:_samples forKey:@"samples"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  HKWorkout *w = [c decodeObjectOfClass:HKWorkout.class forKey:@"workout"];
  if (!w) return nil;
  return [self _initApx:w activity:[c decodeObjectOfClass:HKWorkoutActivity.class forKey:@"activity"]
                samples:[c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, HKSample.class, nil] forKey:@"samples"]];
}
@end

static BOOL isScore(HKSample *s) { return [s.sampleType.identifier isEqual:HKQuantityTypeIdentifierWorkoutEffortScore]; }
@implementation HKWorkoutEffortRelationshipQuery {
  NSUInteger _anchor;
  HKWorkoutEffortRelationshipQueryOptions _options;
  void (^_handler)(HKWorkoutEffortRelationshipQuery *, NSArray<HKWorkoutEffortRelationship *> *, HKQueryAnchor *, NSError *);
}
- (instancetype)initWithPredicate:(NSPredicate *)predicate anchor:(HKQueryAnchor *)anchor options:(HKWorkoutEffortRelationshipQueryOptions)options
                   resultsHandler:(void (^)(HKWorkoutEffortRelationshipQuery *, NSArray<HKWorkoutEffortRelationship *> *, HKQueryAnchor *, NSError *))handler {
  if ((self = [super _initApx:[HKObjectType workoutType] predicate:predicate])) _anchor = [anchor _apxValue], _options = options, _handler = [handler copy];
  return self;
}
// UNDOCUMENTED: the predicate is about the workout or one of the samples. The most relevant sample is the newest score that a person gave, or without one the newest estimate.
- (void)_apxStart {
  HKErrorCode code = ApxHKReadError([HKObjectType workoutType]);
  if (code) return _handler(self, nil, nil, ApxHKError(code, @"Authorization not determined"));
  NSUInteger now = ApxHKAnchor();
  NSMutableDictionary<NSString *, NSMutableArray<ApxHKEffort *> *> *groups = [NSMutableDictionary dictionary];
  NSMutableArray<NSString *> *order = [NSMutableArray array];
  for (ApxHKEffort *e in ApxHKEfforts()) {
    NSString *key = [e.workout stringByAppendingString:e.activity ?: @""];
    if (!groups[key]) groups[key] = [NSMutableArray array], [order addObject:key];
    [groups[key] addObject:e];
  }
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *key in order) {
    BOOL fresh = NO;
    NSMutableArray<HKSample *> *samples = [NSMutableArray array];
    for (ApxHKEffort *e in groups[key]) {
      fresh |= e.anchor > _anchor;
      NSUUID *u = [[NSUUID alloc] initWithUUIDString:e.sample];
      HKSample *s = e.on && u ? ApxHKSampleOf(u) : nil;
      if (s && ApxHKSamples(s.sampleType, [HKQuery predicateForObjectWithUUID:u], 0).count) [samples addObject:s];
    }
    ApxHKEffort *one = groups[key][0];
    NSUUID *u = [[NSUUID alloc] initWithUUIDString:one.workout];
    HKWorkout *w = u ? ApxHKSamples([HKObjectType workoutType], [HKQuery predicateForObjectWithUUID:u], 0).firstObject : nil;
    if (!w || !fresh || (!samples.count && !_anchor)) continue;  // with an anchor, one that has lost its last sample is news
    if (self.predicate && ![self.predicate evaluateWithObject:w] && ![samples filteredArrayUsingPredicate:self.predicate].count) continue;
    if (_options & HKWorkoutEffortRelationshipQueryOptionsMostRelevant && samples.count > 1) {
      HKSample *best = samples[0];
      for (HKSample *s in samples)
        if (isScore(s) != isScore(best) ? isScore(s) : [s.endDate compare:best.endDate] != NSOrderedAscending) best = s;
      samples = [@[ best ] mutableCopy];
    }
    HKWorkoutActivity *activity = nil;
    for (HKWorkoutActivity *a in w.workoutActivities) if ([a.UUID.UUIDString isEqual:one.activity]) activity = a;
    [out addObject:[[HKWorkoutEffortRelationship alloc] _initApx:w activity:activity samples:samples.count ? samples : nil]];
  }
  _handler(self, out, [HKQueryAnchor anchorFromValue:now], nil);
}
@end
@implementation HKHealthStore (HKEffort)
- (void)_apxRelate:(HKSample *)sample workout:(HKWorkout *)workout activity:(HKWorkoutActivity *)activity on:(BOOL)on completion:(void (^)(BOOL, NSError *))completion {
  later(^{
    NSError *error;
    BOOL ok = NO;
    if (!isScore(sample) && ![sample.sampleType.identifier isEqual:HKQuantityTypeIdentifierEstimatedWorkoutEffortScore]) error = ApxHKError(HKErrorInvalidArgument, @"The sample is no effort score");
    else if (ApxHKMayShare(@[ sample ], &error)) {
      // UNDOCUMENTED: a sample that is not in the store yet is saved with it.
      if (!on || ApxHKSampleOf(sample.UUID) || ApxHKSave(@[ sample ], [HKSourceRevision _apxMine], nil, &error)) ok = ApxHKRelate(sample, workout, activity, on, &error);
    }
    completion(ok, ok ? nil : error);
  });
}
- (void)relateWorkoutEffortSample:(HKSample *)sample withWorkout:(HKWorkout *)workout activity:(HKWorkoutActivity *)activity completion:(void (^)(BOOL, NSError *))completion {
  [self _apxRelate:sample workout:workout activity:activity on:YES completion:completion];
}
- (void)unrelateWorkoutEffortSample:(HKSample *)sample fromWorkout:(HKWorkout *)workout activity:(HKWorkoutActivity *)activity completion:(void (^)(BOOL, NSError *))completion {
  [self _apxRelate:sample workout:workout activity:activity on:NO completion:completion];
}
@end

// ---- Predicates ----
@implementation HKObject (ApxEffort)
- (id)_apxEffortWorkout {  // UNDOCUMENTED: what the key path of the relationship leads to
  for (ApxHKEffort *e in ApxHKEfforts()) {
    NSUUID *u = e.on && [e.sample isEqual:self.UUID.UUIDString] ? [[NSUUID alloc] initWithUUIDString:e.workout] : nil;
    if (u) return ApxHKSampleOf(u);
  }
  return nil;
}
@end
@implementation HKQuery (HKRecordPredicates)
static NSPredicate *of(Class class, BOOL (^test)(id object)) {
  return [NSPredicate predicateWithBlock:^BOOL(id object, id bindings) { return [object isKindOfClass:class] && test(object); }];
}
+ (NSPredicate *)predicateForClinicalRecordsWithFHIRResourceType:(HKFHIRResourceType)type {
  return of(HKClinicalRecord.class, ^(HKClinicalRecord *r) { return [r.FHIRResource.resourceType isEqual:type]; });
}
+ (NSPredicate *)predicateForClinicalRecordsFromSource:(HKSource *)source FHIRResourceType:(HKFHIRResourceType)type identifier:(NSString *)identifier {
  return of(HKClinicalRecord.class, ^(HKClinicalRecord *r) {
    return (BOOL)([r.source isEqual:source] && [r.FHIRResource.resourceType isEqual:type] && [r.FHIRResource.identifier isEqual:identifier]);
  });
}
+ (NSPredicate *)predicateForVerifiableClinicalRecordsWithRelevantDateWithinDateInterval:(NSDateInterval *)dates {
  return of(HKVerifiableClinicalRecord.class, ^(HKVerifiableClinicalRecord *r) { return [dates containsDate:r.relevantDate]; });
}
+ (NSPredicate *)predicateForMedicationDoseEventWithStatus:(HKMedicationDoseEventLogStatus)status { return [self predicateForMedicationDoseEventWithStatuses:[NSSet setWithObject:@(status)]]; }
+ (NSPredicate *)predicateForMedicationDoseEventWithStatuses:(NSSet<NSNumber *> *)statuses {
  return of(HKMedicationDoseEvent.class, ^(HKMedicationDoseEvent *e) { return [statuses containsObject:@(e.logStatus)]; });
}
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledDate:(NSDate *)date { return [self predicateForMedicationDoseEventWithScheduledDates:[NSSet setWithObject:date]]; }
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledDates:(NSSet<NSDate *> *)dates {
  return of(HKMedicationDoseEvent.class, ^(HKMedicationDoseEvent *e) { return (BOOL)(e.scheduledDate && [dates containsObject:e.scheduledDate]); });
}
+ (NSPredicate *)predicateForMedicationDoseEventWithScheduledStartDate:(NSDate *)start endDate:(NSDate *)end {
  return of(HKMedicationDoseEvent.class, ^(HKMedicationDoseEvent *e) {
    return (BOOL)(e.scheduledDate && (!start || [e.scheduledDate compare:start] != NSOrderedAscending) && (!end || [e.scheduledDate compare:end] == NSOrderedAscending));
  });
}
+ (NSPredicate *)predicateForMedicationDoseEventWithMedicationConceptIdentifier:(HKHealthConceptIdentifier *)identifier {
  return [self predicateForMedicationDoseEventWithMedicationConceptIdentifiers:[NSSet setWithObject:identifier]];
}
+ (NSPredicate *)predicateForMedicationDoseEventWithMedicationConceptIdentifiers:(NSSet<HKHealthConceptIdentifier *> *)identifiers {
  return of(HKMedicationDoseEvent.class, ^(HKMedicationDoseEvent *e) { return [identifiers containsObject:e.medicationConceptIdentifier]; });
}
+ (NSPredicate *)predicateForUserAnnotatedMedicationsWithIsArchived:(BOOL)archived {
  return of(HKUserAnnotatedMedication.class, ^(HKUserAnnotatedMedication *m) { return (BOOL)(m.isArchived == archived); });
}
+ (NSPredicate *)predicateForUserAnnotatedMedicationsWithHasSchedule:(BOOL)schedule {
  return of(HKUserAnnotatedMedication.class, ^(HKUserAnnotatedMedication *m) { return (BOOL)(m.hasSchedule == schedule); });
}
+ (NSPredicate *)predicateForWorkoutEffortSamplesRelatedToWorkout:(HKWorkout *)workout activity:(HKWorkoutActivity *)activity {
  NSString *in = workout.UUID.UUIDString, *part = activity.UUID.UUIDString;
  return of(HKSample.class, ^(HKSample *s) {
    NSString *mine = s.UUID.UUIDString;
    for (ApxHKEffort *e in ApxHKEfforts())
      if (e.on && [e.sample isEqual:mine] && [e.workout isEqual:in] && (e.activity == part || [e.activity isEqual:part])) return YES;
    return NO;
  });
}
@end
