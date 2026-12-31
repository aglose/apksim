package dev.apksim.art;

import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.file.OpenOption;
import java.nio.file.Path;

/** The backing channel belongs to the guest file, not to any one caller or descriptor. */
final class HostChannel {
  private HostChannel() {}

  static FileChannel open(Path file, OpenOption... options) throws IOException {
    FileChannel channel = FileChannel.open(file, options);
    // An interrupt would close the channel for every user, even for a file already unlinked.
    // Leave the interrupt pending so the guest can observe it and cancel its own operation.
    if (channel instanceof sun.nio.ch.FileChannelImpl own) own.setUninterruptible();
    return channel;
  }
}
