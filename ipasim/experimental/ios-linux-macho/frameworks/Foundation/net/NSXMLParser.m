// An XML 1.0 parser that reports as NSXMLParser does and numbers its errors as libxml2, which Apple's is built on. Not validating:
// a DTD is read for its internal entities only, and nothing external is ever fetched (a delegate may answer for an entity).
#import "Net_Private.h"

NSErrorDomain const NSXMLParserErrorDomain = @"NSXMLParserErrorDomain";
enum { MaxEntityDepth = 40, MaxExpansion = 10000000 };

@interface __APXXMLElement : NSObject {
 @public
  NSString *_qualified, *_local, *_uri;
  NSArray<NSString *> *_prefixes;        // those it maps
  NSDictionary *_outer;                  // the mappings outside of it
}
@end
@implementation __APXXMLElement
@end

@implementation NSXMLParser {
  __unsafe_unretained id<NSXMLParserDelegate> _delegate;
  NSData *_data;
  NSInputStream *_stream;
  NSError *_error;
  BOOL _namespaces, _prefixes, _external, _parsing, _aborted, _hasDTD, _sawExternalDTD;
  NSXMLParserExternalEntityResolvingPolicy _policy;
  NSSet *_allowed;
  NSString *_publicID, *_systemID;

  const unichar *_s;  // the text that is read: the document, or an entity's inside of it
  NSUInteger _n, _i;
  const unichar *_document;
  NSUInteger _outerAt, _expanded;
  int _depth, _code;        // _code: what is wrong
  BOOL _badBytes;           // the document ends where bytes are not in its encoding
  NSInteger _line, _column; // where the last parse ended
  NSUInteger _counted, _lineStart;  // how far _lines was counted, and where the line begins that this is in
  NSInteger _lines;
  NSMutableDictionary *_entities;
  NSMutableArray<__APXXMLElement *> *_open;
  NSDictionary *_mapping;   // prefix to URI, "" for the default
  NSError *_later;          // a namespace mistake, which does not stop the parser
  struct { BOOL start, end, characters, comment, cdata, pi, map, unmap, entity, declaration; } _has;
}
- (instancetype)initWithData:(NSData *)data {
  if ((self = [super init])) _data = [data copy];
  return self;
}
- (instancetype)init { return [self initWithData:(id _Nonnull)nil]; }
- (instancetype)initWithStream:(NSInputStream *)stream {
  if ((self = [super init])) _stream = stream;
  return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
  if (!url) return nil;
  return [self initWithData:(id _Nonnull)[NSData dataWithContentsOfURL:url]];
}
- (id<NSXMLParserDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSXMLParserDelegate>)d { _delegate = d; }
- (BOOL)shouldProcessNamespaces { return _namespaces; }
- (void)setShouldProcessNamespaces:(BOOL)v { _namespaces = v; }
- (BOOL)shouldReportNamespacePrefixes { return _prefixes; }
- (void)setShouldReportNamespacePrefixes:(BOOL)v { _prefixes = v; }
- (BOOL)shouldResolveExternalEntities { return _external; }
- (void)setShouldResolveExternalEntities:(BOOL)v {
  if (v && !_external) APXGap(self, _cmd, "loading external entities: they are never read");
  _external = v;
}
- (NSXMLParserExternalEntityResolvingPolicy)externalEntityResolvingPolicy { return _policy; }
- (void)setExternalEntityResolvingPolicy:(NSXMLParserExternalEntityResolvingPolicy)p { _policy = p; }
- (NSSet *)allowedExternalEntityURLs { return _allowed; }
- (void)setAllowedExternalEntityURLs:(NSSet *)s { _allowed = [s copy]; }
- (NSError *)parserError { return _error; }
- (NSString *)publicID { return _publicID; }
- (NSString *)systemID { return _systemID; }
- (void)abortParsing { _aborted = YES; }

