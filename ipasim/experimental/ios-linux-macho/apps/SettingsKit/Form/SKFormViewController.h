#import <UIKit/UIKit.h>

/// A row of a form. `configure` fills its cell each time it is shown; `select` makes it a button.
@interface SKRow : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, copy) void (^configure)(UITableViewCell *cell);
@property (nonatomic, copy) void (^select)(void);
@property (nonatomic) UIView *accessory;
/// Takes the whole width of the cell, in place of the texts.
@property (nonatomic) UIView *content;
@property (nonatomic) CGFloat height;

+ (instancetype)row:(NSString *)identifier configure:(void (^)(UITableViewCell *cell))configure;
+ (instancetype)row:(NSString *)identifier title:(NSString *)title accessory:(UIView *)accessory;
@end

@interface SKSection : NSObject
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly, copy) NSArray<SKRow *> *rows;
@property (nonatomic, copy) NSString *footer;
+ (instancetype)section:(NSString *)title rows:(NSArray<SKRow *> *)rows;
@end

/// A grouped table made of rows. A subclass returns them from -sections.
@interface SKFormViewController : UITableViewController
- (instancetype)init;
- (NSArray<SKSection *> *)sections;
/// Asks for the sections again: rows that came or went are animated, the visible others are filled again.
- (void)updateForm;
@end
