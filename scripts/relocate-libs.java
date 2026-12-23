import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.FileTime;
import java.security.MessageDigest;
import java.util.*;
import java.util.zip.*;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.FieldVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.JSRInlinerAdapter;
import org.objectweb.asm.commons.Remapper;

/**
 * Builds the runtime's class path, work/runtime/lib, from the jars Gradle fetched into work/lib, with the runtime's own
 * third-party libraries moved into packages of their own ("relocated", as a shading plugin does): com.google.common.X
 * becomes apksim.relocated.com.google.common.X in Guava and in every jar that calls it (Robolectric's). On a device an
 * app sees only the framework, so the Guava (or its annotations) an app brings must be the one its code gets; on one
 * flat class path the runtime's copy answered first, and an app whose R8-shrunk Guava differs failed with
 * NoSuchMethodError (testapks/library-fixture, scripts/library-fixture-check.sh). docs/internals/translator-and-caches.md
 * "The runtime's libraries" says what is relocated and what is not, and why.
 *
 * <pre>
 * java -cp "$(ls work/lib/asm*.jar | tr '\n' :)" scripts/relocate-libs.java work/lib work/runtime/lib scripts/relocate-libs.java
 * </pre>
 *
 * Every top-level jar of IN appears in OUT under its own name: rewritten when it defines or names a relocated package,
 * otherwise a hard link to the original (a copy across file systems). Class references, generic signatures, string
 * constants that name a relocated class or package (dotted or slashed: Guava loads its Finalizer by name, Bouncy Castle
 * registers every algorithm so), resource and META-INF/services entries are rewritten; a rewritten jar's module-info (on
 * a class path it means nothing, and it names the old packages) and signature are dropped. Up to date when OUT/.stamp
 * matches the inputs and this file (the third argument): then nothing is done.
 * Each jar is written beside its final name and renamed over it, so running instances keep the files they opened.
 */
public class RelocateLibs {
  static final String TO = "apksim/relocated/";

  /**
   * Packages (slashed, with a trailing slash) moved under {@link #TO}. Guava and failureaccess, the annotation jars
   * Guava and Robolectric bring, the test-parameter injector with its YAML parser (Robolectric's, built on Guava), and
   * Bouncy Castle (Robolectric's "BC" security provider; LazyBouncyCastle and KeyStores load it by its relocated name).
   */
  static final String[] FROM = {
    "com/google/common/", "com/google/thirdparty/",
    "com/google/errorprone/annotations/", "com/google/j2objc/annotations/", "org/jspecify/annotations/",
    "com/google/auto/value/",
    "com/google/testing/junit/testparameterinjector/", "org/yaml/snakeyaml/",
    "org/bouncycastle/",
  };

  /** Never rewritten: the framework names Guava only in a resource path of its own copy (android.media.internal.guava_common), and the rest of its references are annotations. */
  static boolean keep(String jar) {
    return jar.startsWith("android-all") || jar.startsWith("nativeruntime-dist");
  }

  static String mapName(String n) {
    if (n == null) return null;
    for (String f : FROM) if (n.startsWith(f)) return TO + n;
    return n;
  }

  /**
   * A string constant that starts with a relocated class or package name. Bouncy Castle registers its algorithms so:
   * whole class names, and package or class prefixes it completes at run time ("...provider.digest." + name +
   * "$Mappings"), which all start with the package. Its SupportedKeyClasses attributes hold several names split by '|';
   * each is mapped, as the JCA drops a key class it cannot load without a word.
   */
  static String mapString(String s) {
    int bar = s.indexOf('|');
    if (bar >= 0) return mapString(s.substring(0, bar)) + "|" + mapString(s.substring(bar + 1));
    for (String f : FROM) {
      if (s.startsWith(f)) return TO + s;
      String dotted = f.replace('/', '.');
      if (s.startsWith(dotted)) return TO.replace('/', '.') + s;
    }
    return s;
  }

  static final Remapper REMAPPER = new Remapper(org.objectweb.asm.Opcodes.ASM9) {
    @Override public String map(String internalName) { return mapName(internalName); }
    @Override public Object mapValue(Object value) {
      if (value instanceof String s) return mapString(s);
      return super.mapValue(value);
    }
  };

  static byte[] bytesOf(String s) { return s.getBytes(StandardCharsets.ISO_8859_1); }

  /** Classfile major version below Java 6 (50): JDK 24 CDS skips pre-Java-6 classes lacking StackMapTable frames. */
  static boolean isPreJava6(byte[] b) {
    return b.length >= 8 && (((b[6] & 0xff) << 8) | (b[7] & 0xff)) < 50;
  }

