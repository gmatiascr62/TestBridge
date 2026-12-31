package com.testbridgeapp.android

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.Dp
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.storage.storage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

const val ICON_BUCKET = "testbridge-app-icons"

/** Devuelve null si falla: sin icono, las listas siguen siendo utiles. */
suspend fun SupabaseClient.downloadIcon(path: String): Bitmap? = try {
    val bytes = storage.from(ICON_BUCKET).downloadAuthenticated(path)
    withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    null
}

@Composable
fun AppIcon(bitmap: Bitmap?, size: Dp) {
    val modifier = Modifier
        .size(size)
        .clip(RoundedCornerShape(size / 5))
    if (bitmap == null) {
        Box(modifier.background(MaterialTheme.colorScheme.surfaceVariant))
    } else {
        // Decorativo: el nombre de la app esta al lado.
        Image(bitmap = bitmap.asImageBitmap(), contentDescription = null, modifier = modifier)
    }
}
