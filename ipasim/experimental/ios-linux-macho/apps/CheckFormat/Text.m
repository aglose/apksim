#import "Check.h"

void CheckSets(void) {
  NSCharacterSet *letters = NSCharacterSet.letterCharacterSet, *digits = NSCharacterSet.decimalDigitCharacterSet;
  OK([letters characterIsMember:'a']);
  OK([letters characterIsMember:0x00e9]);
  OK([letters characterIsMember:0x0301]);  // combining marks are letters here
  OK(![letters characterIsMember:'1']);
  OK([digits characterIsMember:'7']);
  OK([digits characterIsMember:0x0665]);  // Arabic five
  OK(![digits characterIsMember:0x00bd]);
  NSCharacterSet *white = NSCharacterSet.whitespaceCharacterSet,
                 *lines = NSCharacterSet.whitespaceAndNewlineCharacterSet;
  OK([white characterIsMember:' '] && [white characterIsMember:'\t'] && [white characterIsMember:0xa0]);
  OK(![white characterIsMember:'\n']);
  OK([lines characterIsMember:'\n'] && [lines characterIsMember:0x2028]);
  OK([NSCharacterSet.newlineCharacterSet characterIsMember:0x85]);
  OK([NSCharacterSet.punctuationCharacterSet characterIsMember:'-'] &&
     ![NSCharacterSet.punctuationCharacterSet characterIsMember:'+']);
  OK([NSCharacterSet.symbolCharacterSet characterIsMember:'+'] &&
     [NSCharacterSet.symbolCharacterSet characterIsMember:'$']);
  OK([letters longCharacterIsMember:0x1d400]);
  OK([NSCharacterSet.symbolCharacterSet longCharacterIsMember:0x1f600]);
  NSCharacterSet *vowels = [NSCharacterSet characterSetWithCharactersInString:@"aeiou😀"];
  OK([vowels characterIsMember:'e'] && ![vowels characterIsMember:'b']);
  OK([vowels longCharacterIsMember:0x1f600] && ![vowels longCharacterIsMember:0x1f601]);
  OK([vowels.invertedSet characterIsMember:'b'] && ![vowels.invertedSet characterIsMember:'a']);
  OK([[NSCharacterSet characterSetWithRange:NSMakeRange('0', 10)]
      isEqual:[NSCharacterSet characterSetWithCharactersInString:@"9876543210"]]);
  NSMutableCharacterSet *m = [NSMutableCharacterSet characterSetWithCharactersInString:@"abc"];
  [m addCharactersInString:@"xyz"];
  [m removeCharactersInRange:NSMakeRange('b', 1)];
  OK([m characterIsMember:'x'] && ![m characterIsMember:'b'] && [m characterIsMember:'c']);
  [m invert];
  OK(![m characterIsMember:'x'] && [m characterIsMember:'b']);
  [m formIntersectionWithCharacterSet:digits];
  OK([m characterIsMember:'4'] && ![m characterIsMember:'b']);
  [m formUnionWithCharacterSet:NSCharacterSet.uppercaseLetterCharacterSet];
  OK([m isSupersetOfSet:NSCharacterSet.uppercaseLetterCharacterSet] && ![m isSupersetOfSet:letters]);
  EQ([@"  hello \n" stringByTrimmingCharactersInSet:lines], @"hello");
  EQ([@"a1b22c" componentsSeparatedByCharactersInSet:digits], @[@"a", @"b", @"", @"c"]);
  EQ([@"100% sure/ok é" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
     @"100%25%20sure/ok%20%C3%A9");
  OK(![NSCharacterSet.URLHostAllowedCharacterSet characterIsMember:'/'] &&
     [NSCharacterSet.URLPathAllowedCharacterSet characterIsMember:'/']);
  OK([[letters copy] isEqual:letters]);
}

static NSIndexSet *Indexes(NSArray<NSNumber *> *list) {
  NSMutableIndexSet *s = [NSMutableIndexSet indexSet];
  for (NSNumber *n in list) [s addIndex:n.unsignedIntegerValue];
  return s;
}
void CheckIndexes(void) {
  NSMutableIndexSet *s = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)];
  [s addIndex:5];
  [s addIndex:9];
  EQN(s.count, 5);
  EQN(s.firstIndex, 2);
  EQN(s.lastIndex, 9);
  OK([s.description hasSuffix:@"[number of indexes: 5 (in 2 ranges), indexes: (2-5 9)]"]);
  EQN([s indexGreaterThanIndex:5], 9);
  EQN([s indexLessThanIndex:9], 5);
  EQN([s indexGreaterThanOrEqualToIndex:6], 9);
  OK([s indexGreaterThanIndex:9] == NSNotFound);
  OK([s containsIndexesInRange:NSMakeRange(3, 3)] && ![s containsIndexesInRange:NSMakeRange(4, 3)]);
  EQN([s countOfIndexesInRange:NSMakeRange(4, 10)], 3);
  [s shiftIndexesStartingAtIndex:4 by:2];
  EQ(s, Indexes(@[@2, @3, @6, @7, @11]));
  [s shiftIndexesStartingAtIndex:6 by:-3];
  EQ(s, Indexes(@[@2, @3, @4, @8]));
  [s removeIndex:3];
  NSMutableArray *seen = [NSMutableArray array];
  [s enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [seen addObject:@(i)]; }];
  EQ(seen, @[@2, @4, @8]);
  [seen removeAllObjects];
  [s enumerateRangesWithOptions:NSEnumerationReverse
                     usingBlock:^(NSRange r, BOOL *stop) { [seen addObject:NSStringFromRange(r)]; }];
  EQ(seen, @[@"{8, 1}", @"{4, 1}", @"{2, 1}"]);
  NSArray *five = @[@"a", @"b", @"c", @"d", @"e"];
  EQ([five objectsAtIndexes:[s indexesPassingTest:^BOOL(NSUInteger i, BOOL *stop) { return i < 5; }]], @[@"c", @"e"]);
  NSUInteger buffer[4] = {0};
  EQN([s getIndexes:buffer maxCount:4 inIndexRange:NULL], 3);
  EQN(buffer[2], 8);

  NSIndexPath *p = [NSIndexPath indexPathForRow:3 inSection:1];
  EQN(p.section, 1);
  EQN(p.row, 3);
  EQN(p.item, 3);
  EQN(p.length, 2);
  OK([p isEqual:[NSIndexPath indexPathForItem:3 inSection:1]] &&
     p.hash == [NSIndexPath indexPathForItem:3 inSection:1].hash);
  EQN([p compare:[NSIndexPath indexPathForRow:0 inSection:2]], NSOrderedAscending);
  EQN([[p indexPathByAddingIndex:7] indexAtPosition:2], 7);
  EQ([[p indexPathByAddingIndex:7] indexPathByRemovingLastIndex], p);
  OK([p.description hasSuffix:@"{length = 2, path = 1 - 3}"]);
  NSDictionary *byPath = @{p : @"x"};
  EQ(byPath[[NSIndexPath indexPathForRow:3 inSection:1]], @"x");

  NSUUID *u = [[NSUUID alloc] initWithUUIDString:@"e621e1f8-c36c-495a-93fc-0c247a3e6e5f"];
  EQ(u.UUIDString, @"E621E1F8-C36C-495A-93FC-0C247A3E6E5F");
  OK([[NSUUID alloc] initWithUUIDString:@"nope"] == nil);
  uuid_t bytes;
  [u getUUIDBytes:bytes];
  EQN(bytes[0], 0xe6);
  EQ([[NSUUID alloc] initWithUUIDBytes:bytes], u);
  EQN([NSUUID.UUID.UUIDString characterAtIndex:14], '4');
  OK(![NSUUID.UUID isEqual:NSUUID.UUID]);
}

