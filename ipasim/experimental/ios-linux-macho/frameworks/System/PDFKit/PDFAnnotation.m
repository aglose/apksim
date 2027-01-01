// An annotation (ISO 32000-1, 12.5): what it says by the names of the format, and the same as properties. How it is drawn is in PDFLooks.m.
//
// Kept by its key with the slash: numbers, text and names (with their slash) as they are; colours as UIColor, dates as NSDate, and objects of
// PDFKit for the border, the appearance, actions, places and other annotations. Lines, paths and the corners of marked text are kept from the
// lower left corner of the bounds on, as their properties have them, so that they move with it. By their keys they are in page space.
#import "PDFKit_Private.h"

NSString *ApxPDFWithSlash(NSString *name) { return [name hasPrefix:@"/"] ? name : [@"/" stringByAppendingString:name]; }
UIColor *ApxPDFColor(id v) {
  if ([v isKindOfClass:UIColor.class]) return v;
  if (![v isKindOfClass:NSArray.class]) return nil;
  double n[4] = {0};
  NSArray *a = v;
  for (NSUInteger i = 0; i < a.count; i++) {
    if (i > 3 || ![a[i] isKindOfClass:NSNumber.class]) return nil;
    n[i] = fmin(1, fmax(0, [a[i] doubleValue]));
  }
  switch (a.count) {
    case 0: return UIColor.clearColor;
    case 1: return [UIColor colorWithWhite:n[0] alpha:1];
    case 3: return [UIColor colorWithRed:n[0] green:n[1] blue:n[2] alpha:1];
    case 4: return [UIColor colorWithRed:(1 - n[0]) * (1 - n[3]) green:(1 - n[1]) * (1 - n[3]) blue:(1 - n[2]) * (1 - n[3]) alpha:1];
    default: return nil;
  }
}
NSArray *ApxPDFNumbersOf(UIColor *color) {
  CGFloat r = 0, g = 0, b = 0, a = 0;
  if (![color getRed:&r green:&g blue:&b alpha:&a] || a == 0) return @[];
  return @[ @(r), @(g), @(b) ];
}
NSArray *ApxPDFRectValue(CGRect r) { return @[ @(CGRectGetMinX(r)), @(CGRectGetMinY(r)), @(CGRectGetMaxX(r)), @(CGRectGetMaxY(r)) ]; }

// What a value for a key has to be
typedef enum { ANY, COLOR, RECT, TEXT, NAME, NUMBER, BOOL_, DATE, ARRAY } Kind;
static Kind kind_of(NSString *key) {
  static NSDictionary *kinds;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    kinds = @{
      @"/C" : @(COLOR), @"/IC" : @(COLOR), @"/BG" : @(COLOR), @"/BC" : @(COLOR), @"/Rect" : @(RECT), @"/Contents" : @(TEXT), @"/T" : @(TEXT), @"/TU" : @(TEXT), @"/NM" : @(TEXT), @"/DA" : @(TEXT),
      @"/CA" : @(ANY), @"/RC" : @(ANY), @"/AC" : @(TEXT), @"/Subtype" : @(NAME), @"/H" : @(NAME), @"/Name" : @(NAME), @"/FT" : @(NAME), @"/AS" : @(NAME), @"/F" : @(NUMBER), @"/Ff" : @(NUMBER),
      @"/Q" : @(NUMBER), @"/MaxLen" : @(NUMBER), @"/R" : @(NUMBER), @"/Open" : @(BOOL_), @"/M" : @(DATE), @"/L" : @(ARRAY), @"/LE" : @(ARRAY), @"/QuadPoints" : @(ARRAY), @"/InkList" : @(ARRAY),
      @"/Opt" : @(ARRAY)
    };
  });
  return [kinds[key] intValue];
}
// Those that change how it looks
static BOOL is_look(NSString *key, NSString *type) {
  static NSSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = [NSSet setWithArray:@[ @"/C", @"/IC", @"/Contents", @"/DA", @"/Name", @"/FT", @"/Ff", @"/Q", @"/MaxLen", @"/L", @"/LE", @"/QuadPoints", @"/InkList", @"/Opt", @"/V", @"/MK", @"/BS", @"/Border", @"/Subtype", @"/CA" ]];
  });
  // A note of what somebody thinks of a mark is not to be seen
  if ([key isEqual:@"/Contents"]) return [@[ @"/FreeText", @"/Widget" ] containsObject:type];
  return [all containsObject:key];
}
static NSSet *field_keys(void) {
  static NSSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSSet setWithArray:@[ @"/T", @"/TU", @"/TM", @"/FT", @"/Ff", @"/V", @"/DV", @"/DA", @"/Q", @"/MaxLen", @"/Opt", @"/TI", @"/I", @"/RV", @"/DS", @"/Lock", @"/SV" ]]; });
  return all;
}

@implementation PDFAnnotation {
  @public
  __weak PDFPage *_page;
  NSMutableDictionary<NSString *, id> *_values;
  CGRect _bounds;
  NSArray<NSValue *> *_quads;  // points
  CGPoint _start, _end;
  BOOL _hasLine;
  NSMutableArray<UIBezierPath *> *_paths;
  NSString *_state;   // of a button, when it is on
  UIFont *_font;      // of /DA
  UIColor *_fontColor;
  ApxCGPDFDocument *_file;  // it came from
  PDFDict *_dict;
  NSMutableSet *_changed;  // keys that are no longer as in the file
  BOOL _isTouched, _isLoading;
}
- (instancetype)initWithBounds:(CGRect)bounds forType:(PDFAnnotationSubtype)type withProperties:(NSDictionary *)properties {
  self = [super init];
  _values = [NSMutableDictionary dictionary];
  _changed = [NSMutableSet set];
  _state = @"Yes";
  _bounds = CGRectIsNull(bounds) ? CGRectZero : CGRectStandardize(bounds);
  _values[@"/Subtype"] = ApxPDFWithSlash(type ?: @"");
  _values[@"/F"] = @4;  // UNDOCUMENTED: it is printed
  for (id key in properties) if ([key isKindOfClass:NSString.class]) [self setValue:properties[key] forAnnotationKey:key];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [self initWithBounds:[coder decodeCGRectForKey:@"bounds"] forType:[coder decodeObjectForKey:@"type"] withProperties:nil];
  [_values addEntriesFromDictionary:[coder decodeObjectForKey:@"values"]];
  _quads = [coder decodeObjectForKey:@"quads"];
  _hasLine = [coder decodeBoolForKey:@"hasLine"];
  _start = [coder decodeCGPointForKey:@"start"];
  _end = [coder decodeCGPointForKey:@"end"];
  _paths = [[coder decodeObjectForKey:@"paths"] mutableCopy];
  _state = [coder decodeObjectForKey:@"state"] ?: @"Yes";
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *k in _values) if ([_values[k] conformsToProtocol:@protocol(NSCoding)] && ![_values[k] isKindOfClass:PDFAnnotation.class]) all[k] = _values[k];
  if (_font) all[@"/DA"] = [self _apxLook];
  [coder encodeCGRect:_bounds forKey:@"bounds"];
  [coder encodeObject:_values[@"/Subtype"] forKey:@"type"];
  [coder encodeObject:all forKey:@"values"];
  [coder encodeObject:_quads forKey:@"quads"];
  [coder encodeBool:_hasLine forKey:@"hasLine"];
  [coder encodeCGPoint:_start forKey:@"start"];
  [coder encodeCGPoint:_end forKey:@"end"];
  [coder encodeObject:_paths forKey:@"paths"];
  [coder encodeObject:_state forKey:@"state"];
}
- (id)copyWithZone:(NSZone *)zone {
  PDFAnnotation *a = [[self.class alloc] initWithBounds:_bounds forType:_values[@"/Subtype"] withProperties:nil];
  [a->_values setDictionary:_values];
  for (NSString *k in @[ @"/Border", @"/MK" ]) {
    id own = [_values[k] copy];
    a->_values[k] = own;
    [own _apxSetOf:a];
  }
  a->_quads = _quads;
  a->_hasLine = _hasLine;
  a->_start = _start;
  a->_end = _end;
  if (_paths) a->_paths = [[NSMutableArray alloc] initWithArray:_paths copyItems:YES];
  a->_state = _state;
  a->_font = _font;
  a->_fontColor = _fontColor;
  a->_file = _file;
  a->_dict = _dict;
  [a->_changed setSet:_changed];
  a->_isTouched = _isTouched;
  return a;
}
- (void)_apxLeadTo:(PDFPage * (^)(PDFPage *))pages {
  if (_values[@"/A"]) _values[@"/A"] = [_values[@"/A"] _apxOn:pages];
  if (_values[@"/Dest"]) _values[@"/Dest"] = [_values[@"/Dest"] _apxOn:pages];
}
- (ApxCGPDFDocument *)_apxFile { return _file; }
- (BOOL)_apxHasNewValue { return [_changed containsObject:@"/V"]; }
- (NSString *)description { return [NSString stringWithFormat:@"%@ %@ %@", super.description, self.type, NSStringFromCGRect(_bounds)]; }

