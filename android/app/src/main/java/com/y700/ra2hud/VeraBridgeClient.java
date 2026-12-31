package com.y700.ra2hud;

import android.app.Activity;
import android.os.SystemClock;
import android.util.Log;
import android.view.InputDevice;
import android.view.MotionEvent;
import org.json.JSONObject;
import org.vera20k.GameHudBridge;

/**
 * Typed wrapper around VERA 20K GameHudBridge commands and zero-recursion
 * synthetic SOURCE_MOUSE event injection (aligned with mobile_hud.rs & camera.rs).
 */
final class VeraBridgeClient {
    private static final String TAG = "Y700Hud";
    static final int SYNTHETIC_DEVICE_ID = -99;

    private final Activity activity;
    private final GameHudBridge bridge;
    private volatile boolean inSyntheticDispatch = false;

    private float lastSafeX = -1f, lastSafeY = -1f, lastSafeW = -1f, lastSafeH = -1f;

    VeraBridgeClient(Activity activity, GameHudBridge bridge) {
        this.activity = activity;
        this.bridge = bridge;
    }

    GameHudBridge rawBridge() {
        return bridge;
    }

    String pollStateRaw() {
        try {
            return bridge.state();
        } catch (Throwable t) {
            return null;
        }
    }

    boolean isSyntheticEvent(MotionEvent ev) {
        return inSyntheticDispatch || (ev != null && ev.getDeviceId() == SYNTHETIC_DEVICE_ID);
    }

    private void send(JSONObject o) {
        try {
            bridge.command(o.toString());
        } catch (Throwable t) {
            Log.w(TAG, "command failed: " + t.getMessage());
        }
    }

    /** Normalized [0..1] window safe rect per mobile_hud.rs:556-562. */
    void reportSafeAreaNormalized(float x, float y, float w, float h) {
        if (w <= 0f || h <= 0f) return;
        if (Math.abs(x - lastSafeX) < 1e-4f && Math.abs(y - lastSafeY) < 1e-4f
                && Math.abs(w - lastSafeW) < 1e-4f && Math.abs(h - lastSafeH) < 1e-4f) {
            return;
        }
        lastSafeX = x; lastSafeY = y; lastSafeW = w; lastSafeH = h;
        try {
            JSONObject o = new JSONObject();
            o.put("c", "safe");
            o.put("x", x);
            o.put("y", y);
            o.put("w", w);
            o.put("h", h);
            send(o);
        } catch (Throwable ignored) {}
    }

    /** Camera pan in dp/CSS px (mobile_hud.rs:578 multiplies by scale_factor/zoom). */
    void panDp(float dxDp, float dyDp) {
        if (Math.abs(dxDp) < 0.05f && Math.abs(dyDp) < 0.05f) return;
        try {
            JSONObject o = new JSONObject();
            o.put("c", "pan");
            o.put("dx", dxDp);
            o.put("dy", dyDp);
            send(o);
        } catch (Throwable ignored) {}
    }

