// paths.so for one test (protocol.py, first): two threads of the network process meet where they waited for each other for good, where it was 1 start in 40.
// GLib holds one lock while a class is set up, and takes it to give a type its interfaces:
//   the main thread     sets up SoupSession (has the lock), which asks for GInetSocketAddress: waits until whoever registers that is done
//   a thread of GIO's   connects to D-Bus for the power profile, registers GInetSocketAddress, and wants the lock
// So the main thread goes on only when the other registers, and the other only when the main thread asks. APXWEB_STORAGE/order says whether there was
// another, "alone" or "both", and the process's D-Bus addresses: a machine so slow that the other comes after 2 s also gives "alone".
#include "../paths.c"
#include <stdatomic.h>
#include <stdbool.h>
#include <time.h>
void *g_power_profile_monitor_dup_default(void);
unsigned long g_inet_socket_address_get_type(void);
void g_type_add_interface_static(unsigned long type, unsigned long interface, const void *info);
const char *g_type_name(unsigned long type);

static atomic_bool asks, registers;
static void until(atomic_bool *there) { for (int i = 0; i < 2000 && !*there; i++) nanosleep(&(struct timespec){ 0, 1000000 }, NULL); }

// This starts the other thread. The main thread waits here, where it has no lock yet: with it, the other would not get as far.
void *g_power_profile_monitor_dup_default(void)
{
    void *monitor = NEXT(g_power_profile_monitor_dup_default)();
    char file[PATH_MAX];
    until(&registers);
    snprintf(file, sizeof file, "%s/order", getenv("APXWEB_STORAGE"));
    FILE *f = fopen(file, "we");
    const char *system = getenv("DBUS_SYSTEM_BUS_ADDRESS"), *session = getenv("DBUS_SESSION_BUS_ADDRESS");
    if (!f || fprintf(f, "%s %s %s", registers ? "both" : "alone", system ? system : "-", session ? session : "-") < 0 || fclose(f)) abort();
    return monitor;
}
unsigned long g_inet_socket_address_get_type(void)
{
    if (gettid() == getpid()) asks = true;
    return NEXT(g_inet_socket_address_get_type)();
}
void g_type_add_interface_static(unsigned long type, unsigned long interface, const void *info)
{
    if (gettid() != getpid() && !strcmp(g_type_name(type), "GInetSocketAddress")) { registers = true; until(&asks); }
    NEXT(g_type_add_interface_static)(type, interface, info);
}
