package com.testbridgeapp.android

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

class MainActivity : ComponentActivity() {

    private val authViewModel: AuthViewModel by viewModels()
    private val profileViewModel: ProfileViewModel by viewModels()
    private val updateViewModel: UpdateViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Al girar la pantalla o volver desde recientes, el enlace ya fue usado.
        val fromHistory = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromHistory) handleLoginCallback(intent)
        setContent {
            MaterialTheme(
                colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme(),
            ) {
                val state by authViewModel.state.collectAsStateWithLifecycle()
                val profile by profileViewModel.state.collectAsStateWithLifecycle()
                val updateAvailable by updateViewModel.available.collectAsStateWithLifecycle()
                AuthScreen(
                    state = state,
                    updateAvailable = updateAvailable,
                    onSignIn = authViewModel::signIn,
                    onSignOut = authViewModel::signOut,
                ) { email ->
                    SignedInContent(
                        email = email,
                        state = profile,
                        onRetry = profileViewModel::load,
                        onConfirmAdult = profileViewModel::confirmAdult,
                        onSignOut = authViewModel::signOut,
                    )
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        updateViewModel.check()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLoginCallback(intent)
    }

    private fun handleLoginCallback(intent: Intent) {
        if (intent.action == Intent.ACTION_VIEW) intent.data?.let(authViewModel::onLoginCallback)
    }
}

@Composable
private fun AuthScreen(
    state: AuthState,
    updateAvailable: Boolean,
    onSignIn: () -> Unit,
    onSignOut: () -> Unit,
    signedInContent: @Composable (email: String) -> Unit,
) {
    Surface(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = stringResource(R.string.app_name),
                style = MaterialTheme.typography.displaySmall,
            )
            if (updateAvailable) UpdateCard()
            when (state) {
                AuthState.NotConfigured -> Message(stringResource(R.string.sign_in_unavailable))
                AuthState.Loading -> CircularProgressIndicator()
                AuthState.Offline -> {
                    Message(stringResource(R.string.session_offline))
                    OutlinedButton(onClick = onSignOut) { Text(stringResource(R.string.sign_out)) }
                }
                is AuthState.SignedOut -> {
                    Message(stringResource(R.string.welcome_message))
                    Button(onClick = onSignIn) { Text(stringResource(R.string.sign_in_google)) }
                    if (state.failed) ErrorText(stringResource(R.string.sign_in_failed))
                }
                is AuthState.SignedIn -> signedInContent(state.email)
            }
        }
    }
}

@Composable
fun Message(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodyLarge,
        textAlign = TextAlign.Center,
    )
}

@Composable
fun ErrorText(text: String) {
    Text(
        text = text,
        color = MaterialTheme.colorScheme.error,
        textAlign = TextAlign.Center,
    )
}
