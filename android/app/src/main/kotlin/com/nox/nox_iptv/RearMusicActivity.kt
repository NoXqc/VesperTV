// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Typeface
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Display
import android.view.GestureDetector
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.abs

/**
 * V-Musik's page on the phone's rear screen ([RearMusic] says when). Plain Android views, no second
 * Flutter: it stays up for hours with the phone locked, so it draws once a second while a song plays
 * and not at all while it is paused.
 *
 * While music plays it keeps the rear screen on; paused, the phone puts that screen to sleep as usual,
 * and the page closes itself after [PAUSED_FOR_MS]. To be there on a locked phone too it leaves before that
 * screen sleeps ([hold]), and more pages wait behind, empty, for when the phone deletes this one.
 */
@OptIn(UnstableApi::class)
open class RearMusicActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private var view: RearMusicView? = null

    /** Opened on the rear screen, with a song. */
    private var ready = false
    private var started = false

    /** Waits behind the phone's own page until [RearMusic] calls it. */
    var spare = false

    /** Just opened to wait: the next one comes once this one is there. */
    private var fresh = false

    /** It can still light that screen: Android allows it once per start. */
    var armed = false

    /** Seen on that screen (between onStart and onStop, the waiting ones never). */
    var onScreen = false

    /** We closed it; else the phone deleted it. */
    var closing = false
        private set
    private var byHand = false

    /** Shown or touched last (elapsedRealtime). */
    private var usedAt = 0L

    /** Asked through this page the phone answers for the rear screen, not the front. */
    private val power by lazy { getSystemService(PowerManager::class.java) }
    val awake: Boolean get() = power.isInteractive
    private val sleeps = Handler(Looper.getMainLooper())

    /** That screen was on since the page came: opening it can be what wakes it. */
    private var lit = false
    private lateinit var swipes: GestureDetector

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || !onRearScreen() || !hasSong()) {
            finish()
            return
        }
        ready = true
        spare = intent.getBooleanExtra(SPARE, false)
        fresh = spare
        // Opened on a dark screen it has just been used to light it.
        armed = spare || awake
        RearMusic.opened(this)
        // Not through [main]: a refresh clears what waits there.
        getSystemService(DisplayManager::class.java).registerDisplayListener(screens, null)
        setUpWindow()
        if (!spare) fillPage()
    }

    /** Opened again: a waiting page got its time to light the screen back. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        fresh = spare
        if (spare) armed = true
    }

    override fun finish() {
        closing = true
        super.finish()
    }

    private fun fillPage() {
        val v = RearMusicView(this)
        view = v
        setContentView(v)
        swipes = GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            override fun onFling(e1: MotionEvent?, e2: MotionEvent, vx: Float, vy: Float): Boolean {
                val from = e1 ?: return false
                val dp = resources.displayMetrics.density
                if (abs(e2.y - from.y) < 56 * dp || abs(vy) < 400 * dp || abs(vy) < abs(vx) * 1.5f) return false
                byHand = true
                finish()
                return true
            }
        })
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun setUpWindow() {
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        window.setDecorFitsSystemWindows(false)
        window.decorView.windowInsetsController?.hide(WindowInsets.Type.systemBars())
        // It stays when the phone locks (a START then is refused, RearMusic).
        setShowWhenLocked(true)
        setTurnScreenOn(!spare)
    }

    /** Never on the front: a phone that ignores where the page was sent opens it there. */
    private fun onRearScreen(): Boolean {
        val id = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display?.displayId else null
        if (id != null && id != Display.DEFAULT_DISPLAY) {
            rearId = id
            return true
        }
        Log.w(MusicService.TAG, "rear: the page came up on the front screen: closed")
        return false
    }

    /** The rear screen is gone: Android moves its pages to the front, over VesperTV. */
    private val screens = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {
            if (displayId == rearId) finish()
        }
    }
    private var rearId = Display.INVALID_DISPLAY

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (!onRearScreen()) finish()
    }

    private fun hasSong() = (RearMusic.player?.mediaItemCount ?: 0) > 0

    override fun onStart() {
        super.onStart()
        if (!ready) return
        if (!onRearScreen()) {
            finish()
            return
        }
        if (spare) {
            waitBehind()
            return
        }
        started = true
        shown()
    }

    override fun onResume() {
        super.onResume()
        if (!ready) return
        if (spare) {
            waitBehind()
        } else if (!started || RearMusic.waiting) {
            // Back before Android had stopped it: onStart never came.
            started = true
            shown()
        }
    }

    private fun waitBehind() {
        if (fresh) {
            fresh = false
            RearMusic.waits()
        }
        moveTaskToBack(true)
    }

    /** On that screen, now or again. */
    fun shown() {
        if (view == null) fillPage()
        usedAt = SystemClock.elapsedRealtime()
        lit = false
        RearMusic.shown(this)
        refresh()
    }

    override fun onStop() {
        started = false
        sleeps.removeCallbacksAndMessages(null)
        main.removeCallbacksAndMessages(null)
        RearMusic.hidden(this, byHand, ended = isFinishing)
        super.onStop()
    }

    override fun onDestroy() {
        getSystemService(DisplayManager::class.java).unregisterDisplayListener(screens)
        main.removeCallbacksAndMessages(null)
        view?.release()
        RearMusic.destroyed(this)
        super.onDestroy()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (view != null) {
            usedAt = SystemClock.elapsedRealtime()
            swipes.onTouchEvent(ev)
            if (ev.actionMasked == MotionEvent.ACTION_UP) RearMusic.focusToFront()
        }
        return super.dispatchTouchEvent(ev)
    }

    /** The song, playing / paused or the lyrics changed. */
    fun refresh() {
        if (!started) return
        val player = RearMusic.player
        if (player == null || player.mediaItemCount == 0) {
            finish()
            return
        }
        main.removeCallbacksAndMessages(null)
        if (RearMusic.stays) {
            hold()
        } else if (player.isPlaying) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else if (!player.playWhenReady) {
            // Not while the next song loads: the screen would start going to sleep.
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            main.postDelayed({ RearMusic.quiet() }, PAUSED_FOR_MS)
        }
        view?.show(player)
        if (player.isPlaying) main.postDelayed(tick, nextTick(player))
    }

    /**
     * "Also when the phone is locked": the rear screen never falls asleep over the page, which steps back
     * first ([RearMusic.stepBack]): at the power button, and after a while without a touch when playing
     * music doesn't keep that screen on.
     */
    private fun hold() {
        if (RearMusic.waiting) return
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        sleeps.removeCallbacksAndMessages(null)
        sleeps.post(watch)
        main.post(leave)
    }

    private val watch = object : Runnable {
        override fun run() {
            val on = awake
            if (lit && !on) return stepBack(asleep = true)
            lit = on
            sleeps.postDelayed(this, RearPolicy.WATCH_MS)
        }
    }

    private val leave = object : Runnable {
        override fun run() {
            val playing = RearMusic.wantsToPlay
            if (playing && RearPolicy.keepOn(RearMusic.slept, RearMusic.locked, RearMusic.lit)) return
            val since = if (playing) usedAt else maxOf(usedAt, RearMusic.quietSince)
            val left = since + RearPolicy.LOOK_MS - SystemClock.elapsedRealtime()
            if (left > 0) main.postDelayed(this, left) else stepBack(asleep = false)
        }
    }

    /** "Also when the phone is locked" was turned off: as without it. */
    fun letGo() {
        sleeps.removeCallbacksAndMessages(null)
        refresh()
    }

    private fun stepBack(asleep: Boolean) {
        sleeps.removeCallbacksAndMessages(null)
        RearMusic.stepBack(this, asleep)
        // Also when it couldn't: that screen must not stay on for good.
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private val tick = object : Runnable {
        override fun run() {
            val player = RearMusic.player ?: return
            view?.move(player)
            if (player.isPlaying) main.postDelayed(this, nextTick(player))
        }
    }

    /** A second, or less when a line of the lyrics comes sooner. */
    private fun nextTick(player: Player): Long {
        val line = RearMusic.lyrics?.takeIf { it.songId == player.currentMediaItem?.mediaId }
            ?.nextIn(player.currentPosition)
        return if (line == null) 1_000 else line.coerceIn(50, 1_000)
    }

    companion object {
        /** In the intent: a page to wait behind. */
        const val SPARE = "spare"
        private const val PAUSED_FOR_MS = 10 * 60_000L
    }
}

