#ifndef APX_UIWRITINGTOOLS_H
#define APX_UIWRITINGTOOLS_H
#import <UIKit/UITextField.h>
#import <UIKit/UITextView.h>
NS_ASSUME_NONNULL_BEGIN
// Writing Tools need a device that has them. Here there are none: an app is told so, and may say what it would allow.
@class UIWritingToolsCoordinator, UIWritingToolsCoordinatorContext, UITargetedPreview, UIBezierPath, NSTextCheckingResult;
// UNDOCUMENTED: the numbers of all of these.
typedef NS_ENUM(NSInteger, UIWritingToolsBehavior) {
  UIWritingToolsBehaviorNone = -1, UIWritingToolsBehaviorDefault, UIWritingToolsBehaviorComplete, UIWritingToolsBehaviorLimited
};
typedef NS_OPTIONS(NSUInteger, UIWritingToolsResultOptions) {
  UIWritingToolsResultDefault = 0, UIWritingToolsResultPlainText = 1 << 0, UIWritingToolsResultRichText = 1 << 1,
  UIWritingToolsResultList = 1 << 2, UIWritingToolsResultTable = 1 << 3, UIWritingToolsResultPresentationIntent = 1 << 4
};
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorTextUpdateReason) {
  UIWritingToolsCoordinatorTextUpdateReasonTyping, UIWritingToolsCoordinatorTextUpdateReasonUndoRedo
} NS_SWIFT_NAME(UIWritingToolsCoordinator.TextUpdateReason);
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorState) {
  UIWritingToolsCoordinatorStateInactive, UIWritingToolsCoordinatorStateNoninteractive,
  UIWritingToolsCoordinatorStateInteractiveResting, UIWritingToolsCoordinatorStateInteractiveStreaming
} NS_SWIFT_NAME(UIWritingToolsCoordinator.State);
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorContextScope) {
  UIWritingToolsCoordinatorContextScopeUserSelection, UIWritingToolsCoordinatorContextScopeFullDocument,
  UIWritingToolsCoordinatorContextScopeVisibleArea
} NS_SWIFT_NAME(UIWritingToolsCoordinator.ContextScope);
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorTextReplacementReason) {
  UIWritingToolsCoordinatorTextReplacementReasonInteractive, UIWritingToolsCoordinatorTextReplacementReasonNoninteractive,
  UIWritingToolsCoordinatorTextReplacementReasonAccepted, UIWritingToolsCoordinatorTextReplacementReasonRejected,
  UIWritingToolsCoordinatorTextReplacementReasonTemporary
} NS_SWIFT_NAME(UIWritingToolsCoordinator.TextReplacementReason);
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorTextAnimation) {
  UIWritingToolsCoordinatorTextAnimationAnticipate, UIWritingToolsCoordinatorTextAnimationRemove,
  UIWritingToolsCoordinatorTextAnimationInsert, UIWritingToolsCoordinatorTextAnimationIndicateGrammar
} NS_SWIFT_NAME(UIWritingToolsCoordinator.TextAnimation);
typedef NS_ENUM(NSInteger, UIWritingToolsCoordinatorTextDecoration) {
  UIWritingToolsCoordinatorTextDecorationNone, UIWritingToolsCoordinatorTextDecorationGrammarUnderline
} NS_SWIFT_NAME(UIWritingToolsCoordinator.TextDecoration);

NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWritingToolsCoordinator.Context)
@interface UIWritingToolsCoordinatorContext : NSObject
- (instancetype)initWithAttributedString:(NSAttributedString *)attributedString range:(NSRange)range NS_DESIGNATED_INITIALIZER;
@property(nonatomic, copy, readonly) NSAttributedString *attributedString;
@property(nonatomic, readonly) NSRange range;
@property(nonatomic, readonly) NSRange resolvedRange;
@property(nonatomic, strong, readonly) NSUUID *identifier;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWritingToolsCoordinator.AnimationParameters)
@interface UIWritingToolsCoordinatorAnimationParameters : NSObject
@property(nonatomic, readonly) CGFloat duration;
@property(nonatomic, readonly) CGFloat delay;
@property(nonatomic, copy, nullable) void (^progressHandler)(float progress);
@property(nonatomic, copy, nullable) void (^completionHandler)(void);
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWritingToolsCoordinator.Delegate)
@protocol UIWritingToolsCoordinatorDelegate <NSObject>
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
       requestsContextsForScope:(UIWritingToolsCoordinatorContextScope)scope
                     completion:(void (^)(NSArray<UIWritingToolsCoordinatorContext *> *contexts))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
                   replaceRange:(NSRange)range
                      inContext:(UIWritingToolsCoordinatorContext *)context
                   proposedText:(NSAttributedString *)replacementText
                         reason:(UIWritingToolsCoordinatorTextReplacementReason)reason
            animationParameters:(nullable UIWritingToolsCoordinatorAnimationParameters *)animationParameters
                     completion:(void (^)(NSAttributedString *_Nullable text))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
                   selectRanges:(NSArray<NSValue *> *)ranges
                      inContext:(UIWritingToolsCoordinatorContext *)context
                     completion:(void (^)(void))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsBoundingBezierPathsForRange:(NSRange)range
                              inContext:(UIWritingToolsCoordinatorContext *)context
                             completion:(void (^)(NSArray<UIBezierPath *> *paths))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsUnderlinePathsForRange:(NSRange)range
                         inContext:(UIWritingToolsCoordinatorContext *)context
                        completion:(void (^)(NSArray<UIBezierPath *> *paths))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
        prepareForTextAnimation:(UIWritingToolsCoordinatorTextAnimation)textAnimation
                       forRange:(NSRange)range
                      inContext:(UIWritingToolsCoordinatorContext *)context
                     completion:(void (^)(void))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsPreviewForTextAnimation:(UIWritingToolsCoordinatorTextAnimation)textAnimation
                            ofRange:(NSRange)range
                          inContext:(UIWritingToolsCoordinatorContext *)context
                         completion:(void (^)(UITargetedPreview *_Nullable preview))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
            finishTextAnimation:(UIWritingToolsCoordinatorTextAnimation)textAnimation
                       forRange:(NSRange)range
                      inContext:(UIWritingToolsCoordinatorContext *)context
                     completion:(void (^)(void))completion;
