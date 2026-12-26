// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.ActivityManager
import android.app.ActivityOptions
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.graphics.Point
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.Display
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/** What [RearPolicy] decides on. */
data class RearState(
    /** V-Musik settings > Rear screen, or sent there from the player. */
    val on: Boolean,
    /** This phone has a screen on its back. */
    val hasScreen: Boolean,
    /** A song is loaded (playing or paused). */
    val hasSong: Boolean,
    val playing: Boolean,
    /** The page is on the rear screen now. */
    val showing: Boolean,
    /** HyperOS refuses every page of an app there while the phone is locked. */
    val locked: Boolean,
    val closedByHand: Boolean,
    /** VesperTV is on screen: over another app the page would take the keyboard from it. */
    val front: Boolean,
    /** Since the page was last asked for. */
    val sinceStartMs: Long,
    /** Times in a row the phone didn't show it, or took it away at once. */
    val refusals: Int,
)

/** When V-Musik's page goes to the rear screen. */
object RearPolicy {
    enum class Next { START, SHOWING, OFF, NO_SCREEN, NO_SONG, PAUSED, LOCKED, CLOSED, AWAY, TOO_SOON, REFUSED }

    /** Never two starts closer than this: a page the phone keeps taking away must not flicker. */
    const val BETWEEN_STARTS_MS = 5_000L

    /** After this many it stops trying until VesperTV is opened again. */
    const val REFUSALS = 3

    /** Taken away this soon after it showed counts as a refusal. */
    const val TOO_SHORT_MS = 15_000L

    /** Closed by hand stays closed until the music has been quiet this long (or Show it now). */
    const val CLOSED_UNTIL_QUIET_MS = 10 * 60_000L

    /** How long the page stays without a touch once playing music doesn't keep that screen on (the phone's own time). */
    const val LOOK_MS = 10_000L

    /** How often the page looks whether the rear screen was put to sleep: HyperOS takes about 500 ms to come for it. */
    const val WATCH_MS = 150L

    /**
     * After the power button, when the song goes back on the rear screen by itself: the phone's own page
     * has settled there by then (about 450 ms), or by the second look.
     */
    val RELIGHT_MS = longArrayOf(900, 2_000)

    /** Both screens going dark this close together is the power button; the rear one alone is not. */
    const val TOGETHER_MS = 1_500L

    /**
     * [asked]: the viewer pressed Send to rear screen (or Show it now), which also works with the switch
     * off, paused and after a close or a refusal.
     */
    fun next(s: RearState, asked: Boolean = false): Next = when {
        !s.hasScreen -> Next.NO_SCREEN
        !s.on && !asked -> Next.OFF
        !s.hasSong -> Next.NO_SONG
        s.showing -> Next.SHOWING
        !s.playing && !asked -> Next.PAUSED
        s.locked -> Next.LOCKED
        asked -> Next.START
        s.closedByHand -> Next.CLOSED
        s.refusals >= REFUSALS -> Next.REFUSED
        !s.front -> Next.AWAY
        s.sinceStartMs < BETWEEN_STARTS_MS -> Next.TOO_SOON
        else -> Next.START
    }

    /**
     * Whether playing music keeps the rear screen on: not any more once the phone was put to sleep and is
     * still locked. Woken then for the next song, it goes dark again by itself. [lit]: "Keep it lit while
     * music plays".
     */
    fun keepOn(slept: Boolean, locked: Boolean, lit: Boolean): Boolean = lit || !(slept && locked)

    /**
     * How many more pages wait behind the one that shows. The phone deletes the one in front at the power
     * button, and a page can light that screen only once: one each for a few looks at the lock screen.
     */
    fun spares(stays: Boolean, lit: Boolean): Int = if (!stays) 0 else if (lit) 3 else 1

    /** The rear screen went dark at [rearAt], the front at [frontAt] (0: it is on): was it the power button? */
    fun together(rearAt: Long, frontAt: Long): Boolean =
        rearAt > 0 && frontAt > 0 && abs(rearAt - frontAt) <= TOGETHER_MS

