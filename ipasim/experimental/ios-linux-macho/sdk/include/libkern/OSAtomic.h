#ifndef APX_LIBKERN_OSATOMIC_H
#define APX_LIBKERN_OSATOMIC_H
#include <sys/cdefs.h>
#include <sys/types.h>
#include <stdbool.h>
#include <stdint.h>
typedef int32_t OSSpinLock;
#define OS_SPINLOCK_INIT 0
typedef struct __attribute__((aligned(16))) { void *opaque1; long opaque2; } OSQueueHead;
typedef struct __attribute__((aligned(16))) { void *opaque1, *opaque2; int opaque3; } OSFifoQueueHead;
#define OS_ATOMIC_QUEUE_INIT { 0, 0 }
#define OS_ATOMIC_FIFO_QUEUE_INIT { 0, 0, 0 }
__BEGIN_DECLS
int32_t OSAtomicAdd32(int32_t, volatile int32_t *), OSAtomicAdd32Barrier(int32_t, volatile int32_t *), OSAtomicIncrement32(volatile int32_t *), OSAtomicIncrement32Barrier(volatile int32_t *), OSAtomicDecrement32(volatile int32_t *), OSAtomicDecrement32Barrier(volatile int32_t *);
int64_t OSAtomicAdd64(int64_t, volatile int64_t *), OSAtomicAdd64Barrier(int64_t, volatile int64_t *), OSAtomicIncrement64(volatile int64_t *), OSAtomicIncrement64Barrier(volatile int64_t *), OSAtomicDecrement64(volatile int64_t *), OSAtomicDecrement64Barrier(volatile int64_t *);
int32_t OSAtomicOr32(uint32_t, volatile uint32_t *), OSAtomicOr32Barrier(uint32_t, volatile uint32_t *), OSAtomicOr32Orig(uint32_t, volatile uint32_t *), OSAtomicOr32OrigBarrier(uint32_t, volatile uint32_t *);
int32_t OSAtomicAnd32(uint32_t, volatile uint32_t *), OSAtomicAnd32Barrier(uint32_t, volatile uint32_t *), OSAtomicAnd32Orig(uint32_t, volatile uint32_t *), OSAtomicAnd32OrigBarrier(uint32_t, volatile uint32_t *);
int32_t OSAtomicXor32(uint32_t, volatile uint32_t *), OSAtomicXor32Barrier(uint32_t, volatile uint32_t *), OSAtomicXor32Orig(uint32_t, volatile uint32_t *), OSAtomicXor32OrigBarrier(uint32_t, volatile uint32_t *);
bool OSAtomicCompareAndSwap32(int32_t, int32_t, volatile int32_t *), OSAtomicCompareAndSwap32Barrier(int32_t, int32_t, volatile int32_t *), OSAtomicCompareAndSwap64(int64_t, int64_t, volatile int64_t *), OSAtomicCompareAndSwap64Barrier(int64_t, int64_t, volatile int64_t *);
bool OSAtomicCompareAndSwapPtr(void *, void *, void *volatile *), OSAtomicCompareAndSwapPtrBarrier(void *, void *, void *volatile *), OSAtomicCompareAndSwapInt(int, int, volatile int *), OSAtomicCompareAndSwapIntBarrier(int, int, volatile int *), OSAtomicCompareAndSwapLong(long, long, volatile long *), OSAtomicCompareAndSwapLongBarrier(long, long, volatile long *);
bool OSAtomicTestAndSet(uint32_t, volatile void *), OSAtomicTestAndSetBarrier(uint32_t, volatile void *), OSAtomicTestAndClear(uint32_t, volatile void *), OSAtomicTestAndClearBarrier(uint32_t, volatile void *);
void OSMemoryBarrier(void), OSSpinLockLock(volatile OSSpinLock *), OSSpinLockUnlock(volatile OSSpinLock *);
bool OSSpinLockTry(volatile OSSpinLock *);
void OSAtomicEnqueue(OSQueueHead *, void *, size_t offset), *OSAtomicDequeue(OSQueueHead *, size_t offset);
void OSAtomicFifoEnqueue(OSFifoQueueHead *, void *, size_t offset), *OSAtomicFifoDequeue(OSFifoQueueHead *, size_t offset);
__END_DECLS
#endif
