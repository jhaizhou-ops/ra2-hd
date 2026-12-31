package org.vera20k

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt

// The HUD's building blocks, the iOS app's (ios/hud/HudViews.swift): icon
// keys and the bottom bar's cameo cells. The material is translucent black
// over the battlefield without a rim, so the field shows through every key;
// the side's colour fills a pressed or active key. Every key is at least
// 44 by 44 dp.

/** The HUD's colours, the original sidebar's: its text in the side's colour. */
internal data class HudPalette(val text: Int, val warning: Int) {
    /** Rims and fills an active key: the side's text colour. */
    val accent get() = text

    companion object {
        private const val Amber = 0xFFFFB627.toInt()

        /** `[Colors] SideText` of the built-in veraui.ini. */
        val Allied = HudPalette(0xFFA4D2FF.toInt(), Amber)
        val Soviet = HudPalette(0xFFFFFF00.toInt(), Amber)
        val Yuri = HudPalette(0xFFFFFF00.toInt(), Amber)

        fun forSide(side: String?): HudPalette = when (side) {
            "soviet" -> Soviet
            "yuri" -> Yuri
            else -> Allied
        }
    }
}

/** Anything the palette recolours. */
internal interface HudTinted {
    fun applyPalette(palette: HudPalette)
}

internal fun View.dp(value: Float) = value * resources.displayMetrics.density
internal fun View.dpi(value: Int) = (value * resources.displayMetrics.density).roundToInt()

/** The HUD's pictograms, drawn as strokes in a square of side `s` around (cx, cy). */
internal enum class HudGlyph {
    Base, Alert, Chat, Deploy, Guard, Stop, Scatter, ForceFire, ForceMove, Waypoint,
    Team, Repair, Sell, Primary, Cross, Check, Plus, SameType, Select;

