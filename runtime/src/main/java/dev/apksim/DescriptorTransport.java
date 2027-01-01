package dev.apksim;

import dev.apksim.BinderLink.Caller;
import java.io.IOException;

/**
 * Optional out-of-band file-descriptor transport for {@link RemoteBinders} (for example,
 * {@code SCM_RIGHTS} over a Unix datagram socketpair). Core ships no implementation; an opt-in
 * plugin may register one when bare or unlinked descriptors must cross Binder transactions.
 *
 * <p>{@code peerPort} is the remote Binder endpoint port on an outgoing connection (&gt;= 0) and
 * {@code -1} on an accepted connection; {@code peer} identifies the remote caller when known.
 */
interface DescriptorTransport {
  /** Whether this transport has a descriptor channel for the connection ({@code peerPort}, {@code peer}). */
  boolean hasChannel(int peerPort, Caller peer);

  /** Sends {@code fd} over the connection's channel and returns the wire tag recorded in the Parcel frame. */
  int send(int peerPort, Caller peer, int fd) throws IOException;

  /** Receives the OS file descriptor for {@code tag} in wire order on the connection reader thread. */
  int receive(int peerPort, Caller peer, int tag) throws IOException;
}
