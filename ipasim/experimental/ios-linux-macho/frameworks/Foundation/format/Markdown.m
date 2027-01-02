// Markdown as an attributed string, from the CommonMark specification 0.31 and that of GitHub's tables, strikethrough and links without
// brackets. It reads as the Swift one does (swift/Foundation/Markdown.swift), without ^[text](attribute: value).
#import "../Foundation_Private.h"

enum {
  MaxDepth = 32,     // of lists and quotes in each other, and of parentheses in an address; what is deeper is text
  MaxLabel = 999,    // the specification's
};

@interface ApxMarkdownMark : NSObject {
 @public
  NSUInteger _piece, _count, _original, _start, _marks;
  unichar _mark;
  BOOL _opens, _closes, _image;
}
@end
@implementation ApxMarkdownMark
@end
@interface ApxMarkdownPiece : NSObject {
 @public
  NSMutableString *_text;
  NSInlinePresentationIntent _intent;
  NSMutableDictionary *_more;
  NSUInteger _from, _to;
}
@end
@implementation ApxMarkdownPiece
@end

static NSRegularExpression *expression(NSString *pattern) {
  static NSMutableDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
  @synchronized(all) {
    NSRegularExpression *e = all[pattern];
    if (!e) all[pattern] = e = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    return e;
  }
}
static NSTextCheckingResult *match(NSString *pattern, NSString *s) { return [expression(pattern) firstMatchInString:s options:0 range:NSMakeRange(0, s.length)]; }
static NSString *part(NSTextCheckingResult *m, NSUInteger n, NSString *s) {
  NSRange r = [m rangeAtIndex:n];
  return r.location == NSNotFound ? nil : [s substringWithRange:r];
}
static BOOL blank(NSString *s) { return ![s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length; }
static NSUInteger indent(NSString *s) {
  NSUInteger n = 0;
  while (n < s.length && [s characterAtIndex:n] == ' ') n++;
  return n;
}
static NSString *without(NSString *s, NSUInteger n) { return [s substringFromIndex:MIN(n, s.length)]; }
static BOOL thematic(NSString *s) { return match(@"^ {0,3}(?:(?:- *){3,}|(?:\\* *){3,}|(?:_ *){3,})$", s) != nil; }
static NSTextCheckingResult *heading(NSString *s) { return match(@"^ {0,3}(#{1,6})(?: +(.*?))?" "?(?: +#+)? *$", s); }
static NSTextCheckingResult *fence(NSString *s) {
  NSTextCheckingResult *m = match(@"^( {0,3})(`{3,}|~{3,}) *(.*?) *$", s);
  return m && !([part(m, 2, s) hasPrefix:@"`"] && [part(m, 3, s) containsString:@"`"]) ? m : nil;
}
static BOOL quote(NSString *s) { return match(@"^ {0,3}>", s) != nil; }
typedef struct { unichar mark; NSInteger ordinal; NSUInteger content; BOOL empty; } Item;  // mark 0: no item; ordinal -1: a bullet
static Item item(NSString *s) {
  Item it = {0};
  NSTextCheckingResult *m = thematic(s) ? nil : match(@"^( {0,3})(?:([-+*])|([0-9]{1,9})([.)]))( +|$)", s);
  if (!m) return it;
  NSUInteger all = [m rangeAtIndex:0].length, gap = [m rangeAtIndex:5].length;
  NSString *bullet = part(m, 2, s), *number = part(m, 3, s);
  it.mark = [bullet ?: part(m, 4, s) characterAtIndex:0];
  it.ordinal = bullet ? -1 : number.integerValue;
  it.empty = all == s.length;
  it.content = all - gap + (it.empty || gap > 4 ? 1 : gap);
  return it;
}
static BOOL interrupts(NSString *s) {  // whether it ends the paragraph before it
  if (indent(s) >= 4) return NO;
  Item it = item(s);
  if (it.mark) return !it.empty && (it.ordinal < 0 || it.ordinal == 1);
  return heading(s) || thematic(s) || fence(s) || quote(s);
}
static NSArray<NSString *> *row(NSString *s) {
  NSMutableArray<NSString *> *cells = [NSMutableArray array];
  NSMutableString *cell = [NSMutableString string];
  s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  void (^end)(void) = ^{
    [cells addObject:[cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
    [cell setString:@""];
  };
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\\' && i + 1 < s.length && [s characterAtIndex:i + 1] == '|') [cell appendString:@"|"], i++;
    else if (c == '|') end();
    else [cell appendFormat:@"%C", c];
  }
  end();
  if (!cells.firstObject.length) [cells removeObjectAtIndex:0];
  if (cells.count && !cells.lastObject.length) [cells removeLastObject];
  return cells;
}
static NSString *label(NSString *s) {
  NSMutableArray *words = [NSMutableArray array];
  for (NSString *w in [s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) if (w.length) [words addObject:w];
  return [words componentsJoinedByString:@" "].lowercaseString;
}
static BOOL punctuation(unichar c) { return (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E); }
static BOOL symbol(unichar c) {
  return punctuation(c) || (c > 0x7F && ([NSCharacterSet.punctuationCharacterSet characterIsMember:c] || [NSCharacterSet.symbolCharacterSet characterIsMember:c]));
}
static BOOL space(unichar c) { return APXIsWhitespace(c, YES); }

@interface ApxMarkdown : NSObject {
 @public
  NSAttributedStringMarkdownParsingOptions *_options;
  NSURL *_base;
  NSMutableDictionary<NSString *, NSArray *> *_definitions;  // the address and the title
  NSMutableAttributedString *_out;
  NSInteger _identity;
}
@end
@implementation ApxMarkdown
// ---- Within a paragraph ----
static NSUInteger run(NSString *s, NSUInteger i) {
  NSUInteger n = 1;
  while (i + n < s.length && [s characterAtIndex:i + n] == [s characterAtIndex:i]) n++;
  return n;
}
// The specification's "process emphasis": finds the opening mark of each closing one.
static void emphasise(NSArray<ApxMarkdownPiece *> *pieces, NSMutableArray<ApxMarkdownMark *> *all, NSUInteger bottom) {
  NSUInteger c = bottom, none[14];  // for each kind of closing mark, below which place no opening one is for it: nothing is looked for twice
  for (int k = 0; k < 14; k++) none[k] = bottom;
  while (c < all.count) {
    ApxMarkdownMark *b = all[c], *a = nil;
    if (!b->_closes) { c++; continue; }
    NSUInteger o = c, *least = &none[b->_mark == '~' ? 11 + b->_count : (b->_mark == '_' ? 6 : 0) + (b->_opens ? 3 : 0) + b->_original % 3];
    while (o > *least) {
      ApxMarkdownMark *m = all[--o];
      BOOL odd = m->_mark != '~' && (m->_closes || b->_opens) && (m->_original + b->_original) % 3 == 0 && (m->_original % 3 || b->_original % 3);
      if (m->_mark == b->_mark && m->_opens && !odd && (m->_mark != '~' || m->_count == b->_count)) { a = m; break; }
    }
    if (!a) {
      *least = c;
      if (b->_opens) c++;
      else [all removeObjectAtIndex:c];
      continue;
    }
    NSUInteger use = b->_mark == '~' ? b->_count : a->_count >= 2 && b->_count >= 2 ? 2 : 1;
    NSInlinePresentationIntent intent = b->_mark == '~' ? NSInlinePresentationIntentStrikethrough : use == 2 ? NSInlinePresentationIntentStronglyEmphasized : NSInlinePresentationIntentEmphasized;
    for (NSUInteger p = a->_piece + 1; p < b->_piece; p++) pieces[p]->_intent |= intent;
    [pieces[a->_piece]->_text deleteCharactersInRange:NSMakeRange(0, use)];
    [pieces[b->_piece]->_text deleteCharactersInRange:NSMakeRange(0, use)];
    [all removeObjectsInRange:NSMakeRange(o + 1, c - o - 1)];
    c = o + 1;
    a->_count -= use, b->_count -= use;
    if (!b->_count) [all removeObjectAtIndex:c];
    if (!a->_count) [all removeObjectAtIndex:o], c--;
    for (int k = 0; k < 14; k++) none[k] = MIN(none[k], a->_count ? o + 1 : o);
  }
  [all removeObjectsInRange:NSMakeRange(bottom, all.count - bottom)];
}
// The text of a link's address or title, without the backslashes that say that a character is meant as it is: in an address only those before punctuation.
static NSString *unescaped(NSString *s, NSUInteger from, NSUInteger to, BOOL address) {
  NSMutableString *t = [NSMutableString string];
  for (NSUInteger i = from; i < to; i++) {
    if ([s characterAtIndex:i] != '\\' || i + 1 >= to || (address && !punctuation([s characterAtIndex:i + 1]))) continue;
    [t appendString:[s substringWithRange:NSMakeRange(from, i - from)]];
    from = ++i;
  }
  [t appendString:[s substringWithRange:NSMakeRange(from, to - from)]];
  return t;
}
// Where the link goes whose text ends at i: "(url 'title')", or the name of a definition. nil: it is no link.
- (NSArray *)targetIn:(NSString *)s at:(NSUInteger)i from:(ApxMarkdownMark *)b end:(NSUInteger *)end {
  NSUInteger n = s.length;
  if (i + 1 < n && [s characterAtIndex:i + 1] == '(') {
    __block NSUInteger j = i + 2;
    void (^skip)(void) = ^{ while (j < n && space([s characterAtIndex:j])) j++; };
    skip();
    BOOL bracketed = j < n && [s characterAtIndex:j] == '<';
    if (bracketed) j++;
    NSUInteger to = j, toEnd, title = 0, titleEnd = 0;  // read only once it is known to be a link
    BOOL good = YES;  // what cannot be in an address or a title ends the search, so that "[a](" many times is not many searches to the end
    for (int depth = 0; j < n; j++) {
      unichar c = [s characterAtIndex:j];
      if (bracketed ? c == '>' : space(c)) break;
      if (bracketed && (c == '<' || c == '\n')) { good = NO; break; }
      if (c == '\\' && j + 1 < n && punctuation([s characterAtIndex:j + 1])) j++;
      else if (!bracketed && c == '(' && ++depth > MaxDepth) { good = NO; break; }
      else if (!bracketed && c == ')' && depth-- == 0) break;
    }
    toEnd = MIN(j, n);
    if (bracketed) j++;
    skip();
    unichar open = j < n ? [s characterAtIndex:j] : 0, close = open == '(' ? ')' : open == '"' || open == '\'' ? open : 0;
    if (good && close) {
      for (title = ++j; j < n && [s characterAtIndex:j] != close; j++) {
        if (open == '(' && [s characterAtIndex:j] == '(') { good = NO; break; }
        if ([s characterAtIndex:j] == '\\' && j + 1 < n) j++;
      }
      titleEnd = MIN(j, n);
      j++;
      skip();
    }
    if (good && j < n && [s characterAtIndex:j] == ')') {
      *end = j + 1;
      NSString *address = unescaped(s, to, toEnd, YES);
      return title ? @[address, unescaped(s, title, titleEnd, NO)] : @[address];
    }
  }
  if (!_definitions.count) return nil;
  NSUInteger from = b->_start + (b->_image ? 2 : 1);
  NSRange name = NSMakeRange(from, i - from);
  *end = i + 1;
  if (i + 1 < n && [s characterAtIndex:i + 1] == '[') {
    NSRange close = [s rangeOfString:@"]" options:0 range:NSMakeRange(i + 2, MIN(n - i - 2, MaxLabel + 1u))];
    if (close.length) {
      if (close.location > i + 2) name = NSMakeRange(i + 2, close.location - i - 2);
      *end = close.location + 1;
    }
  }
  if (name.length > MaxLabel) return nil;
  for (NSUInteger k = name.location; k < NSMaxRange(name); k++) {
    if ([s characterAtIndex:k] == '\\') k++;
    else if ([s characterAtIndex:k] == '[') return nil;  // no label has one
  }
  return _definitions[label([s substringWithRange:name])];
}
- (NSArray<ApxMarkdownPiece *> *)inline:(NSString *)s {
  NSMutableArray<ApxMarkdownPiece *> *pieces = [NSMutableArray array];
  NSMutableArray<ApxMarkdownMark *> *marks = [NSMutableArray array], *brackets = [NSMutableArray array];
  __block NSUInteger i = 0;
  __block ApxMarkdownPiece *plain = nil;
  NSUInteger n = s.length, spent = 0;  // so many of the first brackets are around a link, and open none: there is no link within a link
  void (^literal)(NSString *, NSUInteger) = ^(NSString *t, NSUInteger size) {
    if (!plain) {
      [pieces addObject:plain = [ApxMarkdownPiece new]];
      plain->_text = [NSMutableString string];
      plain->_from = i;
    }
    [plain->_text appendString:t];
    i += size;
    plain->_to = i;
  };
  ApxMarkdownPiece *(^add)(NSString *, NSUInteger, NSInlinePresentationIntent) = ^(NSString *t, NSUInteger size, NSInlinePresentationIntent intent) {
    plain = nil;
    ApxMarkdownPiece *p = [ApxMarkdownPiece new];
    p->_text = [t mutableCopy];
    p->_intent = intent;
    p->_from = i;
    i += size;
    p->_to = i;
    p->_more = [NSMutableDictionary dictionary];
    [pieces addObject:p];
    return p;
  };
  BOOL preserving = _options.interpretedSyntax == NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace;
  while (i < n) {
    unichar c = [s characterAtIndex:i], after = i + 1 < n ? [s characterAtIndex:i + 1] : 0;
    if (c == '\\') {
      if (after == '\n') add(@"\n", 2, NSInlinePresentationIntentLineBreak);
      else if (punctuation(after)) literal([NSString stringWithFormat:@"%C", after], 2);
      else literal(@"\\", 1);
    } else if (c == '`') {
      NSUInteger ticks = run(s, i), j = i + ticks;
      while (j < n && !([s characterAtIndex:j] == '`' && run(s, j) == ticks)) j += [s characterAtIndex:j] == '`' ? run(s, j) : 1;
      if (j >= n) { literal([s substringWithRange:NSMakeRange(i, ticks)], ticks); continue; }
      NSString *code = [[s substringWithRange:NSMakeRange(i + ticks, j - i - ticks)] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
      if (code.length > 1 && [code hasPrefix:@" "] && [code hasSuffix:@" "] && !blank(code)) code = [code substringWithRange:NSMakeRange(1, code.length - 2)];
      add(code, j + ticks - i, NSInlinePresentationIntentCode);
    } else if (c == '*' || c == '_' || c == '~') {
      NSUInteger size = run(s, i);
      unichar b = i ? [s characterAtIndex:i - 1] : ' ', a = i + size < n ? [s characterAtIndex:i + size] : ' ';
      BOOL left = !space(a) && (!symbol(a) || space(b) || symbol(b)), right = !space(b) && (!symbol(b) || space(a) || symbol(a));
      NSString *t = [s substringWithRange:NSMakeRange(i, size)];
      if (c == '~' && size > 2) { literal(t, size); continue; }
      add(t, size, 0);
      ApxMarkdownMark *m = [ApxMarkdownMark new];
      m->_piece = pieces.count - 1;
      m->_mark = c;
      m->_count = m->_original = size;
      m->_opens = left && (c != '_' || !right || symbol(b));
      m->_closes = right && (c != '_' || !left || symbol(a));
      [marks addObject:m];
    } else if (c == '[' || (c == '!' && after == '[')) {
      ApxMarkdownMark *b = [ApxMarkdownMark new];
      b->_start = i;
      b->_image = c == '!';
      b->_marks = marks.count;
      add(c == '!' ? @"![" : @"[", c == '!' ? 2 : 1, 0);
      b->_piece = pieces.count - 1;
      [brackets addObject:b];
    } else if (c == ']') {
      ApxMarkdownMark *b = brackets.lastObject;
      if (b) [brackets removeLastObject];
      NSUInteger end = 0;
      BOOL opens = b && (b->_image || brackets.count >= spent);
      spent = MIN(spent, brackets.count);
      NSArray<NSString *> *to = opens ? [self targetIn:s at:i from:b end:&end] : nil;
      if (!to) { literal(@"]", 1); continue; }
      plain = nil;
      emphasise(pieces, marks, b->_marks);
      [pieces[b->_piece]->_text setString:@""];
      NSURL *url = [NSURL URLWithString:to[0] relativeToURL:_base];
      if (b->_image) {
        NSMutableString *text = [NSMutableString string];
        for (NSUInteger p = b->_piece; p < pieces.count; p++) [text appendString:pieces[p]->_text];
        [pieces removeObjectsInRange:NSMakeRange(b->_piece, pieces.count - b->_piece)];
        ApxMarkdownPiece *p = add(text.length ? text : @"\uFFFC", 0, 0);
        p->_from = b->_start;
        p->_to = end;
        p->_more[NSImageURLAttributeName] = url;
        if (to.count > 1) p->_more[NSAlternateDescriptionAttributeName] = to[1];
        plain = nil;
      } else {
        for (NSUInteger p = b->_piece; p < pieces.count; p++) {
          if (!pieces[p]->_more) pieces[p]->_more = [NSMutableDictionary dictionary];
          pieces[p]->_more[@"NSLink"] = url;
        }
        spent = brackets.count;
      }
      i = end;
    } else if (c == '<') {
      NSString *rest = [s substringWithRange:NSMakeRange(i, MIN(n - i, 4096u))];
      NSTextCheckingResult *link = match(@"^<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>]*|[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+)>", rest);
      NSTextCheckingResult *tag = link ? nil : match(@"^<(?:/?[A-Za-z][A-Za-z0-9-]*(?:\\s+[A-Za-z_:][\\w.:-]*(?:\\s*=\\s*(?:[^\\s\"'=<>`]+|'[^']*'|\"[^\"]*\"))?)*\\s*/?|!--[\\s\\S]*?--|\\?[\\s\\S]*?\\?|![A-Z][^>]*)>", rest);
      if (link) {
        NSString *t = part(link, 1, rest);
        add(t, link.range.length, 0)->_more[@"NSLink"] = [NSURL URLWithString:[t containsString:@":"] ? t : [@"mailto:" stringByAppendingString:t]];
      } else if (tag) add([rest substringWithRange:tag.range], tag.range.length, NSInlinePresentationIntentInlineHTML);
      else literal(@"<", 1);
    } else if (c == '&') {
      static NSDictionary *names;
      static dispatch_once_t once;
      dispatch_once(&once, ^{
        names = @{@"amp" : @"&", @"lt" : @"<", @"gt" : @">", @"quot" : @"\"", @"apos" : @"'", @"nbsp" : @"\u00A0", @"copy" : @"\u00A9", @"reg" : @"\u00AE",
                  @"trade" : @"\u2122", @"hellip" : @"\u2026", @"mdash" : @"\u2014", @"ndash" : @"\u2013", @"lsquo" : @"\u2018", @"rsquo" : @"\u2019",
                  @"ldquo" : @"\u201C", @"rdquo" : @"\u201D", @"bull" : @"\u2022", @"middot" : @"\u00B7", @"deg" : @"\u00B0", @"euro" : @"\u20AC"};
      });
      NSString *rest = [s substringWithRange:NSMakeRange(i, MIN(n - i, 34u))];
      NSTextCheckingResult *m = match(@"^&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|([A-Za-z][A-Za-z0-9]*));", rest);
      NSString *decimal = m ? part(m, 1, rest) : nil, *hex = m ? part(m, 2, rest) : nil, *name = m ? part(m, 3, rest) : nil, *text = name ? names[name] : nil;
      if (decimal || hex) {
        unsigned long code = strtoul((decimal ?: hex).UTF8String, NULL, decimal ? 10 : 16);
        if (!code || code > 0x10FFFF || (code & 0x1FF800) == 0xD800) code = 0xFFFD;
        APXBuf b = {0};
        APXBufChar(&b, (uint32_t)code);
        text = APXBufString(&b);
      }
      literal(text ?: @"&", text ? m.range.length : 1);
    } else if (c == '\n' && !preserving) {
      NSUInteger spaces = 0, size = 1;
      NSMutableString *last = pieces.lastObject && !pieces.lastObject->_intent ? pieces.lastObject->_text : nil;
      while ([last hasSuffix:@" "]) [last deleteCharactersInRange:NSMakeRange(last.length - 1, 1)], spaces++;
      while (i + size < n && space([s characterAtIndex:i + size])) size++;
      if (i + size == n && _options.interpretedSyntax == NSAttributedStringMarkdownInterpretedSyntaxFull) i += size;
      else if (spaces >= 2) add(@"\n", size, NSInlinePresentationIntentLineBreak);
      else add(@" ", size, NSInlinePresentationIntentSoftBreak);
    } else {
      unichar b = i ? [s characterAtIndex:i - 1] : ' ';
      NSTextCheckingResult *m = nil;
      NSString *rest = nil;
      if ((c == 'h' || c == 'w') && (space(b) || b == '*' || b == '_' || b == '~' || b == '(')) {
        rest = [s substringWithRange:NSMakeRange(i, MIN(n - i, 4096u))];
        m = match(@"^(?:https?://|www\\.)[^\\s<]*\\.[^\\s<]*", rest);
      }
      NSString *address = m ? [rest substringWithRange:m.range] : nil;
      while (address.length) {
        unichar e = [address characterAtIndex:address.length - 1];
        BOOL open = [address componentsSeparatedByString:@"("].count >= [address componentsSeparatedByString:@")"].count;
        if (!strchr("?!.,:*_~'\";)", e < 128 ? e : 'a') || (e == ')' && open)) break;
        address = [address substringToIndex:address.length - 1];
      }
      if (address.length > 8) add(address, address.length, 0)->_more[@"NSLink"] = [NSURL URLWithString:c == 'w' ? [@"http://" stringByAppendingString:address] : address];
      else {  // up to the next character that means something
        NSUInteger size = 1;
        while (i + size < n && !strchr("\\`*_~[!]<&\nhw", [s characterAtIndex:i + size] < 128 ? [s characterAtIndex:i + size] : 'a')) size++;
        literal([s substringWithRange:NSMakeRange(i, size)], size);
      }
    }
  }
  emphasise(pieces, marks, 0);
  return pieces;
}

// ---- Paragraphs and what holds them ----
- (void)emit:(NSArray<ApxMarkdownPiece *> *)pieces in:(NSPresentationIntent *)block place:(NSString *)source {
  typedef struct { uint32_t line, column; } Place;
  NSMutableData *all = source ? [NSMutableData dataWithLength:(source.length + 1) * sizeof(Place)] : nil;
  Place *places = all.mutableBytes, at = {1, 1};  // of each character; columns count the bytes of UTF-8
  for (NSUInteger i = 0; i < source.length; i++) {
    unichar c = [source characterAtIndex:i];
    places[i] = at;
    if (c == '\n') at.line++, at.column = 1;
    else if ((c & 0xFC00) != 0xD800) at.column += c < 0x80 ? 1 : c < 0x800 ? 2 : (c & 0xFC00) == 0xDC00 ? 4 : 3;  // the second half counts for both
  }
  if (source) places[source.length] = at;
  for (ApxMarkdownPiece *p in pieces) {
    if (!p->_text.length) continue;
    NSMutableDictionary *a = [p->_more mutableCopy] ?: [NSMutableDictionary dictionary];
    if (p->_intent) a[NSInlinePresentationIntentAttributeName] = @(p->_intent);
    a[NSPresentationIntentAttributeName] = block;
    a[NSLanguageIdentifierAttributeName] = _options.languageCode;
    if (source) {
      Place from = places[MIN(p->_from, source.length)], to = places[MIN(MAX(p->_from, p->_to ? p->_to - 1 : 0), source.length)];
      a[NSMarkdownSourcePositionAttributeName] = [[NSAttributedStringMarkdownSourcePosition alloc] initWithStartLine:from.line startColumn:from.column endLine:to.line endColumn:to.column];
    }
    [_out appendAttributedString:[[NSAttributedString alloc] initWithString:p->_text attributes:a]];
  }
}
- (void)code:(NSString *)text language:(NSString *)hint in:(NSPresentationIntent *)parent {
  ApxMarkdownPiece *p = [ApxMarkdownPiece new];
  p->_text = [text mutableCopy];
  [self emit:@[p] in:[NSPresentationIntent codeBlockIntentWithIdentity:++_identity languageHint:hint nestedInsideIntent:parent] place:nil];
}
- (void)cells:(NSArray<NSString *> *)texts count:(NSUInteger)count in:(NSPresentationIntent *)line {
  for (NSUInteger c = 0; c < MIN(count, texts.count); c++)
    [self emit:[self inline:texts[c]] in:[NSPresentationIntent tableCellIntentWithIdentity:++_identity column:(NSInteger)c nestedInsideIntent:line] place:nil];
}
- (void)blocks:(NSArray<NSString *> *)lines in:(NSPresentationIntent *)parent depth:(int)depth {
  NSUInteger i = 0, n = lines.count;
  while (i < n) @autoreleasepool {
    NSString *line = lines[i];
    if (blank(line)) { i++; continue; }
    NSTextCheckingResult *m;
    if (indent(line) >= 4) {
      NSMutableArray<NSString *> *code = [NSMutableArray array];
      for (; i < n && (blank(lines[i]) || indent(lines[i]) >= 4); i++) [code addObject:without(lines[i], 4)];
      while (blank(code.lastObject)) [code removeLastObject];
      [self code:[[code componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] language:nil in:parent];
    } else if ((m = fence(line))) {
      NSString *marks = part(m, 2, line), *info = part(m, 3, line);
      NSUInteger margin = [m rangeAtIndex:1].length;
      NSMutableString *code = [NSMutableString string];
      for (i++; i < n; i++) {
        NSTextCheckingResult *end = fence(lines[i]);
        if (end && ![end rangeAtIndex:3].length && [part(end, 2, lines[i]) hasPrefix:marks]) break;
        [code appendFormat:@"%@\n", without(lines[i], MIN(margin, indent(lines[i])))];
      }
      i++;
      [self code:code language:info.length ? [info componentsSeparatedByString:@" "][0] : nil in:parent];
    } else if ((m = heading(line))) {
      NSString *text = part(m, 2, line) ?: @"";
      if (![text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"#"]].length) text = @"";
      [self emit:[self inline:text] in:[NSPresentationIntent headerIntentWithIdentity:++_identity level:(NSInteger)[m rangeAtIndex:1].length nestedInsideIntent:parent] place:nil];
      i++;
    } else if (thematic(line)) {
      ApxMarkdownPiece *p = [ApxMarkdownPiece new];
      p->_text = [@"\u2E3B" mutableCopy];
      [self emit:@[p] in:[NSPresentationIntent thematicBreakIntentWithIdentity:++_identity nestedInsideIntent:parent] place:nil];
      i++;
    } else if (depth < MaxDepth && quote(line)) {
      NSMutableArray<NSString *> *inner = [NSMutableArray array];
      BOOL open = NO;
      for (; i < n; i++) {
        if ((m = match(@"^ {0,3}> ?", lines[i]))) [inner addObject:[lines[i] substringFromIndex:m.range.length]];
        else if (open && !blank(lines[i]) && !interrupts(lines[i])) [inner addObject:lines[i]];
        else break;
        open = !blank(inner.lastObject) && !fence(inner.lastObject);
      }
      [self blocks:inner in:[NSPresentationIntent blockQuoteIntentWithIdentity:++_identity nestedInsideIntent:parent] depth:depth + 1];
    } else if (depth < MaxDepth && item(line).mark) {
      Item first = item(line), it;
      NSPresentationIntent *list = first.ordinal < 0 ? [NSPresentationIntent unorderedListIntentWithIdentity:++_identity nestedInsideIntent:parent]
                                                     : [NSPresentationIntent orderedListIntentWithIdentity:++_identity nestedInsideIntent:parent];
      NSInteger ordinal = MAX(first.ordinal, first.ordinal < 0 ? 1 : 0);
      while (i < n && (it = item(lines[i])).mark == first.mark) {
        NSMutableArray<NSString *> *inner = [NSMutableArray arrayWithObject:without(lines[i], it.content)];
        BOOL gap = NO;
        for (i++; i < n; i++) {
          if (blank(lines[i])) {
            if (it.empty && inner.count == 1) break;
            [inner addObject:@""];
            gap = YES;
          } else if (indent(lines[i]) >= it.content) [inner addObject:without(lines[i], it.content)], gap = NO;
          else if (!gap && !interrupts(lines[i]) && !item(lines[i]).mark) [inner addObject:lines[i]];
          else break;
        }
        [self blocks:inner in:[NSPresentationIntent listItemIntentWithIdentity:++_identity ordinal:ordinal++ nestedInsideIntent:list] depth:depth + 1];
        while (i < n && blank(lines[i])) i++;
      }
    } else if (match(@"^ {0,3}<(?:/?[A-Za-z][A-Za-z0-9-]*(?:[\\s/>]|$)|!--|\\?|![A-Z])", line)) {
      NSUInteger from = i;
      while (i < n && !blank(lines[i])) i++;
      ApxMarkdownPiece *p = [ApxMarkdownPiece new];
      p->_text = [[[lines subarrayWithRange:NSMakeRange(from, i - from)] componentsJoinedByString:@"\n"] mutableCopy];
      [p->_text appendString:@"\n"];
      p->_intent = NSInlinePresentationIntentBlockHTML;
      [self emit:@[p] in:parent place:nil];
    } else {
      NSArray<NSString *> *head = i + 1 < n && [line containsString:@"|"] && [lines[i + 1] containsString:@"-"] ? row(line) : nil, *marks = head ? row(lines[i + 1]) : nil;
      NSMutableArray *alignments = [NSMutableArray array];
      for (NSString *k in marks) {
        if (!match(@"^:?-+:?$", k)) break;
        [alignments addObject:@([k hasSuffix:@":"] ? [k hasPrefix:@":"] ? NSPresentationIntentTableColumnAlignmentCenter : NSPresentationIntentTableColumnAlignmentRight
                                                   : NSPresentationIntentTableColumnAlignmentLeft)];
      }
      if (head.count && head.count == alignments.count && marks.count == head.count) {
        NSPresentationIntent *table = [NSPresentationIntent tableIntentWithIdentity:++_identity columnCount:(NSInteger)head.count alignments:alignments nestedInsideIntent:parent];
        [self cells:head count:head.count in:[NSPresentationIntent tableHeaderRowIntentWithIdentity:++_identity nestedInsideIntent:table]];
        NSInteger number = 1;
        for (i += 2; i < n && !blank(lines[i]) && !interrupts(lines[i]); i++)
          [self cells:row(lines[i]) count:head.count in:[NSPresentationIntent tableRowIntentWithIdentity:++_identity row:number++ nestedInsideIntent:table]];
        continue;
      }
      NSMutableArray<NSString *> *text = [NSMutableArray arrayWithObject:without(line, indent(line))];
      NSInteger level = 0;
      for (i++; i < n && !blank(lines[i]); i++) {
        if ((m = match(@"^ {0,3}(=+|-+) *$", lines[i]))) {
          level = [part(m, 1, lines[i]) hasPrefix:@"="] ? 1 : 2;
          i++;
          break;
        }
        if (interrupts(lines[i])) break;
        [text addObject:without(lines[i], indent(lines[i]))];
      }
      NSPresentationIntent *block = level ? [NSPresentationIntent headerIntentWithIdentity:++_identity level:level nestedInsideIntent:parent]
                                          : [NSPresentationIntent paragraphIntentWithIdentity:++_identity nestedInsideIntent:parent];
      [self emit:[self inline:[text componentsJoinedByString:@"\n"]] in:block place:nil];
    }
  }
}
- (void)read:(NSString *)text {
  text = [[text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
  if (_options.allowsExtendedAttributes && [text containsString:@"^["]) APXGap(self, _cmd, "^[text](attribute: value) in Markdown");
  if (_options.interpretedSyntax != NSAttributedStringMarkdownInterpretedSyntaxFull)
    return [self emit:[self inline:text] in:nil place:_options.appliesSourcePositionAttributes ? text : nil];
  if (_options.appliesSourcePositionAttributes) APXGap(self, _cmd, "source positions of Markdown's blocks");
  NSMutableArray<NSString *> *lines = [NSMutableArray array];
  BOOL fenced = NO;
  for (__strong NSString *line in [text componentsSeparatedByString:@"\n"]) {  // definitions may stand after their use
    while ([match(@"^[ >*+-]*\t", line) range].length) {
      NSUInteger at = [line rangeOfString:@"\t"].location;
      line = [line stringByReplacingCharactersInRange:NSMakeRange(at, 1) withString:[@"    " substringFromIndex:at % 4]];
    }
    if (fence(line)) fenced = !fenced;
    NSTextCheckingResult *m = fenced ? nil : match(@"^ {0,3}\\[([^\\]^][^\\]]*)\\]: *(<[^>]*>|[^<\\s]\\S*)(?: +(?:\"(.*)\"|'(.*)'|\\((.*)\\)))? *$", line);
    if (!m) { [lines addObject:line]; continue; }
    NSString *key = label(part(m, 1, line)), *url = part(m, 2, line), *title = part(m, 3, line) ?: part(m, 4, line) ?: part(m, 5, line);
    if (url.length >= 2 && [url hasPrefix:@"<"] && [url hasSuffix:@">"]) url = [url substringWithRange:NSMakeRange(1, url.length - 2)];
    if (!_definitions[key]) _definitions[key] = title ? @[url, title] : @[url];
  }
  [self blocks:lines in:nil depth:0];
}
@end

@implementation NSAttributedString (NSAttributedStringCreateFromMarkdown)
- (instancetype)initWithMarkdownString:(NSString *)text options:(NSAttributedStringMarkdownParsingOptions *)options baseURL:(NSURL *)base error:(NSError **)error {
  ApxMarkdown *m = [ApxMarkdown new];
  m->_options = [options copy] ?: [NSAttributedStringMarkdownParsingOptions new];
  m->_base = base;
  m->_definitions = [NSMutableDictionary dictionary];
  m->_out = [[NSMutableAttributedString alloc] init];
  [m read:text ?: @""];
  return [self initWithAttributedString:m->_out];
}
- (instancetype)initWithMarkdown:(NSData *)data options:(NSAttributedStringMarkdownParsingOptions *)options baseURL:(NSURL *)base error:(NSError **)error {
  NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  if (text) return [self initWithMarkdownString:text options:options baseURL:base error:error];
  if (error) *error = APXCocoaError(NSFileReadInapplicableStringEncodingError, @"the Markdown is not UTF-8");
  return nil;
}
- (instancetype)initWithContentsOfMarkdownFileAtURL:(NSURL *)file options:(NSAttributedStringMarkdownParsingOptions *)options baseURL:(NSURL *)base error:(NSError **)error {
  NSData *data = [NSData dataWithContentsOfURL:file options:0 error:error];
  return data ? [self initWithMarkdown:data options:options baseURL:base error:error] : nil;
}
@end