// ---- From a file ----
static const PDFObject *inherited(PDFDict *d, const char *key) {
  const PDFObject *o = ApxPDFGet(d, key);
  for (int i = 0; o->type == kCGPDFObjectTypeNull && d && i < 32; i++) d = ApxPDFDictOf(ApxPDFGet(d, "Parent")), o = ApxPDFGet(d, key);
  return o;
}
- (void)_apxLoad:(PDFDict *)dict document:(PDFDocument *)document page:(PDFPage *)page {
  _isLoading = YES;
  _file = document._apxFile;
  _dict = dict;
  [_values removeObjectForKey:@"/F"];
  for (size_t i = 0; i < dict->count; i++) {
    const char *k = dict->keys[i];
    static const char *const OTHERS[] = {"P", "Parent", "Popup", "AP", "Rect", "Type", "Subtype", "A", "AA", "Dest", "MK", "BS", "Border", "Kids", "IRT", NULL};
    size_t j = 0;
    while (OTHERS[j] && strcmp(OTHERS[j], k)) j++;
    if (OTHERS[j]) continue;
    const PDFObject *o = ApxPDFGet(dict, k);
    id v = !strcmp(k, "M") && o->type == kCGPDFObjectTypeString ? CFBridgingRelease(CGPDFStringCopyDate(o->string)) : ApxPDFValue(o);
    if (v) [self setValue:v forAnnotationKey:[NSString stringWithUTF8String:k] ?: @"?"];
  }
  PDFDict *border = ApxPDFDictOf(ApxPDFGet(dict, "BS"));
  if (border) [self setValue:ApxPDFValue(ApxPDFGet(dict, "BS")) forAnnotationKey:PDFAnnotationKeyBorderStyle];
  else if (ApxPDFArrayOf(ApxPDFGet(dict, "Border"))) [self setValue:ApxPDFValue(ApxPDFGet(dict, "Border")) forAnnotationKey:PDFAnnotationKeyBorder];
  PDFDict *action = ApxPDFDictOf(ApxPDFGet(dict, "A"));
  if (action) _values[@"/A"] = [PDFAction _apxFrom:action document:document];
  else if (ApxPDFGet(dict, "Dest")->type != kCGPDFObjectTypeNull) _values[@"/Dest"] = [PDFDestination _apxFrom:ApxPDFGet(dict, "Dest") document:document];
  if ([self _apxIs:@"/Widget"]) {
    for (NSString *k in field_keys()) {
      if (_values[k] || [k isEqual:@"/T"]) continue;
      id v = ApxPDFValue(inherited(dict, k.UTF8String + 1));
      if (v) [self setValue:v forAnnotationKey:k];
    }
    // 12.7.3.2: the whole name is that of all above it
    NSMutableArray *names = [NSMutableArray array];
    PDFDict *d = dict;
    for (int i = 0; d && i < 32; i++, d = ApxPDFDictOf(ApxPDFGet(d, "Parent"))) {
      NSString *name = ApxPDFString(ApxPDFGet(d, "T"));
      if (name) [names insertObject:name atIndex:0];
    }
    _values[@"/T"] = names.count ? [names componentsJoinedByString:@"."] : nil;
    PDFDict *form = ApxPDFDictOf(ApxPDFGet((PDFDict *)CGPDFDocumentGetCatalog(document.documentRef), "AcroForm"));
    if (!_values[@"/DA"]) _values[@"/DA"] = ApxPDFString(ApxPDFGet(form, "DA"));
    if (!_values[@"/Q"] && ApxPDFGet(form, "Q")->type != kCGPDFObjectTypeNull) _values[@"/Q"] = @((int)ApxPDFNumber(ApxPDFGet(form, "Q"), 0));
    if (ApxPDFDictOf(ApxPDFGet(dict, "MK"))) [self setValue:ApxPDFValue(ApxPDFGet(dict, "MK")) forAnnotationKey:PDFAnnotationKeyWidgetAppearanceDictionary];
    // What it is called when it is on is said by its looks
    PDFDict *looks = ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(dict, "AP")), "N"));
    for (size_t i = 0; [self _apxIs:@"/Widget" field:@"/Btn"] && looks && i < looks->count; i++)
      if (ApxPDFStreamOf(ApxPDFFollow(looks->of, &looks->at[i])) && strcmp(looks->keys[i], "Off")) _state = [NSString stringWithUTF8String:looks->keys[i]] ?: _state;
  }
  _isLoading = NO;
}
- (BOOL)_apxIs:(NSString *)type { return [_values[@"/Subtype"] isEqual:type]; }
- (BOOL)_apxIs:(NSString *)type field:(NSString *)field { return [self _apxIs:type] && [_values[@"/FT"] isEqual:field]; }
- (BOOL)_apxIsDrawn {  // PDFLooks.m knows how
  if ([self _apxIs:@"/Stamp"]) return ![self.stampName isEqual:@"Default"];
  return [@[ @"/Highlight", @"/Underline", @"/StrikeOut", @"/Redact", @"/Ink", @"/Line", @"/Square", @"/Circle", @"/FreeText", @"/Link", @"/Text", @"/Widget" ] containsObject:_values[@"/Subtype"]];
}
- (PDFStream *)_apxLookOf:(NSString *)state {
  LOCKED(_file);
  const PDFObject *n = ApxPDFGet(ApxPDFDictOf(ApxPDFGet(_dict, "AP")), "N");
  return ApxPDFStreamOf(n) ?: state ? ApxPDFStreamOf(ApxPDFGet(ApxPDFDictOf(n), state.UTF8String)) : NULL;
}
- (BOOL)hasAppearanceStream { return !_isTouched && [self _apxLookOf:self._apxState] != NULL; }
- (BOOL)_apxHasLook {
  LOCKED(_file);
  return ApxPDFDictOf(ApxPDFGet(_dict, "AP")) != NULL;
}
- (BOOL)_apxNeedsLook { return self._apxIsDrawn && (_isTouched || !self._apxHasLook); }
- (void)_apxTouch {
  if (_isLoading) return;
  if (self._apxIsDrawn || !self._apxHasLook) _isTouched = YES;  // the file's look is better than none
  [self _apxShow];
}
- (void)_apxShow {
  PDFPage *page = _page;
  if (page && !_isLoading) [NSNotificationCenter.defaultCenter postNotificationName:@"_ApxPDFPageLooks" object:page];
}
- (void)_apxSet:(NSString *)key to:(id)value {
  _values[key] = value;
  if (!_isLoading) [_changed addObject:key];
  if (is_look(key, _values[@"/Subtype"])) [self _apxTouch];
}

