// Diary: what the Health store keeps and answers in the cases that a fitness app seldom sees: parts of correlations, newer versions,
// deletions, the time that a value counts, anchors over a restart. Each button does one thing; check.py goes between them.
#import <HealthKit/HealthKit.h>
#import <UIKit/UIKit.h>

@interface Diary : UIViewController <HKLiveWorkoutBuilderDelegate>
@end

static HKHealthStore *gStore;
static HKQuantityType *quantity(HKQuantityTypeIdentifier id) { return [HKObjectType quantityTypeForIdentifier:id]; }
static HKQuantitySample *sampleOf(HKQuantityTypeIdentifier id, NSString *unit, double value, NSDate *start, NSDate *end, NSDictionary *metadata) {
  return [HKQuantitySample quantitySampleWithType:quantity(id) quantity:[HKQuantity quantityWithUnit:[HKUnit unitFromString:unit] doubleValue:value]
                                        startDate:start endDate:end metadata:metadata];
}
// The store's calls, waited for. Not on the main thread.
static void await(void (^start)(void (^done)(void))) {
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  start(^{ dispatch_semaphore_signal(s); });
  dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
}
static NSError *save(NSArray *objects) {
  __block NSError *e;
  await(^(void (^done)(void)) {
    [gStore saveObjects:objects withCompletion:^(BOOL ok, NSError *error) {
      e = error;
      done();
    }];
  });
  return e;
}
static NSArray *samples(HKSampleType *type, NSPredicate *predicate) {
  __block NSArray *all;
  await(^(void (^done)(void)) {
    [gStore executeQuery:[[HKSampleQuery alloc] initWithSampleType:type predicate:predicate limit:HKObjectQueryNoLimit sortDescriptors:nil
                                                    resultsHandler:^(HKSampleQuery *q, NSArray *found, NSError *error) {
                                                      all = found;
                                                      done();
                                                    }]];
  });
  return all;
}
static HKStatistics *statistics(HKQuantityTypeIdentifier id, HKStatisticsOptions options, NSPredicate *predicate) {
  __block HKStatistics *all;
  await(^(void (^done)(void)) {
    [gStore executeQuery:[[HKStatisticsQuery alloc] initWithQuantityType:quantity(id) quantitySamplePredicate:predicate options:options
                                                       completionHandler:^(HKStatisticsQuery *q, HKStatistics *found, NSError *error) {
                                                         all = found;
                                                         done();
                                                       }]];
  });
  return all;
}
static NSInteger deleteAll(HKObjectType *type, NSPredicate *predicate, NSError **error) {
  __block NSInteger n;
  __block NSError *e;
  await(^(void (^done)(void)) {
    [gStore deleteObjectsOfType:type predicate:predicate withCompletion:^(BOOL ok, NSUInteger count, NSError *problem) {
      n = ok ? (NSInteger)count : -1;
      e = problem;
      done();
    }];
  });
  if (error) *error = e;
  return n;
}

