package org.robolectric.res.android;

// apksim's copy of Robolectric 4.18.1's FileMap, ahead of it on the class path.
// Adds createFromHandle() so entries are read directly from ZipArchiveHandle's read-only MappedByteBuffer without
// keeping a java.util.zip.ZipFile open. Keeps all original package-private methods and fields intact.

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

@SuppressWarnings("NewApi")
public class FileMap {
  private static final int ENDSIG = 0x06054b50;
  private static final int EOCD_SIZE = 22;
  private static final int ZIP64_EOCD_SIZE = 56;
  private static final int ZIP64_EOCD_LOCATOR_SIZE = 20;
  private static final int ENDSIG64 = 0x06064b50;
  private static final int MAX_COMMENT_SIZE = 65535;
  private static final int MAXIMUM_ZIP_EOCD_SIZE = EOCD_SIZE + MAX_COMMENT_SIZE + ZIP64_EOCD_SIZE + ZIP64_EOCD_LOCATOR_SIZE;
  private static final byte[] DOT_CLASS = ".class".getBytes(StandardCharsets.US_ASCII);

  private ZipFile zipFile;
  private ZipArchiveHandle zipHandle;
  private ZipEntry zipEntry;
  private boolean readOnly;
  private int fd;
  private boolean isFromZip;
  String mFileName;
  int mBasePtr;
  int mBaseLength;
  long mDataOffset;
  byte[] mDataPtr;
  int mDataLength;
  static long mPageSize;

  public FileMap() {}

  boolean create(String origFileName, int fd, long offset, int length, boolean readOnly) {
    this.mFileName = origFileName;
    this.fd = fd;
    this.mDataOffset = offset;
    this.mDataLength = length;
    this.readOnly = readOnly;
    return true;
  }

  boolean createFromZip(String origFileName, ZipFile zipFile, ZipEntry entry, long offset, int length, boolean readOnly) {
    this.isFromZip = true;
    this.zipFile = zipFile;
    this.zipHandle = null;
    this.zipEntry = entry;
    assert fd >= 0;
    assert offset >= 0;
    this.mFileName = origFileName;
    this.mDataOffset = offset;
    this.mDataLength = Math.toIntExact(entry.getSize());
    this.readOnly = readOnly;
    return true;
  }

  boolean createFromHandle(String origFileName, ZipArchiveHandle handle, ZipEntry entry, long offset, int length, boolean readOnly) {
    this.isFromZip = true;
    this.zipFile = handle.zipFile;
    this.zipHandle = handle;
    this.zipEntry = entry;
    assert fd >= 0;
    assert offset >= 0;
    this.mFileName = origFileName;
    this.mDataOffset = offset;
    this.mDataLength = Math.toIntExact(entry.getSize());
    this.readOnly = readOnly;
    return true;
  }

  // Keep Robolectric's original signature, but ignore its truncated int file length for large archives.
  static Map<String, Long> guessDataOffsets(File file, int ignoredFileLength, int numberOfEntries) {
    return guessDataOffsets(file, numberOfEntries);
  }

