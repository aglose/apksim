#import "Check.h"
#import <objc/runtime.h>
// A text of what the rules for lines, words, sentences and composed characters look at.
static NSMutableString *random_text(unsigned *seed, int pieces) {
  static NSString *const pool[] = {@"a", @"Bc", @"1", @"23", @".", @",", @"'", @"\u2019", @":", @"-", @" ", @" ", @"\t",
                                   @"\n", @"\r", @"\r\n", @"!", @"?", @"\"", @"\u2029", @"\u2028", @"é", @"\u0301",
                                   @"\u200D", @"\U0001F468", @"\U0001F1E9", @"中", @"か", @"。", @"한"};
  NSMutableString *s = [NSMutableString string];
  while (pieces--) {
    *seed = *seed * 1103515245u + 12345;
    [s appendString:pool[(*seed >> 16) % (sizeof pool / sizeof *pool)]];
  }
  return s;
}
static NSArray *parts(NSString *s, NSRange r, NSStringEnumerationOptions options, NSUInteger most) {
  NSMutableArray *out = [NSMutableArray array];
  [s enumerateSubstringsInRange:r options:options usingBlock:^(NSString *part, NSRange at, NSRange around, BOOL *stop) {
    [out addObject:F(@"%@ %@ %@", NSStringFromRange(at), NSStringFromRange(around), part)];
    *stop = out.count == most;
  }];
  return out;
}
static void check_parts(void) {
  unsigned seed = 1;
  for (int i = 0; i < 1500; i++) @autoreleasepool {
    NSString *s = random_text(&seed, i % 40);
    NSStringEnumerationOptions kind = (NSStringEnumerationOptions)(i % 5) | (i % 2 ? NSStringEnumerationLocalized : 0);
    NSRange all = NSMakeRange(0, s.length), r = i % 3 ? all : NSMakeRange(s.length / 3, s.length / 2);
    NSArray *there = parts(s, r, kind, 0), *back = parts(s, r, kind | NSStringEnumerationReverse, 0);
    SAME(back.reverseObjectEnumerator.allObjects, there);
    if (there.count > 2) SAME(parts(s, r, kind, 2), [there subarrayWithRange:NSMakeRange(0, 2)]);
    __block NSUInteger next = r.location, n = 0;  // what encloses the parts is the whole range, once
    [s enumerateSubstringsInRange:r options:kind | NSStringEnumerationSubstringNotRequired
                       usingBlock:^(NSString *part, NSRange at, NSRange around, BOOL *stop) {
                         NSString *want = [s substringWithRange:at];
                         SAME(F(@"%@ %@ %@", NSStringFromRange(at), NSStringFromRange(around), want), there[n++]);
                         CHECK(!part && around.location == next && NSIntersectionRange(at, around).length == at.length);
                         next = NSMaxRange(around);
                       }];
    INT(n, there.count);
    if (n) INT(next, NSMaxRange(r));
  }
  SAME(parts(@"a\r\nb", NSMakeRange(2, 2), NSStringEnumerationByLines, 0),
       (@[ @"{2, 0} {2, 1} ", @"{3, 1} {3, 1} b" ]));
  SAME(parts(@"a.\r\nb", NSMakeRange(0, 3), NSStringEnumerationBySentences, 0), @[ @"{0, 3} {0, 3} a.\r" ]);
  // The block may change what encloses the part: the enumeration goes on behind it.
  NSMutableString *m = [NSMutableString stringWithString:@"Hello World, and  you"];
  NSMutableArray *seen = [NSMutableArray array];
  [m enumerateSubstringsInRange:NSMakeRange(0, m.length) options:NSStringEnumerationByWords
                     usingBlock:^(NSString *word, NSRange at, NSRange around, BOOL *stop) {
                       SAME([m substringWithRange:at], word);
                       [seen addObject:word];
                       [m replaceCharactersInRange:around withString:word];
                     }];
  SAME(seen, (@[ @"Hello", @"World", @"and", @"you" ]));
  SAME(m, @"HelloWorldandyou");
  [m setString:@"one\ntwo\n\nfour"];
  [m enumerateSubstringsInRange:NSMakeRange(0, m.length) options:NSStringEnumerationByLines
                     usingBlock:^(NSString *line, NSRange at, NSRange around, BOOL *stop) {
                       [m insertString:@"> " atIndex:at.location];
                     }];
  SAME(m, @"> one\n> two\n> \n> four");
  [m enumerateSubstringsInRange:NSMakeRange(0, m.length) options:NSStringEnumerationByWords | NSStringEnumerationReverse
                     usingBlock:^(NSString *word, NSRange at, NSRange around, BOOL *stop) {
                       [m replaceCharactersInRange:at withString:F(@"%lu", word.length)];
                     }];
  SAME(m, @"> 3\n> 3\n> \n> 4");
  // Taking the words one by one costs no more than the text is long: a fraction of a second, not minutes.
  NSString *book = [@"" stringByPaddingToLength:100000 withString:@"never more " startingAtIndex:0];
  double start = NSProcessInfo.processInfo.systemUptime;
  CFStringTokenizerRef t = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)book, CFRangeMake(0, 100000),
                                                   kCFStringTokenizerUnitWord, NULL);
  int words = 0;
  while (NSProcessInfo.processInfo.systemUptime < start + 20 && CFStringTokenizerAdvanceToNextToken(t)) words++;
  INT(words, 18182);
  CFRelease(t);
}
// The classes behind strings and collections, which crash guards look up by name to exchange methods of theirs.
@interface NSObject (Seen)
- (void)seen_insertObject:(id)object atIndex:(NSUInteger)i;
@end
static int inserted;
@implementation NSObject (Seen)
- (void)seen_insertObject:(id)object atIndex:(NSUInteger)i {
  inserted++;
  if (object) [self seen_insertObject:object atIndex:i];
}
@end
static void check_hidden_classes(void) {
#define NAME(object, name) SAME(NSStringFromClass(object_getClass(object)), name)
  NSString *made = [NSString stringWithFormat:@"%d is made at run time", 1], *none = nil;
  NAME(@"literal", @"__NSCFConstantString");
  NAME(made, @"__NSCFString");
  NAME([made mutableCopy], @"__NSCFString");
  NAME(([NSString stringWithFormat:@"%d", 1]), @"NSTaggedPointerString");
  NSString *small = [NSString stringWithFormat:@"%d", 1];
  CHECK([small isEqual:@"1"] && small.hash == @"1".hash);
  CHECK([NSStringFromClass([made classForCoder]) isEqual:@"NSString"]);
  CHECK([NSStringFromClass([[made mutableCopy] classForCoder]) isEqual:@"NSMutableString"]);
  NAME(@[], @"__NSArray0");
  NAME(@[ @1 ], @"__NSSingleObjectArrayI");
  NAME((@[ @1, @2 ]), @"__NSArrayI");
  NAME([NSMutableArray array], @"__NSArrayM");
  NAME(@{}, @"__NSDictionary0");
  NAME(@{@"a" : @1}, @"__NSSingleEntryDictionaryI");
  NAME((@{@"a" : @1, @"b" : @2}), @"__NSDictionaryI");
  NAME([NSMutableDictionary dictionary], @"__NSDictionaryM");
  CHECK([@1 isKindOfClass:objc_getClass("__NSCFNumber")] && [@0.5 isKindOfClass:objc_getClass("__NSCFNumber")]);
  NAME(@YES, @"__NSCFBoolean");
  // A string that is not mutable is of a mutable string's class and says so when it is changed.
  THROWS(NSInvalidArgumentException, [(NSMutableString *)made appendString:@"!"]);
  @try { [(NSMutableString *)made appendString:@"!"]; } @catch (NSException *e) {
    CHECK([e.reason containsString:@"Attempt to mutate immutable object with appendString:"]);
  }
  SAME(made, @"1 is made at run time");
  NSMutableString *growing = [NSMutableString string];
  CHECK(growing.UTF8String && !*growing.UTF8String);
  [growing appendString:@"before"];
  const char *utf8 = growing.UTF8String;
  [growing setString:@"after, and longer than it was before"];
  CHECK(!strcmp(utf8, "before"));  // it lasts as long as the pool
  // A guard of insertObject:atIndex: is one of addObject: as well.
  Class c = objc_getClass("__NSArrayM");
  Method own = class_getInstanceMethod(c, @selector(insertObject:atIndex:)),
         ours = class_getInstanceMethod(NSObject.class, @selector(seen_insertObject:atIndex:));
  class_addMethod(c, @selector(seen_insertObject:atIndex:), method_getImplementation(own), method_getTypeEncoding(own));
  IMP before = method_setImplementation(own, method_getImplementation(ours));
  NSMutableArray *a = [NSMutableArray arrayWithObject:@1];
  [a addObject:none];
  method_setImplementation(own, before);
  CHECK(inserted > 0 && a.count == 1);
}
void check_strings(void) {
  check_hidden_classes();
  check_parts();
  SAME(@"abc", [NSString stringWithUTF8String:"abc"]);
  INT(@"a\u00e9\U0001F600".length, 4);
  INT(@"abc".hash, [NSMutableString stringWithString:@"abc"].hash);
  INT([@"zoë" lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 4);
  CHECK(!strcmp(@"zoë\U0001F600".UTF8String, "zo\xC3\xAB\xF0\x9F\x98\x80"));
  INT([@"abc" characterAtIndex:1], 'b');
  THROWS(NSRangeException, [@"abc" characterAtIndex:3]);
  THROWS(NSRangeException, [@"abc" substringFromIndex:4]);
  SAME([@"hello" substringWithRange:NSMakeRange(1, 3)], @"ell");
  SAME([@"hello" substringToIndex:2], @"he");
  SAME([@"hello" substringFromIndex:5], @"");
  RANGE([@"hello hello" rangeOfString:@"llo"], 2, 3);
  RANGE([@"hello hello" rangeOfString:@"llo" options:NSBackwardsSearch], 8, 3);
  RANGE([@"hello" rangeOfString:@"LL" options:NSCaseInsensitiveSearch], 2, 2);
  RANGE([@"hello" rangeOfString:@"x"], NSNotFound, 0);
  RANGE([@"hello" rangeOfString:@""], NSNotFound, 0);
  RANGE([@"résumé" rangeOfString:@"resume" options:NSDiacriticInsensitiveSearch], 0, 6);
  RANGE([@"hello" rangeOfString:@"lo" options:NSAnchoredSearch | NSBackwardsSearch], 3, 2);
  RANGE([@"cafe\u0301 x" rangeOfString:@"é"], 3, 2);
  RANGE([@"abc123" rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]], 3, 1);
  CHECK([@"hello" hasPrefix:@"he"] && [@"hello" hasSuffix:@"lo"] && ![@"hello" hasPrefix:@""] &&
        [@"hello" containsString:@"ell"]);
  CHECK([@"Hello World" localizedCaseInsensitiveContainsString:@"WORLD"] &&
        [@"Café" localizedStandardContainsString:@"cafe"]);
  INT([@"a" compare:@"b"], NSOrderedAscending);
  INT([@"B" caseInsensitiveCompare:@"b"], NSOrderedSame);
  INT([@"file10" compare:@"file9" options:NSNumericSearch], NSOrderedDescending);
  INT([@"file10" localizedStandardCompare:@"file9"], NSOrderedDescending);
  INT([@"a" compare:@"B"], NSOrderedDescending);
  INT([@"a" localizedCompare:@"B"], NSOrderedAscending);
  CHECK([@"é" isEqualToString:@"é"] && ![@"é" isEqualToString:@"e\u0301"]);
  INT([@"é" compare:@"e\u0301"], NSOrderedSame);
  INT([@"é" compare:@"e\u0301" options:NSLiteralSearch], NSOrderedDescending);
  SAME(@"Straße".uppercaseString, @"STRASSE");
  SAME(@"ÀÉ".lowercaseString, @"àé");
  SAME(@"hello big-world it's".capitalizedString, @"Hello Big-World It's");
  NSLocale *turkish = [NSLocale localeWithLocaleIdentifier:@"tr_TR"],
           *dutch = [NSLocale localeWithLocaleIdentifier:@"nl_NL"];
  SAME([@"istanbul ılık" uppercaseStringWithLocale:turkish], @"\u0130STANBUL ILIK");
  SAME([@"\u0130STANBUL ILIK" lowercaseStringWithLocale:turkish], @"istanbul ılık");
  SAME([@"izmir DIŞ" capitalizedStringWithLocale:turkish], @"\u0130zmir Dış");
  SAME([@"istanbul" uppercaseStringWithLocale:nil], @"ISTANBUL");
  SAME([@"ijmuiden" capitalizedStringWithLocale:dutch], @"IJmuiden");
  SAME(@"ΟΔΟΣ ΣΑΣ".lowercaseString, @"οδος σας");
  SAME([@"a,b,,c" componentsSeparatedByString:@","], @[ @"a", @"b", @"", @"c" ]);
  SAME([@"" componentsSeparatedByString:@","], @[ @"" ]);
  SAME([@"a b\tc" componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet], @[ @"a", @"b", @"c" ]);
  SAME([@"  x y \n" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], @"x y");
  SAME([@"aXbXc" stringByReplacingOccurrencesOfString:@"X" withString:@"--"], @"a--b--c");
  SAME([@"aXbxc" stringByReplacingOccurrencesOfString:@"x" withString:@"" options:NSCaseInsensitiveSearch
                                                range:NSMakeRange(0, 5)],
       @"abc");
  SAME([@"hello" stringByReplacingCharactersInRange:NSMakeRange(0, 1) withString:@"J"], @"Jello");
  SAME([@"ab" stringByPaddingToLength:5 withString:@"xy" startingAtIndex:1], @"abyxy");
  SAME([@"abcdef" stringByPaddingToLength:3 withString:@" " startingAtIndex:0], @"abc");
  SAME(([@"one" stringByAppendingFormat:@" %d", 2]), @"one 2");
  INT(@" 42abc".intValue, 42);
  INT(@"99999999999".intValue, INT_MAX);
  INT(@"-7".integerValue, -7);
  INT(@"9223372036854775808".longLongValue, LLONG_MAX);
  REAL(@"3.25e2x".doubleValue, 325);
  REAL(@".5".floatValue, 0.5);
  REAL(@"abc".doubleValue, 0);
  CHECK(@"YES".boolValue && @"true".boolValue && @"1".boolValue && @"-0012".boolValue && !@"no".boolValue &&
        !@"0".boolValue && !@"".boolValue);
  SAME(@"/a/b/c.tar.gz".lastPathComponent, @"c.tar.gz");
  SAME(@"/a/b/c.tar.gz".pathExtension, @"gz");
  SAME(@"/a/b/c.tar.gz".stringByDeletingPathExtension, @"/a/b/c.tar");
  SAME(@"/a/b/".stringByDeletingLastPathComponent, @"/a");
  SAME(@"/a".stringByDeletingLastPathComponent, @"/");
  SAME([@"/a/" stringByAppendingPathComponent:@"b"], @"/a/b");
  SAME([@"/a/b" stringByAppendingPathExtension:@"txt"], @"/a/b.txt");
  SAME(@"/a//b/./c".pathComponents, @[ @"/", @"a", @"b", @".", @"c" ]);
  SAME(@"/a/../b/./c/".stringByStandardizingPath, @"/b/c");
  CHECK(@"/x".isAbsolutePath && !@"x".isAbsolutePath);
  NSMutableString *m = [NSMutableString stringWithString:@"abc"];
  [m appendString:@"def"];
  [m insertString:@"\u00fc" atIndex:0];
  [m deleteCharactersInRange:NSMakeRange(1, 2)];
  [m replaceCharactersInRange:NSMakeRange(0, 1) withString:@"\U0001F600"];
  [m appendFormat:@"%@", @1];
  SAME(m, @"\U0001F600cdef1");
  INT([m replaceOccurrencesOfString:@"c" withString:@"cc" options:0 range:NSMakeRange(0, m.length)], 1);
  NSString *frozen = [m copy];
  [m setString:@"x"];
  SAME(frozen, @"\U0001F600ccdef1");
  THROWS(NSRangeException, [m insertString:@"y" atIndex:2]);
  THROWS(NSInvalidArgumentException, [m appendString:(id _Nonnull)nil]);
  NSMutableArray *found = [NSMutableArray array];
  [@"One, two three"
      enumerateSubstringsInRange:NSMakeRange(0, 14)
                         options:NSStringEnumerationByWords
                      usingBlock:^(NSString *s, NSRange r, NSRange e, BOOL *stop) { [found addObject:s]; }];
  SAME(found, @[ @"One", @"two", @"three" ]);
  [found removeAllObjects];
  [@"e\u0301\U0001F468\u200D\U0001F469x"
      enumerateSubstringsInRange:NSMakeRange(0, 8)
                         options:NSStringEnumerationByComposedCharacterSequences
                      usingBlock:^(NSString *s, NSRange r, NSRange e, BOOL *stop) { [found addObject:@(r.length)]; }];
  SAME(found, @[ @2, @5, @1 ]);
  [found removeAllObjects];
  [@"a\nb\r\nc" enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) { [found addObject:line]; }];
  SAME(found, @[ @"a", @"b", @"c" ]);
  RANGE([@"a\U0001F600b" rangeOfComposedCharacterSequenceAtIndex:2], 1, 2);
  RANGE([@"ab\ncd\nef" lineRangeForRange:NSMakeRange(4, 0)], 3, 3);
  SAME(@"e\u0301".precomposedStringWithCanonicalMapping, @"\u00e9");
  INT(@"\u00e9".decomposedStringWithCanonicalMapping.length, 2);
  SAME(@"\uFB01".precomposedStringWithCompatibilityMapping, @"fi");
  SAME([@"Ünï" stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil], @"uni");
  SAME([@"Ünï" stringByApplyingTransform:NSStringTransformStripDiacritics reverse:NO], @"Uni");
  SAME([@"a b&c/ü" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
       @"a%20b&c/%C3%BC");
  SAME(@"a%20b%C3%BC".stringByRemovingPercentEncoding, @"a bü");
  SAME(@"%zz".stringByRemovingPercentEncoding, nil);
  SAME([@"ü" dataUsingEncoding:NSUTF8StringEncoding], [NSData dataWithBytes:"\xC3\xBC" length:2]);
  SAME([@"ü" dataUsingEncoding:NSISOLatin1StringEncoding], [NSData dataWithBytes:"\xFC" length:1]);
  SAME([@"ü" dataUsingEncoding:NSASCIIStringEncoding], nil);
  SAME([@"é" dataUsingEncoding:NSNEXTSTEPStringEncoding], [NSData dataWithBytes:"\xdd" length:1]);
  SAME([[NSString alloc] initWithBytes:"\xdd" length:1 encoding:NSNEXTSTEPStringEncoding], @"é");
  SAME([[NSString alloc] initWithBytes:"\xff" length:1 encoding:NSNEXTSTEPStringEncoding], nil);
  NSData *jp = [NSData dataWithBytes:"\033$BF|K\\8l\033(B" length:12];
  SAME([@"日本語" dataUsingEncoding:NSISO2022JPStringEncoding], jp);
  SAME([[NSString alloc] initWithData:jp encoding:NSISO2022JPStringEncoding], @"日本語");
  SAME([[NSString alloc] initWithBytes:"\033(J\\~\033(B" length:8 encoding:NSISO2022JPStringEncoding], @"¥‾");
  SAME([[NSString alloc] initWithBytes:"\033$BF" length:4 encoding:NSISO2022JPStringEncoding], nil);
  SAME([[NSString alloc] initWithBytes:"\033(" length:2 encoding:NSISO2022JPStringEncoding], nil);
  uint8_t piece[8];
  NSRange rest;
  NSUInteger usedBytes;
  CHECK([@"日本" getBytes:piece maxLength:8 usedLength:&usedBytes encoding:NSISO2022JPStringEncoding
                  options:0 range:NSMakeRange(0, 2) remainingRange:&rest]);
  CHECK(usedBytes == 8 && rest.location == 1 && rest.length == 1 && !memcmp(piece, "\033$BF|\033(B", 8));
  INT([@"ab" dataUsingEncoding:NSUTF16StringEncoding].length, 6);
  INT([[[NSString alloc] initWithBytes:"\x01\x02" length:2 encoding:NSUTF16StringEncoding] characterAtIndex:0], 0x102);
  INT([[[NSString alloc] initWithBytes:"\xff\xfe\x01\x02" length:4 encoding:NSUTF16StringEncoding] characterAtIndex:0], 0x201);
  INT([[[NSString alloc] initWithBytes:"\0\0\x01\x02" length:4 encoding:NSUTF32StringEncoding] characterAtIndex:0], 0x102);
  SAME([[NSString alloc] initWithData:[NSData dataWithBytes:"\xff" length:1] encoding:NSUTF8StringEncoding], nil);
  SAME([[NSString alloc] initWithBytes:"a\0b" length:3 encoding:NSUTF8StringEncoding],
       ([NSString stringWithFormat:@"a%Cb", (unichar)0]));
  SAME(([[NSString alloc] initWithCharacters:(unichar[]){0x48, 0x69} length:2]), @"Hi");
  SAME([@"abc" commonPrefixWithString:@"abd" options:0], @"ab");
  THROWS(NSInvalidArgumentException, [[NSString alloc] initWithUTF8String:(const char *_Nonnull)NULL]);
}
void check_format(void) {
  SAME(F(@"%d %i %u %ld %lu %lld %zd", -1, 2, 3u, -4L, 5UL, -6LL, (ssize_t)7), @"-1 2 3 -4 5 -6 7");
  SAME(F(@"%x %X %o %#x %05d|%-5d|%+d|% d", 255, 255, 8, 255, 42, 42, 42, 42), @"ff FF 10 0xff 00042|42   |+42| 42");
  SAME(F(@"%f %.2f %e %g %g %10.3f|", 1.5, 2.005, 12345.678, 0.0001, 1e10, 3.14159),
       @"1.500000 2.00 1.234568e+04 0.0001 1e+10      3.142|");
  SAME(F(@"%s %c %C %%", "utf", 'x', (unichar)0xe9), @"utf x é %");
  SAME(F(@"%@ %@ %@", @"s", @5, nil), @"s 5 (null)");
  SAME(F(@"%5@|%-5@|%.2@", @"ab", @"ab", @"abcd"), @"   ab|ab   |ab");
  SAME(F(@"%2$@ %1$@", @"a", @"b"), @"b a");
  SAME(F(@"%*d|%.*f", 5, 42, 1, 2.25), @"   42|2.2");
  SAME(F(@"%hhd %hd %hu", (char)-1, (short)-2, (unsigned short)65535), @"-1 -2 65535");
  SAME(F(@"%p", (void *)0x1234), @"0x1234");
  SAME(F(@"%.3s|%S", "abcdef", (const unichar[]){0x41, 0x42, 0}), @"abc|AB");
  SAME(F(@"%f %f %F", INFINITY, -INFINITY, NAN), @"inf -inf NAN");
  SAME(F(@"%.0f %.0f %.0f", 0.5, 1.5, 2.5), @"0 2 2");
  SAME(F(@"%a", 1.0), @"0x1p+0");
  SAME(F(@"%.15g %.17g", 0.1, 0.1), @"0.1 0.10000000000000001");
  SAME(F(@"%@", (@[ @"a", @"b c", @1 ])), @"(\n    a,\n    \"b c\",\n    1\n)");
  SAME(F(@"%@", @{@"k" : @"v"}), @"{\n    k = v;\n}");
  SAME(F(@"%@", @[ @[ @1 ] ]), @"(\n        (\n        1\n    )\n)");
  SAME(F(
           @"%@",
           @{@"k" : @{@"x" : @[ @1.5, @"é\"" ]}}),
       @"{\n    k =     {\n        x =         (\n            \"1.5\",\n            \"\\U00e9\\\"\"\n        );\n    "
       @"};\n}");
  NSString *here = NSLocale.currentLocale.localeIdentifier;
  SAME(([NSString localizedStringWithFormat:@"%d", 1234]),
       [here hasPrefix:@"de"] ? @"1.234" : [here isEqual:@"ar_EG"] ? @"١٬٢٣٤" : @"1,234");
  SAME(F(@"%@", [NSNull null]), @"<null>");
  SAME(([[NSString alloc] initWithFormat:@"%d" locale:[NSLocale localeWithLocaleIdentifier:@"en_US"], 1234567]),
       @"1,234,567");
}
// Numbers of an app, with no more than Apple's "Subclassing Notes" ask for: the type, the bytes and that type's accessor. Those that
// Kotlin boxes for Objective-C are of this kind.
#define OWN_NUMBER(name, type, encoding, accessor)            \
  @interface name : NSNumber {                                \
    type _own;                                                \
  }                                                           \
  @end                                                        \
  @implementation name                                        \
  +(instancetype)with : (type)v {                             \
    name *n = [self new];                                     \
    n->_own = v;                                              \
    return n;                                                 \
  }                                                           \
  -(const char *)objCType { return encoding; }                \
  -(void)getValue : (void *)out { *(type *)out = _own; }      \
  -(type)accessor { return _own; }                            \
  @end
