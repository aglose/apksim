// A document: the pages of a file, changed as the app wants, or none at first
#import "PDFKit_Private.h"

NSString *ApxPDFString(const PDFObject *o) { return o->type == kCGPDFObjectTypeString ? CFBridgingRelease(CGPDFStringCopyTextString(o->string)) : nil; }
NSString *ApxPDFSlashed(const PDFObject *o) {
  const char *n = ApxPDFNameOf(o);
  return n ? [@"/" stringByAppendingString:[NSString stringWithUTF8String:n] ?: [[NSString alloc] initWithBytes:n length:strlen(n) encoding:NSISOLatin1StringEncoding]] : nil;
}
static id value_of(const PDFObject *o, int depth, int *left) {  // `left`: an object that a file names in many places counts each time
  if (depth > 16 || --*left < 0) return nil;
  switch (o->type) {
    case kCGPDFObjectTypeBoolean: return @((BOOL)o->b);
    case kCGPDFObjectTypeInteger: return @(o->i);
    case kCGPDFObjectTypeReal: return @(o->r);
    case kCGPDFObjectTypeName: return ApxPDFSlashed(o);
    case kCGPDFObjectTypeString: return ApxPDFString(o);
    case kCGPDFObjectTypeArray: {
      NSMutableArray *all = [NSMutableArray array];
      for (size_t i = 0; i < o->array->count; i++) [all addObject:value_of(ApxPDFAt(o->array, i), depth + 1, left) ?: NSNull.null];
      return all;
    }
    case kCGPDFObjectTypeDictionary: {
      NSMutableDictionary *all = [NSMutableDictionary dictionary];
      for (size_t i = 0; i < o->dict->count; i++) {
        NSString *key = [NSString stringWithUTF8String:o->dict->keys[i]];
        if (!key || [key isEqual:@"P"] || [key isEqual:@"Parent"]) continue;  // they lead back
        id v = value_of(ApxPDFFollow(o->dict->of, &o->dict->at[i]), depth + 1, left);
        if (v) all[[@"/" stringByAppendingString:key]] = v;
      }
      return all;
    }
    default: return nil;
  }
}
id ApxPDFValue(const PDFObject *o) {
  int left = 200000;
  return value_of(o, 0, &left);
}

