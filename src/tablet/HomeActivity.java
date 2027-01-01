package local.padside.touch;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/** The public launcher never forwards caller-controlled USB or touch extras. */
public final class HomeActivity extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        startActivity(new Intent(this,DisplayActivity.class));
        finish();
    }
}
