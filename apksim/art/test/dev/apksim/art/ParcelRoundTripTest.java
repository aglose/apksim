package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;
import java.util.Set;

/** The parcelled values a guest sees locally and after a Binder transfer to another VM. */
public final class ParcelRoundTripTest {
  private static final String TEXT = "Ljava/lang/CharSequence;", STRING = "Ljava/lang/String;";
  private static final String REQUEST = "Landroid/net/NetworkRequest;", BUILDER = "Landroid/net/NetworkRequest$Builder;";

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj transfer(Vm sender, Vm receiver, Obj value) throws Exception {
    try (Parcels out = new Parcels(); Parcels in = new Parcels()) {
      out.writeParcelable(sender, value, 0);
      out.writeInt(1234);
      Parcels source = out;
      if (sender != receiver) {
        receiver.processes.binders.decode(sender.processes.binders.encode(out), in);
        source = in;
      }
      source.setPosition(0);
      Obj copy = (Obj) source.readParcelable(receiver, null, value.type);
      expect(1234, source.readInt());
      return copy;
    }
  }

  private static Obj clip(Vm vm, Obj uri) {
    Obj clip = (Obj) vm.callStatic(Clips.CLIP, "newHtmlText", "(" + TEXT + TEXT + STRING + ")" + Clips.CLIP,
        "test", "one", "<b>one</b>");
    Obj about = (Obj) vm.call(clip, "getDescription", "()" + Clips.ABOUT);
    Obj extras = vm.construct(Extras.PERSISTABLE);
    vm.call(extras, "putInt", "(" + STRING + "I)V", "key", 42);
    vm.call(about, "setExtras", "(" + Extras.PERSISTABLE + ")V", extras);
    Obj nested = vm.construct(Intents.TYPE, "(" + STRING + ")V", "nested");
    Obj item = vm.construct(Clips.ITEM, "(" + TEXT + Intents.TYPE + GuestUri.TYPE + ")V", "two", nested, uri);
    vm.call(clip, "addItem", "(" + Clips.ITEM + ")V", item);
    return clip;
  }

  private static void checkClip(Vm vm, Obj copy, long created) {
    if (copy == null) throw new AssertionError("missing ClipData");
    Obj about = (Obj) vm.call(copy, "getDescription", "()" + Clips.ABOUT);
    expect("test", vm.call(about, "getLabel", "()" + TEXT));
    expect("text/html", vm.call(about, "getMimeType", "(I)" + STRING, 0));
    expect(created, vm.call(about, "getTimestamp", "()J"));
    Object extras = vm.call(about, "getExtras", "()" + Extras.PERSISTABLE);
    expect(42, vm.call(extras, "getInt", "(" + STRING + ")I", "key"));
    expect(2, vm.call(copy, "getItemCount", "()I"));
    Object one = vm.call(copy, "getItemAt", "(I)" + Clips.ITEM, 0);
    expect("one", vm.call(one, "getText", "()" + TEXT));
    expect("<b>one</b>", vm.call(one, "getHtmlText", "()" + STRING));
    Object two = vm.call(copy, "getItemAt", "(I)" + Clips.ITEM, 1);
    expect("two", vm.call(two, "getText", "()" + TEXT));
    expect("nested", Intents.of(vm.call(two, "getIntent", "()" + Intents.TYPE)).action);
    expect("content://fixture/one", GuestUri.of(vm.call(two, "getUri", "()" + GuestUri.TYPE)).text());
  }

