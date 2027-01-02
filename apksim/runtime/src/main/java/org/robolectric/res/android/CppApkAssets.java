package org.robolectric.res.android;

// apksim's copy of Robolectric 4.18.1's CppApkAssets, ahead of it on the class path. Three changes. In LoadImpl: the
// resource table is handed to LoadedArsc as a mapped file (dev.apksim.MappedResources) rather than read into a
// byte[] on the Java heap (the framework's is 16.7 MB in every process). When it cannot be mapped, or with
// -Dapksim.mappedResources=false, LoadImpl does what Robolectric's does. And ForEachFile (AssetManager.list) answers
// as a device does, from an index of the archive's assets/ entries. The package parser can ask about
// the table's backing and overlayable declarations.
//
// transliterated from
// https://android.googlesource.com/platform/frameworks/base/+/android-9.0.0_r12/libs/androidfw/include/androidfw/ApkAssets.h
// and
// https://android.googlesource.com/platform/frameworks/base/+/android-9.0.0_r12/libs/androidfw/ApkAssets.cpp

import static org.robolectric.res.android.CppAssetManager.FileType.kFileTypeDirectory;
import static org.robolectric.res.android.CppAssetManager.FileType.kFileTypeRegular;
import static org.robolectric.res.android.ZipFileRO.OpenArchive;
import static org.robolectric.res.android.ZipFileRO.kCompressDeflated;

import apksim.relocated.com.google.common.io.ByteStreams;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.zip.ZipEntry;
import org.robolectric.res.android.Asset.AccessMode;
import org.robolectric.res.android.CppAssetManager.FileType;
import org.robolectric.res.android.Idmap.LoadedIdmap;
import org.robolectric.res.android.ZipFileRO.ZipEntryRO;

//
// #ifndef APKASSETS_H_
// #define APKASSETS_H_
//
// #include <memory>
// #include <string>
//
// #include "android-base/macros.h"
// #include "ziparchive/zip_archive.h"
//
// #include "androidfw/Asset.h"
// #include "androidfw/LoadedArsc.h"
// #include "androidfw/misc.h"
//
// namespace android {
//
// // Holds an APK.
@SuppressWarnings("NewApi")
public class CppApkAssets {
  private static final String kResourcesArsc = "resources.arsc";
  private static final java.util.concurrent.ConcurrentHashMap<String, java.util.concurrent.CompletableFuture<CppApkAssets>> PRELOADED =
      new java.util.concurrent.ConcurrentHashMap<>();

  /** Pre-loads and parses {@code path}'s resources.arsc on a background thread so LoadImpl finds it ready. */
  public static void preload(java.nio.file.Path path, boolean system) {
    if (path == null || !java.nio.file.Files.isRegularFile(path)) return;
    String norm = path.toAbsolutePath().normalize().toString();
    String key = (system ? "S:" : "A:") + norm;
    var f = new java.util.concurrent.CompletableFuture<CppApkAssets>();
    if (PRELOADED.putIfAbsent(key, f) != null) return;
    Thread t = new Thread(() -> {
      try {
        f.complete(loadDirect(-1, norm, null, null, system, false));
      } catch (Throwable e) {
        PRELOADED.remove(key, f);
        f.complete(null);
      }
    }, system ? "apksim-arsc-sys" : "apksim-arsc-app");
    t.setDaemon(true);
    t.start();
  }

  //  public:
  //   static std::unique_ptr<const ApkAssets> Load(const String& path, bool system = false);
  //   static std::unique_ptr<const ApkAssets> LoadAsSharedLibrary(const String& path,
  //                                                               bool system = false);
  //
  //   std::unique_ptr<Asset> Open(const String& path,
  //                               Asset::AccessMode mode = Asset::AccessMode::ACCESS_RANDOM) const;
  //
  //   bool ForEachFile(const String& path,
  //                    const std::function<void(const StringPiece&, FileType)>& f) const;

  CppApkAssets() {
    this.zipFileRO = null;
  }

  public CppApkAssets(ZipArchiveHandle zip_handle_, String path_) {
    this.zip_handle_ = zip_handle_;
    this.path_ = path_;
    this.zipFileRO = new ZipFileRO(zip_handle_, zip_handle_.getName());
  }

  public String GetPath() {
    return path_;
  }

  // This is never nullptr.
  public LoadedArsc GetLoadedArsc() {
    return loaded_arsc_;
  }

