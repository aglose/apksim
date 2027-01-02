#ifndef APX_COMMONRANDOM_H
#define APX_COMMONRANDOM_H
#include <CommonCrypto/CommonCryptoError.h>
#include <sys/cdefs.h>
#include <sys/types.h>
typedef CCCryptorStatus CCRNGStatus;
__BEGIN_DECLS
CCRNGStatus CCRandomGenerateBytes(void *bytes, size_t count);
__END_DECLS
#endif
