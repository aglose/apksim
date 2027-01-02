package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.icu.number.*;
import android.icu.text.MeasureFormat;
import android.icu.text.PluralRules;
import android.icu.util.Currency;
import android.icu.util.Measure;
import android.icu.util.MeasureUnit;
import android.net.wifi.WifiManager;
import android.util.Base64;
import android.util.Base64InputStream;
import android.util.Base64OutputStream;
import android.util.CloseGuard;
import java.io.*;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Array;
import java.lang.reflect.Field;
import java.math.BigDecimal;
import java.util.Arrays;
import java.util.Locale;

/** Measures, plural rules and number formats of android.icu, and the smaller platform classes around them. */
public final class Units {
  public static void run(Context context) throws Exception {
    plurals();
    measures();
    numbers();
    wifi(context);
    streams();
    reflection();
    files(context);
  }

  private static String kinds(String language, String... numbers) {
    PluralRules rules = PluralRules.forLocale(Locale.forLanguageTag(language));
    StringBuilder out = new StringBuilder();
    for (String n : numbers) out.append(rules.select(Double.parseDouble(n))).append(' ');
    return out.toString().trim();
  }
  private static void plurals() {
    same("other one other other", kinds("en", "0", "1", "1.5", "2"));
    same("one one one other many", kinds("fr", "0", "1", "1.5", "2", "1000000"));
    same("one few many many one few many other", kinds("ru", "1", "2", "5", "11", "21", "22", "25", "1.5"));
    same("one few many many many other", kinds("pl", "1", "2", "5", "12", "21", "1.5"));
    same("zero one two few many other", kinds("ar", "0", "1", "2", "3", "11", "100"));
    same("other", kinds("ja", "1"));
    PluralRules places = PluralRules.forLocale(android.icu.util.ULocale.US, PluralRules.PluralType.ORDINAL);
    same("one two few other other other one", places.select(1) + " " + places.select(2) + " " + places.select(3) + " " + places.select(4) + " " + places.select(11) + " " + places.select(13) + " " + places.select(21));
    same("[one, other]", PluralRules.forLocale(Locale.US).getKeywords().toString());
  }

  private static String plain(CharSequence s) { return s.toString().replace('\u202f', ' ').replace('\u00a0', ' '); }
  private static String measure(Locale locale, MeasureFormat.FormatWidth width, Measure... m) { return plain(MeasureFormat.getInstance(locale, width).formatMeasures(m)); }
  private static void measures() {
    Measure[] time = {new Measure(1, MeasureUnit.HOUR), new Measure(23, MeasureUnit.MINUTE), new Measure(5.5, MeasureUnit.SECOND)};
    same("1 hour, 23 minutes, 5.5 seconds", measure(Locale.US, MeasureFormat.FormatWidth.WIDE, time));
    same("1 hr, 23 min, 5.5 sec", measure(Locale.US, MeasureFormat.FormatWidth.SHORT, time));
    same("1h 23m 5.5s", measure(Locale.US, MeasureFormat.FormatWidth.NARROW, time));
    same("1:23:05.5", measure(Locale.US, MeasureFormat.FormatWidth.NUMERIC, time));
    same("2,500.5 km", measure(Locale.US, MeasureFormat.FormatWidth.SHORT, new Measure(2500.5, MeasureUnit.KILOMETER)));
    same("2.500,5 km", measure(Locale.GERMANY, MeasureFormat.FormatWidth.SHORT, new Measure(2500.5, MeasureUnit.KILOMETER)));
    same("1 foot", measure(Locale.US, MeasureFormat.FormatWidth.WIDE, new Measure(1, MeasureUnit.FOOT)));
    MeasureFormat f = MeasureFormat.getInstance(Locale.US, MeasureFormat.FormatWidth.SHORT);
    same("5 mph", f.formatMeasurePerUnit(new Measure(5, MeasureUnit.MILE), MeasureUnit.HOUR, new StringBuilder(), new java.text.FieldPosition(0)).toString());
    same("5 mm/h", f.formatMeasurePerUnit(new Measure(5, MeasureUnit.MILLIMETER), MeasureUnit.HOUR, new StringBuilder(), new java.text.FieldPosition(0)).toString());
    same("hPa", f.getUnitDisplayName(MeasureUnit.HECTOPASCAL));
    fails(UnsupportedOperationException.class, () -> measure(Locale.JAPAN, MeasureFormat.FormatWidth.WIDE, new Measure(1, MeasureUnit.HOUR)));
    yes(MeasureUnit.getAvailable().contains(MeasureUnit.KILOMETER) && MeasureUnit.forIdentifier("hour").equals(MeasureUnit.HOUR), "units");
  }

