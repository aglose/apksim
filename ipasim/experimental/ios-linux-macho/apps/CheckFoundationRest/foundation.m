#import "Check.h"
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

// A server of one connection: sends a greeting, and back what it hears, in capitals.
static int serve(void) {
  int s = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t n = sizeof a;
  bind(s, (struct sockaddr *)&a, n);
  listen(s, 4);
  getsockname(s, (struct sockaddr *)&a, &n);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    for (int k = 0; k < 2; k++) {
      int c = accept(s, NULL, NULL);
      write(c, "hello\n", 6);
      char b[256];
      ssize_t got;
      while ((got = read(c, b, sizeof b)) > 0) {
        for (int i = 0; i < got; i++) b[i] = (char)toupper(b[i]);
        write(c, b, (size_t)got);
      }
      close(c);
    }
    close(s);
  });
  return ntohs(a.sin_port);
}
@interface Listener : NSObject <NSURLSessionStreamDelegate>
@property NSMutableArray<NSString *> *said;
@property NSInputStream *in;
@property NSOutputStream *out;
@property NSError *error;
@end
@implementation Listener
- (void)URLSession:(NSURLSession *)s readClosedForStreamTask:(NSURLSessionStreamTask *)t { [self.said addObject:@"read closed"]; }
- (void)URLSession:(NSURLSession *)s writeClosedForStreamTask:(NSURLSessionStreamTask *)t { [self.said addObject:@"write closed"]; }
- (void)URLSession:(NSURLSession *)s streamTask:(NSURLSessionStreamTask *)t didBecomeInputStream:(NSInputStream *)i outputStream:(NSOutputStream *)o {
  self.in = i, self.out = o;
  [self.said addObject:@"streams"];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e { self.error = e, [self.said addObject:@"done"]; }
@end
void streams(void) {
  int port = serve();
  Listener *l = [Listener new];
  l.said = [NSMutableArray array];
  NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:l delegateQueue:NSOperationQueue.mainQueue];
  NSURLSessionStreamTask *t = [session streamTaskWithHostName:@"127.0.0.1" port:port];
  __block NSString *first, *second;
  __block BOOL wrote = NO, ended = NO;
  [t readDataOfMinLength:6 maxLength:6 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { first = [[NSString alloc] initWithData:d encoding:4]; }];
  [t writeData:[@"abc" dataUsingEncoding:4] timeout:5 completionHandler:^(NSError *e) { wrote = !e; }];
  [t readDataOfMinLength:3 maxLength:100 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { second = [[NSString alloc] initWithData:d encoding:4]; }];
  CHECK(t.state == NSURLSessionTaskStateSuspended && !t.originalRequest);
  [t resume];
  NEED(waits(^{ return (BOOL)(second != nil); }));
  SAME(first, @"hello\n");
  SAME(second, @"ABC");
  CHECK(wrote);
  __block NSError *late;
  [t readDataOfMinLength:1 maxLength:1 timeout:.1 completionHandler:^(NSData *d, BOOL end, NSError *e) { late = e; }];
  NEED(waits(^{ return (BOOL)(late != nil); }));
  CHECK(late.code == NSURLErrorTimedOut);
  // What came for a read that ran out of time is for the next one.
  __block NSString *after;
  late = nil;
  [t readDataOfMinLength:9 maxLength:9 timeout:.5 completionHandler:^(NSData *d, BOOL end, NSError *e) { late = e; }];
  [t writeData:[@"def" dataUsingEncoding:4] timeout:5 completionHandler:^(NSError *e) {}];
  NEED(waits(^{ return (BOOL)(late != nil); }));
  [t readDataOfMinLength:2 maxLength:2 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { after = [[NSString alloc] initWithData:d encoding:4]; }];
  NEED(waits(^{ return (BOOL)(after != nil); }));
  SAME(after, @"DE");
  after = nil;
  [t readDataOfMinLength:1 maxLength:9 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { after = [[NSString alloc] initWithData:d encoding:4]; }];
  NEED(waits(^{ return (BOOL)(after != nil); }));
  SAME(after, @"F");
  [t closeWrite];
  [t readDataOfMinLength:1 maxLength:1 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { ended = end && !d.length; }];
  [t closeRead];
  NEED(waits(^{ return [l.said containsObject:@"done"]; }));
  SAME(l.said, (@[@"write closed", @"read closed", @"done"]));
  CHECK(ended);
  SAME(l.error, nil);

  [l.said removeAllObjects];
  t = [session streamTaskWithHostName:@"127.0.0.1" port:port];
  [t readDataOfMinLength:6 maxLength:6 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) {}];
  __block NSError *few;
  [t readDataOfMinLength:9 maxLength:9 timeout:.5 completionHandler:^(NSData *d, BOOL end, NSError *e) { few = e; }];
  [t writeData:[@"uvw" dataUsingEncoding:4] timeout:5 completionHandler:^(NSError *e) {}];
  [t captureStreams];
  [t resume];
  NEED(waits(^{ return [l.said containsObject:@"done"]; }));
  SAME(l.said, (@[@"streams", @"done"]));
  uint8_t b[8] = {0};
  CHECK(few.code == NSURLErrorTimedOut && [l.in read:b maxLength:8] == 3 && !memcmp(b, "UVW", 3));  // the streams give it as well
  [l.out write:(const uint8_t *)"xyz" maxLength:3];
  CHECK([l.in read:b maxLength:8] == 3 && !memcmp(b, "XYZ", 3));
  [l.in close], [l.out close];

  [l.said removeAllObjects];
  t = [session streamTaskWithHostName:@"127.0.0.1" port:1];
  __block NSError *refused;
  [t readDataOfMinLength:1 maxLength:1 timeout:5 completionHandler:^(NSData *d, BOOL end, NSError *e) { refused = e; }];
  [t resume];
  NEED(waits(^{ return [l.said containsObject:@"done"]; }));
  CHECK(refused.code == NSURLErrorCannotConnectToHost && l.error.code == NSURLErrorCannotConnectToHost);
  t = [session streamTaskWithHostName:@"127.0.0.1" port:1];
  [l.said removeAllObjects];
  [t cancel];
  NEED(waits(^{ return [l.said containsObject:@"done"]; }));
  CHECK(l.error.code == NSURLErrorCancelled);
  [session invalidateAndCancel];
}

