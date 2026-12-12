# LexiNote (知萤) · Android

[简体中文](./README.md) · **English**

The Android phone codebase for LexiNote, built with Kotlin and Jetpack Compose, offering Markdown notes, bidirectional links, knowledge graph, mind maps, whiteboards, version history, and local vault management.

This is the `Android` branch; the Android Studio project resides at the repository root. For other platforms, see [HarmonyOS](https://github.com/peryixing-lab/LexiNote/tree/HarmonyOS) ([README](https://github.com/peryixing-lab/LexiNote/blob/HarmonyOS/README.en.md)), [Windows](https://github.com/peryixing-lab/LexiNote/tree/Windows) ([README](https://github.com/peryixing-lab/LexiNote/blob/Windows/README.en.md)), and [macOS](https://github.com/peryixing-lab/LexiNote/tree/macOS) ([README](https://github.com/peryixing-lab/LexiNote/blob/macOS/README.en.md)), and for shared plugins and documentation see [main](https://github.com/peryixing-lab/LexiNote/tree/main) ([README](https://github.com/peryixing-lab/LexiNote/blob/main/README.en.md)).

## Build and Test

```sh
git clone --branch Android --single-branch https://github.com/peryixing-lab/LexiNote.git
cd LexiNote
./gradlew testDebugUnitTest assembleDebug
```

Install the required Android SDK via Android Studio and configure the SDK path in your local `local.properties`. The project targets `compileSdk` / `targetSdk` 37 and `minSdk` 24; the Gradle Wrapper uses a Java 25 toolchain. Output APKs are generated in `app/build/outputs/apk/debug/`.

For porting notes and existing verification records, see [Android Port Notes](docs/android-port-notes.md).

## Contributing and License

Please target the `Android` branch for PRs on this platform, describing your changes, test environment, and verification results, and attach screenshots for UI changes. Do not commit personal notes, signing keys, local SDK paths, or build artifacts.

Licensed under [GNU GPL v3.0](LICENSE); see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party notices.
