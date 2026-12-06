import co.touchlab.skie.configuration.SuppressSkieWarning
import co.touchlab.skie.plugin.configuration.SkieExtension
import org.jetbrains.kotlin.gradle.plugin.mpp.NativeBuildType
import plezy.buildlogic.GenerateChapterMarkerModel
import plezy.buildlogic.GenerateRegistrations

plugins {
    id("plezy.strings")
    alias(libs.plugins.kotlin.multiplatform)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.sqldelight)
}

// SKIE: the Swift layer of the macOS framework. :dev applies it the same way for Debug's PlezyKit.
apply(plugin = libs.plugins.skie.get().pluginId)
extensions.configure<SkieExtension> {
    // No Swift goes into the framework from Kotlin's source sets. SKIE adds the bundled Swift's directory to the
    // Kotlin/Native compile task as an absolute path, which keeps the compile out of Gradle's build cache between
    // checkouts; with bundling off that directory is never made, so the compile's cache key is the same in any
    // checkout of this tree.
    swiftBundling { enabled.set(false) }
    features {
        // Ktor's HttpStatusCode.description meets NSObject's description() and reaches Swift as description_.
        // Swift never reads it and it isn't ours to rename; the project's own names are Swift-safe at the source
        // (@ObjCName("descriptionText"), and i18n keys the strings plugin checks).
        group("io.ktor.http.HttpStatusCode") { SuppressSkieWarning.NameCollision(true) }
    }
}

kotlin {
    jvmToolchain(27)

    // The macOS Release configuration's PlezyKit, without the development session (the Xcode script phase's
    // `:shared:embedAndSignAppleFrameworkForXcode`); Debug's is :dev's, with it. Universal: arm64 and Intel.
    listOf(macosArm64(), macosX64()).forEach { target ->
        target.binaries.framework(listOf(NativeBuildType.RELEASE)) {
            baseName = "PlezyKit"
            isStatic = true
            // Explicit, or Kotlin/Native warns on every link that it cannot infer one.
            binaryOption("bundleId", "win.aroha.player.PlezyKit")
        }
    }

    sourceSets {
        // `T` and the other string accessors, generated from shared/i18n/*.i18n.json (build-logic's plezy.strings).
        // As a task-backed source directory it makes every compilation of commonMain depend on the generator.
        commonMain { kotlin.srcDir(tasks.named("generateStrings")) }
        commonMain.dependencies {
            implementation(libs.kotlinx.coroutines.core)
            implementation(libs.atomicfu)
            implementation(libs.kotlinx.serialization.json)
            // JCA on JVM/Android, CryptoKit (CommonCrypto fallback) on Apple.
            implementation(libs.cryptography.core)
            implementation(libs.cryptography.provider.optimal)
            // HTTP (OkHttp on Android/JVM, Darwin on Apple).
            implementation(libs.ktor.client.core)
            // The anime mapping datasets (trackers/ids): cached files, parsed as streams.
            implementation(libs.kotlinx.io.core)
            implementation(libs.kotlinx.serialization.json.io)
            // Watch together: rooms, sync and matching on Open Watch Party (its relays' WebSockets go through the app's
            // HttpClient, which installs WebSockets).
            implementation(libs.openwatchparty)
            // Casting: its receiver's WebSocket server and its sender's WebSocket, on raw sockets, with Ktor's WebSocket
            // framing.
            implementation(libs.ktor.network)
            implementation(libs.ktor.websockets)
        }
        appleMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
            implementation(libs.ktor.client.mock)
        }
    }
}

// -- this build's registrations --
// Client registrations with outside services become generated objects in commonMain, so every app (Android, desktop,
// the Apple framework) ships the same ones. Each value comes from a Gradle property or, for CI, an environment
// variable; a build without them leaves that service or flow out. The values ship in the binary, as for every native
// client of these services. Secrets that must stay private live on the server instead: MyAnimeList's and AniList's
// on the tracker relay, the Sign in with Apple key on the hosted instance.
/**
 * Registers a [GenerateRegistrations] task: each config field from Gradle property `<prefix>.<field>`, else the
 * environment variable [fields] names, else its entry in [defaults], else blank.
 */
fun registrations(
    task: String,
    objectName: String,
    visibility: String,
    configType: String,
    doc: String,
    prefix: String,
    fields: Map<String, String>,
    defaults: Map<String, String> = emptyMap(),
) = tasks.register<GenerateRegistrations>(task) {
    this.objectName.set(objectName)
    this.visibility.set(visibility)
    this.configType.set(configType)
    this.doc.set(doc)
    propertyPrefix.set(prefix)
    for ((field, env) in fields) {
        values.put(
            field,
            providers.gradleProperty("$prefix.$field").orElse(providers.environmentVariable(env)).orElse(defaults[field] ?: ""),
        )
    }
    output.set(layout.buildDirectory.dir("generated/plezy/$task/commonMain/kotlin"))
}