static NSString *Runs(NSAttributedString *s) {
  NSMutableArray *out = [NSMutableArray array];
  [s enumerateAttributesInRange:NSMakeRange(0, s.length) options:0
                     usingBlock:^(NSDictionary *a, NSRange r, BOOL *stop) {
                       NSMutableArray *pairs = [NSMutableArray array];
                       for (NSString *k in [a.allKeys sortedArrayUsingSelector:@selector(compare:)])
                         [pairs addObject:[NSString stringWithFormat:@"%@=%@", k, a[k]]];
                       [out addObject:[NSString stringWithFormat:@"%@[%@]", [s.string substringWithRange:r],
                                                                 [pairs componentsJoinedByString:@","]]];
                     }];
  return [out componentsJoinedByString:@"|"];
}

// A storage of the app's own, as a text view's: only the primitives are there.
@interface Storage : NSMutableAttributedString
@property int edits;
@end
@implementation Storage {
  NSMutableAttributedString *_inner;
}
- (instancetype)init {
  if ((self = [super init])) _inner = [NSMutableAttributedString new];
  return self;
}
- (NSString *)string { return _inner.string; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)i effectiveRange:(NSRangePointer)r {
  return [_inner attributesAtIndex:i effectiveRange:r];
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
  _edits++;
  [_inner replaceCharactersInRange:r withString:s];
}
- (void)setAttributes:(NSDictionary *)a range:(NSRange)r {
  _edits++;
  [_inner setAttributes:a range:r];
}
@end

