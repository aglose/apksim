#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "DYObserving.h"
#import "DYTestCase.h"
#import "Deal.h"

@interface ObservingTests : DYTestCase
@end

@implementation ObservingTests {
  Deal *_deal;
  NSMutableArray<NSDictionary *> *_changes;
}

- (void)setUp {
  _deal = [Deal new];
  _deal.title = @"Pier";
  _deal.amount = 100;
  _deal.probability = 0.5;
  _changes = [NSMutableArray array];
}

- (void)record:(NSString *)keyPath options:(NSKeyValueObservingOptions)options on:(id)object {
  NSMutableArray *changes = _changes;
  [object dy_observe:keyPath options:options block:^(id _, NSDictionary *change) { [changes addObject:change]; }];
}

- (void)testDependentKey {
  [self record:@"weighted" options:NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew on:_deal];
  _deal.amount = 300;
  _deal.probability = 1;
  _deal.title = @"Quay";
  DYAssertEqualObjects([_changes valueForKey:NSKeyValueChangeOldKey], (@[ @50, @150 ]));
  DYAssertEqualObjects([_changes valueForKey:NSKeyValueChangeNewKey], (@[ @150, @300 ]));
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeKindKey], @(NSKeyValueChangeSetting));
}

- (void)testDependentKeyPathThroughAnOwner {
  [self record:@"summary" options:NSKeyValueObservingOptionNew on:_deal];
  Person *first = [Person new];
  first.name = @"Ines";
  _deal.owner = first;
  first.name = @"Inês";
  _deal.owner = nil;
  first.name = @"Nobody watches";
  DYAssertEqualObjects([_changes valueForKey:NSKeyValueChangeNewKey], (@[ @"Pier – Ines", @"Pier – Inês", @"Pier – nobody" ]));
}

- (void)testManualNotification {
  [self record:@"stage" options:NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew on:_deal];
  _deal.stage = DealStageLead;  // as it was
  DYAssertEqual(_changes.count, 0u);
  _deal.stage = DealStageWon;
  DYAssertEqual(_changes.count, 1u);
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeNewKey], @(DealStageWon));
}

- (void)testInitialAndPrior {
  [self record:@"title" options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionPrior | NSKeyValueObservingOptionNew on:_deal];
  DYAssertEqual(_changes.count, 1u);
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeNewKey], @"Pier");
  _deal.title = @"Dock";
  DYAssertEqual(_changes.count, 3u);
  DYAssertEqualObjects(_changes[1][NSKeyValueChangeNotificationIsPriorKey], @YES);
  DYAssert(_changes[1][NSKeyValueChangeNewKey] == nil);
  DYAssert(_changes[2][NSKeyValueChangeNotificationIsPriorKey] == nil);
  DYAssertEqualObjects(_changes[2][NSKeyValueChangeNewKey], @"Dock");
}

- (void)testNilIsNullInAChange {
  [self record:@"website" options:NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew on:_deal];
  _deal.website = [NSURL URLWithString:@"https://example.com"];
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeOldKey], NSNull.null);
}

- (void)testKeyValueCodingNotifies {
  [self record:@"amount" options:NSKeyValueObservingOptionNew on:_deal];
  [_deal setValue:@7 forKey:@"amount"];
  [_deal setValue:nil forKey:@"amount"];  // through setNilValueForKey:
  DYAssertEqualObjects([_changes valueForKey:NSKeyValueChangeNewKey], (@[ @7, @0 ]));
}

- (void)testToManyChanges {
  Pipeline *pipeline = [[Pipeline alloc] initWithDeals:@[ _deal ]];
  [self record:@"deals" options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld on:pipeline];
  NSMutableArray *deals = [pipeline mutableArrayValueForKey:@"deals"];
  Deal *other = [Deal new];
  [deals addObject:other];
  [deals removeObjectAtIndex:0];
  DYAssertEqual(_changes.count, 2u);
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeKindKey], @(NSKeyValueChangeInsertion));
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeNewKey], @[ other ]);
  DYAssertEqualObjects(_changes[0][NSKeyValueChangeIndexesKey], [NSIndexSet indexSetWithIndex:1]);
  DYAssertEqualObjects(_changes[1][NSKeyValueChangeKindKey], @(NSKeyValueChangeRemoval));
  DYAssertEqualObjects(_changes[1][NSKeyValueChangeOldKey], @[ _deal ]);
  DYAssertEqualObjects(pipeline.deals, @[ other ]);
}

- (void)testObservedObjectKeepsItsClass {
  Class before = object_getClass(_deal);
  [self record:@"title" options:0 on:_deal];
  DYAssert(_deal.class == Deal.class);
  DYAssert([_deal isMemberOfClass:Deal.class]);
  DYAssert(object_getClass(_deal) != before);  // the hidden subclass
  DYAssert(class_getSuperclass(object_getClass(_deal)) == before);
}

- (void)testStopping {
  __block int calls = 0;
  DYObservation *observation = [_deal dy_observe:@"title" options:0 block:^(id object, NSDictionary *change) { calls++; }];
  _deal.title = @"One";
  [observation stop];
  [observation stop];
  _deal.title = @"Two";
  DYAssertEqual(calls, 1);
}

- (void)testRemovingAnUnknownObserverThrows {
  DYAssertThrows([_deal removeObserver:self forKeyPath:@"title"], NSRangeException);
}

@end
