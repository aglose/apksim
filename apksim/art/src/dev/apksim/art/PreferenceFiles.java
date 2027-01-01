package dev.apksim.art;

import java.io.*;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import javax.xml.stream.*;

/** Android SharedPreferences XML inside the guest's own files. A preference name never reaches the host. */
final class PreferenceFiles {
  private static final String ROOT = "/data/user/0/";
  private static final int LIMIT = 16 << 20;

  static String path(String pkg, String name) {
    if (name != null && (name.indexOf('/') >= 0 || name.indexOf(0) >= 0))
      throw new Vm.Thrown(new IllegalArgumentException("invalid preferences name"));
    return ROOT + pkg + "/shared_prefs/" + name + ".xml";
  }

  static void load(GuestFiles files, String path, Map<String, Object> values) {
    var info = files.info(path);
    if (info == null || info.folder() || info.size() > LIMIT) return;
    XMLInputFactory factory = XMLInputFactory.newDefaultFactory();
    factory.setProperty(XMLInputFactory.SUPPORT_DTD, false);
    factory.setProperty(XMLInputFactory.IS_SUPPORTING_EXTERNAL_ENTITIES, false);
    try (InputStream in = files.open(path)) {
      XMLStreamReader xml = factory.createXMLStreamReader(in, "UTF-8");
      try {
        xml.nextTag();
        xml.require(XMLStreamConstants.START_ELEMENT, null, "map");
        Map<String, Object> loaded = new HashMap<>();
        while (xml.nextTag() == XMLStreamConstants.START_ELEMENT) {
          String name = xml.getAttributeValue(null, "name");
          String value = xml.getAttributeValue(null, "value");
          String tag = xml.getLocalName();
          if (tag.equals("set")) {
            Set<String> strings = new HashSet<>();
            while (xml.nextTag() == XMLStreamConstants.START_ELEMENT) {
              xml.require(XMLStreamConstants.START_ELEMENT, null, "string");
              strings.add(xml.getElementText());
            }
            loaded.put(name, strings);
          } else if (tag.equals("string")) {
            loaded.put(name, xml.getElementText());
          } else {
            loaded.put(name, switch (tag) {
              case "boolean" -> Boolean.parseBoolean(value);
              case "int" -> Integer.parseInt(value);
              case "long" -> Long.parseLong(value);
              case "float" -> Float.parseFloat(value);
              default -> throw new XMLStreamException("unknown preference type");
            });
            if (xml.nextTag() != XMLStreamConstants.END_ELEMENT) throw new XMLStreamException("invalid preference value");
          }
        }
        values.putAll(loaded);
      } finally { xml.close(); }
    } catch (IOException | XMLStreamException | IllegalArgumentException | NullPointerException ignored) {
      // An unreadable preferences file starts empty, as on Android.
    }
  }

  static boolean save(GuestFiles files, String path, Map<String, Object> values) {
    String temp = path + ".bak";
    try {
      files.directory(path.substring(0, path.lastIndexOf('/')));
      try (OutputStream out = new BufferedOutputStream(files.create(temp))) {
        XMLStreamWriter xml = XMLOutputFactory.newDefaultFactory().createXMLStreamWriter(out, "UTF-8");
        xml.writeStartDocument("UTF-8", "1.0");
        xml.writeStartElement("map");
        for (var e : values.entrySet()) {
          Object value = e.getValue();
          String tag = value instanceof String ? "string" : value instanceof Set ? "set" : value instanceof Integer ? "int"
              : value instanceof Boolean ? "boolean" : value instanceof Long ? "long" : "float";
          xml.writeStartElement(tag);
          if (e.getKey() != null) xml.writeAttribute("name", e.getKey());
          if (value instanceof Set<?> set) {
            for (Object item : set) {
              xml.writeStartElement("string");
              xml.writeCharacters(String.valueOf(item));
              xml.writeEndElement();
            }
          } else if (value instanceof String s) xml.writeCharacters(s);
          else xml.writeAttribute("value", value.toString());
          xml.writeEndElement();
        }
        xml.writeEndElement();
        xml.writeEndDocument();
        xml.close();
      }
      return files.info(temp).size() <= LIMIT && files.move(temp, path);
    } catch (IOException | XMLStreamException | Vm.Thrown e) {
      return false;
    } finally {
      files.remove(temp);
    }
  }
}