// ---- By key ----
static NSNumber *number_at(NSArray *a, NSUInteger i) { return i < a.count && [a[i] isKindOfClass:NSNumber.class] ? a[i] : nil; }
static BOOL are_numbers(id v) {
  if (![v isKindOfClass:NSArray.class]) return NO;
  for (id n in v) if (![n isKindOfClass:NSNumber.class]) return NO;
  return YES;
}
static NSArray *flat(id v) {  // points as they come: numbers or values
  if (![v isKindOfClass:NSArray.class]) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (id x in v) {
    if ([x isKindOfClass:NSNumber.class]) [all addObject:x];
    else if ([x isKindOfClass:NSValue.class]) [all addObject:@([x CGPointValue].x)], [all addObject:@([x CGPointValue].y)];
    else return nil;
  }
  return all;
}
static PDFBorder *border_of(id v, BOOL isDictionary) {
  if ([v isKindOfClass:PDFBorder.class]) return v;
  PDFBorder *b = [PDFBorder new];
  if (isDictionary && [v isKindOfClass:NSDictionary.class]) {
    id width = v[PDFBorderKeyLineWidth] ?: v[@"W"], style = v[PDFBorderKeyStyle] ?: v[@"S"], dash = v[PDFBorderKeyDashPattern] ?: v[@"D"];
    if ([width isKindOfClass:NSNumber.class]) b.lineWidth = [width doubleValue];
    if ([style isKindOfClass:NSNumber.class]) b.style = [style integerValue];
    else if ([style isKindOfClass:NSString.class]) {
      NSUInteger i = [@[ @"/S", @"/D", @"/B", @"/I", @"/U" ] indexOfObject:ApxPDFWithSlash(style)];
      if (i != NSNotFound) b.style = (PDFBorderStyle)i;
    }
    if (are_numbers(dash)) b.dashPattern = dash;
    return b;
  }
  if (isDictionary || ![v isKindOfClass:NSArray.class]) return nil;
  // [radius radius width dashes]
  NSArray *a = v;
  b.lineWidth = a.count > 2 ? [number_at(a, 2) doubleValue] : 1;
  if (a.count > 3 && are_numbers(a[3]) && [a[3] count]) b.dashPattern = a[3], b.style = kPDFBorderStyleDashed;
  return b;
}
static PDFAppearanceCharacteristics *characteristics_of(id v) {
  if ([v isKindOfClass:PDFAppearanceCharacteristics.class]) return v;
  if (![v isKindOfClass:NSDictionary.class]) return nil;
  id (^at)(NSString *, Class) = ^id(NSString *key, Class c) {
    id x = v[key] ?: v[[key substringFromIndex:1]];
    return [x isKindOfClass:c] ? x : nil;
  };
  PDFAppearanceCharacteristics *a = [PDFAppearanceCharacteristics new];
  a.backgroundColor = ApxPDFColor(at(PDFAppearanceCharacteristicsKeyBackgroundColor, NSObject.class));
  a.borderColor = ApxPDFColor(at(PDFAppearanceCharacteristicsKeyBorderColor, NSObject.class));
  a.rotation = [at(PDFAppearanceCharacteristicsKeyRotation, NSNumber.class) integerValue];
  a.caption = at(PDFAppearanceCharacteristicsKeyCaption, NSString.class);
  a.rolloverCaption = at(PDFAppearanceCharacteristicsKeyRolloverCaption, NSString.class);
  a.downCaption = at(PDFAppearanceCharacteristicsKeyDownCaption, NSString.class);
  return a;
}
- (PDFAppearanceCharacteristics *)_apxCharacteristics {
  PDFAppearanceCharacteristics *a = _values[@"/MK"];
  if (!a) {
    a = _values[@"/MK"] = [PDFAppearanceCharacteristics new];
    [a _apxSetOf:self];
  }
  return a;
}
- (BOOL)_apxRefuse:(id)value key:(NSString *)key {
  if (getenv("PDFKIT_LOG_ANNOTATIONS")) NSLog(@"PDFKit: %@ of the class %@ is no value for %@", value, [value class], key);
  return NO;
}
- (BOOL)setValue:(id)v forAnnotationKey:(PDFAnnotationKey)name {
  if (!name.length) return NO;
  NSString *key = ApxPDFWithSlash(name);
  if (!v) return [self _apxRefuse:v key:key];
  if (v == NSNull.null) {
    [self removeValueForAnnotationKey:key];
    return YES;
  }
  // Those that are kept as something else
  if ([key isEqual:@"/Border"] || [key isEqual:@"/BS"]) {
    PDFBorder *b = border_of(v, [key isEqual:@"/BS"]);
    if (!b) return [self _apxRefuse:v key:key];
    [b _apxSetOf:self];
    [self _apxSet:@"/Border" to:b];
    return YES;
  }
  if ([key isEqual:@"/MK"]) {
    PDFAppearanceCharacteristics *a = characteristics_of(v);
    if (!a) return [self _apxRefuse:v key:key];
    [a _apxSetOf:self];
    if (a.controlType == kPDFWidgetUnknownControl) a.controlType = ((PDFAppearanceCharacteristics *)_values[@"/MK"]).controlType;
    [self _apxSet:key to:a];
    return YES;
  }
  if ([@[ @"/BG", @"/BC", @"/R", @"/AC" ] containsObject:key] || (([key isEqual:@"/CA"] || [key isEqual:@"/RC"]) && [v isKindOfClass:NSString.class] && [self _apxIs:@"/Widget"])) {
    NSMutableDictionary *all = [self._apxCharacteristics.appearanceCharacteristicsKeyValues mutableCopy];
    all[key] = v;
    return [self setValue:all forAnnotationKey:@"/MK"];
  }
  if ([key isEqual:@"/L"]) {
    NSArray *n = flat(v);
    if (n.count != 4) return [self _apxRefuse:v key:key];
    CGPoint o = _bounds.origin;
    _start = CGPointMake([n[0] doubleValue] - o.x, [n[1] doubleValue] - o.y);
    _end = CGPointMake([n[2] doubleValue] - o.x, [n[3] doubleValue] - o.y);
    _hasLine = YES;
    [self _apxSet:key to:nil];
    return YES;
  }
  if ([key isEqual:@"/QuadPoints"]) {
    NSArray *n = flat(v);
    if (!n || n.count % 8) return [self _apxRefuse:v key:key];
    NSMutableArray *points = [NSMutableArray array];
    for (NSUInteger i = 0; i < n.count; i += 2) [points addObject:[NSValue valueWithCGPoint:CGPointMake([n[i] doubleValue] - _bounds.origin.x, [n[i + 1] doubleValue] - _bounds.origin.y)]];
    _quads = points;
    [self _apxSet:key to:nil];
    return YES;
  }
  if ([key isEqual:@"/InkList"]) {
    if (![v isKindOfClass:NSArray.class]) return [self _apxRefuse:v key:key];
    NSMutableArray *paths = [NSMutableArray array];
    CGAffineTransform down = CGAffineTransformMakeTranslation(-_bounds.origin.x, -_bounds.origin.y);
    for (id one in v) {
      UIBezierPath *p;
      if ([one isKindOfClass:UIBezierPath.class]) p = [one copy];
      else {
        NSArray *n = flat(one);
        if (!n || n.count % 2) return [self _apxRefuse:v key:key];
        p = [UIBezierPath bezierPath];
        for (NSUInteger i = 0; i < n.count; i += 2) {
          CGPoint q = CGPointMake([n[i] doubleValue], [n[i + 1] doubleValue]);
          if (i) [p addLineToPoint:q];
          else [p moveToPoint:q];
        }
      }
      [p applyTransform:down];
      [paths addObject:p];
    }
    _paths = paths;
    [self _apxSet:key to:nil];
    return YES;
  }
  if ([key isEqual:@"/Popup"] && ![v isKindOfClass:PDFAnnotation.class]) return [self _apxRefuse:v key:key];
  if ([key isEqual:@"/P"]) {
    if (![v isKindOfClass:PDFPage.class]) return [self _apxRefuse:v key:key];
    [v addAnnotation:self];
    return YES;
  }
  if ([key isEqual:@"/A"] && [v isKindOfClass:NSURL.class]) v = [[PDFActionURL alloc] initWithURL:v];
  switch (kind_of(key)) {
    case COLOR: v = ApxPDFColor(v); break;
    case RECT: {
      NSArray *n = flat(v);
      if (n.count == 4) v = [NSValue valueWithCGRect:CGRectStandardize(CGRectMake([n[0] doubleValue], [n[1] doubleValue], [n[2] doubleValue] - [n[0] doubleValue], [n[3] doubleValue] - [n[1] doubleValue]))];
      if (![v isKindOfClass:NSValue.class] || [v isKindOfClass:NSNumber.class] || strcmp([v objCType], @encode(CGRect))) return [self _apxRefuse:v key:key];
      self.bounds = [v CGRectValue];
      return YES;
    }
    case TEXT: v = [v isKindOfClass:NSString.class] ? [v copy] : nil; break;
    case NAME: v = [v isKindOfClass:NSString.class] ? ApxPDFWithSlash(v) : nil; break;
    case NUMBER: case BOOL_: v = [v isKindOfClass:NSNumber.class] ? v : nil; break;
    case DATE: {
      if ([v isKindOfClass:NSString.class]) {
        CFStringRef s = (__bridge CFStringRef)v;
        CFDataRef bytes = CFStringCreateExternalRepresentation(NULL, s, kCFStringEncodingISOLatin1, '?');
        PDFString text = {(size_t)CFDataGetLength(bytes), (uint8_t *)CFDataGetBytePtr(bytes)};
        v = CFBridgingRelease(CGPDFStringCopyDate((CGPDFStringRef)&text)) ?: v;
        CFRelease(bytes);
      } else if (![v isKindOfClass:NSDate.class]) v = nil;
      break;
    }
    case ARRAY: v = [v isKindOfClass:NSArray.class] ? [v copy] : [key isEqual:@"/LE"] && [v isKindOfClass:NSString.class] ? @[ @"/None", v ] : nil; break;
    default: if ([v conformsToProtocol:@protocol(NSCopying)] && ![v isKindOfClass:PDFAnnotation.class]) v = [v copy];
  }
  if (!v) return [self _apxRefuse:v key:key];
  if ([key isEqual:@"/DA"]) _font = nil, _fontColor = nil;
  [self _apxSet:key to:v];
  return YES;
}
- (BOOL)setBoolean:(BOOL)value forAnnotationKey:(PDFAnnotationKey)key { return [self setValue:@(value) forAnnotationKey:key]; }
- (BOOL)setRect:(CGRect)value forAnnotationKey:(PDFAnnotationKey)key { return [self setValue:[NSValue valueWithCGRect:value] forAnnotationKey:key]; }
static NSArray *points_of(UIBezierPath *path, CGPoint by) {  // of lines that are near enough
  NSMutableArray *all = [NSMutableArray array];
  __block CGPoint last = CGPointZero, first = CGPointZero;
  void (^add)(CGPoint) = ^(CGPoint p) { [all addObject:@(p.x + by.x)], [all addObject:@(p.y + by.y)]; };
  CGPathApplyWithBlock(path.CGPath, ^(const CGPathElement *e) {
    const CGPoint *p = e->points;
    int n = e->type == kCGPathElementAddCurveToPoint ? 3 : e->type == kCGPathElementAddQuadCurveToPoint ? 2 : 0;
    for (int i = 1; n && i <= 12; i++) {
      CGFloat t = i / 12., u = 1 - t;
      if (n == 2) add(CGPointMake(u * u * last.x + 2 * u * t * p[0].x + t * t * p[1].x, u * u * last.y + 2 * u * t * p[0].y + t * t * p[1].y));
      else add(CGPointMake(u * u * u * last.x + 3 * u * u * t * p[0].x + 3 * u * t * t * p[1].x + t * t * t * p[2].x, u * u * u * last.y + 3 * u * u * t * p[0].y + 3 * u * t * t * p[1].y + t * t * t * p[2].y));
    }
    if (e->type == kCGPathElementMoveToPoint) first = p[0];
    if (!n) add(e->type == kCGPathElementCloseSubpath ? first : p[0]);
    last = e->type == kCGPathElementCloseSubpath ? first : p[n ? n - 1 : 0];
  });
  return all;
}
- (id)valueForAnnotationKey:(PDFAnnotationKey)name {
  if (!name.length) return nil;
  NSString *key = ApxPDFWithSlash(name);
  CGPoint o = _bounds.origin;
  if ([key isEqual:@"/Rect"]) return [NSValue valueWithCGRect:_bounds];
  if ([key isEqual:@"/P"]) return _page;
  if ([key isEqual:@"/BS"]) return ((PDFBorder *)_values[@"/Border"]).borderKeyValues;
  if ([key isEqual:@"/L"]) return _hasLine ? @[ @(_start.x + o.x), @(_start.y + o.y), @(_end.x + o.x), @(_end.y + o.y) ] : nil;
  if ([key isEqual:@"/QuadPoints"]) {
    if (!_quads) return nil;
    NSMutableArray *all = [NSMutableArray array];
    for (NSValue *v in _quads) [all addObject:@(v.CGPointValue.x + o.x)], [all addObject:@(v.CGPointValue.y + o.y)];
    return all;
  }
  if ([key isEqual:@"/InkList"]) {
    if (!_paths) return nil;
    NSMutableArray *all = [NSMutableArray array];
    for (UIBezierPath *p in _paths) [all addObject:points_of(p, o)];
    return all;
  }
  if ([key isEqual:@"/DA"] && _font) return [self _apxLook];
  if ([key isEqual:@"/ApxLook"]) return _dict ? [ApxPDFPart part:ApxPDFGet(_dict, "AP") of:_file] : nil;
  if ([@[ @"/BG", @"/BC", @"/R", @"/AC" ] containsObject:key] || (([key isEqual:@"/CA"] || [key isEqual:@"/RC"]) && [self _apxIs:@"/Widget"])) return ((PDFAppearanceCharacteristics *)_values[@"/MK"]).appearanceCharacteristicsKeyValues[key];
  id v = _values[key];
  return [v conformsToProtocol:@protocol(NSCopying)] && ![v isKindOfClass:PDFAnnotation.class] ? [v copy] : v;
}
- (void)removeValueForAnnotationKey:(PDFAnnotationKey)name {
  NSString *key = ApxPDFWithSlash(name);
  if ([key isEqual:@"/BS"]) key = @"/Border";
  if ([key isEqual:@"/Rect"] || [key isEqual:@"/Subtype"]) return;  // there is none without them
  if ([key isEqual:@"/L"]) _hasLine = NO;
  if ([key isEqual:@"/QuadPoints"]) _quads = nil;
  if ([key isEqual:@"/InkList"]) _paths = nil;
  if ([key isEqual:@"/DA"]) _font = nil, _fontColor = nil;
  if ([key isEqual:@"/AP"]) [self _apxTouch];
  if ([key isEqual:@"/P"]) [_page removeAnnotation:self];
  if ([_values[key] respondsToSelector:@selector(_apxSetOf:)]) [_values[key] _apxSetOf:nil];
  [self _apxSet:key to:nil];
}
- (NSDictionary *)annotationKeyValues {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *k in [_values.allKeys arrayByAddingObjectsFromArray:@[ @"/Rect", @"/P", @"/L", @"/QuadPoints", @"/InkList", @"/DA" ]]) all[k] = [self valueForAnnotationKey:k];
  return all;
}

