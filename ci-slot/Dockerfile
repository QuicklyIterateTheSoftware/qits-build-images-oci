# THE ONE CI IMAGE (epic qits-1481, "CI in a slot"). A CI run is one lease and one container, and
# this is that container: qits-ci-daemon is its entrypoint (fetched at lease start, not baked in) and
# every step of the run executes here, one after another, in a worktree under /work. So this image
# is the UNION of the step images it replaces — maven-base, node-base, node-browser-base,
# userflows-base and vhs-base — and every tool a recipe or a `release.yml` step calls must be in it.
# A step's `image:` is ignored once CI runs in a slot, so vhs-base's vhs/ttyd/ffmpeg stack (epic
# qits-881) has to live here too, not only in vhs-base, for the `cli-tapes` QA step to have anything
# to run against. `check-tools.sh` beside this file is that list, and the `check` stage at the
# bottom runs it in the release, so a missing tool fails the release rather than somebody's build a
# day later.
#
# NO DOCKER CLI AND NO BUILDX, by design: steps build images through the platform buildkitd with
# `buildctl` and `$BUILDKIT_HOST`, and `docker: true` is a CONFIG_ERROR once CI runs in a slot.
# check-tools.sh asserts the absence too.
#
# Debian bookworm-slim, not Alpine: Playwright's Chromium needs glibc, and bookworm is what
# node-browser-base (the screenshot renderer) is built on. It is also what lets vhs (qits-881) reuse
# that same Chromium through a PATH symlink — see below — rather than installing or downloading a
# second one.
#
# The FROM tags are LITERALS, for ci-base's reason: the SBOM generator refuses an ARG in a FROM.
# Upstream images come in as pulls, which ride the platform's registry mirror like every other
# Dockerfile in this repository.

# The NDK and build-tools versions are read by two stages: the `android` stage installs them and
# the ci-slot stage points ANDROID_NDK_HOME and PATH (apksigner, zipalign) at them. Declared once,
# here, and redeclared bare in each stage.
ARG ANDROID_NDK_VERSION=30.0.16248370
ARG ANDROID_BUILD_TOOLS_VERSION=37.0.0

# buildctl out of the SAME pinned image the platform's buildkitd runs — see ci-base/Dockerfile.
# Statically linked, so it runs on glibc as it does on musl.
FROM moby/buildkit:v0.33.0 AS buildkit

# Rootless BuildKit (qits-3959): a release request builds its images in its own container, under its
# own memory, instead of queueing for the node's shared builder. The same version as buildctl above.
FROM moby/buildkit:v0.33.0-rootless AS buildkit-rootless

# Temurin JDK 25 and Maven 3.9: maven-base's `maven:3.9-eclipse-temurin-25`, the glibc variant of
# the same tag, copied rather than apt-installed (bookworm's maven is 3.8, and it has no JDK 25).
FROM maven:3.9-eclipse-temurin-25 AS maven

# Go 1.27 (epic qits-3101, qits-3103, qits-3163): the official toolchain image, a pull like the two above, so
# it rides the platform's registry mirror. Exact patch tag, because GOTOOLCHAIN=local below makes
# this the only Go a step ever runs. Only /usr/local/go is copied out of it.
FROM golang:1.27.4-bookworm AS go

