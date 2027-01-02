#ifndef NSXPCConnection_h
#define NSXPCConnection_h
#import <Foundation/NSObject.h>
NS_ASSUME_NONNULL_BEGIN
@class NSXPCConnection, NSXPCInterface, NSXPCListener, NSXPCListenerEndpoint, NSSet<ObjectType>, NSError;
@protocol NSXPCProxyCreating
- (id)remoteObjectProxy;
- (id)remoteObjectProxyWithErrorHandler:(void (^)(NSError *error))handler;
@optional
- (id)synchronousRemoteObjectProxyWithErrorHandler:(void (^)(NSError *error))handler;
@end
@interface NSXPCConnection : NSObject <NSXPCProxyCreating>
- (instancetype)initWithListenerEndpoint:(NSXPCListenerEndpoint *)endpoint;
@property (nullable, readonly, copy) NSString *serviceName;
@property (readonly, retain) NSXPCListenerEndpoint *endpoint;
@property (nullable, retain) NSXPCInterface *exportedInterface, *remoteObjectInterface;
@property (nullable, retain) id exportedObject;
@property (readonly, retain) id remoteObjectProxy;
@property (nullable, copy) void (^interruptionHandler)(void), (^invalidationHandler)(void);
- (void)activate;
- (void)resume;
- (void)suspend;
- (void)invalidate;
- (void)scheduleSendBarrierBlock:(void (^)(void))block;
@end
@protocol NSXPCListenerDelegate <NSObject>
@optional
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)newConnection;
@end
@interface NSXPCListener : NSObject
+ (NSXPCListener *)serviceListener;
+ (NSXPCListener *)anonymousListener;
@property (nullable, weak) id<NSXPCListenerDelegate> delegate;
@property (readonly, retain) NSXPCListenerEndpoint *endpoint;
- (void)activate;
- (void)resume;
- (void)suspend;
- (void)invalidate;
@end
@interface NSXPCInterface : NSObject
+ (NSXPCInterface *)interfaceWithProtocol:(Protocol *)protocol;
@property (assign) Protocol *protocol;
- (void)setClasses:(NSSet<Class> *)classes forSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)ofReply;
- (NSSet<Class> *)classesForSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)ofReply;
- (void)setInterface:(NSXPCInterface *)ifc forSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)ofReply;
- (nullable NSXPCInterface *)interfaceForSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)ofReply;
@end
@interface NSXPCListenerEndpoint : NSObject
@end
NS_ASSUME_NONNULL_END
#endif
