package com.fluttering13.terpsichore

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.util.Log
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import kotlin.math.*

/** Opt-in audit against a saved cache. Writes only separate cache-directory reports. */
class Pose3dRecoveryDeviceTest {
    @Test fun auditRotatedDetectionRecovery() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val path=InstrumentationRegistry.getArguments().getString("poseCache")
        assumeTrue("Pass poseCache to audit a local saved comparison",path!=null)
        val context=instrumentation.targetContext
        val source=JSONObject(File(path!!).readText())
        val candidate=JSONObject(source.toString())
        val rows=JSONArray()
        val report=JSONObject().put("samples",rows)
        val reportFile=File(context.cacheDir,"pose3d-recovery-report.json")
        var recovered=0
        NlfPose3d(context,2).use { model ->
            for ((side,index) in listOf("a" to 0,"b" to 1)) {
                val track=source.getJSONObject("project").getJSONArray("tracks").getJSONObject(index)
                val samples=source.getJSONArray(side)
                val output=JSONArray()
                val retriever=MediaMetadataRetriever()
                try {
                    retriever.setDataSource(track.getString("path"))
                    for (i in 0 until samples.length()) {
                        val seconds=samples.getJSONArray(i).getDouble(0)
                        val timeUs=track.getLong("start")+(seconds*track.getDouble("rate")*1e6).roundToLong()
                        val original=checkNotNull(retriever.getFrameAtTime(timeUs,MediaMetadataRetriever.OPTION_CLOSEST))
                        val ratio=min(1.0,1280.0/max(original.width,original.height))
                        val scaled=if(ratio<1) Bitmap.createScaledBitmap(original,max(1,(original.width*ratio).toInt()),
                            max(1,(original.height*ratio).toInt()),true) else original
                        val bitmap=if(scaled.config==Bitmap.Config.ARGB_8888) scaled else checkNotNull(scaled.copy(Bitmap.Config.ARGB_8888,false))
                        try {
                            val events=JSONArray()
                            val started=System.nanoTime()
                            val baseline=model.infer(bitmap,false) { events.put("baseline $it") }
                            val pose=baseline ?: model.infer(bitmap,true) { events.put("retry $it") }
                            if(baseline==null && pose!=null) recovered++
                            if(pose!=null) {
                                assertEquals(68,pose.size)
                                assertTrue(pose.all { it.isFinite() })
                                val span=(0..16).maxOf { j -> sqrt((0..2).sumOf { k -> (pose[j*4+k]-pose[k]).pow(2) }) }
                                assertTrue("Nondegenerate $side at $seconds: $span",span>.15 && span<4)
                            }
                            val points=if(pose==null) JSONObject.NULL else JSONArray((0..16).map { j -> JSONArray(pose.subList(j*4,j*4+4)) })
                            output.put(JSONArray().put(seconds).put(points))
                            rows.put(JSONObject().put("side",side).put("seconds",seconds).put("sourceUs",timeUs)
                                .put("baseline",baseline!=null).put("recovered",baseline==null && pose!=null)
                                .put("detected",pose!=null).put("events",events).put("points",points)
                                .put("elapsedMs",(System.nanoTime()-started)/1e6))
                            reportFile.writeText(report.toString(2))
                            Log.i("Pose3dRecovery","$side t=$seconds baseline=${baseline!=null} detected=${pose!=null} $events")
                        } finally {
                            if(bitmap!==scaled) bitmap.recycle()
                            if(scaled!==original) scaled.recycle()
                            original.recycle()
                        }
                    }
                } finally { retriever.release() }
                candidate.put(side,output)
            }
        }
        report.put("recoveredCount",recovered)
        reportFile.writeText(report.toString(2))
        File(context.cacheDir,"pose3d-recovery-candidate.json").writeText(candidate.toString())
        assertTrue("Expected rotation retries to recover at least one missing sample",recovered>0)
    }
}