// ---- Properties of all ----
- (PDFPage *)page { return _page; }
- (void)setPage:(PDFPage *)page { _page = page; }
- (NSString *)type { return [_values[@"/Subtype"] substringFromIndex:1]; }
- (void)setType:(NSString *)type { if (type) [self setValue:type forAnnotationKey:PDFAnnotationKeySubtype]; }
- (CGRect)bounds { return _bounds; }
- (void)setBounds:(CGRect)bounds {
  CGRect was = _bounds;
  _bounds = CGRectStandardize(bounds);
  if (!_isLoading) [_changed addObject:@"/Rect"];
  CGFloat dx = _bounds.origin.x - was.origin.x, dy = _bounds.origin.y - was.origin.y;
  if (!_isLoading && (dx || dy)) {  // what is in it has moved too
    [_changed addObjectsFromArray:@[ @"/L", @"/QuadPoints", @"/InkList" ]];
    for (NSString *k in @[ @"/Vertices", @"/CL" ]) {
      if (!are_numbers(_values[k])) continue;
      NSMutableArray *moved = [NSMutableArray array];
      for (NSNumber *n in _values[k]) [moved addObject:@(n.doubleValue + (moved.count % 2 ? dy : dx))];
      _values[k] = moved;
      [_changed addObject:k];
    }
  }
  if ([self _apxIs:@"/Widget"] || [self _apxIs:@"/FreeText"]) [self _apxTouch];  // its text is not to be drawn out
  else [self _apxShow];
}
- (NSInteger)_apxFlags { return [_values[@"/F"] integerValue]; }
- (void)_apxFlag:(int)bit to:(BOOL)on {
  NSInteger f = self._apxFlags, b = (NSInteger)1 << (bit - 1);
  [self _apxSet:@"/F" to:@(on ? f | b : f & ~b)];
  [self _apxShow];
}
// 12.5.3: 1 is not known, 2 hidden, 3 printed, 6 not shown
- (BOOL)shouldDisplay { return !(self._apxFlags & (1 << 1 | 1 << 5)); }
- (void)setShouldDisplay:(BOOL)on {
  if (on) [self _apxFlag:2 to:NO];
  [self _apxFlag:6 to:!on];
}
- (BOOL)shouldPrint { return (self._apxFlags & 1 << 2) && !(self._apxFlags & 1 << 1); }
- (void)setShouldPrint:(BOOL)on { [self _apxFlag:3 to:on]; }
- (NSDate *)modificationDate { return [_values[@"/M"] isKindOfClass:NSDate.class] ? _values[@"/M"] : nil; }
- (void)setModificationDate:(NSDate *)date { [self _apxSet:@"/M" to:[date copy]]; }
- (NSString *)userName { return [self _apxIs:@"/Widget"] ? nil : _values[@"/T"]; }
- (void)setUserName:(NSString *)name { if (![self _apxIs:@"/Widget"]) [self _apxSet:@"/T" to:[name copy]]; }
- (PDFAnnotation *)popup { return _values[@"/Popup"]; }
- (void)setPopup:(PDFAnnotation *)popup { [self _apxSet:@"/Popup" to:popup]; }
- (PDFBorder *)border { return _values[@"/Border"]; }
- (void)setBorder:(PDFBorder *)border {
  if (border) [self setValue:border forAnnotationKey:PDFAnnotationKeyBorder];
  else [self removeValueForAnnotationKey:PDFAnnotationKeyBorder];
}
- (UIColor *)color { return _values[@"/C"] ?: UIColor.blackColor; }  // UNDOCUMENTED: black
- (void)setColor:(UIColor *)color { [self _apxSet:@"/C" to:[color copy]]; }
- (NSString *)contents { return _values[@"/Contents"]; }
- (void)setContents:(NSString *)contents { [self _apxSet:@"/Contents" to:[contents copy]]; }
- (PDFAction *)action { return _values[@"/A"]; }
- (void)setAction:(PDFAction *)action { [self _apxSet:@"/A" to:action]; }
- (void)setHighlighted:(BOOL)highlighted {
  if (_highlighted == highlighted) return;
  _highlighted = highlighted;
  [self _apxShow];
}
- (void)drawWithBox:(PDFDisplayBox)box inContext:(CGContextRef)context {
  if (!context) return;
  PDFStream *look = _isTouched ? NULL : [self _apxLookOf:self._apxState];
  if (look) {
    pthread_mutex_lock(&_file->lock);
    ApxPDFDrawForm(context, _file, look, _bounds);
    pthread_mutex_unlock(&_file->lock);
  } else if (_isTouched || !self._apxHasLook) [self _apxDraw:context];  // a button whose state has no look is not drawn
  if (_highlighted) {
    CGContextSetGrayFillColor(context, 0, .25);
    CGContextFillRect(context, _bounds);
  }
}

