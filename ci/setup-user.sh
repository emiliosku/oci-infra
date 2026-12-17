#!/usr/bin/env bash
# Runs as the ci user (see setup-host.sh): its rootless Docker daemon and a weekly cleanup.
# Safe to re-run:  sudo -u ci XDG_RUNTIME_DIR=/run/user/$(id -u ci) bash -s < ci/setup-user.sh
set -euo pipefail

[[ $(id -un) == ci ]] || { echo "setup-user: run as the ci user" >&2; exit 1; }
cd ~
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
sock=$XDG_RUNTIME_DIR/docker.sock

mkdir -p ~/.config/docker ~/.config/systemd/user ~/handoff
cat > ~/.config/docker/daemon.json <<'JSON'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON

if [[ ! -f ~/.config/systemd/user/docker.service ]]; then
  dockerd-rootless-setuptool.sh install
fi
systemctl --user daemon-reload
systemctl --user enable --now docker.service
systemctl --user restart docker.service   # pick up daemon.json changes

# Every shell and job of this user talks to its own daemon, never to /var/run/docker.sock.
if ! grep -q 'DOCKER_HOST=' ~/.profile 2>/dev/null; then
  printf '\nexport XDG_RUNTIME_DIR=/run/user/%s\nexport DOCKER_HOST=unix://%s\n' "$(id -u)" "$sock" >> ~/.profile
fi

# Daily: drop handoff folders (files jobs pass to each other) older than 3 days, and images,
# build cache and stopped containers unused for a week.
cat > ~/.config/systemd/user/ci-cleanup.service <<UNIT
[Unit]
Description=Prune the ci user's handoff folders, Docker images and build cache

[Service]
Type=oneshot
Environment=DOCKER_HOST=unix://$sock
ExecStart=/usr/bin/docker system prune --all --force --filter until=168h
ExecStart=/usr/bin/docker builder prune --all --force --filter until=168h
ExecStart=/usr/bin/find %h/handoff -mindepth 1 -maxdepth 1 -mtime +3 -exec rm -rf {} +
UNIT
cat > ~/.config/systemd/user/ci-cleanup.timer <<'UNIT'
[Unit]
Description=Daily cleanup of the ci user's handoff folders and Docker data

[Timer]
OnCalendar=*-*-* 04:30
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl --user daemon-reload
systemctl --user enable --now ci-cleanup.timer

DOCKER_HOST=unix://$sock docker info --format 'setup-user: rootless={{.SecurityOptions}} driver={{.Driver}} cgroup={{.CgroupVersion}}'
