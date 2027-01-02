package dev.apksim.art;

/** The public strings of the platform (android.R.string), in English only. Their index is negative: ~id. */
final class SystemText {
  private static final String[] TEXT = {
      "Cancel", "Copy", "Copy URL", "Cut", "Voicemail", "MSISDN1", "(No phone number)", // 0x01040000
      "The page could not be opened because the URL is invalid.", "The protocol isn\u2019t supported.", "Cancel", "OK", "Paste",
      "Search", "Select all", "<Unknown>", "<Untitled>", "OK", "Can\u2019t play this video.", "Video problem", "OK", "Attention",
      "This video isn\u2019t valid for streaming to this device.", "Select text", "999+", "Fingerprint icon", "Paste as plain text",
      "Autofill"};

  private SystemText() {}

  static Resources.Value value(int id) {
    int index = id & 0xffff;
    return index < TEXT.length ? new Resources.Value(3, ~index) : null;
  }

  static String at(int index) { return TEXT[~index]; }
}
