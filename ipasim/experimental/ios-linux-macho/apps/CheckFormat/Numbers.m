#import "Check.h"

#define D(text) [NSDecimalNumber decimalNumberWithString:text]

void CheckDecimal(void) {
  EQ([D(@"0.1") decimalNumberByAdding:D(@"0.2")].stringValue, @"0.3");
  EQ([D(@"1") decimalNumberBySubtracting:D(@"0.9")].stringValue, @"0.1");
  EQ([D(@"123456789012345678901234567890") decimalNumberByMultiplyingBy:D(@"2")].stringValue,
     @"246913578024691357802469135780");
  EQ([D(@"1") decimalNumberByDividingBy:D(@"3")].stringValue, @"0.33333333333333333333333333333333333333");
  EQ([D(@"2") decimalNumberByDividingBy:D(@"3")].stringValue, @"0.66666666666666666666666666666666666666");
  EQ([D(@"10") decimalNumberByDividingBy:D(@"4")].stringValue, @"2.5");
  EQ([D(@"1.5") decimalNumberByRaisingToPower:3].stringValue, @"3.375");
  EQ([D(@"1.5") decimalNumberByMultiplyingByPowerOf10:3].stringValue, @"1500");
  EQ(D(@"-12.500").stringValue, @"-12.5");
  EQ(D(@"1e3").stringValue, @"1000");
  EQ(D(@"abc"), NSDecimalNumber.notANumber);
  OK(D(@"abc") == NSDecimalNumber.notANumber);  // libraries compare the pointers
  EQ(NSDecimalNumber.notANumber.stringValue, @"NaN");
  EQ([NSDecimalNumber decimalNumberWithMantissa:12345 exponent:-2 isNegative:YES].stringValue, @"-123.45");
  EQ([NSDecimalNumber decimalNumberWithString:@"1,5" locale:Locale(@"de_DE")].stringValue, @"1.5");
  EQ([D(@"1234.5") descriptionWithLocale:Locale(@"fr_FR")], @"1234,5");
  EQ(NSDecimalNumber.maximumDecimalNumber.stringValue,
     [@"340282366920938463463374607431768211455" stringByAppendingString:[@"" stringByPaddingToLength:127
                                                                                           withString:@"0"
                                                                                      startingAtIndex:0]]);
  NSString * (^round)(NSRoundingMode, short, NSString *) = ^(NSRoundingMode mode, short scale, NSString *text) {
    return [D(text) decimalNumberByRoundingAccordingToBehavior:[NSDecimalNumberHandler
                                                                   decimalNumberHandlerWithRoundingMode:mode
                                                                                                  scale:scale
                                                                                       raiseOnExactness:NO
                                                                                        raiseOnOverflow:NO
                                                                                       raiseOnUnderflow:NO
                                                                                    raiseOnDivideByZero:NO]]
        .stringValue;
  };
  EQ(round(NSRoundPlain, 2, @"1.005"), @"1.01");
  EQ(round(NSRoundBankers, 2, @"1.005"), @"1");
  EQ(round(NSRoundBankers, 2, @"1.015"), @"1.02");
  EQ(round(NSRoundUp, 0, @"1.1"), @"2");
  EQ(round(NSRoundDown, 0, @"1.9"), @"1");
  EQ(round(NSRoundPlain, -2, @"1250"), @"1300");
  EQ(Raises(^{ [D(@"1") decimalNumberByDividingBy:NSDecimalNumber.zero]; }), NSDecimalNumberDivideByZeroException);
  EQN([D(@"1.10") compare:D(@"1.1")], NSOrderedSame);
  EQN([D(@"-2") compare:D(@"1")], NSOrderedAscending);
  EQN([D(@"2.5") compare:@2], NSOrderedDescending);
  OK([D(@"2.50") isEqual:D(@"2.5")] && D(@"2.50").hash == D(@"2.5").hash);
  OK([D(@"3") isEqualToNumber:@3]);
  EQN(D(@"3.99").integerValue, 3);
  NEAR(D(@"-0.125").doubleValue, -0.125);
  EQ([NSDecimalNumber decimalNumberWithDecimal:@(0.1).decimalValue].stringValue, @"0.1");
  EQ([NSDecimalNumber decimalNumberWithDecimal:@(NSIntegerMin).decimalValue].stringValue, @"-9223372036854775808");
  NSDecimal a = D(@"100").decimalValue, b = D(@"0.001").decimalValue, r;
  EQN(NSDecimalAdd(&r, &a, &b, NSRoundPlain), NSCalculationNoError);
  EQ(NSDecimalString(&r, nil), @"100.001");
  // The identity a = (a / b) * b, within the last digits.
  srandom(5);
  int wrong = 0;
  for (int i = 0; i < 500; i++) {
    NSDecimalNumber *x = [NSDecimalNumber decimalNumberWithMantissa:random() + 1 exponent:-(short)(random() % 12)
                                                         isNegative:i & 1];
    NSDecimalNumber *y = [NSDecimalNumber decimalNumberWithMantissa:random() + 1 exponent:-(short)(random() % 12)
                                                         isNegative:i & 2];
    NSDecimalNumber *back = [[x decimalNumberByDividingBy:y] decimalNumberByMultiplyingBy:y];
    if (fabs(back.doubleValue / x.doubleValue - 1) > 1e-15) wrong++;
    if (![[[x decimalNumberByAdding:y] decimalNumberBySubtracting:y] isEqual:x]) wrong++;
    if (![[x decimalNumberByMultiplyingBy:y] isEqual:[y decimalNumberByMultiplyingBy:x]]) wrong++;
  }
  EQN(wrong, 0);
}