@implementation Diary {
  UIStackView *_stack;
  UILabel *_said, *_live;
  HKWorkoutSession *_session;
  HKLiveWorkoutBuilder *_builder;
  id _updates;
  NSMutableArray<NSString *> *_told;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  gStore = [HKHealthStore new];
  _stack = [[UIStackView alloc] initWithFrame:CGRectInset(self.view.bounds, 16, 60)];
  _stack.axis = UILayoutConstraintAxisVertical;
  _stack.distribution = UIStackViewDistributionFillEqually;
  [self.view addSubview:_stack];
  for (NSString *name in @[ @"Correlations", @"Versions", @"Values", @"Papers", @"Start", @"Pause", @"Resume", @"Finish", @"Remember", @"News", @"Watch days", @"Ask", @"Delete pressure" ]) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:name forState:UIControlStateNormal];
    [b addTarget:self action:NSSelectorFromString([[[name componentsSeparatedByString:@" "].firstObject lowercaseString] stringByAppendingString:@"Now"])
        forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:b];
  }
  _said = [UILabel new];
  _said.numberOfLines = 0;
  _live = [UILabel new];
  [_stack addArrangedSubview:_said];
  [_stack addArrangedSubview:_live];
  HKAuthorizationStatus a = [gStore authorizationStatusForType:quantity(HKQuantityTypeIdentifierHeartRate)];
  _said.text = [NSString stringWithFormat:@"Began %@", a == HKAuthorizationStatusSharingAuthorized ? @"allowed" : a ? @"denied" : @"not asked"];
  _live.text = @"-";
}
- (void)say:(NSString *)text {
  dispatch_async(dispatch_get_main_queue(), ^{ self->_said.text = text; });
}
// What does not hold, by name.
- (void)check:(NSString *)name with:(void (^)(void (^expect)(BOOL, NSString *, id)))body {
  _said.text = @"...";
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSMutableArray *wrong = [NSMutableArray array];
    @try {
      body(^(BOOL ok, NSString *what, id is) {
        if (!ok) [wrong addObject:[NSString stringWithFormat:@"%@ (%@)", what, is]];
      });
    } @catch (NSException *e) {
      [wrong addObject:e.reason];
    }
    [self say:wrong.count ? [NSString stringWithFormat:@"%@ wrong: %@", name, [wrong componentsJoinedByString:@"; "]] : [name stringByAppendingString:@" right"]];
  });
}

