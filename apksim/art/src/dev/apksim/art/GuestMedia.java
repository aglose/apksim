package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.video.ContainerReader;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;

/**
 * Writable MediaStore over the guest's /storage/emulated/0.
 * Files on guest storage are the source of truth: queries and operations sync with GuestFiles.
 */
final class GuestMedia {
  private static final String EXTERNAL = "/storage/emulated/0";
  private static final String ARG = "android:query-arg-";
  private static final String PUSHED = "apksim.pushed";
  private static final long PENDING_SECONDS = 7L * 24 * 3600;
  private static final long TRASHED_SECONDS = 30L * 24 * 3600;
  private static final Pattern PENDING_NAME = Pattern.compile("^\\.pending-(\\d+)-(.+)$");
  private static final Pattern TRASHED_NAME = Pattern.compile("^\\.trashed-(\\d+)-(.+)$");

  private static final String[] COLUMNS = {
      "_id", "_data", "_display_name", "_size", "date_modified",
      "date_added", "datetaken", "date_expires", "mime_type", "media_type",
      "title", "bucket_id", "bucket_display_name", "relative_path",
      "duration", "width", "height", "orientation", "is_pending",
      "is_trashed", "is_favorite", "is_download", "owner_package_name",
      "generation_added", "generation_modified", "volume_name"
  };

  private enum Kind {
    IMAGES("images", "images/media", "image", "image/jpeg", "Pictures",
        List.of("DCIM", "Pictures"), "vnd.android.cursor.dir/image"),
    AUDIO("audio", "audio/media", "audio", "audio/mpeg", "Music",
        List.of("Alarms", "Audiobooks", "Music", "Notifications", "Podcasts", "Recordings", "Ringtones"),
        "vnd.android.cursor.dir/audio"),
    VIDEO("video", "video/media", "video", "video/mp4", "Movies",
        List.of("DCIM", "Movies", "Pictures"), "vnd.android.cursor.dir/video"),
    DOWNLOADS("downloads", "downloads", null, null, "Download",
        List.of("Download"), "vnd.android.cursor.dir/download"),
    FILES("file", "file", null, null, "Download",
        List.of("Download", "Documents"), "vnd.android.cursor.dir/file");

    final String segment, pathPart, type, defaultMime, folder, dirType;
    final List<String> folders;

    Kind(String segment, String pathPart, String type, String defaultMime, String folder,
         List<String> folders, String dirType) {
      this.segment = segment;
      this.pathPart = pathPart;
      this.type = type;
      this.defaultMime = defaultMime;
      this.folder = folder;
      this.folders = folders;
      this.dirType = dirType;
    }

    boolean matches(Row r) {
      return switch (this) {
        case IMAGES -> r.mediaType == 1;
        case AUDIO -> r.mediaType == 2;
        case VIDEO -> r.mediaType == 3;
        case DOWNLOADS -> r.isDownload == 1;
        case FILES -> true;
      };
    }
  }

  private record Target(String volume, Kind kind, long id, boolean trailingSlash) {
    boolean isItem() { return id >= 0; }
    boolean isInternal() { return "internal".equals(volume); }
  }

  private static final class Row {
    final long id;
    String data;
    String displayName;
    String relativePath;
    String title;
    String mimeType;
    int mediaType;
    long size;
    long dateAdded;
    long dateModified;
    long dateTaken;
    Long dateExpires;
    String bucketId;
    String bucketDisplayName;
    Long duration;
    Integer width;
    Integer height;
    Integer orientation;
    int isPending;
    int isTrashed;
    int isFavorite;
    int isDownload;
    String ownerPackageName;
    long generationAdded;
    long generationModified;
    boolean createdOnDisk;
    long seenSize = -1;
    long seenModified = -1;

    Row(long id) { this.id = id; }

    Object[] values() {
      return new Object[]{
          id, data, displayName, size, dateModified,
          dateAdded, dateTaken, dateExpires, mimeType, (long) mediaType,
          title, bucketId, bucketDisplayName, relativePath,
          duration, width == null ? null : (long) width, height == null ? null : (long) height,
          orientation == null ? null : (long) orientation, (long) isPending,
          (long) isTrashed, (long) isFavorite, (long) isDownload, ownerPackageName,
          generationAdded, generationModified, "external_primary"
      };
    }
  }

  private final Vm vm;
  private final LinkedHashMap<Long, Row> rows = new LinkedHashMap<>();
  private long nextId = 1;
  private long gen = 1;

  private GuestMedia(Vm vm) { this.vm = vm; }
  private static GuestMedia of(Vm vm) { return vm.state(GuestMedia.class, GuestMedia::new); }

  static long generation(Vm vm, String volume) {
    GuestMedia m = of(vm);
    synchronized (m) {
      return "internal".equals(volume) ? 1L : m.gen;
    }
  }

  // ---- URI parsing & MIME helpers

