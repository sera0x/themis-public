plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "app.themis.player"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.themis.player"
        minSdk = 26
        targetSdk = 35
        versionCode = 48
        versionName = "0.5.16"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    // Stable release signing (0.5.8): ONE keystore for every build,
    // from CI secrets (ANDROID_KEYSTORE_* in themis-public,
    // generated 2026-12-20 for the native app; root-only backup on
    // the VPS). Every
    // CI debug key differed per runner, so each APK conflicted with
    // the installed one. CI fails if the secret is missing (see
    // android-proof.yml); a local build without the env falls back
    // to debug and must never be shipped. First install of 0.5.8
    // over a debug-signed 0.5.7 needs one uninstall; every build
    // after that installs over the previous.
    signingConfigs {
        create("release") {
            val ksPath = System.getenv("THEMIS_KEYSTORE_PATH")
            if (!ksPath.isNullOrBlank()) {
                storeType = "PKCS12"
                storeFile = file(ksPath)
                storePassword = System.getenv("THEMIS_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("THEMIS_KEY_ALIAS")
                keyPassword = System.getenv("THEMIS_KEYSTORE_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig =
                if (!System.getenv("THEMIS_KEYSTORE_PATH").isNullOrBlank())
                    signingConfigs.getByName("release")
                else signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    packaging { resources { excludes += "/META-INF/{AL2.0,LGPL2.1}" } }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.material3:material3")
    // No material-icons: Kubai line icons only (Android identity).
    implementation("androidx.compose.ui:ui")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-session:1.5.1")
    implementation("androidx.media3:media3-datasource-okhttp:1.5.1")
    implementation("androidx.media3:media3-database:1.5.1")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("androidx.palette:palette-ktx:1.0.0")
    // Native Google sign-in (Credential Manager bottom sheet, in-app;
    // never Chrome / Google app) + real Custom Tab fallback.
    implementation("androidx.credentials:credentials:1.3.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.3.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
    implementation("androidx.browser:browser:1.8.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // Periodic notification poll (no FCM project exists yet):
    // survives process death/reboot, 15-min floor.
    implementation("androidx.work:work-runtime-ktx:2.9.0")
    // FCM-ready (0.5.3): messaging only, NO google-services plugin /
    // google-services.json yet (no Firebase project exists -- Excel's
    // call). Every Firebase call is guarded, so the app runs exactly
    // as before until the config file lands; see Push.kt.
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-messaging")
    // PlayerView for the muted Discover video layer (buffer-capped
    // ExoPlayer; VideoView cannot cap forward buffer).
    implementation("androidx.media3:media3-ui:1.5.1")

    androidTestImplementation(composeBom)
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:core-ktx:1.6.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.3.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
