#import "Check.h"

@interface Person : NSObject
@property (nonatomic, copy) NSString *name;
@end
@implementation Person
+ (instancetype)named:(NSString *)name {
  Person *p = [self new];
  p.name = name;
  return p;
}
@end

static NSString *text(NSPersonNameComponents *c, NSPersonNameComponentsFormatterStyle style) {
  return [NSPersonNameComponentsFormatter localizedStringFromPersonNameComponents:c style:style options:0];
}
void check_names(void) {
  NSPersonNameComponents *c = [NSPersonNameComponents new];
  SAME(text(c, NSPersonNameComponentsFormatterStyleDefault), @"");
  c.givenName = @"Noah";
  SAME(text(c, NSPersonNameComponentsFormatterStyleDefault), @"Noah");
  SAME(text(c, NSPersonNameComponentsFormatterStyleAbbreviated), @"N");
  c.familyName = @"Evans";
  SAME(text(c, NSPersonNameComponentsFormatterStyleDefault), @"Noah Evans");
  SAME(text(c, NSPersonNameComponentsFormatterStyleMedium), @"Noah Evans");
  SAME(text(c, NSPersonNameComponentsFormatterStyleShort), @"Noah");
  SAME(text(c, NSPersonNameComponentsFormatterStyleAbbreviated), @"NE");
  c.namePrefix = @"Dr.";
  c.middleName = @"Lee";
  c.nameSuffix = @"Jr.";
  SAME(text(c, NSPersonNameComponentsFormatterStyleLong), @"Dr. Noah Lee Evans Jr.");
  SAME(text(c, NSPersonNameComponentsFormatterStyleDefault), @"Noah Evans");
  c.nickname = @"Noe";
  SAME(text(c, NSPersonNameComponentsFormatterStyleShort), @"Noe");
  NSPersonNameComponents *d = [c copy];
  SAME(d, c);
  d.familyName = @"Ito";
  CHECK(![d isEqual:c]);
  SAME(c.familyName, @"Evans");
  NSPersonNameComponents *east = [NSPersonNameComponents new];
  east.givenName = @"太郎";
  east.familyName = @"山田";
  SAME(text(east, NSPersonNameComponentsFormatterStyleDefault), @"山田太郎");
  NSPersonNameComponentsFormatter *f = [NSPersonNameComponentsFormatter new];
  NSPersonNameComponents *read = [f personNameComponentsFromString:@"Dr. Mary Ann Smith"];
  SAME(read.namePrefix, @"Dr.");
  SAME(read.givenName, @"Mary");
  SAME(read.middleName, @"Ann");
  SAME(read.familyName, @"Smith");
  read = [f personNameComponentsFromString:@"Appleseed, John"];
  SAME(read.givenName, @"John");
  SAME(read.familyName, @"Appleseed");
  SAME([f personNameComponentsFromString:@" "], nil);
  NSAttributedString *marked = [f annotatedStringFromPersonNameComponents:c];
  SAME(marked.string, @"Noah Evans");
  SAME([marked attribute:NSPersonNameComponentKey atIndex:0 effectiveRange:NULL], NSPersonNameComponentGivenName);
  SAME([marked attribute:NSPersonNameComponentKey atIndex:4 effectiveRange:NULL], NSPersonNameComponentDelimiter);
  SAME([marked attribute:NSPersonNameComponentKey atIndex:5 effectiveRange:NULL], NSPersonNameComponentFamilyName);
}

static NSInteger section(NSString *name) {
  return [UILocalizedIndexedCollation.currentCollation sectionForObject:[Person named:name]
                                                collationStringSelector:@selector(name)];
}
void check_collation(void) {
  UILocalizedIndexedCollation *c = UILocalizedIndexedCollation.currentCollation;
  CHECK(c == UILocalizedIndexedCollation.currentCollation);
  INT(c.sectionTitles.count, 27);
  SAME(c.sectionTitles.firstObject, @"A");
  SAME(c.sectionTitles[25], @"Z");
  SAME(c.sectionTitles.lastObject, @"#");
  SAME(c.sectionIndexTitles, c.sectionTitles);
  INT([c sectionForSectionIndexTitleAtIndex:5], 5);
  INT(section(@"apple"), 0);
  INT(section(@"Åberg"), 0);
  INT(section(@"Özdemir"), 14);
  INT(section(@"Ørsted"), 14);
  INT(section(@"Łuczak"), 11);
  INT(section(@"ßeta"), 18);
  INT(section(@"zoë"), 25);
  INT(section(@"3rd Street Garage"), 26);
  INT(section(@""), 26);
  INT(section(@"(none)"), 26);
  NSArray *people = @[
    [Person named:@"Émile"], [Person named:@"zoe"], [Person named:@"Eva"], [Person named:@"adam"], [Person named:@"Bea"]
  ];
  SAME([[c sortedArrayFromArray:people collationStringSelector:@selector(name)] valueForKey:@"name"],
       (@[ @"adam", @"Bea", @"Émile", @"Eva", @"zoe" ]));
  SAME(UITextContentTypeName, @"name");
  SAME(UITextContentTypeOneTimeCode, @"one-time-code");
}
