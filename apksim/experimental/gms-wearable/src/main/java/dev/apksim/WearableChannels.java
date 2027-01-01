package dev.apksim;

import static dev.apksim.SafeParcels.beginSafeParcel;
import static dev.apksim.SafeParcels.finishSafeParcel;
import static dev.apksim.SafeParcels.writeIntField;
import static dev.apksim.SafeParcels.writeParcelableField;
import static dev.apksim.SafeParcels.writeStringField;

import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import java.io.Closeable;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.util.Arrays;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/**
 * {@code ChannelClient} for {@link WearablePilot}: a stream each way between two nodes, or a file sent or received
 * over it. The app's end of a stream is a pipe's, and a thread for each carries the bytes between it and the socket.
 * What the other node sends is kept until the app takes it: there is no flow control.
 */
final class WearableChannels {
  private static final String ACTION_CHANNEL_EVENT = "com.google.android.gms.wearable.CHANNEL_EVENT";
  private static final int LISTENER_ON_CHANNEL_EVENT = 7;

  private static final int CB_ON_OPEN_CHANNEL = 14;
  private static final int CB_ON_CLOSE_CHANNEL = 15;
  private static final int CB_ON_CLOSE_CHANNEL_WITH_ERROR = 16;
  private static final int CB_ON_GET_INPUT_STREAM = 17;
  private static final int CB_ON_GET_OUTPUT_STREAM = 18;
  private static final int CB_ON_RECEIVE_FILE = 19;
  private static final int CB_ON_SEND_FILE = 20;

  private static final String STREAM_CALLBACKS_DESCRIPTOR =
      "com.google.android.gms.wearable.internal.IChannelStreamCallbacks";
  private static final int STREAM_ON_CHANNEL_CLOSED = 2;

  private static final int EVENT_CHANNEL_OPENED = 1;
  private static final int EVENT_CHANNEL_CLOSED = 2;
  private static final int EVENT_INPUT_CLOSED = 3;
  private static final int EVENT_OUTPUT_CLOSED = 4;

  // ChannelClient.ChannelCallback's close reasons
  private static final int CLOSE_NORMAL = 0;
  private static final int CLOSE_DISCONNECTED = 1;
  private static final int CLOSE_REMOTE = 2;
  private static final int CLOSE_LOCAL = 3;

  private static final int STATUS_INTERNAL_ERROR = 8;
  private static final int STATUS_ERROR = 13;

  private static final int CHUNK_BYTES = 64 * 1024;
  /** How long an app that has not read a finished input is given before it is told that the channel closed (a guess). */
  private static final long UNREAD_MS = 1000;

  /** Why a stream or a channel ended. */
  private record End(int reason, int errorCode) {
    static final End NORMAL = new End(CLOSE_NORMAL, 0);
  }

  /** Marks the end of what the other node sends. */
  private static final byte[] LAST = new byte[0];

  private final class Channel {
    final String token;
    final String peer;
    final String path;
    final LinkedBlockingQueue<byte[]> received = new LinkedBlockingQueue<>();
    /** Set before {@link #LAST} is queued. */
    volatile End inputEnd;
    boolean inputTaken;
    /** The app has all of it, or has failed to write it. */
    boolean inputHad;
    boolean outputTaken;
    boolean inputEndTold;
    boolean outputEndTold;
    volatile End closed;
    /** Tells the app's output stream why it ends, and closes the pipe it writes to. */
    Consumer<End> stopOutput = end -> {};
    boolean receivingFile;
    /** What is left to tell of the close. */
    Runnable afterInput = () -> {};

    Channel(String token, String peer, String path) {
      this.token = token;
      this.peer = peer;
      this.path = path;
    }

    void event(int type, End end) {
      pilot.deliver(ACTION_CHANNEL_EVENT, WearablePilot.uri(peer, path), token, LISTENER_ON_CHANNEL_EVENT, p -> {
        p.writeInt(1);
        int hdr = beginSafeParcel(p);
        writeParcelableField(p, 2, this::write);
        writeIntField(p, 3, type);
        writeIntField(p, 4, end.reason);
        writeIntField(p, 5, end.errorCode);
        finishSafeParcel(p, hdr);
      });
    }

    /** ChannelImpl */
    void write(Parcel p) {
      int hdr = beginSafeParcel(p);
      writeStringField(p, 2, token);
      writeStringField(p, 3, peer);
      writeStringField(p, 4, path);
      finishSafeParcel(p, hdr);
    }