  //  private:
  //   DISALLOW_COPY_AND_ASSIGN(ApkAssets);
  //
  //   static std::unique_ptr<const ApkAssets> LoadImpl(const String& path, bool system,
  //                                                    bool load_as_shared_library);
  //
  //   ApkAssets() = default;
  //
  //   struct ZipArchivePtrCloser {
  //     void operator()(::ZipArchiveHandle handle) { ::CloseArchive(handle); }
  //   };
  //
  //   using ZipArchivePtr =
  //       std::unique_ptr<typename std::remove_pointer<::ZipArchiveHandle>::type,
  // ZipArchivePtrCloser>;

  ZipArchiveHandle zip_handle_;
  private final ZipFileRO zipFileRO;
  private String path_;
  Asset resources_asset_;
  Asset idmap_asset_;
  private volatile LoadedArsc loaded_arsc_;
  private ByteBuffer tableBytes_;

  // A compressed table can still be mapped after inflation into the cache. An APK without a table has neither.
  public boolean hasAllocatedTable() {
    return tableBytes_ != null && !tableBytes_.isDirect();
  }

  public boolean definesOverlayable() {
    return tableBytes_ != null && dev.apksim.MappedResources.definesOverlayable(tableBytes_);
  }

  private LoadedIdmap loadedIdmap_;
  private boolean loadAsSharedLib_;

  /**
   * System resources.arsc locale filtering (apksim): the framework table has 4,251 ResTable_type chunks (~2.3 MB in
   * Tenured), 86% of which are non-English languages. Keep default + active language on initial parse; if any
   * AssetManager later configures another language, re-parse all locales lazily from the mmapped buffer.
   */
  private static volatile CppApkAssets systemApkAssets_;
  private static volatile boolean allSystemLocalesLoaded_ =
      "false".equals(System.getProperty("apksim.filterSystemArsc"));
  /**
   * What {@link #addResType} reads: true from the start of the re-parse (or for a table read without the mapped
   * buffer, which cannot be re-parsed), while {@link #allSystemLocalesLoaded_} turns true only once the re-parsed table
   * and its generation are published, so a manager configured meanwhile waits for them instead of keeping the
   * filtered packages.
   */
  private static volatile boolean parseAllSystemLocales_ = allSystemLocalesLoaded_;
  private static volatile byte sysLang0_ = 'e';
  private static volatile byte sysLang1_ = 'n';

  static void addResType(LoadedArsc.TypeSpecPtrBuilder builder, ResourceTypes.ResTable_type type, boolean system) {
    if (system && !parseAllSystemLocales_ && type != null && type.config != null && type.config.language != null
        && type.config.language.length >= 2) {
      byte l0 = type.config.language[0];
      byte l1 = type.config.language[1];
      if ((l0 != 0 || l1 != 0) && (l0 != sysLang0_ || l1 != sysLang1_)) {
        return;
      }
    }
    builder.AddType(type);
  }

  static boolean ensureSystemLocale(ResTable_config config) {
    if (allSystemLocalesLoaded_ || config == null || config.language == null || config.language.length < 2) {
      return false;
    }
    byte l0 = config.language[0];
    byte l1 = config.language[1];
    if ((l0 == 0 && l1 == 0) || (l0 == sysLang0_ && l1 == sysLang1_)) return false;
    synchronized (CppApkAssets.class) {
      if (allSystemLocalesLoaded_) return false;
      parseAllSystemLocales_ = true;
      try {
        CppApkAssets sys = systemApkAssets_;
        if (sys != null && sys.tableBytes_ != null) {
          LoadedArsc old = sys.loaded_arsc_;
          LoadedArsc all =
              LoadedArsc.Load(new StringPiece(sys.tableBytes_, 0), sys.loadedIdmap_, true, sys.loadAsSharedLib_);
          keepGlobalStringPool(old, all);
          sys.loaded_arsc_ = all;
          systemTableGeneration_++;
          return true;
        }
      } finally {
        // Last: another thread's fast path sees it only with the re-parsed table and the new generation.
        allSystemLocalesLoaded_ = true;
      }
    }
    return false;
  }

  /**
   * Bumped each time the system table is re-parsed with all languages: a {@link CppAssetManager2} built before holds
   * the filtered table's packages in its package groups and rebuilds them at its next SetConfiguration.
   */
  private static volatile int systemTableGeneration_;

  static int systemTableGeneration() {
    return systemTableGeneration_;
  }

  /** The filtered table's value pool, when it could not be moved into the re-parsed table (kept reachable). */
  private static volatile ResStringPool retiredSystemStringPool_;

