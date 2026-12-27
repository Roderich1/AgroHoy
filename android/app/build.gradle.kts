import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release credentials are never loaded unless a source is explicitly selected.
val signingSource = providers.environmentVariable("AGROHOY_SIGNING_SOURCE").orNull
val signingFields = mapOf(
    "storeFile" to "AGROHOY_SIGNING_STORE_FILE",
    "storePassword" to "AGROHOY_SIGNING_STORE_PASSWORD",
    "keyAlias" to "AGROHOY_SIGNING_KEY_ALIAS",
    "keyPassword" to "AGROHOY_SIGNING_KEY_PASSWORD",
)
val signingValues = runCatching {
    when (signingSource) {
        "env" -> signingFields.mapValues { (_, variable) ->
            providers.environmentVariable(variable).orNull
        }
        "file" -> {
            val properties = Properties()
            rootProject.file("key.properties").inputStream().use { properties.load(it) }
            signingFields.mapValues { (property, _) -> properties.getProperty(property) }
        }
        else -> emptyMap()
    }
}
val signingProperties = signingValues.getOrNull().orEmpty()
val missingSigningFields = signingFields.keys.filter { signingProperties[it].isNullOrBlank() }
val releaseStoreFile = signingProperties["storeFile"]?.let { path ->
    runCatching { rootProject.file(path) }.getOrNull()
}
val releaseSigningError = when {
    signingSource !in setOf("env", "file") ->
        "Select AGROHOY_SIGNING_SOURCE=env or file before building a release."
    signingValues.isFailure -> "Unable to read the selected release signing source."
    missingSigningFields.isNotEmpty() -> "Signing fields are missing: ${missingSigningFields.joinToString()}."
    signingProperties["keyAlias"].equals("androiddebugkey", ignoreCase = true) ||
        releaseStoreFile?.name.equals("debug.keystore", ignoreCase = true) ->
        "Debug signing is not permitted for a release."
    releaseStoreFile?.let { it.isFile && it.canRead() } != true ->
        "The selected release keystore must be a readable file."
    else -> null
}

val verifyReleaseSigning = tasks.register("verifyReleaseSigning") {
    group = "verification"
    description = "Checks that private Android release signing was configured explicitly."
    val diagnostic = releaseSigningError
    doLast {
        if (diagnostic != null) throw GradleException(diagnostic)
    }
}

// This project has a single (unflavored) release variant. Guard both normal
// Flutter entry points and their direct Android packaging tasks.
val releaseSigningTasks = setOf(
    "preReleaseBuild", "assembleRelease", "bundleRelease", "packageRelease",
    "packageReleaseBundle", "signReleaseBundle", "validateSigningRelease",
)
tasks.configureEach {
    if (name in releaseSigningTasks) dependsOn(verifyReleaseSigning)
}

android {
    namespace = "dev.agrohoy.agrohoy"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.agrohoy.agrohoy"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningError == null) {
            create("release") {
                keyAlias = signingProperties.getValue("keyAlias")
                keyPassword = signingProperties.getValue("keyPassword")
                storeFile = releaseStoreFile
                storePassword = signingProperties.getValue("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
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
    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0-beta1")
}
