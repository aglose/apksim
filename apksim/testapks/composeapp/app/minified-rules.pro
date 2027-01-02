# The `minified` build type (app/build.gradle.kts): the app through R8 as an app ships, for checks of what apksim does
# with renamed Compose classes. Only what R8 asks for to finish; nothing here keeps a name.
-dontwarn org.joda.convert.**
