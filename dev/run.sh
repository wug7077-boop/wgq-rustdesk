#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_DIR="${ROOT_DIR}/dev"

IMAGE_PREFIX="wgq-rustdesk-dev"
VOL_CARGO="wgq-rd-cargo-cache"
VOL_PUB="wgq-rd-pub-cache"
VOL_GRADLE="wgq-rd-gradle-cache"

usage() {
    cat <<'EOF'
Usage: ./dev/run.sh <command> [args...]

Layered Docker dev environment for wgq-rustdesk (host-clean, shared build caches):

Build images (on demand):
  build core             Build Layer 1 (Rust + linux-pkg-config deps)
  build linux            Build Layer 2 (Layer 1 + Flutter 3.24.5 + bridge codegen + vcpkg x64-linux)
  build android          Build Layer 3 (Layer 2 + JDK 17 + Android SDK/NDK + cargo-ndk + vcpkg arm64-android)
  build all              Build all 3 layers in order

Run commands / interactive shell:
  shell <core|linux|android>
  exec  <core|linux|android> -- <cmd...>

Quick test shortcuts:
  test-hbb [cargo args...]      Run hbb_common tests (--features webrtc) in core container
  test-core [cargo args...]     Run rustdesk tests (--features linux-pkg-config) in core container
  test-server [cargo args...]   Run rustdesk-server tests in core container
  test-plugin                   Run dsh-plugin tests directly on host node (no Docker)

Package shortcuts:
  gen-bridge                    Generate flutter_rust_bridge files in linux container
  build-linux-lib               Build portable static-codec Linux librustdesk.so in linux container
  build-linux-deb               Build full Linux .deb package in linux container
  build-android-apk             Build Android arm64-v8a release APK in android container

Environment flags:
  DEV_NO_PROXY=1         Do not forward host http_proxy/https_proxy into container
  DEV_NET_CAPS=1         Add --cap-add=NET_RAW --cap-add=NET_ADMIN (for SO_BINDTODEVICE/SO_MARK tests)
  RUST_TOOLCHAIN=...     Override Rust toolchain for `build core` (default: stable)
EOF
}

image_for_layer() {
    case "$1" in
        core) echo "${IMAGE_PREFIX}:rust-core" ;;
        linux) echo "${IMAGE_PREFIX}:linux-flutter" ;;
        android) echo "${IMAGE_PREFIX}:android" ;;
        *)
            echo "Unknown layer: $1 (expected: core | linux | android)" >&2
            exit 1
            ;;
    esac
}

build_proxy_args() {
    local -n _out=$1
    _out=()
    if [[ "${DEV_NO_PROXY:-0}" == "1" ]]; then
        return
    fi
    for var in http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY; do
        if [[ -n "${!var:-}" ]]; then
            _out+=(--build-arg "${var}=${!var}")
        fi
    done
}

run_proxy_args() {
    local -n _out=$1
    _out=()
    if [[ "${DEV_NO_PROXY:-0}" == "1" ]]; then
        return
    fi
    for var in http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY; do
        if [[ -n "${!var:-}" ]]; then
            _out+=(-e "${var}=${!var}")
        fi
    done
}

ensure_volumes() {
    local uid gid
    uid="$(id -u)"
    gid="$(id -g)"
    for vol in "${VOL_CARGO}" "${VOL_PUB}" "${VOL_GRADLE}"; do
        if ! docker volume inspect "${vol}" >/dev/null 2>&1; then
            docker volume create "${vol}" >/dev/null
        fi
    done
    local img
    img="$(image_for_layer core)"
    if docker image inspect "${img}" >/dev/null 2>&1; then
        docker run --rm --user 0:0 \
            -v "${VOL_CARGO}:/cache/cargo" \
            -v "${VOL_PUB}:/cache/pub-cache" \
            -v "${VOL_GRADLE}:/cache/gradle" \
            "${img}" \
            bash -c "for d in /cache/cargo /cache/pub-cache /cache/gradle; do [ \"\$(stat -c %u \"\$d\")\" = \"${uid}\" ] || chown -R \"${uid}:${gid}\" \"\$d\"; done"
    fi
}

