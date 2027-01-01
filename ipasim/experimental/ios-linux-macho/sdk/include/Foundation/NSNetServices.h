#ifndef APX_NSNETSERVICES_H
#define APX_NSNETSERVICES_H
#include <Foundation/NSDate.h>
#include <Foundation/NSError.h>
#include <Foundation/NSObject.h>
@class NSArray<__covariant ObjectType>, NSData, NSDictionary<__covariant KeyType, __covariant ObjectType>, NSInputStream, NSNumber, NSOutputStream, NSRunLoop, NSString;
@protocol NSNetServiceDelegate, NSNetServiceBrowserDelegate;
NS_ASSUME_NONNULL_BEGIN
// Services of the apps on this machine; the network hears of none and none of its own is found.
FOUNDATION_EXPORT NSString *const NSNetServicesErrorCode, *const NSNetServicesErrorDomain;
typedef NS_ENUM(NSInteger, NSNetServicesError) {
  NSNetServicesUnknownError = -72000, NSNetServicesCollisionError = -72001, NSNetServicesNotFoundError = -72002, NSNetServicesActivityInProgress = -72003,
  NSNetServicesBadArgumentError = -72004, NSNetServicesCancelledError = -72005, NSNetServicesInvalidError = -72006, NSNetServicesTimeoutError = -72007,
  NSNetServicesMissingRequiredConfigurationError = -72008
};
typedef NS_OPTIONS(NSUInteger, NSNetServiceOptions) { NSNetServiceNoAutoRename = 1UL << 0, NSNetServiceListenForConnections = 1UL << 1 };
@interface NSNetService : NSObject
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name port:(int)port;
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name;
- (void)scheduleInRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
@property(nullable, assign) id<NSNetServiceDelegate> delegate;
@property BOOL includesPeerToPeer;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSString *type;
@property(readonly, copy) NSString *domain;
@property(nullable, readonly, copy) NSString *hostName;
@property(nullable, readonly, copy) NSArray<NSData *> *addresses;
@property(readonly) NSInteger port;
- (void)publish;
- (void)publishWithOptions:(NSNetServiceOptions)options;
- (void)resolveWithTimeout:(NSTimeInterval)timeout;
- (void)stop;
+ (NSDictionary<NSString *, NSData *> *)dictionaryFromTXTRecordData:(NSData *)txtData;
+ (NSData *)dataFromTXTRecordDictionary:(NSDictionary<NSString *, NSData *> *)txtDictionary;
- (BOOL)getInputStream:(out __strong NSInputStream *_Nullable *_Nullable)inputStream outputStream:(out __strong NSOutputStream *_Nullable *_Nullable)outputStream;
- (BOOL)setTXTRecordData:(nullable NSData *)recordData;
- (nullable NSData *)TXTRecordData;
- (void)startMonitoring;
- (void)stopMonitoring;
@end
@interface NSNetServiceBrowser : NSObject
@property(nullable, assign) id<NSNetServiceBrowserDelegate> delegate;
@property BOOL includesPeerToPeer;
- (void)scheduleInRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
- (void)searchForBrowsableDomains;
- (void)searchForRegistrationDomains;
- (void)searchForServicesOfType:(NSString *)type inDomain:(NSString *)domainString;
- (void)stop;
@end
@protocol NSNetServiceDelegate <NSObject>
@optional
- (void)netServiceWillPublish:(NSNetService *)sender;
- (void)netServiceDidPublish:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary<NSString *, NSNumber *> *)errorDict;
- (void)netServiceWillResolve:(NSNetService *)sender;
- (void)netServiceDidResolveAddress:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didNotResolve:(NSDictionary<NSString *, NSNumber *> *)errorDict;
- (void)netServiceDidStop:(NSNetService *)sender;
- (void)netService:(NSNetService *)sender didUpdateTXTRecordData:(NSData *)data;
- (void)netService:(NSNetService *)sender didAcceptConnectionWithInputStream:(NSInputStream *)inputStream outputStream:(NSOutputStream *)outputStream;
@end
@protocol NSNetServiceBrowserDelegate <NSObject>
@optional
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser *)browser;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary<NSString *, NSNumber *> *)errorDict;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindDomain:(NSString *)domainString moreComing:(BOOL)moreComing;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)moreComing;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveDomain:(NSString *)domainString moreComing:(BOOL)moreComing;
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service moreComing:(BOOL)moreComing;
@end
NS_ASSUME_NONNULL_END
#endif
