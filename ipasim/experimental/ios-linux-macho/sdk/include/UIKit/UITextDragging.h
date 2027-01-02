// Text that is dragged, dropped and pasted: what a text field and a text view ask their delegates.
#ifndef APX_UITEXTDRAGGING_H
#define APX_UITEXTDRAGGING_H
#import <UIKit/UIDragAndDrop.h>
#import <UIKit/UIPasteControl.h>
#import <UIKit/UITextField.h>
#import <UIKit/UITextInput.h>
#import <UIKit/UITextView.h>
NS_ASSUME_NONNULL_BEGIN
@class NSLayoutManager, NSTextAttachment;
@protocol UITextDraggable, UITextDroppable, UITextPasteConfigurationSupporting;

typedef NS_OPTIONS(NSInteger, UITextDragOptions) {
  UITextDragOptionsNone = 0,
  UITextDragOptionStripTextColorFromPreviews = 1 << 0
};
NS_SWIFT_UI_ACTOR
@protocol UITextDragRequest <NSObject>
@property (nonatomic, readonly) UITextRange *dragRange;
@property (nonatomic, readonly) NSArray<UIDragItem *> *suggestedItems;
@property (nonatomic, readonly) NSArray<UIDragItem *> *existingItems;
@property (nonatomic, readonly, getter=isSelected) BOOL selected;
@property (nonatomic, readonly) id<UIDragSession> dragSession;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextDragDelegate <NSObject>
@optional
- (NSArray<UIDragItem *> *)textDraggableView:(UIView<UITextDraggable> *)textDraggableView itemsForDrag:(id<UITextDragRequest>)dragRequest;
- (nullable UITargetedDragPreview *)textDraggableView:(UIView<UITextDraggable> *)textDraggableView dragPreviewForLiftingItem:(UIDragItem *)item
                                              session:(id<UIDragSession>)session;
- (void)textDraggableView:(UIView<UITextDraggable> *)textDraggableView willAnimateLiftWithAnimator:(id<UIDragAnimating>)animator
                  session:(id<UIDragSession>)session;
- (void)textDraggableView:(UIView<UITextDraggable> *)textDraggableView dragSessionWillBegin:(id<UIDragSession>)session;
- (void)textDraggableView:(UIView<UITextDraggable> *)textDraggableView dragSessionDidEnd:(id<UIDragSession>)session
            withOperation:(UIDropOperation)operation;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextDraggable <UITextInput>
@property (nonatomic, weak, nullable) id<UITextDragDelegate> textDragDelegate;
@property (nonatomic, readonly, nullable) UIDragInteraction *textDragInteraction;
@property (nonatomic, readonly, getter=isTextDragActive) BOOL textDragActive;
@property (nonatomic) UITextDragOptions textDragOptions;
@end

typedef NS_ENUM(NSUInteger, UITextDropAction) {
  UITextDropActionInsert, UITextDropActionReplaceSelection, UITextDropActionReplaceAll
} NS_SWIFT_NAME(UITextDropProposal.Action);
typedef NS_ENUM(NSUInteger, UITextDropProgressMode) {
  UITextDropProgressModeSystem, UITextDropProgressModeCustom
} NS_SWIFT_NAME(UITextDropProposal.ProgressMode);
typedef NS_ENUM(NSUInteger, UITextDropPerformer) {
  UITextDropPerformerView, UITextDropPerformerDelegate
} NS_SWIFT_NAME(UITextDropProposal.Performer);
typedef NS_ENUM(NSUInteger, UITextDropEditability) {
  UITextDropEditabilityNo, UITextDropEditabilityTemporary, UITextDropEditabilityYes
};
NS_SWIFT_UI_ACTOR
@interface UITextDropProposal : UIDropProposal <NSCopying>
@property (nonatomic) UITextDropAction dropAction;
@property (nonatomic) UITextDropProgressMode dropProgressMode;
@property (nonatomic) BOOL useFastSameViewOperations;
@property (nonatomic) UITextDropPerformer dropPerformer;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextDropRequest <NSObject>
@property (nonatomic, readonly) UITextPosition *dropPosition;
@property (nonatomic, readonly) UITextDropProposal *suggestedProposal;
@property (nonatomic, readonly, getter=isSameView) BOOL sameView;
@property (nonatomic, readonly) id<UIDropSession> dropSession;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextDropDelegate <NSObject>
@optional
- (UITextDropEditability)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                 willBecomeEditableForDrop:(id<UITextDropRequest>)drop;
- (UITextDropProposal *)textDroppableView:(UIView<UITextDroppable> *)textDroppableView proposalForDrop:(id<UITextDropRequest>)drop;
- (void)textDroppableView:(UIView<UITextDroppable> *)textDroppableView willPerformDrop:(id<UITextDropRequest>)drop;
- (nullable UITargetedDragPreview *)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                  previewForDroppingAllItemsWithDefault:(UITargetedDragPreview *)defaultPreview;
- (void)textDroppableView:(UIView<UITextDroppable> *)textDroppableView dropSessionDidEnter:(id<UIDropSession>)session;
- (void)textDroppableView:(UIView<UITextDroppable> *)textDroppableView dropSessionDidUpdate:(id<UIDropSession>)session;
- (void)textDroppableView:(UIView<UITextDroppable> *)textDroppableView dropSessionDidExit:(id<UIDropSession>)session;
- (void)textDroppableView:(UIView<UITextDroppable> *)textDroppableView dropSessionDidEnd:(id<UIDropSession>)session;
@end