// ---- Text ----
// 12.7.3.3: `/Helv 12 Tf 0 0 1 rg`
- (void)_apxReadLook {
  if (_font) return;
  double n[8] = {0};
  int count = 0;
  NSString *name;
  CGFloat size = 12;
  UIColor *color;
  for (NSString *w in [_values[@"/DA"] componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
    if (!w.length) continue;
    if ([w hasPrefix:@"/"]) name = [w substringFromIndex:1];
    else if ([w isEqual:@"Tf"]) size = count ? n[count - 1] : 12, count = 0;
    else if ([w isEqual:@"g"] || [w isEqual:@"rg"] || [w isEqual:@"k"]) {
      int want = [w isEqual:@"g"] ? 1 : [w isEqual:@"rg"] ? 3 : 4;
      NSMutableArray *a = [NSMutableArray array];
      for (int i = count - want; i >= 0 && i < count; i++) [a addObject:@(n[i])];
      if ((int)a.count == want) color = ApxPDFColor(a);
      count = 0;
    } else if (count < 8) n[count++] = w.doubleValue;
  }
  if (!(size > 0)) {  // as large as fits
    BOOL oneLine = !self.isMultiline && !self.isListChoice;
    size = fmin(fmax((_bounds.size.height - 4) / 1.2, 4), oneLine ? 72 : 12);
  }
  NSDictionary *brief = @{@"Helv" : @"Helvetica", @"HeBo" : @"Helvetica-Bold", @"HeOb" : @"Helvetica-Oblique", @"HeBO" : @"Helvetica-BoldOblique", @"TiRo" : @"Times-Roman", @"TiBo" : @"Times-Bold", @"TiIt" : @"Times-Italic", @"Cour" : @"Courier", @"CoBo" : @"Courier-Bold"};
  NSString *full = name ? brief[name] : nil;
  if (name && !full && _file) {
    PDFDict *form = ApxPDFDictOf(ApxPDFGet((PDFDict *)CGPDFDocumentGetCatalog((__bridge CGPDFDocumentRef)_file), "AcroForm"));
    PDFDict *fonts = ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(form, "DR")), "Font"));
    full = [ApxPDFSlashed(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(fonts, name.UTF8String)), "BaseFont")) substringFromIndex:1];
    if (full.length > 7 && [full characterAtIndex:6] == '+') full = [full substringFromIndex:7];
  }
  _font = [UIFont fontWithName:full ?: name ?: @"Helvetica" size:size] ?: [UIFont fontWithName:@"Helvetica" size:size] ?: [UIFont systemFontOfSize:size];
  _fontColor = color ?: UIColor.blackColor;
}
- (NSString *)_apxLook {
  [self _apxReadLook];
  NSMutableString *s = [NSMutableString stringWithFormat:@"/%@ %g Tf", [_font.fontName stringByReplacingOccurrencesOfString:@" " withString:@""], _font.pointSize];
  NSArray *n = ApxPDFNumbersOf(_fontColor);
  if (n.count) [s appendFormat:@" %g %g %g rg", [n[0] doubleValue], [n[1] doubleValue], [n[2] doubleValue]];
  return s;
}
- (UIFont *)font { [self _apxReadLook]; return _font; }
- (void)setFont:(UIFont *)font {
  [self _apxReadLook];
  _font = [font copy];
  if (font) [self _apxSet:@"/DA" to:self._apxLook];
  else [self _apxSet:@"/DA" to:nil];
}
- (UIColor *)fontColor { [self _apxReadLook]; return _fontColor; }
- (void)setFontColor:(UIColor *)color {
  [self _apxReadLook];
  _fontColor = [color copy] ?: UIColor.blackColor;
  [self _apxSet:@"/DA" to:self._apxLook];
}
- (NSTextAlignment)alignment {
  switch ([_values[@"/Q"] intValue]) {
    case 1: return NSTextAlignmentCenter;
    case 2: return NSTextAlignmentRight;
    default: return NSTextAlignmentLeft;
  }
}
- (void)setAlignment:(NSTextAlignment)a { [self _apxSet:@"/Q" to:@(a == NSTextAlignmentCenter ? 1 : a == NSTextAlignmentRight ? 2 : 0)]; }

