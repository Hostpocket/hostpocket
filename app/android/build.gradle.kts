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
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Force every module (incl. plugin subprojects like :jni from flutter_pty)
// onto the intact NDK. The default 28.2 download corrupts repeatedly.
subprojects {
    fun pinNdk() {
        (extensions.findByName("android") as? com.android.build.gradle.BaseExtension)
            ?.ndkVersion = "28.0.12674087"
    }
    // evaluationDependsOn(":app") means some modules are already evaluated
    // by the time this block runs — handle both cases.
    if (state.executed) pinNdk() else afterEvaluate { pinNdk() }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
