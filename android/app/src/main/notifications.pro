# flutter_local_notifications 17 uses Gson to persist scheduled requests.
-keepattributes Signature,*Annotation*
-keep,allowobfuscation class com.google.gson.reflect.TypeToken
-keep,allowobfuscation class * extends com.google.gson.reflect.TypeToken
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }
