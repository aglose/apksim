package dev.apksim.vpnfixture;

import android.content.Intent;
import android.net.VpnService;
import android.os.ParcelFileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;

/**
 * Pure-Java ToyVpn-style {@link VpnService} fixture. Reads IPv4/UDP packets addressed to port 5353 from the TUN
 * descriptor, optionally forwards the payload over a {@link #protect(DatagramSocket) protected} UDP socket to an
 * upstream echo server, and writes the IPv4/UDP reply back into the TUN.
 */
public class FixtureVpnService extends VpnService {
  static final String ACTION_START = "dev.apksim.vpnfixture.START";
  static final String ACTION_STOP = "dev.apksim.vpnfixture.STOP";
  static final String EXTRA_UPSTREAM = "upstream";
  static final String EXTRA_EXCLUDE_SELF = "excludeSelf";
  static final String EXTRA_BLOCKING = "blocking";

  private static final int RELAY_PORT = 5353;

  private volatile boolean running;
  private ParcelFileDescriptor tun;
  private Thread loopThread;

  @Override
  public int onStartCommand(Intent intent, int flags, int startId) {
    String action = intent == null ? ACTION_START : intent.getAction();
    if (ACTION_STOP.equals(action)) {
      stopTunnel();
      stopSelf();
      return START_NOT_STICKY;
    }
    String upstream = intent == null ? null : intent.getStringExtra(EXTRA_UPSTREAM);
    boolean excludeSelf = intent != null && intent.getBooleanExtra(EXTRA_EXCLUDE_SELF, false);
    boolean blocking = intent == null || intent.getBooleanExtra(EXTRA_BLOCKING, true);
    startTunnel(upstream, excludeSelf, blocking);
    return START_NOT_STICKY;
  }

  private void startTunnel(String upstream, boolean excludeSelf, boolean blocking) {
    stopTunnel();
    Intent consent = VpnService.prepare(this);
    if (consent != null) {
      System.err.println("[vpn-fixture] prepare returned consent intent");
      return;
    }

    // Verify the real framework Builder still enforces host-bit rejection on addRoute.
    boolean hostBitsRejected = false;
    try {
      new Builder().addRoute("192.168.1.5", 24);
    } catch (IllegalArgumentException expected) {
      hostBitsRejected = true;
    }
    System.err.println("[vpn-fixture] hostbits-rejected=" + hostBitsRejected);

    Builder builder = new Builder()
        .setSession("vpn-fixture")
        .setMtu(1400)
        .setBlocking(blocking)
        .addAddress("10.200.0.1", 30)
        .addRoute("0.0.0.0", 0)
        .addDnsServer("10.200.0.2");

    if (excludeSelf) {
      try {
        builder.addDisallowedApplication(getPackageName());
      } catch (Exception e) {
        System.err.println("[vpn-fixture] addDisallowedApplication failed: " + e);
        return;
      }
    }

    ParcelFileDescriptor pfd = builder.establish();
    if (pfd == null) {
      System.err.println("[vpn-fixture] establish returned null");
      return;
    }
    tun = pfd;
    running = true;
    System.err.println("[vpn-fixture] established fd=" + pfd.getFd()
        + " blocking=" + blocking + " excludeSelf=" + excludeSelf);

    String upstreamHost = null;
    int upstreamPort = 0;
    if (upstream != null && upstream.contains(":")) {
      int idx = upstream.lastIndexOf(':');
      upstreamHost = upstream.substring(0, idx);
      upstreamPort = Integer.parseInt(upstream.substring(idx + 1));
    }
    final String targetHost = upstreamHost;
    final int targetPort = upstreamPort;

    loopThread = new Thread(() -> runPacketLoop(pfd, targetHost, targetPort, excludeSelf), "vpn-fixture-loop");
    loopThread.setDaemon(true);
    loopThread.start();
  }

  private void runPacketLoop(ParcelFileDescriptor pfd, String upstreamHost, int upstreamPort, boolean excludeSelf) {
    byte[] buf = new byte[4096];
    try {
      FileInputStream in = new FileInputStream(pfd.getFileDescriptor());
      FileOutputStream out = new FileOutputStream(pfd.getFileDescriptor());
      while (running) {
        int len = in.read(buf);
        if (len <= 0) continue;
        byte[] reply = handlePacket(buf, len, upstreamHost, upstreamPort, excludeSelf);
        if (reply != null) {
          out.write(reply);
          System.err.println("[vpn-fixture] relayed " + reply.length + " bytes");
        }
      }
    } catch (IOException e) {
      if (running) {
        System.err.println("[vpn-fixture] loop-io-error=" + e.getMessage());
      }
    }
  }

