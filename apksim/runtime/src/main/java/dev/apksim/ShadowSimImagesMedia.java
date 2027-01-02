package dev.apksim;

import android.provider.MediaStore;
import org.robolectric.annotation.Implements;

/** MediaStore.Images.Media as the framework has it: Robolectric's getBitmap makes a 100x100 picture up for any Uri. */
@Implements(MediaStore.Images.Media.class)
public class ShadowSimImagesMedia {}
