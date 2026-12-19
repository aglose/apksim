import java.nio.file.FileSystems
import java.nio.file.Files as NioFiles

plugins { java }
repositories { mavenCentral(); google() }
java { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
sourceSets { main { java.srcDirs("runtime/src/main/java") } }
// For the arm64 Linux image: android-all 17-robolectric-16653203-i7 ships native/linux/aarch64/libandroid_runtime.so
// directly (`gradle linuxArm64Runtime`, run by scripts/docker-build.sh --platform linux/arm64).
val linuxArm64Runtime: Configuration by configurations.creating
dependencies {
    implementation("org.robolectric:robolectric:4.18.1")
    implementation("junit:junit:4.13.2")
    compileOnly("org.robolectric:android-all:17-robolectric-16653203")
    runtimeOnly("org.robolectric:android-all-instrumented:17-robolectric-16653203-i7")
    // Robolectric brings 1.0.19; 1.0.20 is the same files plus native/linux/aarch64 (the arm64 Linux image).
    runtimeOnly("org.robolectric:nativeruntime-dist-compat:1.0.20")
    linuxArm64Runtime("org.robolectric:android-all-instrumented:17-robolectric-16653203-i7") { isTransitive = false }
}
tasks.register<Copy>("deps") {
    // An earlier version of the compat jar left in work/lib would be a second match for prepare-runtime.sh and the image.
    doFirst { delete(fileTree("work/lib") { include("nativeruntime-dist-compat-*.jar") }) }
    from(configurations.runtimeClasspath)
    into("work/lib")
    // The JVM's AOT cache skips every class of a signed jar, and Bouncy Castle's (~670 classes, loaded by Robolectric's
    // test environment in every launch and test process) is signed. Without its signature files the cache holds them:
    // ~75 ms of CPU and ~60 ms off each test process (issue 205). OpenJDK does not require JCE providers to be signed.
    doLast {
        fileTree("work/lib") { include("*.jar") }.forEach { jar ->
            FileSystems.newFileSystem(jar.toPath()).use { fs ->
                val meta = fs.getPath("META-INF")
                if (!NioFiles.isDirectory(meta)) return@use
                NioFiles.list(meta).use { s -> s.toList() }
                    .filter { Regex(".*\\.(SF|RSA|DSA|EC)").matches(it.fileName.toString()) }
                    .forEach { NioFiles.delete(it) }
            }
        }
    }
}
tasks.register<Copy>("linuxArm64Runtime") {
    from({ linuxArm64Runtime.map { zipTree(it) } }) { include("native/linux/aarch64/*.so"); eachFile { path = name } }
    includeEmptyDirs = false
    into("work/linux-arm64")
}
