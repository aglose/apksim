import dev.apksim.client.ApksimFrame;
import dev.apksim.client.ApksimFrames;
import dev.apksim.client.ApksimInstance;
import dev.apksim.client.ApksimLaunch;
import java.awt.Color;
import java.awt.Dimension;
import java.awt.Graphics;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.event.ComponentAdapter;
import java.awt.event.ComponentEvent;
import java.awt.event.KeyAdapter;
import java.awt.event.KeyEvent;
import java.awt.event.MouseAdapter;
import java.awt.event.MouseEvent;
import java.awt.event.MouseWheelEvent;
import java.awt.event.WindowAdapter;
import java.awt.event.WindowEvent;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import javax.imageio.ImageIO;
import javax.swing.JFrame;
import javax.swing.JPanel;
import javax.swing.SwingUtilities;

/**
 * An app in a Swing window, live: what an IDE's panel or a desktop tool does with apksim-launcher.jar. The app itself runs
 * headless in its own process; this one shows its frames and sends it the mouse and the keyboard (Escape is Back).
 * It ends with the app, also with one that restarts its own process.
 *
 * <pre>
 * scripts/build-client.sh
 * java -cp work/dist/apksim-launcher.jar client/examples/LiveView.java LAUNCHER APK [LAUNCHER OPTION...]
 * </pre>
 */
public class LiveView extends JPanel {
  private final ApksimInstance app;
  private final ApksimFrames frames;
  private final BlockingQueue<String> input = new LinkedBlockingQueue<>();
  private final List<Instant> shown = new ArrayList<>(); // the last second's paints
  // The event thread's: the frame on screen, and where it is drawn.
  private ApksimFrame frame;
  private BufferedImage image;
  private double scale = 1;
  private int left;
  private int top;
  private boolean painted = true;
  private boolean touching;
  private Duration delay = Duration.ZERO;

  public static void main(String[] args) throws Exception {
    if (args.length < 2) {
      System.err.println("usage: LiveView LAUNCHER APK [LAUNCHER OPTION...]");
      System.exit(2);
    }
    // Closing the app is main's alone, so the window only ends the stream.
    try (ApksimInstance app = ApksimLaunch.of(Path.of(args[0]), Path.of(args[1])).options("--headless")
        .options(Arrays.copyOfRange(args, 2, args.length)).output(System.err::println).start();
        ApksimFrames frames = app.frames(80, true)) {
      new LiveView(app, frames).show(Path.of(args[1]).getFileName().toString());
    }
    System.exit(0); // the event thread would keep this process
  }

  private LiveView(ApksimInstance app, ApksimFrames frames) {
    this.app = app;
    this.frames = frames;
    setBackground(Color.DARK_GRAY);
    setFocusable(true);
    MouseAdapter mouse = new MouseAdapter() {
      @Override
      public void mousePressed(MouseEvent e) {
        requestFocusInWindow();
        if (e.getButton() != MouseEvent.BUTTON1) return; // one finger, whatever another button does meanwhile
        touching = onDisplay(e); // not on the margin beside the picture: the app would see a touch outside its windows
        if (touching) touch("down", e);
      }

      @Override
      public void mouseDragged(MouseEvent e) {
        if (touching) touch("move", e);
      }

      @Override
      public void mouseReleased(MouseEvent e) {
        if (e.getButton() != MouseEvent.BUTTON1) return;
        if (touching) touch("up", e);
        touching = false;
      }

      @Override
      public void mouseWheelMoved(MouseWheelEvent e) {
        input.add("wheel " + point(e) + " " + -e.getPreciseWheelRotation());
      }
    };
    addMouseListener(mouse);
    addMouseMotionListener(mouse);
    addMouseWheelListener(mouse);
    addKeyListener(new KeyAdapter() {
      private String half = "";

      @Override
      public void keyPressed(KeyEvent e) {
        switch (e.getKeyCode()) {
          case KeyEvent.VK_ESCAPE -> input.add("back");
          case KeyEvent.VK_ENTER -> input.add("key ENTER");
          case KeyEvent.VK_BACK_SPACE -> input.add("key DEL");
          default -> { }
        }
      }

      @Override
      public void keyTyped(KeyEvent e) {
        if (Character.isISOControl(e.getKeyChar())) return;
        if (Character.isHighSurrogate(e.getKeyChar())) {
          half = String.valueOf(e.getKeyChar()); // an emoji's first half: the second comes as a key of its own
          return;
        }
        // Base64, as a command line loses its spaces.
        byte[] text = (half + e.getKeyChar()).getBytes(StandardCharsets.UTF_8);
        half = "";
        input.add("type64 " + Base64.getEncoder().encodeToString(text));
      }
    });
    addComponentListener(new ComponentAdapter() {
      @Override
      public void componentResized(ComponentEvent e) {
        double dpi = getGraphicsConfiguration().getDefaultTransform().getScaleX();
        try {
          frames.viewport((int) (getWidth() * dpi), (int) (getHeight() * dpi));
        } catch (IOException ended) {
          // The frame loop hears of it.
        }
      }
    });
  }

