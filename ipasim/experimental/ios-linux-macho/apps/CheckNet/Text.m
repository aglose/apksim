// Regular expressions, predicates and XML. Expected values are what iOS gives.
#import "Check.h"

static NSRegularExpression *re(NSString *p, NSRegularExpressionOptions o) { return [NSRegularExpression regularExpressionWithPattern:p options:o error:NULL]; }
static NSArray *all(NSString *p, NSString *s) {
  NSMutableArray *out = [NSMutableArray array];
  for (NSTextCheckingResult *r in [re(p, 0) matchesInString:s options:0 range:NSMakeRange(0, s.length)]) [out addObject:[s substringWithRange:r.range]];
  return out;
}
static NSString *sub(NSString *p, NSString *s, NSString *t) {
  return [re(p, 0) stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:t];
}

void CheckRegex(void) {
  EQ(all(@"[a-z]+", @"one 2 three"), @[@"one", @"three"]);
  EQ(all(@"\\d*", @"a1"), @[@"", @"1", @""]);
  EQ(all(@"x*", @"\U0001F600"), @[@"", @""]);  // not in the middle of the pair
  EQ(all(@"\\p{Lu}\\w+", @"Ärger und Öl, Über"), @[@"Ärger", @"Öl", @"Über"]);
  EQ(all(@"[\\p{Alphabetic}&&[^a-c]]+", @"abcdef"), @[@"def"]);
  EQ(all(@"[[a-f]--[bc]]+", @"abcdef"), @[@"a", @"def"]);
  EQ(all(@"\\u0041\\x42", @"AB"), @[@"AB"]);
  EQ(all(@"(?i)straße", @"STRASSE Straße"), @[@"Straße"]);
  EQ(all(@"(?<=\\$)\\d+", @"$12 13"), @[@"12"]);
  EQ(all(@"\\bfoo\\b", @"foo food foo"), @[@"foo", @"foo"]);
  NSString *s = @"John Smith, age 42";
  NSTextCheckingResult *r = [re(@"(?<first>\\w+) (?<last>\\w+)(, sir)?", 0) firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
  EQI(r.numberOfRanges, 4);
  EQI(r.resultType, NSTextCheckingTypeRegularExpression);
  EQ([s substringWithRange:[r rangeAtIndex:2]], @"Smith");
  EQ([s substringWithRange:[r rangeWithName:@"first"]], @"John");
  EQI([r rangeAtIndex:3].location, NSNotFound);
  EQI([r rangeWithName:@"none"].location, NSNotFound);
  EQI([r resultByAdjustingRangesWithOffset:5].range.location, 5);
  EQ(Raises(^{ [r rangeAtIndex:9]; }), NSRangeException);
  EQI(re(@"(a)(b(c))(?:d)", 0).numberOfCaptureGroups, 3);
  EQ(sub(@"(\\w+) (\\w+)", @"hello world", @"$2 $1!"), @"world hello!");
  EQ(sub(@"a", @"banana", @"\\$1"), @"b$1n$1n$1");
  EQ(sub(@"(a)", @"cat", @"[$1$12]"), @"c[aa2]t");
  EQ(sub(@"b(x)?", @"abc", @"<$1>"), @"a<>c");
  NSMutableString *m = [@"a-b-c" mutableCopy];
  EQI([re(@"-", 0) replaceMatchesInString:m options:0 range:NSMakeRange(0, 3) withTemplate:@"+"], 1);
  EQ(m, @"a+b-c");
  EQ([NSRegularExpression escapedPatternForString:@"1+1=2? (yes) [a.b]"], @"1\\+1=2\\? \\(yes\\) \\[a\\.b]");
  EQ([NSRegularExpression escapedTemplateForString:@"$5\\"], @"\\$5\\\\");
  EQI([re(@"^b", 0) numberOfMatchesInString:@"a\nb" options:0 range:NSMakeRange(0, 3)], 0);
  EQI([re(@"^b", NSRegularExpressionAnchorsMatchLines) numberOfMatchesInString:@"a\nb" options:0 range:NSMakeRange(0, 3)], 1);
  EQI([re(@"a.b", 0) numberOfMatchesInString:@"a\nb" options:0 range:NSMakeRange(0, 3)], 0);
  EQI([re(@"a.b", NSRegularExpressionDotMatchesLineSeparators) numberOfMatchesInString:@"a\nb" options:0 range:NSMakeRange(0, 3)], 1);
  EQI([re(@"a.b", NSRegularExpressionIgnoreMetacharacters) numberOfMatchesInString:@"a.b axb" options:0 range:NSMakeRange(0, 7)], 1);
  EQI([re(@"A B # c", NSRegularExpressionAllowCommentsAndWhitespace | NSRegularExpressionCaseInsensitive) numberOfMatchesInString:@"ab" options:0
                                                                                                         range:NSMakeRange(0, 2)], 1);
  EQI([re(@"^c", 0) rangeOfFirstMatchInString:@"abc" options:0 range:NSMakeRange(2, 1)].location, 2);  // anchoring bounds
  EQI([re(@"^c", 0) rangeOfFirstMatchInString:@"abc" options:NSMatchingWithoutAnchoringBounds range:NSMakeRange(2, 1)].location, NSNotFound);
  EQI([re(@"b", 0) numberOfMatchesInString:@"ab" options:NSMatchingAnchored range:NSMakeRange(0, 2)], 0);
  __block int calls = 0, completed = 0;
  [re(@"a", 0) enumerateMatchesInString:@"aaaa" options:NSMatchingReportCompletion range:NSMakeRange(0, 4)
                             usingBlock:^(NSTextCheckingResult *x, NSMatchingFlags flags, BOOL *stop) {
    if (x) calls++; else completed += (flags & NSMatchingCompleted) != 0;
  }];
  EQI(calls, 4);
  EQI(completed, 1);
  [re(@"a", 0) enumerateMatchesInString:@"aaaa" options:0 range:NSMakeRange(0, 4) usingBlock:^(NSTextCheckingResult *x, NSMatchingFlags f, BOOL *stop) {
    *stop = ++calls == 6;
  }];
  EQI(calls, 6);
  NSError *e = nil;
  OK(![NSRegularExpression regularExpressionWithPattern:@"(a" options:0 error:&e]);
  EQ(e.domain, NSCocoaErrorDomain);
  EQI(e.code, 2048);
  EQ(e.userInfo[@"NSInvalidValue"], @"(a");
  EQ(e.localizedDescription, @"The value “(a” is invalid.");
  EQ(Raises(^{ [re(@"a", 0) matchesInString:@"a" options:0 range:NSMakeRange(0, 2)]; }), NSRangeException);
  EQ(re(@"a", 1), re(@"a", 1));
  OK(![re(@"a", 1) isEqual:re(@"a", 0)]);
  NSRegularExpression *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSRegularExpression class]
      fromData:[NSKeyedArchiver archivedDataWithRootObject:re(@"a+", 1) requiringSecureCoding:YES error:NULL] error:NULL];
  EQ(back, re(@"a+", 1));
  EQ([@"a1b22" stringByReplacingOccurrencesOfString:@"[0-9]+" withString:@"#" options:NSRegularExpressionSearch range:NSMakeRange(0, 5)], @"a#b#");
  EQI([@"abc123" rangeOfString:@"\\d+" options:NSRegularExpressionSearch].location, 3);

  NSDataDetector *d = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink | NSTextCheckingTypePhoneNumber error:NULL];
  s = @"See https://example.com/a?b=c, www.example.org or me@example.com. Call +1 (555) 123-4567 on 2024-01-15 (12 of 400).";
  NSMutableArray *found = [NSMutableArray array];
  for (NSTextCheckingResult *x in [d matchesInString:s options:0 range:NSMakeRange(0, s.length)]) [found addObject:x.URL.absoluteString ?: x.phoneNumber];
  EQ(found, @[@"https://example.com/a?b=c", @"http://www.example.org", @"mailto:me@example.com", @"+1 (555) 123-4567"]);
}

