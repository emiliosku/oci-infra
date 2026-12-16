#!/usr/bin/env bash
# Prepares this host for self-hosted GitHub Actions runners. Run once with sudo; safe to re-run.
#
# The runners belong to a separate `ci` user with its own rootless Docker daemon:
# builds can't see or touch the production containers (root Docker), can't read
# /home/ubuntu (mode 750), and everything they start is capped through the user's slice.
# Only private repositories may use these runners: on a public repo anyone could open a
# pull request that runs code here.
set -euo pipefail

CI_USER=${CI_USER:-ci}
CPU_QUOTA=${CPU_QUOTA:-300%}   # 3 of the 4 cores
MEM_HIGH=${MEM_HIGH:-9G}       # reclaim pressure starts here
MEM_MAX=${MEM_MAX:-10G}        # hard limit (production apps use ~5 GB of 23)

die() { echo "setup-host: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "run with sudo"

# Rootless Docker needs newuidmap/newgidmap and a user-mode network stack.
apt-get install -y --no-install-recommends uidmap slirp4netns >/dev/null

if ! id "$CI_USER" &>/dev/null; then
  useradd --create-home --shell /bin/bash --comment "GitHub Actions runners" "$CI_USER"
fi
for g in docker sudo adm; do
  if [[ " $(id -nG "$CI_USER") " == *" $g "* ]]; then
    die "$CI_USER must not be in group $g (it would reach root Docker or root)"
  fi
done
grep -q "^$CI_USER:" /etc/subuid || usermod --add-subuids 300000-365535 "$CI_USER"
grep -q "^$CI_USER:" /etc/subgid || usermod --add-subgids 300000-365535 "$CI_USER"
chmod 750 "/home/$CI_USER"
uid=$(id -u "$CI_USER")

# Ubuntu 24.04 blocks unprivileged user namespaces unless a binary's AppArmor profile allows
# them; this is the profile Docker documents for rootlesskit.
cat > /etc/apparmor.d/usr.bin.rootlesskit <<'EOF'
abi <abi/4.0>,
include <tunables/global>

"/usr/bin/rootlesskit" flags=(unconfined) {
  userns,

  include if exists <local/usr.bin.rootlesskit>
}
EOF
apparmor_parser -r /etc/apparmor.d/usr.bin.rootlesskit

# Caps for everything the ci user runs (runners, Gradle, its Docker daemon and containers).
mkdir -p "/etc/systemd/system/user-$uid.slice.d"
cat > "/etc/systemd/system/user-$uid.slice.d/50-ci-limits.conf" <<EOF
# Written by oci-infra ci/setup-host.sh: keep builds from starving the production apps.
[Slice]
CPUQuota=$CPU_QUOTA
MemoryHigh=$MEM_HIGH
MemoryMax=$MEM_MAX
MemorySwapMax=0
IOWeight=50
TasksMax=8192
EOF
systemctl daemon-reload

# Start the user's systemd instance at boot, so the runners and Docker run without a login.
loginctl enable-linger "$CI_USER"
for _ in $(seq 20); do [[ -S /run/user/$uid/bus ]] && break; sleep 0.5; done
[[ -S /run/user/$uid/bus ]] || die "user manager for $CI_USER did not start"

# $CI_USER can't read this checkout (/home/ubuntu is 750), so the next script goes in on stdin.
echo "setup-host: done. Next: sudo -u $CI_USER XDG_RUNTIME_DIR=/run/user/$uid bash -s < ci/setup-user.sh"
