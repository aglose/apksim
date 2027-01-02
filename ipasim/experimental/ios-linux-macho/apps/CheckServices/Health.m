#import "Check.h"
#import <HealthKit/HealthKit.h>
#import <HealthKitUI/HealthKitUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static HKHealthStore *store;
static NSArray *samplesOf(HKSampleType *type) {
  __block NSArray *found;
  [store executeQuery:[[HKSampleQuery alloc] initWithSampleType:type predicate:nil limit:0 sortDescriptors:nil
                                                 resultsHandler:^(HKSampleQuery *q, NSArray *results, NSError *e) { found = results ?: @[]; }]];
  waits(^{ return (BOOL)(found != nil); });
  return found;
}
static BOOL saves(HKObject *object) {
  __block int done = 0;
  [store saveObject:object withCompletion:^(BOOL ok, NSError *e) { done = ok ? 1 : -1; if (e) NSLog(@"saving: %@", e); }];
  waits(^{ return (BOOL)(done != 0); });
  return done == 1;
}
static BOOL raises(void (^block)(void)) {
  @try { block(); } @catch (NSException *e) { return YES; }
  return NO;
}
#define Q(u, v) [HKQuantity quantityWithUnit:(u) doubleValue:(v)]

static void heartbeats(void) {
  NSDate *start = [NSDate dateWithTimeIntervalSinceNow:-60];
  HKHeartbeatSeriesBuilder *b = [[HKHeartbeatSeriesBuilder alloc] initWithHealthStore:store device:nil startDate:start];
  __block int added = 0, refused = 0;
  double at[] = {.5, 1.25, 3};
  for (int i = 0; i < 3; i++) [b addHeartbeatWithTimeIntervalSinceSeriesStartDate:at[i] precededByGap:i == 2 completion:^(BOOL ok, NSError *e) { added += ok; }];
  [b addHeartbeatWithTimeIntervalSinceSeriesStartDate:2 precededByGap:NO completion:^(BOOL ok, NSError *e) { refused = !ok && e; }];
  CHECK(waits(^{ return (BOOL)(added == 3 && refused); }));
  __block NSInteger bad = 0;
  [b addMetadata:@{@"key" : NSNull.null} completion:^(BOOL ok, NSError *e) { bad = ok ? -1 : e.code; }];  // or the whole series would be lost at its end
  CHECK(waits(^{ return (BOOL)(bad != 0); }) && bad == HKErrorInvalidArgument);
  __block int both = 0;  // a version and what it is of, one after the other
  [b addMetadata:@{HKMetadataKeySyncVersion : @1} completion:^(BOOL ok, NSError *e) { both += ok; }];
  [b addMetadata:@{HKMetadataKeySyncIdentifier : @"beats"} completion:^(BOOL ok, NSError *e) { both += ok ? 1 : 10; }];
  CHECK(waits(^{ return (BOOL)(both >= 2); }) && both == 2);
  __block HKHeartbeatSeriesSample *made;
  [b finishSeriesWithCompletion:^(HKHeartbeatSeriesSample *s, NSError *e) { made = s; }];
  NEED(waits(^{ return (BOOL)(made != nil); }));
  CHECK(made.count == 3);
  NEAR([made.endDate timeIntervalSinceDate:start], 3, .001);
  HKHeartbeatSeriesSample *kept = [samplesOf([HKSeriesType heartbeatSeriesType]) firstObject];
  SAME(kept.UUID, made.UUID);
  SAME(kept.metadata[HKMetadataKeySyncIdentifier], @"beats");
  NSMutableArray *beats = [NSMutableArray array];
  __block BOOL over = NO;
  [store executeQuery:[[HKHeartbeatSeriesQuery alloc] initWithHeartbeatSeries:kept dataHandler:^(HKHeartbeatSeriesQuery *q, NSTimeInterval t, BOOL gap, BOOL done, NSError *e) {
    [beats addObject:@[ @(t), @(gap) ]];
    if (done) over = YES;
  }]];
  CHECK(waits(^{ return over; }));
  SAME(beats, (@[ @[ @.5, @NO ], @[ @1.25, @NO ], @[ @3, @YES ] ]));
}
static void electrocardiogram(void) {
  PLEASE(@"health ecg 75 %ld", (long)HKElectrocardiogramClassificationSinusRhythm);
  CHECK(waits(^{ return (BOOL)([samplesOf([HKObjectType electrocardiogramType]) count] == 1); }));
  HKElectrocardiogram *ecg = [samplesOf([HKObjectType electrocardiogramType]) firstObject];
  NEED([ecg isKindOfClass:[HKElectrocardiogram class]]);
  CHECK(ecg.classification == HKElectrocardiogramClassificationSinusRhythm);
  NEAR([ecg.averageHeartRate doubleValueForUnit:[HKUnit unitFromString:@"count/min"]], 75, 0);
  double hertz = [ecg.samplingFrequency doubleValueForUnit:[HKUnit hertzUnit]];
  NEAR(ecg.numberOfVoltageMeasurements, hertz * [ecg.endDate timeIntervalSinceDate:ecg.startDate], 1);
  __block NSInteger n = 0, peaks = 0;
  __block double last = 0, high = 0;
  __block BOOL over = NO, above = NO;
  [store executeQuery:[[HKElectrocardiogramQuery alloc] initWithElectrocardiogram:ecg
                                                                     dataHandler:^(HKElectrocardiogramQuery *q, HKElectrocardiogramVoltageMeasurement *m, BOOL done, NSError *e) {
    if (done) { over = YES; return; }
    double v = [[m quantityForLead:HKElectrocardiogramLeadAppleWatchSimilarToLeadI] doubleValueForUnit:[HKUnit voltUnit]];
    if (v > .0006 && !above) peaks++;
    above = v > .0006, high = MAX(high, v), last = m.timeSinceSampleStart, n++;
  }]];
  CHECK(waits(^{ return over; }));
  CHECK(n == ecg.numberOfVoltageMeasurements);
  NEAR(peaks, 37, 1);  // half a minute at 75
  NEAR(last, 30, .01);
  NEAR(high, .001, .0003);
}
static void moods(void) {
  NSDate *now = [NSDate date];
  SAME(HKStateOfMindValenceClassificationForValence(-1), @(HKStateOfMindValenceClassificationVeryUnpleasant));
  SAME(HKStateOfMindValenceClassificationForValence(0), @(HKStateOfMindValenceClassificationNeutral));
  SAME(HKStateOfMindValenceClassificationForValence(1), @(HKStateOfMindValenceClassificationVeryPleasant));
  SAME(HKStateOfMindValenceClassificationForValence(1.5), nil);
  HKStateOfMind *mood = [HKStateOfMind stateOfMindWithDate:now kind:HKStateOfMindKindDailyMood valence:.8 labels:@[ @(HKStateOfMindLabelHappy) ]
                                              associations:@[ @(HKStateOfMindAssociationFriends) ]];
  CHECK(saves(mood));
  HKStateOfMind *kept = [samplesOf([HKObjectType stateOfMindType]) firstObject];
  NEED([kept isKindOfClass:[HKStateOfMind class]]);
  CHECK(kept.kind == HKStateOfMindKindDailyMood);
  NEAR(kept.valence, .8, 0);
  SAME(kept.labels, @[ @(HKStateOfMindLabelHappy) ]);
  SAME(kept.associations, @[ @(HKStateOfMindAssociationFriends) ]);
  CHECK(kept.valenceClassification == HKStateOfMindValenceClassificationVeryPleasant);
  CHECK(raises(^{ [HKStateOfMind stateOfMindWithDate:now kind:HKStateOfMindKindDailyMood valence:2 labels:@[] associations:@[]]; }));
  CHECK(raises(^{ [HKStateOfMind stateOfMindWithDate:now kind:HKStateOfMindKindDailyMood valence:0 labels:@[ @999 ] associations:@[]]; }));

  HKGAD7Assessment *gad = [HKGAD7Assessment assessmentWithDate:now answers:@[ @1, @2, @3, @0, @1, @2, @1 ]];
  CHECK(gad.score == 10 && gad.risk == HKGAD7AssessmentRiskModerate);
  CHECK(raises(^{ [HKGAD7Assessment assessmentWithDate:now answers:@[ @1 ]]; }));
  HKPHQ9Assessment *phq = [HKPHQ9Assessment assessmentWithDate:now answers:@[ @3, @3, @3, @3, @3, @1, @0, @0, @(HKPHQ9AssessmentAnswerPreferNotToAnswer) ]];
  CHECK(phq.score == 16 && phq.risk == HKPHQ9AssessmentRiskModeratelySevere);
  CHECK(saves(gad) && saves(phq));
  HKPHQ9Assessment *back = [samplesOf([HKObjectType scoredAssessmentTypeForIdentifier:HKScoredAssessmentTypeIdentifierPHQ9]) firstObject];
  SAME(back.answers, phq.answers);
}
static void hearing(void) {
  HKUnit *hz = [HKUnit hertzUnit], *db = [HKUnit decibelHearingLevelUnit];
  NSError *error;
  SAME([HKAudiogramSensitivityPoint sensitivityPointWithFrequency:Q(db, 1) leftEarSensitivity:Q(db, 1) rightEarSensitivity:nil error:&error], nil);
  CHECK(error.code == HKErrorInvalidArgument);
  HKAudiogramSensitivityPoint *a = [HKAudiogramSensitivityPoint sensitivityPointWithFrequency:Q(hz, 1000) leftEarSensitivity:Q(db, 10) rightEarSensitivity:Q(db, 15) error:NULL];
  HKAudiogramSensitivityPointClampingRange *range = [HKAudiogramSensitivityPointClampingRange clampingRangeWithLowerBound:nil upperBound:@80 error:NULL];
  HKAudiogramSensitivityTest *test = [[HKAudiogramSensitivityTest alloc] initWithSensitivity:Q(db, 80) type:HKAudiogramConductionTypeAir masked:YES
                                                                                       side:HKAudiogramSensitivityTestSideRight clampingRange:range error:NULL];
  HKAudiogramSensitivityPoint *b = [HKAudiogramSensitivityPoint sensitivityPointWithFrequency:Q(hz, 500) tests:@[ test ] error:NULL];
  NSDate *now = [NSDate date];
  CHECK(saves([HKAudiogramSample audiogramSampleWithSensitivityPoints:@[ a, b ] startDate:now endDate:now metadata:nil]));
  HKAudiogramSample *kept = [samplesOf([HKObjectType audiogramSampleType]) firstObject];
  NEED(kept.sensitivityPoints.count == 2);
  HKAudiogramSensitivityPoint *low = kept.sensitivityPoints[0];
  NEAR([low.frequency doubleValueForUnit:hz], 500, 0);
  SAME(low.leftEarSensitivity, nil);
  NEAR([low.rightEarSensitivity doubleValueForUnit:db], 80, 0);
  CHECK(low.tests.firstObject.masked);
  NEAR([low.tests.firstObject.clampingRange.upperBound doubleValueForUnit:db], 80, 0);
  NEAR([kept.sensitivityPoints[1].leftEarSensitivity doubleValueForUnit:db], 10, 0);
}
static void eyes(void) {
  HKUnit *d = [HKUnit diopterUnit], *deg = [HKUnit degreeAngleUnit], *pd = [HKUnit prismDiopterUnit], *mm = [HKUnit unitFromString:@"mm"];
  HKVisionPrism *up = [[HKVisionPrism alloc] initWithAmount:Q(pd, 2) angle:Q(deg, 90) eye:HKVisionEyeRight];
  CHECK(up.verticalBase == HKPrismBaseUp && up.horizontalBase == HKPrismBaseNone);
  NEAR([up.verticalAmount doubleValueForUnit:pd], 2, 1e-9);
  HKVisionPrism *in = [[HKVisionPrism alloc] initWithVerticalAmount:Q(pd, 3) verticalBase:HKPrismBaseDown horizontalAmount:Q(pd, 4) horizontalBase:HKPrismBaseIn eye:HKVisionEyeLeft];
  NEAR([in.amount doubleValueForUnit:pd], 5, 1e-9);
  NEAR([in.angle doubleValueForUnit:deg], 180 + atan2(3, 4) * 180 / M_PI, 1e-6);
  HKGlassesLensSpecification *right = [[HKGlassesLensSpecification alloc] initWithSphere:Q(d, -1.25) cylinder:Q(d, .5) axis:Q(deg, 90) addPower:nil vertexDistance:Q(mm, 12)
                                                                                  prism:up farPupillaryDistance:Q(mm, 31) nearPupillaryDistance:nil];
  CHECK(raises(^{ (void)[[HKGlassesLensSpecification alloc] initWithSphere:Q(mm, 1) cylinder:nil axis:nil addPower:nil vertexDistance:nil prism:nil
                                                       farPupillaryDistance:nil nearPupillaryDistance:nil]; }));
  NSDate *now = [NSDate date], *later = [now dateByAddingTimeInterval:86400];
  HKGlassesPrescription *glasses = [HKGlassesPrescription prescriptionWithRightEyeSpecification:right leftEyeSpecification:nil dateIssued:now expirationDate:later
                                                                                        device:nil metadata:nil];
  HKContactsLensSpecification *lens = [[HKContactsLensSpecification alloc] initWithSphere:Q(d, -2) cylinder:nil axis:nil addPower:nil baseCurve:Q(mm, 8.6) diameter:Q(mm, 14.2)];
  HKContactsPrescription *contacts = [HKContactsPrescription prescriptionWithRightEyeSpecification:nil leftEyeSpecification:lens brand:@"Clear"
                                                                                        dateIssued:[now dateByAddingTimeInterval:1] expirationDate:nil device:nil metadata:nil];
  CHECK(saves(glasses) && saves(contacts));
  NSArray<HKVisionPrescription *> *all = samplesOf([HKObjectType visionPrescriptionType]);
  NEED(all.count == 2);
  HKGlassesPrescription *g = (id)([all[0] isKindOfClass:[HKGlassesPrescription class]] ? all[0] : all[1]);
  HKContactsPrescription *c = (id)(g == all[0] ? all[1] : all[0]);
  CHECK(g.prescriptionType == HKVisionPrescriptionTypeGlasses && c.prescriptionType == HKVisionPrescriptionTypeContacts);
  NEAR([g.rightEye.sphere doubleValueForUnit:d], -1.25, 0);
  NEAR([g.rightEye.prism.amount doubleValueForUnit:pd], 2, 1e-9);
  NEAR([g.expirationDate timeIntervalSinceDate:later], 0, .001);
  SAME(g.leftEye, nil);
  SAME(c.brand, @"Clear");
  NEAR([c.leftEye.diameter doubleValueForUnit:mm], 14.2, 1e-9);
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:right requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:[HKGlassesLensSpecification class] fromData:data error:NULL], right);
}
static void records(void) {
  HKClinicalType *shots = [HKObjectType clinicalTypeForIdentifier:HKClinicalTypeIdentifierImmunizationRecord];
  CHECK(!store.supportsHealthRecords);
  CHECK(raises(^{ [store requestAuthorizationToShareTypes:[NSSet setWithObject:shots] readTypes:nil completion:^(BOOL ok, NSError *e) {}]; }));  // they are only read
  __block BOOL asked = NO;
  [store requestAuthorizationToShareTypes:nil readTypes:[NSSet setWithObject:shots] completion:^(BOOL ok, NSError *e) { asked = ok; }];
  CHECK(waits(^{ return asked; }));
  PLEASE(@"health record {\"resourceType\": \"Immunization\", \"id\": \"shot-1\", \"vaccineCode\": {\"coding\": [{\"display\": \"Flu,  seasonal\"}]}}");
  PLEASE(@"health record dstu2 {\"resourceType\": \"Observation\", \"id\": \"o1\", \"code\": {\"text\": \"Pulse\"}, \"category\": {\"coding\": [{\"code\": \"vital-signs\"}]}}");
  CHECK(waits(^{ return (BOOL)([samplesOf([HKObjectType clinicalTypeForIdentifier:HKClinicalTypeIdentifierVitalSignRecord]) count] == 1); }));
  HKClinicalRecord *shot = [samplesOf(shots) firstObject];
  NEED([shot isKindOfClass:[HKClinicalRecord class]]);
  SAME(shot.displayName, @"Flu,  seasonal");
  SAME(shot.clinicalType, shots);
  SAME(shot.FHIRResource.resourceType, HKFHIRResourceTypeImmunization);
  SAME(shot.FHIRResource.identifier, @"shot-1");
  SAME(shot.FHIRResource.FHIRVersion.FHIRRelease, HKFHIRReleaseR4);
  SAME([NSJSONSerialization JSONObjectWithData:shot.FHIRResource.data options:0 error:NULL][@"id"], @"shot-1");
  HKClinicalRecord *pulse = [samplesOf([HKObjectType clinicalTypeForIdentifier:HKClinicalTypeIdentifierVitalSignRecord]) firstObject];
  SAME(pulse.FHIRResource.FHIRVersion, [HKFHIRVersion primaryDSTU2Version]);
  CHECK(store.supportsHealthRecords);
  CHECK([[HKQuery predicateForClinicalRecordsWithFHIRResourceType:HKFHIRResourceTypeImmunization] evaluateWithObject:shot]);
  CHECK(![[HKQuery predicateForClinicalRecordsWithFHIRResourceType:HKFHIRResourceTypeImmunization] evaluateWithObject:pulse]);
  CHECK([[HKQuery predicateForClinicalRecordsFromSource:shot.sourceRevision.source FHIRResourceType:HKFHIRResourceTypeImmunization identifier:@"shot-1"] evaluateWithObject:shot]);
  CHECK([[NSPredicate predicateWithFormat:@"%K == %@", HKPredicateKeyPathClinicalRecordFHIRResourceIdentifier, @"shot-1"] evaluateWithObject:shot]);
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:shot requiringSecureCoding:YES error:NULL];
  SAME([[NSKeyedUnarchiver unarchivedObjectOfClass:[HKClinicalRecord class] fromData:data error:NULL] FHIRResource], shot.FHIRResource);
  NSError *error;
  SAME([HKFHIRVersion versionFromVersionString:@"4.0" error:&error], nil);
  CHECK(error.code == HKErrorInvalidArgument);
  SAME([HKFHIRVersion versionFromVersionString:@"4.0.1" error:NULL], [HKFHIRVersion primaryR4Version]);
  __block NSInteger code = 0;
  [store executeQuery:[[HKVerifiableClinicalRecordQuery alloc] initWithRecordTypes:@[ HKVerifiableClinicalRecordCredentialTypeCOVID19 ] predicate:nil
                                                                     resultsHandler:^(HKVerifiableClinicalRecordQuery *q, NSArray *found, NSError *e) { code = e.code; }]];
  CHECK(waits(^{ return (BOOL)(code != 0); }) && code == HKErrorAuthorizationDenied);
}
static NSArray<HKUserAnnotatedMedication *> *medications(NSPredicate *p, NSUInteger limit) {
  NSMutableArray *all = [NSMutableArray array];
  __block BOOL over = NO;
  [store executeQuery:[[HKUserAnnotatedMedicationQuery alloc] initWithPredicate:p limit:limit resultsHandler:^(HKUserAnnotatedMedicationQuery *q, HKUserAnnotatedMedication *m, BOOL done, NSError *e) {
    if (m) [all addObject:m];
    if (done) over = YES;
  }]];
  CHECK(waits(^{ return over; }));
  return all;
}
static int asksFor(HKObjectType *type, NSPredicate *p, NSString *tap, NSString *then) {  // 1, or minus the code of the error
  __block int answer = 0;
  [store requestPerObjectReadAuthorizationForType:type predicate:p completion:^(BOOL ok, NSError *e) { answer = ok ? 1 : -(int)e.code; }];
  if (tap) PLEASE(@"tap-text %@", tap);
  if (then) PLEASE(@"tap-text %@", then);
  waits(^{ return (BOOL)(answer != 0); });
  return answer;
}
static void medication(void) {
  HKObjectType *type = [HKObjectType userAnnotatedMedicationType];
  CHECK(type.requiresPerObjectAuthorization);
  PLEASE(@"health medication Ibuprofen 200 mg form=tablet nickname=Ibu code=urn:codes|5640 schedule=1");
  PLEASE(@"health medication Fern Cream form=cream archived=1");
  PLEASE(@"health dose Ibu status=taken amount=2 scheduled=2024-05-01T08:00:00Z planned=1");
  PLEASE(@"health dose Fern Cream status=skipped");
  CHECK(waits(^{ return (BOOL)([samplesOf([HKObjectType medicationDoseEventType]) count] == 2); }));  // all is allowed so far
  PLEASE(@"permission reset health");
  CHECK(waits(^{ return (BOOL)([store authorizationStatusForType:[HKObjectType stateOfMindType]] == HKAuthorizationStatusNotDetermined); }));
  CHECK(asksFor([HKObjectType stateOfMindType], nil, nil, nil) == -HKErrorInvalidArgument);
  __block NSInteger code = 0;
  [store requestAuthorizationToShareTypes:nil readTypes:[NSSet setWithObject:type] completion:^(BOOL ok, NSError *e) { code = e.code; }];
  CHECK(waits(^{ return (BOOL)(code != 0); }) && code == HKErrorInvalidArgument);  // one by one, or not at all
  CHECK(asksFor(type, nil, @"Don’t Allow", nil) == -HKErrorUserCanceled);
  CHECK(medications(nil, 0).count == 0);
  CHECK(asksFor(type, [HKQuery predicateForUserAnnotatedMedicationsWithHasSchedule:YES], @"Turn On All", @"Allow") == 1);
  NSArray<HKUserAnnotatedMedication *> *some = medications(nil, 0);
  NEED(some.count == 1);  // the cream was not in the question
  HKUserAnnotatedMedication *ibu = some[0];
  SAME(ibu.nickname, @"Ibu");
  CHECK(ibu.hasSchedule && !ibu.isArchived);
  SAME(ibu.medication.displayText, @"Ibuprofen 200 mg");
  SAME(ibu.medication.generalForm, HKMedicationGeneralFormTablet);
  SAME(ibu.medication.identifier.domain, HKHealthConceptDomainMedication);
  SAME(ibu.medication.relatedCodings, [NSSet setWithObject:[[HKClinicalCoding alloc] initWithSystem:@"urn:codes" version:nil code:@"5640"]]);
  NSArray<HKMedicationDoseEvent *> *doses = samplesOf([HKObjectType medicationDoseEventType]);
  NEED(doses.count == 1);  // its own
  HKMedicationDoseEvent *dose = doses[0];
  SAME(dose.medicationConceptIdentifier, ibu.medication.identifier);
  CHECK(dose.logStatus == HKMedicationDoseEventLogStatusTaken && dose.scheduleType == HKMedicationDoseEventScheduleTypeSchedule);
  SAME(dose.doseQuantity, @2);
  SAME(dose.scheduledDoseQuantity, @1);
  SAME(dose.unit, [HKUnit countUnit]);
  NSDate *morning = [NSDate dateWithTimeIntervalSince1970:1714550400];
  SAME(dose.scheduledDate, morning);
  CHECK([[HKQuery predicateForMedicationDoseEventWithStatus:HKMedicationDoseEventLogStatusTaken] evaluateWithObject:dose]);
  CHECK(![[HKQuery predicateForMedicationDoseEventWithStatuses:[NSSet setWithObject:@(HKMedicationDoseEventLogStatusSkipped)]] evaluateWithObject:dose]);
  CHECK([[HKQuery predicateForMedicationDoseEventWithScheduledDate:morning] evaluateWithObject:dose]);
  CHECK(![[HKQuery predicateForMedicationDoseEventWithScheduledStartDate:nil endDate:morning] evaluateWithObject:dose]);
  CHECK([[HKQuery predicateForMedicationDoseEventWithMedicationConceptIdentifier:ibu.medication.identifier] evaluateWithObject:dose]);
  PLEASE(@"permission grant health");
  CHECK(waits(^{ return (BOOL)(medications(nil, 0).count == 2); }));
  CHECK(medications(nil, 1).count == 1);
  SAME([medications([HKQuery predicateForUserAnnotatedMedicationsWithIsArchived:YES], 0) valueForKeyPath:@"medication.displayText"], @[ @"Fern Cream" ]);
}
static void attachments(void) {
  HKAttachmentStore *files = [[HKAttachmentStore alloc] initWithHealthStore:store];
  HKGlassesPrescription *own = [samplesOf([HKObjectType visionPrescriptionType]) firstObject];
  NEED(own);
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"scan.pdf"]];
  NSMutableData *pages = [NSMutableData dataWithLength:150000];
  memset(pages.mutableBytes, 'x', pages.length);
  [pages writeToURL:url atomically:YES];
  __block HKAttachment *made;
  __block NSError *error;
  void (^add)(HKObject *, UTType *, NSDictionary *) = ^(HKObject *to, UTType *type, NSDictionary *metadata) {
    __block BOOL over = NO;
    [files addAttachmentToObject:to name:@"Scan" contentType:type URL:url metadata:metadata completion:^(HKAttachment *a, NSError *e) { made = a, error = e, over = YES; }];
    CHECK(waits(^{ return over; }));
  };
  add(own, UTTypeGIF, nil);
  CHECK(!made && error.code == HKErrorInvalidArgument);
  add([samplesOf([HKObjectType stateOfMindType]) firstObject], UTTypePDF, nil);
  CHECK(!made && error.code == HKErrorInvalidArgument);
  add(own, UTTypePDF, @{@"page" : NSNull.null});
  CHECK(!made && error.code == HKErrorInvalidArgument);
  add(own, UTTypePDF, @{@"page" : @1});
  NEED(made);
  CHECK(made.size == 150000);
  SAME(made.contentType, UTTypePDF);
  SAME(made.metadata, @{@"page" : @1});
  __block NSArray<HKAttachment *> *all;
  void (^list)(void) = ^{
    all = nil;
    [files getAttachmentsForObject:own completion:^(NSArray<HKAttachment *> *found, NSError *e) { all = found ?: @[]; }];
    CHECK(waits(^{ return (BOOL)(all != nil); }));
  };
  list();
  SAME(all, @[ made ]);
  __block NSData *read;
  NSProgress *progress = [files getDataForAttachment:made completion:^(NSData *d, NSError *e) { read = d; }];
  CHECK(waits(^{ return (BOOL)(read != nil); }));
  SAME(read, pages);
  CHECK(progress.fractionCompleted == 1);
  NSMutableData *joined = [NSMutableData data];
  __block int pieces = 0;
  __block BOOL over = NO;
  [files streamDataForAttachment:made dataHandler:^(NSData *d, NSError *e, BOOL done) {
    [joined appendData:d], pieces++;
    if (done) over = YES;
  }];
  CHECK(waits(^{ return over; }) && pieces > 1);
  SAME(joined, pages);
  __block int removed = 0;
  [files removeAttachment:made fromObject:own completion:^(BOOL ok, NSError *e) { removed = ok ? 1 : -1; }];
  CHECK(waits(^{ return (BOOL)(removed != 0); }) && removed == 1);
  list();
  CHECK(all.count == 0);
  __block NSInteger code = 0;
  [files getDataForAttachment:made completion:^(NSData *d, NSError *e) { code = e.code; }];
  CHECK(waits(^{ return (BOOL)(code != 0); }));
}
static void efforts(void) {
  HKQuantityType *score = [HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierWorkoutEffortScore], *guess = [HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierEstimatedWorkoutEffortScore];
  HKUnit *points = [HKUnit unitFromString:@"appleEffortScore"];
  NSDate *now = [NSDate date], *before = [now dateByAddingTimeInterval:-600];
  HKWorkout *run = [HKWorkout workoutWithActivityType:HKWorkoutActivityTypeRunning startDate:before endDate:now];
  HKQuantitySample *hard = [HKQuantitySample quantitySampleWithType:score quantity:Q(points, 7) startDate:before endDate:now];
  HKQuantitySample *guessed = [HKQuantitySample quantitySampleWithType:guess quantity:Q(points, 5) startDate:before endDate:now];
  CHECK(saves(run) && saves(guessed));
  int (^relate)(HKSample *, BOOL) = ^(HKSample *s, BOOL on) {
    __block int done = 0;
    void (^end)(BOOL, NSError *) = ^(BOOL ok, NSError *e) { done = ok ? 1 : -(int)e.code; };
    if (on) [store relateWorkoutEffortSample:s withWorkout:run activity:nil completion:end];
    else [store unrelateWorkoutEffortSample:s fromWorkout:run activity:nil completion:end];
    waits(^{ return (BOOL)(done != 0); });
    return done;
  };
  __block HKQueryAnchor *anchor;
  NSArray<HKWorkoutEffortRelationship *> * (^ask)(HKQueryAnchor *, HKWorkoutEffortRelationshipQueryOptions) = ^(HKQueryAnchor *from, HKWorkoutEffortRelationshipQueryOptions options) {
    __block NSArray<HKWorkoutEffortRelationship *> *found;
    [store executeQuery:[[HKWorkoutEffortRelationshipQuery alloc] initWithPredicate:nil anchor:from options:options
        resultsHandler:^(HKWorkoutEffortRelationshipQuery *q, NSArray<HKWorkoutEffortRelationship *> *all, HKQueryAnchor *a, NSError *e) { anchor = a, found = all ?: @[]; }]];
    waits(^{ return (BOOL)(found != nil); });
    return found;
  };
  CHECK(relate([samplesOf([HKObjectType stateOfMindType]) firstObject], YES) == -HKErrorInvalidArgument);
  CHECK(relate(guessed, YES) == 1 && relate(hard, YES) == 1);
  NSArray<HKWorkoutEffortRelationship *> *all = ask(nil, HKWorkoutEffortRelationshipQueryOptionsDefault);
  NEED(all.count == 1);
  SAME(all[0].workout.UUID, run.UUID);
  SAME(all[0].activity, nil);
  CHECK(all[0].samples.count == 2);
  HKQueryAnchor *first = anchor;
  SAME([ask(nil, HKWorkoutEffortRelationshipQueryOptionsMostRelevant).firstObject.samples valueForKey:@"UUID"], @[ hard.UUID ]);  // what a person said before what was guessed
  CHECK(ask(first, 0).count == 0);
  __block NSArray *of;
  [store executeQuery:[[HKSampleQuery alloc] initWithSampleType:score predicate:[HKQuery predicateForWorkoutEffortSamplesRelatedToWorkout:run activity:nil] limit:0 sortDescriptors:nil
                                                 resultsHandler:^(HKSampleQuery *q, NSArray *results, NSError *e) { of = results ?: @[]; }]];
  CHECK(waits(^{ return (BOOL)(of != nil); }));
  SAME([of valueForKey:@"UUID"], @[ hard.UUID ]);
  CHECK(relate(hard, NO) == 1);
  CHECK(relate(hard, NO) == -HKErrorInvalidArgument);
  SAME([ask(first, 0).firstObject.samples valueForKey:@"UUID"], @[ guessed.UUID ]);
}
static BOOL colored(UIView *view, CGPoint at, int channel) {  // whether that one is much brighter than half
  uint8_t p[4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(space);
  CGContextTranslateCTM(c, -at.x, -at.y);
  [view.layer renderInContext:c];
  CGContextRelease(c);
  return p[channel] > 200;
}
static void rings(void) {
  HKActivitySummary *day = [HKActivitySummary new];
  day.activeEnergyBurned = Q([HKUnit kilocalorieUnit], 200), day.activeEnergyBurnedGoal = Q([HKUnit kilocalorieUnit], 400);
  day.appleExerciseTime = Q([HKUnit minuteUnit], 60), day.appleExerciseTimeGoal = Q([HKUnit minuteUnit], 30);
  day.appleStandHours = Q([HKUnit countUnit], 0), day.appleStandHoursGoal = Q([HKUnit countUnit], 12);
  HKActivityRingView *view = [[HKActivityRingView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
  view.activitySummary = day;
  [view layoutIfNeeded];
  SAME(view.activitySummary, day);
  CHECK(colored(view, CGPointMake(188, 100), 0));   // half of the outer ring: the right side
  CHECK(!colored(view, CGPointMake(12, 100), 0));
  CHECK(colored(view, CGPointMake(163, 100), 1));   // all of the middle one
  CHECK(colored(view, CGPointMake(37, 100), 1));
  CHECK(!colored(view, CGPointMake(138, 100), 2));  // and none of the inner one
  NSKeyedArchiver *archive = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
  [view encodeWithCoder:archive];
  HKActivityRingView *unpacked = [[HKActivityRingView alloc] initWithCoder:[[NSKeyedUnarchiver alloc] initForReadingFromData:archive.encodedData error:NULL]];
  unpacked.frame = view.frame;
  unpacked.activitySummary = day;
  [unpacked layoutIfNeeded];
  CHECK(colored(unpacked, CGPointMake(188, 100), 0));
}
void checkHealth(void) {
  store = [HKHealthStore new];
  __block BOOL asked = NO;
  NSSet *types = [NSSet setWithArray:@[ [HKSeriesType heartbeatSeriesType], [HKObjectType stateOfMindType], [HKObjectType audiogramSampleType],
                                        [HKObjectType scoredAssessmentTypeForIdentifier:HKScoredAssessmentTypeIdentifierGAD7],
                                        [HKObjectType scoredAssessmentTypeForIdentifier:HKScoredAssessmentTypeIdentifierPHQ9], [HKObjectType workoutType],
                                        [HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierWorkoutEffortScore],
                                        [HKObjectType quantityTypeForIdentifier:HKQuantityTypeIdentifierEstimatedWorkoutEffortScore] ]];
  [store requestAuthorizationToShareTypes:types readTypes:[types setByAddingObject:[HKObjectType electrocardiogramType]] completion:^(BOOL ok, NSError *e) { asked = YES; }];
  NEED(waits(^{ return asked; }));
  heartbeats();
  electrocardiogram();
  moods();
  hearing();
  eyes();
  records();
  attachments();
  efforts();
  medication();
  rings();
}
