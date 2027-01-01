// What the rest of the kit calls: asset catalogs (Catalog.m), nibs (NibDecoder.m, UINib.m), storyboards
// (UIStoryboard.m).
#import <UIKit/UIKit.h>

// ---- Asset catalogs ----
// The image or colour of a bundle's Assets.car (nil: the main bundle). nil when there is no such name in it.
UIImage *apx_catalog_image(NSString *name, NSBundle *bundle, UITraitCollection *traits);
UIColor *apx_catalog_color(NSString *name, NSBundle *bundle, UITraitCollection *traits);
// A catalog image as it looks with other traits (dark variant); the image itself when it has no variants.
UIImage *apx_image_for_traits(UIImage *image, UITraitCollection *traits);

// ---- Nibs ----
// Fills in a view made by -[UIView initWithCoder:].
void apx_nib_decode_view(UIView *view, NSCoder *coder);
void apx_encode_view(UIView *view, NSCoder *coder);  // Archiving.m, with the same keys
// The guide of the view that UIKit makes, by the name it has in nibs; nil: it is none of those.
UILayoutGuide *apx_system_guide(UIView *owner, NSString *name);
void apx_nib_decode_control(UIControl *control, NSCoder *coder);
void apx_nib_decode_scroll_view(UIScrollView *view, NSCoder *coder);
void apx_nib_decode_gesture(UIGestureRecognizer *gesture, NSCoder *coder);
void apx_nib_decode_text_traits(NSObject<UITextInputTraits> *input, NSCoder *coder);
void apx_nib_decode_controller(UIViewController *vc, NSCoder *coder);
// Makes a nib's constraint active on the view that holds it; not when one of its items is outside that view.
void apx_nib_install(NSLayoutConstraint *constraint, UIView *view);
// Prototype cells, once a table or collection view can register nibs.
void apx_nib_decode_prototypes(UIView *list, NSCoder *coder);

// ---- Storyboards ----
// Sets a controller's view from its nib or its scene; NO when it has none.
BOOL apx_load_controller_nib(UIViewController *vc);
void apx_perform_segue(UIViewController *vc, NSString *identifier, id sender);
// The segue of a table or collection cell, when the user selects it (before the delegate is told) or taps its
// accessory.
BOOL apx_cell_segue(UIView *cell, BOOL accessory);
// The rows that a storyboard gave a table controller; nil when they come from the app.
@protocol ApxStaticTable <NSObject>
- (NSInteger)sections;
- (NSInteger)rowsInSection:(NSInteger)section;
- (UITableViewCell *)cellAt:(NSIndexPath *)path;
- (double)heightAt:(NSIndexPath *)path;
- (NSString *)titleOfSection:(NSInteger)section footer:(BOOL)footer;
@end
id<ApxStaticTable> apx_static_table(UIViewController *vc);
