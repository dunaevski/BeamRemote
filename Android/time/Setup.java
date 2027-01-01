package local.beam.time;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.widget.*;

public final class Setup extends Activity {
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        LinearLayout layout=new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        layout.setGravity(Gravity.CENTER);
        layout.setPadding(64,24,64,24);
        TextView info=new TextView(this);
        info.setTextSize(18);
        info.setText("Beam Time\n\nAndroid разрешает читать медиасессии приложениям с доступом к уведомлениям. "
            +"Это широкое разрешение. Beam Time не обрабатывает содержимое уведомлений. "
            +"По запросу ADB он сообщает имя пакета и время воспроизведения. Доступ можно отозвать здесь же.\n\n"
            +"Для SmartTube разрешите уведомления о воспроизведении в настройках плеера и заново откройте ролик.\n");
        layout.addView(info);
        Button button=new Button(this);
        button.setText("Открыть доступ к уведомлениям");
        layout.addView(button);
        button.setOnClickListener(new View.OnClickListener(){
            @Override public void onClick(View view){
                try {startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS));}
                catch(RuntimeException missing) {Toast.makeText(Setup.this,"Откройте настройки Android → Доступ к уведомлениям",Toast.LENGTH_LONG).show();}
            }
        });
        setContentView(layout);
    }
}
