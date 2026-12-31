package com.y700.ra2hud;

import android.graphics.Bitmap;
import android.graphics.RectF;
import org.json.JSONArray;
import org.json.JSONObject;
import org.vera20k.GameHudBridge;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Lightweight parsed snapshot of VERA 20K GameHudBridge.state() JSON
 * plus cached unit portrait Bitmaps from bridge.picture("unit:" + id).
 */
final class HudState {
    static final class SelItem {
        final String id;
        final String name;
        final int count;
        final boolean building;
        final boolean mine;
        final boolean deploy;
        final boolean factory;

        SelItem(String id, String name, int count, boolean building, boolean mine, boolean deploy, boolean factory) {
            this.id = id;
            this.name = name;
            this.count = count;
            this.building = building;
            this.mine = mine;
            this.deploy = deploy;
            this.factory = factory;
        }
    }

    boolean valid;
    boolean menu = true;
    boolean replay;
    boolean observer;
    boolean planning;
    String side = "";
    String orderLock = "";
    String aim;

    final RectF columnRect = new RectF();
    final RectF aimRect = new RectF();
    final RectF fieldRect = new RectF();
    boolean hasColumn;
    boolean hasAimAt;

    final int[] groupCounts = new int[9]; // 0-indexed -> groups 1..9
    final List<SelItem> selection = new ArrayList<>();

    boolean hasOwnUnits;
    boolean hasOwnBuilding;
    boolean hasOwnSelection;
    boolean hasDeployable;
    int distinctOwnUnitTypes;
    String firstOwnUnitId = "";

    private String lastRaw = "";
    private final Map<String, Bitmap> picCache = new HashMap<>();

    boolean updateFrom(String raw) {
        if (raw == null || raw.isEmpty()) return false;
        if (raw.equals(lastRaw)) return false;
        lastRaw = raw;
        try {
            JSONObject o = new JSONObject(raw);
            valid = true;
            menu = o.optBoolean("menu", true);
            replay = o.optBoolean("replay", false);
            observer = o.optBoolean("observer", false);
            planning = o.optBoolean("planning", false);
            side = o.optString("side", "");
            orderLock = o.optString("orderLock", "");
            aim = o.isNull("aim") ? null : o.optString("aim", null);
            if (aim != null && aim.isEmpty()) aim = null;

            hasColumn = false;
            JSONArray col = o.optJSONArray("column");
            if (col != null && col.length() >= 4) {
                float x = (float) col.optDouble(0, 0);
                float y = (float) col.optDouble(1, 0);
                float w = (float) col.optDouble(2, 0);
                float h = (float) col.optDouble(3, 0);
                if (w > 1e-4f && h > 1e-4f) {
                    columnRect.set(x, y, x + w, y + h);
                    hasColumn = true;
                }
            }

            hasAimAt = false;
            fieldRect.setEmpty();
            JSONObject at = o.optJSONObject("aimAt");
            if (at != null) {
                float ax = (float) at.optDouble("x", 0);
                float ay = (float) at.optDouble("y", 0);
                float aw = (float) at.optDouble("w", 0);
                float ah = (float) at.optDouble("h", 0);
                aimRect.set(ax, ay, ax + aw, ay + ah);
                float fx = (float) at.optDouble("fieldX", 0);
                float fy = (float) at.optDouble("fieldY", 0);
                float fw = (float) at.optDouble("fieldW", 0);
                float fh = (float) at.optDouble("fieldH", 0);
                if (fw > 1e-4f && fh > 1e-4f) fieldRect.set(fx, fy, fx + fw, fy + fh);
                hasAimAt = true;
            }

            for (int i = 0; i < 9; i++) groupCounts[i] = 0;
            JSONArray grp = o.optJSONArray("groups");
            if (grp != null) {
                int n = Math.min(9, grp.length());
                for (int i = 0; i < n; i++) groupCounts[i] = Math.max(0, grp.optInt(i, 0));
            }

            selection.clear();
            hasOwnUnits = false;
            hasOwnBuilding = false;
            hasDeployable = false;
            distinctOwnUnitTypes = 0;
            firstOwnUnitId = "";

            JSONArray sel = o.optJSONArray("selection");
            if (sel != null) {
                for (int i = 0; i < sel.length(); i++) {
                    JSONObject it = sel.optJSONObject(i);
                    if (it == null) continue;
                    SelItem s = new SelItem(
                            it.optString("id", ""),
                            it.optString("name", ""),
                            it.optInt("count", 1),
                            it.optBoolean("building", false),
                            it.optBoolean("mine", false),
                            it.optBoolean("deploy", false),
                            it.optBoolean("factory", false)
                    );
                    selection.add(s);
                    if (s.mine) {
                        if (s.building) {
                            hasOwnBuilding = true;
                        } else {
                            hasOwnUnits = true;
                            distinctOwnUnitTypes++;
                            if (firstOwnUnitId.isEmpty()) firstOwnUnitId = s.id;
                        }
                        if (s.deploy) hasDeployable = true;
                    }
                }
            }
            hasOwnSelection = hasOwnUnits || hasOwnBuilding;
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    boolean inLiveGame() {
        return valid && !menu;
    }

    boolean hasAim() {
        return aim != null;
    }

    /** Convert columnRect to pixel space (handles both normalized [0..1] and raw pixel formats). */
    void resolveColumnPx(int viewWidth, int viewHeight, RectF out) {
        if (!hasColumn) { out.setEmpty(); return; }
        if (columnRect.right <= 1.05f && columnRect.bottom <= 1.05f) {
            out.set(columnRect.left * viewWidth, columnRect.top * viewHeight,
                    columnRect.right * viewWidth, columnRect.bottom * viewHeight);
        } else {
            out.set(columnRect);
        }
    }

    /** Right boundary of the tactical playfield (avoids Rust's right HD sidebar). */
    float playfieldRight(int viewWidth, int viewHeight) {
        if (hasColumn) {
            RectF col = new RectF();
            resolveColumnPx(viewWidth, viewHeight, col);
            if (col.left > viewWidth * 0.45f) return col.left;
        }
        if (hasAimAt && fieldRect.width() > 0.01f) {
            float r = (fieldRect.right <= 1.05f) ? fieldRect.right * viewWidth : fieldRect.right;
            if (r > viewWidth * 0.45f) return r;
        }
        return viewWidth;
    }

    boolean isInSidebar(float x, float y, int viewWidth, int viewHeight) {
        if (!hasColumn) return false;
        RectF col = new RectF();
        resolveColumnPx(viewWidth, viewHeight, col);
        return col.contains(x, y);
    }

    Bitmap getUnitBitmap(GameHudBridge bridge, String unitId) {
        if (unitId == null || unitId.isEmpty()) return null;
        if (picCache.containsKey(unitId)) return picCache.get(unitId);
        try {
            int[] arr = bridge.picture("unit:" + unitId);
            if (arr == null || arr.length < 2) return null;
            int w = arr[0], h = arr[1];
            if (w <= 0 || h <= 0 || arr.length < 2 + w * h) return null;
            Bitmap bmp = Bitmap.createBitmap(arr, 2, w, w, h, Bitmap.Config.ARGB_8888);
            if (picCache.size() >= 64) picCache.clear();
            picCache.put(unitId, bmp);
            return bmp;
        } catch (Throwable ignored) {
            return null;
        }
    }
}
