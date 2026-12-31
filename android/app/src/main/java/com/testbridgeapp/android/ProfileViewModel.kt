package com.testbridgeapp.android

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.status.SessionStatus
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONArray

sealed interface ProfileState {
    data object Loading : ProfileState
    data object LoadFailed : ProfileState
    data class NeedsAdultConfirmation(
        val saving: Boolean = false,
        val failed: Boolean = false,
    ) : ProfileState
    data object Blocked : ProfileState
    data class Ready(val profileId: String) : ProfileState
}

class ProfileViewModel(application: Application) : AndroidViewModel(application) {

    private val supabase = (application as TestBridgeApp).supabase

    private val mutableState = MutableStateFlow<ProfileState>(ProfileState.Loading)
    val state: StateFlow<ProfileState> = mutableState.asStateFlow()

    private var userId: String? = null
    private var job: Job? = null

    init {
        supabase?.let { supabase ->
            viewModelScope.launch {
                supabase.auth.sessionStatus.collect { status ->
                    when (status) {
                        is SessionStatus.Authenticated ->
                            onUserChanged(status.session.user?.id.orEmpty())
                        is SessionStatus.NotAuthenticated -> onUserChanged(null)
                        else -> Unit
                    }
                }
            }
        }
    }

    // La sesion se renueva sola cada tanto: solo se recarga si cambia la cuenta.
    private fun onUserChanged(newUserId: String?) {
        if (newUserId == userId) return
        userId = newUserId
        job?.cancel()
        mutableState.value = ProfileState.Loading
        if (newUserId != null) load()
    }

    fun load() {
        mutableState.value = ProfileState.Loading
        launchRequest(onFailure = ProfileState.LoadFailed) { fetchProfile() }
    }

    fun confirmAdult() {
        val current = state.value
        if (current !is ProfileState.NeedsAdultConfirmation || current.saving) return
        mutableState.value = ProfileState.NeedsAdultConfirmation(saving = true)
        launchRequest(onFailure = ProfileState.NeedsAdultConfirmation(failed = true)) {
            requireNotNull(supabase).postgrest.rpc("confirm_adult")
            fetchProfile()
        }
    }

    // RLS devuelve unicamente el perfil de quien inicio sesion.
    private suspend fun fetchProfile(): ProfileState {
        val rows = requireNotNull(supabase).postgrest.from("profiles")
            .select(Columns.list("id", "status", "adult_confirmed_at"))
            .data
        val profile = JSONArray(rows).getJSONObject(0)
        return when {
            profile.getString("status") != "active" -> ProfileState.Blocked
            profile.isNull("adult_confirmed_at") -> ProfileState.NeedsAdultConfirmation()
            else -> ProfileState.Ready(profile.getString("id"))
        }
    }

    private fun launchRequest(onFailure: ProfileState, request: suspend () -> ProfileState) {
        job?.cancel()
        job = viewModelScope.launch {
            mutableState.value = try {
                request()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                onFailure
            }
        }
    }
}