    fun draw(canvas: Canvas, cx: Float, cy: Float, s: Float, paint: Paint) {
        val h = s / 2
        val path = Path()
        fun line(x0: Float, y0: Float, x1: Float, y1: Float) =
            canvas.drawLine(cx + x0 * h, cy + y0 * h, cx + x1 * h, cy + y1 * h, paint)
        fun poly(closed: Boolean, vararg points: Float) {
            path.reset()
            path.moveTo(cx + points[0] * h, cy + points[1] * h)
            for (i in 2 until points.size step 2) path.lineTo(cx + points[i] * h, cy + points[i + 1] * h)
            if (closed) path.close()
            canvas.drawPath(path, paint)
        }
        fun circle(x: Float, y: Float, r: Float) = canvas.drawCircle(cx + x * h, cy + y * h, r * h, paint)
        val style = paint.style
        when (this) {
            Base -> {
                paint.style = Paint.Style.FILL
                poly(true, -0.9f, -0.05f, 0f, -0.85f, 0.9f, -0.05f, 0.65f, -0.05f, 0.65f, 0.8f,
                    0.2f, 0.8f, 0.2f, 0.3f, -0.2f, 0.3f, -0.2f, 0.8f, -0.65f, 0.8f, -0.65f, -0.05f)
            }
            Alert -> {
                paint.style = Paint.Style.FILL
                poly(true, 0f, -0.9f, 0.95f, 0.8f, -0.95f, 0.8f)
                val fill = paint.color
                paint.color = Color.BLACK
                paint.style = Paint.Style.STROKE
                line(0f, -0.35f, 0f, 0.2f)
                circle(0f, 0.5f, 0.02f)
                paint.color = fill
            }
            Chat -> {
                paint.style = Paint.Style.FILL
                canvas.drawRoundRect(RectF(cx - 0.9f * h, cy - 0.75f * h, cx + 0.9f * h, cy + 0.45f * h),
                    0.35f * h, 0.35f * h, paint)
                poly(true, -0.55f, 0.3f, -0.6f, 0.9f, 0.05f, 0.35f)
            }
            Deploy -> {
                line(0f, -0.85f, 0f, 0.35f)
                poly(false, -0.45f, -0.1f, 0f, 0.35f, 0.45f, -0.1f)
                line(-0.75f, 0.8f, 0.75f, 0.8f)
            }
            Guard -> {
                paint.style = Paint.Style.FILL
                poly(true, 0f, -0.9f, 0.8f, -0.6f, 0.7f, 0.2f, 0f, 0.9f, -0.7f, 0.2f, -0.8f, -0.6f)
            }
            Stop -> {
                paint.style = Paint.Style.FILL
                canvas.drawRoundRect(RectF(cx - 0.65f * h, cy - 0.65f * h, cx + 0.65f * h, cy + 0.65f * h),
                    0.15f * h, 0.15f * h, paint)
            }
            Scatter -> {
                line(0f, -0.9f, 0f, 0.9f); line(-0.9f, 0f, 0.9f, 0f)
                poly(false, -0.3f, -0.6f, 0f, -0.9f, 0.3f, -0.6f)
                poly(false, -0.3f, 0.6f, 0f, 0.9f, 0.3f, 0.6f)
                poly(false, -0.6f, -0.3f, -0.9f, 0f, -0.6f, 0.3f)
                poly(false, 0.6f, -0.3f, 0.9f, 0f, 0.6f, 0.3f)
            }
            ForceFire -> {
                circle(0f, 0f, 0.6f)
                circle(0f, 0f, 0.2f)
                line(0f, -0.95f, 0f, -0.75f); line(0f, 0.75f, 0f, 0.95f)
                line(-0.95f, 0f, -0.75f, 0f); line(0.75f, 0f, 0.95f, 0f)
            }
            ForceMove -> {
                line(-0.7f, 0.7f, 0.7f, -0.7f)
                poly(false, -0.1f, -0.7f, 0.7f, -0.7f, 0.7f, 0.1f)
            }
            Waypoint -> {
                paint.style = Paint.Style.FILL
                circle(-0.7f, -0.6f, 0.17f); circle(0.7f, 0.6f, 0.17f)
                paint.style = Paint.Style.STROKE
                path.reset()
                path.moveTo(cx - 0.7f * h, cy - 0.6f * h)
                path.cubicTo(cx + 0.9f * h, cy - 0.6f * h, cx - 0.9f * h, cy + 0.6f * h, cx + 0.7f * h, cy + 0.6f * h)
                canvas.drawPath(path, paint)
            }
            Team -> {
                circle(-0.35f, -0.35f, 0.28f)
                path.reset()
                path.addArc(RectF(cx - 0.9f * h, cy + 0.05f * h, cx + 0.2f * h, cy + 1.1f * h), 180f, 180f)
                canvas.drawPath(path, paint)
                line(0.65f, -0.5f, 0.65f, 0.1f); line(0.35f, -0.2f, 0.95f, -0.2f)
            }
            Repair -> {
                line(-0.65f, 0.65f, 0.25f, -0.25f)
                path.reset()
                path.addArc(RectF(cx - 0.05f * h, cy - 0.85f * h, cx + 0.85f * h, cy + 0.05f * h), 100f, 300f)
                canvas.drawPath(path, paint)
            }
            Sell -> {
                circle(0f, 0f, 0.85f)
                val size = paint.textSize
                val align = paint.textAlign
                paint.style = Paint.Style.FILL
                paint.textSize = 1.2f * h
                paint.textAlign = Paint.Align.CENTER
                canvas.drawText("$", cx, cy + 0.42f * h, paint)
                paint.textSize = size
                paint.textAlign = align
            }
            Primary -> {
                paint.style = Paint.Style.FILL
                path.reset()
                for (i in 0 until 10) {
                    val r = if (i % 2 == 0) 0.95f else 0.4f
                    val a = Math.PI * (i / 5.0 - 0.5)
                    val x = cx + (r * h * Math.cos(a)).toFloat()
                    val y = cy + (r * h * Math.sin(a)).toFloat()
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                path.close()
                canvas.drawPath(path, paint)
            }
            Cross -> { line(-0.6f, -0.6f, 0.6f, 0.6f); line(-0.6f, 0.6f, 0.6f, -0.6f) }
            Check -> poly(false, -0.7f, 0f, -0.2f, 0.55f, 0.75f, -0.55f)
            Plus -> { line(0f, -0.7f, 0f, 0.7f); line(-0.7f, 0f, 0.7f, 0f) }
            SameType -> {
                canvas.drawRoundRect(RectF(cx - 0.8f * h, cy - 0.2f * h, cx + 0.3f * h, cy + 0.85f * h), 4f, 4f, paint)
                poly(false, -0.5f, -0.45f, 0.55f, -0.45f, 0.55f, 0.55f)
                poly(false, -0.2f, -0.75f, 0.85f, -0.75f, 0.85f, 0.25f)
            }
            Select -> {
                paint.style = Paint.Style.FILL
                poly(true, -0.55f, -0.85f, 0.6f, 0.15f, 0.05f, 0.2f, 0.35f, 0.8f, 0.1f, 0.9f,
                    -0.2f, 0.3f, -0.55f, 0.65f)
            }
        }
        paint.style = style
    }
}

/**
 * A key: a pictogram, a title, or both, at least 44 by 44 dp. A small badge in
 * its corner carries a count or a state; [hold] answers a long press with a
 * buzz.
 */
internal class HudKey(
    context: Context,
    private val title: String,
    private val glyph: HudGlyph? = null,
    private val showTitle: Boolean = glyph == null,
    private val action: () -> Unit,
) : View(context), HudTinted {
    private var palette = HudPalette.Allied
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        setShadowLayer(dp(1.5f), 0f, dp(1f), 0x99000000.toInt())
    }
    private val badgeFill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val badgeText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        color = Color.BLACK
        textAlign = Paint.Align.CENTER
    }
    private val press = PressTracker(this, { action() }, { hold?.let { held(it) } != null })

    /** Drawn in the palette's accent (an armed order, a team waiting for the selection). */
    var active = false
        set(value) { if (field != value) { field = value; invalidate() } }

    /** A count or a state in the top-right corner; null hides it. */
    var badge: String? = null
        set(value) { if (field != value) { field = value; invalidate() } }

    /** A long press, for the second meaning of a key (lock an order, a team's Join and Disband). */
    var hold: (() -> Unit)? = null

    init {
        contentDescription = title
        isClickable = true
        text.textSize = dp(14f)
        ink.strokeWidth = dp(2f)
        badgeText.textSize = dp(10f)
        applyPalette(palette)
    }

    private fun held(action: () -> Unit) {
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        action()
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        alpha = if (enabled) 1f else 0.35f
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val glyphW = if (glyph != null) dp(22f) else 0f
        val textW = if (showTitle) text.measureText(title) else 0f
        val gap = if (glyph != null && showTitle) dp(6f) else 0f
        val w = max(glyphW + gap + textW + dp(20f), dp(44f)).roundToInt()
        setMeasuredDimension(w, dpi(44))
    }

    override fun onTouchEvent(event: MotionEvent): Boolean = press.onTouch(event) || super.onTouchEvent(event)

    override fun onDraw(canvas: Canvas) {
        val down = active || isPressed
        fill.color = if (down) withAlpha(palette.accent, 0.45f) else withAlpha(Color.BLACK, 0.32f)
        val r = dp(8f)
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), r, r, fill)
        val color = if (down) Color.WHITE else palette.text
        ink.color = color
        text.color = color
        val cy = height / 2f
        if (glyph != null && showTitle) {
            val x = dp(10f)
            glyph.draw(canvas, x + dp(11f), cy, dp(18f), ink)
            canvas.drawText(title, x + dp(28f), cy - (text.ascent() + text.descent()) / 2, text)
        } else if (glyph != null) {
            glyph.draw(canvas, width / 2f, cy, dp(18f), ink)
        } else {
            val x = (width - text.measureText(title)) / 2
            canvas.drawText(title, x, cy - (text.ascent() + text.descent()) / 2, text)
        }
        badge?.let { label ->
            val bw = max(badgeText.measureText(label) + dp(6f), dp(14f))
            val rect = RectF(width - bw - dp(2f), dp(2f), width - dp(2f), dp(16f))
            canvas.drawRoundRect(rect, dp(7f), dp(7f), badgeFill)
            canvas.drawText(label, rect.centerX(), rect.centerY() - (badgeText.ascent() + badgeText.descent()) / 2, badgeText)
        }
    }

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        invalidate()
    }

    override fun applyPalette(palette: HudPalette) {
        this.palette = palette
        badgeFill.color = palette.warning
        invalidate()
    }
}

