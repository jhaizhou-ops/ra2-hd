package com.y700.ra2hud;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.DashPathEffect;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.os.Build;
import android.os.SystemClock;
import android.util.Log;
import android.view.Choreographer;
import android.view.HapticFeedbackConstants;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowInsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Lenovo Legion Y700 (8.8" 2560x1600 16:10) v3 Final — Scheme B Aviation Clear-Frost White HUD.
 *
 * Core highlights:
 * - Zero dark/heavy blocks, zero color blobs: ultra-transparent pure-white clear frost + crisp
 *   pure-white wireframes + subtle contrast shadows across bright desert & pitch-black fog.
 * - Independent left dual circular buttons (inset to left thumbstick golden zone, zero edge
 *   semicircles): [×] 88dp @(152dp, 72.6%) & [队/SQD] 64dp @(152dp, 58.0%); ultra-transparent idle,
 *   solidifies on press; [×] auto-fades to 14% & ignores clicks while [队] fan is open.
 * - Slim 360-deg concentric group annular fan (rIn=gR+9dp, thick=36dp, 5-deg gap):
 *   <=2 groups -> fixed 12/3/6 o'clock (01, 02, +); >=3 groups -> full 360-deg even division from
 *   12 o'clock CW with wrap-safe cyclic angle math; outer pale-crimson dashed disband arc ONLY for
 *   populated groups.
 * - Ultra-light top-left right-angle zoom strip (22dp collapsed / 254x26dp expanded, 4.5s timeout).
 * - Hollow pure-white rectangular confirm frame (92x34dp, zero fill) + hollow deploy frame (64x30dp).
 * - 260ms pure-white 4-sector annular radial wheel (rIn=28dp, rOut=84dp, 5-deg gap).
 * - In-game layout editor: free X/Y drag + +-14dp centerline magnetic snap + diameter / ring
 *   thickness / idle opacity sliders + SharedPreferences("y700_hud_prefs", prefs_ver=3) migration.
 * - Strictly zero pixels drawn over VERA's native right 2x HD sidebar (x >= column.left).
 */
final class Y700HudView extends View implements Choreographer.FrameCallback {
    private static final String TAG = "Y700Hud";
    private static final String PREFS_NAME = "y700_hud_prefs";
    private static final int PREFS_VER = 3;

    // v3 Golden Defaults (1208x755dp reference -> left thumbstick golden zone)
    private static final float DEF_CANCEL_X_DP = 152f;
    private static final float DEF_CANCEL_Y_FRAC = 0.726f;
    private static final float DEF_CANCEL_D_DP = 88f;
    private static final float DEF_CANCEL_IDLE_OP = 0.36f;

    private static final float DEF_GROUP_X_DP = 152f;
    private static final float DEF_GROUP_Y_FRAC = 0.580f;
    private static final float DEF_GROUP_D_DP = 64f;
    private static final float DEF_GROUP_IDLE_OP = 0.36f;
    private static final float DEF_GROUP_RING_THICK_DP = 36f;

    // Editor bounds
    private static final float MIN_D_DP = 48f, MAX_D_DP = 116f;
    private static final float MIN_RING_THICK_DP = 26f, MAX_RING_THICK_DP = 58f;
    private static final float MIN_IDLE_OP = 0.15f, MAX_IDLE_OP = 0.85f;
    private static final float SNAP_CENTERLINE_DP = 14f;

    // Gesture & timing constants
    private static final long HOLD_RADIAL_MS = 260L;
    private static final long HOLD_FEEDBACK_DELAY_MS = 110L;
    private static final long INFANT_BOX_GRACE_MS = 100L;
    private static final long TWO_FINGER_TAP_MS = 260L;
    private static final long DOUBLE_TAP_MS = 320L;
    private static final long GROUP_OVERWRITE_HOLD_MS = 420L;
    private static final long ZOOM_AUTO_COLLAPSE_MS = 4500L;
    private static final long STATE_POLL_INTERVAL_MS = 32L;

    private static final float[] ZOOM_LEVELS = {0.75f, 1.0f, 1.25f};
    private static final String[] ZOOM_LABELS = {"0.75×", "1.0×", "1.25×"};
    private static final String[] ZOOM_SHORT  = {"0.75", "1.0", "1.25"};

    private final VeraBridgeClient client;
    private final GlassStyle ui;
    private final HudState state = new HudState();
    private final SharedPreferences prefs;

    // Customizable v3 layout parameters (persisted in y700_hud_prefs, prefs_ver=3)
    private float cancelXDp = DEF_CANCEL_X_DP, cancelYFrac = DEF_CANCEL_Y_FRAC;
    private float cancelDDp = DEF_CANCEL_D_DP, cancelIdleOp = DEF_CANCEL_IDLE_OP;
    private float groupXDp = DEF_GROUP_X_DP, groupYFrac = DEF_GROUP_Y_FRAC;
    private float groupDDp = DEF_GROUP_D_DP, groupIdleOp = DEF_GROUP_IDLE_OP;
    private float groupRingThickDp = DEF_GROUP_RING_THICK_DP;

    // Pre-edit snapshot for clean rollback on Cancel
    private float snapCancelX, snapCancelY, snapCancelD, snapCancelOp;
    private float snapGroupX, snapGroupY, snapGroupD, snapGroupOp, snapRingThick;

    // Live Layout Editor state
    private boolean editMode = false;
    private int editTarget = 0;         // 0 = Cancel [×], 1 = Group [队]
    private int editDragKind = 0;       // 0=none, 1=dragCancel, 2=dragGroup, 10=diam, 11=ringThick, 12=idleOp
    private int editPointerId = -1;
    private float editDragOffX = 0f, editDragOffY = 0f;
    private boolean snapGuideActive = false;
    private float snapGuideX = 0f;

    // Display cutout safe insets
    private int insetL = 0, insetT = 0, insetR = 0, insetB = 0;

    // Lifecycle & frame loop
    private boolean foreground = true;
    private boolean attached = false;
    private boolean frameScheduled = false;
    private long lastFrameNs = 0L;
    private long lastStatePollMs = 0L;

    // Smooth animation scalars [0..1]
    private float deployAlpha = 0f;
    private float zoomExpandAnim = 0f;
    private float groupFanAnim = 0f;
    private float radialAnim = 0f;

    // Zoom control state
    private int zoomIndex = 1;           // 0=0.75x, 1=1.0x, 2=1.25x
    private boolean zoomExpanded = false;
    private boolean zoomDragging = false;
    private float zoomKnobNorm = 0.5f;   // 0..1 visual knob track position
    private long zoomLastInteractMs = 0L;

    // Group fan descriptor & state
    private static final class FanItem {
        final int slot;        // 1..9
        final boolean isAdd;   // true for "+" slot
        final String label;    // "01", "02", ... or "+"
        final float centerDeg; // -90 = 12 o'clock, 0 = 3 o'clock, +90 = 6 o'clock, 180 = 9 o'clock
        final float stepDeg;   // raw angular width
        FanItem(int slot, boolean isAdd, String label, float centerDeg, float stepDeg) {
            this.slot = slot;
            this.isAdd = isAdd;
            this.label = label;
            this.centerDeg = centerDeg;
            this.stepDeg = stepDeg;
        }
    }

    private final List<FanItem> fanItems = new ArrayList<>();
    private boolean groupFanOpen = false;
    private int groupFanPointerId = -1;
    private float groupFanCurX = 0f, groupFanCurY = 0f;
    private int groupFanHoverIdx = -1;
    private int groupFanHoverSlot = 0;
    private boolean groupFanHoverIsAdd = false;
    private boolean groupFanDisbandArmed = false;
    private boolean groupFanOverwriteArmed = false;
    private long groupFanHoverSinceMs = 0L;
    private int lastSelectedGroup = 0;
    private long lastSelectedGroupMs = 0L;

    // Gesture state machine
    private enum Mode {
        IDLE, PENDING_1, BOX_DRAG, AIM_DRAG, RADIAL_HOLD,
        TWO_FINGER, WAIT_ALL_UP, WIDGET_TAP, WIDGET_ZOOM, WIDGET_GROUP_FAN
    }

    private Mode mode = Mode.IDLE;
    private int p0Id = -1, p1Id = -1;
    private float p0StartX, p0StartY, p0CurX, p0CurY;
    private float p1CurX, p1CurY;
    private long p0DownMs = 0L;
    private float boxMaxDist = 0f;

    // Two-finger pan + inertia
    private float twoMidX, twoMidY;
    private float twoTravel = 0f;
    private long twoStartMs = 0L;
    private boolean twoMoved = false;
    private boolean twoTapPending = false;
    private float panVelDpX = 0f, panVelDpY = 0f;
    private long lastPanSampleMs = 0L;
    private boolean hasPanVel = false;

    // Double-tap detector (select-all-type)
    private long lastTapMs = 0L;
    private float lastTapX = 0f, lastTapY = 0f;

    // 260ms radial wheel state
    private enum RadialContext { NONE, UNITS, BUILDING, GLOBAL }
    private RadialContext radialCtx = RadialContext.NONE;
    private float radialCx, radialCy;
    private float radialHoldWorldX, radialHoldWorldY;
    private int radialSector = -1;

    // Active widget capture (1=cancelCircle, 2=deploy, 3=aimOk, 5=base, 6=alert, 7=edit, 8=collapseZoom, 100+i=filter)
    private int capturedWidget = 0;
    private boolean widgetTapInside = false;

    // Micro ripples
    private static final class Ripple {
        float x, y, age, dur;
        int rgb;
    }
    private final List<Ripple> ripples = new ArrayList<>();

    // Computed layout geometry (refreshed in computeLayout)
    private float cancelCx, cancelCy, cancelR;
    private float groupCx, groupCy, groupR;

    private final RectF zoomCollapsedRect = new RectF();
    private final RectF zoomBarRect = new RectF();
    private final RectF zoomTrackRect = new RectF();
    private final RectF zoomBaseRect = new RectF();
    private final RectF zoomAlertRect = new RectF();
    private final RectF zoomEditRect = new RectF();
    private final RectF zoomCollapseRect = new RectF();

    private final RectF deployBadgeRect = new RectF();
    private final RectF aimOkRect = new RectF();
    private final List<RectF> filterRects = new ArrayList<>();
    private final List<HudState.SelItem> filterItems = new ArrayList<>();
    private final RectF tmpRect = new RectF();

    // Layout Editor panel geometry
    private final RectF editPanelRect = new RectF();
    private final RectF editTabCancelRect = new RectF();
    private final RectF editTabGroupRect = new RectF();
    private final RectF[] editSliderRowRects = {new RectF(), new RectF(), new RectF()};
    private final RectF[] editSliderTrackRects = {new RectF(), new RectF(), new RectF()};
    private final RectF editBtnSaveRect = new RectF();
    private final RectF editBtnResetRect = new RectF();
    private final RectF editBtnCancelRect = new RectF();

    // Reusable drawing paints (zero per-frame alloc)
    private final Paint boxFillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint boxStrokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dashGuidePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dashSelectPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint linePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint trackPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint bmpPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);

    Y700HudView(Context ctx, VeraBridgeClient client) {
        super(ctx);
        this.client = client;
        this.ui = new GlassStyle(ctx.getResources().getDisplayMetrics().density);
        this.prefs = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        loadLayoutPrefs();

        setWillNotDraw(false);
        setClickable(false);
        setFocusable(false);

        boxFillPaint.setStyle(Paint.Style.FILL);
        boxFillPaint.setColor(0x18FFFFFF);

        boxStrokePaint.setStyle(Paint.Style.STROKE);
        boxStrokePaint.setStrokeWidth(ui.dp(1.2f));
        boxStrokePaint.setColor(0xD8FFFFFF);

        dashGuidePaint.setStyle(Paint.Style.STROKE);
        dashGuidePaint.setStrokeWidth(ui.dp(1.2f));
        dashGuidePaint.setColor(0xE0C8F6FF);
        dashGuidePaint.setPathEffect(new DashPathEffect(new float[]{ui.dp(6f), ui.dp(4f)}, 0f));

        dashSelectPaint.setStyle(Paint.Style.STROKE);
        dashSelectPaint.setStrokeWidth(ui.dp(1.4f));
        dashSelectPaint.setColor(0xE8FFFFFF);
        dashSelectPaint.setPathEffect(new DashPathEffect(new float[]{ui.dp(5f), ui.dp(4f)}, 0f));

        linePaint.setStyle(Paint.Style.STROKE);
        linePaint.setStrokeCap(Paint.Cap.SQUARE);

        trackPaint.setStyle(Paint.Style.STROKE);
        trackPaint.setStrokeCap(Paint.Cap.SQUARE);

        setOnApplyWindowInsetsListener((v, insets) -> {
            updateInsets(insets);
            return insets;
        });
    }

    // --- SharedPreferences v3 Migration & Persistence ---

    private void loadLayoutPrefs() {
        try {
            int ver = prefs.getInt("prefs_ver", 0);
            if (ver < PREFS_VER) {
                Log.i(TAG, "Migrating y700_hud_prefs from ver=" + ver + " to v" + PREFS_VER + " defaults");
                prefs.edit().clear().apply();
                resetLayoutDefaults();
                saveLayoutPrefs();
                return;
            }
            cancelXDp = clamp(prefs.getFloat("cancel_x_dp", DEF_CANCEL_X_DP), 40f, 960f);
            cancelYFrac = clamp(prefs.getFloat("cancel_y", DEF_CANCEL_Y_FRAC), 0.12f, 0.90f);
            cancelDDp = clamp(prefs.getFloat("cancel_d", DEF_CANCEL_D_DP), MIN_D_DP, MAX_D_DP);
            cancelIdleOp = clamp(prefs.getFloat("cancel_idle_op", DEF_CANCEL_IDLE_OP), MIN_IDLE_OP, MAX_IDLE_OP);

            groupXDp = clamp(prefs.getFloat("group_x_dp", DEF_GROUP_X_DP), 40f, 960f);
            groupYFrac = clamp(prefs.getFloat("group_y", DEF_GROUP_Y_FRAC), 0.12f, 0.90f);
            groupDDp = clamp(prefs.getFloat("group_d", DEF_GROUP_D_DP), MIN_D_DP, MAX_D_DP);
            groupIdleOp = clamp(prefs.getFloat("group_idle_op", DEF_GROUP_IDLE_OP), MIN_IDLE_OP, MAX_IDLE_OP);
            groupRingThickDp = clamp(prefs.getFloat("group_ring_thick", DEF_GROUP_RING_THICK_DP),
                    MIN_RING_THICK_DP, MAX_RING_THICK_DP);
        } catch (Throwable t) {
            Log.w(TAG, "Failed to load layout prefs, using v3 defaults: " + t.getMessage());
            resetLayoutDefaults();
        }
    }

    private void saveLayoutPrefs() {
        prefs.edit()
                .putInt("prefs_ver", PREFS_VER)
                .putFloat("cancel_x_dp", cancelXDp)
                .putFloat("cancel_y", cancelYFrac)
                .putFloat("cancel_d", cancelDDp)
                .putFloat("cancel_idle_op", cancelIdleOp)
                .putFloat("group_x_dp", groupXDp)
                .putFloat("group_y", groupYFrac)
                .putFloat("group_d", groupDDp)
                .putFloat("group_idle_op", groupIdleOp)
                .putFloat("group_ring_thick", groupRingThickDp)
                .apply();
        Log.i(TAG, String.format(
                "v3 layout saved: cancel=(x=%.0fdp,y=%.3f,d=%.0fdp,op=%.0f%%) group=(x=%.0fdp,y=%.3f,d=%.0fdp,ring=%.0fdp,op=%.0f%%)",
                cancelXDp, cancelYFrac, cancelDDp, cancelIdleOp * 100f,
                groupXDp, groupYFrac, groupDDp, groupRingThickDp, groupIdleOp * 100f));
    }

    private void resetLayoutDefaults() {
        cancelXDp = DEF_CANCEL_X_DP;
        cancelYFrac = DEF_CANCEL_Y_FRAC;
        cancelDDp = DEF_CANCEL_D_DP;
        cancelIdleOp = DEF_CANCEL_IDLE_OP;

        groupXDp = DEF_GROUP_X_DP;
        groupYFrac = DEF_GROUP_Y_FRAC;
        groupDDp = DEF_GROUP_D_DP;
        groupIdleOp = DEF_GROUP_IDLE_OP;
        groupRingThickDp = DEF_GROUP_RING_THICK_DP;
    }

    private void enterEditMode() {
        snapCancelX = cancelXDp; snapCancelY = cancelYFrac; snapCancelD = cancelDDp; snapCancelOp = cancelIdleOp;
        snapGroupX = groupXDp; snapGroupY = groupYFrac; snapGroupD = groupDDp; snapGroupOp = groupIdleOp;
        snapRingThick = groupRingThickDp;

        editMode = true;
        editTarget = 0;
        editDragKind = 0;
        editPointerId = -1;
        snapGuideActive = false;
        zoomExpanded = false;
        zoomDragging = false;
        resetAllGestures(true);
        haptic(HapticFeedbackConstants.LONG_PRESS);
        invalidate();
    }

    private void exitEditMode(boolean commit) {
        if (commit) {
            saveLayoutPrefs();
            updateGestureExclusion();
            haptic(HapticFeedbackConstants.CONFIRM);
        } else {
            cancelXDp = snapCancelX; cancelYFrac = snapCancelY; cancelDDp = snapCancelD; cancelIdleOp = snapCancelOp;
            groupXDp = snapGroupX; groupYFrac = snapGroupY; groupDDp = snapGroupD; groupIdleOp = snapGroupOp;
            groupRingThickDp = snapRingThick;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        }
        editMode = false;
        editDragKind = 0;
        editPointerId = -1;
        snapGuideActive = false;
        invalidate();
    }

    // --- Insets, Safe Area & Gesture Exclusion ---

    private void updateInsets(WindowInsets insets) {
        if (insets == null) return;
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Insets cut = insets.getInsets(WindowInsets.Type.displayCutout());
            insetL = cut.left;
            insetT = cut.top;
            insetR = cut.right;
            insetB = cut.bottom;
        } else if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
            insetL = insets.getDisplayCutout().getSafeInsetLeft();
            insetT = insets.getDisplayCutout().getSafeInsetTop();
            insetR = insets.getDisplayCutout().getSafeInsetRight();
            insetB = insets.getDisplayCutout().getSafeInsetBottom();
        }
        reportSafeAreaIfReady();
    }

    private void reportSafeAreaIfReady() {
        int w = getWidth(), h = getHeight();
        if (w <= 0 || h <= 0 || !state.inLiveGame()) return;
        // Keep right VERA 2x HD sidebar 100% flush (insetR == 0 on Y700)
        float x = insetL / (float) w;
        float y = insetT / (float) h;
        float sw = Math.max(1, w - insetL - insetR) / (float) w;
        float sh = Math.max(1, h - insetT - insetB) / (float) h;
        client.reportSafeAreaNormalized(x, y, sw, sh);
    }

    private void updateGestureExclusion() {
        if (Build.VERSION.SDK_INT < 29) return;
        int w = getWidth(), h = getHeight();
        if (w <= 0 || h <= 0) return;
        computeLayout();
        // Only register left-edge exclusion if user drags a circle close to x=0 (<44dp)
        float edgeThreshold = ui.dp(44f);
        float minTop = Float.MAX_VALUE, maxBot = -Float.MAX_VALUE;
        int maxStrip = 0;
        if (cancelCx - cancelR < edgeThreshold) {
            minTop = Math.min(minTop, cancelCy - cancelR);
            maxBot = Math.max(maxBot, cancelCy + cancelR);
            maxStrip = Math.max(maxStrip, Math.round(cancelCx + cancelR));
        }
        if (groupCx - groupR < edgeThreshold) {
            minTop = Math.min(minTop, groupCy - groupR);
            maxBot = Math.max(maxBot, groupCy + groupR);
            maxStrip = Math.max(maxStrip, Math.round(groupCx + groupR));
        }
        if (minTop >= maxBot) {
            // Default inset circular layout does not touch left system back-gesture edge -> zero redundant exclusion!
            setSystemGestureExclusionRects(Collections.emptyList());
            return;
        }
        int strip = Math.min(Math.round(ui.dp(120f)), Math.max(Math.round(ui.dp(44f)), maxStrip));
        int maxSpan = Math.min(h, Math.round(ui.dp(200f)));
        int span = Math.min(maxSpan, Math.max(Math.round(ui.dp(64f)), Math.round(maxBot - minTop)));
        int center = Math.round((minTop + maxBot) * 0.5f);
        int top = Math.max(0, Math.min(h - span, center - span / 2));
        setSystemGestureExclusionRects(Collections.singletonList(new Rect(0, top, strip, top + span)));
    }

    // --- Lifecycle ---

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        attached = true;
        requestApplyInsets();
        syncChoreographer();
    }

    @Override
    protected void onDetachedFromWindow() {
        attached = false;
        stopChoreographer();
        resetAllGestures(false);
        super.onDetachedFromWindow();
    }

    @Override
    public void onWindowFocusChanged(boolean hasWindowFocus) {
        super.onWindowFocusChanged(hasWindowFocus);
        if (!hasWindowFocus) {
            resetAllGestures(true);
            editDragKind = 0;
            editPointerId = -1;
            snapGuideActive = false;
            invalidate();
        }
    }

    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        super.onLayout(changed, left, top, right, bottom);
        updateGestureExclusion();
        reportSafeAreaIfReady();
    }

    void setHudForeground(boolean fg) {
        foreground = fg;
        if (!fg) {
            resetAllGestures(false);
            stopChoreographer();
        } else {
            syncChoreographer();
        }
    }

    private void syncChoreographer() {
        if (attached && foreground && !frameScheduled) {
            frameScheduled = true;
            lastFrameNs = System.nanoTime();
            Choreographer.getInstance().postFrameCallback(this);
        }
    }

    private void stopChoreographer() {
        if (frameScheduled) {
            frameScheduled = false;
            Choreographer.getInstance().removeFrameCallback(this);
        }
    }

    // --- 60Hz Choreographer Loop ---

    @Override
    public void doFrame(long frameTimeNanos) {
        frameScheduled = false;
        if (!attached || !foreground) return;

        float dt = (lastFrameNs > 0L) ? Math.min(0.05f, (frameTimeNanos - lastFrameNs) * 1e-9f) : 0.016f;
        lastFrameNs = frameTimeNanos;
        long nowMs = SystemClock.uptimeMillis();

        boolean dirty = false;

        if (nowMs - lastStatePollMs >= STATE_POLL_INTERVAL_MS) {
            lastStatePollMs = nowMs;
            String raw = client.pollStateRaw();
            if (state.updateFrom(raw)) {
                dirty = true;
                if (state.inLiveGame()) {
                    reportSafeAreaIfReady();
                } else {
                    if (editMode) exitEditMode(false);
                    resetAllGestures(false);
                    zoomExpanded = false;
                }
            }
        }

        if (state.inLiveGame()) {
            // 1. Inertial camera pan (paused in editMode)
            if (!editMode) {
                float spd = (float) Math.hypot(panVelDpX, panVelDpY);
                if (spd >= 10f) {
                    float decay = (float) Math.exp(-6.2 * dt);
                    float factor = (1f - decay) / 6.2f;
                    client.panDp(panVelDpX * factor, panVelDpY * factor);
                    panVelDpX *= decay;
                    panVelDpY *= decay;
                    dirty = true;
                } else if (spd > 0f) {
                    panVelDpX = panVelDpY = 0f;
                }
            }

            // 2. 260ms hold -> pure-white 4-sector tactical radial wheel
            if (!editMode && mode == Mode.PENDING_1 && (nowMs - p0DownMs >= HOLD_RADIAL_MS)) {
                openRadialWheel(p0StartX, p0StartY);
                dirty = true;
            } else if (!editMode && mode == Mode.PENDING_1 && (nowMs - p0DownMs >= HOLD_FEEDBACK_DELAY_MS)) {
                dirty = true;
            }

            // 3. Group fan overwrite hold check (>420ms on populated group with units selected)
            if (!editMode && groupFanOpen && groupFanHoverSlot >= 1 && !groupFanHoverIsAdd
                    && !groupFanDisbandArmed && !groupFanOverwriteArmed
                    && state.groupCounts[groupFanHoverSlot - 1] > 0 && state.hasOwnUnits) {
                if (nowMs - groupFanHoverSinceMs >= GROUP_OVERWRITE_HOLD_MS) {
                    groupFanOverwriteArmed = true;
                    haptic(HapticFeedbackConstants.LONG_PRESS);
                    dirty = true;
                } else {
                    dirty = true;
                }
            }

            // 4. Auto-collapse top-left zoom bar after 4.5s of inactivity
            if (zoomExpanded && !zoomDragging && !editMode && (nowMs - zoomLastInteractMs >= ZOOM_AUTO_COLLAPSE_MS)) {
                zoomExpanded = false;
                dirty = true;
            }

            // 5. Smooth animation interpolation
            float deployTarget = (!editMode && state.hasDeployable && !state.hasAim() && !groupFanOpen) ? 1f : 0f;
            float zoomTarget = (!editMode && zoomExpanded) ? 1f : 0f;
            float fanTarget = (!editMode && groupFanOpen) ? 1f : 0f;
            float radTarget = (!editMode && mode == Mode.RADIAL_HOLD) ? 1f : 0f;

            if (stepAnim(deployAlpha, deployTarget, dt * 10f) != deployAlpha) {
                deployAlpha = stepAnim(deployAlpha, deployTarget, dt * 10f);
                dirty = true;
            }
            if (stepAnim(zoomExpandAnim, zoomTarget, dt * 11f) != zoomExpandAnim) {
                zoomExpandAnim = stepAnim(zoomExpandAnim, zoomTarget, dt * 11f);
                dirty = true;
            }
            if (stepAnim(groupFanAnim, fanTarget, dt * 13f) != groupFanAnim) {
                groupFanAnim = stepAnim(groupFanAnim, fanTarget, dt * 13f);
                dirty = true;
            }
            if (stepAnim(radialAnim, radTarget, dt * 13f) != radialAnim) {
                radialAnim = stepAnim(radialAnim, radTarget, dt * 13f);
                dirty = true;
            }

            if (!ripples.isEmpty()) {
                for (int i = ripples.size() - 1; i >= 0; i--) {
                    Ripple rp = ripples.get(i);
                    rp.age += dt;
                    if (rp.age >= rp.dur) ripples.remove(i);
                }
                dirty = true;
            }
        }

        if (dirty) invalidate();
        syncChoreographer();
    }

    private static float stepAnim(float cur, float target, float delta) {
        if (Math.abs(cur - target) <= delta) return target;
        return cur + (target > cur ? delta : -delta);
    }

    // --- Layout Geometry (Strictly Left of VERA's Right 2x HD Sidebar!) ---

    private void computeLayout() {
        int w = getWidth(), h = getHeight();
        if (w <= 0 || h <= 0) return;
        float pfRight = state.playfieldRight(w, h);

        // 1. Ultra-light top-left right-angle zoom strip
        float zx = insetL + ui.dp(14f);
        float zyCol = insetT + ui.dp(12f);
        zoomCollapsedRect.set(zx, zyCol, zx + ui.dp(56f), zyCol + ui.dp(22f));

        float zyExp = insetT + ui.dp(10f);
        float barW = Math.min(ui.dp(254f), Math.max(ui.dp(200f), pfRight - zx - ui.dp(10f)));
        float barH = ui.dp(26f);
        zoomBarRect.set(zx, zyExp, zx + barW, zyExp + barH);

        float colW = ui.dp(22f);
        float btnW = ui.dp(36f);
        float trackW = Math.max(ui.dp(76f), barW - btnW * 3f - colW);
        zoomTrackRect.set(zx, zyExp, zx + trackW, zyExp + barH);
        zoomBaseRect.set(zoomTrackRect.right, zyExp, zoomTrackRect.right + btnW, zyExp + barH);
        zoomAlertRect.set(zoomBaseRect.right, zyExp, zoomBaseRect.right + btnW, zyExp + barH);
        zoomEditRect.set(zoomAlertRect.right, zyExp, zoomAlertRect.right + btnW, zyExp + barH);
        zoomCollapseRect.set(zoomEditRect.right, zyExp, zoomBarRect.right, zyExp + barH);

        // 2. Independent left dual circular buttons (clamped strictly inside playfield)
        cancelR = ui.dp(cancelDDp) * 0.5f;
        float cMinX = insetL + cancelR + ui.dp(10f);
        float cMaxX = Math.max(cMinX, pfRight - cancelR - ui.dp(12f));
        float cMinY = insetT + cancelR + ui.dp(38f);
        float cMaxY = Math.max(cMinY, h - insetB - cancelR - ui.dp(10f));
        cancelCx = clamp(ui.dp(cancelXDp), cMinX, cMaxX);
        cancelCy = clamp(h * cancelYFrac, cMinY, cMaxY);

        groupR = ui.dp(groupDDp) * 0.5f;
        float gMinX = insetL + groupR + ui.dp(10f);
        float gMaxX = Math.max(gMinX, pfRight - groupR - ui.dp(12f));
        float gMinY = insetT + groupR + ui.dp(38f);
        float gMaxY = Math.max(gMinY, h - insetB - groupR - ui.dp(10f));
        groupCx = clamp(ui.dp(groupXDp), gMinX, gMaxX);
        groupCy = clamp(h * groupYFrac, gMinY, gMaxY);

        // 3. On-demand hollow pure-white [部署] frame (64x30dp, zero background fill)
        float depW = ui.dp(64f), depH = ui.dp(30f);
        float depX = clamp(cancelCx + cancelR + ui.dp(14f), insetL + ui.dp(12f),
                Math.max(insetL + ui.dp(12f), pfRight - depW - ui.dp(12f)));
        float depY = clamp(cancelCy - depH * 0.5f, insetT + ui.dp(48f),
                Math.max(insetT + ui.dp(48f), h - insetB - depH - ui.dp(12f)));
        deployBadgeRect.set(depX, depY, depX + depW, depY + depH);

        // 4. Low-profile hollow pure-white [✓] confirm frame (92x34dp, zero fill, strictly clamped!)
        aimOkRect.setEmpty();
        if (state.hasAim()) {
            float ax, ay;
            if (state.hasAimAt) {
                float rx = (state.aimRect.right <= 1.05f) ? state.aimRect.centerX() * w : state.aimRect.centerX();
                float ry = (state.aimRect.bottom <= 1.05f) ? state.aimRect.bottom * h : state.aimRect.bottom;
                ax = rx;
                ay = ry + ui.dp(14f);
            } else {
                ax = pfRight * 0.5f;
                ay = h * 0.72f;
            }
            float bw = ui.dp(68f), bh = ui.dp(26f);
            // Strictly clamped inside [12dp .. pfRight - 80dp] x [48dp .. height - 38dp]
            float minBx = insetL + ui.dp(12f);
            float maxBx = Math.max(minBx, pfRight - bw - ui.dp(12f));
            float minBy = insetT + ui.dp(48f);
            float maxBy = Math.max(minBy, h - insetB - bh - ui.dp(12f));
            float bx = clamp(ax - bw * 0.5f, minBx, maxBx);
            float by = clamp(ay, minBy, maxBy);
            aimOkRect.set(bx, by, bx + bw, by + bh);
        }

        // 5. Bottom-center ultra-light right-angle mixed-unit filter strip
        filterRects.clear();
        filterItems.clear();
        if (!editMode && state.distinctOwnUnitTypes >= 2 && !state.hasAim()) {
            for (HudState.SelItem s : state.selection) {
                if (s.mine && !s.building) {
                    filterItems.add(s);
                    if (filterItems.size() >= 8) break;
                }
            }
            int n = filterItems.size();
            float itemW = ui.dp(44f), itemH = ui.dp(34f), gap = ui.dp(4f);
            float totalW = n * itemW + (n - 1) * gap;
            float startX = clamp((pfRight - totalW) * 0.5f, insetL + ui.dp(12f),
                    Math.max(insetL + ui.dp(12f), pfRight - totalW - ui.dp(12f)));
            float topY = h - insetB - itemH - ui.dp(10f);
            for (int i = 0; i < n; i++) {
                float x = startX + i * (itemW + gap);
                if (x + itemW <= pfRight - ui.dp(4f)) {
                    filterRects.add(new RectF(x, topY, x + itemW, topY + itemH));
                }
            }
        }

        // 6. Top-center minimal pure-white floating Layout Editor panel
        if (editMode) {
            float panW = Math.min(ui.dp(300f), Math.max(ui.dp(240f), pfRight - ui.dp(40f)));
            float panH = ui.dp(186f);
            float panX = clamp((pfRight - panW) * 0.5f, insetL + ui.dp(16f),
                    Math.max(insetL + ui.dp(16f), pfRight - panW - ui.dp(16f)));
            float panY = insetT + ui.dp(12f);
            editPanelRect.set(panX, panY, panX + panW, panY + panH);

            float pad = ui.dp(12f);
            float tabW = (panW - pad * 2f - ui.dp(8f)) * 0.5f;
            float tabH = ui.dp(26f);
            float tabY = panY + ui.dp(10f);
            editTabCancelRect.set(panX + pad, tabY, panX + pad + tabW, tabY + tabH);
            editTabGroupRect.set(editTabCancelRect.right + ui.dp(8f), tabY, panX + panW - pad, tabY + tabH);

            float rowTop = tabY + tabH + ui.dp(10f);
            float rowH = ui.dp(30f);
            float trackLeft = panX + ui.dp(74f);
            float trackRight = panX + panW - ui.dp(50f);
            for (int i = 0; i < 3; i++) {
                float ry = rowTop + i * rowH;
                editSliderRowRects[i].set(panX + pad, ry, panX + panW - pad, ry + rowH);
                editSliderTrackRects[i].set(trackLeft, ry + rowH * 0.5f - ui.dp(10f),
                        trackRight, ry + rowH * 0.5f + ui.dp(10f));
            }

            float btnY = panY + panH - ui.dp(36f);
            float btnH = ui.dp(26f);
            float btnGap = ui.dp(8f);
            float eBtnW = (panW - pad * 2f - btnGap * 2f) / 3f;
            editBtnSaveRect.set(panX + pad, btnY, panX + pad + eBtnW, btnY + btnH);
            editBtnResetRect.set(editBtnSaveRect.right + btnGap, btnY, editBtnSaveRect.right + btnGap + eBtnW, btnY + btnH);
            editBtnCancelRect.set(editBtnResetRect.right + btnGap, btnY, panX + panW - pad, btnY + btnH);
        }
    }

    private static float clamp(float v, float lo, float hi) {
        return Math.max(lo, Math.min(hi, v));
    }

    private static boolean hitCircle(float cx, float cy, float r, float x, float y) {
        float dx = x - cx, dy = y - cy;
        return (dx * dx + dy * dy) <= (r * r);
    }

    private static boolean hitExpanded(RectF r, float pad, float x, float y) {
        return !r.isEmpty() && x >= r.left - pad && x <= r.right + pad && y >= r.top - pad && y <= r.bottom + pad;
    }

    /** Wrap-safe cyclic angular delta in [-180, +180) — zero discontinuity across +-180 deg! */
    private static float wrapDeltaDeg(float ang, float mid) {
        return ((ang - mid) % 360f + 540f) % 360f - 180f;
    }

    // --- Hardware Pointer Ownership ---

    boolean ownsHardwarePress(MotionEvent ev) {
        if (!state.inLiveGame() || ev == null) return false;
        if (editMode) return true;
        computeLayout();
        float x = ev.getX(), y = ev.getY();
        if (zoomExpanded) {
            if (zoomBarRect.contains(x, y)) return true;
        } else if (zoomCollapsedRect.contains(x, y)) {
            return true;
        }
        if (hitCircle(groupCx, groupCy, groupR, x, y)) return true;
        if (!groupFanOpen && hitCircle(cancelCx, cancelCy, cancelR, x, y)) return true;
        if (deployAlpha > 0.2f && deployBadgeRect.contains(x, y)) return true;
        if (state.hasAim() && aimOkRect.contains(x, y)) return true;
        for (RectF fr : filterRects) if (fr.contains(x, y)) return true;
        return false;
    }

    // --- Edit Mode Touch Handler (Free X/Y Drag + +-14dp Centerline Magnetic Snap) ---

    private boolean handleEditTouch(MotionEvent ev) {
        computeLayout();
        int action = ev.getActionMasked();

        if (action == MotionEvent.ACTION_DOWN) {
            editDragKind = 0;
            snapGuideActive = false;
            editPointerId = ev.getPointerId(0);
            float x = ev.getX(), y = ev.getY();

            // 1. Direct free X/Y drag on either circular button
            if (hitCircle(cancelCx, cancelCy, cancelR + ui.dp(8f), x, y)) {
                editTarget = 0;
                editDragKind = 1;
                editDragOffX = x - cancelCx;
                editDragOffY = y - cancelCy;
                haptic(HapticFeedbackConstants.CLOCK_TICK);
                invalidate();
                return true;
            }
            if (hitCircle(groupCx, groupCy, groupR + ui.dp(8f), x, y)) {
                editTarget = 1;
                editDragKind = 2;
                editDragOffX = x - groupCx;
                editDragOffY = y - groupCy;
                haptic(HapticFeedbackConstants.CLOCK_TICK);
                invalidate();
                return true;
            }
            // 2. Editor panel target tabs
            if (editTabCancelRect.contains(x, y)) {
                editTarget = 0;
                haptic(HapticFeedbackConstants.CLOCK_TICK);
                invalidate();
                return true;
            }
            if (editTabGroupRect.contains(x, y)) {
                editTarget = 1;
                haptic(HapticFeedbackConstants.CLOCK_TICK);
                invalidate();
                return true;
            }
            // 3. Three live sliders (Diameter / Ring Thickness / Idle Opacity)
            for (int i = 0; i < 3; i++) {
                if (editSliderRowRects[i].contains(x, y)) {
                    editDragKind = 10 + i;
                    applyEditSlider(i, x);
                    haptic(HapticFeedbackConstants.CLOCK_TICK);
                    invalidate();
                    return true;
                }
            }
            // 4. Bottom Save / Reset / Cancel buttons
            if (editBtnSaveRect.contains(x, y)) {
                exitEditMode(true);
                return true;
            }
            if (editBtnResetRect.contains(x, y)) {
                resetLayoutDefaults();
                haptic(HapticFeedbackConstants.CONFIRM);
                invalidate();
                return true;
            }
            if (editBtnCancelRect.contains(x, y)) {
                exitEditMode(false);
                return true;
            }
            return true;
        }

        if (action == MotionEvent.ACTION_MOVE && editDragKind != 0) {
            int idx = ev.findPointerIndex(editPointerId);
            if (idx < 0) return true;
            float x = ev.getX(idx), y = ev.getY(idx);
            int w = getWidth(), h = getHeight();
            float pfRight = state.playfieldRight(w, h);
            float snapPx = ui.dp(SNAP_CENTERLINE_DP);

            if (editDragKind == 1 && h > 0) {
                float rawCx = x - editDragOffX;
                float rawCy = y - editDragOffY;
                boolean snapped = Math.abs(rawCx - groupCx) <= snapPx;
                if (snapped) {
                    if (!snapGuideActive) haptic(HapticFeedbackConstants.CLOCK_TICK);
                    rawCx = groupCx;
                    snapGuideActive = true;
                    snapGuideX = groupCx;
                } else {
                    snapGuideActive = false;
                }
                float clampedCx = clamp(rawCx, insetL + cancelR + ui.dp(10f),
                        Math.max(insetL + cancelR + ui.dp(10f), pfRight - cancelR - ui.dp(12f)));
                float clampedCy = clamp(rawCy, insetT + cancelR + ui.dp(38f),
                        Math.max(insetT + cancelR + ui.dp(38f), h - insetB - cancelR - ui.dp(10f)));
                cancelXDp = clampedCx / ui.density;
                cancelYFrac = clamp(clampedCy / (float) h, 0.12f, 0.90f);
                invalidate();
            } else if (editDragKind == 2 && h > 0) {
                float rawCx = x - editDragOffX;
                float rawCy = y - editDragOffY;
                boolean snapped = Math.abs(rawCx - cancelCx) <= snapPx;
                if (snapped) {
                    if (!snapGuideActive) haptic(HapticFeedbackConstants.CLOCK_TICK);
                    rawCx = cancelCx;
                    snapGuideActive = true;
                    snapGuideX = cancelCx;
                } else {
                    snapGuideActive = false;
                }
                float clampedCx = clamp(rawCx, insetL + groupR + ui.dp(10f),
                        Math.max(insetL + groupR + ui.dp(10f), pfRight - groupR - ui.dp(12f)));
                float clampedCy = clamp(rawCy, insetT + groupR + ui.dp(38f),
                        Math.max(insetT + groupR + ui.dp(38f), h - insetB - groupR - ui.dp(10f)));
                groupXDp = clampedCx / ui.density;
                groupYFrac = clamp(clampedCy / (float) h, 0.12f, 0.90f);
                invalidate();
            } else if (editDragKind >= 10 && editDragKind <= 12) {
                applyEditSlider(editDragKind - 10, x);
                invalidate();
            }
            return true;
        }

        if (action == MotionEvent.ACTION_POINTER_UP) {
            int upId = ev.getPointerId(ev.getActionIndex());
            if (upId == editPointerId) {
                editDragKind = 0;
                editPointerId = -1;
                snapGuideActive = false;
                invalidate();
            }
            return true;
        }

        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
            editDragKind = 0;
            editPointerId = -1;
            snapGuideActive = false;
            invalidate();
            return true;
        }
        return true;
    }

    private void applyEditSlider(int sliderIdx, float x) {
        RectF tr = editSliderTrackRects[sliderIdx];
        float t = clamp((x - tr.left) / Math.max(1f, tr.width()), 0f, 1f);
        if (sliderIdx == 0) {
            float val = Math.round(MIN_D_DP + t * (MAX_D_DP - MIN_D_DP));
            if (editTarget == 0) cancelDDp = val; else groupDDp = val;
        } else if (sliderIdx == 1) {
            groupRingThickDp = Math.round(MIN_RING_THICK_DP + t * (MAX_RING_THICK_DP - MIN_RING_THICK_DP));
        } else {
            float val = Math.round((MIN_IDLE_OP + t * (MAX_IDLE_OP - MIN_IDLE_OP)) * 100f) / 100f;
            if (editTarget == 0) cancelIdleOp = val; else groupIdleOp = val;
        }
    }

    // --- Primary Touch Router ---

    @Override
    public boolean onTouchEvent(MotionEvent ev) {
        if (ev == null) return false;
        if (client.isSyntheticEvent(ev)) return false;
        if (!state.inLiveGame()) {
            resetAllGestures(false);
            return false;
        }
        if (editMode) return handleEditTouch(ev);

        int src = ev.getSource();
        int tool = ev.getToolType(0);
        boolean isTouch = ((src & InputDevice.SOURCE_TOUCHSCREEN) == InputDevice.SOURCE_TOUCHSCREEN)
                && tool != MotionEvent.TOOL_TYPE_MOUSE
                && tool != MotionEvent.TOOL_TYPE_STYLUS;
        if (!isTouch) {
            if (ownsHardwarePress(ev)) return handleTouchInternal(ev);
            return false;
        }

        computeLayout();
        int action = ev.getActionMasked();

        // Strictly pass through ALL touches starting on VERA's native right 2x HD sidebar!
        if (action == MotionEvent.ACTION_DOWN) {
            if (state.isInSidebar(ev.getX(), ev.getY(), getWidth(), getHeight())) {
                if (zoomExpanded) { zoomExpanded = false; invalidate(); }
                return false;
            }
        } else if (mode == Mode.IDLE) {
            return false;
        }

        return handleTouchInternal(ev);
    }

    private boolean handleTouchInternal(MotionEvent ev) {
        int action = ev.getActionMasked();
        long now = SystemClock.uptimeMillis();
        float slop = ui.dp(8f);

        switch (action) {
            case MotionEvent.ACTION_DOWN: {
                panVelDpX = panVelDpY = 0f;
                float x = ev.getX(), y = ev.getY();
                p0Id = ev.getPointerId(0);
                p0StartX = p0CurX = x;
                p0StartY = p0CurY = y;
                p0DownMs = now;
                boxMaxDist = 0f;

                if (tryBeginWidgetTouch(x, y, now)) {
                    invalidate();
                    return true;
                }

                if (zoomExpanded) {
                    zoomExpanded = false;
                    invalidate();
                }

                if (state.hasAim()) {
                    mode = Mode.AIM_DRAG;
                    dispatchAimHover(x, y);
                    invalidate();
                    return true;
                }
                mode = Mode.PENDING_1;
                return true;
            }

            case MotionEvent.ACTION_POINTER_DOWN: {
                // Ignore secondary fingers during widget interactions so they never break [队]/[×]/zoom!
                if (mode == Mode.WIDGET_GROUP_FAN || mode == Mode.WIDGET_TAP || mode == Mode.WIDGET_ZOOM) {
                    return true;
                }
                int idx = ev.getActionIndex();
                int pid = ev.getPointerId(idx);
                float px = ev.getX(idx), py = ev.getY(idx);

                if (mode == Mode.PENDING_1 || mode == Mode.AIM_DRAG) {
                    enterTwoFinger(pid, px, py, now);
                    return true;
                }
                if (mode == Mode.BOX_DRAG && (now - p0DownMs <= INFANT_BOX_GRACE_MS) && boxMaxDist < ui.dp(26f)) {
                    client.dispatchMouseTouch(MotionEvent.ACTION_CANCEL, p0CurX, p0CurY, p0DownMs, now, 0);
                    enterTwoFinger(pid, px, py, now);
                    invalidate();
                    return true;
                }
                if (mode == Mode.RADIAL_HOLD) {
                    radialCtx = RadialContext.NONE;
                    radialSector = -1;
                    enterTwoFinger(pid, px, py, now);
                    invalidate();
                    return true;
                }
                return true;
            }

            case MotionEvent.ACTION_MOVE: {
                if (mode == Mode.WIDGET_GROUP_FAN) {
                    int idx = ev.findPointerIndex(groupFanPointerId);
                    if (idx >= 0) {
                        updateGroupFan(ev.getX(idx), ev.getY(idx), now);
                        invalidate();
                    }
                    return true;
                }
                if (mode == Mode.WIDGET_ZOOM) {
                    int idx = ev.findPointerIndex(p0Id);
                    if (idx >= 0) {
                        updateZoomSliderDrag(ev.getX(idx), now);
                        invalidate();
                    }
                    return true;
                }
                if (mode == Mode.WIDGET_TAP) {
                    int idx = ev.findPointerIndex(p0Id);
                    if (idx >= 0 && capturedWidget != 0) {
                        boolean inside = isInsideCapturedWidget(capturedWidget, ev.getX(idx), ev.getY(idx));
                        if (inside != widgetTapInside) {
                            widgetTapInside = inside;
                            invalidate();
                        }
                    }
                    return true;
                }
                if (mode == Mode.WAIT_ALL_UP) {
                    return true;
                }
                if (mode == Mode.TWO_FINGER) {
                    int i0 = ev.findPointerIndex(p0Id);
                    int i1 = ev.findPointerIndex(p1Id);
                    if (i0 < 0 || i1 < 0) return true;
                    p0CurX = ev.getX(i0); p0CurY = ev.getY(i0);
                    p1CurX = ev.getX(i1); p1CurY = ev.getY(i1);
                    float mx = (p0CurX + p1CurX) * 0.5f;
                    float my = (p0CurY + p1CurY) * 0.5f;
                    float dxPx = mx - twoMidX;
                    float dyPx = my - twoMidY;
                    twoMidX = mx; twoMidY = my;
                    float step = (float) Math.hypot(dxPx, dyPx);
                    twoTravel += step;
                    if (twoTravel > ui.dp(10f)) {
                        twoMoved = true;
                        twoTapPending = false;
                    }
                    if (twoMoved && step > 0.25f) {
                        float dxDp = -dxPx / ui.density;
                        float dyDp = -dyPx / ui.density;
                        client.panDp(dxDp, dyDp);
                        recordPanVelocity(dxDp, dyDp, now);
                    }
                    return true;
                }

                int i0 = ev.findPointerIndex(p0Id);
                if (i0 < 0) return true;
                p0CurX = ev.getX(i0);
                p0CurY = ev.getY(i0);

                if (mode == Mode.AIM_DRAG) {
                    if (!state.isInSidebar(p0CurX, p0CurY, getWidth(), getHeight())) {
                        dispatchAimHover(p0CurX, p0CurY);
                    }
                    invalidate();
                    return true;
                }

                if (mode == Mode.RADIAL_HOLD) {
                    updateRadialSelection(p0CurX, p0CurY);
                    invalidate();
                    return true;
                }

                float dist = (float) Math.hypot(p0CurX - p0StartX, p0CurY - p0StartY);
                if (mode == Mode.PENDING_1) {
                    if (dist >= slop) {
                        mode = Mode.BOX_DRAG;
                        boxMaxDist = dist;
                        client.dispatchMouseTouch(MotionEvent.ACTION_DOWN, p0StartX, p0StartY,
                                p0DownMs, p0DownMs, MotionEvent.BUTTON_PRIMARY);
                        client.dispatchMouseTouch(MotionEvent.ACTION_MOVE, p0CurX, p0CurY,
                                p0DownMs, now, MotionEvent.BUTTON_PRIMARY);
                        invalidate();
                    }
                    return true;
                }

                if (mode == Mode.BOX_DRAG) {
                    if (dist > boxMaxDist) boxMaxDist = dist;
                    client.dispatchMouseTouch(MotionEvent.ACTION_MOVE, p0CurX, p0CurY,
                            p0DownMs, now, MotionEvent.BUTTON_PRIMARY);
                    invalidate();
                    return true;
                }
                return true;
            }

            case MotionEvent.ACTION_POINTER_UP: {
                int upIdx = ev.getActionIndex();
                int upId = ev.getPointerId(upIdx);
                if (mode == Mode.WIDGET_GROUP_FAN) {
                    if (upId == groupFanPointerId) {
                        commitGroupFan(now);
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    }
                    return true;
                }
                if (mode == Mode.WIDGET_TAP) {
                    if (upId == p0Id) {
                        commitWidgetTap();
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    }
                    return true;
                }
                if (mode == Mode.WIDGET_ZOOM) {
                    if (upId == p0Id) {
                        zoomDragging = false;
                        zoomLastInteractMs = now;
                        snapZoomKnobToDetent();
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    }
                    return true;
                }
                if (mode == Mode.TWO_FINGER && (upId == p0Id || upId == p1Id)) {
                    if (!twoMoved && twoTapPending && (now - twoStartMs <= TWO_FINGER_TAP_MS)) {
                        if (state.hasAim()) client.cancelAim();
                        else client.deselect();
                        haptic(HapticFeedbackConstants.CLOCK_TICK);
                        twoTapPending = false;
                    }
                    mode = Mode.WAIT_ALL_UP;
                    return true;
                }
                if (upId == p0Id) {
                    if (mode == Mode.BOX_DRAG) {
                        client.dispatchMouseTouch(MotionEvent.ACTION_UP, p0CurX, p0CurY, p0DownMs, now, 0);
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    } else if (mode == Mode.RADIAL_HOLD) {
                        commitRadialWheel();
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    } else if (mode == Mode.AIM_DRAG) {
                        if (state.isInSidebar(p0CurX, p0CurY, getWidth(), getHeight())) {
                            client.cancelAim();
                            haptic(HapticFeedbackConstants.CLOCK_TICK);
                        } else {
                            dispatchAimHover(p0CurX, p0CurY);
                        }
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    } else if (mode == Mode.PENDING_1) {
                        handleSingleTap(p0CurX, p0CurY, now);
                        mode = Mode.WAIT_ALL_UP;
                        invalidate();
                    }
                }
                return true;
            }

            case MotionEvent.ACTION_UP: {
                int idx0 = ev.findPointerIndex(p0Id);
                float ux = (idx0 >= 0) ? ev.getX(idx0) : p0CurX;
                float uy = (idx0 >= 0) ? ev.getY(idx0) : p0CurY;
                if (mode == Mode.WIDGET_GROUP_FAN) {
                    commitGroupFan(now);
                } else if (mode == Mode.WIDGET_ZOOM) {
                    zoomDragging = false;
                    zoomLastInteractMs = now;
                    snapZoomKnobToDetent();
                } else if (mode == Mode.WIDGET_TAP) {
                    commitWidgetTap();
                } else if (mode == Mode.AIM_DRAG) {
                    if (state.isInSidebar(ux, uy, getWidth(), getHeight())) {
                        client.cancelAim();
                        haptic(HapticFeedbackConstants.CLOCK_TICK);
                    } else {
                        dispatchAimHover(ux, uy);
                    }
                } else if (mode == Mode.RADIAL_HOLD) {
                    commitRadialWheel();
                } else if (mode == Mode.BOX_DRAG) {
                    client.dispatchMouseTouch(MotionEvent.ACTION_UP, ux, uy, p0DownMs, now, 0);
                } else if (mode == Mode.PENDING_1) {
                    handleSingleTap(ux, uy, now);
                } else if (mode == Mode.TWO_FINGER) {
                    if (!twoMoved && twoTapPending && (now - twoStartMs <= TWO_FINGER_TAP_MS)) {
                        if (state.hasAim()) client.cancelAim();
                        else client.deselect();
                        haptic(HapticFeedbackConstants.CLOCK_TICK);
                    }
                }
                mode = Mode.IDLE;
                p0Id = p1Id = -1;
                capturedWidget = 0;
        widgetTapInside = false;
                widgetTapInside = false;
                invalidate();
                return true;
            }

            case MotionEvent.ACTION_CANCEL: {
                resetAllGestures(true);
                invalidate();
                return true;
            }
        }
        return false;
    }

    private void enterTwoFinger(int secondPointerId, float px, float py, long now) {
        p1Id = secondPointerId;
        p1CurX = px; p1CurY = py;
        twoMidX = (p0CurX + px) * 0.5f;
        twoMidY = (p0CurY + py) * 0.5f;
        twoTravel = 0f;
        twoStartMs = now;
        twoMoved = false;
        twoTapPending = true;
        panVelDpX = panVelDpY = 0f;
        hasPanVel = false;
        lastPanSampleMs = now;
        mode = Mode.TWO_FINGER;
    }

    private void resetAllGestures(boolean sendCancel) {
        if (sendCancel && mode == Mode.BOX_DRAG) {
            long now = SystemClock.uptimeMillis();
            client.dispatchMouseTouch(MotionEvent.ACTION_CANCEL, p0CurX, p0CurY, p0DownMs, now, 0);
        }
        mode = Mode.IDLE;
        p0Id = p1Id = -1;
        capturedWidget = 0;
        groupFanOpen = false;
        groupFanPointerId = -1;
        groupFanHoverIdx = -1;
        groupFanHoverSlot = 0;
        groupFanHoverIsAdd = false;
        groupFanDisbandArmed = false;
        groupFanOverwriteArmed = false;
        zoomDragging = false;
        radialCtx = RadialContext.NONE;
        radialSector = -1;
        twoMoved = false;
        twoTapPending = false;
        panVelDpX = panVelDpY = 0f;
        hasPanVel = false;
        editDragKind = 0;
        editPointerId = -1;
        snapGuideActive = false;
    }

    private void handleSingleTap(float x, float y, long now) {
        float dt = now - lastTapMs;
        float dd = (float) Math.hypot(x - lastTapX, y - lastTapY);
        boolean isDouble = (dt > 0L && dt <= DOUBLE_TAP_MS && dd <= ui.dp(28f));

        if (isDouble && state.hasOwnUnits && !state.firstOwnUnitId.isEmpty()) {
            client.selectAllType(state.firstOwnUnitId);
            spawnRipple(x, y, 0xFFFFFF);
            haptic(HapticFeedbackConstants.CLOCK_TICK);
            lastTapMs = 0L;
            return;
        }

        client.dispatchMousePrimaryClick(x, y);
        spawnRipple(x, y, 0xFFFFFF);
        lastTapMs = now;
        lastTapX = x;
        lastTapY = y;
    }

    private void recordPanVelocity(float dxDp, float dyDp, long now) {
        long dtMs = now - lastPanSampleMs;
        if (dtMs >= 2L && dtMs <= 120L) {
            float ivx = clamp(dxDp * 1000f / dtMs, -2400f, 2400f);
            float ivy = clamp(dyDp * 1000f / dtMs, -2400f, 2400f);
            if (!hasPanVel) {
                panVelDpX = ivx; panVelDpY = ivy;
            } else {
                panVelDpX = panVelDpX * 0.55f + ivx * 0.45f;
                panVelDpY = panVelDpY * 0.55f + ivy * 0.45f;
            }
            hasPanVel = true;
        } else if (dtMs > 120L) {
            panVelDpX = panVelDpY = 0f;
            hasPanVel = false;
        }
        lastPanSampleMs = now;
    }

    // --- HUD Widget Hit-Testing & Interactions ---

    private boolean tryBeginWidgetTouch(float x, float y, long now) {
        // 1. [队 / SQD] circular button (0ms instant concentric fan)
        if (hitCircle(groupCx, groupCy, groupR + ui.dp(4f), x, y)) {
            rebuildGroupFanItems();
            mode = Mode.WIDGET_GROUP_FAN;
            groupFanOpen = true;
            groupFanPointerId = p0Id;
            groupFanCurX = x;
            groupFanCurY = y;
            groupFanHoverIdx = -1;
            groupFanHoverSlot = 0;
            groupFanHoverIsAdd = false;
            groupFanDisbandArmed = false;
            groupFanOverwriteArmed = false;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
            return true;
        }

        // 2. [×] circular button (disabled while [队] fan is open so 6 o'clock sector & disband have zero obstruction!)
        if (!groupFanOpen && groupFanAnim < 0.15f && hitCircle(cancelCx, cancelCy, cancelR + ui.dp(4f), x, y)) {
            mode = Mode.WIDGET_TAP;
            capturedWidget = 1;
            widgetTapInside = true;
            return true;
        }

        // 3. Top-left ultra-light aviation zoom strip
        if (zoomExpanded) {
            if (zoomTrackRect.contains(x, y)) {
                mode = Mode.WIDGET_ZOOM;
                zoomDragging = true;
                zoomLastInteractMs = now;
                updateZoomSliderDrag(x, now);
                return true;
            }
            if (zoomBaseRect.contains(x, y)) {
                mode = Mode.WIDGET_TAP;
                capturedWidget = 5;
                widgetTapInside = true;
                zoomLastInteractMs = now;
                return true;
            }
            if (zoomAlertRect.contains(x, y)) {
                mode = Mode.WIDGET_TAP;
                capturedWidget = 6;
                widgetTapInside = true;
                zoomLastInteractMs = now;
                return true;
            }
            if (zoomEditRect.contains(x, y)) {
                mode = Mode.WIDGET_TAP;
                capturedWidget = 7;
                widgetTapInside = true;
                zoomLastInteractMs = now;
                return true;
            }
            if (zoomCollapseRect.contains(x, y)) {
                mode = Mode.WIDGET_TAP;
                capturedWidget = 8;
                widgetTapInside = true;
                return true;
            }
        } else if (hitExpanded(zoomCollapsedRect, ui.dp(5f), x, y)) {
            zoomExpanded = true;
            zoomDragging = false;
            zoomLastInteractMs = now;
            mode = Mode.WIDGET_TAP;
            capturedWidget = 0;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
            return true;
        }

        // 4. On-demand hollow [部署] frame
        if (deployAlpha > 0.2f && hitExpanded(deployBadgeRect, ui.dp(4f), x, y)) {
            mode = Mode.WIDGET_TAP;
            capturedWidget = 2;
            widgetTapInside = true;
            return true;
        }

        // 5. On-demand hollow [✓] confirm frame
        if (state.hasAim() && hitExpanded(aimOkRect, ui.dp(4f), x, y)) {
            mode = Mode.WIDGET_TAP;
            capturedWidget = 3;
            widgetTapInside = true;
            return true;
        }

        // 6. Bottom mixed-unit filter chips
        for (int i = 0; i < filterRects.size(); i++) {
            if (filterRects.get(i).contains(x, y)) {
                mode = Mode.WIDGET_TAP;
                capturedWidget = 100 + i;
                widgetTapInside = true;
                return true;
            }
        }
        return false;
    }

    private boolean isInsideCapturedWidget(int w, float x, float y) {
        float slop = ui.dp(16f);
        if (w == 1) return hitCircle(cancelCx, cancelCy, cancelR + slop, x, y);
        if (w == 2) return hitExpanded(deployBadgeRect, slop, x, y);
        if (w == 3) return hitExpanded(aimOkRect, slop, x, y);
        if (w == 5) return hitExpanded(zoomBaseRect, slop, x, y);
        if (w == 6) return hitExpanded(zoomAlertRect, slop, x, y);
        if (w == 7) return hitExpanded(zoomEditRect, slop, x, y);
        if (w == 8) return hitExpanded(zoomCollapseRect, slop, x, y);
        if (w >= 100) {
            int idx = w - 100;
            return idx < filterRects.size() && hitExpanded(filterRects.get(idx), slop, x, y);
        }
        return false;
    }

    private void commitWidgetTap() {
        int w = capturedWidget;
        boolean inside = widgetTapInside;
        capturedWidget = 0;
        widgetTapInside = false;
        if (!inside || w == 0) return;
        if (w == 1) {
            if (state.hasAim()) client.cancelAim();
            else client.deselect();
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (w == 2) {
            client.order("deploy", false);
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (w == 3) {
            client.confirm();
            haptic(HapticFeedbackConstants.CONFIRM);
        } else if (w == 5) {
            client.centerBase();
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (w == 6) {
            client.jumpEvent();
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (w == 7) {
            enterEditMode();
        } else if (w == 8) {
            zoomExpanded = false;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (w >= 100) {
            int idx = w - 100;
            if (idx < filterItems.size()) {
                client.selectType(filterItems.get(idx).id);
                haptic(HapticFeedbackConstants.CLOCK_TICK);
            }
        }
    }

    // --- Magnetic Snap Zoom Slider ---

    private void updateZoomSliderDrag(float x, long now) {
        zoomLastInteractMs = now;
        float pad = ui.dp(14f);
        float left = zoomTrackRect.left + pad;
        float right = zoomTrackRect.right - pad;
        float t = clamp((x - left) / Math.max(1f, right - left), 0f, 1f);
        int nearest = (t < 0.28f) ? 0 : (t > 0.72f ? 2 : 1);
        float detentT = nearest * 0.5f;
        zoomKnobNorm = (Math.abs(t - detentT) < 0.19f) ? detentT : t;
        if (nearest != zoomIndex) applyZoomDetent(nearest);
    }

    private void snapZoomKnobToDetent() {
        zoomKnobNorm = zoomIndex * 0.5f;
    }

    private void applyZoomDetent(int targetIdx) {
        if (targetIdx < 0 || targetIdx >= ZOOM_LEVELS.length || targetIdx == zoomIndex) return;
        float fromZoom = ZOOM_LEVELS[zoomIndex];
        float toZoom = ZOOM_LEVELS[targetIdx];
        zoomIndex = targetIdx;
        zoomKnobNorm = zoomIndex * 0.5f;

        float anchorX = state.playfieldRight(getWidth(), getHeight()) * 0.5f;
        float anchorY = getHeight() * 0.5f;

        if (targetIdx == 1) {
            client.dispatchMouseMiddleReset(anchorX, anchorY);
        } else {
            float vscroll = (float) (4.0 * (Math.log(toZoom / fromZoom) / Math.log(2.0)));
            client.dispatchMouseWheel(anchorX, anchorY, vscroll);
        }
        haptic(HapticFeedbackConstants.CLOCK_TICK);
        Log.i(TAG, "zoom snapped: " + fromZoom + "x -> " + toZoom + "x");
    }

    // --- Slim 360-deg Concentric Group Fan (0ms Instant Open + Wrap-Safe Angle Math) ---

    private float groupFanInnerR() {
        return groupR + ui.dp(9f);
    }

    private float groupFanOuterR() {
        return groupFanInnerR() + ui.dp(groupRingThickDp);
    }

    private void rebuildGroupFanItems() {
        fanItems.clear();
        List<Integer> populated = new ArrayList<>();
        int firstEmpty = 0;
        for (int g = 1; g <= 9; g++) {
            if (state.groupCounts[g - 1] > 0) populated.add(g);
            else if (firstEmpty == 0) firstEmpty = g;
        }

        if (populated.size() <= 2) {
            // Fixed 3-item clock layout: 12 o'clock (-90) = 01, 3 o'clock (0) = 02, 6 o'clock (+90) = +
            int s0 = 1, s1 = 2, sAdd = 3;
            boolean subset12 = true;
            for (int g : populated) {
                if (g > 2) { subset12 = false; break; }
            }
            if (!subset12) {
                s0 = populated.get(0);
                s1 = (populated.size() >= 2) ? populated.get(1) : (s0 == 1 ? 2 : 1);
                sAdd = (firstEmpty > 0 && firstEmpty != s0 && firstEmpty != s1) ? firstEmpty : 3;
                for (int g = 1; g <= 9; g++) {
                    if (g != s0 && g != s1 && state.groupCounts[g - 1] == 0) { sAdd = g; break; }
                }
            }
            fanItems.add(new FanItem(s0, false, String.format("%02d", s0), -90f, 90f));
            fanItems.add(new FanItem(s1, false, String.format("%02d", s1), 0f, 90f));
            fanItems.add(new FanItem(sAdd, true, "+", 90f, 90f));
            return;
        }

        // >= 3 populated groups -> full 360-deg even division starting at 12 o'clock (-90 deg) CW!
        int total = populated.size() + (firstEmpty > 0 ? 1 : 0);
        float step = 360f / Math.max(1, total);
        for (int i = 0; i < populated.size(); i++) {
            int g = populated.get(i);
            fanItems.add(new FanItem(g, false, String.format("%02d", g), -90f + i * step, step));
        }
        if (firstEmpty > 0) {
            fanItems.add(new FanItem(firstEmpty, true, "+", -90f + populated.size() * step, step));
        }
    }

    private void updateGroupFan(float x, float y, long now) {
        groupFanCurX = x;
        groupFanCurY = y;
        if (fanItems.isEmpty()) rebuildGroupFanItems();

        float dx = x - groupCx;
        float dy = y - groupCy;
        float dist = (float) Math.hypot(dx, dy);

        float rIn = groupFanInnerR();
        float rOut = groupFanOuterR();

        if (dist < rIn - ui.dp(6f)) {
            groupFanHoverIdx = -1;
            groupFanHoverSlot = 0;
            groupFanHoverIsAdd = false;
            groupFanDisbandArmed = false;
            groupFanOverwriteArmed = false;
            return;
        }

        float deg = (float) Math.toDegrees(Math.atan2(dy, dx));
        int bestIdx = -1;
        float bestAbs = Float.MAX_VALUE;
        for (int i = 0; i < fanItems.size(); i++) {
            FanItem it = fanItems.get(i);
            float absD = Math.abs(wrapDeltaDeg(deg, it.centerDeg));
            if (absD <= it.stepDeg * 0.5f && absD < bestAbs) {
                bestAbs = absD;
                bestIdx = i;
            }
        }

        if (bestIdx < 0) {
            // E.g. 9 o'clock empty quadrant in 3-item mode -> clean no-hit!
            groupFanHoverIdx = -1;
            groupFanHoverSlot = 0;
            groupFanHoverIsAdd = false;
            groupFanDisbandArmed = false;
            groupFanOverwriteArmed = false;
            return;
        }

        FanItem hit = fanItems.get(bestIdx);
        boolean populated = !hit.isAdd && state.groupCounts[hit.slot - 1] > 0;

        if (bestIdx != groupFanHoverIdx) {
            groupFanHoverIdx = bestIdx;
            groupFanHoverSlot = hit.slot;
            groupFanHoverIsAdd = hit.isAdd;
            groupFanHoverSinceMs = now;
            groupFanOverwriteArmed = false;
            groupFanDisbandArmed = false;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        }

        // Outer disband ONLY for populated existing groups (NEVER for "+" or empty slot!)
        boolean wantDisband = populated && dist > rOut + ui.dp(2f);
        if (wantDisband != groupFanDisbandArmed) {
            groupFanDisbandArmed = wantDisband;
            if (wantDisband) {
                groupFanOverwriteArmed = false;
                haptic(HapticFeedbackConstants.CONFIRM);
            }
        }
    }

    private void commitGroupFan(long now) {
        int slot = groupFanHoverSlot;
        boolean isAdd = groupFanHoverIsAdd;
        boolean disband = groupFanDisbandArmed;
        boolean overwrite = groupFanOverwriteArmed;

        groupFanOpen = false;
        groupFanPointerId = -1;
        groupFanHoverIdx = -1;
        groupFanHoverSlot = 0;
        groupFanHoverIsAdd = false;
        groupFanDisbandArmed = false;
        groupFanOverwriteArmed = false;

        if (slot < 1 || slot > 9) return;
        boolean populated = !isAdd && state.groupCounts[slot - 1] > 0;

        if (disband && populated) {
            client.groupClear(slot);
            haptic(HapticFeedbackConstants.REJECT);
            return;
        }
        if ((isAdd || !populated || overwrite) && state.hasOwnUnits) {
            client.groupAssign(slot);
            haptic(HapticFeedbackConstants.CONFIRM);
            return;
        }
        if (populated) {
            boolean center = (slot == lastSelectedGroup && (now - lastSelectedGroupMs) < 1200L);
            client.groupSelect(slot, center);
            lastSelectedGroup = slot;
            lastSelectedGroupMs = now;
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        }
    }

    // --- 260ms Pure-White 4-Sector Concentric Tactical Radial Wheel ---

    private void openRadialWheel(float sx, float sy) {
        mode = Mode.RADIAL_HOLD;
        radialHoldWorldX = sx;
        radialHoldWorldY = sy;
        radialSector = -1;
        radialAnim = 0f;

        float pfRight = state.playfieldRight(getWidth(), getHeight());
        float margin = ui.dp(92f); // outerR=84dp + 8dp buffer: NEVER intrudes on right VERA sidebar
        radialCx = clamp(sx, insetL + margin, Math.max(insetL + margin, pfRight - margin));
        radialCy = clamp(sy, insetT + margin, Math.max(insetT + margin, getHeight() - insetB - margin));

        if (state.hasOwnUnits) radialCtx = RadialContext.UNITS;
        else if (state.hasOwnBuilding) radialCtx = RadialContext.BUILDING;
        else radialCtx = RadialContext.GLOBAL;

        haptic(HapticFeedbackConstants.LONG_PRESS);
    }

    private void updateRadialSelection(float x, float y) {
        int nextSec = -1;
        float dx = x - radialCx, dy = y - radialCy;
        float dist = (float) Math.hypot(dx, dy);
        if (dist >= ui.dp(24f)) {
            if (Math.abs(dy) >= Math.abs(dx)) nextSec = (dy < 0f) ? 0 : 2;
            else nextSec = (dx > 0f) ? 1 : 3;
        }
        if (nextSec != radialSector) {
            radialSector = nextSec;
            if (nextSec >= 0) haptic(HapticFeedbackConstants.CLOCK_TICK);
        }
    }

    private void commitRadialWheel() {
        RadialContext ctx = radialCtx;
        int sec = radialSector;
        final float wx = radialHoldWorldX;
        final float wy = radialHoldWorldY;
        radialCtx = RadialContext.NONE;
        radialSector = -1;
        if (sec < 0) return;

        if (ctx == RadialContext.UNITS) {
            if (sec == 0) {
                client.order("attackMove", false);
                postDelayed(() -> client.dispatchMousePrimaryClick(wx, wy), 24L);
                spawnRipple(wx, wy, 0xFFFFFF);
            } else if (sec == 1) {
                client.order("forceFire", false);
                postDelayed(() -> client.dispatchMousePrimaryClick(wx, wy), 24L);
                spawnRipple(wx, wy, 0xFFFFFF);
            } else if (sec == 2) {
                client.order("forceMove", false);
                postDelayed(() -> client.dispatchMousePrimaryClick(wx, wy), 24L);
                spawnRipple(wx, wy, 0xFFFFFF);
            } else if (sec == 3) {
                client.order("guard", false);
            }
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        } else if (ctx == RadialContext.BUILDING) {
            if (sec == 0) client.buildingAction("repair");
            else if (sec == 1) client.buildingAction("primary");
            else if (sec == 2) client.buildingAction("sell");
            else if (sec == 3) client.deselect();
            haptic(sec == 2 ? HapticFeedbackConstants.CONFIRM : HapticFeedbackConstants.CLOCK_TICK);
        } else if (ctx == RadialContext.GLOBAL) {
            if (sec == 0) client.centerBase();
            else if (sec == 1) client.jumpEvent();
            else if (sec == 2 && !state.firstOwnUnitId.isEmpty()) client.selectAllType(state.firstOwnUnitId);
            else if (sec == 3) client.order("waypoint", false);
            haptic(HapticFeedbackConstants.CLOCK_TICK);
        }
    }

    // --- Rendering ---

    @Override
    protected void onDraw(Canvas c) {
        if (!state.inLiveGame()) return;
        computeLayout();

        // Mathematical iron gate: strictly clip ALL HUD rendering left of VERA's native right 2x HD sidebar!
        float pfRight = state.playfieldRight(getWidth(), getHeight());
        int save = c.save();
        c.clipRect(0f, 0f, pfRight, getHeight());
        try {
            if (!editMode) {
                drawRipples(c);
                drawSelectionBox(c);
                drawHoldChargeRing(c);
                drawZoomControl(c);
                drawLeftCircularButtons(c);
                drawDeployHollowFrame(c);
                drawAimConfirmFrame(c);
                drawUnitFilterStrip(c);
                drawGroupFan(c);
                drawRadialWheel(c);
            } else {
                drawLeftCircularButtons(c);
                drawEditModeOverlay(c);
            }
        } finally {
            c.restoreToCount(save);
        }
    }

    private void drawRipples(Canvas c) {
        for (Ripple rp : ripples) {
            float p = clamp(rp.age / rp.dur, 0f, 1f);
            float rad = ui.dp(6f + 16f * p);
            float a = (1f - p) * 0.78f;
            linePaint.setStrokeWidth(ui.dp(1.2f));
            linePaint.setColor(GlassStyle.argbA(rp.rgb, a));
            c.drawCircle(rp.x, rp.y, rad, linePaint);
        }
    }

    private void drawSelectionBox(Canvas c) {
        if (mode != Mode.BOX_DRAG) return;
        float pfRight = state.playfieldRight(getWidth(), getHeight());
        float x0 = Math.min(p0StartX, p0CurX);
        float x1 = Math.min(Math.max(p0StartX, p0CurX), pfRight - ui.dp(1f));
        float y0 = Math.min(p0StartY, p0CurY), y1 = Math.max(p0StartY, p0CurY);
        if (x1 <= x0 || (x1 - x0 < ui.dp(4f) && y1 - y0 < ui.dp(4f))) return;

        c.drawRect(x0, y0, x1, y1, boxFillPaint);
        c.drawRect(x0, y0, x1, y1, boxStrokePaint);
        float k = Math.min(ui.dp(7f), Math.min(x1 - x0, y1 - y0) * 0.4f);
        linePaint.setStrokeWidth(ui.dp(1.8f));
        linePaint.setColor(0xFFFFFFFF);
        c.drawLine(x0, y0, x0 + k, y0, linePaint); c.drawLine(x0, y0, x0, y0 + k, linePaint);
        c.drawLine(x1, y0, x1 - k, y0, linePaint); c.drawLine(x1, y0, x1, y0 + k, linePaint);
        c.drawLine(x0, y1, x0 + k, y1, linePaint); c.drawLine(x0, y1, x0, y1 - k, linePaint);
        c.drawLine(x1, y1, x1 - k, y1, linePaint); c.drawLine(x1, y1, x1, y1 - k, linePaint);
    }

    private void drawHoldChargeRing(Canvas c) {
        if (mode != Mode.PENDING_1) return;
        long held = SystemClock.uptimeMillis() - p0DownMs;
        if (held < HOLD_FEEDBACK_DELAY_MS) return;
        float p = clamp((held - HOLD_FEEDBACK_DELAY_MS) / (float) (HOLD_RADIAL_MS - HOLD_FEEDBACK_DELAY_MS), 0f, 1f);
        ui.drawWhiteProgressArc(c, p0StartX, p0StartY, ui.dp(18f), -90f, 360f * p, 1.8f, 0.90f);
    }

    private void drawZoomControl(Canvas c) {
        if (zoomExpandAnim <= 0.02f) {
            // Ultra-light 22dp right-angle collapsed chip: 4% fill, 34% white border, 10sp mono "1.0× ›" 68%
            ui.drawAviationRect(c, zoomCollapsedRect, 0.04f, 0.34f, 0.95f, false, 0f, 1f);
            ui.drawMonoText(c, ZOOM_LABELS[zoomIndex] + " ›",
                    zoomCollapsedRect.centerX(), zoomCollapsedRect.centerY(), 10f, 0.68f, false);
            return;
        }

        float a = zoomExpandAnim;
        float curW = zoomCollapsedRect.width() + (zoomBarRect.width() - zoomCollapsedRect.width()) * a;
        float curH = zoomCollapsedRect.height() + (zoomBarRect.height() - zoomCollapsedRect.height()) * a;
        tmpRect.set(zoomBarRect.left, zoomBarRect.top, zoomBarRect.left + curW, zoomBarRect.top + curH);
        ui.drawAviationRect(c, tmpRect, 0.10f, 0.62f, 1.0f, false, 0f, 1f);

        if (a > 0.55f) {
            float ca = clamp((a - 0.55f) / 0.45f, 0f, 1f);
            float pad = ui.dp(14f);
            float x0 = zoomTrackRect.left + pad;
            float x1 = zoomTrackRect.right - pad;
            float cy = zoomTrackRect.centerY();

            // Slider track line
            trackPaint.setStrokeWidth(ui.dp(1.1f));
            trackPaint.setColor(GlassStyle.whiteA(0.38f * ca));
            c.drawLine(x0, cy + ui.dp(4.5f), x1, cy + ui.dp(4.5f), trackPaint);

            // 3 magnetic detent ticks + monospace labels (0.75 / 1.0 / 1.25)
            for (int i = 0; i < 3; i++) {
                float tx = x0 + (x1 - x0) * (i * 0.5f);
                boolean active = (i == zoomIndex);
                trackPaint.setStrokeWidth(ui.dp(active ? 1.5f : 1.0f));
                trackPaint.setColor(GlassStyle.whiteA((active ? 1.0f : 0.45f) * ca));
                c.drawLine(tx, cy + ui.dp(1.5f), tx, cy + ui.dp(7.5f), trackPaint);
                ui.drawMonoText(c, ZOOM_SHORT[i], tx, cy - ui.dp(4.2f), 7.8f,
                        (active ? 1.0f : 0.52f) * ca, active);
            }

            // Crisp white square reticle knob
            float kx = x0 + (x1 - x0) * zoomKnobNorm;
            float kr = ui.dp(zoomDragging ? 3.5f : 2.8f);
            tmpRect.set(kx - kr, cy + ui.dp(4.5f) - kr, kx + kr, cy + ui.dp(4.5f) + kr);
            ui.drawAviationRect(c, tmpRect, 0.90f, 1.0f, 1.0f, false, 0f, ca);

            // Hairline vertical dividers + right-angle action segments: 基地 | 警报 | 布局 | ‹
            float[] divs = {zoomTrackRect.right, zoomBaseRect.right, zoomAlertRect.right, zoomEditRect.right};
            linePaint.setStrokeWidth(ui.dp(0.8f));
            linePaint.setColor(GlassStyle.whiteA(0.30f * ca));
            for (float dx : divs) {
                c.drawLine(dx, zoomBarRect.top + ui.dp(4f), dx, zoomBarRect.bottom - ui.dp(4f), linePaint);
            }

            drawZoomSegment(c, zoomBaseRect, "基地", (widgetTapInside && capturedWidget == 5), ca);
            drawZoomSegment(c, zoomAlertRect, "警报", (widgetTapInside && capturedWidget == 6), ca);
            drawZoomSegment(c, zoomEditRect, "布局", (widgetTapInside && capturedWidget == 7), ca);
            drawZoomSegment(c, zoomCollapseRect, "‹", (widgetTapInside && capturedWidget == 8), ca);
        }
    }

    private void drawZoomSegment(Canvas c, RectF r, String label, boolean pressed, float alpha) {
        if (pressed) {
            ui.drawAviationRect(c, r, 0.28f, 0.95f, 1.0f, false, 0f, alpha);
        }
        ui.drawText(c, label, r.centerX(), r.centerY(), 9.2f, (pressed ? 1.0f : 0.84f) * alpha, pressed);
    }

    private void drawLeftCircularButtons(Canvas c) {
        // 1. Lower Cancel Circle [×] (default 88dp @(152dp, 72.6%))
        // Auto-fades smoothly to 14% while [队] group fan is open!
        float cancelOverall = editMode ? 1f : (1f - 0.86f * groupFanAnim);
        boolean cPressed = (!editMode && widgetTapInside && capturedWidget == 1) || (editMode && editTarget == 0);
        float cOpScale = cancelIdleOp / DEF_CANCEL_IDLE_OP;

        float cFill   = cPressed ? (editMode ? 0.20f : 0.28f) : clamp(0.03f * cOpScale, 0.01f, 0.14f);
        float cBorder = cPressed ? 0.98f : cancelIdleOp;
        float cBorderDp = cPressed ? 1.5f : 1.2f;
        float cInner  = cPressed ? 0.36f : clamp(0.11f * cOpScale, 0.05f, 0.30f);
        float cTick   = cPressed ? 0.95f : clamp(0.45f * cOpScale, 0.18f, 0.85f);
        float cIconA  = cPressed ? 1.00f : clamp(0.62f * cOpScale, 0.28f, 0.95f);

        ui.drawAviationCircleButton(c, cancelCx, cancelCy, cancelR,
                cFill, cBorder, cBorderDp, cInner, 5.0f, cTick, 2.0f, 5.0f, cancelOverall);

        float xRadDp = clamp(cancelDDp * 0.135f, 7.5f, 16.0f);
        ui.drawIconX(c, cancelCx, cancelCy, xRadDp, cPressed ? 2.0f : 1.55f, cIconA * cancelOverall);

        // 2. Upper Group Circle [队 / SQD] (default 64dp @(152dp, 58.0%))
        boolean gPressed = groupFanOpen || (editMode && editTarget == 1);
        float gOpScale = groupIdleOp / DEF_GROUP_IDLE_OP;

        float gFill   = gPressed ? 0.24f : clamp(0.03f * gOpScale, 0.01f, 0.14f);
        float gBorder = gPressed ? 0.96f : groupIdleOp;
        float gBorderDp = gPressed ? 1.5f : 1.2f;
        float gInner  = gPressed ? 0.34f : clamp(0.11f * gOpScale, 0.05f, 0.30f);
        float gTick   = gPressed ? 0.95f : clamp(0.45f * gOpScale, 0.18f, 0.85f);
        float gMainA  = gPressed ? 1.00f : clamp(0.62f * gOpScale, 0.28f, 0.95f);
        float gSubA   = gPressed ? 0.82f : clamp(0.42f * gOpScale, 0.18f, 0.78f);

        ui.drawAviationCircleButton(c, groupCx, groupCy, groupR,
                gFill, gBorder, gBorderDp, gInner, 4.5f, gTick, 2.0f, 4.5f, 1f);

        float scaleRatio = groupDDp / DEF_GROUP_D_DP;
        float mainSp = clamp(15.0f * scaleRatio, 11.5f, 22.0f);
        float subSp  = clamp(8.0f * scaleRatio, 6.8f, 11.5f);
        ui.drawText(c, "队", groupCx, groupCy - ui.dp(4.2f * scaleRatio), mainSp, gMainA, gPressed);
        ui.drawMonoText(c, "SQD", groupCx, groupCy + ui.dp(10.5f * scaleRatio), subSp, gSubA, false);

        // Ultra-subtle pure-white micro dot count indicator along bottom inner arc if groups exist
        if (!editMode && !groupFanOpen) {
            int popCount = 0;
            for (int g = 0; g < 9; g++) if (state.groupCounts[g] > 0) popCount++;
            if (popCount > 0) {
                int dots = Math.min(5, popCount);
                float spDeg = 12f;
                float startDeg = 90f - (dots - 1) * spDeg * 0.5f;
                float dotR = groupR - ui.dp(7.5f);
                for (int i = 0; i < dots; i++) {
                    double rad = Math.toRadians(startDeg + i * spDeg);
                    ui.drawWhiteDot(c, groupCx + (float) (Math.cos(rad) * dotR),
                            groupCy + (float) (Math.sin(rad) * dotR), 1.3f, 0.72f);
                }
            }
        }
    }

    private void drawGroupFan(Canvas c) {
        if (groupFanAnim <= 0.02f) return;
        if (fanItems.isEmpty()) rebuildGroupFanItems();

        float a = groupFanAnim;
        float sc = 0.76f + 0.24f * a;
        float rIn = groupFanInnerR() * sc;
        float rOut = groupFanOuterR() * sc;
        float rMid = (rIn + rOut) * 0.5f;
        float disIn = rOut + ui.dp(6f) * sc;
        float disOut = rOut + ui.dp(32f) * sc;

        float gapDeg = 5.0f;
        long nowMs = SystemClock.uptimeMillis();
        FanItem hoveredPopulatedItem = null;

        for (int i = 0; i < fanItems.size(); i++) {
            FanItem it = fanItems.get(i);
            boolean populated = !it.isAdd && state.groupCounts[it.slot - 1] > 0;
            boolean hovered = (groupFanHoverIdx == i);
            boolean overwriteHere = hovered && groupFanOverwriteArmed;

            float sStart = it.centerDeg - it.stepDeg * 0.5f + gapDeg * 0.5f;
            float sSweep = Math.max(8f, it.stepDeg - gapDeg);

            if (hovered && populated) hoveredPopulatedItem = it;

            // Aviation pure-white clear-frost annular sector: 10% idle / 32% hovered + 2.3dp white inner bar
            ui.drawAviationAnnularSector(c, groupCx, groupCy, rIn, rOut,
                    sStart, sSweep, hovered, true, 2.3f, a);

            // Overwrite hold charge arc along outer rim (>420ms on populated group with units selected)
            if (hovered && populated && state.hasOwnUnits && !groupFanDisbandArmed && !groupFanOverwriteArmed) {
                long held = nowMs - groupFanHoverSinceMs;
                if (held > 70L) {
                    float p = clamp((held - 70L) / (float) (GROUP_OVERWRITE_HOLD_MS - 70L), 0f, 1f);
                    ui.drawWhiteProgressArc(c, groupCx, groupCy, rOut - ui.dp(2.0f),
                            sStart + 1.5f, Math.max(1f, (sSweep - 3f) * p), 2.2f, a);
                }
            }

            double midRad = Math.toRadians(it.centerDeg);
            float tx = groupCx + (float) (Math.cos(midRad) * rMid);
            float ty = groupCy + (float) (Math.sin(midRad) * rMid);

            if (overwriteHere) {
                ui.drawText(c, "重编", tx, ty - ui.dp(4.5f), 9.2f, a, true);
                ui.drawMonoText(c, it.label, tx, ty + ui.dp(6.2f), 9.2f, a, true);
            } else if (populated) {
                int cnt = state.groupCounts[it.slot - 1];
                ui.drawMonoText(c, it.label, tx, ty - ui.dp(4.5f), 11.2f, (hovered ? 1.0f : 0.86f) * a, hovered);
                ui.drawMonoText(c, "×" + cnt, tx, ty + ui.dp(6.5f), 7.8f, (hovered ? 0.92f : 0.62f) * a, false);
            } else if (it.isAdd) {
                float addA = state.hasOwnUnits ? (hovered ? 1.0f : 0.88f) : 0.48f;
                ui.drawMonoText(c, "+", tx, ty, 15.0f, addA * a, hovered);
            } else {
                // Unpopulated 01 / 02 slot
                float emptyA = state.hasOwnUnits ? (hovered ? 1.0f : 0.72f) : 0.46f;
                ui.drawMonoText(c, it.label, tx, ty, 11.2f, emptyA * a, hovered);
            }
        }

        // Outer concentric pale-crimson dashed disband arc ONLY for populated existing groups!
        if (hoveredPopulatedItem != null) {
            float dSweep = Math.max(hoveredPopulatedItem.stepDeg - gapDeg, 44f);
            float dStart = hoveredPopulatedItem.centerDeg - dSweep * 0.5f;
            ui.drawDisbandAnnularSector(c, groupCx, groupCy, disIn, disOut,
                    dStart, dSweep, groupFanDisbandArmed, a);

            double midRad = Math.toRadians(hoveredPopulatedItem.centerDeg);
            float disMid = (disIn + disOut) * 0.5f;
            float dx = groupCx + (float) (Math.cos(midRad) * disMid);
            float dy = groupCy + (float) (Math.sin(midRad) * disMid);
            ui.drawTintedText(c, "解散", dx, dy, 9.6f,
                    groupFanDisbandArmed ? 0xFFFFFF : 0xFFE0E4,
                    (groupFanDisbandArmed ? 1.0f : 0.88f) * a, groupFanDisbandArmed);
        }

        // Subtle pure-white radial reticle tether toward finger
        float vx = groupFanCurX - groupCx, vy = groupFanCurY - groupCy;
        float vLen = (float) Math.hypot(vx, vy);
        float maxTether = disOut + ui.dp(4f);
        float ex = (vLen > maxTether && vLen > 1f) ? (groupCx + vx * (maxTether / vLen)) : groupFanCurX;
        float ey = (vLen > maxTether && vLen > 1f) ? (groupCy + vy * (maxTether / vLen)) : groupFanCurY;
        linePaint.setStrokeWidth(ui.dp(1.0f));
        linePaint.setColor(groupFanDisbandArmed ? GlassStyle.argbA(0xFF9AA4, 0.85f * a) : GlassStyle.whiteA(0.50f * a));
        c.drawLine(groupCx, groupCy, ex, ey, linePaint);
    }

    private void drawRadialWheel(Canvas c) {
        if (radialAnim <= 0.02f || radialCtx == RadialContext.NONE) return;
        float a = radialAnim;
        float sc = 0.78f + 0.22f * a;
        float innerR = ui.dp(28f) * sc;
        float outerR = ui.dp(84f) * sc;
        float hubR = ui.dp(20f) * sc;
        float rMid = (innerR + outerR) * 0.5f;

        String[] labels;
        if (radialCtx == RadialContext.UNITS) {
            labels = new String[]{"攻移", "强攻", "强移", "警戒"};
        } else if (radialCtx == RadialContext.BUILDING) {
            labels = new String[]{"维修", "主厂", "变卖", "取消"};
        } else {
            labels = new String[]{"基地", "警报", "同类", "路径"};
        }

        // 4 true concentric pure-white clear-frost annular sectors with EXACT 5-degree transparent gaps
        final float[] startDegs = {-132.5f, -42.5f, 47.5f, 137.5f};
        final float[] midDegs   = {-90.0f,    0.0f, 90.0f, 180.0f};
        final float sweepDeg = 85.0f;

        for (int i = 0; i < 4; i++) {
            boolean active = (radialSector == i);
            ui.drawAviationAnnularSector(c, radialCx, radialCy, innerR, outerR,
                    startDegs[i], sweepDeg, active, true, 2.2f, a);

            double rad = Math.toRadians(midDegs[i]);
            float sx = radialCx + (float) (Math.cos(rad) * rMid);
            float sy = radialCy + (float) (Math.sin(rad) * rMid);
            drawRadialIcon(c, radialCtx, i, sx, sy - ui.dp(8.0f), (active ? 1.0f : 0.82f) * a);
            ui.drawText(c, labels[i], sx, sy + ui.dp(8.8f), 10.0f, (active ? 1.0f : 0.84f) * a, active);
        }

        // Centered thin pure-white circular cancel hub
        boolean inCancel = (radialSector < 0);
        ui.drawAviationCircleButton(c, radialCx, radialCy, hubR,
                inCancel ? 0.22f : 0.04f, inCancel ? 0.96f : 0.60f, inCancel ? 1.3f : 1.0f,
                0f, 0f, 0f, 0f, 0f, a);
        ui.drawIconX(c, radialCx, radialCy, 4.8f, 1.4f, (inCancel ? 1.0f : 0.72f) * a);

        // Subtle pure-white pointer tether
        float dx = p0CurX - radialCx, dy = p0CurY - radialCy;
        float dist = (float) Math.hypot(dx, dy);
        float maxTether = outerR + ui.dp(4f);
        float tx = (dist > maxTether && dist > 1f) ? (radialCx + dx * (maxTether / dist)) : p0CurX;
        float ty = (dist > maxTether && dist > 1f) ? (radialCy + dy * (maxTether / dist)) : p0CurY;
        linePaint.setStrokeWidth(ui.dp(1.0f));
        linePaint.setColor(GlassStyle.whiteA(0.55f * a));
        c.drawLine(radialCx, radialCy, tx, ty, linePaint);
    }

    private void drawRadialIcon(Canvas c, RadialContext ctx, int sec, float ix, float iy, float alpha) {
        if (ctx == RadialContext.UNITS) {
            if (sec == 0) ui.drawIconAMove(c, ix, iy, 5.2f, alpha);
            else if (sec == 1) ui.drawIconForceFire(c, ix, iy, 5.2f, alpha);
            else if (sec == 2) ui.drawIconForceMove(c, ix, iy, 5.2f, alpha);
            else ui.drawIconGuard(c, ix, iy, 5.2f, alpha);
        } else if (ctx == RadialContext.BUILDING) {
            if (sec == 0) ui.drawIconRepair(c, ix, iy, 5.0f, alpha);
            else if (sec == 1) ui.drawIconPrimary(c, ix, iy, 5.2f, alpha);
            else if (sec == 2) ui.drawIconSell(c, ix, iy, 5.2f, alpha);
            else ui.drawIconX(c, ix, iy, 4.5f, 1.35f, alpha);
        } else {
            if (sec == 0) ui.drawIconHome(c, ix, iy, 5.0f, alpha);
            else if (sec == 1) ui.drawIconAlert(c, ix, iy, 5.0f, alpha);
            else if (sec == 2) ui.drawIconPrimary(c, ix, iy, 5.2f, alpha);
            else ui.drawIconWaypoint(c, ix, iy, 5.0f, alpha);
        }
    }

    /** Low-profile hollow pure-white [部署] rectangular frame (64x30dp, zero background fill!). */
    private void drawDeployHollowFrame(Canvas c) {
        if (deployAlpha <= 0.02f) return;
        boolean pressed = (widgetTapInside && capturedWidget == 2);
        ui.drawAviationRect(c, deployBadgeRect,
                pressed ? 0.14f : 0f,
                pressed ? 1.0f : 0.90f,
                1.35f, true, 4.0f, deployAlpha);
        ui.drawText(c, "部署", deployBadgeRect.centerX(), deployBadgeRect.centerY(),
                10.5f, (pressed ? 1.0f : 0.94f) * deployAlpha, pressed);
    }

    private void dispatchAimHover(float fingerX, float fingerY) {
        int w = getWidth(), h = getHeight();
        float pfRight = state.playfieldRight(w, h);
        float hx = clamp(fingerX, insetL + ui.dp(4f), Math.max(insetL + ui.dp(4f), pfRight - ui.dp(4f)));
        float hy = clamp(fingerY - ui.dp(36f), insetT + ui.dp(4f), Math.max(insetT + ui.dp(4f), h - insetB - ui.dp(4f)));
        client.dispatchMouseHover(hx, hy);
    }

    /**
     * Low-profile hollow pure-white rectangular [✓] confirm frame (92x34dp, ZERO background fill!).
     * Flashes 14% pure white only while pressed; 1.5dp 90-deg white border + 5dp exterior corner
     * micro-brackets + centered pure-white right-angle checkmark.
     */
    private void drawAimConfirmFrame(Canvas c) {
        if (!state.hasAim() || aimOkRect.isEmpty()) return;
        if (mode == Mode.AIM_DRAG) {
            if (state.isInSidebar(p0CurX, p0CurY, getWidth(), getHeight())) {
                float pfRight = state.playfieldRight(getWidth(), getHeight());
                float bx = Math.max(ui.dp(60f), pfRight - ui.dp(62f));
                float by = clamp(p0CurY, ui.dp(48f), getHeight() - ui.dp(48f));
                tmpRect.set(bx - ui.dp(42f), by - ui.dp(14f), bx + ui.dp(42f), by + ui.dp(14f));
                ui.drawAviationRect(c, tmpRect, 0.14f, 0.95f, 1.3f, true, 4.0f, 1f);
                ui.drawText(c, "松手取消", tmpRect.centerX(), tmpRect.centerY(), 9.8f, 1.0f, true);
            }
            return;
        }
        boolean pressed = (widgetTapInside && capturedWidget == 3);
        ui.drawAviationRect(c, aimOkRect,
                pressed ? 0.14f : 0f,
                1.0f, 1.4f, true, 4.0f, 1f);
        ui.drawIconCheck(c, aimOkRect.centerX(), aimOkRect.centerY(), 6.2f, 1.75f, 1.0f);
    }

    /** Bottom-center pure right-angle ultra-light white-framed mixed-unit filter chips. */
    private void drawUnitFilterStrip(Canvas c) {
        if (filterRects.isEmpty()) return;
        for (int i = 0; i < filterRects.size(); i++) {
            RectF r = filterRects.get(i);
            HudState.SelItem item = filterItems.get(i);
            boolean pressed = (widgetTapInside && capturedWidget == 100 + i);
            ui.drawAviationRect(c, r, pressed ? 0.22f : 0.05f, pressed ? 0.96f : 0.48f, 1.0f, false, 0f, 1f);

            Bitmap bmp = state.getUnitBitmap(client.rawBridge(), item.id);
            if (bmp != null && !bmp.isRecycled()) {
                float pad = ui.dp(3f);
                tmpRect.set(r.left + pad, r.top + pad, r.right - pad, r.bottom - pad);
                c.drawBitmap(bmp, null, tmpRect, bmpPaint);
            } else {
                String shortName = (item.name != null && !item.name.isEmpty())
                        ? (item.name.length() > 3 ? item.name.substring(0, 3) : item.name)
                        : item.id;
                ui.drawText(c, shortName, r.centerX(), r.centerY() - ui.dp(2f), 8.5f, 0.90f, false);
            }
            ui.drawMonoText(c, "×" + item.count, r.right - ui.dp(10f), r.bottom - ui.dp(6.5f),
                    8.0f, 0.96f, true);
        }
    }

    /** Live Layout Editor Overlay: dashed halo, live group-ring thickness preview, centerline snap line, pure-white panel. */
    private void drawEditModeOverlay(Canvas c) {
        int h = getHeight();

        // 1. Live wireframe preview of group annular ring thickness when editing [队] or ring-thickness slider
        if (editTarget == 1 || editDragKind == 11) {
            float rIn = groupFanInnerR();
            float rOut = groupFanOuterR();
            linePaint.setStrokeWidth(ui.dp(1.0f));
            linePaint.setColor(GlassStyle.whiteA(0.42f));
            c.drawCircle(groupCx, groupCy, rIn, linePaint);
            c.drawCircle(groupCx, groupCy, rOut, linePaint);
        }

        // 2. Dashed selection halo around active circular button + "自由拖动" hint
        float selX = (editTarget == 0) ? cancelCx : groupCx;
        float selY = (editTarget == 0) ? cancelCy : groupCy;
        float selR = (editTarget == 0) ? cancelR : groupR;
        c.drawCircle(selX, selY, selR + ui.dp(7f), dashSelectPaint);

        // 3. Centerline magnetic snap vertical cyan-white dashed guide + "中线已吸附" tag
        if (snapGuideActive) {
            c.drawLine(snapGuideX, insetT + ui.dp(12f), snapGuideX, h - insetB - ui.dp(12f), dashGuidePaint);
            float pfRight = state.playfieldRight(getWidth(), h);
            float tagY = clamp((cancelCy + groupCy) * 0.5f, insetT + ui.dp(210f), h - insetB - ui.dp(28f));
            float rawTagX = (snapGuideX + ui.dp(98f) > pfRight) ? (snapGuideX - ui.dp(56f)) : (snapGuideX + ui.dp(56f));
            float tagX = clamp(rawTagX, insetL + ui.dp(42f), Math.max(insetL + ui.dp(42f), pfRight - ui.dp(42f)));
            tmpRect.set(tagX - ui.dp(38f), tagY - ui.dp(11f), tagX + ui.dp(38f), tagY + ui.dp(11f));
            ui.drawAviationRect(c, tmpRect, 0.18f, 0.92f, 1.0f, false, 0f, 1f);
            ui.drawTintedText(c, "中线已吸附", tmpRect.centerX(), tmpRect.centerY(), 8.8f, 0xC8F6FF, 1.0f, true);
        }

        // 4. Top-center minimal pure-white right-angle floating tuning panel
        ui.drawAviationRect(c, editPanelRect, 0.14f, 0.78f, 1.15f, true, 5.0f, 1f);

        // Target selector tabs: 取消 × / 编队 队
        ui.drawAviationRect(c, editTabCancelRect,
                editTarget == 0 ? 0.28f : 0.04f, editTarget == 0 ? 1.0f : 0.44f, 1.1f, false, 0f, 1f);
        ui.drawText(c, "取消 ×", editTabCancelRect.centerX(), editTabCancelRect.centerY(),
                9.8f, editTarget == 0 ? 1.0f : 0.72f, editTarget == 0);

        ui.drawAviationRect(c, editTabGroupRect,
                editTarget == 1 ? 0.28f : 0.04f, editTarget == 1 ? 1.0f : 0.44f, 1.1f, false, 0f, 1f);
        ui.drawText(c, "编队 队", editTabGroupRect.centerX(), editTabGroupRect.centerY(),
                9.8f, editTarget == 1 ? 1.0f : 0.72f, editTarget == 1);

        // 3 live sliders: 圆钮直径 / 编队环厚度 / 待机透明度
        float curD = (editTarget == 0) ? cancelDDp : groupDDp;
        float curOp = (editTarget == 0) ? cancelIdleOp : groupIdleOp;

        String[] names = {"圆钮直径", "编队环厚", "待机透明"};
        float[] norms = {
                (curD - MIN_D_DP) / (MAX_D_DP - MIN_D_DP),
                (groupRingThickDp - MIN_RING_THICK_DP) / (MAX_RING_THICK_DP - MIN_RING_THICK_DP),
                (curOp - MIN_IDLE_OP) / (MAX_IDLE_OP - MIN_IDLE_OP)
        };
        String[] vals = {
                Math.round(curD) + "dp",
                Math.round(groupRingThickDp) + "dp",
                Math.round(curOp * 100f) + "%"
        };

        for (int i = 0; i < 3; i++) {
            RectF row = editSliderRowRects[i];
            RectF tr = editSliderTrackRects[i];
            float cy = row.centerY();
            boolean draggingThis = (editDragKind == 10 + i);

            ui.drawText(c, names[i], editPanelRect.left + ui.dp(40f), cy, 9.2f, 0.88f, false);

            // Track background
            trackPaint.setStrokeWidth(ui.dp(1.6f));
            trackPaint.setColor(GlassStyle.whiteA(0.32f));
            c.drawLine(tr.left, cy, tr.right, cy, trackPaint);

            // Active fill segment
            float kx = tr.left + tr.width() * clamp(norms[i], 0f, 1f);
            trackPaint.setStrokeWidth(ui.dp(2.0f));
            trackPaint.setColor(GlassStyle.whiteA(draggingThis ? 1.0f : 0.82f));
            c.drawLine(tr.left, cy, kx, cy, trackPaint);

            // Crisp white square reticle slider knob
            float kr = ui.dp(draggingThis ? 6.0f : 4.8f);
            tmpRect.set(kx - kr, cy - kr, kx + kr, cy + kr);
            ui.drawAviationRect(c, tmpRect, draggingThis ? 0.95f : 0.80f, 1.0f, 1.1f, false, 0f, 1f);

            ui.drawMonoText(c, vals[i], editPanelRect.right - ui.dp(26f), cy, 9.0f, 0.96f, draggingThis);
        }

        // Bottom 3 right-angle action buttons: 保存 / 重置 / 取消
        ui.drawAviationRect(c, editBtnSaveRect, 0.24f, 0.96f, 1.15f, false, 0f, 1f);
        ui.drawText(c, "保存", editBtnSaveRect.centerX(), editBtnSaveRect.centerY(), 9.8f, 1.0f, true);

        ui.drawAviationRect(c, editBtnResetRect, 0.08f, 0.68f, 1.0f, false, 0f, 1f);
        ui.drawText(c, "重置", editBtnResetRect.centerX(), editBtnResetRect.centerY(), 9.8f, 0.90f, false);

        ui.drawAviationRect(c, editBtnCancelRect, 0.08f, 0.68f, 1.0f, false, 0f, 1f);
        ui.drawText(c, "取消", editBtnCancelRect.centerX(), editBtnCancelRect.centerY(), 9.8f, 0.90f, false);
    }

    private void spawnRipple(float x, float y, int rgb) {
        if (ripples.size() >= 6) ripples.remove(0);
        Ripple rp = new Ripple();
        rp.x = x; rp.y = y; rp.age = 0f; rp.dur = 0.28f; rp.rgb = rgb;
        ripples.add(rp);
    }

    private void haptic(int type) {
        try {
            performHapticFeedback(type, HapticFeedbackConstants.FLAG_IGNORE_GLOBAL_SETTING);
        } catch (Throwable ignored) {}
    }
}