  private byte[] handlePacket(byte[] pkt, int len, String upstreamHost, int upstreamPort, boolean excludeSelf) {
    if (len < 28) return null;
    int version = (pkt[0] >>> 4) & 0x0f;
    int ihl = (pkt[0] & 0x0f) * 4;
    if (version != 4 || ihl < 20 || len < ihl + 8) return null;
    int proto = pkt[9] & 0xff;
    if (proto != 17) return null; // UDP only

    int srcPort = ((pkt[ihl] & 0xff) << 8) | (pkt[ihl + 1] & 0xff);
    int dstPort = ((pkt[ihl + 2] & 0xff) << 8) | (pkt[ihl + 3] & 0xff);
    int udpLen = ((pkt[ihl + 4] & 0xff) << 8) | (pkt[ihl + 5] & 0xff);
    if (dstPort != RELAY_PORT || udpLen < 8 || ihl + udpLen > len) return null;

    int payloadLen = udpLen - 8;
    byte[] payload = new byte[payloadLen];
    System.arraycopy(pkt, ihl + 8, payload, 0, payloadLen);

    byte[] responsePayload;
    if (upstreamHost != null && upstreamPort > 0) {
      responsePayload = forwardUdp(upstreamHost, upstreamPort, payload, !excludeSelf);
      if (responsePayload == null) return null;
    } else {
      String text = new String(payload, StandardCharsets.UTF_8);
      responsePayload = ("VPN-OK:" + text).getBytes(StandardCharsets.UTF_8);
    }

    int outUdpLen = 8 + responsePayload.length;
    int outTotalLen = 20 + outUdpLen;
    byte[] out = new byte[outTotalLen];
    // IPv4 header
    out[0] = 0x45;
    out[1] = 0x00;
    out[2] = (byte) ((outTotalLen >>> 8) & 0xff);
    out[3] = (byte) (outTotalLen & 0xff);
    out[4] = 0x00;
    out[5] = 0x01;
    out[6] = 0x40; // DF
    out[7] = 0x00;
    out[8] = 64;   // TTL
    out[9] = 17;   // UDP
    // Swap src (12..15) and dst (16..19) IPv4 addresses
    System.arraycopy(pkt, 16, out, 12, 4);
    System.arraycopy(pkt, 12, out, 16, 4);
    int csum = ipv4Checksum(out, 20);
    out[10] = (byte) ((csum >>> 8) & 0xff);
    out[11] = (byte) (csum & 0xff);
    // UDP header (swap ports; checksum 0 is valid for IPv4 UDP)
    out[20] = (byte) ((dstPort >>> 8) & 0xff);
    out[21] = (byte) (dstPort & 0xff);
    out[22] = (byte) ((srcPort >>> 8) & 0xff);
    out[23] = (byte) (srcPort & 0xff);
    out[24] = (byte) ((outUdpLen >>> 8) & 0xff);
    out[25] = (byte) (outUdpLen & 0xff);
    out[26] = 0;
    out[27] = 0;
    System.arraycopy(responsePayload, 0, out, 28, responsePayload.length);
    return out;
  }

  private byte[] forwardUdp(String host, int port, byte[] payload, boolean useProtect) {
    try (DatagramSocket sock = new DatagramSocket()) {
      sock.setSoTimeout(3000);
      if (useProtect && !protect(sock)) {
        System.err.println("[vpn-fixture] protect(DatagramSocket) returned false");
        return null;
      }
      InetAddress addr = InetAddress.getByName(host);
      sock.send(new DatagramPacket(payload, payload.length, addr, port));
      byte[] rx = new byte[2048];
      DatagramPacket resp = new DatagramPacket(rx, rx.length);
      sock.receive(resp);
      byte[] out = new byte[resp.getLength()];
      System.arraycopy(rx, 0, out, 0, resp.getLength());
      return out;
    } catch (IOException e) {
      System.err.println("[vpn-fixture] upstream forward error: " + e);
      return null;
    }
  }

  private static int ipv4Checksum(byte[] data, int headerLen) {
    int sum = 0;
    for (int i = 0; i < headerLen; i += 2) {
      sum += ((data[i] & 0xff) << 8) | (data[i + 1] & 0xff);
    }
    while ((sum >>> 16) != 0) {
      sum = (sum & 0xffff) + (sum >>> 16);
    }
    return (~sum) & 0xffff;
  }

  private void stopTunnel() {
    running = false;
    ParcelFileDescriptor pfd = tun;
    tun = null;
    if (pfd != null) {
      try {
        pfd.close();
      } catch (IOException ignored) {
      }
    }
    Thread t = loopThread;
    loopThread = null;
    if (t != null) {
      t.interrupt();
    }
  }

  @Override
  public void onDestroy() {
    stopTunnel();
    System.err.println("[vpn-fixture] destroyed");
    super.onDestroy();
  }
}
