package android.provider;

import android.content.ContentResolver;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.util.ArraySet;
import java.io.FileNotFoundException;
import java.util.List;
import java.util.Set;

/** The media library of the phone's one shared volume. */
public final class MediaStore {
  public static final String
      ACCESS_MEDIA_OWNER_PACKAGE_NAME_PERMISSION = "com.android.providers.media.permission.ACCESS_MEDIA_OWNER_PACKAGE_NAME",
      ACCESS_OEM_METADATA_PERMISSION = "com.android.providers.media.permission.ACCESS_OEM_METADATA",
      ACTION_IMAGE_CAPTURE = "android.media.action.IMAGE_CAPTURE",
      ACTION_IMAGE_CAPTURE_SECURE = "android.media.action.IMAGE_CAPTURE_SECURE",
      ACTION_MOTION_PHOTO_CAPTURE = "android.provider.action.MOTION_PHOTO_CAPTURE",
      ACTION_MOTION_PHOTO_CAPTURE_SECURE = "android.provider.action.MOTION_PHOTO_CAPTURE_SECURE",
      ACTION_PICK_IMAGES = "android.provider.action.PICK_IMAGES",
      ACTION_PICK_IMAGES_SETTINGS = "android.provider.action.PICK_IMAGES_SETTINGS",
      ACTION_REVIEW = "android.provider.action.REVIEW", ACTION_REVIEW_SECURE = "android.provider.action.REVIEW_SECURE",
      ACTION_VIDEO_CAPTURE = "android.media.action.VIDEO_CAPTURE", AUTHORITY = "media",
      EXTRA_ACCEPT_ORIGINAL_MEDIA_FORMAT = "android.provider.extra.ACCEPT_ORIGINAL_MEDIA_FORMAT",
      EXTRA_BRIGHTNESS = "android.provider.extra.BRIGHTNESS",
      EXTRA_DURATION_LIMIT = "android.intent.extra.durationLimit",
      EXTRA_FINISH_ON_COMPLETION = "android.intent.extra.finishOnCompletion",
      EXTRA_FULL_SCREEN = "android.intent.extra.fullScreen", EXTRA_MEDIA_ALBUM = "android.intent.extra.album",
      EXTRA_MEDIA_ARTIST = "android.intent.extra.artist",
      EXTRA_MEDIA_CAPABILITIES = "android.provider.extra.MEDIA_CAPABILITIES",
      EXTRA_MEDIA_CAPABILITIES_UID = "android.provider.extra.MEDIA_CAPABILITIES_UID",
      EXTRA_MEDIA_FOCUS = "android.intent.extra.focus", EXTRA_MEDIA_GENRE = "android.intent.extra.genre",
      EXTRA_MEDIA_PLAYLIST = "android.intent.extra.playlist",
      EXTRA_MEDIA_RADIO_CHANNEL = "android.intent.extra.radio_channel",
      EXTRA_MEDIA_TITLE = "android.intent.extra.title", EXTRA_OUTPUT = "output",
      EXTRA_PICKER_PRE_SELECTION_URIS = "android.provider.extra.PICKER_PRE_SELECTION_URIS",
      EXTRA_PICK_IMAGES_ACCENT_COLOR = "android.provider.extra.PICK_IMAGES_ACCENT_COLOR",
      EXTRA_PICK_IMAGES_HIGHLIGHT_ALBUM = "android.provider.extra.PICK_IMAGES_HIGHLIGHT_ALBUM",
      EXTRA_PICK_IMAGES_HIGHLIGHT_SEARCH_RESULTS = "android.provider.extra.PICK_IMAGES_HIGHLIGHT_SEARCH_RESULTS",
      EXTRA_PICK_IMAGES_IN_ORDER = "android.provider.extra.PICK_IMAGES_IN_ORDER",
      EXTRA_PICK_IMAGES_LAUNCH_TAB = "android.provider.extra.PICK_IMAGES_LAUNCH_TAB",
      EXTRA_PICK_IMAGES_MAX = "android.provider.extra.PICK_IMAGES_MAX",
      EXTRA_PICK_IMAGES_SELECTION_PARAMS = "android.provider.extra.PICK_IMAGES_SELECTION_PARAMS",
      EXTRA_PICK_IMAGES_UI_CUSTOMIZATION_PARAMS = "android.provider.extra.PICK_IMAGES_UI_CUSTOMIZATION_PARAMS",
      EXTRA_SCREEN_ORIENTATION = "android.intent.extra.screenOrientation",
      EXTRA_SHOW_ACTION_ICONS = "android.intent.extra.showActionIcons",
      EXTRA_SIZE_LIMIT = "android.intent.extra.sizeLimit", EXTRA_VIDEO_QUALITY = "android.intent.extra.videoQuality",
      INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH = "android.media.action.MEDIA_PLAY_FROM_SEARCH",
      INTENT_ACTION_MEDIA_SEARCH = "android.intent.action.MEDIA_SEARCH",
      INTENT_ACTION_MUSIC_PLAYER = "android.intent.action.MUSIC_PLAYER",
      INTENT_ACTION_STILL_IMAGE_CAMERA = "android.media.action.STILL_IMAGE_CAMERA",
      INTENT_ACTION_STILL_IMAGE_CAMERA_SECURE = "android.media.action.STILL_IMAGE_CAMERA_SECURE",
      INTENT_ACTION_TEXT_OPEN_FROM_SEARCH = "android.media.action.TEXT_OPEN_FROM_SEARCH",
      INTENT_ACTION_VIDEO_CAMERA = "android.media.action.VIDEO_CAMERA",
      INTENT_ACTION_VIDEO_PLAY_FROM_SEARCH = "android.media.action.VIDEO_PLAY_FROM_SEARCH",
      KEY_PICK_IMAGES_HIGHLIGHT_ALBUM_ID = "android.provider.media.key.PICK_IMAGES_HIGHLIGHT_MEDIA_ALBUM_ID",
      KEY_PICK_IMAGES_HIGHLIGHT_SEARCH_TEXT_QUERY = "android.provider.media.key.PICK_IMAGES_HIGHLIGHT_SEARCH_TEXT_QUERY",
      KEY_PICK_IMAGES_HIGHLIGHT_TYPE = "android.provider.media.key.PICK_IMAGES_HIGHLIGHT_TYPE",
      MEDIA_IGNORE_FILENAME = ".nomedia", MEDIA_SCANNER_VOLUME = "volume",
      META_DATA_REVIEW_GALLERY_PREWARM_SERVICE = "android.media.review_gallery_prewarm_service",
      META_DATA_STILL_IMAGE_CAMERA_PREWARM_SERVICE = "android.media.still_image_camera_preview_service",
      PICK_IMAGES_HIGHLIGHT_ALBUM_CAMERA = "android.provider.media.PICK_IMAGES_HIGHLIGHT_ALBUM_CAMERA",
      PICK_IMAGES_HIGHLIGHT_ALBUM_DOWNLOADS = "android.provider.media.PICK_IMAGES_HIGHLIGHT_ALBUM_DOWNLOADS",
      PICK_IMAGES_HIGHLIGHT_ALBUM_FAVORITES = "android.provider.media.PICK_IMAGES_HIGHLIGHT_ALBUM_FAVORITES",
      PICK_IMAGES_HIGHLIGHT_ALBUM_SCREENSHOTS = "android.provider.media.PICK_IMAGES_HIGHLIGHT_ALBUM_SCREENSHOTS",
      PICK_IMAGES_HIGHLIGHT_ALBUM_VIDEOS = "android.provider.media.PICK_IMAGES_HIGHLIGHT_ALBUM_VIDEOS",
      QUERY_ARG_INCLUDE_RECENTLY_UNMOUNTED_VOLUMES = "android:query-arg-recently-unmounted-volumes",
      QUERY_ARG_LATEST_SELECTION_ONLY = "android:query-arg-latest-selection-only",
      QUERY_ARG_MATCH_FAVORITE = "android:query-arg-match-favorite",
      QUERY_ARG_MATCH_PENDING = "android:query-arg-match-pending",
      QUERY_ARG_MATCH_TRASHED = "android:query-arg-match-trashed",
      QUERY_ARG_MEDIA_STANDARD_SORT_ORDER = "android:query-arg-media-standard-sort-order",
      QUERY_ARG_RELATED_URI = "android:query-arg-related-uri", UNKNOWN_STRING = "<unknown>",
      VOLUME_EXTERNAL = "external", VOLUME_EXTERNAL_PRIMARY = "external_primary", VOLUME_INTERNAL = "internal";
  public static final int MATCH_DEFAULT = 0, MATCH_EXCLUDE = 2, MATCH_INCLUDE = 1, MATCH_ONLY = 3,
      PICK_IMAGES_HIGHLIGHT_TYPE_COLLAPSED = 0, PICK_IMAGES_HIGHLIGHT_TYPE_EXPANDED = 1, PICK_IMAGES_TAB_ALBUMS = 0,
      PICK_IMAGES_TAB_IMAGES = 1;
  public static final Uri AUTHORITY_URI = Uri.parse("content://media");
  private static final Set<String> VOLUMES = java.util.Collections.singleton(VOLUME_EXTERNAL_PRIMARY);

