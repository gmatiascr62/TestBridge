package com.testbridgeapp.android

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import java.net.URL
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private const val WEB_URL = "https://testbridge.gmatiascr62.workers.dev/"
const val DEVELOPER_URL = WEB_URL + "desarrollador/"
private const val CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000L

/** La app no viene de Google Play: avisa cuando la web anuncia una version mas nueva. */
class UpdateViewModel : ViewModel() {

    private val mutableAvailable = MutableStateFlow(false)
    val available: StateFlow<Boolean> = mutableAvailable.asStateFlow()

    private var checking = false
    private var checkedAt: Long? = null

    fun check() {
        val last = checkedAt
        if (checking || last != null && SystemClock.elapsedRealtime() - last < CHECK_INTERVAL_MS) return
        checking = true
        viewModelScope.launch {
            try {
                val latest = withContext(Dispatchers.IO) { latestVersion() }
                mutableAvailable.value = latest > BuildConfig.VERSION_CODE
                checkedAt = SystemClock.elapsedRealtime()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Sin conexion no se avisa: se reintenta al volver a la app.
            } finally {
                checking = false
            }
        }
    }

    private fun latestVersion(): Int {
        val connection = URL(WEB_URL + "version.json").openConnection().apply {
            connectTimeout = 10_000
            readTimeout = 10_000
        }
        val text = connection.getInputStream().bufferedReader().use { it.readText() }
        return JSONObject(text).getInt("versionCode")
    }
}

@Composable
fun UpdateCard() {
    val context = LocalContext.current
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.update_title), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(R.string.update_help))
            Button(onClick = { context.openWeb(WEB_URL) }) { Text(stringResource(R.string.update_open)) }
        }
    }
}

fun Context.openWeb(url: String) {
    try {
        startActivity(Intent(Intent.ACTION_VIEW, url.toUri()))
    } catch (_: ActivityNotFoundException) {
        // El celular no tiene navegador.
    }
}
