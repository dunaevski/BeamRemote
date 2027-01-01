package local.beam.time;

import android.content.ComponentName;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.service.notification.NotificationListenerService;
import java.io.FileDescriptor;
import java.io.PrintWriter;

// Android 6 grants active media-session access to user-enabled notification listeners.
// No notification callbacks, network permissions, file storage, titles or media URLs.
public final class SessionTime extends NotificationListenerService {
    @Override protected void dump(FileDescriptor fd, PrintWriter out, String[] args) {
        MediaSessionManager manager=(MediaSessionManager)getSystemService(MEDIA_SESSION_SERVICE);
        try {
            for(MediaController player:manager.getActiveSessions(new ComponentName(this,SessionTime.class))) {
                PlaybackState state=player.getPlaybackState();
                MediaMetadata meta=player.getMetadata();
                if(state==null || meta==null) continue;
                int mode=state.getState();
                if(mode!=PlaybackState.STATE_PLAYING && mode!=PlaybackState.STATE_PAUSED) continue;
                long length=meta.getLong(MediaMetadata.METADATA_KEY_DURATION);
                if(length<=0 || state.getPosition()<0) continue;
                out.println("BEAM_TIME "+player.getPackageName()+" "+mode+" "+state.getPosition()
                    +" "+state.getLastPositionUpdateTime()+" "+length);
            }
        } catch(SecurityException disabled) {
            // Access can be revoked while the command is in flight.
        }
    }
}
