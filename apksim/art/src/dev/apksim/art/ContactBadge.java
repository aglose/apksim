package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.widget.QuickContactBadge: a picture that opens the card of the contact, address or number it was given. The device has no contacts to look one up in. */
final class ContactBadge extends Image {
  private Object contact; // what a tap opens
  private Object without; // the kinds of data the card leaves out
  ContactBadge(Vm vm, Obj peer) { super(vm, peer); }
  @Override void init(Obj context, Obj set, int attr, int style) {
    super.init(context, set, attr, style);
    setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> { open(); return null; }));
  }
  private void open() {
    if (contact == null) return;
    Obj i = vm.construct("Landroid/content/Intent;", "(Ljava/lang/String;)V", "android.provider.action.QUICK_CONTACT");
    vm.call(i, "setData", "(Landroid/net/Uri;)Landroid/content/Intent;", contact);
    if (without != null) vm.call(i, "putExtra", "(Ljava/lang/String;[Ljava/lang/String;)Landroid/content/Intent;", "android.provider.extra.EXCLUDE_MIMES", without);
    vm.call(context, "startActivity", "(Landroid/content/Intent;)V", i);
  }
  private void to(Object uri) { contact = uri; setEnabled(uri != null); }
  private Object uri(String scheme, String part) {
    return part == null ? null : vm.callStatic("Landroid/net/Uri;", "fromParts", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Landroid/net/Uri;", scheme, part, null);
  }
  void assignContactUri(Object u) { to(u); }
  void assignContactFromEmail(String s, boolean lazy) { to(uri("mailto", s)); }
  void assignContactFromEmail(String s, boolean lazy, Obj extras) { assignContactFromEmail(s, lazy); }
  void assignContactFromPhone(String s, boolean lazy) { to(uri("tel", s)); }
  void assignContactFromPhone(String s, boolean lazy, Obj extras) { assignContactFromPhone(s, lazy); }
  void setImageToDefault() { setImageDrawable(drawable(vm.resources.identifier("ic_contact_picture", "drawable", "android"))); }
  void setMode(int v) {} // the size of a card, which Android has ignored since version 5
  void setExcludeMimes(Object[] v) { without = v; }
  void setOverlay(Obj d) { overlay = d; invalidate(); }
  private Obj overlay;
  @Override void onDraw(Obj canvas) {
    super.onDraw(canvas);
    if (overlay == null || !enabled) return;
    Drawing.bounds(vm, overlay, 0, 0, width, height);
    Drawing.draw(vm, overlay, (GuestCanvas) canvas.data);
  }
}
