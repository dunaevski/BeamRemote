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
    private static String image(Drawable d, boolean banner) {
        if(d==null)return "";
        int w=d.getIntrinsicWidth(), h=d.getIntrinsicHeight();
        if(w<=0 || h<=0){w=96;h=96;}
        int width=banner?320:96,height=banner?180:96;
        float ratio=Math.min((float)width/w,(float)height/h);
        int x=(width-Math.round(w*ratio))/2,y=(height-Math.round(h*ratio))/2;
        Bitmap bitmap=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        d.setBounds(x,y,width-x,height-y);
        d.draw(new Canvas(bitmap));
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        bitmap.compress(banner?Bitmap.CompressFormat.JPEG:Bitmap.CompressFormat.PNG,88,out);
        bitmap.recycle();
        return Base64.encodeToString(out.toByteArray(),Base64.NO_WRAP);
    }
    public static void main(String[] args)throws Exception {
        Looper.prepareMainLooper();
        Class<?> thread=Class.forName("android.app.ActivityThread");
        Object runtime=thread.getMethod("systemMain").invoke(null);
        Context context=(Context)thread.getMethod("getSystemContext").invoke(runtime);
        PackageManager pm=context.getPackageManager();
        HashSet<String> seen=new HashSet<>();
        for(String category:new String[]{Intent.CATEGORY_LEANBACK_LAUNCHER,Intent.CATEGORY_LAUNCHER}){
            Intent query=new Intent(Intent.ACTION_MAIN).addCategory(category);
            for(ResolveInfo info:pm.queryIntentActivities(query,0)){
                String pkg=info.activityInfo.packageName;
                if(!info.activityInfo.exported || !seen.add(pkg))continue;
                String name=pkg,icon="";
                try{name=info.loadLabel(pm).toString();}catch(RuntimeException ignored){}
                try{
                    Drawable banner=info.activityInfo.loadBanner(pm);
                    if(banner==null)banner=info.activityInfo.applicationInfo.loadBanner(pm);
                    icon=image(banner,true);
                }catch(RuntimeException ignored){}
                if(icon.isEmpty())try{icon=image(info.loadIcon(pm),false);}catch(RuntimeException ignored){}
                String label=Base64.encodeToString(name.getBytes("UTF-8"),Base64.NO_WRAP);
                System.out.println("BEAM\t"+pkg+"/"+info.activityInfo.name+"\t"+label+"\t"+icon);
            }
        }
        System.out.flush();
        System.exit(0);
    }
}
