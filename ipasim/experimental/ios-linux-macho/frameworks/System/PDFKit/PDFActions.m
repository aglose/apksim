// Where to go and what to do (ISO 32000-1, 12.3.2 and 12.6), and the outline (12.3.3)
#import "PDFKit_Private.h"
#include <float.h>

const CGFloat kPDFDestinationUnspecifiedValue = FLT_MAX;  // UNDOCUMENTED: the number

@implementation PDFDestination {
  __weak PDFPage *_page;
}
- (instancetype)initWithPage:(PDFPage *)page atPoint:(CGPoint)point {
  self = [super init];
  _page = page;
  _point = point;
  _zoom = kPDFDestinationUnspecifiedValue;
  return self;
}
- (instancetype)init { return [self initWithPage:(PDFPage *_Nonnull)nil atPoint:CGPointZero]; }
- (PDFPage *)page { return _page; }
- (id)copyWithZone:(NSZone *)zone {
  PDFDestination *d = [[self.class alloc] initWithPage:_page atPoint:_point];
  d.zoom = _zoom;
  return d;
}
- (NSString *)description { return [NSString stringWithFormat:@"%@ page %@ at %@", super.description, _page.label, NSStringFromCGPoint(_point)]; }
- (NSComparisonResult)compare:(PDFDestination *)o {
  PDFPage *a = _page, *b = o.page;
  if (!b || a.document != b.document) [NSException raise:NSInvalidArgumentException format:@"-[PDFDestination compare:]: %@ is of no page or of another document", o];
  if (a != b) {
    NSUInteger i = a.document ? [a.document indexForPage:a] : 0, j = b.document ? [b.document indexForPage:b] : 0;
    return i < j ? NSOrderedAscending : i > j ? NSOrderedDescending : NSOrderedSame;
  }
  // From the top of a page down, whatever `x` is. What is unspecified is the top.
  CGFloat top = CGRectGetMaxY([a boundsForBox:kPDFDisplayBoxCropBox]), none = kPDFDestinationUnspecifiedValue;
  CGFloat y0 = _point.y == none ? top : _point.y, y1 = o.point.y == none ? top : o.point.y;
  return y0 > y1 ? NSOrderedAscending : y0 < y1 ? NSOrderedDescending : NSOrderedSame;
}
- (PDFDestination *)_apxOn:(PDFPage * (^)(PDFPage *))pages {
  PDFDestination *d = [self copy];
  d->_page = pages(_page);
  return d;
}
+ (PDFDestination *)_apxFrom:(const PDFObject *)o document:(PDFDocument *)document {
  ApxCGPDFDocument *file = document._apxFile;
  PDFArray *a = ApxPDFDestination(file, o);
  size_t n = a ? ApxPDFPageNumber(file, ApxPDFAt(a, 0)) : 0;
  CGPDFPageRef ref = n ? CGPDFDocumentGetPage((__bridge CGPDFDocumentRef)file, n) : NULL;
  PDFPage *page = ref ? [document _apxPageOf:((__bridge ApxCGPDFPage *)(void *)ref)->dict] : nil;
  if (!page) return nil;
  const char *kind = ApxPDFNameOf(ApxPDFAt(a, 1)) ?: "Fit";
  CGFloat none = kPDFDestinationUnspecifiedValue;
#define PART(i) ApxPDFNumber(ApxPDFAt(a, i), none)
  CGPoint p = CGPointMake(none, none);
  CGFloat zoom = none;
  if (!strcmp(kind, "XYZ")) p = CGPointMake(PART(2), PART(3)), zoom = PART(4);
  else if (!strcmp(kind, "FitH") || !strcmp(kind, "FitBH")) p.y = PART(2);
  else if (!strcmp(kind, "FitV") || !strcmp(kind, "FitBV")) p.x = PART(2);
  else if (!strcmp(kind, "FitR")) p = CGPointMake(PART(2), PART(5));
  PDFDestination *d = [[PDFDestination alloc] initWithPage:page atPoint:p];
  if (zoom > 0) d.zoom = zoom;  // 0: as it is
  return d;
}
- (NSArray *)_apxValueWithPages:(NSMapTable *)numbers {
  NSNumber *n = _page ? [numbers objectForKey:_page] : nil;
  if (!n) return nil;
  id (^part)(CGFloat) = ^id(CGFloat v) { return v == kPDFDestinationUnspecifiedValue ? NSNull.null : @(v); };
  return @[ [ApxPDFLink to:n.intValue], [ApxPDFWord word:@"XYZ"], part(_point.x), part(_point.y), part(_zoom) ];
}
@end

