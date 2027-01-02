package android.os.storage;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Environment;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.UserHandle;
import android.provider.DocumentsContract;
import java.io.File;
import java.util.UUID;

/** The phone's shared storage, its only volume. */
public final class StorageVolume implements Parcelable {
  public static final String EXTRA_STORAGE_VOLUME = "android.os.storage.extra.STORAGE_VOLUME";
  StorageVolume() {}
  public String getDescription(Context context) { return "Internal shared storage"; }
  public File getDirectory() { return Environment.getExternalStorageDirectory(); }
  public String getMediaStoreVolumeName() { return "external_primary"; }
  public UserHandle getOwner() { return Process.myUserHandle(); }
  public String getState() { return Environment.MEDIA_MOUNTED; }
  public String getUuid() { return null; } // only a removable volume has a FAT label
  public UUID getStorageUuid() { return StorageManager.UUID_DEFAULT; }
  public boolean isPrimary() { return true; }
  public boolean isEmulated() { return true; }
  public boolean isRemovable() { return false; }
  public Intent createAccessIntent(String directory) { return null; }
  public Intent createOpenDocumentTreeIntent() {
    Uri root = DocumentsContract.buildRootUri("com.android.externalstorage.documents", "primary");
    return new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).putExtra(DocumentsContract.EXTRA_INITIAL_URI, root).putExtra("android.content.extra.SHOW_ADVANCED", true);
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {}
  public static final Parcelable.Creator<StorageVolume> CREATOR = new Parcelable.Creator<StorageVolume>() {
    @Override public StorageVolume createFromParcel(Parcel in) { return new StorageVolume(); }
    @Override public StorageVolume[] newArray(int size) { return new StorageVolume[size]; }
  };
  @Override public boolean equals(Object o) { return o instanceof StorageVolume; }
  @Override public int hashCode() { return getDirectory().hashCode(); }
  @Override public String toString() { return "StorageVolume: " + getDescription(null); }
}
