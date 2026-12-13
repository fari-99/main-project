# go-cli: runs the go-api task commands (cmd/tasks/commands.go <command>).
#
#   dev  : one container for every command. supervisord runs each program in
#          supervisor/conf.d/, the app source is mounted, and the watcher program
#          rebuilds the binary and restarts the running programs on .go changes.
#          build context: servers/go-cli-global (see docker-compose.yml, service go-cli)
#
#   prod : one command = one container. The build context is the app repo, the
#          command is the container CMD:
#            docker build -f servers/go-cli-global/Dockerfile --target prod \
#              -t go-cli workspace/go-api
#            docker run --env-file prod.env go-cli handler-file-management-event
#
# The builder and runtime must share a Debian release: go-api links sqlite (cgo),
# so the binary needs the same glibc it was built against.
ARG GO_VERSION=1.27
ARG DEBIAN_RELEASE=trixie

# BASE
FROM golang:${GO_VERSION}-${DEBIAN_RELEASE} AS base

ARG APP_NAME
ENV APP_NAME=$APP_NAME

# ffmpeg/ffprobe: go-api media_transcode (modules/file_managements/media.go) converts uploaded
# audio/video into seekable .m4a/.mp4. Used by handler-file-management-event.
RUN apt-get update -y && \
    apt-get install -y --no-install-recommends bash git make ffmpeg && \
    rm -rf /var/lib/apt/lists/*

WORKDIR $GOPATH/src/$APP_NAME

# DEV
FROM base AS dev

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends supervisor && \
    rm -rf /var/lib/apt/lists/*

# file watcher, used by the supervisor "watcher" program
RUN go install github.com/cespare/reflex@latest

# compiled cmd/tasks/commands.go, every supervisor program runs this binary
ENV GO_CLI_BIN=/usr/local/bin/go-cli

# supervisor web UI login (dev only), docker-compose overrides these from .env
ENV SUPERVISOR_WEB_USER=admin
ENV SUPERVISOR_WEB_PASSWORD=admin
EXPOSE 9001

COPY scripts/ /go/_tools/
COPY supervisor/supervisord.conf /etc/supervisor/supervisord.conf
# defaults only: docker-compose mounts servers/go-cli-global/supervisor/conf.d over this
COPY supervisor/conf.d/ /etc/supervisor/conf.d/
RUN chmod +x /go/_tools/*.sh

ENTRYPOINT ["/go/_tools/entrypoint.sh"]

# PROD BUILDER (context = app repo)
FROM base AS builder

COPY . .
# vendor/ is used automatically when present
RUN CGO_ENABLED=1 go build -trimpath -ldflags="-s -w" -o /out/go-cli cmd/tasks/commands.go

# PROD (one command = one container)
FROM debian:${DEBIAN_RELEASE}-slim AS prod

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends ca-certificates tzdata ffmpeg && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=builder /out/go-cli /app/go-cli

# config comes from the container env (env_file / environment), not from a .env file.
# give the command as CMD: `docker run go-cli handler-file-management-event`
ENTRYPOINT ["/app/go-cli"]
CMD ["--help"]
