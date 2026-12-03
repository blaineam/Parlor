plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.blainemiller.parlor"
    // Play requires targetSdk 36 (Android 16) for new apps and updates from 2026-08-31 (verify: developer.android.com/google/play/requirements/target-sdk).
    compileSdk = 36
    ndkVersion = "27.1.12297006"

    defaultConfig {
        applicationId = "com.blainemiller.parlor"
        minSdk = 26
        targetSdk = 36
        // CI passes -PparlorVersionCode=<github.run_number> and -PparlorVersionName=<tag without v>.
        // Play needs a strictly increasing integer per upload; local builds stay at 1.
        versionCode = (project.findProperty("parlorVersionCode") as String?)?.toInt() ?: 1
        versionName = (project.findProperty("parlorVersionName") as String?) ?: "0.1.0-dev"
        ndk { abiFilters += listOf("arm64-v8a") }
        externalNativeBuild {
            cmake { arguments += listOf("-DANDROID_STL=none") }
        }
    }
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    buildFeatures { compose = true }
    packaging {
        // Cores are dlopen()ed by file path, so they must exist on disk (see docs/ANDROID.md).
        jniLibs { useLegacyPackaging = true }
    }
    // Release signing comes from env vars (CI decodes the keystore secret to a temp file; locally
    // point PARLOR_KEYSTORE_FILE at ~/.android-keys/parlor/parlor-upload.jks). Without it the release
    // build stays unsigned and the AAB cannot be uploaded; nothing secret lives in the repo.
    val keystoreFile = System.getenv("PARLOR_KEYSTORE_FILE")
    val haveKeystore = keystoreFile != null && file(keystoreFile).exists()
    if (haveKeystore) {
        signingConfigs {
            create("release") {
                storeFile = file(keystoreFile!!)
                storePassword = System.getenv("PARLOR_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("PARLOR_KEY_ALIAS")
                keyPassword = System.getenv("PARLOR_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            // R8 + resource shrinking; the JNI surface is kept by proguard-rules.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            if (haveKeystore) signingConfig = signingConfigs.getByName("release")
        }
    }
    // No dependency metadata blob in the APK/AAB (F-Droid and privacy friendly).
    dependenciesInfo { includeInApk = false; includeInBundle = false }
    // arm64-v8a only. Play serves ABI splits; nothing else needs configuring.
    bundle { abi { enableSplit = true } }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
}