// The tracker services (Trakt, Simkl, MDBList, MAL) and their relay: blank by default, which leaves them out. Pass
// Aroha's own registrations as Gradle properties or environment variables to turn one on.
val generateTrackerConfig = registrations(
    task = "generateTrackerConfig",
    objectName = "com.edde746.plezy.trackers.BuildTrackerConfig",
    visibility = "public",
    configType = "TrackerConfig",
    doc = "This build's tracker registrations; blank values leave their services out.",
    prefix = "plezy.trackers",
    fields = mapOf(
        "traktClientId" to "PLEZY_TRAKT_CLIENT_ID",
        "traktClientSecret" to "PLEZY_TRAKT_CLIENT_SECRET",
        "simklClientId" to "PLEZY_SIMKL_CLIENT_ID",
        "simklLegacyClientId" to "PLEZY_SIMKL_LEGACY_CLIENT_ID",
        "mdblistClientId" to "PLEZY_MDBLIST_CLIENT_ID",
        "malClientId" to "PLEZY_MAL_CLIENT_ID",
        "relayBaseUrl" to "PLEZY_TRACKER_RELAY_URL",
    ),
)

// Discord Rich Presence's application: blank by default, which leaves Rich Presence out (no switch, nothing connects).
val generateDiscordConfig = registrations(
    task = "generateDiscordConfig",
    objectName = "com.edde746.plezy.presentation.player.BuildDiscordConfig",
    visibility = "public",
    configType = "DiscordConfig",
    doc = "This build's Discord application; a blank one leaves Rich Presence out.",
    prefix = "plezy.discord",
    fields = mapOf("applicationId" to "PLEZY_DISCORD_APPLICATION_ID"),
)

// Crash reports' Sentry DSN: blank by default, so only a build given one sends reports. The release workflow passes
// its secret as PLEZY_SENTRY_DSN; development, CI and harness builds have none. The commit names Sentry's release
// (`plezy@<commit7>`): -Pplezy.crashReports.commit, else GitHub Actions' GITHUB_SHA, else the checkout's HEAD, else
// blank (`plezy@unknown`) where the sources aren't a git checkout.
val generateCrashReportConfig = registrations(
    task = "generateCrashReportConfig",
    objectName = "com.edde746.plezy.crash.BuildCrashReportConfig",
    visibility = "public",
    configType = "CrashReportConfig",
    doc = "This build's crash-report endpoint; blank sends none.",
    prefix = "plezy.crashReports",
    fields = mapOf("dsn" to "PLEZY_SENTRY_DSN"),
)
generateCrashReportConfig.configure {
    val head = providers.exec {
        commandLine("git", "rev-parse", "HEAD")
        workingDir = rootDir
        isIgnoreExitValue = true
    }.standardOutput.asText.map { it.trim() }
    values.put(
        "commit",
        providers.gradleProperty("plezy.crashReports.commit").orElse(providers.environmentVariable("GITHUB_SHA")).orElse(head),
    )
}
kotlin.sourceSets.commonMain {
    kotlin.srcDir(generateTrackerConfig)
    kotlin.srcDir(generateDiscordConfig)
    kotlin.srcDir(generateCrashReportConfig)
}

// Persistence (SQLDelight). databases/<N>.db is the schema version N as a release shipped it; `check` runs
// verifyCommonMainPlezyDatabaseMigration, which fails unless each, migrated by migrations/<N>.sqm onwards, equals the
// schema the .sq files declare. Version 1 shipped in the 3.0 betas (databases/1.db), so every schema change is the
// next migrations/<N>.sqm (the schema version is the last one's N + 1); a release step, snapshotReleasedDatabaseSchema,
// writes the version a release ships.
sqldelight {
    databases {
        create("PlezyDatabase") {
            packageName.set("com.edde746.plezy.data.db")
            // SQLDelight's oldest dialect, SQLite 3.18 (Android API 26). The app's minSdk 25 ships SQLite 3.9, so the
            // .sq files keep to what 3.9 has; the Apple and JDBC builds are newer.
            dialect(libs.sqldelight.sqlite.dialect)
            schemaOutputDirectory.set(layout.projectDirectory.dir("src/commonMain/sqldelight/databases"))
            verifyMigrations.set(true)
        }
    }
}

// The release step: snapshots the schema version the release ships as databases/<version>.db. A version already
// snapshotted shipped in an earlier release, so the task refuses it: the schema changed without a migration.
val databaseSnapshots = layout.projectDirectory.dir("src/commonMain/sqldelight/databases")
val databaseMigrations = fileTree("src/commonMain/sqldelight") { include("**/*.sqm") }
val checkDatabaseSnapshotIsNew = tasks.register("checkDatabaseSnapshotIsNew") {
    val snapshots = databaseSnapshots.asFile
    val migrations = databaseMigrations
    doLast {
        val version = (migrations.files.maxOfOrNull { it.nameWithoutExtension.toInt() } ?: 0) + 1
        val snapshot = snapshots.resolve("$version.db")
        check(!snapshot.exists()) {
            "Schema version $version shipped already (${snapshot.name}): add the migration to ${version + 1} first"
        }
    }
}
tasks.matching { it.name == "generateCommonMainPlezyDatabaseSchema" }.configureEach { mustRunAfter(checkDatabaseSnapshotIsNew) }
tasks.register("snapshotReleasedDatabaseSchema") {
    group = "release"
    description = "Writes the schema version this release ships as src/commonMain/sqldelight/databases/<version>.db."
    dependsOn(checkDatabaseSnapshotIsNew, "generateCommonMainPlezyDatabaseSchema")
}

