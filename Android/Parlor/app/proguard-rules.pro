
# JNI: native symbols are bound by class and method NAME (RegisterNatives is not used), and the
# native side calls back into Kotlin by name (audio sink, achievement/netplay events).
-keepclasseswithmembernames,includedescriptorclasses class * { native <methods>; }
-keep class com.blainemiller.parlor.Native { *; }
-keep class com.blainemiller.parlor.Emulator { *; }
# Keep stack traces readable in Play's crash reports (upload mapping.txt with the AAB).
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
# Flash: the one object the sealed page can call (flash/FlashActivity.Bridge).
-keepclassmembers class com.blainemiller.parlor.flash.FlashActivity$Bridge { @android.webkit.JavascriptInterface <methods>; }
