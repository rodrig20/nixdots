# Android project flake with Android SDK, Gradle, Kotlin, ktlint, detekt
{
  description = "Android project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: builtins.listToAttrs (builtins.map (system: {
        name = system;
        value = f system;
      }) systems);
      pkgsFor = system: nixpkgs.legacyPackages.${system};
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          # Android SDK with common platforms/build-tools
          android-sdk = pkgs.androidsdk.withPackages (p: with p; [
            platform-tools
            build-tools-34
            build-tools-33
            platforms.android-34
            platforms.android-33
            platforms.android-32
            cmake
            ndk-26
            # Optional: older NDKs
            # ndk-25
            # ndk-23
          ]);
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              android-sdk
              # JDK (Gradle needs it)
              jdk21
              # Gradle (wrapper will download, but we can pin)
              gradle_8
              # Kotlin
              kotlin
              # Linting/formatting
              ktlint
              detekt
              # LSP
              kotlin-language-server
              # Optional: Android Studio CLI tools
              # android-studio (heavy, better to install separately)
              # Optional: Emulator (requires KVM)
              # emulator
              # system-images.android-34.google_apis.x86_64
              # Optional: Fastlane
              # fastlane
              # Optional: Firebase CLI
              # firebase-cli
            ];
            # Environment
            ANDROID_HOME = "${android-sdk}";
            ANDROID_SDK_ROOT = "${android-sdk}";
            PATH = "${android-sdk}/platform-tools:${android-sdk}/cmdline-tools/latest/bin:${PATH}";
            JAVA_HOME = "${pkgs.jdk21}";
            GRADLE_OPTS = "-Dorg.gradle.jvmargs=-Xmx4g -Dorg.gradle.daemon=true";
            shellHook = ''
              # Enable gradle/bash completion
              source <(gradle --completion 2>/dev/null) 2>/dev/null || true
              # Aliases
              alias gw='./gradlew'
              alias gwb='./gradlew build'
              alias gwc='./gradlew clean'
              alias gwi='./gradlew installDebug'
              alias gwt='./gradlew test'
              alias ktlint='ktlint --relative .'
              alias detekt='detekt --config .github/detekt.yml'
            '';
          };

          # Minimal: just CLI for CI
          cli = pkgs.mkShell {
            packages = with pkgs; [
              android-sdk
              jdk21
              gradle_8
              ktlint
              detekt
            ];
            ANDROID_HOME = "${android-sdk}";
            ANDROID_SDK_ROOT = "${android-sdk}";
          };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}