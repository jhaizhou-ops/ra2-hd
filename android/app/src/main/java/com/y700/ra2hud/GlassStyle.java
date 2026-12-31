package com.y700.ra2hud;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.DashPathEffect;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;

/**
 * Scheme B — Aviation Clear-Frost White HUD rendering toolkit for Lenovo Legion Y700.
 * Zero dark heavy blocks, zero color blobs: ultra-transparent pure-white frost + crisp
 * pure-white precision wireframes + subtle dark contrast shadows for bright sand & dark fog.
 * Zero per-frame Paint/Path/RectF allocations.
 */
final class GlassStyle {
    final float density;

    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokeShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dashedPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint iconPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint iconShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint monoPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint monoBoldPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textBoldPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private final Path tmpPath = new Path();
    private final RectF outerRect = new RectF();
    private final RectF innerRect = new RectF();
    private final RectF tmpRect = new RectF();

    GlassStyle(float density) {
        this.density = Math.max(1.0f, density);

        fillPaint.setStyle(Paint.Style.FILL);

        strokePaint.setStyle(Paint.Style.STROKE);
        strokePaint.setStrokeCap(Paint.Cap.SQUARE);
        strokePaint.setStrokeJoin(Paint.Join.MITER);

        strokeShadowPaint.setStyle(Paint.Style.STROKE);
        strokeShadowPaint.setStrokeCap(Paint.Cap.SQUARE);
        strokeShadowPaint.setStrokeJoin(Paint.Join.MITER);

        dashedPaint.setStyle(Paint.Style.STROKE);
        dashedPaint.setStrokeCap(Paint.Cap.BUTT);
        dashedPaint.setPathEffect(new DashPathEffect(new float[]{dp(5f), dp(3.5f)}, 0f));

        iconPaint.setStyle(Paint.Style.STROKE);
        iconPaint.setStrokeCap(Paint.Cap.SQUARE);
        iconPaint.setStrokeJoin(Paint.Join.MITER);

        iconShadowPaint.setStyle(Paint.Style.STROKE);
        iconShadowPaint.setStrokeCap(Paint.Cap.SQUARE);
        iconShadowPaint.setStrokeJoin(Paint.Join.MITER);

        Typeface sans = Typeface.create("sans-serif-medium", Typeface.NORMAL);
        Typeface sansBold = Typeface.create("sans-serif", Typeface.BOLD);
        Typeface mono = Typeface.create("monospace", Typeface.NORMAL);
        Typeface monoBold = Typeface.create("monospace", Typeface.BOLD);

        initTextPaint(textPaint, sans);
        initTextPaint(textBoldPaint, sansBold);
        initTextPaint(monoPaint, mono);
        initTextPaint(monoBoldPaint, monoBold);
    }

    private void initTextPaint(Paint p, Typeface tf) {
        p.setTypeface(tf);
        p.setTextAlign(Paint.Align.CENTER);
        p.setShadowLayer(dp(2.0f), 0f, dp(0.75f), 0x99000000);
    }

    float dp(float v) {
        return v * density;
    }

    static int whiteA(float alpha) {
        int a = Math.max(0, Math.min(255, Math.round(255f * alpha)));
        return (a << 24) | 0x00FFFFFF;
    }

    static int argbA(int rgb, float alpha) {
        int a = Math.max(0, Math.min(255, Math.round(255f * alpha)));
        return (a << 24) | (rgb & 0x00FFFFFF);
    }

    private static float clamp01(float v) {
        return Math.max(0f, Math.min(1f, v));
    }