  /**
   * The re-parsed table takes the filtered one's value pool (the same bytes: only type chunks were left out). The Java
   * ApkAssets' StringBlock names that pool by its native id, which Robolectric's registry holds weakly and a pool's
   * finalizer unregisters: a new pool in its place would leave the id dangling after the next GC, and the next
   * framework string read threw "Could not find object with nativeId" (0.92.0's split fixture, in TextView). The field
   * is final in Robolectric's LoadedArsc, so it is set reflectively; failing that, the old pool is kept reachable.
   */
  private static void keepGlobalStringPool(LoadedArsc old, LoadedArsc all) {
    if (old == null || old.GetStringPool() == null) return;
    try {
      java.lang.reflect.Field pool = LoadedArsc.class.getDeclaredField("global_string_pool_");
      pool.setAccessible(true);
      pool.set(all, old.GetStringPool());
      if (all.GetStringPool() == old.GetStringPool()) return;
    } catch (ReflectiveOperationException | RuntimeException e) {
      // Below.
    }
    retiredSystemStringPool_ = old.GetStringPool();
  }

  // };
  //
  // }  // namespace android
  //
  // #endif // APKASSETS_H_
  //
  // #define ATRACE_TAG ATRACE_TAG_RESOURCES
  //
  // #include "androidfw/ApkAssets.h"
  //
  // #include <algorithm>
  //
  // #include "android-base/logging.h"
  // #include "utils/FileMap.h"
  // #include "utils/Trace.h"
  // #include "ziparchive/zip_archive.h"
  //
  // #include "androidfw/Asset.h"
  // #include "androidfw/Util.h"
  //
  // namespace android {
  //
  // Creates an ApkAssets.
  // If `system` is true, the package is marked as a system package, and allows some functions to
  // filter out this package when computing what configurations/resources are available.
  // std::unique_ptr<const ApkAssets> ApkAssets::Load(const String& path, bool system) {
  public static CppApkAssets Load(String path, boolean system) {
    return LoadImpl(/*{}*/ -1 /*fd*/, path, null, null, system, false /*load_as_shared_library*/);
  }

  // Creates an ApkAssets, but forces any package with ID 0x7f to be loaded as a shared library.
  // If `system` is true, the package is marked as a system package, and allows some functions to
  // filter out this package when computing what configurations/resources are available.
  // std::unique_ptr<const ApkAssets> ApkAssets::LoadAsSharedLibrary(const String& path,
  //                                                                 bool system) {
  public static CppApkAssets LoadAsSharedLibrary(String path, boolean system) {
    return LoadImpl(/*{}*/ -1 /*fd*/, path, null, null, system, true /*load_as_shared_library*/);
  }

  // Creates an ApkAssets from an IDMAP, which contains the original APK path, and the overlay
  // data.
  // If `system` is true, the package is marked as a system package, and allows some functions to
  // filter out this package when computing what configurations/resources are available.
  // std::unique_ptr<const ApkAssets> ApkAssets::LoadOverlay(const std::string& idmap_path,
  //                                                         bool system) {
  @SuppressWarnings("DoNotCallSuggester")
  public static CppApkAssets LoadOverlay(String idmap_path, boolean system) {
    throw new UnsupportedOperationException();
    // Asset idmap_asset = CreateAssetFromFile(idmap_path);
    // if (idmap_asset == null) {
    //   return {};
    // }
    //
    // StringPiece idmap_data(
    //     reinterpret_cast<char*>(idmap_asset.getBuffer(true /*wordAligned*/)),
    //     static_cast<size_t>(idmap_asset.getLength()));
    // LoadedIdmap loaded_idmap = LoadedIdmap.Load(idmap_data);
    // if (loaded_idmap == null) {
    //   System.err.println( + "failed to load IDMAP " + idmap_path;
    //   return {};
    // }
    // return LoadImpl({} /*fd*/, loaded_idmap.OverlayApkPath(), std.move(idmap_asset),
    //     std.move(loaded_idmap), system, false /*load_as_shared_library*/);
  }

