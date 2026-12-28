package pt.jimmy.tv;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.system.Os;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityManager;
import org.qtproject.qt.android.bindings.QtActivity;

// Qt's activity, keeping the newest intent: a jimmytv://amigo/<code> link
// opened while the app was already running reaches it too.
public class JimmyActivity extends QtActivity {
    // On a TV the apps that change the remote's buttons, and other home
    // screens, are "accessibility services". With one of them on, Qt answers
    // Android about everything on the screen, and Android's own thread waits
    // for the app's each time: when a film opens they stop each other. Only
    // for who hears the screen read aloud (TalkBack) is it worth it.
    @Override
    public void onCreate(Bundle state) {
        try {
            AccessibilityManager m = (AccessibilityManager) getSystemService(Context.ACCESSIBILITY_SERVICE);
            if (m == null || m.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_SPOKEN).isEmpty())
                Os.setenv("QT_ANDROID_DISABLE_ACCESSIBILITY", "1", true);
        } catch (Throwable t) {
            // (as Qt does it)
        }
        super.onCreate(state);
    }

    // Newer Qt lets Android give its view the focus. Android then keeps for
    // itself the first key after a touch (or an air mouse's click), and that
    // OK did nothing. Every key goes to the app without it.
    @Override
    public void onContentChanged() {
        super.onContentChanged();
        ViewGroup content = findViewById(android.R.id.content);
        View qt = content == null ? null : content.getChildAt(0);
        if (qt != null) qt.setFocusable(false);
    }

    // The whole screen, up to the sides of a phone's camera (newer Qt leaves
    // a band there, whatever is on).
    @Override
    public void onWindowAttributesChanged(WindowManager.LayoutParams p) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
            p.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        super.onWindowAttributesChanged(p);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        setIntent(intent);
        super.onNewIntent(intent);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        if (!JimmyAndroid.scanDone(request, result, data)) super.onActivityResult(request, result, data);
    }

    // Android is short of memory, or the app is hidden and may be closed to
    // make room: the app lets go of what it can load again.
    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if (level == TRIM_MEMORY_RUNNING_CRITICAL || level >= TRIM_MEMORY_BACKGROUND) JimmyTrailer.letGo();
        try {
            JimmyAndroid.trimmed(level);
        } catch (UnsatisfiedLinkError e) {
            // (still starting)
        }
    }
}
