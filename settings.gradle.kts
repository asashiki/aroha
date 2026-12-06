pluginManagement {
    includeBuild("gradle/build-logic")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    // Provisions the JDK 27 toolchain (shared, dev) if the host lacks it.
    id("org.gradle.toolchains.foojay-resolver-convention") version "1.0.0"
}

// mpv-build's mpv-android library (libmpv, FFmpeg and the JNI glue with its Kotlin API, one AAR), pinned in
// mpv-build.lock.json: its key is the version :mpv-android depends on, and its sha256 the one Gradle's dependency
// verification checks (gradle/verification-metadata.xml, which tools/set_native_revision.sh writes with the lock).
// Gradle fetches it from the GitHub release through an Ivy repository: no metadata, no authentication. The repository
// is the AAR's own release (the publish run's that built it) when the lock names one, else the android group's.
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "aroha"

val appVersion = providers.fileContents(layout.rootDirectory.file("version.xcconfig")).asText.get().lineSequence()
    .mapNotNull { Regex("""^(\w+)\s*=\s*(\S+)$""").matchEntire(it.trim())?.destructured?.let { (key, value) -> key to value } }
    .toMap()
val marketingVersion = checkNotNull(appVersion["MARKETING_VERSION"]) { "version.xcconfig: no MARKETING_VERSION" }
val buildNumber = checkNotNull(appVersion["CURRENT_PROJECT_VERSION"]) { "version.xcconfig: no CURRENT_PROJECT_VERSION" }

// The shared BuildFlavor constant's name; the macOS app takes its own from apple/project.yml's PLEZY_APPLE_FLAVOR.
val flavor = providers.gradleProperty("plezy.flavor").orElse(providers.environmentVariable("PLEZY_FLAVOR"))
    .getOrElse("sideloaded")
check(flavor in setOf("store", "amazon", "sideloaded")) { "plezy.flavor must be store, amazon or sideloaded, not '$flavor'" }

gradle.beforeProject {
    extensions.extraProperties["plezy.version"] = marketingVersion
    extensions.extraProperties["plezy.build"] = buildNumber.toInt()
    extensions.extraProperties["plezy.flavor"] = flavor.uppercase()
}

include(":shared", ":dev")
