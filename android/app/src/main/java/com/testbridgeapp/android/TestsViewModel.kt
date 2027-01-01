package com.testbridgeapp.android

import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import androidx.annotation.StringRes
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.postgrest.postgrest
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
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

private const val EVIDENCE_BUCKET = "testbridge-screenshots"
private const val EVIDENCE_SIDE = 1080

sealed interface TestProgress {
    data class Open(val freePlaces: Int) : TestProgress
    data class Reserved(val until: OffsetDateTime, val link: String?) : TestProgress
    data class Active(
        val day: Int,
        val completedDays: Int,
        val doneToday: Boolean,
        val over: Boolean,
        val nextDayAt: OffsetDateTime,
        val evidenceDue: Boolean,
        val evidenceCount: Int,
        val blocksScreenshots: Boolean,
        val intermediateSent: Boolean,
        val intermediateOpen: Boolean,
        val requirementsMet: Boolean,
        val finalOpen: Boolean,
        val finalFrom: OffsetDateTime,
        val finalUntil: OffsetDateTime,
    ) : TestProgress
    data class Finished(
        val status: String,
        val reviewUntil: OffsetDateTime?,
        val objection: Objection?,
        /** Motivo de TestBridge, si tuvo que decidir. */
        val decision: String?,
    ) : TestProgress
}

data class TestItem(
    val id: String,
    /** Solo en las propias. */
    val assignmentId: String?,
    val name: String,
    val packageName: String,
    val description: String,
    val iconPath: String?,
    val progress: TestProgress,
)

data class TesterLevel(
    /** 0 nuevo, 1 confiable, 2 experimentado. */
    val level: Int,
    val limit: Int,
    val ongoing: Int,
    val completed: Int,
    /** Ultimas pruebas que cuentan (hasta 20) y cuantas cumplio. */
    val recent: Int,
    val recentCompleted: Int,
    /** Pruebas aprobadas seguidas que faltan para subir; null en el nivel mas alto. */
    val missing: Int?,
)

data class TestsState(
    /** Es null mientras no se haya cargado. Primero las propias, despues las disponibles. */
    val tests: List<TestItem>? = null,
    val level: TesterLevel? = null,
    val loadFailed: Boolean = false,
    val icons: Map<String, Bitmap> = emptyMap(),
    val selectedId: String? = null,
    val working: Boolean = false,
    @param:StringRes val error: Int? = null,
    @param:StringRes val notice: Int? = null,
    /** App que la pantalla debe abrir; se limpia con onLaunched. */
    val launchPackage: String? = null,
    /** Se salio a probar y falta registrar la actividad. */
    val sessionPending: Boolean = false,
    /** Captura elegida para la prueba abierta. */
    val evidence: Bitmap? = null,
) {
    val selected: TestItem? get() = tests?.find { it.id == selectedId }
}

class TestsViewModel(application: Application) : AndroidViewModel(application) {

    private val supabase = (application as TestBridgeApp).supabase

    private val mutableState = MutableStateFlow(TestsState())
    val state: StateFlow<TestsState> = mutableState.asStateFlow()

    private var profileId: String? = null
    private var loadJob: Job? = null
    private var actionJob: Job? = null
    private var evidenceJob: Job? = null

    // Se conserva entre reintentos para no subir dos veces la misma captura.
    private var uploadedEvidence: String? = null

    /** Si cambio la cuenta, descarta lo que habia de la anterior. */
    fun open(newProfileId: String) {
        if (newProfileId != profileId) {
            loadJob?.cancel()
            actionJob?.cancel()
            clearEvidence()
            profileId = newProfileId
            mutableState.value = TestsState()
        }
        load()
    }

    fun load() {
        loadJob?.cancel()
        mutableState.update { it.copy(loadFailed = false) }
        loadJob = viewModelScope.launch {
            try {
                // Si Android cerro TestBridge durante la prueba, se registra al volver.
                if (state.value.tests == null) finishSession()
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                mutableState.update { it.copy(loadFailed = true) }
            }
        }
    }

    private suspend fun finishSession() {
        val client = requireNotNull(supabase)
        client.awaitSession()
        val result = JSONTokener(client.postgrest.rpc("finish_session").data).nextValue()
        mutableState.update {
            it.copy(
                sessionPending = false,
                notice = if (result == "recorded") R.string.session_recorded else null,
                error = when (result) {
                    "short" -> R.string.session_short
                    "expired" -> R.string.session_expired
                    else -> null
                },
            )
        }
    }

