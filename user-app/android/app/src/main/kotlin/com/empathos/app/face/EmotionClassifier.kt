package com.empathos.app.face

import android.content.Context
import android.util.Log
import org.tensorflow.lite.Interpreter
import org.tensorflow.lite.gpu.CompatibilityList
import org.tensorflow.lite.gpu.GpuDelegate
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel

/**
 * Our fine-tuned mobilenet_7 (ml/face, REPORT.md). Takes a 224x224 RGB face crop with values
 * 0-255 and returns the 7 calibrated probabilities in [LABELS] order. The mean subtraction and
 * the temperature are inside the model.
 *
 * Runs on the graphics chip when the phone supports it, else on the processor ([backend]).
 */
class EmotionClassifier(context: Context, preferGpu: Boolean = true, threads: Int = 4) : AutoCloseable {
    private var gpu: GpuDelegate? = null
    private val interpreter: Interpreter
    val backend: String
    private val input: ByteBuffer = ByteBuffer.allocateDirect(4 * SIZE * SIZE * 3).order(ByteOrder.nativeOrder())
    private val output = Array(1) { FloatArray(LABELS.size) }

    init {
        val model = load(context, MODEL)
        var made: Interpreter? = null
        if (preferGpu) {
            try {
                val list = CompatibilityList()
                if (list.isDelegateSupportedOnThisDevice) {
                    val d = GpuDelegate(list.bestOptionsForThisDevice)
                    made = Interpreter(model, Interpreter.Options().addDelegate(d))
                    gpu = d
                }
            } catch (e: Throwable) {
                Log.w("FaceEmotion", "GPU not available, using the processor", e)
                gpu?.close()
                gpu = null
                made = null
            }
        }
        backend = if (made != null) "gpu" else "cpu"
        interpreter = made ?: Interpreter(model, Interpreter.Options().setNumThreads(threads))
    }

    /** [rgb]: SIZE*SIZE*3 values 0-255, row by row. */
    fun classify(rgb: FloatArray): FloatArray {
        input.rewind()
        input.asFloatBuffer().put(rgb)
        input.rewind()
        interpreter.run(input, output)
        return output[0].copyOf()
    }

    override fun close() {
        interpreter.close()
        gpu?.close()
    }

    companion object {
        const val SIZE = 224
        const val MODEL = "face/face_emotion.tflite"

        /** The model's output order (labels.json). */
        val LABELS = listOf("anger", "disgust", "fear", "happiness", "neutral", "sadness", "surprise")

        fun load(context: Context, asset: String): MappedByteBuffer {
            val fd = context.assets.openFd(asset)
            FileInputStream(fd.fileDescriptor).use { stream ->
                return stream.channel.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength)
            }
        }
    }
}
