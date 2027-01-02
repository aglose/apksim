// Reader sessions, their sheet, and the control command `nfc`.
#import "NFC_Private.h"

static NSMutableDictionary *gTag;
static NFCReaderSession *gSession;  // one at a time, as long as it is active
static BOOL gOff;
#define NFC @synchronized([NFCReaderSession class])
NSMutableDictionary *ApxNFCPresent(void) {
  NFC { return gTag; }
}
static const double kSessionLasts = 60;

NSString *ApxNFCHex(NSData *data) {
  NSMutableString *s = [NSMutableString string];
  const uint8_t *b = data.bytes;
  for (NSUInteger i = 0; i < data.length; i++) [s appendFormat:@"%02X", b[i]];
  return s;
}
NSData *ApxNFCBytes(id text) {
  if (![text isKindOfClass:[NSString class]] || [text length] > 1 << 18) return nil;
  if ([text hasPrefix:@"text:"]) return [[text substringFromIndex:5] dataUsingEncoding:NSUTF8StringEncoding];
  NSMutableData *d = [NSMutableData data];
  int high = -1;
  for (const char *c = [text UTF8String]; c && *c; c++) {
    if (*c == ' ' && high < 0) continue;
    int n = *c >= '0' && *c <= '9' ? *c - '0' : (*c | 32) >= 'a' && (*c | 32) <= 'f' ? (*c | 32) - 'a' + 10 : -1;
    if (n < 0) return nil;
    if (high < 0) { high = n; continue; }
    uint8_t byte = (uint8_t)(high << 4 | n);
    [d appendBytes:&byte length:1];
    high = -1;
  }
  return high < 0 ? d : nil;
}

// ---- The sheet. UNDOCUMENTED: its words and looks ----
static ApxSystemWindow *gSheet;
static UILabel *gMessage;
@interface ApxNFCSheet : UIViewController
@end
@implementation ApxNFCSheet
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *card = [UIView new];
  card.backgroundColor = UIColor.secondarySystemBackgroundColor;
  card.layer.cornerRadius = 30;
  UILabel *title = [UILabel new];
  title.text = @"Ready to Scan";
  title.font = [UIFont systemFontOfSize:24];
  title.textColor = UIColor.secondaryLabelColor;
  title.textAlignment = NSTextAlignmentCenter;
  gMessage = [UILabel new];
  gMessage.numberOfLines = 0;
  gMessage.textAlignment = NSTextAlignmentCenter;
  UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
  [cancel setTitle:@"Cancel" forState:UIControlStateNormal];
  [cancel addTarget:self action:@selector(_apxCancel) forControlEvents:UIControlEventTouchUpInside];
  UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ title, gMessage, cancel ]];
  all.axis = UILayoutConstraintAxisVertical;
  all.spacing = 24;
  [self.view addSubview:card];
  [card addSubview:all];
  card.translatesAutoresizingMaskIntoConstraints = all.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8],
    [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-8],
    [card.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-8],
    [all.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:24],
    [all.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-24],
    [all.topAnchor constraintEqualToAnchor:card.topAnchor constant:28],
    [all.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-28],
  ]];
}
- (void)_apxCancel { [gSession _apxEnd:NFCReaderSessionInvalidationErrorUserCanceled]; }
@end

