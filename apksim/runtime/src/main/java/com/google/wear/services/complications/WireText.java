package com.google.wear.services.complications;

import android.os.Bundle;

/** Not of the Wear SDK: a text here, which knows its fields as android.support.wearable.complications.ComplicationText parcels them. */
interface WireText extends ComplicationText {
  Bundle toWire();
}
