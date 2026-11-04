package com.fluttering13.terpsichore

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertNotNull
import org.junit.Test

/** Guards dependency reflection entry points against release-only R8 removal. */
class ReleaseReflectionDeviceTest {
    @Test fun runtimeDiscoveredComponentsRetainConstructors() {
        val loader = InstrumentationRegistry.getInstrumentation().targetContext.classLoader
        for (name in listOf(
            "androidx.work.OverwritingInputMerger",
            "androidx.work.ArrayCreatingInputMerger",
            "androidx.work.impl.WorkDatabase_Impl",
            "com.google.mlkit.common.internal.CommonComponentRegistrar",
            "com.google.mlkit.vision.common.internal.VisionCommonRegistrar",
            "com.google.mlkit.vision.pose.internal.PoseRegistrar",
            "org.apache.commons.compress.archivers.zip.AsiExtraField",
        )) {
            val component = Class.forName(name, true, loader).getConstructor().newInstance()
            assertNotNull(name, component)
        }
    }
}