  private static void roundTrip(Vm from, Vm to) throws Exception {
    Obj uri = GuestUri.parse("content://fixture/one");
    Obj data = clip(from, uri);
    long created = (long) from.call(from.call(data, "getDescription", "()" + Clips.ABOUT), "getTimestamp", "()J");
    Obj intent = from.construct(Intents.TYPE);
    from.call(intent, "setClipData", "(" + Clips.CLIP + ")V", data);
    Obj received = transfer(from, to, intent);
    checkClip(to, (Obj) to.call(received, "getClipData", "()" + Clips.CLIP), created);

    Obj builder = from.construct(Jobs.BUILDER, "(I" + Component.TYPE + ")V", 7, Component.peer(new Component("fixture", "fixture.Work")));
    Obj plain = transfer(from, to, (Obj) from.call(builder, "build", "()" + Jobs.INFO));
    expect(null, to.call(plain, "getRequiredNetwork", "()" + REQUEST));
    expect(null, to.call(plain, "getTriggerContentUris", "()[" + Jobs.TRIGGER));
    expect(-1L, to.call(plain, "getEstimatedNetworkUploadBytes", "()J"));
    from.call(builder, "setClipData", "(" + Clips.CLIP + "I)" + Jobs.BUILDER, data, 3);
    Obj trigger = from.construct(Jobs.TRIGGER, "(" + GuestUri.TYPE + "I)V", uri, 1);
    from.call(builder, "addTriggerContentUri", "(" + Jobs.TRIGGER + ")" + Jobs.BUILDER, trigger);
    Obj exact = from.construct(Jobs.TRIGGER, "(" + GuestUri.TYPE + "I)V", GuestUri.parse("content://fixture/two"), 0);
    from.call(builder, "addTriggerContentUri", "(" + Jobs.TRIGGER + ")" + Jobs.BUILDER, exact);
    from.call(builder, "setTriggerContentUpdateDelay", "(J)" + Jobs.BUILDER, 8100L);
    from.call(builder, "setTriggerContentMaxDelay", "(J)" + Jobs.BUILDER, 32000L);
    from.call(builder, "setEstimatedNetworkBytes", "(JJ)" + Jobs.BUILDER, 5_000_000_000L, 456L);
    from.call(builder, "setMinimumNetworkChunkBytes", "(J)" + Jobs.BUILDER, 100L);
    Obj request = from.construct(BUILDER);
    from.call(request, "addCapability", "(I)" + BUILDER, 12);
    from.call(request, "addTransportType", "(I)" + BUILDER, 1);
    from.call(request, "setSubscriptionIds", "(Ljava/util/Set;)" + BUILDER, Set.of(11, 13));
    from.call(builder, "setRequiredNetwork", "(" + REQUEST + ")" + Jobs.BUILDER, from.call(request, "build", "()" + REQUEST));
    Obj info = transfer(from, to, (Obj) from.call(builder, "build", "()" + Jobs.INFO));
    checkClip(to, (Obj) to.call(info, "getClipData", "()" + Clips.CLIP), created);
    expect(3, to.call(info, "getClipGrantFlags", "()I"));
    expect(8100L, to.call(info, "getTriggerContentUpdateDelay", "()J"));
    expect(32000L, to.call(info, "getTriggerContentMaxDelay", "()J"));
    expect(5_000_000_000L, to.call(info, "getEstimatedNetworkDownloadBytes", "()J"));
    expect(456L, to.call(info, "getEstimatedNetworkUploadBytes", "()J"));
    expect(100L, to.call(info, "getMinimumNetworkChunkBytes", "()J"));
    Object[] triggers = (Object[]) to.call(info, "getTriggerContentUris", "()[" + Jobs.TRIGGER);
    expect(2, triggers.length);
    expect(1, to.call(triggers[0], "getFlags", "()I"));
    expect("content://fixture/one", GuestUri.of(to.call(triggers[0], "getUri", "()" + GuestUri.TYPE)).text());
    expect(0, to.call(triggers[1], "getFlags", "()I"));
    expect("content://fixture/two", GuestUri.of(to.call(triggers[1], "getUri", "()" + GuestUri.TYPE)).text());
    Object network = to.call(info, "getRequiredNetwork", "()" + REQUEST);
    expect(1, to.call(network, "hasCapability", "(I)Z", 12));
    expect(1, to.call(network, "hasTransport", "(I)Z", 1));
    expect(0, to.call(network, "hasTransport", "(I)Z", 0));
    Object ids = to.call(network, "getSubscriptionIds", "()Ljava/util/Set;");
    expect(List.of(11, 13), Beans.list(to, ids).stream().map(Interpreter::identity).toList());
  }

