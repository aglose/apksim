package android.provider;

import android.content.ContentResolver;
import android.content.ContentUris;
import android.database.Cursor;
import android.net.Uri;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;

/** The helpers of ContactsContract.Contacts, which the engine answers with these: they ask the contacts provider, if the device has one. */
final class ContactLookups {
  private static final Uri CONTACTS = Uri.parse("content://com.android.contacts/contacts"), LOOKUP = Uri.withAppendedPath(CONTACTS, "lookup");
  private ContactLookups() {}

  static Uri getLookupUri(long id, String key) { return key == null || key.isEmpty() ? null : ContentUris.withAppendedId(Uri.withAppendedPath(LOOKUP, key), id); }
  static Uri getLookupUri(ContentResolver resolver, Uri contact) {
    try (Cursor c = resolver.query(contact, new String[]{"lookup", "_id"}, null, null, null)) {
      return c != null && c.moveToFirst() ? getLookupUri(c.getLong(1), c.getString(0)) : null;
    }
  }
  static Uri lookupContact(ContentResolver resolver, Uri lookup) {
    if (lookup == null) return null;
    try (Cursor c = resolver.query(lookup, new String[]{"_id"}, null, null, null)) {
      return c != null && c.moveToFirst() ? ContentUris.withAppendedId(CONTACTS, c.getLong(0)) : null;
    }
  }
  static InputStream openContactPhotoInputStream(ContentResolver resolver, Uri contact) { return openContactPhotoInputStream(resolver, contact, false); }
  static InputStream openContactPhotoInputStream(ContentResolver resolver, Uri contact, boolean large) {
    if (large) try { return resolver.openInputStream(Uri.withAppendedPath(contact, "display_photo")); } catch (IOException none) { /* the small one, then */ }
    try (Cursor c = resolver.query(Uri.withAppendedPath(contact, "photo"), new String[]{"data15"}, null, null, null)) {
      byte[] data = c != null && c.moveToFirst() ? c.getBlob(0) : null;
      return data == null ? null : new ByteArrayInputStream(data);
    }
  }
  static boolean isProfileId(long id) { return id >= Long.MAX_VALUE - 0xffffffffL; }
}
