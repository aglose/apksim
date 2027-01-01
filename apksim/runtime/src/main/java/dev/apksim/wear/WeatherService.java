package dev.apksim.wear;

import android.content.ComponentName;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.RemoteException;
import dev.apksim.SimClock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;

/**
 * Wear OS's weather provider, com.google.android.wearable.dwf.weather, which the Watch Face Format's runtime binds for a
 * face's [WEATHER.*] values. The values are {@link Weather}'s.
 *
 * <p>Calls and callbacks are one-way, and each message is a Bundle. Codes, keys and what an entry is valid for are those of
 * the provider and the runtime in the Wear OS 6.1 system image.
 */
final class WeatherService extends Binder {
  static final ComponentName COMPONENT = new ComponentName("com.google.android.wearable.dwf.weather",
      "com.google.android.wearable.dwf.weather.service.WeatherProviderService");

  private static final String LIBRARY = "com.google.android.wearable.libraries.weather.provider.";
  private static final String DESCRIPTOR = LIBRARY + "IWeatherProviderService";
  private static final int VERSION = 1, REGISTER = 2, GET = 3, UNREGISTER = 4, REQUEST_UPDATE = 5;  // after FIRST_CALL_TRANSACTION
  private static final int SUCCESS = 2, ERROR = 3;
  private static final int CELSIUS = 1, FAHRENHEIT = 2;

  /** The receivers that asked to hear of changes. Guarded by itself. */
  private final Set<ComponentName> clients = new LinkedHashSet<>();

  @Override
  protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
    if (code == INTERFACE_TRANSACTION) {
      reply.writeString(DESCRIPTOR);
      return true;
    }
    if (code < FIRST_CALL_TRANSACTION || code > LAST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
    data.enforceInterface(DESCRIPTOR);
    switch (code - FIRST_CALL_TRANSACTION) {
      case VERSION -> {
        reply.writeNoException();
        reply.writeInt(1);
      }
      case REGISTER -> {
        ComponentName client = client(data);
        if (client != null) synchronized (clients) {
          clients.add(client);
        }
        done(data.readStrongBinder(), "IRegisterForUpdatesCallback");
      }
      case UNREGISTER -> {
        ComponentName client = client(data);
        synchronized (clients) {
          clients.remove(client);
        }
        done(data.readStrongBinder(), "IUnregisterFromUpdatesCallback");
      }
      case GET -> {
        message(data);
        Weather.State s = Weather.state();
        IBinder callback = data.readStrongBinder();
        if (s.available()) answer(callback, "IGetWeatherCallback", SUCCESS, weather(s));
        else answer(callback, "IGetWeatherCallback", ERROR, error("No weather (watch weather off)"));
      }
      case REQUEST_UPDATE -> {
        // The provider fetches, then tells the client: here there is nothing newer to fetch.
        ComponentName client = client(data);
        if (client != null) Weather.tell(client);
      }
      default -> {
        System.err.println("[apksim] weather: call " + code + " is not supported");
        return super.onTransact(code, data, reply, flags);
      }
    }
    return true;
  }

  /** The weather is another: each client is told, and asks again. */
  void changed() {
    Set<ComponentName> all;
    synchronized (clients) {
      all = new LinkedHashSet<>(clients);
    }
    for (ComponentName c : all) Weather.tell(c);
  }

  void close() {
    synchronized (clients) {
      clients.clear();
    }
  }

  // ---- messages ----------------------------------------------------------------------------------------------------

  private static Bundle message(Parcel data) {
    return data.readInt() == 0 ? null : data.readBundle(ComponentName.class.getClassLoader());
  }

  private static ComponentName client(Parcel data) {
    Bundle b = message(data);
    return b == null ? null : b.getParcelable("clientComponentName", ComponentName.class);
  }

  private static void done(IBinder callback, String name) {
    answer(callback, name, SUCCESS, null);
  }

  private static void answer(IBinder callback, String name, int code, Bundle message) {
    if (callback == null) return;
    Parcel p = Parcel.obtain();
    try {
      p.writeInterfaceToken(LIBRARY + name);
      if (message != null) {
        p.writeInt(1);
        p.writeBundle(message);
      }
      callback.transact(code, p, null, FLAG_ONEWAY);
    } catch (RemoteException | RuntimeException e) {
      // As on a device's binder thread, where the client's failure is not the service's.
      System.err.println("[apksim] weather: a callback threw");
      e.printStackTrace();
    } finally {
      p.recycle();
    }
  }

  private static Bundle error(String message) {
    Bundle b = new Bundle();
    b.putInt("errorCode", 1);
    b.putString("errorMessage", message);
    return b;
  }

