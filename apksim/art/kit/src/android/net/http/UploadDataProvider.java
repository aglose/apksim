package android.net.http;

import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;

/** The body of a request, read piece by piece. */
public abstract class UploadDataProvider implements Closeable {
  public UploadDataProvider() {}
  public abstract long getLength() throws IOException;
  public abstract void read(UploadDataSink sink, ByteBuffer to) throws IOException;
  public abstract void rewind(UploadDataSink sink) throws IOException;
  @Override public void close() throws IOException {}
}
