package dev.apksim;

import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Executor;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

public final class Bridge {
  private static final String TARGET_PKG = "com.android.webview";
  private static final String TARGET_CLS =
      "org.chromium.content.app.SandboxedProcessService1";
  private static final String EXPECTED_DESCRIPTOR =
      "org.chromium.base.process_launcher.IChildProcessService";
  static final ComponentName TARGET = new ComponentName(TARGET_PKG, TARGET_CLS);
  private static final Map<String, IBinder> peers = new LinkedHashMap<>();

  private Bridge() {}

  private static Path dir() {
    String p = System.getProperty("apksim.experimental.androidWebView.dir");
    if (p == null || p.isEmpty()) {
      throw new IllegalStateException("missing apksim.experimental.androidWebView.dir");
    }
    return Path.of(p);
  }

  static String parseSlot(String raw) {
    if (raw == null || raw.isEmpty()) {
      throw new IllegalArgumentException("missing apksim.experimental.androidWebView.slot");
    }
    for (int idx = 0; idx < raw.length(); idx++) {
      char c = raw.charAt(idx);
      if (c < '0' || c > '9') {
        throw new IllegalArgumentException("invalid apksim.experimental.androidWebView.slot");
      }
    }
    int val;
    try {
      val = Integer.parseInt(raw);
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException("invalid apksim.experimental.androidWebView.slot");
    }
    if (!Integer.toString(val).equals(raw)) {
      throw new IllegalArgumentException("invalid apksim.experimental.androidWebView.slot");
    }
    return raw;
  }

  private static boolean isTarget(ComponentName cn) {
    return cn != null
        && TARGET_PKG.equals(cn.getPackageName())
        && TARGET_CLS.equals(cn.getClassName());
  }

