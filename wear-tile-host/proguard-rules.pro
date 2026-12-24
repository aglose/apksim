# Made and called by name from the runtime (dev.apksim.WearTiles).
-keep class dev.apksim.tilehost.TileView { public <methods>; public <init>(...); }
-keep class dev.apksim.tilehost.WidgetView { public <methods>; public <init>(...); }
-keep class dev.apksim.tilehost.ServiceView { public <methods>; }
# The same for dev.apksim.WearWatchFaces.
-keep class dev.apksim.tilehost.FaceClient { public <methods>; public <init>(...); }
