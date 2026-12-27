package dev.apksim;

import static dev.apksim.SimWindow.*;

import java.awt.Color;
import java.awt.Dimension;
import java.awt.EventQueue;
import java.awt.FileDialog;
import java.awt.Graphics;
import java.awt.Graphics2D;
import java.awt.GraphicsEnvironment;
import java.awt.RenderingHints;
import java.awt.Toolkit;
import java.awt.datatransfer.DataFlavor;
import java.awt.event.KeyAdapter;
import java.awt.event.KeyEvent;
import java.awt.event.MouseAdapter;
import java.awt.event.MouseEvent;
import java.awt.event.MouseWheelEvent;
import java.awt.event.WindowAdapter;
import java.awt.event.WindowEvent;
import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.stream.Collectors;
import javax.imageio.ImageIO;
import javax.swing.*;

/** Windows desktop. Only the event thread touches Swing, only Host consumes the input queue.
 * The raster thread owns the frame until present returns, so never put its buffer on the event queue. */
final class DesktopWindow extends JPanel {
  private final JFrame window;
  private final boolean viewer;
  private final ConcurrentLinkedQueue<Input> input = new ConcurrentLinkedQueue<>();
  record Input(SimWindow.Event event, long at) {}
  private volatile boolean closeHides;
  private volatile String state = "hidden";
  private volatile boolean floating;
  private boolean dragging;
  private int width, height;
  private BufferedImage image;
  private BufferedImage top, bottom;

  static DesktopWindow open(int w, int h, String title, int mode, boolean viewer) {
    DesktopWindow[] result = new DesktopWindow[1];
    try {
      EventQueue.invokeAndWait(() -> result[0] = new DesktopWindow(w, h, title, mode, viewer));
    } catch (Exception e) {
      throw new IllegalStateException("Could not create a desktop window. Use --headless without a display.", e);
    }
    return result[0];
  }

  private DesktopWindow(int w, int h, String title, int mode, boolean viewer) {
    window = new JFrame(title);
    this.viewer = viewer;
    setBackground(Color.BLACK);
    setFocusable(true);
    setFocusTraversalKeysEnabled(false);
    window.setContentPane(this);
    window.setDefaultCloseOperation(WindowConstants.DO_NOTHING_ON_CLOSE);
    window.addWindowListener(new WindowAdapter() {
      @Override public void windowClosing(WindowEvent e) { closeWindow(); }
      @Override public void windowIconified(WindowEvent e) { state = "minimized"; }
      @Override public void windowDeiconified(WindowEvent e) { state = "front"; }
    });
    if (!viewer) {
      installInput();
      JMenuBar bar = new JMenuBar();
      // The same tags as DeviceControls.MENU, so each action follows its control command.
      menu(bar, "Device", "Back", 17, "Home", 4, "Lock", 5, "Rotate left", 6, "Rotate right", 7,
          "Fold", 48, "Phone", 31, "Foldable", 47, "Tablet", 33, "Desktop", 34, "TV", 35);
      menu(bar, "Display", "Light / dark", 8, "Larger text", 9, "Smaller text", 10, "Reset text", 11,
          "Animations", 12, "Layout bounds", 28, "Status bar", 40, "Navigation bar", 41);
      menu(bar, "Network", "Online", 36, "Offline", 37, "3G", 38, "Lossy", 39, "Wi-Fi", 49, "Cellular", 50);
      menu(bar, "Tools", "Screenshot", 1, "Start / stop recording", 2, "Memory warning", 13,
          "Match fingerprint", 26, "Reject fingerprint", 27, "Accessibility", 29);
      window.setJMenuBar(bar);
    }
    resizeDisplay(w, h);
    window.setLocationByPlatform(true);
    Boolean kept = Restarts.floating();
    floating = kept != null ? kept : Boolean.getBoolean("apksim.floatOnTop");
    window.setAlwaysOnTop(floating);
    showMode(mode);
  }

  private void menu(JMenuBar bar, String name, Object... items) {
    JMenu menu = bar.add(new JMenu(name));
    for (int i = 0; i < items.length; i += 2) {
      int tag = (Integer) items[i + 1];
      menu.add((String) items[i]).addActionListener(e -> send(COMMAND, tag, 0, 0));
    }
  }

  void title(String title) { EventQueue.invokeLater(() -> window.setTitle(title)); }
  void mode(int mode) { EventQueue.invokeLater(() -> showMode(mode)); }
  String state() { return state; }
  boolean floating() { return floating; }

  void floatWindow(int on) {
    EventQueue.invokeLater(() -> {
      floating = on < 0 ? !floating : on != 0;
      window.setAlwaysOnTop(floating);
    });
  }