  static Map<String, Long> guessDataOffsets(File file, int numberOfEntries) {
    Map<String, Long> offsets = new HashMap<>(Math.max(16, numberOfEntries));
    try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
      long fileLength = raf.length();
      int readAmount = (int) Math.min(MAXIMUM_ZIP_EOCD_SIZE, fileLength);
      byte[] eocdBuf = new byte[readAmount];
      raf.seek(fileLength - readAmount);
      raf.readFully(eocdBuf);
      long cenOff = findCentralDir(eocdBuf);
      if (cenOff < 0 || cenOff > fileLength) throw new IOException("Invalid central directory offset");
      int cenSize = Math.toIntExact(fileLength - cenOff);
      byte[] cen = new byte[cenSize];
      raf.seek(cenOff);
      raf.readFully(cen);
      int pos = 0;
      while (pos + 46 <= cen.length && readInt(cen, pos) == 0x02014b50) {
        int flags = readShort(cen, pos + 8) & 0xffff;
        int nameLen = readShort(cen, pos + 28) & 0xffff;
        int extraLen = readShort(cen, pos + 30) & 0xffff;
        int commentLen = readShort(cen, pos + 32) & 0xffff;
        long locOff = readInt(cen, pos + 42) & 0xffffffffL;
        if (!endsWithSuffix(cen, pos + 46, nameLen, DOT_CLASS)) {
          String name = new String(cen, pos + 46, nameLen, getEncoding(flags));
          offsets.put(name, locOff);
        }
        pos += 46 + nameLen + extraLen + commentLen;
      }
    } catch (IOException e) {
      throw new RuntimeException(e);
    }
    return Collections.unmodifiableMap(offsets);
  }

  private static boolean endsWithSuffix(byte[] buf, int off, int len, byte[] suffix) {
    if (len < suffix.length) return false;
    int start = off + len - suffix.length;
    for (int i = 0; i < suffix.length; i++) {
      if (buf[start + i] != suffix[i]) return false;
    }
    return true;
  }

  static long dataOffsetForLocalHeader(RandomAccessFile raf, long localHeaderOffset) throws IOException {
    raf.seek(localHeaderOffset + 26);
    byte[] b = new byte[4];
    raf.readFully(b);
    int nameLen = readShort(b, 0) & 0xffff;
    int extraLen = readShort(b, 2) & 0xffff;
    return localHeaderOffset + 30L + nameLen + extraLen;
  }

  private static Charset getEncoding(int flags) {
    return (flags & (1 << 11)) != 0 ? StandardCharsets.UTF_8 : StandardCharsets.ISO_8859_1;
  }

  private static long findCentralDir(byte[] buf) throws IOException {
    for (int p = buf.length - EOCD_SIZE; p >= 0; p--) {
      if (readInt(buf, p) == ENDSIG && (readShort(buf, p + 20) & 0xffff) == buf.length - p - EOCD_SIZE) {
        long off = Integer.toUnsignedLong(readInt(buf, p + 16));
        if (off != 0xffffffffL) return off;
        return findCentralDir64(buf);
      }
    }
    throw new IOException("EOCD not found");
  }

  private static long findCentralDir64(byte[] buf) throws IOException {
    for (int p = buf.length - ZIP64_EOCD_SIZE; p >= 0; p--) {
      if (readInt(buf, p) == ENDSIG64) return readLong(buf, p + 48);
    }
    throw new IOException("ZIP64 EOCD not found");
  }

  private static int readInt(byte[] b, int o) {
    return (b[o] & 0xff) | ((b[o + 1] & 0xff) << 8) | ((b[o + 2] & 0xff) << 16) | ((b[o + 3] & 0xff) << 24);
  }

  private static long readLong(byte[] b, int o) {
    return (readInt(b, o) & 0xffffffffL) | ((long) readInt(b, o + 4) << 32);
  }

  private static short readShort(byte[] b, int o) {
    return (short) ((b[o] & 0xff) | ((b[o + 1] & 0xff) << 8));
  }

  String getFileName() {
    return mFileName;
  }

  synchronized byte[] getDataPtr() {
    if (mDataPtr == null) {
      try {
        if (zipHandle != null) {
          mDataPtr = zipHandle.readEntryBytes(zipEntry, mDataOffset);
        } else {
          mDataPtr = new byte[mDataLength];
          try (InputStream is = isFromZip ? zipFile.getInputStream(zipEntry) : new FileInputStream(getFileName())) {
            readFully(is, mDataPtr);
          }
        }
      } catch (IOException e) {
        throw new RuntimeException(e);
      }
    }
    return mDataPtr;
  }

  public static void readFully(InputStream is, byte[] bytes) throws IOException {
    int size = bytes.length;
    int remaining = size;
    while (remaining > 0) {
      int location = size - remaining;
      int count = is.read(bytes, location, remaining);
      if (count == -1) break;
      remaining -= count;
    }
    if (remaining > 0) {
      throw new RuntimeException("failed to read " + size + " bytes (" + remaining + " remaining)");
    }
  }

  int getDataLength() {
    return mDataLength;
  }

  long getDataOffset() {
    return mDataOffset;
  }

  public ZipEntry getZipEntry() {
    return zipEntry;
  }

  @Override
  public String toString() {
    if (isFromZip) {
      String name = zipHandle != null ? zipHandle.getName() : zipFile.getName();
      return name + ": " + zipEntry;
    }
    return mFileName;
  }
}
