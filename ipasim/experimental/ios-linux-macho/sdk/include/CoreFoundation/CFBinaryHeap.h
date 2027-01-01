#ifndef APX_CFBINARYHEAP_H
#define APX_CFBINARYHEAP_H
#include <CoreFoundation/CFBase.h>
typedef struct {
  CFIndex version;
  void *info;
  const void *(*retain)(const void *info);
  void (*release)(const void *info);
  CFStringRef (*copyDescription)(const void *info);
} CFBinaryHeapCompareContext;
typedef struct {
  CFIndex version;
  const void *(*retain)(CFAllocatorRef allocator, const void *ptr);
  void (*release)(CFAllocatorRef allocator, const void *ptr);
  CFStringRef (*copyDescription)(const void *ptr);
  CFComparisonResult (*compare)(const void *ptr1, const void *ptr2, void *context);
} CFBinaryHeapCallBacks;
typedef void (*CFBinaryHeapApplierFunction)(const void *val, void *context);
typedef struct CF_BRIDGED_MUTABLE_TYPE(id) __CFBinaryHeap *CFBinaryHeapRef;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
extern const CFBinaryHeapCallBacks kCFStringBinaryHeapCallBacks;
CFTypeID CFBinaryHeapGetTypeID(void);
CFBinaryHeapRef CFBinaryHeapCreate(CFAllocatorRef allocator, CFIndex capacity, const CFBinaryHeapCallBacks *callBacks, const CFBinaryHeapCompareContext *compareContext);
CFBinaryHeapRef CFBinaryHeapCreateCopy(CFAllocatorRef allocator, CFIndex capacity, CFBinaryHeapRef heap);
CFIndex CFBinaryHeapGetCount(CFBinaryHeapRef heap);
CFIndex CFBinaryHeapGetCountOfValue(CFBinaryHeapRef heap, const void *value);
Boolean CFBinaryHeapContainsValue(CFBinaryHeapRef heap, const void *value);
const void *CFBinaryHeapGetMinimum(CFBinaryHeapRef heap);
Boolean CFBinaryHeapGetMinimumIfPresent(CFBinaryHeapRef heap, const void **value);
void CFBinaryHeapGetValues(CFBinaryHeapRef heap, const void **values);
void CFBinaryHeapApplyFunction(CFBinaryHeapRef heap, CFBinaryHeapApplierFunction applier, void *context);
void CFBinaryHeapAddValue(CFBinaryHeapRef heap, const void *value);
void CFBinaryHeapRemoveMinimumValue(CFBinaryHeapRef heap);
void CFBinaryHeapRemoveAllValues(CFBinaryHeapRef heap);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
