// Pasting by way of item providers: every item is given to the paste delegate, which answers now or later, the strings
// are put together and go into the text at once.
#import "TextDrag_Private.h"
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIKit.h>
#include "apx.h"

static void on_main(dispatch_block_t block) {
  if (NSThread.isMainThread) block();
  else dispatch_async(dispatch_get_main_queue(), block);
}
@interface ApxPasteItem : NSObject <UITextPasteItem> {
 @package
  void (^_answer)(NSAttributedString *);  // once
  __weak ApxTextView *_view;
}
@property (nonatomic, strong) NSItemProvider *itemProvider;
@property (nonatomic, strong) id localObject;
@property (nonatomic, strong) NSDictionary<NSAttributedStringKey, id> *defaultAttributes;
@end
@implementation ApxPasteItem
- (void)_apxAnswer:(NSAttributedString *)text {
  on_main(^{
    void (^answer)(NSAttributedString *) = self->_answer;
    self->_answer = nil;
    if (answer) answer(text);
  });
}
- (void)setStringResult:(NSString *)string {
  [self _apxAnswer:[[NSAttributedString alloc] initWithString:string ?: @"" attributes:_defaultAttributes]];
}
- (void)setAttributedStringResult:(NSAttributedString *)string { [self _apxAnswer:[string copy]]; }
- (void)setAttachmentResult:(NSTextAttachment *)attachment {
  [self _apxAnswer:attachment ? [NSAttributedString attributedStringWithAttachment:attachment] : nil];
}
- (void)setNoResult { [self _apxAnswer:nil]; }
- (void)setDefaultResult {
  BOOL rich = _view.allowsEditingTextAttributes;
  if ([_localObject isKindOfClass:NSAttributedString.class])
    return rich ? [self setAttributedStringResult:_localObject] : [self setStringResult:[_localObject string]];
  if ([_localObject isKindOfClass:NSString.class]) return [self setStringResult:_localObject];
  if ([_itemProvider canLoadObjectOfClass:NSString.class]) {
    [_itemProvider loadObjectOfClass:NSString.class completionHandler:^(id text, NSError *error) {
      if (text) [self setStringResult:text];
      else [self setNoResult];
    }];
  } else if (rich && [_itemProvider canLoadObjectOfClass:UIImage.class]) {
    [_itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id image, NSError *error) {
      if (!image) return [self setNoResult];
      NSTextAttachment *a = [NSTextAttachment new];
      a.image = image;
      [self setAttachmentResult:a];
    }];
  } else {
    [self setNoResult];
  }
}
@end

BOOL apx_text_put(ApxTextView *view, NSRange range, NSAttributedString *text, BOOL lent) {
  if (![view _apxMayEdit] && !lent) return NO;
  NSString *plain = [view _apxPasted:text.string];
  if (![view _apxMayReplace:range with:plain]) return NO;
  [view _apxReplace:range with:[view isKindOfClass:UITextView.class] ? (id)text : plain];
  return YES;
}
BOOL apx_text_has_paste(ApxTextView *view) { return view.pasteDelegate || view.pasteConfiguration; }
BOOL apx_text_takes(ApxTextView *view, NSArray<NSItemProvider *> *providers) {
  if (view.pasteConfiguration) return [view canPasteItemProviders:providers];
  for (NSItemProvider *p in providers)
    if ([p canLoadObjectOfClass:NSString.class] ||
        (view.allowsEditingTextAttributes && [view isKindOfClass:UITextView.class] && [p canLoadObjectOfClass:UIImage.class]))
      return YES;
  return NO;
}

static BOOL insert(ApxTextView *view, NSArray<NSAttributedString *> *strings, NSRange range, BOOL lent) {
  if (!strings.count || !view) return NO;
  id<UITextPasteDelegate> d = view.pasteDelegate;
  range = [view _apxClamp:range];  // time may have passed
  UITextRange *at = [view _apxRange:range];
  NSAttributedString *all;
  if ([d respondsToSelector:@selector(textPasteConfigurationSupporting:combineItemAttributedStrings:forRange:)]) {
    all = [d textPasteConfigurationSupporting:view combineItemAttributedStrings:strings forRange:at];
  } else {  // UNDOCUMENTED: each on a line of its own
    NSMutableAttributedString *lines = [NSMutableAttributedString new];
    for (NSAttributedString *s in strings) {
      if (lines.length) [lines appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:view.typingAttributes]];
      [lines appendAttributedString:s];
    }
    all = lines;
  }
  if (!all.length) return NO;
  BOOL slowly = [d respondsToSelector:@selector(textPasteConfigurationSupporting:shouldAnimatePasteOfAttributedString:toRange:)] &&
                [d textPasteConfigurationSupporting:view shouldAnimatePasteOfAttributedString:all toRange:at];
  if ([d respondsToSelector:@selector(textPasteConfigurationSupporting:performPasteOfAttributedString:toRange:)]) {
    UITextRange *new = [d textPasteConfigurationSupporting:view performPasteOfAttributedString:all toRange:at];
    if (new) [view _apxSelect:NSMakeRange(NSMaxRange([view _apxRangeOf:new]), 0)];
    return YES;
  }
  __block BOOL done = NO;
  void (^put)(void) = ^{ done = apx_text_put(view, range, all, lent); };
  if (slowly && view.window)
    [UIView transitionWithView:view duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:put completion:nil];
  else put();
  return done;
}

void apx_text_paste(ApxTextView *view, NSArray<NSItemProvider *> *providers, NSArray *locals, NSRange range, BOOL lent, void (^done)(BOOL put)) {
  NSUInteger n = providers.count;
  id<UITextPasteDelegate> d = view.pasteDelegate;
  NSMutableArray *answers = [NSMutableArray array];
  __block NSUInteger left = n;
  __weak ApxTextView *weak = view;
  void (^finish)(void) = ^{
    [answers removeObjectIdenticalTo:NSNull.null];
    BOOL put = insert(weak, answers, range, lent);
    if (done) done(put);
  };
  if (!n) return finish();
  for (NSUInteger i = 0; i < n; i++) [answers addObject:NSNull.null];
  for (NSUInteger i = 0; i < n; i++) {
    ApxPasteItem *item = [ApxPasteItem new];
    item->_view = view;
    item.itemProvider = providers[i];
    item.localObject = i < locals.count && locals[i] != NSNull.null ? locals[i] : nil;
    item.defaultAttributes = view.typingAttributes ?: @{};
    item->_answer = ^(NSAttributedString *text) {
      if (text) answers[i] = text;
      if (!--left) finish();
    };
    if ([d respondsToSelector:@selector(textPasteConfigurationSupporting:transformPasteItem:)])
      [d textPasteConfigurationSupporting:view transformPasteItem:item];
    else [item setDefaultResult];
  }
}
