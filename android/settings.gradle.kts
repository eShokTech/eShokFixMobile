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
        // Resolve Maven Central artifacts through Google's mirror before the
        // Plugin Portal's Maven Central proxy, which can return HTTP 429.
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
        }
        google()
        gradlePluginPortal()
        mavenCentral()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