    /**
     * Draw an aviation circular instrument button with:
     * - ultra-transparent pure-white frost fill
     * - crisp outer pure-white wireframe ring (+ subtle dark shadow)
     * - delicate inner hairline ring (r - innerInsetDp)
     * - 4-way exterior precision reticle ticks at 0/90/180/270 deg
     */
    void drawAviationCircleButton(Canvas c, float cx, float cy, float radius,
                                  float fillAlpha, float borderAlpha, float borderDp,
                                  float innerRingAlpha, float innerInsetDp,
                                  float tickAlpha, float tickInDp, float tickOutDp,
                                  float overallAlpha) {
        if (overallAlpha <= 0.01f || radius <= 2f) return;

        // 1. Pure-white clear-frost body (zero dark fill)
        if (fillAlpha > 0.002f) {
            fillPaint.setColor(whiteA(fillAlpha * overallAlpha));
            c.drawCircle(cx, cy, radius, fillPaint);
        }

        // 2. Subtle dark contrast under-stroke + crisp pure-white outer ring
        float sw = dp(borderDp);
        strokeShadowPaint.setStrokeWidth(sw + dp(1.2f));
        strokeShadowPaint.setColor(argbA(0x000000, clamp01(borderAlpha * 0.42f * overallAlpha)));
        c.drawCircle(cx, cy, radius, strokeShadowPaint);

        strokePaint.setStrokeWidth(sw);
        strokePaint.setColor(whiteA(borderAlpha * overallAlpha));
        c.drawCircle(cx, cy, radius, strokePaint);

        // 3. Delicate inner hairline helper ring
        float innerR = radius - dp(innerInsetDp);
        if (innerRingAlpha > 0.005f && innerR > dp(6f)) {
            strokePaint.setStrokeWidth(dp(0.8f));
            strokePaint.setColor(whiteA(innerRingAlpha * overallAlpha));
            c.drawCircle(cx, cy, innerR, strokePaint);
        }

        // 4. 4-way precision crosshair reticle ticks (0 / 90 / 180 / 270 deg)
        if (tickAlpha > 0.005f) {
            float r0 = radius - dp(tickInDp);
            float r1 = radius + dp(tickOutDp);
            float tw = dp(1.1f);
            strokeShadowPaint.setStrokeWidth(tw + dp(1.0f));
            strokeShadowPaint.setColor(argbA(0x000000, clamp01(tickAlpha * 0.40f * overallAlpha)));
            drawFourWayTicks(c, cx, cy, r0, r1, strokeShadowPaint);

            strokePaint.setStrokeWidth(tw);
            strokePaint.setColor(whiteA(tickAlpha * overallAlpha));
            drawFourWayTicks(c, cx, cy, r0, r1, strokePaint);
        }
    }

    private static void drawFourWayTicks(Canvas c, float cx, float cy, float r0, float r1, Paint p) {
        c.drawLine(cx, cy - r0, cx, cy - r1, p); // 12 o'clock
        c.drawLine(cx + r0, cy, cx + r1, cy, p); // 3 o'clock
        c.drawLine(cx, cy + r0, cx, cy + r1, p); // 6 o'clock
        c.drawLine(cx - r0, cy, cx - r1, cy, p); // 9 o'clock
    }

    /**
     * Draw a pure-white right-angle (90-degree) aviation frame.
     * Supports zero-fill hollow mode (fillAlpha == 0) + optional exterior corner micro-brackets.
     */
    void drawAviationRect(Canvas c, RectF r, float fillAlpha, float borderAlpha,
                          float borderDp, boolean cornerBrackets, float bracketLenDp,
                          float overallAlpha) {
        if (overallAlpha <= 0.01f || r.width() <= 1f || r.height() <= 1f) return;

        if (fillAlpha > 0.002f) {
            fillPaint.setColor(whiteA(fillAlpha * overallAlpha));
            c.drawRect(r, fillPaint);
        }

        float sw = dp(borderDp);
        strokeShadowPaint.setStrokeWidth(sw + dp(1.3f));
        strokeShadowPaint.setColor(argbA(0x000000, clamp01(borderAlpha * 0.44f * overallAlpha)));
        c.drawRect(r, strokeShadowPaint);

        strokePaint.setStrokeWidth(sw);
        strokePaint.setColor(whiteA(borderAlpha * overallAlpha));
        c.drawRect(r, strokePaint);

        if (cornerBrackets && bracketLenDp > 0.5f) {
            float off = dp(3.0f);
            float len = dp(bracketLenDp);
            float x0 = r.left - off, y0 = r.top - off;
            float x1 = r.right + off, y1 = r.bottom + off;

            float bw = dp(1.2f);
            strokeShadowPaint.setStrokeWidth(bw + dp(1.1f));
            strokeShadowPaint.setColor(argbA(0x000000, clamp01(borderAlpha * 0.42f * overallAlpha)));
            drawCornerBrackets(c, x0, y0, x1, y1, len, strokeShadowPaint);

            strokePaint.setStrokeWidth(bw);
            strokePaint.setColor(whiteA(borderAlpha * overallAlpha));
            drawCornerBrackets(c, x0, y0, x1, y1, len, strokePaint);
        }
    }

