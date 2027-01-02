// Elements and queries of UI tests: what they are, and how they are found in a snapshot of the app. DESIGN.md has the whole.
#import "XCTestPrivate.h"

XCUIElementAttributeName const XCUIElementAttributeNameChildren = @"children", XCUIElementAttributeNameElementType = @"elementType",
    XCUIElementAttributeNameIdentifier = @"identifier", XCUIElementAttributeNameValue = @"value", XCUIElementAttributeNamePlaceholderValue = @"placeholderValue",
    XCUIElementAttributeNameTitle = @"title", XCUIElementAttributeNameLabel = @"label", XCUIElementAttributeNameFrame = @"frame",
    XCUIElementAttributeNameEnabled = @"enabled", XCUIElementAttributeNameSelected = @"selected", XCUIElementAttributeNameHasFocus = @"hasFocus",
    XCUIElementAttributeNameHorizontalSizeClass = @"horizontalSizeClass", XCUIElementAttributeNameVerticalSizeClass = @"verticalSizeClass";

NSString *ApxUITypeName(XCUIElementType type) {
#define NAME(property, name) case XCUIElementType##name: return @#name;
  switch (type) {
    APX_XCUI_QUERIES(NAME)
    case XCUIElementTypeAny: return @"Any";
    case XCUIElementTypeApplication: return @"Application";
    default: return [NSString stringWithFormat:@"type %lu", (unsigned long)type];
  }
#undef NAME
}
static NSString *quoted(CGRect r) { return [NSString stringWithFormat:@"{{%.1f, %.1f}, {%.1f, %.1f}}", r.origin.x, r.origin.y, r.size.width, r.size.height]; }

