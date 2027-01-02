package android.icu.util;

import java.util.Arrays;

/** How a country measures. */
public final class LocaleData {
  private LocaleData() {}
  public static final class MeasurementSystem {
    public static final MeasurementSystem SI = new MeasurementSystem(), US = new MeasurementSystem(), UK = new MeasurementSystem();
    private MeasurementSystem() {}
  }
  public static final MeasurementSystem getMeasurementSystem(ULocale locale) {
    String asked = locale.getUnicodeLocaleType("ms");
    if (asked != null) return asked.equals("ussystem") ? MeasurementSystem.US : asked.equals("uksystem") ? MeasurementSystem.UK : MeasurementSystem.SI;
    String country = ULocale.addLikelySubtags(locale).getCountry();
    return Arrays.asList("US", "LR", "MM", "PR").contains(country) ? MeasurementSystem.US : country.equals("GB") ? MeasurementSystem.UK : MeasurementSystem.SI;
  }
}
