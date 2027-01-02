package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.icu.lang.UCharacter;
import android.icu.lang.UProperty;
import android.icu.text.*;
import android.icu.util.*;
import android.text.format.DateUtils;
import android.text.format.Formatter;
import java.util.Arrays;
import java.util.Date;
import java.util.Locale;

/** android.icu, checked against what ICU documents and CLDR says. */
public final class Icu {
  // CLDR writes a narrow no-break space before AM since version 42.
  private static String plain(String s) { return s.replace('\u202f', ' ').replace('\u00a0', ' '); }

  public static void run(Context context) throws Exception {
    locales();
    dates();
    numbers();
    texts();
    formats(context);
  }

  private static void locales() {
    same("en_US", ULocale.forLocale(Locale.US).toString());
    same("zh_Hant_TW", ULocale.addLikelySubtags(ULocale.forLanguageTag("zh-TW")).getName());
    same("Arab", ULocale.addLikelySubtags(new ULocale("ar")).getScript());
    same("en", ULocale.minimizeSubtags(ULocale.forLanguageTag("en-Latn-US")).getName());
    ULocale l = new ULocale.Builder().setLanguageTag("de-DE").setUnicodeLocaleKeyword("nu", "latn").setUnicodeLocaleKeyword("ca", "gregory").build();
    same("de-DE-u-ca-gregory-nu-latn", l.toLanguageTag());
    same("gregorian", l.getKeywordValue("calendar"));
    same("de_DE@calendar=gregorian;numbers=latn", l.getName());
    same(l, new ULocale("de_DE@calendar=gregorian;numbers=latn"));
    yes(new ULocale("he").isRightToLeft() && !ULocale.US.isRightToLeft(), "direction");
    yes(LocaleData.getMeasurementSystem(ULocale.US) == LocaleData.MeasurementSystem.US && LocaleData.getMeasurementSystem(ULocale.GERMANY) == LocaleData.MeasurementSystem.SI, "measures");
  }

