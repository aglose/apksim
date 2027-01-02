package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import java.io.*;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.*;

/**
 * RFC 6455 WebSocket bridge for ART WKWebView when HTTP/HTTPS are delegated to the JVM
 * (keeping WebKit's own direct network path closed). All connections flow through
 * {@link WebTransport}, honoring --no-network, --network-host, --network-trust, and INTERNET.
 */
final class WebSockets {
  static String script(String bridgePrefix, int gen) {
    return "(function(){if(window.__apksimWsGen===" + gen + ")return;window.__apksimWsGen=" + gen + ";"
        + "var send=window.prompt.bind(window),S=JSON.stringify,PRE=" + BrowserJson.quote(bridgePrefix) + ",GEN=" + gen + ",next=1,socks={},"
        + "post=function(m){m.g=GEN;try{send(PRE+S(m));}catch(e){}};"
        + "function Ev(t,o){this.type=t;if(o)for(var k in o)this[k]=o[k];}"
        + "window.__apksimWs=function(g,id,ev,a,b){"
        + "if(g!==GEN)return;var s=socks[id];if(!s)return;"
        + "if(ev==='open'){s.readyState=1;if(a)s.protocol=a;s._emit('open',new Ev('open'));}"
        + "else if(ev==='msg'){var d=a;if(b){var r=atob(a),u=new Uint8Array(r.length);for(var i=0;i<r.length;i++)u[i]=r.charCodeAt(i);d=s.binaryType==='arraybuffer'?u.buffer:new Blob([u]);}s._emit('message',new Ev('message',{data:d,origin:s._origin}));}"
        + "else if(ev==='err'){s._emit('error',new Ev('error'));}"
        + "else if(ev==='close'){delete socks[id];s.readyState=3;s._emit('close',new Ev('close',{code:a||1006,reason:b||'',wasClean:a===1000}));}"
        + "};"
        + "function WS(url,protocols){"
        + "var u=new URL(url,location.href);"
        + "if(u.protocol!=='ws:'&&u.protocol!=='wss:')throw new DOMException('Invalid WebSocket scheme','SyntaxError');"
        + "this.url=u.href;this._origin=u.origin;this.readyState=0;this.bufferedAmount=0;this.extensions='';this.protocol='';this.binaryType='blob';"
        + "this.onopen=this.onmessage=this.onerror=this.onclose=null;this._l={};"
        + "var id=next++;this._id=id;socks[id]=this;"
        + "var p=typeof protocols==='string'?[protocols]:Array.isArray(protocols)?protocols:[];"
        + "post({k:'ws',op:'open',id:id,url:this.url,origin:location.origin,protocols:p});"
        + "}"
        + "WS.CONNECTING=0;WS.OPEN=1;WS.CLOSING=2;WS.CLOSED=3;"
        + "WS.prototype.CONNECTING=0;WS.prototype.OPEN=1;WS.prototype.CLOSING=2;WS.prototype.CLOSED=3;"
        + "WS.prototype.addEventListener=function(t,f){(this._l[t]=this._l[t]||[]).push(f);};"
        + "WS.prototype.removeEventListener=function(t,f){var a=this._l[t];if(a)this._l[t]=a.filter(function(x){return x!==f;});};"
        + "WS.prototype._emit=function(t,e){var h=this['on'+t];if(h)try{h.call(this,e);}catch(_){}var a=this._l[t];if(a)a.slice().forEach(function(f){try{f.call(this,e);}catch(_){}},this);};"
        + "WS.prototype.send=function(d){"
        + "if(this.readyState===0)throw new DOMException('Still in CONNECTING state','InvalidStateError');"
        + "if(this.readyState!==1)return;"
        + "if(typeof d==='string'){post({k:'ws',op:'send',id:this._id,bin:false,data:d});return;}"
        + "var self=this,toB64=function(buf){var u=new Uint8Array(buf),s='';for(var i=0;i<u.length;i++)s+=String.fromCharCode(u[i]);post({k:'ws',op:'send',id:self._id,bin:true,data:btoa(s)});};"
        + "if(d instanceof ArrayBuffer)toB64(d);"
        + "else if(ArrayBuffer.isView(d))toB64(d.buffer.slice(d.byteOffset,d.byteOffset+d.byteLength));"
        + "else if(typeof Blob!=='undefined'&&d instanceof Blob)d.arrayBuffer().then(toB64);"
        + "else post({k:'ws',op:'send',id:this._id,bin:false,data:String(d)});"
        + "};"
        + "WS.prototype.close=function(code,reason){if(this.readyState>=2)return;this.readyState=2;post({k:'ws',op:'close',id:this._id,code:code||1000,reason:reason||''});};"
        + "window.WebSocket=WS;"
        + "})();";
  }

