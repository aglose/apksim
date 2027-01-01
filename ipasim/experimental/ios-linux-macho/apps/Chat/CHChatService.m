#import "CHChatService.h"

#import <UserNotifications/UserNotifications.h>

#import "CHEventStream.h"
#import "CHUpload.h"

NSNotificationName const CHAccountDidChangeNotification = @"CHAccountDidChange";
NSNotificationName const CHRoomsDidChangeNotification = @"CHRoomsDidChange";
NSNotificationName const CHRoomDidChangeNotification = @"CHRoomDidChange";
NSNotificationName const CHMessageDidChangeNotification = @"CHMessageDidChange";
NSNotificationName const CHTypingNotification = @"CHTyping";

static const NSUInteger kMaxAttempts = 4;
static const NSTimeInterval kFirstRetryDelay = 0.5;

@interface CHChatService () <CHEventStreamDelegate>
@end

@implementation CHChatService {
  NSString *_token;
  NSMutableArray<CHRoom *> *_rooms;
  CHEventStream *_stream;
  NSURLSession *_session;
  NSOperationQueue *_uploads;
  NSCache<NSString *, UIImage *> *_images;
  UIBackgroundTaskIdentifier _backgroundTask;
  NSUInteger _pendingCount;  // messages that are being sent or wait for their next attempt
  long long _lastSequence;
}

+ (CHChatService *)sharedService {
  static CHChatService *service;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ service = [CHChatService new]; });
  return service;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _backgroundTask = UIBackgroundTaskInvalid;
  _rooms = [NSMutableArray array];
  _images = [NSCache new];
  _uploads = [NSOperationQueue new];
  _uploads.name = @"Uploads";
  _uploads.maxConcurrentOperationCount = 2;
  _uploads.qualityOfService = NSQualityOfServiceUserInitiated;
  _session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
  [self load];
  return self;
}

- (BOOL)isJoined {
  return _token != nil;
}

- (BOOL)isConnected {
  return _stream.isConnected;
}

- (NSUInteger)totalUnread {
  return [[_rooms valueForKeyPath:@"@sum.unread"] unsignedIntegerValue];
}

- (void)post:(NSNotificationName)name object:(id)object {
  [NSNotificationCenter.defaultCenter postNotificationName:name object:object];
}

#pragma mark - Storage

+ (NSURL *)folder {
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *support = [files URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:NULL];
  NSURL *folder = [support URLByAppendingPathComponent:@"Chat" isDirectory:YES];
  [files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  return folder;
}

- (void)load {
  NSData *data = [NSData dataWithContentsOfURL:[CHChatService.folder URLByAppendingPathComponent:@"state.json"]];
  NSDictionary *state = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if (![state isKindOfClass:NSDictionary.class] || !state[@"token"]) return;
  _token = state[@"token"];
  _userName = state[@"name"];
  _serverURL = [NSURL URLWithString:state[@"server"]];
  _lastSequence = [state[@"sequence"] longLongValue];
  for (NSDictionary *entry in state[@"rooms"]) {
    CHRoom *room = [[CHRoom alloc] initWithJSON:entry];
    if (!room) continue;
    [_rooms addObject:room];
    for (CHMessage *message in room.messages) {
      // The app ended before the server had answered. Its client id keeps a second copy from appearing.
      if (message.isPending) message.state = CHMessageStateFailed;
    }
  }
}

- (void)save {
  if (!_token) return;
  NSDictionary *state = @{
    @"token" : _token,
    @"name" : _userName,
    @"server" : _serverURL.absoluteString,
    @"sequence" : @(_lastSequence),
    @"rooms" : [_rooms valueForKey:@"JSON"],
  };
  NSError *error = nil;
  NSData *data = [NSJSONSerialization dataWithJSONObject:state options:0 error:&error];
  if (![data writeToURL:[CHChatService.folder URLByAppendingPathComponent:@"state.json"] options:NSDataWritingAtomic error:&error]) {
    NSLog(@"Chat: cannot save: %@", error);
  }
}

#pragma mark - Account

- (NSMutableURLRequest *)requestForPath:(NSString *)path JSON:(NSDictionary *)json {
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[_serverURL URLByAppendingPathComponent:path]];
  if (_token) [request setValue:[@"Bearer " stringByAppendingString:_token] forHTTPHeaderField:@"Authorization"];
  if (json) {
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
  }
  return request;
}

