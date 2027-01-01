package dev.apksim.client;

import java.time.Instant;

/**
 * A piece of what the app plays, from {@link ApksimAudio#next}: at most 20 ms of one track.
 *
 * @param pcm the samples, 16-bit little-endian, the channels' interleaved
 * @param track which of the app's tracks it is from: tracks sound together, each at a rate of its own, and mixing them is
 *     the caller's. An app that makes a new track or player for each sound has a new number each time, and nothing says that
 *     one is done with
 * @param rate samples a second in each channel
 * @param channels 1 for mono, 2 for stereo, more for a surround track
 * @param presented when its first sample is due to play, on this computer's clock: a little ahead of now for a player that
 *     writes ahead
 * @param number how many pieces had arrived when this one did, itself included: a jump of more than one is pieces that
 *     were dropped because the caller was far behind
 */
public record ApksimSound(byte[] pcm, int track, int rate, int channels, Instant presented, long number) {
  @Override
  public String toString() {
    return "sound " + number + ": track " + track + ", " + pcm.length / (2 * channels) + " samples at " + rate + " Hz, "
        + channels + (channels == 1 ? " channel" : " channels");
  }
}
