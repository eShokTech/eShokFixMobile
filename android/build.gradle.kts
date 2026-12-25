allprojects {
    repositories {
        google()
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
        }
        mavenCentral()
    }
}

val newBuildDir = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    // Plugin subprojects (for example local_auth_android) resolve their own
    // buildscript classpaths. Put Google's Maven Central mirror first here too,
    // otherwise their internal Kotlin Gradle Plugin requests can still hit
    // repo.maven.apache.org directly and receive HTTP 429 throttling.
    project.buildscript.repositories.maven {
        url = uri("https://maven-central.storage-download.googleapis.com/maven2/")
    }
    val newSubprojectBuildDir = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
