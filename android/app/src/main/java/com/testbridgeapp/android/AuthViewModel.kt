package com.testbridgeapp.android

import android.app.Application
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.providers.Google
import io.github.jan.supabase.auth.status.SessionStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

sealed interface AuthState {
    data object NotConfigured : AuthState
    data object Loading : AuthState
    data class SignedOut(val failed: Boolean = false) : AuthState
    data object Offline : AuthState
    data class SignedIn(val email: String) : AuthState
}

class AuthViewModel(application: Application) : AndroidViewModel(application) {

    private val auth = (application as TestBridgeApp).supabase?.auth

    private val mutableState = MutableStateFlow(
        if (auth == null) AuthState.NotConfigured else AuthState.Loading,
    )
    val state: StateFlow<AuthState> = mutableState.asStateFlow()

    init {
        auth?.let { auth ->
            viewModelScope.launch {
                auth.sessionStatus.collect { status ->
                    // Al pasar a segundo plano, la biblioteca vuelve a Initializing, y sin
                    // conexion informa RefreshFailure. Con la sesion abierta se conserva la
                    // pantalla: si no, se perderia lo que la persona estaba haciendo.
                    val signedIn = state.value is AuthState.SignedIn
                    if (signedIn && (status is SessionStatus.Initializing ||
                            status is SessionStatus.RefreshFailure)
                    ) {
                        return@collect
                    }
                    mutableState.value = when (status) {
                        is SessionStatus.Initializing -> AuthState.Loading
                        is SessionStatus.NotAuthenticated -> AuthState.SignedOut()
                        is SessionStatus.RefreshFailure -> AuthState.Offline
                        is SessionStatus.Authenticated ->
                            AuthState.SignedIn(status.session.user?.email.orEmpty())
                    }
                }
            }
        }
    }

    /** Abre el navegador. La sesion se completa en [onLoginCallback]. */
    fun signIn() = launchAuth { auth?.signInWith(Google) }

    fun signOut() {
        viewModelScope.launch {
            try {
                auth?.signOut()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Sin conexion no se puede avisar al servidor: se cierra en este celular.
                auth?.clearSession()
            }
        }
    }

    fun onLoginCallback(uri: Uri) {
        if (uri.scheme != LOGIN_SCHEME || uri.host != LOGIN_HOST) return
        // Otra app podria enviar este enlace: no debe afectar una sesion abierta.
        if (state.value is AuthState.SignedIn) return
        val code = uri.getQueryParameter("code")
        if (code == null) {
            showFailure()
        } else {
            launchAuth { auth?.exchangeCodeForSession(code) }
        }
    }

    private fun launchAuth(action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                showFailure()
            }
        }
    }

    private fun showFailure() {
        if (auth != null && state.value !is AuthState.SignedIn) {
            mutableState.value = AuthState.SignedOut(failed = true)
        }
    }
}
