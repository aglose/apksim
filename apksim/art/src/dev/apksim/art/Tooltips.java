package dev.apksim.art;

/** The label a long press shows for a view with a tooltip text. */
final class Tooltips {
  private Tooltips() {}
  static boolean show(Widget w) {
    if (w.attachedWin() == null) return false;
    Vm vm = w.vm;
    Vm.Obj context = (Vm.Obj) w.context;
    Text t = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
    t.setText(w.tooltip);
    t.setTextSize(14);
    t.setTextColor(0xffffffff);
    t.setPadding(32, 13, 32, 13);
    Vm.Obj box = vm.construct("Landroid/graphics/drawable/GradientDrawable;");
    vm.call(box, "setColor", "(I)V", 0xe6616161);
    vm.call(box, "setCornerRadius", "(F)V", Float.floatToRawIntBits(4));
    t.setBackground(box);
    t.setPadding(32, 13, 32, 13);
    Vm.Obj peer = vm.allocate("Landroid/widget/PopupWindow;");
    Popups p = new Popups(vm, peer);
    peer.data = p;
    p.init(t, Lp.WRAP, Lp.WRAP, false);
    p.outsideTouchable = true;
    p.showAsDropDown(w, 0, 16, 1);
    vm.framework.loopers.postMain(p::dismiss, 2500);
    return true;
  }
}
