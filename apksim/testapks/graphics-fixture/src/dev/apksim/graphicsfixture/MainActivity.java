package dev.apksim.graphicsfixture;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.Bundle;
import android.util.Log;
import android.view.View;
import android.view.WindowManager;
import java.util.ArrayList;
import java.util.List;

/** Shows one page of cells: graphicsfixture://page?n=canvas. Each cell draws one feature in a 128 pixel square. */
public class MainActivity extends Activity {
  static final int SIZE = 120, PITCH = 134, COLUMNS = 6, TOP = 20;

  interface Cell { void draw(Canvas c, Paint p) throws Exception; }

  static final class Sheet {
    final List<String> names = new ArrayList<>();
    final List<Cell> cells = new ArrayList<>();
    void add(String name, Cell cell) { names.add(name); cells.add(cell); }
  }

  private final class Page extends View {
    final Sheet sheet = new Sheet();
    boolean told;

    Page(String name) {
      super(MainActivity.this);
      switch (name) {
        case "blends": Pages.blends(sheet); break;
        case "shaders": Pages.shaders(sheet, getResources()); break;
        case "drawables": DrawablePages.drawables(sheet, MainActivity.this); break;
        case "code": DrawablePages.code(sheet, MainActivity.this); break;
        case "bitmaps": Pages.bitmaps(sheet, getResources()); break;
        case "nodes": Pages.nodes(sheet); break;
        case "text": TextPages.text(sheet); break;
        case "measures": for (String line : Measures.all().split("\n")) android.util.Log.i("Measures", line); break;
        default: Pages.canvas(sheet);
      }
      Log.i("graphicsfixture", "cells " + name + "|" + String.join("|", sheet.names));
    }

    @Override protected void onDraw(Canvas c) {
      c.drawColor(0xffffffff);
      for (int i = 0; i < sheet.cells.size(); i++) {
        c.save();
        c.translate(9 + i % COLUMNS * PITCH, TOP + i / COLUMNS * PITCH);
        c.clipRect(0, 0, SIZE, SIZE);
        c.drawColor(0xfff2f2f2);
        int saves = c.getSaveCount();
        try {
          sheet.cells.get(i).draw(c, new Paint(Paint.ANTI_ALIAS_FLAG));
        } catch (Throwable e) {
          c.restoreToCount(saves);
          Paint red = new Paint();
          red.setColor(0xffff0000);
          red.setStrokeWidth(4);
          c.drawLine(0, 0, SIZE, SIZE, red);
          c.drawLine(SIZE, 0, 0, SIZE, red);
          if (!told) Log.e("graphicsfixture", "failed " + sheet.names.get(i) + " " + e, e);
        }
        c.restoreToCount(saves);
        c.restore();
      }
      told = true;
    }
  }

  private void show(Intent intent) {
    String page = intent.getData() == null ? "canvas" : intent.getData().getQueryParameter("n");
    setContentView(new Page(page));
    Log.i("graphicsfixture", "page " + page);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
    show(getIntent());
  }

  @Override protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    show(intent);
  }
}