  private void showMode(int mode) {
    if (mode == 5) mode = 0; // the Mac's canvas opens as a standalone window here
    state = MODES[mode];
    if (mode == 4) { window.setVisible(false); return; }
    window.setAutoRequestFocus(mode == 0);
    window.setState(mode == 3 ? JFrame.ICONIFIED : JFrame.NORMAL);
    window.setVisible(true);
    if (mode == 2) window.toBack();
    if (mode == 0) { window.toFront(); requestFocusInWindow(); }
  }

  void hideOnClose(boolean hide) { closeHides = hide; }
  void closeWindow() {
    if (viewer || closeHides) mode(4);
    else send(CLOSE, 0, 0, 0);
  }

  private void send(int type, float x, float y, float value) {
    input.add(new Input(new SimWindow.Event(type, x, y, value), System.nanoTime()));
    Host.wake();
  }

  Input next() { return input.poll(); }

  private void installInput() {
    MouseAdapter mouse = new MouseAdapter() {
      @Override public void mousePressed(MouseEvent e) {
        requestFocusInWindow();
        if (SwingUtilities.isLeftMouseButton(e)) dragging = point(DOWN, e.getX(), e.getY(), 0);
        if (SwingUtilities.isRightMouseButton(e)) send(BACK, 0, 0, 0);
      }
      @Override public void mouseDragged(MouseEvent e) {
        if (dragging) point(MOVE, e.getX(), e.getY(), 0);
      }
      @Override public void mouseReleased(MouseEvent e) {
        if (dragging && SwingUtilities.isLeftMouseButton(e)) {
          point(UP, e.getX(), e.getY(), 0);
          dragging = false;
        }
      }
      @Override public void mouseWheelMoved(MouseWheelEvent e) {
        point(WHEEL, e.getX(), e.getY(), (float) -e.getPreciseWheelRotation());
      }
    };
    addMouseListener(mouse);
    addMouseMotionListener(mouse);
    addMouseWheelListener(mouse);
    addKeyListener(new KeyAdapter() {
      @Override public void keyPressed(KeyEvent e) {
        if (e.isControlDown() && e.getKeyCode() == KeyEvent.VK_V) { pasteClipboard(); return; }
        if (e.getKeyCode() == KeyEvent.VK_ESCAPE) { send(BACK, 0, 0, 0); return; }
        int code = switch (e.getKeyCode()) {
          case KeyEvent.VK_ENTER -> android.view.KeyEvent.KEYCODE_ENTER;
          case KeyEvent.VK_BACK_SPACE -> android.view.KeyEvent.KEYCODE_DEL;
          case KeyEvent.VK_DELETE -> android.view.KeyEvent.KEYCODE_FORWARD_DEL;
          case KeyEvent.VK_UP -> android.view.KeyEvent.KEYCODE_DPAD_UP;
          case KeyEvent.VK_DOWN -> android.view.KeyEvent.KEYCODE_DPAD_DOWN;
          case KeyEvent.VK_LEFT -> android.view.KeyEvent.KEYCODE_DPAD_LEFT;
          case KeyEvent.VK_RIGHT -> android.view.KeyEvent.KEYCODE_DPAD_RIGHT;
          case KeyEvent.VK_TAB -> android.view.KeyEvent.KEYCODE_TAB;
          default -> 0;
        };
        if (code != 0) send(KEY, e.isShiftDown() ? android.view.KeyEvent.META_SHIFT_ON : 0, 0, code);
      }
      @Override public void keyTyped(KeyEvent e) {
        if (!Character.isISOControl(e.getKeyChar())) send(CHAR, 0, 0, e.getKeyChar());
      }
    });
  }

  int pasteClipboard() {
    try {
      String s = (String) Toolkit.getDefaultToolkit().getSystemClipboard().getData(DataFlavor.stringFlavor);
      for (int i = 0; i < s.length(); i++) send(CHAR, 0, PASTED, s.charAt(i));
      return s.length();
    } catch (Exception unavailable) { return 0; }
  }

  synchronized void resizeDisplay(int w, int h) {
    width = w;
    height = h;
    image = null;
    top = bottom = null;
    zoomWindow(1);
  }

  void zoomWindow(int how) {
    EventQueue.invokeLater(() -> {
      var bounds = GraphicsEnvironment.getLocalGraphicsEnvironment().getMaximumWindowBounds();
      double fit = Math.min((bounds.width - 64.0) / width, (bounds.height - 110.0) / height);
      double k = switch (how) {
        case 0 -> 1;
        case 2 -> scale() * 1.2;
        case 3 -> scale() / 1.2;
        default -> Math.min(fit, 1);
      };
      setPreferredSize(new Dimension((int) (width * k), (int) (height * k)));
      window.pack();
    });
  }

