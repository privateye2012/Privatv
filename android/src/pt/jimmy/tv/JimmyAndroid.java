package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.net.Uri;
import android.view.WindowManager;
import java.io.File;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanner;
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning;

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

    public static void scanQr(final Context c) {
        try {
            GmsBarcodeScannerOptions options = new GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                .build();
            GmsBarcodeScanner scanner = GmsBarcodeScanning.getClient(c, options);
            scanner.startScan()
                .addOnSuccessListener(b -> scanned(b.getRawValue() == null ? "!error" : b.getRawValue()))
                .addOnCanceledListener(() -> scanned("!cancel"))
                .addOnFailureListener(e -> scanned("!error"));
        } catch (Throwable t) {
            scanned("!error");
        }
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
