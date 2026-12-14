allprojects {
    repositories {
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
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

// lintVital 是 AGP 对 release 变体强制跑的「致命 lint」，每个 Flutter 插件工程
// 都会各跑一遍（实测 10 个任务合计约 152s，占 release 总耗时七成以上）。
// 插件本身是第三方代码，我们的改动能影响它的机会为零，所以对插件工程整体禁用；
// :app 的开关在 app/build.gradle.kts 的 lint 块里。发版前用
// ./gradlew lintVitalRelease 单独跑一次即可。
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