  /** Shows the window until it is closed or the app ends. */
  private void show(String title) throws Exception {
    Thread sender = new Thread(this::sendInput, "input");
    sender.setDaemon(true);
    sender.start();
    boolean[] closed = {false};
    ApksimFrame first = frames.next(Duration.ofSeconds(10));
    if (first == null) throw new IOException("no frame in 10 s");
    JFrame window = new JFrame(title);
    SwingUtilities.invokeAndWait(() -> {
      double fit = Math.min(1, 800.0 / first.deviceHeight());
      setPreferredSize(new Dimension((int) (first.deviceWidth() * fit), (int) (first.deviceHeight() * fit)));
      window.add(this);
      window.pack();
      window.addWindowListener(new WindowAdapter() {
        @Override
        public void windowClosing(WindowEvent e) {
          closed[0] = true;
          frames.close();
        }
      });
      window.setVisible(true);
      requestFocusInWindow();
    });
    try {
      for (ApksimFrame next = first; ; next = frames.next(Duration.ofSeconds(1))) {
        if (next != null) {
          ApksimFrame f = next;
          // Decoded and drawn before the next is asked for: a slow window skips frames rather than fall behind.
          BufferedImage picture = ImageIO.read(new ByteArrayInputStream(f.jpeg()));
          SwingUtilities.invokeAndWait(() -> {
            frame = f;
            image = picture;
            painted = false;
            repaint();
          });
        }
        SwingUtilities.invokeLater(() -> window.setTitle(title + status()));
      }
    } catch (IOException e) {
      if (!closed[0]) System.err.println("LiveView: " + e.getMessage());
    }
    window.dispose();
  }

  private String status() {
    Instant now = Instant.now();
    shown.removeIf(t -> t.isBefore(now.minusSeconds(1)));
    return " - " + shown.size() + " fps, " + delay.toMillis() + " ms after the app";
  }

  @Override
  protected void paintComponent(Graphics g) {
    super.paintComponent(g);
    if (image == null) return;
    // The display's shape can change under the window: a rotation, a fold.
    scale = Math.min((double) getWidth() / frame.deviceWidth(), (double) getHeight() / frame.deviceHeight());
    int width = (int) (frame.deviceWidth() * scale);
    int height = (int) (frame.deviceHeight() * scale);
    left = (getWidth() - width) / 2;
    top = (getHeight() - height) / 2;
    ((Graphics2D) g).setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
    g.drawImage(image, left, top, width, height, null);
    if (painted) return; // the same frame again: the window was uncovered or resized
    painted = true;
    shown.add(Instant.now());
    delay = Duration.between(frame.presented(), Instant.now());
  }

  private void touch(String action, MouseEvent e) {
    input.add("touch " + action + " " + point(e));
  }

  private boolean onDisplay(MouseEvent e) {
    double x = (e.getX() - left) / scale, y = (e.getY() - top) / scale;
    return frame != null && x >= 0 && y >= 0 && x < frame.deviceWidth() && y < frame.deviceHeight();
  }

  /** Where the mouse is on the display, in its own pixels, whatever size the frame came in. */
  private String point(MouseEvent e) {
    return (int) ((e.getX() - left) / scale) + " " + (int) ((e.getY() - top) / scale);
  }

  /** Commands take turns with the app's frames, so they are sent from here and never from the event thread. */
  private void sendInput() {
    try {
      while (true) {
        String command = input.take();
        // Moves that piled up behind a slow frame: the last one is where the finger is.
        while (command.startsWith("touch move") && input.peek() != null && input.peek().startsWith("touch move")) {
          command = input.take();
        }
        try {
          String answer = app.command(command);
          if (!answer.startsWith("ok")) System.err.println("LiveView: " + command + ": " + answer);
        } catch (IOException e) {
          if (app.onExit().isDone()) return; // the frame loop says how
          System.err.println("LiveView: " + command + ": " + e.getMessage());
        }
      }
    } catch (InterruptedException e) {
      // Nothing interrupts it.
    }
  }
}
