package dev.apksim.wear;

import android.content.ComponentName;
import android.content.Intent;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.ExternalBinders;

/**
 * Lazy {@code com.google.android.wearable.dwf.weather} ({@code IWeatherProviderService}) Binder
 * registered via {@link ExternalBinders} and backed by {@link WatchState#weather()}.
 *
 * <p>Supports both the real {@code com.google.android.wearable.libraries.weather.provider.IWeatherProviderService}
 * AIDL transactions ({@code FIRST_CALL_TRANSACTION + 2/3/4}) and direct query transactions.
 */
public final class WeatherProviderBinder {
  public static final String PACKAGE = "com.google.android.wearable.dwf.weather";
  public static final String ACTION = "com.google.android.wearable.dwf.weather.BIND";
  public static final String DESCRIPTOR =
      "com.google.android.wearable.libraries.weather.provider.IWeatherProviderService";
  public static final String LEGACY_DESCRIPTOR = "com.google.android.wearable.dwf.weather.IWeatherProviderService";
  public static final ComponentName COMPONENT =
      new ComponentName(PACKAGE, PACKAGE + ".service.WeatherProviderService");

  public static final int TRANSACTION_GET_CURRENT_WEATHER = IBinder.FIRST_CALL_TRANSACTION;
  public static final int TRANSACTION_GET_API_VERSION = IBinder.FIRST_CALL_TRANSACTION + 1;
  public static final int TRANSACTION_REGISTER_FOR_UPDATES = IBinder.FIRST_CALL_TRANSACTION + 2;
  public static final int TRANSACTION_GET_WEATHER_DATA = IBinder.FIRST_CALL_TRANSACTION + 3;
  public static final int TRANSACTION_UNREGISTER_FROM_UPDATES = IBinder.FIRST_CALL_TRANSACTION + 4;

  private static volatile IBinder instance;

  private WeatherProviderBinder() {}

  public static void register() {
    ExternalBinders.register(
        COMPONENT,
        WeatherProviderBinder::matches,
        intent -> binder(),
        false);
  }

  private static boolean matches(Intent intent) {
    if (intent == null) return false;
    if (ACTION.equals(intent.getAction())) return true;
    if (PACKAGE.equals(intent.getPackage())) return true;
    ComponentName cn = intent.getComponent();
    return cn != null && PACKAGE.equals(cn.getPackageName());
  }

  public static IBinder binder() {
    if (instance == null) {
      instance = new ServiceBinder();
    }
    return instance;
  }

  private static final class ServiceBinder extends Binder {
    ServiceBinder() {
      attachInterface(null, DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(DESCRIPTOR);
        return true;
      }
      switch (code) {
        case TRANSACTION_GET_CURRENT_WEATHER -> {
          // Accept either real or legacy descriptor
          WatchState.WeatherData w = WatchState.weather();
          Bundle b = toBundle(w);
          reply.writeNoException();
          reply.writeInt(1);
          b.writeToParcel(reply, 0);
          return true;
        }
        case TRANSACTION_GET_API_VERSION -> {
          reply.writeNoException();
          reply.writeInt(1);
          return true;
        }
        case TRANSACTION_REGISTER_FOR_UPDATES, TRANSACTION_UNREGISTER_FROM_UPDATES -> {
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TRANSACTION_GET_WEATHER_DATA -> {
          WatchState.WeatherData w = WatchState.weather();
          Bundle b = toBundle(w);
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
            b.writeToParcel(reply, 0);
          }
          return true;
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
    }

    private static Bundle toBundle(WatchState.WeatherData w) {
      Bundle b = new Bundle();
      b.putString("condition", w.condition());
      b.putFloat("temp_c", w.tempC());
      b.putFloat("feels_like_c", w.feelsLikeC());
      b.putFloat("high_c", w.highC());
      b.putFloat("low_c", w.lowC());
      b.putInt("humidity", w.humidity());
      b.putInt("uv_index", w.uvIndex());
      b.putString("location", w.location());
      b.putLong("updated_ms", w.updatedMs());
      return b;
    }
  }
}
