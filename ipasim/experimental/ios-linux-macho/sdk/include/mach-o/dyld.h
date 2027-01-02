#ifndef APX_MACH_O_DYLD_H
#define APX_MACH_O_DYLD_H
#include <sys/cdefs.h>
#include <mach-o/loader.h>
__BEGIN_DECLS
uint32_t _dyld_image_count(void);
const struct mach_header *_dyld_get_image_header(uint32_t);
intptr_t _dyld_get_image_vmaddr_slide(uint32_t);
const char *_dyld_get_image_name(uint32_t);
void _dyld_register_func_for_add_image(void (*)(const struct mach_header *, intptr_t)), _dyld_register_func_for_remove_image(void (*)(const struct mach_header *, intptr_t));
int _NSGetExecutablePath(char *, uint32_t *);
__END_DECLS
#endif
