#import "Bench.h"

@interface StringBench : Bench
@end

@implementation StringBench

+ (NSString *)title { return @"Strings"; }

- (NSArray<NSString *> *)pieces:(NSString *)text by:(NSStringEnumerationOptions)options {
  NSMutableArray *pieces = [NSMutableArray array];
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                           options:options
                        usingBlock:^(NSString *piece, NSRange range, NSRange enclosing, BOOL *stop) { [pieces addObject:piece]; }];
  return pieces;
}

- (void)checkCharacters {
  NSString *family = @"👨‍👩‍👧‍👦", *flags = @"🇸🇪🇳🇴", *thumb = @"👍🏽";
  EXPECT_EQUAL(@(family.length), @11);
  EXPECT_EQUAL([NSValue valueWithRange:[family rangeOfComposedCharacterSequenceAtIndex:4]], [NSValue valueWithRange:NSMakeRange(0, 11)]);
  EXPECT_EQUAL([self pieces:flags by:NSStringEnumerationByComposedCharacterSequences], (@[ @"🇸🇪", @"🇳🇴" ]));
  EXPECT_EQUAL(@([self pieces:thumb by:NSStringEnumerationByComposedCharacterSequences].count), @1);
  EXPECT_EQUAL(@([@"é👍" lengthOfBytesUsingEncoding:NSUTF8StringEncoding]), @6);

  NSString *one = @"caf\u00e9", *two = @"cafe\u0301";
  EXPECT(![one isEqualToString:two]);
  EXPECT([one compare:two] == NSOrderedSame);
  EXPECT([one compare:two options:NSLiteralSearch] != NSOrderedSame);
  EXPECT_EQUAL(two.precomposedStringWithCanonicalMapping, one);
  EXPECT_EQUAL(@(one.decomposedStringWithCanonicalMapping.length), @5);
  EXPECT_EQUAL(@([@"\uac01" decomposedStringWithCanonicalMapping].length), @3);
  EXPECT_EQUAL([NSValue valueWithRange:[one rangeOfString:@"e\u0301"]], [NSValue valueWithRange:NSMakeRange(3, 1)]);
  NSRange found = [@"Mon Résumé" rangeOfString:@"resume" options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
  EXPECT_EQUAL([NSValue valueWithRange:found], [NSValue valueWithRange:NSMakeRange(4, 6)]);
  EXPECT_EQUAL([@"ÅÉÎ" stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil], @"aei");

  // Arabic, with and without vowel marks.
  NSString *hello = @"مرحبا بالعالم", *vowels = @"\u0645\u064f\u062d\u064e\u0645\u0651\u064e\u062f";
  EXPECT_EQUAL([self pieces:hello by:NSStringEnumerationByWords], (@[ @"مرحبا", @"بالعالم" ]));
  EXPECT_EQUAL(@(vowels.length), @8);
  EXPECT_EQUAL(@([self pieces:vowels by:NSStringEnumerationByComposedCharacterSequences].count), @4);
}

- (void)checkOperations {
  EXPECT_EQUAL([@"straße" uppercaseString], @"STRASSE");
  EXPECT_EQUAL([@"i" uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"tr_TR"]], @"\u0130");
  EXPECT_EQUAL([@"hello wORLD" capitalizedString], @"Hello World");
  EXPECT_EQUAL([self pieces:@"It's 5 o'clock, isn't it?" by:NSStringEnumerationByWords], (@[ @"It's", @"5", @"o'clock", @"isn't", @"it" ]));
  EXPECT_EQUAL([self pieces:@"a\r\nb\n\nc" by:NSStringEnumerationByLines], (@[ @"a", @"b", @"", @"c" ]));
  NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@", ;"];
  EXPECT_EQUAL([@"a, b;c" componentsSeparatedByCharactersInSet:separators], (@[ @"a", @"", @"b", @"c" ]));
  EXPECT_EQUAL([@"7" stringByPaddingToLength:4 withString:@"ab" startingAtIndex:1], @"7bab");
  EXPECT([@"file2" localizedStandardCompare:@"file10"] == NSOrderedAscending);
  EXPECT([@"file2" compare:@"file10"] == NSOrderedDescending);
  EXPECT([@"10" compare:@"9" options:NSNumericSearch] == NSOrderedDescending);
  NSString *query = [@"a b&c/ü" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
  EXPECT_EQUAL(query, @"a%20b&c/%C3%BC");
  EXPECT_EQUAL(query.stringByRemovingPercentEncoding, @"a b&c/ü");
  EXPECT_EQUAL(([NSString stringWithFormat:@"%2$@ %1$@ %3$05.1f%%", @"one", @"two", 2.25]), @"two one 002.2%");
  EXPECT_EQUAL(@([@" 42x" integerValue]), @42);
  EXPECT_EQUAL(@([@"3.5abc" doubleValue]), @3.5);
  EXPECT([@"Yes" boolValue] && ![@"0" boolValue]);
}

