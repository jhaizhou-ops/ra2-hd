package org.vera20k

import android.app.AlertDialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.RoundedCorner
import android.view.View
import android.view.View.MeasureSpec
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * Android's window layer over the match, the iOS app's (ios/hud/TouchHud.swift);
 * the engine still owns selection, orders, the original sidebar, the radar and
 * the camera. The battlefield keeps every touch the controls do not take: one
 * finger taps and draws the select box, a long press adds to the selection or
 * shows a card, two fingers pan, pinch and, with a tap, cancel.
 *
 * The original sidebar floats down the right edge, translucent. Down the left
 * edge, under Base, the team keys 1 to 5 stay. Along the bottom, only while
 * something of the player's is selected, a bar holds what it can do: units'
 * types and orders, a factory's cameos and prices, a building's repair and
 * sell. Every key is small and translucent, without a frame.
 */
internal class TouchHud(
    context: Context,
    private val readState: () -> String?,
    private val sendCommand: (String) -> Unit,
    private val readPicture: (String) -> IntArray?,
) : FrameLayout(context), GameHud {
    override val view: View get() = this

    private val main = Handler(Looper.getMainLooper())
    private var foreground = false
    private var state = JSONObject()
    private var lastWire = ""
    private var playing = false
    private var chatDialog: AlertDialog? = null
    private var hardwarePress = false
    /** The cutout and rounded-corner safe area the controls keep inside. */
    private val cutout = Rect()
    private val hitRect = Rect()
    private val bitmaps = mutableMapOf<String, Bitmap?>()
    private val waitingPictures = mutableSetOf<String>()
    private var cells = emptyList<HudCameo>()
    private var cellKeys = emptyList<String>()
    private var appliedPalette = HudPalette.Allied
    private var lastSafeWire = ""
    /** The empty team keys are lit, waiting for the selection: the bar's Team key. */
    private var teamHint = false
    /** The team key tapped last and when: a second tap soon after jumps there. */
    private var lastTeamTap: Pair<Int, Long>? = null
    /** The team whose Join and Disband keys are open. */
    private var poppedTeam: Int? = null

    /** A tablet, not a phone: larger cameos. */
    private val wideScreen get() = resources.configuration.smallestScreenWidthDp >= 600
    private val cameoW get() = dpi(if (wideScreen) 66 else 55)
    private val cameoH get() = dpi(if (wideScreen) 53 else 44)
    private val gap get() = dpi(4)
    private val margin get() = dpi(6)

    // Controls

    private fun str(id: Int) = context.getString(id)

    private val event = HudKey(context, str(R.string.hud_alert), HudGlyph.Alert) { command("event") }
    private val chat = HudKey(context, str(R.string.hud_chat), HudGlyph.Chat) { openChat() }
    private val mapTools = stack(true, HudKey(context, str(R.string.hud_base), HudGlyph.Base) { command("base") }, event, chat)

    private val teamKeys = (1..5).map { team ->
        HudKey(context, team.toString()) { tapTeam(team) }.apply {
            contentDescription = context.getString(R.string.hud_team_number, team)
            hold = { popTeam(team) }
        }
    }
    private val teamColumn = stack(false, *teamKeys.toTypedArray())
    private val joinKey = HudKey(context, str(R.string.hud_join), HudGlyph.Plus, showTitle = true) {
        poppedTeam?.let { command("group", "n" to it, "add" to true) }
        closeTeamPopup()
    }
    private val disbandKey = HudKey(context, str(R.string.hud_disband), HudGlyph.Cross, showTitle = true) {
        poppedTeam?.let { command("group", "n" to it, "clear" to true) }
        closeTeamPopup()
    }
    private val teamPopup = stack(true, joinKey, disbandKey)

    private val forceFire = orderKey("forceFire", R.string.hud_force_fire, HudGlyph.ForceFire, lockable = true)
    private val forceMove = orderKey("forceMove", R.string.hud_force_move, HudGlyph.ForceMove, lockable = true)
    private val waypoint = orderKey("waypoint", R.string.hud_waypoint, HudGlyph.Waypoint)
    private val deployKey = orderKey("deploy", R.string.hud_deploy, HudGlyph.Deploy)
    private val teamKey = HudKey(context, str(R.string.hud_make_team), HudGlyph.Team) {
        teamHint = !teamHint
        render()
    }
    private val unitKeys = listOf(
        deployKey,
        orderKey("guard", R.string.hud_guard, HudGlyph.Guard),
        orderKey("stop", R.string.hud_stop, HudGlyph.Stop),
        orderKey("scatter", R.string.hud_scatter, HudGlyph.Scatter),
        forceFire, forceMove, waypoint, teamKey,
    )
    private val primaryKey = HudKey(context, str(R.string.hud_primary), HudGlyph.Primary) {
        command("building", "action" to "primary")
    }
    private val buildingKeys = listOf(
        HudKey(context, str(R.string.hud_repair_selected), HudGlyph.Repair) { command("building", "action" to "repair") },
        HudKey(context, str(R.string.hud_sell_selected), HudGlyph.Sell) { command("building", "action" to "sell") },
        primaryKey,
    )
    private val deselectKey = HudKey(context, str(R.string.hud_deselect), HudGlyph.Cross) { command("deselect") }
    private val cellStack = stack(true)
    private val barStack = stack(true, cellStack, *unitKeys.toTypedArray(), *buildingKeys.toTypedArray(), deselectKey)
    /** The bottom bar scrolls sideways when a factory has more to build than fits. */
    private val bar = HorizontalScrollView(context).apply {
        isHorizontalScrollBarEnabled = false
        overScrollMode = OVER_SCROLL_NEVER
        addView(barStack)
    }

    private val aim = stack(true,
        HudKey(context, str(R.string.hud_confirm), HudGlyph.Check, showTitle = true) { command("confirm") },
        HudKey(context, str(R.string.hud_cancel), HudGlyph.Cross, showTitle = true) { command("cancelAim") },
    )
    private val infoName = HudLabel(context)
    private val infoType = HudKey(context, str(R.string.hud_select_all_type), HudGlyph.SameType, showTitle = true) {
        state.optJSONObject("info")?.let { command("selectAllType", "id" to it.optString("type")) }
    }
    private val infoSelect = HudKey(context, str(R.string.hud_select), HudGlyph.Select, showTitle = true) {
        state.optJSONObject("info")?.let { command("selectObject", "id" to it.optLong("id")) }
    }
    private val info = HudPanel(context).apply {
        orientation = LinearLayout.VERTICAL
        addView(infoName)
        addView(stack(true, infoSelect, infoType,
            HudKey(context, str(R.string.hud_close), HudGlyph.Cross) { command("closeInfo") }))
    }
    private val controls get() = listOf(mapTools, teamColumn, bar, aim, info, teamPopup)

    private val poll = object : Runnable {
        override fun run() {
            if (!foreground) return
            val wire = readState().orEmpty()
            if (wire != lastWire) {
                lastWire = wire
                state = if (wire.isEmpty()) JSONObject() else runCatching { JSONObject(wire) }.getOrDefault(JSONObject())
                val nowPlaying = state.optInt("v") == 1 && state.optBoolean("inGame")
                if (playing && !nowPlaying) resetMatch()
                playing = nowPlaying
                render()
            } else if (isShown && waitingPictures.isNotEmpty()) {
                render()
            }
            main.postDelayed(this, if (playing && !state.isNull("aim")) 33L else if (playing) 100L else 250L)
        }
    }

    init {
        visibility = GONE
        // One finger per control; a second one joins the first one's target
        // (the activity's content does not split the stream either).
        isMotionEventSplittingEnabled = false
        controls.forEach { addView(it, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT)) }
        teamPopup.visibility = GONE
        retint(this, appliedPalette)
        setOnApplyWindowInsetsListener { _, insets ->
            updateSafeInsets(insets)
            placeControls()
            insets
        }
    }

    // Life cycle

    override fun setForeground(resumed: Boolean) {
        foreground = resumed
        main.removeCallbacks(poll)
        if (resumed) {
            lastWire = ""
            lastSafeWire = ""
            main.post(poll)
        } else {
            visibility = GONE
            chatDialog?.dismiss()
            hardwarePress = false
        }
    }

    override fun onDetachedFromWindow() {
        setForeground(false)
        super.onDetachedFromWindow()
    }

    /** A mouse or stylus keeps its native path unless its press started on a control. */
    override fun ownsHardwarePress(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            hardwarePress = isShown && (event.buttonState and MotionEvent.BUTTON_SECONDARY) == 0 &&
                (event.buttonState and MotionEvent.BUTTON_TERTIARY) == 0 && controls.any { child ->
                    child.isShown && child.getGlobalVisibleRect(hitRect) &&
                        hitRect.contains(event.rawX.toInt(), event.rawY.toInt())
                }
        }
        val owned = hardwarePress
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            hardwarePress = false
        }
        return owned
    }

    // Touch routing

    /**
     * Only a touch that lands on a control or the bar belongs to the overlay;
     * the rest fall through to the game view under it. A touch anywhere else
     * closes the team's Join and Disband keys.
     */
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN && poppedTeam != null) {
            val inPopup = teamPopup.getGlobalVisibleRect(hitRect) &&
                hitRect.contains(event.rawX.toInt(), event.rawY.toInt())
            if (!inPopup) closeTeamPopup()
        }
        return super.dispatchTouchEvent(event)
    }

    // Layout

    private fun updateSafeInsets(insets: WindowInsets?) {
        if (insets == null || Build.VERSION.SDK_INT < 28) return
        val display = insets.displayCutout
        var left = display?.safeInsetLeft ?: 0
        var top = display?.safeInsetTop ?: 0
        var right = display?.safeInsetRight ?: 0
        var bottom = display?.safeInsetBottom ?: 0
        if (Build.VERSION.SDK_INT >= 31) {
            fun radius(position: Int): Int = insets.getRoundedCorner(position)?.radius ?: 0
            val topLeft = radius(RoundedCorner.POSITION_TOP_LEFT)
            val topRight = radius(RoundedCorner.POSITION_TOP_RIGHT)
            val bottomLeft = radius(RoundedCorner.POSITION_BOTTOM_LEFT)
            val bottomRight = radius(RoundedCorner.POSITION_BOTTOM_RIGHT)
            // A corner's radius keeps the keys off its curve; only the sides
            // clear it, as iOS's safe area does in landscape.
            left = maxOf(left, (maxOf(topLeft, bottomLeft) * 0.3f).roundToInt())
            right = maxOf(right, (maxOf(topRight, bottomRight) * 0.3f).roundToInt())
        }
        cutout.set(left, top, right, bottom)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        placeControls()
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        reportSafeArea()
    }

    private fun measured(view: View): Pair<Int, Int> {
        val spec = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        view.measure(spec, spec)
        return view.measuredWidth to view.measuredHeight
    }

    /** The original sidebar, in pixels, while the engine draws it. */
    private fun columnRect(): Rect? {
        val column = state.optJSONArray("column")?.takeIf { it.length() >= 4 } ?: return null
        val x = (column.optDouble(0) * width).roundToInt()
        val y = (column.optDouble(1) * height).roundToInt()
        return Rect(x, y, x + (column.optDouble(2) * width).roundToInt(), y + (column.optDouble(3) * height).roundToInt())
    }

    /**
     * Base, Alert and Chat at the top left with the team keys under them; the
     * bar against the bottom between them and the sidebar. The keys keep
     * inside the safe area.
     */
    private fun placeControls() {
        if (width <= 0 || height <= 0) return
        updateSafeInsets(rootWindowInsets)
        val start = cutout.left + gap
        val upper = cutout.top + gap
        val floor = height - maxOf(cutout.bottom, gap)
        val right = (columnRect()?.left ?: (width - cutout.right)) - gap

        val (mapW, mapH) = measured(mapTools)
        place(mapTools, start, upper, mapW, mapH)
        val (teamW, teamH) = measured(teamColumn)
        val teamTop = upper + mapH + gap
        place(teamColumn, start, teamTop, teamW, teamH)
        val teamBottom = teamTop + teamH
        poppedTeam?.let { team ->
            val key = teamKeys.getOrNull(team - 1) ?: return@let
            val (w, h) = measured(teamPopup)
            val keyMid = teamTop + key.top + key.height / 2
            place(teamPopup, start + teamW + gap, keyMid - h / 2, w, h)
        }

        // The bar starts right of the team keys unless it lies below them.
        val (contentW, contentH) = measured(barStack)
        val barTop = floor - contentH
        val barStart = if (barTop < teamBottom + gap) start + teamW + gap else start
        val barW = minOf(contentW, maxOf(right - barStart, 0))
        place(bar, barStart, barTop, barW, contentH)

        val (infoW, infoH) = measured(info)
        val infoFloor = if (bar.visibility == VISIBLE) barTop - gap else floor
        val infoStart = if (infoFloor - infoH < teamBottom + gap) start + teamW + gap else start
        place(info, infoStart, infoFloor - infoH, infoW, infoH)
        placeAim(upper, height - floor)
    }

    /**
     * The confirm/cancel row above the aimed target: the building's SHP or the
     * superweapon icon, moved aside from the controls and the sidebar; the
     * bottom centre only when the engine publishes no target rectangle.
     */
    private fun placeAim(upper: Int, lower: Int) {
        val (w, h) = measured(aim)
        val json = state.optJSONObject("aimAt")
        if (!state.isNull("aim") && json != null) {
            val anchor = AimAnchor(
                json.optDouble("x", 0.0).toFloat(), json.optDouble("y", 0.0).toFloat(),
                json.optDouble("w", 0.0).toFloat(), json.optDouble("h", 0.0).toFloat(),
                json.optDouble("fieldX", 0.0).toFloat(), json.optDouble("fieldY", 0.0).toFloat(),
                json.optDouble("fieldW", 0.0).toFloat(), json.optDouble("fieldH", 0.0).toFloat(),
            )
            val rect = aimRect(anchor, width, height, w, h, cutout.left, cutout.right, upper, margin, aimObstacles())
            place(aim, rect.left, rect.top, rect.width, rect.height)
        } else {
            place(aim, (width - w) / 2, height - lower - dpi(49) - h, w, h)
        }
    }

    /** The controls the aim row must not cover, the sidebar included. */
    private fun aimObstacles(): List<AimRect> {
        val obstacles = mutableListOf<AimRect>()
        columnRect()?.let { obstacles += AimRect(it.left, it.top, it.width(), it.height()) }
        for (view in listOf(mapTools, teamColumn)) {
            if (view.visibility != VISIBLE) continue
            val lp = view.layoutParams as LayoutParams
            obstacles += AimRect(lp.leftMargin, lp.topMargin, lp.width, lp.height)
        }
        return obstacles
    }

    private fun place(view: View, left: Int, top: Int, w: Int, h: Int) {
        val old = view.layoutParams as? LayoutParams
        if (old != null && old.width == w && old.height == h && old.leftMargin == left && old.topMargin == top) return
        view.layoutParams = LayoutParams(w, h, Gravity.TOP or Gravity.LEFT).apply { setMargins(left, top, 0, 0) }
    }

    // Rendering

    private fun render() {
        applyPalette(state.optString("side", "allied"))
        val visible = foreground && playing && !state.optBoolean("menu")
        show(this, visible)
        if (!visible) return
        val replay = state.optBoolean("replay")
        val observer = state.optBoolean("observer") || replay
        val aiming = !state.isNull("aim")
        show(chat, !replay)
        show(event, state.optJSONArray("alert") != null)
        show(aim, aiming && !observer)
        show(teamColumn, !observer)
        if (observer) closeTeamPopup()
        renderBar(observer || aiming)
        renderTeams()
        renderInfo(if (aiming) null else state.optJSONObject("info"))
        placeControls()
        if (!isLayoutRequested) reportSafeArea()
    }

    /**
     * The bottom bar: the selection's types and orders, or a selected
     * building's cameos and keys, while something of the player's is selected.
     */
    private fun renderBar(hidden: Boolean) {
        val owned = state.optJSONArray("selection").objects().filter { !it.optBoolean("building") && it.optBoolean("mine") }
        val units = owned.isNotEmpty()
        val building = if (units) null else state.optJSONObject("building")
        show(bar, !hidden && (units || building != null))
        if (!units) teamHint = false
        if (bar.visibility != VISIBLE) return
        unitKeys.forEach { show(it, units) }
        show(deployKey, owned.any { it.optBoolean("deploy") })
        buildingKeys.forEach { show(it, building != null) }
        show(primaryKey, building?.optBoolean("factory") == true)
        for ((key, view) in listOf("forceFire" to forceFire, "forceMove" to forceMove)) {
            view.active = state.optBoolean(key)
            view.badge = if (state.optString("orderLock") == key) "🔒" else null
        }
        waypoint.active = state.optBoolean("planning")
        teamKey.active = teamHint

        val data = if (units) {
            owned.map { selected ->
                val id = selected.optString("id")
                HudCameoData(
                    key = "unit:$id", title = selected.optString("name", id), picture = id,
                    count = selected.optInt("count"),
                    tap = { command("selectType", "id" to id) },
                    hold = { command("selectAllType", "id" to id) })
            }
        } else {
            val makes = building?.optJSONArray("makes")?.let { array -> (0 until array.length()).map(array::optString) }
                .orEmpty().toSet()
            state.optJSONArray("items").objects().filter { it.optString("kind") in makes }.map(::buildCameo)
        }
        val keys = data.map { it.key }
        if (keys != cellKeys) {
            cellStack.removeAllViews()
            cells = data.map {
                HudCameo(context).also { cell ->
                    cell.applyPalette(appliedPalette)
                    cellStack.addView(cell, LinearLayout.LayoutParams(cameoW, cameoH).apply { marginEnd = gap })
                }
            }
            if (!units) bar.scrollTo(0, 0)
            cellKeys = keys
        }
        data.zip(cells).forEach { (cameo, cell) -> cell.bind(cameo, cameo.picture?.let(::picture)) }
        show(cellStack, cells.isNotEmpty())
    }

    /** A factory's cameo: its clock wipe, and its price until it is ready. */
    private fun buildCameo(item: JSONObject): HudCameoData {
        val id = item.optString("id")
        val count = item.optInt("queued")
        val busy = item.optBoolean("building")
        val hold = item.optBoolean("hold")
        val ready = item.optBoolean("ready")
        return HudCameoData(
            key = "item:$id", title = item.optString("name", id), picture = id,
            enabled = item.optBoolean("enabled") || ready || busy || hold || count > 0,
            progress = if (busy || hold) item.optDouble("progress", 0.0) else null,
            status = when {
                ready -> str(R.string.hud_ready)
                hold -> str(R.string.hud_held)
                else -> context.getString(R.string.hud_price, item.optInt("cost"))
            },
            count = count, lit = ready,
            tap = { command("cameo", "id" to id) },
            hold = { command("cameo", "id" to id, "right" to true) })
    }

    /** The team keys' counts; while the bar's Team key is on, the empty ones are lit. */
    private fun renderTeams() {
        teamKeys.forEachIndexed { index, key ->
            val size = teamSize(index + 1)
            key.badge = if (size > 0) size.toString() else null
            key.active = teamHint && size == 0
        }
        joinKey.isEnabled = hasSelection
        disbandKey.isEnabled = poppedTeam?.let { teamSize(it) > 0 } ?: false
    }

    private fun teamSize(team: Int) = state.optJSONArray("groups")?.optInt(team - 1) ?: 0

    private val hasSelection
        get() = state.optJSONArray("selection").objects().any { !it.optBoolean("building") && it.optBoolean("mine") }

    /**
     * A tap selects the team, or makes the selection the team when it is
     * empty; a second tap soon after selects it and moves the camera there.
     */
    private fun tapTeam(team: Int) {
        val now = SystemClock.uptimeMillis()
        val last = lastTeamTap
        if (last != null && last.first == team && now - last.second < 350L) {
            lastTeamTap = null
            command("group", "n" to team, "center" to true)
        } else {
            lastTeamTap = team to now
            if (teamSize(team) == 0) {
                if (hasSelection) {
                    command("group", "n" to team, "assign" to true)
                    teamHint = false
                }
            } else {
                command("group", "n" to team)
            }
        }
        render()
    }

    /** A long press on a team key opens its Join and Disband keys beside it. */
    private fun popTeam(team: Int) {
        lastTeamTap = null
        poppedTeam = team
        teamPopup.visibility = VISIBLE
        teamPopup.bringToFront()
        render()
    }

    private fun closeTeamPopup() {
        poppedTeam = null
        teamPopup.visibility = GONE
    }

    private fun renderInfo(objectInfo: JSONObject?) {
        show(info, objectInfo != null)
        if (objectInfo == null) return
        val name = objectInfo.optString("name", objectInfo.optString("type"))
        val cost = if (objectInfo.isNull("cost")) "" else " · " + context.getString(R.string.hud_money, objectInfo.optInt("cost"))
        infoName.text = name + "\n" +
            context.getString(R.string.hud_health_values, objectInfo.optInt("hp"), objectInfo.optInt("max")) + cost
        val mine = objectInfo.optBoolean("mine")
        show(infoSelect, mine)
        show(infoType, mine)
    }

    private fun applyPalette(side: String) {
        val next = HudPalette.forSide(side)
        if (next == appliedPalette) return
        appliedPalette = next
        retint(this, next)
    }

    private fun retint(view: View, palette: HudPalette) {
        (view as? HudTinted)?.applyPalette(palette)
        if (view is ViewGroup) for (index in 0 until view.childCount) retint(view.getChildAt(index), palette)
    }

    // Reports to the engine

    /** The safe rect, so the superweapon timer lines end at its bottom right. Sent only when it changes. */
    private fun reportSafeArea() {
        if (!foreground || !playing || state.optBoolean("menu") || width <= 0 || height <= 0) return
        val left = cutout.left
        val top = cutout.top
        val right = width - cutout.right
        val bottom = height - cutout.bottom
        if (right <= left || bottom <= top) return
        val wire = "$left,$top,$right,$bottom,$width,$height"
        if (wire == lastSafeWire) return
        lastSafeWire = wire
        command("safe",
            "x" to left.toDouble() / width, "y" to top.toDouble() / height,
            "w" to (right - left).toDouble() / width, "h" to (bottom - top).toDouble() / height)
    }

    // Pictures

    private fun picture(id: String): Bitmap? {
        if (bitmaps.containsKey(id)) return bitmaps[id]
        val data = readPicture(id)
        if (data == null) {
            waitingPictures.add(id)
            return null
        }
        waitingPictures.remove(id)
        val w = data.getOrNull(0) ?: 0
        val h = data.getOrNull(1) ?: 0
        val bitmap = if (w > 0 && h > 0 && w.toLong() * h == data.size.toLong() - 2L) {
            Bitmap.createBitmap(data, 2, w, w, h, Bitmap.Config.ARGB_8888)
        } else null
        bitmaps[id] = bitmap
        return bitmap
    }

    // Commands

    private fun command(name: String, vararg params: Pair<String, Any>) {
        if (!foreground || !playing || state.optBoolean("menu")) return
        val json = JSONObject().put("c", name)
        params.forEach { (key, value) -> json.put(key, value) }
        sendCommand(json.toString())
    }

    private fun orderKey(id: String, label: Int, glyph: HudGlyph, lockable: Boolean = false) =
        HudKey(context, str(label), glyph) { command("order", "order" to id) }.apply {
            if (lockable) hold = { command("order", "order" to id, "lock" to (state.optString("orderLock") != id)) }
        }

    private fun openChat() {
        if (chatDialog != null) return
        val input = EditText(context).apply {
            setSingleLine(true)
            imeOptions = EditorInfo.IME_ACTION_SEND
        }
        val dialog = AlertDialog.Builder(context, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(R.string.hud_chat).setView(input)
            .setNegativeButton(R.string.hud_cancel, null)
            .setPositiveButton(R.string.hud_send) { _, _ -> sendChat(input) }.create()
        input.setOnEditorActionListener { _, id, _ ->
            if (id != EditorInfo.IME_ACTION_SEND) false else {
                sendChat(input)
                dialog.dismiss()
                true
            }
        }
        dialog.setOnDismissListener { chatDialog = null }
        chatDialog = dialog
        dialog.show()
        input.requestFocus()
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
    }

    private fun sendChat(input: EditText) {
        val line = input.text.toString().trim()
        if (line.isNotEmpty()) command("chat", "text" to line)
    }

    private fun resetMatch() {
        cellStack.removeAllViews()
        cells = emptyList()
        cellKeys = emptyList()
        teamHint = false
        lastTeamTap = null
        closeTeamPopup()
        lastSafeWire = ""
        bitmaps.clear()
        waitingPictures.clear()
        chatDialog?.dismiss()
    }

    private fun stack(horizontal: Boolean, vararg views: View) = LinearLayout(context).apply {
        orientation = if (horizontal) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        gravity = if (horizontal) Gravity.CENTER_VERTICAL else Gravity.CENTER_HORIZONTAL
        views.forEachIndexed { index, child ->
            addView(child, LinearLayout.LayoutParams(
                if (horizontal) LayoutParams.WRAP_CONTENT else LayoutParams.MATCH_PARENT,
                LayoutParams.WRAP_CONTENT,
            ).apply {
                if (index < views.size - 1) {
                    if (horizontal) marginEnd = dpi(4) else bottomMargin = dpi(4)
                }
            })
        }
    }

    private fun show(view: View, visible: Boolean) {
        val next = if (visible) VISIBLE else GONE
        if (view.visibility != next) view.visibility = next
    }
}

private fun JSONArray?.objects(): List<JSONObject> =
    if (this == null) emptyList() else (0 until length()).mapNotNull(::optJSONObject)

/** Text on the info card: semibold, with a soft shadow, not a control (a touch on it plays the battlefield). */
internal class HudLabel(context: Context) : android.widget.TextView(context), HudTinted {
    init {
        textSize = 13f
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        setShadowLayer(dp(1.5f), 0f, dp(1f), 0x99000000.toInt())
        setPadding(dpi(10), dpi(4), dpi(10), dpi(4))
        minHeight = dpi(44)
        gravity = Gravity.CENTER_VERTICAL
    }

    override fun applyPalette(palette: HudPalette) = setTextColor(palette.text)
}

/** A panel with a stack inside (the info card): translucent black, rounded. */
internal class HudPanel(context: Context) : LinearLayout(context) {
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(Color.BLACK, 0.42f) }

    init {
        setWillNotDraw(false)
        setPadding(dpi(4), dpi(4), dpi(4), dpi(4))
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), dp(8f), dp(8f), fill)
    }
}
