#import <LinkPresentation/LinkPresentation.h>
#import <UIKit/UIKit.h>
@interface UIDocumentProperties (ApxHeader)
- (NSString *)_apxName;
- (NSString *)_apxAbout;                          // its kind and its size
- (void)_apxPicture:(void (^)(UIImage *))shows;  // at once with what there is, and again with what is made of its contents
@end
// The menu under the title: commands go to `first` and what follows it.
void apx_show_title_menu(UIMenu *menu, UIView *source, UIResponder *first, UIDocumentProperties *document);