@implementation PDFDocument {
  CGPDFDocumentRef _file;
  NSURL *_url;
  NSMutableArray<PDFPage *> *_pages;  // nil until one is asked for. NSNull where nobody has seen the page
  NSMutableArray *_refs;              // the file's page for each, or NSNull
  NSMapTable *_byDict;                // of a PDFDict the page of the file's
  NSDictionary *_attributes;
  BOOL _hasRead, _hasAttributes, _hasNewAttributes, _hasOutline;
  PDFOutline *_outline;
  id _search;  // of the search that goes on
}
- (instancetype)init {
  self = [super init];
  _byDict = [NSMapTable strongToWeakObjectsMapTable];
  return self;
}
- (instancetype)_apxOpen:(NSData *)data {
  if (!data.length) return nil;
  _byDict = [NSMapTable strongToWeakObjectsMapTable];
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  _file = CGPDFDocumentCreateWithProvider(from);
  CGDataProviderRelease(from);
  return _file ? self : nil;
}
- (instancetype)initWithURL:(NSURL *)url {
  self = [super init];
  NSData *data = url ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL] : nil;
  _url = [url copy];
  return [self _apxOpen:data];
}
- (instancetype)initWithData:(NSData *)data {
  self = [super init];
  return [self _apxOpen:[data copy]];
}
- (void)dealloc { CGPDFDocumentRelease(_file); }
- (id)copyWithZone:(NSZone *)zone {
  PDFDocument *d = [self.class new];
  d->_file = CGPDFDocumentRetain(_file);
  d->_url = _url;
  d->_attributes = [self.documentAttributes copy];
  d->_hasAttributes = d->_attributes != nil;
  d->_hasNewAttributes = _hasNewAttributes;
  if (_pages) {
    // Pages that nobody has seen are read by the copy when somebody asks it
    d->_hasRead = _hasRead;
    d->_pages = [_pages mutableCopy];
    d->_refs = [_refs mutableCopy];
    NSMapTable *copies = [NSMapTable strongToStrongObjectsMapTable];
    for (NSUInteger i = 0; i < _pages.count; i++) {
      PDFPage *was = _pages[i];
      if ((id)was == NSNull.null) continue;
      PDFPage *p = [copies objectForKey:was];
      if (!p) {
        p = [was copy];
        [p _apxAttach:NULL to:d];
        [copies setObject:p forKey:was];
        if (_refs[i] != NSNull.null) [d->_byDict setObject:p forKey:[NSValue valueWithPointer:p._apxDict]];
      }
      d->_pages[i] = p;
    }
    PDFPage * (^there)(PDFPage *) = ^PDFPage *(PDFPage *p) {
      NSUInteger i = p ? [self->_pages indexOfObjectIdenticalTo:p] : NSNotFound;
      return i == NSNotFound ? nil : [d pageAtIndex:i];
    };
    for (PDFPage *p in copies.objectEnumerator) for (PDFAnnotation *a in p.annotations) [a _apxLeadTo:there];
    if (_hasOutline) {
      d->_hasOutline = YES;
      d->_outline = [_outline _apxCopyWithPages:there];
      [d->_outline _apxSetDocument:d];
    }
  }
  return d;
}
- (ApxCGPDFDocument *)_apxFile { return (__bridge ApxCGPDFDocument *)_file; }
- (NSURL *)documentURL { return _url; }
- (CGPDFDocumentRef)documentRef { return _file; }
- (NSInteger)majorVersion { int a = 1, b; if (_file) CGPDFDocumentGetVersion(_file, &a, &b); return a; }
- (NSInteger)minorVersion { int a, b = 7; if (_file) CGPDFDocumentGetVersion(_file, &a, &b); return b; }

// ---- Locks (7.6.3) ----
- (BOOL)isEncrypted { return _file && CGPDFDocumentIsEncrypted(_file); }
- (BOOL)isLocked { return _file && !CGPDFDocumentIsUnlocked(_file); }
- (BOOL)unlockWithPassword:(NSString *)password {
  if (!_file) return NO;
  BOOL was = self.isLocked;
  if (!CGPDFDocumentUnlockWithPassword(_file, password.UTF8String ?: "")) return NO;
  if (was) {
    NSNotification *n = [NSNotification notificationWithName:PDFDocumentDidUnlockNotification object:self];
    [NSNotificationCenter.defaultCenter postNotification:n];
    if ([_delegate respondsToSelector:@selector(documentDidUnlock:)]) [_delegate documentDidUnlock:n];
  }
  return YES;
}
- (BOOL)_apxMay:(int)bit {
  ApxCGPDFDocument *d = self._apxFile;
  return !d || !d->isEncrypted || d->isOwner || (d->permissions >> (bit - 1) & 1);
}
- (BOOL)allowsPrinting { return [self _apxMay:3] || [self _apxMay:12]; }
- (BOOL)allowsDocumentChanges { return [self _apxMay:4]; }
- (BOOL)allowsCopying { return [self _apxMay:5]; }
- (BOOL)allowsCommenting { return [self _apxMay:6]; }
- (BOOL)allowsFormFieldEntry { return [self _apxMay:9] || [self _apxMay:6]; }
- (BOOL)allowsContentAccessibility { return [self _apxMay:10] || [self _apxMay:5]; }
- (BOOL)allowsDocumentAssembly { return [self _apxMay:11] || [self _apxMay:4]; }
- (PDFAccessPermissions)accessPermissions {
  return (self.allowsPrinting ? PDFAllowsLowQualityPrinting : 0) | ([self _apxMay:12] && [self _apxMay:3] ? PDFAllowsHighQualityPrinting : 0) | (self.allowsDocumentChanges ? PDFAllowsDocumentChanges : 0) |
         (self.allowsDocumentAssembly ? PDFAllowsDocumentAssembly : 0) | (self.allowsCopying ? PDFAllowsContentCopying : 0) | (self.allowsContentAccessibility ? PDFAllowsContentAccessibility : 0) |
         (self.allowsCommenting ? PDFAllowsCommenting : 0) | (self.allowsFormFieldEntry ? PDFAllowsFormFieldEntry : 0);
}
- (PDFDocumentPermissions)permissionsStatus {
  ApxCGPDFDocument *d = self._apxFile;
  return !d || self.isLocked ? kPDFDocumentPermissionsNone : !d->isEncrypted || d->isOwner ? kPDFDocumentPermissionsOwner : kPDFDocumentPermissionsUser;
}