// Counts on from the last answer: a delegate may ask in every element.
- (void)_apxLine:(NSInteger *)line column:(NSInteger *)column {
  *line = _line;
  *column = _column;
  if (!_document) return;
  NSUInteger at = _depth ? _outerAt : _i;
  if (at < _counted) _counted = _lineStart = _lines = 0;
  for (; _counted < at; _counted++) if (_document[_counted] == '\n') _lines++, _lineStart = _counted + 1;
  *line = _lines + 1;
  *column = at - _lineStart + 1;
}
- (NSInteger)lineNumber { NSInteger l, c; [self _apxLine:&l column:&c]; return l; }
- (NSInteger)columnNumber { NSInteger l, c; [self _apxLine:&l column:&c]; return c; }

// ---- Reading ----
#define FAIL(n) return [self _apxFail:n]
- (BOOL)_apxFail:(int)code {
  if (!_code) _code = code;
  return NO;
}
static BOOL space(unichar c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }
static BOOL nameStart(unichar c) { return c < 128 ? isalpha(c) || c == '_' || c == ':' : c >= 0xc0 && c != 0xd7 && c != 0xf7 && c < 0xfffe; }
static BOOL nameRest(unichar c) { return nameStart(c) || (c < 128 ? isdigit(c) || c == '-' || c == '.' : c == 0xb7); }
- (BOOL)_apxAt:(const char *)text {
  size_t k = 0;
  for (; text[k]; k++) if (_i + k >= _n || _s[_i + k] != text[k]) return NO;
  return YES;
}
- (BOOL)_apxTake:(const char *)text {
  if (![self _apxAt:text]) return NO;
  _i += strlen(text);
  return YES;
}
- (BOOL)_apxSpaces {
  NSUInteger from = _i;
  while (_i < _n && space(_s[_i])) _i++;
  return _i > from;
}
- (NSString *)_apxFrom:(NSUInteger)from to:(NSUInteger)to { return [NSString stringWithCharacters:_s + from length:to - from]; }
- (NSString *)name {
  NSUInteger from = _i;
  if (_i >= _n || !nameStart(_s[_i])) return nil;
  while (_i < _n && nameRest(_s[_i])) _i++;
  return [self _apxFrom:from to:_i];
}
// The end of what `end` closes, with _i after it; NSNotFound
- (NSUInteger)find:(const char *)end {
  for (; _i < _n; _i++) {
    if (_s[_i] != end[0] || ![self _apxAt:end]) continue;
    NSUInteger at = _i;
    _i += strlen(end);
    return at;
  }
  return NSNotFound;
}
static BOOL valid(uint32_t c) { return c >= 0x20 ? !(c >= 0xd800 && c < 0xe000) && c != 0xfffe && c != 0xffff && c < 0x110000 : c == 9 || c == 10 || c == 13; }
static BOOL validText(const unichar *s, NSUInteger n) {
  for (NSUInteger i = 0; i < n; i++) if ((s[i] < 0x20 && s[i] != 9 && s[i] != 10 && s[i] != 13) || s[i] >= 0xfffe) return NO;
  return YES;
}
// After "&#"
- (NSString *)_apxCharacterReference {
  BOOL hex = [self _apxTake:"x"];
  uint32_t c = 0;
  NSUInteger from = _i;
  for (; _i < _n && _s[_i] < 128 && (hex ? isxdigit(_s[_i]) : isdigit(_s[_i])); _i++) {
    c = c * (hex ? 16 : 10) + (isdigit(_s[_i]) ? _s[_i] - '0' : (_s[_i] | 32) - 'a' + 10);
    if (c > 0x110000) c = 0x110000;
  }
  if (_i == from || ![self _apxTake:";"]) return [self _apxFail:hex ? 6 : 7], nil;
  if (!valid(c)) return [self _apxFail:9], nil;
  unichar u[2] = {c, 0};
  if (c >= 0x10000) {
    u[0] = 0xd7c0 + (c >> 10);
    u[1] = 0xdc00 + (c & 0x3ff);
  }
  return [NSString stringWithCharacters:u length:c >= 0x10000 ? 2 : 1];
}
static NSString *predefined(NSString *name) {
  return [name isEqualToString:@"amp"] ? @"&" : [name isEqualToString:@"lt"] ? @"<" : [name isEqualToString:@"gt"] ? @">"
       : [name isEqualToString:@"quot"] ? @"\"" : [name isEqualToString:@"apos"] ? @"'" : nil;
}
// After "&"; nil after a mistake
- (NSString *)_apxEntityName {
  NSString *name = [self name];
  if (!name) return [self _apxFail:68], nil;
  if (![self _apxTake:";"]) return [self _apxFail:23], nil;
  return name;
}
// A delegate's answer for an entity that the document does not declare; nil with _code set when it is a mistake
- (NSString *)_apxUnknownEntity:(NSString *)name {
  if (_has.entity) {
    NSData *d = [_delegate parser:self resolveExternalEntityName:name systemID:nil];
    if (d) return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
  }
  if (_sawExternalDTD) return @"";  // it may be declared there
  [self _apxFail:26];
  return nil;
}
// Reads an entity's text in place of the document's for the time of the block
- (BOOL)_apxInside:(NSString *)text read:(BOOL (^)(void))block {
  if (_depth >= MaxEntityDepth || (_expanded += text.length + 20) > MaxExpansion) FAIL(89);
  const unichar *s = _s;
  NSUInteger n = _n, i = _i, length;
  if (!_depth) _outerAt = _i;
  unichar *chars = APXCopyChars(text, &length);
  NSData *keep = [NSData dataWithBytesNoCopy:chars length:length * 2 freeWhenDone:YES];
  _depth++;
  _s = keep.bytes;
  _n = length;
  _i = 0;
  BOOL ok = block();
  _depth--;
  _s = s;
  _n = n;
  _i = i;
  return ok;
}
- (BOOL)_apxAttributeText:(NSMutableString *)out until:(unichar)quote {  // quote 0: to the end
  NSUInteger from = _i;
  for (;; _i++) {
    BOOL end = _i >= _n;
    unichar c = end ? 0 : _s[_i];
    if (!end && c >= 0x20 && c != quote && c != '<' && c != '&' && c < 0xfffe) continue;
    if (_i > from) [out appendString:[self _apxFrom:from to:_i]];
    if (end) return quote ? [self _apxFail:40] : YES;
    if (quote && c == quote) { _i++; return YES; }
    if (c == '<') FAIL(38);
    if (c == '&') {
      _i++;
      NSString *text;
      if ([self _apxTake:"#"]) {
        if (!(text = [self _apxCharacterReference])) return NO;
      } else {
        NSString *name = [self _apxEntityName];
        if (!name) return NO;
        NSString *value = _entities[name];
        if (!(text = predefined(name)) && value) {
          if (![self _apxInside:value read:^{ return [self _apxAttributeText:out until:0]; }]) return NO;
          text = @"";
        }
        if (!text && !(text = [self _apxUnknownEntity:name])) return NO;
      }
      [out appendString:text];
      from = _i--;
    } else if (space(c)) {
      [out appendString:@" "];
      from = _i + 1;
    } else FAIL(9);
  }
}