void markdown(void) {
  NSError *e;
  NSAttributedStringMarkdownParsingOptions *o = [NSAttributedStringMarkdownParsingOptions new];
  o.interpretedSyntax = NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace;
  o.appliesSourcePositionAttributes = YES;
  NSString *source = @"A **bold *and* so** `code` ~~gone~~ [link *it*](/a 'T') <b> &amp; \\*";
  NSAttributedString *s = [[NSAttributedString alloc] initWithMarkdownString:source options:o baseURL:[NSURL URLWithString:@"https://a.test/x/"] error:&e];
  SAME(s.string, @"A bold and so code gone link it <b> & *");
  NSUInteger (^intent)(NSString *) = ^(NSString *at) { return [[s attribute:NSInlinePresentationIntentAttributeName atIndex:[s.string rangeOfString:at].location effectiveRange:NULL] unsignedIntegerValue]; };
  CHECK(intent(@"A") == 0 && intent(@"bold") == NSInlinePresentationIntentStronglyEmphasized);
  CHECK(intent(@"and") == (NSInlinePresentationIntentStronglyEmphasized | NSInlinePresentationIntentEmphasized));
  CHECK(intent(@"code") == NSInlinePresentationIntentCode && intent(@"gone") == NSInlinePresentationIntentStrikethrough && intent(@"<b>") == NSInlinePresentationIntentInlineHTML);
  SAME([[s attribute:NSLinkAttributeName atIndex:[s.string rangeOfString:@"link"].location effectiveRange:NULL] absoluteString], @"https://a.test/a");
  NSAttributedStringMarkdownSourcePosition *p = [s attribute:NSMarkdownSourcePositionAttributeName atIndex:[s.string rangeOfString:@"code"].location effectiveRange:NULL];
  CHECK(p.startLine == 1 && p.startColumn == 21);
  SAME([source substringWithRange:[p rangeInString:source]], @"`code`");

  s = [[NSAttributedString alloc] initWithMarkdown:[@"# Title\n\nText\nhere\n\n1. one\n2. two\n   - deep\n\n> said\n\n```swift\nlet a = 1\n```\n\n| a | b |\n|---|:-:|\n| c | d |\n\n---\n[x][r]\n\n[r]: http://r.test" dataUsingEncoding:4]
                                           options:nil baseURL:nil error:&e];
  SAME(s.string, @"TitleText hereonetwodeepsaidlet a = 1\nabcd\u2E3Bx");
  NSPresentationIntent *(^block)(NSString *) = ^(NSString *at) { return (NSPresentationIntent *)[s attribute:NSPresentationIntentAttributeName atIndex:[s.string rangeOfString:at].location effectiveRange:NULL]; };
  CHECK(block(@"Title").intentKind == NSPresentationIntentKindHeader && block(@"Title").headerLevel == 1);
  CHECK(block(@"Text").intentKind == NSPresentationIntentKindParagraph && !block(@"Text").parentIntent);
  CHECK(block(@"two").parentIntent.ordinal == 2 && block(@"two").parentIntent.parentIntent.intentKind == NSPresentationIntentKindOrderedList);
  CHECK(block(@"deep").parentIntent.parentIntent.intentKind == NSPresentationIntentKindUnorderedList && block(@"deep").indentationLevel == 1);
  CHECK(block(@"said").parentIntent.intentKind == NSPresentationIntentKindBlockQuote);
  SAME(block(@"let").languageHint, @"swift");
  CHECK(block(@"cd").column == 0 && block(@"cd").parentIntent.row == 1 && block(@"cd").parentIntent.parentIntent.columnCount == 2);
  SAME(block(@"cd").parentIntent.parentIntent.columnAlignments[1], @(NSPresentationIntentTableColumnAlignmentCenter));
  SAME([[s attribute:NSLinkAttributeName atIndex:s.length - 1 effectiveRange:NULL] absoluteString], @"http://r.test");
  NSPresentationIntent *a = [NSPresentationIntent headerIntentWithIdentity:1 level:2 nestedInsideIntent:nil], *b = [NSPresentationIntent headerIntentWithIdentity:5 level:2 nestedInsideIntent:nil];
  CHECK(![a isEqual:b] && [a isEquivalentToPresentationIntent:b]);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:block(@"cd") requiringSecureCoding:YES error:&e];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:NSPresentationIntent.class fromData:kept error:&e], block(@"cd"));
  CHECK(![[NSAttributedString alloc] initWithMarkdown:[NSData dataWithBytes:"\xFF\xFE" length:2] options:nil baseURL:nil error:&e] && e);
  // Marks without an end, and a thousand quotes in each other, come to an end.
  NSString *deep = [@"" stringByPaddingToLength:2000 withString:@"> " startingAtIndex:0], *open = [@"" stringByPaddingToLength:3000 withString:@"[*" startingAtIndex:0];
  CHECK([[NSAttributedString alloc] initWithMarkdownString:deep options:nil baseURL:nil error:&e] && [[NSAttributedString alloc] initWithMarkdownString:open options:nil baseURL:nil error:&e].length);

  NSString *(^plain)(NSString *) = ^(NSString *text) { return [[NSAttributedString alloc] initWithMarkdownString:text options:nil baseURL:nil error:NULL].string; };
  SAME(plain(@"[a]: <"), @"[a]: <");
  SAME(plain(@"[a]: <b"), @"[a]: <b");
  s = [[NSAttributedString alloc] initWithMarkdownString:@"[a] [b [c]][a] [d](<x y> (t)) [e](f(g)) [h](<i<)\n\n[a]: <http://r.test>" options:nil baseURL:nil error:&e];
  SAME(s.string, @"a b [c] d e [h](<i<)");
  SAME([[s attribute:NSLinkAttributeName atIndex:0 effectiveRange:NULL] absoluteString], @"http://r.test");
  SAME([[s attribute:NSLinkAttributeName atIndex:2 effectiveRange:NULL] absoluteString], @"http://r.test");
  SAME([[s attribute:NSLinkAttributeName atIndex:10 effectiveRange:NULL] absoluteString], @"f(g)");
  CHECK(![s attribute:NSLinkAttributeName atIndex:13 effectiveRange:NULL]);
  SAME(plain(@"[a ![i](u) [b](c) d](e)"), @"[a i b d](e)");  // no link in a link, but a picture
  s = [[NSAttributedString alloc] initWithMarkdownString:@"![a](b\\)\\(c 't\\'u') ![](<d\\-e>) ![](f \"\")" options:nil baseURL:nil error:&e];  // backslashes in an address and a title
  SAME([[s attribute:NSImageURLAttributeName atIndex:0 effectiveRange:NULL] relativeString], @"b)(c");
  SAME([s attribute:NSAlternateDescriptionAttributeName atIndex:0 effectiveRange:NULL], @"t'u");
  SAME([[s attribute:NSImageURLAttributeName atIndex:2 effectiveRange:NULL] relativeString], @"d-e");
  SAME([s attribute:NSAlternateDescriptionAttributeName atIndex:4 effectiveRange:NULL], @"");
  NSDictionary *marks = @{@"*foo**bar*" : @"foo**bar", @"foo******bar*********baz" : @"foobar***baz", @"**foo*" : @"*foo", @"*foo**" : @"foo*", @"*foo *bar**" : @"foo bar",
                          @"***foo** bar*" : @"foo bar", @"*a _b* c_ *d*" : @"a _b c_ d", @"~~g~~ ~h ~~i~" : @"g h ~~i", @"a* b* _c* d_ *e*" : @"a* b* c* d e"};
  for (NSString *text in marks) SAME(plain(text), marks[text]);
  source = @"\u00E9\u65E5\U0001F600 *b*\n*c*";
  s = [[NSAttributedString alloc] initWithMarkdownString:source options:o baseURL:nil error:&e];
  p = [s attribute:NSMarkdownSourcePositionAttributeName atIndex:[s.string rangeOfString:@"b"].location effectiveRange:NULL];
  CHECK(p.startLine == 1 && p.startColumn == 12 && p.endLine == 1 && p.endColumn == 12);
  p = [s attribute:NSMarkdownSourcePositionAttributeName atIndex:[s.string rangeOfString:@"c"].location effectiveRange:NULL];
  CHECK(p.startLine == 2 && p.startColumn == 2);
  // 40 KB of what a careless reader goes over again and again. Each is a matter of milliseconds.
  NSString *(^times)(NSString *) = ^(NSString *one) { return [@"" stringByPaddingToLength:40000 withString:one startingAtIndex:0]; };
  NSString *brackets = [[@"" stringByPaddingToLength:20000 withString:@"[" startingAtIndex:0] stringByPaddingToLength:40000 withString:@"]" startingAtIndex:0];
  double slow = MAX(1, NSProcessInfo.processInfo.environment[@"APKSIM_TEST_SLOW"].doubleValue);  // as in tests/apptest.py
  for (NSString *text in @[brackets, [brackets stringByAppendingString:@"\n\n[z]: /u"], times(@"[a]("), times(@"[a](<b "), times(@"[a](b ("), times(@"*a b_ "), times(@"*a* "), times(@"a\n*b* ")]) {
    NSDate *began = NSDate.date;
    NSUInteger got = [[NSAttributedString alloc] initWithMarkdownString:text options:o baseURL:nil error:&e].length + plain(text).length;
    double took = -began.timeIntervalSinceNow;
    check(got && took < 4 * slow, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%@... took %.2f s", [text substringToIndex:6], took]);
  }
}

