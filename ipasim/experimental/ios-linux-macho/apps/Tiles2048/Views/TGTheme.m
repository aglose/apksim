#import "TGTheme.h"

static UIColor *TGDynamic(uint32_t light, uint32_t dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL isDark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return [UIColor tg_colorWithHex:isDark ? dark : light];
    }];
}

@implementation UIColor (TGTheme)

+ (UIColor *)tg_colorWithHex:(uint32_t)hex {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:1.0];
}

+ (UIColor *)tg_background { return TGDynamic(0xFAF8EF, 0x1E1C1A); }
+ (UIColor *)tg_text { return TGDynamic(0x776E65, 0xE8E0D6); }
+ (UIColor *)tg_board { return TGDynamic(0xBBADA0, 0x3C3631); }
+ (UIColor *)tg_emptyCell { return TGDynamic(0xCDC1B4, 0x4B443E); }
+ (UIColor *)tg_button { return TGDynamic(0x8F7A66, 0x8F7A66); }

+ (UIColor *)tg_tileColorForValue:(NSInteger)value {
    static NSDictionary<NSNumber *, NSNumber *> *colors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        colors = @{
            @2 : @0xEEE4DA, @4 : @0xEDE0C8, @8 : @0xF2B179, @16 : @0xF59563, @32 : @0xF67C5F, @64 : @0xF65E3B,
            @128 : @0xEDCF72, @256 : @0xEDCC61, @512 : @0xEDC850, @1024 : @0xEDC53F, @2048 : @0xEDC22E,
        };
    });
    NSNumber *hex = colors[@(value)];
    return [self tg_colorWithHex:hex ? hex.unsignedIntValue : 0x3C3A32];
}

+ (UIColor *)tg_tileTextColorForValue:(NSInteger)value {
    return value <= 4 ? [self tg_colorWithHex:0x776E65] : [UIColor whiteColor];
}

@end

@implementation UIFont (TGTheme)

+ (UIFont *)tg_roundedFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    UIFont *font = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return rounded ? [UIFont fontWithDescriptor:rounded size:size] : font;
}

@end
