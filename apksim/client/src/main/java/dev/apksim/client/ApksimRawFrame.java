package dev.apksim.client;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.time.Instant;

/**
 * One picture of the screen as raw pixels, from {@link ApksimRawFrames#next}: the app's memory, not a copy. It holds
 * until {@code next} returns another frame, or the stream is closed; then the app draws into it again.
 *
 * @param pixels the picture, read-only, rows from the top without padding: 4 bytes a pixel, blue, green, red, alpha
 *     (little-endian ints of 0xAARRGGBB)
 * @param width the display's width in pixels, which touches are given in too
 * @param height the display's height in pixels
 * @param presented when the app presented it, on this computer's clock
 * @param number how many frames the app had written when it wrote this one, itself included: a jump of more than one is
 *     frames that were passed over because a newer one was there
 */
public record ApksimRawFrame(ByteBuffer pixels, int width, int height, Instant presented, long number) {
  /**
   * Copies the picture to an array of {@code width * height} or more ints of 0xAARRGGBB, such as the one behind a
   * {@code BufferedImage.TYPE_INT_RGB}: about half a millisecond for a phone's screen.
   */
  public void copyTo(int[] argb) {
    pixels.duplicate().rewind().order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(argb, 0, width * height);
  }

  @Override
  public String toString() {
    return "raw frame " + number + ": " + width + "x" + height;
  }
}
