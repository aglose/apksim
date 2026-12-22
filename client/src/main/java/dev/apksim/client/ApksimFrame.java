package dev.apksim.client;

import java.time.Instant;

/**
 * One picture of the screen, from {@link ApksimFrames#next}.
 *
 * @param jpeg the picture as a JPEG file, not decoded: to show here, or to pass on as it is
 * @param width the picture's width in pixels
 * @param height the picture's height in pixels
 * @param deviceWidth the display's width in its own pixels, which touches are given in: more than {@code width} once
 *     {@link ApksimFrames#viewport} made the pictures smaller
 * @param deviceHeight the display's height in its own pixels
 * @param presented when the app presented it, on this computer's clock; when it was sent, for a screen that has not changed and is
 *     sent again (to a new stream, or at another size)
 * @param number how many frames had arrived when this one did, itself included: a jump of more than one is frames that
 *     were passed over because a newer one was there
 */
public record ApksimFrame(byte[] jpeg, int width, int height, int deviceWidth, int deviceHeight, Instant presented,
    long number) {
  @Override
  public String toString() {
    return "frame " + number + ": " + width + "x" + height + " of " + deviceWidth + "x" + deviceHeight + ", "
        + jpeg.length + " bytes";
  }
}
