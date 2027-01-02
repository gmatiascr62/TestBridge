package com.testbridgeapp.android

import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign

/** Contenido para quien ya inicio sesion. */
@Composable
fun SignedInContent(
    email: String,
    state: ProfileState,
    onRetry: () -> Unit,
    onConfirmAdult: () -> Unit,
    onSignOut: () -> Unit,
) {
    when (state) {
        ProfileState.Loading -> CircularProgressIndicator()
        ProfileState.LoadFailed -> {
            Message(stringResource(R.string.profile_load_failed))
            Button(onClick = onRetry) { Text(stringResource(R.string.retry)) }
        }
        ProfileState.Blocked -> Message(stringResource(R.string.profile_blocked))
        is ProfileState.NeedsAdultConfirmation -> {
            Message(stringResource(R.string.adult_message))
            Button(onClick = onConfirmAdult, enabled = !state.saving) {
                Text(stringResource(R.string.adult_confirm))
            }
            if (state.failed) ErrorText(stringResource(R.string.adult_failed))
        }
        is ProfileState.Ready -> {
            TestsScreen(profileId = state.profileId) {
                val context = LocalContext.current
                TextButton(onClick = { context.openWeb(DEVELOPER_URL) }) {
                    Text(stringResource(R.string.publish_on_web), textAlign = TextAlign.Center)
                }
                AccountFooter(email, onSignOut)
            }
            return
        }
    }
    AccountFooter(email, onSignOut)
}

@Composable
private fun AccountFooter(email: String, onSignOut: () -> Unit) {
    Text(
        text = stringResource(R.string.signed_in_as, email),
        style = MaterialTheme.typography.bodySmall,
        textAlign = TextAlign.Center,
    )
    TextButton(onClick = onSignOut) { Text(stringResource(R.string.sign_out)) }
}