    private static void drawCornerBrackets(Canvas c, float x0, float y0, float x1, float y1, float len, Paint p) {
        c.drawLine(x0, y0, x0 + len, y0, p);
        c.drawLine(x0, y0, x0, y0 + len, p);
        c.drawLine(x1, y0, x1 - len, y0, p);
        c.drawLine(x1, y0, x1, y0 + len, p);
        c.drawLine(x0, y1, x0 + len, y1, p);
        c.drawLine(x0, y1, x0, y1 - len, p);
        c.drawLine(x1, y1, x1 - len, y1, p);
        c.drawLine(x1, y1, x1, y1 - len, p);
    }

    /**
     * Draw a true concentric aviation clear-frost white annular arc sector.
     * - Idle: 10% pure-white frost + 64% pure-white 1.0dp border + tiny outer midpoint tick
     * - Active/selected: 32% pure-white frost + 100% pure-white 1.5dp border +
     *   2.3dp pure-white inner-arc highlight indicator at rInner + 2.5dp!
     */
    void drawAviationAnnularSector(Canvas c, float cx, float cy, float rInner, float rOuter,
                                   float startDeg, float sweepDeg, boolean active,
                                   boolean outerTick, float innerBarDp, float overallAlpha) {
        if (overallAlpha <= 0.01f || rOuter <= rInner + 1f || sweepDeg <= 0.5f) return;

        outerRect.set(cx - rOuter, cy - rOuter, cx + rOuter, cy + rOuter);
        innerRect.set(cx - rInner, cy - rInner, cx + rInner, cy + rInner);

        tmpPath.reset();
        tmpPath.arcTo(outerRect, startDeg, sweepDeg, true);
        tmpPath.arcTo(innerRect, startDeg + sweepDeg, -sweepDeg, false);
        tmpPath.close();

        float fillA = (active ? 0.32f : 0.10f) * overallAlpha;
        float borderA = (active ? 1.00f : 0.64f) * overallAlpha;
        float borderDp = active ? 1.5f : 1.0f;

        // 1. Pure-white frost fill
        fillPaint.setColor(whiteA(fillA));
        c.drawPath(tmpPath, fillPaint);

        // 2. Subtle dark contrast under-stroke + crisp pure-white border
        float sw = dp(borderDp);
        strokeShadowPaint.setStrokeWidth(sw + dp(1.2f));
        strokeShadowPaint.setColor(argbA(0x000000, clamp01(borderA * 0.42f)));
        c.drawPath(tmpPath, strokeShadowPaint);

        strokePaint.setStrokeWidth(sw);
        strokePaint.setColor(whiteA(borderA));
        c.drawPath(tmpPath, strokePaint);

        // 3. Outer arc midpoint micro precision tick
        if (outerTick) {
            double midRad = Math.toRadians(startDeg + sweepDeg * 0.5f);
            float cos = (float) Math.cos(midRad), sin = (float) Math.sin(midRad);
            float r0 = rOuter - dp(3.8f), r1 = rOuter;
            strokePaint.setStrokeWidth(dp(1.0f));
            strokePaint.setColor(whiteA((active ? 1.0f : 0.68f) * overallAlpha));
            c.drawLine(cx + cos * r0, cy + sin * r0, cx + cos * r1, cy + sin * r1, strokePaint);
        }

        // 4. Selected pure-white inner-arc highlight bar at rInner + 2.5dp
        if (active && innerBarDp > 0.1f) {
            float barR = rInner + dp(2.5f);
            tmpRect.set(cx - barR, cy - barR, cx + barR, cy + barR);
            strokePaint.setStrokeCap(Paint.Cap.BUTT);
            strokePaint.setStrokeWidth(dp(innerBarDp));
            strokePaint.setColor(whiteA(overallAlpha));
            float inset = Math.min(2.0f, sweepDeg * 0.12f);
            c.drawArc(tmpRect, startDeg + inset, Math.max(1f, sweepDeg - inset * 2f), false, strokePaint);
            strokePaint.setStrokeCap(Paint.Cap.SQUARE);
        }
    }