static HKQuantityTypeIdentifier const S = @"HKQuantityTypeIdentifierBloodPressureSystolic", D = @"HKQuantityTypeIdentifierBloodPressureDiastolic";
static HKCorrelation *pressure(double systolic, double diastolic, NSDate *at) {
  return [HKCorrelation correlationWithType:[HKObjectType correlationTypeForIdentifier:HKCorrelationTypeIdentifierBloodPressure] startDate:at endDate:at
                                    objects:[NSSet setWithArray:@[ sampleOf(S, @"mmHg", systolic, at, at, nil), sampleOf(D, @"mmHg", diastolic, at, at, nil) ]]];
}
- (void)correlationsNow {
  [self check:@"Correlations" with:^(void (^expect)(BOOL, NSString *, id)) {
    NSDate *at = [NSDate dateWithTimeIntervalSinceNow:-1000];
    HKSampleType *both = [HKObjectType correlationTypeForIdentifier:HKCorrelationTypeIdentifierBloodPressure];
    HKQuantitySample *alone = sampleOf(S, @"mmHg", 131, at, at, nil);
    HKCorrelation *pair = pressure(120, 80, at);
    NSError *error = save(@[ alone, pair ]);
    expect(!error, @"saving", error);
    NSArray *single = samples(quantity(S), [HKQuery predicateForObjectsWithNoCorrelation]);
    expect([single isEqual:@[ alone ]], @"without a correlation", single);
    NSArray *in = samples(quantity(S), [NSPredicate predicateWithFormat:@"%K == %@", HKPredicateKeyPathCorrelation, pair]);
    expect(in.count == 1 && ![in containsObject:alone], @"of the correlation", in);

    // A part that is deleted is no part any more.
    NSInteger n = deleteAll(quantity(S), [HKQuery predicateForObjectsWithUUIDs:[NSSet setWithArray:[in valueForKey:@"UUID"]]], NULL);
    HKCorrelation *left = samples(both, nil).firstObject;
    expect(n == 1 && left.objects.count == 1 && ![left objectsForType:quantity(S)].count, @"after deleting a part", left.objects);
    expect(pair.objects.count == 2, @"the app's own does not change", pair.objects);
    deleteAll(quantity(D), nil, NULL);
    expect(!samples(both, nil).count, @"without its parts it is gone", samples(both, nil));

    // Workouts in a format of the app's own.
    HKWorkout *w = [HKWorkout workoutWithActivityType:HKWorkoutActivityTypeRunning startDate:at endDate:[at dateByAddingTimeInterval:60]];
    HKQuantitySample *mine = sampleOf(HKQuantityTypeIdentifierDistanceCycling, @"m", 5, at, at, nil);
    save(@[ w, sampleOf(HKQuantityTypeIdentifierDistanceCycling, @"m", 6, at, at, nil) ]);
    await(^(void (^done)(void)) { [gStore addSamples:@[ mine ] toWorkout:w completion:^(BOOL ok, NSError *e) { done(); }]; });
    NSArray *of = samples(quantity(HKQuantityTypeIdentifierDistanceCycling), [NSPredicate predicateWithFormat:@"%K == %@", HKPredicateKeyPathWorkout, w]);
    expect([of isEqual:@[ mine ]], @"of a workout", of);

    // Summaries by their day.
    save(@[ sampleOf(HKQuantityTypeIdentifierActiveEnergyBurned, @"kcal", 9, [at dateByAddingTimeInterval:-3 * 86400], [at dateByAddingTimeInterval:-3 * 86400], nil) ]);
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDateComponents *day = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[at dateByAddingTimeInterval:-3 * 86400]];
    day.calendar = calendar;
    for (NSString *format in @[ @"%K == %@", @"%K <= %@", @"%K < %@" ]) {
      __block NSArray *summaries;
      await(^(void (^done)(void)) {
        [gStore executeQuery:[[HKActivitySummaryQuery alloc] initWithPredicate:[NSPredicate predicateWithFormat:format, HKPredicateKeyPathDateComponents, day]
                                                                resultsHandler:^(HKActivitySummaryQuery *q, NSArray *found, NSError *e) {
                                                                  summaries = found;
                                                                  done();
                                                                }]];
      });
      expect(summaries.count == ![format isEqual:@"%K < %@"], [@"summaries " stringByAppendingString:format], summaries);
    }
    deleteAll(quantity(HKQuantityTypeIdentifierActiveEnergyBurned), nil, NULL);

    save(@[ sampleOf(HKQuantityTypeIdentifierBodyMass, @"kg", 70, at, at, @{@"com.example.score" : @5, @"plain" : @"Yes"}) ]);
    HKQuantityType *mass = quantity(HKQuantityTypeIdentifierBodyMass);
    NSUInteger dots = samples(mass, [HKQuery predicateForObjectsWithMetadataKey:@"com.example.score" operatorType:NSEqualToPredicateOperatorType value:@5]).count,
               more = samples(mass, [HKQuery predicateForObjectsWithMetadataKey:@"com.example.score" operatorType:NSGreaterThanPredicateOperatorType value:@5]).count,
               plain = samples(mass, [HKQuery predicateForObjectsWithMetadataKey:@"plain" operatorType:NSBeginsWithPredicateOperatorType value:@"Y"]).count,
               other = samples(mass, [HKQuery predicateForObjectsWithMetadataKey:@"other" operatorType:NSNotEqualToPredicateOperatorType value:@"Y"]).count;
    expect(dots == 1 && more == 0 && plain == 1 && other == 1, @"metadata", (@[ @(dots), @(more), @(plain), @(other) ]));
  }];
}

