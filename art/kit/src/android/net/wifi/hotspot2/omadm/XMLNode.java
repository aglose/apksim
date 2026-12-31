package android.net.wifi.hotspot2.omadm;

import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** A Passpoint management tree node. Its text excludes the text of its children. */
public class XMLNode {
  private final XMLNode parent;
  private final String tag;
  private final List<XMLNode> children = new ArrayList<>();
  private StringBuilder pending = new StringBuilder();
  private String text;

  public XMLNode(XMLNode parent, String tag) { this.parent = parent; this.tag = tag; }
  public void addText(String s) { pending.append(s); }
  public void addChild(XMLNode child) { children.add(child); }
  public void close() { text = pending.toString().trim(); pending = null; }
  public String getTag() { return tag; }
  public XMLNode getParent() { return parent; }
  public String getText() { return text; }
  public List<XMLNode> getChildren() { return children; }

  @Override public boolean equals(Object other) {
    return other instanceof XMLNode node && Objects.equals(tag, node.tag)
        && Objects.equals(text, node.text) && children.equals(node.children);
  }
  @Override public int hashCode() { return Objects.hash(tag, text, children); }
}