  private static Target parseTarget(GuestUri uri, boolean allowTrailingSlash) {
    if (!"content".equals(uri.scheme()) || !"media".equals(uri.authority()))
      throw new UnsupportedOperationException("content provider " + uri.authority());
    String rawPath = uri.path();
    if (rawPath == null || rawPath.isEmpty())
      throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
    boolean trailing = rawPath.endsWith("/") && rawPath.length() > 1;
    String trimmed = trailing ? rawPath.substring(0, rawPath.length() - 1) : rawPath;
    String[] parts = trimmed.split("/");
    // parts[0] is "" before leading slash
    if (parts.length < 3) throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
    String volume = parts[1];
    if (!volume.equals("external") && !volume.equals("external_primary") && !volume.equals("internal"))
      throw new Vm.Thrown(new IllegalArgumentException("Volume " + volume + " not found"));
    Kind kind;
    int idPos;
    switch (parts[2]) {
      case "images" -> {
        if (parts.length < 4 || (!parts[3].equals("media") && !parts[3].equals("thumbnails")))
          throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
        kind = Kind.IMAGES;
        idPos = 4;
      }
      case "audio" -> {
        if (parts.length < 4 || !parts[3].equals("media"))
          throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
        kind = Kind.AUDIO;
        idPos = 4;
      }
      case "video" -> {
        if (parts.length < 4 || (!parts[3].equals("media") && !parts[3].equals("thumbnails")))
          throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
        kind = Kind.VIDEO;
        idPos = 4;
      }
      case "downloads" -> { kind = Kind.DOWNLOADS; idPos = 3; }
      case "file" -> { kind = Kind.FILES; idPos = 3; }
      default -> throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
    }
    if (parts.length == idPos) {
      if (trailing && !allowTrailingSlash)
        throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
      return new Target(volume, kind, -1, trailing);
    }
    if (parts.length == idPos + 1 && !trailing) {
      String seg = parts[idPos];
      if (!seg.matches("[0-9]+"))
        throw new Vm.Thrown(new IllegalArgumentException("Invalid item ID in " + uri.text()));
      try {
        long id = Long.parseLong(seg);
        return new Target(volume, kind, id, false);
      } catch (NumberFormatException e) {
        throw new Vm.Thrown(new IllegalArgumentException("Invalid item ID in " + uri.text()));
      }
    }
    throw new Vm.Thrown(new IllegalArgumentException("invalid media URI: " + uri.text()));
  }