static void Edit(NSMutableAttributedString *s) {
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"Hello" attributes:@{@"a" : @1}]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@", " attributes:@{@"a" : @1}]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"World"]];
  EQ(Runs(s), @"Hello, [a=1]|World[]");
  [s addAttribute:@"b" value:@2 range:NSMakeRange(3, 6)];
  EQ(Runs(s), @"Hel[a=1]|lo, [a=1,b=2]|Wo[b=2]|rld[]");
  [s replaceCharactersInRange:NSMakeRange(5, 2) withString:@" - "];
  EQ(Runs(s), @"Hel[a=1]|lo - [a=1,b=2]|Wo[b=2]|rld[]");
  [s replaceCharactersInRange:NSMakeRange(0, 0) withString:@">"];  // an insertion at the start looks like what follows
  EQ(Runs(s), @">Hel[a=1]|lo - [a=1,b=2]|Wo[b=2]|rld[]");
  [s replaceCharactersInRange:NSMakeRange(4, 0) withString:@"~"];  // elsewhere like what is before
  EQ(Runs(s), @">Hel~[a=1]|lo - [a=1,b=2]|Wo[b=2]|rld[]");
  [s deleteCharactersInRange:NSMakeRange(5, 7)];
  EQ(Runs(s), @">Hel~[a=1]|rld[]");
  [s removeAttribute:@"a" range:NSMakeRange(0, 5)];
  EQ(Runs(s), @">Hel~rld[]");
  [s insertAttributedString:[[NSAttributedString alloc] initWithString:@"x" attributes:@{@"c" : @3}] atIndex:4];
  [s setAttributes:@{@"c" : @3} range:NSMakeRange(5, 1)];
  EQ(Runs(s), @">Hel[]|x~[c=3]|rld[]");
  [s.mutableString replaceOccurrencesOfString:@"l" withString:@"LL" options:0 range:NSMakeRange(0, s.length)];
  EQ(Runs(s), @">HeLL[]|x~[c=3]|rLLd[]");
  [s setAttributedString:[[NSAttributedString alloc] initWithString:@"new" attributes:@{@"d" : @4}]];
  EQ(Runs(s), @"new[d=4]");
  [s deleteCharactersInRange:NSMakeRange(0, 3)];
  EQN(s.length, 0);
  [s replaceCharactersInRange:NSMakeRange(0, 0) withString:@"bare"];
  EQ(s.string, @"bare");
}