- (void)checkRegularExpressions {
  NSError *error = nil;
  NSRegularExpression *date = [NSRegularExpression regularExpressionWithPattern:@"(?<year>\\d{4})-(\\d{2})-(\\d{2})" options:0 error:&error];
  NSString *text = @"from 2024-03-01 to 2024-12-31";
  EXPECT_EQUAL([date stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"$3.$2.$1"], @"from 01.03.2024 to 31.12.2024");
  NSArray<NSTextCheckingResult *> *matches = [date matchesInString:text options:0 range:NSMakeRange(0, text.length)];
  EXPECT_EQUAL(@(matches.count), @2);
  EXPECT_EQUAL([text substringWithRange:[matches.lastObject rangeAtIndex:2]], @"12");
  EXPECT_EQUAL([text substringWithRange:[matches.firstObject rangeWithName:@"year"]], @"2024");
  NSRegularExpression *optional = [NSRegularExpression regularExpressionWithPattern:@"a(b)?" options:0 error:NULL];
  EXPECT([[optional firstMatchInString:@"a" options:0 range:NSMakeRange(0, 1)] rangeAtIndex:1].location == NSNotFound);
  NSRegularExpression *lines = [NSRegularExpression regularExpressionWithPattern:@"^\\w+$" options:NSRegularExpressionAnchorsMatchLines error:NULL];
  EXPECT_EQUAL(@([lines numberOfMatchesInString:@"one\ntwo three\nfour" options:0 range:NSMakeRange(0, 18)]), @2);
  EXPECT_EQUAL([@"abc مرحبا 123" stringByReplacingOccurrencesOfString:@"\\p{Arabic}+" withString:@"<$0>" options:NSRegularExpressionSearch range:NSMakeRange(0, 13)],
               @"abc <مرحبا> 123");
  EXPECT([NSRegularExpression regularExpressionWithPattern:@"(" options:0 error:&error] == nil && error != nil);
  EXPECT_EQUAL([NSRegularExpression escapedPatternForString:@"1+1"], @"1\\+1");
}

- (void)run {
  [self checkCharacters];
  [self checkOperations];
  [self checkRegularExpressions];
  NSMutableString *built = [NSMutableString string];
  double building = Milliseconds(^{
    for (int i = 0; i < 20000; i++) [built appendFormat:@"%d,", i];
  });
  EXPECT_EQUAL(@(built.length), @(10 * 1 + 90 * 2 + 900 * 3 + 9000 * 4 + 10000 * 5 + 20000));
  __block NSUInteger count = 0;
  double splitting = Milliseconds(^{ count = [built componentsSeparatedByString:@","].count; });
  EXPECT_EQUAL(@(count), @20001);
  NSRegularExpression *nines = [NSRegularExpression regularExpressionWithPattern:@"\\b9+\\b" options:0 error:NULL];
  double matching = Milliseconds(^{ count = [nines numberOfMatchesInString:built options:0 range:NSMakeRange(0, built.length)]; });
  EXPECT_EQUAL(@(count), @4);
  self.numbers = [NSString stringWithFormat:@"%lu characters built in %.1f ms, split in %.1f ms, searched in %.1f ms", (unsigned long)built.length, building, splitting, matching];
}

@end

@interface PredicateBench : Bench
@end

@implementation PredicateBench

+ (NSString *)title { return @"Predicates"; }

