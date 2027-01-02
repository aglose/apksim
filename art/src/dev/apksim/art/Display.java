package dev.apksim.art;

import java.awt.*;
import java.awt.event.*;
import java.awt.image.BufferedImage;
import java.util.Set;
import java.util.concurrent.BlockingQueue;
import javax.swing.*;

/** A desktop window on the same pixels and event queue as headless control. */
final class Display extends JPanel implements AutoCloseable {
  static final Set<String> MODES = Set.of("canvas", "front", "nofocus", "background", "minimized", "hidden");

  record Options(String mode, Integer windowX, boolean floatOnTop) {
    static final Options DEFAULT = new Options("canvas", null, false);
    static String validateMode(String mode) {
      if (mode == null || !MODES.contains(mode))
        throw new IllegalArgumentException("--window takes canvas, front, nofocus, background, minimized or hidden");
      return mode;
    }
  }

  private final Control control;
  private final BlockingQueue<Control.Request> queue;
  private final Options options;
  private JFrame window;
  private JMenuItem inputOwnerItem, inputActionItem;
  private int shownOwner = -1;
  private BufferedImage frame;
  private ArtSkin.Layout skinLayout;
  private volatile boolean floatOnTop;
  private volatile boolean placed;

  static String ownerLabel(int owner) {
    return switch (owner) {
      case 3 -> dev.apksim.HostOs.MAC ? "Control: This Mac" : "Control: This Window";
      case 2 -> "Control: Remote User";
      case 1 -> "Control: Automation";
      default -> "Control: Shared";
    };
  }

  static String actionLabel(int owner) {
    return owner == 3 ? "Return to Shared Control" : "Take Control";
  }

  Display(String name, Control control, Options options) throws Exception {
    this.control = control;
    queue = control.requests;
    this.options = options == null ? Options.DEFAULT : options;
    floatOnTop = this.options.floatOnTop;
    SwingUtilities.invokeAndWait(() -> {
      window = new JFrame(name + " — apksim (art)");
      window.setDefaultCloseOperation(JFrame.DO_NOTHING_ON_CLOSE);
      window.setAlwaysOnTop(floatOnTop);
      if (this.options.mode.equals("nofocus") || this.options.mode.equals("background")) {
        window.setAutoRequestFocus(false);
      }
      if (control.hasServer()) {
        int initial = control.menuState();
        shownOwner = initial;
        JMenuBar bar = new JMenuBar();
        JMenu device = new JMenu("Device");
        inputOwnerItem = new JMenuItem(ownerLabel(initial));
        inputOwnerItem.setEnabled(false);
        inputActionItem = new JMenuItem(actionLabel(initial));
        inputActionItem.addActionListener(e -> {
          inputActionItem.setEnabled(false);
          boolean take = !inputActionItem.getText().equals("Return to Shared Control");
          control.requestWindowControl(take);
        });
        device.add(inputOwnerItem);
        device.add(inputActionItem);
        bar.add(device);
        window.setJMenuBar(bar);
      }
      window.addWindowListener(new WindowAdapter() {
        @Override public void windowClosing(WindowEvent e) { send("quit"); }
      });
      window.setContentPane(this);
      addMouseListener(new MouseAdapter() {
        private int x, y;
        private boolean pressed;
        @Override public void mousePressed(MouseEvent e) {
          pressed = false;
          if (!ready()) return;
          int[] pt = toScreen(e.getX(), e.getY());
          if (pt == null) return;
          pressed = true;
          x = pt[0];
          y = pt[1];
        }
        @Override public void mouseReleased(MouseEvent e) {
          if (!pressed) return;
          pressed = false;
          if (!ready()) return;
          int[] pt = toScreen(e.getX(), e.getY());
          if (pt == null) return;
          int endX = pt[0], endY = pt[1];
          if (Math.abs(x - endX) + Math.abs(y - endY) < 12) send("tap " + x + " " + y);
          else send("drag " + x + " " + y + " " + endX + " " + endY);
        }
      });
      addMouseWheelListener(e -> {
        if (!ready()) return;
        int[] pt = toScreen(e.getX(), e.getY());
        if (pt == null) return;
        send("drag " + pt[0] + " " + pt[1] + " " + pt[0] + " " + (pt[1] - Math.round(e.getPreciseWheelRotation() * 144)));
      });
      window.setFocusTraversalKeysEnabled(false);
      window.addKeyListener(new KeyAdapter() {
        @Override public void keyTyped(KeyEvent e) {
          if (!Character.isISOControl(e.getKeyChar())) send("type " + e.getKeyChar());
        }
        @Override public void keyPressed(KeyEvent e) {
          String key = switch (e.getKeyCode()) {
            case KeyEvent.VK_ESCAPE -> "back";
            case KeyEvent.VK_UP -> "key DPAD_UP";
            case KeyEvent.VK_DOWN -> "key DPAD_DOWN";
            case KeyEvent.VK_LEFT -> "key DPAD_LEFT";
            case KeyEvent.VK_RIGHT -> "key DPAD_RIGHT";
            case KeyEvent.VK_ENTER -> "key DPAD_CENTER";
            case KeyEvent.VK_TAB -> e.isShiftDown() ? "key TAB shift" : "key TAB";
            case KeyEvent.VK_BACK_SPACE -> "key DEL";
            default -> null;
          };
          if (key != null) send(key);
        }
      });
    });
  }

