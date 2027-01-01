// The main menu, which nobody sees, and the builder that changes it. Its key commands work with a keyboard (UIKeyCommand.m).
#import "UIKitCore_Private.h"
#include "apx.h"

// UNDOCUMENTED: the values of the identifiers.
#define MENU(name) UIMenuIdentifier const UIMenu##name = @"apx.menu." #name
MENU(Root);
MENU(Application);
MENU(File);
MENU(Edit);
MENU(View);
MENU(Window);
MENU(Help);
MENU(About);
MENU(Preferences);
MENU(Services);
MENU(Hide);
MENU(Quit);
MENU(NewItem);
MENU(NewScene);
MENU(Open);
MENU(OpenRecent);
MENU(Close);
MENU(Print);
MENU(Document);
MENU(UndoRedo);
MENU(StandardEdit);
MENU(Find);
MENU(FindPanel);
MENU(Replace);
MENU(Share);
MENU(TextStyle);
MENU(Spelling);
MENU(SpellingPanel);
MENU(SpellingOptions);
MENU(Substitutions);
MENU(SubstitutionsPanel);
MENU(SubstitutionOptions);
MENU(Transformations);
MENU(Speech);
MENU(Lookup);
MENU(Learn);
MENU(Format);
MENU(Font);
MENU(TextSize);
MENU(TextColor);
MENU(TextStylePasteboard);
MENU(Text);
MENU(AutoFill);
MENU(WritingDirection);
MENU(Alignment);
MENU(Toolbar);
MENU(Sidebar);
MENU(Fullscreen);
MENU(MinimizeAndZoom);
MENU(BringAllToFront);

// An element and those in it, while the tree is being changed.
@interface ApxMenuNode : NSObject {
 @public
  UIMenuElement *element;  // of a menu: its title and options
  NSMutableArray<ApxMenuNode *> *children;  // nil: it is no menu
}
@end
@implementation ApxMenuNode
@end
enum { MOST_DEPTH = 32 };
static ApxMenuNode *node(UIMenuElement *e, int depth) {
  ApxMenuNode *n = [ApxMenuNode new];
  n->element = e;
  if (![e isKindOfClass:UIMenu.class]) return n;
  n->children = [NSMutableArray array];
  if (depth < MOST_DEPTH) for (UIMenuElement *c in ((UIMenu *)e).children) [n->children addObject:node(c, depth + 1)];
  return n;
}
static UIMenuElement *element(ApxMenuNode *n) {
  if (!n->children) return n->element;
  NSMutableArray *children = [NSMutableArray array];
  for (ApxMenuNode *c in n->children) [children addObject:element(c)];
  return [(UIMenu *)n->element menuByReplacingChildren:children];
}
static NSArray<ApxMenuNode *> *nodes(NSArray<UIMenuElement *> *elements) {
  NSMutableArray *all = [NSMutableArray array];
  for (UIMenuElement *e in elements) [all addObject:node(e, 0)];
  return all;
}

