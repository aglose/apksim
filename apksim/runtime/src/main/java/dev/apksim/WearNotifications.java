package dev.apksim;

import android.app.Notification;
import android.app.RemoteInput;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.os.Parcelable;
import android.service.notification.StatusBarNotification;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/**
 * The app's notifications on a watch ({@link WearHome}): the list, one of them with its actions, and the screen for a reply.
 * As a watch does, it draws them from what they say (title, text, messages, picture) and not from the views an app may
 * have made for a phone's shade. What a tap does is {@link Notifications}', as for the `notifications` command.
 */
final class WearNotifications {
  private static final int CARD = 0xFF2A2B2E;
  private static final int BUTTON = 0xFF3C4858;

  private final WearHome home;
  private final Notifications notifications;
  /** The key of the notification that is open, or null for the list; and the number of its action a reply is for, or -1. */
  private String open;
  private int replying = -1;
  /** How far down the list was when one of it was opened: Back leads there. */
  private int listAt;
  /** The open notification as it was drawn. */
  private Notification drawn;
  /** Which post that was: an app that keeps one Notification.Builder posts the same object again, changed. */
  private long drawnAt;

  WearNotifications(WearHome home, Notifications notifications) {
    this.home = home;
    this.notifications = notifications;
  }

  /** Back, inside these screens: false when it leaves them. */
  boolean back() {
    if (open == null) return false;
    if (replying >= 0) replying = -1; else open = null;
    return true;
  }

  /**
   * The app posted or took back something: whether to draw again. An open notification only for itself, and a reply being
   * typed is left alone while it has somewhere to go.
   */
  boolean changed() {
    StatusBarNotification now = opened();
    return now == null || replying < 0 && (now.getNotification() != drawn || ShadowSimNotificationManager.order(now) != drawnAt);
  }

  /** The open one was taken back, so the list comes next. */
  boolean leaves() {
    return open != null && opened() == null;
  }

  private StatusBarNotification opened() {
    for (StatusBarNotification sbn : notifications.shown()) if (sbn.getKey().equals(open)) return sbn;
    return null;
  }

  View view() {
    StatusBarNotification one = opened();
    if (one == null) {
      open = null;
      replying = -1;
      View list = home.scroll(all());
      WearHome.scrollTo(list, listAt);
      listAt = 0;
      return list;
    }
    Notification n = one.getNotification();
    drawn = n;
    drawnAt = ShadowSimNotificationManager.order(one);
    List<Notification.Action> actions = Notifications.actions(n);
    if (replying >= 0 && replying < actions.size() && Notifications.input(actions.get(replying)) != null) return reply(actions.get(replying));
    replying = -1;
    return home.scroll(one(one, actions));
  }

  private LinearLayout all() {
    LinearLayout list = home.list("Notifications");
    List<StatusBarNotification> shown = new ArrayList<>(notifications.shown());
    shown.sort(Comparator.comparingLong(ShadowSimNotificationManager::order).reversed());
    boolean clearable = false;
    for (StatusBarNotification sbn : shown) {
      View card = card(sbn.getNotification(), false);
      card.setOnClickListener(v -> {
        listAt = ((View) list.getParent()).getScrollY();
        go(sbn.getKey(), -1);
      });
      list.addView(card, wide());
      clearable |= Notifications.clearable(sbn);
    }
    if (shown.isEmpty()) {
      TextView none = new TextView(home.context);
      none.setText("No notifications");
      WearHome.text(none, 15, Color.WHITE);
      none.setPadding(0, home.dp(30), 0, 0);
      list.addView(none);
    }
    if (clearable) {
      list.addView(button("Clear all", () -> {
        for (StatusBarNotification sbn : notifications.shown()) if (Notifications.clearable(sbn)) notifications.dismiss(sbn);
        home.show(WearHome.NOTIFICATIONS);
      }), wide());
    }
    return list;
  }

  private LinearLayout one(StatusBarNotification sbn, List<Notification.Action> actions) {
    Notification n = sbn.getNotification();
    LinearLayout list = home.list(notifications.label());
    list.addView(card(n, true), wide());
    if (n.contentIntent != null) list.addView(button("Open", () -> notifications.open(sbn)), wide());
    for (int i = 0; i < actions.size(); i++) {
      Notification.Action action = actions.get(i);
      int number = i;
      list.addView(button(String.valueOf(action.title), () -> {
        if (Notifications.input(action) != null) go(sbn.getKey(), number);
        else notifications.press(action);
      }), wide());
    }
    if (Notifications.clearable(sbn)) {
      list.addView(button("Dismiss", () -> {
        notifications.dismiss(sbn);
        go(null, -1);
      }), wide());
    }
    return list;
  }

