#ifndef APX_NSSTREAM_H
#define APX_NSSTREAM_H
#include <Foundation/NSError.h>
#include <Foundation/NSObject.h>
@class NSData, NSRunLoop, NSString, NSURL, NSHost;
@protocol NSStreamDelegate;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSStreamPropertyKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(Stream.PropertyKey);
typedef NS_ENUM(NSUInteger, NSStreamStatus) {
  NSStreamStatusNotOpen = 0,
  NSStreamStatusOpening = 1,
  NSStreamStatusOpen = 2,
  NSStreamStatusReading = 3,
  NSStreamStatusWriting = 4,
  NSStreamStatusAtEnd = 5,
  NSStreamStatusClosed = 6,
  NSStreamStatusError = 7
};
typedef NS_OPTIONS(NSUInteger, NSStreamEvent) {
  NSStreamEventNone = 0,
  NSStreamEventOpenCompleted = 1UL << 0,
  NSStreamEventHasBytesAvailable = 1UL << 1,
  NSStreamEventHasSpaceAvailable = 1UL << 2,
  NSStreamEventErrorOccurred = 1UL << 3,
  NSStreamEventEndEncountered = 1UL << 4
};
@interface NSStream : NSObject
- (void)open;
- (void)close;
@property(nullable, assign) id<NSStreamDelegate> delegate;
- (nullable id)propertyForKey:(NSStreamPropertyKey)key;
- (BOOL)setProperty:(nullable id)property forKey:(NSStreamPropertyKey)key;
- (void)scheduleInRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)aRunLoop forMode:(NSRunLoopMode)mode;
@property(readonly) NSStreamStatus streamStatus;
@property(nullable, readonly, copy) NSError *streamError;
@end
@interface NSInputStream : NSStream
- (NSInteger)read:(uint8_t *)buffer maxLength:(NSUInteger)len;
- (BOOL)getBuffer:(uint8_t *_Nullable *_Nonnull)buffer length:(NSUInteger *)len;
@property(readonly) BOOL hasBytesAvailable;
- (instancetype)initWithData:(NSData *)data;
- (nullable instancetype)initWithURL:(NSURL *)url;
- (nullable instancetype)initWithFileAtPath:(NSString *)path;
+ (nullable instancetype)inputStreamWithData:(NSData *)data;
+ (nullable instancetype)inputStreamWithFileAtPath:(NSString *)path;
+ (nullable instancetype)inputStreamWithURL:(NSURL *)url;
@end
@interface NSOutputStream : NSStream
- (NSInteger)write:(const uint8_t *)buffer maxLength:(NSUInteger)len;
@property(readonly) BOOL hasSpaceAvailable;
- (instancetype)initToMemory;
- (instancetype)initToBuffer:(uint8_t *)buffer capacity:(NSUInteger)capacity;
- (nullable instancetype)initWithURL:(NSURL *)url append:(BOOL)shouldAppend;
- (nullable instancetype)initToFileAtPath:(NSString *)path append:(BOOL)shouldAppend;
+ (instancetype)outputStreamToMemory;
+ (instancetype)outputStreamToBuffer:(uint8_t *)buffer capacity:(NSUInteger)capacity;
+ (instancetype)outputStreamToFileAtPath:(NSString *)path append:(BOOL)shouldAppend;
+ (nullable instancetype)outputStreamWithURL:(NSURL *)url append:(BOOL)shouldAppend;
@end
@interface NSStream (NSStreamBoundPairCreationExtensions)
+ (void)getBoundStreamsWithBufferSize:(NSUInteger)bufferSize
                          inputStream:(NSInputStream *_Nullable *_Nullable)inputStream
                         outputStream:(NSOutputStream *_Nullable *_Nullable)outputStream;
@end
@interface NSStream (NSSocketStreamCreationExtensions)
+ (void)getStreamsToHostWithName:(NSString *)hostname
                            port:(NSInteger)port
                     inputStream:(NSInputStream *_Nullable *_Nullable)inputStream
                    outputStream:(NSOutputStream *_Nullable *_Nullable)outputStream;
@end
@protocol NSStreamDelegate <NSObject>
@optional
- (void)stream:(NSStream *)aStream handleEvent:(NSStreamEvent)eventCode;
@end
FOUNDATION_EXPORT NSStreamPropertyKey const NSStreamDataWrittenToMemoryStreamKey, NSStreamFileCurrentOffsetKey,
    NSStreamSocketSecurityLevelKey, NSStreamNetworkServiceType, NSStreamSOCKSProxyConfigurationKey;
typedef NSString *NSStreamSocketSecurityLevel, *NSStreamSOCKSProxyConfiguration, *NSStreamSOCKSProxyVersion, *NSStreamNetworkServiceTypeValue;
FOUNDATION_EXPORT NSStreamSocketSecurityLevel const NSStreamSocketSecurityLevelNone, NSStreamSocketSecurityLevelSSLv2, NSStreamSocketSecurityLevelSSLv3,
    NSStreamSocketSecurityLevelTLSv1, NSStreamSocketSecurityLevelNegotiatedSSL;
FOUNDATION_EXPORT NSStreamSOCKSProxyConfiguration const NSStreamSOCKSProxyHostKey, NSStreamSOCKSProxyPortKey, NSStreamSOCKSProxyVersionKey,
    NSStreamSOCKSProxyUserKey, NSStreamSOCKSProxyPasswordKey;
FOUNDATION_EXPORT NSStreamSOCKSProxyVersion const NSStreamSOCKSProxyVersion4, NSStreamSOCKSProxyVersion5;
FOUNDATION_EXPORT NSStreamNetworkServiceTypeValue const NSStreamNetworkServiceTypeVoIP, NSStreamNetworkServiceTypeVideo, NSStreamNetworkServiceTypeBackground,
    NSStreamNetworkServiceTypeVoice, NSStreamNetworkServiceTypeCallSignaling;
FOUNDATION_EXPORT NSErrorDomain const NSStreamSocketSSLErrorDomain, NSStreamSOCKSErrorDomain;
NS_ASSUME_NONNULL_END
#endif
