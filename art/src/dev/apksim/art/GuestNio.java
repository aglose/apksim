package dev.apksim.art;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.nio.channels.FileChannel;
import java.nio.channels.SeekableByteChannel;
import java.nio.file.*;
import java.nio.file.attribute.*;
import java.nio.file.spi.FileSystemProvider;
import java.util.*;

/**
 * java.nio.file over the guest's own files. The library's Files, FileChannel and streams all go through the file
 * system of the Path they are given, so a guest that can only get these paths cannot reach the host's.
 */
final class GuestNio extends FileSystem {
  private final Vm vm;
  private final Provider provider = new Provider();

  GuestNio(Vm vm) { this.vm = vm; }

  Path path(String name) {
    String clean = name.replaceAll("/+", "/");
    return new GuestPath(clean.length() > 1 && clean.endsWith("/") ? clean.substring(0, clean.length() - 1) : clean);
  }

  @Override public FileSystemProvider provider() { return provider; }
  @Override public void close() { throw new UnsupportedOperationException("the default file system cannot be closed"); }
  @Override public boolean isOpen() { return true; }
  @Override public boolean isReadOnly() { return false; }
  @Override public String getSeparator() { return "/"; }
  @Override public Iterable<Path> getRootDirectories() { return List.of(path("/")); }
  @Override public Iterable<FileStore> getFileStores() { throw new UnsupportedOperationException("FileSystem.getFileStores"); }
  @Override public Set<String> supportedFileAttributeViews() { return Set.of("basic"); }
  @Override public Path getPath(String first, String... more) {
    StringJoiner all = new StringJoiner("/");
    if (!first.isEmpty()) all.add(first);
    for (String m : more) if (!m.isEmpty()) all.add(m);
    return path(all.toString());
  }
  @Override public PathMatcher getPathMatcher(String pattern) {
    int colon = pattern.indexOf(':');
    if (colon <= 0) throw new IllegalArgumentException(pattern);
    String rest = pattern.substring(colon + 1);
    var regex = java.util.regex.Pattern.compile(switch (pattern.substring(0, colon).toLowerCase(Locale.ROOT)) {
      case "glob" -> glob(rest);
      case "regex" -> rest;
      default -> throw new IllegalArgumentException("syntax of " + pattern);
    });
    return p -> regex.matcher(p.toString()).matches();
  }
  @Override public UserPrincipalLookupService getUserPrincipalLookupService() { throw new UnsupportedOperationException("FileSystem.getUserPrincipalLookupService"); }
  @Override public WatchService newWatchService() { return new GuestWatch(vm); }

  private static String glob(String g) {
    StringBuilder out = new StringBuilder();
    int depth = 0;
    for (int i = 0; i < g.length(); i++) {
      char c = g.charAt(i);
      switch (c) {
        case '*' -> {
          boolean deep = i + 1 < g.length() && g.charAt(i + 1) == '*';
          out.append(deep ? ".*" : "[^/]*");
          if (deep) i++;
        }
        case '?' -> out.append("[^/]");
        case '{' -> { depth++; out.append("(?:"); }
        case '}' -> { depth--; out.append(')'); }
        case ',' -> out.append(depth > 0 ? "|" : ",");
        case '[' -> {
          int end = g.indexOf(']', i + 2);
          if (end < 0) throw new java.util.regex.PatternSyntaxException("Missing ']'", g, i);
          String set = g.substring(i + 1, end).replace("\\", "\\\\").replace("[", "\\[").replace("&&", "\\&&");
          out.append("(?!/)[").append(set.startsWith("!") ? "^" + set.substring(1) : set.startsWith("^") ? "\\" + set : set).append(']');
          i = end;
        }
        case '\\' -> {
          if (++i == g.length()) throw new java.util.regex.PatternSyntaxException("No character to escape", g, i - 1);
          out.append(java.util.regex.Pattern.quote(g.substring(i, i + 1)));
        }
        default -> out.append(java.util.regex.Pattern.quote(String.valueOf(c)));
      }
    }
    if (depth != 0) throw new java.util.regex.PatternSyntaxException("Missing '}'", g, g.length() - 1);
    return out.toString();
  }