@interface ApxMenuBuilder : NSObject <UIMenuBuilder> {
 @public
  ApxMenuNode *_root;
}
@property (nonatomic, readonly) UIMenuSystem *system;
@end
typedef BOOL (^Found)(ApxMenuNode *n);
@implementation ApxMenuBuilder
- (instancetype)_apxInitWithSystem:(UIMenuSystem *)system root:(UIMenu *)root __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _system = system, _root = node(root, 0);
  return self;
}
// The first element that is meant, and what it is in (nil for the root).
static ApxMenuNode *find(ApxMenuNode *in, Found is, ApxMenuNode *__strong *parent) {
  for (ApxMenuNode *n in in->children) {
    if (is(n)) {
      if (parent) *parent = in;
      return n;
    }
    ApxMenuNode *deeper = find(n, is, parent);
    if (deeper) return deeper;
  }
  return nil;
}
static Found menu(UIMenuIdentifier i) { return ^(ApxMenuNode *n) { return (BOOL)([n->element isKindOfClass:UIMenu.class] && [((UIMenu *)n->element).identifier isEqualToString:i]); }; }
static Found action(UIActionIdentifier i) { return ^(ApxMenuNode *n) { return (BOOL)([n->element isKindOfClass:UIAction.class] && [((UIAction *)n->element).identifier isEqualToString:i]); }; }
static Found command(SEL a, id list) {
  return ^(ApxMenuNode *n) {
    UICommand *c = (UICommand *)n->element;
    return (BOOL)([c isKindOfClass:UICommand.class] && c.action == a && (c.propertyList == list || [c.propertyList isEqual:list]));
  };
}
- (ApxMenuNode *)_apxFind:(Found)is parent:(ApxMenuNode *__strong *)parent { return is(_root) ? _root : find(_root, is, parent); }
// Puts the elements in the place of the one that is meant, before it or after it. Nothing happens without it.
- (void)_apxPut:(NSArray<UIMenuElement *> *)elements at:(Found)is instead:(BOOL)instead after:(BOOL)after {
  ApxMenuNode *parent, *n = [self _apxFind:is parent:&parent];
  if (!parent) return;
  NSUInteger i = [parent->children indexOfObjectIdenticalTo:n];
  if (instead) [parent->children removeObjectAtIndex:i];
  NSArray *new = nodes(elements);
  [parent->children insertObjects:new atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(i + (after ? 1 : 0), new.count)]];
}
- (void)_apxPut:(NSArray<UIMenuElement *> *)elements in:(UIMenuIdentifier)i atEnd:(BOOL)end {
  ApxMenuNode *n = [self _apxFind:menu(i) parent:NULL];
  NSArray *new = nodes(elements);
  if (n) [n->children insertObjects:new atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(end ? n->children.count : 0, new.count)]];
}
- (UIMenuElement *)_apxElement:(Found)is {
  ApxMenuNode *n = [self _apxFind:is parent:NULL];
  return n ? element(n) : nil;
}
- (UIMenu *)menuForIdentifier:(UIMenuIdentifier)i { return (UIMenu *)[self _apxElement:menu(i)]; }
- (UIAction *)actionForIdentifier:(UIActionIdentifier)i { return (UIAction *)[self _apxElement:action(i)]; }
- (UICommand *)commandForAction:(SEL)a propertyList:(id)list { return (UICommand *)[self _apxElement:command(a, list)]; }
- (void)replaceMenuForIdentifier:(UIMenuIdentifier)i withMenu:(UIMenu *)m {
  if (menu(i)(_root)) _root = node(m, 0);
  else [self _apxPut:@[ m ] at:menu(i) instead:YES after:NO];
}
- (void)replaceMenuForIdentifier:(UIMenuIdentifier)i withElements:(NSArray<UIMenuElement *> *)e { [self _apxPut:e at:menu(i) instead:YES after:NO]; }
- (void)replaceActionForIdentifier:(UIActionIdentifier)i withElements:(NSArray<UIMenuElement *> *)e { [self _apxPut:e at:action(i) instead:YES after:NO]; }
- (void)replaceCommandForAction:(SEL)a propertyList:(id)list withElements:(NSArray<UIMenuElement *> *)e { [self _apxPut:e at:command(a, list) instead:YES after:NO]; }
- (void)replaceChildrenOfMenuForIdentifier:(UIMenuIdentifier)i fromChildrenBlock:(NSArray<UIMenuElement *> *(NS_NOESCAPE ^)(NSArray<UIMenuElement *> *))block {
  ApxMenuNode *n = [self _apxFind:menu(i) parent:NULL];
  if (n) n->children = [nodes(block(((UIMenu *)element(n)).children)) mutableCopy];
}
- (void)insertSiblingMenu:(UIMenu *)m beforeMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:@[ m ] at:menu(i) instead:NO after:NO]; }
- (void)insertSiblingMenu:(UIMenu *)m afterMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:@[ m ] at:menu(i) instead:NO after:YES]; }
- (void)insertChildMenu:(UIMenu *)m atStartOfMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:@[ m ] in:i atEnd:NO]; }
- (void)insertChildMenu:(UIMenu *)m atEndOfMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:@[ m ] in:i atEnd:YES]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e beforeMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:e at:menu(i) instead:NO after:NO]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e afterMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:e at:menu(i) instead:NO after:YES]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e beforeActionForIdentifier:(UIActionIdentifier)i { [self _apxPut:e at:action(i) instead:NO after:NO]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e afterActionForIdentifier:(UIActionIdentifier)i { [self _apxPut:e at:action(i) instead:NO after:YES]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e beforeCommandForAction:(SEL)a propertyList:(id)list { [self _apxPut:e at:command(a, list) instead:NO after:NO]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e afterCommandForAction:(SEL)a propertyList:(id)list { [self _apxPut:e at:command(a, list) instead:NO after:YES]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e atStartOfMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:e in:i atEnd:NO]; }
- (void)insertElements:(NSArray<UIMenuElement *> *)e atEndOfMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:e in:i atEnd:YES]; }
- (void)removeMenuForIdentifier:(UIMenuIdentifier)i { [self _apxPut:@[] at:menu(i) instead:YES after:NO]; }
- (void)removeActionForIdentifier:(UIActionIdentifier)i { [self _apxPut:@[] at:action(i) instead:YES after:NO]; }
- (void)removeCommandForAction:(SEL)a propertyList:(id)list { [self _apxPut:@[] at:command(a, list) instead:YES after:NO]; }
@end

