#!/bin/sh
# Fails, naming every one, when a command a CI step calls is missing from this image — and when
# `docker` is present, because ci-slot has no docker by design.
#
# Run by the `check` stage of ci-slot/Dockerfile, which the release builds before it pushes.
#
# WHERE THE LIST CAME FROM. Derived on 2026-10-23 (qits-1540) by extracting every `script:`/`run:`
# block of
#
#   components/qits-ci/qits-ci-service/ci/src/main/resources/release-archetypes/*.yml   (8 recipes)
#   components/*/*/.config/qits/release.yml                                          (55 files)
#
# in the qits-qits wrapper, dropping comment lines, and collecting the word in command position
# (line start, after `|`, `&&`, `||`, `;`, `$(`, `then`, `do`, `if`, `!`, after `env VAR=…`).
# Then kept only real executables. Left out on purpose:
#
#   - shell builtins and keywords: cd echo exit export printf read return set true ulimit umask,
#     `[`/test, case/for/if/while and friends;
#   - functions the scripts define (pnpm_install, write_npmrc, install_coverage_provider, …);
#   - ./mvnw and repository-local scripts (`sh scripts/…`), which the repository brings;
#   - qits and qits-publish: the composed release prelude downloads them and puts them on PATH;
#   - wget: only ever the fallback arm of `curl … || wget …`, and curl is here;
#   - docker: gone by design, asserted ABSENT below.
#
# Re-derive when a recipe or a release.yml starts calling something new; a step that needs a tool
# this list does not name is a step that will fail in the slot.
#
# RE-CHECKED on 2026-10-26 (qits-1649) against two sources the first derivation missed, because the
# step scripts are not the only callers: test suites and build tools exec commands themselves
# (`ProcessBuilder`, `child_process`), and the Alpine step images answered those through busybox
# without anybody naming them — `unzip` (qits-1540) and `kill` (qits-1649) were both that. (a) The
# union of every command on PATH in the replaced step images (maven-base, node-base,
# node-browser-base, userflows-base): 289 of them were absent from ci-slot. (b) What test code
# execs, across every submodule: `ProcessBuilder`/`child_process` literals and the
# `onPath`/`available`/`command -v` skip-guards. Only psmisc's process tools were added; the rest
# of the union is left out on purpose because nothing calls it — kernel, boot, systemd, dbus, apk,
# network-admin and console applets, and the Alpine maven image's binutils. Re-derive from BOTH
# sources when a step, a test or a build tool starts calling something new.
set -u

# Called by the step scripts.
step_commands='
buildctl
cat
chmod
cp
curl
cut
env
find
git
grep
head
ls
mkdir
mktemp
mvn
node
npm
pnpm
rm
sed
sh
sha256sum
sleep
tar
tr
vhs
wc
'

# Not called by name in a step script, but part of the image contract the dossier lists, and what
# the named commands need underneath: java for ./mvnw, npx for Playwright, corepack behind pnpm,
# bash for the daemon's shell probe, jq and setsid (util-linux) for test suites, skopeo for the OCI
# userflow stories, flock for the daemon's warm-base mirror lock, unzip for ./mvnw's own hidden
# dependency — the wrapper script only falls back to `.tar.gz` when `command -v unzip` fails, and
# then still validates it against the `.zip`'s distributionSha256Sum, so a slot without `unzip`
# fails every `./mvnw` with "Failed to validate Maven distribution SHA-256" (qits-1540). kill,
# pgrep, pkill and ps come from procps, which Java tests and step scripts exec directly — e.g.
# qits-projects-service's `HangupImmunityTest` sends itself `kill -HUP` (qits-1540). fuser, killall
# and pstree come from psmisc, the rest of busybox's process applets (qits-1649). ttyd and ffmpeg
# are vhs's own underneath (epic qits-881): vhs shells out to ttyd for the pty-over-websocket bridge
# it drives a browser against and to ffmpeg to encode the captured frames into a GIF; the cli-tapes
# recipe never names either. chromium is checked separately below, since a dangling symlink would
# still pass a bare `command -v`. go, gotestsum, cyclonedx-gomod and gcc are the Go toolchain
# (epic qits-3101, qits-3103): go builds and tests, gotestsum writes the JUnit report,
# cyclonedx-gomod the SBOM, and gcc links CGO for pact-go; libpact_ffi is checked below. sqlc
# generates the data layer of a Go service on Postgres, and QA runs it (qits-3131). gradle, gomobile
# and gobind build the Android app and its Go core (epic qits-2397); they and the SDK are checked
# further down.
contract_commands='
bash
corepack
cyclonedx-gomod
ffmpeg
flock
fuser
gcc
go
gobind
gomobile
gotestsum
gradle
java
jq
kill
killall
npx
pgrep
pkill
ps
pstree
setsid
skopeo
sqlc
ttyd
unzip
'

missing=''
for command in $step_commands $contract_commands; do
  if ! command -v "$command" >/dev/null 2>&1; then
    missing="$missing $command"
  fi
done

status=0
if [ -n "$missing" ]; then
  echo "check-tools: missing from this image:$missing" >&2
  status=1
