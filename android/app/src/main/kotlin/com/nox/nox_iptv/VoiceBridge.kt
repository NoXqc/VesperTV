package com.nox.nox_iptv

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Vesper AI's voice (lib/services/vesper_ai/voice_input.dart): Android's own
 * speech recognizer (the remote's microphone on Android TV goes through it),
 * text-to-speech for replies, and the "assistant" launch — VesperTV started
 * with ACTION_ASSIST when a user made it the device's assistant with
 * `adb shell settings put secure assistant com.nox.nox_iptv/.MainActivity`.
 *
 * MethodChannel `vespertv/voice`: available, hasPermission, requestPermission,
 * start {lang}, stop, cancel, speak {text, lang}, stopSpeaking, takeAssist.
 * EventChannel `vespertv/voice/events`: {type: ready|partial|final|level|
 * error|end, text?, value?, code?}. Dart gets `assist` calls on the method
 * channel while running.
 */
class VoiceBridge(private val activity: Activity) {
    companion object {
        const val PERMISSION_REQUEST = 4731
        const val NOTIFICATION_PERMISSION_REQUEST = 4732
        private const val TAG = "VesperVoice"
        private const val PREFS_NAME = "vespertv_voice"
        private const val KEY_NOTIFY_PERMISSION_ASKED = "news_notify_permission_asked"
        private const val SPEAKING_CHECK_MS = 15_000L
    }

    private val appContext: Context
        get() = activity.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var events: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null
    private var pendingPermission: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: Pair<String, String>? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var legacyFocusHeld = false
    private var noisyReceiverRegistered = false
    private var speakingMisses = 0

    private val hasAudioFocus: Boolean
        get() = audioFocusRequest != null || legacyFocusHeld

    /** Phone-only audio focus: stop on LOSS / LOSS_TRANSIENT, keep reading on short notification ducks. */
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                stopNewsInternally("audio focus lost ($change)")
            }
        }
    }

    /** Phone-only: stop reading if headphones unplug or Bluetooth drops so the speaker doesn't blurt out. */
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                stopNewsInternally("audio becoming noisy")
            }
        }
    }

    /** Stored callback identity so dispose() only clears NewsReadService when this bridge still owns it. */
    private val serviceStopCallback: () -> Unit = {
        stopNewsInternally("notification or swipe")
    }

    /**
     * AOSP's TextToSpeech gives no callback when the voice service crashes or updates mid-story
     * (onServiceDisconnected). Poll isSpeaking every 15 s while a story is read; two misses in a
     * row mean the engine is gone.
     */
    private val speakingCheck = object : Runnable {
        override fun run() {
            if (newsLast == null) {
                speakingMisses = 0
                return
            }
            val speaking = try {
                tts?.isSpeaking == true
            } catch (_: Exception) {
                false
            }
            if (speaking) {
                speakingMisses = 0
                mainHandler.postDelayed(this, SPEAKING_CHECK_MS)
                return
            }
            speakingMisses++
            if (speakingMisses >= 2) {
                val deadId = newsId
                Log.w(TAG, "TTS engine stopped speaking mid-story; dropping engine")
                endNewsReading()
                dropEngine()
                report("cancelled news $deadId")
            } else {
                mainHandler.postDelayed(this, SPEAKING_CHECK_MS)
            }
        }
    }

    /** A News story waiting for the engine ([speakNews]). */
    private data class PendingNews(
        val parts: List<String>,
        val lang: String,
        val id: Int,
        val rate: Float,
        val background: Boolean,
        val title: String,
        val stopLabel: String,
        val channelName: String?,
        val serviceStarted: Boolean,
    )

    /** Notification details kept only while NewsReadService is active for the current reading. */
    private data class ActiveNotification(
        val title: String,
        val stopLabel: String,
        val channelName: String?,
    )

    private var pendingNews: PendingNews? = null
    private var activeNotification: ActiveNotification? = null

    /** The News story being read: its id and last part's utterance id. */
    @Volatile private var newsLast: String? = null
    @Volatile private var newsId = 0
    private var progressSet = false
    private var assistPending = false

    fun connect(messenger: BinaryMessenger) {
        NewsReadService.onStopRequested = serviceStopCallback
        channel = MethodChannel(messenger, "vespertv/voice").also {
            it.setMethodCallHandler(::handle)
        }
        EventChannel(messenger, "vespertv/voice/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    events = sink
                }

                override fun onCancel(arguments: Any?) {
                    events = null
                }
            })
    }

    /** The activity was (re)started for the assistant. */
    fun onIntent(intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_ASSIST && action != Intent.ACTION_VOICE_COMMAND &&
            action != "android.intent.action.VOICE_ASSIST") return
        // Consumed: a later recreation must not open the panel again.
        intent.action = Intent.ACTION_MAIN
        // Dart takes it with takeAssist (at start-up, and on this call when
        // it is already running), so it can't be lost or opened twice.
        assistPending = true
        channel?.invokeMethod("assist", null)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val note = activeNotification
            if (granted && note != null && activeNewsId() != 0) {
                NewsReadService.start(appContext, note.title, note.stopLabel, note.channelName)
            }
            return true
        }
        if (requestCode != PERMISSION_REQUEST) return false
        pendingPermission?.success(
            grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
        return true
    }

    fun dispose() {
        if (NewsReadService.onStopRequested === serviceStopCallback) {
            NewsReadService.onStopRequested = null
        }
        endNewsReading()
        recognizer?.destroy()
        recognizer = null
        dropEngine()
    }

    private fun hasPermission() = ContextCompat.checkSelfPermission(
        activity, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(
                try {
                    SpeechRecognizer.isRecognitionAvailable(activity)
                } catch (e: Exception) {
                    false
                })
            "hasPermission" -> result.success(hasPermission())
            "requestPermission" -> {
                if (hasPermission()) {
                    result.success(true)
                } else {
                    pendingPermission?.success(false)
                    pendingPermission = result
                    ActivityCompat.requestPermissions(
                        activity, arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
                }
            }
            "start" -> {
                start(call.argument<String>("lang"))
                result.success(null)
            }
            "stop" -> {
                recognizer?.stopListening()
                result.success(null)
            }
            "cancel" -> {
                recognizer?.cancel()
                result.success(null)
            }
            "speak" -> {
                speak(call.argument<String>("text") ?: "", call.argument<String>("lang") ?: "en")
                result.success(null)
            }
            "stopSpeaking" -> {
                endNewsReading()
                try {
                    tts?.stop()
                } catch (_: Exception) {
                }
                result.success(null)
            }
            "speakNews" -> {
                val parts = call.argument<List<String>>("parts") ?: emptyList()
                val lang = call.argument<String>("lang") ?: "en"
                val id = call.argument<Number>("id")?.toInt() ?: 0
                val rate = (call.argument<Number>("rate")?.toFloat() ?: 1.0f).coerceIn(0.5f, 4.0f)
                val background = call.argument<Boolean>("background") ?: false
                val title = call.argument<String>("title") ?: ""
                val stopLabel = call.argument<String>("stopLabel") ?: "Stop"
                val channelName = call.argument<String>("channelName")
                result.success(
                    speakNews(parts, lang, id, rate, background, title, stopLabel, channelName)
                )
            }
            "takeAssist" -> {
                val pending = assistPending
                assistPending = false
                result.success(pending)
            }
            else -> result.notImplemented()
        }
    }

    private fun send(type: String, extra: Map<String, Any?> = emptyMap()) {
        events?.success(mapOf("type" to type) + extra)
    }

    private fun start(lang: String?) {
        if (!hasPermission()) {
            send("error", mapOf("code" to "permission"))
            send("end")
            return
        }
        val r = recognizer ?: try {
            SpeechRecognizer.createSpeechRecognizer(activity).also { recognizer = it }
        } catch (e: Exception) {
            Log.w(TAG, "No speech recognizer: ${e.javaClass.simpleName}")
            send("error", mapOf("code" to "unavailable"))
            send("end")
            return
        }
        r.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) = send("ready")
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) = send("level", mapOf("value" to rmsdB.toDouble()))
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onError(error: Int) {
                val code = when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "nomatch"
                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "network"
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission"
                    SpeechRecognizer.ERROR_AUDIO -> "audio"
                    SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "busy"
                    else -> "error$error"
                }
                Log.i(TAG, "recognizer error $code")
                send("error", mapOf("code" to code))
                send("end")
            }

            override fun onResults(results: Bundle?) {
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull() ?: ""
                send("final", mapOf("text" to text))
                send("end")
            }

            override fun onPartialResults(partialResults: Bundle?) {
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull() ?: return
                if (text.isNotBlank()) send("partial", mapOf("text" to text))
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, activity.packageName)
            if (!lang.isNullOrBlank()) {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang)
            }
        }
        try {
            r.cancel()
            r.startListening(intent)
        } catch (e: Exception) {
            Log.w(TAG, "startListening failed: ${e.javaClass.simpleName}")
            send("error", mapOf("code" to "unavailable"))
            send("end")
        }
    }

    /** Same TV check as MainActivity: TV boxes never request audio focus or start NewsReadService. */
    private fun isTelevisionDevice(): Boolean {
        val uiMode = appContext.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val isTvUiMode = uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
        val pm = appContext.packageManager
        val hasLeanback = pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
        return isTvUiMode || hasLeanback
    }

    private fun speechAudioAttributes(): AudioAttributes =
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()

    private fun requestAudioFocus(attrs: AudioAttributes): Boolean {
        if (hasAudioFocus) return true
        val am = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return true
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attrs)
                    .setOnAudioFocusChangeListener(focusListener)
                    .build()
                val res = am.requestAudioFocus(req)
                if (res == AudioManager.AUDIOFOCUS_REQUEST_FAILED) {
                    false
                } else {
                    audioFocusRequest = req
                    true
                }
            } else {
                @Suppress("DEPRECATION")
                val res = am.requestAudioFocus(
                    focusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                )
                if (res == AudioManager.AUDIOFOCUS_REQUEST_FAILED) {
                    false
                } else {
                    legacyFocusHeld = true
                    true
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "requestAudioFocus failed: ${e.javaClass.simpleName}")
            true
        }
    }

    private fun abandonAudioFocus() {
        if (!hasAudioFocus) return
        val am = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audioFocusRequest?.let { am?.abandonAudioFocusRequest(it) }
                audioFocusRequest = null
            } else {
                @Suppress("DEPRECATION")
                am?.abandonAudioFocus(focusListener)
                legacyFocusHeld = false
            }
        } catch (_: Exception) {
            audioFocusRequest = null
            legacyFocusHeld = false
        }
    }

    private fun activeNewsId(): Int =
        pendingNews?.id ?: if (newsLast != null) newsId else 0

    /** Single clean-up for every way a News reading ends. */
    private fun endNewsReading() {
        pendingNews = null
        newsLast = null
        activeNotification = null
        mainHandler.removeCallbacks(speakingCheck)
        speakingMisses = 0
        unregisterNoisyReceiver()
        abandonAudioFocus()
        NewsReadService.stop(appContext)
    }

    /** Shuts down the shared TTS engine so the next call creates a fresh one. */
    private fun dropEngine() {
        val engine = tts
        tts = null
        ttsReady = false
        progressSet = false
        pendingSpeech = null
        if (engine != null) {
            try {
                engine.stop()
            } catch (_: Exception) {
            }
            try {
                engine.shutdown()
            } catch (_: Exception) {
            }
        }
    }

    private fun createTtsEngine(): TextToSpeech {
        var created: TextToSpeech? = null
        val engine = TextToSpeech(appContext) { status ->
            mainHandler.post { onTtsInit(created, status) }
        }
        created = engine
        tts = engine
        return engine
    }

    private fun startSpeakingCheck() {
        mainHandler.removeCallbacks(speakingCheck)
        speakingMisses = 0
        mainHandler.postDelayed(speakingCheck, SPEAKING_CHECK_MS)
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        try {
            ContextCompat.registerReceiver(
                appContext,
                noisyReceiver,
                IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            noisyReceiverRegistered = true
        } catch (e: Exception) {
            Log.w(TAG, "registerNoisyReceiver failed: ${e.javaClass.simpleName}")
        }
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        noisyReceiverRegistered = false
        try {
            appContext.unregisterReceiver(noisyReceiver)
        } catch (_: Exception) {
        }
    }

    /**
     * Android 13+: ask for POST_NOTIFICATIONS once ever when background reading starts on a phone,
     * without waiting for the answer, so the Stop notification can appear.
     */
    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) return
        if (activity.isFinishing || activity.isDestroyed) return
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_NOTIFY_PERMISSION_ASKED, false)) return
        prefs.edit().putBoolean(KEY_NOTIFY_PERMISSION_ASKED, true).apply()
        try {
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST,
            )
        } catch (e: Exception) {
            Log.w(TAG, "POST_NOTIFICATIONS request failed: ${e.javaClass.simpleName}")
        }
    }

    /**
     * The user's Android TTS speech rate (Settings.Secure.TTS_DEFAULT_RATE, 100 = 1x). Calling
     * setSpeechRate overrides the system default, so we scale from this base to preserve
     * accessibility preferences.
     */
    private fun systemSpeechRate(): Float {
        val raw = try {
            Settings.Secure.getInt(
                appContext.contentResolver,
                Settings.Secure.TTS_DEFAULT_RATE,
                100,
            )
        } catch (_: Exception) {
            100
        }
        return if (raw > 0) raw / 100f else 1.0f
    }

    private fun stopNewsInternally(reason: String) {
        mainHandler.post {
            val activeId = activeNewsId()
            endNewsReading()
            if (activeId != 0) {
                try {
                    tts?.stop()
                } catch (_: Exception) {
                }
                Log.i(TAG, "news reading stopped ($reason)")
                report("cancelled news $activeId")
            }
        }
    }

    /**
     * News "Read it" (NewsSpeech): [parts] already cut at sentence ends under the engine's limit
     * (getMaxSpeechInputLength, ~4000), the first flushing whatever spoke, the rest queued. Each
     * part's start = `part news <id> <partIndex>`; the last part's end = `finished news <id>` to
     * Dart; a stop or an error = `cancelled news <id>`.
     *
     * On Android phones with [background] enabled, [NewsReadService] starts right here while
     * VesperTV is on screen (Android 12+ refuses foreground services started in the background).
     * Audio focus and headphone-disconnect detection are used on phones only; TV boxes send false
     * focus losses.
     */
    private fun speakNews(
        parts: List<String>,
        lang: String,
        id: Int,
        rate: Float,
        background: Boolean,
        title: String,
        stopLabel: String,
        channelName: String?,
        serviceAlreadyStarted: Boolean = false,
    ): String {
        val utterances = mutableListOf<Pair<Int, String>>()
        parts.forEachIndexed { partIdx, part ->
            for (piece in chunk(part)) {
                if (piece.isNotBlank()) utterances.add(partIdx to piece)
            }
        }
        if (utterances.isEmpty()) {
            endNewsReading()
            return "nothing to read"
        }
        val phone = !isTelevisionDevice()
        var serviceStarted = serviceAlreadyStarted
        if (phone && background) {
            if (!serviceAlreadyStarted) {
                serviceStarted = NewsReadService.start(appContext, title, stopLabel, channelName)
                activeNotification = if (serviceStarted) {
                    ActiveNotification(title, stopLabel, channelName)
                } else {
                    null
                }
                if (serviceStarted) maybeRequestNotificationPermission()
            } else {
                activeNotification = ActiveNotification(title, stopLabel, channelName)
            }
        } else {
            activeNotification = null
            NewsReadService.stop(appContext)
            serviceStarted = false
        }
        pendingSpeech = null
        val engine = tts
        if (engine == null || !ttsReady) {
            newsLast = null
            mainHandler.removeCallbacks(speakingCheck)
            speakingMisses = 0
            pendingNews = PendingNews(
                parts, lang, id, rate, background, title, stopLabel, channelName, serviceStarted,
            )
            if (engine == null) {
                try {
                    createTtsEngine()
                } catch (e: Exception) {
                    Log.w(TAG, "TextToSpeech create failed: ${e.javaClass.simpleName}")
                    endNewsReading()
                    dropEngine()
                    report("cancelled news $id")
                    return "failed: ${e.javaClass.simpleName}"
                }
            }
            return "waiting for the text-to-speech engine"
        }
        if (phone) {
            val attrs = speechAudioAttributes()
            engine.setAudioAttributes(attrs)
            if (!requestAudioFocus(attrs)) {
                endNewsReading()
                report("cancelled news $id")
                return "audio focus refused"
            }
        }
        listenForProgress(engine)
        return try {
            engine.language = Locale.forLanguageTag(lang)
            val effectiveRate = (systemSpeechRate() * rate).coerceAtLeast(0.1f)
            // AOSP setSpeechRate returns SUCCESS for any positive rate; engines that cap high
            // speeds do so silently internally.
            engine.setSpeechRate(effectiveRate)
            newsId = id
            val last = utterances.last()
            newsLast = "news$id:${last.first}:${utterances.size - 1}"
            for ((uIdx, pair) in utterances.withIndex()) {
                val (partIdx, text) = pair
                val res = engine.speak(
                    text,
                    if (uIdx == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD,
                    null,
                    "news$id:$partIdx:$uIdx",
                )
                if (res != TextToSpeech.SUCCESS) {
                    Log.w(TAG, "speakNews part $uIdx returned error ($res); dropping engine")
                    endNewsReading()
                    dropEngine()
                    report("cancelled news $id")
                    return "failed: speak returned error"
                }
            }
            if (phone) registerNoisyReceiver()
            startSpeakingCheck()
            "reading ${utterances.size} part(s), lang $lang, rate ${rate}x"
        } catch (e: Exception) {
            Log.w(TAG, "speakNews failed: ${e.javaClass.simpleName}")
            endNewsReading()
            dropEngine()
            report("cancelled news $id")
            "failed: ${e.javaClass.simpleName}"
        }
    }

    /** Runs the TTS init callback on the main thread so state and service calls stay race-free. */
    private fun onTtsInit(engine: TextToSpeech?, status: Int) {
        if (tts == null || engine !== tts) return
        if (status != TextToSpeech.SUCCESS) {
            Log.w(TAG, "TTS init failed (status=$status)")
            val failedNewsId = pendingNews?.id ?: 0
            endNewsReading()
            dropEngine()
            if (failedNewsId != 0) {
                report("cancelled news $failedNewsId")
            }
            return
        }
        ttsReady = true
        val p = pendingSpeech
        pendingSpeech = null
        val n = pendingNews
        pendingNews = null
        if (n != null) {
            speakNews(
                n.parts,
                n.lang,
                n.id,
                n.rate,
                n.background,
                n.title,
                n.stopLabel,
                n.channelName,
                serviceAlreadyStarted = n.serviceStarted,
            )
        } else if (p != null) {
            speak(p.first, p.second)
        }
    }

    /** A part still over the engine's limit: cut at a space, else hard. */
    private fun chunk(text: String): List<String> {
        val max = try {
            TextToSpeech.getMaxSpeechInputLength()
        } catch (_: Exception) {
            4000
        } - 100
        if (text.length <= max) return listOf(text)
        val out = mutableListOf<String>()
        var rest = text
        while (rest.length > max) {
            val space = rest.lastIndexOf(' ', max)
            val cut = if (space > max / 3) space else max
            out.add(rest.substring(0, cut).trim())
            rest = rest.substring(cut).trim()
        }
        if (rest.isNotEmpty()) out.add(rest)
        return out
    }

    private fun listenForProgress(engine: TextToSpeech) {
        if (progressSet) return
        progressSet = true
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                if (utteranceId == null) return
                mainHandler.post {
                    if (newsLast == null) return@post
                    val id = newsId
                    val prefix = "news$id:"
                    if (!utteranceId.startsWith(prefix)) return@post
                    speakingMisses = 0
                    val part = utteranceId.substring(prefix.length).substringBefore(':').toIntOrNull()
                        ?: return@post
                    report("part news $id $part")
                }
            }

            override fun onDone(utteranceId: String?) {
                if (utteranceId == null) return
                mainHandler.post {
                    if (utteranceId == newsLast) {
                        val finishedId = newsId
                        endNewsReading()
                        report("finished news $finishedId")
                    }
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                newsEnded(utteranceId, stopEngine = true)
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                newsEnded(utteranceId, stopEngine = true)
            }

            override fun onStop(utteranceId: String?, interrupted: Boolean) {
                newsEnded(utteranceId, stopEngine = false)
            }
        })
    }

    /** A part of the story being read stopped or failed: the reading is over. */
    private fun newsEnded(utteranceId: String?, stopEngine: Boolean) {
        if (utteranceId == null) return
        mainHandler.post {
            val last = newsLast ?: return@post
            val finishedId = newsId
            if (!utteranceId.startsWith("news$finishedId:")) return@post
            if (last.startsWith("news$finishedId:")) {
                endNewsReading()
                if (stopEngine) {
                    try {
                        tts?.stop()
                    } catch (_: Exception) {
                    }
                }
                report("cancelled news $finishedId")
            }
        }
    }

    /** To Dart's VoiceInput (`speech`), on the main thread. */
    private fun report(event: String) {
        mainHandler.post { channel?.invokeMethod("speech", event) }
    }

    private fun speak(text: String, lang: String) {
        if (text.isBlank()) return
        val oldNewsId = activeNewsId()
        if (oldNewsId != 0) {
            endNewsReading()
            report("cancelled news $oldNewsId")
        }
        val engine = tts
        if (engine == null) {
            pendingSpeech = text to lang
            try {
                createTtsEngine()
            } catch (e: Exception) {
                Log.w(TAG, "TextToSpeech create failed: ${e.javaClass.simpleName}")
                dropEngine()
            }
            return
        }
        if (!ttsReady) {
            pendingSpeech = text to lang
            return
        }
        try {
            // Engine is shared with News "Read it": follow the user's Android TTS speed setting.
            engine.setSpeechRate(systemSpeechRate())
            engine.language = Locale.forLanguageTag(lang)
            val res = engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "vesper")
            if (res != TextToSpeech.SUCCESS) {
                Log.w(TAG, "speak returned error ($res); dropping engine")
                dropEngine()
            }
        } catch (e: Exception) {
            Log.w(TAG, "speak failed: ${e.javaClass.simpleName}")
            dropEngine()
        }
    }
}
