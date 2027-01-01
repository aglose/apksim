#ifndef APX_UIFINDINTERACTION_H
#define APX_UIFINDINTERACTION_H
#import <UIKit/UIInteraction.h>
#import <UIKit/UIMenu.h>
#import <UIKit/UITextInput.h>
NS_ASSUME_NONNULL_BEGIN
@class UIFindInteraction, UIFindSession, UITextSearchOptions, UIView;

typedef NS_ENUM(NSInteger, UITextSearchFoundTextStyle) {
  UITextSearchFoundTextStyleNormal, UITextSearchFoundTextStyleFound, UITextSearchFoundTextStyleHighlighted,
};
typedef NS_ENUM(NSInteger, UITextSearchMatchMethod) {
  UITextSearchMatchMethodContains, UITextSearchMatchMethodStartsWith, UITextSearchMatchMethodFullWord,
} NS_SWIFT_NAME(UITextSearchOptions.WordMatchMethod);
NS_SWIFT_UI_ACTOR
@interface UITextSearchOptions : NSObject
@property (nonatomic, readonly) UITextSearchMatchMethod wordMatchMethod;
@property (nonatomic, readonly) NSStringCompareOptions stringCompareOptions;
@end

typedef id<NSCopying, NSObject> UITextSearchDocumentIdentifier NS_REFINED_FOR_SWIFT;
@protocol UITextSearchAggregator <NSObject>
@property (readonly) NSOrderedSet<UITextRange *> *allFoundRanges;
- (void)foundRange:(UITextRange *)range forSearchString:(NSString *)string inDocument:(nullable UITextSearchDocumentIdentifier)document;
- (void)finishedSearching;
- (void)invalidateFoundRange:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document;
- (void)invalidate;
@end
NS_REFINED_FOR_SWIFT NS_SWIFT_UI_ACTOR
@protocol UITextSearching <NSObject>
@property (readonly, nullable) UITextRange *selectedTextRange;
- (NSComparisonResult)compareFoundRange:(UITextRange *)foundRange toRange:(UITextRange *)toRange
                             inDocument:(nullable UITextSearchDocumentIdentifier)document;
- (void)performTextSearchWithQueryString:(NSString *)string usingOptions:(UITextSearchOptions *)options
                        resultAggregator:(id<UITextSearchAggregator>)aggregator;
- (void)decorateFoundTextRange:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document
                    usingStyle:(UITextSearchFoundTextStyle)style;
- (void)clearAllDecoratedFoundText;
@optional
@property (nonatomic, readonly) BOOL supportsTextReplacement;
@property (readonly, nullable) UITextSearchDocumentIdentifier selectedTextSearchDocument;
- (void)willHighlightFoundTextRange:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document;
- (void)scrollRangeToVisible:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document;
- (NSComparisonResult)compareOrderFromDocument:(UITextSearchDocumentIdentifier)fromDocument
                                    toDocument:(UITextSearchDocumentIdentifier)toDocument;
- (BOOL)shouldReplaceFoundTextInRange:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document
                             withText:(NSString *)replacementText;
- (void)replaceFoundTextInRange:(UITextRange *)range inDocument:(nullable UITextSearchDocumentIdentifier)document
                       withText:(NSString *)replacementText;
- (void)replaceAllOccurrencesOfQueryString:(NSString *)queryString usingOptions:(UITextSearchOptions *)options
                                  withText:(NSString *)replacementText;
@end

typedef NS_ENUM(NSInteger, UIFindSessionSearchResultDisplayStyle) {
  UIFindSessionSearchResultDisplayStyleCurrentAndTotal, UIFindSessionSearchResultDisplayStyleTotal,
  UIFindSessionSearchResultDisplayStyleNone,
} NS_SWIFT_NAME(UIFindSession.SearchResultDisplayStyle);
NS_SWIFT_UI_ACTOR
@interface UIFindSession : NSObject
@property (nonatomic, readonly) NSInteger resultCount;
@property (nonatomic, readonly) NSInteger highlightedResultIndex;
@property (nonatomic) UIFindSessionSearchResultDisplayStyle searchResultDisplayStyle;
@property (nonatomic, readonly) BOOL supportsReplacement;
@property (nonatomic, readonly) BOOL allowsReplacementForCurrentlyHighlightedResult;
- (void)performSearchWithQuery:(NSString *)query options:(nullable UITextSearchOptions *)options NS_SWIFT_NAME(performSearch(query:options:));
- (void)performSingleReplacementWithSearchQuery:(NSString *)searchQuery replacementString:(NSString *)replacementString
                                        options:(nullable UITextSearchOptions *)options
    NS_SWIFT_NAME(performSingleReplacement(query:replacementString:options:));
- (void)replaceAllInstancesOfSearchQuery:(NSString *)searchQuery withReplacementString:(NSString *)replacementString
                                 options:(nullable UITextSearchOptions *)options
    NS_SWIFT_NAME(replaceAll(searchQuery:replacementString:options:));
- (void)highlightNextResultInDirection:(UITextStorageDirection)direction NS_SWIFT_NAME(highlightNextResult(in:));
- (void)invalidateFoundResults;
@end
NS_SWIFT_UI_ACTOR
@interface UITextSearchingFindSession : UIFindSession
@property (nonatomic, weak, readonly, nullable) id<UITextSearching> searchableObject;
- (instancetype)initWithSearchableObject:(id<UITextSearching>)searchableObject NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

NS_SWIFT_UI_ACTOR
@protocol UIFindInteractionDelegate <NSObject>
- (nullable UIFindSession *)findInteraction:(UIFindInteraction *)interaction sessionForView:(UIView *)view;
@optional
- (void)findInteraction:(UIFindInteraction *)interaction didBeginFindSession:(UIFindSession *)session;
- (void)findInteraction:(UIFindInteraction *)interaction didEndFindSession:(UIFindSession *)session;
@end
NS_SWIFT_UI_ACTOR
@interface UIFindInteraction : NSObject <UIInteraction>
@property (nonatomic, readonly, getter=isFindNavigatorVisible) BOOL findNavigatorVisible;
@property (nonatomic, readonly, nullable) UIFindSession *activeFindSession;
@property (nonatomic, copy, nullable) NSString *searchText;
@property (nonatomic, copy, nullable) NSString *replacementText;
@property (nonatomic, copy, nullable) UIMenu *_Nullable (^optionsMenuProvider)(NSArray<UIMenuElement *> *defaultOptions);
@property (nonatomic, weak, readonly, nullable) id<UIFindInteractionDelegate> delegate;
- (instancetype)initWithSessionDelegate:(id<UIFindInteractionDelegate>)sessionDelegate NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (void)presentFindNavigatorShowingReplace:(BOOL)showingReplace NS_SWIFT_NAME(presentFindNavigator(showingReplace:));
- (void)dismissFindNavigator;
- (void)findNext;
- (void)findPrevious;
- (void)updateResultCount;
@end
NS_ASSUME_NONNULL_END
#endif
