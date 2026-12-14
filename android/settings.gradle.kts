pluginManagement {
    val flutterSdkPath = run {
        val properties = java.util.Properties()
        val localProperties = file("local.properties")
        require(localProperties.exists()) {
            "No se encontró android/local.properties. Abre la carpeta raíz del proyecto desde Android Studio con el plugin Flutter instalado."
        }
        localProperties.inputStream().use { properties.load(it) }
        properties.getProperty("flutter.sdk")
            ?: error("La propiedad flutter.sdk no está configurada en android/local.properties")
    }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")
    repositories {
        // Use Google's GCS mirror first to avoid transient Maven Central HTTP 429s.
        // Resolve Kotlin and Android plugin artifacts from the Plugin Portal first.
        // Keep Google's Maven Central mirror ahead of the rate-limited canonical endpoint.
        gradlePluginPortal()
        google()
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
        }
        mavenCentral()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.1" apply false
}

include(":app")
