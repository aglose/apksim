package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.ClosedChannelException;
import java.nio.channels.FileChannel;
import java.nio.channels.NonReadableChannelException;
import java.nio.channels.NonWritableChannelException;
import java.util.List;
import java.util.Objects;

/** A channel belongs to its stream's descriptor, even when another number shares the open file. */
public final class DescriptorChannelTest {
  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj stream(Vm vm, Obj parcel, boolean write) {
    Obj stream = vm.allocate(write ? "Ljava/io/FileOutputStream;" : "Ljava/io/FileInputStream;");
    Object fd = vm.call(parcel, "getFileDescriptor", "()" + Descriptors.JAVA);
    vm.call(stream, "<init>", "(" + Descriptors.JAVA + ")V", fd);
    expect(fd, vm.call(stream, "getFD", "()" + Descriptors.JAVA));
    return stream;
  }

  private static FileChannel channel(Vm vm, Obj stream) {
    return (FileChannel) vm.call(stream, "getChannel", "()Ljava/nio/channels/FileChannel;");
  }

  private static void closed(Vm vm, Obj stream, FileChannel channel) throws IOException {
    expect(channel, channel(vm, stream));
    expect(false, channel.isOpen());
    expect(0, vm.call(vm.call(stream, "getFD", "()" + Descriptors.JAVA), "valid", "()Z"));
    try {
      channel.position();
      throw new AssertionError("closed channel still usable");
    } catch (ClosedChannelException expected) {}
  }

  private static void duplicates(Vm vm) throws IOException {
    Obj first = Descriptors.open(vm, vm.storage.file("/sdcard/channel"), Descriptors.parse("rw"));
    Obj second = Descriptors.duplicate(vm, first);
    Obj in = stream(vm, first, false), out = stream(vm, second, true);
    FileChannel reader = channel(vm, in), writer = channel(vm, out);
    expect(reader, channel(vm, in));
    expect(writer, channel(vm, out));
    try {
      reader.write(ByteBuffer.wrap(new byte[]{42}));
      throw new AssertionError("input channel wrote to read-write descriptor");
    } catch (NonWritableChannelException expected) {}
    try {
      writer.read(ByteBuffer.allocate(1));
      throw new AssertionError("output channel read from read-write descriptor");
    } catch (NonReadableChannelException expected) {}

    vm.call(out, "write", "(I)V", 11);
    expect(1L, writer.position());
    expect(2, writer.write(ByteBuffer.wrap(new byte[]{12, 13})));
    expect(3L, reader.position());
    vm.call(reader, "position", "(J)Ljava/nio/channels/FileChannel;", 0L);
    expect(11, vm.call(in, "read", "()I"));
    expect(1L, writer.position());
    ByteBuffer byteRead = ByteBuffer.allocate(1);
    expect(1, reader.read(byteRead));
    expect((byte) 12, byteRead.get(0));
    expect(1, writer.write(ByteBuffer.wrap(new byte[]{14}), 0));
    expect(2L, reader.position());

    var lock = writer.lock();
    vm.call(writer, "close", "()V");
    closed(vm, out, writer);
    expect(false, lock.isValid());
    vm.call(out, "close", "()V");
    expect(13, vm.call(in, "read", "()I"));
    reader.position(0);
    expect(14, vm.call(in, "read", "()I"));
    vm.call(in, "close", "()V");
    closed(vm, in, reader);
  }

  private static void parcelClose(Vm vm) throws IOException {
    Obj first = Descriptors.open(vm, vm.storage.file("/sdcard/channel"), Descriptors.parse("rw"));
    Obj second = Descriptors.duplicate(vm, first);
    Obj in = stream(vm, first, false), out = stream(vm, first, true);
    FileChannel reader = channel(vm, in), writer = channel(vm, out);
    vm.call(first, "close", "()V");
    closed(vm, in, reader);
    closed(vm, out, writer);
    Obj survivor = stream(vm, second, false);
    expect(14, vm.call(survivor, "read", "()I"));
    vm.call(survivor, "close", "()V");
    expect(false, channel(vm, survivor).isOpen());
  }

  private static void detach(Vm vm) throws IOException {
    Obj parcel = Descriptors.open(vm, vm.storage.file("/sdcard/channel"), Descriptors.parse("wa"));
    Obj out = stream(vm, parcel, true);
    FileChannel writer = channel(vm, out);
    writer.position(0);
    expect(1, writer.write(ByteBuffer.wrap(new byte[]{15})));
    expect(4L, writer.position());
    Object number = vm.call(parcel, "detachFd", "()I");
    closed(vm, out, writer);
    Obj adopted = (Obj) vm.callStatic(Descriptors.PFD, "adoptFd", "(I)" + Descriptors.PFD, number);
    writer.close();
    vm.call(out, "close", "()V");
    Obj next = stream(vm, adopted, true);
    expect(4L, channel(vm, next).position());
    vm.call(next, "close", "()V");
  }

  public static void main(String[] args) throws IOException {
    Vm vm = new Vm(List.of(), "guest");
    duplicates(vm);
    parcelClose(vm);
    detach(vm);
    System.out.println("Descriptor channel checks passed");
  }
}
