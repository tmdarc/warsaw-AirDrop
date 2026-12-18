package org.annibale.xoscompat;
import android.app.Activity;
import android.content.*;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.widget.Toast;
public final class ControlActivity extends Activity {
 private static final String TAG="AnnibaleXosCompat";
 private static final int MAX_ATTEMPTS=5;
 private static final long RETRY_DELAY_MS=300;
 private final Handler handler=new Handler(Looper.getMainLooper());
 static Intent receiveIntent(){return new Intent(Intent.ACTION_SEND).setType("*/*").setComponent(new ComponentName("com.miui.mishare.connectivity","com.xiaomi.sharop.AirDropShareTrampolineActivity")).putExtra("org.annibale.xoscompat.OPEN_RECEIVE",true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);}
 @Override public void onCreate(Bundle saved){
  super.onCreate(saved);
  launch(1);
 }
 @Override protected void onDestroy(){
  handler.removeCallbacksAndMessages(null);
  super.onDestroy();
 }
 private void launch(int attempt){
  try{
   startActivity(receiveIntent());
   finish();
  }catch(RuntimeException error){
   Log.w(TAG,"AIRDROP_ENTRY_UNAVAILABLE attempt="+attempt,error);
   if(attempt<MAX_ATTEMPTS){
    handler.postDelayed(()->launch(attempt+1),RETRY_DELAY_MS);
   }else{
    Toast.makeText(this,"AirDrop 入口暂未就绪，请稍后重试",Toast.LENGTH_SHORT).show();
    finish();
   }
  }
 }
}