// ---- Predicates ----
@interface Worker : NSObject
@property(copy) NSString *name;
@property NSInteger age;
@property(copy) NSArray *tags;
@property(strong) Worker *boss;
@property BOOL active;
@end
@implementation Worker
+ (instancetype)name:(NSString *)n age:(NSInteger)a tags:(NSArray *)t {
  Worker *p = [self new];
  p.name = n;
  p.age = a;
  p.tags = t;
  return p;
}
- (NSString *)description { return self.name; }
@end

static NSArray *people;
static NSString *names(NSString *format, ...) {
  va_list list;
  va_start(list, format);
  NSPredicate *p = [NSPredicate predicateWithFormat:format arguments:list];
  va_end(list);
  return [[[people filteredArrayUsingPredicate:p] valueForKey:@"name"] componentsJoinedByString:@" "];
}
static NSString *text(NSString *format) { return [NSPredicate predicateWithFormat:format].predicateFormat; }
static BOOL eval(NSString *format, id object) { return [[NSPredicate predicateWithFormat:format] evaluateWithObject:object]; }
static id value(NSString *format, id object) { return [[NSExpression expressionWithFormat:format] expressionValueWithObject:object context:nil]; }

void CheckPredicate(void) {
  Worker *anna = [Worker name:@"Anna" age:31 tags:@[@"ios", @"swift"]], *bob = [Worker name:@"bob" age:25 tags:@[@"web"]],
         *cecile = [Worker name:@"Cécile" age:47 tags:@[]], *dan = [Worker name:@"Dan" age:31 tags:@[@"ios"]];
  bob.boss = anna;
  dan.boss = cecile;
  anna.active = dan.active = YES;
  people = @[anna, bob, cecile, dan];
  EQ(names(@"age > 30"), @"Anna Cécile Dan");
  EQ(names(@"age == %d AND name != %@", 31, @"Dan"), @"Anna");
  EQ(names(@"age >= %ld || name == 'bob'", 47L), @"bob Cécile");
  EQ(names(@"NOT (age = 31)"), @"bob Cécile");
  EQ(names(@"!(age = 31) && age < 30"), @"bob");
  EQ(names(@"%K == %@", @"name", @"Dan"), @"Dan");
  EQ(names(@"%K LIKE[c] %@", @"boss.name", @"an*"), @"bob");
  EQ(names(@"name BEGINSWITH 'c'"), @"");
  EQ(names(@"name BEGINSWITH[cd] 'ce'"), @"Cécile");
  EQ(names(@"name CONTAINS[c] 'AN'"), @"Anna Dan");
  EQ(names(@"name ENDSWITH 'b'"), @"bob");
  EQ(names(@"name LIKE '?an'"), @"Dan");
  EQ(names(@"name MATCHES '[A-Z].*n+a?'"), @"Anna Dan");
  EQ(names(@"name IN %@", (@[@"Dan", @"bob"])), @"bob Dan");
  EQ(names(@"name IN {'Anna', 'bob'}"), @"Anna bob");
  EQ(names(@"age BETWEEN {25, 31}"), @"Anna bob Dan");
  EQ(names(@"age BETWEEN %@", (@[@40, @50])), @"Cécile");
  EQ(names(@"ANY tags == 'ios'"), @"Anna Dan");
  EQ(names(@"SOME tags LIKE 's*'"), @"Anna");
  EQ(names(@"ALL tags == 'ios'"), @"Cécile Dan");
  EQ(names(@"NONE tags == 'ios'"), @"bob Cécile");
  EQ(names(@"'web' IN tags"), @"bob");
  EQ(names(@"tags CONTAINS 'swift'"), @"Anna");
  EQ(names(@"tags.@count == 0"), @"Cécile");
  EQ(names(@"tags[0] == 'ios'"), @"Anna Dan");
  EQ(names(@"tags[SIZE] == 1"), @"bob Dan");
  EQ(names(@"tags[LAST] == 'swift'"), @"Anna");
  EQ(names(@"boss == nil"), @"Anna Cécile");
  EQ(names(@"boss != NULL"), @"bob Dan");
  EQ(names(@"boss == %@", anna), @"bob");
  EQ(names(@"active == YES"), @"Anna Dan");
  EQ(names(@"active == false"), @"bob Cécile");
  EQ(names(@"SELF == %@", dan), @"Dan");
  EQ(names(@"SELF.age + 1 == 32"), @"Anna Dan");
  EQ(names(@"(age * 2) > 60 AND (name == 'Dan' OR name == 'bob')"), @"Dan");
  EQ(names(@"(age + 9) * 2 == 80"), @"Anna Dan");
  EQ(names(@"SUBQUERY(tags, $t, $t BEGINSWITH 'i').@count > 0"), @"Anna Dan");
  EQ(names(@"TRUEPREDICATE"), @"Anna bob Cécile Dan");
  EQ(names(@"FALSEPREDICATE"), @"");
  EQ(names(@"%@ AND age > 40", [NSPredicate predicateWithFormat:@"age > 30"]), @"Cécile");
  EQ(([[people filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"age == %@ AND name == %@" argumentArray:@[@31, @"Anna"]]] firstObject]), anna);
  EQ([[people filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^(Worker *p, NSDictionary *b) { return (BOOL)(p.age < 30); }]] firstObject], bob);

  EQ(text(@"name == 'x' and age>3 or not a.b in {1,2}"), @"(name == \"x\" AND age > 3) OR NOT a.b IN {1, 2}");
  EQ(text(@"a BEGINSWITH[cd] \"x\" && b != nil"), @"a BEGINSWITH[cd] \"x\" AND b != nil");
  EQ(text(@"ANY a.b >= 1.5"), @"ANY a.b >= 1.5");
  EQ(text(@"a = -1"), @"a == -1");
  EQ(text(@"a + 2 * b > 0"), @"a + (2 * b) > 0");
  EQ(text(@"a = $VAR"), @"a == $VAR");
  EQ(text(@"@sum.a < 3 AND #size == 1") ?: @"", @"@sum.a < 3 AND size == 1");
  EQ([NSPredicate predicateWithValue:YES].predicateFormat, @"TRUEPREDICATE");
  EQ(([NSPredicate predicateWithFormat:@"a == %@", @YES].predicateFormat), @"a == 1");
  EQ(([NSPredicate predicateWithFormat:@"d < %@", [NSDate dateWithTimeIntervalSinceReferenceDate:5]].predicateFormat), @"d < CAST(5.000000, \"NSDate\")");
  EQ([NSPredicate predicateWithFormat:@"a < 1"], [NSPredicate predicateWithFormat:@"a  <  1"]);
  for (NSString *wrong in @[@"", @"a ==", @"a", @"== 3", @"a == 'x", @"a == 1 AND", @"(a == 1", @"a == 1)", @"a IN {1,", @"a ~ 3", @"a ==[q] 'x'", @"AND == 3"])
    EQ(Raises(^{ [NSPredicate predicateWithFormat:wrong]; }), NSInvalidArgumentException);

  NSPredicate *template = [NSPredicate predicateWithFormat:@"age > $LIMIT"];
  OK([[template predicateWithSubstitutionVariables:@{@"LIMIT" : @30}] evaluateWithObject:anna]);
  OK([template evaluateWithObject:anna substitutionVariables:@{@"LIMIT" : @30}]);
  EQ(Raises(^{ [template evaluateWithObject:anna]; }), NSInvalidArgumentException);
  OK(eval(@"a.b == 3", @{@"a" : @{@"b" : @3}}));
  OK(eval(@"SELF ==[c] 'ABC'", @"abc"));
  OK(!eval(@"SELF == 'ABC'", @"abc"));
  OK(eval(@"SELF ==[cd] 'cafe'", @"Café"));
  OK(eval(@"SELF MATCHES '\\\\d{3}-\\\\d{4}'", @"555-1234"));
  OK(!eval(@"SELF MATCHES '\\\\d{3}'", @"555-1234"));
  OK(eval(@"SELF MATCHES[c] 'a.c'", @"ABC"));
  OK(eval(@"SELF LIKE 'a\\\\*b'", @"a*b"));
  OK(!eval(@"SELF LIKE 'a\\\\*b'", @"axb"));
  OK(eval(@"SELF IN 'team'", @"tea"));
  OK(!eval(@"SELF CONTAINS ''", @"tea"));
  OK(eval(@"x == nil", @{}));
  OK(!eval(@"x > 3", @{}));
  EQ(Raises(^{ eval(@"nokey == 3", anna); }), NSUndefinedKeyException);
  EQ(Raises(^{ eval(@"SELF MATCHES '('", @"a"); }), NSInvalidArgumentException);
  EQ(value(@"1 + 2 * 3", nil), @7);
  EQ(value(@"7 / 2", nil), @3);
  EQ(value(@"7.0 / 2", nil), @3.5);
  EQ(value(@"2 ** 10", nil), @1024);
  EQ(value(@"modulus:by:(7, 4)", nil), @3);
  EQ(value(@"sum({1, 2, 3.5})", nil), @6.5);
  EQ(value(@"max(ages)", @{@"ages" : @[@3, @9, @4]}), @9);
  EQ(value(@"average(ages)", @{@"ages" : @[@3, @9]}), @6);
  EQ(value(@"median(ages)", @{@"ages" : @[@3, @9, @4]}), @4);
  EQ(value(@"uppercase('abc')", nil), @"ABC");
  EQ(value(@"0x1F", nil), @31);
  EQ(value(@"ages.@max.self", @{@"ages" : @[@3, @9, @4]}), @9);
  EQ(([[NSExpression expressionForFunction:@"add:to:" arguments:@[[NSExpression expressionForConstantValue:@2], [NSExpression expressionForKeyPath:@"a"]]]
         expressionValueWithObject:@{@"a" : @5} context:nil]), @7);
  EQ(Raises(^{ value(@"FUNCTION('a', 'init')", nil); }), NSInvalidArgumentException);

  NSComparisonPredicate *c = (id)[NSPredicate predicateWithFormat:@"ANY name CONTAINS[cd] 'x'"];
  OK([c isKindOfClass:[NSComparisonPredicate class]]);
  EQI(c.predicateOperatorType, NSContainsPredicateOperatorType);
  EQI(c.options, 3);
  EQI(c.comparisonPredicateModifier, NSAnyPredicateModifier);
  EQ(c.leftExpression.keyPath, @"name");
  EQ(c.rightExpression.constantValue, @"x");
  EQ(Raises(^{ (void)c.leftExpression.constantValue; }), NSInvalidArgumentException);
  NSCompoundPredicate *and = [NSCompoundPredicate andPredicateWithSubpredicates:@[c, template]];
  EQ(and.predicateFormat, @"ANY name CONTAINS[cd] \"x\" AND age > $LIMIT");
  OK([[NSCompoundPredicate andPredicateWithSubpredicates:@[]] evaluateWithObject:nil]);
  OK(![[NSCompoundPredicate orPredicateWithSubpredicates:@[]] evaluateWithObject:nil]);
  NSPredicate *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSPredicate class]
      fromData:[NSKeyedArchiver archivedDataWithRootObject:and requiringSecureCoding:YES error:NULL] error:NULL];
  EQ(back, and);
  NSMutableArray *m = [@[@1, @2, @3, @4] mutableCopy];
  [m filterUsingPredicate:[NSPredicate predicateWithFormat:@"SELF > 2"]];
  EQ(m, @[@3, @4]);
  EQ(([[NSSet setWithObjects:@"a", @"b", nil] filteredSetUsingPredicate:[NSPredicate predicateWithFormat:@"SELF == 'a'"]]), [NSSet setWithObject:@"a"]);

  // Whatever the text is: a predicate or an exception.
  static const char *const parts[] = {"a", "==", "(", ")", "1", "'x'", "AND", "NOT", "{", "}", ",", ".", "[", "]", "$v", "%@", "ANY", "+", "-", "IN", "SELF", "@count",
                                      "max(", "\\", "\"", "!", "SUBQUERY(", "BETWEEN", "**", "#"};
  srandom(7);
  for (int i = 0; i < Rounds(4000); i++) {
    @autoreleasepool {
      NSMutableString *f = [NSMutableString string];
      for (long k = random() % 9; k >= 0; k--) [f appendFormat:@"%s ", parts[random() % (sizeof parts / sizeof *parts)]];
      NSString *name = Raises(^{ [[NSPredicate predicateWithFormat:f argumentArray:@[@1, @2]] predicateFormat]; });
      if (name && ![name isEqualToString:NSInvalidArgumentException] && ![name isEqualToString:NSRangeException]) EQ(name, f);
    }
  }
}

