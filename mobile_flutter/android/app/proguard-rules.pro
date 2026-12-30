# R8 / ProGuard optimization rules for RowerRace Mobile.
# Flutter & Android plugins ship their own consumer ProGuard rules automatically.

# Preserve source file names and line numbers for deobfuscated Play Console stack traces.
-keepattributes SourceFile,LineNumberTable

# Strip verbose and debug Android logs in release builds.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
}

# Export merged R8 configuration (app + all plugins/AARs) for CI audit.
-printconfiguration ../../build/r8-merged-config.txt