  final class GuestPath implements Path {
    private final String text;
    GuestPath(String text) {
      if (text.indexOf(0) >= 0) throw new InvalidPathException(text, "Nul character not allowed");
      this.text = text;
    }
    private String[] names() {
      String rest = isAbsolute() ? text.substring(1) : text;
      return rest.isEmpty() ? isAbsolute() ? new String[0] : new String[]{""} : rest.split("/");
    }
    private Path of(boolean absolute, Collection<String> names) { return new GuestPath((absolute ? "/" : "") + String.join("/", names)); }

    @Override public FileSystem getFileSystem() { return GuestNio.this; }
    @Override public boolean isAbsolute() { return text.startsWith("/"); }
    @Override public Path getRoot() { return isAbsolute() ? path("/") : null; }
    @Override public Path getFileName() { String[] n = names(); return n.length == 0 ? null : new GuestPath(n[n.length - 1]); }
    @Override public Path getParent() {
      int slash = text.lastIndexOf('/');
      return slash < 0 || text.length() == 1 ? null : new GuestPath(slash == 0 ? "/" : text.substring(0, slash));
    }
    @Override public int getNameCount() { return names().length; }
    @Override public Path getName(int index) {
      String[] n = names();
      if (index < 0 || index >= n.length) throw new IllegalArgumentException();
      return new GuestPath(n[index]);
    }
    @Override public Path subpath(int from, int to) {
      String[] n = names();
      if (from < 0 || to > n.length || from >= to) throw new IllegalArgumentException();
      return of(false, Arrays.asList(n).subList(from, to));
    }
    @Override public boolean startsWith(Path other) {
      if (!(other instanceof GuestPath o) || o.isAbsolute() != isAbsolute()) return false;
      List<String> a = Arrays.asList(names()), b = Arrays.asList(o.names());
      return b.size() <= a.size() && a.subList(0, b.size()).equals(b) && (!o.text.isEmpty() || text.isEmpty());
    }
    @Override public boolean endsWith(Path other) {
      if (!(other instanceof GuestPath o)) return false;
      if (o.isAbsolute()) return equals(o);
      List<String> a = Arrays.asList(names()), b = Arrays.asList(o.names());
      return b.size() <= a.size() && a.subList(a.size() - b.size(), a.size()).equals(b);
    }
    @Override public Path normalize() {
      Deque<String> out = new ArrayDeque<>();
      for (String n : names()) {
        if (n.equals(".")) continue;
        if (n.equals("..")) {
          if (!out.isEmpty() && !out.getLast().equals("..")) { out.removeLast(); continue; }
          if (isAbsolute()) continue;
        }
        out.add(n);
      }
      return of(isAbsolute(), out);
    }
    @Override public Path resolve(Path other) {
      if (other.isAbsolute() || text.isEmpty()) return other;
      return other.toString().isEmpty() ? this : path(text + "/" + other);
    }
    @Override public Path relativize(Path other) {
      if (!(other instanceof GuestPath o)) throw new ProviderMismatchException();
      if (o.isAbsolute() != isAbsolute()) throw new IllegalArgumentException("'other' is different type of Path");
      if (equals(o)) return new GuestPath("");
      if (text.isEmpty()) return o;
      String[] a = names(), b = o.text.isEmpty() ? new String[0] : o.names();
      int same = 0;
      while (same < a.length && same < b.length && a[same].equals(b[same])) same++;
      List<String> out = new ArrayList<>(Collections.nCopies(a.length - same, ".."));
      out.addAll(Arrays.asList(b).subList(same, b.length));
      return of(false, out);
    }
    @Override public URI toUri() {
      try {
        String full = toAbsolutePath().toString();
        GuestFiles.Info info = vm.storage.info(full);
        return new URI("file", null, info != null && info.folder() && !full.endsWith("/") ? full + "/" : full, null);
      } catch (java.net.URISyntaxException e) { throw new IllegalArgumentException(e); }
    }
    @Override public File toFile() { throw new UnsupportedOperationException("host File of a guest path"); } // hooked below
    @Override public Path toAbsolutePath() { return isAbsolute() ? this : path("/" + text); }
    @Override public Path toRealPath(LinkOption... options) throws IOException {
      provider.attributes(this, options);
      for (LinkOption opt : options) if (opt == LinkOption.NOFOLLOW_LINKS) return path(GuestFiles.real(text));
      return path(vm.storage.resolvePath(text));
    }
    @Override public WatchKey register(WatchService w, WatchEvent.Kind<?>[] k, WatchEvent.Modifier... m) throws IOException {
      if (!(Objects.requireNonNull(w) instanceof GuestWatch service)) throw new ProviderMismatchException();
      return service.register(this, GuestFiles.real(toAbsolutePath().toString()), k, m);
    }
    @Override public int compareTo(Path other) { return text.compareTo(((GuestPath) other).text); }
    @Override public boolean equals(Object other) { return other instanceof GuestPath o && o.getFileSystem() == getFileSystem() && o.text.equals(text); }
    @Override public int hashCode() { return text.hashCode(); }
    @Override public String toString() { return text; }
  }