// ---- Pages ----
- (void)_apxPages {
  if (_hasRead || self.isLocked) return;
  LOCKED(self._apxFile);
  if (_hasRead) return;
  NSArray *first = _pages;  // UNDOCUMENTED: what was put into a document with a lock comes after its own pages
  _pages = [NSMutableArray array];
  _refs = [NSMutableArray array];
  for (size_t n = 1; _file && n <= CGPDFDocumentGetNumberOfPages(_file); n++) {
    [_pages addObject:(id)NSNull.null];
    [_refs addObject:(__bridge id)CGPDFDocumentGetPage(_file, n)];
  }
  for (PDFPage *p in first) [_pages addObject:p], [_refs addObject:NSNull.null];
  _hasRead = YES;
}
- (NSUInteger)pageCount { [self _apxPages]; return _pages.count; }
- (Class)pageClass { return PDFPage.class; }
- (PDFPage *)pageAtIndex:(NSUInteger)index {
  [self _apxPages];
  LOCKED(self._apxFile);
  if (index >= _pages.count) [NSException raise:NSRangeException format:@"-[PDFDocument pageAtIndex:]: index %lu of %lu", (unsigned long)index, (unsigned long)_pages.count];
  PDFPage *page = _pages[index];
  if ((id)page != NSNull.null) return page;
  Class c = self.pageClass;
  if (c == PDFPage.class && [_delegate respondsToSelector:@selector(classForPage)]) c = [_delegate classForPage];
  if (![c isSubclassOfClass:PDFPage.class]) c = PDFPage.class;
  page = [c new];
  CGPDFPageRef ref = (__bridge CGPDFPageRef)_refs[index];
  [page _apxAttach:ref to:self];
  _pages[index] = page;
  [_byDict setObject:page forKey:[NSValue valueWithPointer:page._apxDict]];
  return page;
}
- (PDFPage *)_apxPageOf:(PDFDict *)dict {
  [self _apxPages];
  LOCKED(self._apxFile);
  PDFPage *made = [self _apxMadePageOf:dict];
  if (made) return made;
  for (NSUInteger i = 0; i < _refs.count; i++)
    if (_refs[i] != NSNull.null && ((ApxCGPDFPage *)_refs[i])->dict == dict) return [self pageAtIndex:i];
  return nil;
}
- (NSArray<PDFPage *> *)_apxAllPages {
  for (NSUInteger i = 0; i < self.pageCount; i++) (void)[self pageAtIndex:i];
  return [_pages copy];
}
- (NSArray<PDFPage *> *)_apxMadePages { return [_pages filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id p, NSDictionary *b) { return p != NSNull.null; }]]; }
- (PDFPage *)_apxMadePageOf:(PDFDict *)dict { return dict ? [_byDict objectForKey:[NSValue valueWithPointer:dict]] : nil; }
- (NSUInteger)indexForPage:(PDFPage *)page {
  [self _apxPages];
  return page ? [_pages indexOfObjectIdenticalTo:page] : NSNotFound;
}
- (void)_apxChanged { [NSNotificationCenter.defaultCenter postNotificationName:@"_ApxPDFDocumentPages" object:self]; }
- (void)insertPage:(PDFPage *)page atIndex:(NSUInteger)index {
  if (!page) return;
  [self _apxPages];
  if (!_pages) _pages = [NSMutableArray array], _refs = [NSMutableArray array];
  if (index > _pages.count) [NSException raise:NSRangeException format:@"-[PDFDocument insertPage:atIndex:]: index %lu of %lu", (unsigned long)index, (unsigned long)_pages.count];
  (void)page.annotations;  // they are read with the document that it comes from
  [page _apxAttach:NULL to:self];
  [_pages insertObject:page atIndex:index];
  [_refs insertObject:NSNull.null atIndex:index];
  [self _apxChanged];
}
- (void)removePageAtIndex:(NSUInteger)index {
  PDFPage *page = [self pageAtIndex:index];
  [_pages removeObjectAtIndex:index];
  [_refs removeObjectAtIndex:index];
  if (![_pages containsObject:page]) {
    (void)page.annotations;
    [page _apxAttach:NULL to:nil];
  }
  [self _apxChanged];
}
- (void)exchangePageAtIndex:(NSUInteger)a withPageAtIndex:(NSUInteger)b {
  (void)[self pageAtIndex:a];
  (void)[self pageAtIndex:b];
  [_pages exchangeObjectAtIndex:a withObjectAtIndex:b];
  [_refs exchangeObjectAtIndex:a withObjectAtIndex:b];
  [self _apxChanged];
}

