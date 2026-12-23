package pt.jimmy.tv;

import android.os.Handler;
import android.os.Looper;
import com.google.mlkit.common.model.DownloadConditions;
import com.google.mlkit.nl.translate.TranslateLanguage;
import com.google.mlkit.nl.translate.Translation;
import com.google.mlkit.nl.translate.Translator;
import com.google.mlkit.nl.translate.TranslatorOptions;

// Synopses in English to the chosen language, by the device itself (Google's
// ML Kit): it fetches the language the first time and needs nobody after.
public class JimmyTranslate {
    private static native void done(long id, String text);

    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static Translator translator;       // all this only on the UI thread
    private static String language = "";
    private static int pending = 0;

    // The language takes room in the memory: let go of when it is quiet.
    private static final Runnable rest = new Runnable() {
        public void run() {
            if (pending > 0 || translator == null) return;
            translator.close();
            translator = null;
        }
    };

    public static void translate(final long id, final String text, final String to) {
        ui.post(new Runnable() {
            public void run() {
                try {
                    String lang = TranslateLanguage.fromLanguageTag(to);
                    if (lang == null) { done(id, null); return; }
                    if (translator == null || !lang.equals(language)) {
                        if (translator != null) translator.close();
                        language = lang;
                        translator = Translation.getClient(new TranslatorOptions.Builder()
                            .setSourceLanguage(TranslateLanguage.ENGLISH).setTargetLanguage(lang).build());
                    }
                    final Translator t = translator;
                    ++pending;
                    ui.removeCallbacks(rest);
                    t.downloadModelIfNeeded(new DownloadConditions.Builder().build())
                        .onSuccessTask(v -> t.translate(text))
                        .addOnCompleteListener(r -> {
                            --pending;
                            ui.postDelayed(rest, 30000);
                            done(id, r.isSuccessful() ? r.getResult() : null);
                        });
                } catch (Throwable e) {
                    done(id, null);
                }
            }
        });
    }
}
