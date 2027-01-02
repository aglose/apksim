#ifndef APX_OBJC_MESSAGE_H
#define APX_OBJC_MESSAGE_H
#include <objc/runtime.h>
struct objc_super { __unsafe_unretained id receiver; __unsafe_unretained Class super_class; };
__BEGIN_DECLS
void objc_msgSend(void), objc_msgSendSuper(void), objc_msgSendSuper2(void);
void _objc_msgForward(void), method_invoke(void);
__END_DECLS
#endif
