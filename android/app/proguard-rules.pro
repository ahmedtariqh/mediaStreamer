# Preserve LibVLC classes, fields, and JNI callbacks invoked by libvlcjni.so
# (e.g., VLCObject.dispatchEventFromNative, AWindow.getVideoSurface / onNewVideoLayout,
# Media.createTrackFromNative, MediaPlayer, Dialog, RendererItem).
-keep class org.videolan.libvlc.** { *; }
-dontwarn org.videolan.libvlc.**

# Preserve youtubedl-android library and Jackson JSON mapper models
-keep class com.yausername.** { *; }
-dontwarn com.yausername.**
-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.fasterxml.jackson.**