void CheckNumbers(void) {
  __block NSNumberFormatter *f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  NSString *(^s)(double) = ^(double v) { return [f stringFromNumber:@(v)]; };
  EQ(s(1234.5), @"1234");
  f.numberStyle = NSNumberFormatterDecimalStyle;
  EQ(s(1234.56789), @"1,234.568");
  EQ(s(0.0005), @"0");
  EQ(s(0.0015), @"0.002");
  EQ(s(-0.0001), @"-0");
  EQ(s(INFINITY), @"+∞");
  EQ(s(NAN), @"NaN");
  EQ([f stringFromNumber:@(LLONG_MIN)], @"-9,223,372,036,854,775,808");
  EQ([f stringFromNumber:@(ULLONG_MAX)], @"18,446,744,073,709,551,615");
  EQ([f stringFromNumber:D(@"12345678901234567890.125")], @"12,345,678,901,234,567,890.125");
  f.minimumFractionDigits = 2;
  EQ(s(5), @"5.00");
  f.maximumFractionDigits = 2;
  EQ(s(1.005), @"1.00");  // half to even, of the shortest text of the number
  f.roundingMode = NSNumberFormatterRoundHalfUp;
  EQ(s(2.345), @"2.35");
  f.roundingMode = NSNumberFormatterRoundFloor;
  EQ(s(-1.001), @"-1.01");
  f.roundingMode = NSNumberFormatterRoundCeiling;
  EQ(s(1.001), @"1.01");
  f.roundingMode = NSNumberFormatterRoundHalfEven;
  f.minimumFractionDigits = 0;
  f.minimumIntegerDigits = 5;
  EQ(s(42), @"00,042");
  f.usesGroupingSeparator = NO;
  EQ(s(42), @"00042");
  f.minimumIntegerDigits = 1;
  f.usesSignificantDigits = YES;
  f.maximumSignificantDigits = 3;
  EQ(s(123456), @"123000");
  EQ(s(0.0123456), @"0.0123");
  f.usesSignificantDigits = NO;
  f.positivePrefix = @"+";
  EQ(s(3), @"+3");
  f.positivePrefix = nil;
  f.multiplier = @100;
  EQ(s(0.5), @"50");

  f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  f.numberStyle = NSNumberFormatterPercentStyle;
  EQ(s(0.125), @"12%");
  f.maximumFractionDigits = 1;
  EQ(s(0.125), @"12.5%");
  EQ([f numberFromString:@"12.5%"], @0.125);
  f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  f.numberStyle = NSNumberFormatterScientificStyle;
  EQ(s(1234.5), @"1.2345E3");
  EQ(s(0), @"0E0");
  f.numberStyle = NSNumberFormatterOrdinalStyle;
  EQ(s(1), @"1st");
  EQ(s(12), @"12th");
  EQ(s(1023), @"1,023rd");
  f.numberStyle = NSNumberFormatterCurrencyStyle;
  f.currencySymbol = @"";
  EQ(s(5), @"5.00");
  f.currencySymbol = nil;
  EQ(s(5), @"$5.00");
  f.currencyCode = @"XBT";
  EQ(s(5), @"XBT" NB @"5.00");
  EQ([f numberFromString:@"$1,234.50"], nil);
  f.currencyCode = @"USD";
  EQ([f numberFromString:@"$1,234.50"], @1234.5);
  EQ([f numberFromString:@"-$1.50"], @(-1.5));

  f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  f.positiveFormat = @"#,##0.00;(#,##0.00)";
  EQ(s(1234.5), @"1,234.50");
  EQ(s(-1234.5), @"(1,234.50)");
  f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  f.positiveFormat = @"0.0#";
  EQ(s(3), @"3.0");
  EQ(s(3.456), @"3.46");
  f.zeroSymbol = @"none";
  EQ(s(0), @"none");

  f = [NSNumberFormatter new];
  f.locale = Locale(@"en_US");
  f.numberStyle = NSNumberFormatterDecimalStyle;
  EQ([f numberFromString:@"1,234.5"], @1234.5);
  EQ([f numberFromString:@"12abc"], nil);
  EQ([f numberFromString:@""], nil);
  EQ([f numberFromString:@"-42"], @(-42));
  EQ([f numberFromString:@"9007199254740993"], @9007199254740993);
  f.generatesDecimalNumbers = YES;
  EQ([[f numberFromString:@"0.1"] class], [NSDecimalNumber class]);
  f.locale = Locale(@"de_DE");
  EQ([f numberFromString:@"1.234,5"].stringValue, @"1234.5");
  f.locale = Locale(@"en_US_POSIX");
  EQ(s(1234567.5), @"1234567.5");
  EQ([NSNumberFormatter localizedStringFromNumber:@0.5 numberStyle:NSNumberFormatterPercentStyle], @"50%");
  f.locale = Locale(@"en_IN");
  EQ([f stringFromNumber:@1234567], @"12,34,567");
}

