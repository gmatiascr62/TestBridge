package com.testbridgeapp.android

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import org.json.JSONObject

data class Objection(val reason: String, val details: String, val reply: String?)

fun JSONObject.objection(): Objection? = text("objection_reason")?.let { reason ->
    Objection(reason, getString("objection_details"), text("objection_reply"))
}

@Composable
fun ObjectionText(objection: Objection) {
    Labeled(R.string.objection_title, stringResource(objectionReason(objection.reason)))
    Text(objection.details)
    objection.reply?.let { Labeled(R.string.objection_reply_title, it) }
}

@Composable
fun DecisionText(reason: String) = Labeled(R.string.decision_title, reason)

@StringRes
private fun objectionReason(reason: String): Int = when (reason) {
    "meaningless_feedback" -> R.string.objection_meaningless
    "not_used" -> R.string.objection_not_used
    else -> R.string.objection_other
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
