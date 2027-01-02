// The plugin's other half (DexLoadingTest): a debug APK puts a module's classes and the classes of the modules it
// depends on into different DEX files, so `Pong` here and `Ping` in :plugin are in two files that need each other.
// A module cannot depend on the module that depends on it, so `Ping` is compiled against here as a stub of its own
// source set, which is in no jar.
plugins {
  `java-library`
}

java {
  sourceCompatibility = JavaVersion.VERSION_17
  targetCompatibility = JavaVersion.VERSION_17
}

val stub = sourceSets.create("stub")

dependencies {
  compileOnly(stub.output)
}
