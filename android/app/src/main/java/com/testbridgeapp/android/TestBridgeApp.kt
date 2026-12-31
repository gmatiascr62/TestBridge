package com.testbridgeapp.android

import android.app.Application
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.FlowType
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.postgrest.Postgrest
import io.github.jan.supabase.storage.Storage

const val LOGIN_SCHEME = "com.testbridgeapp.android"
const val LOGIN_HOST = "login-callback"

class TestBridgeApp : Application() {

    /** Es null mientras falte la clave publica en gradle.properties. */
    val supabase: SupabaseClient? by lazy {
        if (BuildConfig.SUPABASE_PUBLISHABLE_KEY.isBlank()) return@lazy null
        createSupabaseClient(
            supabaseUrl = BuildConfig.SUPABASE_URL,
            supabaseKey = BuildConfig.SUPABASE_PUBLISHABLE_KEY,
        ) {
            install(Auth) {
                flowType = FlowType.PKCE
                scheme = LOGIN_SCHEME
                host = LOGIN_HOST
            }
            install(Postgrest)
            install(Storage)
        }
    }
}
