#import "FuelEntry.h"
#import <libkern/OSAtomic.h>

static volatile int32_t sLiveCount = 0;

@implementation FuelEntry

@synthesize vehicle = vehicle_, date = date_, distance = distance_, litres = litres_, price = price_, note = note_;
@synthesize fullTank = fullTank_;

+ (NSInteger)liveCount { return sLiveCount; }

+ (FuelEntry *)entryWithDictionary:(NSDictionary *)dictionary {
  return [[[self alloc] initWithDictionary:dictionary] autorelease];
}

- (id)init {
  if ((self = [super init])) {
    OSAtomicIncrement32Barrier(&sLiveCount);
    date_ = [[NSDate alloc] init];
    price_ = [[NSDecimalNumber zero] retain];
    fullTank_ = YES;
  }
  return self;
}

- (id)initWithDictionary:(NSDictionary *)dictionary {
  if ((self = [self init])) {
    self.vehicle = [dictionary objectForKey:@"vehicle"];
    NSDate *date = [dictionary objectForKey:@"date"];
    if (date) self.date = date;
    distance_ = [[dictionary objectForKey:@"distance"] doubleValue];
    litres_ = [[dictionary objectForKey:@"litres"] doubleValue];
    NSString *price = [dictionary objectForKey:@"price"];
    if (price) self.price = [NSDecimalNumber decimalNumberWithString:price];
    self.note = [dictionary objectForKey:@"note"];
    fullTank_ = [[dictionary objectForKey:@"full"] boolValue];
  }
  return self;
}

- (void)dealloc {
  OSAtomicDecrement32Barrier(&sLiveCount);
  [vehicle_ release];
  [date_ release];
  [price_ release];
  [note_ release];
  [super dealloc];
}

- (id)initWithCoder:(NSCoder *)decoder {
  if ((self = [self init])) {
    self.vehicle = [decoder decodeObjectForKey:@"vehicle"];
    self.date = [decoder decodeObjectForKey:@"date"];
    distance_ = [decoder decodeDoubleForKey:@"distance"];
    litres_ = [decoder decodeDoubleForKey:@"litres"];
    self.price = [decoder decodeObjectForKey:@"price"];
    self.note = [decoder decodeObjectForKey:@"note"];
    fullTank_ = [decoder decodeBoolForKey:@"full"];
  }
  return self;
}

- (void)encodeWithCoder:(NSCoder *)encoder {
  [encoder encodeObject:vehicle_ forKey:@"vehicle"];
  [encoder encodeObject:date_ forKey:@"date"];
  [encoder encodeDouble:distance_ forKey:@"distance"];
  [encoder encodeDouble:litres_ forKey:@"litres"];
  [encoder encodeObject:price_ forKey:@"price"];
  [encoder encodeObject:note_ forKey:@"note"];
  [encoder encodeBool:fullTank_ forKey:@"full"];
}

- (id)copyWithZone:(NSZone *)zone {
  FuelEntry *copy = [[[self class] allocWithZone:zone] init];
  copy.vehicle = vehicle_;
  copy.date = date_;
  copy.distance = distance_;
  copy.litres = litres_;
  copy.price = price_;
  copy.note = note_;
  copy.fullTank = fullTank_;
  return copy;
}

- (NSDictionary *)dictionaryRepresentation {
  // note may be nil, so it goes last: dictionaryWithObjectsAndKeys: stops at the first nil.
  return [NSDictionary dictionaryWithObjectsAndKeys:vehicle_, @"vehicle", date_, @"date",
                                                    [NSNumber numberWithDouble:distance_], @"distance",
                                                    [NSNumber numberWithDouble:litres_], @"litres",
                                                    [price_ stringValue], @"price",
                                                    [NSNumber numberWithBool:fullTank_], @"full",
                                                    note_, @"note", nil];
}

- (double)economy { return distance_ > 0 ? litres_ / distance_ * 100.0 : 0; }

- (NSDecimalNumber *)cost {
  NSDecimalNumberHandler *cents = [NSDecimalNumberHandler decimalNumberHandlerWithRoundingMode:NSRoundPlain
                                                                                         scale:2
                                                                              raiseOnExactness:NO
                                                                               raiseOnOverflow:NO
                                                                              raiseOnUnderflow:NO
                                                                           raiseOnDivideByZero:YES];
  NSDecimalNumber *litres = [NSDecimalNumber decimalNumberWithString:[NSString stringWithFormat:@"%.2f", litres_]];
  return [litres decimalNumberByMultiplyingBy:price_ withBehavior:cents];
}

- (NSComparisonResult)compareByDate:(FuelEntry *)other { return [other.date compare:date_]; }  // newest first

- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[FuelEntry class]]) return NO;
  return [[self dictionaryRepresentation] isEqualToDictionary:[object dictionaryRepresentation]];
}

- (NSUInteger)hash { return [vehicle_ hash] ^ [date_ hash]; }

- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; %@ %.0f km>", NSStringFromClass([self class]), self, vehicle_, distance_];
}

@end