- (void)joinServer:(NSURL *)url name:(NSString *)name completion:(void (^)(NSError *))completion {
  _serverURL = url;
  NSURLRequest *request = [self requestForPath:@"join" JSON:@{@"name" : name}];
  [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (!error && (status != 200 || ![json isKindOfClass:NSDictionary.class] || !json[@"token"])) {
      NSString *reason = [json isKindOfClass:NSDictionary.class] ? json[@"error"] : nil;
      error = [NSError errorWithDomain:@"CHErrorDomain"
                                  code:status
                              userInfo:@{NSLocalizedDescriptionKey : reason ?: CHLocalized(@"This is not a chat server.")}];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (error) {
        self->_serverURL = nil;
        completion(error);
        return;
      }
      [self didJoinAs:name answer:json];
      completion(nil);
    });
  }] resume];
}

- (void)didJoinAs:(NSString *)name answer:(NSDictionary *)json {
  _userName = [name copy];
  _token = [json[@"token"] copy];
  _lastSequence = 0;
  for (NSDictionary *entry in json[@"rooms"]) {
    CHRoom *room = [[CHRoom alloc] initWithJSON:entry];
    if (room) [_rooms addObject:room];
  }
  [self save];
  [self post:CHAccountDidChangeNotification object:nil];
  [self enterForeground];
  UNAuthorizationOptions options = UNAuthorizationOptionBadge | UNAuthorizationOptionAlert | UNAuthorizationOptionSound;
  [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:options
                                                                    completionHandler:^(BOOL granted, NSError *error) {
    // Not on the main queue.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateBadge]; });
  }];
}

- (void)leave {
  [_stream stop];
  _stream = nil;
  [_uploads cancelAllOperations];
  [_rooms removeAllObjects];
  [_images removeAllObjects];
  _token = nil;
  _userName = nil;
  _serverURL = nil;
  _pendingCount = 0;
  [NSFileManager.defaultManager removeItemAtURL:CHChatService.folder error:NULL];
  [self updateBadge];
  [self post:CHAccountDidChangeNotification object:nil];
}

- (void)updateBadge {
  UIApplication.sharedApplication.applicationIconBadgeNumber = (NSInteger)self.totalUnread;
}

#pragma mark - Foreground and background

- (void)enterForeground {
  if (!self.isJoined) return;
  [self endBackgroundTask];
  if (!_stream) {
    _stream = [[CHEventStream alloc] initWithBaseURL:_serverURL token:_token];
    _stream.lastSequence = _lastSequence;
    _stream.delegate = self;
  }
  [_stream start];
}

- (void)enterBackground {
  if (!self.isJoined) return;
  [_stream stop];
  [self save];
  if (_pendingCount == 0 || _backgroundTask != UIBackgroundTaskInvalid) return;
  _backgroundTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Finish sending" expirationHandler:^{
    [self save];
    [self endBackgroundTask];
  }];
}

- (void)endBackgroundTask {
  if (_backgroundTask == UIBackgroundTaskInvalid) return;
  [UIApplication.sharedApplication endBackgroundTask:_backgroundTask];
  _backgroundTask = UIBackgroundTaskInvalid;
}

- (void)didFinishOne {
  if (_pendingCount > 0) _pendingCount--;
  [self save];
  if (_pendingCount == 0) [self endBackgroundTask];
}

#pragma mark - Events

- (CHRoom *)roomWithID:(NSString *)roomID {
  return [_rooms filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"roomID == %@", roomID]].firstObject;
}

- (void)eventStream:(CHEventStream *)stream didChangeConnected:(BOOL)connected {
  [self post:CHRoomsDidChangeNotification object:nil];
}

