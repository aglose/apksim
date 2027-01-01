// Predicate format strings. The text is cut into tokens first, which takes the arguments in order; then a recursive descent.
#import "Predicate_Private.h"

typedef NS_ENUM(int, TokenKind) { TokenEnd, TokenWord, TokenValue, TokenKeyPath, TokenVariable, TokenSymbol, TokenAt };
@interface __APXToken : NSObject {
 @public
  TokenKind _kind;
  id _value;          // a value's object, else the text
  NSString *_upper;   // a word in capitals, nil after #
}
@end
@interface NSExpression (APXFetch)
+ (NSExpression *)expressionForFetch:(NSExpression *)fetch context:(NSExpression *)context countOnly:(BOOL)count;
@end
@implementation __APXToken
@end

@interface __APXPredicateParser : NSObject {
 @public
  NSString *_format;
  NSMutableArray<__APXToken *> *_tokens;
  NSUInteger _at;
  int _depth;
}
@end

@implementation __APXPredicateParser
- (void)fail { APXRaise(NSInvalidArgumentException, @"Unable to parse the format string \"%@\"", _format); }

// ---- Tokens ----
- (void)add:(TokenKind)kind value:(id)value {
  __APXToken *t = [__APXToken new];
  t->_kind = kind;
  t->_value = value;
  if (kind == TokenWord) t->_upper = [value uppercaseString];
  [_tokens addObject:t];
}
static id argument(APXArguments *a, unichar kind, int longs) {
  if (a->array) {
    if (a->next >= a->array.count) APXRaise(NSRangeException, @"*** predicate format has more arguments than the array's %lu", (unsigned long)a->array.count);
    id v = a->array[a->next++];
    return v == NSNull.null ? nil : v;
  }
  if (!a->list) return nil;
  switch (kind) {
    case '@': case 'K': return va_arg(*a->list, id);
    case 'd': case 'i': case 'D': return longs ? @(va_arg(*a->list, long long)) : @(va_arg(*a->list, int));
    case 'u': case 'U': case 'x': case 'X': case 'o': return longs ? @(va_arg(*a->list, unsigned long long)) : @(va_arg(*a->list, unsigned));
    case 'c': case 'C': {
      unichar c = va_arg(*a->list, int);
      return [NSString stringWithCharacters:&c length:1];
    }
    case 's': {
      const char *s = va_arg(*a->list, const char *);
      return s ? @(s) : nil;
    }
    default: return @(va_arg(*a->list, double));
  }
}
static BOOL letter(unichar c) { return c == '_' || (c < 128 ? isalpha(c) != 0 : [NSCharacterSet.letterCharacterSet characterIsMember:c]); }
- (void)cut:(APXArguments *)arguments {
  NSUInteger n;
  unichar *s = APXCopyChars(_format, &n);
  NSData *keep = [NSData dataWithBytesNoCopy:s length:n * 2 freeWhenDone:YES];  // freed when a mistake raises, too
  _tokens = [NSMutableArray array];
  for (NSUInteger i = 0; i < n;) {
    unichar c = s[i], next = i + 1 < n ? s[i + 1] : 0;
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0xa0) { i++; continue; }
    if (c == '"' || c == '\'' || c == 0x201c) {
      unichar end = c == 0x201c ? 0x201d : c;
      NSMutableString *text = [NSMutableString string];
      for (i++; i < n && s[i] != end; i++) {
        unichar v = s[i];
        if (v == '\\' && i + 1 < n) {
          v = s[++i];
          if (v == 'n') v = '\n';
          else if (v == 't') v = '\t';
          else if (v == 'r') v = '\r';
          else if ((v == 'u' && i + 4 < n) || (v == 'x' && i + 2 < n)) {
            int digits = v == 'u' ? 4 : 2, code = 0;
            for (int k = 1; k <= digits; k++) {
              unichar h = s[i + k];
              if (h > 127 || !isxdigit(h)) [self fail];
              code = code * 16 + (isdigit(h) ? h - '0' : (h | 32) - 'a' + 10);
            }
            v = code;
            i += digits;
          }
        }
        [text appendString:[NSString stringWithCharacters:&v length:1]];
      }
      if (i++ >= n) [self fail];
      [self add:TokenValue value:text];
      continue;
    }
    if (c == '%' && next) {
      int longs = 0;
      for (i++; i < n && (s[i] == 'l' || s[i] == 'h' || s[i] == 'q' || s[i] == 'z' || s[i] == 't' || s[i] == '.' || isdigit(s[i] & 0x7f)); i++)
        longs += s[i] == 'l' || s[i] == 'q' || s[i] == 'z' || s[i] == 't';
      if (i >= n) [self fail];
      unichar kind = s[i++];
      if (kind == '%') { [self add:TokenSymbol value:@"%"]; continue; }
      if (kind > 127 || !strchr("@KdiDuUxXocCsfFeEgGaA", kind)) [self fail];
      id v = argument(arguments, kind, longs);
      if (kind == 'K' && ![v isKindOfClass:[NSString class]]) [self fail];
      [self add:kind == 'K' ? TokenKeyPath : TokenValue value:v];
      continue;
    }
    if ((c < 128 && isdigit(c)) || (c == '.' && next < 128 && isdigit(next))) {
      char text[64];
      NSUInteger from = i, k = 0;
      BOOL hex = c == '0' && (next | 32) == 'x', whole = YES;
      for (; i < n && k < 63 && s[i] < 128; i++) {
        unichar v = s[i];
        BOOL sign = (v == '+' || v == '-') && i > from && (s[i - 1] | 32) == 'e' && !hex;
        if (!(isalnum(v) || v == '.' || sign)) break;
        if (!hex && isalpha(v) && (v | 32) != 'e') break;
        if (!hex && (v == '.' || (v | 32) == 'e')) whole = NO;
        text[k++] = v;
      }
      text[k] = 0;
      char *end;
      long long v = whole ? strtoll(text, &end, hex ? 16 : 10) : 0;
      double d = strtod(text, whole ? NULL : &end);
      if (*end) [self fail];
      [self add:TokenValue value:whole && (d < 9.2e18 || hex) ? @(v) : @(d)];
      continue;
    }
    if (letter(c) || c == '$' || c == '@' || c == '#') {
      NSUInteger from = letter(c) ? i : i + 1;
      for (i = from; i < n && (letter(s[i]) || (s[i] < 128 && isdigit(s[i]))); i++) {}
      if (i == from) [self fail];
      NSString *word = [NSString stringWithCharacters:s + from length:i - from];
      if (c == '@') word = [@"@" stringByAppendingString:word];
      [self add:c == '$' ? TokenVariable : c == '@' ? TokenAt : c == '#' ? TokenKeyPath : TokenWord value:word];
      continue;
    }
    static NSString *const symbols[] = {@"==", @"=<", @"=>", @"<=", @">=", @"!=", @"<>", @"&&", @"||", @"**", @":="};
    NSString *symbol = nil;
    for (size_t k = 0; k < sizeof symbols / sizeof *symbols; k++)
      if (c == [symbols[k] characterAtIndex:0] && next == [symbols[k] characterAtIndex:1]) symbol = symbols[k];
    if (!symbol) {
      if (c > 127 || !strchr("=<>!()[]{},.+-*/&|^~:", c)) [self fail];
      symbol = [NSString stringWithCharacters:&c length:1];
    }
    [self add:TokenSymbol value:symbol];
    i += symbol.length;
  }
  [self add:TokenEnd value:@""];
  (void)keep;
}

