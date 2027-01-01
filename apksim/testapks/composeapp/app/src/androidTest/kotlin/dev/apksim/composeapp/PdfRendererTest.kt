package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.pdf.LoadParams
import android.graphics.pdf.PdfRenderer
import android.graphics.pdf.PdfRendererPreV
import android.graphics.pdf.RenderParams
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * PdfRenderer on PDFs written here (issue 1695): pages, their sizes, what is drawn where, and the exceptions. In apksim a
 * Mac draws them and the Linux image cannot, so there it runs only with -e pdf true (ci.yml's Mac job); a device needs no
 * argument.
 */
@RunWith(AndroidJUnit4::class)
class PdfRendererTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  @Before fun needsAPdfLibrary() = assumeTrue("no -e pdf true",
    Build.FINGERPRINT != "robolectric" || InstrumentationRegistry.getArguments().getString("pdf") == "true")

  private class Page(val attributes: String, val content: String = CORNERS)

  /** A PDF of [pages]; with [password], encrypted as PDF 1.4's standard handler does (RC4, 40 bits). */
  private fun pdf(vararg pages: Page, catalog: String = "", password: String? = null): ByteArray {
    val id = ByteArray(16) { it.toByte() }
    fun rc4(key: ByteArray, data: ByteArray) =
      Cipher.getInstance("RC4").run { init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "RC4")); doFinal(data) }
    fun md5(vararg parts: ByteArray) = MessageDigest.getInstance("MD5").run { parts.forEach(::update); digest() }
    fun hex(b: ByteArray) = b.joinToString("", "<", ">") { "%02x".format(it) }
    var key: ByteArray? = null
    var encrypt = ""
    if (password != null) {
      val padded = (password.toByteArray() + PAD).copyOf(32)
      val owner = rc4(md5(padded).copyOf(5), padded)
      key = md5(padded, owner, byteArrayOf(-4, -1, -1, -1), id).copyOf(5)
      encrypt = "/Encrypt << /Filter /Standard /V 1 /R 2 /P -4 /O ${hex(owner)} /U ${hex(rc4(key, PAD))} >> /ID [${hex(id)} ${hex(id)}]"
    }
    val out = ByteArrayOutputStream()
    val offsets = mutableListOf<Int>()
    fun write(s: String) = out.write(s.toByteArray(Charsets.ISO_8859_1))
    fun obj(body: () -> Unit) {
      offsets += out.size()
      write("${offsets.size} 0 obj\n")
      body()
      write("\nendobj\n")
    }
    write("%PDF-1.4\n")
    obj { write("<< /Type /Catalog /Pages 2 0 R $catalog >>") }
    obj { write("<< /Type /Pages /Count ${pages.size} /Kids [${pages.indices.joinToString(" ") { "${3 + 2 * it} 0 R" }}] >>") }
    for (page in pages) {
      obj { write("<< /Type /Page /Parent 2 0 R ${page.attributes} /Resources << >> /Contents ${offsets.size + 1} 0 R >>") }
      obj {
        val n = offsets.size
        val plain = page.content.toByteArray()
        val bytes = key?.let { rc4(md5(it, byteArrayOf(n.toByte(), 0, 0, 0, 0)).copyOf(10), plain) } ?: plain
        write("<< /Length ${bytes.size} >>\nstream\n")
        out.write(bytes)
        write("\nendstream")
      }
    }
    val xref = out.size()
    write("xref\n0 ${offsets.size + 1}\n0000000000 65535 f \n")
    offsets.forEach { write("%010d 00000 n \n".format(it)) }
    write("trailer\n<< /Size ${offsets.size + 1} /Root 1 0 R $encrypt >>\nstartxref\n$xref\n%%EOF\n")
    return out.toByteArray()
  }

  private fun open(bytes: ByteArray): ParcelFileDescriptor {
    val file = File.createTempFile("pdf", ".pdf", context.cacheDir).apply { writeBytes(bytes) }
    return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).also { file.delete() }
  }

  private val landscape = "/MediaBox [0 0 300 200]"

  private fun threePages() = pdf(Page(landscape), Page("$landscape /Rotate 90"), Page("/MediaBox [0 0 595.28 841.89]"))

  private fun bitmap(width: Int, height: Int, color: Int = Color.WHITE) =
    Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }

  private fun assertPixel(color: Int, b: Bitmap, x: Int, y: Int) =
    assertEquals("($x, $y)", Integer.toHexString(color), Integer.toHexString(b.getPixel(x, y)))

  @Test
  fun aDocumentOfSeveralPagesOpens() {
    PdfRenderer(open(threePages())).use { pdf ->
      assertEquals(3, pdf.pageCount)
      val sizes = (0 until 3).map { i -> pdf.openPage(i).use { assertEquals(i, it.index); it.width to it.height } }
      assertEquals("turned, and in whole points", listOf(300 to 200, 200 to 300, 595 to 841), sizes)
      assertTrue(pdf.shouldScaleForPrinting())
      assertThrows(IllegalArgumentException::class.java) { pdf.openPage(3) }
      assertThrows(IllegalArgumentException::class.java) { pdf.openPage(-1) }
    }
  }

  @Test
  fun everyPageIsDrawnTheRightWayUp() {
    PdfRenderer(open(threePages())).use { pdf ->
      pdf.openPage(0).use { page ->
        val b = bitmap(600, 400)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 10, 390)  // the page's bottom left
        assertPixel(Color.BLUE, b, 590, 10)  // its top right
        assertPixel(Color.WHITE, b, 10, 10)
        assertPixel(Color.WHITE, b, 300, 200)
        assertPixel(Color.WHITE, b, 590, 390)
      }
      pdf.openPage(1).use { page ->  // a quarter turn clockwise
        val b = bitmap(page.width, page.height)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
        assertPixel(Color.RED, b, 5, 5)
        assertPixel(Color.BLUE, b, 195, 295)
        assertPixel(Color.WHITE, b, 195, 5)
        assertPixel(Color.WHITE, b, 5, 295)
      }
      pdf.openPage(2).use { page ->
        val b = bitmap(page.width, page.height)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 5, 835)
        assertPixel(Color.WHITE, b, 5, 5)
      }
    }
  }

  @Test
  fun aPageIsDrawnOverTheBitmapInsideTheClip() {
    PdfRenderer(open(threePages())).use { pdf ->
      pdf.openPage(0).use { page ->
        val b = bitmap(400, 400, Color.TRANSPARENT)
        page.render(b, Rect(100, 100, 400, 300), null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 105, 295)
        assertPixel(Color.BLUE, b, 395, 105)
        assertPixel(Color.TRANSPARENT, b, 250, 200)  // no paper of its own

        val tile = bitmap(100, 100, Color.GREEN)  // the page twice its size, from (500, 0): its top right corner
        page.render(tile, Rect(0, 0, 100, 20), Matrix().apply { setScale(2f, 2f); postTranslate(-500f, 0f) },
          PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.GREEN, tile, 10, 10)
        assertPixel(Color.BLUE, tile, 25, 10)
        assertPixel(Color.BLUE, tile, 95, 19)
        assertPixel(Color.GREEN, tile, 95, 21)  // blue to row 40, but for the clip
      }
    }
  }

  @Test
  fun aCropBoxIsThePage() {
    PdfRenderer(open(pdf(Page("$landscape /CropBox [250 150 400 400]")))).use { pdf ->
      pdf.openPage(0).use { page ->
        assertEquals("inside the media box", 50 to 50, page.width to page.height)
        val b = bitmap(50, 50)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.BLUE, b, 45, 5)
        assertPixel(Color.WHITE, b, 5, 5)
        assertPixel(Color.WHITE, b, 45, 25)
      }
    }
  }

  @Test
  fun anEmptyMediaBoxIsLetterPaper() {
    val empty = "/MediaBox [0 0 0 0]"
    PdfRenderer(open(pdf(Page(empty), Page("$empty /Rotate 90"), Page("$empty /CropBox [0 0 100 50]")))).use { pdf ->
      val sizes = (0 until 3).map { i -> pdf.openPage(i).use { it.width to it.height } }
      assertEquals(listOf(612 to 792, 792 to 612, 100 to 50), sizes)
      pdf.openPage(0).use { page ->
        val b = bitmap(612, 792)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 5, 787)
        assertPixel(Color.BLUE, b, 280, 600)
        assertPixel(Color.WHITE, b, 5, 5)
      }
      pdf.openPage(1).use { page ->  // a quarter turn clockwise
        val b = bitmap(792, 612)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 5, 5)
        assertPixel(Color.BLUE, b, 190, 280)
        assertPixel(Color.WHITE, b, 5, 605)
      }
    }
  }

  @Test
  fun aCropBoxBesideTheMediaBoxLeavesNothing() {
    PdfRenderer(open(pdf(Page("$landscape /CropBox [400 400 500 500]")))).use { pdf ->
      pdf.openPage(0).use { assertEquals(0 to 0, it.width to it.height) }
    }
  }

  @Test
  fun anEmptyCropBoxIsNone() {
    val boxes = listOf("[0 0 0 0]", "[10 0 10 100]")
    PdfRenderer(open(pdf(*boxes.map { Page("$landscape /CropBox $it") }.toTypedArray()))).use { pdf ->
      for (i in boxes.indices) pdf.openPage(i).use { page ->
        assertEquals(boxes[i], 300 to 200, page.width to page.height)
        val b = bitmap(300, 200)
        page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.RED, b, 5, 195)
        assertPixel(Color.BLUE, b, 295, 5)
        assertPixel(Color.WHITE, b, 5, 5)
      }
    }
  }

  /** The size and the drawing turn alike, also on a page with an empty media box, which apksim draws another way. */
  @Test
  fun onlyWholeQuarterTurnsCount() {
    val turns = listOf(45 to 0, 100 to 90, 200 to 180, -100 to 270, 450 to 90)
    for ((box, width, height) in listOf(Triple(landscape, 300, 200), Triple("/MediaBox [0 0 0 0]", 612, 792))) {
      PdfRenderer(open(pdf(*turns.map { Page("$box /Rotate ${it.first}") }.toTypedArray()))).use { pdf ->
        turns.forEachIndexed { i, (angle, turned) ->
          pdf.openPage(i).use { page ->
            val (w, h) = if (turned % 180 == 0) width to height else height to width
            assertEquals("$box $angle", w to h, page.width to page.height)
            val b = bitmap(w, h)
            page.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            when (turned) {  // where the page's bottom left corner went
              0 -> assertPixel(Color.RED, b, 5, h - 5)
              90 -> assertPixel(Color.RED, b, 5, 5)
              180 -> assertPixel(Color.RED, b, w - 5, 5)
              else -> assertPixel(Color.RED, b, w - 5, h - 5)
            }
          }
        }
      }
    }
  }

  @Test
  fun aSizeIsTheDifferenceOfFloats() {
    PdfRenderer(open(pdf(Page("/MediaBox [18.72 18.72 518.72 518.72]")))).use { pdf ->
      pdf.openPage(0).use { assertEquals(499 to 499, it.width to it.height) }
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 35)
  fun annotationsAreDrawnWhenAskedFor() {
    val annotations = "/Annots [" +
      "<< /Type /Annot /Subtype /Highlight /F 4 /Rect [100 80 140 120] /C [1 1 0] /QuadPoints [100 120 140 120 100 80 140 80] >> " +
      "<< /Type /Annot /Subtype /Square /F 4 /Rect [200 80 240 120] /C [0 1 0] /IC [0 1 0] >>]"
    PdfRenderer(open(pdf(Page("$landscape $annotations")))).use { pdf ->
      pdf.openPage(0).use { page ->
        fun drawn(params: RenderParams) = bitmap(300, 200).also { page.render(it, null, null, params) }
        val plain = RenderParams.Builder(RenderParams.RENDER_MODE_FOR_DISPLAY)
        assertPixel(Color.WHITE, drawn(plain.build()), 120, 100)
        val asked = drawn(plain.setRenderFlags(RenderParams.FLAG_RENDER_HIGHLIGHT_ANNOTATIONS).build())
        assertPixel(Color.YELLOW, asked, 120, 100)
        assertPixel(Color.WHITE, asked, 220, 100)  // no kind an app can ask for
      }
    }
  }

  @Test
  @SdkSuppress(minSdkVersion = 35)
  fun aDocumentTellsWhatItIs() {
    PdfRenderer(open(threePages())).use {
      assertEquals(PdfRenderer.PDF_FORM_TYPE_NONE, it.pdfFormType)
    }
    val form = pdf(Page(landscape), catalog = "/AcroForm << /Fields [] >> /ViewerPreferences << /PrintScaling /None >>")
    PdfRenderer(open(form)).use {
      assertEquals(PdfRenderer.PDF_FORM_TYPE_ACRO_FORM, it.pdfFormType)
      assertEquals(false, it.shouldScaleForPrinting())
    }
  }

  @Test
  fun aFileThatIsNoPdfIsAnIOException() {
    assertThrows(IOException::class.java) { PdfRenderer(open("not a PDF".toByteArray())) }
    assertThrows(IOException::class.java) { PdfRenderer(open(ByteArray(0))) }
  }

  @Test
  fun aPasswordIsASecurityException() {
    val locked = pdf(Page(landscape), password = "secret")
    assertThrows(SecurityException::class.java) { PdfRenderer(open(locked)) }
  }

  @Test
  @SdkSuppress(minSdkVersion = 35)
  fun thePasswordOpensTheDocument() {
    val locked = pdf(Page(landscape), password = "secret")
    fun params(password: String) = LoadParams.Builder().setPassword(password).build()
    assertThrows(SecurityException::class.java) { PdfRenderer(open(locked), params("wrong")) }
    PdfRenderer(open(locked), params("secret")).use { pdf ->
      assertEquals(1, pdf.pageCount)
      val b = bitmap(300, 200)
      pdf.openPage(0).use { it.render(b, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY) }
      assertPixel(Color.RED, b, 5, 195)
    }
  }

  @Test
  fun aClosedDocumentAnswersNothing() {
    val pdf = PdfRenderer(open(threePages()))
    val page = pdf.openPage(0)
    page.close()
    assertThrows(IllegalStateException::class.java) { page.close() }
    pdf.close()
    assertThrows(IllegalStateException::class.java) { pdf.pageCount }
    assertThrows(IllegalStateException::class.java) { pdf.openPage(0) }
    assertThrows(IllegalStateException::class.java) { pdf.close() }
  }

  @Test
  @SdkSuppress(minSdkVersion = 35)
  fun theRendererForOlderAndroidsDrawsToo() {
    PdfRendererPreV(open(threePages())).use { pdf ->
      assertEquals(3, pdf.pageCount)
      pdf.openPage(1).use { page ->
        assertEquals(200 to 300, page.width to page.height)
        val b = bitmap(200, 300)
        page.render(b, null, null, RenderParams.Builder(RenderParams.RENDER_MODE_FOR_DISPLAY).build())
        assertPixel(Color.RED, b, 5, 5)
      }
    }
    assertThrows(IOException::class.java) { PdfRendererPreV(open(ByteArray(9))) }
  }

  private companion object {
    /** Red in the bottom left corner of a 300 x 200 page, blue in its top right, 40 x 20 each. */
    const val CORNERS = "1 0 0 rg 0 0 40 20 re f 0 0 1 rg 260 180 40 20 re f"

    /** What the standard security handler pads a password with. */
    val PAD = ("28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A").chunked(2)
      .map { it.toInt(16).toByte() }.toByteArray()
  }
}