  // Creates an ApkAssets from the given file descriptor, and takes ownership of the file
  // descriptor. The `friendly_name` is some name that will be used to identify the source of
  // this ApkAssets in log messages and other debug scenarios.
  // If `system` is true, the package is marked as a system package, and allows some functions to
  // filter out this package when computing what configurations/resources are available.
  // If `force_shared_lib` is true, any package with ID 0x7f is loaded as a shared library.
  // std::unique_ptr<const ApkAssets> ApkAssets::LoadFromFd(unique_fd fd,
  //                                                        const std::string& friendly_name,
  //                                                        bool system, bool force_shared_lib) {
  //   public static ApkAssets LoadFromFd(unique_fd fd,
  //       String friendly_name,
  //       boolean system, boolean force_shared_lib) {
  //     return LoadImpl(std.move(fd), friendly_name, null /*idmap_asset*/, null /*loaded_idmap*/,
  //         system, force_shared_lib);
  //   }

  // Creates an ApkAssets of the format ARSC from the given file descriptor, and takes ownership of
  // the file descriptor.
  public static CppApkAssets loadArscFromFd(FileDescriptor fd) {
    CppApkAssets loadedApk = new CppApkAssets();
    try {
      byte[] bytes = ByteStreams.toByteArray(new FileInputStream(fd));

      StringPiece data = new StringPiece(ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN), 0);
      loadedApk.tableBytes_ = data.myBuf();
      loadedApk.loaded_arsc_ = LoadedArsc.Load(data, null, false, false);

    } catch (IOException e) {
      // logError("Error loading assets from fd: " + e.getLocalizedMessage());
      return null;
    }
    return loadedApk;
  }

  // std::unique_ptr<Asset> ApkAssets::CreateAssetFromFile(const std::string& path) {
  @SuppressWarnings("DoNotCallSuggester")
  static Asset CreateAssetFromFile(String path) {
    throw new UnsupportedOperationException();
    // unique_fd fd(base.utf8.open(path.c_str(), O_RDONLY | O_BINARY | O_CLOEXEC));
    // if (fd == -1) {
    //   System.err.println( + "Failed to open file '" + path + "': " +
    // SystemErrorCodeToString(errno);
    //   return {};
    // }
    //
    // long file_len = lseek64(fd, 0, SEEK_END);
    // if (file_len < 0) {
    //   System.err.println( + "Failed to get size of file '" + path + "': " +
    // SystemErrorCodeToString(errno);
    //   return {};
    // }
    //
    // std.unique_ptr<FileMap> file_map = util.make_unique<FileMap>();
    // if (!file_map.create(path.c_str(), fd, 0, static_cast<size_t>(file_len), true /*readOnly*/))
    // {
    //   System.err.println( + "Failed to mmap file '" + path + "': " +
    // SystemErrorCodeToString(errno);
    //   return {};
    // }
    // return Asset.createFromUncompressedMap(std.move(file_map), Asset.AccessMode.ACCESS_RANDOM);
  }

  /** Measure performance implications of loading {@link CppApkAssets}. */
  static CppApkAssets LoadImpl(
      int fd,
      String path,
      Asset idmap_asset,
      LoadedIdmap loaded_idmap,
      boolean system,
      boolean load_as_shared_library) {
    if (fd < 0 && path != null && idmap_asset == null && loaded_idmap == null && !load_as_shared_library) {
      String key = (system ? "S:" : "A:") + java.nio.file.Path.of(path).toAbsolutePath().normalize();
      var pre = PRELOADED.remove(key);
      if (pre != null) {
        CppApkAssets hit = pre.join();
        if (hit != null) return hit;
      }
    }
    return loadDirect(fd, path, idmap_asset, loaded_idmap, system, load_as_shared_library);
  }

  private static CppApkAssets loadDirect(
      int fd,
      String path,
      Asset idmap_asset,
      LoadedIdmap loaded_idmap,
      boolean system,
      boolean load_as_shared_library) {
    Ref<ZipArchiveHandle> unmanaged_handle = new Ref<>(null);
    int result;
    if (fd >= 0) {
      throw new UnsupportedOperationException();
      // result =
      //   OpenArchiveFd(fd.release(), path, &unmanaged_handle, true /*assume_ownership*/);
    } else {
      result = OpenArchive(path, unmanaged_handle);
    }

    if (result != 0) {
      System.err.println("Failed to open APK '" + path + "' " + ErrorCodeString(result));
      return null;
    }

    // Wrap the handle in a unique_ptr so it gets automatically closed.
    CppApkAssets loaded_apk = new CppApkAssets(unmanaged_handle.get(), path);

    // Find the resource table.
    Ref<ZipEntry> entry = new Ref<>(null);
    // result = FindEntry(loaded_apk.zip_handle_.get(), entry_name, &entry);
    result = ZipFileRO.FindEntry(loaded_apk.zip_handle_, kResourcesArsc, entry);
    if (result != 0) {
      // There is no resources.arsc, so create an empty LoadedArsc and return.
      loaded_apk.loaded_arsc_ = LoadedArsc.CreateEmpty();
      return loaded_apk;
    }

    // apksim: the table as a mapped file. No Asset is opened for it then (resources_asset_ stays null: nothing but
    // this method reads it), so its bytes never reach the heap; LoadedArsc keeps the buffer, and so the mapping.
    ByteBuffer mapped = null;
    try {
      ZipEntry table = entry.get();
      Long tableOff = table != null ? loaded_apk.zip_handle_.dataOffset(kResourcesArsc) : null;
      mapped =
          loaded_apk.zip_handle_.mapped != null
              ? dev.apksim.MappedResources.table(
                  path, loaded_apk.zip_handle_.mapped, table, tableOff, system)
              : dev.apksim.MappedResources.table(
                  path, loaded_apk.zip_handle_.zipFile, table, tableOff, system);
    } catch (RuntimeException | LinkageError e) {
      // Read it as Robolectric does, below.
    }
    if (mapped != null) {
      loaded_apk.idmap_asset_ = idmap_asset;
      loaded_apk.tableBytes_ = mapped;
      loaded_apk.loadedIdmap_ = loaded_idmap;
      loaded_apk.loadAsSharedLib_ = load_as_shared_library;
      if (system) {
        String loc = System.getProperty("apksim.locale");
        if (loc == null || loc.isEmpty()) loc = java.util.Locale.getDefault().getLanguage();
        if (loc != null && loc.length() >= 2) {
          sysLang0_ = (byte) loc.charAt(0);
          sysLang1_ = (byte) loc.charAt(1);
        }
        systemApkAssets_ = loaded_apk;
      }
      loaded_apk.loaded_arsc_ =
          LoadedArsc.Load(new StringPiece(mapped, 0), loaded_idmap, system, load_as_shared_library);
      return loaded_apk;
    }

    // apksim: this table has no mapped buffer to re-parse from when another language is configured, so a system
    // table read here keeps every language (no filtering from now on in this process).
    if (system) parseAllSystemLocales_ = true;

    // Open the resource table via mmap unless it is compressed. This logic is taken care of by
    // Open.
    loaded_apk.resources_asset_ = loaded_apk.Open(kResourcesArsc, AccessMode.ACCESS_BUFFER);
    if (loaded_apk.resources_asset_ == null) {
      System.err.println("Failed to open '" + kResourcesArsc + "' in APK '" + path + "'.");
      return null;
    }

    // Must retain ownership of the IDMAP Asset so that all pointers to its mmapped data remain
    // valid.
    loaded_apk.idmap_asset_ = idmap_asset;

    // const StringPiece data(
    //       reinterpret_cast<const char*>(loaded_apk.resources_asset_.getBuffer(true
    // /*wordAligned*/)),
    //       loaded_apk.resources_asset_.getLength());
    StringPiece data =
        new StringPiece(
            ByteBuffer.wrap(loaded_apk.resources_asset_.getBuffer(true /*wordAligned*/))
                .order(ByteOrder.LITTLE_ENDIAN),
            0 /*(int) loaded_apk.resources_asset_.getLength()*/);
    loaded_apk.tableBytes_ = data.myBuf();
    loaded_apk.loaded_arsc_ = LoadedArsc.Load(data, loaded_idmap, system, load_as_shared_library);

    // Need to force a move for mingw32.
    return loaded_apk;
  }

  // std::unique_ptr<const ApkAssets> ApkAssets::LoadImpl(
  //     unique_fd fd, const std::string& path, std::unique_ptr<Asset> idmap_asset,
  //     std::unique_ptr<const LoadedIdmap> loaded_idmap, bool system, bool load_as_shared_library)
  // {

  private static String ErrorCodeString(int result) {
    return "Error " + result;
  }

  public Asset Open(String path, AccessMode mode) {
    if (zip_handle_ == null || zipFileRO == null) {
      // In this case, the ApkAssets was loaded from a pure ARSC, and does not have assets.
      return null;
    }

    ZipEntryRO entry;
    entry = zipFileRO.findEntryByName(path);
    // int result = FindEntry(zip_handle_.get(), name, &entry);
    // if (result != 0) {
    //   LOG(ERROR) + "No entry '" + path + "' found in APK '" + path_ + "'";
    //   return {};
    // }
    if (entry == null) {
      return null;
    }

    if (entry.entry.getMethod() == kCompressDeflated) {
      // FileMap map = new FileMap();
      // if (!map.create(path_, .GetFileDescriptor(zip_handle_), entry.offset,
      //     entry.getCompressedSize(), true /*readOnly*/)) {
      //   LOG(ERROR) + "Failed to mmap file '" + path + "' in APK '" + path_ + "'";
      //   return {};
      // }
      FileMap map = zipFileRO.createEntryFileMap(entry);

      Asset asset = Asset.createFromCompressedMap(map, (int) entry.entry.getSize(), mode);
      if (asset == null) {
        System.err.println("Failed to decompress '" + path + "'.");
        return null;
      }
      return asset;
    } else {
      FileMap map = zipFileRO.createEntryFileMap(entry);

      // if (!map.create(path_, .GetFileDescriptor(zip_handle_.get()), entry.offset,
      //     entry.uncompressed_length, true /*readOnly*/)) {
      //   System.err.println("Failed to mmap file '" + path + "' in APK '" + path_ + "'");
      //   return null;
      // }

      Asset asset = Asset.createFromUncompressedMap(map, mode);
      if (asset == null) {
        System.err.println("Failed to mmap file '" + path + "' in APK '" + path_ + "'");
        return null;
      }
      return asset;
    }
  }

  interface ForEachFileCallback {
    void callback(String string, FileType fileType);
  }

  /**
   * The files and directories directly in each directory under {@code assets/}, read from the archive once (apksim;
   * see {@link #ForEachFile}). Keys end in '/'; a directory's value is its files in the archive's order, and under
   * the key with a NUL in front (which no path a caller passes can equal), its directories in name order. (No class of its own for the pair: a class in
   * this file that Robolectric's lacks would need a place in the class cache key's checks.)
   */
  private volatile java.util.Map<String, java.util.Collection<String>> assetDirs;

  private java.util.Map<String, java.util.Collection<String>> assetDirs() {
    java.util.Map<String, java.util.Collection<String>> index = assetDirs;
    if (index != null) return index;
    synchronized (this) {
      if (assetDirs != null) return assetDirs;
      index = new java.util.HashMap<>();
      for (String name : zip_handle_.listAssetNames()) {
        // A directory's own entry ("assets/a/") names it in its parent, as a file under it does.
        int end = name.length();
        boolean file = name.charAt(end - 1) != '/';
        if (!file) end--;
        while (end > "assets".length()) {
          int slash = name.lastIndexOf('/', end - 1);
          String dir = name.substring(0, slash + 1);
          String leaf = name.substring(slash + 1, end);
          if (file) {
            index.computeIfAbsent(dir, k -> new java.util.ArrayList<>()).add(leaf);
            file = false;
          } else if (!index.computeIfAbsent('\0' + dir, k -> new java.util.TreeSet<>()).add(leaf)) {
            break;  // known, and so are the directories above it
          }
          end = slash;
        }
      }
      assetDirs = index;
      return index;
    }
  }

  /**
   * Calls {@code f} for each file directly in {@code root_path} and once for each directory directly in it, as
   * ApkAssets::ForEachFile does on a device (AssetManager.list). apksim: Robolectric's port walked every entry of the
   * archive at each call, reported a file in a subdirectory as a file named "sub/file", and named a subdirectory only
   * when the archive had an entry for the directory itself, which APKs do not. An app that indexes its assets at
   * start (a keyboard's layouts, 40 directories) held AssetManager's lock for most of 0.5 s on a background thread
   * while its main thread waited for it at each resource it read. The answers now come from an index of the
   * archive's assets/ entries, built at the first call (nothing asks for another root).
   */
  boolean ForEachFile(String root_path, ForEachFileCallback f) {
    if (zip_handle_ == null || zipFileRO == null) {
      // In this case, the ApkAssets was loaded from a pure ARSC, and does not have assets.
      return false;
    }

    String root_path_full = root_path;
    // if (root_path_full.back() != '/') {
    if (!root_path_full.endsWith("/")) {
      root_path_full += '/';
    }

    // CppAssetManager2.OpenDir, the one caller, asks for paths under assets/ only.
    java.util.Map<String, java.util.Collection<String>> index = assetDirs();
    for (String file : index.getOrDefault(root_path_full, java.util.List.of())) f.callback(file, kFileTypeRegular);
    for (String sub : index.getOrDefault('\0' + root_path_full, java.util.List.of())) f.callback(sub, kFileTypeDirectory);

    // -1 is end of iteration, anything else is an error.
    // return result == -1;
    return true;
  }
  //
} // namespace android
