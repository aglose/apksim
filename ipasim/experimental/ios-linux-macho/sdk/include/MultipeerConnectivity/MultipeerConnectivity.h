#ifndef APX_MULTIPEERCONNECTIVITY_H
#define APX_MULTIPEERCONNECTIVITY_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class MCAdvertiserAssistant, MCBrowserViewController, MCNearbyServiceAdvertiser, MCNearbyServiceBrowser, MCPeerID,
    MCSession;
@protocol MCAdvertiserAssistantDelegate, MCBrowserViewControllerDelegate, MCNearbyServiceAdvertiserDelegate,
    MCNearbyServiceBrowserDelegate, MCSessionDelegate;
FOUNDATION_EXPORT NSString *const MCErrorDomain;
typedef NS_ENUM(NSInteger, MCSessionSendDataMode) {
  MCSessionSendDataReliable,
  MCSessionSendDataUnreliable,
};
typedef NS_ENUM(NSInteger, MCSessionState) {
  MCSessionStateNotConnected,
  MCSessionStateConnecting,
  MCSessionStateConnected,
};
typedef NS_ENUM(NSInteger, MCEncryptionPreference) {
  MCEncryptionOptional,
  MCEncryptionRequired,
  MCEncryptionNone,
};
typedef NS_ERROR_ENUM(MCErrorDomain, MCErrorCode) {
  MCErrorUnknown,
  MCErrorNotConnected,
  MCErrorInvalidParameter,
  MCErrorUnsupported,
  MCErrorTimedOut,
  MCErrorCancelled NS_SWIFT_NAME(cancelled),
  MCErrorUnavailable,
};
FOUNDATION_EXPORT const NSUInteger kMCSessionMaximumNumberOfPeers;
FOUNDATION_EXPORT const NSUInteger kMCSessionMinimumNumberOfPeers;
@protocol MCAdvertiserAssistantDelegate <NSObject>
@optional
- (void)advertiserAssistantWillPresentInvitation:(MCAdvertiserAssistant *)advertiserAssistant;
- (void)advertiserAssistantDidDismissInvitation:(MCAdvertiserAssistant *)advertiserAssistant;
@end
@protocol MCBrowserViewControllerDelegate <NSObject>
@optional
- (BOOL)browserViewController:(MCBrowserViewController *)browserViewController
    shouldPresentNearbyPeer:(MCPeerID *)peerID
    withDiscoveryInfo:(nullable NSDictionary<NSString *, NSString *> *)info;
@required
- (void)browserViewControllerDidFinish:(MCBrowserViewController *)browserViewController;
- (void)browserViewControllerWasCancelled:(MCBrowserViewController *)browserViewController;
@end
@protocol MCNearbyServiceAdvertiserDelegate <NSObject>
@optional
- (void)advertiser:(MCNearbyServiceAdvertiser *)advertiser didNotStartAdvertisingPeer:(NSError *)error;
@required
- (void)advertiser:(MCNearbyServiceAdvertiser *)advertiser didReceiveInvitationFromPeer:(MCPeerID *)peerID
    withContext:(nullable NSData *)context
    invitationHandler:(void (^)(BOOL accept, MCSession *_Nullable session))invitationHandler;
@end
@protocol MCNearbyServiceBrowserDelegate <NSObject>
@optional
- (void)browser:(MCNearbyServiceBrowser *)browser didNotStartBrowsingForPeers:(NSError *)error;
@required
- (void)browser:(MCNearbyServiceBrowser *)browser foundPeer:(MCPeerID *)peerID
    withDiscoveryInfo:(nullable NSDictionary<NSString *, NSString *> *)info;
- (void)browser:(MCNearbyServiceBrowser *)browser lostPeer:(MCPeerID *)peerID;
@end
@protocol MCSessionDelegate <NSObject>
- (void)session:(MCSession *)session didReceiveData:(NSData *)data fromPeer:(MCPeerID *)peerID
    NS_SWIFT_NAME(session(_:didReceive:fromPeer:));
- (void)session:(MCSession *)session didStartReceivingResourceWithName:(NSString *)resourceName
    fromPeer:(MCPeerID *)peerID withProgress:(NSProgress *)progress
    NS_SWIFT_NAME(session(_:didStartReceivingResourceWithName:fromPeer:with:));
- (void)session:(MCSession *)session didFinishReceivingResourceWithName:(NSString *)resourceName
    fromPeer:(MCPeerID *)peerID atURL:(nullable NSURL *)localURL withError:(nullable NSError *)error
    NS_SWIFT_NAME(session(_:didFinishReceivingResourceWithName:fromPeer:at:withError:));
- (void)session:(MCSession *)session didReceiveStream:(NSInputStream *)stream withName:(NSString *)streamName
    fromPeer:(MCPeerID *)peerID NS_SWIFT_NAME(session(_:didReceive:withName:fromPeer:));
