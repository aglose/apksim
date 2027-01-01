package dev.apksim.composeapp

import android.os.Build
import android.sax.RootElement
import android.util.Xml
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.Reader
import java.io.StringReader
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Random
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.xml.sax.Attributes
import org.xml.sax.ContentHandler
import org.xml.sax.InputSource
import org.xml.sax.Locator
import org.xml.sax.SAXException
import org.xml.sax.SAXParseException
import org.xml.sax.XMLReader
import org.xml.sax.ext.DefaultHandler2

/**
 * android.util.Xml.parse with a SAX handler, and android.sax over it: Android's ExpatParser, whose native methods are C
 * over the Expat library (issue 1168: the first call threw UnsatisfiedLinkError, every later one NoClassDefFoundError).
 * The expected events, messages and columns are what AOSP's own ExpatParser.cpp gives with Expat 2.7.1, not a device's.
 */
@RunWith(AndroidJUnit4::class)
class XmlSaxTest {
  /** Every event as text, neighbouring characters joined: how Expat cuts them is its own business. */
  private open class Events : DefaultHandler2() {
    private val out = StringBuilder()
    private var text: StringBuilder? = null
    var locator: Locator? = null

    fun add(event: String) {
      text?.let { out.append(" '").append(it.toString().replace("\n", "\\n")).append('\'') }
      text = null
      if (event.isNotEmpty()) out.append(' ').append(event)
    }

    override fun toString(): String {
      add("")
      return out.trim().toString()
    }

    private fun at() = "@${locator!!.lineNumber}:${locator!!.columnNumber}"