build_layer() {
    local layer="$1"
    local proxy_args=()
    build_proxy_args proxy_args

    case "${layer}" in
        core)
            local extra=()
            if [[ -n "${RUST_TOOLCHAIN:-}" ]]; then
                extra+=(--build-arg "RUST_TOOLCHAIN=${RUST_TOOLCHAIN}")
            fi
            docker build --network=host \
                "${proxy_args[@]}" "${extra[@]}" \
                -f "${DEV_DIR}/Dockerfile.rust-core" \
                -t "$(image_for_layer core)" \
                "${DEV_DIR}"
            ;;
        linux)
            if ! docker image inspect "$(image_for_layer core)" >/dev/null 2>&1; then
                build_layer core
            fi
            local ctx
            ctx="$(mktemp -d /tmp/wgq-rd-linux-ctx.XXXXXX)"
            trap 'rm -rf "${ctx}"' RETURN
            cp "${DEV_DIR}/Dockerfile.linux-flutter" "${ctx}/Dockerfile"
            mkdir -p "${ctx}/vcpkg-overlays"
            cp -a "${ROOT_DIR}/rustdesk/res/vcpkg" "${ctx}/vcpkg-overlays/ports"
            cp -a "${ROOT_DIR}/rustdesk/res/vcpkg-triplets" "${ctx}/vcpkg-overlays/triplets"
            docker build --network=host \
                "${proxy_args[@]}" \
                -f "${ctx}/Dockerfile" \
                -t "$(image_for_layer linux)" \
                "${ctx}"
            ;;
        android)
            if ! docker image inspect "$(image_for_layer linux)" >/dev/null 2>&1; then
                build_layer linux
            fi
            docker build --network=host \
                "${proxy_args[@]}" \
                -f "${DEV_DIR}/Dockerfile.android" \
                -t "$(image_for_layer android)" \
                "${DEV_DIR}"
            ;;
        all)
            build_layer core
            build_layer linux
            build_layer android
            ;;
        *)
            echo "Unknown build target: ${layer}" >&2
            exit 1
            ;;
    esac
}

run_in_layer() {
    local layer="$1"
    shift
    local img
    img="$(image_for_layer "${layer}")"
    if ! docker image inspect "${img}" >/dev/null 2>&1; then
        echo "Image ${img} not found. Run: ./dev/run.sh build ${layer}" >&2
        exit 1
    fi

    ensure_volumes

    local proxy_args=()
    run_proxy_args proxy_args

    local tty_args=()
    if [[ -t 0 && -t 1 ]]; then
        tty_args=(-it)
    fi

    local cap_args=()
    if [[ "${DEV_NET_CAPS:-0}" == "1" ]]; then
        cap_args=(--cap-add=NET_RAW --cap-add=NET_ADMIN)
    fi

    docker run --rm "${tty_args[@]}" \
        --network=host \
        "${cap_args[@]}" \
        --user "$(id -u):$(id -g)" \
        -e HOME=/tmp/dev-home \
        -e XDG_CONFIG_HOME=/tmp/dev-home/.config \
        -e XDG_DATA_HOME=/tmp/dev-home/.local/share \
        -e CARGO_TERM_COLOR=always \
        "${proxy_args[@]}" \
        -v "${ROOT_DIR}:/workspace" \
        -v "${VOL_CARGO}:/cache/cargo" \
        -v "${VOL_PUB}:/cache/pub-cache" \
        -v "${VOL_GRADLE}:/cache/gradle" \
        -w /workspace \
        "${img}" \
        bash -c 'mkdir -p "$HOME/.config" "$HOME/.local/share" && exec "$@"' -- "$@"
}

