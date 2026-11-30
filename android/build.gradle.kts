allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Paksa semua plugin & dependensi AndroidX kompatibel dengan Android SDK 35
    afterEvaluate {
        extensions.findByName("android")?.let { ext ->
            try {
                val setCompileSdk = ext.javaClass.methods.firstOrNull {
                    it.name == "setCompileSdk" && it.parameterTypes.size == 1 &&
                        (it.parameterTypes[0] == Int::class.javaPrimitiveType ||
                            it.parameterTypes[0] == Int::class.javaObjectType)
                }
                setCompileSdk?.invoke(ext, 35)
            } catch (_: Exception) {}
        }
    }

    configurations.all {
        resolutionStrategy {
            force(
                "androidx.core:core:1.15.0",
                "androidx.core:core-ktx:1.15.0",
                "androidx.activity:activity:1.9.3",
                "androidx.activity:activity-ktx:1.9.3",
                "androidx.browser:browser:1.8.0"
            )
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
