package dev.apksim.car;

import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.drawable.Icon;
import android.net.Uri;
import android.os.Bundle;
import android.text.SpannableString;
import android.text.Spanned;
import android.util.Log;
import android.view.Surface;
import androidx.annotation.NonNull;
import androidx.car.app.AppManager;
import androidx.car.app.CarAppService;
import androidx.car.app.CarContext;
import androidx.car.app.CarToast;
import androidx.car.app.Screen;
import androidx.car.app.Session;
import androidx.car.app.SurfaceCallback;
import androidx.car.app.SurfaceContainer;
import androidx.car.app.constraints.ConstraintManager;
import androidx.car.app.model.Action;
import androidx.car.app.model.ActionStrip;
import androidx.car.app.model.Alert;
import androidx.car.app.model.AlertCallback;
import androidx.car.app.model.CarColor;
import androidx.car.app.model.CarIcon;
import androidx.car.app.model.CarText;
import androidx.car.app.model.DateTimeWithZone;
import androidx.car.app.model.Distance;
import androidx.car.app.model.DistanceSpan;
import androidx.car.app.model.DurationSpan;
import androidx.car.app.model.ForegroundCarColorSpan;
import androidx.car.app.model.Header;
import androidx.car.app.model.ItemList;
import androidx.car.app.model.ListTemplate;
import androidx.car.app.model.MessageTemplate;
import androidx.car.app.model.Pane;
import androidx.car.app.model.PaneTemplate;
import androidx.car.app.model.Row;
import androidx.car.app.model.RowSection;
import androidx.car.app.model.SearchTemplate;
import androidx.car.app.model.SectionedItemTemplate;
import androidx.car.app.model.Tab;
import androidx.car.app.model.TabContents;
import androidx.car.app.model.TabTemplate;
import androidx.car.app.model.Template;
import androidx.car.app.model.signin.InputSignInMethod;
import androidx.car.app.model.signin.PinSignInMethod;
import androidx.car.app.model.signin.SignInTemplate;
import androidx.car.app.navigation.model.Lane;
import androidx.car.app.navigation.model.LaneDirection;
import androidx.car.app.navigation.model.Maneuver;
import androidx.car.app.navigation.model.MapController;
import androidx.car.app.navigation.model.MapWithContentTemplate;
import androidx.car.app.navigation.model.NavigationTemplate;
import androidx.car.app.navigation.model.RoutingInfo;
import androidx.car.app.navigation.model.Step;
import androidx.car.app.navigation.model.TravelEstimate;
import androidx.car.app.validation.HostValidator;
import androidx.core.graphics.drawable.IconCompat;
import androidx.lifecycle.DefaultLifecycleObserver;
import androidx.lifecycle.LifecycleOwner;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.TimeZone;
import java.util.function.Function;

/** The car app: a menu, and one screen for each template. */
public final class FixtureCarService extends CarAppService {
  /** A host signed as nobody known is refused: apksim's host must pass without ALLOW_ALL_HOSTS_VALIDATOR. */
  @NonNull
  @Override
  public HostValidator createHostValidator() {
    return new HostValidator.Builder(getApplicationContext()).build();
  }

  @NonNull
  @Override
  public Session onCreateSession() {
    return new Session() {
      @NonNull
      @Override
      public Screen onCreateScreen(@NonNull Intent intent) {
        return new MenuScreen(getCarContext());
      }

      @Override
      public void onNewIntent(@NonNull Intent intent) {
        CarToast.makeText(getCarContext(), "Opened with " + intent.getStringExtra("from"), CarToast.LENGTH_LONG).show();
      }
    };
  }

  private static CarIcon icon(CarContext context, int id) {
    return new CarIcon.Builder(IconCompat.createWithResource(context, id)).build();
  }