# The Go tools and pact-go's FFI library, fetched and checked here so ci-slot needs no xz-utils.
# Each is a pinned GitHub release asset, like vhs and ttyd below, checked against the sha256 the
# release publishes. Nothing exports this stage.
#
# - gotestsum: runs `go test` and writes the JUnit report CI reads.
# - cyclonedx-gomod: writes the SBOM of a Go module.
# - libpact_ffi: pact-go v2 (owner ruling: pacts via the official pact-go) links it with CGO.
#   PACT_FFI_VERSION MUST be the one pact-go pins: pact-go v2.9.1's installer/installer.go names
#   0.5.12 and accepts only ">= 0.5.12, < 0.6.0", because its bindings use symbols of that minor.
#   Bump both together. Installed at pact-go's default /usr/local/lib/libpact_ffi.so, so
#   `pact-go install` is never needed and finds it already there.
# - sqlc (qits-3131, owner ruling 2026-12-04): a Go service on Postgres writes its queries as SQL
#   files and generates typed Go on pgx with sqlc; QA runs it to fail on stale generated code. The
#   release binary is static, so it does not depend on the Go version above.
FROM golang:1.27.4-bookworm AS gotools
ARG TARGETARCH
ARG GOTESTSUM_VERSION=1.13.0
ARG CYCLONEDX_GOMOD_VERSION=1.12.0
ARG PACT_FFI_VERSION=0.5.12
ARG SQLC_VERSION=1.31.1
RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64) ffi_arch=x86_64; \
               gotestsum_sha=11ccddeaf708ef228889f9fe2f68291a75b27013ddfc3b18156e094f5f40e8ee; \
               cyclonedx_sha=004b9f5cc595b797fb5423e2ae4c97bcf0f18c712ed2faee1640b09e5efd6d15; \
               ffi_sha=254c76435c290dd74fc16505c3f3aaafd5bb5cf1aeb6104e8f47b32b73d2e881; \
               sqlc_sha=497ae4fcdfa64c5b0c311ffe4c2bd991e43991e82e5367792ed78bc2dca27354 ;; \
        arm64) ffi_arch=aarch64; \
               gotestsum_sha=7644a4c5cd1bb978d56245aeab25a586ac5ac62adebed20a399548867c13499d; \
               cyclonedx_sha=b6dd6424755e61c0f7fcd36074fbb78798a33c52f1bd35dd177ba62eccadf404; \
               ffi_sha=d33b7967bf20127e56ad95597d1f8400c900946ef8409c86a50d4d4426ac3931; \
               sqlc_sha=b7cae247740d0c51a1e657479e5b2d21e6fef428f596682a01bc55bf4ab8a23d ;; \
        *) echo "ci-slot: no known Go tool assets for TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    apt-get update && apt-get install -y --no-install-recommends xz-utils; \
    mkdir -p /out/bin /out/lib /tmp/fetch; cd /tmp/fetch; \
    curl -fsSL -o gotestsum.tar.gz \
        "https://github.com/gotestyourself/gotestsum/releases/download/v${GOTESTSUM_VERSION}/gotestsum_${GOTESTSUM_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    echo "${gotestsum_sha}  gotestsum.tar.gz" | sha256sum -c -; \
    tar -xzf gotestsum.tar.gz -C /out/bin gotestsum; \
    curl -fsSL -o cyclonedx-gomod.tar.gz \
        "https://github.com/CycloneDX/cyclonedx-gomod/releases/download/v${CYCLONEDX_GOMOD_VERSION}/cyclonedx-gomod_${CYCLONEDX_GOMOD_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    echo "${cyclonedx_sha}  cyclonedx-gomod.tar.gz" | sha256sum -c -; \
    tar -xzf cyclonedx-gomod.tar.gz -C /out/bin cyclonedx-gomod; \
    curl -fsSL -o sqlc.tar.gz \
        "https://github.com/sqlc-dev/sqlc/releases/download/v${SQLC_VERSION}/sqlc_${SQLC_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    echo "${sqlc_sha}  sqlc.tar.gz" | sha256sum -c -; \
    tar -xzf sqlc.tar.gz -C /out/bin sqlc; \
    curl -fsSL -o pact_ffi.tar.xz \
        "https://github.com/pact-foundation/pact-reference/releases/download/pact_ffi-v${PACT_FFI_VERSION}/pact_ffi-${ffi_arch}-unknown-linux-gnu.tar.xz"; \
    echo "${ffi_sha}  pact_ffi.tar.xz" | sha256sum -c -; \
    tar -xJf pact_ffi.tar.xz --strip-components=1 -C /out/lib "pact_ffi-${ffi_arch}-unknown-linux-gnu/libpact_ffi.so"; \
    chmod 0755 /out/bin/* /out/lib/libpact_ffi.so

# gomobile and gobind (epic qits-2397): `gomobile bind` builds the Go core of the Android app into
# an .aar, and execs gobind for the Java bindings, so both go next to the tools above. golang.org/x/mobile
# has no tags; this is one pseudo-version for both commands. No `gomobile init`: with an installed NDK,
# `gomobile bind` reads ANDROID_NDK_HOME (set in the ci-slot stage) and needs nothing else.
ARG GOMOBILE_VERSION=v0.0.0-20261210021432-8278c22f72ca
RUN GOBIN=/out/bin go install -trimpath \
        "golang.org/x/mobile/cmd/gomobile@${GOMOBILE_VERSION}" \
        "golang.org/x/mobile/cmd/gobind@${GOMOBILE_VERSION}"

# THE ANDROID LAYER (epic qits-2397, qits-4163): the SDK, Gradle and the JDK 21 that Gradle and AGP
# run on, built here and copied into ci-slot right after its base apt layer with `COPY --link`. Its
# layers' digests then depend on this stage alone, so a bump of anything else in ci-slot does not
# make a slow link re-pull these gigabytes (qits-1809, qits-1650). Everything is pinned by an ARG.
# They are third-party pins, which the dependency bump never moves (qits-1164): bump them by hand.
#
# - JDK 21, Temurin, at /opt/jdk-21. JDK 25 stays ci-slot's JAVA_HOME; Gradle is started with
#   JAVA_HOME=/opt/jdk-21 by the archetype scripts. The command-line tools' Java programs
#   (avdmanager, apkanalyzer, lint) run on it here as well.
# - Gradle, the distribution zip at /opt/gradle. Archetypes run `gradle`, never `./gradlew`, so no
#   build ever downloads a Gradle from services.gradle.org.
# - The SDK at /opt/android-sdk: the command-line tools (cmdline-tools/latest), then exactly the
#   packages below, licenses accepted non-interactively. sdkmanager checks each package against the
#   checksum in Google's repository manifest. Since cmdline-tools 24.0, `sdkmanager` is a shell
#   wrapper over the native "Android CLI" (`cmdline-tools/latest/bin/android`, x86_64 ELF): it
#   unpacks that CLI into $HOME/.android on first use (root's here, removed below; the `build`
#   user's on first use in a container) and needs no `--licenses` any more (kept for an older pin).
#   It collects usage data unless given `--no-metrics`, and even `--list_installed` takes a write
#   lock in /opt/android-sdk/.sdk and reaches dl.google.com, so it runs only here, as root, and
#   check-tools.sh checks the install by its package.xml files instead. build-tools carries apksigner and zipalign. The
#   emulator and the x86_64 system image are for CI's instrumented tests; they need KVM at run
#   time, which is the lease's business, not the image's. `platform-tools` and `emulator` have no
#   versioned package path, so they come at the newest stable revision when this layer is built.
#
# API 37 is published as minor platforms (android-37.0, 37.1, 37.2); 37.0 is the newest that also
# has a google_apis;x86_64 system image, so the platform and the image share it.
#
# arm64: Google publishes no Linux arm64 build of the emulator, the NDK, platform-tools or
# build-tools' native tools (aapt2, zipalign) — they are x86_64 ELF only. An arm64 build gets the
# JDK and Gradle and an empty /opt/android-sdk, and check-tools.sh skips the SDK checks there.
FROM debian:bookworm-slim AS android
ARG TARGETARCH
ARG TEMURIN_21_VERSION=21.0.13.1+2
ARG GRADLE_VERSION=9.9.4
ARG GRADLE_SHA256=b2e9488498a2495d12f499d55c9a16fc48b1961ef051d384e13276e333de9f9b
# The command-line tools zip names a build number (17093898 is cmdline-tools 24.0). There is one
# Linux zip, and the Android CLI inside it is x86_64 only.
ARG ANDROID_CMDLINE_TOOLS_BUILD=17093898
ARG ANDROID_CMDLINE_TOOLS_SHA256=c71a5ad028f8cd0ed744b0876beb0007f93d082a7ba3e215685bb2b6420da9d3
ARG ANDROID_PLATFORM=37.0
ARG ANDROID_BUILD_TOOLS_VERSION
ARG ANDROID_NDK_VERSION
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl unzip \
    && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64) jdk_arch=x64; \
               jdk_sha=bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e ;; \
        arm64) jdk_arch=aarch64; \
               jdk_sha=8c72816a6b308842d5ed1f13e5826b69c567da4784f7238d7e800efa71fe54b1 ;; \
        *) echo "ci-slot: no known Temurin 21 asset for TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    release=$(echo "${TEMURIN_21_VERSION}" | sed 's/+/%2B/'); \
    file=$(echo "${TEMURIN_21_VERSION}" | sed 's/+/_/'); \
    curl -fsSL -o /tmp/jdk.tar.gz \
        "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-${release}/OpenJDK21U-jdk_${jdk_arch}_linux_hotspot_${file}.tar.gz"; \
    echo "${jdk_sha}  /tmp/jdk.tar.gz" | sha256sum -c -; \
    mkdir -p /opt/jdk-21; \
    tar -xzf /tmp/jdk.tar.gz --strip-components=1 -C /opt/jdk-21; \
    rm /tmp/jdk.tar.gz; \
    /opt/jdk-21/bin/java -version
RUN set -eu; \
    curl -fsSL -o /tmp/gradle.zip \
        "https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip"; \
    echo "${GRADLE_SHA256}  /tmp/gradle.zip" | sha256sum -c -; \
    unzip -q /tmp/gradle.zip -d /tmp/gradle; \
    mv "/tmp/gradle/gradle-${GRADLE_VERSION}" /opt/gradle; \
    rm -rf /tmp/gradle /tmp/gradle.zip
RUN set -eu; \
    mkdir -p /opt/android-sdk; \
    if [ "${TARGETARCH}" != amd64 ]; then \
        echo "ci-slot: no Linux ${TARGETARCH} build of the Android SDK host tools; /opt/android-sdk stays empty" >&2; \
        mkdir -p /opt/android-sdk-core /opt/android-ndk /opt/android-system-images /opt/android-emulator; \
        exit 0; \
    fi; \
    curl -fsSL -o /tmp/cmdline-tools.zip \
        "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS_BUILD}_latest.zip"; \
    echo "${ANDROID_CMDLINE_TOOLS_SHA256}  /tmp/cmdline-tools.zip" | sha256sum -c -; \
    unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools; \
    mkdir -p /opt/android-sdk/cmdline-tools; \
    mv /tmp/cmdline-tools/cmdline-tools /opt/android-sdk/cmdline-tools/latest; \
    rm -rf /tmp/cmdline-tools /tmp/cmdline-tools.zip; \
    export JAVA_HOME=/opt/jdk-21; \
    sdkmanager=/opt/android-sdk/cmdline-tools/latest/bin/sdkmanager; \
    yes | "$sdkmanager" --sdk_root=/opt/android-sdk --licenses >/dev/null; \
    "$sdkmanager" --sdk_root=/opt/android-sdk --install \
        platform-tools \
        "platforms;android-${ANDROID_PLATFORM}" \
        "build-tools;${ANDROID_BUILD_TOOLS_VERSION}" \
        "ndk;${ANDROID_NDK_VERSION}" \
        emulator \
        "system-images;android-${ANDROID_PLATFORM};google_apis;x86_64"; \
    "$sdkmanager" --sdk_root=/opt/android-sdk --list_installed; \
    rm -rf /opt/android-sdk/.temp /opt/android-sdk/.downloadIntermediates /root/.android; \
    chmod -R a+rX /opt/android-sdk; \
    mv /opt/android-sdk/ndk /opt/android-ndk; \
    mv /opt/android-sdk/system-images /opt/android-system-images; \
    mv /opt/android-sdk/emulator /opt/android-emulator; \
    mv /opt/android-sdk /opt/android-sdk-core

FROM debian:bookworm-slim AS ci-slot

ENV DEBIAN_FRONTEND=noninteractive

# The base tool set.
#
# - git: Debian ships `git daemon` and `git http-backend` inside the `git` package itself, which is
#   what Alpine's separate `git-daemon` package supplied to maven-base (see the comment there: the
#   userflow catalogues shell `git http-backend`). There is no Debian package to add for it.
# - util-linux: `setsid --ctty` for the daemon repositories' PTY suites (maven-base). Essential on
#   Debian, named anyway so nobody removes it by accident.
# - skopeo: userflows-base's, for qits-artifacts' OCI userflow stories; release-tools, which is
#   built on this image, pushes every release image with it from the preparer (qits-4259).
# - gpg: NodeSource's setup script below needs it to add its key.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        git \
        gpg \
        jq \
        skopeo \
        util-linux \
    && rm -rf /var/lib/apt/lists/*

# THE ANDROID LAYER (epic qits-2397), straight after the base apt layer: the largest and the most
# rarely moved trees of the image, so they sit low (qits-1650). `--link` makes each COPY a layer of
# its own whose digest depends only on the `android` stage, never on the layers below it, so
# rebuilding ci-slot for anything else keeps these digests and a slow link (qits-1809) pulls them
# once. JDK 21's cacerts joins the trust layout further down, with JDK 25's.
# Split /opt/android-sdk into separate --link layers (core SDK, NDK, system-images, emulator)
# so no single OCI blob combines all of them past the registry's layer cap and BuildKit can
# push, pull and cache each tree independently.
COPY --link --from=android /opt/android-sdk-core /opt/android-sdk
COPY --link --from=android /opt/android-ndk /opt/android-sdk/ndk
COPY --link --from=android /opt/android-system-images /opt/android-sdk/system-images
COPY --link --from=android /opt/android-emulator /opt/android-sdk/emulator
COPY --link --from=android /opt/gradle /opt/gradle
COPY --link --from=android /opt/jdk-21 /opt/jdk-21
ARG ANDROID_NDK_VERSION
ARG ANDROID_BUILD_TOOLS_VERSION
ENV ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    ANDROID_NDK_HOME=/opt/android-sdk/ndk/${ANDROID_NDK_VERSION}
ENV PATH="/opt/gradle/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/build-tools/${ANDROID_BUILD_TOOLS_VERSION}:$PATH"

# Node 24 from NodeSource, exactly as node-browser-base installs it, with corepack enabled
# (node-base). pnpm is prepared at the versions the estate's packageManager fields pin (12.31.0, and
# 10.33.0 until the last repository has moved, qits-5494), into a COREPACK_HOME any uid can read and
# extend: a step runs as uid 1001 with a
# HOME that may be fresh, and a per-HOME corepack cache would be re-downloaded on every run.
ENV COREPACK_HOME=/opt/corepack \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && corepack enable \
    && corepack install --global pnpm@10.33.0 \
    && corepack install --global pnpm@12.31.0 \
    # Its first run downloads the program itself, so that happens here and not in every step.
    && (cd /tmp && [ "$(pnpm --version | tail -n 1)" = 12.31.0 ]) \
    && [ -x "$COREPACK_HOME/v1/pnpm/12.31.0/pnpm-native" ] \
    && chmod -R a+rwX "$COREPACK_HOME" \
    && rm -rf /root/.npm /var/lib/apt/lists/*

# The JDK and Maven, from the maven stage.
ENV JAVA_HOME=/opt/java/openjdk \
    MAVEN_HOME=/usr/share/maven
ENV PATH="$JAVA_HOME/bin:$PATH"
COPY --from=maven /opt/java/openjdk /opt/java/openjdk
COPY --from=maven /usr/share/maven /usr/share/maven
RUN ln -s /usr/share/maven/bin/mvn /usr/bin/mvn \
    && java -version \
    && mvn -v

# buildctl, the client for the platform-owned buildkitd.
COPY --from=buildkit /usr/bin/buildctl /usr/local/bin/buildctl

# A release request's own image builder (qits-3959): buildkitd, its runc and rootlesskit from the
# rootless image of the same version, and Debian's newuidmap/newgidmap. Those two lose their setuid
# bit for one file capability each, as the rootless image has them: a release container that may
# make user namespaces runs as 1001 with SETUID and SETGID only in its bounding set, never as root,
# so they are the only way the id maps of the build's namespace are written. A container without
# that leave (every CI lease, a release container on an AppArmor host) cannot use them: under
# no-new-privileges file capabilities do nothing. useradd below gives build its /etc/subuid and
# /etc/subgid range (100000:65536).
COPY --from=buildkit-rootless /usr/bin/buildkitd /usr/bin/buildkit-runc /usr/bin/rootlesskit /usr/local/bin/
RUN apt-get update \
    && apt-get install -y --no-install-recommends uidmap libcap2-bin \
    && rm -rf /var/lib/apt/lists/* \
    && chmod u-s /usr/bin/newuidmap /usr/bin/newgidmap \
    && setcap cap_setuid=ep /usr/bin/newuidmap \
    && setcap cap_setgid=ep /usr/bin/newgidmap

# Fonts in their own layer, node-browser-base's exact stack: the screenshot renderer is the fonts as
# much as the Chromium, and the app QA step now renders here.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        fontconfig \
        fonts-dejavu-core \
        fonts-liberation \
        fonts-noto-core \
        fonts-noto-color-emoji \
    && rm -rf /var/lib/apt/lists/*

# PLAYWRIGHT'S CHROMIUM, TWICE, at one fixed path any uid can read. Two consumers pin two versions,
# and Playwright only ever looks for the Chromium revision of its own version:
#
# - Node Playwright 1.63, node-browser-base's PLAYWRIGHT_VERSION — vitest browser mode and the
#   screenshot baselines. Bump in lockstep with node-browser-base and the consumers' `playwright`.
# - Playwright Java 1.61, userflows-base's `mcr.microsoft.com/playwright/java:v1.61.0` — the
#   userflow suites (qits-userflows-javalib pins com.microsoft.playwright 1.61 and launches
#   chromium only). Playwright Java X drives the Node driver of Playwright X, so
#   `playwright@1.61.0 install` fetches exactly the revisions Java 1.61 looks for.
#
# The revisions differ, so both live side by side under /ms-playwright (chromium-<rev>,
# chromium_headless_shell-<rev>). `--with-deps` installs Chromium's OS libraries.
#
# The 1.63 install's directories are noted before the 1.61 one runs, so the provenance file below
# describes the screenshot renderer and not the userflows' Chromium. The same moment is also the
# only one where that glob is unambiguous — only the 1.63 Chromium exists on disk yet, not the 1.61
# one too — which is why `/usr/local/bin/chromium` is symlinked here rather than after both installs
# or by re-deriving the path from the (by-then-deleted) dirs file below. vhs/go-rod's
# `launcher.LookPath()` (qits-881) searches PATH for a `chromium` binary before it downloads one of
# its own, so this symlink is what makes vhs render with the SAME Chromium the screenshot renderer
# uses, never a second, separately-fetched one. `ls` (not a bare glob) fails the build outright if
# the chrome-linux layout ever changes shape instead of silently symlinking nothing.
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
RUN apt-get update \
    && npx -y playwright@1.63.0 install --with-deps chromium \
    && ls -d ${PLAYWRIGHT_BROWSERS_PATH}/chromium* > /tmp/playwright-1.63-dirs \
    && chrome_bin="$(ls ${PLAYWRIGHT_BROWSERS_PATH}/chromium-*/chrome-linux*/chrome)" \
    && test -x "$chrome_bin" \
    && ln -s "$chrome_bin" /usr/local/bin/chromium \
    && npx -y playwright@1.61.0 install --with-deps chromium \
    && chmod -R a+rX ${PLAYWRIGHT_BROWSERS_PATH} \
    && rm -rf /root/.npm /root/.cache /var/lib/apt/lists/*

