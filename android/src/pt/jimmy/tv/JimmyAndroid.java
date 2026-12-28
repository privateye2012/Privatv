package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.hardware.display.DisplayManager;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.net.Uri;
import android.os.Build;
import android.view.Display;
import android.view.WindowManager;
import java.io.File;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;

// Small things the app (C++) asks of Android.
public class JimmyAndroid {
    // While a film plays the screen must not go dark, and a phone shows it
    // sideways. The menus stay upright on a phone (sideways there is no room:
    // everything would be tiny); a tablet follows how it is held, and a TV
    // is always sideways.
    public static void playing(Context c, final boolean on) {
        if (!(c instanceof Activity)) return;
        final Activity a = (Activity) c;
        a.runOnUiThread(new Runnable() {
            public void run() {
                if (on) a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                else a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                a.setRequestedOrientation(on ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                             : isPhone(a) ? ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                                                          : ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
            }
        });
    }

    // Small, touched, and made to be held upright: never a TV or a TV box,
    // even one that says it has a touch screen.
    @SuppressWarnings("deprecation")
    private static boolean isPhone(Activity a) {
        try {
            Configuration c = a.getResources().getConfiguration();
            if (c.smallestScreenWidthDp >= 600 || !touchScreen(a)
                || (c.uiMode & Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION) return false;
            // Its size as it is made, before being turned.
            android.view.Display d = a.getWindowManager().getDefaultDisplay();
            android.graphics.Point p = new android.graphics.Point();
            d.getRealSize(p);
            boolean turned = d.getRotation() == android.view.Surface.ROTATION_90 || d.getRotation() == android.view.Surface.ROTATION_270;
            return turned ? p.x > p.y : p.y > p.x;
        } catch (Exception e) {
            return false;
        }
    }

    // A new version, downloaded to the cache: Android's installer asks the
    // person to confirm (the first time, to allow installs from JIMMY).
    public static boolean installApk(Context c, String path) {
        try {
            // The file's place inside the cache, which ApkProvider serves.
            String cache = c.getCacheDir().getCanonicalPath();
            String file = new File(path).getCanonicalPath();
            if (!file.startsWith(cache + "/")) return false;
            Uri uri = Uri.parse("content://" + c.getPackageName() + ".apk" + file.substring(cache.length()));
            Intent i = new Intent(Intent.ACTION_VIEW);
            i.setDataAndType(uri, "application/vnd.android.package-archive");
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            c.startActivity(i);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    // Android's onTrimMemory, handed to the app (src/memory.cpp).
    static native void trimmed(int level);

    // Why the app ended the last time, when it was not the person closing it
    // ("" when all was well, or before Android 11). For the Diagnostics page.
    public static String lastExit(Context c) {
        if (android.os.Build.VERSION.SDK_INT < 30) return "";
        try {
            android.app.ActivityManager m = (android.app.ActivityManager) c.getSystemService(Context.ACTIVITY_SERVICE);
            java.util.List<android.app.ApplicationExitInfo> l = m.getHistoricalProcessExitReasons(null, 0, 1);
            if (l.isEmpty()) return "";
            android.app.ApplicationExitInfo e = l.get(0);
            String why;
            switch (e.getReason()) {
                case android.app.ApplicationExitInfo.REASON_CRASH: why = "erro (Java)"; break;
                case android.app.ApplicationExitInfo.REASON_CRASH_NATIVE: why = "erro"; break;
                case android.app.ApplicationExitInfo.REASON_ANR: why = "deixou de responder"; break;
                case android.app.ApplicationExitInfo.REASON_LOW_MEMORY: why = "sem memória"; break;
                case android.app.ApplicationExitInfo.REASON_SIGNALED: why = "fechada pelo sistema, sinal " + e.getStatus(); break;
                case android.app.ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE: why = "gastava demasiado"; break;
                default: return "";
            }
            String d = e.getDescription();
            return new java.text.SimpleDateFormat("dd/MM HH:mm:ss", java.util.Locale.ROOT).format(new java.util.Date(e.getTimestamp()))
                    + " " + why + (d == null || d.isEmpty() ? "" : " (" + d + ")") + ", " + e.getPss() / 1024 + " MB";
        } catch (Exception e) {
            return "";
        }
    }

    // ---------------------------------------------------------- friends

    // A friend wrote: the phone's own notification sound (its volume and
    // "do not disturb" apply). The app never calls it during a film.
    public static void notifySound(Context c) {
        try {
            Uri u = android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_NOTIFICATION);
            android.media.Ringtone r = android.media.RingtoneManager.getRingtone(c.getApplicationContext(), u);
            if (r != null) r.play();
        } catch (Exception e) {
            // no sound, nothing else to do
        }
    }

    // What the camera read: the text of the QR, or "!cancel" / "!error".
    private static native void scanned(String text);

    // A phone or tablet with a camera (Google Play's scanner reads the QR;
    // the app itself needs no camera permission).
    public static boolean canScan(Context c) {
        try {
            return c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY);
        } catch (Exception e) {
            return false;
        }
    }

    // A phone or tablet (Android TV has no touch screen).
    public static boolean touchScreen(Context c) {
        try {
            return c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN)
                && !c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_LEANBACK);
        } catch (Exception e) {
            return true;
        }
    }

