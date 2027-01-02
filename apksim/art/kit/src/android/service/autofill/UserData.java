package android.service.autofill;

import android.app.ActivityThread;
import android.app.Application;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.provider.Settings;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Objects;
import java.util.Set;

/** Field classification data. Only an enabled autofill service can install it in AutofillManager. */
public final class UserData implements Parcelable {
  private final String id, algorithm;
  private final ArrayList<String> values, categories;
  private final Bundle arguments, algorithms, categoryArgs;

  private UserData(Builder b) {
    id = b.id;
    values = b.values;
    categories = b.categories;
    algorithm = b.algorithm;
    arguments = b.arguments;
    algorithms = b.algorithms;
    categoryArgs = b.categoryArgs;
  }

  public String getId() { return id; }
  public String getFieldClassificationAlgorithm() { return algorithm; }
  public String getFieldClassificationAlgorithmForCategory(String category) {
    return algorithms.getString(Objects.requireNonNull(category));
  }

  private static int limit(String key, int fallback) {
    Application app = ActivityThread.currentApplication();
    return app == null ? fallback : Settings.Secure.getInt(app.getContentResolver(), "autofill_user_data_" + key, fallback);
  }
  public static int getMaxUserDataSize() { return limit("max_user_data_size", 50); }
  public static int getMaxCategoryCount() { return limit("max_category_count", 10); }
  public static int getMaxFieldClassificationIdsSize() { return limit("max_field_classification_size", 10); }
  public static int getMinValueLength() { return limit("min_value_length", 3); }
  public static int getMaxValueLength() { return limit("max_value_length", 100); }

  public static final class Builder {
    private final String id;
    private final ArrayList<String> values = new ArrayList<>(), categories = new ArrayList<>();
    private final Set<String> distinct = new HashSet<>();
    private final Bundle algorithms = new Bundle(), categoryArgs = new Bundle();
    private String algorithm;
    private Bundle arguments;
    private boolean built;

    public Builder(String id, String value, String category) {
      if (id.isEmpty()) throw new IllegalArgumentException("Empty id");
      this.id = id;
      add(value, category);
    }
    private void check() { if (built) throw new IllegalStateException("Builder already used"); }
    public Builder add(String value, String category) {
      check();
      if (category.isEmpty() || value.length() < getMinValueLength() || value.length() > getMaxValueLength())
        throw new IllegalArgumentException("Invalid category or value length");
      if (values.size() >= getMaxUserDataSize() || !distinct.contains(category) && distinct.size() >= getMaxCategoryCount())
        throw new IllegalStateException("User data limit exceeded");
      for (int i = 0; i < values.size(); i++)
        if (values.get(i).equals(value) && categories.get(i).equals(category)) return this;
      distinct.add(category);
      values.add(value);
      categories.add(category);
      return this;
    }
    public Builder setFieldClassificationAlgorithm(String name, Bundle args) {
      check();
      algorithm = name;
      arguments = args;
      return this;
    }
    public Builder setFieldClassificationAlgorithmForCategory(String category, String name, Bundle args) {
      check();
      algorithms.putString(Objects.requireNonNull(category), name);
      categoryArgs.putBundle(category, args);
      return this;
    }
    public UserData build() {
      check();
      built = true;
      return new UserData(this);
    }
  }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) {
    dest.writeString(id);
    dest.writeStringList(values);
    dest.writeStringList(categories);
    dest.writeString(algorithm);
    dest.writeBundle(arguments);
    dest.writeBundle(algorithms);
    dest.writeBundle(categoryArgs);
  }
  private UserData(Parcel in) {
    id = in.readString();
    values = in.createStringArrayList();
    categories = in.createStringArrayList();
    algorithm = in.readString();
    arguments = in.readBundle();
    algorithms = in.readBundle();
    categoryArgs = in.readBundle();
  }
  public static final Creator<UserData> CREATOR = new Creator<UserData>() {
    public UserData createFromParcel(Parcel in) { return new UserData(in); }
    public UserData[] newArray(int size) { return new UserData[size]; }
  };
}