  private static void pendingIntents(Vm vm) {
    String read = "(" + Parcels.TYPE + ")" + PendingIntents.TYPE;
    Obj token = PendingIntents.of(vm).fromRemote("getBroadcast", 1, new Obj[]{Intents.peer(new Intents())}, 0);
    try (Parcels full = new Parcels()) {
      Obj parcel = Parcels.peer(vm, full);
      for (Obj value : new Obj[]{token, null}) {
        vm.callStatic(PendingIntents.TYPE, "writePendingIntentOrNullToParcel",
            "(" + PendingIntents.TYPE + Parcels.TYPE + ")V", value, parcel);
      }
      full.setPosition(0);
      expect(token, vm.callStatic(PendingIntents.TYPE, "readPendingIntentOrNullFromParcel", read, parcel));
      expect(28, full.position());
      expect(null, vm.callStatic(PendingIntents.TYPE, "readPendingIntentOrNullFromParcel", read, parcel));
      expect(56, full.position());
      for (String tail : List.of("what follows", "x")) {
        try (Parcels copy = new Parcels()) {
          full.setPosition(0);
          copy.writeInt(full.readInt()); // A peer copied only the token's first word.
          copy.writeString(tail);
          copy.setPosition(0);
          expect(null, vm.callStatic(PendingIntents.TYPE, "readPendingIntentOrNullFromParcel", read, Parcels.peer(vm, copy)));
          expect(4, copy.position());
          expect(tail, copy.readString());
          copy.setPosition(0);
          expect(null, copy.readBinder(vm));
          expect(copy.rawSize() < 24 ? 0 : 24, copy.position());
        }
      }
      vm.call(parcel, "recycle", "()V");
      try {
        vm.callStatic(PendingIntents.TYPE, "readPendingIntentOrNullFromParcel", read, parcel);
        throw new AssertionError("read a recycled Parcel");
      } catch (Vm.Thrown error) {
        if (!(error.value instanceof IllegalStateException)) throw error;
      }
    }
  }

  private static void binders(Vm from, Vm to) throws Exception {
    Obj binder = from.construct(Binders.BINDER);
    try (Parcels out = new Parcels(); Parcels in = new Parcels()) {
      Obj parcel = Parcels.peer(from, out);
      from.call(parcel, "writeBinderList", "(Ljava/util/List;)V", java.util.Arrays.asList(binder, null));
      from.call(parcel, "writeValue", "(Ljava/lang/Object;)V", binder);
      out.writeInt(1234);
      expect(4 + 2 * 28 + 4 + 28 + 4, out.rawSize());
      to.processes.binders.decode(from.processes.binders.encode(out), in);
      Obj copy = Parcels.peer(to, in);
      Object[] values = (Object[]) to.call(copy, "createBinderArray", "()[" + Binders.IBINDER);
      expect(2, values.length);
      if (values[0] == null) throw new AssertionError("lost binder");
      expect(null, values[1]);
      expect(values[0], to.call(copy, "readValue", "(Ljava/lang/ClassLoader;)Ljava/lang/Object;", (Object) null));
      expect(1234, in.readInt());
      in.setPosition(4 + 24);
      in.writeInt(0); // The stability word is ordinary data, checked when the binder is read.
      in.setPosition(4);
      expect(null, in.readBinder(to));
      expect(32, in.position());
    }
  }

  public static void main(String[] args) throws Exception {
    Vm from = new Vm(List.of(), "fixture"), to = new Vm(List.of(), "fixture");
    roundTrip(from, from);
    try (ArtProcesses local = ArtProcesses.createHub(from, Path.of("unused"), List.of());
         ArtProcesses remote = ArtProcesses.createHub(to, Path.of("unused"), List.of())) {
      from.processes = local;
      to.processes = remote;
      roundTrip(from, to);
      binders(from, to);
      pendingIntents(from);
    }
    System.out.println("ParcelRoundTripTest passed");
  }
}
