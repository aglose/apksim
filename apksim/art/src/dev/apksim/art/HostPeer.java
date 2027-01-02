package dev.apksim.art;

/**
 * The host face of a guest object. {@link PeerClass} generates the implementations: real subclasses of a JDK class
 * and its interfaces, whose every method asks the guest first. JDK code can then call a guest Comparator,
 * AbstractMap, InputStream or Exception like any other object. The odd names cannot clash with a JDK method.
 */
interface HostPeer {
  Vm.Obj apksim$guest();
  Vm apksim$vm();
  void apksim$bind(Vm.Obj guest);
}