@implementation NFCReaderSession {
  NSString *_message;
  BOOL _begun;
}
- (instancetype)initApxDelegate:(id)delegate queue:(dispatch_queue_t)queue {
  if ((self = [super init])) {
    _delegate = delegate;
    _sessionQueue = queue ?: dispatch_queue_create("CoreNFC", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}
+ (BOOL)readingAvailable { return !gOff; }
- (BOOL)isReady { return self.apxActive; }
- (NSString *)alertMessage {
  @synchronized(self) { return _message ?: @""; }
}
- (void)setAlertMessage:(NSString *)message {
  @synchronized(self) { _message = [message copy]; }
  ApxOnMain(^{ if (gSession == self) gMessage.text = message; });
}
- (void)beginSession {
  BOOL busy, again;
  NFC {
    again = _begun;
    _begun = YES;
    busy = gSession != nil;
    if (!busy && !again && !gOff) {
      gSession = self;
      self.apxActive = YES;
    }
  }
  if (again) {
    apx_log("CoreNFC: a session begins once: make another one");
    return;
  }
  NSInteger refused = gOff ? NFCReaderErrorUnsupportedFeature : busy ? NFCReaderSessionInvalidationErrorSystemIsBusy : -1;
  if (refused < 0 && !ApxUsage(@"NFCReaderUsageDescription")) {
    apx_log("CoreNFC: Info.plist has no NFCReaderUsageDescription, so the session ends at once");
    refused = NFCReaderErrorSecurityViolation;
  }
  if (refused >= 0) {
    self.apxActive = YES;
    [self _apxEnd:refused];
    return;
  }
  ApxOnMain(^{
    if (!self.apxActive) return;
    gSheet = [[ApxSystemWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gSheet.rootViewController = [ApxNFCSheet new];
    gSheet.hidden = NO;
    gMessage.text = self.alertMessage;
  });
  dispatch_async(_sessionQueue, ^{ [self _apxActive]; });
  [self _apxPoll];
  __weak NFCReaderSession *weak = self;
  ApxAfter(kSessionLasts, ^{ [weak _apxEnd:NFCReaderSessionInvalidationErrorSessionTimeout]; });
}
- (void)invalidateSession { [self _apxEnd:NFCReaderSessionInvalidationErrorUserCanceled]; }  // UNDOCUMENTED: the error of it
- (void)invalidateSessionWithErrorMessage:(NSString *)message {
  self.alertMessage = message;
  apx_log([@"CoreNFC: the session ends with the message: " stringByAppendingString:message ?: @""].UTF8String);
  [self invalidateSession];
}
- (void)_apxEnd:(NSInteger)code {
  // `gSession` can be the last to hold it.
  __attribute__((objc_precise_lifetime)) NFCReaderSession *keep = self;
  (void)keep;
  NFC {
    if (!self.apxActive) return;
    self.apxActive = NO;
    if (gSession == self) {
      gSession = nil;
      ApxOnMain(^{
        if (gSession) return;
        gSheet.hidden = YES;
        gSheet = nil;
      });
    }
  }
  dispatch_async(_sessionQueue, ^{
    self->_connected = nil;
    [self _apxEnded:ApxNFCError(code)];
  });
}
// Looks for a tag, now and after each polling; one that is there is found at once.
- (void)_apxPoll {
  dispatch_async(_sessionQueue, ^{
    NSUInteger round = ++self->_round;
    self->_connected = nil;
    // UNDOCUMENTED: how long a search takes.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), self->_sessionQueue, ^{
      NSMutableDictionary *about = ApxNFCPresent();
      if (self.apxActive && round == self->_round && about) [self _apxFound:[ApxNFCTag tagAbout:about session:self]];
    });
  });
}
- (void)_apxConnect:(id)tag done:(void (^)(NSError *))done {
  dispatch_async(_sessionQueue, ^{
    NSInteger e = !self.apxActive ? NFCReaderTransceiveErrorSessionInvalidated
                  : ![tag isKindOfClass:[ApxNFCTag class]] || !((ApxNFCTag *)tag).isAvailable ? NFCReaderTransceiveErrorTagConnectionLost : -1;
    if (e < 0) self->_connected = tag;
    done(e < 0 ? nil : ApxNFCError(e));
  });
}
- (void)_apxActive {
  if ([_delegate respondsToSelector:@selector(readerSessionDidBecomeActive:)]) [_delegate readerSessionDidBecomeActive:(id)self];
}
- (void)_apxFound:(ApxNFCTag *)tag {}
- (void)_apxEnded:(NSError *)error { [_delegate readerSession:(id)self didInvalidateWithError:error]; }
@end

@implementation NFCNDEFReaderSession {
  BOOL _once;
}
- (instancetype)initWithDelegate:(id<NFCNDEFReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue invalidateAfterFirstRead:(BOOL)once {
  if ((self = [super initApxDelegate:delegate queue:queue])) _once = once;
  return self;
}
- (void)_apxFound:(ApxNFCTag *)tag {
  NFCNDEFMessage *m = [tag apxMessage];
  if ([self.delegate respondsToSelector:@selector(readerSession:didDetectTags:)]) {
    [self.delegate readerSession:self didDetectTags:@[ tag ]];
    return;
  }
  if (!m.records.count) return;
  [self.delegate readerSession:self didDetectNDEFs:@[ m ]];
  if (_once) [self _apxEnd:NFCReaderSessionInvalidationErrorFirstNDEFTagRead];
}
- (void)connectToTag:(id<NFCNDEFTag>)tag completionHandler:(void (^)(NSError *))done { [self _apxConnect:tag done:done]; }
- (void)restartPolling {
  if ([self.delegate respondsToSelector:@selector(readerSession:didDetectTags:)]) [self _apxPoll];
}
@end

@implementation NFCTagReaderSession {
  NFCTagReaderSessionConfiguration *_configuration;
}
static NSArray<NSString *> *upper(NSArray *given, NSString *key) {
  id all = given ?: [NSBundle.mainBundle objectForInfoDictionaryKey:key];
  return [all isKindOfClass:[NSArray class]] ? [all valueForKey:@"uppercaseString"] : @[];
}
- (instancetype)initWithConfiguration:(NFCTagReaderSessionConfiguration *)configuration delegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue {
  if ((self = [super initApxDelegate:delegate queue:queue])) _configuration = configuration;
  return self;
}
- (instancetype)initWithPollingOption:(NFCPollingOption)option delegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue {
  if (!option) return nil;
  NFCTagReaderSessionConfiguration *c = [NFCTagReaderSessionConfiguration new];
  c.polling = option;
  return [self initWithConfiguration:c delegate:delegate queue:queue];
}
- (id<NFCTag>)connectedTag { return _connected; }
- (void)connectToTag:(id<NFCTag>)tag completionHandler:(void (^)(NSError *))done { [self _apxConnect:tag done:done]; }
- (void)restartPolling { [self _apxPoll]; }
- (void)restartPollingWithConfiguration:(NFCTagReaderSessionConfiguration *)configuration {
  dispatch_async(self.sessionQueue, ^{ self->_configuration = configuration; });
  [self _apxPoll];
}
- (void)_apxFound:(ApxNFCTag *)tag {
  NFCPollingOption o = _configuration.polling;
  BOOL felica = tag->_type == NFCTagTypeFeliCa, card = tag->_type == NFCTagTypeISO7816Compatible;
  if (!(o & (tag->_type == NFCTagTypeISO15693 ? NFCPollingISO15693 : felica ? NFCPollingISO18092 : NFCPollingISO14443))) return;
  if (card) {  // the reader selects the first of the app's applications that the card has
    NSString *own = ApxNFCHex(ApxNFCBytes(tag->_about[@"aid"]));
    NSArray *may = upper(_configuration.iso7816SelectIdentifiers, @"com.apple.developer.nfc.readersession.iso7816.select-identifiers");
    if (![may containsObject:own]) {
      apx_log("CoreNFC: the card has none of the applications that the app may select, so it is not told of it");
      return;
    }
    tag->_aid = own;
  }
  if (felica && ![upper(_configuration.felicaSystemCodes, @"com.apple.developer.nfc.readersession.felica.systemcodes")
                    containsObject:ApxNFCHex(ApxNFCBytes(tag->_about[@"systemCode"]))]) {
    apx_log("CoreNFC: the card has none of the system codes that the app may read, so it is not told of it");
    return;
  }
  [self.delegate tagReaderSession:self didDetectTags:@[ (id)tag ]];
}
- (void)_apxActive { [self.delegate tagReaderSessionDidBecomeActive:self]; }
- (void)_apxEnded:(NSError *)error { [self.delegate tagReaderSession:self didInvalidateWithError:error]; }
@end
@implementation NFCPaymentTagReaderSession
- (instancetype)initWithDelegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue {
  NFCTagReaderSessionConfiguration *c = [NFCTagReaderSessionConfiguration new];
  c.polling = NFCPollingISO14443;
  return [self initWithConfiguration:c delegate:delegate queue:queue];
}
@end
@implementation NFCISO15693ReaderSession
- (instancetype)initWithDelegate:(id<NFCReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue { return [super initApxDelegate:delegate queue:queue]; }
- (void)restartPolling { [self _apxPoll]; }
- (void)_apxFound:(ApxNFCTag *)tag {
  if (tag->_type == NFCTagTypeISO15693) [self.delegate readerSession:self didDetectTags:@[ (id)tag ]];
}
@end
@implementation NFCVASReaderSession  // for a wallet's passes: there is no other phone
- (instancetype)initWithVASCommandConfigurations:(NSArray<NFCVASCommandConfiguration *> *)configurations delegate:(id<NFCVASReaderSessionDelegate>)delegate
                                           queue:(dispatch_queue_t)queue {
  return [super initApxDelegate:delegate queue:queue];
}
@end

// ---- The command ----
static NFCNDEFMessage *message(id v, NSString **error) {
  if ([v isKindOfClass:[NSString class]]) {
    NFCNDEFMessage *m = [NFCNDEFMessage ndefMessageWithData:ApxNFCBytes(v)];
    if (!m) *error = @"error: ndef is not the bytes of a message";
    return m;
  }
  NSMutableArray *records = [NSMutableArray array];
  for (NSDictionary *r in [v isKindOfClass:[NSArray class]] && [v count] <= 100 ? v : @[ @0 ]) {
    NFCNDEFPayload *p = nil;
    if (![r isKindOfClass:[NSDictionary class]]) p = nil;
    else if ([r[@"uri"] isKindOfClass:[NSString class]]) p = [NFCNDEFPayload wellKnownTypeURIPayloadWithString:r[@"uri"]];
    else if ([r[@"text"] isKindOfClass:[NSString class]]) {
      NSString *language = [r[@"language"] isKindOfClass:[NSString class]] ? r[@"language"] : @"en";
      p = [NFCNDEFPayload wellKnownTypeTextPayloadWithString:r[@"text"] locale:[NSLocale localeWithLocaleIdentifier:language]];
    } else if ([r[@"format"] isKindOfClass:[NSNumber class]])
      p = [[NFCNDEFPayload alloc] initWithFormat:(NFCTypeNameFormat)([r[@"format"] intValue] & 7) type:ApxNFCBytes(r[@"type"]) identifier:ApxNFCBytes(r[@"id"])
                                         payload:ApxNFCBytes(r[@"payload"])];
    if (!p) {
      *error = @"error: a record of ndef is {\"uri\": …}, {\"text\": …, \"language\": …} or {\"format\": 0-6, \"type\": …, \"id\": …, \"payload\": …}";
      return nil;
    }
    [records addObject:p];
  }
  return [[NFCNDEFMessage alloc] initWithNDEFRecords:records];
}
static NSString *run(NSArray<NSString *> *w, NSString *json) {
  NSString *verb = w.firstObject.lowercaseString ?: @"status";
  if ([verb isEqual:@"on"] || [verb isEqual:@"off"]) {
    gOff = [verb isEqual:@"off"];
    if (gOff) [gSession _apxEnd:NFCReaderSessionInvalidationErrorSessionTerminatedUnexpectedly];
    return @"ok";
  }
  if ([verb isEqual:@"status"]) {
    NSMutableDictionary *tag = ApxNFCPresent();
    return [NSString stringWithFormat:@"%@%@", gOff ? @"off" : gSession ? @"scanning" : @"on", tag ? [@", tag " stringByAppendingString:tag[@"type"] ?: @"mifare"] : @""];
  }
  if ([verb isEqual:@"tag"]) {
    NSMutableDictionary *d = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:NULL];
    if (![d isKindOfClass:[NSMutableDictionary class]]) return @"error: nfc tag JSON, an object";
    NSString *error = nil;
    [d removeObjectForKey:@"message"];
    if (d[@"ndef"]) {
      NFCNDEFMessage *m = message(d[@"ndef"], &error);
      if (!m) return error;
      d[@"message"] = m;
    }
    if (![ApxNFCTag tagAbout:d session:nil]) return @"error: type is iso15693, iso7816, felica or mifare";
    for (NSString *key in @[ @"id", @"aid", @"systemCode", @"pmm", @"historicalBytes" ])
      if (d[key] && !ApxNFCBytes(d[key])) return [NSString stringWithFormat:@"error: %@ is not hex", key];
    NFC { gTag = d; }
    [gSession _apxPoll];
    return @"ok";
  }
  if ([verb isEqual:@"remove"]) {
    NFC { gTag = nil; }
    return @"ok";
  }
  if ([verb isEqual:@"read"]) {  // what is on it now
    NSMutableDictionary *tag = ApxNFCPresent();
    if (!tag) return @"error: no tag is near";
    NSMutableArray *lines = [NSMutableArray array];
    @synchronized(tag) {
      for (NFCNDEFPayload *p in ((NFCNDEFMessage *)tag[@"message"]).records)
        [lines addObject:p.wellKnownTypeURIPayload ? [@"uri " stringByAppendingString:p.wellKnownTypeURIPayload.absoluteString]
                         : [p wellKnownTypeTextPayloadWithLocale:NULL] ? [@"text " stringByAppendingString:[p wellKnownTypeTextPayloadWithLocale:NULL]]
                         : [NSString stringWithFormat:@"format %d %@ %@", p.typeNameFormat, ApxNFCHex(p.type), ApxNFCHex(p.payload)]];
      if ([tag[@"blocks"] isKindOfClass:[NSArray class]]) [lines addObject:[@"blocks " stringByAppendingString:[tag[@"blocks"] componentsJoinedByString:@" "]]];
    }
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"nothing";
  }
  return @"error: nfc on|off|status|tag JSON|read|remove";
}
// `raw` is what follows the first word after `nfc`. The caller frees the answer.
char *ApxNFCCommand(int argc, char **argv, const char *raw) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  return strdup(run(words, @(raw) ?: @"").UTF8String);
}