// Documents of a clinic, in XML.
static NSString *paper(NSString *title, NSString *more) {
  return [NSString stringWithFormat:@"<?xml version=\"1.0\"?><h:ClinicalDocument xmlns:h=\"urn:hl7-org:v3\" xmlns:o=\"urn:other\"><h:id root=\"1.2\"/><h:code code=\"3\"/><o:title>Not this</o:title>"
    "<h:title>\n %@ </h:title><h:effectiveTime value=\"20260102133000+0100\"/><h:confidentialityCode code=\"N\"/><h:recordTarget><h:patientRole><h:id/><h:patient><h:name><h:given>Ann</h:given><h:given>B.</h:given>"
    "<h:family>C&amp;D</h:family></h:name></h:patient></h:patientRole></h:recordTarget>%@<h:custodian><h:assignedCustodian><h:representedCustodianOrganization><h:name>Clinic</h:name>"
    "</h:representedCustodianOrganization></h:assignedCustodian></h:custodian><h:component><h:structuredBody><h:component><h:section><h:title>Deep</h:title></h:section></h:component></h:structuredBody></h:component></h:ClinicalDocument>", title, more];
}
static HKCDADocumentSample *document(NSString *xml, NSError **error) {
  NSDate *now = NSDate.date;
  return [HKCDADocumentSample CDADocumentSampleWithData:[xml dataUsingEncoding:NSUTF8StringEncoding] startDate:now endDate:now metadata:@{@"mine" : @1} validationError:error];
}
static NSArray<HKCDADocumentSample *> *documents(NSPredicate *predicate, NSUInteger limit, BOOL whole) {
  __block NSArray *all;
  NSArray *sort = @[ [NSSortDescriptor sortDescriptorWithKey:HKPredicateKeyPathCDATitle ascending:NO] ];
  await(^(void (^done)(void)) {
    [gStore executeQuery:[[HKDocumentQuery alloc] initWithDocumentType:[HKObjectType documentTypeForIdentifier:HKDocumentTypeIdentifierCDA] predicate:predicate limit:limit sortDescriptors:sort includeDocumentData:whole
                                                       resultsHandler:^(HKDocumentQuery *q, NSArray *found, BOOL last, NSError *e) {
                                                         all = found;
                                                         if (last) done();
                                                       }]];
  });
  return all;
}
- (void)papersNow {
  [self check:@"Papers" with:^(void (^expect)(BOOL, NSString *, id)) {
    NSString *by = @"<h:author><h:time/><h:assignedAuthor><h:id/><h:assignedPerson><h:name>Dr. <h:family>Who</h:family></h:name></h:assignedPerson></h:assignedAuthor></h:author>",
             *machine = @"<h:author><h:assignedAuthor><h:assignedAuthoringDevice><h:softwareName>Tool 1</h:softwareName></h:assignedAuthoringDevice></h:assignedAuthor></h:author>";
    NSError *e;
    HKCDADocumentSample *a = document(paper(@"Visit", by), &e), *b = document(paper(@"X-ray", machine), NULL);
    HKCDADocument *d = a.document;
    NSArray *read = d ? @[ d.title, d.patientName, d.authorName, d.custodianName ] : @[];
    expect([read isEqual:@[ @"Visit", @"Ann B. C&D", @"Dr. Who", @"Clinic" ]], @"what is read", read);
    expect([b.document.authorName isEqual:@"Tool 1"], @"a program's document", b.document.authorName);
    expect(a.startDate.timeIntervalSince1970 == 1767357000 && [a.endDate isEqual:a.startDate], @"its date", a.startDate);
    expect(a.documentType == a.sampleType && [a.documentType.identifier isEqual:HKDocumentTypeIdentifierCDA] && a.metadata.count == 1, @"its type", a.documentType);
    for (NSString *bad in @[ @"no xml", @"<ClinicalDocument/>", @"<x xmlns='urn:hl7-org:v3'/>", paper(@"Nobody", @"") ]) {
      e = nil;
      expect(!document(bad, &e) && [e.domain isEqual:HKErrorDomain] && e.code == HKErrorInvalidArgument && [e.userInfo[HKDetailedCDAValidationErrorKey] length], bad, e);
    }
    expect([e.userInfo[HKDetailedCDAValidationErrorKey] containsString:@"author"], @"what is missing", e.userInfo);
    e = save(@[ a, b ]);
    expect(!e, @"saving", e);
    NSArray<HKCDADocumentSample *> *all = documents(nil, HKObjectQueryNoLimit, NO);
    expect([[all valueForKeyPath:@"document.title"] isEqual:@[ @"X-ray", @"Visit" ]] && !all[0].document.documentData, @"the summaries", all);
    all = documents([NSPredicate predicateWithFormat:@"%K CONTAINS %@", HKPredicateKeyPathCDAAuthorName, @"Who"], 5, YES);
    expect(all.count == 1 && [all[0] isEqual:a] && [all[0].document.documentData isEqual:d.documentData] && [all[0].startDate isEqual:a.startDate], @"by the author", all);
    expect(documents(nil, 1, NO).count == 1, @"a limit", nil);
    deleteAll(a.sampleType, nil, NULL);
  }];
}

