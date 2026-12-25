# App widgets

An app's home screen widgets are drawn by the launcher from `RemoteViews` the app sends to a system service. apksim has
neither, so `AppWidgetManager` was Robolectric's: no provider was installed, an update went nowhere, and nobody could see
a widget. The service is here now, and is not made before an app asks for `AppWidgetManager`.

## The service (`AppWidgets`)
The framework's own `AppWidgetManager`, `AppWidgetHost` and `AppWidgetHostView` run, over an `IAppWidgetService` in this
process. `getService("appwidget")` is Robolectric's proxy, which answers nothing, so two constructor shadows hand the
service in; the third class gets the plain ViewGroup shadow in place of Robolectric's stand-in for it.
- **Providers** are read from the manifest as `AppWidgetServiceImpl` reads them: each enabled receiver of
  `APPWIDGET_UPDATE` with the `android.appwidget.provider` meta-data. Read again at every question, so a component the
  app enables shows up. Only the app's own: no other app is installed.
- **Broadcasts**: ENABLED with a provider's first widget, UPDATE when one is bound (also for one with a configure
  activity) and every `updatePeriodMillis` (30 minutes at least, of uptime, which `clock` does not move), OPTIONS_CHANGED,
  DELETED, DISABLED with the last.
- **Updates** are copied, as a parcel would, merged when partial, and refused over the bitmap limit of six bytes a pixel
  of screen. A host that is not listening is told of what it missed when it starts.
- **Lists** need nothing here: Android 17's `AppWidgetManager` binds the app's `RemoteViewsService` itself and sends the
  rows along with the views.
- **Settings**: a widget with a configure activity waits for it, and the framework sends no rows until then. It is over when
  the activity finishes with RESULT_OK (`TestActivities.finish`), and the widget gets a second UPDATE.
- Binding needs no permission: the user's "always allow" is taken as given.
- Test runs have the service too, and it is empty again before each test (`reset`, `LeftWidgetTest`).

## What was checked
`AppWidgetTest`: a host of the test's own, the manifest's providers, update, click, options, delete, news missed while the
host does not listen, the settings, a list from a `RemoteViewsService` and its change, the bitmap limit, a provider disabled and
enabled, `updateAppWidgetProviderInfo`, previews. `LeftWidgetTest`: a widget one test leaves is gone in the next. Test app:
`CounterWidget` and `ListWidget` (`Widgets.kt`). By hand in a live launch, with an activity that hosts both: they are drawn,
the settings open from the host and answer it, the button counts.

## Not done
A home screen to place widgets on, so an app cannot ask for one to be pinned. Widgets are gone when the process ends. An
app's `setWidgetPreview` is kept and given back, and nothing draws it. No bind dialog (`ACTION_APPWIDGET_BIND`). A provider the
app disables keeps the widgets bound to it. No test waits for a periodic update. Nothing was compared with an emulator.
