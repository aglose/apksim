package android.util;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The patterns apps validate addresses with. A domain's last label may be any word or punycode, where Android lists the known ones. */
public class Patterns {
  private static final String LETTER = "a-zA-Z\u00A0-\uD7FF\uF900-\uFDCF\uFDF0-\uFFEF", LABEL_CHAR = LETTER + "0-9";
  private static final String LABEL = "[" + LABEL_CHAR + "](?:[" + LABEL_CHAR + "_\\-]{0,61}[" + LABEL_CHAR + "]){0,1}";
  private static final String TLD = "(?:xn\\-\\-[\\w\\-]{0,58}\\w|[" + LETTER + "]{2,63})";
  private static final String IP = "((25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9])\\.(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9]|0)\\."
      + "(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9]|0)\\.(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[0-9]))";
  private static final String HOST = "(?:" + LABEL + "\\.)+" + TLD;
  private static final String USER = "(?:[a-zA-Z0-9\\$\\-\\_\\.\\+\\!\\*\\'\\(\\)\\,\\;\\?\\&\\=]|(?:\\%[a-fA-F0-9]{2})){1,64}"
      + "(?:\\:(?:[a-zA-Z0-9\\$\\-\\_\\.\\+\\!\\*\\'\\(\\)\\,\\;\\?\\&\\=]|(?:\\%[a-fA-F0-9]{2})){1,25})?\\@";
  private static final String PATH = "[/\\?](?:(?:[" + LABEL_CHAR + ";/\\?:@&=#~\\-\\.\\+!\\*'\\(\\),_\\$])|(?:%[a-fA-F0-9]{2}))*";

  public static final Pattern IP_ADDRESS = Pattern.compile(IP);
  public static final Pattern DOMAIN_NAME = Pattern.compile("(" + HOST + "|" + IP + ")");
  public static final Pattern TOP_LEVEL_DOMAIN = Pattern.compile(TLD);
  public static final Pattern WEB_URL = Pattern.compile("(((?:(?i:http|https|rtsp|ftp)://(?:" + USER + ")?)?(?:" + HOST + "|" + IP + "|localhost(?=[:/]))"
      + "(?:\\:\\d{1,5})?)(" + PATH + ")?(?:\\b|$|^))");
  public static final Pattern EMAIL_ADDRESS = Pattern.compile("[a-zA-Z0-9\\+\\.\\_\\%\\-\\+]{1,256}\\@[a-zA-Z0-9][a-zA-Z0-9\\-]{0,64}(\\.[a-zA-Z0-9][a-zA-Z0-9\\-]{0,25})+");
  public static final Pattern PHONE = Pattern.compile("(\\+[0-9]+[\\- \\.]*)?(\\([0-9]+\\)[\\- \\.]*)?([0-9][0-9\\- \\.]+[0-9])");
  public static final String GOOD_IRI_CHAR = "a-zA-Z0-9\u00A0-\uD7FF\uF900-\uFDCF\uFDF0-\uFFEF";
  public static final String TOP_LEVEL_DOMAIN_STR = TLD;
  public static final String TOP_LEVEL_DOMAIN_STR_FOR_WEB_URL = TLD;

  private Patterns() {}

  public static String concatGroups(Matcher m) {
    StringBuilder all = new StringBuilder();
    for (int i = 1; i <= m.groupCount(); i++) if (m.group(i) != null) all.append(m.group(i));
    return all.toString();
  }
  public static String digitsAndPlusOnly(Matcher m) {
    StringBuilder all = new StringBuilder();
    for (char c : m.group().toCharArray()) if (c == '+' || Character.isDigit(c)) all.append(c);
    return all.toString();
  }
}