  private static String mimeFromPath(String name) {
    int dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length() - 1) return "application/octet-stream";
    String ext = name.substring(dot + 1).toLowerCase(Locale.ROOT);
    return switch (ext) {
      case "jpg", "jpeg" -> "image/jpeg";
      case "png", "gif", "webp", "heic", "avif", "bmp" -> "image/" + ext;
      case "svg" -> "image/svg+xml";
      case "mp4", "m4v" -> "video/mp4";
      case "3gp", "3gpp" -> "video/3gpp";
      case "webm" -> "video/webm";
      case "mkv" -> "video/x-matroska";
      case "mov" -> "video/quicktime";
      case "mp3" -> "audio/mpeg";
      case "m4a" -> "audio/mp4";
      case "aac" -> "audio/aac";
      case "wav" -> "audio/wav";
      case "ogg" -> "audio/ogg";
      case "flac" -> "audio/flac";
      case "txt" -> "text/plain";
      case "html", "htm" -> "text/html";
      case "json" -> "application/json";
      case "pdf" -> "application/pdf";
      case "zip" -> "application/zip";
      default -> "application/octet-stream";
    };
  }

  private static String extForMime(String mime) {
    if (mime == null) return null;
    return switch (mime.toLowerCase(Locale.ROOT)) {
      case "image/jpeg" -> "jpg";
      case "image/png" -> "png";
      case "image/gif" -> "gif";
      case "image/webp" -> "webp";
      case "image/bmp" -> "bmp";
      case "image/heic" -> "heic";
      case "video/mp4" -> "mp4";
      case "video/3gpp" -> "3gp";
      case "video/webm" -> "webm";
      case "video/quicktime" -> "mov";
      case "audio/mpeg" -> "mp3";
      case "audio/mp4" -> "m4a";
      case "audio/aac" -> "aac";
      case "audio/wav", "audio/x-wav" -> "wav";
      case "audio/ogg" -> "ogg";
      case "audio/flac" -> "flac";
      case "text/plain" -> "txt";
      case "text/html" -> "html";
      case "application/json" -> "json";
      case "application/pdf" -> "pdf";
      case "application/zip" -> "zip";
      case "application/octet-stream" -> "bin";
      default -> null;
    };
  }

  private static int mediaTypeForMime(String mime) {
    if (mime == null) return 0;
    if (mime.startsWith("image/")) return 1;
    if (mime.startsWith("audio/")) return 2;
    if (mime.startsWith("video/")) return 3;
    return 0;
  }

  private static String titleFromName(String displayName) {
    int dot = displayName.lastIndexOf('.');
    return dot > 0 ? displayName.substring(0, dot) : displayName;
  }

  private static String sanitizeName(String raw) {
    if (raw == null || raw.isBlank()) return Long.toString(System.currentTimeMillis());
    StringBuilder out = new StringBuilder(raw.length());
    for (int i = 0; i < raw.length(); i++) {
      char c = raw.charAt(i);
      if (c < 0x20 || c == 0x7f || ":?*<>|\"\\/".indexOf(c) >= 0) out.append('_');
      else out.append(c);
    }
    String s = out.toString();
    while (s.startsWith(".")) s = "_" + s.substring(1);
    return s.isEmpty() ? Long.toString(System.currentTimeMillis()) : s;
  }

  private static String applyExtension(String name, String mime) {
    if (mime == null || mime.isEmpty() || "application/octet-stream".equals(mime)) return name;
    String ext = extForMime(mime);
    if (ext == null) return name;
    int dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length() - 1) {
      String fromName = mimeFromPath(name);
      if (fromName.equalsIgnoreCase(mime)) return name;
    }
    return name + "." + ext;
  }

  private static String normalizeRelativePath(Kind kind, String raw, GuestUri uri, GuestFiles storage) {
    String rel = raw;
    if (rel == null || rel.isBlank()) {
      rel = kind.folder + "/";
    } else {
      rel = rel.replace('\\', '/').replaceAll("/+", "/");
      while (rel.startsWith("/")) rel = rel.substring(1);
      if (!rel.endsWith("/")) rel = rel + "/";
      if (rel.contains("..")) throw new Vm.Thrown(new IllegalArgumentException("Invalid relative_path " + raw));
    }
    int slash = rel.indexOf('/');
    String primary = slash < 0 ? rel : rel.substring(0, slash);
    String canonicalPrimary = null;
    for (String allowed : kind.folders) {
      if (allowed.equalsIgnoreCase(primary)) {
        canonicalPrimary = allowed;
        break;
      }
    }
    if (canonicalPrimary == null) {
      throw new Vm.Thrown(new IllegalArgumentException(
          "Primary directory " + primary + " not allowed for " + uri.text() + "; allowed directories are " + kind.folders));
    }
    String canonicalRel = canonicalPrimary + rel.substring(primary.length());
    return storage.resolveRelativeCase(canonicalRel);
  }

  private static String diskName(String displayName, int isPending, int isTrashed, Long dateExpires) {
    long exp = dateExpires != null ? dateExpires : (System.currentTimeMillis() / 1000L + PENDING_SECONDS);
    if (isPending != 0) return ".pending-" + exp + "-" + displayName;
    if (isTrashed != 0) return ".trashed-" + exp + "-" + displayName;
    return displayName;
  }

  private static String diskPath(String relativePath, String displayName, int isPending, int isTrashed, Long dateExpires) {
    return EXTERNAL + "/" + relativePath + diskName(displayName, isPending, isTrashed, dateExpires);
  }

  private boolean nameTaken(String relativePath, String candidateDisplay, Row self) {
    String lowerRel = relativePath.toLowerCase(Locale.ROOT);
    String lowerCand = candidateDisplay.toLowerCase(Locale.ROOT);
    for (Row r : rows.values()) {
      if (r == self) continue;
      if (r.relativePath.toLowerCase(Locale.ROOT).equals(lowerRel)
          && r.displayName.toLowerCase(Locale.ROOT).equals(lowerCand)) {
        return true;
      }
    }
    String fullLower = (EXTERNAL + "/" + relativePath + candidateDisplay).toLowerCase(Locale.ROOT);
    for (GuestFiles.Entry e : vm.storage.sharedFilesIncludingHidden()) {
      if (self != null && self.data.equalsIgnoreCase(e.path())) continue;
      if (e.path().toLowerCase(Locale.ROOT).equals(fullLower)) return true;
    }
    return false;
  }

  private String uniqueName(String relativePath, String desired, Row self) {
    if (!nameTaken(relativePath, desired, self)) return desired;
    int dot = desired.lastIndexOf('.');
    String stem = dot > 0 ? desired.substring(0, dot) : desired;
    String ext = dot > 0 ? desired.substring(dot) : "";
    for (int i = 1; i < 10_000; i++) {
      String cand = stem + " (" + i + ")" + ext;
      if (!nameTaken(relativePath, cand, self)) return cand;
    }
    return stem + " (" + System.nanoTime() + ")" + ext;
  }

  private static void updateFolderFields(Row r) {
    String folder = r.data.substring(0, r.data.lastIndexOf('/'));
    r.bucketId = Integer.toString(folder.toLowerCase(Locale.ROOT).hashCode());
    r.bucketDisplayName = folder.substring(folder.lastIndexOf('/') + 1);
    r.isDownload = r.relativePath.toLowerCase(Locale.ROOT).startsWith("download/") ? 1 : 0;
  }

  private boolean canSee(Row r) {
    String pkg = vm.framework.context.pkg;
    if (r.ownerPackageName != null && r.ownerPackageName.equals(pkg)) return true;
    return allowed(vm.framework.context, r.mediaType);
  }

  private boolean canMutate(Row r) {
    String pkg = vm.framework.context.pkg;
    if (r.ownerPackageName != null && r.ownerPackageName.equals(pkg)) return true;
    return vm.framework.context.permission(AndroidContext.MANAGE_FILES) == 0;
  }

  private static boolean allowed(AndroidContext context, int type) {
    return context.permission(AndroidContext.MANAGE_FILES) == 0
        || context.permission("android.permission.READ_EXTERNAL_STORAGE") == 0
        || (type >= 1 && type <= 3 && context.permission("android.permission.READ_MEDIA_" + switch (type) {
          case 1 -> "IMAGES";
          case 2 -> "AUDIO";
          default -> "VIDEO";
        }) == 0);
  }

  // ---- Sync & metadata probing

  private synchronized void sync() {
    List<GuestFiles.Entry> disk = vm.storage.sharedFilesIncludingHidden();
    // Deduplicate case-insensitively on shared storage (as Android's case-insensitive FUSE filesystem does).
    Map<String, GuestFiles.Entry> byLower = new LinkedHashMap<>();
    for (GuestFiles.Entry e : disk) {
      byLower.put(e.path().toLowerCase(Locale.ROOT), e);
    }

    Set<String> matchedKeys = new HashSet<>();
    List<Long> toRemove = new ArrayList<>();
    for (Row r : rows.values()) {
      String lower = r.data.toLowerCase(Locale.ROOT);
      GuestFiles.Entry entry = byLower.get(lower);
      if (entry != null) {
        matchedKeys.add(lower);
        r.createdOnDisk = true;
        applyDiskEntry(r, entry);
      } else if (r.createdOnDisk) {
        toRemove.add(r.id);
      }
    }
    for (Long id : toRemove) rows.remove(id);

    for (Map.Entry<String, GuestFiles.Entry> me : byLower.entrySet()) {
      if (matchedKeys.contains(me.getKey())) continue;
      registerDiskEntry(me.getValue());
    }
  }

  private static Long parseExpiry(String raw) {
    try { return Long.parseLong(raw); }
    catch (NumberFormatException e) { return null; }
  }

  private void applyDiskEntry(Row r, GuestFiles.Entry entry) {
    if (!r.data.equals(entry.path())) {
      r.data = entry.path();
      String fileName = r.data.substring(r.data.lastIndexOf('/') + 1);
      Matcher pm = PENDING_NAME.matcher(fileName);
      Matcher tm = TRASHED_NAME.matcher(fileName);
      Long exp;
      if (pm.matches() && (exp = parseExpiry(pm.group(1))) != null) {
        r.isPending = 1;
        r.isTrashed = 0;
        r.dateExpires = exp;
        r.displayName = pm.group(2);
      } else if (tm.matches() && (exp = parseExpiry(tm.group(1))) != null) {
        r.isTrashed = 1;
        r.isPending = 0;
        r.dateExpires = exp;
        r.displayName = tm.group(2);
      } else {
        r.isPending = 0;
        r.isTrashed = 0;
        r.dateExpires = null;
        r.displayName = fileName;
      }
      r.title = titleFromName(r.displayName);
      String folder = r.data.substring(0, r.data.lastIndexOf('/'));
      r.relativePath = (folder + "/").substring((EXTERNAL + "/").length());
      updateFolderFields(r);
    }
    if (vm.storage.getAttr(r.data, PUSHED) != null) r.ownerPackageName = null;
    if (r.seenSize != entry.size() || r.seenModified != entry.modified()) {
      r.size = entry.size();
      r.dateModified = entry.modified() / 1000L;
      r.seenSize = entry.size();
      r.seenModified = entry.modified();
      probeMetadata(r);
    }
  }

  private Row registerDiskEntry(GuestFiles.Entry entry) {
    String path = entry.path();
    Row r = new Row(nextId++);
    r.data = path;
    String folder = path.substring(0, path.lastIndexOf('/'));
    r.relativePath = (folder + "/").substring((EXTERNAL + "/").length());
    String fileName = path.substring(folder.length() + 1);
    Matcher pm = PENDING_NAME.matcher(fileName);
    Matcher tm = TRASHED_NAME.matcher(fileName);
    Long exp;
    if (pm.matches() && (exp = parseExpiry(pm.group(1))) != null) {
      r.isPending = 1;
      r.dateExpires = exp;
      r.displayName = pm.group(2);
    } else if (tm.matches() && (exp = parseExpiry(tm.group(1))) != null) {
      r.isTrashed = 1;
      r.dateExpires = exp;
      r.displayName = tm.group(2);
    } else {
      r.displayName = fileName;
    }
    r.title = titleFromName(r.displayName);
    r.mimeType = mimeFromPath(r.displayName);
    r.mediaType = mediaTypeForMime(r.mimeType);
    r.size = entry.size();
    long sec = entry.modified() / 1000L;
    r.dateAdded = sec;
    r.dateModified = sec;
    r.dateTaken = entry.modified();
    r.ownerPackageName = vm.storage.getAttr(path, PUSHED) != null ? null : vm.framework.context.pkg;
    r.generationAdded = r.generationModified = ++gen;
    r.createdOnDisk = true;
    r.seenSize = entry.size();
    r.seenModified = entry.modified();
    updateFolderFields(r);
    probeMetadata(r);
    rows.put(r.id, r);
    return r;
  }

  private void probeMetadata(Row r) {
    r.width = r.height = r.orientation = null;
    r.duration = null;
    if (r.size <= 0) return;
    try {
      if (r.mediaType == 1) {
        byte[] bytes = vm.storage.readBytes(r.data);
        BufferedImage img = ImageIO.read(new ByteArrayInputStream(bytes));
        if (img != null) {
          r.width = img.getWidth();
          r.height = img.getHeight();
          r.orientation = 0;
        }
      } else if (r.mediaType == 2 || r.mediaType == 3) {
        byte[] bytes = vm.storage.readBytes(r.data);
        ContainerReader reader = new ContainerReader(new ContainerReader.Input() {
          @Override public long length() { return bytes.length; }
          @Override public int read(long pos, byte[] out, int off, int len) {
            if (pos < 0 || pos >= bytes.length) return -1;
            int n = (int) Math.min(len, bytes.length - pos);
            System.arraycopy(bytes, (int) pos, out, off, n);
            return n;
          }
        });
        String dur = reader.metadata(9);
        if (dur != null) r.duration = Long.parseLong(dur);
        String w = reader.metadata(18), h = reader.metadata(19), rot = reader.metadata(24);
        if (w != null && h != null) {
          r.width = Integer.parseInt(w);
          r.height = Integer.parseInt(h);
          r.orientation = rot != null ? Integer.parseInt(rot) : 0;
        }
      }
    } catch (Throwable ignored) {
      // Broken or unsupported media is still listed cleanly without holding up MediaStore.
    }
  }

  private void notifyUri(Obj itemUri) {
    vm.framework.context.content.notifyFromRemote(vm, itemUri, 0);
  }

  private static Obj uriFor(String volume, Kind kind, long id) {
    return GuestUri.parse("content://media/" + volume + "/" + kind.pathPart + "/" + id);
  }

  private Row findItem(Target target) {
    if (target.isInternal()) return null;
    sync();
    Row r = rows.get(target.id());
    if (r == null || !target.kind().matches(r)) return null;
    return r;
  }

  // ---- Provider entry points

  static String type(Vm vm, GuestUri uri) {
    Target target = parseTarget(uri, true);
    if (!target.isItem()) return target.kind().dirType;
    GuestMedia m = of(vm);
    synchronized (m) {
      Row r = m.findItem(target);
      return r == null ? null : r.mimeType;
    }
  }

  static String path(Vm vm, GuestUri uri) {
    Target target = parseTarget(uri, false);
    if (!target.isItem() || target.isInternal()) return null;
    GuestMedia m = of(vm);
    synchronized (m) {
      Row r = m.findItem(target);
      if (r == null || !r.createdOnDisk) return null;
      if (!m.canSee(r)) throw new Vm.Thrown(new SecurityException("no access to " + uri.text()));
      return r.data;
    }
  }

  static Obj openAsset(Vm vm, GuestUri uri, String mode) {
    Target target = parseTarget(uri, false);
    if (!target.isItem() || target.isInternal())
      throw new Vm.Thrown(new FileNotFoundException("No media item at " + uri.text()));
    int flags = Descriptors.parse(mode);
    boolean writable = (flags & Descriptors.WRITE) != 0;
    GuestMedia m = of(vm);
    Row row;
    String filePath;
    synchronized (m) {
      row = m.findItem(target);
      if (row == null) throw new Vm.Thrown(new FileNotFoundException("No media item at " + uri.text()));
      if (writable) {
        if (!m.canMutate(row)) throw new Vm.Thrown(new SecurityException("Cannot write " + uri.text()));
        String dir = row.data.substring(0, row.data.lastIndexOf('/'));
        vm.storage.ensureDirs(dir);
        flags |= Descriptors.CREATE;
        row.createdOnDisk = true;
      } else {
        if (!row.createdOnDisk || !vm.storage.present(row.data))
          throw new Vm.Thrown(new FileNotFoundException("No file for " + uri.text()));
        if (!m.canSee(row)) throw new Vm.Thrown(new SecurityException("no access to " + uri.text()));
      }
      filePath = row.data;
    }
    Obj pfd = Descriptors.open(vm, vm.storage.file(filePath), flags);
    if (writable) {
      final Row targetRow = row;
      final Obj notifyTarget = uriFor(target.volume(), target.kind(), targetRow.id);
      Descriptors.onClose(pfd, () -> m.onFileWritten(targetRow, notifyTarget));
    }
    long len = -1;
    if (!writable) {
      GuestFiles.Entry e = vm.storage.status(filePath, null);
      if (e != null) len = e.size();
    }
    return Descriptors.asset(pfd, 0, len);
  }

  private void onFileWritten(Row row, Obj itemUri) {
    synchronized (this) {
      GuestFiles.Entry entry = vm.storage.status(row.data, null);
      if (entry != null) {
        row.createdOnDisk = true;
        row.seenSize = -1; // force rescan
        applyDiskEntry(row, entry);
        row.generationModified = ++gen;
      }
    }
    notifyUri(itemUri);
  }

  static Obj insert(Vm vm, Object[] a) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(a[0], "uri"));
    Target target = parseTarget(uri, true);
    if (target.isItem() || target.isInternal())
      throw new Vm.Thrown(new IllegalArgumentException("Cannot insert into " + uri.text()));
    Map<String, Object> cv = a.length > 1 && a[1] != null ? GuestValues.of(a[1]).map() : Map.of();
    GuestMedia m = of(vm);
    Obj createdUri;
    synchronized (m) {
      m.sync();
      String rawMime = cv.get("mime_type") != null ? cv.get("mime_type").toString() : null;
      String rawName = cv.get("_display_name") != null ? cv.get("_display_name").toString() : null;
      String rawRel = cv.get("relative_path") != null ? cv.get("relative_path").toString() : null;

      String mime = rawMime;
      if (mime == null) {
        if (rawName != null && rawName.contains(".")) mime = mimeFromPath(rawName);
        else if (target.kind().defaultMime != null) mime = target.kind().defaultMime;
        else mime = "application/octet-stream";
      }
      if (target.kind().type != null && !mime.toLowerCase(Locale.ROOT).startsWith(target.kind().type + "/")) {
        throw new Vm.Thrown(new IllegalArgumentException(
            "Invalid MIME type " + mime + " for " + uri.text() + "; expected MIME type under " + target.kind().type + "/*"));
      }

      String rel = normalizeRelativePath(target.kind(), rawRel, uri, vm.storage);
      String cleanName = sanitizeName(rawName);
      String withExt = applyExtension(cleanName, rawMime);
      String displayName = m.uniqueName(rel, withExt, null);

      int isPending = intValue(cv.get("is_pending"), 0) != 0 ? 1 : 0;
      int isTrashed = intValue(cv.get("is_trashed"), 0) != 0 ? 1 : 0;
      int isFav = intValue(cv.get("is_favorite"), 0) != 0 ? 1 : 0;
      long nowMs = System.currentTimeMillis();
      long nowSec = nowMs / 1000L;
      Long dateExpires = isPending != 0 ? Long.valueOf(nowSec + PENDING_SECONDS)
          : isTrashed != 0 ? Long.valueOf(nowSec + TRASHED_SECONDS) : null;

      Row r = new Row(m.nextId++);
      r.displayName = displayName;
      r.relativePath = rel;
      r.data = diskPath(rel, displayName, isPending, isTrashed, dateExpires);
      r.title = cv.get("title") != null ? cv.get("title").toString() : titleFromName(displayName);
      r.mimeType = mime;
      r.mediaType = mediaTypeForMime(mime);
      r.dateAdded = nowSec;
      r.dateModified = nowSec;
      r.dateTaken = nowMs;
      r.dateExpires = dateExpires;
      r.isPending = isPending;
      r.isTrashed = isTrashed;
      r.isFavorite = isFav;
      r.ownerPackageName = vm.framework.context.pkg;
      r.generationAdded = r.generationModified = ++m.gen;
      updateFolderFields(r);
      m.rows.put(r.id, r);
      createdUri = uriFor(target.volume(), target.kind(), r.id);
    }
    m.notifyUri(createdUri);
    return createdUri;
  }

  static int update(Vm vm, Object[] a) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(a[0], "uri"));
    Target target = parseTarget(uri, false);
    Map<String, Object> cv = a.length > 1 && a[1] != null ? GuestValues.of(a[1]).map() : Map.of();
    String selection = null;
    String[] bind = null;
    int matchPending = 0, matchTrashed = 0;
    if (a.length == 3 && a[2] instanceof Obj extras) {
      Map<String, Object> opts = Extras.values(extras);
      selection = (String) opts.get(ARG + "sql-selection");
      bind = (String[]) opts.get(ARG + "sql-selection-args");
      matchPending = intValue(opts.get("android:query-arg-match-pending"), 0);
      matchTrashed = intValue(opts.get("android:query-arg-match-trashed"), 0);
    } else if (a.length >= 4) {
      selection = (String) a[2];
      bind = (String[]) a[3];
    }
    if (target.isInternal()) return 0;

    GuestMedia m = of(vm);
    List<Obj> changed = new ArrayList<>();
    synchronized (m) {
      List<Row> matches = m.selectRows(target, selection, bind, matchPending, matchTrashed, false);
      if (target.id() < 0) {
        matches = matches.stream().filter(m::canMutate).toList();
      } else {
        for (Row r : matches) {
          if (!m.canMutate(r)) throw new Vm.Thrown(new SecurityException("Cannot update " + uri.text()));
        }
      }
      for (Row r : matches) {
        String oldData = r.data;
        String newRel = r.relativePath;
        String newDisplay = r.displayName;
        int newPending = r.isPending;
        int newTrashed = r.isTrashed;
        Long newExpires = r.dateExpires;

        if (cv.containsKey("relative_path")) {
          newRel = normalizeRelativePath(target.kind(), cv.get("relative_path") == null ? null : cv.get("relative_path").toString(), uri, vm.storage);
        }
        if (cv.containsKey("_display_name") && cv.get("_display_name") != null) {
          String rawName = sanitizeName(cv.get("_display_name").toString());
          newDisplay = m.uniqueName(newRel, rawName, r);
        } else if (!newRel.equalsIgnoreCase(r.relativePath)) {
          newDisplay = m.uniqueName(newRel, r.displayName, r);
        }
        if (cv.containsKey("is_pending")) {
          newPending = intValue(cv.get("is_pending"), 0) != 0 ? 1 : 0;
          if (newPending != 0) newExpires = System.currentTimeMillis() / 1000L + PENDING_SECONDS;
          else if (newTrashed == 0) newExpires = null;
        }
        if (cv.containsKey("is_trashed")) {
          newTrashed = intValue(cv.get("is_trashed"), 0) != 0 ? 1 : 0;
          if (newTrashed != 0) newExpires = System.currentTimeMillis() / 1000L + TRASHED_SECONDS;
          else if (newPending == 0) newExpires = null;
        }
        if (cv.containsKey("is_favorite")) r.isFavorite = intValue(cv.get("is_favorite"), 0) != 0 ? 1 : 0;
        if (cv.containsKey("mime_type") && cv.get("mime_type") != null) {
          r.mimeType = cv.get("mime_type").toString();
          r.mediaType = mediaTypeForMime(r.mimeType);
        }

        String newData = diskPath(newRel, newDisplay, newPending, newTrashed, newExpires);
        if (!oldData.equals(newData) && r.createdOnDisk && vm.storage.present(oldData)) {
          vm.storage.ensureDirs(newData.substring(0, newData.lastIndexOf('/')));
          vm.storage.move(oldData, newData);
        }
        r.data = newData;
        r.relativePath = newRel;
        r.displayName = newDisplay;
        r.title = cv.containsKey("title") && cv.get("title") != null ? cv.get("title").toString() : titleFromName(newDisplay);
        r.isPending = newPending;
        r.isTrashed = newTrashed;
        r.dateExpires = newExpires;
        updateFolderFields(r);
        if (r.createdOnDisk) {
          GuestFiles.Entry entry = vm.storage.status(r.data, null);
          if (entry != null) {
            r.seenSize = -1;
            m.applyDiskEntry(r, entry);
          }
        }
        r.generationModified = ++m.gen;
        changed.add(uriFor(target.volume(), target.kind(), r.id));
      }
    }
    for (Obj u : changed) m.notifyUri(u);
    return changed.size();
  }

  static int delete(Vm vm, Object[] a) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(a[0], "uri"));
    Target target = parseTarget(uri, false);
    String selection = null;
    String[] bind = null;
    int matchPending = 0, matchTrashed = 0;
    if (a.length == 2 && a[1] instanceof Obj extras) {
      Map<String, Object> opts = Extras.values(extras);
      selection = (String) opts.get(ARG + "sql-selection");
      bind = (String[]) opts.get(ARG + "sql-selection-args");
      matchPending = intValue(opts.get("android:query-arg-match-pending"), 0);
      matchTrashed = intValue(opts.get("android:query-arg-match-trashed"), 0);
    } else if (a.length >= 3) {
      selection = (String) a[1];
      bind = (String[]) a[2];
    }
    if (target.isInternal()) return 0;

    GuestMedia m = of(vm);
    List<Obj> removed = new ArrayList<>();
    synchronized (m) {
      List<Row> matches = m.selectRows(target, selection, bind, matchPending, matchTrashed, false);
      if (target.id() < 0) {
        matches = matches.stream().filter(m::canMutate).toList();
      } else {
        for (Row r : matches) {
          if (!m.canMutate(r)) throw new Vm.Thrown(new SecurityException("Cannot delete " + uri.text()));
        }
      }
      for (Row r : matches) {
        if (r.createdOnDisk && vm.storage.present(r.data)) vm.storage.removeFile(r.data);
        m.rows.remove(r.id);
        m.gen++;
        removed.add(uriFor(target.volume(), target.kind(), r.id));
      }
    }
    for (Obj u : removed) m.notifyUri(u);
    return removed.size();
  }

  static Obj call(Vm vm, String method, String arg, Obj extras) {
    if ("scan_file".equals(method) && arg != null) {
      GuestMedia m = of(vm);
      Obj foundUri = null;
      synchronized (m) {
        m.sync();
        String targetPath = arg;
        if (targetPath.startsWith("/sdcard/")) targetPath = EXTERNAL + targetPath.substring("/sdcard".length());
        for (Row r : m.rows.values()) {
          if (r.data.equalsIgnoreCase(targetPath)) {
            Kind k = switch (r.mediaType) {
              case 1 -> Kind.IMAGES;
              case 2 -> Kind.AUDIO;
              case 3 -> Kind.VIDEO;
              default -> Kind.FILES;
            };
            foundUri = uriFor("external", k, r.id);
            break;
          }
        }
      }
      Extras bundle = new Extras();
      if (foundUri != null) bundle.values.put("android.intent.extra.STREAM", foundUri);
      return Extras.peer(bundle);
    }
    return Extras.peer(new Extras());
  }

  /** Collections made from a scan's tags or by the user, which nothing here fills. */
  private static final java.util.regex.Pattern UNFILLED = java.util.regex.Pattern.compile(
      "/(?:external|external_primary|internal)/(?:audio/(?:albums|albumart|artists|genres|playlists|media/[0-9]+/genres)|(?:images|video)/thumbnails)(?:/.*)?");

  static Obj query(Vm vm, Object[] a) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(a[0], "uri"));
    if (uri.path() != null && UNFILLED.matcher(uri.path()).matches())
      return Cursors.of(a[1] == null ? new String[] {"_id"} : ((String[]) a[1]).clone(), List.of());
    Target target = parseTarget(uri, true);

    String[] columns = a[1] == null ? COLUMNS : (String[]) a[1];
    Map<String, Object> options = (a.length == 4 || (a.length == 3 && a[2] instanceof Obj))
        ? (a[2] instanceof Obj o ? Extras.values(o) : Map.of()) : Map.of();
    boolean bundleMode = a.length == 4 || (a.length == 3 && a[2] instanceof Obj);
    String selection = (String) (bundleMode ? options.get(ARG + "sql-selection") : a[2]);
    String[] bind = (String[]) (bundleMode ? options.get(ARG + "sql-selection-args") : a[3]);
    String order = (String) (bundleMode ? options.get(ARG + "sql-sort-order") : a[4]);
    int limit = intValue(options.get(ARG + "limit"), -1);
    int offset = Math.max(0, intValue(options.get(ARG + "offset"), 0));
    int matchPending = intValue(options.get("android:query-arg-match-pending"), 0);
    int matchTrashed = intValue(options.get("android:query-arg-match-trashed"), 0);
    if (options.get(ARG + "sort-columns") instanceof String[] sort) {
      String direction = Integer.valueOf(1).equals(options.get(ARG + "sort-direction")) ? " DESC" : " ASC";
      StringJoiner terms = new StringJoiner(", ");
      for (String name : sort) terms.add(name + direction);
      order = terms.toString();
    }
    if (order != null && order.toUpperCase(Locale.ROOT).matches("(?s).*\\bLIMIT\\b.*")) {
      throw new Vm.Thrown(new IllegalArgumentException("Abusive LIMIT clause in sortOrder: " + order));
    }

    int[] indices = Arrays.stream(columns).mapToInt(GuestMedia::index).toArray();
    List<Object[]> matchedRows = new ArrayList<>();
    if (!target.isInternal()) {
      GuestMedia m = of(vm);
      synchronized (m) {
        for (Row r : m.selectRows(target, selection, bind, matchPending, matchTrashed, true)) {
          matchedRows.add(r.values());
        }
      }
    }

    if (order != null && !order.isBlank()) {
      Comparator<Object[]> compare = (x, y) -> 0;
      for (String term : order.split(",")) {
        String[] words = term.strip().split("\\s+");
        int col = index(words[0]);
        Comparator<Object[]> part = Comparator.comparing(r -> r[col], Comparator.nullsFirst((x, y) ->
            x instanceof Number na && y instanceof Number nb ? Long.compare(na.longValue(), nb.longValue())
                : x.toString().compareTo(y.toString())));
        int n = 1;
        if (n < words.length && words[n].equalsIgnoreCase("DESC")) { part = part.reversed(); n++; }
        else if (n < words.length && words[n].equalsIgnoreCase("ASC")) n++;
        if (n != words.length) throw new Vm.Thrown(new IllegalArgumentException("media ordering " + term));
        compare = compare.thenComparing(part);
      }
      matchedRows.sort(compare);
    }

    List<Object[]> projected = new ArrayList<>();
    for (int i = offset; i < matchedRows.size() && (limit < 0 || projected.size() < limit); i++) {
      Object[] values = new Object[indices.length];
      for (int j = 0; j < values.length; j++) values[j] = matchedRows.get(i)[indices[j]];
      projected.add(values);
    }
    return Cursors.of(columns.clone(), projected);
  }

  private List<Row> selectRows(Target target, String selection, String[] bind, int matchPending, int matchTrashed, boolean checkRead) {
    sync();
    List<Row> candidates = new ArrayList<>();
    for (Row r : rows.values()) {
      if (target.isItem() && r.id != target.id()) continue;
      if (!target.kind().matches(r)) continue;
      if ((checkRead || !target.isItem()) && !canSee(r)) continue;
      if (!target.isItem()) {
        if (!matchesState(r.isPending, matchPending)) continue;
        if (!matchesState(r.isTrashed, matchTrashed)) continue;
      }
      candidates.add(r);
    }
    if (candidates.isEmpty() || selection == null || selection.isBlank()) return candidates;
    List<Object[]> raw = new ArrayList<>(candidates.size());
    for (Row r : candidates) raw.add(r.values());
    List<Object[]> filtered = filter(raw, selection, bind);
    Set<Long> keep = new HashSet<>();
    for (Object[] row : filtered) keep.add(((Number) row[0]).longValue());
    List<Row> out = new ArrayList<>(keep.size());
    for (Row r : candidates) if (keep.contains(r.id)) out.add(r);
    return out;
  }

  private static boolean matchesState(int flag, int mode) {
    return switch (mode) {
      case 1 -> true; // MATCH_INCLUDE
      case 3 -> flag != 0; // MATCH_ONLY
      default -> flag == 0; // MATCH_DEFAULT (0) or MATCH_EXCLUDE (2)
    };
  }

  private static int intValue(Object o, int fallback) {
    if (o instanceof Number n) return n.intValue();
    if (o instanceof Boolean b) return b ? 1 : 0;
    if (o instanceof CharSequence s) {
      try { return Integer.parseInt(s.toString()); } catch (NumberFormatException ignored) {}
    }
    return fallback;
  }

  private static int index(String name) {
    for (int i = 0; i < COLUMNS.length; i++) if (COLUMNS[i].equalsIgnoreCase(name)) return i;
    throw new Vm.Thrown(new IllegalArgumentException("unknown media column " + name));
  }

  private static List<Object[]> filter(List<Object[]> rows, String selection, String[] args) {
    try (var db = Database.connect()) {
      StringJoiner schema = new StringJoiner(", ");
      for (String column : COLUMNS) schema.add(column + switch (column) {
        case "_data", "_display_name", "mime_type", "title", "bucket_id", "bucket_display_name",
             "relative_path", "owner_package_name", "volume_name" -> " TEXT";
        default -> " INTEGER";
      });
      db.run("CREATE TABLE files (" + schema + ")");
      String insert = "INSERT INTO files VALUES (" + String.join(",", Collections.nCopies(COLUMNS.length, "?")) + ")";
      for (Object[] row : rows) db.run(insert, row);
      return new ArrayList<>(db.run("SELECT * FROM files WHERE (" + selection + ")",
          args == null ? new Object[0] : args).rows());
    } catch (Database.Error e) {
      throw new Vm.Thrown(new IllegalArgumentException(e.getMessage()));
    }
  }
}
