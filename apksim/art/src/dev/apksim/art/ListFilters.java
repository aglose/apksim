package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** The text a list filters its rows by, and the window that shows it over the list while someone types. */
final class ListFilters {
  private final Lists.Rows list;
  private final Text field;
  private final Popups popup;
  boolean on;

  ListFilters(Lists.Rows list) {
    this.list = list;
    Vm vm = list.vm;
    field = Views.make(vm, "Landroid/widget/EditText;", (Obj) list.context, Text.class);
    field.setTextSize(36);
    field.setTextColor(0x99ffffff);
    field.setBackgroundColor(0xbb000000);
    field.setMinWidth(480);
    field.setMaxWidth(480);
    field.setPadding(20, 20, 20, 20);
    field.setGravity(1);
    field.setFocusable(false);
    vm.call(field.peer, "addTextChangedListener", "(Landroid/text/TextWatcher;)V", Guest.callback("Landroid/text/TextWatcher;", (n, a) -> {
      if (n.equals("onTextChanged")) changed(a[0].toString());
      return null;
    }));
    Obj p = vm.allocate("Landroid/widget/PopupWindow;");
    popup = new Popups(vm, p);
    p.data = popup;
    popup.init(field, Lp.WRAP, Lp.WRAP, false);
  }

  private void changed(String text) {
    if (!text.isEmpty()) {
      on = true;
      if (!popup.isShowing() && list.isShown() && list.attached) popup.showAtLocation(list, 0x51, 0, 0);
    } else if (on) hide();
    else return;
    Lists.filter(list.vm, list.inner, text, null);
  }
  private void hide() { on = false; popup.dismiss(); }
  void set(String text) { field.setText(text); if (field.chars() != null) field.chars().select(text.length(), text.length()); }
  void clear() { if (on) field.setText(""); }
  /** The list left the screen: its window goes with it. */
  void gone() { popup.dismiss(); }
  Object text() { return field.getText(); }

  /** A key typed on the list goes into its filter. */
  boolean key(int code, Keys e, boolean press) {
    switch (code) {
      case 19, 20, 21, 22, 23, 66, 160 -> { return false; }
      case 4, 111 -> {
        if (!on) return false;
        if (!press) clear();
        return true;
      }
      case 62 -> { if (!on) return false; }
      default -> {}
    }
    return press ? field.onKeyDown(code, e) : field.onKeyUp(code, e);
  }
}
