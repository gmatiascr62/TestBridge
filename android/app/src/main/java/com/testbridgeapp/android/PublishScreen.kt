package com.testbridgeapp.android

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel

@Composable
fun PublishScreen(
    profileId: String,
    onBack: () -> Unit,
    viewModel: PublishViewModel = viewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    LaunchedEffect(profileId) { viewModel.open(profileId) }
    val feedbackApp = state.feedbackApp
    if (feedbackApp != null) {
        BackHandler(onBack = viewModel::closeFeedback)
        FeedbackList(feedbackApp, state, viewModel)
    } else if (state.formOpen) {
        BackHandler(onBack = viewModel::closeForm)
        PublishForm(state, viewModel)
    } else {
        BackHandler(onBack = onBack)
        MyApps(state, viewModel, onBack)
    }
}

@Composable
private fun MyApps(state: PublishState, viewModel: PublishViewModel, onBack: () -> Unit) {
    Text(stringResource(R.string.my_apps), style = MaterialTheme.typography.headlineSmall)
    if (state.loadFailed) {
        ErrorText(stringResource(R.string.my_apps_failed))
        OutlinedButton(onClick = viewModel::loadApps) { Text(stringResource(R.string.retry)) }
    } else if (state.apps == null) {
        CircularProgressIndicator()
    } else if (state.apps.isEmpty()) {
        Message(stringResource(R.string.my_apps_empty))
    }
    state.apps?.forEach { app ->
        // Solo las aprobadas pueden tener testers.
        Card(
            onClick = { viewModel.openFeedback(app) },
            enabled = app.status == "approved",
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(
                modifier = Modifier.padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AppIcon(app.iconPath?.let { state.icons[it] }, 56.dp)
                Column {
                    Text(app.name, style = MaterialTheme.typography.titleMedium)
                    Text(app.packageName, style = MaterialTheme.typography.bodySmall)
                    Text(
                        text = stringResource(statusText(app.status)),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    if (app.status == "approved") {
                        Text(
                            text = stringResource(R.string.app_feedback_open),
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            }
        }
    }
    Button(onClick = viewModel::openForm) { Text(stringResource(R.string.publish_new)) }
    OutlinedButton(onClick = onBack) { Text(stringResource(R.string.back)) }
}

@Composable
private fun FeedbackList(app: MyApp, state: PublishState, viewModel: PublishViewModel) {
    AppIcon(app.iconPath?.let { state.icons[it] }, 96.dp)
    Text(app.name, style = MaterialTheme.typography.headlineSmall)
    Text(stringResource(R.string.app_feedback_title), style = MaterialTheme.typography.titleLarge)
    if (state.feedbackFailed) {
        ErrorText(stringResource(R.string.app_feedback_failed))
        OutlinedButton(onClick = { viewModel.openFeedback(app) }) { Text(stringResource(R.string.retry)) }
    } else if (state.feedback == null) {
        CircularProgressIndicator()
    } else if (state.feedback.isEmpty()) {
        Message(stringResource(R.string.app_feedback_empty))
    }
    state.feedback?.forEach { item ->
        Card(modifier = Modifier.fillMaxWidth()) {
            Column(
                modifier = Modifier.padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = stringResource(
                        if (item.isFinal) R.string.app_feedback_final else R.string.app_feedback_intermediate,
                        item.testerNumber,
                    ),
                    style = MaterialTheme.typography.titleMedium,
                )
                listOf(
                    R.string.feedback_worked to item.worked,
                    R.string.feedback_failed to item.failed,
                    R.string.feedback_improve to item.improve,
                ).forEach { (question, answer) ->
                    Text(
                        text = stringResource(question),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    Text(answer)
                }
            }
        }
    }
    OutlinedButton(onClick = viewModel::closeFeedback) { Text(stringResource(R.string.back)) }
}

@StringRes
private fun statusText(status: String): Int = when (status) {
    "pending_review" -> R.string.app_status_pending
    "approved" -> R.string.app_status_approved
    "rejected" -> R.string.app_status_rejected
    else -> R.string.app_status_archived
}

@Composable
private fun PublishForm(state: PublishState, viewModel: PublishViewModel) {
    var name by rememberSaveable { mutableStateOf("") }
    var packageName by rememberSaveable { mutableStateOf("") }
    var link by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var blocksScreenshots by rememberSaveable { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        uri?.let(viewModel::pickIcon)
    }

    Text(stringResource(R.string.publish_new), style = MaterialTheme.typography.headlineSmall)
    AppIcon(state.formIcon, 96.dp)
    OutlinedButton(
        onClick = { picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) },
        enabled = !state.sending,
    ) {
        Text(stringResource(R.string.publish_pick_icon))
    }
    Field(
        value = name,
        onValueChange = { name = it.take(100) },
        label = R.string.publish_name,
        enabled = !state.sending,
        keyboard = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
    )
    Field(
        value = packageName,
        onValueChange = { packageName = it.take(255) },
        label = R.string.publish_package,
        help = R.string.publish_package_help,
        enabled = !state.sending,
        keyboard = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
    )
    Field(
        value = link,
        onValueChange = { link = it.take(2048) },
        label = R.string.publish_link,
        help = R.string.publish_link_help,
        enabled = !state.sending,
        keyboard = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
    )
    Field(
        value = description,
        onValueChange = { description = it.take(4000) },
        label = R.string.publish_description,
        help = R.string.publish_description_help,
        enabled = !state.sending,
        keyboard = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        singleLine = false,
    )
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .toggleable(
                value = blocksScreenshots,
                enabled = !state.sending,
                role = Role.Checkbox,
                onValueChange = { blocksScreenshots = it },
            )
            .padding(vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Checkbox(checked = blocksScreenshots, onCheckedChange = null, enabled = !state.sending)
        Text(stringResource(R.string.publish_blocks_screenshots))
    }
    // El mensaje del enlace muestra como deberia ser para ese identificador.
    state.formError?.let { ErrorText(stringResource(it, packageName.trim())) }
    if (state.sending) {
        CircularProgressIndicator()
    } else {
        Button(onClick = { viewModel.submit(name, packageName, link, description, blocksScreenshots) }) {
            Text(stringResource(R.string.publish_send))
        }
        OutlinedButton(onClick = viewModel::closeForm) { Text(stringResource(R.string.cancel)) }
    }
}

@Composable
private fun Field(
    value: String,
    onValueChange: (String) -> Unit,
    @StringRes label: Int,
    enabled: Boolean,
    keyboard: KeyboardOptions,
    @StringRes help: Int? = null,
    singleLine: Boolean = true,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(stringResource(label)) },
        supportingText = help?.let { { Text(stringResource(it)) } },
        enabled = enabled,
        singleLine = singleLine,
        minLines = if (singleLine) 1 else 4,
        keyboardOptions = keyboard,
        modifier = Modifier.fillMaxWidth(),
    )
}