// ---- The DTD ----
- (NSString *)_apxQuotedLiteral {
  if (_i >= _n || (_s[_i] != '"' && _s[_i] != '\'')) return nil;
  char end[2] = {(char)_s[_i++], 0};
  NSUInteger from = _i, to = [self find:end];
  return to == NSNotFound ? nil : [self _apxFrom:from to:to];
}
- (BOOL)_apxExternalID:(NSString **)publicID system:(NSString **)systemID {
  BOOL public = [self _apxTake:"PUBLIC"];
  if (!public && ![self _apxTake:"SYSTEM"]) return NO;
  [self _apxSpaces];
  if (public) *publicID = [self _apxQuotedLiteral];
  [self _apxSpaces];
  *systemID = [self _apxQuotedLiteral];
  return YES;
}
- (NSString *)_apxEntityValue:(NSString *)raw {  // character references are replaced where an entity is declared
  if (![raw containsString:@"&#"]) return raw;
  NSMutableString *out = [NSMutableString string];
  BOOL ok = [self _apxInside:raw read:^{
    NSUInteger from = 0;
    while (self->_i < self->_n) {
      if (![self _apxAt:"&#"]) { self->_i++; continue; }
      [out appendString:[self _apxFrom:from to:self->_i]];
      self->_i += 2;
      NSString *c = [self _apxCharacterReference];
      if (!c) return NO;
      [out appendString:c];
      from = self->_i;
    }
    [out appendString:[self _apxFrom:from to:self->_n]];
    return YES;
  }];
  return ok ? out : nil;
}
- (BOOL)_apxDoctype {  // after "<!DOCTYPE"
  if (![self _apxSpaces]) FAIL(65);
  if (![self name]) FAIL(68);
  [self _apxSpaces];
  NSString *p = nil, *s = nil;
  if ([self _apxExternalID:&p system:&s]) {
    _publicID = p;
    _systemID = s;
    _sawExternalDTD = YES;
  }
  [self _apxSpaces];
  if ([self _apxTake:"["]) {
    for (;;) {
      [self _apxSpaces];
      if (_i >= _n) FAIL(61);
      if ([self _apxTake:"]"]) break;
      if ([self _apxTake:"<!--"]) {
        if ([self find:"-->"] == NSNotFound) FAIL(45);
      } else if ([self _apxTake:"<?"]) {
        if ([self find:"?>"] == NSNotFound) FAIL(47);
      } else if ([self _apxTake:"%"]) {
        if (![self name] || ![self _apxTake:";"]) FAIL(68);
        _sawExternalDTD = YES;
      } else if ([self _apxTake:"<!ENTITY"]) {
        [self _apxSpaces];
        BOOL parameter = [self _apxTake:"%"];
        [self _apxSpaces];
        NSString *name = [self name], *value, *a = nil, *b = nil;
        if (!name) FAIL(68);
        if (![self _apxSpaces]) FAIL(65);
        if ([self _apxExternalID:&a system:&b]) {
          if ([self find:">"] == NSNotFound) FAIL(73);
          if (!parameter && !_entities[name]) {  // whoever refers to it asks the delegate
            NSData *d = _has.entity ? [_delegate parser:self resolveExternalEntityName:name systemID:b] : nil;
            _entities[name] = (d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil) ?: @"";
          }
          continue;
        }
        if (!(value = [self _apxQuotedLiteral])) FAIL(36);
        if (!(value = [self _apxEntityValue:value])) return NO;
        [self _apxSpaces];
        if (![self _apxTake:">"]) FAIL(37);
        if (parameter) continue;
        if (!_entities[name]) _entities[name] = value;
        if (_has.declaration) [_delegate parser:self foundInternalEntityDeclarationWithName:name value:value];
      } else if ([self _apxTake:"<!"]) {  // ELEMENT, ATTLIST, NOTATION: over it, with the quotes in it
        unichar quote = 0;
        for (; _i < _n && (quote || _s[_i] != '>'); _i++) {
          if (quote ? _s[_i] == quote : _s[_i] == '"' || _s[_i] == '\'') quote = quote ? 0 : _s[_i];
        }
        if (_i++ >= _n) FAIL(61);
      } else FAIL(61);
    }
    [self _apxSpaces];
  }
  if (![self _apxTake:">"]) FAIL(61);
  return YES;
}

