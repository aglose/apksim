#import "UIKitCore_Private.h"

@implementation UIEventAttribution
@synthesize sourceIdentifier = _source, destinationURL = _destination, sourceDescription = _what, purchaser = _purchaser;
- (instancetype)initWithSourceIdentifier:(uint8_t)source destinationURL:(NSURL *)destination
                       sourceDescription:(NSString *)what purchaser:(NSString *)purchaser {
  if ((self = [super init])) {
    _source = source;
    _destination = [destination copy];
    _what = [what copy];
    _purchaser = [purchaser copy];
  }
  return self;
}
- (NSURL *)reportEndpoint { return nil; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
// It lies over what is tapped and takes no touch itself.
@implementation UIEventAttributionView
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) self.userInteractionEnabled = NO;
  return self;
}
@end

@implementation UITextInputContext
@synthesize pencilInputExpected = _pencil, dictationInputExpected = _dictation, hardwareKeyboardInputExpected = _keys;
+ (UITextInputContext *)current {
  static UITextInputContext *one;
  return one ?: (one = [self new]);
}
@end

@implementation UIToolTipConfiguration
@synthesize toolTip = _words, sourceRect = _rect;
+ (instancetype)configurationWithToolTip:(NSString *)words { return [self configurationWithToolTip:words inRect:CGRectNull]; }
+ (instancetype)configurationWithToolTip:(NSString *)words inRect:(CGRect)rect {
  UIToolTipConfiguration *c = [(id)[self alloc] init];
  c->_words = [words copy];
  c->_rect = rect;
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UIToolTipInteraction {
  __weak UIView *_view;
}
@synthesize delegate = _delegate, enabled = _enabled, defaultToolTip = _words;
- (instancetype)init {
  if ((self = [super init])) _enabled = YES;
  return self;
}
- (instancetype)initWithDefaultToolTip:(NSString *)words {
  if ((self = [self init])) _words = [words copy];
  return self;
}
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end