  private double scale() { return Math.min((double) getWidth() / width, (double) getHeight() / height); }

  private synchronized boolean point(int type, float px, float py, float value) {
    double k = scale();
    if (k <= 0) return false;
    float x = (float) ((px - getWidth() * .5) / k + width * .5);
    float y = (float) ((py - getHeight() * .5) / k + height * .5);
    if ((type == DOWN || type == WHEEL) && (x < 0 || y < 0 || x >= width || y >= height)) return false;
    send(type, x, y, value);
    return true;
  }

  void clickAt(float x, float y) {
    EventQueue.invokeLater(() -> { if (point(DOWN, x, y, 0)) point(UP, x, y, 0); });
  }

  private static int[] pixels(BufferedImage image) {
    return ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
  }

  synchronized void frame(ByteBuffer bgra) {
    if (image == null) image = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB_PRE);
    bgra.duplicate().rewind().order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(pixels(image));
    repaint();
  }

  private BufferedImage strip(byte[] data) {
    if (data == null) return null;
    var layer = new BufferedImage(width, data.length / (4 * width), BufferedImage.TYPE_INT_ARGB_PRE);
    ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(pixels(layer));
    return layer;
  }

  synchronized void bars(StreamBars.Overlay bars) {
    if (width != bars.width() || height != bars.height()) return;
    top = strip(bars.top());
    bottom = strip(bars.bottom());
    repaint();
  }

  private void draw(Graphics2D g) {
    g.drawImage(image, 0, 0, null);
    if (top != null) g.drawImage(top, 0, 0, null);
    if (bottom != null) g.drawImage(bottom, 0, height - bottom.getHeight(), null);
  }

  @Override protected synchronized void paintComponent(Graphics g) {
    super.paintComponent(g);
    if (image == null) return;
    Graphics2D copy = (Graphics2D) g.create();
    try {
      double k = scale();
      copy.translate((getWidth() - width * k) / 2, (getHeight() - height * k) / 2);
      copy.scale(k, k);
      copy.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      draw(copy);
    } finally { copy.dispose(); }
  }

  private BufferedImage snapshot() {
    BufferedImage shot = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB_PRE);
    Graphics2D g = shot.createGraphics();
    try { draw(g); } finally { g.dispose(); }
    return shot;
  }

  synchronized boolean capture(ByteBuffer out, int w, int h) {
    if (image == null || w != width || h != height) return false;
    out.duplicate().order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().put(pixels(snapshot()));
    return true;
  }

  synchronized void save(String path) {
    try {
      BufferedImage shot = snapshot();
      if (path.endsWith(".ppm")) {
        try (var out = new java.io.BufferedOutputStream(java.nio.file.Files.newOutputStream(Storage.absolute(path)))) {
          out.write(("P6\n" + width + " " + height + "\n255\n").getBytes(java.nio.charset.StandardCharsets.US_ASCII));
          for (int pixel : pixels(shot)) {
            out.write(pixel >>> 16);
            out.write(pixel >>> 8);
            out.write(pixel);
          }
        }
      } else ImageIO.write(shot, "png", Storage.absolute(path).toFile());
    }
    catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
  }

  private JDialog question;
  volatile int answer;
  void askUser(String title, String message, String[] buttons) {
    answer = -1;
    EventQueue.invokeLater(() -> {
      if (question != null) question.dispose();
      var pane = new JOptionPane(message, JOptionPane.QUESTION_MESSAGE, JOptionPane.DEFAULT_OPTION, null, buttons, null);
      JDialog dialog = pane.createDialog(window, title);
      question = dialog;
      dialog.setVisible(true);
      if (question == dialog) {
        question = null;
        int index = Arrays.asList(buttons).indexOf(pane.getValue());
        answer = index < 0 ? buttons.length - 1 : index;
        Host.wake();
      }
      dialog.dispose();
    });
  }

  void cancelQuestion() {
    EventQueue.invokeLater(() -> { if (question != null) question.dispose(); question = null; });
  }

  private FileDialog picker;
  volatile String files;
  void chooseFiles(boolean multiple) {
    files = null;
    EventQueue.invokeLater(() -> {
      if (picker != null) picker.dispose();
      FileDialog dialog = new FileDialog(window, "Choose files");
      dialog.setMultipleMode(multiple);
      picker = dialog;
      dialog.setVisible(true);
      if (picker == dialog) {
        picker = null;
        files = Arrays.stream(dialog.getFiles()).map(java.io.File::getPath).collect(Collectors.joining("\n"));
        Host.wake();
      }
      dialog.dispose();
    });
  }

  void cancelPicker() {
    EventQueue.invokeLater(() -> { if (picker != null) picker.dispose(); picker = null; });
  }
}
