// What goes with an event: its place, the people, who are nobody here, and what an extension says of a conference.
#import <MapKit/MapKit.h>
#import "EventKit_Private.h"

@implementation EKStructuredLocation
+ (instancetype)locationWithTitle:(NSString *)title {
  EKStructuredLocation *l = [self new];
  l.title = title;
  return l;
}
+ (instancetype)locationWithMapItem:(MKMapItem *)item {
  EKStructuredLocation *l = [self locationWithTitle:item.name];
  l.geoLocation = item.placemark.location;
  return l;
}
- (id)copyWithZone:(NSZone *)zone {
  EKStructuredLocation *l = [EKStructuredLocation locationWithTitle:_title];
  l.geoLocation = _geoLocation, l.radius = _radius;
  return l;
}
- (NSDictionary *)_apxRecord {
  NSMutableDictionary *r = [@{@"radius" : @(_radius)} mutableCopy];
  r[@"title"] = _title;
  if (_geoLocation) r[@"latitude"] = @(_geoLocation.coordinate.latitude), r[@"longitude"] = @(_geoLocation.coordinate.longitude);
  return r;
}
+ (EKStructuredLocation *)_apxOf:(NSDictionary *)r {
  if (![r isKindOfClass:NSDictionary.class]) return nil;
  EKStructuredLocation *l = [EKStructuredLocation locationWithTitle:[r[@"title"] isKindOfClass:NSString.class] ? r[@"title"] : nil];
  if ([r[@"latitude"] isKindOfClass:NSNumber.class] && [r[@"longitude"] isKindOfClass:NSNumber.class])
    l.geoLocation = [[CLLocation alloc] initWithLatitude:[r[@"latitude"] doubleValue] longitude:[r[@"longitude"] doubleValue]];
  if ([r[@"radius"] isKindOfClass:NSNumber.class]) l.radius = [r[@"radius"] doubleValue];
  return l;
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:EKStructuredLocation.class] && [[o _apxRecord] isEqual:[self _apxRecord]]; }
- (NSUInteger)hash { return _title.hash; }
@end
@implementation EKParticipant
- (NSURL *)URL { return [NSURL URLWithString:@"mailto:"]; }
- (NSPredicate *)contactPredicate { return [NSPredicate predicateWithValue:NO]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation EKCalendarItem (People)
- (BOOL)hasAttendees { return NO; }
- (NSArray *)attendees { return nil; }
@end
@implementation EKEvent (People)
- (EKParticipant *)organizer { return nil; }
- (NSString *)birthdayContactIdentifier { return nil; }
- (NSInteger)birthdayPersonID { return -1; }
@end

@implementation EKVirtualConferenceRoomTypeDescriptor
- (instancetype)initWithTitle:(NSString *)title identifier:(EKVirtualConferenceRoomTypeIdentifier)identifier {
  if ((self = [super init])) _title = [title copy], _identifier = [identifier copy];
  return self;
}
@end
@implementation EKVirtualConferenceURLDescriptor
- (instancetype)initWithTitle:(NSString *)title URL:(NSURL *)url {
  if ((self = [super init])) _title = [title copy], _URL = [url copy];
  return self;
}
@end
@implementation EKVirtualConferenceDescriptor
- (instancetype)initWithTitle:(NSString *)title URLDescriptors:(NSArray<EKVirtualConferenceURLDescriptor *> *)urls conferenceDetails:(NSString *)details {
  if ((self = [super init])) _title = [title copy], _URLDescriptors = [urls copy], _conferenceDetails = [details copy];
  return self;
}
@end
@implementation EKVirtualConferenceProvider
// A subclass has the rooms; this has none.
- (void)fetchAvailableRoomTypesWithCompletionHandler:(void (^)(NSArray<EKVirtualConferenceRoomTypeDescriptor *> *, NSError *))handler { handler(@[], nil); }
- (void)fetchVirtualConferenceForIdentifier:(EKVirtualConferenceRoomTypeIdentifier)i completionHandler:(void (^)(EKVirtualConferenceDescriptor *, NSError *))handler {
  handler(nil, [NSError errorWithDomain:EKErrorDomain code:EKErrorInternalFailure userInfo:nil]);
}
@end
