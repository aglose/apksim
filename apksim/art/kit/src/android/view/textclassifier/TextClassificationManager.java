package android.view.textclassifier;

/** The device has no classifier service: the system's classifier is the one that knows nothing, unless the app brings its own. */
public final class TextClassificationManager {
  private TextClassifier own;
  private TextClassificationSessionFactory factory;
  public TextClassifier getTextClassifier() { return own != null ? own : TextClassifier.NO_OP; }
  public void setTextClassifier(TextClassifier v) { own = v; }
  public void setTextClassificationSessionFactory(TextClassificationSessionFactory v) { factory = v; }
  public TextClassifier createTextClassificationSession(TextClassificationContext context) {
    if (context == null) throw new NullPointerException();
    return factory != null ? factory.createTextClassificationSession(context) : new Session(getTextClassifier());
  }
  /** One conversation with a classifier, over when it is destroyed. */
  private static final class Session implements TextClassifier {
    private final TextClassifier of;
    private boolean over;
    Session(TextClassifier of) { this.of = of; }
    private TextClassifier live() { if (over) throw new IllegalStateException("This TextClassification session has been destroyed"); return of; }
    @Override public TextSelection suggestSelection(TextSelection.Request r) { return live().suggestSelection(r); }
    @Override public TextClassification classifyText(TextClassification.Request r) { return live().classifyText(r); }
    @Override public TextLinks generateLinks(TextLinks.Request r) { return live().generateLinks(r); }
    @Override public TextLanguage detectLanguage(TextLanguage.Request r) { return live().detectLanguage(r); }
    @Override public ConversationActions suggestConversationActions(ConversationActions.Request r) { return live().suggestConversationActions(r); }
    @Override public int getMaxGenerateLinksTextLength() { return live().getMaxGenerateLinksTextLength(); }
    @Override public void onSelectionEvent(SelectionEvent e) { live().onSelectionEvent(e); }
    @Override public void onTextClassifierEvent(TextClassifierEvent e) { live().onTextClassifierEvent(e); }
    @Override public void destroy() { over = true; }
    @Override public boolean isDestroyed() { return over; }
  }
}
