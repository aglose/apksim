// What the parts of a web extension know of each other.
#ifndef APX_WEBEXTENSION_PRIVATE_H
#define APX_WEBEXTENSION_PRIVATE_H
#import <WebKit/WebKit.h>
#include "ApxSystem_Private.h"

static NSString *const kApxExtensionScheme = @"webkit-extension";
@interface WKWebExtension ()
- (NSData *)_apxFile:(NSString *)path;  // of the extension, or nil
@property (readonly) NSString *_apxOptionsPage, *_apxNewTabPage;
@property (readonly) NSArray<NSArray<NSSet<WKWebExtensionMatchPattern *> *> *> *_apxInjected;  // for each entry where it goes and where not
@property (readonly) NSArray<NSArray *> *_apxCommands;  // identifier, title, key and flags
@end
@interface WKWebExtensionCommand ()
- (instancetype)initApx:(NSArray *)parts context:(WKWebExtensionContext *)context;
@end
@interface WKWebExtensionAction ()
- (instancetype)initApxContext:(WKWebExtensionContext *)context tab:(id<WKWebExtensionTab>)tab;
@end
@interface WKWebExtensionContext ()
- (void)_apxLoadIn:(WKWebExtensionController *)controller;  // nil: it is unloaded
@end
#endif