// ---- Grammar ----
- (__APXToken *)token { return _tokens[_at]; }
- (BOOL)word:(NSString *)word {
  if (![[self token]->_upper isEqualToString:word]) return NO;
  _at++;
  return YES;
}
- (BOOL)symbol:(NSString *)symbol {
  __APXToken *t = [self token];
  if (t->_kind != TokenSymbol || ![t->_value isEqualToString:symbol]) return NO;
  _at++;
  return YES;
}
- (void)want:(NSString *)symbol { if (![self symbol:symbol]) [self fail]; }

- (NSPredicate *)compound:(NSCompoundPredicateType)type {
  BOOL or = type == NSOrPredicateType;
  if (++_depth > 400) [self fail];
  NSMutableArray *all = [NSMutableArray arrayWithObject:or ? [self compound:NSAndPredicateType] : [self negation]];
  while ([self word:or ? @"OR" : @"AND"] || [self symbol:or ? @"||" : @"&&"]) [all addObject:or ? [self compound:NSAndPredicateType] : [self negation]];
  _depth--;
  return all.count == 1 ? all[0] : [[NSCompoundPredicate alloc] initWithType:type subpredicates:all];
}
- (NSPredicate *)negation {
  if ([self word:@"NOT"] || [self symbol:@"!"]) {
    if (++_depth > 400) [self fail];
    NSPredicate *p = [NSCompoundPredicate notPredicateWithSubpredicate:[self negation]];
    _depth--;
    return p;
  }
  return [self simple];
}
// Whether the parenthesis here holds a predicate: an operator of predicates stands in it, not nested in a function's.
- (BOOL)holdsPredicate {
  static NSSet *words, *symbols;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    words = [NSSet setWithObjects:@"AND", @"OR", @"NOT", @"IN", @"CONTAINS", @"BEGINSWITH", @"ENDSWITH", @"LIKE", @"MATCHES", @"BETWEEN", @"ANY", @"ALL",
                                  @"SOME", @"NONE", @"TRUEPREDICATE", @"FALSEPREDICATE", nil];
    symbols = [NSSet setWithObjects:@"==", @"=", @"<", @">", @"<=", @">=", @"=<", @"=>", @"!=", @"<>", @"&&", @"||", @"!", nil];
  });
  NSMutableArray<NSNumber *> *calls = [NSMutableArray array];
  int inCalls = 0;
  for (NSUInteger i = _at; i < _tokens.count; i++) {
    __APXToken *t = _tokens[i];
    if (t->_kind == TokenSymbol && [t->_value isEqualToString:@"("]) {
      BOOL call = i > _at && _tokens[i - 1]->_kind == TokenWord && ![words containsObject:_tokens[i - 1]->_upper];
      [calls addObject:@(call)];
      inCalls += call;
    } else if (t->_kind == TokenSymbol && [t->_value isEqualToString:@")"]) {
      inCalls -= calls.lastObject.intValue;
      [calls removeLastObject];
      if (!calls.count) return NO;
    } else if (!inCalls && ((t->_upper && [words containsObject:t->_upper]) || (t->_kind == TokenSymbol && [symbols containsObject:t->_value])))
      return YES;
  }
  return NO;
}
- (NSPredicate *)simple {
  if ([self word:@"TRUEPREDICATE"]) return [NSPredicate predicateWithValue:YES];
  if ([self word:@"FALSEPREDICATE"]) return [NSPredicate predicateWithValue:NO];
  __APXToken *t = [self token];
  if (t->_kind == TokenValue && [t->_value isKindOfClass:[NSPredicate class]]) {
    _at++;
    return t->_value;
  }
  if (t->_kind == TokenSymbol && [t->_value isEqualToString:@"("] && [self holdsPredicate]) {
    _at++;
    NSPredicate *p = [self compound:NSOrPredicateType];
    [self want:@")"];
    return p;
  }
  NSComparisonPredicateModifier modifier = NSDirectPredicateModifier;
  BOOL none = NO;
  if ([self word:@"ANY"] || [self word:@"SOME"]) modifier = NSAnyPredicateModifier;
  else if ([self word:@"ALL"]) modifier = NSAllPredicateModifier;
  else if ([self word:@"NONE"]) modifier = NSAnyPredicateModifier, none = YES;
  NSExpression *left = [self expression];
  static const struct { const char *name; NSPredicateOperatorType type; } operators[] = {{"==", 4}, {"=", 4}, {"<", 0}, {"<=", 1}, {"=<", 1}, {">", 2},
      {">=", 3}, {"=>", 3}, {"!=", 5}, {"<>", 5}, {"MATCHES", 6}, {"LIKE", 7}, {"BEGINSWITH", 8}, {"ENDSWITH", 9}, {"IN", 10}, {"CONTAINS", 99}, {"BETWEEN", 100}};
  t = [self token];
  NSString *name = t->_kind == TokenSymbol ? t->_value : t->_upper;
  NSUInteger k = 0, count = sizeof operators / sizeof *operators;
  while (k < count && !(name && !strcmp(name.UTF8String, operators[k].name))) k++;
  if (k == count) [self fail];
  _at++;
  NSComparisonPredicateOptions options = 0;
  if ([self symbol:@"["]) {
    NSString *o = [self token]->_upper;
    for (NSUInteger i = 0; i < o.length; i++) {
      unichar c = [o characterAtIndex:i];
      if (c == 'C') options |= NSCaseInsensitivePredicateOption;
      else if (c == 'D') options |= NSDiacriticInsensitivePredicateOption;
      else if (c == 'N') options |= NSNormalizedPredicateOption;
      else if (c != 'L') [self fail];
    }
    if (!o) [self fail];
    _at++;
    [self want:@"]"];
  }
  NSPredicate *p = [NSComparisonPredicate predicateWithLeftExpression:left rightExpression:[self expression] modifier:modifier type:operators[k].type
                                                              options:options];
  return none ? [NSCompoundPredicate notPredicateWithSubpredicate:p] : p;
}