    /**
     * Draw the outer concentric pale-crimson dashed disband arc sector.
     * Idle: rgba(255,92,108,0.22) + dashed white-pink border.
     * Armed: rgba(255,92,108,0.48) + bright dashed white-pink border.
     */
    void drawDisbandAnnularSector(Canvas c, float cx, float cy, float rInner, float rOuter,
                                  float startDeg, float sweepDeg, boolean armed, float overallAlpha) {
        if (overallAlpha <= 0.01f || rOuter <= rInner + 1f || sweepDeg <= 0.5f) return;

        outerRect.set(cx - rOuter, cy - rOuter, cx + rOuter, cy + rOuter);
        innerRect.set(cx - rInner, cy - rInner, cx + rInner, cy + rInner);

        tmpPath.reset();
        tmpPath.arcTo(outerRect, startDeg, sweepDeg, true);
        tmpPath.arcTo(innerRect, startDeg + sweepDeg, -sweepDeg, false);
        tmpPath.close();

        float fillA = (armed ? 0.46f : 0.22f) * overallAlpha;
        fillPaint.setColor(argbA(0xFF5C6C, fillA));
        c.drawPath(tmpPath, fillPaint);

        dashedPaint.setStrokeWidth(dp(armed ? 1.5f : 1.15f));
        dashedPaint.setColor(argbA(armed ? 0xFFE6EA : 0xFFC4CC, (armed ? 0.96f : 0.78f) * overallAlpha));
        c.drawPath(tmpPath, dashedPaint);
    }

    /** Draw a crisp pure-white progress arc (e.g. overwrite charge or hold charge). */
    void drawWhiteProgressArc(Canvas c, float cx, float cy, float radius,
                              float startDeg, float sweepDeg, float strokeDp, float alpha) {
        if (alpha <= 0.01f || radius <= 1f || sweepDeg <= 0.5f) return;
        tmpRect.set(cx - radius, cy - radius, cx + radius, cy + radius);
        float sw = dp(strokeDp);
        strokeShadowPaint.setStrokeWidth(sw + dp(1.2f));
        strokeShadowPaint.setColor(argbA(0x000000, alpha * 0.45f));
        c.drawArc(tmpRect, startDeg, sweepDeg, false, strokeShadowPaint);

        strokePaint.setStrokeWidth(sw);
        strokePaint.setColor(whiteA(alpha));
        c.drawArc(tmpRect, startDeg, sweepDeg, false, strokePaint);
    }

    /** Draw a tiny pure-white micro indicator dot. */
    void drawWhiteDot(Canvas c, float cx, float cy, float radiusDp, float alpha) {
        if (alpha <= 0.01f) return;
        fillPaint.setColor(argbA(0x000000, alpha * 0.45f));
        c.drawCircle(cx, cy, dp(radiusDp + 0.6f), fillPaint);
        fillPaint.setColor(whiteA(alpha));
        c.drawCircle(cx, cy, dp(radiusDp), fillPaint);
    }

    // --- Typography ---

    void drawText(Canvas c, String text, float cx, float cy, float sp, float whiteAlpha, boolean bold) {
        if (text == null || text.isEmpty() || whiteAlpha <= 0.01f) return;
        Paint p = bold ? textBoldPaint : textPaint;
        p.setTextSize(dp(sp));
        p.setColor(whiteA(whiteAlpha));
        Paint.FontMetrics fm = p.getFontMetrics();
        float baseY = cy - (fm.ascent + fm.descent) * 0.5f;
        c.drawText(text, cx, baseY, p);
    }

    void drawMonoText(Canvas c, String text, float cx, float cy, float sp, float whiteAlpha, boolean bold) {
        if (text == null || text.isEmpty() || whiteAlpha <= 0.01f) return;
        Paint p = bold ? monoBoldPaint : monoPaint;
        p.setTextSize(dp(sp));
        p.setColor(whiteA(whiteAlpha));
        Paint.FontMetrics fm = p.getFontMetrics();
        float baseY = cy - (fm.ascent + fm.descent) * 0.5f;
        c.drawText(text, cx, baseY, p);
    }

    void drawTintedText(Canvas c, String text, float cx, float cy, float sp, int rgb, float alpha, boolean bold) {
        if (text == null || text.isEmpty() || alpha <= 0.01f) return;
        Paint p = bold ? textBoldPaint : textPaint;
        p.setTextSize(dp(sp));
        p.setColor(argbA(rgb, alpha));
        Paint.FontMetrics fm = p.getFontMetrics();
        float baseY = cy - (fm.ascent + fm.descent) * 0.5f;
        c.drawText(text, cx, baseY, p);
    }

