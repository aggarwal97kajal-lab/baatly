# The Truecaller plugin hands its answers over as JSON made from field names, so they must keep their names.
-keep class com.truecaller.android.sdk.** { *; }
-keep class com.truecallersdk.** { *; }
