// Unpacks, validates, wraps (Wrapper/<Name>.app + WrappedBundle symlink), and ad-hoc signs
// an unencrypted arm64 PLATFORM_IOS .ipa / .app.zip / .app for Apple Silicon UIKitForMac execution.
#ifndef APKSIM_IOS_UIKITMAC_WRAPPER_H
#define APKSIM_IOS_UIKITMAC_WRAPPER_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ApksimWrappedBundle : NSObject
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *executableName;
@property (nonatomic, copy) NSString *slotDir;
@property (nonatomic, copy) NSString *wrapperRootDir;
@property (nonatomic, copy) NSString *wrappedAppPath;
@property (nonatomic, copy) NSString *wrappedSymlinkPath;
@property (nonatomic, copy) NSString *executablePath;
@property (nonatomic, copy) NSString *dataDir;
@property (nonatomic, assign) BOOL reusedCache;
@end

/// Inspects and prepares `inputPath` (.ipa, .app.zip, or .app) under `stateDir`.
/// Rejects FairPlay-encrypted, simulator-only, or non-arm64 binaries with clear error messages.
/// Builds `Wrapper/<Name>.app` + `WrappedBundle` symlink, sanitizes entitlements, ad-hoc re-signs,
/// and prepares the app data directory (clearing data on `fresh == YES`).
/// `dataSlots` without a "/" is a slot name, as for Android: `<stateDir>/cache/data/<bundle id>/<name>-N`, the first
/// one no running instance has. With a "/" it is a folder that holds `<bundle id>`.
/// The bundle and the data directory stay locked for as long as this process or a child it spawns lives.
ApksimWrappedBundle * _Nullable apksim_wrapper_prepare(NSString *inputPath,
                                                       NSString *stateDir,
                                                       NSString * _Nullable dataSlots,
                                                       BOOL fresh,
                                                       NSError * _Nullable * _Nullable errorOut);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_WRAPPER_H