static void RandomEdits(void) {
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:@"0123456789"];
  NSMutableArray<NSNumber *> *model = [NSMutableArray array];
  for (int i = 0; i < 10; i++) [model addObject:@0];
  __block unsigned seed = 7;
  NSUInteger (^next)(NSUInteger) = ^NSUInteger(NSUInteger n) { return ((seed = seed * 1103515245 + 12345) >> 16) % n; };
  BOOL same = YES;
  for (int step = 0; step < 3000 && same; step++) {
    NSUInteger at = next(model.count + 1), length = next(MIN(model.count - at, 6ul) + 1), kind = next(4);
    NSRange range = NSMakeRange(at, length);
    if (kind == 0) {
      NSNumber *v = @(next(3));
      if (v.intValue) [a addAttribute:@"v" value:v range:range];
      else [a removeAttribute:@"v" range:range];
      for (NSUInteger i = at; i < at + length; i++) model[i] = v;
    } else if (kind == 1 || model.count > 60) {
      [a deleteCharactersInRange:range];
      [model removeObjectsInRange:range];
    } else if (kind == 2) {
      NSUInteger n = next(4);
      NSNumber *look = !model.count ? @0 : length ? model[at] : model[at ? at - 1 : 0];
      [a replaceCharactersInRange:range withString:[@"abcd" substringToIndex:n]];
      [model removeObjectsInRange:range];
      for (NSUInteger i = 0; i < n; i++) [model insertObject:look atIndex:at];
    } else {
      NSNumber *v = @(1 + next(2));
      NSMutableAttributedString *piece = [[NSMutableAttributedString alloc] initWithString:@"xyz"
                                                                                attributes:@{@"v": v}];
      [piece removeAttribute:@"v" range:NSMakeRange(1, 1)];
      [a replaceCharactersInRange:range withAttributedString:piece];
      [model removeObjectsInRange:range];
      [model insertObject:v atIndex:at];
      [model insertObject:@0 atIndex:at];
      [model insertObject:v atIndex:at];
    }
    same = a.length == model.count;
    NSRange run = {0, 0};
    for (NSUInteger i = 0; i < model.count && same; i++) {
      NSNumber *v = [a attribute:@"v" atIndex:i effectiveRange:&run] ?: @0;
      same = [v isEqual:model[i]] && NSLocationInRange(i, run);
      if (NSMaxRange(run) < model.count && [model[NSMaxRange(run)] isEqual:v]) same = NO;  // not as long as it can be
    }
    if (!same) Report(__FILE__, __LINE__, @"random edits", [NSString stringWithFormat:@"differs after step %d", step]);
  }
  OK(same);
}

void CheckAttributed(void) {
  Edit([NSMutableAttributedString new]);
  Storage *storage = [Storage new];
  Edit(storage);
  OK(storage.edits > 10);
  RandomEdits();

  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"one two three"];
  [s addAttribute:@"k" value:@"v" range:NSMakeRange(4, 3)];
  [s addAttribute:@"z" value:@1 range:NSMakeRange(5, 1)];
  NSRange r;
  EQ([s attribute:@"k" atIndex:4 longestEffectiveRange:&r inRange:NSMakeRange(0, s.length)], @"v");
  EQ(NSStringFromRange(r), @"{4, 3}");
  EQ([s attribute:@"k" atIndex:4 longestEffectiveRange:&r inRange:NSMakeRange(0, 6)], @"v");
  EQ(NSStringFromRange(r), @"{4, 2}");
  OK([s attribute:@"k" atIndex:0 effectiveRange:&r] == nil);
  EQ(NSStringFromRange(r), @"{0, 4}");
  NSMutableArray *seen = [NSMutableArray array];
  [s enumerateAttribute:@"k" inRange:NSMakeRange(0, s.length) options:0 usingBlock:^(id v, NSRange range, BOOL *stop) {
    [seen addObject:[NSString stringWithFormat:@"%@%@", v ?: @"-", NSStringFromRange(range)]];
  }];
  EQ(seen, @[@"-{0, 4}", @"v{4, 3}", @"-{7, 6}"]);
  [seen removeAllObjects];
  [s enumerateAttribute:@"k" inRange:NSMakeRange(2, 8) options:NSAttributedStringEnumerationReverse
             usingBlock:^(id v, NSRange range, BOOL *stop) { [seen addObject:NSStringFromRange(range)]; }];
  EQ(seen, @[@"{7, 3}", @"{4, 3}", @"{2, 2}"]);
  // A block may change what it is given.
  [s enumerateAttribute:@"k" inRange:NSMakeRange(0, s.length) options:0 usingBlock:^(id v, NSRange range, BOOL *stop) {
    if (v) [s replaceCharactersInRange:range withString:@"2"];
  }];
  EQ(s.string, @"one 2 three");
  NSAttributedString *part = [s attributedSubstringFromRange:NSMakeRange(3, 4)];
  EQ(Runs(part), @" []|2[k=v]| t[]");
  NSAttributedString *copy = [s copy];
  [s appendAttributedString:part];
  EQ(copy.string, @"one 2 three");
  OK([copy isEqualToAttributedString:[copy mutableCopy]] && ![copy isEqual:s]);
  OK([copy isEqual:[[NSAttributedString alloc] initWithAttributedString:copy]]);
  EQ([[NSAttributedString alloc] initWithString:@"Hi" attributes:@{@"k" : @"v"}].description, @"Hi{\n    k = v;\n}");
  EQ(Raises(^{ [copy attributesAtIndex:99 effectiveRange:NULL]; }), NSRangeException);
  EQ(Raises(^{ [s addAttribute:@"k" value:@1 range:NSMakeRange(10, 99)]; }), NSRangeException);
  EQ(Raises(^{ (void)[[NSAttributedString alloc] initWithString:(NSString *_Nonnull)nil]; }),
     NSInvalidArgumentException);
}

