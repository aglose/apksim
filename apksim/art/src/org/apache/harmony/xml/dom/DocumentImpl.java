package org.apache.harmony.xml.dom;

import org.w3c.dom.*;

/**
 * The guest's document and the tree the JDK built for it. Keep the association on the tree,
 * so reaching the document through a child (including one found by XPath) preserves identity
 * without a process-wide table of live trees. Elements remain the JDK's own, so its XPath,
 * XSLT, importNode and adoptNode all see the same nodes.
 */
public final class DocumentImpl implements Document {
  private static final String OWNER = DocumentImpl.class.getName() + "@" + System.identityHashCode(DocumentImpl.class);
  private final Document tree;

  public DocumentImpl(Document tree) {
    this.tree = tree;
    tree.setUserData(OWNER, this, null);
  }

  public static Node guest(Node node) {
    if (node instanceof Document doc && !(doc instanceof DocumentImpl) && doc.getClass().getClassLoader() == null
        && doc.getUserData(OWNER) instanceof DocumentImpl owner && owner.tree == doc) return owner;
    return node;
  }

  private static Node unwrap(Node node) { return node instanceof DocumentImpl doc ? doc.tree : node; }

  @Override public Node cloneNode(boolean deep) { throw new DOMException(DOMException.NOT_SUPPORTED_ERR, "Cannot clone a document"); }
  @Override public short compareDocumentPosition(Node other) { throw new UnsupportedOperationException("compareDocumentPosition"); }
  @Override public boolean isSameNode(Node other) { return this == other || tree == other; }
  @Override public boolean isEqualNode(Node other) { return tree.isEqualNode(unwrap(other)); }

  @Override public DocumentType getDoctype() { return tree.getDoctype(); }
  @Override public DOMImplementation getImplementation() { return tree.getImplementation(); }
  @Override public Element getDocumentElement() { return tree.getDocumentElement(); }
  @Override public Element createElement(String name) { return tree.createElement(name); }
  @Override public DocumentFragment createDocumentFragment() { return tree.createDocumentFragment(); }
  @Override public Text createTextNode(String name) { return tree.createTextNode(name); }
  @Override public Comment createComment(String name) { return tree.createComment(name); }
  @Override public CDATASection createCDATASection(String name) { return tree.createCDATASection(name); }
  @Override public ProcessingInstruction createProcessingInstruction(String target, String data) { return tree.createProcessingInstruction(target, data); }
  @Override public Attr createAttribute(String name) { return tree.createAttribute(name); }
  @Override public EntityReference createEntityReference(String name) { return tree.createEntityReference(name); }
  @Override public NodeList getElementsByTagName(String name) { return tree.getElementsByTagName(name); }
  @Override public Node importNode(Node node, boolean deep) { return tree.importNode(unwrap(node), deep); }
  @Override public Element createElementNS(String uri, String name) { return tree.createElementNS(uri, name); }
  @Override public Attr createAttributeNS(String uri, String name) { return tree.createAttributeNS(uri, name); }
  @Override public NodeList getElementsByTagNameNS(String uri, String name) { return tree.getElementsByTagNameNS(uri, name); }
  @Override public Element getElementById(String name) { return tree.getElementById(name); }
  @Override public String getInputEncoding() { return tree.getInputEncoding(); }
  @Override public String getXmlEncoding() { return tree.getXmlEncoding(); }
  @Override public boolean getXmlStandalone() { return tree.getXmlStandalone(); }
  @Override public void setXmlStandalone(boolean value) { tree.setXmlStandalone(value); }
  @Override public String getXmlVersion() { return tree.getXmlVersion(); }
  @Override public void setXmlVersion(String name) { tree.setXmlVersion(name); }
  @Override public boolean getStrictErrorChecking() { return tree.getStrictErrorChecking(); }
  @Override public void setStrictErrorChecking(boolean value) { tree.setStrictErrorChecking(value); }
  @Override public String getDocumentURI() { return tree.getDocumentURI(); }
  @Override public void setDocumentURI(String name) { tree.setDocumentURI(name); }
  @Override public Node adoptNode(Node node) { return tree.adoptNode(unwrap(node)); }
  @Override public DOMConfiguration getDomConfig() { return tree.getDomConfig(); }
  @Override public void normalizeDocument() { tree.normalizeDocument(); }
  @Override public Node renameNode(Node node, String uri, String name) { return tree.renameNode(unwrap(node), uri, name); }
  @Override public String getNodeName() { return tree.getNodeName(); }
  @Override public String getNodeValue() { return tree.getNodeValue(); }
  @Override public void setNodeValue(String name) { tree.setNodeValue(name); }
  @Override public short getNodeType() { return tree.getNodeType(); }
  @Override public Node getParentNode() { return tree.getParentNode(); }
  @Override public NodeList getChildNodes() { return tree.getChildNodes(); }
  @Override public Node getFirstChild() { return tree.getFirstChild(); }
  @Override public Node getLastChild() { return tree.getLastChild(); }
  @Override public Node getPreviousSibling() { return tree.getPreviousSibling(); }
  @Override public Node getNextSibling() { return tree.getNextSibling(); }
  @Override public NamedNodeMap getAttributes() { return tree.getAttributes(); }
  @Override public Document getOwnerDocument() { return tree.getOwnerDocument(); }
  @Override public Node insertBefore(Node node, Node before) { return tree.insertBefore(unwrap(node), unwrap(before)); }
  @Override public Node replaceChild(Node node, Node old) { return tree.replaceChild(unwrap(node), unwrap(old)); }
  @Override public Node removeChild(Node node) { return tree.removeChild(unwrap(node)); }
  @Override public Node appendChild(Node node) { return tree.appendChild(unwrap(node)); }
  @Override public boolean hasChildNodes() { return tree.hasChildNodes(); }
  @Override public void normalize() { tree.normalize(); }
  @Override public boolean isSupported(String feature, String version) { return tree.isSupported(feature, version); }
  @Override public String getNamespaceURI() { return tree.getNamespaceURI(); }
  @Override public String getPrefix() { return tree.getPrefix(); }
  @Override public void setPrefix(String name) { tree.setPrefix(name); }
  @Override public String getLocalName() { return tree.getLocalName(); }
  @Override public boolean hasAttributes() { return tree.hasAttributes(); }
  @Override public String getBaseURI() { return tree.getBaseURI(); }
  @Override public String getTextContent() { return tree.getTextContent(); }
  @Override public void setTextContent(String name) { tree.setTextContent(name); }
  @Override public String lookupPrefix(String name) { return tree.lookupPrefix(name); }
  @Override public boolean isDefaultNamespace(String name) { return tree.isDefaultNamespace(name); }
  @Override public String lookupNamespaceURI(String name) { return tree.lookupNamespaceURI(name); }
  @Override public Object getFeature(String feature, String version) { return tree.getFeature(feature, version); }
  @Override public Object setUserData(String key, Object value, UserDataHandler handler) { return tree.setUserData(key, value, handler); }
  @Override public Object getUserData(String name) { return tree.getUserData(name); }
}
