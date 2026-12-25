# Keep StarVeil Android native bridge & services
-keep class app.starveil.starveil.** { *; }

# Keep media_kit / libmpv JNI callbacks & classes
-keep class com.alexmercerind.** { *; }
-keep class dev.dart.** { *; }

# Keep AndroidX WebKit & FileProvider
-keep class androidx.webkit.** { *; }
-keep class androidx.core.content.FileProvider { *; }

# Keep Flutter embedding & plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

-dontwarn java.lang.invoke.StringConcatFactory
-dontwarn org.slf4j.**
