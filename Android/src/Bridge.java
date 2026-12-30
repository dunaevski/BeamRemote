package local.beam.bridge;

import android.app.*;
import android.content.*;
import android.content.pm.*;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.media.AudioManager;
import android.net.nsd.*;
import android.os.IBinder;
import android.util.Base64;
import android.view.KeyEvent;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.*;
import javax.crypto.Cipher;
import javax.crypto.spec.*;
import org.json.*;

public final class Bridge extends Service {
    static volatile boolean enabled;
    private static final SecureRandom rng=new SecureRandom();
    private ServerSocket listener;
    private NsdManager nsd;
    private NsdManager.RegistrationListener registration;
    private final Map<String,Long> used = new HashMap<>();

    static synchronized String secret(Context c){
        SharedPreferences p=c.getSharedPreferences("beam",0);
        String s=p.getString("code",null);
        if(s==null){
            byte[] data=new byte[16]; rng.nextBytes(data);
            StringBuilder b=new StringBuilder();
            for(byte v:data)b.append(String.format(Locale.ROOT,"%02X",v&255));
            s=b.toString(); p.edit().putString("code",s).commit();
        }
        return s;
    }
    public IBinder onBind(Intent intent){return null;}
    public void onCreate(){
        super.onCreate();
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel("beam","Beam TV",NotificationManager.IMPORTANCE_LOW));
        startForeground(23,new Notification.Builder(this,"beam").setContentTitle("Beam TV • Пульт активен")
            .setSmallIcon(android.R.drawable.ic_media_play).setContentIntent(PendingIntent.getActivity(this,0,
              new Intent(this,Setup.class),PendingIntent.FLAG_IMMUTABLE)).build());
        String code=secret(this);
        byte[] raw=new byte[16];
        for(int i=0;i<16;i++)raw[i]=(byte)Integer.parseInt(code.substring(2*i,2*i+2),16);
        SecretKeySpec key=new SecretKeySpec(raw,"AES");
        enabled=true;
        new Thread(()->{
            try(ServerSocket server=new ServerSocket(8793,8)){
                listener=server;
                advertise();
                while(enabled && !server.isClosed()){
                    try(Socket client=server.accept()){
                        if(client.getInetAddress().isSiteLocalAddress())serve(client,key);
                    }catch(Exception ignored){}
                }
            }catch(IOException e){stopSelf();}
        }).start();
    }
    private void advertise(){
        try{
            nsd=getSystemService(NsdManager.class);
            NsdServiceInfo info=new NsdServiceInfo();
            String id=getSharedPreferences("beam",0).getString("id",UUID.randomUUID().toString());
            getSharedPreferences("beam",0).edit().putString("id",id).apply();
            info.setServiceName("Beam-"+id); info.setServiceType("_beamtv._tcp."); info.setPort(8793);
            registration=new NsdManager.RegistrationListener(){
                public void onServiceRegistered(NsdServiceInfo s){}
                public void onServiceUnregistered(NsdServiceInfo s){}
                public void onRegistrationFailed(NsdServiceInfo s,int e){}
                public void onUnregistrationFailed(NsdServiceInfo s,int e){}
            };
            nsd.registerService(info,NsdManager.PROTOCOL_DNS_SD,registration);
        }catch(Exception ignored){}
    }
    public int onStartCommand(Intent intent,int flags,int id){return START_NOT_STICKY;}
    public void onDestroy(){
        enabled=false;
        try{if(listener!=null)listener.close();}catch(Exception ignored){}
        try{if(registration!=null)nsd.unregisterService(registration);}catch(Exception ignored){}
        super.onDestroy();
    }
    private void serve(Socket client,SecretKeySpec key)throws Exception {
        client.setSoTimeout(2500);
        DataInputStream in=new DataInputStream(new BufferedInputStream(client.getInputStream()));
        StringBuilder head=new StringBuilder();
        while(head.length()<4096){
            head.append((char)in.readUnsignedByte());
            if(head.length()>=4 && head.substring(head.length()-4).equals("\r\n\r\n"))break;
        }
        if(!head.toString().startsWith("POST /beam HTTP/1."))return;
        int n=0;
        for(String line:head.toString().split("\r\n"))
            if(line.toLowerCase(Locale.ROOT).startsWith("content-length:"))n=Integer.parseInt(line.substring(15).trim());
        if(n<29||n>4096)return;
        byte[] input=new byte[n]; in.readFully(input);
        Cipher aes=Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,input,0,12));
        aes.updateAAD("BeamRequest".getBytes(StandardCharsets.UTF_8));
        JSONObject req=new JSONObject(new String(aes.doFinal(input,12,n-12),StandardCharsets.UTF_8));
        String id=req.getString("id"); long now=System.currentTimeMillis()/1000;
        used.values().removeIf(t->t<now-65);
        long time=req.getLong("time");
        if(!enabled || time<now-60||time>now+60||used.containsKey(id)||used.size()>2048)return;
        used.put(id,time);
        JSONObject reply;
        try{reply=run(req.getString("cmd"),req.optString("pkg"));}
        catch(Exception ex){reply=new JSONObject().put("error","ТВ не поддерживает команду");}
        reply.put("id",id);
        byte[] iv=new byte[12];rng.nextBytes(iv);
        aes.init(Cipher.ENCRYPT_MODE,key,new GCMParameterSpec(128,iv));
        aes.updateAAD("BeamResponse".getBytes(StandardCharsets.UTF_8));
        byte[] body=aes.doFinal(reply.toString().getBytes(StandardCharsets.UTF_8));
        OutputStream out=client.getOutputStream();
        out.write(("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: "+(12+body.length)+"\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
        out.write(iv);out.write(body);out.flush();
    }
    private JSONObject run(String cmd,String pkg)throws Exception {
        JSONObject r=new JSONObject();
        AudioManager a=getSystemService(AudioManager.class);
        PackageManager pm=getPackageManager();
        Keys keys=Keys.service;
        if(cmd.equals("list")||cmd.equals("launch")||cmd.equals("icon")){
            Map<String,ResolveInfo> apps=new TreeMap<>();
            for(String category:new String[]{Intent.CATEGORY_LAUNCHER,Intent.CATEGORY_LEANBACK_LAUNCHER}){
                for(ResolveInfo item:pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(category),0))
                    if(item.activityInfo.exported && !getPackageName().equals(item.activityInfo.packageName))
                        apps.put(item.activityInfo.packageName,item);
            }
            if(cmd.equals("list")){
                JSONArray array=new JSONArray();
                for(Map.Entry<String,ResolveInfo> row:apps.entrySet())
                    array.put(new JSONObject().put("id",row.getKey()).put("name",row.getValue().loadLabel(pm).toString()));
                r.put("apps",array);
            }else if(!apps.containsKey(pkg))r.put("error","Приложение недоступно");
            else if(cmd.equals("icon")){
                ActivityInfo activity=apps.get(pkg).activityInfo;
                Drawable icon=null;
                try{
                    icon=activity.loadBanner(pm);
                    if(icon==null)icon=activity.applicationInfo.loadBanner(pm);
                }catch(RuntimeException ignored){}
                boolean banner=icon!=null;
                if(!banner)icon=apps.get(pkg).loadIcon(pm);
                int bw=banner?320:96,bh=banner?180:96;
                Bitmap bitmap=Bitmap.createBitmap(bw,bh,Bitmap.Config.ARGB_8888);
                int w=icon.getIntrinsicWidth(),h=icon.getIntrinsicHeight();
                if(w<=0 || h<=0){w=96;h=96;}
                float scale=Math.min((float)bw/w,(float)bh/h);
                int width=Math.max(1,Math.round(w*scale)),height=Math.max(1,Math.round(h*scale));
                int left=(bw-width)/2,top=(bh-height)/2;
                icon.setBounds(left,top,left+width,top+height);
                icon.draw(new Canvas(bitmap));
                ByteArrayOutputStream data=new ByteArrayOutputStream();
                bitmap.compress(banner?Bitmap.CompressFormat.JPEG:Bitmap.CompressFormat.PNG,88,data);
                r.put("icon",Base64.encodeToString(data.toByteArray(),Base64.NO_WRAP));
            }else if(keys==null)r.put("error","Включите службу кнопок Beam TV на телевизоре");
            else{
                ActivityInfo info=apps.get(pkg).activityInfo;
                keys.startActivity(Intent.makeMainActivity(new ComponentName(pkg,info.name)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            }
        }else if(cmd.equals("volumeup")||cmd.equals("volumedown")){
            if(a.isVolumeFixed())r.put("error","На ТВ фиксированная громкость");
            else a.adjustStreamVolume(3,cmd.equals("volumeup")?1:-1,AudioManager.FLAG_SHOW_UI);
        }else if(cmd.equals("play")){
            for(int i=0;i<2;i++)a.dispatchMediaKeyEvent(new KeyEvent(i,KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE));
        }else if(!cmd.equals("status")&&(keys==null||!keys.press(cmd)))r.put("error","Кнопка недоступна. Проверьте службу Beam TV и версию Android.");
        return r.put("volume",a.getStreamVolume(3)).put("maximum",a.getStreamMaxVolume(3)).put("current",Keys.current);
    }
}
