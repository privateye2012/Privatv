package pt.jimmy.tv;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.net.Uri;
import android.view.WindowManager;
import java.io.File;

// Small things the app (C++) asks of Android.
public class JimmyAndroid {
    // While a film plays the screen must not go dark, and a phone shows it
    // sideways (the menus follow how it is held; a TV is always sideways).
    public static void playing(Context c, final boolean on) {
        if (!(c instanceof Activity)) return;
        final Activity a = (Activity) c;
        a.runOnUiThread(new Runnable() {
            public void run() {
                if (on) a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                else a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                a.setRequestedOrientation(on ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                             : ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
            }
        });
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
}
