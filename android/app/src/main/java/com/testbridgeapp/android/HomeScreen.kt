package com.testbridgeapp.android

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

private enum class HomeSection(@param:StringRes val title: Int, @param:StringRes val description: Int) {
    Test(R.string.home_test_title, R.string.home_test_description),
    Publish(R.string.home_publish_title, R.string.home_publish_description),
}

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
            var section by rememberSaveable { mutableStateOf<HomeSection?>(null) }
            if (section == HomeSection.Publish) {
                PublishScreen(profileId = state.profileId, onBack = { section = null })
                return
            }
            section?.let {
                BackHandler { section = null }
                Text(stringResource(it.title), style = MaterialTheme.typography.headlineSmall)
                Message(stringResource(R.string.section_coming_soon))
                OutlinedButton(onClick = { section = null }) { Text(stringResource(R.string.back)) }
                return
            }
            HomeSection.entries.forEach { option ->
                Card(onClick = { section = option }, modifier = Modifier.fillMaxWidth()) {
                    Column(
                        modifier = Modifier.padding(20.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(stringResource(option.title), style = MaterialTheme.typography.titleLarge)
                        Text(stringResource(option.description))
                    }
                }
            }
        }
    }
    Text(
        text = stringResource(R.string.signed_in_as, email),
        style = MaterialTheme.typography.bodySmall,
        textAlign = TextAlign.Center,
    )
    TextButton(onClick = onSignOut) { Text(stringResource(R.string.sign_out)) }
}