/** One cameo of a factory or the selection: what it shows and what it does. */
internal data class HudCameoData(
    val key: String,
    val title: String,
    val picture: String? = null,
    val enabled: Boolean = true,
    /** 0..1 while building or charging: the unfinished part is shaded by a clock wipe. */
    val progress: Double? = null,
    /** A word over the picture: Ready, On hold, a price. */
    val status: String? = null,
    /** How many are queued, or selected. */
    val count: Int = 0,
    /** Rimmed in the accent: ready to place. */
    val lit: Boolean = false,
    val tap: (() -> Unit)? = null,
    val hold: (() -> Unit)? = null,
)

/** A cameo cell, reused while the game updates a queue so progress never steals a pending long press. */
internal class HudCameo(context: Context) : View(context), HudTinted {
    private var current: HudCameoData? = null
    private var bitmap: Bitmap? = null
    private var palette = HudPalette.Allied
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val shade = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(Color.BLACK, 0.6f) }
    private val strip = Paint().apply { color = withAlpha(Color.BLACK, 0.55f) }
    private val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        textAlign = Paint.Align.CENTER
        setShadowLayer(dp(1.5f), 0f, dp(1f), 0x99000000.toInt())
    }
    private val countFill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val countText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        color = Color.BLACK
        textAlign = Paint.Align.CENTER
    }
    private val clip = Path()
    private val src = Rect()
    private val dst = RectF()
    private val press = PressTracker(this, { current?.tap?.invoke() }, {
        current?.hold?.let {
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            it()
        } != null
    })

    init {
        isClickable = true
        rim.strokeWidth = dp(2f)
        countText.textSize = dp(11f)
    }

    fun bind(data: HudCameoData, picture: Bitmap?) {
        current = data
        bitmap = picture
        isEnabled = data.enabled && data.tap != null
        alpha = if (isEnabled) 1f else 0.4f
        contentDescription = listOfNotNull(data.title, data.status, if (data.count > 1) "×${data.count}" else null)
            .joinToString(", ")
        invalidate()
    }

    override fun onTouchEvent(event: MotionEvent): Boolean = press.onTouch(event) || super.onTouchEvent(event)

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val data = current ?: return
        val w = width.toFloat()
        val h = height.toFloat()
        val r = dp(6f)
        clip.reset()
        clip.addRoundRect(0f, 0f, w, h, r, r, Path.Direction.CW)
        canvas.save()
        canvas.clipPath(clip)
        canvas.drawColor(withAlpha(Color.BLACK, 0.32f))
        val picture = bitmap
        if (picture != null) {
            // Aspect fill, centred.
            val scale = max(w / picture.width, h / picture.height)
            val sw = w / scale
            val sh = h / scale
            src.set(((picture.width - sw) / 2).roundToInt(), ((picture.height - sh) / 2).roundToInt(),
                ((picture.width + sw) / 2).roundToInt(), ((picture.height + sh) / 2).roundToInt())
            dst.set(0f, 0f, w, h)
            paint.alpha = if (isPressed) 153 else 255
            canvas.drawBitmap(picture, src, dst, paint)
        } else {
            label.color = palette.text
            label.textSize = dp(10f)
            drawWrapped(canvas, data.title, w, h)
        }
        data.progress?.takeIf { it < 1 }?.let { progress ->
            // The unfinished share, swept clockwise from twelve o'clock past the finished one.
            val radius = hypot(w, h)
            val start = -90f + 360f * progress.coerceAtLeast(0.0).toFloat()
            canvas.drawArc(w / 2 - radius, h / 2 - radius, w / 2 + radius, h / 2 + radius,
                start, 270f - start, true, shade)
        }
        data.status?.let { status ->
            canvas.drawRect(0f, h - dp(15f), w, h, strip)
            label.textSize = dp(11f)
            label.color = if (data.lit) palette.accent else palette.text
            canvas.drawText(status, w / 2, h - dp(15f) / 2 - (label.ascent() + label.descent()) / 2, label)
        }
        if (data.count > 1) {
            val text = data.count.toString()
            val cw = max(countText.measureText(text) + dp(6f), dp(14f))
            val rect = RectF(w - cw - dp(2f), dp(2f), w - dp(2f), dp(16f))
            countFill.color = palette.warning
            canvas.drawRoundRect(rect, dp(7f), dp(7f), countFill)
            canvas.drawText(text, rect.centerX(), rect.centerY() - (countText.ascent() + countText.descent()) / 2, countText)
        }
        canvas.restore()
        if (data.lit) {
            rim.color = palette.accent
            canvas.drawRoundRect(dp(1f), dp(1f), w - dp(1f), h - dp(1f), r, r, rim)
        }
    }

    /** The name, in up to three centred lines, when the picture has not come. */
    private fun drawWrapped(canvas: Canvas, title: String, w: Float, h: Float) {
        val lines = mutableListOf<String>()
        var rest = title
        while (rest.isNotEmpty() && lines.size < 3) {
            val n = label.breakText(rest, true, w - dp(6f), null).coerceAtLeast(1)
            lines += rest.substring(0, n)
            rest = rest.substring(n).trimStart()
        }
        val lineH = label.fontSpacing
        var y = h / 2 - lineH * (lines.size - 1) / 2 - (label.ascent() + label.descent()) / 2
        for (line in lines) {
            canvas.drawText(line, w / 2, y, label)
            y += lineH
        }
    }

    override fun applyPalette(palette: HudPalette) {
        this.palette = palette
        invalidate()
    }
}