  /** Whether the jar defines or names a relocated package, has pre-Java-6 bytecode (skipped by CDS), or has a bloated MANIFEST.MF. */
  static boolean touches(Path jar) throws IOException {
    byte[][] needles = new byte[FROM.length * 2][];
    for (int i = 0; i < FROM.length; i++) {
      needles[2 * i] = bytesOf(FROM[i]);
      needles[2 * i + 1] = bytesOf(FROM[i].replace('/', '.'));
    }
    try (ZipFile z = new ZipFile(jar.toFile())) {
      ZipEntry mf = z.getEntry("META-INF/MANIFEST.MF");
      if (mf != null && mf.getSize() > 8192) {
        byte[] b;
        try (InputStream in = z.getInputStream(mf)) { b = in.readAllBytes(); }
        if (stripManifestEntries(b).length < b.length) return true;
      }
      for (var e : Collections.list(z.entries())) {
        String n = e.getName();
        if (!mapName(n).equals(n)) return true;
        if (!n.endsWith(".class") && !n.startsWith("META-INF/services/")) continue;
        byte[] b;
        try (InputStream in = z.getInputStream(e)) { b = in.readAllBytes(); }
        if (n.endsWith(".class") && isPreJava6(b)) return true;
        for (byte[] nd : needles) if (indexOf(b, nd) >= 0) return true;
      }
    }
    return false;
  }

  /** Drops per-entry sections from META-INF/MANIFEST.MF (signature digests left over after stripping .SF/.RSA), keeping only the main attributes. */
  static byte[] stripManifestEntries(byte[] b) {
    String s = new String(b, StandardCharsets.UTF_8);
    int split = s.indexOf("\r\n\r\n");
    int sepLen = 4;
    int lf = s.indexOf("\n\n");
    if (lf >= 0 && (split < 0 || lf < split)) { split = lf; sepLen = 2; }
    if (split < 0) return b;
    String rest = s.substring(split + sepLen);
    if (!rest.contains("Name:")) return b;
    return (s.substring(0, split) + "\r\n\r\n").getBytes(StandardCharsets.UTF_8);
  }

  /**
   * A jar signature's files. A rewritten class no longer matches them (the JVM would refuse it with a SecurityException),
   * and the JVM's AOT cache skips a signed jar's classes. Gradle's `deps` strips them from work/lib already; a jar that
   * came another way may still have them. OpenJDK's JCE does not ask a provider for a signature.
   */
  static boolean isSignature(String n) {
    if (!n.startsWith("META-INF/") || n.indexOf('/', "META-INF/".length()) >= 0) return false;
    String u = n.toUpperCase(Locale.ROOT);
    return u.endsWith(".SF") || u.endsWith(".RSA") || u.endsWith(".DSA") || u.endsWith(".EC");
  }

  static int indexOf(byte[] h, byte[] n) {
    outer:
    for (int i = 0; i + n.length <= h.length; i++) {
      for (int j = 0; j < n.length; j++) if (h[i + j] != n[j]) continue outer;
      return i;
    }
    return -1;
  }

  static String entryName(String n) {
    if (n.startsWith("META-INF/versions/")) {
      int i = n.indexOf('/', "META-INF/versions/".length());
      if (i > 0) return n.substring(0, i + 1) + entryName(n.substring(i + 1));
      return n;
    }
    if (n.startsWith("META-INF/services/")) {
      return "META-INF/services/" + mapString(n.substring("META-INF/services/".length()));
    }
    return mapName(n);
  }

