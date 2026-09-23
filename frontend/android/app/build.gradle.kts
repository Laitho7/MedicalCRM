import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningRequested = gradle.startParameter.taskNames.any {
    it.contains("release", ignoreCase = true)
}

val releaseKeyPropertiesFile = rootProject.file("key.properties")
val releaseKeyProperties = Properties()
if (releaseSigningRequested) {
    if (!releaseKeyPropertiesFile.isFile) {
        throw GradleException(
            "Release signing requires frontend/android/key.properties. " +
                "Create it from the local protected signing configuration."
        )
    }
    releaseKeyPropertiesFile.inputStream().use { releaseKeyProperties.load(it) }

    val requiredReleaseSigningProperties = listOf(
        "storePassword",
        "keyPassword",
        "keyAlias",
        "storeFile",
    )
    val missingReleaseSigningProperties = requiredReleaseSigningProperties.filter {
        releaseKeyProperties.getProperty(it).isNullOrBlank()
    }
    if (missingReleaseSigningProperties.isNotEmpty()) {
        throw GradleException(
            "key.properties is missing required release signing entries: " +
                missingReleaseSigningProperties.joinToString(", ")
        )
    }
}

android {
    namespace = "com.phiplus.crm"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.phiplus.crm"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            if (releaseSigningRequested) {
                signingConfig = signingConfigs.create("release") {
                    storeFile = file(releaseKeyProperties.getProperty("storeFile"))
                    storePassword = releaseKeyProperties.getProperty("storePassword")
                    keyAlias = releaseKeyProperties.getProperty("keyAlias")
                    keyPassword = releaseKeyProperties.getProperty("keyPassword")
                }
            }
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
