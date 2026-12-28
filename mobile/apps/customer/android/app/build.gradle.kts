plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Push (FCM): the Firebase config is never committed (CLAUDE.md §4). CI writes it to
// src/<flavour>/google-services.json from a secret; a build without it simply has no push.
if (listOf("dev", "staging", "prod").any { file("src/$it/google-services.json").exists() }) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    // Must stay com.wegodeliva.customerapp: the Play Store listing already uses this ID (CLAUDE.md §5 Phase 7).
    namespace = "com.wegodeliva.customerapp"
    // Google Play requires API 36 as of late 2026 (CLAUDE.md §4).
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    // The flavours set their app name with resValue, which AGP 9 no longer enables by default.
    buildFeatures {
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.wegodeliva.customerapp"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Google Maps key, restricted in Google Cloud to this app's package names and SHA-1s.
        // CI passes it from the GOOGLE_MAPS_ANDROID_KEY secret; locally, set the same environment
        // variable. Without it the app still builds, but the map shows blank.
        manifestPlaceholders["mapsApiKey"] = System.getenv("GOOGLE_MAPS_ANDROID_KEY") ?: ""
    }

    // Test builds are signed with one fixed key, so its SHA-1 can be added to the Maps key's
    // restrictions. CI writes the keystore from the STAGING_KEYSTORE_BASE64 secret and points
    // STAGING_KEYSTORE_PATH at it; without it, the debug key is used (maps will not load).
    val stagingKeystore = System.getenv("STAGING_KEYSTORE_PATH")?.let { file(it) }?.takeIf { it.exists() }
    signingConfigs {
        if (stagingKeystore != null) {
            create("staging") {
                storeFile = stagingKeystore
                storePassword = System.getenv("STAGING_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("STAGING_KEY_ALIAS")?.takeIf { it.isNotBlank() } ?: "wegodeliva-staging"
                keyPassword = System.getenv("STAGING_KEY_PASSWORD")?.takeIf { it.isNotBlank() }
                    ?: System.getenv("STAGING_KEYSTORE_PASSWORD")
            }
        }
    }

    flavorDimensions += "environment"
    productFlavors {
        create("dev") {
            dimension = "environment"
            applicationIdSuffix = ".dev"
            resValue("string", "app_name", "WeGoDeliva Dev")
        }
        create("staging") {
            dimension = "environment"
            applicationIdSuffix = ".staging"
            resValue("string", "app_name", "WeGoDeliva Staging")
        }
        create("prod") {
            dimension = "environment"
            resValue("string", "app_name", "WeGoDeliva")
        }
    }

    buildTypes {
        release {
            // Store releases will use the existing upload key from the CI secret store (Phase 7).
            // Never commit keystores or key.properties.
            signingConfig = signingConfigs.findByName("staging") ?: signingConfigs.getByName("debug")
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
