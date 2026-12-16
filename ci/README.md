# Build runners (`ci/`)

GitHub Actions jobs of the **private** repositories run on this host instead of GitHub's runners,
so they use neither Actions minutes nor Actions storage. Public repositories never use these
runners: on a public repo anyone can open a pull request that runs code here.

| Piece | Where | What it does |
|---|---|---|
| `ci` user (uid 1002) | host | owns the runners; in no other group, can't read `/home/ubuntu` (mode 750) |
| rootless Docker | `ci`'s systemd user service | jobs build and run containers here; can't see or touch production (root Docker) |
| caps | `/etc/systemd/system/user-1002.slice.d/50-ci-limits.conf` | 3 of 4 cores, 9 GB soft / 10 GB hard memory, no swap, low disk priority |
| `ci-cleanup.timer` | `ci`'s user timer, Sundays 04:30 | prunes `ci`'s images and build cache unused for a week |
| `images/android` | `ci`'s Docker, tag `ci-android:17` | JDK 17 + Android SDK (platform 36, build-tools 36.1.0) for Android and JVM jobs |

## Setup (once; both scripts are safe to re-run)

```sh
ssh oci 'sudo bash -s' < ci/setup-host.sh
ssh oci 'cd /tmp && sudo -u ci XDG_RUNTIME_DIR=/run/user/1002 bash -s' < ci/setup-user.sh
```

Build the Android image as `ci` (copy the Dockerfile into `/home/ci/images/android/` first):

```sh
sudo -u ci env XDG_RUNTIME_DIR=/run/user/1002 DOCKER_HOST=unix:///run/user/1002/docker.sock \
  docker build -t ci-android:17 /home/ci/images/android
```

Commands for the `ci` user always need `XDG_RUNTIME_DIR=/run/user/1002` and
`DOCKER_HOST=unix:///run/user/1002/docker.sock`; without them `docker` points at the root daemon
and is refused.

## Building Android on arm64

- **AGP 9.5+** (Gradle 9.6+): earlier AGP has no linux_arm64 `aapt2` on Maven.
- **Robolectric 4.18+** in *every* module: older versions' native runtime (SQLite, graphics for
  screenshot tests) has no linux aarch64 library ("The Robolectric native runtime is not
  supported on Linux (aarch64)") and their Conscrypt has none either.
- **Command-line tools 14742923** (pinned): from 16111833 on, `sdkmanager` wraps a native
  x86-only `android` binary.
- The SDK's own native tools (platform-tools, build-tools binaries) are x86-only; Gradle builds
  don't use them.
- Screenshots recorded here differ from x86 ones by anti-aliasing only (under 2% of pixels, at
  most 3/255). Record reference screenshots on the same architecture as CI if they're ever
  committed.

Measured on 2026-12-16 (pokedex `testDebugUnitTest :app:assembleDebug`, 541 tests): 11 min with an
empty Gradle cache (downloads included), 2 min 19 s re-run; production health stayed at ~40 ms.

## Not done yet

Registering the runners and switching the workflows to them. Jobs must not use `upload-artifact`
(it still stores on GitHub): they pass files on disk and publish reports to the hub.
