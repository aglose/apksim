// A document whose contents are a Core Data store, in a folder of its own.
#ifndef UIMANAGEDDOCUMENT_H
#define UIMANAGEDDOCUMENT_H
#import <UIKit/UIDocument.h>
NS_ASSUME_NONNULL_BEGIN
@class NSManagedObjectContext, NSManagedObjectModel;
NS_SWIFT_UI_ACTOR
@interface UIManagedDocument : UIDocument
@property(class, nonatomic, readonly) NSString *persistentStoreName;
@property(nonatomic, strong, readonly) NSManagedObjectContext *managedObjectContext;
@property(nonatomic, strong, readonly) NSManagedObjectModel *managedObjectModel;
@property(nonatomic, copy, nullable) NSDictionary *persistentStoreOptions;
@property(nonatomic, copy, nullable) NSString *modelConfiguration;
- (BOOL)configurePersistentStoreCoordinatorForURL:(NSURL *)storeURL
                                           ofType:(NSString *)fileType
                               modelConfiguration:(nullable NSString *)configuration
                                     storeOptions:(nullable NSDictionary *)storeOptions
                                            error:(NSError **)error;
- (NSString *)persistentStoreTypeForFileType:(NSString *)fileType;
- (BOOL)readAdditionalContentFromURL:(NSURL *)absoluteURL error:(NSError **)error;
- (nullable id)additionalContentForURL:(NSURL *)absoluteURL error:(NSError **)error;
- (BOOL)writeAdditionalContent:(id)content toURL:(NSURL *)absoluteURL originalContentsURL:(nullable NSURL *)absoluteOriginalContentsURL error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
#endif
