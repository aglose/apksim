// libapx-unused.so: in place of libxml2 (with 36 MB of ICU), libedit and libdrm, which Mesa and LLVM are linked with and which drawing in memory
// never calls. LLVM reads manifests of Windows programs with the first and has a line editor for its tools over the second; Mesa asks a graphics card with
// the third. Each function answers NULL or 0, "it did not work" to all callers there, and libdrm's -1. If a later version needs another name,
// the Dockerfile's check (ldd -r) fails with it.
#define NONE(name) long name(void) { return 0; }
NONE(xmlAddChild) NONE(xmlCopyNamespace) NONE(xmlDocDumpFormatMemoryEnc) NONE(xmlDocGetRootElement) NONE(xmlDocSetRootElement) NONE(xmlFreeDoc)
NONE(xmlFreeNode) NONE(xmlFreeNs) NONE(xmlNewDoc) NONE(xmlNewNs) NONE(xmlNewProp) NONE(xmlReadMemory) NONE(xmlSetGenericErrorFunc) NONE(xmlStrdup)
NONE(xmlUnlinkNode)
static void free_none(void *p) { (void)p; }
void (*xmlFree)(void *) = free_none;  // a variable in libxml2 too
NONE(el_end) NONE(el_get) NONE(el_gets) NONE(el_init) NONE(el_insertstr) NONE(el_line) NONE(el_push) NONE(el_set)
NONE(history) NONE(history_end) NONE(history_init)
int drmGetCap(void) { return -1; }
int drmIoctl(void) { return -1; }
