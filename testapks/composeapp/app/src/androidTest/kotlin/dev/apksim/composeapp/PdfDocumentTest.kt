package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Picture
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfDocument.PageInfo
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import android.print.PrintAttributes
import android.print.pdf.PrintedPdfDocument
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.InflaterInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * PDFs that PdfDocument writes (issue 1708). Their pages are looked at through PdfRenderer on a device and, with -e pdf
 * true, on a Mac (ci.yml's Mac job); elsewhere in apksim, where no library reads a PDF, through the one image each page is.
 */
@RunWith(AndroidJUnit4::class)
class PdfDocumentTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val onApksim = Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/")
  private val reads = !onApksim || InstrumentationRegistry.getArguments().getString("pdf") == "true"

  private fun write(vararg pages: Pair<PageInfo, (Canvas) -> Unit>): ByteArray {
    val document = PdfDocument()
    for ((info, draw) in pages) document.startPage(info).let { draw(it.canvas); document.finishPage(it) }
    return bytes(document).also { document.close() }
  }

  private fun bytes(document: PdfDocument) = ByteArrayOutputStream().also(document::writeTo).toByteArray()

  /** The pages, a pixel to a point. */
  private fun pages(pdf: ByteArray): List<Bitmap> {
    if (!reads) return images(pdf)
    val file = File.createTempFile("pdf", ".pdf", context.cacheDir).apply { writeBytes(pdf) }
    return PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)).use { reader ->
      (0 until reader.pageCount).map { i ->
        reader.openPage(i).use { page ->
          Bitmap.createBitmap(page.width, page.height, Bitmap.Config.ARGB_8888).also {
            it.eraseColor(Color.WHITE)
            page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
          }
        }
      }
    }.also { file.delete() }
  }

  /** What a reader would do with apksim's files: from the end to the table, and by it from the catalog to the pages. */
  private fun images(pdf: ByteArray): List<Bitmap> {
    val text = String(pdf, Charsets.ISO_8859_1)
    fun find(pattern: String, from: Int) =
      Regex(pattern).find(text, from)?.groupValues?.drop(1)?.map { it.toInt() } ?: error("no $pattern after $from")
    val table = find("startxref\\s+(\\d+)\\s+%%EOF", text.lastIndexOf("startxref"))[0]
    val entries = Regex("xref\n0 (\\d+)\n").matchAt(text, table)!!
    val at = List(entries.groupValues[1].toInt()) { text.substring(entries.range.last + 1 + it * 20).take(10).toInt() }
    fun obj(n: Int) = at[n].also { assertTrue("object $n", text.startsWith("$n 0 obj\n", it)) }
    val tree = obj(find("/Pages (\\d+) 0 R", obj(find("/Root (\\d+) 0 R", table)[0]))[0])
    val kids = Regex("/Kids\\[(.*?)]").find(text, tree)!!.groupValues[1]
    return Regex("(\\d+) 0 R").findAll(kids).map { obj(it.groupValues[1].toInt()) }.toList().map { page ->
      val (width, height) = find("/MediaBox\\[0 0 (\\d+) (\\d+)]", page)
      val (image) = find("/XObject<</P (\\d+) 0 R", page)
      val (w, h) = find("/Width (\\d+)/Height (\\d+)", obj(image))
      val (length) = find("/Length (\\d+)", obj(image))
      val start = text.indexOf("stream\n", obj(image)) + 7
      assertTrue(text.startsWith("\nendstream\nendobj\n", start + length))
      val rgb = InflaterInputStream(pdf.inputStream(start, length)).readBytes()
      assertEquals(w * h * 3, rgb.size)
      val scale = w / width
      Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply {
        for (y in 0 until height) for (x in 0 until width) {
          val i = ((y * scale + scale / 2) * w + x * scale + scale / 2) * 3
          setPixel(x, y, Color.rgb(rgb[i].toInt() and 255, rgb[i + 1].toInt() and 255, rgb[i + 2].toInt() and 255))
        }
      }
    }.also { assertEquals(find("/Count (\\d+)", tree)[0], it.size) }
  }

  private fun assertPixel(color: Int, b: Bitmap, x: Int, y: Int) {
    val got = b.getPixel(x, y)
    val off = listOf(Color.red(got) - Color.red(color), Color.green(got) - Color.green(color), Color.blue(got) - Color.blue(color))
    assertTrue("($x, $y) is ${Integer.toHexString(got)}, not ${Integer.toHexString(color)}", off.all { it in -3..3 })
  }

  private fun paint(color: Int) = Paint().apply { this.color = color }

  private fun info(width: Int, height: Int, content: Rect? = null) =
    PageInfo.Builder(width, height, 1).setContentRect(content).create()

  @Test
  fun pagesOfSeveralSizesAreWritten() {
    val drawn = pages(write(
      info(595, 842) to { c ->
        c.drawRect(0f, 0f, 100f, 50f, paint(Color.RED))
        c.drawPath(Path().apply { moveTo(300f, 300f); lineTo(500f, 300f); lineTo(300f, 500f); close() }, paint(Color.BLUE))
        c.drawRect(500f, 800f, 595f, 842f, paint(Color.GREEN))
      },
      info(300, 200) to { c -> c.drawColor(Color.YELLOW) },
      info(100, 100) to {}))
    assertEquals(listOf(595 to 842, 300 to 200, 100 to 100), drawn.map { it.width to it.height })
    assertPixel(Color.RED, drawn[0], 5, 5)
    assertPixel(Color.WHITE, drawn[0], 105, 5)
    assertPixel(Color.WHITE, drawn[0], 5, 55)
    assertPixel(Color.BLUE, drawn[0], 350, 350)
    assertPixel(Color.WHITE, drawn[0], 450, 450)
    assertPixel(Color.GREEN, drawn[0], 590, 837)
    assertPixel(Color.YELLOW, drawn[1], 299, 199)
    assertPixel(Color.WHITE, drawn[2], 50, 50)
  }

  @Test
  fun textAndBitmapsAreWritten() {
    val picture = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.MAGENTA) }
    val (page) = pages(write(info(300, 200) to { c ->
      c.drawText("A page", 20f, 60f, paint(Color.BLACK).apply { textSize = 40f; isAntiAlias = true })
      c.drawBitmap(picture, null, RectF(200f, 100f, 250f, 150f), null)
    }))
    val ink = (0 until 200).sumOf { y -> (0 until 300).count { x -> page.getPixel(x, y) == Color.BLACK } }
    assertTrue("$ink black pixels", ink in 200..3000)
    assertPixel(Color.WHITE, page, 10, 45)
    assertPixel(Color.MAGENTA, page, 225, 125)
    assertPixel(Color.WHITE, page, 195, 125)
  }

  @Test
  fun aContentRectMovesAndClipsTheDrawing() {
    val (page) = pages(write(info(300, 200, Rect(50, 40, 250, 160)) to { c ->
      assertEquals(200 to 120, c.width to c.height)
      assertEquals(Rect(0, 0, 200, 120), c.clipBounds)
      c.drawColor(Color.LTGRAY)
      c.drawRect(-20f, -20f, 20f, 20f, paint(Color.RED))
    }))
    assertPixel(Color.WHITE, page, 45, 45)
    assertPixel(Color.WHITE, page, 55, 35)
    assertPixel(Color.RED, page, 55, 45)
    assertPixel(Color.LTGRAY, page, 75, 65)
    assertPixel(Color.LTGRAY, page, 245, 155)
    assertPixel(Color.WHITE, page, 255, 155)
  }

  /** A page's canvas starts at the identity, whatever lies between it and the file. */
  @Test
  fun aMatrixIsInPointsOfTheContent() {
    val (page) = pages(write(info(300, 200, Rect(100, 50, 300, 200)) to { c ->
      assertTrue(c.matrix.isIdentity)
      val start = c.matrix
      c.setMatrix(Matrix().apply { setTranslate(20f, 20f) })
      c.drawRect(0f, 0f, 10f, 10f, paint(Color.RED))
      c.setMatrix(start)
      c.scale(2f, 2f)
      c.drawRect(50f, 50f, 60f, 60f, paint(Color.BLUE))
    }))
    assertPixel(Color.RED, page, 125, 75)
    assertPixel(Color.WHITE, page, 135, 85)
    assertPixel(Color.BLUE, page, 210, 160)
    assertPixel(Color.WHITE, page, 195, 145)
  }

  /** One pixel of apksim's image, half a point: images() looks at every other pixel, which the first point misses. */
  @Test
  fun aHairlinePointIsOnePixelOfTheFile() {
    assumeTrue(onApksim)
    val (page) = images(write(info(50, 50) to { c ->
      c.drawPoint(10.25f, 10.25f, paint(Color.RED))
      c.drawPoint(20.75f, 20.75f, paint(Color.RED))
    }))
    assertPixel(Color.WHITE, page, 10, 10)
    assertPixel(Color.RED, page, 20, 20)
  }

  /** What a Picture's setMatrix gets is relative to the page that plays it, and a scale() after it is another operation. */
  @Test
  fun aPictureOnAPageKeepsItsMatrices() {
    val picture = Picture()
    picture.beginRecording(100, 100).let { c ->
      c.setMatrix(Matrix().apply { setTranslate(20f, 20f) })
      c.drawRect(0f, 0f, 10f, 10f, paint(Color.RED))
      c.scale(3f, 3f)
      c.drawRect(10f, 10f, 20f, 20f, paint(Color.BLUE))
    }
    picture.endRecording()
    val (page) = pages(write(info(300, 200) to { c -> c.translate(100f, 50f); c.drawPicture(picture) }))
    assertPixel(Color.RED, page, 125, 75)
    assertPixel(Color.WHITE, page, 135, 85)
    assertPixel(Color.BLUE, page, 160, 110)
  }

  /** ART draws a page at once. The framework's recording, in the default runtime, shares the bitmap's pixels until writeTo. */
  @Test
  fun aBitmapChangedAfterADrawStaysAsItWasDrawn() {
    assumeTrue(Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val scratch = Bitmap.createBitmap(20, 20, Bitmap.Config.ARGB_8888)
    val (page) = pages(write(info(300, 200) to { c ->
      scratch.eraseColor(Color.RED)
      c.drawBitmap(scratch, null, Rect(10, 10, 30, 30), null)
      c.drawBitmapMesh(scratch, 1, 1, floatArrayOf(10f, 50f, 30f, 50f, 10f, 70f, 30f, 70f), 0, null, 0, null)
      scratch.eraseColor(Color.BLUE)
      c.drawBitmap(scratch, null, Rect(10, 90, 30, 110), null)
      scratch.eraseColor(Color.GREEN)
    }))
    assertPixel(Color.RED, page, 20, 20)
    assertPixel(Color.RED, page, 20, 60)
    assertPixel(Color.BLUE, page, 20, 100)
  }

  /** As an app does that draws a page from one shader and lets go of its bitmaps before the file is written. */
  @Test
  fun aMovedShaderAndARecycledBitmapStayAsTheyWereDrawn() {
    val (page) = pages(write(info(300, 200) to { c ->
      val halves = LinearGradient(0f, 0f, 1f, 0f, intArrayOf(Color.RED, Color.BLUE), null, Shader.TileMode.CLAMP)
      for (row in 0..1) {
        halves.setLocalMatrix(Matrix().apply { setTranslate(100f + 100 * row, 0f) })
        c.drawRect(50f, 50f * row, 250f, 50f * row + 20f, Paint().apply { shader = halves })
      }
      val picture = Bitmap.createBitmap(20, 20, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.GREEN) }
      c.drawBitmap(picture, null, Rect(10, 100, 30, 120), null)
      picture.recycle()
    }))
    assertPixel(Color.RED, page, 90, 10)
    assertPixel(Color.BLUE, page, 150, 10)
    assertPixel(Color.RED, page, 150, 60)
    assertPixel(Color.BLUE, page, 210, 60)
    assertPixel(Color.GREEN, page, 20, 110)
  }

  /** The canvas has the screen's density, so a bitmap made for half of it is drawn twice as large. */
  @Test
  fun theCanvasHasTheScreensDensity() {
    val half = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
    val (page) = pages(write(info(300, 200) to { c ->
      assertTrue("no density", half.density > 0)
      assertEquals(half.density, c.density)
      half.density = c.density / 2
      c.drawBitmap(half, 10f, 10f, null)
    }))
    assertPixel(Color.RED, page, 27, 27)
    assertPixel(Color.WHITE, page, 33, 33)
  }

  /** A finished page's canvas has no native canvas left: such a draw would end a device's app. apksim ignores it. */
  @Test
  fun aDrawOnAFinishedPageIsIgnored() {
    assumeTrue(onApksim)
    val document = PdfDocument()
    val page = document.startPage(info(300, 200))
    val late = page.canvas
    late.drawColor(Color.YELLOW)
    document.finishPage(page)
    fun draw() {
      late.save()
      late.translate(10f, 10f)
      late.drawColor(Color.RED)
      late.drawRect(0f, 0f, 200f, 200f, paint(Color.RED))
      late.drawText("late", 20f, 60f, paint(Color.RED))
      late.restore()
    }
    draw()
    val next = document.startPage(info(300, 200))
    next.canvas.drawColor(Color.GREEN)
    draw()
    document.finishPage(next)
    draw()
    val (first, second) = pages(bytes(document))
    document.close()
    draw()
    assertPixel(Color.YELLOW, first, 50, 50)
    assertPixel(Color.GREEN, second, 50, 50)
  }

  @Test
  fun aDocumentIsWrittenAgainWithMorePages() {
    val document = PdfDocument()
    fun add(color: Int) = document.startPage(info(50, 50)).let { it.canvas.drawColor(color); document.finishPage(it) }
    add(Color.RED)
    val one = bytes(document)
    add(Color.BLUE)
    val two = bytes(document)
    if (onApksim) assertArrayEquals(two, bytes(document))  // a device dates its files
    document.close()
    assertEquals(1, pages(one).size)
    val (first, second) = pages(two)
    assertPixel(Color.RED, first, 25, 25)
    assertPixel(Color.BLUE, second, 25, 25)
  }

  @Test
  fun aPrintJobsPageHasItsMargins() {
    val job = PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4)
      .setMinMargins(PrintAttributes.Margins(500, 500, 500, 500))
      .setResolution(PrintAttributes.Resolution("r", "r", 300, 300)).build()
    val document = PrintedPdfDocument(context, job)
    document.startPage(0).let { it.canvas.drawColor(Color.CYAN); document.finishPage(it) }
    val (page) = pages(bytes(document))
    document.close()
    assertPixel(Color.WHITE, page, 30, 400)
    assertPixel(Color.CYAN, page, 40, 400)
  }

  @Test
  fun callsInTheWrongOrderThrow() {
    val document = PdfDocument()
    val page = document.startPage(info(50, 50))
    assertThrows(UnsupportedOperationException::class.java) { page.canvas.setBitmap(Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)) }
    assertThrows(IllegalStateException::class.java) { document.startPage(info(50, 50)) }
    assertThrows(IllegalStateException::class.java) { bytes(document) }
    assertThrows(IllegalStateException::class.java) { document.close() }
    document.finishPage(page)
    assertThrows(IllegalStateException::class.java) { document.finishPage(page) }
    assertEquals(listOf(1), document.pages.map { it.pageNumber })
    document.close()
    document.close()
    assertThrows(IllegalStateException::class.java) { document.startPage(info(50, 50)) }
    assertThrows(IllegalStateException::class.java) { bytes(document) }
  }
}
