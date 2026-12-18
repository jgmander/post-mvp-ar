package com.post.spatial

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val geoChannelName = "com.postspatial.ar/geospatial"
    private val voiceChannelName = "com.postspatial.voice/dictation"
    private val reqAudioCode = 0x451

    private var methodChannel: MethodChannel? = null
    private var voiceChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingVoiceStartResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, geoChannelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "anchorModel" -> {
                    val lat = call.argument<Double>("lat")
                    val lng = call.argument<Double>("lng")
                    Log.d("MainActivity", "anchorModel stub: lat=$lat, lng=$lng")
                    result.success(true)
                }
                "startArSession", "stopArSession" -> result.success(true)
                else -> result.notImplemented()
            }
        }

        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, voiceChannelName)
        voiceChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> handleVoiceStart(result)
                "stop" -> {
                    stopVoiceRecognizer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isWearableMicConnected(): Boolean {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            am.getDevices(AudioManager.GET_DEVICES_INPUTS).any { dev ->
                dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    dev.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    dev.type == AudioDeviceInfo.TYPE_WIRED_HEADSET
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun handleVoiceStart(result: MethodChannel.Result) {
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) {
            pendingVoiceStartResult = result
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), reqAudioCode)
            return
        }
        startVoiceRecognizer(result)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqAudioCode) {
            val pending = pendingVoiceStartResult
            pendingVoiceStartResult = null
            if (pending != null) {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    startVoiceRecognizer(pending)
                } else {
                    pending.error("MIC_DENIED", "Allow microphone access to dictate spatial notes.", null)
                }
            }
        }
    }

    private fun startVoiceRecognizer(result: MethodChannel.Result) {
        stopVoiceRecognizer()
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            result.error("UNAVAILABLE", "On-device speech recognition is not available.", null)
            return
        }
        val wearable = isWearableMicConnected()
        val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
        speechRecognizer = recognizer

        recognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {
                val norm = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f).toDouble()
                voiceChannel?.invokeMethod("onLevel", norm)
            }
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onError(error: Int) {
                if (error != SpeechRecognizer.ERROR_CLIENT) {
                    voiceChannel?.invokeMethod("onError", "Tap mic to speak again.")
                }
            }
            override fun onResults(results: Bundle?) {
                val top = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                if (!top.isNullOrBlank()) {
                    voiceChannel?.invokeMethod(
                        "onTranscript",
                        mapOf("text" to top, "isFinal" to true, "wearable" to wearable)
                    )
                }
            }
            override fun onPartialResults(partialResults: Bundle?) {
                val part = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                if (!part.isNullOrBlank()) {
                    voiceChannel?.invokeMethod(
                        "onTranscript",
                        mapOf("text" to part, "isFinal" to false, "wearable" to wearable)
                    )
                }
            }
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        recognizer.startListening(intent)
        result.success(mapOf("started" to true, "wearable" to wearable))
    }

    private fun stopVoiceRecognizer() {
        try {
            speechRecognizer?.stopListening()
            speechRecognizer?.destroy()
        } catch (_: Throwable) {
        }
        speechRecognizer = null
    }

    override fun onDestroy() {
        stopVoiceRecognizer()
        super.onDestroy()
    }
}
