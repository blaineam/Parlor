import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Sideload variant (docs/NEON-CLUB.md step 5): `-Psideload` adds the licence module, the Neon Club screen and its strings. The default build
// (the Google Play track, android.yml) never includes them: it compiles the empty hook in src/play instead. CI proves the Play APK is clean.
val sideload = project.hasProperty("sideload")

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
        buildConfigField("boolean", "SIDELOAD", sideload.toString())
        // Which edition this package is (AndroidManifest.xml); scripts/check-android-direct.sh refuses to release the wrong one.
        manifestPlaceholders["parlorEdition"] = if (sideload) "direct" else "play"
        ndk { abiFilters += listOf("arm64-v8a") }
        externalNativeBuild {
            cmake { arguments += listOf("-DANDROID_STL=none") }
        }
    }
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    buildFeatures { compose = true; buildConfig = true }
    if (sideload) {
        sourceSets.getByName("main").kotlin.srcDir("src/sideload/kotlin")
        sourceSets.getByName("main").res.srcDir("src/sideload/res")
        sourceSets.getByName("test").kotlin.srcDir("src/testSideload/kotlin")
    } else {
        sourceSets.getByName("main").kotlin.srcDir("src/play/kotlin")
        sourceSets.getByName("main").res.srcDir("src/play/res")
        sourceSets.getByName("test").kotlin.srcDir("src/testPlay/kotlin")
    }
    sourceSets.getByName("main").assets.srcDir(layout.buildDirectory.dir("generated/parlorAssets").get().asFile)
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
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    // Foldables: posture and hinge position (tabletop, book) for the split picture/pad layouts.
    implementation("androidx.window:window:1.3.0")
    // Remote play: the relay is a WebSocket (OkHttp, Apache-2.0); the invite QR is drawn from ZXing core (Apache-2.0, no camera code).
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.zxing:core:3.5.3")
    // Scanning a friend's code: Google's code scanner runs in Play services and needs no camera permission in this app.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    // The scanner pulls in an old Fragment; the activity-result APIs the file pickers use need 1.3 or newer (lint: InvalidFragmentVersionForActivityResult).
    implementation("androidx.fragment:fragment:1.8.5")
    // Ed25519 for the licence check (platform Ed25519 needs Android 13; minSdk is 26). Sideload variant only.
    if (sideload) implementation("org.bouncycastle:bcprov-jdk18on:1.80")
    testImplementation("org.jetbrains.kotlin:kotlin-test-junit:2.4.21")
    testImplementation("org.json:json:20240303")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}

