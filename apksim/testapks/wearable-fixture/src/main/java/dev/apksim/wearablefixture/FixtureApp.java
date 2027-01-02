package dev.apksim.wearablefixture;

import android.app.Application;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.wearable.Node;
import com.google.android.gms.wearable.Wearable;

/** Calls Play services from Application.onCreate, as an app that starts syncing at once does. */
public final class FixtureApp extends Application {
    static Task<Node> localNodeAtStart;

    @Override
    public void onCreate() {
        super.onCreate();
        localNodeAtStart = Wearable.getNodeClient(this).getLocalNode();
    }
}
