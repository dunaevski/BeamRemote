package local.beam.bridge;
import android.app.*;
import android.content.*;
import android.widget.*;
import android.os.Bundle;
import java.net.*;
import java.util.*;

public final class Setup extends Activity {
    LinearLayout page;
    TextView title;
    void button(String text,Runnable action) {
        Button b = new Button(this); b.setText(text); b.setOnClickListener(v -> action.run()); page.addView(b);
    }
    public void onCreate(Bundle b) {
        super.onCreate(b);
        ScrollView root=new ScrollView(this);
        page=new LinearLayout(this); page.setOrientation(LinearLayout.VERTICAL); page.setPadding(68,65,68,85);
        root.addView(page); setContentView(root);
        title=new TextView(this); title.setTextSize(20); page.addView(title);
        button("Включить и показать код",()->{
            startForegroundService(new Intent(this,Bridge.class));
            String ip="";
            try {
                for(NetworkInterface n:Collections.list(NetworkInterface.getNetworkInterfaces()))
                    for(InetAddress a:Collections.list(n.getInetAddresses()))
                        if(a instanceof Inet4Address && a.isSiteLocalAddress()) ip+=a.getHostAddress()+"  ";
            } catch(Exception ignored){}
            title.setText("Beam TV   •   "+ip+"\nКод для iPhone (не публикуйте)\n"+Bridge.secret(this).replaceAll("(.{4})","$1 "));
        });
        button("Скрыть код",this::instructions);
        button("Разрешить кнопки и запуск приложений",()->{
            try { startActivity(new Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS)); }
            catch(Exception e){ title.setText("Настройки специальных возможностей недоступны на этом ТВ."); }
        });
        button("Остановить и отозвать доступ",()->{
            stopService(new Intent(this,Bridge.class)); getSharedPreferences("beam",0).edit().clear().commit();
            instructions();
        });
    }
    void instructions(){
        title.setText("Beam TV  •  "+(Bridge.enabled?"Включён":"Остановлен")+"\nПодключайте только свой iPhone в домашней сети. Код даёт доступ к списку приложений и звуку. Дополнительная служба сообщает имя текущего приложения и разрешает запуск и навигацию. С Android 13 служба может вводить текст с iPhone в активное поле и управлять стрелками.");
    }
    protected void onResume(){super.onResume();instructions();}
    protected void onPause(){instructions();super.onPause();}
}
