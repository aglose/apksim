package dev.apksim.art;

import java.util.Locale;

/** CLDR cardinal plural categories for whole numbers, as the bag keys of a plurals resource. */
final class Plurals {
  private static final int OTHER = 0x01000004, ZERO = 0x01000005, ONE = 0x01000006, TWO = 0x01000007, FEW = 0x01000008, MANY = 0x01000009;

  static int key(Locale locale, int n) {
    n = Math.abs(n);
    int ten = n % 10, hundred = n % 100;
    return switch (new Locale(locale.getLanguage()).getLanguage()) {
      case "ja", "zh", "ko", "vi", "th", "id", "in", "ms", "lo", "my", "km", "bo", "dz", "ig", "yo", "wo" -> OTHER;
      case "fr", "pt", "hy", "ff", "kab" -> n == 0 || n == 1 ? ONE : n != 0 && n % 1_000_000 == 0 ? MANY : OTHER;
      case "es", "it", "ca" -> n == 1 ? ONE : n != 0 && n % 1_000_000 == 0 ? MANY : OTHER;
      case "hi", "bn", "gu", "kn", "zu", "am", "fa", "as", "pa", "ak", "ln", "mg", "si" -> n == 0 || n == 1 ? ONE : OTHER;
      case "ru", "uk", "be" -> ten == 1 && hundred != 11 ? ONE
          : ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14) ? FEW : MANY;
      case "sr", "hr", "bs", "sh" -> ten == 1 && hundred != 11 ? ONE
          : ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14) ? FEW : OTHER;
      case "pl" -> n == 1 ? ONE : ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14) ? FEW : MANY;
      case "cs", "sk" -> n == 1 ? ONE : n >= 2 && n <= 4 ? FEW : OTHER;
      case "sl" -> hundred == 1 ? ONE : hundred == 2 ? TWO : hundred == 3 || hundred == 4 ? FEW : OTHER;
      case "lt" -> ten == 1 && (hundred < 11 || hundred > 19) ? ONE : ten >= 2 && (hundred < 11 || hundred > 19) ? FEW : OTHER;
      case "lv" -> ten == 0 || hundred >= 11 && hundred <= 19 ? ZERO : ten == 1 && hundred != 11 ? ONE : OTHER;
      case "ro", "mo" -> n == 1 ? ONE : n == 0 || hundred >= 2 && hundred <= 19 ? FEW : OTHER;
      case "ar" -> n == 0 ? ZERO : n == 1 ? ONE : n == 2 ? TWO : hundred >= 3 && hundred <= 10 ? FEW : hundred >= 11 ? MANY : OTHER;
      case "he", "iw" -> n == 1 ? ONE : n == 2 ? TWO : OTHER;
      case "ga" -> n == 1 ? ONE : n == 2 ? TWO : n >= 3 && n <= 6 ? FEW : n >= 7 && n <= 10 ? MANY : OTHER;
      case "cy" -> n == 0 ? ZERO : n == 1 ? ONE : n == 2 ? TWO : n == 3 ? FEW : n == 6 ? MANY : OTHER;
      case "mt" -> n == 1 ? ONE : n == 2 ? TWO : n == 0 || hundred >= 3 && hundred <= 10 ? FEW : hundred >= 11 && hundred <= 19 ? MANY : OTHER;
      case "is", "mk" -> ten == 1 && hundred != 11 ? ONE : OTHER;
      case "da", "en", "de", "nl", "sv", "fi" -> n == 1 ? ONE : OTHER;
      default -> n == 1 ? ONE : OTHER;
    };
  }
}
