package android.media;

import android.os.Parcel;
import android.os.Parcelable;

/** A heart, a thumb, stars or a percentage, or none given yet. */
public final class Rating implements Parcelable {
  public static final int RATING_NONE = 0, RATING_HEART = 1, RATING_THUMB_UP_DOWN = 2, RATING_3_STARS = 3, RATING_4_STARS = 4, RATING_5_STARS = 5, RATING_PERCENTAGE = 6;
  private final int style;
  private final float value;
  private Rating(int style, float value) { this.style = style; this.value = value; }

  public static Rating newUnratedRating(int ratingStyle) { return ratingStyle >= RATING_HEART && ratingStyle <= RATING_PERCENTAGE ? new Rating(ratingStyle, -1) : null; }
  public static Rating newHeartRating(boolean hasHeart) { return new Rating(RATING_HEART, hasHeart ? 1 : 0); }
  public static Rating newThumbRating(boolean thumbIsUp) { return new Rating(RATING_THUMB_UP_DOWN, thumbIsUp ? 1 : 0); }
  public static Rating newStarRating(int starRatingStyle, float starRating) {
    if (starRatingStyle < RATING_3_STARS || starRatingStyle > RATING_5_STARS || starRating < 0 || starRating > starRatingStyle) return null;
    return new Rating(starRatingStyle, starRating);
  }
  public static Rating newPercentageRating(float percent) { return percent < 0 || percent > 100 ? null : new Rating(RATING_PERCENTAGE, percent); }
  public boolean isRated() { return value >= 0; }
  public int getRatingStyle() { return style; }
  public boolean hasHeart() { return style == RATING_HEART && value == 1; }
  public boolean isThumbUp() { return style == RATING_THUMB_UP_DOWN && value == 1; }
  public float getStarRating() { return style >= RATING_3_STARS && style <= RATING_5_STARS && isRated() ? value : -1; }
  public float getPercentRating() { return style == RATING_PERCENTAGE && isRated() ? value : -1; }
  @Override public String toString() { return "Rating:style=" + style + " rating=" + (value < 0 ? "unrated" : String.valueOf(value)); }
  @Override public int describeContents() { return style; }
  @Override public void writeToParcel(Parcel dest, int flags) { dest.writeInt(style); dest.writeFloat(value); }
  public static final Parcelable.Creator<Rating> CREATOR = new Parcelable.Creator<>() {
    @Override public Rating createFromParcel(Parcel in) { return new Rating(in.readInt(), in.readFloat()); }
    @Override public Rating[] newArray(int size) { return new Rating[size]; }
  };
}