// ---- Actions ----
@implementation PDFAction
- (id)copyWithZone:(NSZone *)zone { return [self.class new]; }
- (NSString *)type { return @""; }
- (PDFAction *)_apxOn:(PDFPage * (^)(PDFPage *))pages { return [self copy]; }
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers { return nil; }
static NSURL *url_of(NSString *s) {
  if (!s.length) return nil;
  return [NSURL URLWithString:s] ?: [NSURL URLWithString:[s stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLFragmentAllowedCharacterSet] ?: @""];
}
static NSString *const NAMES[] = {nil, @"NextPage", @"PrevPage", @"FirstPage", @"LastPage", @"GoBack", @"GoForward", @"GoToPage", @"Find", @"Print", @"ZoomIn", @"ZoomOut"};  // the first four are the format's
+ (PDFAction *)_apxFrom:(PDFDict *)dict document:(PDFDocument *)document {
  const char *does = ApxPDFNameOf(ApxPDFGet(dict, "S")) ?: "";
  if (!strcmp(does, "GoTo")) {
    PDFDestination *to = [PDFDestination _apxFrom:ApxPDFGet(dict, "D") document:document];
    return to ? [[PDFActionGoTo alloc] initWithDestination:to] : nil;
  }
  if (!strcmp(does, "URI")) {
    NSURL *url = url_of(ApxPDFString(ApxPDFGet(dict, "URI")));
    return url ? [[PDFActionURL alloc] initWithURL:url] : nil;
  }
  if (!strcmp(does, "Named")) {
    NSString *name = [ApxPDFSlashed(ApxPDFGet(dict, "N")) substringFromIndex:1];
    for (NSInteger i = 1; i <= kPDFActionNamedZoomOut; i++) if ([name isEqual:NAMES[i]]) return [(PDFActionNamed *)[PDFActionNamed alloc] initWithName:i];
    return [(PDFActionNamed *)[PDFActionNamed alloc] initWithName:kPDFActionNamedNone];
  }
  if (!strcmp(does, "GoToR")) {
    const PDFObject *file = ApxPDFGet(dict, "F");
    NSString *path = ApxPDFString(file) ?: ApxPDFString(ApxPDFGet(ApxPDFDictOf(file), "UF")) ?: ApxPDFString(ApxPDFGet(ApxPDFDictOf(file), "F"));
    if (!path) return nil;
    PDFArray *to = ApxPDFArrayOf(ApxPDFGet(dict, "D"));
    BOOL placed = to && !strcmp(ApxPDFNameOf(ApxPDFAt(to, 1)) ?: "", "XYZ");
    CGFloat none = kPDFDestinationUnspecifiedValue;
    CGPoint p = placed ? CGPointMake(ApxPDFNumber(ApxPDFAt(to, 2), none), ApxPDFNumber(ApxPDFAt(to, 3), none)) : CGPointMake(none, none);
    NSURL *url = [NSURL fileURLWithPath:path relativeToURL:document.documentURL.URLByDeletingLastPathComponent];
    return [[PDFActionRemoteGoTo alloc] initWithPageIndex:to ? (NSUInteger)fmax(0, ApxPDFNumber(ApxPDFAt(to, 0), 0)) : 0 atPoint:p fileURL:url];
  }
  if (!strcmp(does, "ResetForm")) {
    PDFActionResetForm *reset = [PDFActionResetForm new];
    PDFArray *fields = ApxPDFArrayOf(ApxPDFGet(dict, "Fields"));
    NSMutableArray *names = fields ? [NSMutableArray array] : nil;
    for (size_t i = 0; fields && i < fields->count; i++) {
      NSString *name = ApxPDFString(ApxPDFAt(fields, i)) ?: ApxPDFString(ApxPDFGet(ApxPDFDictOf(ApxPDFAt(fields, i)), "T"));
      if (name) [names addObject:name];
    }
    reset.fields = names;
    reset.fieldsIncludedAreCleared = !((int)ApxPDFNumber(ApxPDFGet(dict, "Flags"), 0) & 1);
    return reset;
  }
  if (*does) apx_gap([NSString stringWithFormat:@"PDFKit: the action %s of a file", does].UTF8String);
  return nil;
}
@end
@implementation PDFActionGoTo
- (instancetype)initWithDestination:(PDFDestination *)destination { self = [super init]; _destination = destination; return self; }
- (instancetype)init { return [self initWithDestination:[PDFDestination new]]; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithDestination:[_destination copy]]; }
- (NSString *)type { return @"GoTo"; }
- (PDFAction *)_apxOn:(PDFPage * (^)(PDFPage *))pages { return [[self.class alloc] initWithDestination:[_destination _apxOn:pages]]; }
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers {
  NSArray *to = [_destination _apxValueWithPages:numbers];
  return to ? @{@"S" : [ApxPDFWord word:@"GoTo"], @"D" : to} : nil;
}
@end
@implementation PDFActionNamed
- (instancetype)initWithName:(PDFActionNamedName)name { self = [super init]; _name = name; return self; }
- (instancetype)init { return [self initWithName:kPDFActionNamedNone]; }
- (id)copyWithZone:(NSZone *)zone { return [(PDFActionNamed *)[self.class alloc] initWithName:_name]; }
- (NSString *)type { return @"Named"; }
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers {
  return _name > 0 && _name <= kPDFActionNamedZoomOut ? @{@"S" : [ApxPDFWord word:@"Named"], @"N" : [ApxPDFWord word:NAMES[_name]]} : nil;
}
@end
@implementation PDFActionRemoteGoTo
- (instancetype)initWithPageIndex:(NSUInteger)pageIndex atPoint:(CGPoint)point fileURL:(NSURL *)url {
  self = [super init];
  _pageIndex = pageIndex;
  _point = point;
  _URL = [url copy];
  return self;
}
- (instancetype)init { return [self initWithPageIndex:0 atPoint:CGPointZero fileURL:(NSURL *_Nonnull)nil]; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithPageIndex:_pageIndex atPoint:_point fileURL:_URL]; }
- (NSString *)type { return @"GoToR"; }
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers {
  id (^part)(CGFloat) = ^id(CGFloat v) { return v == kPDFDestinationUnspecifiedValue ? NSNull.null : @(v); };
  return @{@"S" : [ApxPDFWord word:@"GoToR"], @"F" : _URL.relativePath ?: @"", @"D" : @[ @(_pageIndex), [ApxPDFWord word:@"XYZ"], part(_point.x), part(_point.y), NSNull.null ]};
}
@end
@implementation PDFActionResetForm
- (instancetype)init { self = [super init]; _fieldsIncludedAreCleared = YES; return self; }  // UNDOCUMENTED
- (id)copyWithZone:(NSZone *)zone {
  PDFActionResetForm *a = [self.class new];
  a.fields = _fields;
  a.fieldsIncludedAreCleared = _fieldsIncludedAreCleared;
  return a;
}
- (NSString *)type { return @"ResetForm"; }
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers {
  NSMutableDictionary *d = [@{@"S" : [ApxPDFWord word:@"ResetForm"], @"Flags" : @(!_fieldsIncludedAreCleared)} mutableCopy];
  d[@"Fields"] = _fields;
  return d;
}
@end
@implementation PDFActionURL
- (instancetype)initWithURL:(NSURL *)url { self = [super init]; _URL = [url copy]; return self; }
- (instancetype)init { return [self initWithURL:(NSURL *_Nonnull)nil]; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithURL:_URL]; }
- (NSString *)type { return @"URL"; }  // UNDOCUMENTED: the format calls it URI
- (NSDictionary *)_apxValueWithPages:(NSMapTable *)numbers { return _URL ? @{@"S" : [ApxPDFWord word:@"URI"], @"URI" : _URL.absoluteString} : nil; }
@end

