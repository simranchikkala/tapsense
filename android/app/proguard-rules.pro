# ── TapSense release shrinking rules (android/app/proguard-rules.pro) ──

# Flutter
-keep class io.flutter.** { *; }

# Supabase / OkHttp
-dontwarn okhttp3.**
-dontwarn okio.**

# Firebase / FCM / Google Play services (includes ML Kit internals)
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }

# Flutter Blue Plus
-keep class com.lib.flutter_blue_plus.** { *; }

# App classes (MainActivity channels etc.)
-keep class com.tapsense.app.** { *; }

# Flutter references Play Core (deferred components) that TapSense doesn't use
-dontwarn com.google.android.play.core.**

# flutter_local_notifications (scheduled notifications use Gson)
-keep class com.google.gson.reflect.TypeToken
-keep class * extends com.google.gson.reflect.TypeToken
-keep public class * implements java.lang.reflect.Type

# mobile_scanner / ML Kit barcode / CameraX (loaded by reflection)
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class androidx.camera.** { *; }
-dontwarn com.google.mlkit.**

# Readable Crashlytics stack traces
-keepattributes SourceFile,LineNumberTable