// ---- Shapes ----
- (UIColor *)interiorColor { return _values[@"/IC"]; }
- (void)setInteriorColor:(UIColor *)color { [self _apxSet:@"/IC" to:[color copy]]; }
- (CGPoint)startPoint { return _start; }
- (void)setStartPoint:(CGPoint)p { _start = p, _hasLine = YES; [self _apxSet:@"/L" to:nil]; }
- (CGPoint)endPoint { return _end; }
- (void)setEndPoint:(CGPoint)p { _end = p, _hasLine = YES; [self _apxSet:@"/L" to:nil]; }
static NSArray *styles(void) { return @[ @"/None", @"/Square", @"/Circle", @"/Diamond", @"/OpenArrow", @"/ClosedArrow" ]; }
+ (PDFLineStyle)lineStyleFromName:(NSString *)name {
  NSUInteger i = name ? [styles() indexOfObject:ApxPDFWithSlash(name)] : NSNotFound;
  return i == NSNotFound ? kPDFLineStyleNone : (PDFLineStyle)i;
}
+ (NSString *)nameForLineStyle:(PDFLineStyle)style { return [styles()[style > 0 && style <= kPDFLineStyleClosedArrow ? (NSUInteger)style : 0] substringFromIndex:1]; }
- (PDFLineStyle)_apxStyle:(NSUInteger)end {
  NSArray *a = _values[@"/LE"];
  return end < a.count && [a[end] isKindOfClass:NSString.class] ? [PDFAnnotation lineStyleFromName:a[end]] : kPDFLineStyleNone;
}
- (void)_apxStyles:(PDFLineStyle)a :(PDFLineStyle)b { [self _apxSet:@"/LE" to:@[ ApxPDFWithSlash([PDFAnnotation nameForLineStyle:a]), ApxPDFWithSlash([PDFAnnotation nameForLineStyle:b]) ]]; }
- (PDFLineStyle)startLineStyle { return [self _apxStyle:0]; }
- (void)setStartLineStyle:(PDFLineStyle)s { [self _apxStyles:s :self.endLineStyle]; }
- (PDFLineStyle)endLineStyle { return [self _apxStyle:1]; }
- (void)setEndLineStyle:(PDFLineStyle)s { [self _apxStyles:self.startLineStyle :s]; }
static NSArray *icons(void) { return @[ @"/Comment", @"/Key", @"/Note", @"/Help", @"/NewParagraph", @"/Paragraph", @"/Insert" ]; }
- (PDFTextAnnotationIconType)iconType {
  NSUInteger i = _values[@"/Name"] ? [icons() indexOfObject:_values[@"/Name"]] : NSNotFound;
  return i == NSNotFound ? kPDFTextAnnotationIconNote : (PDFTextAnnotationIconType)i;  // 12.5.6.4: a note, if it is not said
}
- (void)setIconType:(PDFTextAnnotationIconType)type { if (type >= 0 && type <= kPDFTextAnnotationIconInsert) [self _apxSet:@"/Name" to:icons()[(NSUInteger)type]]; }
- (NSArray<NSValue *> *)quadrilateralPoints { return _quads; }
- (void)setQuadrilateralPoints:(NSArray<NSValue *> *)points {
  _quads = [points copy];
  [self _apxSet:@"/QuadPoints" to:nil];
}
- (PDFMarkupType)markupType {
  return [self _apxIs:@"/StrikeOut"] ? kPDFMarkupTypeStrikeOut : [self _apxIs:@"/Underline"] ? kPDFMarkupTypeUnderline : [self _apxIs:@"/Redact"] ? kPDFMarkupTypeRedact : kPDFMarkupTypeHighlight;
}
- (void)setMarkupType:(PDFMarkupType)type {
  if (type >= 0 && type <= kPDFMarkupTypeRedact) [self _apxSet:@"/Subtype" to:@[ @"/Highlight", @"/StrikeOut", @"/Underline", @"/Redact" ][(NSUInteger)type]];
}
- (NSArray<UIBezierPath *> *)paths { return [_paths copy]; }
- (void)addBezierPath:(UIBezierPath *)path {
  if (!path) return;
  if (!_paths) _paths = [NSMutableArray array];
  [_paths addObject:path];
  [self _apxSet:@"/InkList" to:nil];
}
- (void)removeBezierPath:(UIBezierPath *)path {
  [_paths removeObject:path];
  [self _apxSet:@"/InkList" to:nil];
}
- (NSString *)stampName { return [self _apxIs:@"/Stamp"] ? [_values[@"/Name"] substringFromIndex:1] ?: @"Default" : nil; }
- (void)setStampName:(NSString *)name { [self _apxSet:@"/Name" to:name ? ApxPDFWithSlash(name) : nil]; }
- (BOOL)isOpen { return [_values[@"/Open"] boolValue]; }
- (void)setOpen:(BOOL)open { [self _apxSet:@"/Open" to:@(open)]; [self _apxShow]; }
- (PDFDestination *)destination {
  PDFActionGoTo *go = _values[@"/A"];
  return _values[@"/Dest"] ?: [go isKindOfClass:PDFActionGoTo.class] ? go.destination : nil;
}
- (void)setDestination:(PDFDestination *)to {
  [self _apxSet:@"/Dest" to:nil];
  [self _apxSet:@"/A" to:to ? [[PDFActionGoTo alloc] initWithDestination:to] : nil];
}
- (NSURL *)URL {
  PDFActionURL *go = _values[@"/A"];
  return [go isKindOfClass:PDFActionURL.class] ? go.URL : nil;
}
- (void)setURL:(NSURL *)url {
  [self _apxSet:@"/Dest" to:nil];
  [self _apxSet:@"/A" to:url ? [[PDFActionURL alloc] initWithURL:url] : nil];
}

