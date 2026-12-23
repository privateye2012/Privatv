package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import java.util.HashMap;

// The film's own layer on an Android TV, under the app's: the TV's video
// decoder draws straight to it, as in the TV's other video apps, and
// nothing of the film passes through what draws the menus and the games.
// Each player has its own (id), so that one leaving does not touch the next.
public class JimmyVideo {
    // The layer is there (or changed size), or is gone (null).
    private static native void surface(long id, Surface s, int w, int h);

    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static final HashMap<Long, SurfaceView> views = new HashMap<>();    // only on the UI thread

    public static void open(final Context c, final long id) {
        if (!(c instanceof Activity)) return;
        ui.post(new Runnable() {
            public void run() {
                Activity a = (Activity) c;
                ViewGroup all = a.findViewById(android.R.id.content);
                if (all == null || views.containsKey(id)) return;
                SurfaceView v = new SurfaceView(a);
                v.setFocusable(false);
                v.setFocusableInTouchMode(false);
                v.setClickable(false);
                v.getHolder().addCallback(new SurfaceHolder.Callback() {
                    @Override public void surfaceCreated(SurfaceHolder h) {}
                    @Override public void surfaceChanged(SurfaceHolder h, int format, int w, int he) {
                        if (w > 0 && he > 0) surface(id, h.getSurface(), w, he);
                    }
                    @Override public void surfaceDestroyed(SurfaceHolder h) { surface(id, null, 0, 0); }
                });
                views.put(id, v);
                all.addView(v, 0, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                                                               ViewGroup.LayoutParams.MATCH_PARENT));
            }
        });
    }

    // Where the picture goes, in the screen's pixels.
    public static void place(Context c, final long id, final int x, final int y, final int w, final int h) {
        ui.post(new Runnable() {
            public void run() {
                SurfaceView v = views.get(id);
                if (v == null || w < 1 || h < 1) return;
                FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(w, h, Gravity.TOP | Gravity.LEFT);
                p.leftMargin = x;
                p.topMargin = y;
                v.setLayoutParams(p);
            }
        });
    }

    public static void close(Context c, final long id) {
        ui.post(new Runnable() {
            public void run() {
                SurfaceView v = views.remove(id);
                if (v != null && v.getParent() != null) ((ViewGroup) v.getParent()).removeView(v);
            }
        });
    }
}