@interface Thing : NSObject
@property int level;
@property int heard;
@end
@implementation Thing
- (void)observeValueForKeyPath:(NSString *)k ofObject:(id)o change:(NSDictionary *)c context:(void *)x { self.heard += [c[NSKeyValueChangeNewKey] intValue]; }
@end
static NSUInteger sizeOf(const void *p) { return strlen(p) + 1; }
static NSUInteger firstByte(const void *p, NSUInteger (*size)(const void *)) { return *(const uint8_t *)p | 32; }
static BOOL noCase(const void *a, const void *b, NSUInteger (*size)(const void *)) { return !strcasecmp(a, b); }
static int alive;
static void *acquire(const void *p, NSUInteger (*size)(const void *), BOOL copy) { alive++; return memcpy(malloc(size(p)), p, size(p)); }
static void relinquish(const void *p, NSUInteger (*size)(const void *)) { alive--; free((void *)p); }
void values(void) {
  // Strings of C whose case does not matter, copied in.
  NSPointerFunctions *f = [NSPointerFunctions pointerFunctionsWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality | NSPointerFunctionsCopyIn];
  f.sizeFunction = sizeOf, f.hashFunction = firstByte, f.isEqualFunction = noCase, f.acquireFunction = acquire, f.relinquishFunction = relinquish;
  @autoreleasepool {
    NSHashTable *t = [[NSHashTable alloc] initWithPointerFunctions:f capacity:4];
    [t addObject:(__bridge id)(void *)"One"];
    [t addObject:(__bridge id)(void *)"ONE"];
    [t addObject:(__bridge id)(void *)"other"];
    CHECK(t.count == 2 && alive == 2);
    CHECK(t.pointerFunctions.hashFunction == firstByte);
    t = nil;
  }
  CHECK(alive == 0);
  NSPointerArray *plain = [NSPointerArray pointerArrayWithPointerFunctions:[NSPointerFunctions pointerFunctionsWithOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality]];
  [plain addPointer:(void *)8];
  CHECK([plain pointerAtIndex:0] == (void *)8);

  Thing *a = [Thing new], *b = [Thing new], *watcher = [Thing new];
  NSKeyValueSharedObservers *shared = [[NSKeyValueSharedObservers alloc] initWithObservableClass:Thing.class];
  [shared addSharedObserver:watcher forKey:@"level" options:NSKeyValueObservingOptionNew context:NULL];
  NSKeyValueSharedObserversSnapshot *snap = [shared snapshot];
  [a setSharedObservers:snap], [b setSharedObservers:snap];
  a.level = 3, b.level = 4;
  CHECK(watcher.heard == 7);
  [a setSharedObservers:nil];
  a.level = 100;
  CHECK(watcher.heard == 7);
  [b setSharedObservers:nil];

  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"version.txt"];
  [@"one" writeToFile:path atomically:YES encoding:4 error:NULL];
  NSURL *url = [NSURL fileURLWithPath:path];
  NSFileVersion *v = [NSFileVersion currentVersionOfItemAtURL:url];
  CHECK(v && !v.conflict && v.hasLocalContents && fabs(v.modificationDate.timeIntervalSinceNow) < 60);
  SAME([NSFileVersion unresolvedConflictVersionsOfItemAtURL:url], @[]);
  CHECK([NSFileVersion versionOfItemAtURL:url forPersistentIdentifier:v.persistentIdentifier] != nil);
  CHECK(![NSFileVersion currentVersionOfItemAtURL:[url URLByAppendingPathExtension:@"no"]]);

  NSMetadataQuery *q = [NSMetadataQuery new];
  q.searchScopes = @[NSMetadataQueryUbiquitousDocumentsScope];
  q.predicate = [NSPredicate predicateWithFormat:@"%K LIKE '*'", NSMetadataItemFSNameKey];
  __block int seen = 0;
  id one = [NSNotificationCenter.defaultCenter addObserverForName:NSMetadataQueryDidFinishGatheringNotification object:q queue:nil usingBlock:^(NSNotification *n) { seen = q.gathering ? -1 : 1; }];
  CHECK([q startQuery] && q.started && q.gathering);
  NEED(waits(^{ return (BOOL)(seen != 0); }));
  CHECK(seen == 1 && q.resultCount == 0 && !q.gathering);
  [q stopQuery];
  CHECK(q.stopped);
  [NSNotificationCenter.defaultCenter removeObserver:one];

  NSMorphology *m = [NSMorphology new];
  CHECK(m.unspecified);
  m.number = NSGrammaticalNumberPlural, m.grammaticalCase = NSGrammaticalCaseDative;
  CHECK(!m.unspecified && [[m copy] isEqual:m]);
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:[[NSInflectionRuleExplicit alloc] initWithMorphology:m] requiringSecureCoding:YES error:NULL];
  SAME([[NSKeyedUnarchiver unarchivedObjectOfClass:NSInflectionRuleExplicit.class fromData:d error:NULL] morphology], m);
  CHECK([NSInflectionRule canInflectLanguage:@"en"] && NSInflectionRule.automaticRule);
  NSTermOfAddress *they = [NSTermOfAddress localizedForLanguageIdentifier:@"en" withPronouns:@[[[NSMorphologyPronoun alloc] initWithPronoun:@"they" morphology:m dependentMorphology:nil]]];
  SAME(they.pronouns[0].pronoun, @"they");
  CHECK(![they isEqual:NSTermOfAddress.neutral] && [NSTermOfAddress.neutral isEqual:NSTermOfAddress.neutral]);
}