// ---- The outline ----
@implementation PDFOutline {
  __weak PDFDocument *_document;
  __weak PDFOutline *_parent;
  NSMutableArray<PDFOutline *> *_children;
  PDFAction *_action;
  BOOL _open;
}
- (instancetype)init {
  self = [super init];
  _children = [NSMutableArray array];
  return self;
}
- (instancetype)_apxInitWith:(PDFDict *)dict document:(PDFDocument *)document depth:(int)depth left:(int *)left {
  self = [self init];
  _document = document;
  _label = [ApxPDFString(ApxPDFGet(dict, "Title")) copy];
  _open = ApxPDFNumber(ApxPDFGet(dict, "Count"), 0) > 0;
  PDFDict *action = ApxPDFDictOf(ApxPDFGet(dict, "A"));
  if (action) _action = [PDFAction _apxFrom:action document:document];
  else if (ApxPDFGet(dict, "Dest")->type != kCGPDFObjectTypeNull) self.destination = [PDFDestination _apxFrom:ApxPDFGet(dict, "Dest") document:document];
  // Lines can lead back to one another
  for (PDFDict *l = ApxPDFDictOf(ApxPDFGet(dict, "First")); l && depth < 32 && --*left > 0; l = ApxPDFDictOf(ApxPDFGet(l, "Next"))) {
    PDFOutline *child = [[PDFOutline alloc] _apxInitWith:l document:document depth:depth + 1 left:left];
    child->_parent = self;
    [_children addObject:child];
  }
  return self;
}
- (PDFOutline *)_apxCopyWithPages:(PDFPage * (^)(PDFPage *))pages {
  PDFOutline *o = [self.class new];
  o->_label = _label;
  o->_open = _open;
  o->_action = [_action _apxOn:pages];
  for (PDFOutline *c in _children) [o insertChild:[c _apxCopyWithPages:pages] atIndex:o->_children.count];
  return o;
}
- (void)_apxSetDocument:(PDFDocument *)document {
  _document = document;
  for (PDFOutline *c in _children) [c _apxSetDocument:document];
}
- (PDFDocument *)document { return _document; }
- (PDFOutline *)parent { return _parent; }
- (NSUInteger)numberOfChildren { return _children.count; }
- (NSUInteger)index { return _parent ? [_parent->_children indexOfObjectIdenticalTo:self] : 0; }
- (PDFOutline *)childAtIndex:(NSUInteger)index {
  if (index >= _children.count) [NSException raise:NSRangeException format:@"-[PDFOutline childAtIndex:]: index %lu of %lu", (unsigned long)index, (unsigned long)_children.count];
  return _children[index];
}
- (void)insertChild:(PDFOutline *)child atIndex:(NSUInteger)index {
  if (!child) return;
  if (index > _children.count) [NSException raise:NSRangeException format:@"-[PDFOutline insertChild:atIndex:]: index %lu of %lu", (unsigned long)index, (unsigned long)_children.count];
  [_children insertObject:child atIndex:index];
  child->_parent = self;
  [child _apxSetDocument:_document];
}
- (void)removeFromParent {
  PDFOutline *parent = _parent;
  if (!parent) return;
  _parent = nil;
  [parent->_children removeObjectIdenticalTo:self];
}
- (BOOL)isOpen { return !_parent || (_open && _children.count); }
- (void)setIsOpen:(BOOL)open { _open = open; }
- (PDFDestination *)destination { return [_action isKindOfClass:PDFActionGoTo.class] ? ((PDFActionGoTo *)_action).destination : nil; }
- (void)setDestination:(PDFDestination *)to { _action = to ? [[PDFActionGoTo alloc] initWithDestination:to] : nil; }
- (PDFAction *)action { return _action; }
- (void)setAction:(PDFAction *)action { _action = action; }
@end