ensure_hbb_test_fixtures() {
    local data_dir="${ROOT_DIR}/rustdesk/libs/hbb_common/tests/data"
    if [[ ! -f "${data_dir}/websocket-cert.pem" || ! -f "${data_dir}/websocket-key.pem" ]]; then
        mkdir -p "${data_dir}"
        run_in_layer core openssl req -x509 -newkey rsa:2048 -nodes \
            -keyout rustdesk/libs/hbb_common/tests/data/websocket-key.pem \
            -out rustdesk/libs/hbb_common/tests/data/websocket-cert.pem \
            -days 3650 -subj "/CN=localhost" \
            -addext "subjectAltName=DNS:localhost,DNS:target.invalid,DNS:proxy.invalid,IP:127.0.0.1" \
            >/dev/null 2>&1
    fi
}

gen_bridge_in_linux() {
    run_in_layer linux bash -euo pipefail -c '
        cd /workspace/rustdesk
        (cd flutter && flutter pub get --enforce-lockfile)
        flutter_rust_bridge_codegen \
            --rust-input ./src/flutter_ffi.rs \
            --dart-output ./flutter/lib/generated_bridge.dart \
            --c-output ./flutter/macos/Runner/bridge_generated.h
        sed -i "s/ffi.NativeFunction<ffi.Bool Function(DartPort/ffi.NativeFunction<ffi.Uint8 Function(DartPort/g" \
            flutter/lib/generated_bridge.dart
    '
}

cmd="${1:-}"
shift || true

