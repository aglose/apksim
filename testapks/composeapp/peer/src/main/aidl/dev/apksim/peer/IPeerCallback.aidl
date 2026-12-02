// A callback the test app hands the peer's service (IPeerService.ping): the peer calls it back across apps.
package dev.apksim.peer;

oneway interface IPeerCallback {
    void pong(int n, String from);
}
