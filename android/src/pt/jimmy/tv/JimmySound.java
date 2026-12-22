package pt.jimmy.tv;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.os.Build;

// The output for the menu sounds (src/navsound.cpp makes them and calls
// this from its own thread). At the volume of the films: many TVs keep
// their "system sounds" silent.
public class JimmySound {
    public static AudioTrack open(int rate) {
        try {
            int least = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT);
            if (least <= 0) return null;
            AudioTrack.Builder b = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(least)
                .setTransferMode(AudioTrack.MODE_STREAM);
            if (Build.VERSION.SDK_INT >= 26) b.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
            AudioTrack t = b.build();
            if (t.getState() != AudioTrack.STATE_INITIALIZED) { t.release(); return null; }
            t.play();
            return t;
        } catch (Exception e) {
            return null;
        }
    }

    // Waits until there is room.
    public static boolean write(AudioTrack t, byte[] data) {
        try {
            return t.write(data, 0, data.length) == data.length;
        } catch (Exception e) {
            return false;
        }
    }

    public static void close(AudioTrack t) {
        try {
            t.pause();
            t.flush();
            t.release();
        } catch (Exception e) {
            // already gone
        }
    }
}
