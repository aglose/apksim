// Line breaks and languages of a string, digits of a locale, and index sections for other scripts.
#import "Check.h"

static NSArray *tokens(NSString *s, CFOptionFlags unit) {
  CFStringTokenizerRef t = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)s, CFRangeMake(0, (CFIndex)s.length), unit, NULL);
  NSMutableArray *all = [NSMutableArray array];
  while (all.count < 100 && CFStringTokenizerAdvanceToNextToken(t)) {
    CFRange r = CFStringTokenizerGetCurrentTokenRange(t);
    [all addObject:[s substringWithRange:NSMakeRange((NSUInteger)r.location, (NSUInteger)r.length)]];
  }
  CFRelease(t);
  return all;
}
static NSString *language(NSString *s) {
  return CFBridgingRelease(CFStringTokenizerCopyBestStringLanguage((__bridge CFStringRef)s, CFRangeMake(0, (CFIndex)s.length)));
}
static NSInteger section(NSString *s) {
  return [UILocalizedIndexedCollation.currentCollation sectionForObject:s collationStringSelector:@selector(description)];
}
static NSString *sectionTitle(NSString *s) { return UILocalizedIndexedCollation.currentCollation.sectionTitles[(NSUInteger)section(s)]; }

void check_texts(void) {
  SAME(tokens(@"A well-known  (big) ship\nsails 日本。", kCFStringTokenizerUnitLineBreak),
       (@[ @"A ", @"well-", @"known  ", @"(big) ", @"ship\n", @"sails ", @"日", @"本。" ]));
  SAME(tokens(@"", kCFStringTokenizerUnitLineBreak), @[]);
  CFStringTokenizerRef t = CFStringTokenizerCreate(NULL, CFSTR("one two three"), CFRangeMake(0, 13), kCFStringTokenizerUnitLineBreak, NULL);
  CHECK(CFStringTokenizerGoToTokenAtIndex(t, 5));
  INT(CFStringTokenizerGetCurrentTokenRange(t).location, 4);
  INT(CFStringTokenizerGetCurrentTokenRange(t).length, 4);
  CFRelease(t);
  SAME(language(@"The ship is in the harbour and it was built for this"), @"en");
  SAME(language(@"Das Schiff ist nicht im Hafen und es ist alt"), @"de");
  SAME(language(@"Le bateau est dans le port et il est vieux"), @"fr");
  SAME(language(@"Корабль стоит в порту"), @"ru");
  SAME(language(@"Корабель стоїть у порту"), @"uk");
  SAME(language(@"船は港にあります"), @"ja");
  SAME(language(@"배는 항구에 있다"), @"ko");
  SAME(language(@"12 + 30"), nil);

  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterDecimalStyle;
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US@numbers=deva"];
  SAME([f stringFromNumber:@1234.5], @"१,२३४.५");
  INT([[f numberFromString:@"१,२३४"] intValue], 1234);
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US@numbers=thai"];
  SAME([f stringFromNumber:@42], @"๔๒");
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US@numbers=arab"];
  SAME([f stringFromNumber:@7], @"٧");
  NSDateFormatter *d = [NSDateFormatter new];
  d.locale = [NSLocale localeWithLocaleIdentifier:@"en_US@numbers=fullwide"];
  d.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  d.dateFormat = @"yyyy MMM d";
  SAME([d stringFromDate:[NSDate dateWithTimeIntervalSince1970:0]], @"１９７０ Jan １");
}
// check.py starts the app once more in each of these languages.
void check_sections(void) {
  NSString *l = NSBundle.mainBundle.preferredLocalizations.firstObject;
  NSArray *titles = UILocalizedIndexedCollation.currentCollation.sectionTitles;
  SAME(titles.lastObject, @"#");
  SAME(sectionTitle(@"zoe"), @"Z");
  SAME(sectionTitle(@"3 cats"), @"#");
  if ([l isEqual:@"ru"]) {
    INT(titles.count, 33 + 27);
    SAME(sectionTitle(@"йога"), @"Й");
    SAME(sectionTitle(@"Ёлка"), @"Ё");
    SAME(sectionTitle(@"борщ"), @"Б");
  } else if ([l isEqual:@"ko"]) {
    SAME(sectionTitle(@"김밥"), @"ㄱ");
    SAME(sectionTitle(@"까치"), @"ㄱ");
    SAME(sectionTitle(@"하나"), @"ㅎ");
  } else if ([l isEqual:@"ja"]) {
    SAME(sectionTitle(@"がっこう"), @"か");
    SAME(sectionTitle(@"ピアノ"), @"は");
    SAME(sectionTitle(@"ん"), @"わ");
    SAME(sectionTitle(@"ゃ"), @"や");
  } else if ([l isEqual:@"el"]) {
    SAME(sectionTitle(@"Άννα"), @"Α");
    SAME(sectionTitle(@"ώρα"), @"Ω");
  } else if ([l isEqual:@"th"]) {
    SAME(sectionTitle(@"เกม"), @"ก");
  } else if ([l isEqual:@"zh"] && ![sectionTitle(@"北京") isEqual:@"#"]) {  // with ICU
    SAME(sectionTitle(@"北京"), @"B");
    SAME(sectionTitle(@"阿"), @"A");
    SAME(sectionTitle(@"上海"), @"S");
    SAME(sectionTitle(@"中国"), @"Z");
    SAME(([UILocalizedIndexedCollation.currentCollation sortedArrayFromArray:@[ @"中国", @"上海", @"北京" ] collationStringSelector:@selector(description)]), (@[ @"北京", @"上海", @"中国" ]));
    fprintf(stderr, "filed by ICU\n");
  }
  fprintf(stderr, "sections of %s\n", l.UTF8String);
}
