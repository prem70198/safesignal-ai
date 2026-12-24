# SafeSignal Android Release ProGuard / R8 Keep Rules
-keep class com.safesignal.mobile_app.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class org.tensorflow.lite.** { *; }
-keep class org.tensorflow.tflite_flutter.** { *; }
-keep class com.jmx.flutter_blue_plus.** { *; }
-keep class androidx.work.** { *; }
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class * extends androidx.room.RoomDatabase
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-dontwarn org.tensorflow.lite.**
