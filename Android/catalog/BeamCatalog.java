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
        if(w<=0 || h<=0){w=96;h=96;}
        float ratio=96f/Math.max(w,h);
        int x=(96-Math.round(w*ratio))/2,y=(96-Math.round(h*ratio))/2;
        Bitmap bitmap=Bitmap.createBitmap(96,96,Bitmap.Config.ARGB_8888);
        d.setBounds(x,y,96-x,96-y);
        d.draw(new Canvas(bitmap));
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG,100,out);
        bitmap.recycle();
        return Base64.encodeToString(out.toByteArray(),Base64.NO_WRAP);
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
            AccessibilityNodeInfo root=ui.getRootInActiveWindow();
            if(root==null)return false;
            AccessibilityNodeInfo field=root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
            if(field==null || !field.isEditable() || !field.isEnabled())return false;
            if(field.isPassword()){
                System.out.println("BEAM_PASSWORD");
                return true;
            }
            Bundle args=new Bundle();
            args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,text);
            if(!field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,args))return false;
            System.out.println("BEAM_FIELD_OK");
            return true;
        } catch(Exception unsupported) {
            return false;
        } finally {
            if(ui!=null)try {UiAutomation.class.getMethod("disconnect").invoke(ui);} catch(Exception ignored) {}
            worker.quitSafely();
        }
    }
    public static void main(String[] args)throws Exception {
        Looper.prepareMainLooper();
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
        Class<?> thread=Class.forName("android.app.ActivityThread");
        Object runtime=thread.getMethod("systemMain").invoke(null);
        Context context=(Context)thread.getMethod("getSystemContext").invoke(runtime);
        if(input){
            try {
                Context shell=context.createPackageContext("com.android.shell",0);
                android.content.ClipboardManager clipboard=(android.content.ClipboardManager)
                    shell.getSystemService(Context.CLIPBOARD_SERVICE);
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Beam",text));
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
                    try{icon=image(pm.getDrawable(pkg,app.icon,app));}catch(RuntimeException ignored){}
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