# The renderer provenance, node-browser-base's format, for the Node 1.63 renderer: consumers'
# check-renderer scripts compare it with the copy committed beside their baselines.
RUN dirs=$(cat /tmp/playwright-1.63-dirs) \
    && { echo "playwright=1.63.0"; \
      for d in $dirs; do \
        case "$d" in \
          */chromium-*) "$d"/chrome-linux*/chrome --version | sed 's/^/chromium=/; s/ *$//' ;; \
          */chromium_headless_shell-*) echo "chromium-headless-shell=${d##*-}" ;; \
        esac; \
      done; \
      dpkg-query -W -f='${Package}=${Version}\n' fontconfig 'fonts-*' libfreetype6 libharfbuzz0b \
        | grep -v '=$' | sort; \
    } > /etc/qits-renderer-provenance \
    && grep -q '^chromium=' /etc/qits-renderer-provenance \
    && grep -q '^chromium-headless-shell=' /etc/qits-renderer-provenance \
    && chmod 0644 /etc/qits-renderer-provenance \
    && rm /tmp/playwright-1.63-dirs \
    && cat /etc/qits-renderer-provenance

# THE cli-tapes QA STEP'S TOOLS (epic qits-881): vhs plays `tapes/*.tape`, shelling out to ttyd for
# the pty-over-websocket bridge it drives a browser against and to ffmpeg to encode the captured
# frames into a GIF. A step's `image:` is ignored once CI runs in a slot (qits-1481), so these have
# to live here, not only in vhs-base — see vhs-base/Dockerfile's header for what each one is for and
# why bumping any of them is a re-record event. No `chromium` apt package: the symlink made above,
# while installing Playwright's own Chromium, already puts one on PATH for vhs/go-rod to find.
#
# KEEP THESE PINS IN LOCKSTEP WITH vhs-base/Dockerfile: VHS_VERSION, TTYD_VERSION and the release
# URLs below must be the SAME values and the SAME URLs as there, or the two images render a tape
# differently and only one of them is what a golden was recorded against. Bumping either is a
# re-record event for every repository's cli-tapes goldens, exactly as node-browser-base's fonts
# and Chromium are (vhs-base's header comment) — update both Dockerfiles in the same change.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# vhs/go-rod's Chromium needs `--no-sandbox`: the step user here is uid 1001, not root, but the
# slot gives it no Chromium sandbox either (no CAP_SYS_ADMIN, no user namespace), so sandbox init
# fails the same way. This is the variable vhs reads to add `--no-sandbox` itself instead of
# failing (vhs-base's identical comment, same reasoning).
ENV VHS_NO_SANDBOX=true