    // --- Crisp Pure-White Aviation Vector Icons (with subtle dark contrast shadow) ---

    private void prepIcon(float strokeDp, float whiteAlpha) {
        float sw = dp(strokeDp);
        iconShadowPaint.setStrokeWidth(sw + dp(1.3f));
        iconShadowPaint.setColor(argbA(0x000000, clamp01(whiteAlpha * 0.48f)));
        iconPaint.setStrokeWidth(sw);
        iconPaint.setColor(whiteA(whiteAlpha));
    }

    /** Crisp right-angle pure-white X icon. */
    void drawIconX(Canvas c, float cx, float cy, float radDp, float strokeDp, float alpha) {
        float r = dp(radDp);
        prepIcon(strokeDp, alpha);
        c.drawLine(cx - r, cy - r, cx + r, cy + r, iconShadowPaint);
        c.drawLine(cx + r, cy - r, cx - r, cy + r, iconShadowPaint);
        c.drawLine(cx - r, cy - r, cx + r, cy + r, iconPaint);
        c.drawLine(cx + r, cy - r, cx - r, cy + r, iconPaint);
    }

    /** Crisp pure-white right-angle checkmark ✓ icon. */
    void drawIconCheck(Canvas c, float cx, float cy, float radDp, float strokeDp, float alpha) {
        float r = dp(radDp);
        tmpPath.reset();
        tmpPath.moveTo(cx - r * 0.92f, cy + r * 0.06f);
        tmpPath.lineTo(cx - r * 0.22f, cy + r * 0.72f);
        tmpPath.lineTo(cx + r * 0.98f, cy - r * 0.68f);
        prepIcon(strokeDp, alpha);
        c.drawPath(tmpPath, iconShadowPaint);
        c.drawPath(tmpPath, iconPaint);
    }

