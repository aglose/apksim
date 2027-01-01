package com.android.internal;

import android.text.util.Linkify;

/** The filters Linkify offers: no web address inside a mail address, and phone numbers of five digits or more. */
public final class LinkFilters {
  private static final Linkify.MatchFilter URL = (s, start, end) -> start == 0 || s.charAt(start - 1) != '@';
  private static final Linkify.MatchFilter PHONE = (s, start, end) -> {
    int digits = 0;
    for (int i = start; i < end; i++) if (Character.isDigit(s.charAt(i))) digits++;
    return digits >= 5;
  };
  private static final Linkify.TransformFilter DIGITS = (match, url) -> {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < match.group().length(); i++) {
      char c = match.group().charAt(i);
      if (c == '+' || Character.isDigit(c)) out.append(c);
    }
    return out.toString();
  };
  private LinkFilters() {}
  public static Linkify.MatchFilter sUrlMatchFilter() { return URL; }
  public static Linkify.MatchFilter sPhoneNumberMatchFilter() { return PHONE; }
  public static Linkify.TransformFilter sPhoneNumberTransformFilter() { return DIGITS; }
}