    private suspend fun refresh() {
        val client = requireNotNull(supabase)
        client.awaitSession()
        val mine = parse(client.postgrest.rpc("my_tests").data) { row ->
            when (row.getString("status")) {
                "reserved" -> TestProgress.Reserved(
                    until = OffsetDateTime.parse(row.getString("reserved_until")),
                    link = if (row.isNull("opt_in_url")) null else row.getString("opt_in_url"),
                )
                "active" -> TestProgress.Active(
                    day = row.getInt("day_number"),
                    completedDays = row.getInt("completed_days"),
                    doneToday = row.getBoolean("done_today"),
                    over = row.getBoolean("is_over"),
                    nextDayAt = OffsetDateTime.parse(row.getString("next_day_at")),
                    evidenceDue = row.getBoolean("evidence_due"),
                    evidenceCount = row.getInt("evidence_count"),
                    blocksScreenshots = row.getBoolean("blocks_screenshots"),
                    intermediateSent = row.getBoolean("intermediate_sent"),
                    intermediateOpen = row.getBoolean("intermediate_open"),
                    requirementsMet = row.getBoolean("requirements_met"),
                    finalOpen = row.getBoolean("final_open"),
                    finalFrom = OffsetDateTime.parse(row.getString("final_from")),
                    finalUntil = OffsetDateTime.parse(row.getString("final_until")),
                )
                else -> TestProgress.Finished(
                    status = row.getString("status"),
                    reviewUntil = row.text("review_until")?.let(OffsetDateTime::parse),
                    objection = row.objection(),
                    decision = row.text("decision_reason"),
                )
            }
        }
        val open = parse(client.postgrest.rpc("list_open_tests").data) { row ->
            TestProgress.Open(row.getInt("free_places"))
        }
        val level = JSONArray(client.postgrest.rpc("my_level").data).objects().firstOrNull()?.let { row ->
            TesterLevel(
                level = row.getInt("level"),
                limit = row.getInt("test_limit"),
                ongoing = row.getInt("ongoing"),
                completed = row.getInt("completed"),
                recent = row.getInt("recent"),
                recentCompleted = row.getInt("recent_completed"),
                missing = if (row.isNull("missing")) null else row.getInt("missing"),
            )
        }
        val tests = (mine + open).distinctBy { it.id }
        mutableState.update { it.copy(tests = tests, level = level, loadFailed = false) }
        tests.mapNotNull { it.iconPath }
            .distinct()
            .filterNot { it in state.value.icons }
            .forEach { path ->
                viewModelScope.launch {
                    client.downloadIcon(path)?.let { icon ->
                        mutableState.update { it.copy(icons = it.icons + (path to icon)) }
                    }
                }
            }
    }

    fun select(id: String) {
        clearEvidence()
        mutableState.update { it.copy(selectedId = id, error = null, notice = null) }
    }

    private fun clearEvidence() {
        evidenceJob?.cancel()
        uploadedEvidence = null
        mutableState.update { it.copy(evidence = null) }
    }

    fun pickEvidence(uri: Uri) {
        if (state.value.working) return
        evidenceJob?.cancel()
        evidenceJob = viewModelScope.launch {
            val image = withContext(Dispatchers.IO) {
                getApplication<Application>().contentResolver.readWhole(uri, EVIDENCE_SIDE)
            }
            if (image != null) uploadedEvidence = null
            mutableState.update {
                it.copy(
                    evidence = image ?: it.evidence,
                    error = if (image == null) R.string.publish_error_icon_unreadable else null,
                )
            }
        }
    }

    /** Con [alternative], la imagen es la informacion de la app y [note] cuenta que se probo. */
    fun sendEvidence(test: TestItem, alternative: Boolean, note: String) {
        val image = state.value.evidence
        val problem = when {
            image == null -> R.string.evidence_error_missing
            alternative && note.trim().length < 20 -> R.string.evidence_error_note
            else -> null
        }
        if (problem != null || image == null) {
            mutableState.update { it.copy(error = problem) }
            return
        }
        perform {
            val client = requireNotNull(supabase)
            client.awaitSession()
            val path = uploadedEvidence ?: "${test.assignmentId}/${UUID.randomUUID()}.jpg".also {
                val bytes = withContext(Dispatchers.Default) { image.toJpeg() }
                client.storage.from(EVIDENCE_BUCKET).upload(it, bytes)
                uploadedEvidence = it
            }
            client.postgrest.rpc(
                "submit_evidence",
                buildJsonObject {
                    put("p_test_id", test.id)
                    put("p_path", path)
                    put("p_alternative", alternative)
                    if (alternative) put("p_note", note.trim())
                },
            )
            clearEvidence()
            mutableState.update { it.copy(notice = R.string.evidence_sent) }
        }
    }

    /** [kind] es "intermediate" o "final". */
    fun sendFeedback(test: TestItem, kind: String, worked: String, failed: String, improve: String) {
        val answers = listOf(worked, failed, improve).map { it.trim() }
        if (answers.any { it.isEmpty() } || answers.sumOf { it.length } < 60) {
            mutableState.update { it.copy(error = R.string.feedback_error_short) }
            return
        }
        perform {
            val client = requireNotNull(supabase)
            client.awaitSession()
            client.postgrest.rpc(
                "submit_feedback",
                buildJsonObject {
                    put("p_test_id", test.id)
                    put("p_kind", kind)
                    put("p_worked", answers[0])
                    put("p_failed", answers[1])
                    put("p_improve", answers[2])
                },
            )
            mutableState.update { it.copy(notice = R.string.feedback_sent) }
        }
    }

