package dev.apksim.wearablefixture;

import com.google.android.gms.wearable.ChannelClient;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/** What a ChannelCallback was told, a line each: the event, its close reason and its error code. */
final class ChannelEvents extends ChannelClient.ChannelCallback {
    private final List<String> lines = new CopyOnWriteArrayList<>();

    @Override
    public void onChannelOpened(ChannelClient.Channel channel) {
        lines.add("opened " + channel.getPath() + " " + channel.getNodeId());
    }

    @Override
    public void onInputClosed(ChannelClient.Channel channel, int reason, int code) {
        lines.add("input " + reason + " " + code);
    }

    @Override
    public void onOutputClosed(ChannelClient.Channel channel, int reason, int code) {
        lines.add("output " + reason + " " + code);
    }

    @Override
    public void onChannelClosed(ChannelClient.Channel channel, int reason, int code) {
        lines.add("closed " + reason + " " + code);
    }

    void await(String... expected) throws Exception {
        Events.await(lines, expected);
    }
}