    synchronized void tellInputEnd(End end) {
      if (inputEndTold) return;
      inputEndTold = true;
      event(EVENT_INPUT_CLOSED, end);
    }

    synchronized void tellOutputEnd(End end) {
      if (outputEndTold) return;
      outputEndTold = true;
      event(EVENT_OUTPUT_CLOSED, end);
    }

    synchronized void endInput(End end) {
      if (inputEnd != null) return;
      inputEnd = end;
      received.add(LAST);
    }

    synchronized boolean takeInput(boolean forFile) {
      if (inputTaken) return false;
      receivingFile = forFile;
      return inputTaken = true;
    }

    synchronized boolean takeOutput() {
      if (outputTaken) return false;
      return outputTaken = true;
    }

    /** {@code stop} is called at the close: now, if that has been. */
    void onClose(Consumer<End> stop) {
      synchronized (this) {
        if (closed == null) {
          stopOutput = stop;
          return;
        }
      }
      stop.accept(closed);
    }

    /** The app's input has all it will get. An app takes the normal end of a file's to mean that the file is there. */
    synchronized void inputDone() {
      endedWith(inputEnd);
      tellRest();
    }

    /** The app's file could not be written, whatever the other node has sent. */
    synchronized void inputFailed() {
      endedWith(new End(CLOSE_LOCAL, STATUS_INTERNAL_ERROR));
      closeHere(this, STATUS_INTERNAL_ERROR);
      tellRest();
    }

    private void endedWith(End end) {
      inputHad = true;
      receivingFile = false;
      if (closed != null) channels.remove(token, this);  // was kept until now
      tellInputEnd(end);
    }

    /** What the close left to tell, once. */
    synchronized void tellRest() {
      Runnable rest = afterInput;
      afterInput = () -> {};
      rest.run();
    }

    boolean toItself() {
      return peer.equals(pilot.nodeId());
    }

    /** The other node has sent all it will. The app is told once it has taken it all, however late. */
    void receivedAll() {
      endInput(End.NORMAL);
    }

    void send(byte[] bytes) throws IOException {
      if (closed != null) throw new IOException("the channel is closed");
      if (toItself()) received.add(bytes);
      else {
        line("DATA", Base64.getEncoder().encodeToString(bytes));
        pilot.awaitSent(peer, 8);  // so that a large file is not all in memory
      }
    }

    void sentAll() {
      if (closed != null) return;
      if (toItself()) receivedAll();
      else line("EOF", "-");
      tellOutputEnd(End.NORMAL);
    }

    void line(String kind, String argument) {
      pilot.sendToNode(peer, "CHAN " + peer + " " + pilot.nodeId() + " " + kind + " " + token + " " + argument);
    }

    /**
     * Ends both streams, once: false if the channel was closed already. What was received stays there to read. A sender
     * may close as soon as it has sent a file: a channel the other node ended with its input complete can still give it,
     * and the app is told of the input's normal end only when it has it all.
     */
    boolean close(End end) {
      Consumer<End> stop;
      boolean waits;
      synchronized (this) {
        if (closed != null) return false;
        closed = end;
        stop = stopOutput;
        waits = inputEnd == End.NORMAL && !inputHad && (receivingFile || end.reason != CLOSE_LOCAL);
        if (!waits) channels.remove(token, this);
        endInput(end);
        afterInput = () -> {
          tellOutputEnd(end);
          event(EVENT_CHANNEL_CLOSED, end);
        };
      }
      stop.accept(end);
      if (waits) {
        pilot.later(UNREAD_MS, () -> {
          synchronized (this) {
            if (!receivingFile) tellRest();
          }
        });
      } else {
        synchronized (this) {
          tellInputEnd(end);
          tellRest();
        }
      }
      return true;
    }

    /** The app closes a channel the other node has closed, and so does not want the rest of its input. */
    synchronized void discard(End end) {
      if (inputHad || receivingFile) return;
      inputTaken = true;
      channels.remove(token, this);
      tellInputEnd(end);
      tellRest();
    }
  }

  private final WearablePilot pilot;
  private final AtomicInteger opened = new AtomicInteger();
  /** The open channels, and those kept for their input, by token, which is the same on both nodes. */
  private final Map<String, Channel> channels = new ConcurrentHashMap<>();

  WearableChannels(WearablePilot pilot) {
    this.pilot = pilot;
  }

  // The app's calls