// ---- Shared data -> APK assets (systems list, starter pack of freely licensed homebrew, credits) ----
// Single source of truth stays in the repo root: data/systems.json, Showcase/starter-pack.json, Showcase/roms, Homebrew.
// Size budget for the bundled starter pack (bytes); the build fails above it so it cannot grow unnoticed.
val starterBudget = 10L * 1024 * 1024
// Ruffle (web build, MIT OR Apache-2.0) is not copied into the Android tree: the build reads the one copy the Apple app ships, checks every file
// against scripts/ruffle-web-pin.txt (the build fails on any difference) and puts the same bytes plus the player page into assets/flash.
val flashSource = rootProject.projectDir.resolve("../../Apple/Parlor/Resources/Flash").canonicalFile
val flashPin = rootProject.projectDir.resolve("../../scripts/ruffle-web-pin.txt").canonicalFile
val genAssets = tasks.register("generateParlorAssets") {
    val repo = rootProject.projectDir.resolve("../..").canonicalFile
    val out = layout.buildDirectory.dir("generated/parlorAssets")
    inputs.files(repo.resolve("data/systems.json"), repo.resolve("data/system-looks.json"), repo.resolve("data/console-art.json"), repo.resolve("data/romm-platforms.json"), repo.resolve("Showcase/starter-pack.json"), projectDir.resolve("starter-extra.json"))
    inputs.dir(repo.resolve("Showcase/roms"))
    inputs.dir(flashSource)
    inputs.file(flashPin)
    outputs.dir(out)
    doLast {
        val o = out.get().asFile; o.deleteRecursively(); o.mkdirs()
        // Flash: verify, then copy the pinned Ruffle build and the page.
        val sha = { f: File -> MessageDigest.getInstance("SHA-256").digest(f.readBytes()).joinToString("") { "%02x".format(it) } }
        val pinned = flashPin.readLines().map { it.trim() }.filter { it.startsWith("file ") }.map { it.split(Regex("\\s+")) }
        check(pinned.size == 5) { "scripts/ruffle-web-pin.txt must pin the five Ruffle files" }
        o.resolve("flash/ruffle").mkdirs()
        for ((_, name, hash) in pinned) {
            val src = flashSource.resolve("ruffle/$name")
            check(src.isFile && sha(src) == hash) { "Ruffle file $name does not match scripts/ruffle-web-pin.txt" }
            src.copyTo(o.resolve("flash/ruffle/$name"))
        }
        flashSource.resolve("player.html").copyTo(o.resolve("flash/player.html"))
        val slurp = groovy.json.JsonSlurper()
        repo.resolve("data/systems.json").copyTo(o.resolve("systems.json"))
        repo.resolve("data/system-looks.json").copyTo(o.resolve("system-looks.json"))
        repo.resolve("data/console-art.json").copyTo(o.resolve("console-art.json"))
        repo.resolve("data/romm-platforms.json").copyTo(o.resolve("romm-platforms.json"))
        val sys = slurp.parse(repo.resolve("data/systems.json")) as Map<*, *>
        // Android adds original Parlor homebrew for the newer systems (starter-extra.json, same entry format) to the shared pack.
        val entries = ((slurp.parse(repo.resolve("Showcase/starter-pack.json")) as Map<*, *>)["entries"] as List<*>) +
            ((slurp.parse(projectDir.resolve("starter-extra.json")) as Map<*, *>)["entries"] as List<*>)
        // Only systems whose default core is in this AAB (Android/cores.txt) get starter games, credits lines and a core listing:
        // N64, PSP and DS cores are not built for Android, so their homebrew and core licences must not appear in the app.
        val built = repo.resolve("Android/cores.txt").readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }.toSet()
        val coreOf = (sys["systems"] as List<*>).associate { (it as Map<*, *>)["id"] as String to it["defaultCore"] as String }
        o.resolve("starter").mkdirs()
        val cat = ArrayList<Map<String, Any?>>(); val credits = StringBuilder()
        // Lines that start with @ are markers the Credits screen turns into the reader's language (res strings cr_*); the rest is author text.
        credits.append("@intro1\n@intro2\n\n@starter\n")
        var total = 0L
        for (e in entries) {
            e as Map<*, *>
            val rom = e["rom"] as String
            if (e["systemID"] == "parlor" || rom.isEmpty()) {
                // Parlor Arcade: the core is in the app already; the library entry only names it.
                if (e["systemID"] == "parlor") cat += mapOf("id" to e["id"], "title" to e["title"], "system" to "parlor", "file" to "", "core" to e["id"])
                continue
            }
            if (coreOf[e["systemID"]] !in built) continue
            val src = repo.resolve(rom); val file = src.name
            src.copyTo(o.resolve("starter/$file")); total += src.length()
            cat += mapOf("id" to e["id"], "title" to e["title"], "system" to e["systemID"], "file" to file)
            credits.append("\n@entry|${e["title"]}|${e["systemID"]}|${e["author"]}|${e["year"]}\n  ${e["credit"]}\n@licence|${e["license"]}\n  ${e["sourceURL"]}\n")
            val lf = e["licenseFile"] as String?
            if (lf != null && lf != "LICENSE") credits.append(repo.resolve(lf).readText().lines().joinToString("\n") { "    $it" }).append("\n")
        }
        check(total <= starterBudget) { "Starter pack is $total bytes, over the budget of $starterBudget" }
        o.resolve("starter/starter.json").writeText(groovy.json.JsonOutput.toJson(cat))
        credits.append("\n@cores\n")
        for (c in sys["cores"] as List<*>) { c as Map<*, *>; if (c["id"] !in built && c["runtime"] != "web") continue; credits.append("${c["name"]} ${c["version"]}: ${c["license"]}\n") }
        credits.append("\n@database\n\n@wordmark\n\n@outro\n")
        o.resolve("credits.txt").writeText(credits.toString())
    }
}
tasks.configureEach { if (name != "generateParlorAssets" && (name.contains("Assets", true) || name.contains("Lint", true))) dependsOn(genAssets) }
