# ML Kit creates these registrars by name with a no-arg constructor at startup.
# firebase-components 16.1.0 keeps the classes but R8 can strip their constructors.
-keep class com.google.mlkit.** implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