    /** The rear screen woke with the page waiting behind the phone's own: does it come back? */
    fun comesBack(playing: Boolean, quietMs: Long): Boolean = playing || quietMs < CLOSED_UNTIL_QUIET_MS
}

/** The phone's rear screen, as Android lists it. */
object RearScreen {
    /**
     * Xiaomi's phones with a screen of its own on the back (17 Pro, 17 Pro Max...): display 1, a small
     * panel meant for other pages. A TV or a monitor on the phone gets a higher number, and a folding
     * phone's outer screen is bigger.
     */
    fun isRear(maker: String, id: Int, flags: Int, width: Int, height: Int): Boolean =
        maker.equals("Xiaomi", ignoreCase = true) && id == 1 &&
            flags and Display.FLAG_PRESENTATION != 0 &&
            maxOf(width, height) in 1..1200

    fun find(context: Context): Display? {
        // The page needs Android 11 (a window over the cameras); these phones came with 16.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val displays = (context.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)?.displays
            ?: return null
        // A debug build takes any second screen: the emulator's (dev-notes/v-musik.md).
        val debug = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        return displays.firstOrNull { d ->
            val size = Point()
            @Suppress("DEPRECATION")
            d.getRealSize(size)
            isRear(Build.MANUFACTURER, d.displayId, d.flags, size.x, size.y) ||
                (debug && d.displayId != Display.DEFAULT_DISPLAY && d.flags and Display.FLAG_PRESENTATION != 0)
        }
    }

    fun lit(context: Context?): Boolean = lit(context?.let(::find))

    fun lit(display: Display?): Boolean = when (display?.state) {
        null, Display.STATE_OFF, Display.STATE_DOZE, Display.STATE_DOZE_SUSPEND -> false
        else -> true
    }
}

/** A song's timed lines, from Dart (music_rear_screen.dart). */
class RearLyrics(val songId: String, private val at: LongArray, private val text: List<String>) {
    private fun index(positionMs: Long): Int {
        var found = -1
        for (i in at.indices) if (at[i] <= positionMs) found = i else break
        return found
    }

    /** The line sung at [positionMs]; "" before the first and in a pause. */
    fun lineAt(positionMs: Long): String = text.getOrElse(index(positionMs)) { "" }

    /** How long until the next line; null after the last. */
    fun nextIn(positionMs: Long): Long? =
        at.getOrNull(index(positionMs) + 1)?.let { it - positionMs }

    companion object {
        fun from(songId: String?, at: List<Number>?, text: List<String>?): RearLyrics? {
            if (songId == null || at.isNullOrEmpty() || text == null || at.size != text.size) return null
            return RearLyrics(songId, LongArray(at.size) { at[it].toLong() }, text)
        }
    }
}

/**
 * V-Musik on the little screen on the back of a Xiaomi (owner, 2026-12-25: "make VMusik compatible
 * with my Xiaomi 17 pro max Rear screen without using Shizuku ... do it natively"): the cover, the song,
 * its lyrics and its buttons ([RearMusicActivity]) while music plays.
 *
 * HyperOS shows a page of ours there because the page's own entry in the manifest says so
 * (`miui.rear.policy` = 1, read by the phone when a page is started on display 1), with nothing else
 * installed and no special rights. What it still refuses is any START while the phone is locked
 * (only Xiaomi's own apps may), so the page is started when the music starts and when VesperTV comes on
 * screen, or when the viewer sends it there from V-Musik's player ([show]), which also works with the
 * switch off.
 *
 * **The locked phone** (owner: "display when the phone is locked so I can quickly change songs"): when that
 * screen goes to sleep the phone puts its own page in front, often within 10 ms, and deletes the one it
 * finds there. With "Also when the phone is locked" on, ours steps behind the phone's page ([stepBack]) and
 * is brought back when the screen wakes ([comeBack]): a page that is moved isn't started. Android lets an
 * app do that from behind only with "Display over other apps". When the phone was faster and deleted ours,
 * another one that waited behind all along takes its place ([fill], [destroyed]).
 *
 * **Keep it lit while music plays** (owner: "Anyway to keep it persistent ?"): after the power button one
 * of those pages comes to the front and lights that screen again ([relight]). A page can do that once per
 * start, so there are a few, and unlocking the phone fills them up. Only after the power button: that
 * screen put to sleep alone (a double tap on it, the phone's own sensors) stays dark.
 *
 * Without the switches, or when the phone doesn't play along, everything is as before them. Off until the
 * viewer turns it on or sends the song there. The page plays through MusicService's own player, as the
 * notification does; Dart ([connect]) only brings the switches and the lyrics.
 */