  /** What a watch asks for a reply with: the app's choices, and a field for any other text where the action takes one. */
  private View reply(Notification.Action action) {
    RemoteInput input = Notifications.input(action);
    LinearLayout list = home.list(input.getLabel() == null ? String.valueOf(action.title) : input.getLabel().toString());
    EditText field = null;
    if (input.getAllowFreeFormInput()) {
      field = new EditText(home.context);
      field.setSingleLine(true);
      field.setImeOptions(EditorInfo.IME_ACTION_SEND);
      field.setContentDescription("Reply");
      WearHome.text(field, 15, Color.WHITE);
      EditText typed = field;
      field.setOnEditorActionListener((v, id, e) -> {
        // The Enter key comes here pressed and again released; an input method's action has no event.
        if (e == null || e.getAction() == KeyEvent.ACTION_DOWN) send(action, typed.getText().toString(), false);
        return true;
      });
      list.addView(field, wide());
      list.addView(button("Send", () -> send(action, typed.getText().toString(), false)), wide());
    }
    if (input.getChoices() != null) {
      for (CharSequence choice : input.getChoices()) list.addView(button(choice.toString(), () -> send(action, choice.toString(), true)), wide());
    }
    View scroll = home.scroll(list);
    if (field != null) field.requestFocus();
    return scroll;
  }

  private void send(Notification.Action action, String text, boolean choice) {
    if (text.isEmpty()) return;
    String said = notifications.reply(action, text, choice);
    if (!said.equals("ok")) System.err.println("[apksim] notification reply: " + said);
    // A reply that starts an activity has brought the app to the front, and closed these screens.
    if (home.isOpen()) go(open, -1);
  }

  private void go(String key, int action) {
    open = key;
    replying = action;
    home.show(WearHome.NOTIFICATIONS);
  }

  /** The notification's icon, title and text; {@code whole}: all of the text, and its picture. */
  private View card(Notification n, boolean whole) {
    LinearLayout card = home.column();
    card.setBackground(WearHome.round(CARD, home.dp(22)));
    card.setPadding(home.dp(12), home.dp(8), home.dp(12), home.dp(10));
    LinearLayout top = new LinearLayout(home.context);
    top.setGravity(Gravity.CENTER_VERTICAL);
    Drawable small = drawable(n.getSmallIcon());
    if (small != null) {
      small = small.mutate();
      small.setTint(Color.WHITE);
      ImageView icon = new ImageView(home.context);
      icon.setImageDrawable(small);
      LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(home.dp(16), home.dp(16));
      size.setMarginEnd(home.dp(6));
      top.addView(icon, size);
    }
    top.addView(line(Notifications.title(n), 15, Color.WHITE, whole ? 3 : 1));
    card.addView(top);
    if (!whole) {
      card.addView(line(Notifications.text(n), 13, Color.LTGRAY, 2));
      return card;
    }
    CharSequence big = n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT);
    Parcelable[] messages = n.extras.getParcelableArray(Notification.EXTRA_MESSAGES);
    CharSequence[] lines = n.extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES);
    if (messages != null && messages.length > 0) {
      for (Notification.MessagingStyle.Message m : Notification.MessagingStyle.Message.getMessagesFromBundleArray(messages)) {
        String who = m.getSenderPerson() == null || m.getSenderPerson().getName() == null ? "" : m.getSenderPerson().getName().toString();
        // In a conversation of two the title is the sender's name.
        String from = who.isEmpty() || who.equals(Notifications.title(n)) ? "" : who + ": ";
        card.addView(line(from + m.getText(), 13, Color.LTGRAY, Integer.MAX_VALUE));
      }
    } else if (big == null && lines != null) {
      for (CharSequence l : lines) card.addView(line(l, 13, Color.LTGRAY, Integer.MAX_VALUE));
    } else {
      card.addView(line(big != null ? big : Notifications.text(n), 13, Color.LTGRAY, Integer.MAX_VALUE));
    }
    Object picture = n.extras.get(Notification.EXTRA_PICTURE);
    Drawable shown = picture instanceof Bitmap b ? new android.graphics.drawable.BitmapDrawable(home.context.getResources(), b)
        : n.extras.get(Notification.EXTRA_PICTURE_ICON) instanceof Icon i ? drawable(i) : null;
    if (shown != null) {
      ImageView image = new ImageView(home.context);
      image.setImageDrawable(shown);
      image.setScaleType(ImageView.ScaleType.CENTER_CROP);
      LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, home.dp(80));
      size.topMargin = home.dp(6);
      card.addView(image, size);
    }
    return card;
  }

  private Drawable drawable(Icon icon) {
    try {
      return icon == null ? null : notifications.load(icon);
    } catch (RuntimeException e) {
      return null;  // a resource the framework cannot load here: the words are enough
    }
  }

  private TextView line(CharSequence text, int sp, int color, int max) {
    TextView v = new TextView(home.context);
    v.setText(text);
    WearHome.text(v, sp, color);
    v.setGravity(Gravity.START);
    v.setMaxLines(max);
    v.setEllipsize(TextUtils.TruncateAt.END);
    return v;
  }

  private TextView button(String label, Runnable tapped) {
    TextView b = new TextView(home.context);
    b.setText(label);
    WearHome.text(b, 15, Color.WHITE);
    b.setMinHeight(home.dp(44));
    b.setBackground(WearHome.round(BUTTON, home.dp(22)));
    b.setOnClickListener(v -> tapped.run());
    return b;
  }

  private LinearLayout.LayoutParams wide() {
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
    lp.topMargin = home.dp(6);
    return lp;
  }
}