// ---- XML ----
@interface Recorder : NSObject <NSXMLParserDelegate>
@property(strong) NSMutableString *log;
@property int abortAt;
@end
@implementation Recorder
- (void)add:(NSString *)s parser:(NSXMLParser *)p {
  [self.log appendString:s];
  if (self.abortAt && --_abortAt == 0) [p abortParsing];
}
static NSString *sorted(NSDictionary *d) {
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) [a addObject:[NSString stringWithFormat:@"%@=%@", k, d[k]]];
  return [a componentsJoinedByString:@","];
}
- (void)parserDidStartDocument:(NSXMLParser *)p { [self add:@"{" parser:p]; }
- (void)parserDidEndDocument:(NSXMLParser *)p { [self add:@"}" parser:p]; }
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)n namespaceURI:(NSString *)u qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
  [self add:[NSString stringWithFormat:@"<%@%@%@%@>", n, u ? [NSString stringWithFormat:@"|%@", u] : @"", q ? [NSString stringWithFormat:@"|%@", q] : @"",
                                       a.count ? [NSString stringWithFormat:@" %@", sorted(a)] : @""] parser:p];
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)n namespaceURI:(NSString *)u qualifiedName:(NSString *)q {
  [self add:[NSString stringWithFormat:@"</%@>", n] parser:p];
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { [self add:s parser:p]; }
- (void)parser:(NSXMLParser *)p foundComment:(NSString *)s { [self add:[NSString stringWithFormat:@"!%@!", s] parser:p]; }
- (void)parser:(NSXMLParser *)p foundCDATA:(NSData *)d {
  [self add:[NSString stringWithFormat:@"[%@]", [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]] parser:p];
}
- (void)parser:(NSXMLParser *)p foundProcessingInstructionWithTarget:(NSString *)t data:(NSString *)d {
  [self add:[NSString stringWithFormat:@"?%@ %@?", t, d] parser:p];
}
- (void)parser:(NSXMLParser *)p didStartMappingPrefix:(NSString *)x toURI:(NSString *)u { [self add:[NSString stringWithFormat:@"+%@:%@", x, u] parser:p]; }
- (void)parser:(NSXMLParser *)p didEndMappingPrefix:(NSString *)x { [self add:[NSString stringWithFormat:@"-%@", x] parser:p]; }
- (void)parser:(NSXMLParser *)p parseErrorOccurred:(NSError *)e { [self.log appendFormat:@"E%ld", (long)e.code]; }
@end
static NSString *xmlData(NSData *d, BOOL namespaces, int abortAt) {
  NSXMLParser *p = [[NSXMLParser alloc] initWithData:d];
  Recorder *r = [Recorder new];
  r.log = [NSMutableString string];
  r.abortAt = abortAt;
  p.delegate = r;
  p.shouldProcessNamespaces = p.shouldReportNamespacePrefixes = namespaces;
  BOOL ok = [p parse];
  OK(ok == (p.parserError == nil));
  return r.log;
}
static NSString *xml(NSString *s) { return xmlData([s dataUsingEncoding:NSUTF8StringEncoding], NO, 0); }

// Reads where the parser is in every element, as an app does that keeps the lines for its messages.
@interface Lines : NSObject <NSXMLParserDelegate>
@property BOOL reads;
@property(strong) NSMutableString *log;  // or, when it is there, what each element says
@property long elements, wrong;
@end
@implementation Lines
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)n namespaceURI:(NSString *)u qualifiedName:(NSString *)q
    attributes:(NSDictionary *)a {
  self.elements++;
  if (self.log) [self.log appendFormat:@"%@ %ld:%ld, ", n, (long)p.lineNumber, (long)p.columnNumber];
  else if (self.reads) self.wrong += p.lineNumber != self.elements;
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { if (self.log) (void)p.lineNumber; }
@end
static double secondsOf(NSData *d, Lines *lines) {
  NSXMLParser *p = [[NSXMLParser alloc] initWithData:d];
  p.delegate = lines;
  NSDate *start = [NSDate date];
  OK([p parse]);
  return -start.timeIntervalSinceNow;
}

void CheckXML(void) {
  EQ(xml(@"<a/>"), @"{<a></a>}");
  EQ(xml(@"<?xml version='1.0' encoding='UTF-8'?>\n<!-- c -->\n<a x='1' y=\"&lt;2&#65;\"><b>t &amp; u</b>\n</a>\n"),
     @"{! c !<a x=1,y=<2A><b>t & u</b>\n</a>}");
  EQ(xml(@"<a><![CDATA[<x>&]]><?php echo?>é😀&#x1F600;</a>"), @"{<a>[<x>&]?php echo?é😀😀</a>}");
  EQ(xml(@"<a x='1\n2\t3'>1\r\n2</a>"), @"{<a x=1 2 3>1\n2</a>}");
  EQ(xml(@"<!DOCTYPE a [<!ELEMENT a (#PCDATA)><!ENTITY w 'wor&#108;d'><!ENTITY b '<i>&w;</i>'>]><a k='&w;'>&w; &b;</a>"), @"{<a k=world>world <i>world</i></a>}");
  EQ(xml(@"<n:a xmlns:n='u' n:x='1'/>"), @"{<n:a n:x=1,xmlns:n=u></n:a>}");
  EQ(xmlData([@"<n:a xmlns:n='u' xmlns='d' n:x='1'><b/></n:a>" dataUsingEncoding:NSUTF8StringEncoding], YES, 0),
     @"{+n:u+:d<a|u|n:a n:x=1><b|d|b></b></a>-n-}");
  // Mistakes, by libxml2's numbers
  EQ(xml(@"<a><b></a>"), @"{<a><b>E76");
  EQ(xml(@"<a>x"), @"{<a>xE5");
  EQ(xml(@"<a/><b/>"), @"{<a></a>E5");
  EQ(xml(@"hello"), @"{E4");
  EQ(xml(@"<a>x & y</a>"), @"{<a>x E68");
  EQ(xml(@"<a>&nbsp;</a>"), @"{<a>E26");
  EQ(xml(@"<a x=1/>"), @"{E39");
  EQ(xml(@"<a x/>"), @"{E41");
  EQ(xml(@"<a x='1' x='2'/>"), @"{E42");
  EQ(xml(@"<a x='<'/>"), @"{E38");
  EQ(xml(@" <?xml version='1.0'?><a/>"), @"{E64");
  EQ(xml(@"<a>\x01</a>"), @"{<a>E9");
  EQ(xml(@"<!DOCTYPE a [<!ENTITY a '&b;'><!ENTITY b '&a;'>]><a>&a;</a>"), @"{<a>E89");
  NSMutableString *bomb = [@"<!DOCTYPE a [<!ENTITY a0 'aaaaaaaaaa'>" mutableCopy];
  for (int i = 1; i < 12; i++) {
    [bomb appendFormat:@"<!ENTITY a%d '", i];
    for (int k = 0; k < 10; k++) [bomb appendFormat:@"&a%d;", i - 1];
    [bomb appendString:@"'>"];
  }
  [bomb appendString:@"]><a b='&a11;'/>"];
  EQ(xml(bomb), @"{E89");
  EQ(xmlData([@"<a><b/><c/></a>" dataUsingEncoding:NSUTF8StringEncoding], NO, 3), @"{<a><b>E512");
  const char latin[] = "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a>\xe9</a>";
  EQ(xmlData([NSData dataWithBytes:latin length:sizeof latin - 1], NO, 0), @"{<a>é</a>}");
  EQ(xmlData([NSData dataWithBytes:"<a>x\xe9</a>" length:9], NO, 0), @"{<a>xE9");
  EQ(xmlData([@"<a>é</a>" dataUsingEncoding:NSUTF16StringEncoding], NO, 0), @"{<a>é</a>}");
  EQ(xmlData([NSData data], NO, 0), @"E-1");
  NSXMLParser *p = [[NSXMLParser alloc] initWithStream:[NSInputStream inputStreamWithData:[@"<a>\n<b>\n </a>" dataUsingEncoding:NSUTF8StringEncoding]]];
  OK(![p parse]);
  EQ(p.parserError.domain, NSXMLParserErrorDomain);
  EQI(p.lineNumber, 3);
  Lines *lines = [Lines new];
  lines.log = [NSMutableString string];
  NSString *entities = @"<!DOCTYPE a [<!ENTITY w '\n\n<i/>\n'>]>\n<a>\n <b/>&w;\r\n&w;<c/>\n\n<d/></a>";
  secondsOf([entities dataUsingEncoding:NSUTF8StringEncoding], lines);
  EQ(lines.log, @"a 5:4, b 6:6, i 6:9, i 7:4, c 7:8, d 9:5, ");
  lines.log = nil;
  NSMutableString *many = [NSMutableString stringWithString:@"<a>\n"];
  for (int i = 0; i < 12000; i++) [many appendString:@"<b>some text in the middle of the line</b><!-- and more -->\n"];
  [many appendString:@"</a>"];
  NSData *file = [many dataUsingEncoding:NSUTF8StringEncoding];
  double without = secondsOf(file, lines);
  lines.reads = YES;
  lines.elements = 0;
  double reading = secondsOf(file, lines);
  EQI(lines.elements, 12001);
  EQI(lines.wrong, 0);
  if (reading > without * 4 + 0.5)
    Report(__FILE__, __LINE__, @"lineNumber takes longer the further on it is",
           [NSString stringWithFormat:@"%f s, not %f", reading, without]);

  NSData *seed = [@"<?xml version='1.0'?><!DOCTYPE a [<!ENTITY w 'x<b/>'>]><a k='&w;1' xmlns:n='u'><n:b>&w; t &#65;</n:b><![CDATA[q]]><!-- c --><?p d?></a>"
      dataUsingEncoding:NSUTF8StringEncoding];
  srandom(11);
  for (int i = 0; i < Rounds(3000); i++) {
    @autoreleasepool {
      NSMutableData *d = [seed mutableCopy];
      for (long k = random() % 4; k >= 0; k--) {
        NSUInteger at = random() % d.length;
        if (random() % 3 == 0) [d replaceBytesInRange:NSMakeRange(at, MIN(d.length - at, (NSUInteger)random() % 12)) withBytes:NULL length:0];
        else ((uint8_t *)d.mutableBytes)[at] = random() % 2 ? "<>&;'\"/!?[]-%#="[random() % 15] : random();
        if (!d.length) break;
      }
      xmlData(d, i % 2, 0);
    }
  }
}
