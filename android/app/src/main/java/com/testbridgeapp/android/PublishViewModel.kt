package com.testbridgeapp.android

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.annotation.StringRes
import androidx.core.graphics.scale
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.storage.storage
import java.io.ByteArrayOutputStream
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.json.JSONArray

private const val ICON_SIZE = 512
private const val FORM_OWNER = "formOwner"
private val PACKAGE_NAME = Regex("[A-Za-z][A-Za-z0-9_]*([.][A-Za-z][A-Za-z0-9_]*)+")

data class MyApp(
    val id: String,
    val name: String,
    val packageName: String,
    val status: String,
    val iconPath: String?,
)

data class PublishState(
    /** Es null mientras no se haya cargado. */
    val apps: List<MyApp>? = null,
    val loadFailed: Boolean = false,
    val icons: Map<String, Bitmap> = emptyMap(),
    val formOpen: Boolean = false,
    val formIcon: Bitmap? = null,
    val sending: Boolean = false,
    @param:StringRes val formError: Int? = null,
)

class PublishViewModel(
    application: Application,
    private val savedState: SavedStateHandle,
) : AndroidViewModel(application) {

    private val supabase = (application as TestBridgeApp).supabase

    private val mutableState = MutableStateFlow(PublishState())
    val state: StateFlow<PublishState> = mutableState.asStateFlow()

    private var profileId: String? = null
    private var loadJob: Job? = null
    private var iconJob: Job? = null
    private var sendJob: Job? = null

    // Se conserva entre reintentos para no subir dos veces el mismo icono.
    private var uploadedIconPath: String? = null

    /** Si cambio la cuenta, descarta lo que habia de la anterior. */
    fun open(newProfileId: String) {
        if (newProfileId != profileId) {
            listOf(loadJob, iconJob, sendJob).forEach { it?.cancel() }
            profileId = newProfileId
            uploadedIconPath = null
            // Si Android cerro la app en segundo plano, se vuelve al formulario abierto.
            mutableState.value = PublishState(formOpen = savedState.get<String>(FORM_OWNER) == newProfileId)
        }
        loadApps()
    }

    fun loadApps() {
        val owner = profileId ?: return
        val client = supabase ?: return
        loadJob?.cancel()
        mutableState.update { it.copy(loadFailed = false) }
        loadJob = viewModelScope.launch {
            try {
                client.awaitSession()
                // RLS tambien muestra apps aprobadas de otros: aca van solo las propias.
                val rows = client.postgrest.from("apps")
                    .select(Columns.list("id", "name", "package_name", "status", "icon_path")) {
                        filter { eq("owner_id", owner) }
                        order("created_at", Order.DESCENDING)
                    }
                    .data
                val apps = parseApps(rows)
                mutableState.update { it.copy(apps = apps) }
                apps.mapNotNull { it.iconPath }
                    .filterNot { it in state.value.icons }
                    .forEach { path -> launch { loadIcon(path) } }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                mutableState.update { it.copy(loadFailed = true) }
            }
        }
    }

    private suspend fun loadIcon(path: String) {
        val bitmap = supabase?.downloadIcon(path) ?: return
        mutableState.update { it.copy(icons = it.icons + (path to bitmap)) }
    }

    fun openForm() {
        savedState[FORM_OWNER] = profileId
        mutableState.update { it.copy(formOpen = true, formError = null) }
    }

    fun closeForm() {
        if (state.value.sending) return
        iconJob?.cancel()
        uploadedIconPath = null
        savedState[FORM_OWNER] = null
        mutableState.update { it.copy(formOpen = false, formIcon = null, formError = null) }
    }

    fun pickIcon(uri: Uri) {
        if (state.value.sending) return
        iconJob?.cancel()
        iconJob = viewModelScope.launch {
            val icon = withContext(Dispatchers.IO) { readIcon(uri) }
            if (icon != null) uploadedIconPath = null
            mutableState.update {
                it.copy(
                    formIcon = icon ?: it.formIcon,
                    formError = if (icon == null) R.string.publish_error_icon_unreadable else null,
                )
            }
        }
    }

    fun submit(name: String, packageName: String, link: String, description: String) {
        val owner = profileId ?: return
        val client = supabase ?: return
        val current = state.value
        if (current.sending) return
        val icon = current.formIcon
        val cleanPackage = packageName.trim()
        val cleanLink = link.trim()
        val error = when {
            icon == null -> R.string.publish_error_icon_missing
            name.isBlank() -> R.string.publish_error_name
            !PACKAGE_NAME.matches(cleanPackage) || cleanPackage.length > 255 ->
                R.string.publish_error_package
            !cleanLink.startsWith("https://play.google.com/") || cleanPackage !in cleanLink ->
                R.string.publish_error_link
            description.isBlank() -> R.string.publish_error_description
            else -> null
        }
        if (error != null || icon == null) {
            mutableState.update { it.copy(formError = error) }
            return
        }
        mutableState.update { it.copy(sending = true, formError = null) }
        sendJob = viewModelScope.launch {
            try {
                client.awaitSession()
                val path = uploadedIconPath ?: "$owner/${UUID.randomUUID()}.png".also { newPath ->
                    val bytes = withContext(Dispatchers.Default) { icon.toPng() }
                    client.storage.from(ICON_BUCKET).upload(newPath, bytes)
                    uploadedIconPath = newPath
                }
                client.postgrest.rpc(
                    "submit_app",
                    buildJsonObject {
                        put("p_name", name.trim())
                        put("p_package_name", cleanPackage)
                        put("p_description", description.trim())
                        put("p_opt_in_url", cleanLink)
                        put("p_icon_path", path)
                    },
                )
                uploadedIconPath = null
                savedState[FORM_OWNER] = null
                mutableState.update { it.copy(sending = false, formOpen = false, formIcon = null) }
                loadApps()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                mutableState.update { it.copy(sending = false, formError = errorMessage(e)) }
            }
        }
    }

    // El servidor responde con estos codigos (ver submit_app en supabase/migrations).
    private fun errorMessage(e: Exception): Int {
        val message = e.message.orEmpty()
        return when {
            "app_duplicate" in message -> R.string.publish_error_duplicate
            "link_mismatch" in message -> R.string.publish_error_link
            "too_many_pending" in message -> R.string.publish_error_too_many
            else -> R.string.publish_error_generic
        }
    }

    private fun parseApps(rows: String): List<MyApp> {
        val array = JSONArray(rows)
        return List(array.length()) { index ->
            val row = array.getJSONObject(index)
            MyApp(
                id = row.getString("id"),
                name = row.getString("name"),
                packageName = row.getString("package_name"),
                status = row.getString("status"),
                iconPath = if (row.isNull("icon_path")) null else row.getString("icon_path"),
            )
        }
    }

    /** Recorta al centro y reduce a 512 x 512. Devuelve null si no es una imagen legible. */
    private fun readIcon(uri: Uri): Bitmap? = try {
        val resolver = getApplication<Application>().contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        // Evita cargar en memoria una foto enorme a tamano completo.
        var sample = 1
        while (minOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= ICON_SIZE) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?.let { image ->
                val side = minOf(image.width, image.height)
                Bitmap.createBitmap(
                    image,
                    (image.width - side) / 2,
                    (image.height - side) / 2,
                    side,
                    side,
                ).scale(ICON_SIZE, ICON_SIZE)
            }
    } catch (_: Exception) {
        null
    }

    private fun Bitmap.toPng(): ByteArray = ByteArrayOutputStream().use {
        compress(Bitmap.CompressFormat.PNG, 100, it)
        it.toByteArray()
    }
}
