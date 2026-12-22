package com.nox.nox_iptv

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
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
        private const val TAG = "VesperVoice"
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

    private var pendingNews: PendingNews? = null

    /** The News story being read: its id and last part's utterance id. */
    @Volatile private var newsLast: String? = null
    @Volatile private var newsId = 0
    private var progressSet = false
    private var assistPending = false

    fun connect(messenger: BinaryMessenger) {
        NewsReadService.onStopRequested = { stopNewsInternally("notification or swipe") }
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
        if (requestCode != PERMISSION_REQUEST) return false
        pendingPermission?.success(
            grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
        return true
    }

    fun dispose() {
        NewsReadService.onStopRequested = null
        pendingNews = null
        newsLast = null
        abandonAudioFocus()
        NewsReadService.stop(appContext)
        recognizer?.destroy()
        recognizer = null
        tts?.stop()
        tts?.shutdown()
        tts = null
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
                pendingNews = null
                newsLast = null
                tts?.stop()
                abandonAudioFocus()
                NewsReadService.stop(appContext)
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

    private fun stopNewsInternally(reason: String) {
        mainHandler.post {
            val activeId = pendingNews?.id ?: if (newsLast != null) newsId else 0
            pendingNews = null
            newsLast = null
            try {
                tts?.stop()
            } catch (_: Exception) {
            }
            abandonAudioFocus()
            NewsReadService.stop(appContext)
            if (activeId != 0) {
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
     * Audio focus is requested on phones only; TV boxes send false focus losses.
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
            abandonAudioFocus()
            NewsReadService.stop(appContext)
            return "nothing to read"
        }
        val phone = !isTelevisionDevice()
        var serviceStarted = serviceAlreadyStarted
        if (phone && background) {
            if (!serviceAlreadyStarted) {
                serviceStarted = NewsReadService.start(appContext, title, stopLabel, channelName)
            }
        } else {
            NewsReadService.stop(appContext)
            serviceStarted = false
        }
        val engine = tts
        if (engine == null || !ttsReady) {
            pendingNews = PendingNews(
                parts, lang, id, rate, background, title, stopLabel, channelName, serviceStarted,
            )
            if (engine == null) {
                tts = TextToSpeech(appContext) { status -> onTtsInit(status) }
            }
            return "waiting for the text-to-speech engine"
        }
        if (phone) {
            val attrs = speechAudioAttributes()
            engine.setAudioAttributes(attrs)
            if (!requestAudioFocus(attrs)) {
                newsLast = null
                NewsReadService.stop(appContext)
                report("cancelled news $id")
                return "audio focus refused"
            }
        }
        listenForProgress(engine)
        return try {
            engine.language = Locale.forLanguageTag(lang)
            val applied = applyRate(engine, rate)
            newsId = id
            val last = utterances.last()
            newsLast = "news$id:${last.first}:${utterances.size - 1}"
            utterances.forEachIndexed { uIdx, (partIdx, text) ->
                engine.speak(
                    text,
                    if (uIdx == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD,
                    null,
                    "news$id:$partIdx:$uIdx",
                )
            }
            "reading ${utterances.size} part(s), lang $lang, rate ${applied}x"
        } catch (e: Exception) {
            Log.w(TAG, "speakNews failed: ${e.javaClass.simpleName}")
            newsLast = null
            abandonAudioFocus()
            NewsReadService.stop(appContext)
            report("cancelled news $id")
            "failed: ${e.javaClass.simpleName}"
        }
    }

    /** Runs the TTS init callback on the main thread so state and service calls stay race-free. */
    private fun onTtsInit(status: Int) {
        mainHandler.post {
            if (tts == null) return@post
            ttsReady = status == TextToSpeech.SUCCESS
            val p = pendingSpeech
            pendingSpeech = null
            if (ttsReady && p != null) speak(p.first, p.second)
            val n = pendingNews
            pendingNews = null
            if (n != null) {
                if (ttsReady) {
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
                } else {
                    abandonAudioFocus()
                    NewsReadService.stop(appContext)
                    report("cancelled news ${n.id}")
                }
            }
        }
    }

    /**
     * Sets the engine's speech rate. Some engines cap rates above 2x or 3x and return ERROR:
     * step down so the story still plays, and return the rate accepted.
     */
    private fun applyRate(engine: TextToSpeech, wanted: Float): Float {
        if (engine.setSpeechRate(wanted) == TextToSpeech.SUCCESS) return wanted
        for (fallback in floatArrayOf(3.0f, 2.0f, 1.5f, 1.0f)) {
            if (fallback < wanted && engine.setSpeechRate(fallback) == TextToSpeech.SUCCESS) {
                Log.i(TAG, "speech rate ${wanted}x refused, using ${fallback}x")
                return fallback
            }
        }
        return 1.0f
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
                    val id = newsId
                    val prefix = "news$id:"
                    if (!utteranceId.startsWith(prefix)) return@post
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
                        newsLast = null
                        if (newsId == finishedId && newsLast == null) {
                            abandonAudioFocus()
                            NewsReadService.stop(appContext)
                            report("finished news $finishedId")
                        }
                    }
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                newsEnded(utteranceId)
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                newsEnded(utteranceId)
            }

            override fun onStop(utteranceId: String?, interrupted: Boolean) {
                newsEnded(utteranceId)
            }
        })
    }

    /** A part of the story being read stopped or failed: the reading is over. */
    private fun newsEnded(utteranceId: String?) {
        if (utteranceId == null) return
        mainHandler.post {
            val last = newsLast ?: return@post
            val finishedId = newsId
            if (!utteranceId.startsWith("news$finishedId:")) return@post
            if (last.startsWith("news$finishedId:")) {
                newsLast = null
                if (newsId == finishedId && newsLast == null) {
                    abandonAudioFocus()
                    NewsReadService.stop(appContext)
                    report("cancelled news $finishedId")
                }
            }
        }
    }

    /** To Dart's VoiceInput (`speech`), on the main thread. */
    private fun report(event: String) {
        mainHandler.post { channel?.invokeMethod("speech", event) }
    }

    private fun speak(text: String, lang: String) {
        if (text.isBlank()) return
        val oldNewsId = pendingNews?.id ?: if (newsLast != null) newsId else 0
        if (oldNewsId != 0) {
            pendingNews = null
            newsLast = null
            abandonAudioFocus()
            NewsReadService.stop(appContext)
            report("cancelled news $oldNewsId")
        }
        val engine = tts
        if (engine == null) {
            pendingSpeech = text to lang
            tts = TextToSpeech(appContext) { status -> onTtsInit(status) }
            return
        }
        if (!ttsReady) {
            pendingSpeech = text to lang
            return
        }
        try {
            // Engine is shared with News "Read it": Vesper AI replies always stay at normal speed.
            engine.setSpeechRate(1.0f)
            engine.language = Locale.forLanguageTag(lang)
            engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "vesper")
        } catch (e: Exception) {
            Log.w(TAG, "speak failed: ${e.javaClass.simpleName}")
        }
    }
}