    // To Android's home screen, with the app still working.
    public static void hide(final Context c) {
        if (!(c instanceof Activity)) return;
        final Activity a = (Activity) c;
        a.runOnUiThread(new Runnable() { @Override public void run() { a.moveTaskToBack(true); } });
    }

    // An Android TV's screen at the film's own rate, if it has one that fits
    // (24 pictures a second do not divide into 60: some stay longer than
    // others). 0: as the TV was. The TV goes dark for a moment to change.
    @SuppressWarnings("deprecation")
    public static void matchRate(Context c, final float fps) {
        if (!(c instanceof Activity)) return;
        final Activity a = (Activity) c;
        a.runOnUiThread(new Runnable() {
            public void run() {
                try {
                    int id = 0;
                    if (fps > 0) {
                        Display d = a.getWindowManager().getDefaultDisplay();
                        Display.Mode now = d.getMode();
                        Display.Mode[] all = d.getSupportedModes();
                        int[] ids = new int[all.length];
                        float[] rates = new float[all.length];
                        int n = 0;
                        for (Display.Mode m : all) {
                            if (m.getPhysicalWidth() != now.getPhysicalWidth() || m.getPhysicalHeight() != now.getPhysicalHeight()) continue;
                            ids[n] = m.getModeId();
                            rates[n++] = m.getRefreshRate();
                        }
                        id = bestRate(ids, rates, n, now.getModeId(), fps);
                        android.util.Log.i("Jimmy", "filme a " + fps + ", ecra a " + now.getRefreshRate() + " de " + n + " modos: " + id);
                    }
                    WindowManager.LayoutParams p = a.getWindow().getAttributes();
                    if (p.preferredDisplayModeId == id) return;
                    p.preferredDisplayModeId = id;
                    a.getWindow().setAttributes(p);
                } catch (Throwable t) {
                    android.util.Log.w("Jimmy", "matchRate: " + t);
                }
            }
        });
    }
    // The mode that shows each picture of the film for the same time: the one
    // the screen is in if it does, otherwise the closest and, of those, the
    // fastest (the menus move better). 0 when there is none.
    static int bestRate(int[] ids, float[] rates, int n, int now, float fps) {
        int best = 0;
        float bestOff = 0, bestRate = 0;
        for (int i = 0; i < n; ++i) {
            int times = Math.round(rates[i] / fps);
            if (times < 1) continue;
            float off = Math.abs(rates[i] / fps / times - 1);
            if (off > 0.0015f) continue;
            if (ids[i] == now) return now;
            if (off < 0.0002f) off = 0;
            if (best == 0 || off < bestOff || (off == bestOff && rates[i] > bestRate)) { best = ids[i]; bestOff = off; bestRate = rates[i]; }
        }
        return best;
    }