  private static void numbers() {
    LocalizedNumberFormatter us = NumberFormatter.withLocale(Locale.US);
    same("1,234.567891", us.format(1234.5678912).toString());
    same("20°C", us.unit(MeasureUnit.CELSIUS).precision(Precision.integer()).format(19.6).toString());
    same("20 °C", plain(NumberFormatter.withLocale(Locale.FRANCE).unit(MeasureUnit.CELSIUS).precision(Precision.integer()).format(19.6)));
    same("20 degrees Celsius", us.unit(MeasureUnit.CELSIUS).unitWidth(NumberFormatter.UnitWidth.FULL_NAME).format(20).toString());
    same("+5", us.sign(NumberFormatter.SignDisplay.ALWAYS).format(5).toString());
    same("0", us.sign(NumberFormatter.SignDisplay.EXCEPT_ZERO).format(0).toString());
    same("-5", us.sign(NumberFormatter.SignDisplay.EXCEPT_ZERO).format(-5).toString());
    same("3.10", us.precision(Precision.fixedFraction(2)).format(3.1).toString());
    same("1,230", us.precision(Precision.maxSignificantDigits(3)).format(1234).toString());
    same("1.5", us.precision(Precision.increment(new BigDecimal("0.5"))).format(1.3).toString());
    same("5 mm/h", us.unit(MeasureUnit.MILLIMETER).perUnit(MeasureUnit.HOUR).format(5).toString());
    same("12%", us.unit(MeasureUnit.PERCENT).format(12).toString());
    same("$1,234.50", us.unit(Currency.getInstance("USD")).format(1234.5).toString());
    same("-$5.00", us.unit(Currency.getInstance("USD")).format(-5).toString());
    same("1.234,50 €", plain(NumberFormatter.withLocale(Locale.GERMANY).unit(Currency.getInstance("EUR")).format(1234.5)));
    same("1.2K", us.notation(Notation.compactShort()).format(1234).toString());
    same("1234", us.grouping(NumberFormatter.GroupingStrategy.OFF).format(1234).toString());
    // What androidx.core asks for the temperature unit of a region.
    same(MeasureUnit.FAHRENHEIT, NumberFormatter.with().usage("weather").unit(MeasureUnit.CELSIUS).locale(Locale.US).format(1).getOutputUnit());
    same(MeasureUnit.CELSIUS, NumberFormatter.with().usage("weather").unit(MeasureUnit.CELSIUS).locale(Locale.FRANCE).format(1).getOutputUnit());
    same("68°F", us.unit(MeasureUnit.CELSIUS).usage("weather").format(20).toString());
  }

