#ifndef APX_UISEARCHBAR_H
#define APX_UISEARCHBAR_H
#import <UIKit/UIBarCommon.h>
#import <UIKit/UITextField.h>
NS_ASSUME_NONNULL_BEGIN
@class UISearchBar;
typedef NS_ENUM(NSInteger, UISearchBarIcon) {
  UISearchBarIconSearch, UISearchBarIconClear, UISearchBarIconBookmark, UISearchBarIconResultsList,
} NS_SWIFT_NAME(UISearchBar.Icon);
typedef NS_ENUM(NSUInteger, UISearchBarStyle) { UISearchBarStyleDefault, UISearchBarStyleProminent, UISearchBarStyleMinimal } NS_SWIFT_NAME(UISearchBar.Style);
NS_SWIFT_UI_ACTOR
@protocol UISearchBarDelegate <UIBarPositioningDelegate>
@optional
- (BOOL)searchBarShouldBeginEditing:(UISearchBar *)searchBar;
- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar;
- (BOOL)searchBarShouldEndEditing:(UISearchBar *)searchBar;
- (void)searchBarTextDidEndEditing:(UISearchBar *)searchBar;
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText;
- (BOOL)searchBar:(UISearchBar *)searchBar shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text;
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar;
- (void)searchBarBookmarkButtonClicked:(UISearchBar *)searchBar;
- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar;
- (void)searchBarResultsListButtonClicked:(UISearchBar *)searchBar;
- (void)searchBar:(UISearchBar *)searchBar selectedScopeButtonIndexDidChange:(NSInteger)selectedScope;
@end
NS_SWIFT_UI_ACTOR
@interface UISearchToken : NSObject
+ (UISearchToken *)tokenWithIcon:(nullable UIImage *)icon text:(NSString *)text;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, strong, nullable) id representedObject;
@end
NS_SWIFT_UI_ACTOR
@protocol UISearchSuggestion <NSObject>
@property (nonatomic, readonly, nullable) NSString *localizedSuggestion;
@property (nonatomic, readonly, nullable) NSString *localizedDescription;
@property (nonatomic, readonly, nullable) UIImage *iconImage;
@property (nonatomic, readonly, nullable) NSAttributedString *localizedAttributedSuggestion;
@property (nonatomic, strong, nullable) id representedObject;
@end
NS_SWIFT_UI_ACTOR
@interface UISearchSuggestionItem : NSObject <UISearchSuggestion>
- (instancetype)initWithLocalizedSuggestion:(NSString *)suggestion;
- (instancetype)initWithLocalizedSuggestion:(NSString *)suggestion localizedDescription:(nullable NSString *)description;
- (instancetype)initWithLocalizedSuggestion:(NSString *)suggestion localizedDescription:(nullable NSString *)description
                                  iconImage:(nullable UIImage *)iconImage;
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)suggestion;
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)suggestion localizedDescription:(nullable NSString *)description;
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)suggestion localizedDescription:(nullable NSString *)description
                                            iconImage:(nullable UIImage *)iconImage;
@end
NS_SWIFT_UI_ACTOR
@interface UISearchTextField : UITextField
@property (nonatomic, copy, nullable) NSArray<id<UISearchSuggestion>> *searchSuggestions;
@property (nonatomic, copy) NSArray<UISearchToken *> *tokens;
- (void)insertToken:(UISearchToken *)token atIndex:(NSInteger)tokenIndex;
- (void)removeTokenAtIndex:(NSInteger)tokenIndex;
- (UITextPosition *)positionOfTokenAtIndex:(NSInteger)tokenIndex;
- (NSArray<UISearchToken *> *)tokensInRange:(UITextRange *)textRange;
@property (nonatomic, readonly) UITextRange *textualRange;
- (void)replaceTextualPortionOfRange:(UITextRange *)textRange withToken:(UISearchToken *)token atIndex:(NSUInteger)tokenIndex;
@property (nonatomic, strong, null_resettable) UIColor *tokenBackgroundColor;
@property (nonatomic) BOOL allowsDeletingTokens;
@property (nonatomic) BOOL allowsCopyingTokens;
@end
NS_SWIFT_UI_ACTOR
@interface UISearchBar : UIView <UIBarPositioning, UITextInputTraits>
@property (nonatomic) UIBarStyle barStyle;
@property (nonatomic, weak, nullable) id<UISearchBarDelegate> delegate;
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, copy, nullable) NSString *prompt;
@property(nonatomic, copy, nullable) NSString *placeholder;
@property (nonatomic) BOOL showsBookmarkButton;
@property (nonatomic) BOOL showsCancelButton;
@property (nonatomic) BOOL showsSearchResultsButton;
@property (nonatomic, getter=isSearchResultsButtonSelected) BOOL searchResultsButtonSelected;
- (void)setShowsCancelButton:(BOOL)showsCancelButton animated:(BOOL)animated;
@property (nonatomic, readonly) UISearchTextField *searchTextField;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property(nonatomic, strong, nullable) UIColor *barTintColor;
@property (nonatomic) UISearchBarStyle searchBarStyle;
@property (nonatomic, getter=isTranslucent) BOOL translucent;
@property(nonatomic, copy, nullable) NSArray<NSString *> *scopeButtonTitles;
@property (nonatomic) NSInteger selectedScopeButtonIndex;
@property (nonatomic) BOOL showsScopeBar;
@property(nonatomic, readwrite, strong, nullable) UIView *inputAccessoryView;
@property(nonatomic, strong, nullable) UIImage *backgroundImage;
@property(nonatomic, strong, nullable) UIImage *scopeBarBackgroundImage;
@property (nonatomic, getter=isEnabled) BOOL enabled;
- (void)setImage:(nullable UIImage *)iconImage forSearchBarIcon:(UISearchBarIcon)icon state:(UIControlState)state;
- (nullable UIImage *)imageForSearchBarIcon:(UISearchBarIcon)icon state:(UIControlState)state;
- (void)setPositionAdjustment:(UIOffset)adjustment forSearchBarIcon:(UISearchBarIcon)icon;
- (UIOffset)positionAdjustmentForSearchBarIcon:(UISearchBarIcon)icon;
@property (nonatomic) UIOffset searchTextPositionAdjustment;
- (void)setSearchFieldBackgroundImage:(nullable UIImage *)backgroundImage forState:(UIControlState)state;
@property (nonatomic) UITextAutocapitalizationType autocapitalizationType;
@property (nonatomic) UITextAutocorrectionType autocorrectionType;
@property (nonatomic) UITextSpellCheckingType spellCheckingType;
@property (nonatomic) UITextSmartQuotesType smartQuotesType;
@property (nonatomic) UITextSmartDashesType smartDashesType;
@property (nonatomic) UITextSmartInsertDeleteType smartInsertDeleteType;
@property (nonatomic) UIKeyboardType keyboardType;
@property (nonatomic) UIKeyboardAppearance keyboardAppearance;
@property (nonatomic) UIReturnKeyType returnKeyType;
@property (nonatomic) BOOL enablesReturnKeyAutomatically;
@property (nonatomic, getter=isSecureTextEntry) BOOL secureTextEntry;
@property (nonatomic, copy) UITextContentType textContentType;
@end
NS_ASSUME_NONNULL_END
#endif
