FROM alpine:3.23 AS backup-runner

# Lightweight runner image for qits-orchestrator's `backup` and `restore-test` processes
# (epic qits-6000, qits-6063). Runs on the data node via nodes-control to stream uncompressed
# PostgreSQL dumps into restic, snapshot /srv/<project>/<component>/<name> directories, run
# retention clean-up, and verify restored databases (using an ephemeral in-container PostgreSQL 18
# server) and bare git repositories.
#
# postgresql18 and postgresql18-client match the platform's PostgreSQL major version
# (qits-database-oci runs postgres:18.x); pg_dump refuses to dump a server of a newer major
# version, and postgresql18 supplies initdb/pg_ctl/postgres plus the postgres system user (70:70)
# for off-host restore-test without touching production Postgres.
# openssh-client provides ssh/sftp for transport-agnostic QITS_BACKUP_REPOSITORY backends, and
# coreutils provides GNU cp/stat/du flags without busybox differences.
RUN apk add --no-cache \
        bash \
        ca-certificates \
        coreutils \
        curl \
        git \
        jq \
        openssh-client \
        postgresql18 \
        postgresql18-client \
        restic \
    && git config --system --add safe.directory '*'

# Verification stage built by qits-release before pushing (check: [check] in release.yml).
# Confirms every required tool is present on PATH, runnable as postgres (70:70), and all
# PostgreSQL client/server tools match version 18.
FROM backup-runner AS check
USER postgres
RUN set -eu; \
    id postgres; \
    [ "$(id -u)" = "70" ] || { echo "backup-runner: expected postgres uid 70, got: $(id -u)" >&2; exit 1; }; \
    [ "$(id -g)" = "70" ] || { echo "backup-runner: expected postgres gid 70, got: $(id -g)" >&2; exit 1; }; \
    for cmd in restic pg_dump pg_restore psql initdb pg_ctl postgres git bash ssh sftp curl jq; do \
        command -v "$cmd" >/dev/null || { echo "backup-runner: $cmd is missing" >&2; exit 1; }; \
    done; \
    restic version; \
    git --version; \
    for pg in pg_dump pg_restore psql initdb pg_ctl postgres; do \
        ver="$("$pg" --version)"; \
        echo "$ver"; \
        case "$ver" in \
            *" 18."*) ;; \
            *) echo "backup-runner: expected PostgreSQL 18 tool for $pg, got: $ver" >&2; exit 1 ;; \
        esac; \
    done

# The image itself: a build that names no target gets the last stage.
FROM backup-runner