// ---- Snapshots ----
@implementation ApxUINode
- (id)valueForUndefinedKey:(NSString *)key {  // `hittable` in a predicate, for one
  [NSException raise:@"XCTElementQueryInvalidPredicate" format:@"Invalid key path %@ specified in predicate format string", key];
  return nil;
}
- (NSString *)title { return @""; }  // observed: of no element of UIKit or SwiftUI is it anything else
- (BOOL)hasFocus { return NO; }      // observed, also of the text field that is typed into
- (XCUIUserInterfaceSizeClass)horizontalSizeClass { return XCUIUserInterfaceSizeClassUnspecified; }
- (XCUIUserInterfaceSizeClass)verticalSizeClass { return XCUIUserInterfaceSizeClassUnspecified; }
- (BOOL)_apxIsCalled:(NSString *)name {
  return [_identifier isEqualToString:name] || [_label isEqualToString:name] || ([_value isKindOfClass:NSString.class] && [_value isEqualToString:name]) ||
         [_placeholderValue isEqualToString:name];
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@, %@", ApxUITypeName(_elementType), quoted(_frame)];
  if (_identifier.length) [s appendFormat:@", identifier: '%@'", _identifier];
  if (_label.length) [s appendFormat:@", label: '%@'", _label];
  if (_placeholderValue.length) [s appendFormat:@", placeholderValue: '%@'", _placeholderValue];
  if (_value) [s appendFormat:@", value: %@", _value];
  if (_selected) [s appendString:@", Selected"];
  if (!_enabled) [s appendString:@", Disabled"];
  return s;
}
- (NSDictionary *)dictionaryRepresentation {
  NSMutableArray *children = [NSMutableArray array];
  for (ApxUINode *n in _children) [children addObject:n.dictionaryRepresentation];
  NSMutableDictionary *d = [@{
    XCUIElementAttributeNameChildren : children, XCUIElementAttributeNameElementType : @(_elementType), XCUIElementAttributeNameIdentifier : _identifier,
    XCUIElementAttributeNameTitle : self.title, XCUIElementAttributeNameLabel : _label, XCUIElementAttributeNameEnabled : @(_enabled),
    XCUIElementAttributeNameSelected : @(_selected), XCUIElementAttributeNameHasFocus : @NO, XCUIElementAttributeNameHorizontalSizeClass : @0,
    XCUIElementAttributeNameVerticalSizeClass : @0,
    XCUIElementAttributeNameFrame : @{@"X" : @(_frame.origin.x), @"Y" : @(_frame.origin.y), @"Width" : @(_frame.size.width), @"Height" : @(_frame.size.height)}
  } mutableCopy];
  if (_value) d[XCUIElementAttributeNameValue] = _value;
  if (_placeholderValue) d[XCUIElementAttributeNamePlaceholderValue] = _placeholderValue;
  return d;
}
@end
static ApxUINode *nodeFrom(NSArray *a) {
  if (![a isKindOfClass:NSArray.class] || a.count < 12) return nil;
  ApxUINode *n = [ApxUINode new];
  n.elementType = [a[0] unsignedIntegerValue];
  n.identifier = a[1];
  n.label = a[2];
  n.value = a[3] == NSNull.null ? nil : a[3];
  n.placeholderValue = a[4] == NSNull.null ? nil : a[4];
  n.frame = CGRectMake([a[5] doubleValue], [a[6] doubleValue], [a[7] doubleValue], [a[8] doubleValue]);
  int flags = [a[9] intValue];
  n.enabled = flags & 1;
  n.selected = (flags & 2) != 0;
  n->keyboardFocus = (flags & 16) != 0;
  n->accessibilityElement = (flags & 32) != 0;
  n->clipsChildren = (flags & 64) != 0;
  n->syntheticKeyboard = (flags & 128) != 0;
  n->typing = (flags & 4) != 0;
  n->behind = (flags & 8) != 0;
  n->number = [a[10] integerValue];
  n->position = a.count > 12 ? [a[12] doubleValue] : -1;
  NSMutableArray *children = [NSMutableArray array];
  for (NSArray *c in a[11]) [children addObject:nodeFrom(c) ?: [ApxUINode new]];
  n.children = children;
  return n;
}
ApxUINode *ApxUITree(BOOL system) {
  if (!ApxUIRunning()) return nil;
  NSString *answer = ApxUIAsk(system ? @"xcui system" : @"xcui tree");
  if ([answer hasPrefix:@"error"]) {
    if (ApxUIRunning()) ApxUIFail(@"Failed to get a snapshot of the application: %@", answer);
    return nil;
  }
  id json = [NSJSONSerialization JSONObjectWithData:[answer dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
  ApxUINode *tree = nodeFrom(json);
  if (!tree) ApxUIFail(@"Failed to get a snapshot of the application: its answer cannot be read");
  return tree;
}

// Start with the proxy that owns the query. Even fetching a tree replaces the live child's element numbers.
static ApxUINode *treeFor(XCUIApplication *app) { return app._apxIsCurrent ? ApxUITree(app._apxIsSystem) : nil; }

// ---- Queries ----
typedef enum { Relatives, Matching, Containing } Step;
@implementation XCUIElementQuery {
  XCUIElement *_base;         // of the first step: an element, or else
  XCUIElementQuery *_before;  // the query that this one goes on from
  Step _step;
  XCUIElementType _type;
  BOOL _children;
  NSPredicate *_predicate;
  NSString *_identifier;
}
- (instancetype)_apxInitWithBase:(XCUIElement *)base type:(XCUIElementType)type children:(BOOL)children {
  if ((self = [super init])) { _base = base; _type = type; _children = children; }
  return self;
}
- (XCUIElementQuery *)_apxNext:(Step)step type:(XCUIElementType)type children:(BOOL)children predicate:(NSPredicate *)predicate identifier:(NSString *)identifier {
  XCUIElementQuery *q = [[XCUIElementQuery alloc] _apxInitWithBase:nil type:type children:children];
  q->_before = self;
  q->_step = step;
  q->_predicate = [predicate copy];
  q->_identifier = [identifier copy];
  return q;
}
- (XCUIApplication *)_apxApplication { return _base ? [_base _apxApplication] : [_before _apxApplication]; }

- (BOOL)_apxTakes:(ApxUINode *)n {
  if (_type != XCUIElementTypeAny && n.elementType != _type) return NO;
  if (_identifier && ![n _apxIsCalled:_identifier]) return NO;
  return !_predicate || [_predicate evaluateWithObject:n];
}
// Level after level, as Apple's gives them: the buttons of a tab bar come before those of the page, which are deeper.
static NSArray<ApxUINode *> *below(NSArray<ApxUINode *> *roots, BOOL children) {
  NSMutableOrderedSet *found = [NSMutableOrderedSet orderedSet];
  NSArray<ApxUINode *> *level = roots;
  while (level.count) {
    NSMutableArray *next = [NSMutableArray array];
    for (ApxUINode *n in level) [next addObjectsFromArray:n.children];
    [found addObjectsFromArray:next];
    if (children) break;
    level = next;
  }
  return found.array;
}
- (NSArray<ApxUINode *> *)_apxInput:(ApxUINode *)tree { return _base ? [_base _apxIn:tree] : [_before _apxIn:tree]; }
- (NSArray<ApxUINode *> *)_apxIn:(ApxUINode *)tree {
  // A block predicate can call back into the driver and even replace the app.
  NSUInteger generation = ApxUILaunchGeneration();
  NSArray<ApxUINode *> *from = [self _apxInput:tree];
  if (_step == Relatives) from = below(from, _children);
  NSMutableArray *found = [NSMutableArray array];
  for (ApxUINode *n in from) {
    if (_step != Containing) {
      if ([self _apxTakes:n]) [found addObject:n];
      continue;
    }
    for (ApxUINode *inside in below(@[ n ], NO))
      if ([self _apxTakes:inside]) { [found addObject:n]; break; }
  }
  return generation == ApxUILaunchGeneration() ? found : @[];
}
- (NSString *)_apxWords {
  NSString *what = _predicate ? [NSString stringWithFormat:@"predicate '%@'", _predicate] : _identifier ? [NSString stringWithFormat:@"predicate '\"%@\" IN identifiers'", _identifier] : nil;
  NSString *type = _type == XCUIElementTypeAny ? nil : [@"type " stringByAppendingString:ApxUITypeName(_type)];
  switch (_step) {
    case Relatives: return [NSString stringWithFormat:@"%@ matching %@", _children ? @"Children" : @"Descendants", type ?: @"type Any"];
    case Matching: return [NSString stringWithFormat:@"Elements matching %@", type && what ? [NSString stringWithFormat:@"%@ and %@", type, what] : what ?: type ?: @"type Any"];
    default: return [NSString stringWithFormat:@"Elements containing elements matching %@", type && what ? [NSString stringWithFormat:@"%@ and %@", type, what] : what ?: type ?: @"type Any"];
  }
}
- (NSString *)_apxMissing:(ApxUINode *)tree {
  // The step at which nothing was left, and what there was before it.
  XCUIElementQuery *q = self;
  while (q->_before && ![q->_before _apxIn:tree].count) q = q->_before;
  NSArray<ApxUINode *> *input = [q _apxInput:tree];
  NSMutableString *s = [NSMutableString stringWithFormat:@"No matches found for %@ from input {(", [q _apxWords]];
  for (NSUInteger i = 0; i < input.count && i < 30; i++) [s appendFormat:@"%@\n    %@", i ? @"," : @"", input[i]];
  if (input.count > 30) [s appendFormat:@",\n    and %lu more", (unsigned long)input.count - 30];
  [s appendString:@"\n)}"];
  return s;
}
// What is looked for, for an element's name: "Twin" Button.
- (NSString *)_apxStep {
  XCUIElementType type = _type;
  for (XCUIElementQuery *q = self; q && type == XCUIElementTypeAny && q->_step == Matching; q = q->_before) type = q->_before ? q->_before->_type : type;
  NSString *kind = ApxUITypeName(type);
  return _step == Relatives ? kind : [NSString stringWithFormat:@"%@ %@", _identifier ? [NSString stringWithFormat:@"\"%@\"", _identifier] : _predicate ?: @"", kind];
}

// Observed: `exists` and what else is a yes or no says no of an app that does not run, and a query that is asked what it finds fails.
- (NSArray<ApxUINode *> *)_apxAll:(NSString *)purpose {
  XCUIApplication *app = self._apxApplication;
  ApxUINode *tree = treeFor(app);
  if (!tree && !app._apxIsSystem && (!ApxUIRunning() || !app._apxIsCurrent))
    ApxUIFail(@"Failed to %@: Application %@ is not running", purpose, app._apxTargetName);
  NSUInteger generation = ApxUILaunchGeneration();
  NSArray *matches = tree ? [self _apxIn:tree] : @[];
  if (generation != ApxUILaunchGeneration()) ApxUIFail(@"Failed to %@: the application changed during the query", purpose);
  return matches;
}
- (NSUInteger)count { return [self _apxAll:@"get matching snapshots"].count; }
- (XCUIElement *)element { return [[XCUIElement alloc] _apxInitWithQuery:self index:-1]; }
- (XCUIElement *)firstMatch { return [[XCUIElement alloc] _apxInitWithQuery:self index:-2]; }
- (XCUIElement *)elementBoundByIndex:(NSUInteger)index { return [[XCUIElement alloc] _apxInitWithQuery:self index:(NSInteger)index]; }
- (XCUIElement *)elementAtIndex:(NSUInteger)index { return [self elementBoundByIndex:index]; }
- (XCUIElement *)elementMatchingPredicate:(NSPredicate *)predicate { return [self matchingPredicate:predicate].element; }
- (XCUIElement *)elementMatchingType:(XCUIElementType)type identifier:(NSString *)identifier { return [self matchingType:type identifier:identifier].element; }
- (XCUIElement *)objectForKeyedSubscript:(NSString *)key { return [self matchingIdentifier:key].element; }
- (NSArray<XCUIElement *> *)allElementsBoundByIndex {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0, n = [self _apxAll:@"resolve query"].count; i < n; i++) [all addObject:[self elementBoundByIndex:i]];
  return all;
}
// Bound to what is there now. An element has no lasting name in the snapshots here, so one is known by its place and by what it says: when
// something else is in its place it is gone, and does not become that.
- (NSArray<XCUIElement *> *)allElementsBoundByAccessibilityElement {
  NSMutableArray *all = [NSMutableArray array];
  [[self _apxAll:@"resolve query"] enumerateObjectsUsingBlock:^(ApxUINode *n, NSUInteger i, BOOL *stop) {
    XCUIElement *e = [self elementBoundByIndex:i];
    e._apxBound = n;
    [all addObject:e];
  }];
  return all;
}
- (XCUIElementQuery *)descendantsMatchingType:(XCUIElementType)type { return [self _apxNext:Relatives type:type children:NO predicate:nil identifier:nil]; }
- (XCUIElementQuery *)childrenMatchingType:(XCUIElementType)type { return [self _apxNext:Relatives type:type children:YES predicate:nil identifier:nil]; }
- (XCUIElementQuery *)matchingPredicate:(NSPredicate *)p { return [self _apxNext:Matching type:XCUIElementTypeAny children:NO predicate:p identifier:nil]; }
- (XCUIElementQuery *)matchingType:(XCUIElementType)type identifier:(NSString *)identifier { return [self _apxNext:Matching type:type children:NO predicate:nil identifier:identifier]; }
- (XCUIElementQuery *)matchingIdentifier:(NSString *)identifier { return [self matchingType:XCUIElementTypeAny identifier:identifier]; }
- (XCUIElementQuery *)containingPredicate:(NSPredicate *)p { return [self _apxNext:Containing type:XCUIElementTypeAny children:NO predicate:p identifier:nil]; }
- (XCUIElementQuery *)containingType:(XCUIElementType)type identifier:(NSString *)identifier { return [self _apxNext:Containing type:type children:NO predicate:nil identifier:identifier]; }
#define QUERY(name, type) - (XCUIElementQuery *)name { return [self descendantsMatchingType:XCUIElementType##type]; }
APX_XCUI_QUERIES(QUERY)
- (XCUIElementQuery *)disclosedChildRows { ApxUIUnsupported(@"XCUIElementQuery.disclosedChildRows"); return [self descendantsMatchingType:XCUIElementTypeAny]; }

- (NSString *)description { return [self _apxWords]; }
- (void)_apxDescribe:(NSMutableString *)s tree:(ApxUINode *)tree {
  if (_before) [_before _apxDescribe:s tree:tree];
  else [s appendFormat:@"Find: %@\n", _base];
  [s appendFormat:@"Find: %@\n  Output: {\n", [self _apxWords]];
  for (ApxUINode *n in tree ? [self _apxIn:tree] : @[]) [s appendFormat:@"    %@\n", n];
  [s appendString:@"  }\n"];
}
- (NSString *)debugDescription {
  NSMutableString *s = [NSMutableString string];
  [self _apxDescribe:s tree:treeFor(self._apxApplication)];
  return s;
}
@end

// ---- Elements ----
@implementation XCUIElement {
  XCUIElementQuery *_query;  // of the application itself there is none
  NSInteger _index;
}
- (instancetype)init { return [self _apxInitWithQuery:nil index:-1]; }
- (instancetype)_apxInitWithQuery:(XCUIElementQuery *)query index:(NSInteger)index {
  if ((self = [super init])) { _query = query; _index = index; }
  return self;
}
- (XCUIApplication *)_apxApplication { return [_query _apxApplication]; }
// Several where only one was asked for are all given back: a query that goes on from here takes them all, and whoever wants the one fails.
- (NSArray<ApxUINode *> *)_apxIn:(ApxUINode *)tree {
  if (!_query) return @[ tree ];
  NSArray<ApxUINode *> *all = [_query _apxIn:tree];
  if (_index == -1) return all;
  NSUInteger i = _index == -2 ? 0 : (NSUInteger)_index;
  if (i >= all.count) return @[];
  ApxUINode *n = all[i], *was = self._apxBound;
  if (was && (n.elementType != was.elementType || ![n.identifier isEqual:was.identifier] || ![n.label isEqual:was.label])) return @[];
  return @[ n ];
}
- (NSString *)_apxName {
  NSString *name = [_query _apxStep];
  return _index == -2 ? [name stringByAppendingString:@" (First Match)"] : _index >= 0 ? [name stringByAppendingFormat:@" (Element at index %ld)", (long)_index] : name;
}
- (NSString *)description { return [self _apxName]; }
- (NSString *)_apxMissing:(ApxUINode *)tree {
  if (_index >= 0) return [NSString stringWithFormat:@"No matches found for Element at index %ld from %@", (long)_index, [_query _apxWords]];
  return [_query _apxMissing:tree];
}
// Three looks, a second apart, as Apple's: what comes late is found, and what never comes fails the test.
- (ApxUINode *)_apxNode:(NSString *)purpose {
  NSString *why = nil;
  for (int i = 0; i < 3; i++) {
    if (i) ApxUIPass(1);
    XCUIApplication *app = self._apxApplication;
    if (!app._apxIsCurrent) {
      why = [NSString stringWithFormat:@"Application %@ is not running", app._apxTargetName];
      break;
    }
    ApxUINode *tree = ApxUITree(app._apxIsSystem);
    if (!tree) {
      if (!ApxUIRunning()) why = [NSString stringWithFormat:@"Application %@ is not running", app._apxTargetName];
      if (!why) return nil;  // that was a failure of its own
      continue;
    }
    NSUInteger generation = ApxUILaunchGeneration();
    NSArray<ApxUINode *> *found = [self _apxIn:tree];
    if (generation != ApxUILaunchGeneration() || !app._apxIsCurrent) { why = @"The application changed while evaluating the query"; break; }
    if (found.count == 1) return found.firstObject;
    if (!found.count) { why = [self _apxMissing:tree]; continue; }
    why = [NSString stringWithFormat:@"Find single matching element. Multiple matching elements found for %@: {(%@)}", [_query _apxWords], [found componentsJoinedByString:@",\n    "]];
  }
  ApxUIFail(@"Failed to %@: %@", purpose, why);
  return nil;
}
- (ApxUINode *)_apxRead:(NSString *)attribute { return [self _apxNode:[NSString stringWithFormat:@"get %@ of %@", attribute, self]]; }

// UNDOCUMENTED (FocusTests) KVC key. Only the responder has focus, even though ancestors can send it text.
- (id)valueForKey:(NSString *)key {
  if (![key isEqual:@"hasKeyboardFocus"]) return [super valueForKey:key];
  ApxUINode *n = [self _apxRead:key];
  return @(n && n->keyboardFocus);
}
- (NSString *)identifier { return [self _apxRead:@"identifier"].identifier ?: @""; }
- (NSString *)label { return [self _apxRead:@"label"].label ?: @""; }
- (NSString *)title { return [self _apxRead:@"title"].title ?: @""; }
- (id)value {  // observed: an empty text field has its placeholder for a value here, and none in a snapshot
  ApxUINode *n = [self _apxRead:@"value"];
  BOOL field = n.elementType == XCUIElementTypeTextField || n.elementType == XCUIElementTypeSecureTextField || n.elementType == XCUIElementTypeSearchField;
  return field && (!n.value || [n.value isEqual:@""]) && n.placeholderValue.length ? n.placeholderValue : n.value;
}
- (NSString *)placeholderValue { return [self _apxRead:@"placeholderValue"].placeholderValue; }
- (CGRect)frame { return [self _apxRead:@"frame"].frame; }
- (XCUIElementType)elementType { return [self _apxRead:@"elementType"].elementType; }
- (BOOL)isEnabled { return [self _apxRead:@"isEnabled"].enabled; }
- (BOOL)isSelected { return [self _apxRead:@"isSelected"].selected; }
- (BOOL)hasFocus { return [self _apxRead:@"hasFocus"].hasFocus; }
- (XCUIUserInterfaceSizeClass)horizontalSizeClass { return [self _apxRead:@"horizontalSizeClass"].horizontalSizeClass; }
- (XCUIUserInterfaceSizeClass)verticalSizeClass { return [self _apxRead:@"verticalSizeClass"].verticalSizeClass; }
- (CGFloat)normalizedSliderPosition {
  ApxUINode *n = [self _apxRead:@"normalizedSliderPosition"];
  if (n && n->position < 0) ApxUIFail(@"Failed to get normalizedSliderPosition of %@: it is no slider", self);
  return n ? fmax(0, n->position) : 0;
}
// Observed: a query finds what is behind a sheet or an alert, and a snapshot does not have it.
static ApxUINode *inFront(ApxUINode *n) {
  NSMutableArray *children = [NSMutableArray array];
  for (ApxUINode *c in n.children) if (!c->behind) [children addObject:inFront(c)];
  n.children = children;
  return n;
}
- (id<XCUIElementSnapshot>)snapshotWithError:(NSError **)error {
  ApxUINode *tree = treeFor(self._apxApplication);
  NSArray<ApxUINode *> *found = tree ? [self _apxIn:tree] : @[];
  if (found.count == 1) return inFront(found.firstObject);
  if (!self._apxApplication._apxIsCurrent) tree = nil;
  if (error) {
    NSString *why = !tree ? [NSString stringWithFormat:@"Application %@ is not running", self._apxApplication._apxTargetName] : found.count ? @"Multiple matching elements found" : [self _apxMissing:tree];
    *error = [NSError errorWithDomain:@"com.apple.dt.xctest.ui-testing.error" code:!tree ? 10001 : found.count ? 10006 : 10008 userInfo:@{NSLocalizedDescriptionKey : why}];
  }
  return nil;
}

- (BOOL)exists {
  ApxUINode *tree = treeFor(self._apxApplication);
  return tree && [self _apxIn:tree].count;
}
- (BOOL)_apxWaitUntil:(BOOL)there timeout:(NSTimeInterval)timeout {
  double end = NSProcessInfo.processInfo.systemUptime + timeout;
  for (;;) {
    if (self.exists == there) return YES;
    double left = end - NSProcessInfo.processInfo.systemUptime;
    if (left <= 0) return NO;
    ApxUIPass(fmin(left, 0.25));
  }
}
- (BOOL)waitForExistenceWithTimeout:(NSTimeInterval)timeout { return [self _apxWaitUntil:YES timeout:timeout]; }
- (BOOL)waitForNonExistenceWithTimeout:(NSTimeInterval)timeout { return [self _apxWaitUntil:NO timeout:timeout]; }
- (BOOL)isHittable {  // observed: of several matches NO, and no failure
  ApxUINode *tree = treeFor(self._apxApplication);
  NSArray<ApxUINode *> *found = tree ? [self _apxIn:tree] : @[];
  return found.count == 1 && self._apxApplication._apxIsCurrent && [ApxUIAsk([NSString stringWithFormat:@"xcui hittable %ld", (long)found.firstObject->number]) isEqual:@"yes"];
}
- (XCUIElementQuery *)descendantsMatchingType:(XCUIElementType)type { return [[XCUIElementQuery alloc] _apxInitWithBase:self type:type children:NO]; }
- (XCUIElementQuery *)childrenMatchingType:(XCUIElementType)type { return [[XCUIElementQuery alloc] _apxInitWithBase:self type:type children:YES]; }
- (XCUIElement *)firstMatch { return _query && _index == -1 ? [[XCUIElement alloc] _apxInitWithQuery:_query index:-2] : self; }
APX_XCUI_QUERIES(QUERY)
- (XCUIElementQuery *)disclosedChildRows { ApxUIUnsupported(@"XCUIElement.disclosedChildRows"); return [self descendantsMatchingType:XCUIElementTypeAny]; }
static void outline(NSMutableString *s, ApxUINode *n, int depth) {
  [s appendFormat:@"%@%@\n", [@"" stringByPaddingToLength:(NSUInteger)depth * 2 withString:@" " startingAtIndex:0], n];
  for (ApxUINode *c in n.children) outline(s, c, depth + 1);
}
- (NSString *)debugDescription {
  ApxUINode *tree = treeFor(self._apxApplication);
  NSArray<ApxUINode *> *found = tree ? [self _apxIn:tree] : @[];
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@\n", self];
  if (!found.count) [s appendString:tree ? @"No matches found\n" : @"The application is not running\n"];
  for (ApxUINode *n in found) { [s appendString:@"Element subtree:\n"]; outline(s, n, 1); }
  if (_query) { [s appendString:@"Query chain:\n"]; [_query _apxDescribe:s tree:tree]; }
  return s;
}
@end