  private final class Provider extends FileSystemProvider {
    private String text(Path p) {
      if (p instanceof GuestPath g && g.getFileSystem() == GuestNio.this) return g.toAbsolutePath().toString();
      if (p == null) throw new NullPointerException();
      throw new ProviderMismatchException();
    }
    private GuestFiles.Info info(Path p, LinkOption... options) {
      for (LinkOption o : options) if (o == LinkOption.NOFOLLOW_LINKS) return vm.storage.lstatInfo(text(p));
      return vm.storage.info(text(p));
    }

    @Override public String getScheme() { return "file"; }
    @Override public FileSystem newFileSystem(URI uri, Map<String, ?> env) { throw new FileSystemAlreadyExistsException(); }
    @Override public FileSystem getFileSystem(URI uri) { return GuestNio.this; }
    @Override public Path getPath(URI uri) {
      if (!"file".equalsIgnoreCase(uri.getScheme()) || uri.getPath() == null) throw new IllegalArgumentException("URI scheme is not \"file\"");
      return path(uri.getPath());
    }

    @Override public SeekableByteChannel newByteChannel(Path p, Set<? extends OpenOption> options, FileAttribute<?>... attrs) throws IOException {
      return newFileChannel(p, options, attrs);
    }
    @Override public FileChannel newFileChannel(Path p, Set<? extends OpenOption> options, FileAttribute<?>... attrs) throws IOException {
      boolean append = options.contains(StandardOpenOption.APPEND), write = append || options.contains(StandardOpenOption.WRITE);
      boolean read = options.contains(StandardOpenOption.READ) || !write;
      if (append && options.contains(StandardOpenOption.TRUNCATE_EXISTING)) throw new IllegalArgumentException("APPEND + TRUNCATE_EXISTING not allowed");
      if (options.contains(StandardOpenOption.DELETE_ON_CLOSE)) throw new UnsupportedOperationException("StandardOpenOption.DELETE_ON_CLOSE");
      String name = text(p);
      GuestFiles.Info info = info(p);
      boolean fresh = write && options.contains(StandardOpenOption.CREATE_NEW);
      if (fresh && info != null) throw new FileAlreadyExistsException(p.toString());
      if (info == null && !(fresh || write && options.contains(StandardOpenOption.CREATE))) throw new NoSuchFileException(p.toString());
      if (info != null && info.folder()) throw new FileSystemException(p.toString(), null, "Is a directory");
      if (info == null) parent(p);
      if (write && !vm.storage.mayWrite(name)) throw new AccessDeniedException(p.toString());
      return vm.storage.open(name, read, write, append, write && options.contains(StandardOpenOption.TRUNCATE_EXISTING));
    }
    private void parent(Path p) throws IOException {
      Path parent = p.toAbsolutePath().normalize().getParent();
      GuestFiles.Info info = parent == null ? null : info(parent);
      if (info == null) throw new NoSuchFileException(p.toString());
      if (!info.folder()) throw new FileSystemException(p.toString(), null, "Not a directory");
    }

    @Override public DirectoryStream<Path> newDirectoryStream(Path dir, DirectoryStream.Filter<? super Path> filter) throws IOException {
      if (!attributes(dir).isDirectory()) throw new NotDirectoryException(dir.toString());
      List<Path> found = new ArrayList<>();
      String[] names = vm.storage.children(text(dir));
      if (names == null) throw new AccessDeniedException(dir.toString());
      for (String name : names) {
        Path child = dir.resolve(new GuestPath(name));
        if (filter == null || filter.accept(child)) found.add(child);
      }
      return new DirectoryStream<>() {
        private boolean used;
        @Override public Iterator<Path> iterator() {
          if (used) throw new IllegalStateException("Iterator already obtained");
          used = true;
          return Collections.unmodifiableList(found).iterator();
        }
        @Override public void close() { used = true; }
      };
    }

