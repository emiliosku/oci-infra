#!/usr/bin/env bash
# One GitHub Actions runner per private repository, run by the ci user as a systemd user
# service (so it sits inside the ci slice's caps). Installed at /home/ci/bin/ci-runner.
#
#   ci-runner add <repo>      registration token on stdin
#   ci-runner remove <repo>   removal token on stdin
#   ci-runner status
#
# From the dev machine (the token is short-lived and never printed):
#   gh api -X POST repos/emiliosku/<repo>/actions/runners/registration-token --jq .token \
#     | ssh oci 'cd /tmp && sudo -u ci XDG_RUNTIME_DIR=/run/user/1002 /home/ci/bin/ci-runner add <repo>'
set -euo pipefail

VERSION=2.339.1
SHA256=e281e58381a03c67a5f4387b0323ac57c879e24872a46e14570b1ef0690f49d0   # actions-runner-linux-arm64
OWNER=emiliosku
# Never a public repository: anyone could open a pull request that runs code on this host.
PRIVATE_REPOS=(pokedex AhoyApp hub)

die() { echo "ci-runner: $*" >&2; exit 1; }
[[ $(id -un) == ci ]] || die "run as the ci user"
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export DOCKER_HOST=unix://$XDG_RUNTIME_DIR/docker.sock

need_repo() {
  local r
  for r in "${PRIVATE_REPOS[@]}"; do [[ $r == "${1:-}" ]] && return 0; done
  die "'${1:-}' is not one of the private repositories (${PRIVATE_REPOS[*]})"
}

# Jobs run on the host, not in a container: the Android SDK comes from the ci-android image.
ensure_android_sdk() {
  [[ -d ~/android-sdk/platforms ]] && return 0
  docker image inspect ci-android:17 >/dev/null 2>&1 || die "build ci-android:17 first (ci/README.md)"
  mkdir -p ~/android-sdk
  docker run --rm -v ~/android-sdk:/out ci-android:17 cp -a /opt/android-sdk/. /out/
}

cmd_add() {
  local repo=$1 dir=~/runners/$1 token tarball
  read -r token || die "no registration token on stdin"
  mkdir -p ~/runners ~/handoff ~/.cache/runner ~/.config/systemd/user
  ensure_android_sdk
  tarball=~/.cache/runner/actions-runner-linux-arm64-$VERSION.tar.gz
  [[ -f $tarball ]] || curl -fsSL -o "$tarball" \
    "https://github.com/actions/runner/releases/download/v$VERSION/actions-runner-linux-arm64-$VERSION.tar.gz"
  echo "$SHA256  $tarball" | sha256sum -c --quiet || { rm -f "$tarball"; die "checksum mismatch"; }

  if [[ ! -f $dir/.runner ]]; then
    rm -rf "$dir" && mkdir -p "$dir" && tar -xzf "$tarball" -C "$dir"
    (cd "$dir" && ./config.sh --unattended --url "https://github.com/$OWNER/$repo" --token "$token" \
      --name "oci-$repo" --labels oci --work _work --replace)
  fi

  # Read by the runner at start; every job sees these.
  cat > "$dir/.env" <<ENV
LANG=C.UTF-8
XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR
DOCKER_HOST=$DOCKER_HOST
ANDROID_HOME=$HOME/android-sdk
ANDROID_SDK_ROOT=$HOME/android-sdk
CI_HANDOFF_DIR=$HOME/handoff
ENV

  cat > ~/.config/systemd/user/runner-"$repo".service <<UNIT
[Unit]
Description=GitHub Actions runner for $OWNER/$repo
After=docker.service

[Service]
WorkingDirectory=$dir
ExecStart=$dir/run.sh
Restart=always
RestartSec=10
KillSignal=SIGTERM
TimeoutStopSec=5min

[Install]
WantedBy=default.target
UNIT
  systemctl --user daemon-reload
  systemctl --user enable --now runner-"$repo".service
  systemctl --user restart runner-"$repo".service   # picks up .env changes
  echo "ci-runner: oci-$repo running"
}

cmd_remove() {
  local repo=$1 dir=~/runners/$1 token
  read -r token || die "no removal token on stdin"
  systemctl --user disable --now runner-"$repo".service 2>/dev/null || true
  [[ -f $dir/config.sh ]] && (cd "$dir" && ./config.sh remove --token "$token")
  rm -rf "$dir" ~/.config/systemd/user/runner-"$repo".service
  systemctl --user daemon-reload
}

case ${1:-} in
  add) need_repo "${2:-}"; cmd_add "$2" ;;
  remove) need_repo "${2:-}"; cmd_remove "$2" ;;
  status) systemctl --user list-units 'runner-*' --all --no-pager ;;
  *) die "usage: ci-runner add|remove <repo> | status" ;;
esac
