#import <UIKit/UIKit.h>
BOOL apx_is_folder(NSURL *url);
NSURL *apx_free_name(NSURL *url);  // with a number when there is a file of that name
NSURL *apx_files_folder(void);     // Files in the app's container, which stands for what other apps keep in the Files app
BOOL apx_url_has_type(NSURL *url, NSArray<UTType *> *types);