static HKCorrelation *meal(int version, double kcal, NSString *part) {
  NSDate *at = [NSDate dateWithTimeIntervalSinceNow:-600];
  NSDictionary *(^sync)(NSString *) = ^(NSString *id) { return id ? @{HKMetadataKeySyncIdentifier : id, HKMetadataKeySyncVersion : @(version)} : nil; };
  return [HKCorrelation correlationWithType:[HKObjectType correlationTypeForIdentifier:HKCorrelationTypeIdentifierFood] startDate:at endDate:at
                                    objects:[NSSet setWithObject:sampleOf(HKQuantityTypeIdentifierDietaryEnergyConsumed, @"kcal", kcal, at, at, sync(part))]
                                   metadata:sync(@"meal1")];
}
- (void)versionsNow {
  [self check:@"Versions" with:^(void (^expect)(BOOL, NSString *, id)) {
    HKQuantityType *type = quantity(HKQuantityTypeIdentifierDietaryEnergyConsumed);
    HKCorrelationType *food = [HKObjectType correlationTypeForIdentifier:HKCorrelationTypeIdentifierFood];
    HKUnit *kcal = HKUnit.kilocalorieUnit, *none = nil;
    NSString *refused;
    @try { [kcal unitDividedByUnit:none]; } @catch (NSException *e) { refused = e.name; }
    expect([refused isEqual:NSInvalidArgumentException], @"divided by no unit", refused);
    double (^sum)(void) = ^{ return [statistics(HKQuantityTypeIdentifierDietaryEnergyConsumed, HKStatisticsOptionCumulativeSum, nil).sumQuantity doubleValueForUnit:kcal]; };
    save(@[ meal(1, 500, nil) ]);
    save(@[ meal(2, 600, nil) ]);
    expect(sum() == 600 && samples(food, nil).count == 1, @"a newer meal", @(sum()));
    save(@[ meal(1, 700, nil) ]);
    expect(sum() == 600, @"an older meal", @(sum()));
    // Parts with versions of their own.
    save(@[ meal(3, 610, @"plate") ]);
    save(@[ meal(4, 620, @"plate") ]);
    expect(sum() == 620, @"a newer meal with a newer plate", @(sum()));
    [self remember:type as:@"meal"];
    HKSample *plate = meal(5, 630, @"plate").objects.anyObject;
    save(@[ plate ]);
    HKCorrelation *has = samples(food, nil).firstObject;
    expect(sum() == 630 && [has.objects isEqual:[NSSet setWithObject:plate]], @"a newer plate alone, in the meal", has.objects);
    expect(samples(type, nil).count == 1, @"one plate", samples(type, nil));
  }];
}

