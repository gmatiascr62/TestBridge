package com.testbridgeapp.android

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.annotation.StringRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.LocalDate
import java.time.OffsetDateTime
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
    val context = LocalContext.current
    LaunchedEffect(state.launchPackage) {
        val intent = viewModel.launchIntent(state.launchPackage ?: return@LaunchedEffect)
        viewModel.onLaunched()
        intent?.let(context::startActivity)
    }
    LifecycleResumeEffect(viewModel) {
        viewModel.onReturn()
        onPauseOrDispose { }
    }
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
    state.notice?.let { Message(stringResource(it)) }
    if (state.loadFailed) {
        ErrorText(stringResource(R.string.tests_failed))
        OutlinedButton(onClick = viewModel::load) { Text(stringResource(R.string.retry)) }
    } else if (state.tests == null) {
        CircularProgressIndicator()
    }
    state.level?.let { LevelCard(it) }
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
private fun LevelCard(level: TesterLevel) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = stringResource(R.string.level_title, stringResource(levelName(level.level))),
                style = MaterialTheme.typography.titleMedium,
            )
            Text(stringResource(R.string.level_ongoing, level.ongoing, level.limit))
            Text(
                if (level.recent == 0) {
                    stringResource(R.string.level_no_results)
                } else {
                    // Se redondea hacia abajo para no mostrar 90% antes de llegar.
                    stringResource(
                        R.string.level_compliance,
                        level.recentCompleted * 100 / level.recent,
                        level.recentCompleted,
                        level.recent,
                    )
                },
            )
            level.missing?.let {
                Text(
                    text = pluralStringResource(
                        R.plurals.level_missing, it, it, stringResource(levelName(level.level + 1)),
                    ),
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

@StringRes
private fun levelName(level: Int): Int = when (level) {
    0 -> R.string.level_new
    1 -> R.string.level_trusted
    else -> R.string.level_experienced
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
    is TestProgress.Finished -> stringResource(
        when (progress.status) {
            "submitted" -> R.string.test_status_submitted
            "approved" -> R.string.test_status_approved
            "rejected" -> R.string.test_status_rejected
            else -> R.string.test_status_incomplete
        },
    )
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
            val until = progress.until.toLocal(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT))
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
        is TestProgress.Active -> DailyActivity(test, progress, state, viewModel)
        is TestProgress.Finished -> when (progress.status) {
            "submitted" -> Submitted(test, progress, state, viewModel)
            "approved", "rejected" -> {
                progress.objection?.let { ObjectionText(it) }
                progress.decision?.let { DecisionText(it) }
            }
            "abandoned" -> Message(stringResource(R.string.test_incomplete_help))
            else -> Unit
        }
    }
    if (state.working) CircularProgressIndicator()
    state.notice?.let { Message(stringResource(it)) }
    state.error?.let { ErrorText(stringResource(it)) }
    OutlinedButton(onClick = viewModel::closeSelected, enabled = !state.working) {
        Text(stringResource(R.string.back))
    }
}

@Composable
private fun Submitted(
    test: TestItem,
    progress: TestProgress.Finished,
    state: TestsState,
    viewModel: TestsViewModel,
) {
    val objection = progress.objection
    if (objection == null) {
        val until = progress.reviewUntil
            ?.toLocal(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)).orEmpty()
        Message(stringResource(R.string.test_submitted_help, until))
        return
    }
    Message(stringResource(R.string.objection_received))
    ObjectionText(objection)
    if (objection.reply != null) {
        Message(stringResource(R.string.objection_waiting))
        return
    }
    var reply by rememberSaveable(test.id) { mutableStateOf("") }
    Message(stringResource(R.string.objection_reply_help))
    OutlinedTextField(
        value = reply,
        onValueChange = { reply = it.take(1000) },
        label = { Text(stringResource(R.string.objection_reply)) },
        enabled = !state.working,
        minLines = 3,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        modifier = Modifier.fillMaxWidth(),
    )
    Button(onClick = { viewModel.replyObjection(test, reply) }, enabled = !state.working) {
        Text(stringResource(R.string.objection_reply_send))
    }
}

@Composable
private fun DailyActivity(
    test: TestItem,
    progress: TestProgress.Active,
    state: TestsState,
    viewModel: TestsViewModel,
) {
    Text(
        text = stringResource(R.string.session_days, progress.completedDays),
        style = MaterialTheme.typography.titleMedium,
    )
    Text(
        text = stringResource(R.string.evidence_count, progress.evidenceCount),
        style = MaterialTheme.typography.titleMedium,
    )
    when {
        progress.over -> FinalStep(test, progress, state, viewModel)
        // Sin conexion al volver: el tiempo sigue contando en el servidor.
        state.sessionPending -> {
            Message(stringResource(R.string.session_pending))
            Button(onClick = viewModel::onReturn, enabled = !state.working) {
                Text(stringResource(R.string.session_register))
            }
        }
        progress.doneToday -> {
            if (progress.evidenceDue) EvidenceForm(test, progress, state, viewModel)
            Message(stringResource(R.string.session_done_today, nextDayText(progress.nextDayAt)))
        }
        else -> {
            Message(stringResource(R.string.session_help))
            Button(onClick = { viewModel.tryNow(test) }, enabled = !state.working) {
                Text(stringResource(R.string.session_try_now))
            }
        }
    }
    if (progress.intermediateOpen) {
        FeedbackForm(test, "intermediate", R.string.feedback_intermediate, state, viewModel)
    } else if (!progress.over) {
        Message(
            stringResource(
                if (progress.intermediateSent) R.string.feedback_intermediate_sent
                else R.string.feedback_intermediate_later,
            ),
        )
    }
    if (!progress.over) Message(stringResource(R.string.test_active_help))
}