    void drawIconAMove(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.35f, alpha);
        drawAMoveGeom(c, cx, cy, r, iconShadowPaint);
        drawAMoveGeom(c, cx, cy, r, iconPaint);
    }

    private void drawAMoveGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawLine(cx - r, cy + r * 0.7f, cx + r * 0.8f, cy - r * 0.8f, p);
        c.drawLine(cx + r * 0.8f, cy - r * 0.8f, cx + r * 0.1f, cy - r * 0.8f, p);
        c.drawLine(cx + r * 0.8f, cy - r * 0.8f, cx + r * 0.8f, cy - r * 0.1f, p);
    }

    void drawIconForceFire(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.3f, alpha);
        drawCrosshairGeom(c, cx, cy, r, iconShadowPaint);
        drawCrosshairGeom(c, cx, cy, r, iconPaint);
    }

    private void drawCrosshairGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawCircle(cx, cy, r * 0.66f, p);
        c.drawLine(cx - r, cy, cx - r * 0.35f, cy, p);
        c.drawLine(cx + r * 0.35f, cy, cx + r, cy, p);
        c.drawLine(cx, cy - r, cx, cy - r * 0.35f, p);
        c.drawLine(cx, cy + r * 0.35f, cx, cy + r, p);
    }

    void drawIconForceMove(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.35f, alpha);
        drawChevronGeom(c, cx, cy, r, iconShadowPaint);
        drawChevronGeom(c, cx, cy, r, iconPaint);
    }

    private void drawChevronGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawLine(cx - r * 0.65f, cy - r * 0.5f, cx, cy + r * 0.15f, p);
        c.drawLine(cx + r * 0.65f, cy - r * 0.5f, cx, cy + r * 0.15f, p);
        c.drawLine(cx - r * 0.65f, cy + r * 0.1f, cx, cy + r * 0.75f, p);
        c.drawLine(cx + r * 0.65f, cy + r * 0.1f, cx, cy + r * 0.75f, p);
    }

    void drawIconGuard(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        tmpPath.reset();
        tmpPath.moveTo(cx, cy - r);
        tmpPath.lineTo(cx + r * 0.8f, cy - r * 0.45f);
        tmpPath.lineTo(cx + r * 0.65f, cy + r * 0.38f);
        tmpPath.lineTo(cx, cy + r);
        tmpPath.lineTo(cx - r * 0.65f, cy + r * 0.38f);
        tmpPath.lineTo(cx - r * 0.8f, cy - r * 0.45f);
        tmpPath.close();
        prepIcon(1.3f, alpha);
        c.drawPath(tmpPath, iconShadowPaint);
        c.drawPath(tmpPath, iconPaint);
    }

    void drawIconRepair(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.5f, alpha);
        c.drawLine(cx - r * 0.72f, cy, cx + r * 0.72f, cy, iconShadowPaint);
        c.drawLine(cx, cy - r * 0.72f, cx, cy + r * 0.72f, iconShadowPaint);
        c.drawLine(cx - r * 0.72f, cy, cx + r * 0.72f, cy, iconPaint);
        c.drawLine(cx, cy - r * 0.72f, cx, cy + r * 0.72f, iconPaint);
    }

    void drawIconSell(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.35f, alpha);
        drawSellGeom(c, cx, cy, r, iconShadowPaint);
        drawSellGeom(c, cx, cy, r, iconPaint);
    }

    private void drawSellGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawLine(cx, cy - r, cx, cy + r, p);
        c.drawLine(cx + r * 0.55f, cy - r * 0.55f, cx - r * 0.45f, cy - r * 0.55f, p);
        c.drawLine(cx - r * 0.45f, cy - r * 0.55f, cx - r * 0.45f, cy, p);
        c.drawLine(cx - r * 0.45f, cy, cx + r * 0.45f, cy, p);
        c.drawLine(cx + r * 0.45f, cy, cx + r * 0.45f, cy + r * 0.55f, p);
        c.drawLine(cx + r * 0.45f, cy + r * 0.55f, cx - r * 0.55f, cy + r * 0.55f, p);
    }

    void drawIconPrimary(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.35f, alpha);
        drawPrimaryGeom(c, cx, cy, r, iconShadowPaint);
        drawPrimaryGeom(c, cx, cy, r, iconPaint);
    }

    private void drawPrimaryGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawLine(cx, cy - r, cx, cy + r, p);
        c.drawLine(cx - r, cy, cx + r, cy, p);
        c.drawLine(cx - r * 0.6f, cy - r * 0.6f, cx + r * 0.6f, cy + r * 0.6f, p);
        c.drawLine(cx + r * 0.6f, cy - r * 0.6f, cx - r * 0.6f, cy + r * 0.6f, p);
    }

    void drawIconHome(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        tmpPath.reset();
        tmpPath.moveTo(cx - r, cy + r * 0.05f);
        tmpPath.lineTo(cx, cy - r * 0.9f);
        tmpPath.lineTo(cx + r, cy + r * 0.05f);
        tmpPath.moveTo(cx - r * 0.68f, cy - r * 0.1f);
        tmpPath.lineTo(cx - r * 0.68f, cy + r * 0.85f);
        tmpPath.lineTo(cx + r * 0.68f, cy + r * 0.85f);
        tmpPath.lineTo(cx + r * 0.68f, cy - r * 0.1f);
        prepIcon(1.3f, alpha);
        c.drawPath(tmpPath, iconShadowPaint);
        c.drawPath(tmpPath, iconPaint);
    }

    void drawIconAlert(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.45f, alpha);
        c.drawLine(cx, cy - r * 0.85f, cx, cy + r * 0.25f, iconShadowPaint);
        c.drawPoint(cx, cy + r * 0.72f, iconShadowPaint);
        c.drawLine(cx, cy - r * 0.85f, cx, cy + r * 0.25f, iconPaint);
        c.drawPoint(cx, cy + r * 0.72f, iconPaint);
    }

    void drawIconWaypoint(Canvas c, float cx, float cy, float radDp, float alpha) {
        float r = dp(radDp);
        prepIcon(1.3f, alpha);
        drawWaypointGeom(c, cx, cy, r, iconShadowPaint);
        drawWaypointGeom(c, cx, cy, r, iconPaint);
    }

    private void drawWaypointGeom(Canvas c, float cx, float cy, float r, Paint p) {
        c.drawCircle(cx - r * 0.6f, cy + r * 0.55f, r * 0.22f, p);
        c.drawCircle(cx + r * 0.6f, cy - r * 0.55f, r * 0.22f, p);
        c.drawLine(cx - r * 0.42f, cy + r * 0.38f, cx + r * 0.42f, cy - r * 0.38f, p);
    }
}
