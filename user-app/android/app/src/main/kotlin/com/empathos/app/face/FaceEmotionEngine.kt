package com.empathos.app.face

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.PointF
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.util.Size
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facedetector.FaceDetector
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * The face check, on the phone only: the front camera, BlazeFace to find the face, frame checks,
 * then our emotion model. Each reading goes to [onReading] on the main thread. Frames are read in
 * memory and dropped; nothing is saved or sent anywhere.
 */
class FaceEmotionEngine(
    private val context: Context,
    private val owner: LifecycleOwner,
    private val onReading: (Map<String, Any?>) -> Unit,
) {
    private val worker: ExecutorService = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var provider: ProcessCameraProvider? = null
    private var preview: Preview? = null
    private var previewView: PreviewView? = null
    private var detector: FaceDetector? = null
    private var classifier: EmotionClassifier? = null
    @Volatile private var running = false
    private var lastRun = 0L
    private val debug = context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0

    /** The camera picture, when the screen shows one (FacePreviewFactory). */
    fun attachPreview(view: PreviewView?) {
        previewView = view
        preview?.surfaceProvider = view?.surfaceProvider
    }

    fun start(onDone: (String?) -> Unit) {
        if (running) return onDone(null)
        running = true
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            try {
                val p = future.get()
                provider = p
                val pv = Preview.Builder().build()
                pv.surfaceProvider = previewView?.surfaceProvider
                preview = pv
                val analysis = ImageAnalysis.Builder()
                    .setResolutionSelector(
                        ResolutionSelector.Builder()
                            .setResolutionStrategy(
                                ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER),
                            )
                            .build(),
                    )
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
                    .build()
                analysis.setAnalyzer(worker) { image -> analyse(image) }
                p.unbindAll()
                if (!p.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)) {
                    running = false
                    return@addListener onDone("no-front-camera")
                }
                p.bindToLifecycle(owner, CameraSelector.DEFAULT_FRONT_CAMERA, pv, analysis)
                onDone(null)
            } catch (e: Exception) {
                Log.w(TAG, "camera start failed", e)
                running = false
                onDone(e.message ?: "camera-failed")
            }
        }, ContextCompat.getMainExecutor(context))
    }

    fun stop() {
        running = false
        provider?.unbindAll()
        preview = null
    }

    /** Frees the models; the engine can't be started again afterwards. */
    fun close() {
        stop()
        worker.execute {
            detector?.close()
            classifier?.close()
            detector = null
            classifier = null
        }
        worker.shutdown()
    }

    /** Runs [block] on the worker thread with the emotion model loaded (the parity check). */
    fun withClassifier(block: (EmotionClassifier) -> Unit) = worker.execute { block(loadClassifier()) }

    private fun loadClassifier() = classifier ?: EmotionClassifier(context).also { classifier = it }

    private fun loadDetector() = detector ?: FaceDetector.createFromOptions(
        context,
        FaceDetector.FaceDetectorOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetPath(DETECTOR).build())
            .setRunningMode(RunningMode.IMAGE)
            .setMinDetectionConfidence(0.6f)
            .build(),
    ).also { detector = it }

    private fun analyse(image: ImageProxy) {
        try {
            if (!running) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastRun < EVERY_MS) return
            lastRun = now
            val frame = upright(image)
            val reading = read(frame)
            frame.recycle()
            reading["ms"] = (SystemClock.elapsedRealtime() - now).toInt()
            // Debug builds: the numbers only (never the picture), for tuning the frame checks.
            if (debug) Log.d(TAG, reading.filterKeys { it != "probs" }.mapValues { (_, v) -> if (v is Double) "%.2f".format(v) else v }.toString() +
                ((reading["probs"] as? List<*>)?.let { p -> " probs=" + EmotionClassifier.LABELS.indices.joinToString(" ") { EmotionClassifier.LABELS[it].take(4) + "=%.2f".format(p[it] as Double) } } ?: ""))
            if (running) main.post { onReading(reading) }
        } catch (e: Exception) {
            Log.w(TAG, "frame failed", e)
        } finally {
            image.close()
        }
    }

    /** The frame turned the right way up (the front camera's frames come sideways). */
    private fun upright(image: ImageProxy): Bitmap {
        val raw = image.toBitmap()
        val deg = image.imageInfo.rotationDegrees
        if (deg == 0) return raw
        val turned = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, Matrix().apply { postRotate(deg.toFloat()) }, true)
        raw.recycle()
        return turned
    }

    /** Debug only: frame facts and how many faces each rotation finds (numbers, never the picture). */
    /** The frame's average brightness (0-255), from every 4th pixel of every 4th row. */
    private fun meanLight(frame: Bitmap): Float {
        val w = frame.width
        val row = IntArray(w)
        var sum = 0f
        var n = 0
        for (y in 0 until frame.height step 4) {
            frame.getPixels(row, 0, w, 0, y, w, 1)
            for (x in 0 until w step 4) {
                val p = row[x]
                sum += 0.299f * (p shr 16 and 0xFF) + 0.587f * (p shr 8 and 0xFF) + 0.114f * (p and 0xFF)
                n++
            }
        }
        return sum / n
    }

    /** A brightened copy, so the face finder still works in a dim room. */
    private fun brighten(frame: Bitmap, gain: Float): Bitmap {
        val out = Bitmap.createBitmap(frame.width, frame.height, Bitmap.Config.ARGB_8888)
        val cm = android.graphics.ColorMatrix().apply { setScale(gain, gain, gain, 1f) }
        android.graphics.Canvas(out).drawBitmap(frame, 0f, 0f, android.graphics.Paint().apply { colorFilter = android.graphics.ColorMatrixColorFilter(cm) })
        return out
    }

    private fun read(raw: Bitmap): MutableMap<String, Any?> {
        val light = meanLight(raw)
        var frame = raw
        var found = loadDetector().detect(BitmapImageBuilder(frame).build()).detections()
        if (found.isEmpty() && light < DIM_FRAME) {
            frame = brighten(raw, (TARGET_LIGHT / light.coerceAtLeast(8f)).coerceAtMost(4f))
            found = loadDetector().detect(BitmapImageBuilder(frame).build()).detections()
        }
        try {
            return readFace(frame, found, light)
        } finally {
            if (frame !== raw) frame.recycle()
        }
    }

    private fun readFace(frame: Bitmap, found: List<com.google.mediapipe.tasks.components.containers.Detection>, light: Float): MutableMap<String, Any?> {
        if (found.isEmpty()) {
            return mutableMapOf("status" to if (light < DIM_FRAME) "dark" else "noFace", "faces" to 0, "frameLight" to light.toDouble())
        }
        // The biggest face is the person holding the phone.
        val d = found.maxBy { it.boundingBox().width() * it.boundingBox().height() }
        val k = d.keypoints().orElse(null)
        fun point(i: Int) = k?.getOrNull(i)?.let { PointF(it.x() * frame.width, it.y() * frame.height) }
        val face = FaceBox(
            box = RectF(d.boundingBox()),
            rightEye = point(0),
            leftEye = point(1),
            nose = point(2),
            score = d.categories().firstOrNull()?.score() ?: 0f,
        )
        val crop = FaceCrop.crop(frame, face)
        val share = face.box.width() / minOf(frame.width, frame.height)
        val status = when {
            share < MIN_FACE_SHARE -> "tooFar"
            crop.turn > MAX_TURN -> "turned"
            light < MIN_LIGHT -> "dark"
            crop.brightness > MAX_LIGHT -> "bright"
            crop.sharpness < MIN_SHARPNESS -> "blurry"
            else -> "ok"
        }
        val out = mutableMapOf<String, Any?>(
            "status" to status,
            "faces" to found.size,
            "faceShare" to share.toDouble(),
            "turn" to crop.turn.toDouble(),
            "brightness" to crop.brightness.toDouble(),
            "sharpness" to crop.sharpness.toDouble(),
            "frameLight" to light.toDouble(),
        )
        if (status == "ok") out["probs"] = loadClassifier().classify(crop.rgb).map { it.toDouble() }
        return out
    }

    companion object {
        private const val TAG = "FaceEmotion"
        const val DETECTOR = "face/blaze_face_short_range.tflite"

        /** About 6 readings a second: enough to follow a face, easy on the battery. */
        const val EVERY_MS = 160L

        /** The face's width as a share of the frame's shorter side. */
        const val MIN_FACE_SHARE = 0.18f
        const val MAX_TURN = 0.45f
        /** On the whole frame: below this the room is too dark to read a face. */
        const val MIN_LIGHT = 45f
        /** Below this the face finder gets a brightened copy of the frame. */
        const val DIM_FRAME = 100f
        const val TARGET_LIGHT = 130f
        const val MAX_LIGHT = 225f
        const val MIN_SHARPNESS = 12f
    }
}