- (void)valuesNow {
  [self check:@"Values" with:^(void (^expect)(BOOL, NSString *, id)) {
    HKUnit *beat = [HKUnit unitFromString:@"count/min"];
    NSDate *at = [NSDate dateWithTimeIntervalSinceNow:-5000];
    NSPredicate *then = [HKQuery predicateForSamplesWithStartDate:at endDate:[at dateByAddingTimeInterval:1000] options:0];
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < 10; i++) [all addObject:sampleOf(HKQuantityTypeIdentifierHeartRate, @"count/min", 60, [at dateByAddingTimeInterval:i], [at dateByAddingTimeInterval:i], nil)];
    save(all);
    save(@[ sampleOf(HKQuantityTypeIdentifierHeartRate, @"count/min", 126, [at dateByAddingTimeInterval:20], [at dateByAddingTimeInterval:21], nil) ]);
    double mean = [statistics(HKQuantityTypeIdentifierHeartRate, HKStatisticsOptionDiscreteAverage, then).averageQuantity doubleValueForUnit:beat];
    expect(fabs(mean - 66) < 1e-6, @"ten moments and a second", @(mean));
    save(@[ sampleOf(HKQuantityTypeIdentifierHeartRate, @"count/min", 90, [at dateByAddingTimeInterval:2000], [at dateByAddingTimeInterval:2003], nil),
            sampleOf(HKQuantityTypeIdentifierHeartRate, @"count/min", 50, [at dateByAddingTimeInterval:2003], [at dateByAddingTimeInterval:2004], nil) ]);
    then = [HKQuery predicateForSamplesWithStartDate:[at dateByAddingTimeInterval:1999] endDate:[at dateByAddingTimeInterval:2010] options:0];
    mean = [statistics(HKQuantityTypeIdentifierHeartRate, HKStatisticsOptionDiscreteAverage, then).averageQuantity doubleValueForUnit:beat];
    expect(fabs(mean - 80) < 1e-6, @"by time", @(mean));
    expect(quantity(HKQuantityTypeIdentifierPaddleSportsSpeed).aggregationStyle == HKQuantityAggregationStyleCumulative, @"paddling, as documented", @0);
    deleteAll(quantity(HKQuantityTypeIdentifierHeartRate), nil, NULL);
    HKBiologicalSexObject *sex = [gStore biologicalSexWithError:NULL];
    expect(sex.biologicalSex == HKBiologicalSexMale, @"what a command said after --health", @(sex.biologicalSex));
  }];
}

// ---- A workout ----
- (void)startNow {
  HKWorkoutConfiguration *c = [HKWorkoutConfiguration new];
  c.activityType = HKWorkoutActivityTypeRunning;
  _session = [[HKWorkoutSession alloc] initWithHealthStore:gStore configuration:c error:NULL];
  _builder = _session.associatedWorkoutBuilder;
  _builder.delegate = self;
  _builder.dataSource = [[HKLiveWorkoutDataSource alloc] initWithHealthStore:gStore workoutConfiguration:c];
  NSDate *now = [NSDate date];
  [_session startActivityWithDate:now];
  [_builder beginCollectionWithStartDate:now completion:^(BOOL ok, NSError *error) { [self say:ok ? @"Running" : error.description]; }];
}
- (void)pauseNow {
  [_session pause];
  _said.text = @"Paused";
}
- (void)resumeNow {
  [_session resume];
  _said.text = @"Running again";
}
static int kcalOf(HKStatistics *s) { return (int)round([s.sumQuantity doubleValueForUnit:HKUnit.kilocalorieUnit]); }
- (void)finishNow {
  [_session stopActivityWithDate:nil];
  [_builder endCollectionWithEndDate:[NSDate date] completion:^(BOOL ok, NSError *error) {
    [self->_builder finishWorkoutWithCompletion:^(HKWorkout *w, NSError *problem) {
      [self->_session end];
      [self say:[NSString stringWithFormat:@"Saved %d kcal", kcalOf([w statisticsForType:quantity(HKQuantityTypeIdentifierActiveEnergyBurned)])]];
    }];
  }];
}
- (void)workoutBuilder:(HKLiveWorkoutBuilder *)builder didCollectDataOfTypes:(NSSet<HKSampleType *> *)types {
  int kcal = kcalOf([builder statisticsForType:quantity(HKQuantityTypeIdentifierActiveEnergyBurned)]);
  dispatch_async(dispatch_get_main_queue(), ^{ self->_live.text = [NSString stringWithFormat:@"%d kcal", kcal]; });
}
- (void)workoutBuilderDidCollectEvent:(HKLiveWorkoutBuilder *)builder {}