- (void)eventStream:(CHEventStream *)stream didReceiveEvent:(NSDictionary *)event {
  _lastSequence = stream.lastSequence;
  NSString *type = event[@"type"];
  CHRoom *room = [self roomWithID:event[@"room"]];
  if (!room) return;
  if ([type isEqual:@"message"]) {
    [self receiveMessage:event inRoom:room];
  } else if ([type isEqual:@"receipt"]) {
    CHMessage *message = [room messageWithClientID:event[@"client_id"]];
    CHMessageState state = [event[@"state"] isEqual:@"read"] ? CHMessageStateRead : CHMessageStateDelivered;
    if (message.isOutgoing && state > message.state) [self setState:state ofMessage:message];
  } else if ([type isEqual:@"typing"]) {
    [NSNotificationCenter.defaultCenter postNotificationName:CHTypingNotification object:room userInfo:@{@"from" : event[@"from"] ?: @""}];
  }
}

- (void)receiveMessage:(NSDictionary *)event inRoom:(CHRoom *)room {
  if ([room messageWithClientID:event[@"client_id"]]) return;  // this user's own, coming back
  CHMessage *message = [[CHMessage alloc] initWithJSON:event];
  if (!message) return;
  message.state = message.isOutgoing ? CHMessageStateSent : CHMessageStateReceived;
  NSUInteger index = [room.messages indexOfObject:message
                                    inSortedRange:NSMakeRange(0, room.messages.count)
                                          options:NSBinarySearchingInsertionIndex | NSBinarySearchingLastEqual
                                  usingComparator:^NSComparisonResult(CHMessage *a, CHMessage *b) { return [a.date compare:b.date]; }];
  [room.messages insertObject:message atIndex:index];
  BOOL seen = room == self.openRoom && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
  if (!message.isOutgoing && !seen) room.unread++;
  [self updateBadge];
  [self post:CHRoomDidChangeNotification object:room];
  [self post:CHRoomsDidChangeNotification object:nil];
}

- (void)setOpenRoom:(CHRoom *)openRoom {
  _openRoom = openRoom;
  if (openRoom.unread == 0) return;
  openRoom.unread = 0;
  [self updateBadge];
  [self post:CHRoomsDidChangeNotification object:nil];
}

#pragma mark - Sending

- (void)setState:(CHMessageState)state ofMessage:(CHMessage *)message {
  message.state = state;
  [self post:CHMessageDidChangeNotification object:message];
}

- (CHMessage *)addMessageWithText:(NSString *)text toRoom:(CHRoom *)room state:(CHMessageState)state {
  CHMessage *message = [CHMessage new];
  message.clientID = NSUUID.UUID.UUIDString;
  message.roomID = room.roomID;
  message.text = text;
  message.date = NSDate.date;
  message.state = state;
  [room.messages addObject:message];
  _pendingCount++;
  return message;
}

- (void)sendText:(NSString *)text toRoom:(CHRoom *)room {
  CHMessage *message = [self addMessageWithText:text toRoom:room state:CHMessageStateSending];
  [self post:CHRoomDidChangeNotification object:room];
  [self post:CHRoomsDidChangeNotification object:nil];
  [self sendMessage:message attempt:1];
}

- (void)sendMessage:(CHMessage *)message attempt:(NSUInteger)attempt {
  if (!self.isJoined) return;
  NSMutableDictionary *json = [@{@"room" : message.roomID, @"client_id" : message.clientID, @"text" : message.text} mutableCopy];
  json[@"attachment"] = message.attachment;
  NSURLRequest *request = [self requestForPath:@"messages" JSON:json];
  [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    dispatch_async(dispatch_get_main_queue(), ^{ [self message:message didGetStatus:status attempt:attempt]; });
  }] resume];
}

