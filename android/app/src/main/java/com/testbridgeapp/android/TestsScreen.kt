package com.testbridgeapp.android

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@Composable
fun TestsScreen(
    profileId: String,
    onBack: () -> Unit,
    viewModel: TestsViewModel = viewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    LaunchedEffect(profileId) { viewModel.open(profileId) }
    val selected = state.selected
    if (selected == null) {
        BackHandler(onBack = onBack)
        TestList(state, viewModel, onBack)
    } else {
        BackHandler(onBack = viewModel::closeSelected)
        TestDetail(selected, state, viewModel)
    }
}

@Composable
private fun TestList(state: TestsState, viewModel: TestsViewModel, onBack: () -> Unit) {
    // Por ejemplo, si la prueba elegida se lleno mientras se la miraba.
    state.error?.let { ErrorText(stringResource(it)) }
    if (state.loadFailed) {
        ErrorText(stringResource(R.string.tests_failed))
        OutlinedButton(onClick = viewModel::load) { Text(stringResource(R.string.retry)) }
    } else if (state.tests == null) {
        CircularProgressIndicator()
    }
    state.tests?.let { tests ->
        val (open, mine) = tests.partition { it.progress is TestProgress.Open }
        if (mine.isNotEmpty()) {
            Text(stringResource(R.string.my_tests), style = MaterialTheme.typography.headlineSmall)
            mine.forEach { TestCard(it, state, viewModel) }
        }
        Text(stringResource(R.string.open_tests), style = MaterialTheme.typography.headlineSmall)
        if (open.isEmpty()) Message(stringResource(R.string.open_tests_empty))
        open.forEach { TestCard(it, state, viewModel) }
    }
    OutlinedButton(onClick = onBack) { Text(stringResource(R.string.back)) }
}

@Composable
private fun TestCard(test: TestItem, state: TestsState, viewModel: TestsViewModel) {
    Card(onClick = { viewModel.select(test.id) }, modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier.padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AppIcon(test.iconPath?.let { state.icons[it] }, 56.dp)
            Column {
                Text(test.name, style = MaterialTheme.typography.titleMedium)
                Text(
                    text = progressText(test.progress),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}

@Composable
private fun progressText(progress: TestProgress): String = when (progress) {
    is TestProgress.Open ->
        pluralStringResource(R.plurals.test_free_places, progress.freePlaces, progress.freePlaces)
    is TestProgress.Reserved -> stringResource(R.string.test_reserved)
    is TestProgress.Active -> stringResource(R.string.test_day, progress.day)
    TestProgress.Finished -> stringResource(R.string.test_finished)
}

@Composable
private fun TestDetail(test: TestItem, state: TestsState, viewModel: TestsViewModel) {
    val context = LocalContext.current
    AppIcon(test.iconPath?.let { state.icons[it] }, 96.dp)
    Text(test.name, style = MaterialTheme.typography.headlineSmall)
    Text(
        text = progressText(test.progress),
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.primary,
    )
    Text(test.description, modifier = Modifier.fillMaxWidth())
    when (val progress = test.progress) {
        is TestProgress.Open -> {
            Message(stringResource(R.string.test_take_help))
            Button(onClick = { viewModel.take(test) }, enabled = !state.working) {
                Text(stringResource(R.string.test_take))
            }
        }
        is TestProgress.Reserved -> {
            val until = progress.until.atZoneSameInstant(ZoneId.systemDefault())
                .format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT))
            Message(stringResource(R.string.test_reserved_help, until))
            Button(
                onClick = {
                    try {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, requireNotNull(progress.link).toUri()),
                        )
                    } catch (_: ActivityNotFoundException) {
                        viewModel.showLinkError()
                    }
                },
                enabled = !state.working && progress.link != null,
            ) {
                Text(stringResource(R.string.test_enroll))
            }
            Button(onClick = { viewModel.start(test) }, enabled = !state.working) {
                Text(stringResource(R.string.test_start))
            }
        }
        is TestProgress.Active -> Message(stringResource(R.string.test_active_help))
        TestProgress.Finished -> Unit
    }
    if (state.working) CircularProgressIndicator()
    state.error?.let { ErrorText(stringResource(it)) }
    OutlinedButton(onClick = viewModel::closeSelected, enabled = !state.working) {
        Text(stringResource(R.string.back))
    }
}
