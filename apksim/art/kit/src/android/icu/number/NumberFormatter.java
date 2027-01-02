package android.icu.number;

import android.icu.util.ULocale;
import java.util.Locale;

/** Where a number format without a class of its own begins: NumberFormatter.with().unit(...).locale(...).format(5). */
public final class NumberFormatter {
  private NumberFormatter() {}
  public enum UnitWidth { NARROW, SHORT, FULL_NAME, ISO_CODE, FORMAL, VARIANT, HIDDEN }
  public enum SignDisplay { AUTO, ALWAYS, NEVER, ACCOUNTING, ACCOUNTING_ALWAYS, EXCEPT_ZERO, ACCOUNTING_EXCEPT_ZERO, NEGATIVE, ACCOUNTING_NEGATIVE }
  public enum GroupingStrategy { OFF, MIN2, AUTO, ON_ALIGNED, THOUSANDS }
  public enum DecimalSeparatorDisplay { AUTO, ALWAYS }
  public enum RoundingPriority { RELAXED, STRICT }
  public enum TrailingZeroDisplay { AUTO, HIDE_IF_WHOLE }
  public static UnlocalizedNumberFormatter with() { return new UnlocalizedNumberFormatter(); }
  public static LocalizedNumberFormatter withLocale(Locale locale) { return with().locale(locale); }
  public static LocalizedNumberFormatter withLocale(ULocale locale) { return with().locale(locale); }
}
