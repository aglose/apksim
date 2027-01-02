#ifndef APX_UIDOCUMENT_H
#define APX_UIDOCUMENT_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIDocumentChangeKind) { UIDocumentChangeDone, UIDocumentChangeUndone, UIDocumentChangeRedone, UIDocumentChangeCleared };
typedef NS_ENUM(NSInteger, UIDocumentSaveOperation) { UIDocumentSaveForCreating, UIDocumentSaveForOverwriting };
typedef NS_OPTIONS(NSUInteger, UIDocumentState) {
  UIDocumentStateNormal = 0, UIDocumentStateClosed = 1 << 0, UIDocumentStateInConflict = 1 << 1,
  UIDocumentStateSavingError = 1 << 2, UIDocumentStateEditingDisabled = 1 << 3, UIDocumentStateProgressAvailable = 1 << 4
};
UIKIT_EXTERN NSNotificationName const UIDocumentStateChangedNotification NS_SWIFT_NAME(UIDocument.stateChangedNotification);

NS_SWIFT_UI_ACTOR
@interface UIDocument : NSObject <NSFilePresenter>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithFileURL:(NSURL *)url NS_DESIGNATED_INITIALIZER;
@property (readonly) NSURL *fileURL;
@property (readonly, copy) NSString *localizedName;
@property (readonly, copy, nullable) NSString *fileType;
@property (copy, nullable) NSDate *fileModificationDate;
@property (readonly) UIDocumentState documentState;
@property (readonly, nullable) NSProgress *progress;
- (void)openWithCompletionHandler:(void (^_Nullable)(BOOL success))completionHandler;
- (void)closeWithCompletionHandler:(void (^_Nullable)(BOOL success))completionHandler;
- (BOOL)loadFromContents:(id)contents ofType:(nullable NSString *)typeName error:(NSError **)outError;
- (nullable id)contentsForType:(NSString *)typeName error:(NSError **)outError;
- (void)disableEditing;
- (void)enableEditing;
@property (strong, null_resettable) NSUndoManager *undoManager;
- (BOOL)hasUnsavedChanges;
- (void)updateChangeCount:(UIDocumentChangeKind)change;
- (id)changeCountTokenForSaveOperation:(UIDocumentSaveOperation)saveOperation;
- (void)updateChangeCountWithToken:(id)changeCountToken forSaveOperation:(UIDocumentSaveOperation)saveOperation;
- (void)saveToURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)saveOperation completionHandler:(void (^_Nullable)(BOOL success))completionHandler;
- (void)autosaveWithCompletionHandler:(void (^_Nullable)(BOOL success))completionHandler;
@property (nullable, readonly) NSString *savingFileType;
- (NSString *)fileNameExtensionForType:(nullable NSString *)typeName saveOperation:(UIDocumentSaveOperation)saveOperation;
- (BOOL)writeContents:(id)contents andAttributes:(nullable NSDictionary *)additionalFileAttributes safelyToURL:(NSURL *)url
     forSaveOperation:(UIDocumentSaveOperation)saveOperation error:(NSError **)outError;
- (BOOL)writeContents:(id)contents toURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)saveOperation
  originalContentsURL:(nullable NSURL *)originalContentsURL error:(NSError **)outError;
- (nullable NSDictionary *)fileAttributesToWriteToURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)saveOperation error:(NSError **)outError;
- (BOOL)readFromURL:(NSURL *)url error:(NSError **)outError;
- (void)performAsynchronousFileAccessUsingBlock:(void (^)(void))block;
- (void)handleError:(NSError *)error userInteractionPermitted:(BOOL)userInteractionPermitted;
- (void)finishedHandlingError:(NSError *)error recovered:(BOOL)recovered;
- (void)userInteractionNoLongerPermittedForError:(NSError *)error;
- (void)revertToContentsOfURL:(NSURL *)url completionHandler:(void (^_Nullable)(BOOL success))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
