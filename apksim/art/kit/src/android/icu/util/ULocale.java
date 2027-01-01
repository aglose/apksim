package android.icu.util;

import java.io.Serializable;
import java.util.*;

/** A locale with ICU's names. It holds the java.util.Locale that means the same. */
public final class ULocale implements Serializable, Comparable<ULocale> {
  public enum Category { DISPLAY, FORMAT }
  public static final char PRIVATE_USE_EXTENSION = 'x', UNICODE_LOCALE_EXTENSION = 'u';
  public static final ULocale ROOT = new ULocale(Locale.ROOT), ENGLISH = new ULocale(Locale.ENGLISH), US = new ULocale(Locale.US), UK = new ULocale(Locale.UK),
      CANADA = new ULocale(Locale.CANADA), CANADA_FRENCH = new ULocale(Locale.CANADA_FRENCH), FRENCH = new ULocale(Locale.FRENCH), FRANCE = new ULocale(Locale.FRANCE),
      GERMAN = new ULocale(Locale.GERMAN), GERMANY = new ULocale(Locale.GERMANY), ITALIAN = new ULocale(Locale.ITALIAN), ITALY = new ULocale(Locale.ITALY),
      JAPANESE = new ULocale(Locale.JAPANESE), JAPAN = new ULocale(Locale.JAPAN), KOREAN = new ULocale(Locale.KOREAN), KOREA = new ULocale(Locale.KOREA),
      CHINESE = new ULocale(Locale.CHINESE), SIMPLIFIED_CHINESE = new ULocale(Locale.forLanguageTag("zh-Hans")), TRADITIONAL_CHINESE = new ULocale(Locale.forLanguageTag("zh-Hant")),
      CHINA = new ULocale(Locale.forLanguageTag("zh-Hans-CN")), PRC = CHINA, TAIWAN = new ULocale(Locale.forLanguageTag("zh-Hant-TW"));

  private final Locale locale;
  private ULocale(Locale locale) { this.locale = locale; }
  public ULocale(String id) { this(parse(id)); }
  public ULocale(String language, String country) { this(parse(language + "_" + country)); }
  public ULocale(String language, String country, String variant) { this(parse(language + "_" + country + "_" + variant)); }

  // en_US@calendar=gregorian;numbers=latn is ICU's older spelling of en-US-u-ca-gregory-nu-latn.
  private static final String[][] KEYS = {{"calendar", "ca"}, {"collation", "co"}, {"currency", "cu"}, {"hours", "hc"}, {"numbers", "nu"}, {"measure", "ms"}, {"fw", "fw"}, {"lb", "lb"}, {"timezone", "tz"}};
  private static String key(String name, int from, int to) {
    for (String[] k : KEYS) if (k[from].equals(name.toLowerCase(Locale.ROOT))) return k[to];
    return name.toLowerCase(Locale.ROOT);
  }
  private static String value(String v) { return v.equalsIgnoreCase("gregorian") ? "gregory" : v.toLowerCase(Locale.ROOT); }
  private static Locale parse(String id) {
    int at = id.indexOf('@');
    Locale base = Locale.forLanguageTag((at < 0 ? id : id.substring(0, at)).replace('_', '-').replaceAll("-+$", ""));
    if (at < 0) return base;
    Locale.Builder b = new Locale.Builder().setLocale(base);
    for (String each : id.substring(at + 1).split(";")) {
      int eq = each.indexOf('=');
      if (eq > 0) b.setUnicodeLocaleKeyword(key(each.substring(0, eq).trim(), 0, 1), value(each.substring(eq + 1).trim()));
    }
    return b.build();
  }

  public static ULocale forLocale(Locale locale) { return locale == null ? null : new ULocale(locale); }
  public static ULocale forLanguageTag(String tag) { return new ULocale(Locale.forLanguageTag(tag)); }
  public static ULocale createCanonical(String id) { return new ULocale(id); }
  public static ULocale getDefault() { return new ULocale(Locale.getDefault()); }
  public static ULocale getDefault(Category category) { return new ULocale(Locale.getDefault(category == Category.DISPLAY ? Locale.Category.DISPLAY : Locale.Category.FORMAT)); }
  public static ULocale[] getAvailableLocales() {
    Locale[] all = Locale.getAvailableLocales();
    ULocale[] own = new ULocale[all.length];
    for (int i = 0; i < own.length; i++) own[i] = new ULocale(all[i]);
    return own;
  }