  /** Updates the Device menu indicator after an ownership change or window handoff. */
  void updateInputControl(int owner, boolean forceRefresh) {
    if (inputOwnerItem == null || (!forceRefresh && owner == shownOwner)) return;
    shownOwner = owner;
    SwingUtilities.invokeLater(() -> {
      inputOwnerItem.setText(ownerLabel(owner));
      inputActionItem.setText(actionLabel(owner));
      inputActionItem.setEnabled(true);
    });
  }

  /** What a window needs of the toolkit, for a standby that will show one. Nothing appears: a frame is not on the screen
   * before it is packed. */
  static void warmUp() throws Exception {
    if (GraphicsEnvironment.isHeadless()) return;
    SwingUtilities.invokeAndWait(() -> {
      JFrame unseen = new JFrame();
      unseen.setContentPane(new JPanel());
      unseen.getToolkit().getScreenSize();
      unseen.dispose();
    });
  }

  Frame frame() { return window; }

  private boolean ready() { return frame != null && getWidth() > 0 && getHeight() > 0; }

  private int[] toScreen(int panelX, int panelY) {
    int imgX = panelX * frame.getWidth() / getWidth();
    int imgY = panelY * frame.getHeight() / getHeight();
    ArtSkin.Layout l = skinLayout;
    if (l != null) {
      int sx = imgX - l.screenX(), sy = imgY - l.screenY();
      if (sx < 0 || sx >= l.screenW() || sy < 0 || sy >= l.screenH()) return null;
      return new int[] {sx, sy};
    }
    return new int[] {imgX, imgY};
  }

  private void send(String line) {
    Control.Request r = new Control.Request(line, true);
    r.sent().countDown(); // no socket waiting for a reply
    queue.offer(r);
  }

