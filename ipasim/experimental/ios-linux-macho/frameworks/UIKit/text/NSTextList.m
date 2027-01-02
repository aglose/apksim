// Lists: the markers of their items, and which paragraphs of a text are theirs.
#import <UIKit/UIKit.h>

#define MARKER(name, keyword) NSTextListMarkerFormat const NSTextListMarker##name = @"{" keyword "}";
MARKER(Box, "box") MARKER(Check, "check") MARKER(Circle, "circle") MARKER(Diamond, "diamond") MARKER(Disc, "disc")
MARKER(Hyphen, "hyphen") MARKER(Square, "square") MARKER(LowercaseHexadecimal, "lower-hexadecimal")
MARKER(UppercaseHexadecimal, "upper-hexadecimal") MARKER(Octal, "octal") MARKER(LowercaseAlpha, "lower-alpha")
MARKER(UppercaseAlpha, "upper-alpha") MARKER(LowercaseLatin, "lower-latin") MARKER(UppercaseLatin, "upper-latin")
MARKER(LowercaseRoman, "lower-roman") MARKER(UppercaseRoman, "upper-roman") MARKER(Decimal, "decimal")

// UNDOCUMENTED: the characters of the marks, which are those that CSS Counter Styles gives for these names or that look like them.
static NSDictionary<NSString *, NSString *> *marks(void) {
  return @{@"box" : @"\u25A1", @"check" : @"\u2713", @"circle" : @"\u25E6", @"diamond" : @"\u25C6", @"disc" : @"\u2022",
           @"hyphen" : @"\u2043", @"square" : @"\u25AA"};
}
static NSString *roman(NSInteger n) {
  static const struct { int value; const char *text; } parts[] = {{1000, "m"}, {900, "cm"}, {500, "d"}, {400, "cd"}, {100, "c"}, {90, "xc"},
                                                                  {50, "l"}, {40, "xl"}, {10, "x"}, {9, "ix"}, {5, "v"}, {4, "iv"}, {1, "i"}};
  if (n <= 0 || n > 3999) return nil;
  NSMutableString *s = [NSMutableString string];
  for (int i = 0; i < 13; i++)
    for (; n >= parts[i].value; n -= parts[i].value) [s appendFormat:@"%s", parts[i].text];
  return s;
}
static NSString *letters(NSInteger n) {  // a...z, aa, ab...
  if (n <= 0) return nil;
  NSString *s = @"";
  for (; n > 0; n = (n - 1) / 26) s = [[NSString stringWithFormat:@"%c", (char)('a' + (n - 1) % 26)] stringByAppendingString:s];
  return s;
}
static NSString *numbered(NSString *kind, NSInteger n) {
  BOOL upper = [kind hasPrefix:@"upper-"];
  NSString *system = upper || [kind hasPrefix:@"lower-"] ? [kind substringFromIndex:6] : kind, *s = nil;
  if ([system isEqualToString:@"alpha"] || [system isEqualToString:@"latin"]) s = letters(n);
  else if ([system isEqualToString:@"roman"]) s = roman(n);
  else if ([system isEqualToString:@"hexadecimal"]) s = [NSString stringWithFormat:@"%lx", (long)n];
  else if ([system isEqualToString:@"octal"]) s = [NSString stringWithFormat:@"%lo", (long)n];
  if (!s) s = [NSString stringWithFormat:@"%ld", (long)n];
  return upper ? s.uppercaseString : s;
}
static NSString *keyword(NSString *format, NSRange *whole) {
  NSRange open = [format rangeOfString:@"{"];
  if (open.location == NSNotFound) return nil;
  NSRange close = [format rangeOfString:@"}" options:0 range:NSMakeRange(open.location, format.length - open.location)];
  if (close.location == NSNotFound) return nil;
  *whole = NSMakeRange(open.location, NSMaxRange(close) - open.location);
  return [format substringWithRange:NSMakeRange(open.location + 1, close.location - open.location - 1)];
}

@implementation NSTextList
+ (BOOL)includesTextListMarkers { return NO; }
- (instancetype)initWithMarkerFormat:(NSTextListMarkerFormat)format options:(NSTextListOptions)options startingItemNumber:(NSInteger)start {
  if ((self = [super init])) {
    _markerFormat = [format copy] ?: @"";
    _listOptions = options;
    _startingItemNumber = start;
  }
  return self;
}
- (instancetype)initWithMarkerFormat:(NSTextListMarkerFormat)format options:(NSUInteger)options {
  return [self initWithMarkerFormat:format options:options startingItemNumber:1];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSInteger start = [c containsValueForKey:@"NSStartingItemNumber"] ? [c decodeIntegerForKey:@"NSStartingItemNumber"] : 1;
  return [self initWithMarkerFormat:[c decodeObjectOfClass:NSString.class forKey:@"NSMarkerFormat"]
                            options:(NSTextListOptions)[c decodeIntegerForKey:@"NSOptions"] startingItemNumber:start];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_markerFormat forKey:@"NSMarkerFormat"];
  [c encodeInteger:(NSInteger)_listOptions forKey:@"NSOptions"];
  [c encodeInteger:_startingItemNumber forKey:@"NSStartingItemNumber"];
}
// Lists are told apart by which they are, not by what they look like: two in a row may look the same.
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isOrdered {
  NSRange whole;
  NSString *kind = keyword(_markerFormat, &whole);
  return kind && !marks()[kind];
}
- (NSString *)markerForItemNumber:(NSInteger)number {
  NSRange whole;
  NSString *kind = keyword(_markerFormat, &whole);
  if (!kind) return _markerFormat;
  return [_markerFormat stringByReplacingCharactersInRange:whole withString:marks()[kind] ?: numbered(kind, number)];
}
@end

@implementation NSAttributedString (NSTextListAdditions)
static NSArray<NSTextList *> *lists_at(NSAttributedString *s, NSUInteger i) {
  return ((NSParagraphStyle *)[s attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL]).textLists;
}
- (NSRange)rangeOfTextList:(NSTextList *)list atIndex:(NSUInteger)location {
  NSUInteger n = self.length;
  if (location >= n || [lists_at(self, location) indexOfObjectIdenticalTo:list] == NSNotFound) return NSMakeRange(NSNotFound, 0);
  NSRange at = [self.string paragraphRangeForRange:NSMakeRange(location, 0)];
  while (at.location > 0) {
    NSRange before = [self.string paragraphRangeForRange:NSMakeRange(at.location - 1, 0)];
    if ([lists_at(self, before.location) indexOfObjectIdenticalTo:list] == NSNotFound) break;
    at = NSUnionRange(before, at);
  }
  while (NSMaxRange(at) < n) {
    NSRange after = [self.string paragraphRangeForRange:NSMakeRange(NSMaxRange(at), 0)];
    if (!after.length || [lists_at(self, after.location) indexOfObjectIdenticalTo:list] == NSNotFound) break;
    at = NSUnionRange(at, after);
  }
  return at;
}
- (NSInteger)itemNumberInTextList:(NSTextList *)list atIndex:(NSUInteger)location {
  NSRange all = [self rangeOfTextList:list atIndex:location];
  if (all.location == NSNotFound) return NSNotFound;
  NSInteger number = list.startingItemNumber - 1;
  for (NSUInteger i = all.location; i <= location && i < NSMaxRange(all);) {
    NSRange p = [self.string paragraphRangeForRange:NSMakeRange(i, 0)];
    if (lists_at(self, i).lastObject == list || number < list.startingItemNumber) number++;  // an inner list's items are not its own
    if (!p.length) break;
    i = NSMaxRange(p);
  }
  return number;
}
@end
