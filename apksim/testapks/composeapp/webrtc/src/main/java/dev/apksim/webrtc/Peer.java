package dev.apksim.webrtc;

import java.util.function.Consumer;
import org.webrtc.DataChannel;
import org.webrtc.IceCandidate;
import org.webrtc.MediaConstraints;
import org.webrtc.MediaStream;
import org.webrtc.MediaStreamTrack;
import org.webrtc.PeerConnection;
import org.webrtc.PeerConnectionFactory;
import org.webrtc.RtpTransceiver;
import org.webrtc.SdpObserver;
import org.webrtc.SessionDescription;
import org.webrtc.VideoSink;
import org.webrtc.VideoTrack;

/** One end of a peer connection, its received video going to a sink. */
final class Peer implements PeerConnection.Observer {
  final PeerConnection connection;
  private final VideoSink sink;
  private final Consumer<IceCandidate> candidates;
  private final Consumer<String> failed;
  volatile String state = "new";
  volatile Runnable gathered;

  Peer(PeerConnectionFactory factory, VideoSink sink, Consumer<IceCandidate> candidates, Consumer<String> failed) {
    this.sink = sink;
    this.candidates = candidates;
    this.failed = failed;
    PeerConnection.RTCConfiguration config = new PeerConnection.RTCConfiguration(java.util.List.of());
    config.sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN;
    connection = factory.createPeerConnection(config, this);
  }

  void offer(Consumer<SessionDescription> then) {
    connection.createOffer(new Sdp(d -> connection.setLocalDescription(new Sdp(x -> then.accept(d)), d)), new MediaConstraints());
  }

  void answer(SessionDescription offer, Consumer<SessionDescription> then) {
    connection.setRemoteDescription(new Sdp(x -> connection.createAnswer(
        new Sdp(d -> connection.setLocalDescription(new Sdp(y -> then.accept(d)), d)), new MediaConstraints())), offer);
  }

  void remote(SessionDescription answer) {
    connection.setRemoteDescription(new Sdp(x -> {}), answer);
  }

  private final class Sdp implements SdpObserver {
    private final Consumer<SessionDescription> done;

    Sdp(Consumer<SessionDescription> done) {
      this.done = done;
    }

    @Override public void onCreateSuccess(SessionDescription d) { done.accept(d); }
    @Override public void onSetSuccess() { done.accept(null); }
    @Override public void onCreateFailure(String error) { failed.accept(error); }
    @Override public void onSetFailure(String error) { failed.accept(error); }
  }

  @Override public void onIceCandidate(IceCandidate candidate) { candidates.accept(candidate); }
  @Override public void onIceConnectionChange(PeerConnection.IceConnectionState s) { state = s.name().toLowerCase(java.util.Locale.ROOT); }

  @Override
  public void onIceGatheringChange(PeerConnection.IceGatheringState s) {
    Runnable then = gathered;
    if (s == PeerConnection.IceGatheringState.COMPLETE && then != null) then.run();
  }

  @Override
  public void onTrack(RtpTransceiver transceiver) {
    MediaStreamTrack track = transceiver.getReceiver().track();
    if (sink != null && track instanceof VideoTrack video) video.addSink(sink);
  }

  @Override public void onSignalingChange(PeerConnection.SignalingState s) {}
  @Override public void onIceConnectionReceivingChange(boolean receiving) {}
  @Override public void onIceCandidatesRemoved(IceCandidate[] c) {}
  @Override public void onAddStream(MediaStream s) {}
  @Override public void onRemoveStream(MediaStream s) {}
  @Override public void onDataChannel(DataChannel d) {}
  @Override public void onRenegotiationNeeded() {}
}
