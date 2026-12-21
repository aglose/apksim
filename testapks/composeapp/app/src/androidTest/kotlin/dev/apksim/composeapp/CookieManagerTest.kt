package dev.apksim.composeapp

import android.webkit.CookieManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CookieManagerTest {
    @Test
    fun acceptCookieDefaultsToTrueAndIsRespected() {
        val cm = CookieManager.getInstance()
        assertTrue("acceptCookie() should default to true", cm.acceptCookie())

        cm.setCookie("https://example.com/", "a=1")
        assertEquals("a=1", cm.getCookie("https://example.com/"))

        cm.setAcceptCookie(false)
        assertFalse(cm.acceptCookie())
        var callbackResult: Boolean? = null
        cm.setCookie("https://example.com/", "b=2") { callbackResult = it }
        assertEquals(false, callbackResult)
        assertEquals("a=1", cm.getCookie("https://example.com/"))
    }

    @Test
    fun removeAllCookiesReportsWhetherAnyWereRemoved() {
        val cm = CookieManager.getInstance()
        assertFalse(cm.hasCookies())
        var removedEmpty: Boolean? = null
        cm.removeAllCookies { removedEmpty = it }
        assertEquals(false, removedEmpty)

        cm.setCookie("https://example.com/", "session=1")
        assertTrue(cm.hasCookies())
        var removedOne: Boolean? = null
        cm.removeAllCookies {
            removedOne = it
            // Setting a cookie inside the callback must survive the removal.
            cm.setCookie("https://example.com/", "after=2")
        }
        assertEquals(true, removedOne)
        assertEquals("after=2", cm.getCookie("https://example.com/"))
    }

    @Test
    fun domainAndPathRulesMatchRfc6265() {
        val cm = CookieManager.getInstance()

        var foreignSet: Boolean? = null
        cm.setCookie("https://example.com/", "foreign=1; Domain=other.com") { foreignSet = it }
        assertEquals(false, foreignSet)
        assertNull(cm.getCookie("https://example.com/"))

        var subSet: Boolean? = null
        cm.setCookie("https://app.example.com/", "shared=1; Domain=example.com") { subSet = it }
        assertEquals(true, subSet)
        assertEquals("shared=1", cm.getCookie("https://example.com/"))
        assertEquals("shared=1", cm.getCookie("https://api.example.com/"))
        assertNull(cm.getCookie("https://notexample.com/"))

        var pathSet: Boolean? = null
        cm.setCookie("https://example.com/dir/page", "deep=1; Path=/dir") { pathSet = it }
        assertEquals(true, pathSet)
        assertEquals("deep=1; shared=1", cm.getCookie("https://example.com/dir/page"))
        assertEquals("deep=1; shared=1", cm.getCookie("https://example.com/dir"))
        assertEquals("shared=1", cm.getCookie("https://example.com/dir2/page"))
        assertEquals("shared=1", cm.getCookie("https://example.com/other/page"))
    }

    @Test
    fun expiresAndMaxAgeAndSecure() {
        val cm = CookieManager.getInstance()
        cm.setCookie("https://example.com/", "sec=1; Secure")
        assertEquals("sec=1", cm.getCookie("https://example.com/"))
        assertNull(cm.getCookie("http://example.com/"))

        cm.setCookie("https://example.com/", "dated=1; Expires=Thu, 1 Jan 2099 00:00:00 GMT")
        assertTrue(cm.getCookie("https://example.com/")!!.contains("dated=1"))

        cm.setCookie("https://example.com/", "dated=gone; Max-Age=0")
        assertFalse(cm.getCookie("https://example.com/")!!.contains("dated="))
    }

    @Test
    fun flushPersistsPersistentCookiesInAppDataDir() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val storeFile = File(app.dataDir, "apksim-cookies.tsv")
        val cm = CookieManager.getInstance()

        cm.setCookie("https://example.com/", "session=1")
        cm.setCookie("https://example.com/", "kept=1; Max-Age=3600")
        cm.flush()

        assertTrue("flush() should write persistent cookies to dataDir", storeFile.isFile)
        val lines = storeFile.readLines()
        assertEquals("only persistent cookie should be persisted", 1, lines.size)

        cm.removeAllCookies(null)
        assertFalse("removeAllCookies() should clear persisted cookies", storeFile.exists())
    }

    @Test
    fun removeSessionCookiesLeavesPersistentCookiesAndReportsAccurately() {
        val cm = CookieManager.getInstance()
        var emptyRemoved: Boolean? = null
        cm.removeSessionCookies { emptyRemoved = it }
        assertEquals(false, emptyRemoved)

        cm.setCookie("https://example.com/", "kept=1; Max-Age=3600")
        var onlyPersistentRemoved: Boolean? = null
        cm.removeSessionCookies { onlyPersistentRemoved = it }
        assertEquals(false, onlyPersistentRemoved)

        cm.setCookie("https://example.com/", "temp=2")
        var sessionRemoved: Boolean? = null
        cm.removeSessionCookies { sessionRemoved = it }
        assertEquals(true, sessionRemoved)
        assertEquals("kept=1", cm.getCookie("https://example.com/"))
    }

    @Test
    fun persistedCookiesLoadBeforeFirstGetInstance() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val storeFile = File(app.dataDir, "apksim-cookies.tsv")
        val enc = java.util.Base64.getEncoder()
        val future = System.currentTimeMillis() + 3_600_000L
        val past = System.currentTimeMillis() - 60_000L
        storeFile.writeText(
            listOf(
                listOf("example.com", "1", enc.encodeToString("/".toByteArray()), "0", "0", future.toString(),
                    enc.encodeToString("kept".toByteArray()), enc.encodeToString("1".toByteArray())).joinToString("\t"),
                listOf("example.com", "1", enc.encodeToString("/".toByteArray()), "0", "0", past.toString(),
                    enc.encodeToString("stale".toByteArray()), enc.encodeToString("2".toByteArray())).joinToString("\t"),
            ).joinToString("\n") + "\n"
        )

        val cm = CookieManager.getInstance()
        assertEquals("kept=1", cm.getCookie("https://example.com/"))
    }
}
