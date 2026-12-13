#!/bin/bash
# Build cmd/tasks/commands.go into $GO_CLI_BIN.
# With --restart (used by the supervisor watcher), restart every program that is not
# STOPPED, so programs with autostart=false stay stopped.

cd "$GOPATH/src/$APP_NAME" || exit 1

echo "[go-cli: building cmd/tasks/commands.go]"
if ! go build -o "${GO_CLI_BIN}.tmp" cmd/tasks/commands.go; then
	echo "[go-cli: build FAILED, programs keep running the previous binary]"
	rm -f "${GO_CLI_BIN}.tmp"
	exit 1
fi
mv "${GO_CLI_BIN}.tmp" "$GO_CLI_BIN"
echo "[go-cli: build OK]"

if [ "$1" = "--restart" ]; then
	ctl="supervisorctl -c /etc/supervisor/supervisord.conf"
	programs=$($ctl status | awk '$1 != "watcher" && $1 != "docker-logs" && $2 != "STOPPED" {print $1}')
	if [ -n "$programs" ]; then
		echo "[go-cli: restarting $(echo $programs)]"
		$ctl restart $programs
	fi
fi
