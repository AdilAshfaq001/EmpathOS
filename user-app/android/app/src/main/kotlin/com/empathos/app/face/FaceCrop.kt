package com.empathos.app.face

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.RectF
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max

/** Where the face is in the frame, in pixels: its box and BlazeFace's eye and nose points. */
data class FaceBox(val box: RectF, val rightEye: PointF?, val leftEye: PointF?, val nose: PointF?, val score: Float)

/** What the frame checks found, besides the crop itself. */
data class CropResult(val rgb: FloatArray, val brightness: Float, val sharpness: Float, val turn: Float, val size: Float)

/**
 * Cuts the face out of the frame for the emotion model: a square around the face box, turned so
 * the eyes are level, scaled to 224x224. Also measures what the frame checks need.
 */
object FaceCrop {
    /**
     * The square's side as a multiple of BlazeFace's box. Chosen on FER+ validation images
     * (ml/face/crop_scale.py: median 1.17 over 1,455 faces) so the crop matches what the model learned on.
     */
    var scale = 1.17f

    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)

    /** FER+ pictures, which the model learned from, are 48x48 greyscale. */
    const val TRAIN_SIDE = 48
    private const val WORK = TRAIN_SIDE * 4

    /**
     * The crop is made to look like a training picture: cut at 192x192, turned grey, shrunk to
     * 48x48 (4x4 averages) and scaled back up to 224x224 the way training did (bilinear, half-pixel
     * centres, as tf.image.resize). Sharp colour crops were out of what the model knows, and it
     * fell back to "neutral" for the subtler faces.
     */
    fun crop(frame: Bitmap, face: FaceBox): CropResult {
        val cx = face.box.centerX()
        val cy = face.box.centerY()
        val side = max(face.box.width(), face.box.height()) * scale
        // Roll: turn the face so the line between the eyes is level.
        val angle = if (face.rightEye != null && face.leftEye != null) {
            Math.toDegrees(atan2((face.leftEye.y - face.rightEye.y).toDouble(), (face.leftEye.x - face.rightEye.x).toDouble())).toFloat()
        } else 0f
        val m = Matrix().apply {
            postTranslate(-cx, -cy)
            postRotate(-angle)
            postScale(WORK / side, WORK / side)
            postTranslate(WORK / 2f, WORK / 2f)
        }
        val out = Bitmap.createBitmap(WORK, WORK, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(frame, m, paint)
        val px = IntArray(WORK * WORK)
        out.getPixels(px, 0, WORK, 0, 0, WORK, WORK)
        out.recycle()

        val grey = FloatArray(WORK * WORK)
        var sum = 0f
        for (i in px.indices) {
            val p = px[i]
            val y = 0.299f * (p shr 16 and 0xFF) + 0.587f * (p shr 8 and 0xFF) + 0.114f * (p and 0xFF)
            grey[i] = y
            sum += y
        }
        val small = shrink4(grey, WORK)
        val big = upscale(small, TRAIN_SIDE, EmotionClassifier.SIZE)
        val rgb = FloatArray(big.size * 3)
        for (i in big.indices) {
            rgb[i * 3] = big[i]; rgb[i * 3 + 1] = big[i]; rgb[i * 3 + 2] = big[i]
        }
        return CropResult(
            rgb = rgb,
            brightness = sum / px.size,
            sharpness = laplacianVariance(grey, WORK),
            turn = turn(face),
            size = side,
        )
    }

    /** Averages each 4x4 block; whole grey levels, like the uint8 training pictures. */
    fun shrink4(grey: FloatArray, side: Int): FloatArray {
        val n = side / 4
        val out = FloatArray(n * n)
        for (y in 0 until n) for (x in 0 until n) {
            var s = 0f
            for (dy in 0 until 4) for (dx in 0 until 4) s += grey[(y * 4 + dy) * side + x * 4 + dx]
            out[y * n + x] = Math.round(s / 16f).toFloat()
        }
        return out
    }

    /** Bilinear resize with half-pixel centres and edge clamping (tf.image.resize, no antialias). */
    fun upscale(src: FloatArray, from: Int, to: Int): FloatArray {
        val out = FloatArray(to * to)
        val k = from.toFloat() / to
        for (y in 0 until to) {
            val fy = ((y + 0.5f) * k - 0.5f).coerceAtLeast(0f)
            val y0 = fy.toInt().coerceAtMost(from - 1)
            val y1 = (y0 + 1).coerceAtMost(from - 1)
            val wy = fy - y0
            for (x in 0 until to) {
                val fx = ((x + 0.5f) * k - 0.5f).coerceAtLeast(0f)
                val x0 = fx.toInt().coerceAtMost(from - 1)
                val x1 = (x0 + 1).coerceAtMost(from - 1)
                val wx = fx - x0
                val top = src[y0 * from + x0] * (1 - wx) + src[y0 * from + x1] * wx
                val bot = src[y1 * from + x0] * (1 - wx) + src[y1 * from + x1] * wx
                out[y * to + x] = top * (1 - wy) + bot * wy
            }
        }
        return out
    }

    /** Sharpness: the variance of the Laplacian over the middle of the face (higher is sharper). */
    fun laplacianVariance(grey: FloatArray, size: Int): Float {
        val from = size / 6
        val to = size - size / 6
        var n = 0
        var s = 0.0
        var s2 = 0.0
        for (y in from until to) {
            for (x in from until to) {
                val i = y * size + x
                val l = grey[i - 1] + grey[i + 1] + grey[i - size] + grey[i + size] - 4 * grey[i]
                s += l
                s2 += l * l
                n++
            }
        }
        val mean = s / n
        return (s2 / n - mean * mean).toFloat()
    }

    /**
     * How far the head is turned left or right: the nose's distance from the middle of the eyes,
     * in eye distances (0 = facing the camera, about 0.5 = clearly turned).
     */
    fun turn(face: FaceBox): Float {
        val r = face.rightEye ?: return 0f
        val l = face.leftEye ?: return 0f
        val n = face.nose ?: return 0f
        val eyes = hypot(l.x - r.x, l.y - r.y)
        if (eyes < 1f) return 0f
        // Along the eye line, so a tilted head doesn't count as turned.
        val ux = (l.x - r.x) / eyes
        val uy = (l.y - r.y) / eyes
        val mx = (l.x + r.x) / 2
        val my = (l.y + r.y) / 2
        return abs((n.x - mx) * ux + (n.y - my) * uy) / eyes
    }
}