  private static String at(String skeleton, Locale locale) {
    DateFormat f = DateFormat.getInstanceForSkeleton(skeleton, locale);
    f.setTimeZone(TimeZone.getTimeZone("UTC"));
    return plain(f.format(new Date(1709211909000L))); // Thursday, 29 February 2024, 13:05:09
  }
  private static void dates() throws Exception {
    same("February 2024", at("yMMMM", Locale.US));
    same("Feb 29, 2024", at("yMMMd", Locale.US));
    same("Thu, Feb 29", at("MMMEd", Locale.US));
    same("Thursday, February 29, 2024", at("yMMMMEEEEd", Locale.US));
    same("2/29/2024", at("yMd", Locale.US));
    same("1:05 PM", at("jm", Locale.US));
    same("13:05", at("Hm", Locale.US));
    same("13:05", at("jm", Locale.GERMANY));
    same("29. Februar 2024", at("yMMMMd", Locale.GERMANY));
    same("Feb 29, 2024, 1:05 PM", at("yMMMdjm", Locale.US));
    same("h:mm a", plain(DateTimePatternGenerator.getInstance(Locale.US).getBestPattern("jm")));
    same("Thursday", at("EEEE", Locale.US));
    same(DateFormat.HourCycle.HOUR_CYCLE_12, DateTimePatternGenerator.getInstance(Locale.US).getDefaultHourCycle());
    same(DateFormat.HourCycle.HOUR_CYCLE_23, DateTimePatternGenerator.getInstance(Locale.FRANCE).getDefaultHourCycle());
    SimpleDateFormat f = new SimpleDateFormat("y-MM-dd cccc", Locale.US);
    f.setTimeZone(TimeZone.GMT_ZONE);
    same("2024-02-29 Thursday", f.format(new Date(1709211909000L)));
    same("y-MM-dd cccc", f.toPattern());
    SimpleDateFormat parse = new SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US);
    parse.setTimeZone(TimeZone.getTimeZone("UTC"));
    same(1709211900000L, parse.parse("2024-02-29 13:05").getTime());
    DateFormat sentence = DateFormat.getInstanceForSkeleton("MMMM", Locale.FRANCE);
    sentence.setContext(DisplayContext.CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE);
    sentence.setTimeZone(TimeZone.getTimeZone("UTC"));
    same("F\u00e9vrier", sentence.format(new Date(1709211909000L)));
    Calendar c = Calendar.getInstance(TimeZone.getTimeZone("UTC"), ULocale.US);
    c.setTimeInMillis(1709211909000L);
    c.add(Calendar.YEAR, 1);
    same("gregorian 28", c.getType() + " " + c.get(Calendar.DATE));
    same("Etc/Unknown", TimeZone.getTimeZone("Nowhere/None").getID());
    same(3600000, TimeZone.getTimeZone("Europe/Paris").getOffset(1709211909000L));
  }

  private static void numbers() throws Exception {
    same("[0, 1, 2, 3, 4, 5, 6, 7, 8, 9]", Arrays.toString(DecimalFormatSymbols.getInstance(Locale.US).getDigitStrings()));
    same("1,234.568", NumberFormat.getInstance(Locale.US).format(1234.5678));
    same("1.234,50 \u20ac", plain(NumberFormat.getCurrencyInstance(Locale.GERMANY).format(1234.5)));
    NumberFormat yen = NumberFormat.getCurrencyInstance(Locale.US);
    yen.setCurrency(Currency.getInstance("JPY"));
    same("\u00a51,234", yen.format(1234.5)); // half goes to the even one
    same("US Dollar", Currency.getInstance("USD").getName(ULocale.US, Currency.LONG_NAME, null));
    DecimalFormat d = (DecimalFormat) NumberFormat.getInstance(ULocale.US);
    d.setMaximumSignificantDigits(3);
    same("1,230", d.format(1234));
    same("0.0123", d.format(.012345));
    same("+1.5", new DecimalFormat("+0.0;-0.0", new DecimalFormatSymbols(Locale.US)).format(1.5));
    CompactDecimalFormat k = CompactDecimalFormat.getInstance(Locale.US, CompactDecimalFormat.CompactStyle.SHORT);
    same("950 1.2K 12K 1.2M", k.format(950) + " " + k.format(1234) + " " + k.format(12345) + " " + k.format(1200000));
    same("1.2 thousand", CompactDecimalFormat.getInstance(Locale.US, CompactDecimalFormat.CompactStyle.LONG).format(1234));
    same("latn", NumberingSystem.getInstance(ULocale.US).getName());
    same(12.5, NumberFormat.getInstance(Locale.GERMANY).parse("12,5").doubleValue());
    same("duration-hour", MeasureUnit.HOUR.toString());
  }

  private static void texts() {
    RuleBasedCollator c = (RuleBasedCollator) Collator.getInstance(Locale.US);
    yes(c.compare("item 10", "item 9") < 0, "by letter");
    c.setNumericCollation(true);
    yes(c.compare("item 10", "item 9") > 0 && c.compare("item 9", "item 9b") < 0, "by number");
    c.setStrength(Collator.PRIMARY);
    same(0, c.compare("e", "\u00c9"));
    BreakIterator w = BreakIterator.getWordInstance(Locale.US);
    w.setText("two 22");
    same(3, w.first() + w.next());
    same(BreakIterator.WORD_LETTER, w.getRuleStatus());
    w.next();
    same(BreakIterator.WORD_NONE, w.getRuleStatus());
    same(6, w.next());
    same(BreakIterator.WORD_NUMBER, w.getRuleStatus());
    same("\u0130", UCharacter.toUpperCase(new Locale("tr"), "i"));
    yes(UCharacter.hasBinaryProperty('a', UProperty.ALPHABETIC) && UCharacter.isUWhiteSpace(' '), "properties");
    same("LATIN SMALL LETTER A", UCharacter.getName('a'));
  }

  private static void formats(Context context) {
    same("512 B|1.23 MB|1.2 MB|12 MB|1.00 GB", Formatter.formatFileSize(context, 512) + "|" + Formatter.formatFileSize(context, 1234567) + "|" + Formatter.formatShortFileSize(context, 1234567)
        + "|" + Formatter.formatShortFileSize(context, 12345678) + "|" + Formatter.formatFileSize(context, 1000000000));
    same("01:05|1:01:05", DateUtils.formatElapsedTime(65) + "|" + DateUtils.formatElapsedTime(3665));
    long at = 1709211909000L, minute = DateUtils.MINUTE_IN_MILLIS;
    same("5 minutes ago", DateUtils.getRelativeTimeSpanString(at, at + 5 * minute, minute));
    same("In 1 hour", DateUtils.getRelativeTimeSpanString(at + 60 * minute, at, minute));
    same("0 minutes ago", DateUtils.getRelativeTimeSpanString(at, at + 5000, minute));
    same("5 min. ago", DateUtils.getRelativeTimeSpanString(at, at + 5 * minute, minute, DateUtils.FORMAT_ABBREV_RELATIVE));
    same("Yesterday", DateUtils.getRelativeTimeSpanString(at, at + DateUtils.DAY_IN_MILLIS, DateUtils.DAY_IN_MILLIS));
    int utc = DateUtils.FORMAT_UTC;
    same("February 29, 2024", DateUtils.formatDateTime(context, at, DateUtils.FORMAT_SHOW_DATE | utc));
    same("Thu, Feb 29", DateUtils.formatDateTime(context, at, DateUtils.FORMAT_SHOW_DATE | DateUtils.FORMAT_NO_YEAR | DateUtils.FORMAT_SHOW_WEEKDAY | DateUtils.FORMAT_ABBREV_ALL | utc));
    same("1:05 \u2013 2:05 PM", plain(DateUtils.formatDateRange(context, at, at + 60 * minute, DateUtils.FORMAT_SHOW_TIME | DateUtils.FORMAT_12HOUR | utc)));
    same("1:05 PM", plain(DateUtils.formatDateTime(context, at, DateUtils.FORMAT_SHOW_TIME | utc)));
  }
}
