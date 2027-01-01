package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.ContentInfo: content that comes from the clipboard, the keyboard or a drag, on its way into a view. */
final class Received implements Hosts.Attached {
  static final String TYPE = "Landroid/view/ContentInfo;", BUILDER = "Landroid/view/ContentInfo$Builder;";
  private static final String CLIP = "Landroid/content/ClipData;", ITEM = "Landroid/content/ClipData$Item;";
  final Vm vm;
  final Obj peer;
  Obj clip, link, extras;
  int source, flags;

  Received(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }
  Obj getClip() { return clip; }
  int getSource() { return source; }
  int getFlags() { return flags; }
  Obj getLinkUri() { return link; }
  Obj getExtras() { return extras; }
  void releasePermissions() {} // a clip of this process needs no permission
  void init(Received o) { clip = o.clip; link = o.link; extras = o.extras; source = o.source; flags = o.flags; }
  @Override public String toString() { return "ContentInfo{clip=" + vm.call(clip, "toString", "()Ljava/lang/String;") + ", source=" + source + ", flags=" + flags + "}"; }

  static Obj make(Vm vm, Obj clip, int source, int flags) {
    Obj out = vm.allocate(TYPE);
    Received r = new Received(vm, out);
    r.clip = clip;
    r.source = source;
    r.flags = flags;
    out.data = r;
    return out;
  }

  /** Put the text of a clip where the selection is, as a TextView takes it. */
  static void insert(Text v, Received r) {
    int count = (int) vm(v).call(r.clip, "getItemCount", "()I");
    StringBuilder all = new StringBuilder();
    for (int i = 0; i < count; i++) {
      Object piece = vm(v).call(vm(v).call(r.clip, "getItemAt", "(I)" + ITEM, i), "coerceToText", "(Landroid/content/Context;)Ljava/lang/CharSequence;", v.context);
      if (piece == null) continue;
      if (i > 0) all.append('\n');
      all.append(piece);
    }
    v.paste(all.toString());
  }
  private static Vm vm(Text v) { return v.vm; }

  static final class Builder implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Received to;
    Builder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    @Hosts.Sig("(" + CLIP + "I)") void init(Obj clip, int source) { to = (Received) make(vm, clip, source, 0).data; }
    @Hosts.Sig("(" + TYPE + ")") void init(Received from) { init(null, 0); to.init(from); }
    Builder setClip(Obj v) { to.clip = v; return this; }
    Builder setSource(int v) { to.source = v; return this; }
    Builder setFlags(int v) { to.flags = v; return this; }
    Builder setLinkUri(Obj v) { to.link = v; return this; }
    Builder setExtras(Obj v) { to.extras = v; return this; }
    Received build() {
      if (to.clip == null) throw new Vm.Thrown(new NullPointerException());
      Received out = (Received) make(vm, to.clip, to.source, to.flags).data;
      out.init(to);
      return out;
    }
  }
}