@OptIn(UnstableApi::class)
object RearMusic {
    private const val TAG = MusicService.TAG
    private val main = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var channel: MethodChannel? = null
    private var service: MusicService? = null

    /** One task each: the phone deletes a page with its task. */
    private val kinds = listOf(
        RearMusicActivity::class.java,
        RearMusicPage2::class.java,
        RearMusicPage3::class.java,
        RearMusicPage4::class.java,
    )

    /** Every page there is: [page] and the ones that wait behind. */
    private val pages = mutableListOf<RearMusicActivity>()

    /** The one that shows, or comes back. */
    private var page: RearMusicActivity? = null

    /** V-Musik settings > Rear screen > Show the song on the rear screen. */
    private var on = false

    /** Sent there from V-Musik's player, for now. */
    private var sent = false

    private val active get() = on || sent

    /** ... > Also when the phone is locked. */
    private var lockedToo = false

    /** ... > Keep it lit while music plays. */
    var lit = false
        private set

    /** The page waits behind the phone's own one: neither closed nor refused. */
    var waiting = false
        private set

    /** The rear screen was put to sleep since the phone was last seen unlocked. */
    var slept = false
        private set

    /** The song should be on that screen and nothing could bring it back: unlocking the phone does. */
    private var owed = false

    private val showing get() = page?.onScreen == true
    private var shownAt = 0L
    private var front = false
    private var closedByHand = false
    private var startedAt = -RearPolicy.BETWEEN_STARTS_MS
    private var filledAt = -RearPolicy.BETWEEN_STARTS_MS
    private var refusals = 0
    var quietSince = 0L
        private set
    private var lastReason: RearPolicy.Next? = null

    /** When the rear screen went to sleep with the page on it, and the front (0: it is on). */
    private var rearSleptAt = 0L
    private var frontOffAt = 0L

    var lyrics: RearLyrics? = null
        private set

    /** The buttons' names for TalkBack: play, pause, next, previous. */
    var labels: Map<String, String> = emptyMap()
        private set

    val player: Player? get() = service?.player

    val locked: Boolean
        get() = (app?.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)?.isKeyguardLocked == true

    /** The page steps back before the rear screen sleeps, to come back with it. */
    val stays: Boolean get() = active && lockedToo && app?.let { Settings.canDrawOverlays(it) } == true

    /** Playing, or about to: not paused, at the end of the list or stopped by an error. */
    val wantsToPlay: Boolean
        get() = player?.let {
            it.playWhenReady &&
                (it.playbackState == Player.STATE_READY || it.playbackState == Player.STATE_BUFFERING)
        } == true

    private fun now() = SystemClock.elapsedRealtime()

    /** Send to rear screen, waiting to hear whether the phone showed the page. */
    private val asking = mutableListOf<MethodChannel.Result>()

    fun connect(messenger: BinaryMessenger, context: Context) {
        app = context.applicationContext
        channel = MethodChannel(messenger, "vespertv/music_rear").also { it.setMethodCallHandler(::handle) }
    }

