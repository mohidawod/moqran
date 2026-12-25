plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // المعرف البرمجي الداخلي للمشروع
    namespace = "com.dawood.moqran"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // ---- تفعيل ميزة تحلية الكود لدعم جافا 8 والمكتبات الحديثة ----
        isCoreLibraryDesugaringEnabled = true

        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // ---- 🛠️ الإصلاح هنا: تم توحيد المعرف ليتطابق تماماً مع الـ namespace ----
        // هذا يمنع تعليق شاشة الـ Splash ويحل مشكلة حظر النظام للتطبيق على الهواتف الحقيقية
        applicationId = "com.dawood.moqran"
        
        // ---- رفع الحد الأدنى ليتوافق مع مكتبات الصوت والإشعارات المتطورة ----
        minSdk = 24 
        
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

// ---- إضافة بلوك المكتبات الخارجية المطلوب لعمل الـ Desugaring ----
dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.3")
}