plugins {
    id("com.android.application")
}

android {
    namespace = "bchmtp.push"
    compileSdk = 36

    defaultConfig {
        applicationId = "bchmtp.push"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0"
    }
}

dependencies {
    // Garmin's library for talking to a watch through Garmin Connect. It is
    // under Garmin's Connect IQ SDK licence, not this project's.
    implementation("com.garmin.connectiq:ciq-companion-app-sdk:2.4.0@aar")

    testImplementation("junit:junit:4.13.2")
    // On the phone org.json is part of Android; the unit tests run without it.
    testImplementation("org.json:json:20261213")
}
