// A reader whose tags come from the control command `nfc`.
#ifndef APX_NFC_PRIVATE_H
#define APX_NFC_PRIVATE_H
#import <CoreNFC/CoreNFC.h>
#import "ApxSystem_Private.h"

NSError *ApxNFCError(NSInteger code);
NSData *ApxNFCBytes(id text);  // "0A ff" or "text:hello"; nil if it is neither
NSString *ApxNFCHex(NSData *data);
@interface NFCNDEFMessage ()
- (NSData *)_apxData;
@end
// A tag near the phone: one object for the app per detection, all of one `ApxNFCTag`'s `_about`.
@interface ApxNFCTag : NSObject <NFCTag, NFCNDEFTag> {
 @package
  NSMutableDictionary *_about;  // of the command; what the app writes goes into it
  NFCTagType _type;
  __weak NFCReaderSession *_session;
  NSString *_aid;
}
- (NFCNDEFMessage *)apxMessage;
@end
@interface ApxNFCTag (Kinds)
+ (ApxNFCTag *)tagAbout:(NSMutableDictionary *)about session:(NFCReaderSession *)session;  // nil: of no kind there is
@end
@interface NFCReaderSession () {
 @package
  id<NFCTag> _connected;
  NSUInteger _round;  // of polling: tags of an earlier one are gone
}
@property (atomic) BOOL apxActive;
- (instancetype)initApxDelegate:(id)delegate queue:(dispatch_queue_t)queue;
- (void)_apxPoll;
- (void)_apxEnd:(NSInteger)code;
// For a kind of session.
- (void)_apxActive;
- (void)_apxFound:(ApxNFCTag *)tag;
- (void)_apxEnded:(NSError *)error;
@end
NSMutableDictionary *ApxNFCPresent(void);  // the tag that is near, or nil
#endif
