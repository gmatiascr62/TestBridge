package com.testbridgeapp.android

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import androidx.annotation.StringRes
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.storage.storage
import java.io.ByteArrayOutputStream
import java.time.OffsetDateTime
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
import kotlinx.serialization.json.JsonObjectBuilder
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
    /** Aprobada, pero todavia no abierta a los testers. */
    val waiting: Boolean,
    /** Motivo de TestBridge, si la rechazo. */
    val rejectionReason: String?,
)

data class AppFeedback(
    val isFinal: Boolean,
    val worked: String,
    val failed: String,
    val improve: String,
)

data class Objection(val reason: String, val details: String, val reply: String?)

data class AppTester(
    val assignmentId: String,
    val number: Int,
    val status: String,
    val day: Int,
    val completedDays: Int,
    val evidenceCount: Int,
    /** Es null si todavia no termino. */
    val reviewUntil: OffsetDateTime?,
    val canReview: Boolean,
    val accepted: Boolean,
    val objection: Objection?,
    /** Motivo de TestBridge, si tuvo que decidir. */
    val decision: String?,
    val feedback: List<AppFeedback>,
)

data class PublishState(
    /** Es null mientras no se haya cargado. */
    val apps: List<MyApp>? = null,
    val loadFailed: Boolean = false,
    val icons: Map<String, Bitmap> = emptyMap(),
    /** App cuyos testers se estan mirando. */
    val openApp: MyApp? = null,
    /** Es null mientras no se haya cargado. */
    val testers: List<AppTester>? = null,
    val testersFailed: Boolean = false,
    val reviewing: Boolean = false,
    @param:StringRes val reviewError: Int? = null,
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
    private var testersJob: Job? = null
    private var reviewJob: Job? = null

    // Se conserva entre reintentos para no subir dos veces el mismo icono.
    private var uploadedIconPath: String? = null

    /** Si cambio la cuenta, descarta lo que habia de la anterior. */
    fun open(newProfileId: String) {
        if (newProfileId != profileId) {
            listOf(loadJob, iconJob, sendJob, testersJob, reviewJob).forEach { it?.cancel() }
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
                    .select(Columns.raw("id,name,package_name,status,icon_path,rejection_reason,tests(status)")) {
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

    fun openApp(app: MyApp) {
        mutableState.update { it.copy(openApp = app, testers = null, reviewError = null) }
        loadTesters()
    }

    fun loadTesters() {
        val app = state.value.openApp ?: return
        testersJob?.cancel()
        mutableState.update { it.copy(testersFailed = false) }
        testersJob = viewModelScope.launch {
            try {
                val testers = fetchTesters(app)
                mutableState.update { it.copy(testers = testers) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                mutableState.update { it.copy(testersFailed = true) }
            }
        }
    }

    fun closeApp() {
        if (state.value.reviewing) return
        testersJob?.cancel()
        mutableState.update {
            it.copy(openApp = null, testers = null, testersFailed = false, reviewError = null)
        }
    }

    fun accept(tester: AppTester) = review(tester) { put("p_accept", true) }

    fun objectTo(tester: AppTester, reason: String?, details: String) {
        if (reason == null || details.trim().length < 20) {
            mutableState.update { it.copy(reviewError = R.string.objection_error_incomplete) }
            return
        }
        review(tester) {
            put("p_accept", false)
            put("p_reason", reason)
            put("p_details", details.trim())
        }
    }

    private fun review(tester: AppTester, decision: JsonObjectBuilder.() -> Unit) {
        val client = supabase ?: return
        val app = state.value.openApp ?: return
        if (state.value.reviewing) return
        testersJob?.cancel()
        mutableState.update { it.copy(reviewing = true, reviewError = null) }
        reviewJob = viewModelScope.launch {
            val error = try {
                client.awaitSession()
                client.postgrest.rpc(
                    "review_test",
                    buildJsonObject {
                        put("p_assignment_id", tester.assignmentId)
                        decision()
                    },
                )
                null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if ("review_closed" in e.message.orEmpty()) R.string.review_error_closed
                else R.string.test_error_generic
            }
            // Tambien se actualiza si fallo: el plazo pudo haber vencido.
            val testers = try {
                fetchTesters(app)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            mutableState.update {
                it.copy(
                    reviewing = false,
                    testers = testers ?: it.testers,
                    reviewError = error ?: if (testers == null) R.string.test_error_refresh else null,
                )
            }
        }
    }

    private suspend fun fetchTesters(app: MyApp): List<AppTester> {
        val client = requireNotNull(supabase)
        client.awaitSession()
        val parameters = buildJsonObject { put("p_app_id", app.id) }
        val feedback = JSONArray(client.postgrest.rpc("app_feedback", parameters).data).objects()
            .groupBy({ it.getInt("tester_number") }) { row ->
                AppFeedback(
                    isFinal = row.getString("kind") == "final",
                    worked = row.getString("worked"),
                    failed = row.getString("failed"),
                    improve = row.getString("improve"),
                )
            }
        return JSONArray(client.postgrest.rpc("app_testers", parameters).data).objects().map { row ->
            val number = row.getInt("tester_number")
            AppTester(
                assignmentId = row.getString("assignment_id"),
                number = number,
                status = row.getString("status"),
                day = row.getInt("day_number"),
                completedDays = row.getInt("completed_days"),
                evidenceCount = row.getInt("evidence_count"),
                reviewUntil = row.text("review_until")?.let(OffsetDateTime::parse),
                canReview = row.getBoolean("can_review"),
                accepted = row.getBoolean("accepted"),
                objection = row.objection(),
                decision = row.text("decision_reason"),
                feedback = feedback[number].orEmpty(),
            )
        }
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
            val icon = withContext(Dispatchers.IO) {
                getApplication<Application>().contentResolver.readSquare(uri, ICON_SIZE)
            }
            if (icon != null) uploadedIconPath = null
            mutableState.update {
                it.copy(
                    formIcon = icon ?: it.formIcon,
                    formError = if (icon == null) R.string.publish_error_icon_unreadable else null,
                )
            }
        }
    }

    fun submit(
        name: String,
        packageName: String,
        link: String,
        description: String,
        blocksScreenshots: Boolean,
    ) {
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
                        put("p_blocks_screenshots", blocksScreenshots)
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
                iconPath = row.text("icon_path"),
                waiting = row.getString("status") == "approved" &&
                    row.getJSONArray("tests").objects().any { it.getString("status") == "pending_payment" },
                rejectionReason = row.text("rejection_reason"),
            )
        }
    }

    private fun Bitmap.toPng(): ByteArray = ByteArrayOutputStream().use {
        compress(Bitmap.CompressFormat.PNG, 100, it)
        it.toByteArray()
    }
}