@optional
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
              willChangeToState:(UIWritingToolsCoordinatorState)newState
                     completion:(void (^)(void))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsRangeInContextWithIdentifierForPoint:(CGPoint)point
                                      completion:(void (^)(NSRange range, NSUUID *contextID))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsSingleContainerSubrangesOfRange:(NSRange)range
                                  inContext:(UIWritingToolsCoordinatorContext *)context
                                 completion:(void (^)(NSArray<NSValue *> *ranges))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsDecorationContainerViewForRange:(NSRange)range
                                  inContext:(UIWritingToolsCoordinatorContext *)context
                                 completion:(void (^)(UIView *view))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator
    requestsGrammarResultsForContext:(UIWritingToolsCoordinatorContext *)context
                          completion:(void (^)(NSArray<NSTextCheckingResult *> *results))completion;
- (void)writingToolsCoordinator:(UIWritingToolsCoordinator *)writingToolsCoordinator setGrammarCheckingEnabled:(BOOL)enabled;
@end
// It never begins: its state stays inactive, its behaviour is none, and its delegate is asked nothing.
NS_SWIFT_UI_ACTOR
@interface UIWritingToolsCoordinator : NSObject <UIInteraction>
@property(class, nonatomic, assign, readonly) BOOL isWritingToolsAvailable;
- (instancetype)initWithDelegate:(nullable id<UIWritingToolsCoordinatorDelegate>)delegate;
@property(nonatomic, weak, readonly, nullable) id<UIWritingToolsCoordinatorDelegate> delegate;
@property(nonatomic, weak, nullable) UIView *effectContainerView;
@property(nonatomic, weak, nullable) UIView *decorationContainerView;
@property(nonatomic, readonly) UIWritingToolsCoordinatorState state;
@property(nonatomic) UIWritingToolsBehavior preferredBehavior;
@property(nonatomic, readonly) UIWritingToolsBehavior behavior;
@property(nonatomic) UIWritingToolsResultOptions preferredResultOptions;
@property(nonatomic, readonly) UIWritingToolsResultOptions resultOptions;
@property BOOL includesTextListMarkers;
- (void)stopWritingTools;
- (void)updateRange:(NSRange)range
                    withText:(NSAttributedString *)replacementText
                      reason:(UIWritingToolsCoordinatorTextUpdateReason)reason
    forContextWithIdentifier:(NSUUID *)contextID;
- (void)updateForReflowedTextInContextWithIdentifier:(NSUUID *)contextID;
- (NSUUID *)startTextAnimation:(UIWritingToolsCoordinatorTextAnimation)textAnimation
                      forRange:(NSRange)range
                     inContext:(UIWritingToolsCoordinatorContext *)context
              writingDirection:(NSWritingDirection)writingDirection
    NS_SWIFT_NAME(startTextAnimation(_:for:in:writingDirection:));
- (void)cancelTextAnimationsWithIdentifiers:(NSArray<NSUUID *> *)identifiers NS_SWIFT_NAME(cancelTextAnimations(identifiers:));
- (BOOL)showGrammarPresentationForRange:(NSRange)range
                              inContext:(UIWritingToolsCoordinatorContext *)context NS_SWIFT_NAME(showGrammarPresentation(for:in:));
@end
@interface UITextView (UIWritingTools)
@property(nonatomic) UIWritingToolsBehavior writingToolsBehavior;
@property(nonatomic) UIWritingToolsResultOptions allowedWritingToolsResultOptions;
@property(nonatomic, readonly, getter=isWritingToolsActive) BOOL writingToolsActive;
@end
@interface UITextField (UIWritingTools)
@property(nonatomic) UIWritingToolsBehavior writingToolsBehavior;
@property(nonatomic) UIWritingToolsResultOptions allowedWritingToolsResultOptions;
@end
NS_ASSUME_NONNULL_END
#endif