    @Override public void createDirectory(Path dir, FileAttribute<?>... attrs) throws IOException {
      if (info(dir) != null) throw new FileAlreadyExistsException(dir.toString());
      parent(dir);
      if (!vm.storage.create(text(dir), true)) throw new AccessDeniedException(dir.toString());
    }
    @Override public void createSymbolicLink(Path link, Path target, FileAttribute<?>... attrs) throws IOException {
      if (info(link, LinkOption.NOFOLLOW_LINKS) != null) throw new FileAlreadyExistsException(link.toString());
      parent(link);
      if (vm.storage.symlink(target.toString(), text(link)) != 0) throw new AccessDeniedException(link.toString());
    }
    @Override public Path readSymbolicLink(Path link) throws IOException {
      String target = vm.storage.readlink(text(link));
      if (target != null) return path(target);
      if (info(link, LinkOption.NOFOLLOW_LINKS) == null) throw new NoSuchFileException(link.toString());
      throw new NotLinkException(link.toString());
    }
    @Override public void delete(Path p) throws IOException {
      BasicFileAttributes attr = attributes(p, LinkOption.NOFOLLOW_LINKS);
      boolean folder = attr.isDirectory();
      String[] names = folder ? vm.storage.children(text(p)) : null;
      if (names != null && names.length != 0) throw new DirectoryNotEmptyException(p.toString());
      if (!vm.storage.remove(text(p))) throw new AccessDeniedException(p.toString());
    }

    private boolean prepare(Path from, Path to, CopyOption[] options) throws IOException {
      attributes(from);
      if (isSameFile(from, to)) return false;
      if (info(to) != null) {
        if (!List.of(options).contains(StandardCopyOption.REPLACE_EXISTING) && !List.of(options).contains(StandardCopyOption.ATOMIC_MOVE))
          throw new FileAlreadyExistsException(to.toString());
        delete(to);
      }
      parent(to);
      return true;
    }
    @Override public void copy(Path from, Path to, CopyOption... options) throws IOException {
      if (!prepare(from, to, options)) return;
      GuestFiles.Info info = info(from);
      if (info.folder()) { createDirectory(to); return; }
      try (FileChannel in = newFileChannel(from, Set.of(StandardOpenOption.READ));
           FileChannel out = newFileChannel(to, Set.of(StandardOpenOption.WRITE, StandardOpenOption.CREATE_NEW))) {
        in.transferTo(0, info.size(), out);
      }
      if (List.of(options).contains(StandardCopyOption.COPY_ATTRIBUTES)) vm.storage.modified(text(to), info.modified());
    }
    @Override public void move(Path from, Path to, CopyOption... options) throws IOException {
      if (prepare(from, to, options) && !vm.storage.move(text(from), text(to))) throw new AccessDeniedException(from.toString());
    }

    @Override public boolean isSameFile(Path a, Path b) throws IOException {
      if (a.equals(b)) return true;
      return b instanceof GuestPath && attributes(a).fileKey().equals(info(b) == null ? null : info(b).id());
    }
    @Override public boolean isHidden(Path p) { Path name = p.getFileName(); return name != null && name.toString().startsWith("."); }
    @Override public FileStore getFileStore(Path p) { throw new UnsupportedOperationException("Files.getFileStore"); }
    @Override public void checkAccess(Path p, AccessMode... modes) throws IOException {
      BasicFileAttributes a = attributes(p);
      for (AccessMode mode : modes)
        if (mode == AccessMode.WRITE && !vm.storage.mayWrite(text(p)) || mode == AccessMode.EXECUTE && !a.isDirectory())
          throw new AccessDeniedException(p.toString());
    }

