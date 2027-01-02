package cn.xiaoxi.chat;
import android.content.Context;import android.graphics.*;import android.graphics.drawable.GradientDrawable;import android.os.*;import android.provider.Settings;import android.view.*;import android.widget.*;
/** 深色毛玻璃操控悬浮窗：头像点+进度文案+红色停止，可拖动。 */
final class PhoneOverlay {
 private static View view; private static TextView label; private static WindowManager wm; private static final Handler H=new Handler(Looper.getMainLooper());
 private PhoneOverlay(){}
 static boolean canShow(Context c){return Build.VERSION.SDK_INT<23||Settings.canDrawOverlays(c);}
 static void show(Context c,String text,boolean done,long autoHideMs){
  H.post(()->{try{
   if(view==null){
    wm=(WindowManager)c.getSystemService(Context.WINDOW_SERVICE);
    LinearLayout root=new LinearLayout(c);root.setOrientation(LinearLayout.HORIZONTAL);root.setGravity(Gravity.CENTER_VERTICAL);root.setPadding(28,20,20,20);
    GradientDrawable bg=new GradientDrawable();bg.setColor(Color.argb(140,18,18,22));bg.setCornerRadius(72);bg.setStroke(2,Color.argb(48,255,255,255));root.setBackground(bg);root.setElevation(24);
    TextView avatar=new TextView(c);avatar.setText("汐");avatar.setTextColor(Color.WHITE);avatar.setTextSize(18);avatar.setGravity(Gravity.CENTER);
    GradientDrawable av=new GradientDrawable();av.setShape(GradientDrawable.OVAL);av.setColors(new int[]{0xFF3EC6E0,0xFF3ED6A5});avatar.setBackground(av);
    root.addView(avatar,new LinearLayout.LayoutParams(96,96));
    label=new TextView(c);label.setTextColor(Color.WHITE);label.setTextSize(15);label.setPadding(24,0,20,0);label.setMaxLines(2);
    root.addView(label,new LinearLayout.LayoutParams(0,ViewGroup.LayoutParams.WRAP_CONTENT,1));
    TextView stop=new TextView(c);stop.setText("■");stop.setTextColor(Color.WHITE);stop.setTextSize(20);stop.setGravity(Gravity.CENTER);
    GradientDrawable sb=new GradientDrawable();sb.setShape(GradientDrawable.OVAL);sb.setColor(0xFFFF4D4F);stop.setBackground(sb);
    stop.setOnClickListener(v->hide());
    root.addView(stop,new LinearLayout.LayoutParams(88,88));
    int type=Build.VERSION.SDK_INT>=26?WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY:WindowManager.LayoutParams.TYPE_PHONE;
    WindowManager.LayoutParams p=new WindowManager.LayoutParams((int)(c.getResources().getDisplayMetrics().widthPixels*0.88),ViewGroup.LayoutParams.WRAP_CONTENT,type,WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,PixelFormat.TRANSLUCENT);
    p.gravity=Gravity.TOP|Gravity.CENTER_HORIZONTAL;p.y=120;
    root.setOnTouchListener(new View.OnTouchListener(){float dx,dy;int x,y;public boolean onTouch(View v,MotionEvent e){
      if(e.getAction()==MotionEvent.ACTION_DOWN){dx=e.getRawX();dy=e.getRawY();x=p.x;y=p.y;return true;}
      if(e.getAction()==MotionEvent.ACTION_MOVE){p.x=x+(int)(e.getRawX()-dx);p.y=y+(int)(e.getRawY()-dy);try{wm.updateViewLayout(view,p);}catch(Exception ignored){}return true;}
      return false;}});
    view=root;wm.addView(view,p);
   }
   label.setText(text);
   if(autoHideMs>0)H.postDelayed(PhoneOverlay::hide,autoHideMs);
  }catch(Exception ignored){}});
 }
 static void hide(){H.post(()->{try{if(view!=null)wm.removeView(view);}catch(Exception ignored){}view=null;});}
}