fi

# git http-backend is a git subcommand, not a PATH entry (maven-base's git-daemon comment).
if ! [ -x "$(git --exec-path)/git-http-backend" ]; then
  echo "check-tools: git http-backend is missing from this image" >&2
  status=1
fi

# chromium (epic qits-881): vhs/go-rod's launcher.LookPath() finds its browser by this name on
# PATH — the Dockerfile symlinks it to Playwright's own Chromium rather than installing or
# downloading a second one. A bare `command -v` (what the loop above runs for every other command)
# would still pass with a dangling symlink, so resolve it and actually run it.
if ! chromium_path="$(command -v chromium)"; then
  echo "check-tools: chromium is missing from this image" >&2
  status=1
elif ! "$chromium_path" --version >/dev/null 2>&1; then
  echo "check-tools: chromium at $chromium_path does not run --version" >&2
  status=1
fi

# Go (qits-3103, qits-3163): the pinned 1.27 toolchain, its tools running, and a CGO program linking pact-go's
# libpact_ffi from /usr/local/lib — what `go test` of a pact-go consumer does.
if command -v go >/dev/null 2>&1; then
  case "$(go env GOVERSION)" in
    go1.27.*) ;;
    *) echo "check-tools: go is $(go env GOVERSION), not 1.27" >&2; status=1 ;;
  esac
  if ! gotestsum --version >/dev/null 2>&1; then
    echo "check-tools: gotestsum does not run --version" >&2
    status=1
  fi
  if ! cyclonedx-gomod version >/dev/null 2>&1; then
    echo "check-tools: cyclonedx-gomod does not run version" >&2
    status=1
  fi
  if ! sqlc version >/dev/null 2>&1; then
    echo "check-tools: sqlc does not run version" >&2
    status=1
  fi
  cgo_dir="$(mktemp -d)"
  cat > "$cgo_dir/main.go" <<'GO'
package main

/*
#cgo LDFLAGS: -lpact_ffi
const char *pactffi_version(void);
*/
import "C"

import "fmt"

func main() { fmt.Println(C.GoString(C.pactffi_version())) }
GO
  printf 'module cgocheck\n\ngo 1.27\n' > "$cgo_dir/go.mod"
  if ! ffi_version="$(cd "$cgo_dir" && CGO_ENABLED=1 go run . 2>&1)"; then
    echo "check-tools: a CGO program does not link libpact_ffi: $ffi_version" >&2
    status=1
  else
    # pact-go v2.9.1 accepts only libpact_ffi ">= 0.5.12, < 0.6.0" (ci-slot/Dockerfile).
    case "$ffi_version" in
      0.5.*) ;;
      *) echo "check-tools: libpact_ffi is $ffi_version, pact-go v2 needs 0.5.x" >&2; status=1 ;;
    esac
  fi
  rm -rf "$cgo_dir"
fi

# Android (epic qits-2397, qits-4163): JDK 21 for Gradle and AGP, Gradle from the image, gomobile and
# gobind, and on amd64 the SDK packages ci-slot/Dockerfile's `android` stage installs. The SDK is
# skipped on any other arch, where Google ships no Linux host tools and the Dockerfile leaves it
# empty. JDK 21's cacerts must resolve to the trust layout's java-cacerts, as JDK 25's does.
if ! jdk21="$(/opt/jdk-21/bin/java -version 2>&1)"; then
  echo "check-tools: /opt/jdk-21/bin/java does not run -version: $jdk21" >&2
  status=1
else
  case "$jdk21" in
    *'version "21.'*) ;;
    *) echo "check-tools: /opt/jdk-21 is not JDK 21: $(echo "$jdk21" | head -1)" >&2; status=1 ;;
  esac
fi
if [ "$(readlink -f /opt/jdk-21/lib/security/cacerts)" != /etc/ssl/qits/java-cacerts ]; then
  echo "check-tools: /opt/jdk-21/lib/security/cacerts resolves to $(readlink -f /opt/jdk-21/lib/security/cacerts), not /etc/ssl/qits/java-cacerts" >&2
  status=1
elif ! /opt/jdk-21/bin/keytool -list -cacerts -storepass changeit >/dev/null 2>&1; then
  echo "check-tools: JDK 21's keytool cannot read the trust layout's java-cacerts" >&2
  status=1
fi
if ! gradle_out="$(JAVA_HOME=/opt/jdk-21 gradle --version 2>&1)"; then
  echo "check-tools: gradle does not run --version on JDK 21: $gradle_out" >&2
  status=1
fi
# Outside a module `gomobile version` cannot name its own version, but it still answers.
if command -v gomobile >/dev/null 2>&1 && ! gomobile version 2>&1 | grep -q '^gomobile version'; then
  echo "check-tools: gomobile does not run version" >&2
  status=1