/** The same page in tasks of their own (RearMusic.fill): each needs its entry in the manifest. */
class RearMusicPage2 : RearMusicActivity()

class RearMusicPage3 : RearMusicActivity()

class RearMusicPage4 : RearMusicActivity()

/**
 * The page: right of the two cameras the cover, the song, a line of its lyrics (or what comes next),
 * the progress line and three buttons; behind it all the cover's own colours, dark.
 */
@OptIn(UnstableApi::class)
private class RearMusicView(context: Context) : FrameLayout(context) {
    private val wash = ImageView(context).apply { scaleType = ImageView.ScaleType.FIT_XY }
    private val cover = ImageView(context).apply {
        scaleType = ImageView.ScaleType.CENTER_CROP
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, dp(12f).toFloat())
            }
        }
    }
    private val title = text(16.5f, Color.WHITE, lines = 2).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }
    private val artist = text(13f, 0xB3FFFFFF.toInt(), lines = 1)
    private val line = text(15f, 0xF2FFFFFF.toInt(), lines = 2)
    private val progress = RearProgress(context)
    private val play = button(R.drawable.ic_rear_play, big = true) { p -> Util.handlePlayPauseButtonAction(p) }
    private val previous = button(R.drawable.ic_rear_previous) { it.seekToPrevious() }
    private val next = button(R.drawable.ic_rear_next) { it.seekToNext() }
    private val content = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

    private val covers = Executors.newSingleThreadExecutor { r -> Thread(r, "rear-cover").apply { isDaemon = true } }

    @Volatile
    private var coverUrl: String? = null
    private var coverSet = false
    private var ticks = 0

    init {
        setBackgroundColor(Color.BLACK)
        addView(wash, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        val names = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            addView(title)
            addView(artist, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(3f)
            })
        }
        val top = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(cover, LinearLayout.LayoutParams(dp(78f), dp(78f)))
            addView(names, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                marginStart = dp(12f)
            })
        }
        content.addView(top, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(78f)))
        line.gravity = Gravity.CENTER_VERTICAL
        content.addView(line, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        content.addView(progress, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(3f)))
        val buttons = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            for (b in listOf(previous, play, next)) {
                addView(b, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
            }
        }
        content.addView(buttons, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(52f)).apply {
            topMargin = dp(2f)
        })
        addView(content, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        keepClear(0)
        setOnApplyWindowInsetsListener { _, insets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                keepClear(insets.getInsets(WindowInsets.Type.displayCutout()).left)
            }
            insets
        }
        setNoCover()
    }

    /** Nothing under the cameras ([left] px wide), nor in the round corners. */
    private fun keepClear(left: Int) {
        var room = left
        if (room == 0 && context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            // The emulator's second screen has no cameras: the 17 Pro Max's, to see the real layout.
            room = dp(105f)
        }
        content.setPadding(room + dp(12f), dp(14f), dp(22f), dp(8f))
    }

    fun show(player: Player) {
        val meta = player.currentMediaItem?.mediaMetadata
        title.text = meta?.title ?: ""
        artist.text = meta?.artist ?: ""
        artist.visibility = if (meta?.artist.isNullOrBlank()) GONE else VISIBLE
        val playing = player.playWhenReady && player.playbackState != Player.STATE_ENDED
        play.setImageResource(if (playing) R.drawable.ic_rear_pause else R.drawable.ic_rear_play)
        val labels = RearMusic.labels
        play.contentDescription = labels[if (playing) "pause" else "play"]
        previous.contentDescription = labels["previous"]
        next.contentDescription = labels["next"]
        next.alpha = if (player.hasNextMediaItem()) 1f else 0.35f
        loadCover(meta?.artworkUri?.toString())
        move(player)
    }

    /** Where the song is: the progress line, the lyrics. */
    fun move(player: Player) {
        val length = player.duration
        progress.share = if (length == C.TIME_UNSET || length <= 0) 0f
        else (player.currentPosition.toFloat() / length).coerceIn(0f, 1f)

        val lyrics = RearMusic.lyrics?.takeIf { it.songId == player.currentMediaItem?.mediaId }
        if (lyrics != null) {
            setLine(lyrics.lineAt(player.currentPosition), next = false)
        } else {
            val after = player.nextMediaItemIndex
                .takeIf { it != C.INDEX_UNSET && it != player.currentMediaItemIndex }
                ?.let { player.getMediaItemAt(it).mediaMetadata }
            val name = listOfNotNull(after?.title, after?.artist).filter { it.isNotBlank() }.joinToString(" · ")
            setLine(name, next = true)
        }

        // The panel is an OLED and this page can stay for hours: it moves by a few pixels each minute.
        ticks++
        val step = (ticks / 60) % SHIFTS.size
        content.translationX = SHIFTS[step].first * resources.displayMetrics.density
        content.translationY = SHIFTS[step].second * resources.displayMetrics.density
    }

    private fun setLine(value: String, next: Boolean) {
        if (line.text.toString() == value) return
        line.text = value
        line.setTextColor(if (next) 0x99FFFFFF.toInt() else 0xF2FFFFFF.toInt())
        line.setTextSize(TypedValue.COMPLEX_UNIT_DIP, if (next) 12.5f else 15f)
        val icon = if (next && value.isNotEmpty()) {
            context.getDrawable(R.drawable.ic_rear_next)?.apply {
                setTint(0x99FFFFFF.toInt())
                setBounds(0, 0, dp(15f), dp(15f))
            }
        } else {
            null
        }
        line.compoundDrawablePadding = dp(6f)
        line.setCompoundDrawablesRelative(icon, null, null, null)
    }

    // --- The cover -----------------------------------------------------------------------------------

    private fun loadCover(url: String?) {
        if (coverSet && url == coverUrl) return
        coverSet = true
        coverUrl = url
        if (url == null) return setNoCover()
        lastCover?.takeIf { it.first == url }?.let { (_, picture, colours) -> return setCover(picture, colours) }
        covers.execute {
            if (coverUrl != url) return@execute
            val picture = try {
                decode(download(url))
            } catch (e: IOException) {
                // Never the address: a server's can hold a login.
                Log.w(MusicService.TAG, "rear: cover not loaded (${e.javaClass.simpleName})")
                null
            }
            val colours = picture?.let(::washOf)
            post {
                if (coverUrl != url) return@post
                if (picture == null || colours == null) {
                    setNoCover()
                } else {
                    lastCover = Triple(url, picture, colours)
                    setCover(picture, colours)
                }
            }
        }
    }

    private fun setCover(picture: Bitmap, colours: Bitmap) {
        cover.setBackgroundColor(Color.TRANSPARENT)
        cover.setPadding(0, 0, 0, 0)
        cover.setImageBitmap(picture)
        wash.setImageBitmap(colours)
    }

    private fun setNoCover() {
        wash.setImageDrawable(null)
        cover.setBackgroundColor(0xFF1C1508.toInt())
        val inside = dp(20f)
        cover.setPadding(inside, inside, inside, inside)
        cover.setImageResource(R.drawable.ic_rear_note)
    }

    private fun download(url: String): ByteArray {
        // A song kept on this phone brought its cover along (no internet needed).
        MusicDownloads.cover(context, url)?.let { return it.readBytes() }
        val conn = URL(url).openConnection() as? HttpURLConnection ?: throw IOException("not a web address")
        try {
            conn.connectTimeout = 8_000
            conn.readTimeout = 10_000
            conn.setRequestProperty("User-Agent", MusicService.USER_AGENT)
            if (conn.responseCode != 200) throw IOException("HTTP ${conn.responseCode}")
            conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    if (out.size() > MAX_COVER) throw IOException("too big for a cover")
                }
                return out.toByteArray()
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun decode(bytes: ByteArray): Bitmap? {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, size)
        val options = BitmapFactory.Options()
        while (minOf(size.outWidth, size.outHeight) / (options.inSampleSize.coerceAtLeast(1) * 2) >= dp(78f)) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    /** The cover as a few dark dots: stretched over the screen they are a soft light, for one small picture. */
    private fun washOf(picture: Bitmap): Bitmap {
        val small = Bitmap.createScaledBitmap(picture, 48, 48, true)
        var dots = Bitmap.createScaledBitmap(small, 6, 4, true).copy(Bitmap.Config.ARGB_8888, true)
        val hsv = FloatArray(3)
        for (y in 0 until dots.height) {
            for (x in 0 until dots.width) {
                Color.colorToHSV(dots.getPixel(x, y), hsv)
                // White text sits on it, and the panel is an OLED: never bright.
                hsv[2] = (hsv[2] * 0.42f).coerceAtMost(0.34f)
                dots.setPixel(x, y, Color.HSVToColor(hsv))
            }
        }
        // Grown in small steps: in one go the dots' edges show as bands.
        repeat(4) { dots = Bitmap.createScaledBitmap(dots, dots.width * 2, dots.height * 2, true) }
        return dots
    }

    fun release() {
        coverUrl = null
        covers.shutdownNow()
    }

    // --- Parts ---------------------------------------------------------------------------------------

    private fun dp(value: Float): Int = (value * resources.displayMetrics.density + 0.5f).toInt()

    /** Sizes in dp, not the phone's text size: the screen is 2 cm high and has no room to grow. */
    private fun text(size: Float, color: Int, lines: Int) = TextView(context).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_DIP, size)
        setTextColor(color)
        maxLines = lines
        ellipsize = TextUtils.TruncateAt.END
        includeFontPadding = false
    }

    private fun button(icon: Int, big: Boolean = false, act: (Player) -> Unit) = ImageButton(context).apply {
        setImageResource(icon)
        val ripple = TypedValue()
        context.theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, ripple, true)
        setBackgroundResource(ripple.resourceId)
        scaleType = ImageView.ScaleType.FIT_CENTER
        val inside = dp(if (big) 6f else 12f)
        setPadding(inside, inside, inside, inside)
        setOnClickListener { RearMusic.player?.let(act) }
    }

    companion object {
        private const val MAX_COVER = 4 * 1024 * 1024

        /** For the page that takes this one's place after the power button: the same song, at once. */
        private var lastCover: Triple<String, Bitmap, Bitmap>? = null
        private val SHIFTS = listOf(0f to 0f, 1.5f to 1f, 3f to 0f, 1.5f to -1f)
    }
}

/** The gold line under the lyrics. */
private class RearProgress(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    var share = 0f
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    override fun onDraw(canvas: Canvas) {
        val r = height / 2f
        paint.color = 0x33FFFFFF
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), r, r, paint)
        if (share <= 0f) return
        paint.color = 0xFFFFA938.toInt()
        canvas.drawRoundRect(0f, 0f, maxOf(height.toFloat(), width * share), height.toFloat(), r, r, paint)
    }
}
