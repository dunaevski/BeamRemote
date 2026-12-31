package local.beam.bridge;
import android.accessibilityservice.AccessibilityService;
import android.view.accessibility.AccessibilityEvent;
import android.os.Build;

public final class Keys extends AccessibilityService {
    static volatile Keys service;
    static volatile String current = "";
    protected void onServiceConnected() { service = this; }
    public void onDestroy() { service = null; current = ""; super.onDestroy(); }
    public void onInterrupt() {}
    public void onAccessibilityEvent(AccessibilityEvent e) {
        if (Bridge.enabled && e.getPackageName()!=null) current = e.getPackageName().toString();
    }
    boolean keyboardVisible() throws Exception {
        if(Build.VERSION.SDK_INT<33)return false;
        java.util.concurrent.FutureTask<Boolean> task=new java.util.concurrent.FutureTask<>(()->
            Bridge.enabled && getInputMethod()!=null && getInputMethod().getCurrentInputConnection()!=null);
        new android.os.Handler(getMainLooper()).post(task);
        return task.get(1,java.util.concurrent.TimeUnit.SECONDS);
    }
    boolean typeText(String value) throws Exception {
        if(Build.VERSION.SDK_INT<33 || value.isEmpty() || value.length()>512)return false;
        java.util.concurrent.FutureTask<Boolean> task=new java.util.concurrent.FutureTask<>(()->{
            if(!Bridge.enabled || getInputMethod()==null)return false;
            android.accessibilityservice.InputMethod.AccessibilityInputConnection input=getInputMethod().getCurrentInputConnection();
            if(input==null)return false;
            input.commitText(value,1,null);
            return true;
        });
        new android.os.Handler(getMainLooper()).post(task);
        try{return task.get(2,java.util.concurrent.TimeUnit.SECONDS);}
        finally{task.cancel(false);}
    }
    boolean press(String key) {
        if (key.equals("home")) return performGlobalAction(GLOBAL_ACTION_HOME);
        if (key.equals("back")) return performGlobalAction(GLOBAL_ACTION_BACK);
        if (Build.VERSION.SDK_INT < 33) return false;
        switch(key) {
            case "up": return performGlobalAction(GLOBAL_ACTION_DPAD_UP);
            case "down": return performGlobalAction(GLOBAL_ACTION_DPAD_DOWN);
            case "left": return performGlobalAction(GLOBAL_ACTION_DPAD_LEFT);
            case "right": return performGlobalAction(GLOBAL_ACTION_DPAD_RIGHT);
            case "enter": return performGlobalAction(GLOBAL_ACTION_DPAD_CENTER);
            default: return false;
        }
    }
}
