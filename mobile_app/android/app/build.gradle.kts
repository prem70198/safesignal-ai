import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.safesignal.mobile_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Matches Android client package_name in google-services.json
        applicationId = "com.example.safesignal"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        if (!project.hasProperty("split-per-abi")) {
            ndk {
                abiFilters += listOf("arm64-v8a", "armeabi-v7a")
            }
        }

        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DGGML_NATIVE=OFF",
                    "-DGGML_CPU_KLEIDIAI=OFF",
                    "-DGGML_OPENMP=OFF",
                    "-DGGML_CCACHE=OFF"
                )
            }
        }
    }

    androidResources {
        noCompress += listOf("tflite", "bin")
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    val keystoreProps = Properties()
    val keystorePropsFile = rootProject.file("key.properties")
    if (keystorePropsFile.exists()) {
        FileInputStream(keystorePropsFile).use { keystoreProps.load(it) }
    }

    val envStorePath = System.getenv("SAFESIGNAL_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
    val propStorePath = keystoreProps.getProperty("storeFile")?.takeIf { it.isNotBlank() }
    val resolvedStorePath = envStorePath ?: propStorePath
    val resolvedStoreFile = resolvedStorePath?.let { path ->
        val f = file(path)
        if (f.isAbsolute) f else rootProject.file(path)
    }
    val resolvedStorePassword =
        System.getenv("SAFESIGNAL_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
            ?: keystoreProps.getProperty("storePassword")?.takeIf { it.isNotBlank() }
    val resolvedKeyAlias =
        System.getenv("SAFESIGNAL_KEY_ALIAS")?.takeIf { it.isNotBlank() }
            ?: keystoreProps.getProperty("keyAlias")?.takeIf { it.isNotBlank() }
    val resolvedKeyPassword =
        System.getenv("SAFESIGNAL_KEY_PASSWORD")?.takeIf { it.isNotBlank() }
            ?: keystoreProps.getProperty("keyPassword")?.takeIf { it.isNotBlank() }

    val hasReleaseSigning =
        resolvedStoreFile != null &&
            resolvedStoreFile.exists() &&
            !resolvedStorePassword.isNullOrBlank() &&
            !resolvedKeyAlias.isNullOrBlank() &&
            !resolvedKeyPassword.isNullOrBlank()

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = resolvedStoreFile
                storePassword = resolvedStorePassword
                keyAlias = resolvedKeyAlias
                keyPassword = resolvedKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Uses your permanent release keystore (android/key.properties or SAFESIGNAL_* env vars)
            // so future APKs update in-place without uninstalling. Falls back to debug only until set up.
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "SafeSignal: Release keystore not configured (android/key.properties missing). " +
                        "Falling back to debug signing; configure a permanent keystore before distributing APKs."
                )
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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
    implementation("androidx.work:work-runtime-ktx:2.10.0")
}
