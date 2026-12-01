import java.io.FileInputStream
import java.util.Properties
import com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension

plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
    id("dev.flutter.flutter-gradle-plugin")
}

// ── Release signing ─────────────────────────────────────────────────────────
// On your laptop: values come from android/key.properties (git-ignored).
// On Codemagic/CI: the same names as environment variables are used instead.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}
fun signingValue(propName: String, envName: String): String? =
    System.getenv(envName) ?: keystoreProperties.getProperty(propName)

val releaseStoreFile = signingValue("storeFile", "STORE_FILE")

android {
    namespace = "com.tapsense.app"
    // Google Play requires targetSdk 36; compileSdk must be at least that.
    compileSdk = maxOf(flutter.compileSdkVersion, 36)
    ndkVersion = "30.0.16248370"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.tapsensesg.app" // never change after the first Play upload
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode   // from pubspec.yaml  version: x.y.z+CODE
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (releaseStoreFile != null) {
                storeFile = file(releaseStoreFile)
                storePassword = signingValue("storePassword", "STORE_PASSWORD")
                keyAlias = signingValue("keyAlias", "KEY_ALIAS")
                keyPassword = signingValue("keyPassword", "KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Falls back to the debug key if key.properties is missing, so
            // `flutter run --release` still works — but Play will reject that
            // build. Always check key.properties exists before uploading.
            signingConfig = if (releaseStoreFile != null)
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
                    release {
            signingConfig = if (releaseStoreFile != null)
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            configure<CrashlyticsExtension> {
                mappingFileUploadEnabled = false   // breaks on Gradle 9
            }
        }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // play:core removed — it is not allowed with targetSdk 34+ (Play rejects it).
    // Its missing-class warnings are silenced in proguard-rules.pro instead.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}