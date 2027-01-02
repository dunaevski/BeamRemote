import android.app.UiAutomation;
import android.os.Bundle;
import android.os.HandlerThread;
import android.view.accessibility.AccessibilityNodeInfo;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.util.HashSet;

// Optional, one-shot catalog reader for a user-authorized Android TV.
public final class BeamCatalog {
    private static String image(Drawable d) {
        if(d==null)return "";
        int w=d.getIntrinsicWidth(), h=d.getIntrinsicHeight();
        if(w<=0 || h<=0){w=192;h=192;}
        float ratio=192f/Math.max(w,h);
        int x=(192-Math.round(w*ratio))/2,y=(192-Math.round(h*ratio))/2;
        Bitmap bitmap=Bitmap.createBitmap(192,192,Bitmap.Config.ARGB_8888);
        d.setBounds(x,y,192-x,192-y);
        d.draw(new Canvas(bitmap));
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG,100,out);
        bitmap.recycle();
        return Base64.encodeToString(out.toByteArray(),Base64.NO_WRAP);
    }
    // The TV itself uses 96 px launcher icons. Ask for the largest one in the package.
    private static Drawable drawable(PackageManager pm,String pkg,android.content.pm.ApplicationInfo app) {
        try {
            Drawable sharp=pm.getResourcesForApplication(app).getDrawableForDensity(app.icon,640,null);
            if(sharp!=null)return sharp;
        } catch(Exception ignored) {}
        return pm.getDrawable(pkg,app.icon,app);
    }
    // One authorized ADB operation. Do not dump the window or return field contents.
    private static boolean setFocusedText(String text) {
        if(android.os.Build.VERSION.SDK_INT<23)return false;
        HandlerThread worker=new HandlerThread("BeamInput");
        worker.start();
        UiAutomation ui=null;
        try {
            Class<?> binder=Class.forName("android.app.IUiAutomationConnection");
            Object connection=Class.forName("android.app.UiAutomationConnection").getConstructor().newInstance();
            ui=UiAutomation.class.getConstructor(Looper.class,binder).newInstance(worker.getLooper(),connection);
            if(android.os.Build.VERSION.SDK_INT>=24){
                // FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES is available from Nougat.
                UiAutomation.class.getMethod("connect",int.class).invoke(ui,1);
            } else {
                // Marshmallow supports ACTION_SET_TEXT but only has connect().
                UiAutomation.class.getMethod("connect").invoke(ui);
            }
            // On Leanback the active window can be the IME itself. Ask Android
            // for the input focus across windows before checking the active root.
            AccessibilityNodeInfo field=null;
            for(int i=0;i<5 && field==null;i++){
                if(i>0)android.os.SystemClock.sleep(120);
                field=ui.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
                if(field==null || !field.isEditable()){
                    AccessibilityNodeInfo root=ui.getRootInActiveWindow();
                    if(root!=null)field=root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
                }
                if(field!=null && field.isPassword()){
                    System.out.println("BEAM_PASSWORD");
                    return true;
                }
                if(field!=null && (!field.isEditable() || !field.isEnabled()))field=null;
            }
            if(field==null){System.out.println("BEAM_NO_FIELD");return false;}
            Bundle args=new Bundle();
            args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,text);
            if(!field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,args)){
                // KEYCODE_PASTE is not handled by Android 6. Use the edit
                // control's own paste action, only while the same field is focused.
                if(!field.refresh() || !field.isFocused() || field.isPassword())return false;
                setClipboard(text);
                if(!field.performAction(AccessibilityNodeInfo.ACTION_PASTE)){
                    System.out.println("BEAM_CLIP_READY");
                    return true;
                }
            }
            System.out.println("BEAM_FIELD_OK");
            return true;
        } catch(Exception unsupported) {
            System.out.println("BEAM_UI_UNAVAILABLE");
            return false;
        } finally {
            if(ui!=null)try {UiAutomation.class.getMethod("disconnect").invoke(ui);} catch(Exception ignored) {}
            worker.quitSafely();
        }
    }
    // One foreground read of the two SmartTube time labels. No window dump.
    private static String timeLabel(AccessibilityNodeInfo root,String pkg,String name) {
        for(AccessibilityNodeInfo node:root.findAccessibilityNodeInfosByViewId(pkg+":id/"+name)){
            if(!node.isVisibleToUser() || node.isPassword() || node.getText()==null)continue;
            String value=node.getText().toString().trim();
            if(value.matches("[0-9]{1,3}:[0-5][0-9](:[0-5][0-9])?"))return value;
        }
        return null;
    }
    // YouTube TV often renders its controls in a WebView. Accept only a paired
    // timeline or the player's named labels, never unrelated thumbnail times.
    private static final java.util.regex.Pattern PAIR=java.util.regex.Pattern.compile(
        "^([0-9]{1,3}:[0-5][0-9](?::[0-5][0-9])?)\\s*/\\s*([0-9]{1,3}:[0-5][0-9](?::[0-5][0-9])?)$");
    private static String youtubePair(AccessibilityNodeInfo node,int depth,int[] budget) {
        if(node==null || depth>16 || budget[0]--<=0 || node.isPassword())return null;
        if(node.isVisibleToUser()){
            for(CharSequence raw:new CharSequence[]{node.getText(),node.getContentDescription()}){
                if(raw==null || raw.length()>32)continue;
                java.util.regex.Matcher m=PAIR.matcher(raw.toString().trim());
                if(m.matches())return m.group(1)+" "+m.group(2);
            }
        }
        for(int i=0;i<node.getChildCount() && budget[0]>0;i++){
            String value=youtubePair(node.getChild(i),depth+1,budget);
            if(value!=null)return value;
        }
        return null;
    }
    private static void panelTime(boolean youtube) {
        HandlerThread worker=new HandlerThread("BeamTime");
        worker.start();
        UiAutomation ui=null;
        try {
            Class<?> binder=Class.forName("android.app.IUiAutomationConnection");
            Object connection=Class.forName("android.app.UiAutomationConnection").getConstructor().newInstance();
            ui=UiAutomation.class.getConstructor(Looper.class,binder).newInstance(worker.getLooper(),connection);
            if(android.os.Build.VERSION.SDK_INT>=24)
                UiAutomation.class.getMethod("connect",int.class).invoke(ui,1);
            else UiAutomation.class.getMethod("connect").invoke(ui);
            android.accessibilityservice.AccessibilityServiceInfo info=ui.getServiceInfo();
            info.flags|=android.accessibilityservice.AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS;
            ui.setServiceInfo(info);
            for(int i=0;i<3;i++){
                if(i>0)android.os.SystemClock.sleep(120);
                AccessibilityNodeInfo root=ui.getRootInActiveWindow();
                if(root==null)continue;
                String pkg=youtube ? "com.google.android.youtube.tv":"org.smarttube.stable";
                if(!pkg.equals(String.valueOf(root.getPackageName())))return;
                String total=timeLabel(root,pkg,"total_time");
                String current=timeLabel(root,pkg,"current_time");
                if(youtube){
                    if(total==null)total=timeLabel(root,pkg,"time_bar_duration");
                    if(current==null)current=timeLabel(root,pkg,"time_bar_current_time");
                    String pair=current!=null && total!=null ? current+" "+total:youtubePair(root,0,new int[]{100});
                    if(pair!=null)System.out.println("BEAM_YT_PANEL "+pair);
                    return;
                }
                if(total==null)continue;
                System.out.println("BEAM_PANEL "+(current==null ? "-":current)+" "+total);
                return;
            }
        } catch(Exception unsupported) {
            System.out.println("BEAM_PANEL_UNAVAILABLE");
        } finally {
            if(ui!=null)try {UiAutomation.class.getMethod("disconnect").invoke(ui);} catch(Exception ignored) {}
            worker.quitSafely();
        }
    }
    private static Context system;
    private static void setClipboard(String text)throws Exception {
        Context shell=system.createPackageContext("com.android.shell",0);
        android.content.ClipboardManager clipboard=(android.content.ClipboardManager)
            shell.getSystemService(Context.CLIPBOARD_SERVICE);
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Beam",text));
    }
    // Read only presentation metadata made available by active media sessions.
    private static void playback(Context context,String[] args) throws Exception {
        Context shell=context.createPackageContext("com.android.shell",0);
        android.media.session.MediaSessionManager service=(android.media.session.MediaSessionManager)
            shell.getSystemService(Context.MEDIA_SESSION_SERVICE);
        for(android.media.session.MediaController controller:service.getActiveSessions(null)){
            android.media.session.PlaybackState state=controller.getPlaybackState();
            if(state==null || (state.getState()!=2 && state.getState()!=3))continue;
            android.media.MediaMetadata meta=controller.getMetadata();
            if(meta==null)continue;
            CharSequence title=meta.getDescription().getTitle();
            if(title==null || title.length()==0)continue;
            long duration=meta.getLong(android.media.MediaMetadata.METADATA_KEY_DURATION);
            long position=state.getPosition(),stamp=state.getLastPositionUpdateTime();
            float speed=state.getState()==3 ? state.getPlaybackSpeed():0;
            if(position>=0 && stamp>0 && speed>0)
                position+=(long)(Math.max(0,android.os.SystemClock.elapsedRealtime()-stamp)*speed);
            String encoded=Base64.encodeToString(title.toString().getBytes("UTF-8"),Base64.NO_WRAP);
            boolean seek=(state.getActions() & android.media.session.PlaybackState.ACTION_SEEK_TO)!=0;
            boolean rate=android.os.Build.VERSION.SDK_INT>=29 && (state.getActions() & android.media.session.PlaybackState.ACTION_SET_PLAYBACK_SPEED)!=0;
            if(args.length==3){
                if(!encoded.equals(args[2]))continue;
                int value=Integer.parseInt(args[1]);
                if(args[0].equals("seek") && seek && value>=0 && value<=duration)controller.getTransportControls().seekTo(value);
                else if(args[0].equals("rate") && rate && value>=50 && value<=200)controller.getTransportControls().setPlaybackSpeed(value/100f);
                else return;
                System.out.println("BEAM_DONE");
                return;
            }
            System.out.println("BEAM_MEDIA "+state.getState()+" "+position+" "+duration+" "+speed+" "+encoded+" "+((seek?1:0)+(rate?2:0))+" "+controller.getPackageName());
        }
    }
    // ActivityThread.main prepares mainline services such as media sessions, systemMain does not.
    private static void prepare(Class<?> thread) {
        try {thread.getMethod("initializeMainlineModules").invoke(null);} catch(Exception older) { /* before Android 12 */ }
    }
    public static void main(String[] args)throws Exception {
        Looper.prepareMainLooper();
        Class<?> thread=Class.forName("android.app.ActivityThread");
        prepare(thread);
        Object runtime=thread.getMethod("systemMain").invoke(null);
        Context context=(Context)thread.getMethod("getSystemContext").invoke(runtime);
        system=context;
        if(args.length==1 && args[0].equals("panel")){
            panelTime(false);
            System.out.flush();
            return;
        }
        if((args.length==1 && (args[0].equals("media") || args[0].equals("youtube"))) || (args.length==3 && (args[0].equals("seek") || args[0].equals("rate")))){
            try {playback(context,args);} catch(Exception unavailable) {unavailable.printStackTrace();}
            if(args[0].equals("youtube"))panelTime(true);
            System.out.flush();
            return;
        }
        boolean input=args.length==1 && args[0].equals("input");
        String text=input ? System.getenv("BEAM_INPUT") : null;
        if(input){
            if(text==null || text.isEmpty() || text.getBytes("UTF-8").length>512)return;
            if(setFocusedText(text))return;
            if("1".equals(System.getenv("BEAM_ASCII"))){
                System.out.println("BEAM_KEYS");
                return;
            }
        }
        if(input){
            try {
                setClipboard(text);
                System.out.println("BEAM_CLIP_READY");
            } catch(Exception failure) {
                System.out.println("BEAM_CLIP_DENIED");
            }
            System.out.flush();
            return;
        }
        PackageManager pm=context.getPackageManager();
        HashSet<String> seen=new HashSet<>();
        for(String category:new String[]{Intent.CATEGORY_LEANBACK_LAUNCHER,Intent.CATEGORY_LAUNCHER}){
            Intent query=new Intent(Intent.ACTION_MAIN).addCategory(category);
            for(ResolveInfo info:pm.queryIntentActivities(query,0)){
                String pkg=info.activityInfo.packageName;
                if(!info.activityInfo.exported || !seen.add(pkg))continue;
                String name=pkg,icon="";
                try{name=info.loadLabel(pm).toString();}catch(RuntimeException ignored){}
                // ResolveInfo may return the same generic launcher drawable for every activity.
                android.content.pm.ApplicationInfo app=info.activityInfo.applicationInfo;
                if(app!=null && app.icon!=0){
                    try{icon=image(drawable(pm,pkg,app));}catch(RuntimeException ignored){}
                }
                if(icon.isEmpty()){
                    try{icon=image(info.loadIcon(pm));}catch(RuntimeException ignored){}
                }
                String label=Base64.encodeToString(name.getBytes("UTF-8"),Base64.NO_WRAP);
                System.out.println("BEAM\t"+pkg+"/"+info.activityInfo.name+"\t"+label+"\t"+icon);
            }
        }
        System.out.flush();
        System.exit(0);
    }
}
