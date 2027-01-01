// People of what is searched and written, the words that a keyboard may offer, and the palette of a responder.
#import <CoreSpotlight/CoreSpotlight.h>
#import <MessageUI/MessageUI.h>
#import <PencilKit/PencilKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "more.h"

@interface PeoplePage : Page
@end
@interface Keys : UIInputViewController
@end
@implementation Keys
@end
@implementation PeoplePage {
  PKToolPicker *_picker;
  PKCanvasView *_canvas;
  UILabel *_said;
  CSSearchQuery *_query;
  Keys *_keys;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)viewDidLoad {
  [super viewDidLoad];
  _said = [self label:@"no tool" at:CGRectMake(20, 60, 350, 30)];
  CSPerson *ann = [[CSPerson alloc] initWithDisplayName:@"Ann Example" handles:@[ @"ann@example.com" ] handleIdentifier:@"emailAddresses"];
  ann.contactIdentifier = @"contact 1";
  CSPerson *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[CSPerson class] fromData:[NSKeyedArchiver archivedDataWithRootObject:ann requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK([kept.displayName isEqual:@"Ann Example"] && [kept.handles isEqual:@[ @"ann@example.com" ]] && [kept.handleIdentifier isEqual:@"emailAddresses"] && [kept.contactIdentifier isEqual:@"contact 1"], "person");
  CSSearchableItemAttributeSet *set = [[CSSearchableItemAttributeSet alloc] initWithContentType:UTTypeMessage];
  set.title = @"Lunch", set.authors = @[ ann ];
  CSSearchableItem *item = [[CSSearchableItem alloc] initWithUniqueIdentifier:@"lunch" domainIdentifier:nil attributeSet:set];
  [CSSearchableIndex.defaultSearchableIndex indexSearchableItems:@[ item ] completionHandler:^(NSError *e) {
    dispatch_async(dispatch_get_main_queue(), ^{ [self find]; });
  }];

  MFMailDraft *draft = [[MFMailDraft alloc] initWithSubject:@"Hello" body:[[NSAttributedString alloc] initWithString:@"Text"] from:@"a@example.com" to:@[ @"b@example.com" ] cc:@[]];
  CHECK([draft.subject isEqual:@"Hello"] && [draft.body.string isEqual:@"Text"] && [draft.from isEqual:@"a@example.com"] && draft.to.count == 1 && !draft.cc.count, "draft");

  // The palette that the page's state names is there for the canvas inside, which nobody told the picker of.
  _canvas = [[PKCanvasView alloc] initWithFrame:CGRectMake(20, 140, 350, 300)];
  _canvas.drawingPolicy = PKCanvasViewDrawingPolicyAnyInput;
  [self.view addSubview:_canvas];
  _picker = [PKToolPicker new];
  _picker.accessoryItem = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"Extra" image:nil identifier:nil handler:^(UIAction *a) { self->_said.text = @"extra tapped"; }]];
  self.pencilKitResponderState.activeToolPicker = _picker;
  self.pencilKitResponderState.toolPickerVisibility = PKToolPickerVisibilityVisible;
  CHECK(_canvas.pencilKitResponderState.toolPickerVisibility == PKToolPickerVisibilityInherited, "inherited");
  [self button:@"Draw" at:CGRectMake(20, 90, 80, 40) does:^{ [self->_canvas becomeFirstResponder]; }];
  [self button:@"Hide" at:CGRectMake(110, 90, 80, 40) does:^{ self->_canvas.pencilKitResponderState.toolPickerVisibility = PKToolPickerVisibilityHidden; }];
  [self button:@"Tell" at:CGRectMake(200, 90, 80, 40) does:^{
    PKTool *t = [self->_picker.selectedToolItem isKindOfClass:[PKToolPickerInkingItem class]] ? ((PKToolPickerInkingItem *)self->_picker.selectedToolItem).inkingTool : nil;
    self->_said.text = [t isKindOfClass:[PKInkingTool class]] ? [NSString stringWithFormat:@"%@ %@", ((PKInkingTool *)t).inkType, ((PKInkingTool *)t).width == [PKInkingTool maximumWidthForInkType:((PKInkingTool *)t).inkType] ? @"widest" : @"narrower"] : @"no ink";
  }];
}
- (void)find {
  NSMutableArray *found = [NSMutableArray array];
  _query = [[CSSearchQuery alloc] initWithQueryString:@"authors == \"ann*\"c" attributes:@[ @"title", @"authors" ]];
  _query.foundItemsHandler = ^(NSArray<CSSearchableItem *> *items) { @synchronized (found) { [found addObjectsFromArray:items]; } };
  _query.completionHandler = ^(NSError *e) {
    dispatch_async(dispatch_get_main_queue(), ^{
      CSSearchableItem *item = found.firstObject;
      CHECK(!e && [item.attributeSet.authors.firstObject.displayName isEqual:@"Ann Example"], "the author of what was found: %@ %@", found, e);
      [CSSearchableIndex.defaultSearchableIndex deleteAllSearchableItemsWithCompletionHandler:^(NSError *gone) { dispatch_async(dispatch_get_main_queue(), ^{ [self words]; }); }];
    });
  };
  [_query start];
}
- (void)words {
  _keys = [Keys new];
  [_keys requestSupplementaryLexiconWithCompletion:^(UILexicon *lexicon) {  // without the right to read contacts it has no words
    CHECK(NSThread.isMainThread && lexicon.entries, "lexicon");
    NSLog(@"lexicon %lu", (unsigned long)lexicon.entries.count);
    NSLog(@"done People");
  }];
}
@end
