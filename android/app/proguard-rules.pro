-keep class ai.onnxruntime.** { *; }

# WorkManager 2.7 discovers InputMerger implementations by class name. Its
# class-only consumer rule loses the default constructor in R8 full mode.
-keep class * extends androidx.work.InputMerger {
    public <init>();
}

# ML Kit discovers these through manifest metadata and reflective construction.
# firebase-components 16.1.0 only keeps the classes, so R8 full mode otherwise
# removes their constructors and leaves PoseDetection without its components.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

# Commons Compress registers ZIP extra fields using Class.newInstance().
# YoutubeDL uses these while unpacking its runtime on first use. R8 must
# retain the concrete implementations and their reflective constructors.
-keep class * implements org.apache.commons.compress.archivers.zip.ZipExtraField {
    public <init>();
}

# Room 2.2.5 creates generated databases by reflection. Its bundled rule keeps
# the class but not its constructor in R8 full mode, crashing WorkManager's
# startup provider before Flutter launches. Keep the no-argument constructor.
-keep class * extends androidx.room.RoomDatabase {
    public <init>();
}