- (void)session:(MCSession *)session peer:(MCPeerID *)peerID didChangeState:(MCSessionState)state
    NS_SWIFT_NAME(session(_:peer:didChange:));
@optional
- (void)session:(MCSession *)session didReceiveCertificate:(nullable NSArray *)certificate fromPeer:(MCPeerID *)peerID
    certificateHandler:(void (^)(BOOL accept))certificateHandler;
@end
@interface MCAdvertiserAssistant : NSObject
- (instancetype)initWithServiceType:(NSString *)serviceType
    discoveryInfo:(nullable NSDictionary<NSString *, NSString *> *)info session:(MCSession *)session;
@property (nonatomic, readonly) MCSession *session;
@property (nonatomic, weak, nullable) id<MCAdvertiserAssistantDelegate> delegate;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *discoveryInfo;
@property (nonatomic, readonly) NSString *serviceType;
- (void)start;
- (void)stop;
@end
@interface MCBrowserViewController : UIViewController <MCNearbyServiceBrowserDelegate, NSCoding>
- (instancetype)initWithServiceType:(NSString *)serviceType session:(MCSession *)session;
- (instancetype)initWithBrowser:(MCNearbyServiceBrowser *)browser session:(MCSession *)session;
@property (nonatomic, weak, nullable) id<MCBrowserViewControllerDelegate> delegate;
@property (nonatomic, readonly, nullable) MCNearbyServiceBrowser *browser;
@property (nonatomic, readonly) MCSession *session;
@property (nonatomic) NSUInteger maximumNumberOfPeers;
@property (nonatomic) NSUInteger minimumNumberOfPeers;
@end
@interface MCNearbyServiceAdvertiser : NSObject
- (instancetype)initWithPeer:(MCPeerID *)myPeerID discoveryInfo:(nullable NSDictionary<NSString *, NSString *> *)info
    serviceType:(NSString *)serviceType;
@property (nonatomic, weak, nullable) id<MCNearbyServiceAdvertiserDelegate> delegate;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *discoveryInfo;
@property (nonatomic, readonly) MCPeerID *myPeerID;
@property (nonatomic, readonly) NSString *serviceType;
- (void)startAdvertisingPeer;
- (void)stopAdvertisingPeer;
@end
@interface MCNearbyServiceBrowser : NSObject
- (instancetype)initWithPeer:(MCPeerID *)myPeerID serviceType:(NSString *)serviceType;
@property (nonatomic, weak, nullable) id<MCNearbyServiceBrowserDelegate> delegate;
@property (nonatomic, readonly) MCPeerID *myPeerID;
@property (nonatomic, readonly) NSString *serviceType;
- (void)startBrowsingForPeers;
- (void)stopBrowsingForPeers;
- (void)invitePeer:(MCPeerID *)peerID toSession:(MCSession *)session withContext:(nullable NSData *)context
    timeout:(NSTimeInterval)timeout NS_SWIFT_NAME(invitePeer(_:to:withContext:timeout:));
@end
@interface MCPeerID : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithDisplayName:(NSString *)myDisplayName;
@property (nonatomic, readonly) NSString *displayName;
@end
@interface MCSession : NSObject
- (instancetype)initWithPeer:(MCPeerID *)myPeerID;
- (instancetype)initWithPeer:(MCPeerID *)myPeerID securityIdentity:(nullable NSArray *)identity
    encryptionPreference:(MCEncryptionPreference)encryptionPreference;
@property (nonatomic, weak, nullable) id<MCSessionDelegate> delegate;
@property (nonatomic, readonly) MCEncryptionPreference encryptionPreference;
@property (nonatomic, readonly) MCPeerID *myPeerID;
@property (nonatomic, readonly, nullable) NSArray *securityIdentity;
- (void)connectPeer:(MCPeerID *)peerID withNearbyConnectionData:(NSData *)data;
- (void)cancelConnectPeer:(MCPeerID *)peerID;
@property (nonatomic, readonly) NSArray<MCPeerID *> *connectedPeers;
- (void)nearbyConnectionDataForPeer:(MCPeerID *)peerID
    withCompletionHandler:(void (^)(NSData *_Nullable connectionData, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(nearbyConnectionData(forPeer:withCompletionHandler:));
- (BOOL)sendData:(NSData *)data toPeers:(NSArray<MCPeerID *> *)peerIDs withMode:(MCSessionSendDataMode)mode
    error:(NSError **)error NS_SWIFT_NAME(send(_:toPeers:with:));
- (nullable NSProgress *)sendResourceAtURL:(NSURL *)resourceURL withName:(NSString *)resourceName
    toPeer:(MCPeerID *)peerID withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(sendResource(at:withName:toPeer:withCompletionHandler:));
- (nullable NSOutputStream *)startStreamWithName:(NSString *)streamName toPeer:(MCPeerID *)peerID
    error:(NSError **)error NS_SWIFT_NAME(startStream(withName:toPeer:));
- (void)disconnect;
@end
NS_ASSUME_NONNULL_END
#endif
