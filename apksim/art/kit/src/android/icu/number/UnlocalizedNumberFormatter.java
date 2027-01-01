package android.icu.number;

import android.icu.util.ULocale;
import java.util.Locale;

/** A number format whose language is still to be named. */
public class UnlocalizedNumberFormatter extends NumberFormatterSettings<UnlocalizedNumberFormatter> {
  UnlocalizedNumberFormatter() {}
  public LocalizedNumberFormatter locale(Locale locale) { return new LocalizedNumberFormatter(this, locale); }
  public LocalizedNumberFormatter locale(ULocale locale) { return locale(locale.toLocale()); }
}
