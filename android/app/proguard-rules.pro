# Unity calls these Android bridge entrypoints by their Java/Kotlin names.
# Keep the names stable in release builds, otherwise AndroidJavaClass/CallStatic
# cannot resolve the bridge after R8 obfuscation.
-keep class com.erotouch.omao.UnityChannelHost { *; }

-keepclassmembers class com.erotouch.omao.MainActivity {
    public void onUnityMessage(java.lang.String);
}

-keepclassmembers class com.erotouch.omao.UnityPlayerHostActivity {
    public void onUnityMessage(java.lang.String);
    public void returnToFlutter();
    public void destroyUnityAndFinish();
}
