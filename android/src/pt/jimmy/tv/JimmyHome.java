package pt.jimmy.tv;

import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.media.tv.TvContract;
import android.net.Uri;
import android.os.Build;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

// JIMMY on the TV's home screen (Android TV / Google TV): what is being
// watched in "Continue watching", and rows of its own (recommended, seen).
// The app sends the whole picture each time; here it is made so, touching
// only what changed. Each title gets a wide card drawn like the app's own:
// the picture, darker at the foot, with the title's logo.
public class JimmyHome {
    private static final String TAG = "JimmyHome";
    private static final ExecutorService worker = Executors.newSingleThreadExecutor();
    private static final int W = 960, H = 540;

    // feed: {"next": [title...], "channels": [{"key", "name", "items": [title...]}]}
    // title: {type, id, name, description, background, logo, poster, year,
    //         position, duration (s), updated (s), episode, season, number}
    public static void update(Context c, final String feed) {
        if (Build.VERSION.SDK_INT < 26 || !c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_LEANBACK))
            return;
        final Context app = c.getApplicationContext();
        worker.execute(new Runnable() {
            public void run() {
                try {
                    JSONObject f = new JSONObject(feed);
                    Set<String> art = new HashSet<>();
                    try { watchNext(app, f.getJSONArray("next"), art); } catch (Exception e) { Log.w(TAG, "next", e); }
                    channels(app, f.getJSONArray("channels"), art);
                    clean(app, art);
                } catch (Exception e) {
                    // A box without the TV provider, or one that refuses it.
                    Log.w(TAG, "home screen", e);
                }
            }
        });
    }

    // ------------------------------------------------------------ continue watching

    private static void watchNext(Context c, JSONArray items, Set<String> art) throws Exception {
        ContentResolver r = c.getContentResolver();
        Uri table = TvContract.WatchNextPrograms.CONTENT_URI;
        Map<String, Long> ours = new HashMap<>();
        Map<String, Long> hiddenAt = new HashMap<>();   // taken off by the person: since when
        Cursor q = r.query(table, new String[] {TvContract.WatchNextPrograms._ID,
                TvContract.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID, TvContract.WatchNextPrograms.COLUMN_BROWSABLE,
                TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS}, null, null, null);
        if (q != null) try {
            while (q.moveToNext()) {
                ours.put(q.getString(1), q.getLong(0));
                if (q.getInt(2) == 0) hiddenAt.put(q.getString(1), q.getLong(3));
            }
        } finally { q.close(); }
        for (int i = 0; i < items.length(); ++i) {
            JSONObject t = items.getJSONObject(i);
            String key = t.getString("type") + "/" + t.getString("id");
            long at = t.optLong("updated") * 1000;
            Long hidden = hiddenAt.get(key);
            Long row = ours.remove(key);
            if (hidden != null) {
                if (at <= hidden) continue;             // still not wanted there
                r.delete(ContentUris.withAppendedId(table, row), null, null);
                row = null;                             // watched again since
            }
            ContentValues v = values(c, t, art, true);
            v.put(TvContract.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE, TvContract.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE);
            v.put(TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS, at);
            v.put(TvContract.WatchNextPrograms.COLUMN_LAST_PLAYBACK_POSITION_MILLIS, (int) (t.optDouble("position", 0) * 1000));
            v.put(TvContract.WatchNextPrograms.COLUMN_DURATION_MILLIS, (int) (t.optDouble("duration", 0) * 1000));
            if (row == null) r.insert(table, v);
            else r.update(ContentUris.withAppendedId(table, row), v, null, null);
        }
        for (Long gone : ours.values()) r.delete(ContentUris.withAppendedId(table, gone), null, null);
    }

    // ------------------------------------------------------------ our own rows

    private static void channels(Context c, JSONArray list, Set<String> art) throws Exception {
        ContentResolver r = c.getContentResolver();
        Map<String, Long> ours = new HashMap<>();
        Cursor q = r.query(TvContract.Channels.CONTENT_URI, new String[] {TvContract.Channels._ID,
                TvContract.Channels.COLUMN_INTERNAL_PROVIDER_ID}, null, null, null);
        if (q != null) try {
            while (q.moveToNext()) ours.put(q.getString(1), q.getLong(0));
        } finally { q.close(); }
        for (int i = 0; i < list.length(); ++i) {
            JSONObject ch = list.getJSONObject(i);
            JSONArray items = ch.getJSONArray("items");
            String key = ch.getString("key");
            Long id = ours.remove(key);
            ContentValues v = new ContentValues();
            v.put(TvContract.Channels.COLUMN_TYPE, TvContract.Channels.TYPE_PREVIEW);
            v.put(TvContract.Channels.COLUMN_DISPLAY_NAME, ch.getString("name"));
            v.put(TvContract.Channels.COLUMN_INTERNAL_PROVIDER_ID, key);
            v.put(TvContract.Channels.COLUMN_APP_LINK_INTENT_URI, link(c, "jimmytv://ver"));
            if (id == null) {
                Uri made = r.insert(TvContract.Channels.CONTENT_URI, v);
                if (made == null) continue;
                id = ContentUris.parseId(made);
                logo(c, id);
            } else {
                r.update(TvContract.buildChannelUri(id), v, null, null);
            }
            // The first row shows by itself; the others are for the person
            // to turn on (the home screen's own settings).
            if (i == 0) {
                SharedPreferences p = c.getSharedPreferences("home", Context.MODE_PRIVATE);
                if (!p.getBoolean("asked", false)) {
                    TvContract.requestChannelBrowsable(c, id);
                    p.edit().putBoolean("asked", true).apply();
                }
            }
            programs(c, id, items, art);
        }
        for (Long gone : ours.values()) r.delete(TvContract.buildChannelUri(gone), null, null);
    }

    private static void programs(Context c, long channel, JSONArray items, Set<String> art) throws Exception {
        ContentResolver r = c.getContentResolver();
        Map<String, Long> ours = new HashMap<>();
        Cursor q = r.query(TvContract.buildPreviewProgramsUriForChannel(channel), new String[] {
                TvContract.PreviewPrograms._ID, TvContract.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID}, null, null, null);
        if (q != null) try {
            while (q.moveToNext()) ours.put(q.getString(1), q.getLong(0));
        } finally { q.close(); }
        for (int i = 0; i < items.length(); ++i) {
            JSONObject t = items.getJSONObject(i);
            ContentValues v = values(c, t, art, false);
            v.put(TvContract.PreviewPrograms.COLUMN_CHANNEL_ID, channel);
            v.put(TvContract.PreviewPrograms.COLUMN_WEIGHT, items.length() - i);
            Long row = ours.remove(v.getAsString(TvContract.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID));
            if (row == null) r.insert(TvContract.PreviewPrograms.CONTENT_URI, v);
            else r.update(TvContract.buildPreviewProgramUri(row), v, null, null);
        }
        for (Long gone : ours.values()) r.delete(TvContract.buildPreviewProgramUri(gone), null, null);
    }

    private static void logo(Context c, long channel) {
        try {
            Bitmap b = BitmapFactory.decodeResource(c.getResources(),
                    c.getResources().getIdentifier("icon", "drawable", c.getPackageName()));
            OutputStream out = c.getContentResolver().openOutputStream(TvContract.buildChannelLogoUri(channel));
            try { b.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { out.close(); }
        } catch (Exception e) { Log.w(TAG, "logo", e); }
    }

    // ------------------------------------------------------------ one title

    // The columns are the same in both tables.
    private static ContentValues values(Context c, JSONObject t, Set<String> art, boolean play) throws Exception {
        String type = t.getString("type"), id = t.getString("id");
        boolean series = "series".equals(type);
        ContentValues v = new ContentValues();
        v.put(TvContract.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID, type + "/" + id);
        v.put(TvContract.PreviewPrograms.COLUMN_TYPE, !series ? TvContract.PreviewPrograms.TYPE_MOVIE
                : play ? TvContract.PreviewPrograms.TYPE_TV_EPISODE : TvContract.PreviewPrograms.TYPE_TV_SERIES);
        v.put(TvContract.PreviewPrograms.COLUMN_TITLE, t.optString("name"));
        v.put(TvContract.PreviewPrograms.COLUMN_SHORT_DESCRIPTION, t.optString("description"));
        if (t.optString("year").matches("\\d{4}")) v.put(TvContract.PreviewPrograms.COLUMN_RELEASE_DATE, t.optString("year"));
        if (series && play) {
            v.put(TvContract.PreviewPrograms.COLUMN_EPISODE_TITLE, t.optString("episode"));
            if (t.optInt("season") > 0) v.put(TvContract.PreviewPrograms.COLUMN_SEASON_DISPLAY_NUMBER, t.optString("season"));
            if (t.optInt("number") > 0) v.put(TvContract.PreviewPrograms.COLUMN_EPISODE_DISPLAY_NUMBER, t.optString("number"));
        }
        v.put(TvContract.PreviewPrograms.COLUMN_INTENT_URI,
              link(c, "jimmytv://ver/" + Uri.encode(type) + "/" + Uri.encode(id) + (play ? "?play=1" : "")));
        String card = card(c, t, art);
        if (card != null) {
            v.put(TvContract.PreviewPrograms.COLUMN_POSTER_ART_URI, card);
            v.put(TvContract.PreviewPrograms.COLUMN_POSTER_ART_ASPECT_RATIO, TvContract.PreviewPrograms.ASPECT_RATIO_16_9);
        } else if (t.optString("poster").startsWith("http")) {
            v.put(TvContract.PreviewPrograms.COLUMN_POSTER_ART_URI, t.optString("poster"));
            v.put(TvContract.PreviewPrograms.COLUMN_POSTER_ART_ASPECT_RATIO, TvContract.PreviewPrograms.ASPECT_RATIO_2_3);
        }
        return v;
    }

    private static String link(Context c, String uri) {
        return new Intent(Intent.ACTION_VIEW, Uri.parse(uri))
                .setClass(c, JimmyActivity.class).toUri(Intent.URI_INTENT_SCHEME);
    }

    // ------------------------------------------------------------ the cards

    static File folder(Context c) { return new File(c.getFilesDir(), "home"); }

    // Drawn once and kept; null when there is no picture to be had.
    private static String card(Context c, JSONObject t, Set<String> art) {
        String background = t.optString("background");
        if (!background.startsWith("http")) return null;
        String name = Integer.toHexString((t.optString("id") + "|" + background + "|" + t.optString("logo")).hashCode())
                + Integer.toHexString(t.optString("id").hashCode()) + ".jpg";
        art.add(name);
        File f = new File(folder(c), name);
        if (!f.exists()) {
            Bitmap back = fetch(background, W, H);
            if (back == null) return null;
            Bitmap logo = t.optString("logo").startsWith("http") ? fetch(t.optString("logo"), 400, 150) : null;
            Bitmap b = draw(back, logo, t.optString("name"));
            folder(c).mkdirs();
            File part = new File(folder(c), name + ".part");
            try {
                FileOutputStream out = new FileOutputStream(part);
                try { b.compress(Bitmap.CompressFormat.JPEG, 88, out); } finally { out.close(); }
                if (!part.renameTo(f)) return null;
            } catch (Exception e) {
                part.delete();
                return null;
            } finally {
                b.recycle();
                back.recycle();
                if (logo != null) logo.recycle();
            }
        }
        return "content://" + c.getPackageName() + ".home/" + name;
    }

    private static Bitmap draw(Bitmap back, Bitmap logo, String title) {
        Bitmap b = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888);
        Canvas g = new Canvas(b);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        // Fills the card; what is over is cut, more from the bottom.
        float s = Math.max(W / (float) back.getWidth(), H / (float) back.getHeight());
        int sw = Math.round(W / s), sh = Math.round(H / s);
        int sx = (back.getWidth() - sw) / 2, sy = Math.round((back.getHeight() - sh) * 0.3f);
        g.drawBitmap(back, new Rect(sx, sy, sx + sw, sy + sh), new Rect(0, 0, W, H), p);
        p.setShader(new LinearGradient(0, H * 0.35f, 0, H, 0x000c0d13, 0xe60c0d13, Shader.TileMode.CLAMP));
        g.drawRect(0, 0, W, H, p);
        p.setShader(new LinearGradient(0, 0, W * 0.6f, 0, 0x800c0d13, 0x000c0d13, Shader.TileMode.CLAMP));
        g.drawRect(0, 0, W, H, p);
        p.setShader(null);
        float left = 48, foot = H - 48;
        if (logo != null) {
            float k = Math.min(W * 0.46f / logo.getWidth(), H * 0.32f / logo.getHeight());
            float w = logo.getWidth() * k, h = logo.getHeight() * k;
            g.drawBitmap(logo, null, new RectF(left, foot - h, left + w, foot), p);
        } else {
            p.setColor(0xffffffff);
            p.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
            p.setTextSize(60);
            float w = p.measureText(title);
            if (w > W - 2 * left) p.setTextSize(Math.max(34, 60 * (W - 2 * left) / w));
            g.drawText(title, 0, p.breakText(title, true, W - 2 * left, null), left, foot - 8, p);
        }
        return b;
    }

    private static Bitmap fetch(String url, int w, int h) {
        HttpURLConnection con = null;
        try {
            con = (HttpURLConnection) new URL(url).openConnection();
            con.setConnectTimeout(8000);
            con.setReadTimeout(12000);
            if (con.getResponseCode() != 200) return null;
            ByteArrayOutputStream all = new ByteArrayOutputStream();
            InputStream in = con.getInputStream();
            byte[] buf = new byte[16384];
            for (int n; (n = in.read(buf)) > 0; ) {
                all.write(buf, 0, n);
                if (all.size() > 8 * 1024 * 1024) return null;
            }
            byte[] data = all.toByteArray();
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(data, 0, data.length, o);
            o.inSampleSize = 1;
            while (o.outWidth / (o.inSampleSize * 2) >= w && o.outHeight / (o.inSampleSize * 2) >= h) o.inSampleSize *= 2;
            o.inJustDecodeBounds = false;
            return BitmapFactory.decodeByteArray(data, 0, data.length, o);
        } catch (Exception | OutOfMemoryError e) {
            return null;
        } finally {
            if (con != null) con.disconnect();
        }
    }

    private static void clean(Context c, Set<String> art) {
        File[] files = folder(c).listFiles();
        if (files != null) for (File f : files) if (!art.contains(f.getName())) f.delete();
    }
}