// ---- Content ----
- (BOOL)comment {  // after "<!--"
  NSUInteger from = _i, to = [self find:"--"];
  if (to == NSNotFound) FAIL(45);
  if (![self _apxTake:">"]) FAIL(80);
  if (!validText(_s + from, to - from)) FAIL(9);
  if (_has.comment) [_delegate parser:self foundComment:[self _apxFrom:from to:to]];
  return YES;
}
- (BOOL)_apxInstruction {  // after "<?"
  NSString *target = [self name];
  if (!target) FAIL(46);
  if ([target caseInsensitiveCompare:@"xml"] == NSOrderedSame) FAIL(64);  // the declaration, not at the start
  if (![self _apxSpaces] && ![self _apxAt:"?>"]) FAIL(65);
  NSUInteger from = _i, to = [self find:"?>"];
  if (to == NSNotFound) FAIL(47);
  if (_has.pi) [_delegate parser:self foundProcessingInstructionWithTarget:target data:to > from ? [self _apxFrom:from to:to] : nil];
  return YES;
}
- (NSString *)_apxUriOf:(NSString *)qualified local:(NSString **)local {
  NSRange colon = [qualified rangeOfString:@":"];
  *local = colon.length ? [qualified substringFromIndex:colon.location + 1] : qualified;
  NSString *prefix = colon.length ? [qualified substringToIndex:colon.location] : @"";
  NSString *uri = [prefix isEqualToString:@"xml"] ? @"http://www.w3.org/XML/1998/namespace" : _mapping[prefix];
  if (!uri && prefix.length) {
    if (!_later) _later = [self _apxErrorWithCode:201];
    *local = qualified;
  }
  return uri ?: @"";
}
- (BOOL)_apxElement {  // after "<"
  __APXXMLElement *e = [__APXXMLElement new];
  if (!(e->_qualified = [self name])) FAIL(68);
  NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
  NSMutableArray *mapped = nil;
  BOOL empty = NO;
  e->_outer = _mapping;
  for (;;) {
    BOOL spaced = [self _apxSpaces];
    if ([self _apxTake:">"]) break;
    if ([self _apxTake:"/>"]) { empty = YES; break; }
    if (_i >= _n) FAIL(_depth ? 73 : 5);
    if (!spaced) FAIL(attributes.count || mapped ? 65 : 73);
    NSString *name = [self name];
    if (!name) FAIL(_s[_i] == '<' || _s[_i] == '/' ? 73 : 68);
    [self _apxSpaces];
    if (![self _apxTake:"="]) FAIL(41);
    [self _apxSpaces];
    if (_i >= _n || (_s[_i] != '"' && _s[_i] != '\'')) FAIL(39);
    unichar quote = _s[_i++];
    NSMutableString *value = [NSMutableString string];
    if (![self _apxAttributeText:value until:quote]) return NO;
    BOOL xmlns = [name isEqualToString:@"xmlns"] || [name hasPrefix:@"xmlns:"];
    if (xmlns && (_namespaces || _prefixes)) {
      NSString *prefix = name.length > 6 ? [name substringFromIndex:6] : @"";
      if (!mapped) mapped = [NSMutableArray array];
      if ([mapped containsObject:prefix]) FAIL(42);
      [mapped addObject:prefix];
      NSMutableDictionary *mapping = [NSMutableDictionary dictionaryWithDictionary:_mapping ?: @{}];
      mapping[prefix] = [value copy];
      _mapping = mapping;
      if (_namespaces) continue;
    }
    if (attributes[name]) FAIL(42);
    attributes[name] = [value copy];
  }
  if (_prefixes && _has.map) for (NSString *p in mapped) [_delegate parser:self didStartMappingPrefix:p toURI:_mapping[p]];
  e->_prefixes = mapped;
  if (_namespaces) {
    NSString *local;
    e->_uri = [self _apxUriOf:e->_qualified local:&local];
    e->_local = local;
    for (NSString *name in attributes) if ([name containsString:@":"]) [self _apxUriOf:name local:&local];
  }
  if (_has.start)
    [_delegate parser:self didStartElement:_namespaces ? e->_local : e->_qualified namespaceURI:e->_uri qualifiedName:_namespaces ? e->_qualified : nil
           attributes:attributes];
  [_open addObject:e];
  if (empty) [self close];
  return YES;
}
- (void)close {
  __APXXMLElement *e = _open.lastObject;
  if (_has.end && !_aborted)
    [_delegate parser:self didEndElement:_namespaces ? e->_local : e->_qualified namespaceURI:e->_uri qualifiedName:_namespaces ? e->_qualified : nil];
  if (_prefixes && _has.unmap && !_aborted) for (NSString *p in e->_prefixes) [_delegate parser:self didEndMappingPrefix:p];
  _mapping = e->_outer;
  [_open removeLastObject];
}
- (BOOL)_apxTextUpTo:(NSUInteger)end from:(NSUInteger)from {
  if (end == from) return YES;
  NSUInteger good = from;
  while (good < end && validText(_s + good, 1)) good++;
  if (good > from && _has.characters) [_delegate parser:self foundCharacters:[self _apxFrom:from to:good]];
  if (good < end) { _i = good; FAIL(9); }
  return YES;
}
// Until the element that was open last here ends, or, with none open, until the text does.
- (BOOL)content {
  NSUInteger open = _open.count;
  BOOL entity = _depth > 0;
  while (_i < _n && (entity || _open.count >= open)) {
    if (_aborted) return NO;
    @autoreleasepool {
      if (![self _apxOne:open entity:entity]) return NO;
    }
    if (!entity && !_open.count) return YES;
  }
  if (_aborted) return NO;
  if (entity) return _open.count == open ? YES : [self _apxFail:85];
  FAIL(_badBytes ? 9 : 5);
}
- (BOOL)_apxOne:(NSUInteger)open entity:(BOOL)entity {
  if (_s[_i] == '<') {
    if ([self _apxTake:"</"]) {
      NSString *name = [self name];
      if (entity && _open.count <= open) FAIL(85);
      if (!name || ![name isEqualToString:_open.lastObject->_qualified]) FAIL(_i >= _n ? 5 : 76);
      [self _apxSpaces];
      if (![self _apxTake:">"]) FAIL(_i >= _n ? 5 : 73);
      [self close];
      return YES;
    }
    if ([self _apxTake:"<!--"]) return [self comment];
    if ([self _apxTake:"<?"]) return [self _apxInstruction];
    if ([self _apxTake:"<![CDATA["]) {
      NSUInteger from = _i, to = [self find:"]]>"];
      if (to == NSNotFound) FAIL(63);
      if (!validText(_s + from, to - from)) FAIL(9);
      if (_has.cdata) [_delegate parser:self foundCDATA:[[self _apxFrom:from to:to] dataUsingEncoding:NSUTF8StringEncoding]];
      else if (to > from && _has.characters) [_delegate parser:self foundCharacters:[self _apxFrom:from to:to]];
      return YES;
    }
    _i++;
    return [self _apxElement];
  }
  if (_s[_i] == '&') {
    _i++;
    NSString *text;
    if ([self _apxTake:"#"]) {
      if (!(text = [self _apxCharacterReference])) return NO;
    } else {
      NSString *name = [self _apxEntityName];
      if (!name) return NO;
      NSString *value = _entities[name];
      if (!(text = predefined(name)) && value) return !value.length || [self _apxInside:value read:^{ return [self content]; }];
      if (!text && !(text = [self _apxUnknownEntity:name])) return NO;
    }
    if (text.length && _has.characters) [_delegate parser:self foundCharacters:text];
    return YES;
  }
  NSUInteger from = _i;
  while (_i < _n && _s[_i] != '<' && _s[_i] != '&') {
    if (_s[_i] == ']' && [self _apxAt:"]]>"]) {
      if ([self _apxTextUpTo:_i from:from]) FAIL(62);
      return NO;
    }
    _i++;
  }
  return [self _apxTextUpTo:_i from:from];
}
- (BOOL)_apxMisc:(BOOL)dtd {  // comments, instructions and the DTD around the root element
  for (;;) {
    [self _apxSpaces];
    if (_aborted) return NO;
    if ([self _apxTake:"<!--"]) {
      if (![self comment]) return NO;
    } else if ([self _apxTake:"<?"]) {
      if (![self _apxInstruction]) return NO;
    } else if (dtd && !_hasDTD && [self _apxTake:"<!DOCTYPE"]) {
      _hasDTD = YES;
      if (![self _apxDoctype]) return NO;
    } else return YES;
  }
}