// ---- Widgets (12.7.4) ----
- (NSInteger)_apxFieldFlags { return [_values[@"/Ff"] integerValue]; }
- (BOOL)_apxField:(int)bit of:(NSString *)type { return (!type || [_values[@"/FT"] isEqual:type]) && (self._apxFieldFlags >> (bit - 1) & 1); }
- (void)_apxField:(int)bit to:(BOOL)on {
  NSInteger f = self._apxFieldFlags, b = (NSInteger)1 << (bit - 1);
  [self _apxSet:@"/Ff" to:@(on ? f | b : f & ~b)];
}
- (PDFAnnotationWidgetSubtype)widgetFieldType { return _values[@"/FT"] ?: @""; }
- (void)setWidgetFieldType:(PDFAnnotationWidgetSubtype)type { [self _apxSet:@"/FT" to:type.length ? ApxPDFWithSlash(type) : nil]; }
- (PDFWidgetControlType)widgetControlType {
  if (![_values[@"/FT"] isEqual:@"/Btn"]) return kPDFWidgetUnknownControl;
  return [self _apxField:17 of:nil] ? kPDFWidgetPushButtonControl : [self _apxField:16 of:nil] ? kPDFWidgetRadioButtonControl : kPDFWidgetCheckBoxControl;
}
- (void)setWidgetControlType:(PDFWidgetControlType)type {
  [self _apxField:17 to:type == kPDFWidgetPushButtonControl];
  [self _apxField:16 to:type == kPDFWidgetRadioButtonControl];
}
- (BOOL)isMultiline { return [self _apxField:13 of:@"/Tx"]; }
- (void)setMultiline:(BOOL)on { [self _apxField:13 to:on]; }
- (BOOL)isPasswordField { return [self _apxField:14 of:@"/Tx"]; }
- (BOOL)hasComb { return [self _apxField:25 of:@"/Tx"]; }
- (void)setComb:(BOOL)on { [self _apxField:25 to:on]; }
- (NSInteger)maximumLength { return [_values[@"/MaxLen"] integerValue]; }
- (void)setMaximumLength:(NSInteger)n { [self _apxSet:@"/MaxLen" to:n > 0 ? @(n) : nil]; }
static NSString *plain(id v) {
  if ([v isKindOfClass:NSArray.class]) v = [v firstObject];
  return [v isKindOfClass:NSString.class] ? v : nil;
}
- (NSString *)_apxTextOf:(NSString *)key {
  NSString *s = plain(_values[key]);
  return [_values[@"/FT"] isEqual:@"/Btn"] && [s hasPrefix:@"/"] ? [s substringFromIndex:1] : s;
}
- (NSString *)widgetStringValue { return [self _apxTextOf:@"/V"]; }
- (void)setWidgetStringValue:(NSString *)value {
  if ([_values[@"/FT"] isEqual:@"/Btn"] && value) {
    [self _apxShowState:[value isEqual:_state] ? _state : @"Off"];
    [self _apxPlain:@"/V" to:ApxPDFWithSlash(value)];
  } else {
    [self _apxSet:@"/V" to:[value copy]];
    for (PDFAnnotation *a in self._apxOthersOfField) [a _apxSet:@"/V" to:[value copy]];
  }
}
// 12.7.3.1: a field can be in several places, which have one value. Those of a file have it from what is above them.
- (NSArray<PDFAnnotation *> *)_apxOthersOfField {
  NSString *name = _values[@"/T"];
  PDFDocument *d = _page.document;
  if (!d || !name.length) return nil;
  BOOL isShared;
  {
    LOCKED(_file);
    PDFArray *kids = ApxPDFArrayOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(_dict, "Parent")), "Kids"));
    isShared = kids && kids->count > 1;
  }
  NSMutableArray *all = [NSMutableArray array];
  for (PDFPage *p in isShared ? d._apxAllPages : d._apxMadePages)
    for (PDFAnnotation *a in isShared ? p.annotations : p._apxLoadedAnnotations)
      if (a != self && [a _apxIs:@"/Widget"] && [a->_values[@"/T"] isEqual:name] && [a->_values[@"/FT"] isEqual:_values[@"/FT"]]) [all addObject:a];
  return all;
}
- (void)_apxPlain:(NSString *)key to:(id)value {  // without another look
  _values[key] = value;
  [_changed addObject:key];
  [self _apxShow];
}
- (NSString *)widgetDefaultStringValue { return [self _apxTextOf:@"/DV"]; }
- (void)setWidgetDefaultStringValue:(NSString *)value { [self _apxSet:@"/DV" to:[_values[@"/FT"] isEqual:@"/Btn"] && value ? ApxPDFWithSlash(value) : [value copy]]; }
- (void)_apxReset {
  NSString *to = self.widgetDefaultStringValue;
  if ([_values[@"/FT"] isEqual:@"/Btn"]) {
    if (self.widgetControlType != kPDFWidgetPushButtonControl) self.buttonWidgetState = to && [to isEqual:_state] ? kPDFWidgetOnState : kPDFWidgetOffState;
  } else if (![_values[@"/FT"] isEqual:@"/Sig"]) self.widgetStringValue = to;
}
- (BOOL)allowsToggleToOff { return ![self _apxField:15 of:nil]; }
- (void)setAllowsToggleToOff:(BOOL)on { [self _apxField:15 to:!on]; }
- (BOOL)radiosInUnison { return [self _apxField:26 of:@"/Btn"]; }
- (void)setRadiosInUnison:(BOOL)on { [self _apxField:26 to:on]; }
- (BOOL)isReadOnly { return [self _apxField:1 of:nil]; }
- (void)setReadOnly:(BOOL)on { [self _apxField:1 to:on]; }
- (BOOL)isListChoice { return [_values[@"/FT"] isEqual:@"/Ch"] && ![self _apxField:18 of:nil]; }
- (void)setListChoice:(BOOL)on { [self _apxField:18 to:!on]; }
// /Opt: what is shown, or a pair of what is meant and what is shown
- (NSArray<NSString *> *)_apxOptions:(NSUInteger)which {
  NSArray *options = _values[@"/Opt"];
  if (!options) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (id o in options) {
    id s = [o isKindOfClass:NSArray.class] ? (which < [o count] ? o[which] : [o firstObject]) : o;
    [all addObject:[s isKindOfClass:NSString.class] ? s : @""];
  }
  return all;
}
- (void)_apxOptions:(NSArray *)values shown:(NSArray *)choices {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < MAX(values.count, choices.count); i++) {
    NSString *v = i < values.count ? values[i] : choices[i], *c = i < choices.count ? choices[i] : v;
    [all addObject:[v isEqual:c] ? c : @[ v, c ]];
  }
  [self _apxSet:@"/Opt" to:values || choices ? all : nil];
}
- (NSArray<NSString *> *)choices { return [self _apxOptions:1]; }
- (void)setChoices:(NSArray<NSString *> *)choices {
  NSArray *values = self.values;
  [self _apxOptions:choices && values.count == choices.count && ![values isEqual:self.choices] ? values : nil shown:choices];
}
- (NSArray<NSString *> *)values { return [self _apxOptions:0]; }
- (void)setValues:(NSArray<NSString *> *)values { [self _apxOptions:values shown:self.choices]; }
- (NSString *)_apxShownValue {
  NSString *v = self.widgetStringValue;
  if (!v || ![_values[@"/FT"] isEqual:@"/Ch"]) return v;
  NSUInteger i = [self.values indexOfObject:v];
  return i == NSNotFound || !self.values ? v : self.choices[i];
}
- (NSString *)_apxState { return [_values[@"/AS"] substringFromIndex:1]; }
- (void)_apxShowState:(NSString *)state {
  _values[@"/AS"] = ApxPDFWithSlash(state);
  [_changed addObject:@"/AS"];
  if (_dict && ![state isEqual:@"Off"] && ![self _apxLookOf:state]) [self _apxTouch];
  [self _apxShow];
}
- (PDFWidgetCellState)buttonWidgetState {
  NSString *s = self._apxState ?: self.widgetStringValue;
  return s && ![s isEqual:@"Off"] && [s isEqual:_state] ? kPDFWidgetOnState : kPDFWidgetOffState;
}
- (void)setButtonWidgetState:(PDFWidgetCellState)state {
  NSString *s = state == kPDFWidgetOnState ? _state : @"Off";  // UNDOCUMENTED: the format has none between the two
  [self _apxShowState:s];
  [self _apxPlain:@"/V" to:ApxPDFWithSlash(s)];
}
- (NSString *)buttonWidgetStateString { return _state; }
- (void)setButtonWidgetStateString:(NSString *)name {
  if (!name.length) return;
  BOOL on = self.buttonWidgetState == kPDFWidgetOnState;
  _state = [name hasPrefix:@"/"] ? [name substringFromIndex:1] : [name copy];
  [self _apxTouch];  // the looks go by that name
  if (on) self.buttonWidgetState = kPDFWidgetOnState;
}
- (NSString *)fieldName { return [self _apxIs:@"/Widget"] ? _values[@"/T"] : nil; }
- (void)setFieldName:(NSString *)name { if ([self _apxIs:@"/Widget"]) [self _apxSet:@"/T" to:[name copy]]; }
- (NSString *)caption { return ((PDFAppearanceCharacteristics *)_values[@"/MK"]).caption; }
- (void)setCaption:(NSString *)caption { [self setValue:caption ?: (id)NSNull.null forAnnotationKey:PDFAnnotationKeyWidgetCaption]; if (!caption) self._apxCharacteristics.caption = nil; }
- (UIColor *)backgroundColor { return ((PDFAppearanceCharacteristics *)_values[@"/MK"]).backgroundColor; }
- (void)setBackgroundColor:(UIColor *)color {
  self._apxCharacteristics.backgroundColor = color;
  [self _apxSet:@"/MK" to:_values[@"/MK"]];
}
- (BOOL)isActivatableTextField { return [self _apxIs:@"/Widget" field:@"/Tx"] && !self.isReadOnly; }

