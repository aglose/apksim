// What libraries take from the system beside the everyday classes: value transformers, tokenizers, @available, notify and asl.
#import "Check.h"
#import <asl.h>
#import <dispatch/dispatch.h>
#import <notify.h>

@interface Reversing : NSValueTransformer
@end
@implementation Reversing
+ (Class)transformedValueClass { return [NSString class]; }
- (id)transformedValue:(NSString *)s {
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = s.length; i-- > 0;) [out appendFormat:@"%C", [s characterAtIndex:i]];
  return out;
}
@end
@interface OneWay : NSValueTransformer
@end
@implementation OneWay
+ (BOOL)allowsReverseTransformation { return NO; }
@end

static NSArray *tokens(NSString *s, CFOptionFlags unit) {
  CFStringTokenizerRef t = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)s, CFRangeMake(0, (CFIndex)s.length), unit, NULL);
  NSMutableArray *all = [NSMutableArray array];
  while (CFStringTokenizerAdvanceToNextToken(t) != kCFStringTokenizerTokenNone) {
    CFRange r = CFStringTokenizerGetCurrentTokenRange(t);
    [all addObject:[s substringWithRange:NSMakeRange((NSUInteger)r.location, (NSUInteger)r.length)]];
  }
  CFRelease(t);
  return all;
}

extern int _availability_version_check(uint32_t count, const uint32_t *versions);  // what compiler-rt in every real app calls
void check_values(void) {
  NSValueTransformer *t = [NSValueTransformer valueTransformerForName:NSNegateBooleanTransformerName];
  SAME([t transformedValue:@YES], @NO);
  SAME([t reverseTransformedValue:@NO], @YES);
  SAME([[NSValueTransformer valueTransformerForName:NSIsNilTransformerName] transformedValue:nil], @YES);
  SAME([[NSValueTransformer valueTransformerForName:NSIsNotNilTransformerName] transformedValue:nil], @NO);
  CHECK([NSValueTransformer valueTransformerForName:@"nobody"] == nil);
  t = [NSValueTransformer valueTransformerForName:@"Reversing"];  // by the name of its class
  SAME([t reverseTransformedValue:@"abc"], @"cba");
  CHECK([NSValueTransformer valueTransformerForName:@"Reversing"] == t && [NSValueTransformer.valueTransformerNames containsObject:@"Reversing"]);
  THROWS(NSInternalInconsistencyException, [[OneWay new] reverseTransformedValue:@1]);
  t = [NSValueTransformer valueTransformerForName:NSSecureUnarchiveFromDataTransformerName];
  SAME([t transformedValue:[t reverseTransformedValue:@{@"a" : @[ @1 ]}]], @{@"a" : @[ @1 ]});

  SAME(tokens(@"Hello, big world 42.", kCFStringTokenizerUnitWord), (@[ @"Hello", @"big", @"world", @"42" ]));
  SAME(tokens(@"One two", kCFStringTokenizerUnitWordBoundary), (@[ @"One", @" ", @"two" ]));
  SAME(tokens(@"First one. Second one.", kCFStringTokenizerUnitSentence), (@[ @"First one. ", @"Second one." ]));
  CFStringRef s = CFSTR("one two three");
  CFStringTokenizerRef k = CFStringTokenizerCreate(NULL, s, CFRangeMake(0, 13), kCFStringTokenizerUnitWord, NULL);
  CHECK(CFStringTokenizerGoToTokenAtIndex(k, 5) != kCFStringTokenizerTokenNone);
  INT(CFStringTokenizerGetCurrentTokenRange(k).location, 4);
  INT(CFStringTokenizerGoToTokenAtIndex(k, 99), kCFStringTokenizerTokenNone);
  CFRelease(k);
  NSMutableString *long_ = [NSMutableString string];
  for (int i = 0; i < 300; i++) [long_ appendFormat:@"%C", (unichar)(0x4E00 + i)];
  CFStringInlineBuffer b;
  CFStringInitInlineBuffer((__bridge CFStringRef)long_, &b, CFRangeMake(10, 280));
  int wrong = 0;
  for (CFIndex i = 0; i < 280; i++) wrong += CFStringGetCharacterFromInlineBuffer(&b, i) != 0x4E00 + 10 + i;
  wrong += CFStringGetCharacterFromInlineBuffer(&b, 3) != 0x4E00 + 13;  // and back
  INT(wrong, 0);
  INT(CFStringGetCharacterFromInlineBuffer(&b, 280), 0);

  NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
  uint32_t now = (uint32_t)(v.majorVersion << 16 | v.minorVersion << 8 | v.patchVersion);
  INT(_availability_version_check(1, (uint32_t[]){2, now}), 1);
  INT(_availability_version_check(1, (uint32_t[]){2, now + 1}), 0);
  INT(_availability_version_check(1, (uint32_t[]){1, 10 << 16}), 0);  // macOS
  BOOL sixteen = NO, far = NO;
  if (@available(iOS 16.0, *)) sixteen = YES;
  if (@available(iOS 99.0, *)) far = YES;
  CHECK(sixteen && !far);

  int token = 0, other = 0;
  __block int heard = 0;
  dispatch_queue_t q = dispatch_queue_create("notify", DISPATCH_QUEUE_SERIAL);
  INT(notify_register_dispatch("dev.apksim.check", &token, q, ^(int who) { heard++; }), NOTIFY_STATUS_OK);
  INT(notify_register_check("dev.apksim.check", &other), NOTIFY_STATUS_OK);
  int changed = 0;
  notify_check(other, &changed);
  INT(changed, 1);  // the first time always
  notify_check(other, &changed);
  INT(changed, 0);
  notify_post("dev.apksim.check");
  notify_check(other, &changed);
  INT(changed, 1);
  dispatch_sync(q, ^{ INT(heard, 1); });
  uint64_t state = 0;
  notify_set_state(token, 77);
  notify_get_state(other, &state);
  INT(state, 77);
  notify_cancel(token);
  notify_post("dev.apksim.check");
  dispatch_sync(q, ^{ INT(heard, 1); });

  aslclient client = asl_open("check", "dev.apksim.facility", 0);
  aslmsg m = asl_new(ASL_TYPE_MSG);
  asl_set(m, ASL_KEY_MSG, "an asl message");
  asl_set(m, ASL_KEY_LEVEL, "4");
  INT(asl_send(client, m), 0);
  asl_free(m);
  aslmsg query = asl_new(ASL_TYPE_QUERY);
  asl_set_query(query, ASL_KEY_FACILITY, "dev.apksim.facility", ASL_QUERY_OP_EQUAL);
  aslresponse found = asl_search(client, query);
  aslmsg first = asl_next(found);
  SAME(first ? @(asl_get(first, ASL_KEY_MSG)) : nil, @"an asl message");
  CHECK(!asl_next(found));
  asl_release(found);
  asl_free(query);
  asl_close(client);
}
