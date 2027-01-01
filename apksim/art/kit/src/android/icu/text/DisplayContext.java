package android.icu.text;

/** Where a formatted text will stand. */
public enum DisplayContext {
  STANDARD_NAMES(0, 0), DIALECT_NAMES(0, 1), CAPITALIZATION_NONE(1, 0), CAPITALIZATION_FOR_MIDDLE_OF_SENTENCE(1, 1), CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE(1, 2),
  CAPITALIZATION_FOR_UI_LIST_OR_MENU(1, 3), CAPITALIZATION_FOR_STANDALONE(1, 4), LENGTH_FULL(2, 0), LENGTH_SHORT(2, 1), SUBSTITUTE(3, 0), NO_SUBSTITUTE(3, 1);
  public enum Type { DIALECT_HANDLING, CAPITALIZATION, DISPLAY_LENGTH, SUBSTITUTE_HANDLING }
  private final int type, value;
  DisplayContext(int type, int value) { this.type = type; this.value = value; }
  public Type type() { return Type.values()[type]; }
  public int value() { return type << 8 | value; }
}