// ---- Systems ----
static UIMenu *part(UIMenuIdentifier i, NSString *title, UIMenuOptions options, NSArray<UIMenu *> *children) {
  return [UIMenu menuWithTitle:title image:nil identifier:i options:options children:children];
}
// UNDOCUMENTED: which menu is in which, and their titles, which are English ones. They have no elements of their own: the editing keys work without them.
static UIMenu *standard(UIMainMenuSystemConfiguration *config) {
  NSMutableSet<UIMenuIdentifier> *left = [NSMutableSet set];
  void (^leave)(UIMenuSystemElementGroupPreference, NSArray *) = ^(UIMenuSystemElementGroupPreference p, NSArray *menus) {
    if (p == UIMenuSystemElementGroupPreferenceRemoved) [left addObjectsFromArray:menus];
  };
  leave(config.newScenePreference, @[ UIMenuNewScene ]), leave(config.documentPreference, @[ UIMenuDocument ]), leave(config.printingPreference, @[ UIMenuPrint ]);
  leave(config.findingPreference, @[ UIMenuFind, UIMenuReplace ]), leave(config.toolbarPreference, @[ UIMenuToolbar ]), leave(config.sidebarPreference, @[ UIMenuSidebar ]);
  leave(config.textFormattingPreference, @[ UIMenuFormat ]);
  UIMenuSystemFindElementGroupConfigurationStyle find = config.findingConfiguration.style;
  if (find == UIMenuSystemFindElementGroupConfigurationStyleSearch || find == UIMenuSystemFindElementGroupConfigurationStyleNonEditableText) [left addObject:UIMenuReplace];
  UIMenu *(^group)(UIMenuIdentifier) = ^(UIMenuIdentifier i) { return part(i, @"", UIMenuOptionsDisplayInline, @[]); };
  UIMenu *(^groups)(UIMenuIdentifier, NSString *, NSArray<UIMenuIdentifier> *) = ^(UIMenuIdentifier i, NSString *title, NSArray<UIMenuIdentifier> *in) {
    NSMutableArray *all = [NSMutableArray array];
    for (UIMenuIdentifier each in in) if (![left containsObject:each]) [all addObject:group(each)];
    return part(i, title, 0, all);
  };
  UIMenu *whole = part(UIMenuRoot, @"", 0, @[
    groups(UIMenuApplication, @"Application", @[ UIMenuAbout, UIMenuPreferences, UIMenuServices, UIMenuHide, UIMenuQuit ]),
    groups(UIMenuFile, @"File", @[ UIMenuNewItem, UIMenuNewScene, UIMenuOpen, UIMenuOpenRecent, UIMenuClose, UIMenuDocument, UIMenuPrint ]),
    groups(UIMenuEdit, @"Edit", @[ UIMenuUndoRedo, UIMenuStandardEdit, UIMenuFind, UIMenuReplace, UIMenuShare, UIMenuSpelling, UIMenuSubstitutions, UIMenuTransformations, UIMenuSpeech, UIMenuLookup, UIMenuLearn, UIMenuAutoFill ]),
    groups(UIMenuFormat, @"Format", @[ UIMenuFont, UIMenuText ]),
    groups(UIMenuView, @"View", @[ UIMenuToolbar, UIMenuSidebar, UIMenuFullscreen ]),
    groups(UIMenuWindow, @"Window", @[ UIMenuMinimizeAndZoom, UIMenuBringAllToFront ]),
    groups(UIMenuHelp, @"Help", @[]),
  ]);
  if (![left containsObject:UIMenuFormat]) return whole;
  return [whole menuByReplacingChildren:[whole.children filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIMenu *m, NSDictionary *b) { return ![m.identifier isEqualToString:UIMenuFormat]; }]]];
}
@implementation UIMenuSystemFindElementGroupConfiguration
@end
@implementation UIMainMenuSystemConfiguration
- (instancetype)init {
  if ((self = [super init])) _findingConfiguration = [(id)[UIMenuSystemFindElementGroupConfiguration alloc] init];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIMainMenuSystemConfiguration *c = [[self.class allocWithZone:zone] init];
  c->_newScenePreference = _newScenePreference, c->_documentPreference = _documentPreference, c->_printingPreference = _printingPreference, c->_findingPreference = _findingPreference;
  c->_toolbarPreference = _toolbarPreference, c->_sidebarPreference = _sidebarPreference, c->_inspectorPreference = _inspectorPreference, c->_textFormattingPreference = _textFormattingPreference;
  c->_findingConfiguration.style = _findingConfiguration.style;
  return c;
}
@end
@interface UIMenuSystem ()
- (instancetype)_apxInit __attribute__((objc_method_family(init)));
@end
static NSArray<UIKeyCommand *> *gCommands;
static BOOL gWaits;
static void collect(NSArray<UIMenuElement *> *elements, NSMutableArray *into, int depth) {
  for (UIMenuElement *e in elements)
    if ([e isKindOfClass:UIKeyCommand.class]) [into addObject:e];
    else if ([e isKindOfClass:UIMenu.class] && depth < MOST_DEPTH) collect(((UIMenu *)e).children, into, depth + 1);
}
@implementation UIMenuSystem
- (instancetype)_apxInit { return [super init]; }
+ (UIMenuSystem *)mainSystem { return UIMainMenuSystem.sharedSystem; }
+ (UIMenuSystem *)contextSystem { return UIContextMenuSystem.sharedSystem; }
- (void)setNeedsRebuild {}
- (void)setNeedsRevalidate {}  // a command is validated whenever its keys are pressed
@end
@implementation UIMainMenuSystem {
  UIMainMenuSystemConfiguration *_configuration;
  void (^_build)(id<UIMenuBuilder>);
  BOOL _building;
}
- (void)setBuildConfiguration:(UIMainMenuSystemConfiguration *)c buildHandler:(void (^)(id<UIMenuBuilder>))handler {
  if (_building) [NSException raise:NSInternalInconsistencyException format:@"The configuration of the main menu cannot change while the menu is built"];
  _configuration = [c copy], _build = [handler copy];
  [self setNeedsRebuild];
}
+ (UIMainMenuSystem *)sharedSystem {
  static UIMainMenuSystem *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [[self alloc] _apxInit]; });
  return one;
}
- (void)setNeedsRebuild {  // several calls make one new menu
  if (gWaits) return;
  gWaits = YES;
  dispatch_async(dispatch_get_main_queue(), ^{
    gWaits = NO;
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return;
    ApxMenuBuilder *b = [[ApxMenuBuilder alloc] _apxInitWithSystem:self root:standard(self->_configuration)];
    self->_building = YES;
    if (self->_build) self->_build(b);
    else {
      [app buildMenuWithBuilder:b];
      if (app.nextResponder) [app.nextResponder buildMenuWithBuilder:b];
    }
    self->_building = NO;
    NSMutableArray *all = [NSMutableArray array];
    collect(((UIMenu *)element(b->_root)).children, all, 0);
    gCommands = all;
  });
}
@end
@implementation UIContextMenuSystem
+ (UIContextMenuSystem *)sharedSystem {
  static UIContextMenuSystem *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [[self alloc] _apxInit]; });
  return one;
}
@end
NSArray<UIKeyCommand *> *ApxMenuKeyCommands(void) { return gCommands; }