    fun replyObjection(test: TestItem, reply: String) {
        if (reply.trim().length < 10) {
            mutableState.update { it.copy(error = R.string.objection_reply_short) }
            return
        }
        perform {
            val client = requireNotNull(supabase)
            client.awaitSession()
            client.postgrest.rpc(
                "reply_objection",
                buildJsonObject {
                    put("p_test_id", test.id)
                    put("p_reply", reply.trim())
                },
            )
            mutableState.update { it.copy(notice = R.string.objection_reply_sent) }
        }
    }

    private fun Bitmap.toJpeg(): ByteArray = ByteArrayOutputStream().use {
        compress(Bitmap.CompressFormat.JPEG, 85, it)
        it.toByteArray()
    }

    fun closeSelected() {
        if (state.value.working) return
        mutableState.update { it.copy(selectedId = null, error = null, notice = null) }
    }

    fun showSettingsError() = mutableState.update { it.copy(error = R.string.evidence_error_settings) }

    fun showNotInstalled() = mutableState.update { it.copy(error = R.string.test_error_not_installed) }

    fun showLinkError() = mutableState.update { it.copy(error = R.string.test_error_link) }

    fun take(test: TestItem) = perform { rpc("take_test", test) }

    fun start(test: TestItem) {
        if (isInstalled(test.packageName)) {
            perform { rpc("start_test", test) }
        } else {
            mutableState.update { it.copy(error = R.string.test_error_not_installed) }
        }
    }

    /** El servidor anota la hora de salida y recien despues se abre la app. */
    fun tryNow(test: TestItem) {
        if (launchIntent(test.packageName) == null) {
            mutableState.update { it.copy(error = R.string.test_error_not_installed) }
            return
        }
        perform {
            rpc("start_session", test)
            mutableState.update { it.copy(launchPackage = test.packageName) }
        }
    }

    fun launchIntent(packageName: String): Intent? =
        getApplication<Application>().packageManager.getLaunchIntentForPackage(packageName)

    fun onLaunched() = mutableState.update { it.copy(launchPackage = null, sessionPending = true) }

    /** Al volver a TestBridge, o al reintentar si no habia conexion. */
    fun onReturn() {
        if (state.value.sessionPending) perform { finishSession() }
    }

    private suspend fun rpc(function: String, test: TestItem) {
        val client = requireNotNull(supabase)
        client.awaitSession()
        client.postgrest.rpc(function, buildJsonObject { put("p_test_id", test.id) })
    }

    private fun perform(action: suspend () -> Unit) {
        if (state.value.working) return
        loadJob?.cancel()
        mutableState.update { it.copy(working = true, error = null, notice = null) }
        actionJob = viewModelScope.launch {
            val error = try {
                action()
                null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                errorMessage(e)
            }
            // Tambien se actualiza si fallo: el lugar pudo haberse ocupado o vencido.
            val refreshed = try {
                refresh()
                true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                false
            }
            mutableState.update {
                it.copy(
                    working = false,
                    // La accion pudo dejar su propio aviso, por ejemplo una sesion corta.
                    error = error ?: it.error ?: if (refreshed) null else R.string.test_error_refresh,
                )
            }
        }
    }

    // El servidor responde con estos codigos (ver take_tests en supabase/migrations).
    private fun errorMessage(e: Exception): Int {
        val message = e.message.orEmpty()
        return when {
            "test_full" in message -> R.string.test_error_full
            "limit_reached" in message -> R.string.test_error_limit
            "reservation_expired" in message -> R.string.test_error_expired
            "reply_closed" in message -> R.string.objection_reply_closed
            "feedback_closed" in message -> R.string.feedback_error_closed
            "feedback_short" in message -> R.string.feedback_error_short
            "requirements_missing" in message -> R.string.feedback_requirements_missing
            "evidence_closed" in message -> R.string.evidence_error_closed
            "already_today" in message -> R.string.session_already
            "test_over" in message -> R.string.test_over
            "test_unavailable" in message || "already_taken" in message ->
                R.string.test_error_unavailable
            else -> R.string.test_error_generic
        }
    }

    // El manifiesto declara la consulta de apps con icono de inicio.
    private fun isInstalled(packageName: String): Boolean = try {
        getApplication<Application>().packageManager.getPackageInfo(packageName, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private fun parse(rows: String, progress: (JSONObject) -> TestProgress): List<TestItem> {
        val array = JSONArray(rows)
        return List(array.length()) { index ->
            val row = array.getJSONObject(index)
            TestItem(
                id = row.getString("test_id"),
                assignmentId = if (row.isNull("assignment_id")) null else row.getString("assignment_id"),
                name = row.getString("name"),
                packageName = row.getString("package_name"),
                description = row.getString("description"),
                iconPath = if (row.isNull("icon_path")) null else row.getString("icon_path"),
                progress = progress(row),
            )
        }
    }
}