// ---- The document ----
static NSStringEncoding encodingNamed(NSString *name) {
  static const struct { const char *name; NSStringEncoding e; } all[] = {{"utf-8", NSUTF8StringEncoding}, {"utf8", NSUTF8StringEncoding},
      {"us-ascii", NSUTF8StringEncoding}, {"ascii", NSUTF8StringEncoding}, {"iso-8859-1", NSISOLatin1StringEncoding}, {"iso_8859-1", NSISOLatin1StringEncoding},
      {"latin1", NSISOLatin1StringEncoding}, {"iso-8859-2", NSISOLatin2StringEncoding}, {"windows-1250", NSWindowsCP1250StringEncoding},
      {"windows-1251", NSWindowsCP1251StringEncoding}, {"windows-1252", NSWindowsCP1252StringEncoding}, {"cp1252", NSWindowsCP1252StringEncoding},
      {"windows-1253", NSWindowsCP1253StringEncoding}, {"windows-1254", NSWindowsCP1254StringEncoding}, {"shift_jis", NSShiftJISStringEncoding},
      {"euc-jp", NSJapaneseEUCStringEncoding}, {"iso-2022-jp", NSISO2022JPStringEncoding}, {"macintosh", NSMacOSRomanStringEncoding}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) if (!strcasecmp(name.UTF8String, all[i].name)) return all[i].e;
  return 0;
}
- (NSData *)_apxDecoded:(NSData *)data {  // as UTF-16 with \n for every line end; nil with _code set
  const uint8_t *p = data.bytes;
  NSUInteger n = data.length;
  NSStringEncoding e = NSUTF8StringEncoding;
  if (n >= 3 && !memcmp(p, "\xef\xbb\xbf", 3)) p += 3, n -= 3;
  else if (n >= 2 && ((p[0] == 0xff && p[1] == 0xfe) || (p[0] == '<' && !p[1]))) e = NSUTF16LittleEndianStringEncoding;
  else if (n >= 2 && ((p[0] == 0xfe && p[1] == 0xff) || (!p[0] && p[1] == '<'))) e = NSUTF16BigEndianStringEncoding;
  else if (n >= 5 && !memcmp(p, "<?xml", 5)) {
    const uint8_t *end = memchr(p, '>', n);
    NSString *head = [[NSString alloc] initWithBytes:p length:end ? end - p : 5 encoding:NSISOLatin1StringEncoding];
    NSRange r = [head rangeOfString:@"encoding"];
    NSArray *parts = r.length ? [[head substringFromIndex:NSMaxRange(r)] componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"\"'"]] : nil;
    if (parts.count >= 3 && !(e = encodingNamed(parts[1]))) {
      e = [[parts[1] lowercaseString] hasPrefix:@"utf-16"] ? NSUTF8StringEncoding : 0;  // it was read as bytes, so it is not
      if (!e) return [self _apxFail:32], nil;
    }
  }
  unichar *out = malloc((n + 1) * 2);
  NSUInteger count = 0;
  if (e == NSUTF8StringEncoding) {
    ssize_t got = APXFromUTF8(p, n, out);
    if (got < 0) {  // what comes before the bad bytes is still reported
      NSUInteger good = 0;
      for (unichar one[4]; good < n;) {
        NSUInteger length = p[good] < 0x80 ? 1 : p[good] < 0xe0 ? 2 : p[good] < 0xf0 ? 3 : 4;
        if (good + length > n || APXFromUTF8(p + good, length, one) < 0) break;
        good += length;
      }
      got = APXFromUTF8(p, good, out);
      _badBytes = YES;
    }
    count = got < 0 ? 0 : got;
  } else if (e == NSUTF16LittleEndianStringEncoding || e == NSUTF16BigEndianStringEncoding) {
    BOOL big = e == NSUTF16BigEndianStringEncoding;
    for (NSUInteger i = 0; i + 1 < n; i += 2) out[count++] = p[i + big] | p[i + !big] << 8;
    if (count && out[0] == 0xfeff) memmove(out, out + 1, --count * 2);
  } else {
    NSString *text = [[NSString alloc] initWithBytes:p length:n encoding:e];
    if (!text) {
      free(out);
      return [self _apxFail:9], nil;
    }
    free(out);
    out = APXCopyChars(text, &count);
  }
  NSUInteger to = 0;
  for (NSUInteger i = 0; i < count; i++) {
    if (out[i] == '\r' && i + 1 < count && out[i + 1] == '\n') continue;
    out[to++] = out[i] == '\r' ? '\n' : out[i];
  }
  return [NSData dataWithBytesNoCopy:out length:to * 2 freeWhenDone:YES];
}
- (BOOL)_apxDocument {
  if ([self _apxAt:"<?xml"] && _n > 5 && space(_s[5])) {
    if ([self find:"?>"] == NSNotFound) FAIL(57);
  }
  if ([_delegate respondsToSelector:@selector(parserDidStartDocument:)]) [_delegate parserDidStartDocument:self];
  if (![self _apxMisc:YES]) return NO;
  if (_i >= _n) FAIL(_badBytes ? 9 : 5);
  if (![self _apxTake:"<"]) FAIL(4);
  if (![self _apxElement]) return NO;
  if (_open.count && ![self content]) return NO;
  if (![self _apxMisc:NO]) return NO;
  if (_i < _n || _badBytes) FAIL(_i < _n ? 5 : 9);
  return YES;
}
- (NSError *)_apxErrorWithCode:(int)code {
  NSInteger line, column;
  [self _apxLine:&line column:&column];
  NSDictionary *info = @{@"NSXMLParserErrorLineNumber" : @(line), @"NSXMLParserErrorColumn" : @(column), @"NSXMLParserErrorMessage" : @""};
  return [NSError errorWithDomain:NSXMLParserErrorDomain code:code userInfo:info];
}
- (BOOL)parse {
  if (_parsing) APXRaise(NSInvalidArgumentException, @"*** %@: the parser does not parse from inside its delegate", APXMethodName(self, _cmd));
  NSError *streamError = nil;
  if (_stream && !_data) _data = APXReadAll(_stream, &streamError);
  id d = _delegate;
#define HAS(field, name) _has.field = [d respondsToSelector:@selector(name)]
  HAS(start, parser:didStartElement:namespaceURI:qualifiedName:attributes:);
  HAS(end, parser:didEndElement:namespaceURI:qualifiedName:);
  HAS(characters, parser:foundCharacters:);
  HAS(comment, parser:foundComment:);
  HAS(cdata, parser:foundCDATA:);
  HAS(pi, parser:foundProcessingInstructionWithTarget:data:);
  HAS(map, parser:didStartMappingPrefix:toURI:);
  HAS(unmap, parser:didEndMappingPrefix:);
  HAS(entity, parser:resolveExternalEntityName:systemID:);
  HAS(declaration, parser:foundInternalEntityDeclarationWithName:value:);
  _error = _later = nil;
  _code = 0;
  _i = _expanded = _counted = _lineStart = _lines = 0;
  _aborted = _badBytes = _hasDTD = _sawExternalDTD = NO;
  _entities = [NSMutableDictionary dictionary];
  _open = [NSMutableArray array];
  _mapping = nil;
  _parsing = YES;
  if (!_data.length) _error = streamError ?: [NSError errorWithDomain:NSCocoaErrorDomain code:-1 userInfo:nil];
  NSData *text = _error ? nil : [self _apxDecoded:_data];
  _document = _s = text.bytes;
  _n = text.length / 2;
  BOOL ok = text && [self _apxDocument] && !_aborted;
  if (!ok && !_error) _error = [self _apxErrorWithCode:_aborted ? NSXMLParserDelegateAbortedParseError : _code ?: NSXMLParserInternalError];
  if (ok && _later) _error = _later;
  if (_error) {
    if ([d respondsToSelector:@selector(parser:parseErrorOccurred:)]) [d parser:self parseErrorOccurred:_error];
  } else if ([d respondsToSelector:@selector(parserDidEndDocument:)]) [d parserDidEndDocument:self];
  [self _apxLine:&_line column:&_column];
  _parsing = NO;
  _document = _s = NULL;
  _entities = nil;
  _open = nil;
  return !_error;
}
@end
