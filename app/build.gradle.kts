import java.util.Properties

plugins { id("com.android.application") }

// 版本号在仓库根目录的 version.properties
val version = Properties().apply { rootProject.file("version.properties").inputStream().use { load(it) } }

android {
    namespace = "io.github.zyang2688.tailsend"
    compileSdk = 36
    defaultConfig {
        applicationId = "io.github.zyang2688.tailsend"
        minSdk = 29
        targetSdk = 36
        versionCode = version.getProperty("code").toInt()
        versionName = version.getProperty("name") + "." + version.getProperty("code") // 显示成 0.1.7：每次发布都看得出变了
        ndk { abiFilters += "arm64-v8a" }
    }
    buildTypes {
        release { isMinifyEnabled = false }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation(files("libs/core.aar")) // 由 core/ 编译出来，见 build.sh
}

// 本机才有的额外功能放在仓库根目录的 local/（不进仓库，见 Extra.kt）：有就编进来
rootProject.file("local/app.gradle").takeIf { it.exists() }?.let { apply(from = it) }
