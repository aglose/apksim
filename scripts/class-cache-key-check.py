#!/usr/bin/env python3
"""Fails if translated classes could depend on apksim code the class cache's key does not cover.

    scripts/class-cache-key-check.py [work/apksim.jar]

Translated classes are kept under a key made of the classes a translation depends on (ClassCache.keyPart:
`dev/apksim/dex/`, the classes ClassCache.KEYED_CLASSES names, the stand-ins outside `dev/apksim/`), so a release that
leaves the translator alone keeps every app's translated classes (docs/internals/translator-and-caches.md). That holds
only while nothing outside the key feeds a translation. This reads the constant pools of the translator's classes and
of the keyed ones, and fails on:

- an apksim class outside the key that one of them refers to (a call, a field, a type it checks), unless ALLOWED gives
  the reason it cannot change what is translated or whether a kept translation is used: a change to such a class would
  leave translations made before it in use. Move the code into `dev/apksim/dex/`, add the class to
  ClassCache.KEYED_CLASSES, or add it to ALLOWED with its reason;
- a system property the translator reads that PROPERTIES does not list with the suffix ClassCache.open adds for it;
- loading a class or a resource by name in the translator (Class.forName, getResource...), which no reference shows;
- what dev.apksim.ClassCacheKeyCheck (run first, on the jar with apksim's class path) finds: a class outside
  `dev/apksim/` the key leaves out that is not a copy, of the same kind, of a class of a jar the key names (a
  translation writes whether such a class is an interface into the bytes, and nothing checks it again), a
  KEYED_CLASSES name that is no class of the jar, or a key that does not change with the Android jar's name or the
  JDK's release. Which `dev/apksim/` classes count as keyed comes from it too: ClassCache.keyPart decides.

Names in string constants are not dependencies: they are the runtime classes translated code calls (SimClock,
GpuCanvas...), which the translator writes by name, so changing one of them means changing the translator too.
"""
import glob
import os
import struct
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TRANSLATOR = "dev/apksim/dex/"

# What the translator or a keyed class may use outside the key (by outermost class), and why that cannot change a
# translation or whether a kept one is used.
ALLOWED = {
    "dev/apksim/AppClasses": {
        "dev/apksim/Main": "whether the launch has plugins (HAS_PLUGINS), for ServicePlugins below",
        "dev/apksim/MappedClass": "hands a kept translation's bytes to the JDK as they are; what is translated stays the same",
        "dev/apksim/AppLoader": "files the app put on its own path: whose classes answer, each file translated under its"
                                " own key with what it asked about the others recorded (AppClasses.answer)",
        "dev/apksim/AppLoader$Added": "the same",
        "dev/apksim/AppInfo": "the manifest's classes and the activity a launch starts: which classes to translate ahead",
        "dev/apksim/BaselineProfile": "the APK's baseline profile: which classes to translate ahead",
        "dev/apksim/DirectBuffers": "releases the private inflate buffer after mapping the same DEX bytes",
        "dev/apksim/MappedClassPath": "decodes the name a class path URL asks for (decodePercent): which class is looked"
                                      " up, not how it is translated",
        "dev/apksim/MockMakers": "rewrites a resource the app's class loader serves, not a class",
        "dev/apksim/Prepare": "cache filling keeps its load-ahead policy even when it requests no activity",
        "dev/apksim/ReplacedClasses": "names of classes not to load ahead",
        "dev/apksim/ServicePlugins": "a class that a plugin shares (shares=) and the APK lacks: a class file, never translated or kept",
        "dev/apksim/Splits": "which APKs' DEX files there are (a set of splits): each is keyed by its own CRC",
        "dev/apksim/Storage": "names temporary files",
        "dev/apksim/TestAot": "notes which classes a test process asked for, for the pair's startup cache",
    },
    "dev/apksim/ClassCache": {
        "dev/apksim/BeamSandbox": "the folders a beamed app's caches are in, each named by the key itself",
        "dev/apksim/Storage": "names temporary files",
    },
    "dev/apksim/dex/ArtFields": {
        "dev/apksim/CompatTable": "run time only: translated code's writes of final fields follow the app's target",
    },
    "dev/apksim/dex/TranslatorCheck": {
        "dev/apksim/CompatTable": "the CI harness sets the target its fixture runs as",
    },
    "dev/apksim/dex/Probes": {
        "dev/apksim/Answers": "run time only: marks what the `deps` control command answers when it fails (Probes.command)",
        "dev/apksim/ResourceHits": "run time only: probed classes report the resources an app read (Probes.cacheKey"
                                   " keys the probed classes)",
    },
}
# The system properties the translator reads, and what takes each into the key (ClassCache.open's suffixes).
PROPERTIES = {
    "apksim.debugInfo": "the -debug suffix",
    "apksim.peephole": "the -raw suffix",
    "apksim.stripKotlinMetadata": "the -nokm suffix",
    "apksim.coverage": "Coverage.cacheKey",
    "apksim.deps": "Probes.cacheKey",
    "apksim.deps.packages": "Probes.cacheKey",
    "apksim.package": "Probes.cacheKey",
    "apksim.recordProfile": "MethodCounts.cacheKey",
    "apksim.instrument": "MethodCounts.cacheKey (no counters in a test run) and the -nokm suffix (a test process keeps"
                         " Kotlin's metadata)",
    "apksim.debugTypes": "nothing: it chooses only what the translator prints",
}
GETTERS = {("java/lang/System", "getProperty"), ("java/lang/System", "getenv"), ("java/lang/Boolean", "getBoolean"),
           ("java/lang/Integer", "getInteger"), ("java/lang/Long", "getLong")}
