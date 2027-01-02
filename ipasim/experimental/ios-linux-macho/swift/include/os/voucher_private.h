// Vouchers carry a request's identity between processes on iOS. There are none here, so a job never holds one; the
// field in a job stays, since its layout is what apps are compiled against.
#pragma once
typedef void *voucher_t;
static inline voucher_t _Nullable voucher_copy(void) { return 0; }
static inline voucher_t _Nullable voucher_adopt(voucher_t _Nullable voucher) { return 0; }
#ifndef os_release
#define os_release(voucher) ((void)(voucher))
#endif