  private static boolean isLowerHex(String s) {
    if (s.isEmpty() || s.length() > 16) {
      return false;
    }
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      boolean ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
      if (!ok) {
        return false;
      }
    }
    return true;
  }

  private static boolean isAsciiDecimal(String s) {
    if (s.isEmpty() || (s.length() > 1 && s.charAt(0) == '0')) {
      return false;
    }
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c < '0' || c > '9') {
        return false;
      }
    }
    return true;
  }

  static Endpoint parseEndpoint(String raw) {
    if (raw == null) {
      throw new IllegalArgumentException("null endpoint");
    }
    String trimmed = raw.strip();
    int space = trimmed.indexOf(' ');
    if (space <= 0 || space != trimmed.lastIndexOf(' ') || space == trimmed.length() - 1) {
      throw new IllegalArgumentException("malformed endpoint");
    }
    String address = trimmed.substring(0, space);
    String handleStr = trimmed.substring(space + 1);
    int colon = address.indexOf(':');
    if (colon <= 0 || colon != address.lastIndexOf(':') || colon == address.length() - 1) {
      throw new IllegalArgumentException("malformed endpoint");
    }
    String portStr = address.substring(0, colon);
    String tokenStr = address.substring(colon + 1);
    if (!isAsciiDecimal(portStr) || !isLowerHex(tokenStr) || !isAsciiDecimal(handleStr)) {
      throw new IllegalArgumentException("malformed endpoint");
    }
    int port;
    int handle;
    try {
      port = Integer.parseInt(portStr);
      handle = Integer.parseInt(handleStr);
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException("malformed endpoint");
    }
    if (port < 1 || port > 65535 || handle <= 0) {
      throw new IllegalArgumentException("endpoint out of range");
    }
    return new Endpoint(address, port, handle);
  }

  static final class Endpoint {
    final String address;
    final int port;
    final int handle;

    Endpoint(String address, int port, int handle) {
      this.address = address;
      this.port = port;
      this.handle = handle;
    }
  }

  public static void publish(Service svc) throws Exception {
    if (svc == null) {
      throw new IllegalArgumentException("null service");
    }
    Rights.register();
    String n = parseSlot(System.getProperty("apksim.experimental.androidWebView.slot"));
    Path d = dir();
    Path dst = d.resolve(n);
    if (Files.exists(dst)) {
      throw new IllegalStateException("endpoint slot already exists");
    }
    Handler main = new Handler(Looper.getMainLooper());
    IBinder gate =
        new Binder() {
          IBinder bound;

          @Override
          protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
              throws RemoteException {
            if (code != 1 || data == null || reply == null) {
              return false;
            }
            Intent intent = Intent.CREATOR.createFromParcel(data);
            if (intent == null || !isTarget(intent.getComponent())) {
              return false;
            }
            FutureTask<IBinder> task =
                new FutureTask<>(
                    () -> {
                      if (bound == null) {
                        bound = svc.onBind(intent);
                      }
                      return bound;
                    });
            if (Looper.myLooper() == main.getLooper()) {
              task.run();
            } else if (!main.post(task)) {
              throw new RemoteException("main handler rejected bind");
            }
            try {
              IBinder b = task.get(4, TimeUnit.SECONDS);
              if (b == null) {
                throw new RemoteException("null binder from onBind");
              }
              reply.writeStrongBinder(b);
              return true;
            } catch (InterruptedException e) {
              task.cancel(false);
              Thread.currentThread().interrupt();
              throw new RemoteException("bind interrupted");
            } catch (TimeoutException | ExecutionException e) {
              task.cancel(false);
              throw new RemoteException("bind failed");
            }
          }
        };
    Path tmp = d.resolve(n + ".tmp");
    Files.writeString(
        tmp,
        RemoteBinders.endpoint() + " " + RemoteBinders.export(gate),
        StandardOpenOption.CREATE_NEW,
        StandardOpenOption.WRITE);
    try {
      Files.createLink(dst, tmp);
    } finally {
      Files.deleteIfExists(tmp);
    }
    System.err.println("CHILD ready " + n);
  }

  @FunctionalInterface
  interface RemoteConnector {
    IBinder connect(Endpoint ep) throws Exception;
  }

  static IBinder resolvePeer(
      String instance,
      ConcurrentMap<Integer, Integer> channelMap,
      RemoteConnector connector) {
    synchronized (peers) {
      IBinder ref = peers.get(instance);
      if (ref != null) {
        return ref;
      }
      int slot = peers.size();
      Integer pipe = Integer.getInteger("apksim.experimental.androidWebView.pipe" + slot);
      if (pipe == null || pipe < 0) {
        return null;
      }
      ConcurrentMap<Integer, Integer> ch = channelMap;
      Integer portKey = null;
      boolean registered = false;
      boolean ok = false;
      try {
        String raw = Files.readString(dir().resolve(Integer.toString(slot)));
        Endpoint parsed = parseEndpoint(raw);
        portKey = parsed.port;
        if (ch == null) {
          Rights.register();
          ch = Rights.channels;
        }
        Integer existing = ch.putIfAbsent(portKey, pipe);
        if (existing != null) {
          if (!existing.equals(pipe)) {
            return null;
          }
        } else {
          registered = true;
        }
        IBinder b = connector.connect(parsed);
        if (b == null || !EXPECTED_DESCRIPTOR.equals(b.getInterfaceDescriptor())) {
          return null;
        }
        peers.put(instance, b);
        ok = true;
        System.err.println("PARENT remote endpoint " + slot);
        return b;
      } catch (Exception e) {
        return null;
      } finally {
        if (!ok && registered && ch != null && portKey != null) {
          ch.remove(portKey, pipe);
        }
      }
    }
  }

  public static boolean bindIsolatedService(
      Intent i, int flags, String instance, Executor executor, ServiceConnection conn) {
    if (i == null || executor == null || conn == null) {
      return false;
    }
    if (!isTarget(i.getComponent())
        || instance == null
        || (flags & Context.BIND_EXTERNAL_SERVICE) == 0) {
      return false;
    }
    IBinder ref =
        resolvePeer(
            instance,
            null,
            parsed -> {
              IBinder gate = RemoteBinders.get(parsed.address, parsed.handle);
              if (gate == null) {
                return null;
              }
              Parcel data = Parcel.obtain();
              Parcel reply = Parcel.obtain();
              try {
                i.writeToParcel(data, 0);
                if (!gate.transact(1, data, reply, 0)) {
                  return null;
                }
                return reply.readStrongBinder();
              } finally {
                data.recycle();
                reply.recycle();
              }
            });
    if (ref == null) {
      return false;
    }
    executor.execute(() -> conn.onServiceConnected(TARGET, ref));
    return true;
  }
}