// ---- For a file ----
static NSDate *as_date(id v) { return [v isKindOfClass:NSDate.class] ? v : nil; }
static id written(id v, NSString *key, int depth) {
  if (depth > 16) return NSNull.null;
  if ([v isKindOfClass:UIColor.class]) return ApxPDFNumbersOf(v);
  if (as_date(v)) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"'D:'yyyyMMddHHmmss'Z'";
    return [[f stringFromDate:v] dataUsingEncoding:NSASCIIStringEncoding];
  }
  if ([v isKindOfClass:NSString.class]) {
    BOOL isName = kind_of(key) == NAME || [key isEqual:@"/LE"] || kind_of(key) == ANY;
    return isName && [v hasPrefix:@"/"] && [v length] > 1 && ![v containsString:@" "] ? [ApxPDFWord word:[v substringFromIndex:1]] : v;
  }
  if ([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSData.class]) return v;
  if ([v isKindOfClass:NSArray.class]) {
    NSMutableArray *a = [NSMutableArray array];
    for (id x in v) [a addObject:written(x, key, depth + 1) ?: NSNull.null];
    return a;
  }
  if ([v isKindOfClass:NSDictionary.class]) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (id k in v) if ([k isKindOfClass:NSString.class] && [k length]) d[[k hasPrefix:@"/"] ? [k substringFromIndex:1] : k] = written([v objectForKey:k], ApxPDFWithSlash(k), depth + 1);
    return d;
  }
  return nil;
}
- (id)_apxWritten:(NSString *)key {
  const char *name = key.UTF8String + 1;
  LOCKED(_file);
  if (_dict && ![_changed containsObject:key]) {
    const PDFObject *o = [field_keys() containsObject:key] && [self _apxIs:@"/Widget"] ? inherited(_dict, name) : ApxPDFGet(_dict, name);
    if (o->type != kCGPDFObjectTypeNull) return [ApxPDFPart part:o of:_file];
  }
  return written([self valueForAnnotationKey:key], key, 0);
}
- (NSDictionary *)_apxOwnValues {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  BOOL isWidget = [self _apxIs:@"/Widget"];
  for (NSString *k in [_values.allKeys arrayByAddingObjectsFromArray:@[ @"/L", @"/QuadPoints", @"/InkList" ]]) {
    if ([@[ @"/P", @"/Parent", @"/Popup", @"/AP", @"/A", @"/Dest", @"/Border", @"/MK", @"/Kids", @"/StructParent", @"/IRT" ] containsObject:k] || (isWidget && [field_keys() containsObject:k])) continue;
    all[[k substringFromIndex:1]] = [self _apxWritten:k];
  }
  all[@"Type"] = [ApxPDFWord word:@"Annot"];
  all[@"Rect"] = ApxPDFRectValue(_bounds);
  PDFBorder *border = _values[@"/Border"];
  if (border) {
    all[@"BS"] = written(border.borderKeyValues, @"/BS", 0);
    if (!(border.lineWidth > 0)) all[@"Border"] = @[ @0, @0, @0 ];  // for those that know only this
  }
  NSDictionary *look = written(((PDFAppearanceCharacteristics *)_values[@"/MK"]).appearanceCharacteristicsKeyValues, @"/MK", 0);
  if (look.count) {
    NSMutableDictionary *mk = [look mutableCopy];
    for (NSString *k in @[ @"CA", @"RC", @"AC" ]) if ([mk[k] isKindOfClass:ApxPDFWord.class]) mk[k] = [@"/" stringByAppendingString:((ApxPDFWord *)mk[k])->text];
    all[@"MK"] = mk;
  }
  if ([self _apxIs:@"/FreeText"] && !all[@"DA"]) all[@"DA"] = self._apxLook;
  if (_values[@"/AA"] == nil && _dict && ApxPDFDictOf(ApxPDFGet(_dict, "AA")) && ![_changed containsObject:@"/AA"]) all[@"AA"] = [ApxPDFPart part:ApxPDFGet(_dict, "AA") of:_file];
  return all;
}
- (NSDictionary *)_apxFieldValues {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *k in field_keys()) if (_values[k] && ![k isEqual:@"/T"]) all[[k substringFromIndex:1]] = [self _apxWritten:k];
  if ([@[ @"/Tx", @"/Ch" ] containsObject:_values[@"/FT"] ?: @""] && !all[@"DA"]) all[@"DA"] = self._apxLook;
  // Text that begins with a slash is still text
  if (![_values[@"/FT"] isEqual:@"/Btn"]) for (NSString *k in @[ @"V", @"DV" ]) if ([all[k] isKindOfClass:ApxPDFWord.class]) all[k] = [@"/" stringByAppendingString:((ApxPDFWord *)all[k])->text];
  return all;
}
@end

// The methods are above. This is for the metadata: class_getProperty finds a category's properties only where the category is implemented.
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation PDFAnnotation (PDFAnnotationUtilities)
@end
