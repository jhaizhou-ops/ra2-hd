package com.y700.ra2hud;

import android.app.Activity;
import android.util.Log;
import android.view.MotionEvent;
import android.view.View;
import org.vera20k.GameHud;
import org.vera20k.GameHudBridge;
import org.vera20k.GameHudFactory;

/**
 * Official VERA 20K HUD_FACTORY entry point for Lenovo Legion Y700.
 * Pure translucent frosted-glass sci-fi gesture HUD.
 */
public final class Y700HudFactory implements GameHudFactory {
    private static final String TAG = "Y700Hud";

    public Y700HudFactory() {}

    @Override
    public GameHud create(Activity activity, GameHudBridge bridge) {
        Log.i(TAG, "Y700HudFactory.create(): attaching frosted-glass pure-gesture HUD");
        final VeraBridgeClient client = new VeraBridgeClient(activity, bridge);
        final Y700HudView view = new Y700HudView(activity, client);
        return new GameHud() {
            @Override
            public View getView() {
                return view;
            }

            @Override
            public boolean ownsHardwarePress(MotionEvent event) {
                // Critical: synthetic SOURCE_MOUSE events MUST return false for zero recursion.
                if (client.isSyntheticEvent(event)) return false;
                return view.ownsHardwarePress(event);
            }

            @Override
            public void setForeground(boolean foreground) {
                view.setHudForeground(foreground);
            }
        };
    }
}
