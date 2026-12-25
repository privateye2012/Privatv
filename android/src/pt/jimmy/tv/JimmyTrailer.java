package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.widget.FrameLayout;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

// A title's trailer on Android TV: YouTube's embedded player in a WebView
// over the page's picture (assets/trailer.html, with its edges fading into
// the page). It never takes the focus (the remote stays with the app).
//
// To start quickly it is kept from one title to the next, and a trailer is
// loaded ahead, hidden and silent: "reveal" shows it when it is time.
// The Trailer button uses it too, on the whole screen ("full").
public class JimmyTrailer {
    // what: "started", "ended" or "failed".
    private static native void event(String key, String what);

    private static final long GIVE_UP_MS = 15000, GIVE_UP_READY_MS = 10000;
    private static final Handler ui = new Handler(Looper.getMainLooper());
    // All of these only on the UI thread.
    private static WebView web;
    private static boolean pageReady = false, playerReady = false, shown = false;
    private static String kind = "";     // how the player was made: full, touch
    private static String key = "";      // the trailer loading or playing
    private static int turn = 0;         // what an older trailer says is ignored
    private static String pending = "";  // scripts for when the page is there

    // Gets the player ready (nothing on screen).
    public static void prepare(final Context c, final int x, final int y, final int w, final int h,
                               final boolean full, final boolean touch) {
        if (!(c instanceof Activity)) return;
        ui.post(new Runnable() {
            public void run() { create((Activity) c, x, y, w, h, full, touch); }
        });
    }

    // langs: subtitle languages in order ("pt-PT,pt,en"); empty for none.
    public static void load(final Context c, final String k, final int volume, final String langs) {
        ui.post(new Runnable() {
            public void run() {
                hide();
                if (web == null || !k.matches("[A-Za-z0-9_-]{6,20}") || !langs.matches("[A-Za-z,-]*")) {
                    event(k, "failed");
                    return;
                }
                key = k;
                final int mine = turn;
                script("load('" + k + "'," + mine + "," + volume + ",'" + langs + "');");
                ui.postDelayed(new Runnable() {
                    public void run() { if (mine == turn && !shown) finish("failed"); }
                }, playerReady ? GIVE_UP_READY_MS : GIVE_UP_MS);
            }
        });
    }

    public static void command(Context c, final String what) {
        ui.post(new Runnable() {
            public void run() {
                if (shown && what.matches("toggle|back|forward")) script("command('" + what + "');");
            }
        });
    }

    public static void reveal(Context c) {
        ui.post(new Runnable() {
            public void run() { if (!key.isEmpty()) script("reveal();"); }
        });
    }

    // Off the screen; the player stays ready for the next one.
    public static void stop(Context c) {
        ui.post(new Runnable() {
            public void run() { hide(); }
        });
    }

    // Android is short of memory: gone, unless it is on the screen.
    static void letGo() {
        ui.post(new Runnable() {
            public void run() { if (!shown) { hide(); destroy(); } }
        });
    }

    // Gone, with its memory (a film needs it).
    public static void release(Context c) {
        ui.post(new Runnable() {
            public void run() { hide(); destroy(); }
        });
    }

    private static void create(Activity a, int x, int y, int w, int h, boolean full, boolean touch) {
        String k = full + "," + touch;
        if (web != null && !k.equals(kind)) { hide(); destroy(); }
        kind = k;
        if (web != null) {
            FrameLayout.LayoutParams p = (FrameLayout.LayoutParams) web.getLayoutParams();
            if (p.leftMargin == x && p.topMargin == y && p.width == w && p.height == h) return;
            p.leftMargin = x; p.topMargin = y; p.width = w; p.height = h;
            web.setLayoutParams(p);
            return;
        }
        try {
            WebView v = new WebView(a);     // throws where there is no WebView
            web = v;
            v.setFocusable(false);
            v.setFocusableInTouchMode(false);
            v.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
            v.setBackgroundColor(Color.TRANSPARENT);
            v.setAlpha(0f);
            WebSettings s = v.getSettings();
            s.setJavaScriptEnabled(true);
            s.setDomStorageEnabled(true);
            s.setMediaPlaybackRequiresUserGesture(false);
            s.setAllowFileAccess(false);
            s.setAllowContentAccess(false);
            v.addJavascriptInterface(new Bridge(), "Jimmy");
            FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(w, h, Gravity.TOP | Gravity.LEFT);
            p.leftMargin = x;
            p.topMargin = y;
            a.addContentView(v, p);
            // YouTube wants to know which app embeds it (the referrer).
            v.loadDataWithBaseURL("https://" + a.getPackageName(), page(a).replace("/*MODE*/", "full = " + full + "; touch = " + touch + ";"), "text/html", "utf-8", null);
        } catch (Throwable t) {
            destroy();
        }
    }

    private static void script(String js) {
        if (web == null) return;
        if (pageReady) web.evaluateJavascript(js, null);
        else pending += js;
    }

    private static void hide() {
        ++turn;
        key = "";
        shown = false;
        pending = "";
        if (web == null) return;
        web.animate().cancel();
        web.setAlpha(0f);
        script("halt();");
    }

    private static void finish(String what) {
        String k = key;
        hide();
        // No player (no network when it opened): from scratch next time.
        if (!playerReady) destroy();
        event(k, what);
    }

    private static void destroy() {
        pageReady = playerReady = false;
        pending = "";
        if (web == null) return;
        WebView v = web;
        web = null;
        ViewGroup parent = (ViewGroup) v.getParent();
        if (parent != null) parent.removeView(v);
        v.removeJavascriptInterface("Jimmy");
        v.destroy();
    }

    private static class Bridge {
        // The player's words, on a thread of the WebView's.
        @JavascriptInterface
        public void say(final int whose, final String what) {
            ui.post(new Runnable() {
                public void run() {
                    if (web == null) return;
                    if ("page".equals(what)) {
                        pageReady = true;
                        String js = pending;
                        pending = "";
                        if (!js.isEmpty()) web.evaluateJavascript(js, null);
                        return;
                    }
                    if ("ready".equals(what)) { playerReady = true; return; }
                    if ("dead".equals(what)) {
                        if (key.isEmpty()) destroy(); else finish("failed");
                        return;
                    }
                    if (whose != turn || key.isEmpty()) return;
                    if ("started".equals(what)) {
                        if (shown) return;
                        shown = true;
                        web.animate().alpha(1f).setDuration(350);
                        event(key, "started");
                    } else {
                        finish("ended".equals(what) ? "ended" : "failed");
                    }
                }
            });
        }
    }

    private static String page(Context c) throws java.io.IOException {
        InputStream in = c.getAssets().open("trailer.html");
        try {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] b = new byte[4096];
            for (int n; (n = in.read(b)) > 0; ) out.write(b, 0, n);
            return out.toString("UTF-8");
        } finally {
            in.close();
        }
    }
}
