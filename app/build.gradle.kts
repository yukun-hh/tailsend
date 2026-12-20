plugins { id("com.android.application") }

android {
    namespace = "io.github.zyang2688.tailsend"
    compileSdk = 36
    defaultConfig {
        applicationId = "io.github.zyang2688.tailsend"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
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
