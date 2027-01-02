# qits/build-images/release-tools (qits-3377): ci-slot plus the qits-release-service binary at
# /usr/local/bin/qits-release-service. qits-release runs its tool steps in this image as user
# `build`, each as `exec qits-release-service <command>` (check-lockfile-origins,
# check-application-consistency, check-pact-parity, collect-reports, automation-publish, ...). The
# service names the image in its setting QITS_RELEASE_TOOLS_IMAGE.
#
# WHY THIS FILE IS AT THE ROOT, NOT IN release-tools/. The qits-release pin below is moved by
# qits-maintenance's bump train, and its scan reads Dockerfiles only at the repository root and
# directly in docker/. A pin in release-tools/Dockerfile would never be seen, so it would never be
# bumped.
#
# THE TWO PINS:
#
# - QITS_RELEASE_IMAGE: the released service image the binary is copied out of, by CalVer. ONE LINE,
#   ONE VERSION TOKEN, AND A MACHINE EDITS IT: qits-maintenance reads a literal
#   `ARG <NAME>=<image>:<tag>` default as a pin of qits/qits-release and bumps the tag when
#   qits-release releases. Keep the value literal. The registry host is the platform's public name,
#   registry.qits.$QITS_DOMAIN, which any build can pull on its own.
# - CI_SLOT_IMAGE: the ci-slot to build on. No default, on purpose: the release passes the ci-slot it
#   has just pushed (the same CalVer), so both images of one release carry the same tools, and QA
#   passes the newest released ci-slot. A default here would be one more pin, of this repository's
#   own image, that the bump train would try to move after every release of this repository.
#
# QITS_DOMAIN has no default either: the platform's domain is never written into a file. Every build
# passes it (`--opt build-arg:QITS_DOMAIN=...`, `docker build --build-arg QITS_DOMAIN=...`); a build
# without it names `registry.qits./...` and fails.
ARG QITS_DOMAIN
ARG QITS_RELEASE_IMAGE=registry.qits.${QITS_DOMAIN}/qits/qits-release:2027.102.112959
ARG CI_SLOT_IMAGE

# The service image: UBI minimal with one static Go binary (CGO_ENABLED=0) at
# /work/service (shared go-service archetype) or /work/qits-release-service (legacy),
# so it runs on ci-slot's Debian as it is.
FROM ${QITS_RELEASE_IMAGE} AS qits-release

FROM ${CI_SLOT_IMAGE} AS release-tools

# Root only for these three lines. /workspace is where qits-release mounts a request's fresh work
# volume, and docker gives a fresh volume the ownership of the image's directory. ci-slot makes it
# too; it is made here again so that QA, which builds on the newest RELEASED ci-slot, checks an image
# that has it even before a ci-slot with it is released.
#
# /builder is where the shared image builder of a node, a container of this image, makes its socket
# for others (qits-5760, qits-5342): a volume too, so it has to be build's in the image.
#
# Installed as 0:0 0755 so nobody but root may change the binary that steps run (in the service
# image the binary is owned by 1001, which is `build` here). Accepts both /work/service (shared
# go-service archetype) and /work/qits-release-service (legacy) so qits-release-service can migrate
# cleanly without breaking this build.
USER root
RUN install -d -o build -g build -m 0755 /workspace /builder
RUN --mount=type=bind,from=qits-release,source=/work,target=/tmp/qrel \
    set -eu; \
    if [ -f /tmp/qrel/service ] && [ -x /tmp/qrel/service ]; then src=/tmp/qrel/service; \
    elif [ -f /tmp/qrel/qits-release-service ] && [ -x /tmp/qrel/qits-release-service ]; then src=/tmp/qrel/qits-release-service; \
    else echo "qits-release binary not found in /work" >&2; exit 1; fi; \
    install -o 0 -g 0 -m 0755 "$src" /usr/local/bin/qits-release-service
USER 1001:1001

# THE CHECK, a target of its own, like ci-slot's: the release builds it before it pushes. It runs as
# `build`, the user a release step runs as. Nothing exports this stage.
#
# - bash and git: the step wrapper runs a step's script with bash when it is there, and the steps
#   work in git worktrees.
# - skopeo (ci-slot's): the preparer pushes each release image with it (qits-4259). The image is
#   built in its request's container with no credential and exported as an OCI image layout onto
#   the request's volume; the preparer pushes that layout with the push token. Without skopeo no
#   release image is pushed.
# - the binary runs and knows its commands: a command given an argument refuses with exit 2 and one
#   line on stderr, which touches nothing. Exit 2 with that line is the pass; any other result
#   (a missing binary, a loader error, a binary that does not know the command) fails.
# - /workspace and /builder are the build user's and writable; the binary is not.
FROM release-tools AS check
RUN set -eu; \
    for command in bash git skopeo qits-release-service; do \
        command -v "$command" >/dev/null || { echo "release-tools: $command is missing" >&2; exit 1; }; \
    done; \
    for command in check-lockfile-origins check-application-consistency check-pact-parity collect-reports automation-publish; do \
        status=0; \
        out="$(qits-release-service "$command" probe 2>&1)" || status=$?; \
        case "$status:$out" in \
            "2:qits-release: $command takes no arguments"*) ;; \
            *) echo "release-tools: qits-release-service $command answered $status: $out" >&2; exit 1 ;; \
        esac; \
    done; \
    for directory in /workspace /builder; do \
        [ "$(stat -c %U "$directory")" = build ] || { echo "release-tools: $directory is not build's" >&2; exit 1; }; \
        touch "$directory/.probe" && rm "$directory/.probe"; \
    done; \
    [ ! -w /usr/local/bin/qits-release-service ] || { echo "release-tools: build can write qits-release-service" >&2; exit 1; }; \
    echo "release-tools: bash, git, skopeo, qits-release-service and writable /workspace and /builder present"

# The image itself: a build that names no target gets the last stage.
FROM release-tools
