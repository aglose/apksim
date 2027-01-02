package android.icu.text;

import java.text.AttributedCharacterIterator;
import java.text.AttributedString;
import java.text.Format;
import java.util.function.Function;

/** The root of ICU's formats. */
public abstract class UFormat extends Format {
  public UFormat() {}

  /** The runs of the library's format under ICU's names. `before` letters of the text stand in front of them. */
  static AttributedCharacterIterator named(AttributedCharacterIterator plain, String text, int before, Function<AttributedCharacterIterator.Attribute, Object> name) {
    int length = plain.getEndIndex() - plain.getBeginIndex();
    if (text.length() != before + length) throw new UnsupportedOperationException("ICU fields of " + text);
    AttributedString out = new AttributedString(text);
    for (AttributedCharacterIterator.Attribute a : plain.getAllAttributeKeys()) {
      Object to = name.apply(a);
      if (to == null) continue;
      for (int i = plain.getBeginIndex(); i < plain.getEndIndex(); ) {
        plain.setIndex(i);
        java.util.Set<AttributedCharacterIterator.Attribute> one = java.util.Collections.singleton(a);
        int end = plain.getRunLimit(one);
        if (plain.getAttribute(a) != null) out.addAttribute((AttributedCharacterIterator.Attribute) to, to, before + plain.getRunStart(one), before + end);
        i = end;
      }
    }
    return out.getIterator();
  }
}