    // What this device's own decoders take and what its screen shows, in
    // words: "hevc hevc10 uhd av1 hdr screen=2160" (SystemControl::video).
    // Android's decoders in software do not count: they are as slow as mpv's.
    public static String video(Context c) {
        boolean hevc = false, hevc10 = false, uhd = false, av1 = false;
        StringBuilder out = new StringBuilder();
        try {
            for (MediaCodecInfo i : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
                if (i.isEncoder() || !hardware(i)) continue;
                for (String type : i.getSupportedTypes()) {
                    boolean isHevc = type.equalsIgnoreCase("video/hevc"), isAv1 = type.equalsIgnoreCase("video/av01");
                    if (!isHevc && !isAv1) continue;
                    try {
                        MediaCodecInfo.CodecCapabilities can = i.getCapabilitiesForType(type);
                        if (!can.getVideoCapabilities().isSizeSupported(1920, 1080)) continue;
                        if (isAv1) { av1 = true; continue; }
                        hevc = true;
                        if (can.getVideoCapabilities().isSizeSupported(3840, 2160)) uhd = true;
                        for (MediaCodecInfo.CodecProfileLevel p : can.profileLevels)
                            if (p.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
                                || p.profile == 0x1000 /* HDR10 */ || p.profile == 0x2000 /* HDR10+ */) hevc10 = true;
                    } catch (Throwable t) {
                        // (Some makers' decoders fail to say what they do.)
                    }
                }
            }
        } catch (Throwable t) {
            // Not told: as an ordinary device of today.
            hevc = hevc10 = uhd = true;
        }
        if (hevc) out.append("hevc ");
        if (hevc10) out.append("hevc10 ");
        if (uhd) out.append("uhd ");
        if (av1) out.append("av1 ");
        int lines = 1080;
        try {
            Display d = ((DisplayManager) c.getSystemService(Context.DISPLAY_SERVICE)).getDisplay(Display.DEFAULT_DISPLAY);
            lines = 0;
            // A 4K TV draws the menus in 1080p, and says 4K among its modes.
            for (Display.Mode m : d.getSupportedModes())
                lines = Math.max(lines, Math.min(m.getPhysicalWidth(), m.getPhysicalHeight()));
            Display.HdrCapabilities hdr = d.getHdrCapabilities();
            if (hdr != null)
                for (int kind : hdr.getSupportedHdrTypes())
                    if (kind == Display.HdrCapabilities.HDR_TYPE_HDR10) { out.append("hdr "); break; }
        } catch (Throwable t) {
            if (lines <= 0) lines = 1080;
        }
        return out.append("screen=").append(lines).toString();
    }
    private static boolean hardware(MediaCodecInfo i) {
        if (Build.VERSION.SDK_INT >= 29) return i.isHardwareAccelerated();
        String n = i.getName().toLowerCase(java.util.Locale.ROOT);
        return !(n.startsWith("omx.google.") || n.startsWith("c2.android.") || n.startsWith("c2.google.") || n.contains(".sw.")
                 || n.contains("ffmpeg") || !(n.startsWith("omx.") || n.startsWith("c2.")));
    }

    // Android asks for the camera the first time.
    private static final int SCAN = 7311;
    public static void scanQr(final Context c) {
        if (!(c instanceof Activity)) { scanned("!error"); return; }
        final Activity a = (Activity) c;
        a.runOnUiThread(new Runnable() {
            public void run() {
                try {
                    a.startActivityForResult(new IntentIntegrator(a).setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                        .setPrompt("").setBeepEnabled(false).setOrientationLocked(false).createScanIntent(), SCAN);
                } catch (Throwable t) {
                    scanned("!error");
                }
            }
        });
    }
    static boolean scanDone(int request, int result, Intent data) {
        if (request != SCAN) return false;
        IntentResult r = IntentIntegrator.parseActivityResult(result, data);
        String text = r == null ? null : r.getContents();
        scanned(text != null ? text : "!cancel");
        return true;
    }

    // The jimmytv://amigo/<code> link that opened the app (once).
    public static String takeLink(Context c) {
        if (!(c instanceof Activity)) return "";
        Intent i = ((Activity) c).getIntent();
        if (i == null) return "";
        Uri d = i.getData();
        if (d == null || !"jimmytv".equals(d.getScheme())) return "";
        i.setData(null);
        return d.toString();
    }
}