case "${cmd}" in
    build)
        [[ $# -ge 1 ]] || { usage; exit 1; }
        build_layer "$1"
        ;;
    shell)
        [[ $# -ge 1 ]] || { usage; exit 1; }
        run_in_layer "$1" bash
        ;;
    exec)
        [[ $# -ge 2 ]] || { usage; exit 1; }
        layer="$1"
        shift
        if [[ "${1:-}" == "--" ]]; then shift; fi
        run_in_layer "${layer}" "$@"
        ;;
    test-hbb)
        ensure_hbb_test_fixtures
        run_in_layer core cargo test --manifest-path rustdesk/libs/hbb_common/Cargo.toml --features webrtc "$@"
        ;;
    test-core)
        run_in_layer core cargo test --manifest-path rustdesk/Cargo.toml --features linux-pkg-config "$@"
        ;;
    test-server)
        run_in_layer core bash -euo pipefail -c '
            python3 -c "import sqlite3; c=sqlite3.connect(\"/tmp/hbbs-sqlx.sqlite3\"); c.executescript(\"create table if not exists peer (guid blob primary key not null, id varchar(100) not null, uuid blob not null, pk blob not null, created_at datetime not null default(current_timestamp), user blob, status tinyint, note varchar(300), info text not null) without rowid;\"); c.commit()"
            DATABASE_URL=sqlite:/tmp/hbbs-sqlx.sqlite3 cargo test --manifest-path rustdesk-server/Cargo.toml "$@"
        ' -- "$@"
        ;;
    test-plugin)
        (cd "${ROOT_DIR}/dsh-plugin" && npm test)
        ;;
    gen-bridge)
        gen_bridge_in_linux
        ;;
    build-linux-lib)
        if [[ ! -f "${ROOT_DIR}/rustdesk/src/bridge_generated.rs" ]]; then
            gen_bridge_in_linux
        fi
        run_in_layer linux bash -euo pipefail -c '
            cd /workspace/rustdesk
            cargo build --locked --features flutter,drm,drm-wake --lib --release
            ls -lh target/release/liblibrustdesk.so
        '
        ;;
    build-linux-deb)
        if [[ ! -f "${ROOT_DIR}/rustdesk/src/bridge_generated.rs" ]]; then
            gen_bridge_in_linux
        fi
        run_in_layer linux bash -euo pipefail -c '
            python3 -c "import sqlite3; c=sqlite3.connect(\"/tmp/hbbs-sqlx.sqlite3\"); c.executescript(\"create table if not exists peer (guid blob primary key not null, id varchar(100) not null, uuid blob not null, pk blob not null, created_at datetime not null default(current_timestamp), user blob, status tinyint, note varchar(300), info text not null) without rowid;\"); c.commit()"
            cd /workspace/rustdesk-server
            DATABASE_URL=sqlite:/tmp/hbbs-sqlx.sqlite3 cargo build --locked --release --bins
            cd /workspace/rustdesk
            cargo build --locked --features flutter,drm,drm-wake --lib --release
            python3 build.py --flutter --skip-cargo
            ls -lh rustdesk-*.deb
        '
        ;;
    build-android-apk)
        if [[ ! -f "${ROOT_DIR}/rustdesk/src/bridge_generated.rs" ]]; then
            gen_bridge_in_linux
        fi
        run_in_layer android bash -euo pipefail -c '
            cd /workspace/rustdesk
            NDK_SYSROOT="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
            export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--sysroot=${NDK_SYSROOT} -I${NDK_SYSROOT}/usr/include/aarch64-linux-android"
            cargo ndk -t arm64-v8a --platform 21 build --locked --release --features flutter
            mkdir -p flutter/android/app/src/main/jniLibs/arm64-v8a
            cp "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" \
                flutter/android/app/src/main/jniLibs/arm64-v8a/
            cp target/aarch64-linux-android/release/liblibrustdesk.so \
                flutter/android/app/src/main/jniLibs/arm64-v8a/librustdesk.so
            cd flutter
            flutter pub get --enforce-lockfile
            GRADLE_PROXY_OPTS=""
            PROXY_URL="${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}"
            if [[ -n "${PROXY_URL}" ]]; then
                PROXY_HP="${PROXY_URL#http://}"
                PROXY_HP="${PROXY_HP#https://}"
                PROXY_HP="${PROXY_HP%%/*}"
                PROXY_HOST="${PROXY_HP%:*}"
                PROXY_PORT="${PROXY_HP##*:}"
                if [[ -n "${PROXY_HOST}" && -n "${PROXY_PORT}" && "${PROXY_HOST}" != "${PROXY_PORT}" ]]; then
                    GRADLE_PROXY_OPTS="-Dhttp.proxyHost=${PROXY_HOST} -Dhttp.proxyPort=${PROXY_PORT} -Dhttps.proxyHost=${PROXY_HOST} -Dhttps.proxyPort=${PROXY_PORT}"
                fi
            fi
            TMP_KEY_PROPS=0
            cleanup_key_props() {
                if [[ "${TMP_KEY_PROPS}" == "1" ]]; then
                    rm -f /workspace/rustdesk/flutter/android/key.properties
                fi
            }
            trap cleanup_key_props EXIT
            if [[ ! -f android/key.properties ]]; then
                DEV_KS="/cache/gradle/wgq-dev-debug.keystore"
                if [[ ! -f "${DEV_KS}" ]]; then
                    keytool -genkeypair -v -keystore "${DEV_KS}" -storepass android -keypass android \
                        -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
                        -dname "CN=wgq-dev,O=wgq-rustdesk,C=CN" >/dev/null 2>&1
                fi
                cat > android/key.properties <<KEYEOF
storePassword=android
keyPassword=android
keyAlias=androiddebugkey
storeFile=${DEV_KS}
KEYEOF
                TMP_KEY_PROPS=1
            fi
            GRADLE_OPTS="-Xmx3g ${GRADLE_PROXY_OPTS}" flutter build apk --release --target-platform android-arm64 --split-per-abi
            OUT_APK="build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
            VER="$(grep -m1 "^version" ../Cargo.toml | sed -E "s/.*\"([^\"]+)\".*/\1/")"
            FINAL_APK="../remoteops-${VER}-android-arm64.apk"
            cp "${OUT_APK}" "${FINAL_APK}"
            ls -lh "${FINAL_APK}"
        '
        ;;
    -h|--help|"")
        usage
        ;;
    *)
        echo "Unknown command: ${cmd}" >&2
        usage
        exit 1
        ;;
esac
