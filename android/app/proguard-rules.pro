# Keep ExoPlayer / Media3 & audio_service classes used via reflection
-keep class com.ryanheise.audioservice.** { *; }
-keep class com.ryanheise.just_audio.** { *; }
-dontwarn androidx.media3.**
