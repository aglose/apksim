#import "Format_Private.h"

@implementation NSFormatter
- (instancetype)init {
  if (!(self = [super init])) return nil;
  pthread_mutexattr_t recursive;
  pthread_mutexattr_init(&recursive);
  pthread_mutexattr_settype(&recursive, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&_apxLock, &recursive);
  pthread_mutexattr_destroy(&recursive);
  return self;
}
- (void)dealloc { pthread_mutex_destroy(&_apxLock); }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}  // nothing of its own
- (id)copyWithZone:(NSZone *)zone { return [[[self class] alloc] init]; }
- (NSString *)stringForObjectValue:(id)object {
  APXRaise(NSInvalidArgumentException, @"*** -stringForObjectValue: only defined for abstract class.  Define %@!",
           APXMethodName(self, _cmd));
}
- (NSAttributedString *)attributedStringForObjectValue:(id)object withDefaultAttributes:(NSDictionary *)attributes {
  return nil;
}
- (NSString *)editingStringForObjectValue:(id)object { return [self stringForObjectValue:object]; }
- (BOOL)getObjectValue:(id *)object forString:(NSString *)string errorDescription:(NSString **)error {
  APXRaise(NSInvalidArgumentException,
           @"*** -getObjectValue:forString:errorDescription: only defined for abstract class.  Define %@!",
           APXMethodName(self, _cmd));
}
- (BOOL)isPartialStringValid:(NSString *)partial
            newEditingString:(NSString **)replacement
            errorDescription:(NSString **)error {
  if (replacement) *replacement = nil;
  if (error) *error = nil;
  return YES;
}
- (BOOL)isPartialStringValid:(NSString **)partial
       proposedSelectedRange:(NSRangePointer)selection
              originalString:(NSString *)original
       originalSelectedRange:(NSRange)originalSelection
            errorDescription:(NSString **)error {
  NSString *replacement = nil;
  if ([self isPartialStringValid:*partial newEditingString:&replacement errorDescription:error]) return YES;
  if (replacement) {
    *partial = replacement;
    if (selection) *selection = NSMakeRange(replacement.length, 0);
  }
  return NO;
}
@end

// ---- NSListFormatter ----
@implementation NSListFormatter {
  NSLocale *_locale;
}
- (NSLocale *)locale { return _locale ?: NSLocale.currentLocale; }
- (void)setLocale:(NSLocale *)locale { _locale = [locale copy]; }
- (id)copyWithZone:(NSZone *)zone {
  NSListFormatter *f = [[[self class] alloc] init];
  f->_locale = _locale, f->_itemFormatter = [_itemFormatter copy];
  return f;
}
+ (NSString *)localizedStringByJoiningStrings:(NSArray<NSString *> *)strings {
  return APXJoinList(APXLocaleIndex(nil), "std", strings);
}
- (NSString *)stringFromItems:(NSArray *)items {
  if (!items) return nil;
  NSMutableArray *strings = [NSMutableArray arrayWithCapacity:items.count];
  for (id item in items) {
    NSString *s = [_itemFormatter stringForObjectValue:item];
    if (!s) s = [item isKindOfClass:[NSString class]] ? item
                : [item respondsToSelector:@selector(descriptionWithLocale:)] ? [item descriptionWithLocale:self.locale]
                : [item isKindOfClass:[NSError class]] ? [item localizedDescription] : [item description];
    [strings addObject:s];
  }
  int loc = APXLocaleIndex(self.locale);
  // Spanish "y" and Italian "e" change before their own sound.
  NSString *last = strings.lastObject;
  if (strings.count > 1 && !strcmp(APXLangOfData(loc), "es") && last.length) {
    NSString *l = last.lowercaseString;
    if (([l hasPrefix:@"i"] || [l hasPrefix:@"hi"] || [l hasPrefix:@"í"]) && ![l hasPrefix:@"hia"] &&
        ![l hasPrefix:@"hie"]) {
      NSString *head = APXJoinList(
          loc, "std", [[strings subarrayWithRange:NSMakeRange(0, strings.count - 1)] arrayByAddingObject:@"\uFFFC"]);
      return [[head stringByReplacingOccurrencesOfString:@" y \uFFFC"
                                              withString:@" e \uFFFC"] stringByReplacingOccurrencesOfString:@"\uFFFC"
                                                                                                 withString:last];
    }
  }
  return APXJoinList(loc, "std", strings);
}
- (NSString *)stringForObjectValue:(id)object {
  return [object isKindOfClass:[NSArray class]] ? [self stringFromItems:object] : nil;
}
@end

