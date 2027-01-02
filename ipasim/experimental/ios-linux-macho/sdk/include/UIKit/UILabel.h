#ifndef APX_UILABEL_H
#define APX_UILABEL_H
#import <UIKit/UIView.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#import <UIKit/NSText.h>
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/NSStringDrawing.h>
#import <UIKit/NSAttributedString.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIBaselineAdjustment) {
  UIBaselineAdjustmentAlignBaselines = 0, UIBaselineAdjustmentAlignCenters, UIBaselineAdjustmentNone,
};
NS_SWIFT_UI_ACTOR
@interface UILabel : UIView <NSCoding>
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, strong, null_resettable) UIFont *font;
@property(nonatomic, strong, null_resettable) UIColor *textColor;
@property(nonatomic, strong, nullable) UIColor *shadowColor;
@property (nonatomic) CGSize shadowOffset;
@property (nonatomic) NSTextAlignment textAlignment;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) NSLineBreakStrategy lineBreakStrategy;
@property(nonatomic, copy, nullable) NSAttributedString *attributedText;
@property(nonatomic, strong, nullable) UIColor *highlightedTextColor;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic) NSInteger numberOfLines;
@property (nonatomic) BOOL adjustsFontSizeToFitWidth;
@property (nonatomic) UIBaselineAdjustment baselineAdjustment;
@property (nonatomic) CGFloat minimumScaleFactor;
@property (nonatomic) CGFloat minimumFontSize;
@property (nonatomic) BOOL adjustsLetterSpacingToFitWidth;
@property (nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property (nonatomic) BOOL adjustsFontForContentSizeCategory;
@property (nonatomic) CGFloat preferredMaxLayoutWidth;
@property (nonatomic) BOOL showsExpansionTextWhenTruncated;
- (CGRect)textRectForBounds:(CGRect)bounds limitedToNumberOfLines:(NSInteger)numberOfLines;
- (void)drawTextInRect:(CGRect)rect;
@end
NS_ASSUME_NONNULL_END
#endif
