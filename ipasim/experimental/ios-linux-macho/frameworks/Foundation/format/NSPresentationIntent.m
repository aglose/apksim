// The meaning of a Markdown text's blocks, and where its pieces stood.
#import "../Foundation_Private.h"

@implementation NSPresentationIntent
static NSPresentationIntent *intent(NSPresentationIntentKind kind, NSInteger identity, NSPresentationIntent *parent) {
  NSPresentationIntent *i = [NSPresentationIntent alloc];
  i->_intentKind = kind;
  i->_identity = identity;
  i->_parentIntent = parent;
  return i;
}
+ (NSPresentationIntent *)paragraphIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindParagraph, n, p); }
+ (NSPresentationIntent *)orderedListIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindOrderedList, n, p); }
+ (NSPresentationIntent *)unorderedListIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindUnorderedList, n, p); }
+ (NSPresentationIntent *)blockQuoteIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindBlockQuote, n, p); }
+ (NSPresentationIntent *)thematicBreakIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindThematicBreak, n, p); }
+ (NSPresentationIntent *)tableHeaderRowIntentWithIdentity:(NSInteger)n nestedInsideIntent:(NSPresentationIntent *)p { return intent(NSPresentationIntentKindTableHeaderRow, n, p); }
+ (NSPresentationIntent *)headerIntentWithIdentity:(NSInteger)n level:(NSInteger)level nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindHeader, n, p);
  i->_headerLevel = level;
  return i;
}
+ (NSPresentationIntent *)listItemIntentWithIdentity:(NSInteger)n ordinal:(NSInteger)ordinal nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindListItem, n, p);
  i->_ordinal = ordinal;
  return i;
}
+ (NSPresentationIntent *)codeBlockIntentWithIdentity:(NSInteger)n languageHint:(NSString *)hint nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindCodeBlock, n, p);
  i->_languageHint = [hint copy];
  return i;
}
+ (NSPresentationIntent *)tableIntentWithIdentity:(NSInteger)n columnCount:(NSInteger)count alignments:(NSArray<NSNumber *> *)a nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindTable, n, p);
  i->_columnCount = count;
  i->_columnAlignments = [a copy];
  return i;
}
+ (NSPresentationIntent *)tableRowIntentWithIdentity:(NSInteger)n row:(NSInteger)row nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindTableRow, n, p);
  i->_row = row;
  return i;
}
+ (NSPresentationIntent *)tableCellIntentWithIdentity:(NSInteger)n column:(NSInteger)column nestedInsideIntent:(NSPresentationIntent *)p {
  NSPresentationIntent *i = intent(NSPresentationIntentKindTableCell, n, p);
  i->_column = column;
  return i;
}
// How many lists and quotes it stands in.  UNDOCUMENTED: that the outermost list does not count, as text in it is at the first level.
- (NSInteger)indentationLevel {
  NSInteger lists = 0, quotes = 0;
  for (NSPresentationIntent *i = self; i; i = i->_parentIntent) {
    lists += i->_intentKind == NSPresentationIntentKindOrderedList || i->_intentKind == NSPresentationIntentKindUnorderedList;
    quotes += i->_intentKind == NSPresentationIntentKindBlockQuote;
  }
  return MAX(0, lists - 1) + quotes;
}
static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }
// Everything but the identities, and with them.
static BOOL equal(NSPresentationIntent *a, NSPresentationIntent *b, BOOL identities) {
  for (; a && b; a = a->_parentIntent, b = b->_parentIntent)
    if (a->_intentKind != b->_intentKind || (identities && a->_identity != b->_identity) || a->_headerLevel != b->_headerLevel || a->_ordinal != b->_ordinal ||
        a->_column != b->_column || a->_row != b->_row || a->_columnCount != b->_columnCount || !same(a->_columnAlignments, b->_columnAlignments) ||
        !same(a->_languageHint, b->_languageHint)) return NO;
  return !a && !b;
}
- (BOOL)isEquivalentToPresentationIntent:(NSPresentationIntent *)other { return equal(self, other, NO); }
- (BOOL)isEqual:(id)other { return self == other || ([other isKindOfClass:[NSPresentationIntent class]] && equal(self, other, YES)); }
- (NSUInteger)hash { return (NSUInteger)_identity * 31 + (NSUInteger)_intentKind; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description {
  static NSString *const names[] = {@"Paragraph", @"Header", @"OrderedList", @"UnorderedList", @"ListItem", @"CodeBlock", @"BlockQuote", @"ThematicBreak", @"Table",
                                    @"TableHeaderRow", @"TableRow", @"TableCell"};
  return [NSString stringWithFormat:@"[%@ (id %ld)]%@", names[_intentKind], (long)_identity, _parentIntent ? [@" in " stringByAppendingString:_parentIntent.description] : @""];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  NSInteger all[] = {_intentKind, _identity, _headerLevel, _ordinal, _column, _row, _columnCount};
  NSMutableArray *numbers = [NSMutableArray array];
  for (int i = 0; i < 7; i++) [numbers addObject:@(all[i])];
  [c encodeObject:numbers forKey:@"numbers"];
  [c encodeObject:_languageHint forKey:@"language"];
  [c encodeObject:_columnAlignments forKey:@"alignments"];
  [c encodeObject:_parentIntent forKey:@"parent"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *numeric = [NSSet setWithObjects:[NSArray class], [NSNumber class], nil];
  NSArray<NSNumber *> *n = [c decodeObjectOfClasses:numeric forKey:@"numbers"];
  if (![n isKindOfClass:[NSArray class]] || n.count != 7) return nil;
  for (id one in n) if (![one isKindOfClass:[NSNumber class]]) return nil;
  if (!(self = [super init])) return nil;
  _intentKind = MIN((NSUInteger)n[0].integerValue, (NSUInteger)NSPresentationIntentKindTableCell);
  _identity = n[1].integerValue, _headerLevel = n[2].integerValue, _ordinal = n[3].integerValue;
  _column = n[4].integerValue, _row = n[5].integerValue, _columnCount = n[6].integerValue;
  _languageHint = [c decodeObjectOfClass:[NSString class] forKey:@"language"];
  _columnAlignments = [c decodeObjectOfClasses:numeric forKey:@"alignments"];
  _parentIntent = [c decodeObjectOfClass:[NSPresentationIntent class] forKey:@"parent"];
  return self;
}
@end

@implementation NSAttributedStringMarkdownSourcePosition
- (instancetype)initWithStartLine:(NSInteger)a startColumn:(NSInteger)b endLine:(NSInteger)c endColumn:(NSInteger)d {
  if ((self = [super init])) _startLine = a, _startColumn = b, _endLine = c, _endColumn = d;
  return self;
}
// Columns count bytes of UTF-8, as the parsers of the specification do.  UNDOCUMENTED.
- (NSRange)rangeInString:(NSString *)string {
  NSUInteger length = string.length, from = NSNotFound, to = NSNotFound;
  NSInteger line = 1, column = 1;
  for (NSUInteger i = 0; i < length;) {
    NSUInteger size = 1;
    unichar c = [string characterAtIndex:i];
    if ((c & 0xFC00) == 0xD800 && i + 1 < length) size = 2;
    NSInteger bytes = size == 2 ? 4 : c < 0x80 ? 1 : c < 0x800 ? 2 : 3;
    if (line == _startLine && column >= _startColumn && from == NSNotFound) from = i;
    if (line == _endLine && column + bytes > _endColumn) { to = i + size; break; }
    i += size;
    if (c == '\n' || (c == '\r' && !(i < length && [string characterAtIndex:i] == '\n'))) line++, column = 1;
    else column += bytes;
  }
  return from == NSNotFound || to == NSNotFound || to < from ? NSMakeRange(NSNotFound, 0) : NSMakeRange(from, to - from);
}
- (BOOL)isEqual:(NSAttributedStringMarkdownSourcePosition *)o {
  return [o isKindOfClass:[NSAttributedStringMarkdownSourcePosition class]] && o->_startLine == _startLine && o->_startColumn == _startColumn &&
         o->_endLine == _endLine && o->_endColumn == _endColumn;
}
- (NSUInteger)hash { return (NSUInteger)(_startLine * 1009 + _startColumn); }
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_startLine forKey:@"startLine"];
  [c encodeInteger:_startColumn forKey:@"startColumn"];
  [c encodeInteger:_endLine forKey:@"endLine"];
  [c encodeInteger:_endColumn forKey:@"endColumn"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithStartLine:[c decodeIntegerForKey:@"startLine"] startColumn:[c decodeIntegerForKey:@"startColumn"]
                         endLine:[c decodeIntegerForKey:@"endLine"] endColumn:[c decodeIntegerForKey:@"endColumn"]];
}
@end

@implementation NSAttributedStringMarkdownParsingOptions
- (instancetype)init { return [super init]; }
- (id)copyWithZone:(NSZone *)zone {
  NSAttributedStringMarkdownParsingOptions *o = [[[self class] alloc] init];
  o->_allowsExtendedAttributes = _allowsExtendedAttributes;
  o->_interpretedSyntax = _interpretedSyntax;
  o->_failurePolicy = _failurePolicy;
  o->_languageCode = [_languageCode copy];
  o->_appliesSourcePositionAttributes = _appliesSourcePositionAttributes;
  return o;
}
@end
