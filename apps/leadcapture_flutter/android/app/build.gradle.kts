import java.io.File
import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// Use only the ID and upload key that the owner has verified in Play Console.
// A local debug build never needs the release credentials. No secret is checked
// into the repo, printed, or substituted with the Android debug certificate.
fun config(property: String, environment: String): String? =
    providers.gradleProperty(property).orElse(providers.environmentVariable(environment))
        .orNull?.takeIf { it.isNotBlank() }

val releaseId = config("lcApplicationId", "LC_ANDROID_APPLICATION_ID")
val releaseStorePath = config("lcKeystore", "LC_ANDROID_KEYSTORE")
val releaseStorePassword = config("lcStorePassword", "LC_ANDROID_STORE_PASSWORD")
val releaseAlias = config("lcKeyAlias", "LC_ANDROID_KEY_ALIAS")
val releaseKeyPassword = config("lcKeyPassword", "LC_ANDROID_KEY_PASSWORD")
val releaseChannel = config("lcReleaseChannel", "LC_STORE_RELEASE")
val devId = "online.leadcapture.leadcapture_flutter"
val idPattern = Regex("^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$")
val releaseKeyReady = listOf(releaseStorePath, releaseStorePassword, releaseAlias, releaseKeyPassword).all { it != null }

android {
    namespace = devId
    compileSdk = maxOf(36, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    kotlinOptions { jvmTarget = JavaVersion.VERSION_11.toString() }

    defaultConfig {
        applicationId = releaseId?.takeIf { idPattern.matches(it) } ?: devId
        minSdk = flutter.minSdkVersion
        targetSdk = maxOf(36, flutter.targetSdkVersion)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeyReady) {
            create("storeRelease") {
                storeFile = File(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseAlias
                keyPassword = releaseKeyPassword
            }
        }
    }
    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
        release {
            isDebuggable = false
            signingConfig = signingConfigs.findByName("storeRelease")
        }
    }
}

val verifyStoreRelease = tasks.register("verifyLeadCaptureStoreRelease") {
    group = "verification"
    description = "Reject a store release without the approved package ID, signing configuration and production API."
    doLast {
        require(releaseChannel == "YES") { "Store release is not enabled; use the separate debug build for local QA." }
        require(releaseId != null && idPattern.matches(releaseId) && releaseId != devId &&
            !releaseId.endsWith(".debug") && !releaseId.endsWith(".test") && !releaseId.endsWith(".beta")) {
            "Set the permanent application ID verified in Play Console."
        }
        require(releaseKeyReady) { "Supply a dedicated upload keystore and its credentials privately." }
        val keystore = File(releaseStorePath!!)
        require(keystore.isAbsolute && keystore.isFile && !keystore.name.equals("debug.keystore", ignoreCase = true)) {
            "Use an existing absolute upload keystore path, not debug.keystore."
        }
        require(!releaseAlias.equals("androiddebugkey", ignoreCase = true)) { "The Android debug key cannot sign a store release." }
        val encoded = providers.gradleProperty("dart-defines").orNull.orEmpty()
        val defines = mutableMapOf<String, String>()
        if (encoded.isNotBlank()) {
            encoded.split(",").forEach { item ->
                val decoded = try { String(Base64.getDecoder().decode(item), Charsets.UTF_8) } catch (_: Exception) {
                    throw GradleException("Invalid Dart build defines.")
                }
                val pieces = decoded.split("=", limit = 2)
                require(pieces.size == 2 && pieces[0].isNotBlank() && !defines.containsKey(pieces[0])) { "Invalid or duplicate Dart build define." }
                defines[pieces[0]] = pieces[1]
            }
        }
        require(defines["LEADCAPTURE_API_ORIGIN"] in listOf(null, "https://app.leadcapture.online", "https://app.leadcapture.online/")) {
            "Store release must use the approved production API origin."
        }
        require(defines["LEADCAPTURE_LOCAL_QA"] in listOf(null, "", "false")) { "Local QA must not ship in a store release." }
        require(defines["RADAR_PILOT_LOGIN"] in listOf(null, "", "false") && defines["RADAR_PILOT_URL"].isNullOrEmpty()) {
            "QA Radar pilot must not ship in a store release."
        }
    }
}
// Covers assembleRelease, bundleRelease and other variant entry points.
// Do not gate configuration, because the debug variant still needs to sync.
tasks.configureEach {
    if (name == "preReleaseBuild") dependsOn(verifyStoreRelease)
}

flutter { source = "../.." }