- (void)run {
  const NSUInteger total = 20000;
  NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithCapacity:total];
  NSArray *groups = @[ @"a", @"b", @"c", @"d" ], *colours = @[ @"red", @"green", @"blue" ];
  for (NSUInteger i = 0; i < total; i++) {
    NSMutableArray *tags = [NSMutableArray array];
    for (NSUInteger t = 0; t < colours.count; t++) if (i % (t + 2) == 0) [tags addObject:colours[t]];  // red: even, green: by 3, blue: by 4
    [items addObject:@{@"id" : @(i), @"name" : [NSString stringWithFormat:@"Ítem %lu", (unsigned long)i], @"group" : groups[i % 4],
                       @"score" : @((i * 37) % 101 / 2.0), @"tags" : tags, @"owner" : @{@"age" : @(20 + i % 50)}}];
  }
  typedef BOOL (^Reference)(NSUInteger i);
  NSArray *cases = @[
    @[ [NSPredicate predicateWithFormat:@"score >= 25 AND group == 'b'"], ^BOOL(NSUInteger i) { return (i * 37) % 101 >= 50 && i % 4 == 1; } ],
    @[ [NSPredicate predicateWithFormat:@"id BETWEEN {100, 199} || id == %d", 5000], ^BOOL(NSUInteger i) { return (i >= 100 && i <= 199) || i == 5000; } ],
    @[ [NSPredicate predicateWithFormat:@"%K IN %@", @"group", @[ @"a", @"d" ]], ^BOOL(NSUInteger i) { return i % 4 == 0 || i % 4 == 3; } ],
    @[ [NSPredicate predicateWithFormat:@"name BEGINSWITH[cd] 'item 19'"], ^BOOL(NSUInteger i) { return [@(i).stringValue hasPrefix:@"19"]; } ],
    @[ [NSPredicate predicateWithFormat:@"name LIKE '*99?'"], ^BOOL(NSUInteger i) { return i >= 990 && i / 10 % 100 == 99; } ],
    @[ [NSPredicate predicateWithFormat:@"name MATCHES '.*[05]$' AND NOT (id < 10)"], ^BOOL(NSUInteger i) { return i % 5 == 0 && i >= 10; } ],
    @[ [NSPredicate predicateWithFormat:@"ANY tags == 'green'"], ^BOOL(NSUInteger i) { return i % 3 == 0; } ],
    @[ [NSPredicate predicateWithFormat:@"tags.@count == 3"], ^BOOL(NSUInteger i) { return i % 12 == 0; } ],
    @[ [NSPredicate predicateWithFormat:@"SUBQUERY(tags, $t, $t CONTAINS 'e').@count > 1"],
       ^BOOL(NSUInteger i) { return (i % 2 == 0) + (i % 3 == 0) + (i % 4 == 0) > 1; } ],
    @[ [NSPredicate predicateWithFormat:@"owner.age > 60 AND tags.@count = 0"], ^BOOL(NSUInteger i) { return i % 50 > 40 && i % 2 && i % 3; } ],
    @[ [NSCompoundPredicate orPredicateWithSubpredicates:@[ [NSPredicate predicateWithFormat:@"id < 3"], [NSPredicate predicateWithValue:NO],
                                                            [NSPredicate predicateWithFormat:@"id > 19997"] ]],
       ^BOOL(NSUInteger i) { return i < 3 || i > 19997; } ],
  ];
  __block NSUInteger found = 0;
  double time = Milliseconds(^{
    for (NSArray *pair in cases) {
      @autoreleasepool {
        NSPredicate *predicate = pair[0];
        Reference reference = pair[1];
        NSMutableArray *wanted = [NSMutableArray array];
        for (NSUInteger i = 0; i < total; i++) if (reference(i)) [wanted addObject:@(i)];
        NSArray *result = [[items filteredArrayUsingPredicate:predicate] valueForKey:@"id"];
        EXPECT([result isEqualToArray:wanted], @"%@: %lu, not %lu", predicate, (unsigned long)result.count, (unsigned long)wanted.count);
        found += result.count;
      }
    }
  });
  NSPredicate *template = [[NSPredicate predicateWithFormat:@"group == $GROUP"] predicateWithSubstitutionVariables:@{@"GROUP" : @"c"}];
  EXPECT([template evaluateWithObject:items[2]] && ![template evaluateWithObject:items[3]]);
  self.numbers = [NSString stringWithFormat:@"%lu filters over %lu items: %lu hits in %.0f ms", (unsigned long)cases.count, (unsigned long)total, (unsigned long)found, time];
}

@end

@interface SortBench : Bench
@end

@implementation SortBench

+ (NSString *)title { return @"Sorting"; }

- (void)run {
  NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
  uint32_t seed = 12345;
  for (int i = 0; i < 10000; i++) {
    seed = seed * 1103515245u + 12345u;
    [items addObject:@{@"n" : @(i), @"key" : @((seed >> 16) % 10), @"name" : [NSString stringWithFormat:@"file%u", (seed >> 16) % 500]}];
  }
  __block NSArray<NSDictionary *> *sorted;
  double stable = Milliseconds(^{
    sorted = [items sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"key"] compare:b[@"key"]]; }];
  });
  NSUInteger wrong = 0;
  for (NSUInteger i = 1; i < sorted.count; i++) {
    NSComparisonResult order = [sorted[i - 1][@"key"] compare:sorted[i][@"key"]];
    if (order == NSOrderedDescending || (order == NSOrderedSame && [sorted[i - 1][@"n"] intValue] > [sorted[i][@"n"] intValue])) wrong++;
  }
  EXPECT_EQUAL(@(wrong), @0);
  double described = Milliseconds(^{
    sorted = [items sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:NO selector:@selector(localizedStandardCompare:)],
                                                   [NSSortDescriptor sortDescriptorWithKey:@"n" ascending:YES] ]];
  });
  wrong = 0;
  for (NSUInteger i = 1; i < sorted.count; i++) {
    int a = [[sorted[i - 1][@"name"] substringFromIndex:4] intValue], b = [[sorted[i][@"name"] substringFromIndex:4] intValue];
    if (a < b || (a == b && [sorted[i - 1][@"n"] intValue] > [sorted[i][@"n"] intValue])) wrong++;
  }
  EXPECT_EQUAL(@(wrong), @0);
  NSArray *numbers = [[items valueForKey:@"n"] sortedArrayWithOptions:NSSortConcurrent usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }];
  EXPECT_EQUAL(numbers.firstObject, @9999);
  NSUInteger place = [numbers indexOfObject:@1234 inSortedRange:NSMakeRange(0, numbers.count) options:NSBinarySearchingFirstEqual
                            usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }];
  EXPECT_EQUAL(@(place), @(9999 - 1234));
  self.numbers = [NSString stringWithFormat:@"%lu items: stable %.0f ms, two descriptors %.0f ms", (unsigned long)items.count, stable, described];
}

@end