void CheckSpelling(void) {
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterSpellOutStyle;
  NSString *(^s)(NSString *, double) = ^(NSString *locale, double v) {
    f.locale = Locale(locale);
    return [f stringFromNumber:@(v)];
  };
  EQ(s(@"en_US", 0), @"zero");
  EQ(s(@"en_US", 21), @"twenty-one");
  EQ(s(@"en_US", 342), @"three hundred forty-two");
  EQ(s(@"en_US", 1234567), @"one million two hundred thirty-four thousand five hundred sixty-seven");
  EQ(s(@"en_US", -5), @"minus five");
  EQ(s(@"en_GB", 21), @"twenty-one");
  EQ(s(@"de_AT", 5), @"fünf");
  EQ(s(@"es_MX", 5), @"cinco");
  EQ(s(@"en_US", 3.14), @"three point one four");
  EQ(s(@"de_DE", 21), @"ein­und­zwanzig");
  EQ(s(@"fr_FR", 80), @"quatre-vingts");
  EQ(s(@"fr_FR", 71), @"soixante-et-onze");
  EQ(s(@"es_ES", 22), @"veintidós");
  EQ(s(@"it_IT", 23), @"venti­tré");
  EQ(s(@"ja_JP", 1234), @"千二百三十四");
  EQ(s(@"ar_EG", 21), @"واحد وعشرون");
  EQ(s(@"he_IL", 21), @"עשרים ואחת");
}

// Arabic digits both ways, and lists whose "and" depends on the word after it. Tables.m has more of these languages.
void CheckOtherDigits(void) {
  NSLocale *egypt = Locale(@"ar_EG");
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterDecimalStyle;
  f.locale = egypt;
  EQ([f stringFromNumber:@1234.5], @"١٬٢٣٤٫٥");
  EQ([f numberFromString:@"١٬٢٣٤٫٥"], @1234.5);
  EQ([f numberFromString:@"1234"], @1234);
  EQ([f numberFromString:[f stringFromNumber:@(-7.25)]], @(-7.25));
  EQ([f numberFromString:@"-٧"], @(-7));  // typed: without the mark of direction that is printed
  f.locale = Locale(@"ar@numbers=latn");
  EQ([f stringFromNumber:@1234.5], @"1,234.5");
  f.locale = Locale(@"ar_AE");
  EQ([f stringFromNumber:@1234.5], @"1,234.5");
  EQ(([[NSString alloc] initWithFormat:@"%d %.1f %03d %x" locale:egypt, 12, 2.5, 7, 255]), @"١٢ ٢٫٥ ٠٠٧ ff");
  NSDateComponentsFormatter *clock = [NSDateComponentsFormatter new];
  NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  calendar.locale = egypt;
  clock.calendar = calendar;
  clock.unitsStyle = NSDateComponentsFormatterUnitsStylePositional;
  EQ([clock stringFromTimeInterval:3930], @"١:٠٥:٣٠");
  EQ([Locale(@"iw_IL") localizedStringForLanguageCode:@"he"], @"עברית");
  NSListFormatter *l = [NSListFormatter new];
  l.locale = Locale(@"es_ES");
  EQ([l stringFromItems:(@[ @"Francia", @"Italia" ])], @"Francia e Italia");
  EQ([l stringFromItems:(@[ @"agua", @"madera", @"hierro" ])], @"agua, madera y hierro");
  l.locale = Locale(@"he_IL");
  EQ([l stringFromItems:(@[ @"א", @"ב" ])], @"א וב");
}