  private static final ExecutorService pool = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "apksim-art-ws");
    t.setDaemon(true);
    return t;
  });
  private static final SecureRandom rng = new SecureRandom();
  private static final String GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

  private final Web web;
  private final Map<Long, Conn> conns = new ConcurrentHashMap<>();
  private int nextGen;

  WebSockets(Web web) { this.web = web; }

  int nextGen() { return ++nextGen; }

  private static long key(int gen, int id) { return ((long) gen << 32) | (id & 0xffffffffL); }

  void handle(Map<String, Object> m) {
    int gen = Web.intVal(m, "g", 0);
    int id = Web.intVal(m, "id", 0);
    if (id <= 0 || gen <= 0) return;
    long k = key(gen, id);
    switch (String.valueOf(m.get("op"))) {
      case "open" -> open(gen, id, String.valueOf(m.get("url")), m.get("origin") instanceof String s ? s : null,
          m.get("protocols") instanceof List<?> l ? l : List.of());
      case "send" -> {
        Conn c = conns.get(k);
        if (c == null) return;
        boolean bin = Boolean.TRUE.equals(m.get("bin"));
        String data = m.get("data") instanceof String s ? s : "";
        byte[] payload = bin ? Base64.getDecoder().decode(data) : data.getBytes(StandardCharsets.UTF_8);
        c.send(bin ? 2 : 1, payload);
      }
      case "close" -> {
        Conn c = conns.get(k);
        if (c != null) c.closeClient(Web.intVal(m, "code", 1000), m.get("reason") instanceof String s ? s : "");
      }
      default -> {}
    }
  }

  void closeAll() {
    for (Conn c : conns.values()) c.teardown();
    conns.clear();
  }

  private void open(int gen, int id, String wsUrl, String origin, List<?> protocols) {
    Conn c = new Conn(gen, id);
    conns.put(key(gen, id), c);
    pool.execute(() -> c.run(wsUrl, origin, protocols));
  }

  private void fire(int gen, int id, String ev, String aJson, String bJson) {
    String js = "window.__apksimWs&&window.__apksimWs(" + gen + "," + id + "," + BrowserJson.quote(ev)
        + "," + aJson + (bJson == null ? "" : "," + bJson) + ");0";
    web.vm.framework.loopers.postMain(() -> web.evalInternal(js));
  }

  private final class Conn {
    final int gen, id;
    volatile Socket socket;
    volatile OutputStream out;
    volatile boolean closed, clientClosing, tornDown;
    volatile int clientCode = 1000;
    volatile String clientReason = "";

    Conn(int gen, int id) { this.gen = gen; this.id = id; }

    void run(String wsUrl, String origin, List<?> protocols) {
      int closeCode = 1006;
      String closeReason = "";
      try {
        boolean secure = wsUrl.regionMatches(true, 0, "wss://", 0, 6);
        if (!secure && !wsUrl.regionMatches(true, 0, "ws://", 0, 5)) throw new IOException("bad scheme");
        String httpUrl = (secure ? "https://" : "http://") + wsUrl.substring(secure ? 6 : 5);
        byte[] nonce = new byte[16];
        rng.nextBytes(nonce);
        String key = Base64.getEncoder().encodeToString(nonce);
        String cookie = web.cookieFor(httpUrl);
        List<String> protoNames = new ArrayList<>();
        for (Object p : protocols) if (p != null) protoNames.add(p.toString());
        WebTransport.Opened opened = web.vm.webTransport.openSocket(web.vm, web.profileId(), httpUrl, origin, cookie,
            web.userAgent(), key, protoNames, s -> this.socket = s);
        if (closed || clientClosing) {
          opened.socket().close();
          if (clientClosing) { closeCode = clientCode; closeReason = clientReason; }
          return;
        }
        this.socket = opened.socket();
        this.out = opened.out();
        String expected = Base64.getEncoder().encodeToString(
            MessageDigest.getInstance("SHA-1").digest((key + GUID).getBytes(StandardCharsets.US_ASCII)));
        if (!expected.equals(opened.accept())) throw new IOException("bad Sec-WebSocket-Accept");
        fire(gen, id, "open", opened.protocol() == null ? "null" : BrowserJson.quote(opened.protocol()), null);
        DataInputStream in = new DataInputStream(opened.in());
        ByteArrayOutputStream frag = new ByteArrayOutputStream();
        int fragOp = 0;
        while (!closed) {
          int b0 = in.read();
          if (b0 < 0) break;
          int b1 = in.read();
          if (b1 < 0) break;
          boolean fin = (b0 & 0x80) != 0;
          int op = b0 & 0x0f;
          boolean masked = (b1 & 0x80) != 0;
          long len = b1 & 0x7f;
          if (len == 126) len = in.readUnsignedShort();
          else if (len == 127) len = in.readLong();
          if (len < 0 || len > 16 * 1024 * 1024) throw new IOException("frame too large");
          byte[] mask = masked ? in.readNBytes(4) : null;
          byte[] payload = new byte[(int) len];
          in.readFully(payload);
          if (mask != null) for (int i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
          if (op == 8) { // close
            if (payload.length >= 2) {
              closeCode = ((payload[0] & 0xff) << 8) | (payload[1] & 0xff);
              closeReason = new String(payload, 2, payload.length - 2, StandardCharsets.UTF_8);
            } else {
              closeCode = 1005;
            }
            if (!clientClosing) send(8, payload.length >= 2 ? Arrays.copyOf(payload, 2) : new byte[0]);
            break;
          } else if (op == 9) { // ping -> pong
            send(10, payload);
          } else if (op == 10) { // pong
          } else if (!clientClosing) {
            if (op != 0) { frag.reset(); fragOp = op; }
            frag.write(payload);
            if (fin) {
              byte[] whole = frag.toByteArray();
              frag.reset();
              if (fragOp == 2) {
                fire(gen, id, "msg", BrowserJson.quote(Base64.getEncoder().encodeToString(whole)), "true");
              } else {
                fire(gen, id, "msg", BrowserJson.quote(new String(whole, StandardCharsets.UTF_8)), "false");
              }
            }
          }
        }
      } catch (Throwable e) {
        if (!closed && !clientClosing && !tornDown) fire(gen, id, "err", "null", null);
      } finally {
        if (clientClosing && closeCode == 1006) { closeCode = clientCode; closeReason = clientReason; }
        conns.remove(key(gen, id), this);
        closeQuietly();
        if (!tornDown) fire(gen, id, "close", Integer.toString(closeCode), BrowserJson.quote(closeReason));
      }
    }

    synchronized void send(int op, byte[] payload) {
      if (closed || out == null) return;
      try {
        ByteArrayOutputStream frame = new ByteArrayOutputStream(payload.length + 14);
        frame.write(0x80 | (op & 0x0f));
        int len = payload.length;
        if (len < 126) {
          frame.write(0x80 | len);
        } else if (len < 65536) {
          frame.write(0x80 | 126);
          frame.write((len >> 8) & 0xff);
          frame.write(len & 0xff);
        } else {
          frame.write(0x80 | 127);
          for (int i = 7; i >= 0; i--) frame.write((int) (((long) len >> (i * 8)) & 0xff));
        }
        byte[] mask = new byte[4];
        rng.nextBytes(mask);
        frame.write(mask);
        for (int i = 0; i < len; i++) frame.write(payload[i] ^ mask[i & 3]);
        out.write(frame.toByteArray());
        out.flush();
      } catch (IOException e) {
        closeQuietly();
      }
    }

    void closeClient(int code, String reason) {
      if (clientClosing || closed) return;
      clientClosing = true;
      clientCode = code;
      clientReason = reason;
      if (out != null) {
        byte[] r = reason.getBytes(StandardCharsets.UTF_8);
        byte[] p = new byte[2 + r.length];
        p[0] = (byte) ((code >> 8) & 0xff);
        p[1] = (byte) (code & 0xff);
        System.arraycopy(r, 0, p, 2, r.length);
        send(8, p);
        Socket s = socket;
        if (s != null) {
          try { s.setSoTimeout(500); } catch (IOException ignored) {}
        }
      } else {
        closeQuietly();
      }
    }

    void teardown() {
      tornDown = true;
      closeQuietly();
    }

    void closeQuietly() {
      closed = true;
      Socket s = socket;
      if (s != null) try { s.close(); } catch (IOException ignored) {}
    }
  }
}
