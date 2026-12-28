# The Truecaller plugin hands its answers over as JSON made from field names, so they must keep their names.
-keep class com.truecaller.android.sdk.** { *; }
-keep class com.truecallersdk.** { *; }

# The notifications plugin reads its own list with Gson, which needs these.
-keepattributes Signature
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