NS_SWIFT_UI_ACTOR
@protocol UITextPasteItem <NSObject>
@property (nonatomic, readonly) __kindof NSItemProvider *itemProvider;
@property (nonatomic, readonly, nullable) id localObject;
@property (nonatomic, readonly) NSDictionary<NSAttributedStringKey, id> *defaultAttributes;
- (void)setStringResult:(NSString *)string NS_SWIFT_NAME(setResult(string:));
- (void)setAttributedStringResult:(NSAttributedString *)string NS_SWIFT_NAME(setResult(attributedString:));
- (void)setAttachmentResult:(NSTextAttachment *)textAttachment NS_SWIFT_NAME(setResult(attachment:));
- (void)setNoResult;
- (void)setDefaultResult;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextPasteDelegate <NSObject>
@optional
- (void)textPasteConfigurationSupporting:(id<UITextPasteConfigurationSupporting>)textPasteConfigurationSupporting
                      transformPasteItem:(id<UITextPasteItem>)item NS_SWIFT_NAME(textPasteConfigurationSupporting(_:transform:));
- (NSAttributedString *)textPasteConfigurationSupporting:(id<UITextPasteConfigurationSupporting>)textPasteConfigurationSupporting
                            combineItemAttributedStrings:(NSArray<NSAttributedString *> *)itemStrings
                                                forRange:(UITextRange *)textRange;
- (UITextRange *)textPasteConfigurationSupporting:(id<UITextPasteConfigurationSupporting>)textPasteConfigurationSupporting
                 performPasteOfAttributedString:(NSAttributedString *)attributedString
                                          toRange:(UITextRange *)textRange;
- (BOOL)textPasteConfigurationSupporting:(id<UITextPasteConfigurationSupporting>)textPasteConfigurationSupporting
    shouldAnimatePasteOfAttributedString:(NSAttributedString *)attributedString
                                 toRange:(UITextRange *)textRange;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextPasteConfigurationSupporting <UIPasteConfigurationSupporting>
@property (nonatomic, weak, nullable) id<UITextPasteDelegate> pasteDelegate;
@end
NS_SWIFT_UI_ACTOR
@protocol UITextDroppable <UITextInput, UITextPasteConfigurationSupporting>
@property (nonatomic, weak, nullable) id<UITextDropDelegate> textDropDelegate;
@property (nonatomic, readonly, nullable) UIDropInteraction *textDropInteraction;
@property (nonatomic, readonly, getter=isTextDropActive) BOOL textDropActive;
@end
@interface UITextView (UITextDragAndDrop) <UITextDraggable, UITextDroppable>
@end
@interface UITextField (UITextDragAndDrop) <UITextDraggable, UITextDroppable>
@end

NS_SWIFT_UI_ACTOR
@interface UITextDragPreviewRenderer : NSObject
- (instancetype)initWithLayoutManager:(NSLayoutManager *)layoutManager range:(NSRange)range;
- (instancetype)initWithLayoutManager:(NSLayoutManager *)layoutManager range:(NSRange)range unifyRects:(BOOL)unifyRects NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSLayoutManager *layoutManager;
@property (nonatomic, readonly) UIImage *image;
@property (nonatomic, readonly) CGRect firstLineRect;
@property (nonatomic, readonly) CGRect bodyRect;
@property (nonatomic, readonly) CGRect lastLineRect;
- (void)adjustFirstLineRect:(inout CGRect *)firstLineRect
                   bodyRect:(inout CGRect *)bodyRect
               lastLineRect:(inout CGRect *)lastLineRect
                 textOrigin:(CGPoint)origin NS_SWIFT_NAME(adjust(firstLineRect:bodyRect:lastLineRect:textOrigin:));
@end
NS_ASSUME_NONNULL_END
#endif