  /**
   * Patches Robolectric's {@code AndroidTestEnvironment} so it does not eagerly construct {@code BouncyCastleProvider}
   * (709 classes) in {@code <clinit>}, delegating instead to {@code dev.apksim.LazyBouncyCastle.provider()}.
   */
  static ClassVisitor patchAndroidTestEnvironment(ClassVisitor next) {
    final String env = "org/robolectric/android/internal/AndroidTestEnvironment";
    final String bc = "org/bouncycastle/jce/provider/BouncyCastleProvider";
    final String bcDesc = "L" + bc + ";";
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor mv = super.visitMethod(access, name, desc, sig, ex);
        if ("<clinit>".equals(name)) {
          return new MethodVisitor(Opcodes.ASM9, mv) {
            private int state;  // 0=idle, 1=saw NEW bc, 2=saw DUP, 3=saw INVOKESPECIAL <init>

            private void flush() {
              if (state >= 1) super.visitTypeInsn(Opcodes.NEW, bc);
              if (state >= 2) super.visitInsn(Opcodes.DUP);
              if (state >= 3) super.visitMethodInsn(Opcodes.INVOKESPECIAL, bc, "<init>", "()V", false);
              state = 0;
            }

            @Override public void visitTypeInsn(int op, String type) {
              if (state == 0 && op == Opcodes.NEW && bc.equals(type)) { state = 1; return; }
              flush(); super.visitTypeInsn(op, type);
            }
            @Override public void visitInsn(int op) {
              if (state == 1 && op == Opcodes.DUP) { state = 2; return; }
              flush(); super.visitInsn(op);
            }
            @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) {
              if (state == 2 && op == Opcodes.INVOKESPECIAL && bc.equals(o) && "<init>".equals(n) && "()V".equals(d)) {
                state = 3; return;
              }
              flush(); super.visitMethodInsn(op, o, n, d, itf);
            }
            @Override public void visitFieldInsn(int op, String o, String n, String d) {
              if (state == 3 && op == Opcodes.PUTSTATIC && env.equals(o) && "BOUNCY_CASTLE_PROVIDER".equals(n) && bcDesc.equals(d)) {
                state = 0; return;  // drop eager new BouncyCastleProvider()
              }
              flush(); super.visitFieldInsn(op, o, n, d);
            }
            @Override public void visitEnd() { flush(); super.visitEnd(); }
          };
        }
        return new MethodVisitor(Opcodes.ASM9, mv) {
          @Override
          public void visitFieldInsn(int op, String o, String n, String d) {
            if (op == Opcodes.GETSTATIC && env.equals(o) && "BOUNCY_CASTLE_PROVIDER".equals(n) && bcDesc.equals(d)) {
              super.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/LazyBouncyCastle", "provider",
                  "()Ljava/security/Provider;", false);
              return;
            }
            super.visitFieldInsn(op, o, n, d);
          }
        };
      }
    };
  }

  /**
   * Patches Robolectric's {@code ResStringPool.setTo} so large pools (e.g. the framework's 173,826-entry table,
   * 679 KB of mostly-null {@code String[]}) skip allocating {@code mCache}, delegating to
   * {@code dev.apksim.HeapTrim.stringPoolCache(int)}. {@code stringAt_measured} already guards every access with
   * {@code mCache != null}.
   */
  static ClassVisitor patchResStringPool(ClassVisitor next) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor mv = super.visitMethod(access, name, desc, sig, ex);
        if (!"setTo".equals(name)) return mv;
        return new MethodVisitor(Opcodes.ASM9, mv) {
          private boolean pendingStringArray;

          private void flush() {
            if (pendingStringArray) {
              super.visitTypeInsn(Opcodes.ANEWARRAY, "java/lang/String");
              pendingStringArray = false;
            }
          }

          @Override public void visitTypeInsn(int op, String type) {
            flush();
            if (op == Opcodes.ANEWARRAY && "java/lang/String".equals(type)) {
              pendingStringArray = true;
              return;
            }
            super.visitTypeInsn(op, type);
          }

          @Override public void visitFieldInsn(int op, String o, String n, String d) {
            if (pendingStringArray && op == Opcodes.PUTFIELD && "mCache".equals(n) && "[Ljava/lang/String;".equals(d)) {
              pendingStringArray = false;
              super.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/HeapTrim", "stringPoolCache",
                  "(I)[Ljava/lang/String;", false);
              super.visitFieldInsn(op, o, n, d);
              return;
            }
            flush();
            super.visitFieldInsn(op, o, n, d);
          }

          @Override public void visitInsn(int op) { flush(); super.visitInsn(op); }
          @Override public void visitIntInsn(int op, int operand) { flush(); super.visitIntInsn(op, operand); }
          @Override public void visitVarInsn(int op, int var) { flush(); super.visitVarInsn(op, var); }
          @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) { flush(); super.visitMethodInsn(op, o, n, d, itf); }
          @Override public void visitJumpInsn(int op, org.objectweb.asm.Label l) { flush(); super.visitJumpInsn(op, l); }
          @Override public void visitLabel(org.objectweb.asm.Label l) { flush(); super.visitLabel(l); }
          @Override public void visitLdcInsn(Object v) { flush(); super.visitLdcInsn(v); }
          @Override public void visitIincInsn(int var, int inc) { flush(); super.visitIincInsn(var, inc); }
          @Override public void visitEnd() { flush(); super.visitEnd(); }
        };
      }
    };
  }

  /**
   * Patches Robolectric's {@code ShadowServiceManager} so {@code buildBinderServicesMap()} registers ~110 AIDL
   * {@code I*Manager} interfaces by class name string instead of eagerly loading every AIDL interface class in
   * {@code <clinit>}, and hooks {@code getBinderForService} misses into {@code LazyBinderServices.onMiss}.
   */
  static ClassVisitor patchShadowServiceManager(ClassVisitor next) {
    final String ssm = "org/robolectric/shadows/ShadowServiceManager";
    final String bs = ssm + "$BinderService";
    final String bt = ssm + "$BinderType";
    final String btDesc = "L" + bt + ";";
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if ("buildBinderServicesMap".equals(name)) {
          return new MethodVisitor(Opcodes.ASM9, out) {
            private org.objectweb.asm.Type pendingType;

            private void flush() {
              if (pendingType != null) {
                super.visitLdcInsn(pendingType);
                pendingType = null;
              }
            }

            @Override public void visitLdcInsn(Object value) {
              flush();
              if (value instanceof org.objectweb.asm.Type t && t.getSort() == org.objectweb.asm.Type.OBJECT) {
                pendingType = t;
                return;
              }
              super.visitLdcInsn(value);
            }

            @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) {
              if (pendingType != null) {
                if (op == Opcodes.INVOKESTATIC && ssm.equals(o) && "addBinderService".equals(n)
                    && "(Ljava/util/Map;Ljava/lang/String;Ljava/lang/Class;)V".equals(d)) {
                  String cname = pendingType.getClassName();
                  pendingType = null;
                  super.visitLdcInsn(cname);
                  super.visitMethodInsn(op, o, n, "(Ljava/util/Map;Ljava/lang/String;Ljava/lang/String;)V", false);
                  return;
                }
                if (op == Opcodes.INVOKEVIRTUAL && "java/lang/Class".equals(o) && "getName".equals(n)
                    && "()Ljava/lang/String;".equals(d)) {
                  String cname = pendingType.getClassName();
                  pendingType = null;
                  super.visitLdcInsn(cname);
                  return;
                }
              }
              flush();
              super.visitMethodInsn(op, o, n, d, itf);
            }

            @Override public void visitInsn(int op) { flush(); super.visitInsn(op); }
            @Override public void visitIntInsn(int op, int operand) { flush(); super.visitIntInsn(op, operand); }
            @Override public void visitVarInsn(int op, int var) { flush(); super.visitVarInsn(op, var); }
            @Override public void visitTypeInsn(int op, String type) { flush(); super.visitTypeInsn(op, type); }
            @Override public void visitFieldInsn(int op, String o, String n, String d) { flush(); super.visitFieldInsn(op, o, n, d); }
            @Override public void visitJumpInsn(int op, org.objectweb.asm.Label l) { flush(); super.visitJumpInsn(op, l); }
            @Override public void visitLabel(org.objectweb.asm.Label l) { flush(); super.visitLabel(l); }
            @Override public void visitIincInsn(int var, int inc) { flush(); super.visitIincInsn(var, inc); }
            @Override public void visitInvokeDynamicInsn(String n, String d, org.objectweb.asm.Handle h, Object... a) {
              flush(); super.visitInvokeDynamicInsn(n, d, h, a);
            }
            @Override public void visitEnd() { flush(); super.visitEnd(); }
          };
        }
        if (("addBinderService".equals(name) || "addBinderServiceIfClassExists".equals(name))
            && "(Ljava/util/Map;Ljava/lang/String;Ljava/lang/String;)V".equals(desc)) {
          // Replace eager Class.forName(className) with a lazy BinderService(null, className, NULL_PROXY, null).
          return new MethodVisitor(Opcodes.ASM9) {
            @Override public void visitCode() {
              out.visitCode();
              out.visitVarInsn(Opcodes.ALOAD, 0); // map
              out.visitVarInsn(Opcodes.ALOAD, 1); // name
              out.visitTypeInsn(Opcodes.NEW, bs);
              out.visitInsn(Opcodes.DUP);
              out.visitInsn(Opcodes.ACONST_NULL);
              out.visitVarInsn(Opcodes.ALOAD, 2); // className
              out.visitFieldInsn(Opcodes.GETSTATIC, bt, "NULL_PROXY", btDesc);
              out.visitInsn(Opcodes.ACONST_NULL);
              out.visitMethodInsn(Opcodes.INVOKESPECIAL, bs, "<init>",
                  "(Ljava/lang/Class;Ljava/lang/String;" + btDesc + "Ljava/lang/Object;)V", false);
              out.visitMethodInsn(Opcodes.INVOKEINTERFACE, "java/util/Map", "put",
                  "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", true);
              out.visitInsn(Opcodes.POP);
              out.visitInsn(Opcodes.RETURN);
              out.visitMaxs(8, 3);
              out.visitEnd();
            }
          };
        }
        if ("getBinderForService".equals(name) && "(Ljava/lang/String;)Landroid/os/IBinder;".equals(desc)) {
          return new MethodVisitor(Opcodes.ASM9, out) {
            @Override public void visitInsn(int op) {
              if (op == Opcodes.ACONST_NULL) {
                super.visitVarInsn(Opcodes.ALOAD, 0);
                super.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/LazyBinderServices", "onMiss",
                    "(Ljava/lang/String;)Landroid/os/IBinder;", false);
                return;
              }
              super.visitInsn(op);
            }
          };
        }
        return out;
      }
    };
  }

  /**
   * Patches {@code ShadowServiceManager$BinderService.createBinderImplementation} to resolve {@code clazz} lazily
   * from {@code className} via {@code LazyBinderServices.resolve} on first {@code getBinder()} call.
   */
  static ClassVisitor patchShadowServiceManagerBinderService(ClassVisitor next) {
    final String bs = "org/robolectric/shadows/ShadowServiceManager$BinderService";
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor mv = super.visitMethod(access, name, desc, sig, ex);
        if (!"createBinderImplementation".equals(name)) return mv;
        return new MethodVisitor(Opcodes.ASM9, mv) {
          @Override public void visitFieldInsn(int op, String o, String n, String d) {
            if (op == Opcodes.GETFIELD && bs.equals(o) && "clazz".equals(n) && "Ljava/lang/Class;".equals(d)) {
              super.visitInsn(Opcodes.DUP);
              super.visitFieldInsn(Opcodes.GETFIELD, bs, "clazz", "Ljava/lang/Class;");
              super.visitInsn(Opcodes.SWAP);
              super.visitFieldInsn(Opcodes.GETFIELD, bs, "className", "Ljava/lang/String;");
              super.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/LazyBinderServices", "resolve",
                  "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Class;", false);
              return;
            }
            super.visitFieldInsn(op, o, n, d);
          }

          @Override public void visitMaxs(int maxStack, int maxLocals) {
            super.visitMaxs(Math.max(maxStack + 1, 5), maxLocals);
          }
        };
      }
    };
  }

  /**
   * Patches Robolectric's {@code GraphicsShadowPicker}, {@code SQLiteShadowPicker}, and {@code LooperShadowPicker}
   * subclasses so they pass {@code null} instead of the unused {@code ShadowLegacy*} class literal to
   * {@code super(legacy, native)}. apksim always runs in {@code GraphicsMode.NATIVE}, {@code SQLiteMode.NATIVE}, and
   * {@code LooperMode.PAUSED}, so legacy shadows are never selected and loading them wastes Metaspace and AOT RW.
   */
  static ClassVisitor patchShadowPicker(ClassVisitor next, String superName) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if (!"<init>".equals(name)) return out;
        return new MethodVisitor(Opcodes.ASM9, out) {
          private boolean afterAload0;
          private boolean replacedFirst;

          @Override public void visitVarInsn(int op, int var) {
            afterAload0 = (op == Opcodes.ALOAD && var == 0);
            super.visitVarInsn(op, var);
          }

          @Override public void visitLdcInsn(Object value) {
            if (!replacedFirst && afterAload0 && value instanceof org.objectweb.asm.Type t && t.getSort() == org.objectweb.asm.Type.OBJECT) {
              replacedFirst = true;
              afterAload0 = false;
              super.visitInsn(Opcodes.ACONST_NULL);
              return;
            }
            afterAload0 = false;
            super.visitLdcInsn(value);
          }

          @Override public void visitInsn(int op) { afterAload0 = false; super.visitInsn(op); }
        };
      }
    };
  }

  /**
   * Makes {@code ShadowVelocityTracker.Movement.clear} forget its positions too. Robolectric resets only the count,
   * while {@code hasPointer} looks at the positions, so a recycled tracker counted an earlier gesture's samples: a
   * fling right after another, or after a test whose clock ran further, got a wrong speed or none
   * (docs/internals/robolectric-overrides.md).
   */
  static ClassVisitor patchVelocityMovement(ClassVisitor next) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      private final Map<String, String> positions = new TreeMap<>();
      private String self;
      private boolean patched;

      @Override public void visit(int v, int access, String name, String sig, String sup, String[] itf) {
        self = name;
        super.visit(v, access, name, sig, sup, itf);
      }

      @Override public FieldVisitor visitField(int access, String name, String desc, String sig, Object value) {
        if (desc.endsWith("/SparseArray;")) positions.put(name, desc);
        return super.visitField(access, name, desc, sig, value);
      }

      @Override public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if (!"clear".equals(name) || !"()V".equals(desc)) return out;
        patched = true;
        return new MethodVisitor(Opcodes.ASM9, out) {
          @Override public void visitCode() {
            super.visitCode();
            positions.forEach((field, type) -> {
              super.visitVarInsn(Opcodes.ALOAD, 0);
              super.visitFieldInsn(Opcodes.GETFIELD, self, field, type);
              super.visitMethodInsn(Opcodes.INVOKEVIRTUAL, type.substring(1, type.length() - 1), "clear", "()V", false);
            });
          }
        };
      }

      @Override public void visitEnd() {
        if (!patched || positions.size() != 2) throw new IllegalStateException("ShadowVelocityTracker.Movement.clear not found");
        super.visitEnd();
      }
    };
  }

  /**
   * Patches {@code LoadedArsc$LoadedPackage.Load} so system {@code resources.arsc} skips allocating Java objects for
   * the ~3,655 non-active-locale {@code ResTable_type} chunks (~2 MB Tenured), delegating to
   * {@code CppApkAssets.addResType(TypeSpecPtrBuilder, ResTable_type, boolean)}.
   */
  static ClassVisitor patchLoadedPackage(ClassVisitor next) {
    final String builder = "org/robolectric/res/android/LoadedArsc$TypeSpecPtrBuilder";
    final String resType = "Lorg/robolectric/res/android/ResourceTypes$ResTable_type;";
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if (!"Load".equals(name)) return out;
        return new MethodVisitor(Opcodes.ASM9, out) {
          @Override public void visitMethodInsn(int op, String o, String n, String d, boolean itf) {
            if (op == Opcodes.INVOKEVIRTUAL && builder.equals(o) && "AddType".equals(n)
                && ("(" + resType + ")V").equals(d)) {
              // Local 2 is `boolean system` in LoadedPackage.Load(Chunk, LoadedIdmap, boolean, boolean).
              super.visitVarInsn(Opcodes.ILOAD, 2);
              super.visitMethodInsn(Opcodes.INVOKESTATIC, "org/robolectric/res/android/CppApkAssets", "addResType",
                  "(L" + builder + ";" + resType + "Z)V", false);
              return;
            }
            super.visitMethodInsn(op, o, n, d, itf);
          }

          @Override public void visitMaxs(int maxStack, int maxLocals) {
            super.visitMaxs(maxStack + 1, maxLocals);
          }
        };
      }
    };
  }

  /**
   * Strips the dead/throwing {@code finalize()} method from Robolectric's {@code Asset$_FileAsset} and
   * {@code Asset$_CompressedAsset}. {@code Asset.unregisterAsset} is a no-op, {@code _FileAsset.close()} throws
   * {@code UnsupportedOperationException}, and {@code _CompressedAsset.close()} only nulls Java fields on an
   * already-dead object. Keeping {@code finalize()} forces every asset read (including multi-MB media raw resources)
   * onto {@code java.lang.ref.Finalizer}, promoting ~7+ MB of dead {@code byte[]} into Tenured across multiple GCs.
   */
  static ClassVisitor patchAssetDropFinalize(ClassVisitor next) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        if ("finalize".equals(name) && "()V".equals(desc)) return null;
        return super.visitMethod(access, name, desc, sig, ex);
      }
    };
  }

  /**
   * Patches {@code ShadowView.areRealDrawTraversalsEnabled} so SDK 37 does not force real draw traversals on (33 and
   * up can still opt in with {@code -Drobolectric.useRealDrawTraversals=true}). They give each window a surface that
   * ViewRootImpl draws on the main thread, beside the frame HwRenderer or a screenshot draws: scrolling fell from
   * ~100 to ~70 fps and captures read stale frames (docs/internals/robolectric-overrides.md).
   */
  static ClassVisitor patchShadowView(ClassVisitor next) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      private int patched;
      private boolean removedVisibleFrame;

      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        // The shadow returns the whole display even with the IME up. Let View ask ViewRootImpl
        // for this window's display frame minus its visible insets, including the keyboard.
        if ("getWindowVisibleDisplayFrame".equals(name) && "(Landroid/graphics/Rect;)V".equals(desc)) {
          removedVisibleFrame = true;
          return null;
        }
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if (!"areRealDrawTraversalsEnabled".equals(name)) return out;
        return new MethodVisitor(Opcodes.ASM9, out) {
          @Override public void visitIntInsn(int op, int operand) {
            if (op == Opcodes.BIPUSH && operand == 37) {
              patched++;
              super.visitIntInsn(Opcodes.SIPUSH, Short.MAX_VALUE);
              return;
            }
            super.visitIntInsn(op, operand);
          }
        };
      }

      @Override public void visitEnd() {
        // A Robolectric upgrade that changes the method must not bring the second draw back unnoticed.
        if (!removedVisibleFrame) throw new IllegalStateException("ShadowView.getWindowVisibleDisplayFrame not found");
        if (patched != 1) throw new IllegalStateException("ShadowView.areRealDrawTraversalsEnabled: SDK 37 check not found");
        super.visitEnd();
      }
    };
  }

  /**
   * Keeps Robolectric's vsync-driven Choreographer on SDK 37, as on 36. For 37 it picks one without vsync
   * ({@code ShadowPausedNoVsyncChoreographer}), where the framework paces frames with a delay of its own that Robolectric
   * sets to 15 ms and {@code ShadowChoreographer.setFrameDelay} does not reach: Host's running instances drew 66 fps
   * instead of 118, and {@code --realtime-clock}, which posts each frame from DisplayEventReceiver, saw none. The
   * receiver's side is {@code ShadowSimDisplayEventReceiver}. Also leaves the framework its own default frame delay
   * (10 ms), which startup delays subtract.
   */
  static ClassVisitor patchShadowChoreographer(ClassVisitor next, boolean picker) {
    return new ClassVisitor(Opcodes.ASM9, next) {
      private int patched;

      @Override
      public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
        MethodVisitor out = super.visitMethod(access, name, desc, sig, ex);
        if (picker && "pickShadowClass".equals(name) && (access & Opcodes.ACC_BRIDGE) == 0) {
          return new MethodVisitor(Opcodes.ASM9, out) {
            @Override public void visitIntInsn(int op, int operand) {
              if (op == Opcodes.BIPUSH && operand == 36) {
                patched++;
                super.visitIntInsn(Opcodes.SIPUSH, Short.MAX_VALUE);
                return;
              }
              super.visitIntInsn(op, operand);
            }
          };
        }
        if (!picker && "getDefaultFrameDelay".equals(name)) {
          return new MethodVisitor(Opcodes.ASM9, out) {
            @Override public org.objectweb.asm.AnnotationVisitor visitAnnotation(String d, boolean visible) {
              if (!d.equals("Lorg/robolectric/annotation/Implementation;")) return super.visitAnnotation(d, visible);
              patched++;  // no longer a shadow of the framework's method, only Robolectric's own default
              return null;
            }
          };
        }
        return out;
      }

      @Override public void visitEnd() {
        if (patched != 1) throw new IllegalStateException("ShadowChoreographer" + (picker ? "$Picker" : "") + " has changed");
        super.visitEnd();
      }
    };
  }

  /** Minimal superclass/interface index across input jars for {@code COMPUTE_FRAMES} when upgrading pre-Java-6 bytecode. */
  static final class Hierarchy {
    final Map<String, String> superOf = new HashMap<>();
    final Map<String, String[]> ifacesOf = new HashMap<>();
    final Set<String> interfaces = new HashSet<>();

    Hierarchy(List<Path> jars) throws IOException {
      for (Path j : jars) {
        if (keep(j.getFileName().toString())) continue;
        try (ZipFile z = new ZipFile(j.toFile())) {
          for (var e : Collections.list(z.entries())) {
            String n = e.getName();
            if (!n.endsWith(".class") || n.equals("module-info.class")) continue;
            byte[] b;
            try (InputStream in = z.getInputStream(e)) { b = in.readAllBytes(); }
            ClassReader r = new ClassReader(b);
            String cls = mapName(r.getClassName());
            String sup = mapName(r.getSuperName());
            if (sup != null) superOf.put(cls, sup);
            String[] ifs = r.getInterfaces();
            if (ifs != null && ifs.length > 0) {
              String[] mapped = new String[ifs.length];
              for (int i = 0; i < ifs.length; i++) mapped[i] = mapName(ifs[i]);
              ifacesOf.put(cls, mapped);
            }
            if ((r.getAccess() & Opcodes.ACC_INTERFACE) != 0) interfaces.add(cls);
          }
        }
      }
    }

    private String superName(String t) {
      if ("java/lang/Object".equals(t)) return null;
      String s = superOf.get(t);
      if (s != null) return s;
      try {
        Class<?> c = Class.forName(t.replace('/', '.'), false, ClassLoader.getPlatformClassLoader());
        Class<?> sc = c.getSuperclass();
        return sc == null ? null : sc.getName().replace('.', '/');
      } catch (Throwable ignored) {
        return "java/lang/Object";
      }
    }

    private boolean isInterface(String t) {
      if (interfaces.contains(t)) return true;
      if (superOf.containsKey(t)) return false;
      try {
        return Class.forName(t.replace('/', '.'), false, ClassLoader.getPlatformClassLoader()).isInterface();
      } catch (Throwable ignored) {
        return false;
      }
    }

    private boolean isAssignableFrom(String target, String sub) {
      if (target.equals(sub) || "java/lang/Object".equals(target)) return true;
      Deque<String> q = new ArrayDeque<>();
      Set<String> seen = new HashSet<>();
      q.add(sub);
      seen.add(sub);
      while (!q.isEmpty()) {
        String cur = q.poll();
        if (target.equals(cur)) return true;
        String sup = superName(cur);
        if (sup != null && seen.add(sup)) q.add(sup);
        String[] ifs = ifacesOf.get(cur);
        if (ifs != null) {
          for (String i : ifs) if (seen.add(i)) q.add(i);
        } else if (!superOf.containsKey(cur)) {
          try {
            for (Class<?> ic : Class.forName(cur.replace('/', '.'), false, ClassLoader.getPlatformClassLoader()).getInterfaces()) {
              String in = ic.getName().replace('.', '/');
              if (seen.add(in)) q.add(in);
            }
          } catch (Throwable ignored) {}
        }
      }
      return false;
    }

    String commonSuper(String t1, String t2) {
      if (t1.equals(t2)) return t1;
      if (isAssignableFrom(t1, t2)) return t1;
      if (isAssignableFrom(t2, t1)) return t2;
      if (isInterface(t1) || isInterface(t2)) return "java/lang/Object";
      String cur = t1;
      while (cur != null) {
        cur = superName(cur);
        if (cur == null) return "java/lang/Object";
        if (isAssignableFrom(cur, t2)) return cur;
      }
      return "java/lang/Object";
    }
  }

  /** Upgrades pre-Java-6 classfile bytes to V1_8 with JSR inlining and StackMapTable frames so JDK 24 CDS archives them. */
  static byte[] upgradeToJava8(byte[] b, Hierarchy h) {
    try {
      ClassReader r = new ClassReader(b);
      ClassWriter w = new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
        @Override protected String getCommonSuperClass(String type1, String type2) {
          return h.commonSuper(type1, type2);
        }
      };
      ClassVisitor cv = new ClassVisitor(Opcodes.ASM9, w) {
        @Override public void visit(int version, int access, String name, String sig, String superName, String[] ifs) {
          super.visit(Opcodes.V1_8, access, name, sig, superName, ifs);
        }

        @Override public MethodVisitor visitMethod(int access, String name, String desc, String sig, String[] ex) {
          MethodVisitor mv = super.visitMethod(access, name, desc, sig, ex);
          return new JSRInlinerAdapter(mv, access, name, desc, sig, ex);
        }
      };
      r.accept(cv, ClassReader.EXPAND_FRAMES);
      return w.toByteArray();
    } catch (Throwable ignored) {
      return b;
    }
  }

  static void relocate(Path in, Path out, Hierarchy hierarchy) throws IOException {
    try (ZipFile z = new ZipFile(in.toFile());
         ZipOutputStream zo = new ZipOutputStream(new BufferedOutputStream(Files.newOutputStream(out)))) {
      Set<String> written = new HashSet<>();
      for (var e : Collections.list(z.entries())) {
        String n = e.getName();
        if (n.endsWith("module-info.class") || isSignature(n)) continue;
        byte[] b;
        try (InputStream is = z.getInputStream(e)) { b = is.readAllBytes(); }
        String on = entryName(n);
        if (n.endsWith(".class")) {
          ClassReader r = new ClassReader(b);
          ClassWriter w = new ClassWriter(0);
          ClassVisitor cv = new ClassRemapper(w, REMAPPER);
          String sup = r.getSuperName();
          if (n.equals("org/robolectric/android/internal/AndroidTestEnvironment.class")) {
            cv = patchAndroidTestEnvironment(cv);
          } else if (n.equals("org/robolectric/res/android/ResStringPool.class")) {
            cv = patchResStringPool(cv);
          } else if (n.equals("org/robolectric/res/android/LoadedArsc$LoadedPackage.class")) {
            cv = patchLoadedPackage(cv);
          } else if (n.equals("org/robolectric/res/android/Asset$_FileAsset.class")
              || n.equals("org/robolectric/res/android/Asset$_CompressedAsset.class")) {
            cv = patchAssetDropFinalize(cv);
          } else if (n.equals("org/robolectric/shadows/ShadowServiceManager.class")) {
            cv = patchShadowServiceManager(cv);
          } else if (n.equals("org/robolectric/shadows/ShadowServiceManager$BinderService.class")) {
            cv = patchShadowServiceManagerBinderService(cv);
          } else if (n.equals("org/robolectric/shadows/ShadowVelocityTracker$Movement.class")) {
            cv = patchVelocityMovement(cv);
          } else if (n.equals("org/robolectric/shadows/ShadowChoreographer.class")) {
            cv = patchShadowChoreographer(cv, false);
          } else if (n.equals("org/robolectric/shadows/ShadowChoreographer$Picker.class")) {
            cv = patchShadowChoreographer(patchShadowPicker(cv, sup), true);
          } else if (n.equals("org/robolectric/shadows/ShadowView.class")) {
            cv = patchShadowView(cv);
          } else if ("org/robolectric/shadows/GraphicsShadowPicker".equals(sup)
              || "org/robolectric/shadows/SQLiteShadowPicker".equals(sup)
              || "org/robolectric/shadows/LooperShadowPicker".equals(sup)) {
            cv = patchShadowPicker(cv, sup);
          }
          r.accept(cv, 0);
          b = w.toByteArray();
          if (isPreJava6(b) && hierarchy != null) {
            b = upgradeToJava8(b, hierarchy);
          }
        } else if (n.equals("META-INF/MANIFEST.MF") && !e.isDirectory()) {
          b = stripManifestEntries(b);
        } else if (n.startsWith("META-INF/services/") && !e.isDirectory()) {
          StringBuilder sb = new StringBuilder();
          for (String line : new String(b, StandardCharsets.UTF_8).split("\n", -1)) {
            if (sb.length() > 0) sb.append('\n');
            String t = line.strip();
            sb.append(t.isEmpty() || t.startsWith("#") ? line : mapString(t));
          }
          b = sb.toString().getBytes(StandardCharsets.UTF_8);
        }
        if (!written.add(on)) continue;
        ZipEntry ne = new ZipEntry(on);
        ne.setTime(e.getTime());
        zo.putNextEntry(ne);
        zo.write(b);
        zo.closeEntry();
      }
    }
  }

  static String stamp(List<Path> jars, Path self) throws Exception {
    MessageDigest md = MessageDigest.getInstance("SHA-256");
    md.update(Files.readAllBytes(self));
    for (Path j : jars) {
      md.update((j.getFileName() + " " + Files.size(j) + " " + Files.getLastModifiedTime(j).toMillis() + "\n").getBytes(StandardCharsets.UTF_8));
    }
    return HexFormat.of().formatHex(md.digest());
  }

  public static void main(String[] a) throws Exception {
    Path in = Path.of(a[0]), out = Path.of(a[1]);
    Path self = Path.of(a[2]);
    List<Path> jars;
    try (var s = Files.list(in)) {
      jars = s.filter(p -> p.getFileName().toString().endsWith(".jar") && Files.isRegularFile(p)).sorted().toList();
    }
    String want = stamp(jars, self);
    Path stampFile = out.resolve(".stamp");
    if (Files.exists(stampFile) && Files.readString(stampFile).strip().equals(want)) return;
    Files.createDirectories(out);
    Files.deleteIfExists(stampFile);
    Set<String> names = new HashSet<>();
    int relocated = 0;
    long t0 = System.nanoTime();
    Hierarchy hierarchy = null;
    for (Path j : jars) {
      String name = j.getFileName().toString();
      names.add(name);
      Path dst = out.resolve(name), tmp = out.resolve(name + ".new");
      Files.deleteIfExists(tmp);
      if (!keep(name) && touches(j)) {
        if (hierarchy == null) hierarchy = new Hierarchy(jars);
        relocate(j, tmp, hierarchy);
        Files.setLastModifiedTime(tmp, Files.getLastModifiedTime(j));
        relocated++;
      } else {
        if (Files.exists(dst) && Files.isSameFile(dst, j)) continue;  // linked already: a rename onto it would keep tmp
        try {
          Files.createLink(tmp, j.toRealPath());
        } catch (IOException | UnsupportedOperationException e) {
          Files.copy(j, tmp, StandardCopyOption.COPY_ATTRIBUTES);
        }
      }
      Files.move(tmp, dst, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }
    try (var s = Files.list(out)) {
      for (Path p : s.toList()) {
        String n = p.getFileName().toString();
        if ((n.endsWith(".jar") && !names.contains(n)) || n.endsWith(".jar.new")) Files.delete(p);
      }
    }
    Files.writeString(stampFile, want + "\n");
    System.out.printf("relocate-libs: %d of %d jars relocated into %s in %d ms%n", relocated, jars.size(), out,
        (System.nanoTime() - t0) / 1_000_000);
  }
}
