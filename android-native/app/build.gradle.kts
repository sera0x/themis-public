import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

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
        versionCode = 96
        versionName = "0.5.64"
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
    // Baseline profile (0.5.56 optimization): startup
    // classes pre-compiled on install where supported.
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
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

    testImplementation("junit:junit:4.13.2")
    androidTestImplementation(composeBom)
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:core-ktx:1.6.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.3.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

// Figtree (OFL, see FIGTREE-LICENSE.txt) static TTFs are NOT in git:
// binary files cannot go through the push path, so the pinned
// official Google Fonts files (fonts.gstatic.com, the
// css2?family=Figtree:wght@400;500;700 instances) are fetched into
// res/font, sha256-verified. A file already present with the right
// hash is kept, so local/offline builds with the fonts in place
// never touch the network.
//
// Proof 51810157692 died in Build APKs in ~13s: script compile
// error, `java` resolved to the java-plugin accessor shadowing
// java.* packages (hence the imports at the top). So: fetch
// at configuration time (fonts guaranteed present before any
// resource task is even planned), and wire the verifier task
// lazily with configureEach -- no eager task lookup anywhere.
val figtreeFonts = mapOf(
    "figtree_regular.ttf" to
        ("https://fonts.gstatic.com/s/figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_d_QF5e.ttf" to
            "81f3fc9d8d4e307e5ae0dd43a03d22eb90d50b6cc72241552c460a59b6731b31"),
    "figtree_medium.ttf" to
        ("https://fonts.gstatic.com/s/figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_dNQF5e.ttf" to
            "f8a90c01bc4c31aa84be5cbff3e80784bfc0da37e5aaa23eb9e05108b9ba0ece"),
    "figtree_bold.ttf" to
        ("https://fonts.gstatic.com/s/figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_eYR15e.ttf" to
            "88aad0bfccf47bc631abd1351a0c815be98edf58c2c8706f72deb24a531639d6"),
)

fun ensureFigtreeFonts(dir: File,
                       fonts: Map<String, Pair<String, String>>) {
    fun sha256(f: File): String =
        MessageDigest.getInstance("SHA-256")
            .digest(f.readBytes())
            .joinToString("") { "%02x".format(it) }
    dir.mkdirs()
    fonts.forEach { (name, spec) ->
        val (url, want) = spec
        val dest = File(dir, name)
        if (dest.isFile && sha256(dest) == want) return@forEach
        val tmp = File(dir, "$name.tmp")
        var lastError: Exception? = null
        var fetched = false
        for (attempt in 1..5) {
            try {
                val conn = URL(url).openConnection()
                    as HttpURLConnection
                conn.connectTimeout = 15_000
                conn.readTimeout = 30_000
                conn.setRequestProperty("User-Agent", "THEMIS-CI")
                conn.inputStream.use { input ->
                    tmp.outputStream().use { input.copyTo(it) }
                }
                check(sha256(tmp) == want) {
                    "Figtree $name sha256 mismatch from $url"
                }
                fetched = true
                break
            } catch (e: Exception) {
                lastError = e
                println("Figtree $name fetch attempt $attempt " +
                    "failed: ${e.message}")
                if (attempt < 5) Thread.sleep(2_000L * attempt)
            }
        }
        check(fetched) {
            "Figtree $name could not be fetched from $url " +
                "after 5 attempts: ${lastError?.message}"
        }
        if (!tmp.renameTo(dest)) {
            tmp.copyTo(dest, overwrite = true)
            tmp.delete()
        }
        check(dest.isFile && sha256(dest) == want) {
            "Figtree $name missing/corrupt after fetch"
        }
        println("Figtree $name ready (${dest.length()} bytes)")
    }
}

val figtreeDir = layout.projectDirectory.dir("src/main/res/font").asFile
ensureFigtreeFonts(figtreeDir, figtreeFonts)

val downloadFigtreeFonts by tasks.registering {
    description = "Verify sha256-pinned Figtree TTFs in res/font."
    doLast { ensureFigtreeFonts(figtreeDir, figtreeFonts) }
}
tasks.configureEach {
    if (name == "preBuild" ||
        ((name.startsWith("merge") || name.startsWith("process")) &&
            name.endsWith("Resources"))
    ) {
        dependsOn(downloadFigtreeFonts)
    }
}

// Dec31 live emulator proof (CI only): finalizer of assembleDebug,
// script self-gates on [emu-proof] commit token, fail-soft, leaves
// emu-proof-carrier.apk in outputs/apk/debug for the existing
// android-proof artifact. Local/phone builds unaffected.
if (System.getenv("GITHUB_ACTIONS") == "true") {
    val emuProofDec31 by tasks.registering {
        description = "CI emulator proof (fail-soft, token-gated)."
        doLast {
            try {
                exec {
                    commandLine("bash", "../ci-emu-dec31.sh")
                    isIgnoreExitValue = true
                }
            } catch (e: Exception) {
                println("EMU_FAIL gradle hook: ${e.message}")
            }
        }
    }
    tasks.matching { it.name == "assembleDebug" }.configureEach {
        finalizedBy(emuProofDec31)
    }
}
