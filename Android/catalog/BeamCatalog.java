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
    public static void main(String[] args)throws Exception {
        Looper.prepareMainLooper();
        Class<?> thread=Class.forName("android.app.ActivityThread");
        Object runtime=thread.getMethod("systemMain").invoke(null);
        Context context=(Context)thread.getMethod("getSystemContext").invoke(runtime);
        if(args.length==2 && args[0].equals("type")){
            int size=Integer.parseInt(args[1]);
            if(size<1 || size>512)return;
            byte[] data=new byte[size];
            new java.io.DataInputStream(System.in).readFully(data);
            String text=new String(data,"UTF-8");
            Process input;
            if(text.matches("[a-zA-Z0-9 ._@+-]+")){
                input=new ProcessBuilder("/system/bin/input","text",text.replace(" ","%s")).start();
            }else{
                Context shell=context.createPackageContext("com.android.shell",0);
                android.content.ClipboardManager clipboard=shell.getSystemService(android.content.ClipboardManager.class);
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Beam",text));
                input=new ProcessBuilder("/system/bin/input","keyevent","279").start();
            }
            if(input.waitFor()==0)System.out.println("BEAM_DONE");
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