    PosixFileAttributes attributes(Path p, LinkOption... options) throws IOException {
      GuestFiles.Info info = info(p, options);
      if (info == null) throw new NoSuchFileException(p.toString());
      return new PosixFileAttributes() {
        @Override public FileTime lastModifiedTime() { return FileTime.fromMillis(info.modified()); }
        @Override public FileTime lastAccessTime() { return lastModifiedTime(); }
        @Override public FileTime creationTime() { return FileTime.fromMillis(info.created()); }
        @Override public boolean isRegularFile() { return !info.folder() && !info.symlink(); }
        @Override public boolean isDirectory() { return info.folder(); }
        @Override public boolean isSymbolicLink() { return info.symlink(); }
        @Override public boolean isOther() { return false; }
        @Override public long size() { return info.folder() ? 4096 : info.size(); }
        @Override public Object fileKey() { return info.id(); }
        @Override public UserPrincipal owner() { return () -> info.own() ? "app" : "root"; }
        @Override public GroupPrincipal group() { return () -> info.own() ? "app" : "root"; }
        @Override public Set<PosixFilePermission> permissions() {
          Set<PosixFilePermission> perms = EnumSet.noneOf(PosixFilePermission.class);
          int m = info.mode();
          if ((m & 0400) != 0) perms.add(PosixFilePermission.OWNER_READ);
          if ((m & 0200) != 0) perms.add(PosixFilePermission.OWNER_WRITE);
          if ((m & 0100) != 0) perms.add(PosixFilePermission.OWNER_EXECUTE);
          if ((m & 0040) != 0) perms.add(PosixFilePermission.GROUP_READ);
          if ((m & 0020) != 0) perms.add(PosixFilePermission.GROUP_WRITE);
          if ((m & 0010) != 0) perms.add(PosixFilePermission.GROUP_EXECUTE);
          if ((m & 0004) != 0) perms.add(PosixFilePermission.OTHERS_READ);
          if ((m & 0002) != 0) perms.add(PosixFilePermission.OTHERS_WRITE);
          if ((m & 0001) != 0) perms.add(PosixFilePermission.OTHERS_EXECUTE);
          return perms;
        }
      };
    }
    @Override public <A extends BasicFileAttributes> A readAttributes(Path p, Class<A> type, LinkOption... options) throws IOException {
      if (type != BasicFileAttributes.class && type != PosixFileAttributes.class)
        throw new UnsupportedOperationException("file attributes " + type.getName());
      return type.cast(attributes(p, options));
    }
    @Override public Map<String, Object> readAttributes(Path p, String names, LinkOption... options) throws IOException {
      BasicFileAttributes a = attributes(p, options);
      Map<String, Object> all = new LinkedHashMap<>();
      all.put("lastModifiedTime", a.lastModifiedTime());
      all.put("lastAccessTime", a.lastAccessTime());
      all.put("creationTime", a.creationTime());
      all.put("size", a.size());
      all.put("isRegularFile", a.isRegularFile());
      all.put("isDirectory", a.isDirectory());
      all.put("isSymbolicLink", a.isSymbolicLink());
      all.put("isOther", false);
      all.put("fileKey", a.fileKey());
      String list = names.startsWith("basic:") ? names.substring(6) : names;
      if (list.contains(":")) throw new UnsupportedOperationException("file attributes " + names);
      if (list.equals("*")) return all;
      Map<String, Object> out = new LinkedHashMap<>();
      for (String name : list.split(",")) {
        if (name.equals("*")) return all;
        if (!all.containsKey(name)) throw new IllegalArgumentException("'" + name + "' not recognized");
        out.put(name, all.get(name));
      }
      return out;
    }
    @Override public <V extends FileAttributeView> V getFileAttributeView(Path p, Class<V> type, LinkOption... options) {
      if (type == UserDefinedFileAttributeView.class) {
        String path = text(p);
        return type.cast(new UserDefinedFileAttributeView() {
          @Override public String name() { return "user"; }
          @Override public List<String> list() throws IOException {
            if (!vm.storage.present(path)) throw new NoSuchFileException(path);
            return vm.storage.listAttrs(path);
          }
          @Override public int size(String name) throws IOException {
            byte[] v = vm.storage.getAttr(path, name);
            if (v == null) throw new NoSuchFileException(name);
            return v.length;
          }
          @Override public int read(String name, java.nio.ByteBuffer dst) throws IOException {
            byte[] v = vm.storage.getAttr(path, name);
            if (v == null) throw new NoSuchFileException(name);
            if (dst.remaining() < v.length) throw new IOException("Buffer too small");
            dst.put(v);
            return v.length;
          }
          @Override public int write(String name, java.nio.ByteBuffer src) throws IOException {
            if (!GuestFiles.validAttr(name) || src.remaining() > GuestFiles.MAX_XATTR_VALUE)
              throw new IOException("Invalid user attribute");
            byte[] v = new byte[src.remaining()];
            src.duplicate().get(v);
            if (!vm.storage.setAttr(path, name, v)) {
              if (!vm.storage.present(path)) throw new NoSuchFileException(path);
              throw new IOException("ENOSPC");
            }
            src.position(src.limit());
            return v.length;
          }
          @Override public void delete(String name) throws IOException {
            if (!vm.storage.setAttr(path, name, null)) throw new NoSuchFileException(path);
          }
        });
      }
      if (type != BasicFileAttributeView.class && type != PosixFileAttributeView.class && type != FileOwnerAttributeView.class)
        return null; // what the API says for a view this file system lacks
      return type.cast(new PosixFileAttributeView() {
        @Override public String name() { return type == BasicFileAttributeView.class ? "basic" : type == PosixFileAttributeView.class ? "posix" : "owner"; }
        @Override public PosixFileAttributes readAttributes() throws IOException { return attributes(p, options); }
        @Override public UserPrincipal getOwner() throws IOException { return readAttributes().owner(); }
        @Override public void setOwner(UserPrincipal owner) throws IOException { denied(); }
        @Override public void setGroup(GroupPrincipal group) throws IOException { denied(); }
        private void denied() throws IOException { // only root gives files away
          attributes(p);
          throw new FileSystemException(p.toString(), null, "Operation not permitted");
        }
        @Override public void setPermissions(Set<PosixFilePermission> permissions) throws IOException {
          GuestFiles.Info info = info(p);
          if (info == null) throw new NoSuchFileException(p.toString());
          int mode = 0; // The permissions are declared from the owner's read to the others' execute, as in the mode.
          for (PosixFilePermission each : permissions) mode |= 0400 >> each.ordinal();
          if (!info.own() || !vm.storage.mode(text(p), mode)) denied();
        }
        @Override public void setTimes(FileTime modified, FileTime access, FileTime created) throws IOException {
          attributes(p);
          if (modified != null && !vm.storage.modified(text(p), modified.toMillis())) throw new AccessDeniedException(p.toString());
        }
      });
    }
    @Override public void setAttribute(Path p, String name, Object value, LinkOption... options) throws IOException {
      switch (name) {
        case "lastModifiedTime", "basic:lastModifiedTime" ->
            getFileAttributeView(p, BasicFileAttributeView.class).setTimes((FileTime) value, null, null);
        // The other times are not kept, as on file systems without them.
        case "lastAccessTime", "basic:lastAccessTime", "creationTime", "basic:creationTime" -> attributes(p);
        case "posix:permissions" -> {
          @SuppressWarnings("unchecked") Set<PosixFilePermission> permissions = (Set<PosixFilePermission>) value;
          getFileAttributeView(p, PosixFileAttributeView.class).setPermissions(permissions);
        }
        default -> throw new UnsupportedOperationException("file attribute " + name);
      }
    }
  }