static NSExpression *call(NSString *name, NSExpression *a, NSExpression *b) { return [NSExpression expressionForFunction:name arguments:b ? @[a, b] : @[a]]; }
- (NSExpression *)expression {
  if (++_depth > 400) [self fail];
  NSExpression *e = [self product];
  for (;;) {
    if ([self symbol:@"+"]) e = call(@"add:to:", e, [self product]);
    else if ([self symbol:@"-"]) e = call(@"from:subtract:", e, [self product]);
    else if ([self word:@"UNION"]) e = [NSExpression expressionForUnionSet:e with:[self product]];
    else if ([self word:@"INTERSECT"]) e = [NSExpression expressionForIntersectSet:e with:[self product]];
    else if ([self word:@"MINUS"]) e = [NSExpression expressionForMinusSet:e with:[self product]];
    else break;
  }
  _depth--;
  return e;
}
- (NSExpression *)product {
  NSExpression *e = [self power];
  for (;;) {
    if ([self symbol:@"*"]) e = call(@"multiply:by:", e, [self power]);
    else if ([self symbol:@"/"]) e = call(@"divide:by:", e, [self power]);
    else return e;
  }
}
- (NSExpression *)power {
  NSExpression *e = [self unary];
  while ([self symbol:@"**"]) e = call(@"raise:toPower:", e, [self unary]);
  return e;
}
- (NSExpression *)unary {
  if (![self symbol:@"-"]) return [self postfix];
  if (++_depth > 400) [self fail];
  NSExpression *e = [self unary];
  _depth--;
  if (e.expressionType != NSConstantValueExpressionType || ![e.constantValue isKindOfClass:[NSNumber class]]) return call(@"multiply:by:", e, [NSExpression expressionForConstantValue:@-1]);
  NSNumber *n = e.constantValue;
  long long i;
  unsigned long long u;
  double d;
  return [NSExpression expressionForConstantValue:APXNumberValue(n, &i, &u, &d) == 'q' && i != LLONG_MIN ? @(-i) : @(-n.doubleValue)];
}
- (NSExpression *)postfix {
  NSExpression *e = [self primary];
  for (;;) {
    if ([self symbol:@"."]) {
      __APXToken *t = [self token];
      if (t->_kind != TokenWord && t->_kind != TokenAt && t->_kind != TokenKeyPath) [self fail];
      _at++;
      e = [NSExpression _apxKeyPath:t->_value of:e];
    } else if ([self symbol:@"["]) {
      NSString *word = [self token]->_upper;
      NSExpression *index;
      if ([word isEqualToString:@"FIRST"] || [word isEqualToString:@"LAST"] || [word isEqualToString:@"SIZE"]) {
        index = [NSExpression expressionForConstantValue:word];
        _at++;
      } else index = [self expression];
      [self want:@"]"];
      e = call(@"objectFrom:withIndex:", e, index);
    } else return e;
  }
}
- (NSArray<NSExpression *> *)listUntil:(NSString *)end {
  NSMutableArray *all = [NSMutableArray array];
  if ([self symbol:end]) return all;
  do [all addObject:[self expression]]; while ([self symbol:@","]);
  [self want:end];
  return all;
}
- (NSExpression *)function:(NSString *)name {  // after its "("
  NSString *upper = name.uppercaseString;
  if ([upper isEqualToString:@"SUBQUERY"]) {
    NSExpression *collection = [self expression];
    [self want:@","];
    __APXToken *v = [self token];
    if (v->_kind != TokenVariable) [self fail];
    _at++;
    [self want:@","];
    NSPredicate *p = [self compound:NSOrPredicateType];
    [self want:@")"];
    return [NSExpression expressionForSubquery:collection usingIteratorVariable:v->_value predicate:p];
  }
  if ([upper isEqualToString:@"TERNARY"]) {
    NSPredicate *p = [self compound:NSOrPredicateType];
    [self want:@","];
    NSExpression *yes = [self expression];
    [self want:@","];
    NSExpression *no = [self expression];
    [self want:@")"];
    return [NSExpression expressionForConditional:p trueExpression:yes falseExpression:no];
  }
  NSArray<NSExpression *> *a = [self listUntil:@")"];
  if ([upper isEqualToString:@"CAST"]) {
    if (a.count != 2) [self fail];
    return call(@"castObject:toType:", a[0], a[1]);
  }
  if ([upper isEqualToString:@"FETCH"] && a.count == 3) {  // Core Data has the class, and an app may be without it
    Class fetch = NSClassFromString(@"NSFetchRequestExpression");
    BOOL count = [[a[2] expressionValueWithObject:nil context:nil] boolValue];
    if (fetch) return [fetch expressionForFetch:a[0] context:a[1] countOnly:count];
  }
  if ([upper isEqualToString:@"FUNCTION"]) {
    if (a.count < 2 || a[1].expressionType != NSConstantValueExpressionType || ![a[1].constantValue isKindOfClass:[NSString class]]) [self fail];
    return [NSExpression expressionForFunction:a[0] selectorName:a[1].constantValue arguments:[a subarrayWithRange:NSMakeRange(2, a.count - 2)]];
  }
  static NSDictionary *two;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    two = @{@"modulus" : @"modulus:by:", @"add" : @"add:to:", @"bitwiseAnd" : @"bitwiseAnd:with:", @"bitwiseOr" : @"bitwiseOr:with:",
            @"bitwiseXor" : @"bitwiseXor:with:", @"leftshift" : @"leftshift:by:", @"rightshift" : @"rightshift:by:"};
  });
  return [NSExpression expressionForFunction:two[name] ?: a.count ? [name stringByAppendingString:@":"] : name arguments:a];
}
- (NSExpression *)primary {
  __APXToken *t = [self token];
  _at++;
  switch (t->_kind) {
    case TokenValue: return [t->_value isKindOfClass:[NSExpression class]] ? t->_value : [NSExpression expressionForConstantValue:t->_value];
    case TokenKeyPath: case TokenAt: return [NSExpression expressionForKeyPath:t->_value];
    case TokenVariable: return [NSExpression expressionForVariable:t->_value];
    case TokenSymbol:
      if ([t->_value isEqualToString:@"("]) {
        NSExpression *e = [self expression];
        [self want:@")"];
        return e;
      }
      if ([t->_value isEqualToString:@"{"]) return [NSExpression expressionForAggregate:[self listUntil:@"}"]];
      break;
    case TokenWord: {
      NSString *w = t->_upper;
      if ([self symbol:@"("]) return [self function:t->_value];
      if ([self symbol:@":"]) {  // a whole selector: modulus:by:(7, 4)
        NSMutableString *name = [NSMutableString stringWithFormat:@"%@:", t->_value];
        while ([self token]->_kind == TokenWord) {
          [name appendFormat:@"%@:", [self token]->_value];
          _at++;
          [self want:@":"];
        }
        [self want:@"("];
        return [NSExpression expressionForFunction:name arguments:[self listUntil:@")"]];
      }
      if ([w isEqualToString:@"SELF"]) return NSExpression.expressionForEvaluatedObject;
      if ([w isEqualToString:@"TRUE"] || [w isEqualToString:@"YES"]) return [NSExpression expressionForConstantValue:@YES];
      if ([w isEqualToString:@"FALSE"] || [w isEqualToString:@"NO"]) return [NSExpression expressionForConstantValue:@NO];
      if ([w isEqualToString:@"NULL"] || [w isEqualToString:@"NIL"]) return [NSExpression expressionForConstantValue:nil];
      static NSSet *reserved;
      static dispatch_once_t once;
      dispatch_once(&once, ^{
        reserved = [NSSet setWithObjects:@"AND", @"OR", @"NOT", @"IN", @"CONTAINS", @"BEGINSWITH", @"ENDSWITH", @"LIKE", @"MATCHES", @"BETWEEN", @"ANY",
                                         @"ALL", @"SOME", @"NONE", @"TRUEPREDICATE", @"FALSEPREDICATE", nil];
      });
      if ([reserved containsObject:w]) break;
      return [NSExpression expressionForKeyPath:t->_value];
    }
    case TokenEnd: break;
  }
  [self fail];
  return nil;
}
@end

static __APXPredicateParser *parser(NSString *format, APXArguments *arguments) {
  if (!format) APXRaise(NSInvalidArgumentException, @"*** +[NSPredicate predicateWithFormat:]: nil format");
  __APXPredicateParser *p = [__APXPredicateParser new];
  p->_format = format;
  [p cut:arguments];
  return p;
}
NSPredicate *APXParsePredicate(NSString *format, APXArguments *arguments) {
  __APXPredicateParser *p = parser(format, arguments);
  NSPredicate *result = [p compound:NSOrPredicateType];
  if ([p token]->_kind != TokenEnd) [p fail];
  return result;
}
NSExpression *APXParseExpression(NSString *format, APXArguments *arguments) {
  __APXPredicateParser *p = parser(format, arguments);
  NSExpression *result = [p expression];
  if ([p token]->_kind != TokenEnd) [p fail];
  return result;
}
