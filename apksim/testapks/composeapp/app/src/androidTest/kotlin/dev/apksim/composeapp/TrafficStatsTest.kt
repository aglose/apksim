package dev.apksim.composeapp

import android.net.TrafficStats
import android.os.Process
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TrafficStatsTest {
    @Test
    fun countersAreNonNegativeAndIncrementOnSocketTraffic() {
        val uid = Process.myUid()
        val rx0 = TrafficStats.getTotalRxBytes()
        val tx0 = TrafficStats.getTotalTxBytes()
        val uidRx0 = TrafficStats.getUidRxBytes(uid)
        val uidTx0 = TrafficStats.getUidTxBytes(uid)
        val mobileRx0 = TrafficStats.getMobileRxBytes()
        val mobileTx0 = TrafficStats.getMobileTxBytes()

        assertTrue("getTotalRxBytes should not be UNSUPPORTED", rx0 >= 0)
        assertTrue("getTotalTxBytes should not be UNSUPPORTED", tx0 >= 0)
        assertTrue("getUidRxBytes should not be UNSUPPORTED", uidRx0 >= 0)
        assertTrue("getUidTxBytes should not be UNSUPPORTED", uidTx0 >= 0)
        assertEquals("mobile rx stays 0 on Wi-Fi", 0L, mobileRx0)
        assertEquals("mobile tx stays 0 on Wi-Fi", 0L, mobileTx0)
        assertEquals("other uid rx is 0", 0L, TrafficStats.getUidRxBytes(uid + 1))

        val payload = "hello traffic stats".toByteArray()
        val reply = "reply from server".toByteArray()
        val ready = CountDownLatch(1)
        var port = 0
        val serverThread = Thread {
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { ss ->
                port = ss.localPort
                ready.countDown()
                ss.accept().use { s ->
                    val buf = ByteArray(payload.size)
                    s.getInputStream().read(buf)
                    s.getOutputStream().write(reply)
                    s.getOutputStream().flush()
                }
            }
        }
        serverThread.start()
        assertTrue(ready.await(5, TimeUnit.SECONDS))

        Socket("127.0.0.1", port).use { s ->
            s.getOutputStream().write(payload)
            s.getOutputStream().flush()
            val buf = ByteArray(reply.size)
            var got = 0
            while (got < buf.size) {
                val n = s.getInputStream().read(buf, got, buf.size - got)
                if (n < 0) break
                got += n
            }
            assertEquals(reply.size, got)
        }
        serverThread.join(5000)

        assertTrue("total Tx should increase", TrafficStats.getTotalTxBytes() - tx0 >= payload.size)
        assertTrue("total Rx should increase", TrafficStats.getTotalRxBytes() - rx0 >= reply.size)
        assertTrue("uid Tx should increase", TrafficStats.getUidTxBytes(uid) - uidTx0 >= payload.size)
        assertTrue("uid Rx should increase", TrafficStats.getUidRxBytes(uid) - uidRx0 >= reply.size)
        assertTrue("total Tx packets should increase", TrafficStats.getTotalTxPackets() > 0)
        assertTrue("total Rx packets should increase", TrafficStats.getTotalRxPackets() > 0)
    }
}
