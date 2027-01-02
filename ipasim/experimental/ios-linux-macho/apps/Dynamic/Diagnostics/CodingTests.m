#import <UIKit/UIKit.h>
#import "DYRuntime.h"
#import "DYTestCase.h"
#import "Deal.h"

@interface LegacyNote : NSObject {
  NSString *_text;  // no accessors: key-value coding reaches the variables
  NSInteger isPinned;
  CGRect frame;
}
@property (nonatomic, strong) NSMutableDictionary *extra;
@end
@implementation LegacyNote
- (id)valueForUndefinedKey:(NSString *)key { return self.extra[key]; }
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
  if (!self.extra) self.extra = [NSMutableDictionary dictionary];
  self.extra[key] = value;
}
@end

@interface CodingTests : DYTestCase
@end

@implementation CodingTests {
  NSArray<Deal *> *_deals;
}

- (void)setUp {
  NSData *data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"deals" ofType:@"json"]];
  _deals = [Deal modelsWithArray:[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] error:NULL];
  DYAssertEqual(_deals.count, 4u);
}

- (void)testMappingConverts {
  DYAssertEqual(_deals[1].amount, 18500.0);  // a string in the file
  DYAssertEqualObjects(_deals[0].owner.phone, @"442071234");  // a number in the file
  DYAssertEqualObjects(_deals[0].website.host, @"example.com");
  DYAssert(_deals[1].website == nil);
  DYAssertEqualObjects(_deals[0].closes, [NSDate dateWithTimeIntervalSince1970:1774915200]);
  DYAssert(CGPointEqualToPoint(_deals[0].pin, CGPointMake(12.5, -3)));
  DYAssertEqual(_deals[2].stage, DealStageLead);
  DYAssert(_deals[3].isHot && !_deals[2].isHot);
}

- (void)testCollectionOperators {
  DYAssertEqualObjects([_deals valueForKeyPath:@"@count"], @4);
  DYAssertEqual([[_deals valueForKeyPath:@"@sum.amount"] doubleValue], 82500.0);
  DYAssertEqual([[_deals valueForKeyPath:@"@avg.amount"] doubleValue], 20625.0);
  DYAssertEqual([[_deals valueForKeyPath:@"@min.amount"] doubleValue], 9600.0);
  DYAssertEqualObjects([_deals valueForKeyPath:@"@max.closes"], _deals[2].closes);
  NSArray *owners = [_deals valueForKeyPath:@"@distinctUnionOfObjects.owner.name"];
  DYAssertEqualObjects([NSSet setWithArray:owners], ([NSSet setWithObjects:@"Ines Roth", @"Mats Lind", @"Ada Okafor", nil]));
  DYAssertEqual(owners.count, 3u);
  DYAssertEqual([[_deals valueForKeyPath:@"@unionOfObjects.owner.name"] count], 4u);
  DYAssertEqualObjects([_deals valueForKeyPath:@"@unionOfArrays.tags"], (@[ @"steel", @"refit", @"solar", @"steel", @"food" ]));
  DYAssertEqual([[_deals valueForKeyPath:@"@distinctUnionOfArrays.tags"] count], 4u);
}

- (void)testArraysAskTheirMembers {
  DYAssertEqualObjects([_deals valueForKeyPath:@"owner.name"], (@[ @"Ines Roth", @"Mats Lind", @"Ines Roth", @"Ada Okafor" ]));
  DYAssertEqualObjects([_deals valueForKey:@"website"], (@[ _deals[0].website, NSNull.null, NSNull.null, NSNull.null ]));
  [_deals setValue:@YES forKey:@"hot"];
  DYAssertEqualObjects([_deals valueForKey:@"hot"], (@[ @YES, @YES, @YES, @YES ]));
}

- (void)testInstanceVariables {
  LegacyNote *note = [LegacyNote new];
  [note setValue:@"milk" forKey:@"text"];
  [note setValue:@3 forKey:@"pinned"];
  [note setValue:[NSValue valueWithCGRect:CGRectMake(1, 2, 3, 4)] forKey:@"frame"];
  DYAssertEqualObjects([note valueForKey:@"text"], @"milk");
  DYAssertEqualObjects([note valueForKey:@"pinned"], @3);
  DYAssert(CGRectEqualToRect([[note valueForKey:@"frame"] CGRectValue], CGRectMake(1, 2, 3, 4)));
  [note setValue:@"blue" forKey:@"color"];
  DYAssertEqualObjects(note.extra, @{@"color" : @"blue"});
  DYAssertEqualObjects([note valueForKey:@"color"], @"blue");
}

- (void)testUnknownKeysThrow {
  DYAssertThrows([_deals[0] valueForKey:@"price"], NSUndefinedKeyException);
  DYAssertThrows([_deals[0] setValue:@1 forKeyPath:@"owner.age"], NSUndefinedKeyException);
}

- (void)testArchiveAndCopy {
  Deal *deal = _deals[0];
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:deal requiringSecureCoding:YES error:&error];
  DYAssert(data && !error);
  Deal *back = [NSKeyedUnarchiver unarchivedObjectOfClass:Deal.class fromData:data error:&error];
  DYAssertEqualObjects(back, deal);
  DYAssertEqual(back.hash, deal.hash);
  DYAssert(back.owner != deal.owner && [back.owner isEqual:deal.owner]);
  Deal *copy = [deal copy];
  copy.amount++;
  DYAssert(![copy isEqual:deal]);
  DYAssert([back.description containsString:@"title=Harbour crane refit"]);
}

- (void)testSecureCodingRefusesOtherClasses {
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:_deals[0] requiringSecureCoding:YES error:NULL];
  NSError *error = nil;
  DYAssert([NSKeyedUnarchiver unarchivedObjectOfClass:NSString.class fromData:data error:&error] == nil);
  DYAssert(error != nil);
}

- (void)testValidation {
  NSError *error = nil;
  id value = @75;
  DYAssert([_deals[0] validateValue:&value forKey:@"probability" error:&error]);
  DYAssertEqualObjects(value, @0.75);
  value = @(-1);
  DYAssert(![_deals[0] validateValue:&value forKey:@"probability" error:&error]);
  DYAssertEqual(error.code, DYModelErrorInvalidValue);
  value = @"anything";
  DYAssert([_deals[0] validateValue:&value forKey:@"website" error:NULL]);  // no validator: valid
  DYAssert([[Deal alloc] initWithDictionary:(id) @[] error:&error] == nil);
  DYAssertEqualObjects(error.localizedDescription, @"Deal wants a dictionary");
}

- (void)testPropertyMetadata {
  DYProperty *hot = [DYProperty propertyNamed:@"hot" ofClass:Deal.class];
  DYAssertEqualObjects(NSStringFromSelector(hot.getter), @"isHot");
  DYAssertEqualObjects(NSStringFromSelector(hot.setter), @"setHot:");
  DYAssertEqualObjects(hot.typeEncoding, @(@encode(BOOL)));
  DYProperty *tags = [DYProperty propertyNamed:@"tags" ofClass:Deal.class];
  DYAssert(tags.objectClass == NSArray.class && tags.isCopy && [tags.ivarName isEqualToString:@"_tags"]);
  DYProperty *weighted = [DYProperty propertyNamed:@"weighted" ofClass:Deal.class];
  DYAssert(weighted.isReadonly && weighted.ivarName == nil);
  DYAssert(![[Deal propertyKeys] containsObject:@"weighted"] && [[Deal propertyKeys] containsObject:@"pin"]);
}

@end
