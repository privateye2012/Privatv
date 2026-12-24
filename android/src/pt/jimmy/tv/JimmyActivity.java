package pt.jimmy.tv;

import android.content.Intent;
import org.qtproject.qt.android.bindings.QtActivity;

// Qt's activity, keeping the newest intent: a jimmytv://amigo/<code> link
// opened while the app was already running reaches it too.
public class JimmyActivity extends QtActivity {
    @Override
    protected void onNewIntent(Intent intent) {
        setIntent(intent);
        super.onNewIntent(intent);
    }

    // Android is short of memory, or the app is hidden and may be closed to
    // make room: the app lets go of what it can load again.
    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        try {
            JimmyAndroid.trimmed(level);
        } catch (UnsatisfiedLinkError e) {
            // (still starting)
        }
    }
}