LOADERS = {("java/lang/Class", "forName"), ("java/lang/ClassLoader", "loadClass"),
           ("java/lang/Class", "getResource"), ("java/lang/Class", "getResourceAsStream"),
           ("java/lang/ClassLoader", "getResource"), ("java/lang/ClassLoader", "getResourceAsStream"),
           ("java/lang/ClassLoader", "getResources"), ("java/lang/ClassLoader", "getSystemResource"),
           ("java/lang/ClassLoader", "getSystemResourceAsStream"), ("java/util/ServiceLoader", "load")}
# The translator's CI harness loads the fixture classes it translated; it translates nothing for an app. ArtFields runs
# when translated code writes a final field, never in a translation, and names only a JDK class.
LOADER_EXEMPT = {"dev/apksim/dex/TranslatorCheck", "dev/apksim/dex/ArtFields"}


def java_check(jar):
    """Runs dev.apksim.ClassCacheKeyCheck on the jar; returns its summary and the dev/apksim classes the key covers."""
    jdk = subprocess.run(["bash", "-c", 'source "$ROOT/scripts/jdk.sh" && printf %s "$JDK"'],
                         env={**os.environ, "ROOT": ROOT}, capture_output=True, text=True)
    if jdk.returncode or not jdk.stdout:
        sys.exit("class-cache-key-check: no JDK: " + jdk.stderr.strip())
    cp = os.pathsep.join([jar] + sorted(glob.glob(os.path.join(ROOT, "work", "runtime", "lib", "*.jar"))))
    r = subprocess.run([os.path.join(jdk.stdout, "bin", "java"), "-cp", cp, "dev.apksim.ClassCacheKeyCheck"],
                       capture_output=True, text=True, timeout=600)
    lines = r.stdout.splitlines()
    if r.returncode or not lines or not lines[0].startswith("ok "):
        print("class-cache-key-check: " + (r.stdout + r.stderr).strip())
        sys.exit(1)
    return lines[0][3:], set(lines[1:])


def constant_pool(data):
    """A class file's constant pool: a list indexed like the pool, of tuples (tag, ...) or None."""
    if data[:4] != b"\xca\xfe\xba\xbe":
        raise ValueError("not a class file")
    count = struct.unpack_from(">H", data, 8)[0]
    cp = [None] * count
    p, i = 10, 1
    while i < count:
        tag = data[p]
        if tag == 1:
            n = struct.unpack_from(">H", data, p + 1)[0]
            cp[i] = (1, data[p + 3:p + 3 + n].decode("utf-8", "replace"))
            p += 3 + n
        elif tag in (3, 4):
            p += 5
        elif tag in (5, 6):
            p += 9
            i += 1  # takes two slots
        elif tag in (7, 8, 16, 19, 20):
            cp[i] = (tag, struct.unpack_from(">H", data, p + 1)[0])
            p += 3
        elif tag in (9, 10, 11, 12):
            cp[i] = (tag,) + struct.unpack_from(">HH", data, p + 1)
            p += 5
        elif tag in (17, 18):
            p += 5
        elif tag == 15:
            p += 4
        else:
            raise ValueError(f"unknown constant pool tag {tag}")
        i += 1
    return cp


def class_refs(cp):
    """The class names the pool refers to (CONSTANT_Class entries, arrays resolved)."""
    out = set()
    for e in cp:
        if e and e[0] == 7:
            name = cp[e[1]][1]
            if name.startswith("["):
                name = name.lstrip("[")
                if not (name.startswith("L") and name.endswith(";")):
                    continue
                name = name[1:-1]
            out.add(name)
    return out


def method_refs(cp):
    """(owner, name) of every method the pool refers to."""
    out = set()
    for e in cp:
        if e and e[0] in (10, 11):
            owner = cp[cp[e[1]][1]][1]
            out.add((owner, cp[cp[e[2]][1]][1]))
    return out


def strings(cp):
    return {cp[e[1]][1] for e in cp if e and e[0] == 8}


def outer(name):
    return name.split("$", 1)[0]


def main():
    jar = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "work", "apksim.jar"))
    summary, keyed = java_check(jar)

    def in_key(name):
        return name in keyed

    bad, seen = [], 0
    with zipfile.ZipFile(jar) as z:
        for entry in z.namelist():
            if not entry.endswith(".class"):
                continue
            name = entry[:-6]
            if not in_key(name):
                continue
            seen += 1
            cp = constant_pool(z.read(entry))
            allowed = ALLOWED.get(outer(name), {})
            for ref in sorted(class_refs(cp)):
                if ref.startswith("dev/apksim/") and not in_key(ref) and outer(ref) not in allowed:
                    bad.append(f"{name} uses {ref}, outside the key")
            if not name.startswith(TRANSLATOR):
                continue
            calls = method_refs(cp)
            if calls & GETTERS:
                for s in sorted(strings(cp)):
                    if s.startswith("apksim.") and s not in PROPERTIES:
                        bad.append(f"{name} reads {s}, which the key does not take in (ClassCache.open's suffixes)")
            if outer(name) not in LOADER_EXEMPT:
                for owner, method in sorted(calls):
                    if (owner, method) in LOADERS or (owner == "java/lang/invoke/MethodHandles$Lookup"
                                                      and method.startswith("find")):
                        bad.append(f"{name} calls {owner}.{method}: what it loads is outside the key")
    if seen == 0:
        sys.exit(f"class-cache-key-check: no translator classes in {jar}")
    if bad:
        print("class-cache-key-check: translated classes could depend on code the class cache's key does not cover"
              " (ClassCache.keyPart): a change to it would leave translations made before it in use.")
        for b in bad:
            print("  " + b)
        sys.exit(1)
    print(f"class-cache-key-check: ok ({seen} keyed classes use nothing outside the key that could change a"
          f" translation; {summary})")


if __name__ == "__main__":
    main()