  public Locale toLocale() { return locale; }
  public String toLanguageTag() { return locale.toLanguageTag(); }
  public String getLanguage() { return locale.getLanguage(); }
  public String getScript() { return locale.getScript(); }
  public String getCountry() { return locale.getCountry(); }
  public String getVariant() { return locale.getVariant(); }
  public String getISO3Language() { return locale.getISO3Language(); }
  public String getISO3Country() { return locale.getISO3Country(); }
  public String getBaseName() {
    StringBuilder s = new StringBuilder(locale.getLanguage());
    if (!locale.getScript().isEmpty()) s.append('_').append(locale.getScript());
    if (!locale.getCountry().isEmpty()) s.append('_').append(locale.getCountry());
    if (!locale.getVariant().isEmpty()) s.append(locale.getCountry().isEmpty() ? "__" : "_").append(locale.getVariant());
    return s.toString();
  }
  public String getName() {
    StringBuilder s = new StringBuilder(getBaseName());
    char next = '@';
    for (Iterator<String> i = getKeywords(); i != null && i.hasNext(); next = ';') {
      String k = i.next();
      s.append(next).append(k).append('=').append(getKeywordValue(k));
    }
    return s.toString();
  }
  public Iterator<String> getKeywords() {
    Set<String> names = new TreeSet<>();
    for (String k : locale.getUnicodeLocaleKeys()) names.add(key(k, 1, 0));
    return names.isEmpty() ? null : names.iterator();
  }
  public String getKeywordValue(String name) {
    String k = key(name, 0, 1);
    String v = k.length() == 2 ? locale.getUnicodeLocaleType(k) : null;
    return v == null ? null : v.isEmpty() ? "yes" : v.equals("gregory") ? "gregorian" : v;
  }
  public ULocale setKeywordValue(String name, String value) { return new ULocale(new Locale.Builder().setLocale(locale).setUnicodeLocaleKeyword(key(name, 0, 1), value == null ? null : value(value)).build()); }
  public Set<Character> getExtensionKeys() { return locale.getExtensionKeys(); }
  public String getExtension(char key) { return locale.getExtension(key); }
  public Set<String> getUnicodeLocaleKeys() { return locale.getUnicodeLocaleKeys(); }
  public String getUnicodeLocaleType(String key) { return locale.getUnicodeLocaleType(key); }
  public Set<String> getUnicodeLocaleAttributes() { return locale.getUnicodeLocaleAttributes(); }
  public ULocale getFallback() {
    String name = getBaseName();
    int at = name.lastIndexOf('_');
    return name.isEmpty() ? null : new ULocale(at < 0 ? "" : name.substring(0, at));
  }

  public String getDisplayName() { return locale.getDisplayName(); }
  public String getDisplayName(ULocale in) { return locale.getDisplayName(in.locale); }
  public String getDisplayLanguage() { return locale.getDisplayLanguage(); }
  public String getDisplayLanguage(ULocale in) { return locale.getDisplayLanguage(in.locale); }
  public String getDisplayScript() { return locale.getDisplayScript(); }
  public String getDisplayScript(ULocale in) { return locale.getDisplayScript(in.locale); }
  public String getDisplayCountry() { return locale.getDisplayCountry(); }
  public String getDisplayCountry(ULocale in) { return locale.getDisplayCountry(in.locale); }
  public String getDisplayVariant() { return locale.getDisplayVariant(); }

