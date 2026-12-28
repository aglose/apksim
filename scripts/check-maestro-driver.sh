#!/bin/bash
# Checks MaestroDriver.adapt on a plain JVM without Maestro (issue 1628): stand-ins for gRPC and for the driver's
# grpcServer, as Maestro 2.13.0 (forPort) and 2.14.0 (forAddress) have it, must bind on the bridge's own loopback port
# and be forwarded to; a grpcServer that sets its server up in any other way must be refused. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/asm*.jar | tr '\n' ':')"

cat > "$S/Server.java" <<'JAVA'
package io.grpc;
public class Server {
  private final java.net.InetSocketAddress asked;
  private java.net.ServerSocket socket;
  public Server(java.net.SocketAddress asked) { this.asked = (java.net.InetSocketAddress) asked; }
  public Server start() throws java.io.IOException {
    if (!asked.getAddress().isLoopbackAddress() || asked.getPort() != 0) throw new IllegalStateException("binds " + asked);
    socket = new java.net.ServerSocket(0, 1, asked.getAddress());
    return this;
  }
  public int getPort() { return socket.getLocalPort(); }
  public Server shutdownNow() throws java.io.IOException { socket.close(); return this; }
}
JAVA
cat > "$S/NettyServerBuilder.java" <<'JAVA'
package io.grpc.netty.shaded.io.grpc.netty;
import java.net.*;
public class NettyServerBuilder {
  private final SocketAddress address;
  private NettyServerBuilder(SocketAddress address) { this.address = address; }
  public static NettyServerBuilder forPort(int port) { return forAddress(new InetSocketAddress(port)); }
  public static NettyServerBuilder forAddress(SocketAddress address) { return new NettyServerBuilder(address); }
  public static NettyServerBuilder forAddress(SocketAddress address, Object credentials) { return forAddress(address); }
  public NettyServerBuilder addListenAddress(SocketAddress address) { return this; }
  public io.grpc.Server build() { return new io.grpc.Server(address); }
}
JAVA
cat > "$S/MaestroDriverCheck.java" <<'JAVA'
package dev.apksim;
import io.grpc.netty.shaded.io.grpc.netty.NettyServerBuilder;
import java.net.*;

public class MaestroDriverCheck {
  static final int PORT = 7001;
  public static SocketAddress any() { return new InetSocketAddress("0.0.0.0", PORT); }

  // Known: the two versions' calls, the second with an address the bridge must not take over.
  public static class ForPort { public void grpcServer() throws Exception { NettyServerBuilder.forPort(PORT).build().start(); } }
  public static class ForAddress { public void grpcServer() throws Exception { NettyServerBuilder.forAddress(any()).build().start(); } }
  // Unknown: each would listen where the bridge did not choose, or could not be forwarded to.
  public static class Credentials { public void grpcServer() throws Exception { NettyServerBuilder.forAddress(any(), null).build().start(); } }
  public static class SecondAddress { public void grpcServer() throws Exception { NettyServerBuilder.forPort(PORT).addListenAddress(any()).build().start(); } }
  public static class SecondServer { public void grpcServer() throws Exception { NettyServerBuilder.forPort(PORT).build().start(); NettyServerBuilder.forPort(PORT).build().start(); } }
  public static class NoBind { public void grpcServer() throws Exception { new io.grpc.Server(any()).start(); } }
  public static class NoStart { public void grpcServer() { NettyServerBuilder.forAddress(any()).build(); } }
  public static class Renamed { public void server() throws Exception { NettyServerBuilder.forPort(PORT).build().start(); } }

  static byte[] adapt(Class<?> driver) throws Exception {
    try (var in = driver.getResourceAsStream("/" + driver.getName().replace('.', '/') + ".class")) {
      return MaestroDriver.adapt(in.readAllBytes());
    }
  }

  public static void main(String[] args) throws Exception {
    boolean ok = true;
    for (Class<?> driver : new Class<?>[] {ForPort.class, ForAddress.class}) {
      String result;
      try {
        byte[] adapted = adapt(driver);
        Class<?> c = new ClassLoader(driver.getClassLoader()) {
          Class<?> define() { return defineClass(driver.getName(), adapted, 0, adapted.length); }
        }.define();
        MaestroDriver.prepare(PORT);
        c.getMethod("grpcServer").invoke(c.getConstructor().newInstance());
        int port = MaestroDriver.forward(PORT);
        new Socket(InetAddress.getLoopbackAddress(), port).close();
        result = port != PORT && MaestroDriver.stop(false) ? "ok" : "FAIL: not forwarded, or not stopped";
      } catch (Exception e) {
        result = "FAIL: " + (e instanceof java.lang.reflect.InvocationTargetException ? e.getCause() : e);
      }
      ok &= result.equals("ok");
      System.out.println(driver.getSimpleName() + " binds on the bridge's port: " + result);
    }
    for (Class<?> driver : new Class<?>[] {Credentials.class, SecondAddress.class, SecondServer.class, NoBind.class, NoStart.class, Renamed.class}) {
      String result = "FAIL: accepted";
      try {
        adapt(driver);
      } catch (IllegalStateException e) {
        result = e.getMessage().startsWith("Unsupported Maestro driver") ? "ok, " + e.getMessage() : "FAIL: " + e;
      }
      ok &= result.startsWith("ok");
      System.out.println(driver.getSimpleName() + " is refused: " + result);
    }
    if (!ok) System.exit(1);
  }
}
JAVA
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$S" "$S"/*.java
"$JDK/bin/java" -cp "$S:$CP" dev.apksim.MaestroDriverCheck
