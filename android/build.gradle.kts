allprojects {
    repositories {
        google()
        mavenCentral()
        // JitPack se usa solo para la biblioteca de USB; nada más puede venir de ahí.
        maven("https://jitpack.io") { content { includeGroup("com.github.mik3y") } }
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    project.layout.buildDirectory.value(newBuildDir.dir(project.name))
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