  public MediaStore() {}
  public static native boolean canManageMedia(Context context);
  public static Set<String> getExternalVolumeNames(Context context) { return new ArraySet<>(VOLUMES); }
  public static Set<String> getRecentExternalVolumeNames(Context context) { return new ArraySet<>(VOLUMES); }
  public static String getVolumeName(Uri uri) {
    List<String> path = uri.getPathSegments();
    if (AUTHORITY.equals(uri.getAuthority()) && !path.isEmpty()) return path.get(0);
    throw new IllegalArgumentException("Missing volume name: " + uri);
  }
  public static String getVersion(Context context) { return getVersion(context, VOLUME_EXTERNAL_PRIMARY); }
  public static String getVersion(Context context, String volume) { return known(volume) + ":" + generation(volume); }
  public static long getGeneration(Context context, String volume) { known(volume); return generation(volume); }
  private static native long generation(String volume);
  private static String known(String volume) {
    if (volume.equals(VOLUME_INTERNAL) || volume.equals(VOLUME_EXTERNAL) || volume.equals(VOLUME_EXTERNAL_PRIMARY)) return volume;
    throw new IllegalArgumentException("Volume " + volume + " not found");
  }
  public static Uri getMediaScannerUri() { return Uri.parse("content://media/none/media_scanner"); }
  public static int getPickImagesMaxLimit() { return 100; }
  public static Uri setIncludePending(Uri uri) { return uri.buildUpon().appendQueryParameter("includePending", "1").build(); }
  public static Uri setRequireOriginal(Uri uri) { return uri.buildUpon().appendQueryParameter("requireOriginal", "1").build(); }
  public static boolean getRequireOriginal(Uri uri) {
    String value = uri.getQueryParameter("requireOriginal");
    return value != null && !value.equals("0");
  }
  public static ParcelFileDescriptor openFileDescriptor(ContentResolver resolver, Uri uri, String mode, CancellationSignal cancel) throws FileNotFoundException {
    return resolver.openFileDescriptor(uri, mode, cancel);
  }
  public static AssetFileDescriptor openAssetFileDescriptor(ContentResolver resolver, Uri uri, String mode, CancellationSignal cancel) throws FileNotFoundException {
    return resolver.openAssetFileDescriptor(uri, mode, cancel);
  }
}