    /** The app's Dart is going (a full exit): it sets the switches again the next time. */
    fun disconnect() {
        on = false
        sent = false
        lockedToo = false
        lit = false
        closeAll()
        listen()
        channel?.setMethodCallHandler(null)
        channel = null
        toldVisible = false
        toldThere = false
        answer("refused")
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(app?.let { RearScreen.find(it) } != null)
            "set" -> {
                call.argument<Map<String, String>>("labels")?.let { labels = it }
                lockedToo = call.argument<Boolean>("locked") ?: false
                lit = lockedToo && call.argument<Boolean>("lit") ?: false
                set(call.argument<Boolean>("on") ?: false)
                settle()
                result.success(null)
            }
            "show" -> show(result)
            "hide" -> {
                Log.i(TAG, "rear: taken off")
                sent = false
                closedByHand = true
                closeAll()
                listen()
                result.success(null)
            }
            "lyrics" -> {
                lyrics = RearLyrics.from(call.argument("id"), call.argument("at"), call.argument("text"))
                page?.refresh()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun set(value: Boolean) {
        if (on == value) return
        on = value
        closedByHand = false
        refusals = 0
        if (value) {
            ensure("switched on")
        } else {
            sent = false
            closeAll()
        }
    }

    /** The switches for the locked phone changed, or the permission may have. */
    private fun settle() {
        listen()
        if (!active) return
        if (lockedToo) {
            Log.i(
                TAG,
                "rear: also when the phone is locked${if (lit) ", lit" else ""}, " +
                    if (stays) "allowed" else "not allowed yet",
            )
            page?.refresh()
            fill()
        } else if (waiting) {
            closeAll()
        } else {
            pages.filter { it !== page }.forEach { it.finish() }
            page?.letGo()
        }
    }

    private var listening = false

    /** The news a locked phone needs, only while there is a page to look after. */
    private fun listen() {
        val context = app ?: return
        val wanted = active && lockedToo
        if (wanted == listening) return
        listening = wanted
        val displays = context.getSystemService(DisplayManager::class.java)
        if (wanted) {
            val wakes = IntentFilter(SUB_SCREEN_ON)
            // The emulator's second screen has no such news: it wakes with the phone.
            if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                wakes.addAction(Intent.ACTION_SCREEN_ON)
            }
            ContextCompat.registerReceiver(context, woke, wakes, ContextCompat.RECEIVER_NOT_EXPORTED)
            // The lock screen is an app of its own (SystemUI): "not exported" would never hear it. Only the
            // phone itself may send this one.
            ContextCompat.registerReceiver(
                context, present, IntentFilter(Intent.ACTION_USER_PRESENT), ContextCompat.RECEIVER_EXPORTED,
            )
            frontOffAt = if (frontIsOn()) 0 else now()
            displays.registerDisplayListener(frontScreen, main)
        } else {
            context.unregisterReceiver(woke)
            context.unregisterReceiver(present)
            displays.unregisterDisplayListener(frontScreen)
        }
    }

    private fun show(result: MethodChannel.Result) {
        val next = RearPolicy.next(state(), asked = true)
        Log.i(TAG, "rear: sent there: $next")
        when (next) {
            RearPolicy.Next.START -> {
                sent = true
                closedByHand = false
                refusals = 0
                // Its ten quiet minutes start now, also for a song that was paused long ago.
                if (!wantsToPlay) quietSince = now()
                asking += result
                listen()
                start("sent there")
            }
            RearPolicy.Next.SHOWING -> {
                sent = true
                result.success("shown")
            }
            RearPolicy.Next.NO_SONG -> result.success("noSong")
            else -> result.success("refused")
        }
    }

    private fun answer(what: String) {
        val waiting = asking.toList()
        asking.clear()
        waiting.forEach { it.success(what) }
    }

    private fun closeAll() {
        waiting = false
        owed = false
        stopFilling()
        pages.toList().forEach { it.finish() }
        tell()
    }

    /** Paused for so long that the page goes; sent there, it has to be sent again. */
    fun quiet() {
        sent = false
        closeAll()
        listen()
    }

    // --- The music ---------------------------------------------------------------------------------

    private val events = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (isPlaying) {
                if (now() - quietSince >= RearPolicy.CLOSED_UNTIL_QUIET_MS) {
                    closedByHand = false
                    if (sent && !on) quiet()
                }
                ensure("the music plays")
                if (owed && waiting) relight()
            } else {
                quietSince = now()
            }
        }

