package com.testbridgeapp.android

import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import androidx.annotation.StringRes
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.postgrest.postgrest
import java.time.OffsetDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

sealed interface TestProgress {
    data class Open(val freePlaces: Int) : TestProgress
    data class Reserved(val until: OffsetDateTime, val link: String?) : TestProgress
    data class Active(
        val day: Int,
        val completedDays: Int,
        val doneToday: Boolean,
        val over: Boolean,
        val nextDayAt: OffsetDateTime,
    ) : TestProgress
    data object Finished : TestProgress
}

data class TestItem(
    val id: String,
    val name: String,
    val packageName: String,
    val description: String,
    val iconPath: String?,
    val progress: TestProgress,
)

data class TestsState(
    /** Es null mientras no se haya cargado. Primero las propias, despues las disponibles. */
    val tests: List<TestItem>? = null,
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

    /** Si cambio la cuenta, descarta lo que habia de la anterior. */
    fun open(newProfileId: String) {
        if (newProfileId != profileId) {
            loadJob?.cancel()
            actionJob?.cancel()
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
                )
                else -> TestProgress.Finished
            }
        }
        val open = parse(client.postgrest.rpc("list_open_tests").data) { row ->
            TestProgress.Open(row.getInt("free_places"))
        }
        val tests = (mine + open).distinctBy { it.id }
        mutableState.update { it.copy(tests = tests, loadFailed = false) }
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

    fun select(id: String) = mutableState.update { it.copy(selectedId = id, error = null, notice = null) }

    fun closeSelected() {
        if (state.value.working) return
        mutableState.update { it.copy(selectedId = null, error = null, notice = null) }
    }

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
                name = row.getString("name"),
                packageName = row.getString("package_name"),
                description = row.getString("description"),
                iconPath = if (row.isNull("icon_path")) null else row.getString("icon_path"),
                progress = progress(row),
            )
        }
    }
}