void CheckScanner(void) {
  NSScanner *s = [NSScanner scannerWithString:@"  42 apples, -7.5e2 pears; 0xFF end"];
  int i = 0;
  double d = 0;
  unsigned x = 0;
  NSString *t = nil;
  OK([s scanInt:&i] && i == 42);
  EQN(s.scanLocation, 4);
  OK(![s scanInt:&i]);
  OK([s scanUpToString:@"," intoString:&t]);
  EQ(t, @"apples");
  OK([s scanString:@"," intoString:NULL]);
  OK([s scanDouble:&d] && d == -750);
  OK(![s scanString:@"apples" intoString:&t]);
  OK([s scanString:@"PEARS" intoString:&t]);  // case does not matter unless asked for
  EQ(t, @"pears");
  OK([s scanUpToCharactersFromSet:NSCharacterSet.decimalDigitCharacterSet intoString:&t]);
  EQ(t, @"; ");
  OK([s scanHexInt:&x] && x == 255);
  OK(!s.atEnd);
  OK([s scanCharactersFromSet:NSCharacterSet.letterCharacterSet intoString:&t] && s.atEnd);
  EQ(t, @"end");

  s = [NSScanner scannerWithString:@"99999999999999999999 -99999999999999999999 7 8"];
  NSInteger n = 0;
  OK([s scanInteger:&n] && n == NSIntegerMax);
  OK([s scanInteger:&n] && n == NSIntegerMin);
  OK([s scanInt:NULL] && [s scanInt:&i] && i == 8 && s.atEnd && ![s scanInt:&i]);
  s = [NSScanner scannerWithString:@"a b"];
  s.charactersToBeSkipped = nil;
  s.caseSensitive = YES;
  OK(![s scanString:@"A" intoString:NULL] && [s scanString:@"a" intoString:NULL] &&
     ![s scanString:@"b" intoString:NULL]);
  OK([s scanString:@" b" intoString:NULL]);
  s = [NSScanner scannerWithString:@"3,25 .5 1. x"];
  s.locale = Locale(@"de_DE");
  OK([s scanDouble:&d] && d == 3.25);
  s.locale = nil;
  OK([s scanDouble:&d] && d == 0.5);
  OK([s scanDouble:&d] && d == 1);
  OK(![s scanDouble:&d]);
  OK([s scanUpToString:@"nowhere" intoString:&t] && s.atEnd);
  EQ(t, @"x");
  NSDecimal dec;
  OK([[NSScanner scannerWithString:@"12345678901234567890.12"] scanDecimal:&dec]);
  EQ([NSDecimalNumber decimalNumberWithDecimal:dec].stringValue, @"12345678901234567890.12");
  EQ(Raises(^{ s.scanLocation = 100; }), NSRangeException);
}
