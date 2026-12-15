#!/bin/bash
# Dev entrypoint for go-cli: export the same env as the go-api container (see
# servers/go-global/scripts/build.sh), build cmd/tasks/commands.go once, then hand
# over to supervisord. Supervisor programs inherit this env.

set -e

cd "$GOPATH/src/$APP_NAME"

if [ -f "/env_files/global.env" ] && [ -f "/env_files/app.env" ]
then
	echo "[go-cli: EXPORT ENV GLOBAL TO CONTAINER]"
	export $(cat /env_files/global.env | sed 's/#.*//g' | xargs)
	export $(cat /env_files/app.env | sed 's/#.*//g' | xargs)
fi

if [ ! -d vendor ]; then
	echo "[go-cli: go mod download for $APP_NAME]"
	go mod download
fi

# one log file per program, created up front so the docker-logs forwarder (tail -F
# with a glob) also follows programs that are not started yet (autostart=false)
mkdir -p /var/log/go-cli /var/log/supervisor
for name in watcher $(grep -ho '^\[program:[^]]*' /etc/supervisor/conf.d/*.conf 2>/dev/null | cut -d: -f2); do
	touch "/var/log/go-cli/$name.log"
done

# a failed build must not stop the container: the watcher rebuilds and restarts the
# programs as soon as the code compiles again
/go/_tools/rebuild.sh || echo "[go-cli: WARNING initial build failed, waiting for a fix]"

exec supervisord -n -c /etc/supervisor/supervisord.conf