- (void)message:(CHMessage *)message didGetStatus:(NSInteger)status attempt:(NSUInteger)attempt {
  if (status == 200 || status == 201) {
    if (message.state < CHMessageStateSent) [self setState:CHMessageStateSent ofMessage:message];  // a receipt can be faster
    [self didFinishOne];
    return;
  }
  // No answer, too many requests or an overloaded server: later may be better. Other refusals are final.
  BOOL temporary = status == 0 || status == 429 || status >= 500;
  if (!temporary || attempt >= kMaxAttempts) {
    [self setState:CHMessageStateFailed ofMessage:message];
    [self didFinishOne];
    return;
  }
  [self setState:CHMessageStateRetrying ofMessage:message];
  NSTimeInterval delay = kFirstRetryDelay * (1 << (attempt - 1));
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self sendMessage:message attempt:attempt + 1];
  });
}

- (void)retryMessage:(CHMessage *)message {
  if (message.state != CHMessageStateFailed) return;
  _pendingCount++;
  if (message.localImage && !message.attachment) {
    [self uploadImageOfMessage:message after:nil];
  } else {
    [self setState:CHMessageStateSending ofMessage:message];
    [self sendMessage:message attempt:1];
  }
}

#pragma mark - Pictures

- (NSURL *)URLOfLocalImage:(NSString *)name {
  return [CHChatService.folder URLByAppendingPathComponent:name];
}

- (void)sendImage:(UIImage *)image toRoom:(CHRoom *)room {
  CHMessage *message = [self addMessageWithText:@"" toRoom:room state:CHMessageStateUploading];
  message.localImage = [message.clientID stringByAppendingPathExtension:@"jpg"];
  [_images setObject:image forKey:message.localImage];
  [self post:CHRoomDidChangeNotification object:room];
  CHCompressOperation *compress = [[CHCompressOperation alloc] initWithImage:image
                                                                     fileURL:[self URLOfLocalImage:message.localImage]
                                                                   maxPixels:1024];
  [_uploads addOperation:compress];
  [self uploadImageOfMessage:message after:compress];
}

/// Compress, then upload, then send the message that names the upload: each depends on the one before.
- (void)uploadImageOfMessage:(CHMessage *)message after:(NSOperation *)compress {
  message.uploadProgress = 0;
  [self setState:CHMessageStateUploading ofMessage:message];
  CHUploadOperation *upload = [[CHUploadOperation alloc] initWithRequest:[self requestForPath:@"upload" JSON:nil]
                                                                  fields:@{@"room" : message.roomID, @"client_id" : message.clientID}
                                                                 fileURL:[self URLOfLocalImage:message.localImage]];
  upload.progressHandler = ^(double fraction) {
    message.uploadProgress = (float)fraction;
    if (message.state == CHMessageStateUploading) [self post:CHMessageDidChangeNotification object:message];
  };
  if (compress) [upload addDependency:compress];
  NSBlockOperation *finish = [NSBlockOperation blockOperationWithBlock:^{
    if (upload.isCancelled) return;
    message.attachment = upload.attachment;
    if (upload.attachment) {
      [self setState:CHMessageStateSending ofMessage:message];
      [self sendMessage:message attempt:1];
    } else {
      NSLog(@"Chat: upload failed: %@", upload.error.localizedDescription);
      [self setState:CHMessageStateFailed ofMessage:message];
      [self didFinishOne];
    }
  }];
  [finish addDependency:upload];
  [_uploads addOperation:upload];
  [NSOperationQueue.mainQueue addOperation:finish];
}

- (UIImage *)imageForMessage:(CHMessage *)message {
  NSString *key = message.localImage ?: message.attachment;
  if (!key) return nil;
  UIImage *image = [_images objectForKey:key];
  if (image) return image;
  if (message.localImage) {
    image = [UIImage imageWithContentsOfFile:[self URLOfLocalImage:message.localImage].path];
    if (image) [_images setObject:image forKey:key];
    return image;
  }
  NSURLRequest *request = [self requestForPath:[@"attachments" stringByAppendingPathComponent:key] JSON:nil];
  [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    UIImage *loaded = data && ((NSHTTPURLResponse *)response).statusCode == 200 ? [UIImage imageWithData:data] : nil;
    if (!loaded) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      [self->_images setObject:loaded forKey:key];
      [self post:CHMessageDidChangeNotification object:message];
    });
  }] resume];
  return nil;
}

@end
