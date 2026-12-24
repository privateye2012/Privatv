package pt.jimmy.tv;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

// While a film is being sent to a TV: Android lets the app go on with the
// phone's screen off (and says so in a notification that opens it).
public class JimmyCast extends Service {
    private static final String CHANNEL = "tv";
    private PowerManager.WakeLock cpu;
    private WifiManager.WifiLock wifi;

    public static void keep(Context c, boolean on, String title) {
        Intent i = new Intent(c, JimmyCast.class).putExtra("title", title);
        try {
            if (!on) {
                c.stopService(i);
                return;
            }
            if (Build.VERSION.SDK_INT >= 33 && c instanceof Activity
                && c.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                final Activity a = (Activity) c;
                a.runOnUiThread(new Runnable() {
                    public void run() { a.requestPermissions(new String[] { "android.permission.POST_NOTIFICATIONS" }, 7411); }
                });
            }
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i);
            else c.startService(i);
        } catch (Exception e) {
            android.util.Log.w("JIMMY", "sending to the TV with the screen off: " + e);
        }
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    @SuppressWarnings("deprecation")
    @Override
    public int onStartCommand(Intent intent, int flags, int id) {
        String title = intent == null ? null : intent.getStringExtra("title");
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, "Na TV", NotificationManager.IMPORTANCE_LOW);
            ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).createNotificationChannel(ch);
            b = new Notification.Builder(this, CHANNEL);
        } else {
            b = new Notification.Builder(this);
        }
        Intent open = new Intent(this, JimmyActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        b.setSmallIcon(R.drawable.ic_tv)
         .setContentTitle("JIMMY")
         .setContentText(title == null || title.isEmpty() ? "Na TV" : "Na TV · " + title)
         .setContentIntent(PendingIntent.getActivity(this, 0, open, Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0))
         .setOngoing(true);
        try {
            if (Build.VERSION.SDK_INT >= 29) startForeground(1, b.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
            else startForeground(1, b.build());
        } catch (Exception e) {
            android.util.Log.w("JIMMY", "sending to the TV with the screen off: " + e);
            stopSelf();
            return START_NOT_STICKY;
        }
        if (cpu == null) {
            cpu = ((PowerManager) getSystemService(POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "jimmy:tv");
            cpu.setReferenceCounted(false);
            WifiManager w = (WifiManager) getApplicationContext().getSystemService(WIFI_SERVICE);
            if (w != null) {
                wifi = w.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "jimmy:tv");
                wifi.setReferenceCounted(false);
                wifi.acquire();
            }
        }
        cpu.acquire(6 * 60 * 60 * 1000L);       // (never for ever, whatever happens)
        return START_NOT_STICKY;                // closed by the system: nothing to send any more
    }

    @Override
    public void onDestroy() {
        if (cpu != null && cpu.isHeld()) cpu.release();
        if (wifi != null && wifi.isHeld()) wifi.release();
        super.onDestroy();
    }

    // The app was swiped away: the film on the TV goes with it.
    @Override
    public void onTaskRemoved(Intent root) { stopSelf(); }
}
