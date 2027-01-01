#import <Foundation/Foundation.h>

NSString
    *const NSPersonNameComponentKey = @"NSPersonNameComponentKey",
           *const NSPersonNameComponentGivenName = @"givenName", *const NSPersonNameComponentFamilyName = @"familyName",
           *const NSPersonNameComponentMiddleName = @"middleName", *const NSPersonNameComponentPrefix = @"namePrefix",
           *const NSPersonNameComponentSuffix = @"nameSuffix", *const NSPersonNameComponentNickname = @"nickname",
           *const NSPersonNameComponentDelimiter = @"delimiter";
enum { Prefix, Given, Middle, Family, Suffix, Nickname, PartCount };
static NSString *const kParts[PartCount] = {@"namePrefix", @"givenName",  @"middleName",
                                            @"familyName", @"nameSuffix", @"nickname"};

@implementation NSPersonNameComponents {
  NSString *_part[PartCount];
}
+ (BOOL)supportsSecureCoding { return YES; }
#define PART(getter, setter, i) \
  - (NSString *)getter { return _part[i]; } \
  - (void)setter:(NSString *)s { _part[i] = [s copy]; }
PART(namePrefix, setNamePrefix, Prefix)
PART(givenName, setGivenName, Given)
PART(middleName, setMiddleName, Middle)
PART(familyName, setFamilyName, Family)
PART(nameSuffix, setNameSuffix, Suffix)
PART(nickname, setNickname, Nickname)
#undef PART
- (id)copyWithZone:(NSZone *)zone {
  NSPersonNameComponents *c = [[[self class] alloc] init];
  for (int i = 0; i < PartCount; i++) c->_part[i] = _part[i];
  c->_phoneticRepresentation = [_phoneticRepresentation copy];
  return c;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    for (int i = 0; i < PartCount; i++)
      _part[i] = [coder decodeObjectOfClass:[NSString class] forKey:[@"NS." stringByAppendingString:kParts[i]]];
    _phoneticRepresentation = [coder decodeObjectOfClass:[NSPersonNameComponents class]
                                                  forKey:@"NS.phoneticRepresentation"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  for (int i = 0; i < PartCount; i++) [coder encodeObject:_part[i] forKey:[@"NS." stringByAppendingString:kParts[i]]];
  [coder encodeObject:_phoneticRepresentation forKey:@"NS.phoneticRepresentation"];
}
- (BOOL)isEqual:(id)other {
  if (other == self) return YES;
  if (![other isKindOfClass:[NSPersonNameComponents class]]) return NO;
  NSPersonNameComponents *o = other;
  for (int i = 0; i < PartCount; i++) if (_part[i] != o->_part[i] && ![_part[i] isEqual:o->_part[i]]) return NO;
  return _phoneticRepresentation == o->_phoneticRepresentation ||
         [_phoneticRepresentation isEqual:o->_phoneticRepresentation];
}
- (NSUInteger)hash {
  NSUInteger h = 0;
  for (int i = 0; i < PartCount; i++) h = h * 31 + _part[i].hash;
  return h;
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p> {", NSStringFromClass([self class]), self];
  for (int i = 0; i < PartCount; i++) [s appendFormat:@"%@%@ = %@", i ? @", " : @"", kParts[i], _part[i]];
  return [s stringByAppendingString:@"}"];
}
@end

static BOOL isEastAsian(NSString *s) {
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if ((c >= 0x2E80 && c <= 0x9FFF) || (c >= 0xAC00 && c <= 0xD7AF) || (c >= 0xF900 && c <= 0xFAFF)) return YES;
  }
  return NO;
}
static NSString *trimmed(NSString *s) {
  s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  return s.length ? s : nil;
}
static NSString *initial(NSString *s) { return [s substringWithRange:[s rangeOfComposedCharacterSequenceAtIndex:0]]; }

@implementation NSPersonNameComponentsFormatter {
  NSLocale *_locale;
}
+ (NSString *)localizedStringFromPersonNameComponents:(NSPersonNameComponents *)components
                                                style:(NSPersonNameComponentsFormatterStyle)style
                                              options:(NSPersonNameComponentsFormatterOptions)options {
  NSPersonNameComponentsFormatter *f = [[self alloc] init];
  f.style = style;
  f.phonetic = (options & NSPersonNameComponentsFormatterPhonetic) != 0;
  return [f stringFromPersonNameComponents:components];
}
- (NSLocale *)locale { return _locale ?: [NSLocale currentLocale]; }
- (void)setLocale:(NSLocale *)locale { _locale = [locale copy]; }
- (id)copyWithZone:(NSZone *)zone {
  NSPersonNameComponentsFormatter *f = [[[self class] alloc] init];
  f->_style = _style;
  f->_phonetic = _phonetic;
  f->_locale = _locale;
  return f;
}
// What is shown, in order, as (component's name, text) pairs; *delimiter is what goes between them.
- (NSArray<NSArray<NSString *> *> *)_apxPieces:(NSPersonNameComponents *)c delimiter:(NSString **)delimiter {
  if (_phonetic) c = c.phoneticRepresentation;
  NSMutableDictionary<NSNumber *, NSString *> *part = [NSMutableDictionary dictionary];
  for (int i = 0; i < PartCount; i++) part[@(i)] = trimmed([c valueForKey:kParts[i]]);
  BOOL eastAsian = isEastAsian([NSString stringWithFormat:@"%@%@", part[@(Family)] ?: @"", part[@(Given)] ?: @""]);
  BOOL familyFirst = eastAsian || [self.locale.languageCode isEqualToString:@"hu"];
  int first = familyFirst ? Family : Given, second = familyFirst ? Given : Family;
  NSMutableArray *out = [NSMutableArray array];
  void (^add)(int) = ^(int i) {
    if (part[@(i)]) [out addObject:@[ kParts[i], part[@(i)] ]];
  };
  void (^addFirstOf)(const int *, int) = ^(const int *order, int n) {
    for (int i = 0; i < n && !out.count; i++) add(order[i]);
  };
  *delimiter = eastAsian || _style == NSPersonNameComponentsFormatterStyleAbbreviated ? @"" : @" ";
  switch (_style) {
    case NSPersonNameComponentsFormatterStyleShort:
      if (eastAsian && !part[@(Nickname)]) {
        add(Family);
        add(Given);
      } else {
        addFirstOf((int[]){Nickname, Given, Family, Middle, Prefix, Suffix}, 6);
      }
      break;
    case NSPersonNameComponentsFormatterStyleAbbreviated:
      if (eastAsian) {
        addFirstOf((int[]){Family, Given}, 2);
        break;
      }
      for (NSNumber *i in part[@(Given)] || part[@(Family)] ? @[ @(first), @(second) ] : @[ @(Middle), @(Nickname) ])
        if (part[i]) [out addObject:@[ kParts[i.intValue], [initial(part[i]) uppercaseStringWithLocale:self.locale] ]];
      break;
    case NSPersonNameComponentsFormatterStyleLong:
      add(Prefix);
      add(first);
      if (!familyFirst) add(Middle);
      add(second);
      if (familyFirst) add(Middle);
      add(Suffix);
      break;
    default:
      add(first);
      add(second);
      if (!out.count) addFirstOf((int[]){Middle, Nickname, Prefix, Suffix}, 4);
  }
  return out;
}
- (NSString *)stringFromPersonNameComponents:(NSPersonNameComponents *)components {
  NSString *between;
  NSMutableString *s = [NSMutableString string];
  for (NSArray *piece in [self _apxPieces:components delimiter:&between]) {
    if (s.length) [s appendString:between];
    [s appendString:piece[1]];
  }
  return [s copy];
}
- (NSAttributedString *)annotatedStringFromPersonNameComponents:(NSPersonNameComponents *)components {
  NSString *between;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
  void (^append)(NSString *, NSString *) = ^(NSString *text, NSString *kind) {
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:text
                                                              attributes:@{NSPersonNameComponentKey : kind}]];
  };
  for (NSArray *piece in [self _apxPieces:components delimiter:&between]) {
    if (s.length && between.length) append(between, NSPersonNameComponentDelimiter);
    append(piece[1], piece[0]);
  }
  return s;
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSPersonNameComponents class]] ? [self stringFromPersonNameComponents:object] : nil;
}
- (BOOL)getObjectValue:(out id *)object forString:(NSString *)string errorDescription:(out NSString **)error {
  NSPersonNameComponents *c = [self personNameComponentsFromString:string];
  if (object) *object = c;
  if (!c && error) *error = @"The value is not a name.";
  return c != nil;
}
- (NSPersonNameComponents *)personNameComponentsFromString:(NSString *)string {
  static NSSet *prefixes, *suffixes;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    prefixes = [NSSet setWithArray:@[
      @"dr", @"mr", @"mrs", @"ms", @"miss", @"mx", @"prof", @"professor", @"doctor", @"sir", @"rev"
    ]];
    suffixes = [NSSet setWithArray:@[ @"jr", @"sr", @"ii", @"iii", @"iv", @"esq", @"phd", @"md", @"dds" ]];
  });
  NSCharacterSet *marks = [NSCharacterSet characterSetWithCharactersInString:@".,"];
  NSString *(^plain)(NSString *) = ^(NSString *w) {
    return [[w componentsSeparatedByCharactersInSet:marks] componentsJoinedByString:@""].lowercaseString;
  };
  NSPersonNameComponents *c = [NSPersonNameComponents new];
  NSMutableArray<NSString *> *words = [NSMutableArray array];
  for (NSString *w in [string componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]])
    if ([w stringByTrimmingCharactersInSet:[NSCharacterSet punctuationCharacterSet]].length) [words addObject:w];
  if (words.count > 1 && [prefixes containsObject:plain(words[0])]) {
    c.namePrefix = words[0];
    [words removeObjectAtIndex:0];
  }
  if (words.count > 1 && [suffixes containsObject:plain(words.lastObject)]) {
    c.nameSuffix = words.lastObject;
    [words removeLastObject];
    if ([words.lastObject hasSuffix:@","])
      words[words.count - 1] = [words.lastObject substringToIndex:words.lastObject.length - 1];
  }
  if (words.count > 1 && [words[0] hasSuffix:@","]) {  // Family, Given
    [words addObject:[words[0] substringToIndex:words[0].length - 1]];
    [words removeObjectAtIndex:0];
  }
  if (!words.count) return nil;
  c.givenName = words[0];
  if (words.count > 1) c.familyName = words.lastObject;
  if (words.count > 2)
    c.middleName = [[words subarrayWithRange:NSMakeRange(1, words.count - 2)] componentsJoinedByString:@" "];
  return c;
}
@end
