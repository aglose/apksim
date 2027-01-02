#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@implementation UIWritingToolsCoordinatorContext
@synthesize attributedString = _text, range = _range, identifier = _identifier;
- (instancetype)initWithAttributedString:(NSAttributedString *)text range:(NSRange)range {
  if ((self = [super init])) {
    _text = [text copy];
    _range = range;
    _identifier = [NSUUID UUID];
  }
  return self;
}
- (NSRange)resolvedRange { return _range; }
@end
@implementation UIWritingToolsCoordinatorAnimationParameters
@synthesize progressHandler = _progress, completionHandler = _completion;
- (CGFloat)duration { return 0; }
- (CGFloat)delay { return 0; }
@end
@implementation UIWritingToolsCoordinator {
  __weak UIView *_view;
}
@synthesize delegate = _delegate, effectContainerView = _effects, decorationContainerView = _decorations, preferredBehavior = _behavior,
            preferredResultOptions = _options, includesTextListMarkers = _markers;
+ (BOOL)isWritingToolsAvailable { return NO; }
- (instancetype)initWithDelegate:(id<UIWritingToolsCoordinatorDelegate>)delegate {
  if ((self = [super init])) _delegate = delegate;
  return self;
}
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
- (UIWritingToolsCoordinatorState)state { return UIWritingToolsCoordinatorStateInactive; }
- (UIWritingToolsBehavior)behavior { return UIWritingToolsBehaviorNone; }
- (UIWritingToolsResultOptions)resultOptions { return _options; }
- (void)stopWritingTools {}
- (void)updateRange:(NSRange)range withText:(NSAttributedString *)text reason:(UIWritingToolsCoordinatorTextUpdateReason)reason
    forContextWithIdentifier:(NSUUID *)context {}
- (void)updateForReflowedTextInContextWithIdentifier:(NSUUID *)context {}
- (NSUUID *)startTextAnimation:(UIWritingToolsCoordinatorTextAnimation)animation forRange:(NSRange)range
                     inContext:(UIWritingToolsCoordinatorContext *)context writingDirection:(NSWritingDirection)direction {
  return [NSUUID UUID];
}
- (void)cancelTextAnimationsWithIdentifiers:(NSArray<NSUUID *> *)identifiers {}
- (BOOL)showGrammarPresentationForRange:(NSRange)range inContext:(UIWritingToolsCoordinatorContext *)context { return NO; }
@end

// ---- Conversations ----
@implementation UIConversationEntry
@synthesize text = _text, senderIdentifier = _sender, sentDate = _date, entryIdentifier = _identifier, replyThreadIdentifier = _thread,
            primaryRecipientIdentifiers = _recipients;
- (instancetype)init {
  if ((self = [super init])) {
    _text = _sender = _identifier = @"";
    _date = [NSDate date];
    _recipients = [NSSet set];
  }
  return self;
}
@end
@implementation UIConversationContext
@synthesize threadIdentifier = _thread, entries = _entries, selfIdentifiers = _own, responsePrimaryRecipientIdentifiers = _recipients,
            participantNameByIdentifier = _names;
- (instancetype)init {
  if ((self = [super init])) {
    _thread = @"";
    _entries = @[];
    _own = _recipients = [NSSet set];
    _names = @{};
  }
  return self;
}
@end
@implementation UIMailConversationEntry
@synthesize kind = _kind, responseSecondaryRecipientIdentifiers = _others;
- (instancetype)init {
  if ((self = [super init])) _others = [NSSet set];
  return self;
}
@end
@implementation UIMailConversationContext
@synthesize responseSubject = _subject, responseHasCustomSignature = _signed, responseSecondaryRecipientIdentifiers = _others;
- (instancetype)init {
  if ((self = [super init])) _subject = @"", _others = [NSSet set];
  return self;
}
@end
@implementation UIMessageConversationEntry
@synthesize dataKind = _kind, wasSentBySelf = _own;
@end
@implementation UIMessageConversationContext
@synthesize junk = _junk;
@end

// What a text field and a text view keep of all this.
static id kept(id text, SEL key) { return objc_getAssociatedObject(text, key); }
static void keep(id text, SEL key, id value) { objc_setAssociatedObject(text, key, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
#define TOOLS                                                                                                            \
  -(UIWritingToolsBehavior)writingToolsBehavior { return [kept(self, @selector(writingToolsBehavior)) integerValue]; }   \
  -(void)setWritingToolsBehavior : (UIWritingToolsBehavior)b { keep(self, @selector(writingToolsBehavior), @(b)); }      \
  -(UIWritingToolsResultOptions)allowedWritingToolsResultOptions {                                                       \
    return [kept(self, @selector(allowedWritingToolsResultOptions)) unsignedIntegerValue];                               \
  }                                                                                                                      \
  -(void)setAllowedWritingToolsResultOptions : (UIWritingToolsResultOptions)o {                                          \
    keep(self, @selector(allowedWritingToolsResultOptions), @(o));                                                       \
  }
#define CONVERSATION                                                                                                     \
  -(UIConversationContext *)conversationContext { return kept(self, @selector(conversationContext)); }                   \
  -(void)setConversationContext : (UIConversationContext *)c { keep(self, @selector(conversationContext), c); }
@implementation UITextView (UIWritingTools)
TOOLS
- (BOOL)isWritingToolsActive { return NO; }
@end
@implementation UITextField (UIWritingTools)
TOOLS
@end
@implementation UITextView (UIConversationContext)
CONVERSATION
@end
@implementation UITextField (UIConversationContext)
CONVERSATION
@end
