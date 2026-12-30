import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val defines = (findProperty("dart-defines") as String?).orEmpty()
    .split(",").filter { it.isNotEmpty() }
    .map { String(Base64.getDecoder().decode(it)) }

// Le lecteur audio passe par Android : il lui faut les mêmes règles qu'à Dart.
// http:// n'est permis qu'en développement, sans adresse https:// donnée.
val authority = defines.firstOrNull { it.startsWith("SERVER_CA=") }?.substringAfter("=").orEmpty()
val plainServer = defines.none { it.startsWith("API_URL=https://") }
val networkRules = layout.buildDirectory.dir("generated/network/res").get().asFile
networkRules.deleteRecursively()
networkRules.resolve("xml").mkdirs()
if (authority.isNotEmpty()) {
    networkRules.resolve("raw").mkdirs()
    networkRules.resolve("raw/server_ca.pem").writeBytes(Base64.getDecoder().decode(authority))
}
networkRules.resolve("xml/network_security.xml").writeText(
    """<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="$plainServer">
        <trust-anchors>
            <certificates src="${if (authority.isEmpty()) "system" else "@raw/server_ca"}"/>
        </trust-anchors>
    </base-config>
</network-security-config>
""",
)

android {
    namespace = "cd.enaa.authentic_sounds"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "cd.enaa.authentic_sounds"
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
        manifestPlaceholders["plainServer"] = plainServer.toString()
    }

    sourceSets["main"].res.srcDir(networkRules)

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // Certaines icônes sont demandées par leur nom : Android les croirait
            // inutiles et les retirerait.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    // Bibliothèques compressées : deux fois moins à télécharger pour les membres.
    packaging { jniLibs { useLegacyPackaging = true } }

    lint { checkReleaseBuilds = false }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
