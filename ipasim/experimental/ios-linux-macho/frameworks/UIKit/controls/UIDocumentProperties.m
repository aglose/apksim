// The document that a page is about, for the head of its title menu.
#import "TitleMenu_Private.h"
#import "Controls_Private.h"
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>

@implementation UIDocumentProperties
- (instancetype)initWithMetadata:(LPLinkMetadata *)metadata {
  if ((self = [super init])) _metadata = metadata;
  return self;
}
- (instancetype)initWithURL:(NSURL *)url {
  LPLinkMetadata *m = [[LPLinkMetadata alloc] init];
  m.URL = m.originalURL = url;
  // UNDOCUMENTED: whether the name has its extension.
  m.title = url.isFileURL ? url.lastPathComponent.stringByDeletingPathExtension : url.host ?: url.absoluteString;
  return [self initWithMetadata:m];
}
- (NSURL *)_apxFile { return (_metadata.originalURL ?: _metadata.URL).isFileURL ? _metadata.originalURL ?: _metadata.URL : nil; }
- (NSString *)_apxName { return _metadata.title ?: self._apxFile.lastPathComponent ?: _metadata.URL.absoluteString ?: @""; }
- (UTType *)_apxType {
  NSURL *file = self._apxFile;
  if (!file) return nil;
  NSNumber *folder = nil;
  [file getResourceValue:&folder forKey:NSURLIsDirectoryKey error:nil];
  return (file.pathExtension.length ? [UTType typeWithFilenameExtension:file.pathExtension] : nil) ?: folder.boolValue ? UTTypeFolder : UTTypeData;
}
- (NSString *)_apxAbout {
  NSURL *file = self._apxFile;
  if (!file) return _metadata.URL.host ?: @"";
  NSMutableArray *parts = [NSMutableArray array];
  NSString *kind = self._apxType.localizedDescription ?: file.pathExtension.uppercaseString;
  if (kind.length) [parts addObject:kind];
  NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil][NSFileSize];
  if (size && self._apxType != UTTypeFolder) [parts addObject:[NSByteCountFormatter stringFromByteCount:size.longLongValue countStyle:NSByteCountFormatterCountStyleFile]];
  return [parts componentsJoinedByString:@" \u00b7 "];
}
- (void)_apxPicture:(void (^)(UIImage *))shows {
  UTType *type = self._apxType;
  NSString *symbol = type == UTTypeFolder ? @"folder" : [type conformsToType:UTTypeImage] ? @"photo" : self._apxFile || !_metadata.URL ? @"doc" : @"globe";
  shows([UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:34]]);
  void (^late)(UIImage *) = ^(UIImage *image) {
    if (image) dispatch_async(dispatch_get_main_queue(), ^{ shows(image); });
  };
  NSItemProvider *given = _wantsIconRepresentation ? _metadata.iconProvider ?: _metadata.imageProvider : _metadata.imageProvider ?: _metadata.iconProvider;
  if ([given canLoadObjectOfClass:[UIImage class]]) return (void)[given loadObjectOfClass:[UIImage class] completionHandler:^(id image, NSError *e) { late(image); }];
  NSURL *file = self._apxFile;
  if (!file || type == UTTypeFolder) return;
  QLThumbnailGenerationRequest *r = [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:file size:CGSizeMake(48, 48) scale:UIScreen.mainScreen.scale
      representationTypes:_wantsIconRepresentation ? QLThumbnailGenerationRequestRepresentationTypeIcon : QLThumbnailGenerationRequestRepresentationTypeThumbnail];
  r.iconMode = _wantsIconRepresentation;
  [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:r completionHandler:^(QLThumbnailRepresentation *t, NSError *e) { late(t.UIImage); }];
}
@end