void CheckLocales(void) {
  NSLocale *us = Locale(@"en_US"), *de = Locale(@"de_DE");
  EQ(us.languageCode, @"en");
  EQ(us.countryCode, @"US");
  EQ(us.decimalSeparator, @".");
  EQ(de.decimalSeparator, @",");
  EQ(de.groupingSeparator, @".");
  EQ(Locale(@"fr_FR").groupingSeparator, NNB);
  EQ(de.currencyCode, @"EUR");
  EQ(de.currencySymbol, @"€");
  EQ(Locale(@"en_GB").currencySymbol, @"£");
  OK(de.usesMetricSystem && !us.usesMetricSystem);
  EQ([us objectForKey:NSLocaleMeasurementSystem], @"U.S.");
  EQ([de objectForKey:NSLocaleMeasurementSystem], @"Metric");
  EQ([Locale(@"en_GB") objectForKey:NSLocaleMeasurementSystem], @"U.K.");
  EQ([us objectForKey:NSLocaleCountryCode], @"US");
  EQ([us localizedStringForCountryCode:@"DE"], @"Germany");
  EQ([de localizedStringForCountryCode:@"DE"], @"Deutschland");
  EQ([us localizedStringForLanguageCode:@"fr"], @"French");
  EQ([Locale(@"fr_FR") localizedStringForLanguageCode:@"fr"], @"français");
  EQ([us localizedStringForCurrencyCode:@"EUR"], @"Euro");
  EQ([us localizedStringForLocaleIdentifier:@"de_AT"], @"German (Austria)");
  EQ([us displayNameForKey:NSLocaleIdentifier value:@"fr_CA"], @"French (Canada)");
  EQ(de.quotationBeginDelimiter, @"„");
  EQ(de.quotationEndDelimiter, @"“");
  EQ(Locale(@"zh_Hant_TW").scriptCode, @"Hant");
  EQ(Locale(@"en-US").localeIdentifier, @"en-US");
  EQ(([NSLocale componentsFromLocaleIdentifier:@"zh_Hant_TW"]),
     (@{NSLocaleLanguageCode : @"zh", NSLocaleScriptCode : @"Hant", NSLocaleCountryCode : @"TW"}));
  EQ([NSLocale canonicalLanguageIdentifierFromString:@"en_US"], @"en-US");
  EQN([NSLocale characterDirectionForLanguage:@"ar"], NSLocaleLanguageDirectionRightToLeft);
  EQN([NSLocale characterDirectionForLanguage:@"en"], NSLocaleLanguageDirectionLeftToRight);
  OK([NSLocale.ISOCountryCodes containsObject:@"FR"] && [NSLocale.ISOCurrencyCodes containsObject:@"JPY"]);
  OK([NSLocale.availableLocaleIdentifiers containsObject:@"de_DE"]);
  OK(NSLocale.preferredLanguages.count > 0 && NSLocale.currentLocale.localeIdentifier.length > 0);
  OK([Locale(@"fr_FR") isEqual:Locale(@"fr_FR")] && ![us isEqual:de]);
  EQ(us.calendarIdentifier, NSCalendarIdentifierGregorian);
  // What the runner was started with (--locale, --timezone), in every formatter's default.
  NSDateFormatter *f = [NSDateFormatter new];
  f.dateStyle = NSDateFormatterFullStyle;
  f.timeStyle = NSDateFormatterFullStyle;
  NSLog(@"%@ %@ %@: %@, %@", NSLocale.currentLocale.localeIdentifier, NSLocale.preferredLanguages,
        NSTimeZone.localTimeZone.name, [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:0]],
        [NSNumberFormatter localizedStringFromNumber:@1234.5 numberStyle:NSNumberFormatterCurrencyStyle]);
}
