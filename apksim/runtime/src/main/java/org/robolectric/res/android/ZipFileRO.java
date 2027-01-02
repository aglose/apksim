package org.robolectric.res.android;

// apksim's copy of Robolectric 4.18.1's ZipFileRO, ahead of it on the class path.
// Opens archives through the mapped ZipArchiveHandle (zero ZipFile$Source / localHeaderOffsets heap bloat) and
// removes the throwing finalize() stub so instances are not retained on the Finalizer queue.

import static org.robolectric.res.android.Util.ALOGW;

import java.io.File;
import java.io.IOException;
import java.util.Enumeration;
import java.util.zip.ZipEntry;

@SuppressWarnings("NewApi")
public class ZipFileRO {
  static final int kCompressStored = ZipEntry.STORED;
  static final int kCompressDeflated = ZipEntry.DEFLATED;

  final ZipArchiveHandle mHandle;
  final String mFileName;

  static class ZipEntryRO {
    ZipEntry entry;
    String name;
    long dataOffset;
    Object cookie;
  }

  ZipFileRO(ZipArchiveHandle handle, String fileName) {
    this.mHandle = handle;
    this.mFileName = fileName;
  }

  ZipFileRO(ZipEntryRO entry) {
    throw new UnsupportedOperationException("Implement me");
  }

  static int OpenArchive(String fileName, Ref<ZipArchiveHandle> handle) {
    try {
      handle.set(ZipArchiveHandle.open(new File(fileName)));
      return 0;
    } catch (IOException e) {
      return -2147483643;
    }
  }

  private static void CloseArchive() {
    throw new UnsupportedOperationException();
  }

  private static String ErrorCodeString(int error) {
    return "Error " + error;
  }

  static int FindEntry(ZipArchiveHandle handle, String entryName, Ref<ZipEntry> entry) {
    ZipEntry ze = handle.getEntry(entryName);
    entry.set(ze);
    return ze == null ? -2147483643 : 0;
  }

  static ZipFileRO open(String zipFileName) {
    Ref<ZipArchiveHandle> handle = new Ref<>(null);
    int error = OpenArchive(zipFileName, handle);
    if (Util.isTruthy(error)) {
      ALOGW("Error opening archive %s: %s", zipFileName, ErrorCodeString(error));
      CloseArchive();
      return null;
    }
    return new ZipFileRO(handle.get(), zipFileName);
  }

  ZipEntryRO findEntryByName(String entryName) {
    ZipEntryRO data = new ZipEntryRO();
    data.name = String(entryName);
    Long offset = mHandle.dataOffset(entryName);
    if (offset == null) return null;
    data.dataOffset = offset;
    Ref<ZipEntry> zipEntry = new Ref<>(null);
    int error = FindEntry(mHandle, entryName, zipEntry);
    if (error != 0) return null;
    data.entry = zipEntry.get();
    return data;
  }

  boolean getEntryInfo(
      ZipEntryRO entry,
      Ref<Short> method,
      Ref<Long> uncompLen,
      Ref<Long> compLen,
      Ref<Long> offset,
      Ref<Long> modWhen,
      Ref<Long> crc32) {
    ZipEntry zipEntry = entry.entry;
    if (method != null) method.set((short) zipEntry.getMethod());
    if (uncompLen != null) uncompLen.set(zipEntry.getSize());
    if (compLen != null) compLen.set(zipEntry.getCompressedSize());
    if (offset != null) throw new UnsupportedOperationException("Figure out offset");
    if (crc32 != null) crc32.set(zipEntry.getCrc());
    return true;
  }

  boolean startIteration(Ref<Enumeration<? extends ZipEntry>> cookie) {
    return startIteration(cookie, null, null);
  }

  boolean startIteration(Ref<Enumeration<? extends ZipEntry>> cookie, String prefix, String suffix) {
    cookie.set(mHandle.entries());
    return true;
  }

  ZipEntryRO nextEntry(Enumeration<? extends ZipEntry> cookie) {
    if (!cookie.hasMoreElements()) return null;
    ZipEntryRO entry = new ZipEntryRO();
    entry.entry = cookie.nextElement();
    return entry;
  }

  void endIteration(Object cookie) {}

  void releaseEntry(ZipEntryRO entry) {}

  int getEntryFileName(ZipEntryRO entry, Ref<String> buffer) {
    buffer.set(entry.entry.getName());
    return 0;
  }

  FileMap createEntryFileMap(ZipEntryRO entry) {
    FileMap newMap = new FileMap();
    if (!newMap.createFromHandle(mFileName, mHandle, entry.entry, entry.dataOffset,
        Math.toIntExact(entry.entry.getCompressedSize()), true)) {
      return null;
    }
    return newMap;
  }

  boolean uncompressEntry(ZipEntryRO entry, Object buffer, int uncompLen) {
    throw new UnsupportedOperationException("Implement me");
  }

  boolean uncompressEntry(ZipEntryRO entry, int fd) {
    throw new UnsupportedOperationException("Implement me");
  }

  static String String(String s) {
    return s;
  }
}