    void simple(String c) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", c);
            send(o);
        } catch (Throwable ignored) {}
    }

    void deselect() { simple("deselect"); }
    void confirm() { simple("confirm"); }
    void cancelAim() { simple("cancelAim"); }
    void centerBase() { simple("base"); }
    void jumpEvent() { simple("event"); }

    void order(String orderName, boolean lock) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "order");
            o.put("order", orderName);
            if (lock) o.put("lock", true);
            send(o);
        } catch (Throwable ignored) {}
    }

    void buildingAction(String action) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "building");
            o.put("action", action);
            send(o);
        } catch (Throwable ignored) {}
    }

    void groupSelect(int n, boolean center) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "group");
            o.put("n", n);
            if (center) o.put("center", true);
            send(o);
        } catch (Throwable ignored) {}
    }

    void groupAssign(int n) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "group");
            o.put("n", n);
            o.put("assign", true);
            send(o);
        } catch (Throwable ignored) {}
    }

    void groupAdd(int n) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "group");
            o.put("n", n);
            o.put("add", true);
            send(o);
        } catch (Throwable ignored) {}
    }

    void groupClear(int n) {
        try {
            JSONObject o = new JSONObject();
            o.put("c", "group");
            o.put("n", n);
            o.put("clear", true);
            send(o);
        } catch (Throwable ignored) {}
    }

    void selectType(String unitId) {
        if (unitId == null || unitId.isEmpty()) return;
        try {
            JSONObject o = new JSONObject();
            o.put("c", "selectType");
            o.put("id", unitId);
            send(o);
        } catch (Throwable ignored) {}
    }

    void selectAllType(String unitId) {
        if (unitId == null || unitId.isEmpty()) return;
        try {
            JSONObject o = new JSONObject();
            o.put("c", "selectAllType");
            o.put("id", unitId);
            send(o);
        } catch (Throwable ignored) {}
    }

    // --- Safe Synthetic SOURCE_MOUSE Injection (Zero Recursion) ---

    void dispatchMouseTouch(int action, float x, float y, long downTime, long eventTime, int buttonState) {
        MotionEvent.PointerProperties[] props = new MotionEvent.PointerProperties[1];
        props[0] = new MotionEvent.PointerProperties();
        props[0].id = 0;
        props[0].toolType = MotionEvent.TOOL_TYPE_MOUSE;

        MotionEvent.PointerCoords[] coords = new MotionEvent.PointerCoords[1];
        coords[0] = new MotionEvent.PointerCoords();
        coords[0].x = x;
        coords[0].y = y;
        coords[0].pressure = (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) ? 0f : 1f;
        coords[0].size = 0f;

        MotionEvent ev = MotionEvent.obtain(
                downTime, eventTime, action, 1, props, coords,
                0, buttonState, 1f, 1f, SYNTHETIC_DEVICE_ID, 0,
                InputDevice.SOURCE_MOUSE, 0);
        if (ev == null) return;
        inSyntheticDispatch = true;
        try {
            activity.dispatchTouchEvent(ev);
        } catch (Throwable t) {
            Log.w(TAG, "synthetic mouse touch failed: " + t.getMessage());
        } finally {
            inSyntheticDispatch = false;
            ev.recycle();
        }
    }

    void dispatchMousePrimaryClick(float x, float y) {
        long now = SystemClock.uptimeMillis();
        dispatchMouseTouch(MotionEvent.ACTION_DOWN, x, y, now, now, MotionEvent.BUTTON_PRIMARY);
        dispatchMouseTouch(MotionEvent.ACTION_UP, x, y, now, now + 12L, 0);
    }

    /** Zero-drift snap back to exact 1.0x via camera.rs:1965 middle_press_view_reset. */
    void dispatchMouseMiddleReset(float x, float y) {
        long now = SystemClock.uptimeMillis();
        dispatchMouseTouch(MotionEvent.ACTION_DOWN, x, y, now, now, MotionEvent.BUTTON_TERTIARY);
        dispatchMouseTouch(MotionEvent.ACTION_UP, x, y, now, now + 12L, 0);
    }

    /** Live building/SW aim drag without clicking (android_mouse.rs HOVER_MOVE -> CursorMoved, held=0). */
    void dispatchMouseHover(float x, float y) {
        long now = SystemClock.uptimeMillis();
        MotionEvent.PointerProperties[] props = new MotionEvent.PointerProperties[1];
        props[0] = new MotionEvent.PointerProperties();
        props[0].id = 0;
        props[0].toolType = MotionEvent.TOOL_TYPE_MOUSE;

        MotionEvent.PointerCoords[] coords = new MotionEvent.PointerCoords[1];
        coords[0] = new MotionEvent.PointerCoords();
        coords[0].x = x;
        coords[0].y = y;

        MotionEvent ev = MotionEvent.obtain(
                now, now, MotionEvent.ACTION_HOVER_MOVE, 1, props, coords,
                0, 0, 1f, 1f, SYNTHETIC_DEVICE_ID, 0,
                InputDevice.SOURCE_MOUSE, 0);
        if (ev == null) return;
        inSyntheticDispatch = true;
        try {
            activity.dispatchGenericMotionEvent(ev);
        } catch (Throwable t) {
            Log.w(TAG, "synthetic mouse hover failed: " + t.getMessage());
        } finally {
            inSyntheticDispatch = false;
            ev.recycle();
        }
    }

    /** Exact zoom jump: vscroll = 4.0 * log2(toZoom / fromZoom) anchored at (x, y). */
    void dispatchMouseWheel(float x, float y, float vscroll) {
        if (Math.abs(vscroll) < 1e-4f) return;
        long now = SystemClock.uptimeMillis();
        MotionEvent.PointerProperties[] props = new MotionEvent.PointerProperties[1];
        props[0] = new MotionEvent.PointerProperties();
        props[0].id = 0;
        props[0].toolType = MotionEvent.TOOL_TYPE_MOUSE;

        MotionEvent.PointerCoords[] coords = new MotionEvent.PointerCoords[1];
        coords[0] = new MotionEvent.PointerCoords();
        coords[0].x = x;
        coords[0].y = y;
        coords[0].setAxisValue(MotionEvent.AXIS_VSCROLL, vscroll);

        MotionEvent ev = MotionEvent.obtain(
                now, now, MotionEvent.ACTION_SCROLL, 1, props, coords,
                0, 0, 1f, 1f, SYNTHETIC_DEVICE_ID, 0,
                InputDevice.SOURCE_MOUSE, 0);
        if (ev == null) return;
        inSyntheticDispatch = true;
        try {
            activity.dispatchGenericMotionEvent(ev);
        } catch (Throwable t) {
            Log.w(TAG, "synthetic mouse wheel failed: " + t.getMessage());
        } finally {
            inSyntheticDispatch = false;
            ev.recycle();
        }
    }
}
