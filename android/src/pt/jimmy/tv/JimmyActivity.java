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
}
