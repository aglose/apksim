package dev.apksim.wearablefixture;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import androidx.wear.remote.interactions.RemoteActivityHelper;
import com.google.common.util.concurrent.ListenableFuture;

/** What a {@code wearable-fixture:} link opens, here or sent by the other node with {@link #openOn}. */
public final class LinkActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        SyncService.events.add("LinkActivity " + getIntent().getDataString() + " " + getIntent().getStringExtra("extra"));
        finish();
    }

    /**
     * With no node, a watch's phone or all of a phone's watches. The extra is to be lost on the way: only the link and
     * its categories cross.
     */
    static ListenableFuture<Void> openOn(Context context, String node, String link) {
        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(link)).addCategory(Intent.CATEGORY_BROWSABLE);
        return new RemoteActivityHelper(context).startRemoteActivity(intent.putExtra("extra", "and more"), node);
    }
}
