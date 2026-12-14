package pt.jimmy.tv;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

// Hands the downloaded update (an .apk in the app's cache) to Android's
// installer. Only files in the cache, read only.
public class ApkProvider extends ContentProvider {
    private File file(Uri uri) throws FileNotFoundException {
        String rel = uri.getPath() == null ? "" : uri.getPath();
        try {
            File cache = getContext().getCacheDir().getCanonicalFile();
            File f = new File(cache, rel).getCanonicalFile();
            if (!f.getPath().startsWith(cache.getPath() + "/") || !f.getName().endsWith(".apk") || !f.isFile())
                throw new FileNotFoundException(rel);
            return f;
        } catch (java.io.IOException e) {
            throw new FileNotFoundException(rel);
        }
    }

    @Override public boolean onCreate() { return true; }

    @Override public String getType(Uri uri) { return "application/vnd.android.package-archive"; }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        try {
            File f = file(uri);
            MatrixCursor c = new MatrixCursor(new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE});
            c.addRow(new Object[] {f.getName(), f.length()});
            return c;
        } catch (FileNotFoundException e) {
            return null;
        }
    }

    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int delete(Uri uri, String selection, String[] args) { return 0; }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { return 0; }
}