  private static Bundle weather(Weather.State s) {
    ZonedDateTime now = Instant.ofEpochMilli(SimClock.currentTimeMillis()).atZone(ZoneId.systemDefault());
    // A client takes the last entry that has begun, if it has not ended: each hour ends where the next begins.
    ZonedDateTime hour = now.truncatedTo(ChronoUnit.HOURS);
    ArrayList<Parcelable> timeline = new ArrayList<>();
    for (int n = 0; n < Weather.HOURS; n++) {
      ZonedDateTime begin = hour.plusHours(n);
      Weather.Forecast f = s.hour(n);
      Bundle b = new Bundle();
      b.putInt("weatherCondition", f.condition());
      b.putString("weatherConditionName", display(f.condition()));
      b.putBoolean("isDay", begin.getHour() >= 6 && begin.getHour() < 18);
      b.putInt("temperature", s.degrees(f.temp()));
      b.putInt("chanceOfPrecipitation", f.precip());
      b.putInt("dayIndex", (int) ChronoUnit.DAYS.between(now.toLocalDate(), begin.toLocalDate()));
      b.putInt("uvIndex", f.uv());
      b.putString("validityBegin", time(begin));
      b.putString("validityEnd", time(begin.plusHours(1)));
      timeline.add(named("WeatherState", b));
    }
    ArrayList<Parcelable> days = new ArrayList<>();
    for (int n = 0; n < Weather.DAYS; n++) {
      LocalDate date = now.toLocalDate().plusDays(n);
      Weather.Forecast f = s.day(n);
      Bundle b = new Bundle();
      b.putString("date", time(date.atStartOfDay(now.getZone())));
      b.putInt("weatherCondition", f.condition());
      b.putString("weatherConditionName", display(f.condition()));
      b.putInt("weatherConditionNight", f.night());
      b.putString("weatherConditionNightName", display(f.night()));
      b.putInt("temperatureHigh", s.degrees(f.high()));
      b.putInt("temperatureLow", s.degrees(f.low()));
      b.putInt("chanceOfPrecipitation", f.precip());
      b.putInt("chanceOfPrecipitationNight", f.precip());
      b.putInt("uvIndex", f.uv());
      days.add(named("WeatherDayState", b));
    }
    Bundle attribution = new Bundle();
    attribution.putString("provider", "apksim");
    attribution.putString("uri", "https://apksim.dev");
    Bundle all = new Bundle();
    all.putParcelableArrayList("timeline", timeline);
    all.putParcelableArrayList("dayForecasts", days);
    all.putParcelable("attribution", named("WeatherAttribution", attribution));
    all.putInt("temperatureUnit", s.fahrenheit() ? FAHRENHEIT : CELSIUS);
    return all;
  }

  private static String time(ZonedDateTime t) {
    return t.format(DateTimeFormatter.ISO_ZONED_DATE_TIME);
  }

  /** "Partly cloudy" for partly-cloudy. */
  private static String display(int condition) {
    String s = Weather.name(condition).replace('-', ' ');
    return Character.toUpperCase(s.charAt(0)) + s.substring(1);
  }

  // ---- classes of the client's -------------------------------------------------------------------------------------

  /** A Parcelable that writes one Bundle, as each of the library's does. */
  public abstract static class Fields implements Parcelable {
    private Bundle fields;

    @Override
    public final int describeContents() {
      return 0;
    }

    @Override
    public final void writeToParcel(Parcel p, int flags) {
      p.writeBundle(fields);
    }
  }

  /**
   * A Parcelable inside a Bundle goes by its class name, which the client loads: the name has to be the library's. The
   * library is in the client and must not be in the runtime, where it would hide the client's own. So the class is made
   * here, in a loader nobody else sees, and is only ever written.
   */
  private static Parcelable named(String name, Bundle fields) {
    try {
      Fields f = (Fields) CLASSES.computeIfAbsent(LIBRARY + name, Names.LOADER::define).getConstructor().newInstance();
      f.fields = fields;
      return f;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  private static final ConcurrentHashMap<String, Class<?>> CLASSES = new ConcurrentHashMap<>();

  private static final class Names extends ClassLoader {
    static final Names LOADER = new Names();

    private Names() {
      super(WeatherService.class.getClassLoader());
    }

    Class<?> define(String name) {
      String parent = Type.getInternalName(Fields.class);
      ClassWriter w = new ClassWriter(0);
      w.visit(Opcodes.V17, Opcodes.ACC_PUBLIC, name.replace('.', '/'), null, parent, null);
      MethodVisitor m = w.visitMethod(Opcodes.ACC_PUBLIC, "<init>", "()V", null, null);
      m.visitCode();
      m.visitVarInsn(Opcodes.ALOAD, 0);
      m.visitMethodInsn(Opcodes.INVOKESPECIAL, parent, "<init>", "()V", false);
      m.visitInsn(Opcodes.RETURN);
      m.visitMaxs(1, 1);
      m.visitEnd();
      w.visitEnd();
      byte[] b = w.toByteArray();
      return defineClass(name, b, 0, b.length);
    }
  }
}
