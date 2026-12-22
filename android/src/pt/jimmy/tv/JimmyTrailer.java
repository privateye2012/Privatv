package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.widget.FrameLayout;

// A title's trailer on Android TV: YouTube's embedded player in a WebView
// over the page's picture. It is invisible until the video really plays,
// and never takes the focus (the remote stays with the app).
public class JimmyTrailer {
    // what: "started", "ended" or "failed".
    private static native void event(String key, String what);

    private static final long GIVE_UP_MS = 20000;
    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static WebView web;          // only touched on the UI thread
    private static int turn = 0;         // events of an older trailer are ignored

    public static void play(Context c, final String key, final int x, final int y, final int w, final int h,
                            final int volume) {
        if (!(c instanceof Activity) || !key.matches("[A-Za-z0-9_-]{6,20}")) {
            event(key, "failed");
            return;
        }
        final Activity a = (Activity) c;
        ui.post(new Runnable() {
            public void run() {
                remove();
                final int mine = ++turn;
                try {
                    WebView v = new WebView(a);     // throws where there is no WebView
                    web = v;
                    v.setFocusable(false);
                    v.setFocusableInTouchMode(false);
                    v.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
                    v.setBackgroundColor(Color.BLACK);
                    v.setAlpha(0f);
                    WebSettings s = v.getSettings();
                    s.setJavaScriptEnabled(true);
                    s.setDomStorageEnabled(true);
                    s.setMediaPlaybackRequiresUserGesture(false);
                    s.setAllowFileAccess(false);
                    s.setAllowContentAccess(false);
                    v.addJavascriptInterface(new Bridge(key, mine), "Jimmy");
                    FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(w, h, Gravity.TOP | Gravity.LEFT);
                    p.leftMargin = x;
                    p.topMargin = y;
                    a.addContentView(v, p);
                    // YouTube wants to know which app embeds it (the referrer).
                    v.loadDataWithBaseURL("https://" + a.getPackageName(), page(key, volume), "text/html", "utf-8", null);
                    ui.postDelayed(new Runnable() {
                        public void run() { if (mine == turn && web != null && web.getAlpha() == 0f) finish(key, mine, "failed"); }
                    }, GIVE_UP_MS);
                } catch (Throwable t) {
                    finish(key, mine, "failed");
                }
            }
        });
    }

    public static void stop(Context c) {
        ui.post(new Runnable() {
            public void run() { ++turn; remove(); }
        });
    }

    private static void finish(String key, int mine, String what) {
        if (mine != turn) return;
        ++turn;
        remove();
        event(key, what);
    }

    private static void remove() {
        if (web == null) return;
        WebView v = web;
        web = null;
        ViewGroup parent = (ViewGroup) v.getParent();
        if (parent != null) parent.removeView(v);
        v.removeJavascriptInterface("Jimmy");
        v.destroy();
    }

    private static class Bridge {
        private final String key;
        private final int mine;
        Bridge(String key, int mine) { this.key = key; this.mine = mine; }

        // The player's words, on a thread of the WebView's.
        @JavascriptInterface
        public void say(final String what) {
            ui.post(new Runnable() {
                public void run() {
                    if (mine != turn || web == null) return;
                    if ("started".equals(what)) {
                        if (web.getAlpha() > 0f) return;     // playing again after a pause to load
                        web.animate().alpha(1f).setDuration(400);
                        web.setAlpha(0.01f);
                        event(key, "started");
                    } else {
                        finish(key, mine, "ended".equals(what) ? "ended" : "failed");
                    }
                }
            });
        }
    }

    private static String page(String key, int volume) {
        return "<!DOCTYPE html><html><head><meta name=referrer content=strict-origin-when-cross-origin>"
            + "<style>html,body,#p{margin:0;width:100%;height:100%;background:#000;overflow:hidden;border:0}</style></head>"
            + "<body><div id=p></div><script>"
            + "function onYouTubeIframeAPIReady(){new YT.Player('p',{videoId:'" + key + "',"
            + "playerVars:{autoplay:1,controls:0,disablekb:1,fs:0,rel:0,playsinline:1,iv_load_policy:3},"
            + "events:{onReady:function(e){e.target.setVolume(" + volume + ");e.target.playVideo()},"
            + "onStateChange:function(e){if(e.data===1)Jimmy.say('started');else if(e.data===0)Jimmy.say('ended')},"
            + "onError:function(){Jimmy.say('failed')}}})}"
            + "</script><script src='https://www.youtube.com/iframe_api' onerror=\"Jimmy.say('failed')\"></script></body></html>";
    }
}