  // The script and region a language is usually written in and spoken: CLDR's likely subtags.
  private static final String LIKELY = "af Latn ZA,am Ethi ET,ar Arab EG,as Beng IN,az Latn AZ,be Cyrl BY,bg Cyrl BG,bn Beng BD,bs Latn BA,ca Latn ES,cs Latn CZ,cy Latn GB,"
      + "da Latn DK,de Latn DE,dv Thaa MV,el Grek GR,en Latn US,es Latn ES,et Latn EE,eu Latn ES,fa Arab IR,fi Latn FI,fil Latn PH,fr Latn FR,ga Latn IE,gl Latn ES,gu Gujr IN,"
      + "he Hebr IL,hi Deva IN,hr Latn HR,hu Latn HU,hy Armn AM,id Latn ID,is Latn IS,it Latn IT,iw Hebr IL,ja Jpan JP,ka Geor GE,kk Cyrl KZ,km Khmr KH,kn Knda IN,ko Kore KR,ks Arab IN,"
      + "ku Latn TR,ckb Arab IQ,ky Cyrl KG,lo Laoo LA,lt Latn LT,lv Latn LV,mk Cyrl MK,ml Mlym IN,mn Cyrl MN,mr Deva IN,ms Latn MY,my Mymr MM,nb Latn NO,ne Deva NP,nl Latn NL,nn Latn NO,"
      + "no Latn NO,or Orya IN,pa Guru IN,pl Latn PL,ps Arab AF,pt Latn BR,ro Latn RO,ru Cyrl RU,sd Arab PK,si Sinh LK,sk Latn SK,sl Latn SI,sq Latn AL,sr Cyrl RS,sv Latn SE,sw Latn TZ,"
      + "ta Taml IN,te Telu IN,tg Cyrl TJ,th Thai TH,tk Latn TM,tr Latn TR,ug Arab CN,uk Cyrl UA,ur Arab PK,uz Latn UZ,vi Latn VN,yi Hebr UA,yue Hant HK,zh Hans CN,zu Latn ZA,in Latn ID,und Latn US";
  public static ULocale addLikelySubtags(ULocale of) {
    Locale l = of.locale;
    if (!l.getLanguage().isEmpty() && !l.getScript().isEmpty() && !l.getCountry().isEmpty()) return of;
    String language = l.getLanguage().isEmpty() ? "und" : l.getLanguage();
    for (String each : LIKELY.split(",")) {
      String[] part = each.split(" ");
      if (!part[0].equals(language)) continue;
      String script = l.getScript(), country = l.getCountry();
      if (script.isEmpty()) {
        script = part[1];
        if (language.equals("zh") && Arrays.asList("TW", "HK", "MO").contains(country)) script = "Hant";
        if (language.equals("pa") && country.equals("PK") || language.equals("uz") && country.equals("AF") || language.equals("az") && country.equals("IR") || language.equals("ku") && country.equals("IQ")) script = "Arab";
        if (language.equals("sr") && country.equals("ME")) script = "Latn";
      }
      if (country.isEmpty()) country = language.equals("zh") && script.equals("Hant") ? "TW" : part[2];
      return new ULocale(new Locale.Builder().setLocale(l).setLanguage(part[0].equals("und") ? "en" : language).setScript(script).setRegion(country).build());
    }
    return of;
  }
  public static ULocale minimizeSubtags(ULocale of) {
    ULocale full = addLikelySubtags(of);
    Locale l = full.locale;
    for (String shorter : new String[]{l.getLanguage(), l.getLanguage() + "-" + l.getCountry(), l.getLanguage() + "-" + l.getScript()})
      if (addLikelySubtags(forLanguageTag(shorter)).getBaseName().equals(full.getBaseName())) return forLanguageTag(shorter);
    return of;
  }
  public boolean isRightToLeft() { return Arrays.asList("Arab", "Hebr", "Thaa", "Syrc", "Nkoo", "Adlm", "Rohg").contains(addLikelySubtags(this).getScript()); }

  @Override public int hashCode() { return locale.hashCode(); }
  @Override public boolean equals(Object o) { return o instanceof ULocale && ((ULocale) o).locale.equals(locale); }
  @Override public int compareTo(ULocale o) { return getName().compareTo(o.getName()); }
  @Override public String toString() { return getName(); }

  public static final class Builder {
    private final Locale.Builder b = new Locale.Builder();
    public Builder() {}
    public ULocale build() { return new ULocale(b.build()); }
    public Builder clear() { b.clear(); return this; }
    public Builder clearExtensions() { b.clearExtensions(); return this; }
    public Builder setLocale(ULocale l) { b.setLocale(l.locale); return this; }
    public Builder setLanguageTag(String tag) { b.setLanguageTag(tag); return this; }
    public Builder setLanguage(String language) { b.setLanguage(language); return this; }
    public Builder setScript(String script) { b.setScript(script); return this; }
    public Builder setRegion(String region) { b.setRegion(region); return this; }
    public Builder setVariant(String variant) { b.setVariant(variant); return this; }
    public Builder setExtension(char key, String value) { b.setExtension(key, value); return this; }
    public Builder setUnicodeLocaleKeyword(String key, String type) { b.setUnicodeLocaleKeyword(key, type); return this; }
    public Builder addUnicodeLocaleAttribute(String a) { b.addUnicodeLocaleAttribute(a); return this; }
    public Builder removeUnicodeLocaleAttribute(String a) { b.removeUnicodeLocaleAttribute(a); return this; }
  }
}