// SQLDelight's verifier fails without a snapshot to migrate ("requires a database file"), so it is skipped where there
// is none. Its task doesn't count the snapshots among its inputs (a new or changed databases/<N>.db reused an earlier
// result from the build cache), so they're added here.
tasks.matching { it.name == "verifyCommonMainPlezyDatabaseMigration" }.configureEach {
    val snapshots = databaseSnapshots.asFile
    inputs.files(fileTree(snapshots) { include("*.db") }).withPropertyName("releaseSnapshots").withPathSensitivity(PathSensitivity.RELATIVE)
    onlyIf("a release snapshot (databases/<N>.db) exists") { snapshots.listFiles { file -> file.extension == "db" }?.isNotEmpty() == true }
}

// -- playback: the chapter marker model --
// src/commonMain/models/chapter_marker_model.bin (playback/ChapterMarkerClassifier) becomes one generated Kotlin source
// in commonMain as base64 string constants of at most 60 000 characters (under the JVM's 64 KiB constant limit), so
// every app ships the same bytes with no platform resource API.
val generateChapterMarkerModel = tasks.register<GenerateChapterMarkerModel>("generateChapterMarkerModel") {
    model.set(layout.projectDirectory.file("src/commonMain/models/chapter_marker_model.bin"))
    output.set(layout.buildDirectory.dir("generated/plezy/chapterMarkerModel/commonMain/kotlin"))
}
kotlin.sourceSets.commonMain { kotlin.srcDir(generateChapterMarkerModel) }

// The generated database code is data's implementation detail, so it is made internal: the Apple framework then
// exports the repositories only, not every query class and row type (the generated `Profile` row would otherwise
// take data.profile.Profile's Swift name). SQLDelight has no visibility option; this runs as part of its task, so
// cached outputs are already rewritten.
tasks.withType<app.cash.sqldelight.gradle.SqlDelightTask>().configureEach {
    doLast {
        val topLevelPublic = Regex("^public (?=(data class|class|interface|object|fun|val) )", RegexOption.MULTILINE)
        outputDirectory.get().asFile.walk().filter { it.extension == "kt" }.forEach { file ->
            val text = file.readText()
            val rewritten = text.replace(topLevelPublic, "internal ")
            if (rewritten != text) file.writeText(rewritten)
        }
    }
}

kotlin {
    // data/DatabaseFactory is an expect class: each platform opens its database its own way.
    compilerOptions { freeCompilerArgs.add("-Xexpect-actual-classes") }
    sourceSets {
        commonMain.dependencies {
            implementation(libs.sqldelight.coroutines.extensions)
        }
        appleMain.dependencies {
            implementation(libs.sqldelight.native.driver)
        }
    }
}

// Backticked test names in every module keep to letters, digits and spaces: Kotlin/Native rejects `,` `(` `)` `#`,
// Windows paths reject `"`, and d8 rejects `'`, `+`, `=` and other punctuation in a method name.
val checkTestNames = tasks.register("checkTestNames") {
    val sources = rootProject.fileTree(rootProject.projectDir) {
        include("**/src/test/**/*.kt", "**/src/*Test/**/*.kt")
        exclude("**/build/**", "**/node_modules/**", ".gradle/**")
    }
    val root = rootProject.projectDir
    inputs.files(sources).withPropertyName("testSources").withPathSensitivity(PathSensitivity.RELATIVE)
    doLast {
        val name = Regex("""fun\s+`([^`]*)`""")
        val bad = sources.files.sorted().flatMap { file ->
            file.readLines().withIndex().flatMap { (index, line) ->
                name.findAll(line).map { it.groupValues[1] }
                    .filter { test -> test.any { !(it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == ' ') } }
                    .map { "${file.relativeTo(root)}:${index + 1}: `$it`" }
            }
        }
        check(bad.isEmpty()) { "Test names with characters other than letters, digits and spaces:\n${bad.joinToString("\n")}" }
    }
}
tasks.named("check") { dependsOn(checkTestNames) }

// The macOS test binary is unsigned and the data protection keychain accepts only team-signed apps.
tasks.named<org.jetbrains.kotlin.gradle.targets.native.tasks.KotlinNativeHostTest>("macosArm64Test") {
    filter.excludeTestsMatching("com.edde746.plezy.secrets.KeychainSecretStoreTest")
}
