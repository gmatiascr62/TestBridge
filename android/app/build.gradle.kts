import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.testbridgeapp.android"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.testbridgeapp.android"
        minSdk = 26
        targetSdk = 36
        versionCode = 15
        versionName = "0.13.1"

        // Datos publicos: la proteccion de los datos depende de RLS en Supabase.
        buildConfigField("String", "SUPABASE_URL", "\"${providers.gradleProperty("supabaseUrl").get()}\"")
        buildConfigField(
            "String",
            "SUPABASE_PUBLISHABLE_KEY",
            "\"${providers.gradleProperty("supabasePublishableKey").get()}\"",
        )
    }

    // La firma llega por variables de entorno, desde los secretos de GitHub.
    val keystore = providers.environmentVariable("KEYSTORE_FILE").orNull
    if (keystore != null) {
        signingConfigs.create("fixed") {
            storeFile = file(keystore)
            storePassword = providers.environmentVariable("KEYSTORE_PASSWORD").get()
            keyAlias = "testbridge"
            // En PKCS12 la clave usa la misma contrasena que el archivo.
            keyPassword = storePassword
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("fixed")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.09.00"))
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("io.github.jan-tennert.supabase:auth-kt:3.2.4")
    implementation("io.github.jan-tennert.supabase:postgrest-kt:3.2.4")
    implementation("io.github.jan-tennert.supabase:storage-kt:3.2.4")
    implementation("io.ktor:ktor-client-okhttp:3.3.0")
}