@Composable
private fun FinalStep(
    test: TestItem,
    progress: TestProgress.Active,
    state: TestsState,
    viewModel: TestsViewModel,
) {
    val format = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)
    Message(stringResource(R.string.test_over))
    when {
        !progress.requirementsMet -> Message(stringResource(R.string.feedback_requirements_missing))
        progress.finalOpen -> {
            Message(stringResource(R.string.feedback_final_until, progress.finalUntil.toLocal(format)))
            FeedbackForm(test, "final", R.string.feedback_final, state, viewModel)
        }
        else -> Message(stringResource(R.string.feedback_final_from, progress.finalFrom.toLocal(format)))
    }
}

@Composable
private fun FeedbackForm(
    test: TestItem,
    kind: String,
    @StringRes title: Int,
    state: TestsState,
    viewModel: TestsViewModel,
) {
    var worked by rememberSaveable(test.id, kind) { mutableStateOf("") }
    var failed by rememberSaveable(test.id, kind) { mutableStateOf("") }
    var improve by rememberSaveable(test.id, kind) { mutableStateOf("") }

    Text(stringResource(title), style = MaterialTheme.typography.titleLarge)
    Message(stringResource(R.string.feedback_help))
    Answer(R.string.feedback_worked, worked, !state.working) { worked = it }
    Answer(R.string.feedback_failed, failed, !state.working) { failed = it }
    Answer(R.string.feedback_improve, improve, !state.working) { improve = it }
    Button(
        onClick = { viewModel.sendFeedback(test, kind, worked, failed, improve) },
        enabled = !state.working,
    ) {
        Text(stringResource(R.string.feedback_send))
    }
}

@Composable
private fun Answer(
    @StringRes label: Int,
    value: String,
    enabled: Boolean,
    onValueChange: (String) -> Unit,
) {
    OutlinedTextField(
        value = value,
        onValueChange = { onValueChange(it.take(1500)) },
        label = { Text(stringResource(label)) },
        enabled = enabled,
        minLines = 3,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        modifier = Modifier.fillMaxWidth(),
    )
}

/** Por ejemplo, "hoy a las 21:00" o "mañana a las 21:00". */
@Composable
private fun nextDayText(nextDayAt: OffsetDateTime): String {
    val zone = ZoneId.systemDefault()
    val isToday = nextDayAt.atZoneSameInstant(zone).toLocalDate() == LocalDate.now(zone)
    return stringResource(
        if (isToday) R.string.today_at else R.string.tomorrow_at,
        nextDayAt.toLocal(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)),
    )
}

@Composable
private fun EvidenceForm(
    test: TestItem,
    progress: TestProgress.Active,
    state: TestsState,
    viewModel: TestsViewModel,
) {
    val context = LocalContext.current
    var cannotCapture by rememberSaveable(test.id) { mutableStateOf(false) }
    var note by rememberSaveable(test.id) { mutableStateOf("") }
    val alternative = progress.blocksScreenshots || cannotCapture
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        uri?.let(viewModel::pickEvidence)
    }

    Text(stringResource(R.string.evidence_title), style = MaterialTheme.typography.titleLarge)
    Message(
        stringResource(
            if (alternative) R.string.evidence_help_alternative else R.string.evidence_help,
            nextDayText(progress.nextDayAt),
        ),
    )
    if (!alternative) {
        // Solo abre la app: no registra otro dia.
        OutlinedButton(
            onClick = {
                val intent = viewModel.launchIntent(test.packageName)
                if (intent == null) viewModel.showNotInstalled() else context.startActivity(intent)
            },
            enabled = !state.working,
        ) {
            Text(stringResource(R.string.evidence_open_app))
        }
    } else {
        OutlinedButton(
            onClick = {
                try {
                    context.startActivity(
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", test.packageName, null),
                        ),
                    )
                } catch (_: ActivityNotFoundException) {
                    viewModel.showSettingsError()
                }
            },
            enabled = !state.working,
        ) {
            Text(stringResource(R.string.evidence_open_info))
        }
    }
    state.evidence?.let {
        Image(
            bitmap = it.asImageBitmap(),
            contentDescription = stringResource(R.string.evidence_preview),
            modifier = Modifier.heightIn(max = 280.dp),
        )
    }
    OutlinedButton(
        onClick = { picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) },
        enabled = !state.working,
    ) {
        Text(stringResource(R.string.evidence_pick))
    }
    if (alternative) {
        OutlinedTextField(
            value = note,
            onValueChange = { note = it.take(1000) },
            label = { Text(stringResource(R.string.evidence_note)) },
            enabled = !state.working,
            minLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )
    }
    Button(
        onClick = { viewModel.sendEvidence(test, alternative, note) },
        enabled = !state.working,
    ) {
        Text(stringResource(R.string.evidence_send))
    }
    if (!progress.blocksScreenshots) {
        TextButton(onClick = { cannotCapture = !cannotCapture }, enabled = !state.working) {
            Text(
                stringResource(
                    if (cannotCapture) R.string.evidence_can_capture else R.string.evidence_cannot_capture,
                ),
            )
        }
    }
}

private fun OffsetDateTime.toLocal(formatter: DateTimeFormatter): String =
    atZoneSameInstant(ZoneId.systemDefault()).format(formatter)
