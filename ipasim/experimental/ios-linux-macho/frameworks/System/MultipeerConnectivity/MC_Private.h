// Peers are apps that run with the same --state folder: they find each other through runtime/bonjour.h and talk over 127.0.0.1. Nothing goes to
// the network, so nothing is encrypted either.
//
// A session listens for others and keeps one connection to each peer (ApxMCLink). What goes over it are frames: 4 bytes of length, big-endian,
// 1 byte of kind, and the contents. A stream or a resource has a connection of its own: one frame that says whose it is, then its bytes.
// A session's `secret` is known only to whom it was given to, and nobody gets in without it.
#ifndef APX_MC_PRIVATE_H
#define APX_MC_PRIVATE_H
#import <MultipeerConnectivity/MultipeerConnectivity.h>
#import "ApxSystem_Private.h"

enum {
  ApxMCInvite = 1,  // the first frame of a browser to an advertiser: from, called (its name), to, type, context, own (what ApxMCAccept has)
  ApxMCJoin,        // the first one to a session: secret, from, called, own (what ApxMCAccept has)
  ApxMCStream,      // of a stream: secret, from, called, name
  ApxMCResource,    // of a resource: secret, from, called, name, size; its bytes, then one byte back when they are in the file
  ApxMCAccept,      // port, secret, encryption
  ApxMCDecline,
  ApxMCBusy,        // the two called each other, and the other call is the one that counts
  ApxMCReady,       // the app has nothing against the peer's certificate; the two are connected when both said so
  ApxMCPeers,       // everyone in the session, for the two to connect to who is new: an array of {from, called, door}
  ApxMCData,
};
enum { kMostData = 100 << 20, kMostHello = 1 << 20 };  // UNDOCUMENTED: that a message has a limit, and the one of an invitation's context

void ApxLocalNetworkAsk(const char *type, void (^done)(int error));  // System/Support/LocalNetwork.m
dispatch_queue_t ApxMCQueue(void);  // all state below belongs to it; apps' code never runs on it
NSError *ApxMCError(MCErrorCode code);
int ApxMCPort(void);  // where this process listens, or 0; on the queue
int ApxMCDial(NSInteger port);  // a connected socket, or -1
// All n bytes, or NO. `stop` is asked twice a second (nil: never).
BOOL ApxMCMove(int fd, void *bytes, size_t n, BOOL out, BOOL (^stop)(void));
BOOL ApxMCSay(int fd, uint8_t kind, NSData *contents);
NSData *ApxMCPack(id plist);
void ApxMCCheckType(NSString *type);  // throws

@interface MCPeerID () {
 @public
  NSString *_key;  // 32 hexadecimal digits
}
+ (MCPeerID *)_apxPeer:(NSString *)key name:(NSString *)name;  // nil when they are not a peer's
@end

@interface ApxMCLink : NSObject {
 @public
  __weak MCSession *_session;
  MCPeerID *_peer;
  NSDictionary *_door;  // the peer's port and secret
  BOOL _taken, _ready, _heard, _over, _joins;
}
- (instancetype)initApxSocket:(int)fd;
- (void)apxSend:(uint8_t)kind contents:(NSData *)contents;
- (BOOL)apxUp;     // both sides are ready
- (BOOL)apxWaits;  // much is on its way already
- (void)apxRead;   // from now on its frames go to its session
- (void)apxClose;  // after what was sent
@end

@interface MCSession () {
 @public
  NSString *_secret;
  __weak MCBrowserViewController *_watcher;  // is told on the main thread
}
- (void)_apxInvite:(MCPeerID *)peer port:(NSInteger)port type:(NSString *)type context:(NSData *)context timeout:(NSTimeInterval)timeout;
- (void)_apxAccept:(ApxMCLink *)link door:(NSDictionary *)door;
- (void)_apxJoined:(ApxMCLink *)link door:(NSDictionary *)door;
- (void)_apxGot:(uint8_t)kind contents:(NSData *)contents from:(ApxMCLink *)link;
- (void)_apxLost:(ApxMCLink *)link;
- (ApxMCLink *)_apxLinkOf:(NSString *)key;
- (ApxMCLink *)_apxLinkThatOpens:(NSString *)key;  // of a peer that has just opened a stream or a resource
- (void)_apxStream:(int)fd about:(NSDictionary *)about link:(ApxMCLink *)link;
- (void)_apxResource:(int)fd about:(NSDictionary *)about link:(ApxMCLink *)link;
- (MCSessionState)_apxStateOf:(MCPeerID *)peer;
@end
MCSession *ApxMCSessionOf(NSString *secret);  // on the queue

@interface MCBrowserViewController ()
- (void)_apxChanged;
@end

@interface MCNearbyServiceAdvertiser ()
- (void)_apxInvited:(ApxMCLink *)link about:(NSDictionary *)about;
@end
MCNearbyServiceAdvertiser *ApxMCAdvertiserOf(NSString *key, NSString *type);  // on the queue
#endif
