import co.touchlab.skie.configuration.SuppressSkieWarning
import co.touchlab.skie.plugin.configuration.SkieExtension
import org.jetbrains.kotlin.gradle.plugin.mpp.NativeBuildType

// Test-only code no release build links: the development session (DevSession.kt, `--dev`), linked into the macOS
// Debug configuration's PlezyKit only.
plugins {
    alias(libs.plugins.kotlin.multiplatform)
}

// SKIE, as :shared applies it for Release's PlezyKit, for Debug's below.
apply(plugin = libs.plugins.skie.get().pluginId)
extensions.configure<SkieExtension> {
    // As in :shared: no bundled Swift, so the compile's cache key holds no absolute path.
    swiftBundling { enabled.set(false) }
    features {
        // As in :shared: Ktor's HttpStatusCode.description reaches Swift as description_, which Swift never reads.
        group("io.ktor.http.HttpStatusCode") { SuppressSkieWarning.NameCollision(true) }
    }
}

kotlin {
    jvmToolchain(27)

    // The macOS Debug configuration's PlezyKit (one umbrella framework): :shared exported with the development
    // session, built by the Xcode script phase (`:dev:embedAndSignAppleFrameworkForXcode`).
    listOf(macosArm64(), macosX64()).forEach { target ->
        target.binaries.framework(listOf(NativeBuildType.DEBUG)) {
            baseName = "PlezyKit"
            isStatic = true
            // Explicit, or Kotlin/Native warns on every link that it cannot infer one.
            binaryOption("bundleId", "win.aroha.player.PlezyKit")
            export(project(":shared"))
        }
    }

    sourceSets {
        commonMain.dependencies {
            api(project(":shared"))
            implementation(libs.kotlinx.coroutines.core)
            implementation(libs.ktor.client.mock)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
        }
    }
}