  static void install(HostHooks.Table t) {
    String path = "Ljava/nio/file/Path;", strings = "(Ljava/lang/String;[Ljava/lang/String;)" + path, uri = "(Ljava/net/URI;)" + path;
    t.on("Ljava/nio/file/FileSystems;", "getDefault()Ljava/nio/file/FileSystem;", (vm, self, a) -> vm.nio);
    Core.Op get = (vm, self, a) -> vm.nio.getPath((String) Objects.requireNonNull(a[0]), a[1] == null ? new String[0] : (String[]) vm.bridge.toHost(a[1], String[].class));
    Core.Op from = (vm, self, a) -> vm.nio.provider.getPath((URI) vm.bridge.toHost(Objects.requireNonNull(a[0]), URI.class));
    t.on("Ljava/nio/file/Paths;", "get" + strings, get);
    t.on("Ljava/nio/file/Paths;", "get" + uri, from);
    t.on(path, "of" + strings, get);
    t.on(path, "of" + uri, from);
    t.on(path, "toFile()Ljava/io/File;", (vm, self, a) -> vm.storage.file(vm.bridge.toHost(self, Path.class).toString()));
    String files = "Ljava/nio/file/Files;", attrs = "[Ljava/nio/file/attribute/FileAttribute;";
    t.on(files, "createTempFile(Ljava/lang/String;Ljava/lang/String;" + attrs + ")" + path, (vm, self, a) ->
        Files.createTempFile(vm.nio.path(vm.storage.tempDir()), (String) a[0], (String) a[1]));
    t.on(files, "createTempDirectory(Ljava/lang/String;" + attrs + ")" + path, (vm, self, a) ->
        Files.createTempDirectory(vm.nio.path(vm.storage.tempDir()), (String) a[0]));
  }
}
