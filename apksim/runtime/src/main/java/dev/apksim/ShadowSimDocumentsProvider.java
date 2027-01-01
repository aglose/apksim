package dev.apksim;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.provider.DocumentsProvider;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowContentProvider;

/**
 * Queries of a documents provider: apksim's own (DeviceDocuments) and any an app ships. On a device ContentResolver
 * asks a provider with a Bundle; Robolectric's still calls the two older forms, which DocumentsProvider refuses
 * ("Pre-Android-O query format not supported"), so nothing could be listed. They go to the Bundle form here.
 */
@Implements(DocumentsProvider.class)
public class ShadowSimDocumentsProvider extends ShadowContentProvider {
  @RealObject private DocumentsProvider real;

  @Implementation
  protected final Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) {
    return real.query(uri, projection, ContentResolver.createSqlQueryBundle(selection, args, sort), null);
  }

  @Implementation
  protected final Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort, CancellationSignal signal) {
    return real.query(uri, projection, ContentResolver.createSqlQueryBundle(selection, args, sort), signal);
  }
}
