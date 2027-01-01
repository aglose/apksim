// Keys, identities and what a certificate says, shared by the files of this folder and by TLS (Foundation/net).
#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "apx.h"
#include "keys.h"

@interface __APXKey : NSObject {
 @public
  NSString *_type, *_kind;  // values of kSecAttrKeyType and kSecAttrKeyClass
  NSData *_data;            // the external representation
  NSUInteger _bits;
  BOOL _enclave;  // made for the Secure Enclave: there is none, but its data is not given away
}
@end
@interface __APXIdentity : NSObject {
 @public
  id _certificate;  // SecCertificateRef
  __APXKey *_key;
}
@end
__APXKey *ApxKeyMake(NSString *type, NSString *kind, NSData *data);  // nil: not such a key
__APXKey *ApxKeyPublic(__APXKey *key);
NSData *ApxKeyHash(__APXKey *key);  // SHA-1 of the public key: how a key and its certificate find each other
NSData *ApxKeyDER(__APXKey *key);   // a private key as libcrypto reads it
// An identity and certificates above it for TLS: `list` is what kCFStreamSSLCertificates and SSLSetCertificate take, the identity first.
// The memory that *out points to is the result's. nil: there is no identity in it.
NSData *ApxIdentityBytes(NSArray *list, ApxIdentity *out);
id ApxIdentityMake(id certificate, __APXKey *key);  // nil: the key is another's

// Attributes of an item: kSecAttrSubject and so on. nil: it cannot be read.
NSDictionary<NSString *, id> *ApxCertificateAttributes(NSData *der);
// `at`: from kSecMatchValidOnDate. Texts of the subject, addresses of it and of its alternative names.
BOOL ApxCertificateValidOn(NSData *der, NSDate *at);
NSArray<NSString *> *ApxCertificateSubjects(NSData *der);
NSArray<NSString *> *ApxCertificateAddresses(NSData *der);