OWN_NUMBER(OwnChar, char, "c", charValue)
OWN_NUMBER(OwnShort, short, "s", shortValue)
OWN_NUMBER(OwnInt, int, "i", intValue)
OWN_NUMBER(OwnLong, long long, "q", longLongValue)
OWN_NUMBER(OwnUChar, unsigned char, "C", unsignedCharValue)
OWN_NUMBER(OwnUShort, unsigned short, "S", unsignedShortValue)
OWN_NUMBER(OwnUInt, unsigned, "I", unsignedIntValue)
OWN_NUMBER(OwnULong, unsigned long long, "Q", unsignedLongLongValue)
OWN_NUMBER(OwnFloat, float, "f", floatValue)
OWN_NUMBER(OwnDouble, double, "d", doubleValue)
@interface OwnBytes : NSNumber  // without the accessor
@end
@implementation OwnBytes
- (const char *)objCType { return "i"; }
- (void)getValue:(void *)out { *(int *)out = -9; }
@end
@interface OwnNothing : NSNumber
@end
@implementation OwnNothing
- (const char *)objCType { return "i"; }
@end

static void check_own_numbers(void) {
  NSArray<NSNumber *> *signs = @[ [OwnChar with:-5], [OwnShort with:-5], [OwnInt with:-5], [OwnLong with:-5], [OwnFloat with:-5], [OwnDouble with:-5] ];
  for (NSNumber *n in signs) {
    INT(n.charValue, -5);
    INT(n.shortValue, -5);
    INT(n.intValue, -5);
    INT(n.longValue, -5);
    INT(n.longLongValue, -5);
    INT(n.integerValue, -5);
    REAL(n.floatValue, -5);
    REAL(n.doubleValue, -5);
    CHECK(n.boolValue);
    SAME(n.stringValue, @"-5");
    SAME(n, @-5);
    SAME(@-5, n);
    INT(n.hash, @(-5).hash);
    INT([n compare:@-4.5], NSOrderedAscending);
    INT([@-4 compare:n], NSOrderedDescending);
    SAME(@{@-5 : @"found"}[n], @"found");
    SAME(F(@"%@", n), @"-5");
  }
  NSArray<NSNumber *> *large = @[ [OwnUChar with:200], [OwnUShort with:200], [OwnUInt with:200], [OwnULong with:200] ];
  for (NSNumber *n in large) {
    INT(n.unsignedCharValue, 200);
    INT(n.unsignedShortValue, 200);
    INT(n.unsignedIntValue, 200);
    INT(n.unsignedLongLongValue, 200);
    INT(n.unsignedIntegerValue, 200);
    INT(n.longLongValue, 200);
    REAL(n.doubleValue, 200);
    SAME(n, @200);
  }
  INT([OwnUInt with:UINT_MAX].longLongValue, UINT_MAX);
  SAME([OwnULong with:ULLONG_MAX].stringValue, @"18446744073709551615");
  SAME([OwnULong with:ULLONG_MAX], @(ULLONG_MAX));
  INT([[OwnULong with:ULLONG_MAX] compare:@(LLONG_MAX)], NSOrderedDescending);
  INT([OwnLong with:LLONG_MIN].longLongValue, LLONG_MIN);
  SAME([OwnDouble with:2.5].stringValue, @"2.5");
  SAME([OwnFloat with:0.1f].stringValue, @"0.1");
  CHECK(![OwnDouble with:0].boolValue && [OwnDouble with:0.5].boolValue && ![OwnChar with:0].boolValue);
  long long bridged = 0;
  CHECK(CFNumberGetValue((__bridge CFNumberRef)[OwnInt with:77], kCFNumberSInt64Type, &bridged) && bridged == 77);
  NSData *json = [NSJSONSerialization dataWithJSONObject:@[ [OwnInt with:7], [OwnDouble with:1.5] ] options:0 error:nil];
  SAME([[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding], @"[7,1.5]");
  SAME(([@[ [OwnInt with:3], [OwnLong with:1], @2 ] sortedArrayUsingSelector:@selector(compare:)]), (@[ @1, @2, @3 ]));
  INT([OwnBytes new].longLongValue, -9);
  THROWS(NSInvalidArgumentException, [[OwnNothing new] intValue]);
}

void check_numbers(void) {
  check_own_numbers();
  SAME(@1, @1.0);
  INT(@(1).hash, @(1.0).hash);
  CHECK(@YES == @YES && [@YES isEqual:@1] && (id)@YES == (id)kCFBooleanTrue);
  SAME(@YES.description, @"1");
  SAME(NSStringFromClass([@YES class]), @"__NSCFBoolean");
  CHECK(!strcmp(@YES.objCType, "c") && !strcmp(@(1).objCType, "i") && !strcmp(@(1.5).objCType, "d") &&
        !strcmp(@(1L).objCType, "q") && !strcmp(@(1.5f).objCType, "f") &&
        !strcmp([NSNumber numberWithUnsignedInt:1].objCType, "q"));
  SAME(@(0.1).stringValue, @"0.1");
  SAME(@(0.1f).stringValue, @"0.1");
  SAME(@(1e20).stringValue, @"1e+20");
  SAME(@(16777216.0f).stringValue, @"1.677722e+07");
  SAME(@(1e22).stringValue, @"1e+22");
  SAME(@(1.0).stringValue, @"1");
  SAME(@(-0.5).stringValue, @"-0.5");
  SAME(@(1.0 / 3).stringValue, @"0.3333333333333333");
  SAME(@(ULLONG_MAX).stringValue, @"18446744073709551615");
  SAME(@(INFINITY).stringValue, @"inf");
  INT(@(3.99).intValue, 3);
  INT(@(-3.99).integerValue, -3);
  INT(@(300).unsignedCharValue, 44);
  INT([@1 compare:@2], NSOrderedAscending);
  INT([@(ULLONG_MAX) compare:@(-1)], NSOrderedDescending);
  INT([@2.5 compare:@2], NSOrderedDescending);
  CHECK(![@1 isEqual:@"1"] && [@1 isEqualToNumber:@1.0]);
  CHECK(@(0).boolValue == NO && @(0.1).boolValue == YES);
  NSRange r = NSMakeRange(3, 4);
  NSValue *v = [NSValue valueWithRange:r];
  RANGE(v.rangeValue, 3, 4);
  SAME(v, [NSValue valueWithBytes:&r objCType:@encode(NSRange)]);
  SAME(NSStringFromRange(r), @"{3, 4}");
  RANGE(NSRangeFromString(@"{3, 4}"), 3, 4);
  RANGE(NSIntersectionRange(r, NSMakeRange(5, 10)), 5, 2);
  RANGE(NSUnionRange(r, NSMakeRange(10, 1)), 3, 8);
  CHECK(NSLocationInRange(6, r) && !NSLocationInRange(7, r));
  struct { int a; double b; } s = {1, 2}, t = {0, 0};
  [[NSValue valueWithBytes:&s objCType:@encode(typeof(s))] getValue:&t];
  CHECK(t.a == 1 && t.b == 2);
  CHECK([NSValue valueWithPointer:&s].pointerValue == &s &&
        [NSValue valueWithNonretainedObject:v].nonretainedObjectValue == v);
}
