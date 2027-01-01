package dev.apksim.wearablefixture;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import org.junit.Test;
import org.junit.runner.RunWith;

/**
 * Run before {@link WearableInstrumentTest}: it ends while the client that FixtureApp called is still connecting to Play
 * services, and the tests after it use that same client.
 */
@RunWith(AndroidJUnit4.class)
public final class EndsAtOnceTest {
    @Test
    public void nothing() {}
}