// ---- About it ----
- (NSDictionary *)documentAttributes {
  if (_hasAttributes) return _attributes;
  if (self.isLocked) return nil;
  LOCKED(self._apxFile);
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  PDFDict *info = _file ? (PDFDict *)CGPDFDocumentGetInfo(_file) : NULL;
  for (NSString *k in @[ PDFDocumentTitleAttribute, PDFDocumentAuthorAttribute, PDFDocumentSubjectAttribute, PDFDocumentCreatorAttribute, PDFDocumentProducerAttribute ])
    all[k] = ApxPDFString(ApxPDFGet(info, k.UTF8String));
  for (NSString *k in @[ PDFDocumentCreationDateAttribute, PDFDocumentModificationDateAttribute ]) {
    const PDFObject *o = ApxPDFGet(info, k.UTF8String);
    if (o->type == kCGPDFObjectTypeString) all[k] = CFBridgingRelease(CGPDFStringCopyDate(o->string));
  }
  id each = ApxPDFValue(ApxPDFGet(info, "AAPL:Keywords"));
  NSString *words = ApxPDFString(ApxPDFGet(info, "Keywords"));
  if ([each isKindOfClass:NSArray.class]) all[PDFDocumentKeywordsAttribute] = each;
  else if (words.length) {
    NSMutableArray *some = [NSMutableArray array];
    for (NSString *w in [words componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;"]]) {
      NSString *t = [w stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if (t.length) [some addObject:t];
    }
    all[PDFDocumentKeywordsAttribute] = some;
  }
  _attributes = [all copy];
  _hasAttributes = YES;
  return _attributes;
}
- (void)setDocumentAttributes:(NSDictionary *)attributes {
  _attributes = [attributes copy];
  _hasAttributes = _hasNewAttributes = YES;
}
- (BOOL)_apxHasNewAttributes { return _hasNewAttributes; }
- (NSString *)string {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < self.pageCount; i++) [all addObject:[self pageAtIndex:i].string ?: @""];
  return all.count ? [all componentsJoinedByString:@"\n"] : nil;
}
- (PDFOutline *)outlineRoot {
  if (!_hasOutline && !self.isLocked) {
    LOCKED(self._apxFile);
    _hasOutline = YES;
    PDFDict *top = _file ? ApxPDFDictOf(ApxPDFGet((PDFDict *)CGPDFDocumentGetCatalog(_file), "Outlines")) : NULL;
    int left = 100000;
    if (ApxPDFDictOf(ApxPDFGet(top, "First"))) _outline = [[PDFOutline alloc] _apxInitWith:top document:self depth:0 left:&left];
  }
  return _outline;
}
- (void)setOutlineRoot:(PDFOutline *)outline {
  _hasOutline = YES;
  _outline = outline;
  [outline _apxSetDocument:self];
}
- (PDFOutline *)outlineItemForSelection:(PDFSelection *)selection {
  PDFPage *page = selection.pages.firstObject;
  if (!page || page.document != self || !self.outlineRoot) return nil;
  CGRect first = [page characterBoundsAtIndex:(NSInteger)[selection _apxOn:page].firstIndex];
  PDFDestination *at = [[PDFDestination alloc] initWithPage:page atPoint:CGPointMake(CGRectGetMinX(first), CGRectGetMaxY(first))];
  __block PDFOutline *best;
  __block void (^__weak again)(PDFOutline *);
  void (^look)(PDFOutline *) = ^(PDFOutline *o) {
    for (NSUInteger i = 0; i < o.numberOfChildren; i++) {
      PDFOutline *c = [o childAtIndex:i];
      if (c.destination.page.document == self && [c.destination compare:at] != NSOrderedDescending && (!best || [best.destination compare:c.destination] != NSOrderedDescending)) best = c;
      again(c);
    }
  };
  again = look;
  look(self.outlineRoot);
  return best;
}

// ---- Selections ----
- (PDFSelection *)selectionForEntireDocument {
  PDFSelection *s = [[PDFSelection alloc] initWithDocument:self];
  for (NSUInteger i = 0; i < self.pageCount; i++) {
    PDFPage *p = [self pageAtIndex:i];
    [s _apxAdd:NSMakeRange(0, p.numberOfCharacters) on:p];
  }
  return s._apxIsEmpty ? nil : s;
}
- (PDFSelection *)_apxFrom:(PDFPage *)a at:(NSUInteger)i to:(PDFPage *)b at:(NSUInteger)j {  // before `i` to before `j`
  NSUInteger m = [self indexForPage:a], n = [self indexForPage:b];
  if (m == NSNotFound || n == NSNotFound) return nil;
  if (m > n || (m == n && i > j)) return [self _apxFrom:b at:j to:a at:i];
  PDFSelection *s = [[PDFSelection alloc] initWithDocument:self];
  for (NSUInteger p = m; p <= n; p++) {
    PDFPage *page = [self pageAtIndex:p];
    NSUInteger from = p == m ? i : 0, to = MIN(p == n ? j : NSUIntegerMax, page.numberOfCharacters);
    if (to > from) [s _apxAdd:NSMakeRange(from, to - from) on:page];
  }
  return s._apxIsEmpty ? nil : s;
}
- (PDFSelection *)selectionFromPage:(PDFPage *)a atCharacterIndex:(NSUInteger)i toPage:(PDFPage *)b atCharacterIndex:(NSUInteger)j {  // both are in it
  NSUInteger m = [self indexForPage:a], n = [self indexForPage:b];
  BOOL turned = m > n || (m == n && i > j);
  return turned ? [self _apxFrom:b at:j to:a at:i + 1] : [self _apxFrom:a at:i to:b at:j + 1];
}
- (PDFSelection *)selectionFromPage:(PDFPage *)a atPoint:(CGPoint)p toPage:(PDFPage *)b atPoint:(CGPoint)q {
  return [self _apxFrom:a at:[a._apxLayout placeNear:p] to:b at:[b._apxLayout placeNear:q]];
}
- (PDFSelection *)selectionFromPage:(PDFPage *)a atPoint:(CGPoint)p toPage:(PDFPage *)b atPoint:(CGPoint)q withGranularity:(PDFSelectionGranularity)granularity {
  PDFSelection *s = [self selectionFromPage:a atPoint:p toPage:b atPoint:q];
  if (granularity == PDFSelectionGranularityCharacter) return s;
  BOOL lines = granularity == PDFSelectionGranularityLine;
  s = s ?: [[PDFSelection alloc] initWithDocument:self];
  PDFSelection *first = lines ? [a selectionForLineAtPoint:p] : [a selectionForWordAtPoint:p], *last = lines ? [b selectionForLineAtPoint:q] : [b selectionForWordAtPoint:q];
  if (first) [s addSelection:first];
  if (last) [s addSelection:last];
  if (lines) [s extendSelectionForLineBoundaries];
  return s._apxIsEmpty ? nil : s;
}

// ---- Search. A line feed in the text counts as a space, so that what is broken is found ----
static NSString *searched(PDFPage *page) { return [page.string stringByReplacingOccurrencesOfString:@"\n" withString:@" "]; }
static void find_on(PDFPage *page, PDFDocument *d, NSArray<NSString *> *strings, NSStringCompareOptions options, void (^found)(PDFSelection *)) {
  NSString *text = searched(page);
  NSMutableArray<NSValue *> *all = [NSMutableArray array];
  options &= ~(NSStringCompareOptions)(NSBackwardsSearch | NSAnchoredSearch);
  for (NSString *s in strings) {
    if (!s.length) continue;
    for (NSRange rest = NSMakeRange(0, text.length), r; (r = [text rangeOfString:s options:options range:rest]).length; rest = NSMakeRange(NSMaxRange(r), text.length - NSMaxRange(r))) [all addObject:[NSValue valueWithRange:r]];
  }
  [all sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) { return [@(a.rangeValue.location) compare:@(b.rangeValue.location)]; }];
  for (NSValue *v in all) {
    PDFSelection *s = [[PDFSelection alloc] initWithDocument:d];
    [s _apxAdd:v.rangeValue on:page];
    found(s);
  }
}
- (void)_apxTell:(NSNotificationName)name info:(NSDictionary *)info delegate:(SEL)selector {
  NSNotification *n = [NSNotification notificationWithName:name object:self userInfo:info];
  [NSNotificationCenter.defaultCenter postNotification:n];
  id d = _delegate;
  if ([d respondsToSelector:selector]) ((void (*)(id, SEL, id))[d methodForSelector:selector])(d, selector, n);
}
- (NSArray<PDFSelection *> *)findString:(NSString *)string withOptions:(NSStringCompareOptions)options {
  NSMutableArray *all = [NSMutableArray array];
  [self _apxTell:PDFDocumentDidBeginFindNotification info:nil delegate:@selector(documentDidBeginDocumentFind:)];
  for (NSUInteger i = 0; i < self.pageCount; i++) find_on([self pageAtIndex:i], self, string ? @[ string ] : @[], options, ^(PDFSelection *s) { [all addObject:s]; });
  [self _apxTell:PDFDocumentDidEndFindNotification info:nil delegate:@selector(documentDidEndDocumentFind:)];
  return all;
}
- (void)beginFindString:(NSString *)string withOptions:(NSStringCompareOptions)options { [self beginFindStrings:string ? @[ string ] : @[] withOptions:options]; }
- (void)beginFindStrings:(NSArray<NSString *> *)strings withOptions:(NSStringCompareOptions)options {
  [self cancelFindString];
  NSObject *own = [NSObject new];
  _search = own;
  strings = [strings copy];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_search != own) return;
    [self _apxTell:PDFDocumentDidBeginFindNotification info:nil delegate:@selector(documentDidBeginDocumentFind:)];
    [self _apxFind:strings options:options page:0 for:own];
  });
}
- (void)_apxFind:(NSArray *)strings options:(NSStringCompareOptions)options page:(NSUInteger)i for:(NSObject *)own {  // a page at a time, so that the app goes on
  if (_search != own) return;
  if (i >= self.pageCount) {
    _search = nil;
    [self _apxTell:PDFDocumentDidEndFindNotification info:nil delegate:@selector(documentDidEndDocumentFind:)];
    return;
  }
  NSDictionary *which = @{PDFDocumentPageIndexKey : @(i)};
  [self _apxTell:PDFDocumentDidBeginPageFindNotification info:which delegate:@selector(documentDidBeginPageFind:)];
  find_on([self pageAtIndex:i], self, strings, options, ^(PDFSelection *s) {
    if (self->_search != own) return;
    [self _apxTell:PDFDocumentDidFindMatchNotification info:@{PDFDocumentFoundSelectionKey : s, PDFDocumentPageIndexKey : @(i)} delegate:@selector(documentDidFindMatch:)];
    if ([self->_delegate respondsToSelector:@selector(didMatchString:)]) [self->_delegate didMatchString:s];
  });
  if (_search != own) return;
  [self _apxTell:PDFDocumentDidEndPageFindNotification info:which delegate:@selector(documentDidEndPageFind:)];
  dispatch_async(dispatch_get_main_queue(), ^{ [self _apxFind:strings options:options page:i + 1 for:own]; });
}
- (BOOL)isFinding { return _search != nil; }
- (void)cancelFindString {
  if (!_search) return;
  _search = nil;  // UNDOCUMENTED: the search has ended then
  [self _apxTell:PDFDocumentDidEndFindNotification info:nil delegate:@selector(documentDidEndDocumentFind:)];
}
- (PDFSelection *)findString:(NSString *)string fromSelection:(PDFSelection *)selection withOptions:(NSStringCompareOptions)options {
  if (!string.length || !self.pageCount) return nil;
  BOOL back = (options & NSBackwardsSearch) != 0;
  PDFPage *page = back ? selection.pages.firstObject : selection.pages.lastObject;
  NSUInteger n = page ? [self indexForPage:page] : NSNotFound, count = self.pageCount;
  NSIndexSet *places = page ? [selection _apxOn:page] : nil;
  if (n == NSNotFound) n = back ? count - 1 : 0, places = nil;
  for (NSInteger i = (NSInteger)n; i >= 0 && i < (NSInteger)count; i += back ? -1 : 1) {
    PDFPage *p = [self pageAtIndex:(NSUInteger)i];
    NSString *text = searched(p);
    NSRange where = NSMakeRange(0, text.length);
    if (i == (NSInteger)n && places.count) where = back ? NSMakeRange(0, places.firstIndex) : NSMakeRange(places.lastIndex + 1, text.length - places.lastIndex - 1);
    NSRange r = [text rangeOfString:string options:options range:where];
    if (!r.length) continue;
    PDFSelection *s = [[PDFSelection alloc] initWithDocument:self];
    [s _apxAdd:r on:p];
    return s;
  }
  return nil;
}

// ---- Written ----
- (NSData *)dataRepresentation { return [self dataRepresentationWithOptions:@{}]; }
- (NSData *)dataRepresentationWithOptions:(NSDictionary *)options {
  if (self.isLocked) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < self.pageCount; i++) [all addObject:[self pageAtIndex:i]];
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center postNotificationName:PDFDocumentDidBeginWriteNotification object:self];
  NSData *data = ApxPDFDocumentData(self, all, options);
  [center postNotificationName:PDFDocumentDidEndWriteNotification object:self];
  return data;
}
- (BOOL)writeToFile:(NSString *)path { return [self writeToFile:path withOptions:nil]; }
- (BOOL)writeToFile:(NSString *)path withOptions:(NSDictionary *)options { return path && [[self dataRepresentationWithOptions:options ?: @{}] writeToFile:path atomically:YES]; }
- (BOOL)writeToURL:(NSURL *)url { return [self writeToURL:url withOptions:nil]; }
- (BOOL)writeToURL:(NSURL *)url withOptions:(NSDictionary *)options { return url && [[self dataRepresentationWithOptions:options ?: @{}] writeToURL:url atomically:YES]; }
@end
