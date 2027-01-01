package com.testbridgeapp.android

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private val OBJECTION_REASONS = listOf("meaningless_feedback", "not_used", "other")

@StringRes
fun objectionReason(reason: String): Int = when (reason) {
    "meaningless_feedback" -> R.string.objection_meaningless
    "not_used" -> R.string.objection_not_used
    else -> R.string.objection_other
}

/** Avance, feedback y revision de los testers de una app propia. */
@Composable
fun TesterList(app: MyApp, state: PublishState, viewModel: PublishViewModel) {
    AppIcon(app.iconPath?.let { state.icons[it] }, 96.dp)
    Text(app.name, style = MaterialTheme.typography.headlineSmall)
    Text(stringResource(R.string.app_testers_title), style = MaterialTheme.typography.titleLarge)
    if (state.testersFailed) {
        ErrorText(stringResource(R.string.app_testers_failed))
        OutlinedButton(onClick = viewModel::loadTesters) { Text(stringResource(R.string.retry)) }
    } else if (state.testers == null) {
        CircularProgressIndicator()
    } else if (state.testers.isEmpty()) {
        Message(stringResource(R.string.app_testers_empty))
    }
    state.reviewError?.let { ErrorText(stringResource(it)) }
    state.testers?.forEach { TesterCard(it, state.reviewing, viewModel) }
    OutlinedButton(onClick = viewModel::closeApp, enabled = !state.reviewing) {
        Text(stringResource(R.string.back))
    }
}

@Composable
private fun TesterCard(tester: AppTester, reviewing: Boolean, viewModel: PublishViewModel) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.app_tester_number, tester.number),
                style = MaterialTheme.typography.titleMedium,
            )
            Text(
                text = testerStatus(tester),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
            )
            Text(stringResource(R.string.app_tester_progress, tester.completedDays, tester.evidenceCount))
            // Primero el intermedio y despues el final.
            tester.feedback.sortedBy { it.isFinal }.forEach { Feedback(it) }
            tester.objection?.let { ObjectionText(it) }
            tester.decision?.let { DecisionText(it) }
            if (tester.canReview) Review(tester, reviewing, viewModel)
        }
    }
}

@Composable
private fun testerStatus(tester: AppTester): String = when (tester.status) {
    "active" -> stringResource(R.string.test_day, tester.day)
    "approved" -> stringResource(R.string.test_status_approved)
    "rejected" -> stringResource(R.string.test_status_rejected)
    "submitted" -> stringResource(
        if (tester.canReview) R.string.review_pending else R.string.review_testbridge,
    )
    else -> stringResource(R.string.test_status_incomplete)
}

@Composable
private fun Feedback(feedback: AppFeedback) {
    Text(
        text = stringResource(
            if (feedback.isFinal) R.string.feedback_final else R.string.feedback_intermediate,
        ),
        style = MaterialTheme.typography.titleSmall,
    )
    Labeled(R.string.feedback_worked, feedback.worked)
    Labeled(R.string.feedback_failed, feedback.failed)
    Labeled(R.string.feedback_improve, feedback.improve)
}

@Composable
private fun Labeled(@StringRes label: Int, text: String) {
    Column {
        Text(
            text = stringResource(label),
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.primary,
        )
        Text(text)
    }
}

@Composable
fun ObjectionText(objection: Objection) {
    Labeled(R.string.objection_title, stringResource(objectionReason(objection.reason)))
    Text(objection.details)
    objection.reply?.let { Labeled(R.string.objection_reply_title, it) }
}

@Composable
fun DecisionText(reason: String) = Labeled(R.string.decision_title, reason)

@Composable
private fun Review(tester: AppTester, reviewing: Boolean, viewModel: PublishViewModel) {
    var confirming by rememberSaveable(tester.assignmentId) { mutableStateOf(false) }
    var objecting by rememberSaveable(tester.assignmentId) { mutableStateOf(false) }
    val until = tester.reviewUntil?.atZoneSameInstant(ZoneId.systemDefault())
        ?.format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)).orEmpty()

    Text(stringResource(R.string.review_help, until))
    if (reviewing) CircularProgressIndicator()
    if (objecting) {
        ObjectionForm(tester, reviewing, viewModel, onCancel = { objecting = false })
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(onClick = { confirming = true }, enabled = !reviewing) {
                Text(stringResource(R.string.review_accept))
            }
            OutlinedButton(onClick = { objecting = true }, enabled = !reviewing) {
                Text(stringResource(R.string.review_object))
            }
        }
    }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(stringResource(R.string.review_accept_title)) },
            text = { Text(stringResource(R.string.review_accept_help)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirming = false
                        viewModel.accept(tester)
                    },
                ) {
                    Text(stringResource(R.string.review_accept))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

@Composable
private fun ObjectionForm(
    tester: AppTester,
    reviewing: Boolean,
    viewModel: PublishViewModel,
    onCancel: () -> Unit,
) {
    var reason by rememberSaveable(tester.assignmentId) { mutableStateOf<String?>(null) }
    var details by rememberSaveable(tester.assignmentId) { mutableStateOf("") }

    Text(stringResource(R.string.objection_help))
    OBJECTION_REASONS.forEach { option ->
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .selectable(
                    selected = reason == option,
                    enabled = !reviewing,
                    role = Role.RadioButton,
                    onClick = { reason = option },
                )
                .padding(vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RadioButton(selected = reason == option, onClick = null, enabled = !reviewing)
            Text(stringResource(objectionReason(option)))
        }
    }
    OutlinedTextField(
        value = details,
        onValueChange = { details = it.take(1000) },
        label = { Text(stringResource(R.string.objection_details)) },
        enabled = !reviewing,
        minLines = 3,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        modifier = Modifier.fillMaxWidth(),
    )
    Button(onClick = { viewModel.objectTo(tester, reason, details) }, enabled = !reviewing) {
        Text(stringResource(R.string.objection_send))
    }
    TextButton(onClick = onCancel, enabled = !reviewing) { Text(stringResource(R.string.cancel)) }
}
