#ifndef APX_NSEXTENSION_H
#define APX_NSEXTENSION_H
#include <Foundation/NSArray.h>
#include <Foundation/NSAttributedString.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSItemProvider.h>
#include <Foundation/NSURL.h>
NS_ASSUME_NONNULL_BEGIN
// What an app gives to and gets from an extension. Of the extensions the runner starts only those
// for the content of notifications, in the app's own process (UserNotificationsUI).
@interface NSExtensionItem : NSObject <NSCopying>
@property (nullable, copy) NSAttributedString *attributedTitle, *attributedContentText;
@property (nullable, copy) NSArray<NSItemProvider *> *attachments;
@property (nullable, copy) NSDictionary *userInfo;
@end
@interface NSExtensionContext : NSObject
@property (readonly, copy) NSArray *inputItems;
- (void)completeRequestReturningItems:(nullable NSArray *)items completionHandler:(void (^_Nullable)(BOOL expired))completionHandler;
- (void)cancelRequestWithError:(NSError *)error;
- (void)openURL:(NSURL *)URL completionHandler:(void (^_Nullable)(BOOL success))completionHandler;
@end
@protocol NSExtensionRequestHandling <NSObject>
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context;
@end
FOUNDATION_EXPORT int NSExtensionMain(int argc, char *_Nullable *_Nonnull argv);
NS_ASSUME_NONNULL_END
#endif