  /** An icon of the framework's in the library's, which wraps it whole; with a tint of its own when there is one. */
  private static CarIcon square(int color, int tint) {
    Bitmap bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888);
    bitmap.eraseColor(color);
    IconCompat icon = IconCompat.createFromIcon(Icon.createWithBitmap(bitmap));
    if (tint != 0) icon.setTint(tint);
    return new CarIcon.Builder(icon).build();
  }

  /** A resource's icon as the library's first version sends it: its name in full, and no package beside it. */
  private static CarIcon old(CarContext context, int id) {
    Bundle bundle = IconCompat.createWithResource(context, id).toBundle();
    bundle.putString("obj", context.getResources().getResourceName(id));
    bundle.remove("string1");
    return new CarIcon.Builder(IconCompat.createFromBundle(bundle)).build();
  }

  static final class MenuScreen extends Screen {
    private final Map<String, Function<CarContext, Screen>> screens = new LinkedHashMap<>();

    MenuScreen(CarContext context) {
      super(context);
      screens.put("Navigation", NavigationScreen::new);
      screens.put("Map and list", MapAndListScreen::new);
      screens.put("Search", SearchScreen::new);
      screens.put("Tabs", TabsScreen::new);
      screens.put("Sign in", SignInScreen::new);
      screens.put("Pair", PinScreen::new);
      screens.put("Choice", ChoiceScreen::new);
      screens.put("Alert", AlertScreen::new);
      screens.put("Sections", SectionsScreen::new);
      screens.put("Broken", BrokenScreen::new);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      int limit = getCarContext().getCarService(ConstraintManager.class).getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_LIST);
      ItemList.Builder list = new ItemList.Builder();
      screens.forEach((name, screen) -> list.addItem(new Row.Builder().setTitle(name).setBrowsable(true)
          .setOnClickListener(() -> getScreenManager().push(screen.apply(getCarContext()))).build()));
      return new ListTemplate.Builder().setSingleList(list.build())
          .setHeader(new Header.Builder().setTitle("Templates, lists of " + limit).setStartHeaderAction(Action.APP_ICON).build())
          .setActionStrip(new ActionStrip.Builder()
              .addAction(new Action.Builder().setTitle("Again").setOnClickListener(() -> getCarContext().startCarApp(
                  new Intent().setClassName(getCarContext(), FixtureCarService.class.getName()).putExtra("from", "itself"))).build()).build())
          .build();
    }
  }

  /** The app's map: a road, and a mark where it was tapped. */
  private static final class RoadMap implements SurfaceCallback {
    private final String name;
    private Surface surface;
    private int width, height;
    private Rect visible;
    private float x = -1, y, moved;

    RoadMap(String name) {
      this.name = name;
    }

    @Override
    public void onSurfaceAvailable(@NonNull SurfaceContainer container) {
      surface = container.getSurface();
      width = container.getWidth();
      height = container.getHeight();
      Log.i("CarFixture", name + ": surface " + width + "x" + height + " at " + container.getDpi() + " dpi");
      draw();
    }

    @Override
    public void onVisibleAreaChanged(@NonNull Rect area) {
      visible = area;
      draw();
    }

    @Override
    public void onSurfaceDestroyed(@NonNull SurfaceContainer container) {
      surface = null;
      Log.i("CarFixture", name + ": surface gone");
    }

    @Override
    public void onClick(float x, float y) {
      this.x = x;
      this.y = y;
      Log.i("CarFixture", name + ": click");
      draw();
    }

    @Override
    public void onScroll(float distanceX, float distanceY) {
      moved -= distanceX;
      Log.i("CarFixture", name + ": scroll");
      draw();
    }

    private void draw() {
      if (surface == null || !surface.isValid()) return;
      Canvas canvas = surface.lockCanvas(null);
      Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
      canvas.drawColor(Color.rgb(0x20, 0x40, 0x30));
      Rect area = visible == null ? new Rect(0, 0, width, height) : visible;
      paint.setColor(Color.rgb(0xF0, 0xF0, 0xE0));
      paint.setStrokeWidth(width / 40f);
      float middle = area.exactCenterX() + moved;
      canvas.drawLine(middle, height, middle, area.exactCenterY(), paint);
      canvas.drawLine(middle, area.exactCenterY(), width, area.exactCenterY(), paint);
      paint.setColor(Color.rgb(0x40, 0x80, 0xFF));
      canvas.drawCircle(middle, area.exactCenterY(), width / 40f, paint);
      paint.setColor(Color.RED);
      if (x >= 0) canvas.drawCircle(x, y, width / 60f, paint);
      surface.unlockCanvasAndPost(canvas);
    }
  }

  private static ActionStrip mapStrip() {
    return new ActionStrip.Builder().addAction(Action.PAN).build();
  }

  static final class NavigationScreen extends Screen {
    NavigationScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      getCarContext().getCarService(AppManager.class).setSurfaceCallback(new RoadMap("navigation"));
      Step step = new Step.Builder("Turn right").setRoad("Harbour Road")
          .setManeuver(new Maneuver.Builder(Maneuver.TYPE_TURN_NORMAL_RIGHT).setIcon(icon(getCarContext(), R.drawable.ic_turn)).build()).build();
      Step next = new Step.Builder().setRoad("Mill Lane")  // no pictures: the host's own
          .setManeuver(new Maneuver.Builder(Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW).setRoundaboutExitNumber(2).build())
          .addLane(new Lane.Builder().addDirection(LaneDirection.create(LaneDirection.SHAPE_NORMAL_LEFT, false)).build())
          .addLane(new Lane.Builder().addDirection(LaneDirection.create(LaneDirection.SHAPE_STRAIGHT, true))
              .addDirection(LaneDirection.create(LaneDirection.SHAPE_NORMAL_RIGHT, false)).build()).build();
      TravelEstimate estimate = new TravelEstimate.Builder(Distance.create(12.4, Distance.UNIT_KILOMETERS),
          DateTimeWithZone.create(1767258000000L, TimeZone.getTimeZone("UTC"))).setRemainingTimeSeconds(4500).build();
      return new NavigationTemplate.Builder()
          .setNavigationInfo(new RoutingInfo.Builder().setCurrentStep(step, Distance.create(300, Distance.UNIT_METERS)).setNextStep(next).build())
          .setDestinationTravelEstimate(estimate)
          .setMapActionStrip(mapStrip())
          .setPanModeListener(on -> CarToast.makeText(getCarContext(), "Panning " + on, CarToast.LENGTH_SHORT).show())
          .setActionStrip(new ActionStrip.Builder().addAction(new Action.Builder().setTitle("Stop").setOnClickListener(this::finish).build()).build())
          .build();
    }
  }

  /** A list longer than its card, over a map whose pan button can be on, off or gone. */
  static final class MapAndListScreen extends Screen {
    private String pan = "on";
    private boolean details;

    MapAndListScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      getCarContext().getCarService(AppManager.class).setSurfaceCallback(new RoadMap("map"));
      ItemList.Builder rows = new ItemList.Builder();
      for (String next : new String[] {"on", "off", "gone"}) {
        rows.addItem(new Row.Builder().setTitle("Pan button " + next).setOnClickListener(() -> {
          pan = next;
          invalidate();
        }).build());
      }
      SpannableString away = new SpannableString("d away, t");
      away.setSpan(DistanceSpan.create(Distance.create(5, Distance.UNIT_KILOMETERS_P1)), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      away.setSpan(ForegroundCarColorSpan.create(CarColor.GREEN), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      away.setSpan(DurationSpan.create(600), 8, 9, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      rows.addItem(new Row.Builder().setTitle("Old harbour").addText(away)
          .setImage(icon(getCarContext(), R.drawable.ic_car)).setOnClickListener(() -> getCarContext().startCarApp(
              new Intent(CarContext.ACTION_NAVIGATE, Uri.parse("geo:0,0?q=Old+harbour")))).build());
      for (int i = 0; i < 16; i++) {
        boolean opens = i == 11;
        rows.addItem(new Row.Builder().setTitle("Charger " + i).setOnClickListener(() -> {
          details = opens;
          invalidate();
        }).build());
      }
      Header header = new Header.Builder().setTitle("Chargers").setStartHeaderAction(Action.BACK).build();
      Pane.Builder pane = new Pane.Builder();
      for (int i = 0; i < 16; i++) pane.addRow(new Row.Builder().setTitle("Detail " + i).build());
      Template inner = details ? new PaneTemplate.Builder(pane.build()).setHeader(header).build()
          : new ListTemplate.Builder().setHeader(header).setSingleList(rows.build()).build();
      MapController.Builder controller = new MapController.Builder()
          .setPanModeListener(on -> CarToast.makeText(getCarContext(), "Panning " + on, CarToast.LENGTH_SHORT).show());
      if (!pan.equals("gone")) {
        controller.setMapActionStrip(new ActionStrip.Builder().addAction(new Action.Builder(Action.PAN).setEnabled(pan.equals("on")).build()).build());
      }
      return new MapWithContentTemplate.Builder().setContentTemplate(inner)
          .setMapController(controller.build()).build();
    }
  }

  static final class SearchScreen extends Screen {
    private String text;
    private boolean submitted;

    SearchScreen(CarContext context) {
      this(context, "");
    }

    SearchScreen(CarContext context, String text) {
      super(context);
      this.text = text;
    }

    private void open(String town) {
      if (town.equals("Lisbon")) {  // in this one's place, with a text of its own
        getScreenManager().pop();
        getScreenManager().push(new SearchScreen(getCarContext(), "osl"));
      } else {
        getScreenManager().push(new SearchScreen(getCarContext()));
      }
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      ItemList.Builder list = new ItemList.Builder().setNoItemsMessage("Nothing found");
      for (String town : new String[] {"Lisbon", "Oslo", "Osaka"}) {
        if (!text.isEmpty() && town.toLowerCase(java.util.Locale.ROOT).startsWith(text)) {
          // Another search screen of the same kind, for its field to be told from this one's.
          list.addItem(new Row.Builder().setTitle(town).setOnClickListener(() -> open(town)).build());
        }
      }
      if (submitted) list.addItem(new Row.Builder().setTitle("Searched for " + text).build());
      return new SearchTemplate.Builder(new SearchTemplate.SearchCallback() {
        @Override
        public void onSearchTextChanged(@NonNull String now) {
          text = now;
          submitted = false;
          invalidate();
        }

        @Override
        public void onSearchSubmitted(@NonNull String now) {
          text = now;
          submitted = true;
          invalidate();
        }
      }).setHeaderAction(Action.BACK).setSearchHint("Towns").setInitialSearchText(text).setShowKeyboardByDefault(true).setItemList(list.build()).build();
    }
  }

  static final class TabsScreen extends Screen {
    private String tab = "near", text = "";

    TabsScreen(CarContext context) {
      super(context);
    }

    private Tab tab(String id, String title) {
      return new Tab.Builder().setContentId(id).setTitle(title).setIcon(icon(getCarContext(), R.drawable.ic_turn)).build();
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      Template inner = tab.equals("near")
          ? new MessageTemplate.Builder("What is near").setDebugMessage("From the fixture").build()
          : tab.equals("find") ? find() : tab.equals("kept") ? kept() : far();
      return new TabTemplate.Builder(new TabTemplate.TabCallback() {
        @Override
        public void onTabSelected(@NonNull String id) {
          tab = id;
          invalidate();
        }
      }).setHeaderAction(Action.APP_ICON).addTab(tab("near", "Near")).addTab(tab("kept", "Kept")).addTab(tab("find", "Find")).addTab(tab("far", "Far"))
          .setActiveTabContentId(tab).setTabContents(new TabContents.Builder(inner).build()).build();
    }

    /** As long as the one below, and neither with a title: all that tells them is the tab. */
    private Template kept() {
      Pane.Builder pane = new Pane.Builder().addRow(new Row.Builder().setTitle("Kept places").addText("Two of them").build());
      for (int i = 0; i < 24; i++) pane.addRow(new Row.Builder().setTitle("Kept place " + i).build());
      return new PaneTemplate.Builder(pane.build()).build();
    }

    private Template far() {
      ItemList.Builder list = new ItemList.Builder();
      for (int i = 0; i < 24; i++) list.addItem(new Row.Builder().setTitle("Far place " + i).build());
      return new ListTemplate.Builder().setSingleList(list.build()).build();
    }

    /** A search in a tab: its callbacks are its own, not the tabs'. */
    private Template find() {
      return new SearchTemplate.Builder(new SearchTemplate.SearchCallback() {
        @Override
        public void onSearchTextChanged(@NonNull String now) {
          text = "Looking for " + now;
          invalidate();
        }

        @Override
        public void onSearchSubmitted(@NonNull String now) {
          Log.i("CarFixture", "tab search: " + now);
          text = "Found " + now;
          invalidate();
        }
      }).setSearchHint("A place").setItemList(new ItemList.Builder().setNoItemsMessage(text.isEmpty() ? "Nothing yet" : text).build()).build();
    }
  }

  /** A list to choose from, with a row that cannot be chosen; and how often the car's screen came to the display. */
  static final class ChoiceScreen extends Screen {
    private int chosen, starts;

    ChoiceScreen(CarContext context) {
      super(context);
      getLifecycle().addObserver(new DefaultLifecycleObserver() {
        @Override
        public void onStart(@NonNull LifecycleOwner owner) {
          starts++;
          invalidate();
        }
      });
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      ItemList list = new ItemList.Builder().addItem(new Row.Builder().setTitle("Fast").setImage(square(Color.RED, 0)).build())
          .addItem(new Row.Builder().setTitle("Closed").setImage(old(getCarContext(), R.drawable.ic_car)).setEnabled(false).build()).addItem(new Row.Builder().setTitle("Short").setImage(square(Color.WHITE, Color.GREEN)).build())
          .setSelectedIndex(chosen).setOnSelectedListener(index -> {
            chosen = index;
            invalidate();
          }).build();
      return new ListTemplate.Builder().setSingleList(list)
          .setHeader(new Header.Builder().setTitle("Chosen " + chosen + ", started " + starts).setStartHeaderAction(Action.BACK)
              .addEndHeaderAction(new Action.Builder().setTitle("Long").setOnClickListener(
                  () -> getScreenManager().push(new LongScreen(getCarContext(), 1))).build()).build()).build();
    }
  }

  /** A list longer than the display, whose rows open another under the same title, or show that they were pressed. */
  static final class LongScreen extends Screen {
    private final int depth;
    private int presses;

    LongScreen(CarContext context, int depth) {
      super(context);
      this.depth = depth;
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      ItemList.Builder list = new ItemList.Builder();
      for (int i = 0; i < 24; i++) {
        boolean opens = i % 2 == 0;
        list.addItem(new Row.Builder().setTitle("Row " + i + " of " + depth + (opens ? "" : ", pressed " + presses)).setOnClickListener(() -> {
          if (opens) {
            getScreenManager().push(new LongScreen(getCarContext(), depth + 1));
          } else {
            presses++;
            invalidate();
          }
        }).build());
      }
      return new ListTemplate.Builder().setSingleList(list.build())
          .setHeader(new Header.Builder().setTitle("Long").setStartHeaderAction(Action.BACK).build()).build();
    }
  }

  static final class PinScreen extends Screen {
    PinScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      return new SignInTemplate.Builder(new PinSignInMethod("48 151")).setTitle("Pair").setHeaderAction(Action.BACK)
          .setInstructions("Type this on your phone").build();
    }
  }

  static final class SignInScreen extends Screen {
    private String error;

    SignInScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      InputSignInMethod.Builder method = new InputSignInMethod.Builder(new androidx.car.app.model.InputCallback() {
        @Override
        public void onInputTextChanged(@NonNull String text) {
          error = text.length() < 4 ? "Four digits" : null;
          invalidate();
        }

        @Override
        public void onInputSubmitted(@NonNull String text) {
          if (text.equals("1234")) {
            CarToast.makeText(getCarContext(), "Signed in", CarToast.LENGTH_LONG).show();
            finish();
          } else {
            error = "Not the code";
            invalidate();
          }
        }
      }).setHint("Code");
      if (error != null) method.setErrorMessage(error);
      return new SignInTemplate.Builder(method.build()).setTitle("Sign in").setHeaderAction(Action.BACK).setInstructions("The code is 1234").build();
    }
  }

  static final class AlertScreen extends Screen {
    private String answer = "No answer yet";

    AlertScreen(CarContext context) {
      super(context);
    }

    private void show(int id, String title, long ms) {
      getCarContext().getCarService(AppManager.class).showAlert(new Alert.Builder(id, CarText.create(title), ms)
          .setSubtitle(CarText.create("Another way is 5 minutes faster"))
          .addAction(new Action.Builder().setTitle("Take it").setOnClickListener(() -> answered("Taken")).build())
          .setCallback(new AlertCallback() {
            @Override
            public void onCancel(int reason) {
              Log.i("CarFixture", title + ": cancelled " + reason);
            }

            @Override
            public void onDismiss() {
              Log.i("CarFixture", title + ": dismissed");
            }
          }).build());
    }

    private void answered(String now) {
      answer = now;
      invalidate();
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      return new MessageTemplate.Builder(answer).setIcon(CarIcon.ALERT)
          .setHeader(new Header.Builder().setTitle("Alert").setStartHeaderAction(Action.BACK).build())
          .addAction(new Action.Builder().setTitle("Ask").setBackgroundColor(CarColor.GREEN).setOnClickListener(() -> show(1, "Traffic ahead", 60_000)).build())
          .addAction(new Action.Builder().setTitle("Warn").setOnClickListener(() -> show(2, "Road closed", 4_000)).build())
          .build();
    }
  }

  static final class SectionsScreen extends Screen {
    SectionsScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      return new SectionedItemTemplate.Builder().setHeader(new Header.Builder().setTitle("Sections").setStartHeaderAction(Action.BACK).build())
          .addSection(new RowSection.Builder().setTitle("Morning").addItem(new Row.Builder().setTitle("Coffee").build()).build())
          .addSection(new RowSection.Builder().setTitle("Evening").setNoItemsMessage("Nothing planned").build())
          .build();
    }
  }

  static final class BrokenScreen extends Screen {
    BrokenScreen(CarContext context) {
      super(context);
    }

    @NonNull
    @Override
    public Template onGetTemplate() {
      throw new IllegalStateException("no template today");
    }
  }
}
