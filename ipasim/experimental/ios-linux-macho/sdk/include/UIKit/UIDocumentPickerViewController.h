#ifndef APX_UIDOCUMENTPICKERVIEWCONTROLLER_H
#define APX_UIDOCUMENTPICKERVIEWCONTROLLER_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIDocumentPickerViewController, UTType;

NS_SWIFT_UI_ACTOR
@protocol UIDocumentPickerDelegate <NSObject>
@optional
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls;
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller;
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url;
@end

typedef NS_ENUM(NSUInteger, UIDocumentPickerMode) {
  UIDocumentPickerModeImport, UIDocumentPickerModeOpen, UIDocumentPickerModeExportToService, UIDocumentPickerModeMoveToService
};

// The place it shows is the folder Files of the app's container. Whoever runs the app puts files there.
NS_SWIFT_UI_ACTOR
@interface UIDocumentPickerViewController : UIViewController
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes asCopy:(BOOL)asCopy NS_DESIGNATED_INITIALIZER;
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes;
- (instancetype)initForExportingURLs:(NSArray<NSURL *> *)urls asCopy:(BOOL)asCopy NS_DESIGNATED_INITIALIZER;
- (instancetype)initForExportingURLs:(NSArray<NSURL *> *)urls;
- (instancetype)initWithDocumentTypes:(NSArray<NSString *> *)allowedUTIs inMode:(UIDocumentPickerMode)mode NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithURL:(NSURL *)url inMode:(UIDocumentPickerMode)mode NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithURLs:(NSArray<NSURL *> *)urls inMode:(UIDocumentPickerMode)mode NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
@property (nonatomic, weak, nullable) id<UIDocumentPickerDelegate> delegate;
@property (nonatomic, readonly) UIDocumentPickerMode documentPickerMode;
@property (nonatomic) BOOL allowsMultipleSelection, shouldShowFileExtensions;
@property (nonatomic, copy, nullable) NSURL *directoryURL;
@end
NS_ASSUME_NONNULL_END
#endif
