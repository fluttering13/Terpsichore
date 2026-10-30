package com.fluttering13.terpsichore

import org.junit.Assert.*
import org.junit.Test

class NlfPersonBoxTest {
    @Test fun rotatedDetectorPointsReturnToOriginalNonSquareImage() {
        // A known point (123,234) in a 640x480 image, after each clockwise turn.
        for ((angle,point) in listOf(0 to (123.0 to 234.0),90 to (246.0 to 123.0),
            180 to (517.0 to 246.0),270 to (234.0 to 517.0))) {
            assertEquals(123.0 to 234.0,NlfPersonBox.toOriginal(point.first,point.second,640,480,angle))
        }
    }
    @Test fun offImageLandmarksAreNotClampedAndCornersKeepTheirExtent() {
        assertEquals(-10.0 to 500.0,NlfPersonBox.toOriginal(-20.0,-10.0,640,480,90))
        assertEquals(0.0 to 0.0,NlfPersonBox.toOriginal(480.0,0.0,640,480,90))
        assertEquals(640.0 to 480.0,NlfPersonBox.toOriginal(0.0,640.0,640,480,90))
    }
}