fi
if [ "$(uname -m)" = x86_64 ]; then
  # Not `sdkmanager --list_installed`: the Android CLI behind it (cmdline-tools 24.0) takes a write
  # lock in the root-owned /opt/android-sdk/.sdk and reaches dl.google.com, so it fails for the
  # `build` user with no network. Every installed package leaves its package.xml instead.
  api="$(find "$ANDROID_HOME/platforms" -mindepth 1 -maxdepth 1 -name 'android-*' -printf '%f\n' 2>/dev/null | head -1)"
  build_tools="$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | head -1)"
  for path in platform-tools "platforms/$api" "build-tools/$build_tools" "ndk/$(basename "$ANDROID_NDK_HOME")" \
      emulator "system-images/$api/google_apis/x86_64"; do
    if ! [ -f "$ANDROID_HOME/$path/package.xml" ]; then
      echo "check-tools: $path is not installed (no $ANDROID_HOME/$path/package.xml)" >&2
      status=1
    fi
  done
  if ! [ -d "$ANDROID_NDK_HOME/toolchains/llvm" ]; then
    echo "check-tools: ANDROID_NDK_HOME ($ANDROID_NDK_HOME) holds no NDK" >&2
    status=1
  fi
  for check in 'adb version' 'apksigner --version' 'emulator -version'; do
    if ! out="$($check 2>&1)"; then
      echo "check-tools: $check fails: $(echo "$out" | tail -3 | tr '\n' ' ')" >&2
      status=1
    fi
  done
  if [ -n "$build_tools" ] && ! [ -x "$ANDROID_HOME/build-tools/$build_tools/zipalign" ]; then
    echo "check-tools: zipalign is missing from build-tools;$build_tools" >&2
    status=1
  fi
else
  echo "check-tools: $(uname -m): no Linux host build of the Android SDK, its checks skipped"
fi

# A release request's own image builder (qits-3959): rootless buildkitd, its runc and rootlesskit,
# the same version as buildctl, and newuidmap/newgidmap with one file capability each and no setuid
# bit. Only checked here: whether the builder runs is the release container's lease, not the image.
for command in buildkitd buildkit-runc rootlesskit newuidmap newgidmap getcap; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "check-tools: $command is missing from this image (the release image builder)" >&2
    status=1
  fi
done
if command -v buildkitd >/dev/null 2>&1; then
  bk="$(buildkitd --version 2>&1)"; bc="$(buildctl --version 2>&1)"
  if [ "$(echo "$bk" | awk '{print $3}')" != "$(echo "$bc" | awk '{print $3}')" ]; then
    echo "check-tools: buildkitd ($bk) and buildctl ($bc) are not one version" >&2
    status=1
  fi
fi
if command -v getcap >/dev/null 2>&1; then
  for pair in newuidmap:cap_setuid newgidmap:cap_setgid; do
    tool="${pair%%:*}"; cap="${pair#*:}"
    path="$(command -v "$tool" || true)"
    if [ -z "$path" ] || ! getcap "$path" | grep -q "$cap=ep"; then
      echo "check-tools: $tool has no $cap=ep file capability" >&2
      status=1
    elif [ -u "$path" ]; then
      echo "check-tools: $tool is still setuid" >&2
      status=1
    fi
  done
fi
if ! grep -q '^build:100000:65536$' /etc/subuid || ! grep -q '^build:100000:65536$' /etc/subgid; then
  echo "check-tools: build has no 100000:65536 range in /etc/subuid and /etc/subgid" >&2
  status=1
fi

# The ENTRYPOINT (qits-1540): a lease container starts with no command override, so this is what
# runs the bootstrap script qits-ci-service hands in QITS_CI_BOOTSTRAP. Not on PATH by name-lookup
# convention; check the fixed path directly.
if ! [ -x /usr/local/bin/ci-slot-entrypoint ]; then
  echo "check-tools: /usr/local/bin/ci-slot-entrypoint is missing or not executable" >&2
  status=1
fi

# The runner mounts fresh named volumes on these paths, and a new volume takes the ownership of the
# image's directory: each must exist and be the build user's, or uid 1001 cannot write to it.
# /workspace is where qits-release mounts a release request's work volume (qits-3377).
for dir in /work /work/home /cache/git /caches/m2 /caches/pnpm /caches/ci-daemon /caches/go /caches/go/pkg/mod /caches/gradle /workspace; do
  if ! [ -d "$dir" ] || ! [ -w "$dir" ]; then
    echo "check-tools: $dir is missing or not writable by $(id -un)" >&2
    status=1
  fi
done

for forbidden in docker docker-buildx; do
  if command -v "$forbidden" >/dev/null 2>&1; then
    echo "check-tools: $forbidden is present at $(command -v "$forbidden"); ci-slot has no docker by design" >&2
    status=1
  fi
done

# Nobody but root may change a tool that others run (qits-5760).
for file in /usr/local/bin/* /usr/local/lib/libpact_ffi.so; do
  if [ -f "$file" ] && [ ! -L "$file" ] && [ -w "$file" ]; then
    echo "check-tools: $(id -un) can write $file" >&2
    status=1
  fi
done

if [ "$status" = 0 ]; then
  echo "check-tools: all $(printf '%s\n' $step_commands $contract_commands | grep -c .) commands present, no docker"
fi
exit "$status"