        override fun onEvents(player: Player, events: Player.Events) {
            page?.refresh()
        }
    }

    fun serviceReady(s: MusicService) {
        service = s
        if (app == null) app = s.applicationContext
        closedByHand = false
        s.player.addListener(events)
    }

    fun serviceGone(s: MusicService) {
        if (service !== s) return
        service = null
        s.player.removeListener(events)
        lyrics = null
        quiet()
    }

    // --- When it shows -----------------------------------------------------------------------------

    /** VesperTV's own window came on screen or left it. */
    fun front(visible: Boolean) {
        front = visible
        if (!visible) return
        refusals = 0
        // Once the app's own page has settled.
        main.postDelayed({
            if (!front) return@postDelayed
            // The viewer may come from Android's Display over other apps page.
            if (lockedToo) page?.refresh()
            // The lock can still be on its way out then, and a locked phone starts no page.
            val early = locked
            ensure("VesperTV is on screen")
            if (early) main.postDelayed({ if (front && !locked) ensure("the phone was unlocked") }, 1_000)
        }, 800)
    }

    private fun state(): RearState {
        val context = app
        val p = player
        return RearState(
            on = active,
            hasScreen = context != null && RearScreen.find(context) != null,
            hasSong = p != null && p.mediaItemCount > 0,
            playing = p?.isPlaying == true,
            // Put to sleep (a double tap on it, a pause): a start wakes it again.
            showing = showing && RearScreen.lit(context),
            locked = locked,
            closedByHand = closedByHand,
            front = front,
            sinceStartMs = now() - startedAt,
            refusals = refusals,
        )
    }

    private fun ensure(why: String) {
        if (!active) return
        val next = RearPolicy.next(state())
        if (next == RearPolicy.Next.START) {
            start(why)
        } else {
            if (next != lastReason) Log.i(TAG, "rear: not opened ($why): $next")
            if (next == RearPolicy.Next.SHOWING) fill()
        }
        lastReason = next
    }

    private fun start(why: String) {
        if (app?.let(RearScreen::find) == null) return answer("refused")
        startedAt = now()
        if (!RearScreen.lit(app)) startOver()
        val kind = page?.takeIf { !it.closing }?.javaClass ?: kinds.first { made(it) == null }
        // First, so that they end up under the one that is meant to be seen.
        fill(besides = kind) { openPage(kind, why) }
    }

    /**
     * That screen is off altogether: Android leaves a page that was there before paused then, whatever it
     * asks for, and only a new one lights it (turnScreenOn in the manifest: asked for in onCreate it comes
     * too late). The pages that wait and still have their one time stay.
     */
    private fun startOver() {
        val old = pages.filter { !it.closing && (it === page || !it.armed) }
        if (old.isEmpty()) return
        Log.i(TAG, "rear: that screen is off: ${old.size} new")
        page = null
        waiting = false
        old.forEach { it.finish() }
    }

    private fun openPage(kind: Class<out RearMusicActivity>, why: String) {
        val display = app?.let(RearScreen::find) ?: return answer("refused")
        Log.i(TAG, "rear: opening on display ${display.displayId} ($why)")
        val old = made(kind)
        if (old != null) {
            old.spare = false
            // This start lights a dark screen, and gives the page its one time back when that screen is on.
            old.setTurnScreenOn(true)
            old.armed = old.awake
        }
        open(kind, display, spare = false)
        // A refusal is silent on HyperOS (the start is dropped): seen by the page not coming.
        main.postDelayed({
            if (!showing) {
                refusals++
                Log.w(TAG, "rear: the phone didn't show the page ($refusals of ${RearPolicy.REFUSALS})")
                if (asking.isNotEmpty() && !on) quiet()
                answer("refused")
                tell()
            }
        }, 3_000)
    }

    private fun open(kind: Class<out RearMusicActivity>, display: Display, spare: Boolean) {
        val context = app ?: return
        try {
            context.startActivity(
                Intent(context, kind).putExtra(RearMusicActivity.SPARE, spare).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        // Not the viewer leaving VesperTV: that starts picture-in-picture.
                        Intent.FLAG_ACTIVITY_NO_USER_ACTION or
                        Intent.FLAG_ACTIVITY_NO_ANIMATION,
                ),
                ActivityOptions.makeBasic().setLaunchDisplayId(display.displayId).toBundle(),
            )
        } catch (e: RuntimeException) {
            // SecurityException: the phone keeps that screen to itself.
            Log.w(TAG, "rear: refused", e)
        }
    }

    private fun made(kind: Class<*>) = pages.lastOrNull { it.javaClass == kind && !it.closing }

    /** Pages to wait behind that are still to be opened, and what comes after the last. */
    private val queue = ArrayDeque<Class<out RearMusicActivity>>()
    private var afterFill: (() -> Unit)? = null

    /**
     * The pages that wait behind, started while the phone is unlocked: the missing ones, and those whose
     * one time to light the screen is used up. Each goes behind the phone's own page as soon as it opens.
     */
    private fun fill(besides: Class<out RearMusicActivity>? = null, then: () -> Unit = {}) {
        val wanted = RearPolicy.spares(stays, lit)
        if (wanted == 0 || locked || (besides == null && (page == null || !wantsToPlay))) return then()
        if (now() - filledAt < 3_000) return then()
        // A new page lights that screen, and the viewer may have put it to sleep.
        if (besides == null && !RearScreen.lit(app)) return then()
        val front = besides ?: page?.javaClass
        val missing = kinds.filter { it != front }.take(wanted).filter { kind ->
            val p = made(kind)
            p == null || (lit && !p.armed)
        }
        if (missing.isEmpty()) return then()
        filledAt = now()
        Log.i(TAG, "rear: ${missing.size} of $wanted pages to wait behind")
        queue.clear()
        queue += missing
        afterFill = then
        openNext()
    }

    /**
     * One after the other: Android makes a page only once it is in front, so of several started together
     * only the last would exist, and the others would come up by themselves when that one goes.
     */
    private fun openNext() {
        main.removeCallbacks(stuck)
        val display = app?.let(RearScreen::find)
        val kind = queue.removeFirstOrNull()
        if (kind == null || display == null) {
            val then = afterFill
            stopFilling()
            then?.invoke()
            return
        }
        // Opening one again gives it its time back, and must not use it up at once.
        made(kind)?.setTurnScreenOn(false)
        main.postDelayed(stuck, 1_000)
        open(kind, display, spare = true)
    }

    private val stuck = Runnable {
        Log.w(TAG, "rear: a page to wait behind didn't come")
        queue.clear()
        openNext()
    }

    private fun stopFilling() {
        main.removeCallbacks(stuck)
        queue.clear()
        afterFill = null
    }

    /** A page that waits is there and goes behind: the next one, before the screen shows what is under it. */
    fun waits() {
        if (afterFill != null) openNext()
    }

    /**
     * Android gives the keyboard, Back and the keys to the screen used last, and opening a page counts:
     * VesperTV on the front gets them back (it would sit there "inactive" until touched).
     */
    fun focusToFront() {
        main.postDelayed({
            if (!front) return@postDelayed
            try {
                taskOf(MainActivity::class.java)?.moveToFront()
            } catch (e: RuntimeException) {
                Log.w(TAG, "rear: the front didn't get the keys back", e)
            }
        }, 200)
    }

    private fun taskOf(page: Class<*>): ActivityManager.AppTask? =
        (app?.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.appTasks.orEmpty()
            .firstOrNull { it.taskInfo.baseActivity?.className == page.name }

    // --- The rear screen sleeps and wakes ------------------------------------------------------------

    /** HyperOS's own word that the rear screen woke, to every app that listens. */
    private const val SUB_SCREEN_ON = "miui.intent.action.SUB_SCREEN_ON"

    private val woke = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = comeBack()
    }

    private val present = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_USER_PRESENT) unlocked()
        }
    }

    private fun frontIsOn() = RearScreen.lit(
        app?.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY),
    )

    private val frontScreen = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {
            if (displayId != Display.DEFAULT_DISPLAY) return
            val isOn = frontIsOn()
            if (isOn == (frontOffAt == 0L)) return
            frontOffAt = if (isOn) 0 else now()
            if (isOn) lockScreenShows() else if (owed && waiting) main.postDelayed({ relight() }, RearPolicy.RELIGHT_MS[0])
        }
    }

    /**
     * The viewer looks at the lock screen, and the power button may come next. The last page there is steps
     * back already now: deleted, nothing of V-Musik would come back to that screen before an unlock.
     */
    private fun lockScreenShows() {
        val p = page ?: return
        if (!locked || !lit || !stays || !showing || waiting || pages.size > 1) return
        Log.i(TAG, "rear: the last page, kept safe while the lock screen shows")
        stepBack(p, asleep = false)
    }

    private fun unlocked() {
        slept = false
        main.postDelayed({
            if (locked || !stays || closedByHand || !wantsToPlay) return@postDelayed
            if (owed) start("the phone was unlocked") else fill()
        }, 700)
    }

    /**
     * Behind the phone's own page, before that screen sleeps: the phone deletes a page it finds in front
     * then. [asleep]: the phone was put to sleep; else nobody touched the page for a while.
     */
    fun stepBack(p: RearMusicActivity, asleep: Boolean) {
        if (page !== p || !showing || waiting) return
        waiting = p.moveTaskToBack(true)
        Log.i(TAG, "rear: ${if (waiting) "steps" else "can't step"} back (${if (asleep) "going to sleep" else "not used"})")
        if (!asleep) {
            // Paused, or the lock screen shows: lit again when that is over.
            owed = lit
            return focusToFront()
        }
        slept = true
        rearSleptAt = now()
        if (!lit) return
        for (ms in RearPolicy.RELIGHT_MS) {
            main.postDelayed({ if (RearPolicy.together(rearSleptAt, frontOffAt)) relight() }, ms)
        }
    }

    /** Keep it lit: a page that still can lights that screen again. */
    private fun relight() {
        if (!waiting || !stays || !lit || closedByHand || !wantsToPlay) return
        if (frontOffAt == 0L) {
            // The viewer is back at the phone: when it goes dark again, or once it is unlocked.
            owed = true
            return
        }
        val awake = page?.awake == true
        val p = if (awake) page else pages.lastOrNull { it.armed && !it.closing }
        if (p == null) {
            owed = true
            Log.i(TAG, "rear: no page left that can light the screen: a double tap on it, or unlocking the phone")
            return
        }
        Log.i(TAG, "rear: ${if (awake) "back on the lit screen" else "lights the screen again"} (${pages.size} pages)")
        call(p, wake = !awake)
        main.postDelayed({
            if (waiting) Log.w(TAG, "rear: the phone kept it dark (${pages.size} pages)")
        }, 2_500)
    }

    private fun comeBack() {
        val p = page
        if (!waiting || p == null) return
        if (!RearPolicy.comesBack(player?.isPlaying == true, now() - quietSince)) return quiet()
        Log.i(TAG, "rear: the screen woke, coming back${if (locked) " (the phone is locked)" else ""}")
        call(p, wake = false)
        main.postDelayed({
            if (!waiting) return@postDelayed
            if (showing) {
                // Nothing had taken its place: it never left.
                page?.shown()
            } else {
                Log.w(TAG, "rear: the phone didn't let the page come back")
            }
        }, 3_000)
    }

    /** A page that waits comes to the front: moved, not started, which a locked phone allows. */
    private fun call(p: RearMusicActivity, wake: Boolean) {
        page?.takeIf { it !== p }?.spare = true
        page = p
        p.spare = false
        if (wake) {
            p.setTurnScreenOn(true)
            p.armed = false
        }
        move(p, homeToo = false)
        main.postDelayed({
            // The other way in, with its flaw: better than no song.
            if (page === p && waiting && !p.onScreen) move(p, homeToo = true)
        }, 1_000)
    }

    /**
     * `AppTask.moveToFront` also puts the phone's home screen in front of whatever the viewer had open on
     * the front (Android's startActivityFromRecents): unlocked, they were back at the home screen.
     * `ActivityManager.moveTaskToFront` doesn't, after the same checks (REORDER_TASKS, granted on install).
     */
    private fun move(p: RearMusicActivity, homeToo: Boolean) {
        try {
            if (homeToo) {
                Log.i(TAG, "rear: asked for again, the other way")
                taskOf(p.javaClass)?.moveToFront()
            } else {
                app?.getSystemService(ActivityManager::class.java)
                    ?.moveTaskToFront(p.taskId, ActivityManager.MOVE_TASK_NO_USER_ACTION)
            }
        } catch (e: RuntimeException) {
            Log.w(TAG, "rear: not let back", e)
        }
    }

    // --- The page ------------------------------------------------------------------------------------

    fun opened(p: RearMusicActivity) {
        pages += p
        // Asked for before the song was taken off.
        if (!active) return p.finish()
        if (!p.spare) page = p
    }

    fun shown(p: RearMusicActivity) {
        page = p
        p.onScreen = true
        waiting = false
        owed = false
        if (!locked) slept = false
        shownAt = now()
        // Its one time to light that screen is for after the power button, not for this instant.
        if (stays && lit) p.setTurnScreenOn(false)
        focusToFront()
        answer("shown")
        tell()
    }

    /** Off the rear screen. [byHand]: swiped away; [ended]: it closed itself or was closed. */
    fun hidden(p: RearMusicActivity, byHand: Boolean, ended: Boolean) {
        if (!p.onScreen) return
        p.onScreen = false
        if (page !== p) return
        val ms = now() - shownAt
        val filling = now() - filledAt < 3_000
        val why = when {
            byHand -> "swiped away"
            waiting -> "waits behind the phone's own page"
            ended -> "closed"
            filling -> "behind the pages that wait, for a moment"
            else -> "the phone took the screen back"
        }
        Log.i(TAG, "rear: off after ${ms / 1000} s ($why)")
        if (byHand) {
            closedByHand = true
            quiet()
        } else if (!ended && !waiting && !filling) {
            refusals = if (ms < RearPolicy.TOO_SHORT_MS) refusals + 1 else 0
        }
        // Gone for a moment only: the button in V-Musik's player doesn't blink.
        if (filling && !byHand && !ended) main.postDelayed({ tell() }, 3_000) else tell()
    }

    fun destroyed(p: RearMusicActivity) {
        pages -= p
        if (page !== p) return
        page = null
        if (p.closing) {
            waiting = false
        } else {
            // The phone deleted it: the next one takes its place, behind until that screen wakes.
            page = pages.lastOrNull { !it.closing }
            waiting = page != null
            owed = page == null && stays
            Log.i(TAG, "rear: the phone took the page away, ${pages.size} left")
        }
        tell()
    }

    private var toldVisible = false
    private var toldThere = false

    /** To Dart: whether the page shows (it sends the lyrics), and whether the song is there at all (the button). */
    private fun tell() {
        val visible = showing
        val there = showing || waiting
        if (visible != toldVisible) {
            toldVisible = visible
            channel?.invokeMethod("visible", visible)
        }
        if (there != toldThere) {
            toldThere = there
            channel?.invokeMethod("there", there)
        }
    }

    /** The task of one of the rear pages went away: not VesperTV being swiped out of the recent apps. */
    fun isRearTask(rootIntent: Intent?): Boolean =
        rootIntent?.component?.className?.let { name -> kinds.any { it.name == name } } == true
}
