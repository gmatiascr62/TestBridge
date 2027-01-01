package com.testbridgeapp.android

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.core.graphics.scale

/**
 * Carga una imagen sin ocupar memoria de mas: reduce por potencias de dos
 * mientras el lado menor siga siendo de al menos [minSide]. Null si no es legible.
 */
private fun ContentResolver.decode(uri: Uri, minSide: Int): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
    var sample = 1
    while (minOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= minSide) sample *= 2
    val options = BitmapFactory.Options().apply { inSampleSize = sample }
    return openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
}

/** Recorta al centro y deja la imagen de [size] x [size]. */
fun ContentResolver.readSquare(uri: Uri, size: Int): Bitmap? = try {
    decode(uri, size)?.let { image ->
        val side = minOf(image.width, image.height)
        Bitmap.createBitmap(image, (image.width - side) / 2, (image.height - side) / 2, side, side)
            .scale(size, size)
    }
} catch (_: Exception) {
    null
}

/** Conserva la imagen entera, con el lado menor de hasta [maxSide] y el mayor de hasta 4 veces eso. */
fun ContentResolver.readWhole(uri: Uri, maxSide: Int): Bitmap? = try {
    decode(uri, maxSide)?.let { image ->
        val ratio = minOf(
            1f,
            maxSide.toFloat() / minOf(image.width, image.height),
            maxSide * 4f / maxOf(image.width, image.height),
        )
        if (ratio == 1f) {
            image
        } else {
            image.scale(
                (image.width * ratio).toInt().coerceAtLeast(1),
                (image.height * ratio).toInt().coerceAtLeast(1),
            )
        }
    }
} catch (_: Exception) {
    null
}