// ---- Over a restart ----
- (void)anchored:(HKQuantityType *)type from:(HKQueryAnchor *)from then:(void (^)(NSArray<HKQuantitySample *> *added, HKQueryAnchor *anchor))then {
  [gStore executeQuery:[[HKAnchoredObjectQuery alloc] initWithType:type predicate:nil anchor:from limit:HKObjectQueryNoLimit
                                                    resultsHandler:^(HKAnchoredObjectQuery *q, NSArray *added, NSArray *deleted, HKQueryAnchor *anchor, NSError *error) {
                                                      then(added, anchor);
                                                    }]];
}
- (void)remember:(HKQuantityType *)type as:(NSString *)name {
  await(^(void (^done)(void)) {
    [self anchored:type from:nil then:^(NSArray *added, HKQueryAnchor *anchor) {
      [NSUserDefaults.standardUserDefaults setObject:[NSKeyedArchiver archivedDataWithRootObject:anchor requiringSecureCoding:YES error:NULL] forKey:name];
      done();
    }];
  });
}
- (NSString *)since:(NSString *)name of:(HKQuantityType *)type {
  NSData *d = [NSUserDefaults.standardUserDefaults dataForKey:name];
  NSMutableArray *kcal = [NSMutableArray array];
  await(^(void (^done)(void)) {
    [self anchored:type from:[NSKeyedUnarchiver unarchivedObjectOfClass:[HKQueryAnchor class] fromData:d error:NULL] then:^(NSArray<HKQuantitySample *> *added, HKQueryAnchor *anchor) {
      for (HKQuantitySample *s in added) [kcal addObject:[NSString stringWithFormat:@"%.0f", [s.quantity doubleValueForUnit:HKUnit.kilocalorieUnit]]];
      done();
    }];
  });
  return kcal.count ? [kcal componentsJoinedByString:@" "] : @"nothing";
}
- (void)rememberNow {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    [self remember:quantity(HKQuantityTypeIdentifierActiveEnergyBurned) as:@"anchor"];
    [self say:@"Remembered"];
  });
}
- (void)newsNow {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    [self say:[NSString stringWithFormat:@"New: %@, plate %@", [self since:@"anchor" of:quantity(HKQuantityTypeIdentifierActiveEnergyBurned)],
                                         [self since:@"meal" of:quantity(HKQuantityTypeIdentifierDietaryEnergyConsumed)]]];
  });
}

- (void)watchNow {
  NSDate *today = [NSCalendar.currentCalendar startOfDayForDate:[NSDate date]];
  NSDateComponents *day = [NSDateComponents new];
  day.day = 1;
  HKStatisticsCollectionQuery *q = [[HKStatisticsCollectionQuery alloc] initWithQuantityType:quantity(HKQuantityTypeIdentifierStepCount) quantitySamplePredicate:nil
                                                                                     options:HKStatisticsOptionCumulativeSum anchorDate:today intervalComponents:day];
  _told = [NSMutableArray array];
  q.initialResultsHandler = ^(HKStatisticsCollectionQuery *q, HKStatisticsCollection *all, NSError *error) { [self say:@"Watching"]; };
  q.statisticsUpdateHandler = ^(HKStatisticsCollectionQuery *q, HKStatistics *one, HKStatisticsCollection *all, NSError *error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [self->_told addObject:[NSString stringWithFormat:@"%.0f: %.0f", [one.startDate timeIntervalSinceDate:today] / 86400, [one.sumQuantity doubleValueForUnit:HKUnit.countUnit]]];
      self->_said.text = [self->_told componentsJoinedByString:@", "];
    });
  };
  _updates = q;
  [gStore executeQuery:q];
}

// ---- Rights by type ----
- (void)askNow {
  NSSet *parts = [NSSet setWithArray:@[ quantity(S), quantity(D) ]];
  [gStore requestAuthorizationToShareTypes:parts readTypes:nil completion:^(BOOL ok, NSError *error) {
    NSError *problem = save(@[ pressure(140, 90, [NSDate date]) ]);
    [self say:problem ? problem.description : @"Pressure saved"];
  }];
}
- (void)deleteNow {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSError *error;
    NSInteger n = deleteAll([HKObjectType correlationTypeForIdentifier:HKCorrelationTypeIdentifierBloodPressure], nil, &error);
    [self say:n < 0 ? [NSString stringWithFormat:@"Not deleted: %ld", (long)error.code] : [NSString stringWithFormat:@"Deleted %ld", (long)n]];
  });
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [Diary new];
  [_window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
  }
}