  void show(Framework fw, BufferedImage screen) throws Exception {
    ArtSkin skin = ArtSkin.of(fw.vm);
    ArtSkin.Layout layout = skin.layout(fw);
    BufferedImage composite = layout != null ? skin.composite(fw, screen) : null;
    BufferedImage image = composite != null ? composite : screen;
    // Bound the number of full-size frames retained when the desktop falls behind.
    SwingUtilities.invokeAndWait(() -> {
      boolean resized = frame == null || image.getWidth() != frame.getWidth() || image.getHeight() != frame.getHeight();
      frame = image;
      skinLayout = composite != null ? layout : null;
      if (resized) {
        Rectangle bounds = GraphicsEnvironment.getLocalGraphicsEnvironment().getMaximumWindowBounds();
        double scale = Math.min(1, Math.min(bounds.width * 0.85 / image.getWidth(), bounds.height * 0.85 / image.getHeight()));
        setPreferredSize(new Dimension((int) (image.getWidth() * scale), (int) (image.getHeight() * scale)));
        window.pack();
        if (!placed) {
          placed = true;
          if (options.windowX != null) {
            window.setLocation(options.windowX, Math.max(bounds.y, (bounds.height - window.getHeight()) / 2));
          } else {
            window.setLocationRelativeTo(null);
          }
          switch (options.mode) {
            case "hidden" -> window.setVisible(false);
            case "minimized" -> { window.setState(Frame.ICONIFIED); window.setVisible(true); }
            case "background" -> { window.setVisible(true); window.toBack(); }
            case "front" -> { window.setVisible(true); window.toFront(); }
            default -> window.setVisible(true);
          }
        }
      }
      repaint();
    });
  }

  /** Handles the {@code window} control command. */
  String command(String arg) {
    String trimmed = arg.trim();
    String[] out = new String[1];
    try {
      SwingUtilities.invokeAndWait(() -> {
        if (trimmed.isEmpty()) {
          String state = !window.isVisible() ? "hidden"
              : (window.getExtendedState() & Frame.ICONIFIED) != 0 ? "minimized" : "visible";
          out[0] = state + " " + getWidth() + "x" + getHeight() + (floatOnTop ? " float" : "");
          return;
        }
        String[] p = trimmed.split("\\s+");
        switch (p[0]) {
          case "front", "show" -> {
            window.setExtendedState(Frame.NORMAL);
            window.setVisible(true);
            window.toFront();
            out[0] = "ok";
          }
          case "background" -> {
            window.setAutoRequestFocus(false);
            window.setExtendedState(Frame.NORMAL);
            window.setVisible(true);
            window.toBack();
            out[0] = "ok";
          }
          case "minimize" -> {
            window.setVisible(true);
            window.setExtendedState(Frame.ICONIFIED);
            out[0] = "ok";
          }
          case "hide" -> {
            window.setVisible(false);
            out[0] = "ok";
          }
          case "close" -> {
            window.setVisible(false);
            send("quit");
            out[0] = "ok";
          }
          case "float" -> {
            if (p.length == 1) {
              out[0] = floatOnTop ? "on" : "off";
            } else if (p[1].equals("on") || p[1].equals("off") || p[1].equals("toggle")) {
              floatOnTop = p[1].equals("toggle") ? !floatOnTop : p[1].equals("on");
              window.setAlwaysOnTop(floatOnTop);
              out[0] = "ok";
            } else {
              out[0] = "error: usage: window float [on|off|toggle]";
            }
          }
          default -> {
            if (p.length == 1 && p[0].matches("[0-9]+x[0-9]+")) {
              int x = p[0].indexOf('x');
              int w = Integer.parseInt(p[0].substring(0, x));
              int h = Integer.parseInt(p[0].substring(x + 1));
              if (w < 64 || h < 64 || w > 8192 || h > 8192) {
                out[0] = "error: window size out of range";
                return;
              }
              setPreferredSize(new Dimension(w, h));
              window.pack();
              out[0] = "ok";
            } else {
              out[0] = "error: usage: window [front|show|background|minimize|hide|close|float [on|off|toggle]|WxH]";
            }
          }
        }
      });
    } catch (Exception e) {
      return "error: " + e.getMessage();
    }
    return out[0];
  }

  @Override protected void paintComponent(Graphics g) {
    super.paintComponent(g);
    if (frame == null) return;
    ((Graphics2D) g).setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
    g.drawImage(frame, 0, 0, getWidth(), getHeight(), null);
  }

  @Override public void close() { SwingUtilities.invokeLater(window::dispose); }
}
