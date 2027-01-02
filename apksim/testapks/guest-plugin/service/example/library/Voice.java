package example.library;

/** A library's interface, whose implementation it finds with ServiceLoader. The app and the service plugin each have a copy, and a provider. */
public interface Voice {
  String says();
}
