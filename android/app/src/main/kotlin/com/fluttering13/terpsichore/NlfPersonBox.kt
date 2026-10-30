package com.fluttering13.terpsichore

/** Inverse of Bitmap.createBitmap's clockwise rotation, in image-edge coordinates. */
internal object NlfPersonBox {
    fun toOriginal(x: Double, y: Double, width: Int, height: Int, degrees: Int): Pair<Double,Double> =
        when (degrees) {
            0 -> x to y
            90 -> y to height-x
            180 -> width-x to height-y
            270 -> width-y to x
            else -> throw IllegalArgumentException("Expected a quarter turn")
        }
}
