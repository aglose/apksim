#ifndef APX_UITABLEVIEWCELL_H
#define APX_UITABLEVIEWCELL_H
#import <UIKit/UIView.h>
#import <UIKit/UILabel.h>
#import <UIKit/UIImageView.h>
#import <UIKit/UIGestureRecognizer.h>
#import <UIKit/UIContentConfiguration.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UITableViewCellStyle) {
  UITableViewCellStyleDefault, UITableViewCellStyleValue1, UITableViewCellStyleValue2, UITableViewCellStyleSubtitle,
} NS_SWIFT_NAME(UITableViewCell.CellStyle);
typedef NS_ENUM(NSInteger, UITableViewCellSeparatorStyle) {
  UITableViewCellSeparatorStyleNone, UITableViewCellSeparatorStyleSingleLine, UITableViewCellSeparatorStyleSingleLineEtched,
} NS_SWIFT_NAME(UITableViewCell.SeparatorStyle);
typedef NS_ENUM(NSInteger, UITableViewCellSelectionStyle) {
  UITableViewCellSelectionStyleNone, UITableViewCellSelectionStyleBlue, UITableViewCellSelectionStyleGray,
  UITableViewCellSelectionStyleDefault,
} NS_SWIFT_NAME(UITableViewCell.SelectionStyle);
typedef NS_ENUM(NSInteger, UITableViewCellEditingStyle) {
  UITableViewCellEditingStyleNone, UITableViewCellEditingStyleDelete, UITableViewCellEditingStyleInsert,
} NS_SWIFT_NAME(UITableViewCell.EditingStyle);
typedef NS_ENUM(NSInteger, UITableViewCellAccessoryType) {
  UITableViewCellAccessoryNone, UITableViewCellAccessoryDisclosureIndicator, UITableViewCellAccessoryDetailDisclosureButton,
  UITableViewCellAccessoryCheckmark, UITableViewCellAccessoryDetailButton,
} NS_SWIFT_NAME(UITableViewCell.AccessoryType);
typedef NS_OPTIONS(NSUInteger, UITableViewCellStateMask) {
  UITableViewCellStateDefaultMask = 0, UITableViewCellStateShowingEditControlMask = 1 << 0,
  UITableViewCellStateShowingDeleteConfirmationMask = 1 << 1,
} NS_SWIFT_NAME(UITableViewCell.StateMask);
@class UITableViewCell;
typedef void (^UITableViewCellConfigurationUpdateHandler)(__kindof UITableViewCell *cell, UICellConfigurationState *state);
NS_SWIFT_UI_ACTOR
@interface UITableViewCell : UIView <NSCoding, UIGestureRecognizerDelegate>
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(nullable NSString *)reuseIdentifier
    NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) UICellConfigurationState *configurationState;
- (void)setNeedsUpdateConfiguration;
- (void)updateConfigurationUsingState:(UICellConfigurationState *)state;
@property(nonatomic, copy, nullable) UITableViewCellConfigurationUpdateHandler configurationUpdateHandler NS_REFINED_FOR_SWIFT;
- (UIListContentConfiguration *)defaultContentConfiguration NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) id<UIContentConfiguration> contentConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic) BOOL automaticallyUpdatesContentConfiguration;
@property (nonatomic, readonly, strong) UIView *contentView;
@property(nonatomic, readonly, strong, nullable) UIImageView *imageView;
@property(nonatomic, readonly, strong, nullable) UILabel *textLabel;
@property(nonatomic, readonly, strong, nullable) UILabel *detailTextLabel;
@property(nonatomic, copy, nullable) UIBackgroundConfiguration *backgroundConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic) BOOL automaticallyUpdatesBackgroundConfiguration;
@property(nonatomic, strong, nullable) UIView *backgroundView;
@property(nonatomic, strong, nullable) UIView *selectedBackgroundView;
@property(nonatomic, strong, nullable) UIView *multipleSelectionBackgroundView;
@property(nonatomic, readonly, copy, nullable) NSString *reuseIdentifier;
- (instancetype)initWithFrame:(CGRect)frame reuseIdentifier:(nullable NSString *)reuseIdentifier;
- (void)prepareForReuse;
@property (nonatomic) UITableViewCellSelectionStyle selectionStyle;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
- (void)setSelected:(BOOL)selected animated:(BOOL)animated;
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated;
@property (nonatomic, readonly) UITableViewCellEditingStyle editingStyle;
@property (nonatomic) BOOL showsReorderControl;
@property (nonatomic) BOOL shouldIndentWhileEditing;
@property (nonatomic) UITableViewCellAccessoryType accessoryType;
@property (nonatomic) UITableViewCellAccessoryType editingAccessoryType;
@property(nonatomic, strong, nullable) UIView *accessoryView;
@property(nonatomic, strong, nullable) UIView *editingAccessoryView;
@property (nonatomic) NSInteger indentationLevel;
@property (nonatomic) CGFloat indentationWidth;
@property (nonatomic) UIEdgeInsets separatorInset;
@property (nonatomic, getter=isEditing) BOOL editing;
- (void)setEditing:(BOOL)editing animated:(BOOL)animated;
@property (nonatomic, readonly) BOOL showingDeleteConfirmation;
- (void)willTransitionToState:(UITableViewCellStateMask)state;
- (void)didTransitionToState:(UITableViewCellStateMask)state;
@end
// From before iOS 3: the parts of the text label and the image view.
@interface UITableViewCell (UITableViewCellDeprecated)
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, strong, nullable) UIFont *font;
@property (nonatomic) NSTextAlignment textAlignment;
@property(nonatomic, strong, nullable) UIColor *textColor;
@property(nonatomic, strong, nullable) UIColor *selectedTextColor;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, strong, nullable) UIImage *selectedImage;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@end
NS_ASSUME_NONNULL_END
#endif
