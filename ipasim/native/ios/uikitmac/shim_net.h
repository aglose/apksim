// In-process network proxy injection and custom root CA trust for libapksim_ios_shim.dylib.
// Swizzles NSURLSessionConfiguration and NSURLSession early in the dylib constructor so
// app HTTP/HTTPS traffic routes through APKSIM_IOS_NET_PROXY and trusts APKSIM_IOS_CA_CERT.
#ifndef APKSIM_IOS_UIKITMAC_SHIM_NET_H
#define APKSIM_IOS_UIKITMAC_SHIM_NET_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Installs NSURLSessionConfiguration / NSURLSession swizzles for proxy routing,
/// custom root CA trust, and offline simulation. Safe to call once in constructor.
void apksim_shim_net_install(NSString * _Nullable proxyHostPort,
                             NSString * _Nullable caCertPath,
                             BOOL startOffline);

/// Handles `network online|offline|proxy|status` in-process; conditions such as `3g` are an error (StandaloneProxy's).
/// Returns a single-line control response string.
NSString *apksim_shim_net_command(NSArray<NSString *> *args);

NS_ASSUME_NONNULL_END

#endif  // APKSIM_IOS_UIKITMAC_SHIM_NET_H
