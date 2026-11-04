package com.fluttering13.terpsichore

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.accurate.AccuratePoseDetectorOptions
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.Assume.assumeTrue
import java.io.File
import java.util.concurrent.TimeUnit

/** Run on a fresh minified release to exercise reflective ML Kit registration. */
class AccuratePoseDeviceTest {
    @Test fun detectsPeopleInLocalVideoFixtures() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val assets = instrumentation.context.assets
        assumeTrue("Local video fixtures are required",
            assets.list("pose3d")?.toSet()?.containsAll(listOf("A.mp4", "B.mp4")) == true)
        for (side in listOf("A", "B")) {
            val file = File.createTempFile("pose-check-", ".mp4", instrumentation.targetContext.cacheDir)
            val media = MediaMetadataRetriever()
            val detector = PoseDetection.getClient(AccuratePoseDetectorOptions.Builder()
                .setDetectorMode(AccuratePoseDetectorOptions.SINGLE_IMAGE_MODE)
                .setPreferredHardwareConfigs(AccuratePoseDetectorOptions.CPU).build())
            try {
                assets.open("pose3d/$side.mp4").use { src -> file.outputStream().use { src.copyTo(it) } }
                media.setDataSource(file.absolutePath)
                var found = 0
                for (time in listOf(0L, 600000L, 1100000L)) {
                    val bitmap = requireNotNull(media.getFrameAtTime(time, MediaMetadataRetriever.OPTION_CLOSEST))
                    try {
                        val pose = Tasks.await(detector.process(InputImage.fromBitmap(bitmap, 0)), 60, TimeUnit.SECONDS)
                        if (pose.allPoseLandmarks.isNotEmpty()) found++
                    } finally { bitmap.recycle() }
                }
                assertTrue("Packaged model must detect a person in $side", found > 0)
            } finally {
                detector.close()
                media.release()
                file.delete()
            }
        }
    }

    @Test fun bundledModelsInitializeAndInferForBothTracks() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        for (asset in listOf(
            "mlkit_pose/pose_person_detector_f16.tflite",
            "mlkit_pose/pose_landmark_detector_full_f16_inf.tflite",
            "mlkit_pose/pose_tracking_graph.binarypb",
            "mlkit_pose/pose_non_tracking_graph.binarypb",
        )) {
            context.assets.open(asset).use { assertTrue("Missing or empty $asset", it.read() >= 0) }
        }
        // No network/model download API is used. An empty frame may return no
        // landmarks, but must still initialize and run the packaged models.
        for (mode in listOf(AccuratePoseDetectorOptions.STREAM_MODE,
            AccuratePoseDetectorOptions.SINGLE_IMAGE_MODE)) {
            val options = AccuratePoseDetectorOptions.Builder()
                .setDetectorMode(mode)
                .setPreferredHardwareConfigs(AccuratePoseDetectorOptions.CPU)
                .build()
            val detectors = List(2) { PoseDetection.getClient(options) }
            val bitmap = Bitmap.createBitmap(640, 640, Bitmap.Config.ARGB_8888)
            try {
                val image = InputImage.fromBitmap(bitmap, 0)
                val jobs = detectors.map { it.process(image) }
                jobs.forEach { Tasks.await(it, 60, TimeUnit.SECONDS) }
            } finally {
                detectors.forEach { it.close() }
                bitmap.recycle()
            }
        }
    }
}
