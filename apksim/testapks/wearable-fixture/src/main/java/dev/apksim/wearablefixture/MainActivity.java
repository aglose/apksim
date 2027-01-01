package dev.apksim.wearablefixture;

import android.app.Activity;
import android.os.Bundle;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.wearable.MessageClient;
import com.google.android.gms.wearable.MessageEvent;
import com.google.android.gms.wearable.Node;
import com.google.android.gms.wearable.NodeClient;
import com.google.android.gms.wearable.Wearable;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Minimal unmodified play-services-wearable:18.2.0 client exercising
 * NodeClient.getConnectedNodes(), MessageClient.sendMessage(), and
 * MessageClient.OnMessageReceivedListener.
 */
public final class MainActivity extends Activity implements MessageClient.OnMessageReceivedListener {
    private NodeClient nodeClient;
    private MessageClient messageClient;
    private TextView nodesView;
    private TextView sendView;
    private TextView inboxView;
    private int nodesCall = 0;
    private int sendCall = 0;
    private volatile String lastPeerNodeId = "peer";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        nodeClient = Wearable.getNodeClient(this);
        messageClient = Wearable.getMessageClient(this);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(32, 160, 32, 32);

        TextView startView = new TextView(this);
        startView.setText("START pending");
        root.addView(startView);
        FixtureApp.localNodeAtStart
                .addOnSuccessListener(node -> startView.setText("START OK local=" + node.getId()))
                .addOnFailureListener(e -> startView.setText("START ERR " + formatErr(e)));

        nodesView = new TextView(this);
        nodesView.setText("NODES pending");
        root.addView(nodesView);

        sendView = new TextView(this);
        sendView.setText("SEND idle");
        root.addView(sendView);

        inboxView = new TextView(this);
        inboxView.setText("INBOX empty");
        root.addView(inboxView);

        Button nodesBtn = new Button(this);
        nodesBtn.setText("NODES");
        nodesBtn.setOnClickListener(v -> queryNodes());
        root.addView(nodesBtn);

        Button sendBtn = new Button(this);
        sendBtn.setText("SEND");
        sendBtn.setOnClickListener(v -> sendMessage("/ping", "hello-wear"));
        root.addView(sendBtn);

        Button syncBtn = new Button(this);
        syncBtn.setText("SYNC");
        syncBtn.setOnClickListener(v -> sendMessage("/sync today", "payload with spaces"));
        root.addView(syncBtn);

        setContentView(root);
        messageClient.addListener(this);
        queryNodes();
    }

    @Override
    protected void onDestroy() {
        if (messageClient != null) {
            messageClient.removeListener(this);
        }
        super.onDestroy();
    }

    @Override
    public void onMessageReceived(MessageEvent event) {
        if (Commands.handles(event)) {
            Commands.run(this, event);
            return;
        }
        String payload = new String(event.getData(), StandardCharsets.UTF_8);
        String line = "INBOX " + event.getPath() + "=" + payload + " from=" + event.getSourceNodeId();
        runOnUiThread(() -> inboxView.setText(line));
    }

    private void queryNodes() {
        final int n = ++nodesCall;
        final int avail = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this);
        nodeClient.getConnectedNodes()
                .addOnSuccessListener(nodes -> {
                    List<String> ids = new ArrayList<>();
                    for (Node node : nodes) {
                        ids.add(node.getId());
                    }
                    if (!ids.isEmpty()) {
                        lastPeerNodeId = ids.get(0);
                    }
                    nodesView.setText("NODES#" + n + " OK count=" + ids.size()
                            + " [" + String.join(",", ids) + "] avail=" + avail);
                })
                .addOnFailureListener(e -> nodesView.setText(
                        "NODES#" + n + " ERR " + formatErr(e) + " avail=" + avail));
    }

    private void sendMessage(String path, String payload) {
        final int n = ++sendCall;
        String target = lastPeerNodeId;
        messageClient.sendMessage(target, path, payload.getBytes(StandardCharsets.UTF_8))
                .addOnSuccessListener(reqId ->
                        sendView.setText("SEND#" + n + " OK req=" + reqId + " to=" + target))
                .addOnFailureListener(e ->
                        sendView.setText("SEND#" + n + " ERR " + formatErr(e)));
    }

    private static String formatErr(Exception e) {
        if (e instanceof ApiException api) {
            return "ApiException(" + api.getStatusCode() + "):" + api.getMessage();
        }
        return e.getClass().getSimpleName() + ":" + e.getMessage();
    }
}