  void open(IBinder cb, String node, String path) {
    boolean here = pilot.nodeId().equals(node);
    if (path == null || !here && !pilot.peerIds().contains(node)) {
      pilot.callback(cb, CB_ON_OPEN_CHANNEL, p -> writeIntField(p, 2, STATUS_ERROR));
      return;
    }
    String token = pilot.nodeId() + "/" + opened.incrementAndGet();
    Channel channel = new Channel(token, node, path);
    channels.put(token, channel);
    pilot.callback(cb, CB_ON_OPEN_CHANNEL, p -> {
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, channel::write);
    });
    if (here) channel.event(EVENT_CHANNEL_OPENED, End.NORMAL);
    else channel.line("OPEN", WearablePilot.text(path));
  }

  void inputStream(IBinder cb, IBinder callbacks, String token) throws IOException {
    Channel channel = channels.get(token);
    if (channel == null || !channel.takeInput(false)) {
      pilot.callback(cb, CB_ON_GET_INPUT_STREAM, p -> writeIntField(p, 2, refusal(channel)));
      return;
    }
    ParcelFileDescriptor[] pipe = RemoteFds.pipe();
    start("input", () -> {
      OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]);
      try {
        copyReceived(channel, out);
      } catch (IOException e) {
        // The app closed its stream: the rest is not wanted.
        while (channel.received.take() != LAST) {}
      }
      if (channel.inputEnd != End.NORMAL) tellStream(callbacks, channel.inputEnd);
      out.close();
      channel.inputDone();
    });
    giveStream(cb, CB_ON_GET_INPUT_STREAM, pipe[0]);
  }

  void outputStream(IBinder cb, IBinder callbacks, String token) throws IOException {
    Channel channel = open(token);
    if (channel == null || !channel.takeOutput()) {
      pilot.callback(cb, CB_ON_GET_OUTPUT_STREAM, p -> writeIntField(p, 2, refusal(channel)));
      return;
    }
    ParcelFileDescriptor[] pipe = RemoteFds.pipe();
    FileChannel written = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0]).getChannel();
    giveStream(cb, CB_ON_GET_OUTPUT_STREAM, pipe[1]);
    channel.onClose(end -> {
      tellStream(callbacks, end);
      closeQuietly(written);  // ends a read of it, and fails the app's next write
    });
    start("output", () -> {
      try (written) {
        sendAll(channel, written, Long.MAX_VALUE);
      } catch (IOException e) {
        return;  // the channel was closed
      }
      channel.sentAll();
    });
  }

  /** The task ends when the last byte is sent, as android-simulator's does. */
  void sendFile(IBinder cb, String token, ParcelFileDescriptor file, long offset, long length) {
    Channel channel = open(token);
    if (file == null || channel == null || !channel.takeOutput()) {
      closeQuietly(file);
      pilot.callback(cb, CB_ON_SEND_FILE, p -> writeIntField(p, 2, refusal(channel)));
      return;
    }
    start("send-file", () -> {
      int status = 0;
      try (FileChannel in = new ParcelFileDescriptor.AutoCloseInputStream(file).getChannel()) {
        in.position(offset);
        sendAll(channel, in, length < 0 ? Long.MAX_VALUE : length);
        channel.sentAll();
        pilot.awaitSent(channel.peer, 0);
      } catch (IOException | IllegalArgumentException e) {
        System.err.println("[wearable-pilot] sendFile on " + channel.path + " failed: " + e);
        status = STATUS_INTERNAL_ERROR;
      }
      int result = status;
      pilot.callback(cb, CB_ON_SEND_FILE, p -> writeIntField(p, 2, result));
    });
  }

  /** The task ends at once; onInputClosed says when the file is written. */
  void receiveFile(IBinder cb, String token, ParcelFileDescriptor file) {
    Channel channel = channels.get(token);
    if (file == null || channel == null || !channel.takeInput(true)) {
      closeQuietly(file);
      pilot.callback(cb, CB_ON_RECEIVE_FILE, p -> writeIntField(p, 2, refusal(channel)));
      return;
    }
    pilot.callback(cb, CB_ON_RECEIVE_FILE, p -> writeIntField(p, 2, 0));
    start("receive-file", () -> {
      try (OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(file)) {
        copyReceived(channel, out);
      } catch (IOException e) {
        System.err.println("[wearable-pilot] receiveFile on " + channel.path + " failed: " + e);
        channel.inputFailed();
        return;
      }
      channel.inputDone();
    });
  }

  /** Closing a channel that is not open succeeds. */
  void close(IBinder cb, String token, Integer errorCode) {
    Channel channel = channels.get(token);
    if (channel != null) closeHere(channel, errorCode == null ? 0 : errorCode);
    pilot.callback(cb, errorCode == null ? CB_ON_CLOSE_CHANNEL : CB_ON_CLOSE_CHANNEL_WITH_ERROR,
        p -> writeIntField(p, 2, 0));
  }

  private void closeHere(Channel channel, int errorCode) {
    if (channel.closed == null && !channel.toItself()) channel.line("CLOSE", String.valueOf(errorCode));
    End end = new End(CLOSE_LOCAL, errorCode);
    if (!channel.close(end)) channel.discard(end);
  }

  /** Null for one kept only for its input. */
  private Channel open(String token) {
    Channel channel = channels.get(token);
    return channel == null || channel.closed != null ? null : channel;
  }

  private static int refusal(Channel channel) {
    return channel == null ? STATUS_INTERNAL_ERROR : STATUS_ERROR;
  }

  private void giveStream(IBinder cb, int code, ParcelFileDescriptor end) {
    pilot.callback(cb, code, p -> {
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, out -> end.writeToParcel(out, ParcelFileDescriptor.PARCELABLE_WRITE_RETURN_VALUE));
    });
  }

  /** The client's stream then throws a ChannelIOException with the reason where it would end or fail. */
  private static void tellStream(IBinder callbacks, End end) {
    if (callbacks == null) return;
    Parcel p = Parcel.obtain();
    try {
      p.writeInterfaceToken(STREAM_CALLBACKS_DESCRIPTOR);
      p.writeInt(end.reason);
      p.writeInt(end.errorCode);
      callbacks.transact(STREAM_ON_CHANNEL_CLOSED, p, null, IBinder.FLAG_ONEWAY);
    } catch (RemoteException e) {
      System.err.println("[wearable-pilot] a stream was not told that its channel closed: " + e);
    } finally {
      p.recycle();
    }
  }

  // Carrying the bytes

  private static void copyReceived(Channel channel, OutputStream out) throws IOException, InterruptedException {
    for (byte[] bytes; (bytes = channel.received.take()) != LAST; ) out.write(bytes);
  }

  private static void sendAll(Channel channel, FileChannel in, long length) throws IOException {
    ByteBuffer chunk = ByteBuffer.allocate(CHUNK_BYTES);
    for (long left = length; left > 0; ) {
      chunk.clear().limit((int) Math.min(left, CHUNK_BYTES));
      int n = in.read(chunk);
      if (n < 0) return;
      channel.send(Arrays.copyOf(chunk.array(), n));
      left -= n;
    }
  }

  private interface Work {
    void run() throws IOException, InterruptedException;
  }

  private static void start(String name, Work work) {
    Thread t = new Thread(() -> {
      try {
        work.run();
      } catch (Exception e) {
        System.err.println("[wearable-pilot] channel " + name + " failed: " + e);
      }
    }, "apksim-wearable-pilot-" + name);
    t.setDaemon(true);
    t.start();
  }

  private static void closeQuietly(Closeable c) {
    if (c == null) return;
    try {
      c.close();
    } catch (IOException ignored) {
      // nothing more to do with it
    }
  }

  // The other nodes

  /** A peer's line for this node, split at its spaces: CHAN target source KIND token argument. */
  void received(String[] words) {
    String source = words[2];
    String token = words[4];
    if (words[3].equals("OPEN")) {
      Channel channel = new Channel(token, source, WearablePilot.untext(words[5]));
      Channel before = channels.get(token);
      if (before != null && before.closed == null) return;
      channels.put(token, channel);  // perhaps for one kept for its input, of a run of that node's app before this one
      channel.event(EVENT_CHANNEL_OPENED, End.NORMAL);
      return;
    }
    Channel channel = channels.get(token);
    if (channel == null || !channel.peer.equals(source)) return;  // closed here meanwhile
    switch (words[3]) {
      case "DATA" -> {
        if (channel.inputEnd == null) channel.received.add(Base64.getDecoder().decode(words[5]));
      }
      case "EOF" -> channel.receivedAll();
      case "CLOSE" -> channel.close(new End(CLOSE_REMOTE, Integer.parseInt(words[5])));
      default -> throw new IllegalArgumentException(words[3]);
    }
  }

  void peerDisconnected(String node) {
    for (Channel channel : channels.values()) {
      if (channel.peer.equals(node)) channel.close(new End(CLOSE_DISCONNECTED, 0));
    }
  }
}
