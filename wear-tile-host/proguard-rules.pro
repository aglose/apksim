# Made and called by name from the runtime (dev.apksim.WearTiles).
-keep class dev.apksim.tilehost.TileView { public <methods>; public <init>(...); }
# The same for dev.apksim.WearWatchFaces.
-keep class dev.apksim.tilehost.FaceClient { public <methods>; public <init>(...); }
# And for dev.apksim.WearSystemComplications, which makes texts of it and asks what they say.
-keep class android.support.wearable.complications.ComplicationText { public static *** CREATOR; public *** getTextAt(...); }
