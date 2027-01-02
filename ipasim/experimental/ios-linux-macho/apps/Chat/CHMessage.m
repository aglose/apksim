#import "CHMessage.h"

/// The server writes null for what is not there.
static NSString *CHStringOrNil(id value) {
  return [value isKindOfClass:NSString.class] ? [value copy] : nil;
}

@implementation CHMessage

- (instancetype)initWithJSON:(NSDictionary *)json {
  if (!(self = [super init])) return nil;
  if (![json[@"client_id"] isKindOfClass:NSString.class] || ![json[@"room"] isKindOfClass:NSString.class]) return nil;
  _clientID = [json[@"client_id"] copy];
  _roomID = [json[@"room"] copy];
  _sender = CHStringOrNil(json[@"from"]);
  _text = CHStringOrNil(json[@"text"]) ?: @"";
  _attachment = CHStringOrNil(json[@"attachment"]);
  _localImage = CHStringOrNil(json[@"local_image"]);
  _date = [NSDate dateWithTimeIntervalSince1970:[json[@"at"] doubleValue]];
  _state = [json[@"state"] integerValue];
  return self;
}

- (NSDictionary *)JSON {
  NSMutableDictionary *json = [@{
    @"client_id" : self.clientID,
    @"room" : self.roomID,
    @"text" : self.text,
    @"at" : @(self.date.timeIntervalSince1970),
    @"state" : @(self.state),
  } mutableCopy];
  json[@"from"] = self.sender;
  json[@"attachment"] = self.attachment;
  json[@"local_image"] = self.localImage;
  return json;
}

- (BOOL)isOutgoing {
  return self.sender == nil;
}

- (BOOL)isPending {
  return self.state == CHMessageStateUploading || self.state == CHMessageStateSending || self.state == CHMessageStateRetrying;
}

@end

@implementation CHRoom

- (instancetype)initWithJSON:(NSDictionary *)json {
  if (!(self = [super init])) return nil;
  if (![json[@"id"] isKindOfClass:NSString.class]) return nil;
  _roomID = [json[@"id"] copy];
  _title = CHStringOrNil(json[@"title"]) ?: _roomID;
  _unread = [json[@"unread"] unsignedIntegerValue];
  _draft = CHStringOrNil(json[@"draft"]) ?: @"";
  _messages = [NSMutableArray array];
  for (NSDictionary *entry in json[@"messages"]) {
    CHMessage *message = [[CHMessage alloc] initWithJSON:entry];
    if (message) [_messages addObject:message];
  }
  return self;
}

- (NSDictionary *)JSON {
  return @{
    @"id" : self.roomID,
    @"title" : self.title,
    @"unread" : @(self.unread),
    @"draft" : self.draft,
    @"messages" : [self.messages valueForKey:@"JSON"],
  };
}

- (CHMessage *)messageWithClientID:(NSString *)clientID {
  NSUInteger i = [self.messages indexOfObjectWithOptions:NSEnumerationReverse
                                             passingTest:^BOOL(CHMessage *message, NSUInteger index, BOOL *stop) {
                                               return [message.clientID isEqualToString:clientID];
                                             }];
  return i == NSNotFound ? nil : self.messages[i];
}

@end