/**
 * A tap and a 400 ms long press for a key or a cameo. A long press fires as
 * soon as it takes hold and swallows the release; `hold` says whether there
 * was one, and without it a slow press is still a tap, as a UIButton's is. A
 * finger that moves away gives the touch up (a scrolling bar takes it over).
 */
internal class PressTracker(
    private val view: View,
    private val tap: () -> Unit,
    private val hold: () -> Boolean,
    private val holdMs: Long = 400L,
) {
    private var downX = 0f
    private var downY = 0f
    private var fired = false
    private val slop = ViewConfiguration.get(view.context).scaledTouchSlop
    private val longPress = Runnable {
        if (view.isPressed && view.isEnabled && hold()) fired = true
    }

    fun onTouch(event: MotionEvent): Boolean {
        if (!view.isEnabled) return true
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x
                downY = event.y
                fired = false
                view.isPressed = true
                view.postDelayed(longPress, holdMs)
            }
            MotionEvent.ACTION_MOVE -> if (hypot(event.x - downX, event.y - downY) > slop) cancel()
            MotionEvent.ACTION_UP -> {
                val wasPressed = view.isPressed
                view.removeCallbacks(longPress)
                view.isPressed = false
                if (wasPressed && !fired) {
                    view.playSoundEffect(android.view.SoundEffectConstants.CLICK)
                    tap()
                }
            }
            MotionEvent.ACTION_CANCEL -> cancel()
        }
        return true
    }

    private fun cancel() {
        view.removeCallbacks(longPress)
        view.isPressed = false
    }
}

internal fun withAlpha(color: Int, alpha: Float): Int =
    (color and 0x00FFFFFF) or ((alpha * 255).roundToInt().coerceIn(0, 255) shl 24)