# vhs, from its GitHub release's linux .deb — same ARGs, same URL as vhs-base/Dockerfile.
ARG VHS_VERSION=0.12.1
ARG TARGETARCH
RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64|arm64) ;; \
        *) echo "ci-slot: no known vhs release asset for TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/vhs.deb \
        "https://github.com/charmbracelet/vhs/releases/download/v${VHS_VERSION}/vhs_${VHS_VERSION}_${TARGETARCH}.deb" \
    && apt-get update \
    && apt-get install -y --no-install-recommends /tmp/vhs.deb \
    && rm -f /tmp/vhs.deb \
    && rm -rf /var/lib/apt/lists/*

# ttyd, the static binary from its GitHub release — same ARG and the same `uname -m` translation as
# vhs-base/Dockerfile (tsl0922/ttyd names its assets that way, not TARGETARCH's).
ARG TTYD_VERSION=1.7.7
RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64) ttyd_arch=x86_64 ;; \
        arm64) ttyd_arch=aarch64 ;; \
        *) echo "ci-slot: no known ttyd release asset for TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /usr/local/bin/ttyd \
        "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/ttyd.${ttyd_arch}" \
    && chmod 0755 /usr/local/bin/ttyd

# GO (epic qits-3101, qits-3103), after the heavy layers and before the small tools (qits-1650).
# gcc and libc6-dev make CGO_ENABLED=1 builds link, which pact-go needs for libpact_ffi; ldconfig
# puts that library on the loader path for the test binaries.
#
# GOTOOLCHAIN=local: a go.mod asking for a newer Go fails instead of downloading a toolchain from
# the internet. GOPATH, GOMODCACHE and GOCACHE live under /caches/go, beside /caches/m2. Only
# GOMODCACHE (/caches/go/pkg/mod) gets a runner cache volume: modules are content-addressed and
# go.sum verifies every one, so the cache is safe to share across runs and projects (qits-3297). The
# directory exists in the image, owned by `build`, so the empty volume copies up that ownership
# instead of coming up root's. GOCACHE (build output, unverified) gets no volume and stays per run
# in the container filesystem. GOPROXY is left at Go's default; the mirror row comes later in epic
# qits-3101.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gcc \
        libc6-dev \
    && rm -rf /var/lib/apt/lists/*
COPY --from=go /usr/local/go /usr/local/go
# --chown: some of them come out of archives that name the owner 1001, which is `build` here, and COPY
# keeps the owner. Nobody but root may change a tool that others run (qits-5760).
COPY --from=gotools --chown=0:0 /out/bin/ /usr/local/bin/
COPY --from=gotools --chown=0:0 /out/lib/libpact_ffi.so /usr/local/lib/libpact_ffi.so
RUN ldconfig
ENV GOTOOLCHAIN=local \
    GOPATH=/caches/go \
    GOMODCACHE=/caches/go/pkg/mod \
    GOCACHE=/caches/go/build \
    PATH="/usr/local/go/bin:$PATH"
RUN go version && gotestsum --version && cyclonedx-gomod version && sqlc version

# THE SMALL TOOLS, LAST (qits-1650). Every layer after a changed one is rebuilt and re-pulled by
# every target; the layers above this one are gigabytes (Node, the JDK, fonts, two Chromiums) and
# each target pulls them over one shared ~1.4 MB/s line, so a package added to the first apt layer
# cost every target the whole image again (qits-1650, the procps release on 2026-10-26 stopped CI
# for 30+ minutes). A small package a step needs goes HERE, at the end of this list, never into the
# first layer or another heavy one; then a release re-sends only this layer and the few tiny ones
# after it.
#
# - unzip: ./mvnw's hidden dependency (qits-1540). `distributionType=only-script` wrapper scripts
#   probe `command -v unzip`; absent, they switch to the `.tar.gz` distribution but still check it
#   against the `.zip`'s `distributionSha256Sum`, so every `./mvnw` in the slot failed with "Failed
#   to validate Maven distribution SHA-256". maven-base (Alpine) never needed this line because
#   busybox's `unzip` applet answered `command -v` there; Debian carries no such built-in.
# - procps: provides `kill`, `ps`, `pkill` and `pgrep`, which the old Alpine step images got from
#   busybox's applets. Java tests and step scripts exec them directly: qits-projects-service's
#   `HangupImmunityTest` runs `kill -HUP` on itself and failed with "Cannot run program \"kill\""
#   (qits-projects-service-rr-367, run 69bc9eff). qits-1540.
# - psmisc: killall, fuser and pstree, procps' companions — busybox applets on the old Alpine step
#   images, a separate package on Debian. Nothing calls them yet; they are the one family of the
#   step images' commands a test that signals or inspects processes reaches for (qits-1649).
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        procps \
        psmisc \
        unzip \
    && rm -rf /var/lib/apt/lists/*

# The Android emulator's shared libraries (epic qits-2397), small and late for the same reason. Its
# qemu links libpulse even headless (`emulator -version` fails without it), plus the X11 and NSS
# libraries named here; most already came with Chromium's dependencies above and are named so the
# emulator does not depend on Playwright's list. Read from `ldd` on emulator 37.3.10.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        libbsd0 \
        libdrm2 \
        libice6 \
        libnss3 \
        libpng16-16 \
        libpulse0 \
        libsm6 \
        libx11-6 \
        libxcb1 \
        libxext6 \
        libxi6 \
        libxkbfile1 \
    && rm -rf /var/lib/apt/lists/*

# THE IMAGE TRUST HOOK (epic qits-2524; trust/ and the README's "Platform trust anchors"). The build
# points the system bundle and the JDK's cacerts at /etc/ssl/qits/ (mode 0777, files 0666), seeded
# with this image's public trust; the ENTRYPOINT below starts through qits-trust-init, which rewrites
# them from QITS_TRUST_ANCHORS as uid 1001 — no root, no update-ca-certificates. The ENV covers the
# tools that read a bundle path of their own instead of the system one. Late, as a small layer
# (qits-1650), and after the JDK copy and every apt layer, any of which may rewrite the bundle; root,
# before USER build. Run qits-trust-layout again after anything added below that reinstalls
# ca-certificates or a JDK.
#
# JDK 21 (/opt/jdk-21, Gradle's, epic qits-2397) is linked into the same layout: the layout runs
# for it FIRST, with JAVA_HOME pointing there, and then for JDK 25, whose run re-seeds
# public-cacerts and java-cacerts from its own store. Both JDKs' cacerts then resolve to the one
# java-cacerts that qits-trust-init rewrites, so Gradle trusts the platform anchors (and so reaches
# https://registry.qits.<domain>) exactly as Maven does. One PKCS12 store serves both JDKs.
COPY --chmod=0755 trust/qits-trust-layout trust/qits-trust-init /usr/local/bin/
RUN JAVA_HOME=/opt/jdk-21 qits-trust-layout \
    && qits-trust-layout \
    && test "$(readlink -f /opt/jdk-21/lib/security/cacerts)" = /etc/ssl/qits/java-cacerts \
    && test "$(readlink -f "$JAVA_HOME/lib/security/cacerts")" = /etc/ssl/qits/java-cacerts
ENV NODE_EXTRA_CA_CERTS=/etc/ssl/qits/ca-bundle.pem \
    REQUESTS_CA_BUNDLE=/etc/ssl/qits/ca-bundle.pem \
    PIP_CERT=/etc/ssl/qits/ca-bundle.pem \
    SSL_CERT_FILE=/etc/ssl/qits/ca-bundle.pem \
    CURL_CA_BUNDLE=/etc/ssl/qits/ca-bundle.pem \
    GIT_SSL_CAINFO=/etc/ssl/qits/ca-bundle.pem

# The build user, uid 1001 — the lease's `spec.user`. Passwd-backed because zonky's embedded
# postgres calls getpwuid and initdb refuses uid 0 (maven-base). HOME is under /work so it is the
# user's own; /work holds the run worktrees and /cache the warm git mirrors and package caches the
# daemon and the runner mount there. /cache/git, /caches/m2, /caches/pnpm and /caches/ci-daemon (the
# per-version qits-ci-daemon binary, qits-1809) exist here, owned by build, because the runner
# mounts fresh named volumes on exactly those paths and docker gives a new volume the ownership of
# the image's directory: without them the volumes are root's and uid 1001 cannot write its mirrors
# or caches. /caches/go/pkg/mod (qits-3103, qits-3297) is the same story one level deeper: it is the
# only Go path the runner mounts a shared volume on — GOMODCACHE, shared across runs and projects
# because go.sum verifies every module — so only it, not all of /caches/go, needs to exist here for
# the volume to copy up `build`'s ownership; GOCACHE stays out of this list because its build
# outputs are unverified and the runner never mounts a volume there. The safe.directory exemption is
# node-browser-base's, for a mirror or worktree whose owner is not the user running git.
#
# /workspace (qits-3377) is the same story for qits-release: each step of a release request runs in
# this image (or in release-tools, which is built on it) with the request's fresh work volume
# mounted at /workspace. Without the directory here, the volume is root's and the first step fails
# with `mkdir: cannot create directory '/workspace/cache': Permission denied`. A CI lease mounts
# nothing at /workspace, so for CI it stays an empty directory nobody uses.
#
# /caches/gradle (epic qits-2397) is the Gradle user home's place beside /caches/m2, made here for the
# same copy-up reason. The image sets no GRADLE_USER_HOME: whoever mounts a volume there (the runner)
# and whoever runs Gradle (the archetype scripts) name it.
RUN useradd --uid 1001 --user-group --home-dir /work/home --no-create-home --shell /bin/bash build \
    && mkdir -p /work/home /cache/git /caches/m2 /caches/pnpm /caches/ci-daemon /caches/go/pkg/mod /caches/gradle \
    && chown build:build /work /work/home /cache /cache/git /caches /caches/m2 /caches/pnpm /caches/ci-daemon /caches/go /caches/go/pkg /caches/go/pkg/mod /caches/gradle \
    && install -d -o build -g build -m 0755 /workspace \
    && git config --system --add safe.directory '*'

ENV HOME=/work/home
# By number (qits-3959): a release container that may make user namespaces must name a uid and gid
# that are not 0, and a name proves neither.
USER 1001:1001
WORKDIR /work

# THE ENTRYPOINT. The lease container starts this image with no command override — the runner's
# lease spec carries no entrypoint field — and qits-ci-service hands it the bootstrap shell script
# to run through QITS_CI_BOOTSTRAP rather than as an image argument. Exec form, no CMD: there is no
# default to fall back to, and ci-slot-entrypoint refuses outright when the variable is unset.
# qits-trust-init goes first (epic qits-2524): it installs QITS_TRUST_ANCHORS into the stores above,
# then execs ci-slot-entrypoint with no arguments, as before; it never stops the start — a bad value
# costs one stderr line and the public trust.
COPY --chmod=0755 ci-slot/ci-slot-entrypoint /usr/local/bin/ci-slot-entrypoint
ENTRYPOINT ["/usr/local/bin/qits-trust-init", "/usr/local/bin/ci-slot-entrypoint"]

# THE TOOL CHECK, a target of its own so the release can build it from the very stage it pushes.
# `buildctl build --opt target=check` reuses every ci-slot layer from the cache and fails when
# check-tools.sh does — before anything is pushed. Nothing exports this stage.
#
# The trust test (epic qits-2524) runs here too, as `build`, the uid a lease runs: it asserts the
# layout, the links and the ENV, then has curl, git, node and keytool trust a throwaway CA served by
# openssl s_server once qits-trust-init installed it, and checks a malformed value still starts.
# python3 is not in this image, so its probe reports `skip`.
FROM ci-slot AS check
COPY ci-slot/check-tools.sh /tmp/check-tools.sh
COPY trust/test-trust.sh /tmp/test-trust.sh
RUN sh /tmp/check-tools.sh
RUN sh /tmp/test-trust.sh --installed
