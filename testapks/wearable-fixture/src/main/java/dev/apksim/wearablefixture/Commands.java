package dev.apksim.wearablefixture;

import android.content.Context;
import android.net.Uri;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.android.gms.wearable.Asset;
import com.google.android.gms.wearable.CapabilityClient;
import com.google.android.gms.wearable.ChannelClient;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.DataItem;
import com.google.android.gms.wearable.MessageEvent;
import com.google.android.gms.wearable.Node;
import com.google.android.gms.wearable.PutDataRequest;
import com.google.android.gms.wearable.Wearable;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.stream.Collectors;

/**
 * Lets a test on one node have this app call its own clients on the other: a message to {@code /do/COMMAND}, with the
 * arguments on a line each, is answered by one to {@code /done}.
 */
final class Commands {
    private static final ExecutorService worker = Executors.newSingleThreadExecutor();

    private Commands() {}

    static boolean handles(MessageEvent event) {
        return event.getPath().startsWith("/do/");
    }

    static void run(Context context, MessageEvent event) {
        String command = event.getPath().substring("/do/".length());
        String[] args = text(event.getData()).split("\n");
        worker.execute(() -> {
            String answer;
            try {
                answer = call(context, event.getSourceNodeId(), command, args);
            } catch (Exception e) {
                answer = String.valueOf(e);
            }
            Wearable.getMessageClient(context).sendMessage(event.getSourceNodeId(), "/done", bytes(answer));
        });
    }

    private static String call(Context context, String caller, String command, String[] args) throws Exception {
        DataClient data = Wearable.getDataClient(context);
        CapabilityClient capabilities = Wearable.getCapabilityClient(context);
        switch (command) {
            case "put":
                return Tasks.await(data.putDataItem(PutDataRequest.create(args[0]).setData(bytes(args[1]))))
                        .getUri().toString();
            case "get": {
                DataItem item = Tasks.await(data.getDataItem(Uri.parse(args[0])));
                return item == null ? "none" : text(item.getData());
            }
            case "asset-size": {
                DataItem item = Tasks.await(data.getDataItem(Uri.parse(args[0])));
                Asset asset = Asset.createFromRef(item.getAssets().get(args[1]).getId());
                return String.valueOf(read(Tasks.await(data.getFdForAsset(asset)).getInputStream()).length);
            }
            case "add-capability":
                return "added " + Tasks.await(capabilities.addLocalCapability(args[0]));
            case "remove-capability":
                return "removed " + Tasks.await(capabilities.removeLocalCapability(args[0]));
            case "get-capability":
                return Tasks.await(capabilities.getCapability(args[0], CapabilityClient.FILTER_ALL)).getNodes()
                        .stream().map(Node::getId).sorted().collect(Collectors.toList()).toString();
            case "events": {
                for (int i = 0; i < 100 && SyncService.events.size() < Integer.parseInt(args[0]); i++) Thread.sleep(50);
                String events = String.join("|", SyncService.events);
                SyncService.events.clear();
                return events;
            }
            case "request":
                return text(Tasks.await(Wearable.getMessageClient(context).sendRequest(caller, args[0], bytes(args[1]))));
            case "ask-echo": {
                ChannelClient channels = Wearable.getChannelClient(context);
                ChannelClient.Channel channel = Tasks.await(channels.openChannel(caller, args[0]));
                try (OutputStream out = Tasks.await(channels.getOutputStream(channel))) {
                    out.write(bytes(args[1]));
                }
                String echo = text(read(Tasks.await(channels.getInputStream(channel))));
                Tasks.await(channels.close(channel, 5));
                return echo;
            }
            case "open":
                LinkActivity.openOn(context, caller, args[0]).get();
                return "opened";
            default:
                throw new IllegalArgumentException(command);
        }
    }

    /** Sends back what comes in, until it ends. */
    static void echo(ChannelClient channels, ChannelClient.Channel channel) {
        worker.execute(() -> {
            try (InputStream in = Tasks.await(channels.getInputStream(channel));
                    OutputStream out = Tasks.await(channels.getOutputStream(channel))) {
                byte[] chunk = new byte[8192];
                for (int n; (n = in.read(chunk)) > 0; ) out.write(chunk, 0, n);
            } catch (Exception e) {
                SyncService.events.add("echo failed " + e);
            }
        });
    }

    /** Takes the stream at once and reads it later. */
    static void readLater(ChannelClient channels, ChannelClient.Channel channel) {
        worker.execute(() -> {
            try {
                InputStream in = Tasks.await(channels.getInputStream(channel));
                Thread.sleep(2500);
                SyncService.events.add("read " + read(in).length);
            } catch (Exception e) {
                SyncService.events.add("read failed " + e);
            }
        });
    }

    static byte[] read(InputStream stream) throws Exception {
        try (InputStream in = stream) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] chunk = new byte[8192];
            for (int n; (n = in.read(chunk)) > 0; ) out.write(chunk, 0, n);
            return out.toByteArray();
        }
    }

    static byte[] bytes(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    static String text(byte[] b) {
        return new String(b, StandardCharsets.UTF_8);
    }
}