// ---- NSRelativeDateTimeFormatter ----
@implementation NSRelativeDateTimeFormatter {
  NSLocale *_locale;
  NSCalendar *_calendar;
}
- (NSLocale *)locale { return _locale ?: NSLocale.currentLocale; }
- (void)setLocale:(NSLocale *)locale { _locale = [locale copy]; }
- (NSCalendar *)calendar { return _calendar ?: NSCalendar.currentCalendar; }
- (void)setCalendar:(NSCalendar *)calendar { _calendar = [calendar copy]; }
- (id)copyWithZone:(NSZone *)zone {
  NSRelativeDateTimeFormatter *f = [[[self class] alloc] init];
  f->_locale = _locale, f->_calendar = [_calendar copy], f -> _dateTimeStyle = _dateTimeStyle,
  f->_unitsStyle = _unitsStyle;
  f->_formattingContext = _formattingContext;
  return f;
}

- (NSString *)apx_string:(NSInteger)n unit:(const char *)unit past:(BOOL)past {
  int loc = APXLocaleIndex(self.locale);
  char width = _unitsStyle == NSRelativeDateTimeFormatterUnitsStyleShort ? 's'
               : _unitsStyle == NSRelativeDateTimeFormatterUnitsStyleAbbreviated ? 'n' : 'l';
  NSString *text = nil;
  if (_dateTimeStyle == NSRelativeDateTimeFormatterStyleNamed) {
    const char *name = APXLocF(loc, "r.%s.%c.%ld", unit, width, n);
    if (name) text = [NSString stringWithUTF8String:name];
  }
  if (!text) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.locale = self.locale;
    f.numberStyle = _unitsStyle == NSRelativeDateTimeFormatterUnitsStyleSpellOut ? NSNumberFormatterSpellOutStyle
                                                                                 : NSNumberFormatterDecimalStyle;
    NSString *number = [f stringFromNumber:@(labs(n))];
    int category = apx_plural_cardinal(APXLangOfData(loc), labs(n), labs(n), 0, 0, 0, 0);
    const char *pattern = APXLocF(loc, "r.%s.%c.%c.%s", unit, width, past ? 'p' : 'f', APXPluralNames[category])
                          ?: APXLocF(loc, "r.%s.%c.%c.other", unit, width, past ? 'p' : 'f');
    text = APXPattern(pattern, number, nil);
  }
  return _formattingContext == NSFormattingContextBeginningOfSentence ||
                 _formattingContext == NSFormattingContextStandalone
             ? APXCapitalizeFirst(text)
             : text;
}
- (NSString *)localizedStringFromDateComponents:(NSDateComponents *)c {
  static const struct { NSCalendarUnit unit; const char *name;
  } units[] = {{NSCalendarUnitYear, "year"},        {NSCalendarUnitMonth, "month"},  {NSCalendarUnitWeekOfYear, "week"},
               {NSCalendarUnitWeekOfMonth, "week"}, {NSCalendarUnitDay, "day"},      {NSCalendarUnitHour, "hour"},
               {NSCalendarUnitMinute, "minute"},    {NSCalendarUnitSecond, "second"}};
  const char *smallest = "second";
  for (size_t i = 0; i < sizeof units / sizeof *units; i++) {
    NSInteger v = [c valueForComponent:units[i].unit];
    if (v == NSDateComponentUndefined) continue;
    if (v) return [self apx_string:v unit:units[i].name past:v < 0];
    smallest = units[i].name;
  }
  return [self apx_string:0 unit:smallest past:NO];
}
- (NSString *)localizedStringForDate:(NSDate *)date relativeToDate:(NSDate *)reference {
  NSCalendarUnit units = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitWeekOfMonth | NSCalendarUnitDay |
                         NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
  return [self localizedStringFromDateComponents:[self.calendar components:units fromDate:reference toDate:date
                                                                   options:0]];
}
- (NSString *)localizedStringFromTimeInterval:(NSTimeInterval)interval {
  NSDate *now = [NSDate date];
  return [self localizedStringForDate:[now dateByAddingTimeInterval:interval] relativeToDate:now];
}
- (NSString *)stringForObjectValue:(id)object {
  if ([object isKindOfClass:[NSDate class]]) return [self localizedStringForDate:object relativeToDate:[NSDate date]];
  if ([object isKindOfClass:[NSDateComponents class]]) return [self localizedStringFromDateComponents:object];
  return nil;
}
@end
