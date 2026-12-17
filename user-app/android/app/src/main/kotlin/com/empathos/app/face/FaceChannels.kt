package com.empathos.app.face

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

/**
 * The face check's link to Flutter (lib/face/face_emotion_service.dart):
 * - "empathos/face": start, stop, parityCheck
 * - "empathos/face/readings": one map per frame read
 * - the platform view "empathos/face/preview": the camera picture
 */
class FaceChannels(private val context: Context, owner: LifecycleOwner, engine: FlutterEngine) {
    private var sink: EventChannel.EventSink? = null
    private val face = FaceEmotionEngine(context, owner) { sink?.success(it) }
    private val main = Handler(Looper.getMainLooper())

    init {
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "empathos/face/readings").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
        MethodChannel(messenger, "empathos/face").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> face.start { error -> if (error == null) result.success(null) else result.error("camera", error, null) }
                "stop" -> {
                    face.stop()
                    result.success(null)
                }
                "parityCheck" -> parityCheck(call.argument<String>("file") ?: "face_parity.bin", result)
                else -> result.notImplemented()
            }
        }
        engine.platformViewsController.registry.registerViewFactory("empathos/face/preview", PreviewFactory())
    }

    fun dispose() = face.close()

    private inner class PreviewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            val view = PreviewView(context).apply {
                // A TextureView, which Flutter can place and clip like its own widgets.
                implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                scaleType = PreviewView.ScaleType.FILL_CENTER
            }
            face.attachPreview(view)
            return object : PlatformView {
                override fun getView(): View = view
                override fun dispose() = face.attachPreview(null)
            }
        }
    }

    /**
     * The on-phone parity check (ml/face/export.py writes the file; adb copies it into the app's
     * private folder with run-as, debug builds only). Runs the 24 saved faces through the model and compares with the
     * probabilities the laptop got.
     */
    private fun parityCheck(name: String, result: MethodChannel.Result) {
        val file = File(context.filesDir, name)
        if (!file.exists()) return result.error("missing", "No ${file.path}", null)
        face.withClassifier { model ->
            try {
                val bytes = file.readBytes()
                val out = run(model, bytes).toMutableMap()
                out["backend"] = model.backend
                // For the report: the same faces on the processor only.
                for (threads in listOf(4, 2)) {
                    EmotionClassifier(context, preferGpu = false, threads = threads).use { cpu ->
                        out["cpu${threads}MsPerFace"] = run(cpu, bytes).getValue("msPerFace")
                    }
                }
                main.post { result.success(out) }
            } catch (e: Exception) {
                main.post { result.error("parity", e.message, null) }
            }
        }
    }

    private fun run(model: EmotionClassifier, bytes: ByteArray): Map<String, Any> {
        val size = EmotionClassifier.SIZE * EmotionClassifier.SIZE * 3
        val n = ByteBuffer.wrap(bytes, 0, 4).order(ByteOrder.LITTLE_ENDIAN).int
        val floats = ByteBuffer.wrap(bytes, 4 + n * size, n * 7 * 4).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
        var agree = 0
        var maxDiff = 0f
        var ms = 0L
        val rgb = FloatArray(size)
        model.classify(rgb) // warm-up: the first run sets the model up, so it isn't timed
        for (s in 0 until n) {
            val base = 4 + s * size
            for (i in 0 until size) rgb[i] = (bytes[base + i].toInt() and 0xFF).toFloat()
            val t = SystemClock.elapsedRealtime()
            val got = model.classify(rgb)
            ms += SystemClock.elapsedRealtime() - t
            val want = FloatArray(7) { floats.get(s * 7 + it) }
            if (got.indices.maxBy { got[it] } == want.indices.maxBy { want[it] }) agree++
            for (i in 0 until 7) maxDiff = maxOf(maxDiff, abs(got[i] - want[i]))
        }
        return mapOf("n" to n, "agree" to agree, "maxDiff" to maxDiff.toDouble(), "msPerFace" to ms.toDouble() / n)
    }
}
