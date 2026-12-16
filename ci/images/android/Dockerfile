# Build image for Android + JVM jobs on the arm64 runners (ci user's rootless Docker).
# Android needs AGP >= 9.5 (linux_arm64 aapt2 from Maven) and Robolectric >= 4.18
# (linux aarch64 native graphics); the SDK's own native tools are x86-only and unused.
FROM eclipse-temurin:17-jdk-noble

# Pinned: from 16111833 on, sdkmanager is a wrapper around a native x86-only `android`
# binary ("Exec format error" on arm64). 14742923 is the last pure-Java release.
ARG CMDLINE_TOOLS=14742923
ENV ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    PATH=/opt/android-sdk/cmdline-tools/latest/bin:$PATH

RUN apt-get update \
 && apt-get install -y --no-install-recommends git unzip curl ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL -o /tmp/tools.zip \
      "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS}_latest.zip" \
 && mkdir -p "$ANDROID_HOME/cmdline-tools" \
 && unzip -q /tmp/tools.zip -d "$ANDROID_HOME/cmdline-tools" \
 && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
 && rm /tmp/tools.zip \
 && yes | sdkmanager --licenses >/dev/null \
 && sdkmanager --install "platforms;android-36" "build-tools;36.1.0" >/dev/null \
 && chmod -R a+rwX "$ANDROID_HOME"