    override fun setDocumentLocator(l: Locator) { locator = l }
    override fun startDocument() = add("start")
    override fun endDocument() = add("end")
    override fun startPrefixMapping(prefix: String, uri: String) = add("map($prefix=$uri)")
    override fun endPrefixMapping(prefix: String) = add("unmap($prefix)")
    override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
      val attributes = (0 until a.length).joinToString("") {
        " ${a.getURI(it)}|${a.getLocalName(it)}|${a.getQName(it)}=${a.getValue(it)}:${a.getType(it)}"
      }
      add("<$uri|$localName|$qName${at()}$attributes>")
    }
    override fun endElement(uri: String, localName: String, qName: String) = add("</$uri|$localName|$qName${at()}>")
    override fun characters(c: CharArray, start: Int, length: Int) {
      text = (text ?: StringBuilder()).append(c, start, length)
    }
    override fun processingInstruction(target: String, data: String) = add("pi($target,$data)")
    override fun comment(c: CharArray, start: Int, length: Int) = add("comment(${String(c, start, length)})")
    override fun startCDATA() = add("[cdata")
    override fun endCDATA() = add("cdata]")
    override fun startDTD(name: String, publicId: String?, systemId: String?) = add("dtd($name,$publicId,$systemId)")
    override fun endDTD() = add("enddtd")
    override fun notationDecl(name: String, publicId: String?, systemId: String?) =
      add("notation($name,$publicId,$systemId)")
    override fun unparsedEntityDecl(name: String, publicId: String?, systemId: String?, notation: String) =
      add("unparsed($name,$publicId,$systemId,$notation)")
  }

  private fun events(xml: String) = Events().also { Xml.parse(xml, it) }.toString()

  private fun events(bytes: ByteArray, encoding: Xml.Encoding) =
    Events().also { Xml.parse(ByteArrayInputStream(bytes), encoding, it) }.toString()

  /** Android's own reader, which Xml.parse makes: for what Xml.parse has no argument for. */
  private fun reader(handler: ContentHandler): XMLReader =
    (Class.forName("org.apache.harmony.xml.ExpatReader").getConstructor().newInstance() as XMLReader).apply {
      contentHandler = handler
      if (handler is DefaultHandler2) {
        dtdHandler = handler
        setProperty("http://xml.org/sax/properties/lexical-handler", handler)
      }
    }

  private val document = "<?xml version=\"1.0\"?>\n<a xmlns:p='urn:p' p:x='1' y='2'><p:b>h\u00e9 &amp; you</p:b></a>"
  private val documentEvents = "start map(p=urn:p) <|a|a@2:0 urn:p|x|p:x=1:CDATA |y|y=2:CDATA> <urn:p|b|p:b@2:33>" +
    " 'h\u00e9 & you' </urn:p|b|p:b@2:50> </|a|a@2:56> unmap(p) end"

  @Test
  fun everyOverloadParses() {
    assertEquals(documentEvents, events(document))
    assertEquals(documentEvents, Events().also { Xml.parse(StringReader(document), it) }.toString())
    assertEquals(documentEvents, events(document.toByteArray(Charsets.UTF_8), Xml.Encoding.UTF_8))
    assertEquals(documentEvents, events(document.toByteArray(Charsets.UTF_16), Xml.Encoding.UTF_16))
    assertEquals(documentEvents, events(document.toByteArray(Charsets.UTF_16LE), Xml.Encoding.UTF_16))
    assertEquals(documentEvents, events(document.toByteArray(Charsets.ISO_8859_1), Xml.Encoding.ISO_8859_1))
    assertEquals(
      documentEvents.replace('\u00e9', 'e'),
      events(document.replace('\u00e9', 'e').toByteArray(Charsets.US_ASCII), Xml.Encoding.US_ASCII),
    )
  }

  @Test
  fun androidSaxHearsItsElements() {
    val titles = mutableListOf<String>()
    val links = mutableListOf<String?>()
    val feed = RootElement("urn:feed", "feed")
    val entry = feed.getChild("urn:feed", "entry")
    entry.getChild("urn:feed", "title").setEndTextElementListener { titles += it }
    entry.getChild("urn:x", "link").setStartElementListener { links += it.getValue("href") }
    Xml.parse(
      "<feed xmlns='urn:feed' xmlns:x='urn:x'><entry><title>One &lt; two</title><x:link href='/1'/></entry>" +
        "<entry><title>Three</title><x:link/></entry></feed>",
      feed.contentHandler,
    )
    assertEquals(listOf("One < two", "Three"), titles)
    assertEquals(listOf("/1", null), links)
  }

  @Test
  fun namespaces() {
    assertEquals(
      "start map(=urn:d) <urn:d|a|a@1:0 |x|x=1:CDATA http://www.w3.org/XML/1998/namespace|lang|xml:lang=en:CDATA>" +
        " map(=) <|b|b@1:37> </|b|b@1:50> unmap() </urn:d|a|a@1:50> unmap() end",
      events("<a xmlns='urn:d' x='1' xml:lang='en'><b xmlns=''/></a>"),
    )
    assertEquals(
      "start map(p=u) map(q=u) <u|a|p:a@1:0 u|z|q:z=1:CDATA u|w|p:w=2:CDATA> </u|a|p:a@1:46> unmap(q) unmap(p) end",
      events("<p:a xmlns:p='u' xmlns:q='u' q:z='1' p:w='2'/>"),
    )
    val off = Events()
    reader(off).apply {
      setFeature("http://xml.org/sax/features/namespaces", false)
      parse(InputSource(StringReader("<p:a xmlns:p='u' p:x='1'/>")))
    }
    assertEquals("start <||p:a@1:0 |xmlns:p|xmlns:p=u:CDATA |p:x|p:x=1:CDATA> </||p:a@1:26> end", off.toString())
  }

  @Test
  fun attributesAreFoundByName() {
    var seen = listOf<Any?>()
    Xml.parse("<a xmlns:p='u' p:x='1' y='\u00e9'/>", object : DefaultHandler2() {
      override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
        seen = listOf(
          a.getValue("u", "x"), a.getValue("p:x"), a.getValue("", "y"), a.getValue("y"), a.getValue("nope"),
          a.getValue("v", "x"), a.getValue("q:x"), a.getIndex("p:x"), a.getIndex("", "y"), a.getIndex("nope"),
          a.getIndex("y\u0000z"), a.getIndex("\ud83d"), a.getValue(2), a.getValue(-1), a.getQName(2), a.getType("y"),
        )
        assertThrows(NullPointerException::class.java) { a.getValue(null as String?) }
        assertSame("x", a.getLocalName(0))
      }
    })
    assertEquals(
      listOf("1", "1", "\u00e9", "\u00e9", null, null, null, 0, 1, -1, -1, -1, null, null, null, "CDATA"), seen,
    )
  }

  @Test
  fun theEncodingAskedForWins() {
    val latin = "<?xml version='1.0' encoding='ISO-8859-1'?><a>\u4e2d</a>"
    assertEquals("start <|a|a@1:43> '\u4e2d' </|a|a@1:47> end", events(latin))
    assertEquals("start <|a|a@1:43> '\u4e2d' </|a|a@1:47> end", events(latin.toByteArray(), Xml.Encoding.UTF_8))
    val utf = "<?xml version='1.0' encoding='UTF-8'?><a>h\u00e9</a>".toByteArray(Charsets.ISO_8859_1)
    assertEquals("start <|a|a@1:38> 'h\u00e9' </|a|a@1:43> end", events(utf, Xml.Encoding.ISO_8859_1))
    assertError("At line 1, column 42: not well-formed (invalid token)", 1, 42) { events(utf, Xml.Encoding.UTF_8) }
    assertEquals("start <|a|a@1:1> </|a|a@1:5> end", events("\ufeff<a/>"))
  }

  @Test
  fun charactersOutsideTheBmp() {
    assertEquals(
      "start map(p=u\ud83d\ude00) <|a|a@1:0 |v|v=x\ud83d\ude00y:CDATA |\u4e2d|\u4e2d=\u00e9:CDATA>" +
        " '\ud83d\ude00' pi(t,\ud83d\ude00) comment(\ud83d\ude00) </|a|a@1:46> unmap(p) end",
      events2("<a xmlns:p='u\ud83d\ude00' v='x\ud83d\ude00y' \u4e2d='\u00e9'>\ud83d\ude00<?t \ud83d\ude00?><!--\ud83d\ude00--></a>"),
    )
  }

  @Test
  fun otherEvents() {
    assertEquals(
      "start <|a|a@1:0> 'one\\ntwo\\n\\nthree' comment(c) [cdata 'x<y' cdata] pi(t,d e) '\t' </|a|a@4:38> end",
      events2("<a>one\r\ntwo\n\nthree<!--c--><![CDATA[x<y]]><?t d e?>\t</a>"),
    )
    // The document type is read, its external part is not, so an entity it might declare is passed over.
    assertEquals(
      "start dtd(a,pub,sys.dtd) enddtd <|a|a@1:35> 't' </|a|a@1:46> end",
      events2("<!DOCTYPE a PUBLIC 'pub' 'sys.dtd'><a>&undef;t</a>"),
    )
    assertEquals(
      "start dtd(a,null,null) notation(n,P,null) unparsed(u,null,s,n) enddtd <|a|a@1:77> </|a|a@1:81> end",
      events2("<!DOCTYPE a [<!NOTATION n PUBLIC 'P'><!ENTITY u SYSTEM 's' NDATA n>        ]><a/>"),
    )
    assertEquals(
      "start dtd(a,null,null) enddtd <|a|a@1:61 |d|d=def:CDATA> 'v' <|b|b@1:64> </|b|b@1:64> 'w' </|a|a@1:67> end",
      events2("<!DOCTYPE a [<!ENTITY e 'v<b/>w'><!ATTLIST a d CDATA 'def'>]><a>&e;</a>"),
    )
  }

  /** With the lexical events, which Xml.parse does not ask for. */
  private fun events2(xml: String) = Events().also { reader(it).parse(InputSource(StringReader(xml))) }.toString()

  private fun assertError(message: String, line: Int, column: Int, parse: () -> Unit) {
    val e = assertThrows(SAXParseException::class.java) { parse() }
    assertEquals(message, e.message)
    assertEquals(line, e.lineNumber)
    assertEquals(column, e.columnNumber)
  }

  @Test
  fun errorsHaveExpatsWordsAndPlace() {
    assertError("At line 2, column 7: mismatched tag", 2, 7) { events("<a>\n  <b></a>") }
    assertError("At line 1, column 6: no element found", 1, 6) { events("<a><b>") }
    assertError("At line 1, column 0: no element found", 1, 0) { events("") }
    assertError("At line 1, column 0: syntax error", 1, 0) { events("hello") }
    assertError("At line 1, column 6: not well-formed (invalid token)", 1, 6) { events("<a>x & y</a>") }
    assertError("At line 1, column 3: undefined entity", 1, 3) { events("<a>&nbsp;</a>") }
    assertError("At line 1, column 0: unbound prefix", 1, 0) { events("<p:a/>") }
    assertError("At line 1, column 9: duplicate attribute", 1, 9) { events("<a x='1' x='2'/>") }
    assertError("At line 1, column 4: junk after document element", 1, 4) { events("<a/>junk") }
    val h = Events()
    assertThrows(SAXParseException::class.java) { Xml.parse("<a><b></a>", h) }
    assertEquals("no endDocument after an error", "start <|a|a@1:0> <|b|b@1:3>", h.toString())
  }

  @Test
  fun externalEntitiesAreNotOpened() {
    val file = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "entity.txt")
    file.writeText("CONTENT")
    try {
      val h = Events()
      Xml.parse("<!DOCTYPE a [<!ENTITY e SYSTEM '${file.toURI()}'>]><a>[&e;]</a>", h)
      assertTrue(h.toString(), h.toString().contains("'[]'"))
    } finally {
      file.delete()
    }
    val requests = AtomicInteger()
    ServerSocket(0, 5, InetAddress.getByName("127.0.0.1")).use { server ->
      thread(isDaemon = true) {
        try {
          while (true) server.accept().use { requests.incrementAndGet() }
        } catch (e: IOException) {
          // closed
        }
      }
      val url = "http://127.0.0.1:${server.localPort}/x"
      assertTrue(events("<!DOCTYPE a SYSTEM '$url.dtd' [<!ENTITY e SYSTEM '$url.ent'>]><a>[&e;]</a>").contains("'[]'"))
      Thread.sleep(200)
    }
    assertEquals(0, requests.get())
  }

  @Test
  fun anEntityResolverIsAsked() {
    fun resolve(answer: InputSource?): String {
      val h = Events()
      val source = InputSource(StringReader("<!DOCTYPE a [<!ENTITY e PUBLIC 'P' 'rel/x.ent'>]><a>[&e;]<c/></a>"))
      source.systemId = "http://h/d/doc.xml"
      reader(h).apply {
        setEntityResolver { publicId, systemId -> h.add("resolve($publicId,$systemId)"); answer }
        parse(source)
      }
      return h.toString()
    }
    val before = "start dtd(a,null,null) enddtd <|a|a@1:49> '[' resolve(P,http://h/d/rel/x.ent)"
    val after = " <|c|c@1:57> </|c|c@1:61> </|a|a@1:61> end"
    assertEquals("$before ']'$after", resolve(null))
    assertEquals("$before 'in' <|i|i@1:53> </|i|i@1:53> ']'$after", resolve(InputSource(StringReader("in<i/>"))))
    assertEquals("$before '\u00e9]'$after", resolve(InputSource(ByteArrayInputStream("\u00e9".toByteArray()))))
    val e = assertThrows(SAXParseException::class.java) { resolve(InputSource(StringReader("<i>"))) }
    assertTrue(e.message, e.message!!.endsWith("mismatched tag"))
    val gone = IOException("gone")
    assertSame(gone, assertThrows(IOException::class.java) { resolve(InputSource(FailingReader("in", gone))) })
  }

  @Test
  fun anEntityBombStops() {
    val xml = StringBuilder("<!DOCTYPE a [<!ENTITY l0 'lololololo'>")
    for (i in 1..9) xml.append("<!ENTITY l$i '").append("&l${i - 1};".repeat(10)).append("'>")
    xml.append("]><a>&l9;</a>")
    var length = 0L
    val e = assertThrows(SAXParseException::class.java) {
      Xml.parse(xml.toString(), object : DefaultHandler2() {
        override fun characters(c: CharArray, start: Int, n: Int) { length += n }
      })
    }
    assertTrue(e.message, e.message!!.contains("amplification"))
    assertTrue("$length characters", length < 100_000_000)
  }

  @Test
  fun attributesAndLocatorAfterTheirCall() {
    var kept: Attributes? = null
    val h = object : Events() {
      override fun startElement(uri: String, localName: String, qName: String, a: Attributes) { kept = a }
    }
    Xml.parse("<a x='1'/>", h)
    val calls = listOf<() -> Any?>({ kept!!.length }, { kept!!.getValue("x") }, { kept!!.getValue(0) }, { kept!!.getIndex("", "x") })
    for (call in calls) assertThrows(IllegalStateException::class.java) { call() }
    assertEquals(1, h.locator!!.lineNumber)
    assertEquals(10, h.locator!!.columnNumber)
  }

  /** Gives [text], then throws [error]. */
  private class FailingReader(private val text: String, private val error: IOException) : Reader() {
    private var given = false
    override fun read(c: CharArray, offset: Int, length: Int): Int {
      if (given) throw error
      given = true
      text.toCharArray(c, offset)
      return text.length
    }
    override fun close() {}
  }

  @Test
  fun whatAHandlerThrowsReachesTheCaller() {
    for (thrown in listOf(IllegalStateException("mine"), SAXException("mine"), StackOverflowError("mine"))) {
      var later = 0
      val got = runCatching {
        Xml.parse("<a xmlns:p='u'><b>t</b><!--c--><?t d?><p:c/></a>", object : DefaultHandler2() {
          override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
            if (localName == "b") throw thrown
          }
          override fun characters(c: CharArray, start: Int, n: Int) { later++ }
          override fun endElement(uri: String, localName: String, qName: String) { later++ }
          override fun endPrefixMapping(prefix: String) { later++ }
        })
      }.exceptionOrNull()
      assertSame(thrown, got)
      assertEquals("no call after the throw", 0, later)
    }
    val gone = IOException("gone")
    assertSame(gone, assertThrows(IOException::class.java) { Xml.parse(FailingReader("<a>", gone), Events()) })
    // A stream that says it read more than it was asked for: Android reads past the array.
    if (Build.FINGERPRINT != "robolectric") return
    val liar = object : InputStream() {
      override fun read() = -1
      override fun read(b: ByteArray) = 1 shl 20
    }
    assertThrows(IndexOutOfBoundsException::class.java) { Xml.parse(liar, Xml.Encoding.UTF_8, Events()) }
  }

  @Test
  fun aHandlerMayParse() {
    val inner = mutableListOf<String>()
    val h = object : Events() {
      override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
        inner += events("<$localName><i v='${a.getValue("v")}'/></$localName>")
        assertThrows(SAXException::class.java) { events("<x></y>") }
        super.startElement(uri, localName, qName, a)
      }
    }
    Xml.parse("<a v='1'><b v='2'>t</b></a>", h)
    assertEquals("start <|a|a@1:0 |v|v=1:CDATA> <|b|b@1:9 |v|v=2:CDATA> 't' </|b|b@1:19> </|a|a@1:23> end", h.toString())
    assertEquals(
      listOf(
        "start <|a|a@1:0> <|i|i@1:3 |v|v=1:CDATA> </|i|i@1:13> </|a|a@1:13> end",
        "start <|b|b@1:0> <|i|i@1:3 |v|v=2:CDATA> </|i|i@1:13> </|b|b@1:13> end",
      ),
      inner,
    )
  }

  @Test
  fun longTextIsWhole() {
    val text = (0 until 30_000).joinToString("") { if (it % 97 == 0) "\ud83d\ude00" else ('a' + it % 26).toString() }
    val value = text.substring(0, 12_000)
    val got = StringBuilder()
    var attribute: String? = null
    val h = object : DefaultHandler2() {
      override fun startElement(uri: String, localName: String, qName: String, a: Attributes) { attribute = a.getValue("v") }
      override fun characters(c: CharArray, start: Int, n: Int) { got.append(c, start, n) }
    }
    Xml.parse("<a v='$value'>$text</a>", h)
    assertEquals(text, got.toString())
    assertEquals(value, attribute)
    got.clear()
    Xml.parse(ByteArrayInputStream("<a>$text</a>".toByteArray()), Xml.Encoding.UTF_8, h)
    assertEquals(text, got.toString())
    assertNull(attribute)
  }

  @Test
  fun manyParsersOnManyThreads() {
    val pool = Executors.newFixedThreadPool(4)
    try {
      val runs = (0 until 4).map {
        pool.submit(Callable {
          repeat(300) { n ->
            val xml = "<r$n a$n='$n'><c>$n</c></r$n>"
            val got = events(xml)
            assertTrue(got, got.contains("|a$n|a$n=$n:CDATA") && got.contains("'$n'"))
            if (n % 100 == 0) System.gc()
          }
        })
      }
      for (run in runs) run.get(60, TimeUnit.SECONDS)
    } finally {
      pool.shutdownNow()
    }
    System.gc()
    System.runFinalization()
    assertEquals(documentEvents, events(document))
  }

  /** Broken documents, cut short, with bytes changed, and with handlers that throw or parse: an answer or a SAXException. */
  @Test
  fun brokenDocumentsAreErrorsAndNothingWorse() {
    val seeds = listOf(
      document, "<a xmlns='urn:d' x='1' xml:lang='en'><b xmlns=''/></a>",
      "<!DOCTYPE a [<!NOTATION n PUBLIC 'P'><!ENTITY u SYSTEM 's' NDATA n><!ENTITY e 'v<b/>w'><!ENTITY x SYSTEM 'x'>" +
        "<!ATTLIST a d CDATA 'def'>]><a>&e;&x;<![CDATA[x<y]]><?t d e?><!--\ud83d\ude00--></a>",
      "<p:a xmlns:p='u\ud83d\ude00' p:x='\u4e2d'>\ud83d\ude00&#x1F600;</p:a>",
    )
    val random = Random(1168)
    val charsets = listOf(Charsets.UTF_8 to Xml.Encoding.UTF_8, Charsets.UTF_16 to Xml.Encoding.UTF_16, Charsets.ISO_8859_1 to Xml.Encoding.ISO_8859_1)
    var parsed = 0
    var failed = 0
    repeat(6000) { n ->
      val (charset, encoding) = charsets[n % charsets.size]
      var bytes = seeds[random.nextInt(seeds.size)].toByteArray(charset)
      when (random.nextInt(4)) {
        0 -> bytes = bytes.copyOf(random.nextInt(bytes.size))
        1 -> repeat(1 + random.nextInt(4)) { bytes[random.nextInt(bytes.size)] = random.nextInt(256).toByte() }
        2 -> repeat(1 + random.nextInt(4)) { bytes[random.nextInt(bytes.size)] = "<>&;'!/|: ".random(random).code.toByte() }
        3 -> if (n % 20 == 0) random.nextBytes(bytes)
      }
      var left = random.nextInt(24)
      val h = object : Events() {
        override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
          super.startElement(uri, localName, qName, a)
          a.getIndex(uri, localName)
          a.getValue(qName)
          event()
        }
        override fun endElement(uri: String, localName: String, qName: String) = event()
        override fun startPrefixMapping(prefix: String, uri: String) = event()
        override fun comment(c: CharArray, start: Int, length: Int) = event()
        override fun processingInstruction(target: String, data: String) = event()
        private fun event() {
          if (left-- != 0) return
          if (n % 2 == 0) throw SAXException("mine")
          runCatching { events(String(bytes, charset)) }
        }
      }
      try {
        reader(h).apply {
          setEntityResolver { _, _ -> InputSource(ByteArrayInputStream(bytes.copyOf(random.nextInt(bytes.size + 1)))) }
          parse(InputSource(ByteArrayInputStream(bytes)).also { it.encoding = encoding.expatName() })
        }
        parsed++
      } catch (e: SAXException) {
        failed++
      }
    }
    assertTrue("$parsed parsed, $failed failed", parsed > 500 && failed > 500)
  }

  private fun String.random(random: Random) = this[random.nextInt(length)]

  private fun Xml.Encoding.expatName() = name.replace('_', '-')

  @Test
  fun theCacheOfNamesHoldsMany() {
    val xml = (0 until 3000).joinToString("", "<r>", "</r>") { "<e$it k$it='$it'/>" }
    val names = mutableSetOf<String>()
    Xml.parse(xml, object : DefaultHandler2() {
      override fun startElement(uri: String, localName: String, qName: String, a: Attributes) {
        names += localName
        if (a.length > 0) names += a.getLocalName(0)
      }
    })
    assertEquals(6001, names.size)
    assertFalse(names.contains(""))
  }
}
