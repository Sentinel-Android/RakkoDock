import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}
// Keep release credentials out of source control. See SIGNING.md.
val releaseProperties = Properties().apply {
    val local = rootProject.file("key.properties")
    if (local.isFile) local.inputStream().use { load(it) }
}
fun signingValue(property: String, variable: String): String? =
    (System.getenv(variable) ?: releaseProperties.getProperty(property))?.takeIf { it.isNotBlank() }

val releaseStorePath = signingValue("storeFile", "ANDROID_SIGNING_STORE_FILE")
val releaseStorePassword = signingValue("storePassword", "ANDROID_SIGNING_STORE_PASSWORD")
val releaseKeyAlias = signingValue("keyAlias", "ANDROID_SIGNING_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "ANDROID_SIGNING_KEY_PASSWORD")
val signingReady = listOf(releaseStorePath, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
    .all { it != null }

if (!signingReady) {
    tasks.matching { it.name == "preReleaseBuild" }.configureEach {
        doFirst {
            throw GradleException(
                "Release signing is incomplete. Configure android/key.properties or " +
                    "ANDROID_SIGNING_* variables as described in SIGNING.md."
            )
        }
    }
}

android {
    namespace = "dev.aditusan.ftp"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    ndkVersion = "27.0.12077973"
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "dev.aditusan.ftp"
        minSdk = 28
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    signingConfigs {
        if (signingReady) {
            create("privateRelease") {
                storeFile = rootProject.file(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.findByName("privateRelease")
        }
    }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols.add("**/libcloudflared.so")
        }
    }
}
kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }
flutter { source = "../.." }
