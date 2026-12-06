package com.nagardristhi.nagardristhi_mobile

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val frameExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val videoSessions = mutableMapOf<String, MediaMetadataRetriever>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nagardristhi/video_frames"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openVideo" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("invalid_arguments", "A video path is required.", null)
                        return@setMethodCallHandler
                    }
                    frameExecutor.execute {
                        try {
                            val retriever = MediaMetadataRetriever()
                            try {
                                retriever.setDataSource(path)
                                val durationMs = retriever
                                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                                    ?.toLongOrNull()
                                    ?: throw IllegalArgumentException(
                                        "Could not read the selected video's duration."
                                    )
                                if (durationMs <= 0) {
                                    throw IllegalArgumentException(
                                        "The selected video has no duration."
                                    )
                                }
                                val sessionId = UUID.randomUUID().toString()
                                videoSessions[sessionId] = retriever
                                mainHandler.post {
                                    result.success(
                                        mapOf(
                                            "sessionId" to sessionId,
                                            "durationMs" to durationMs
                                        )
                                    )
                                }
                            } catch (error: Exception) {
                                retriever.release()
                                throw error
                            }
                        } catch (error: Exception) {
                            mainHandler.post {
                                result.error(
                                    "video_open_failed",
                                    error.message ?: "Could not open the selected video.",
                                    null
                                )
                            }
                        }
                    }
                }
                "extractFrame" -> {
                    val sessionId = call.argument<String>("sessionId")
                    val timeMs = call.argument<Number>("timeMs")?.toLong()
                    val maxSide = call.argument<Number>("maxSide")?.toInt()
                    if (sessionId.isNullOrBlank() || timeMs == null || timeMs < 0 ||
                        maxSide == null || maxSide < 1
                    ) {
                        result.error("invalid_arguments", "Invalid video frame request.", null)
                        return@setMethodCallHandler
                    }
                    frameExecutor.execute {
                        try {
                            val retriever = videoSessions[sessionId]
                                ?: throw IllegalStateException("The video session is closed.")
                            val jpeg = extractFrame(retriever, timeMs, maxSide)
                            mainHandler.post { result.success(jpeg) }
                        } catch (error: Exception) {
                            mainHandler.post {
                                result.error(
                                    "frame_extraction_failed",
                                    error.message ?: "Could not extract the requested video frame.",
                                    null
                                )
                            }
                        }
                    }
                }
                "closeVideo" -> {
                    val sessionId = call.argument<String>("sessionId")
                    frameExecutor.execute {
                        videoSessions.remove(sessionId)?.release()
                        mainHandler.post { result.success(null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun extractFrame(
        retriever: MediaMetadataRetriever,
        timeMs: Long,
        maxSide: Int
    ): ByteArray {
        val frame = retriever.getFrameAtTime(
            timeMs * 1000,
            MediaMetadataRetriever.OPTION_CLOSEST
        ) ?: throw IllegalStateException("No video frame exists at ${timeMs}ms.")

        val scale = minOf(1.0, maxSide.toDouble() / max(frame.width, frame.height))
        val width = max(1, (frame.width * scale).roundToInt())
        val height = max(1, (frame.height * scale).roundToInt())
        val resized = if (width == frame.width && height == frame.height) {
            frame
        } else {
            Bitmap.createScaledBitmap(frame, width, height, true)
        }

        return try {
            ByteArrayOutputStream().use { output ->
                if (!resized.compress(Bitmap.CompressFormat.JPEG, 90, output)) {
                    throw IllegalStateException("Could not encode the video frame.")
                }
                output.toByteArray()
            }
        } finally {
            if (resized !== frame) resized.recycle()
            frame.recycle()
        }
    }

    override fun onDestroy() {
        frameExecutor.execute {
            videoSessions.values.forEach(MediaMetadataRetriever::release)
            videoSessions.clear()
        }
        frameExecutor.shutdown()
        super.onDestroy()
    }
}