  private static void wifi(Context context) {
    WifiManager wifi = context.getSystemService(WifiManager.class);
    yes(wifi.isWifiEnabled() && wifi.getWifiState() == WifiManager.WIFI_STATE_ENABLED, "wifi");
    same(WifiManager.UNKNOWN_SSID, wifi.getConnectionInfo().getSSID());
    same(4, WifiManager.calculateSignalLevel(wifi.getConnectionInfo().getRssi(), 5));
    WifiManager.WifiLock lock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "fixture");
    lock.acquire();
    lock.acquire();
    lock.release();
    yes(lock.isHeld(), "counted");
    lock.release();
    yes(!lock.isHeld(), "released");
    fails(RuntimeException.class, lock::release);
    CloseGuard guard = new CloseGuard();
    guard.open("close");
    guard.close();
    guard.warnIfOpen();
  }

  private static void streams() throws Exception {
    byte[] data = new byte[10000];
    new java.util.Random(7).nextBytes(data);
    for (int flags : new int[]{Base64.DEFAULT, Base64.NO_WRAP, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP}) {
      ByteArrayOutputStream text = new ByteArrayOutputStream();
      try (OutputStream out = new Base64OutputStream(text, flags)) { out.write(data[0]); out.write(data, 1, 4998); out.write(data, 4999, 5001); }
      same(Base64.encodeToString(data, flags), text.toString("US-ASCII"));
      try (InputStream in = new Base64InputStream(new ByteArrayInputStream(text.toByteArray()), flags)) { yes(Arrays.equals(data, in.readAllBytes()), "decoded " + flags); }
    }
    fails(IOException.class, () -> new Base64InputStream(new ByteArrayInputStream("a*b=".getBytes()), 0).read());
  }

  @Retention(RetentionPolicy.RUNTIME) @java.lang.annotation.Repeatable(Marks.class) @interface Mark { String value(); }
  @Retention(RetentionPolicy.RUNTIME) @interface Marks { Mark[] value(); }
  @Mark("one") public static class Fields { public int count = 1; public boolean on; public byte small; public static long total; @Mark("a") @Mark("b") public void take(@Mark("p") int first, String... second) {} }
  private static void reflection() throws Exception {
    Fields o = new Fields();
    Field count = Fields.class.getField("count");
    count.setInt(o, 7);
    Fields.class.getField("on").setBoolean(o, true);
    Fields.class.getField("small").setByte(o, (byte) -3);
    Fields.class.getField("total").setLong(null, 1L << 40);
    yes(o.count == 7 && o.on && o.small == -3 && Fields.total == 1L << 40 && Fields.class.getField("small").getByte(o) == -3 && count.getLong(o) == 7, "fields");
    fails(NoSuchFieldException.class, () -> Fields.class.getField("none"));
    fails(IllegalArgumentException.class, () -> count.setLong(o, 5));
    same("one", Fields.class.getAnnotationsByType(Mark.class)[0].value());
    java.lang.reflect.Parameter[] parameters = Fields.class.getMethod("take", int.class, String[].class).getParameters();
    same("b", Fields.class.getMethod("take", int.class, String[].class).getAnnotationsByType(Mark.class)[1].value());
    yes(parameters.length == 2 && parameters[1].getType() == String[].class && parameters[1].isVarArgs() && parameters[0].getName().equals("arg0") && !parameters[0].isNamePresent(), "parameters");
    same("int arg0, java.lang.String... arg1", parameters[0] + ", " + parameters[1]);
    same("p", parameters[0].getAnnotation(Mark.class).value());
    same((byte) 5, Array.getByte(new byte[]{5}, 0));
    yes(Thread.currentThread().getThreadGroup().activeGroupCount() >= 0, "groups");
    Package p = Units.class.getPackage();
    yes(p == null || p.getImplementationVersion() == null, "package");
  }

  private static void files(Context context) throws Exception {
    File file = new File(context.getFilesDir(), "units");
    try (FileOutputStream out = new FileOutputStream(file)) { out.write("0123456789".getBytes()); }
    try (FileInputStream in = new FileInputStream(file)) { same(4L, in.skip(4)); same('4', (char) in.read()); }
    try (RandomAccessFile in = new RandomAccessFile(file, "r")) {
      byte[] b = new byte[4];
      in.readFully(b);
      in.readFully(b, 1, 3);
      same("0456", new String(b));
      fails(EOFException.class, () -> in.readFully(new byte[9]));
    }
    try (java.net.URLClassLoader loader = new java.net.URLClassLoader(new java.net.URL[0])) { same(0, loader.getURLs().length); }
    java.util.ResourceBundle.Control control = new java.util.ResourceBundle.Control() {
      @Override public java.util.ResourceBundle newBundle(String name, Locale locale, String format, ClassLoader loader, boolean reload) {
        return new java.util.ListResourceBundle() { @Override protected Object[][] getContents() { return new Object[][]{{"key", "from " + name}}; } };
      }
    };
    same("from any", java.util.ResourceBundle.getBundle("any", Locale.ROOT, Units.class.getClassLoader(), control).getString("key"));
    fails(java.util.MissingResourceException.class, () -> java.util.ResourceBundle.getBundle("fixture.none", java.util.ResourceBundle.Control.getControl(java.util.ResourceBundle.Control.FORMAT_DEFAULT)));
  }
}
