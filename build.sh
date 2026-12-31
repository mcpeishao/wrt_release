#!/usr/bin/env bash

set -e
set -o pipefail

# 定位 wrt_core，兼容仓库根目录或上级目录调用。
if [ -d "wrt_core" ]; then
    WRT_CORE_PATH="wrt_core"
elif [ -d "../wrt_core" ]; then
    WRT_CORE_PATH="../wrt_core"
else
    echo "Error: wrt_core directory not found!"
    exit 1
fi

BASE_PATH=$(cd "$WRT_CORE_PATH" && pwd)

REPO_ROOT=$(cd "$BASE_PATH/.." && pwd)

Dev=$1
Build_Mod=$2

SUPPORTED_DEVS=()

# 只有 compilecfg 与 deconfig 同名成对存在的设备才可构建。
collect_supported_devs() {
    local ini_file
    local dev_key
    local IFS

    SUPPORTED_DEVS=()

    for ini_file in "$BASE_PATH"/compilecfg/*.ini; do
        [[ -f "$ini_file" ]] || continue

        dev_key=$(basename "$ini_file" .ini)
        if [[ -f "$BASE_PATH/deconfig/$dev_key.config" ]]; then
            SUPPORTED_DEVS+=("$dev_key")
        fi
    done

    if [[ ${#SUPPORTED_DEVS[@]} -eq 0 ]]; then
        return
    fi

    IFS=$'\n' SUPPORTED_DEVS=($(printf '%s\n' "${SUPPORTED_DEVS[@]}" | LC_ALL=C sort))
}

print_usage() {
    echo "Usage: $0 <device> [debug|container|container_debug|config_preview]"
    echo "       ./start.sh"
}

print_supported_devs() {
    local index

    echo "Supported devices:"
    for ((index = 0; index < ${#SUPPORTED_DEVS[@]}; index++)); do
        printf "  %d) %s\n" "$((index + 1))" "${SUPPORTED_DEVS[index]}"
    done
}

prompt_select_dev() {
    local input
    local selected_index

    while true; do
        print_supported_devs
        printf "Select device by number (q to quit): "

        if ! read -r input; then
            echo
            echo "Cancelled."
            exit 1
        fi

        if [[ "$input" =~ ^[[:space:]]*[qQ][[:space:]]*$ ]]; then
            echo "Cancelled."
            exit 1
        fi

        if [[ "$input" =~ ^[[:space:]]*([0-9]+)[[:space:]]*$ ]]; then
            selected_index=${BASH_REMATCH[1]}
            if ((selected_index >= 1 && selected_index <= ${#SUPPORTED_DEVS[@]})); then
                Dev=${SUPPORTED_DEVS[selected_index - 1]}
                return
            fi
        fi

        echo "Invalid selection. Please enter a number between 1 and ${#SUPPORTED_DEVS[@]}."
    done
}

prompt_select_build_mode() {
    local input

    while true; do
        echo "Build mode:"
        echo "  1) normal"
        echo "  2) debug"
        echo "  3) container"
        echo "  4) container_debug"
        echo "  5) config_preview"
        printf "Select build mode (1-5, q to quit): "

        if ! read -r input; then
            echo
            echo "Cancelled."
            exit 1
        fi

        if [[ "$input" =~ ^[[:space:]]*[qQ][[:space:]]*$ ]]; then
            echo "Cancelled."
            exit 1
        fi

        if [[ "$input" =~ ^[[:space:]]*1[[:space:]]*$ ]]; then
            Build_Mod=""
            return
        fi

        if [[ "$input" =~ ^[[:space:]]*2[[:space:]]*$ ]]; then
            Build_Mod="debug"
            return
        fi

        if [[ "$input" =~ ^[[:space:]]*3[[:space:]]*$ ]]; then
            Build_Mod="container"
            return
        fi

        if [[ "$input" =~ ^[[:space:]]*4[[:space:]]*$ ]]; then
            Build_Mod="container_debug"
            return
        fi

        if [[ "$input" =~ ^[[:space:]]*5[[:space:]]*$ ]]; then
            Build_Mod="config_preview"
            return
        fi

        echo "Invalid selection. Please enter 1, 2, 3, 4, or 5."
    done
}

is_interactive_terminal() {
    [[ -t 0 && -t 1 ]]
}

validate_build_mode() {
    case "$Build_Mod" in
        ""|debug|container|container_debug|config_preview)
            return 0
            ;;
        *)
            echo "Error: unsupported build mode: $Build_Mod" >&2
            print_usage >&2
            exit 1
            ;;
    esac
}

if [[ $# -eq 0 ]]; then
    collect_supported_devs

    if [[ ${#SUPPORTED_DEVS[@]} -eq 0 ]]; then
        echo "Error: no supported devices found."
        exit 1
    fi

    if ! is_interactive_terminal; then
        print_usage
        print_supported_devs
        exit 1
    fi

    prompt_select_dev

    if [[ -z $Build_Mod ]]; then
        prompt_select_build_mode
    fi
fi

CONFIG_FILE="$BASE_PATH/deconfig/$Dev.config"
INI_FILE="$BASE_PATH/compilecfg/$Dev.ini"

if [[ ! -f $CONFIG_FILE ]]; then
    echo "Config not found: $CONFIG_FILE"
    exit 1
fi

if [[ ! -f $INI_FILE ]]; then
    echo "INI file not found: $INI_FILE"
    exit 1
fi

validate_build_mode

read_ini_by_key() {
    local key=$1
    awk -F"=" -v key="$key" '$1 == key {print $2}' "$INI_FILE"
}

CONFIG_FRAGMENT_DIR="$BASE_PATH/deconfig/fragments"
DEFAULT_CONFIG_FRAGMENTS=()
ADD_CONFIG_FRAGMENT_LIST=()
REMOVE_CONFIG_FRAGMENT_LIST=()
EFFECTIVE_CONFIG_FRAGMENTS=()
DOCKER_STACK_PATCHES_ENABLED=0
DAED_PACKAGES_ENABLED=0
HONK_PACKAGES_ENABLED=0
LUCI_STACK=none

parse_fragment_csv() {
    local csv=$1
    local output_array=$2
    local item
    local -n target_array="$output_array"

    target_array=()
    csv=${csv//[[:space:]]/}
    [[ -n $csv ]] || return 0

    IFS=',' read -r -a target_array <<< "$csv"
    for item in "${target_array[@]}"; do
        if [[ -z $item ]]; then
            echo "Error: empty config fragment name in '$csv'." >&2
            exit 1
        fi

        if [[ ! $item =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
            echo "Error: invalid config fragment name '$item'." >&2
            exit 1
        fi
    done
}

fragment_in_list() {
    local fragment=$1
    shift
    local item

    for item in "$@"; do
        [[ $item == "$fragment" ]] && return 0
    done

    return 1
}

append_unique_fragment() {
    local fragment=$1
    local output_array=$2
    local -n target_array="$output_array"

    fragment_in_list "$fragment" "${target_array[@]}" && return 0
    target_array+=("$fragment")
}

validate_enable_fragment() {
    local fragment=$1
    local fragment_path="$CONFIG_FRAGMENT_DIR/$fragment.config"

    if [[ ! -f $fragment_path ]]; then
        echo "Error: config fragment not found: $fragment_path" >&2
        exit 1
    fi
}

join_fragments() {
    local IFS=','
    echo "$*"
}

resolve_config_fragments() {
    local fragment
    local candidate_fragments=()

    parse_fragment_csv "$(read_ini_by_key "CONFIG_FRAGMENTS")" DEFAULT_CONFIG_FRAGMENTS
    parse_fragment_csv "${ADD_CONFIG_FRAGMENTS:-}" ADD_CONFIG_FRAGMENT_LIST
    parse_fragment_csv "${REMOVE_CONFIG_FRAGMENTS:-}" REMOVE_CONFIG_FRAGMENT_LIST

    for fragment in "${DEFAULT_CONFIG_FRAGMENTS[@]}" "${ADD_CONFIG_FRAGMENT_LIST[@]}" "${REMOVE_CONFIG_FRAGMENT_LIST[@]}"; do
        validate_enable_fragment "$fragment"
    done

    for fragment in "${DEFAULT_CONFIG_FRAGMENTS[@]}" "${ADD_CONFIG_FRAGMENT_LIST[@]}"; do
        append_unique_fragment "$fragment" candidate_fragments
    done

    EFFECTIVE_CONFIG_FRAGMENTS=()
    for fragment in "${candidate_fragments[@]}"; do
        if ! fragment_in_list "$fragment" "${REMOVE_CONFIG_FRAGMENT_LIST[@]}"; then
            EFFECTIVE_CONFIG_FRAGMENTS+=("$fragment")
        fi
    done

    for fragment in "${REMOVE_CONFIG_FRAGMENT_LIST[@]}"; do
        if [[ $fragment == "nss" ]]; then
            echo "Warning: removing platform fragment 'nss' is high risk." >&2
        fi
    done

    if fragment_in_list "docker_deps" "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; then
        DOCKER_STACK_PATCHES_ENABLED=1
    else
        DOCKER_STACK_PATCHES_ENABLED=0
    fi

    if fragment_in_list "daed" "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; then
        DAED_PACKAGES_ENABLED=1
    else
        DAED_PACKAGES_ENABLED=0
    fi

    if fragment_in_list "honk" "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; then
        HONK_PACKAGES_ENABLED=1
    else
        HONK_PACKAGES_ENABLED=0
    fi

    LUCI_STACK=none
    if fragment_in_list istore "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; then
        LUCI_STACK=istore
    fi
    if fragment_in_list vantage "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; then
        if [[ $LUCI_STACK == istore ]]; then
            echo "Error: istore and vantage are mutually exclusive; remove one fragment." >&2
            return 1
        fi
        LUCI_STACK=vantage
    fi
}

print_config_fragment_summary() {
    echo "Config fragments:"
    echo "  Device: $Dev"
    echo "  Default fragments: $(join_fragments "${DEFAULT_CONFIG_FRAGMENTS[@]}")"
    echo "  Add fragments: $(join_fragments "${ADD_CONFIG_FRAGMENT_LIST[@]}")"
    echo "  Remove fragments: $(join_fragments "${REMOVE_CONFIG_FRAGMENT_LIST[@]}")"
    echo "  Effective fragments: $(join_fragments "${EFFECTIVE_CONFIG_FRAGMENTS[@]}")"
    echo "  Docker stack patches: $([[ $DOCKER_STACK_PATCHES_ENABLED == "1" ]] && echo enabled || echo skipped)"
    echo "  Daed packages: $([[ $DAED_PACKAGES_ENABLED == "1" ]] && echo enabled || echo skipped)"
    echo "  Honk packages: $([[ $HONK_PACKAGES_ENABLED == "1" ]] && echo enabled || echo skipped)"
    echo "  LuCI stack: $LUCI_STACK"
    echo "  LAN address: $LAN_ADDR"
    echo "  Lucky variant: $LUCKY_VARIANT"
    if [[ -n $EXPECTED_KERNEL ]]; then
        echo "  Expected kernel: $EXPECTED_KERNEL"
    fi
}

print_config_preview() {
    print_config_fragment_summary
    echo "Config assembly order:"
    echo "  1) $CONFIG_FILE"
    echo "  2) $BASE_PATH/deconfig/compile_base.config"

    local order=3
    local fragment
    for fragment in "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; do
        echo "  $order) $CONFIG_FRAGMENT_DIR/$fragment.config"
        order=$((order + 1))
    done

}

prepare_container_image() {
    local base_image=$1
    local image_name=$2
    local container_tmp_Dockerfile
    local container_default_user

    container_tmp_Dockerfile=$(mktemp Dockerfile.XXXXXX)

    cleanup_container_dockerfile() {
        rm -f "$container_tmp_Dockerfile"
    }

    trap cleanup_container_dockerfile RETURN

    docker pull "$base_image"
    container_default_user=$(docker run --rm "$base_image" whoami)
    cat > "$container_tmp_Dockerfile" <<EOF
FROM $base_image
USER root
RUN apt-get update && apt-get install -y sudo git jq build-essential cmake g++ clang bison flex libelf-dev libncurses5-dev python3-distutils zlib1g-dev python3 pkg-config libssl-dev
USER $container_default_user
RUN git config --global pull.rebase false
RUN git config --global advice.detachedHead false
CMD ["bash", "wrt_core/build_container.sh", "$image_name"]
EOF
    docker build -t "$image_name" -f "$container_tmp_Dockerfile" .
}

run_container_build() {
    local container_build_mod=$1
    local build_target_sdk
    local container_name

    build_target_sdk=$(read_ini_by_key "BUILD_TARGET_SDK")

    if [[ -z "$build_target_sdk" ]]; then
        echo "BUILD_TARGET_SDK not specified in $INI_FILE. Using default: openwrt-25.12"
        build_target_sdk="immortalwrt/sdk:openwrt-25.12"
    fi

    container_name="$(echo "$Dev" | tr '[:upper:]' '[:lower:]' | tr '/:' '-_')-build-container"

    prepare_container_image "$build_target_sdk" "$container_name"
    docker run --rm -it \
        -v "$REPO_ROOT":/build \
        -w /build \
        -e ADD_CONFIG_FRAGMENTS \
        -e REMOVE_CONFIG_FRAGMENTS \
        --shm-size=8g \
        --ipc=shareable \
        --ulimit nofile=65535:65535 \
        "$container_name" \
        bash wrt_core/build_container.sh "$Dev" "$container_build_mod"
}

remove_uhttpd_dependency() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local luci_makefile_path="$BASE_PATH/../$BUILD_DIR/feeds/luci/collections/luci/Makefile"

    if grep -q "CONFIG_PACKAGE_luci-app-quickfile=y" "$config_path"; then
        if [ -f "$luci_makefile_path" ]; then
            sed -i '/luci-light/d' "$luci_makefile_path"
            echo "Removed uhttpd (luci-light) dependency as luci-app-quickfile (nginx) is enabled."
        fi
    fi
}

if [[ $Build_Mod == "container" ]]; then
    run_container_build ""
    exit 0
fi

if [[ $Build_Mod == "container_debug" ]]; then
    run_container_build "debug"
    exit 0
fi

apply_config() {
    local fragment

    \cp -f "$CONFIG_FILE" "$BASE_PATH/../$BUILD_DIR/.config"

    cat "$BASE_PATH/deconfig/compile_base.config" >> "$BASE_PATH/../$BUILD_DIR/.config"

    for fragment in "${EFFECTIVE_CONFIG_FRAGMENTS[@]}"; do
        cat "$CONFIG_FRAGMENT_DIR/$fragment.config" >> "$BASE_PATH/../$BUILD_DIR/.config"
    done

    if [[ $Dev == "MEDIATEK-WIFI-NO" ]]; then
        # Last lines win over fragments/profile defaults (run55: upstream
        # default selected turboacc/bridger, relay-breaking per run47).
        printf '%s\n' 'CONFIG_PACKAGE_luci-app-turboacc=n' \
            'CONFIG_PACKAGE_bridger=n' >> "$BASE_PATH/../$BUILD_DIR/.config"
    fi

    if [[ $Dev == "S20P-WIFI-YES" ]]; then
        # Last lines win: smartdns dropped, its Makefile includes missing
        # ../../lang/rust/rust-package.mk on closed tree (run60).
        printf '%s\n' '# CONFIG_PACKAGE_luci-app-smartdns is not set' \
            '# CONFIG_PACKAGE_smartdns is not set' >> "$BASE_PATH/../$BUILD_DIR/.config"
    fi
}

verify_apk_config() {
    local symbol
    local required_symbols=(
        "CONFIG_USE_APK=y"
        "CONFIG_SIGNED_PACKAGES=y"
        "CONFIG_PACKAGE_apk-openssl=y"
        "CONFIG_PACKAGE_openwrt-keyring=y"
    )
    local forbidden_symbols=(
        "CONFIG_PACKAGE_opkg=y"
        "CONFIG_PACKAGE_luci-lib-ipkg=y"
    )
    local missing_symbols=()
    local enabled_forbidden_symbols=()

    for symbol in "${required_symbols[@]}"; do
        if ! grep -qxF "$symbol" .config; then
            missing_symbols+=("$symbol")
        fi
    done

    for symbol in "${forbidden_symbols[@]}"; do
        if grep -qxF "$symbol" .config; then
            enabled_forbidden_symbols+=("$symbol")
        fi
    done

    if [[ ${#missing_symbols[@]} -ne 0 ]]; then
        printf 'Error: make defconfig dropped required APK settings:\n' >&2
        printf '  - %s\n' "${missing_symbols[@]}" >&2
        return 1
    fi

    if [[ ${#enabled_forbidden_symbols[@]} -ne 0 ]]; then
        printf 'Error: OPKG-only packages are still enabled in APK mode:\n' >&2
        printf '  - %s\n' "${enabled_forbidden_symbols[@]}" >&2
        return 1
    fi
}

retry_failed_downloads_verbose() {
    local download_log=$1
    local package_target
    local retry_log
    local failed_packages=()

    mapfile -t failed_packages < <(
        sed -nE 's/.*ERROR: ([^[:space:]]+) failed to build.*/\1/p' "$download_log" | sort -u
    )

    retry_log=$(mktemp)
    for package_target in "${failed_packages[@]}"; do
        echo "Verbose download retry: $package_target"
        if make "$package_target/download" V=s 2>&1 | tee "$retry_log"; then
            continue
        fi
        # 仅匹配已知 firewall4 打包哈希差异时修正，再次下载校验。
        if adopt_local_git_tarball_hash "$package_target" "$retry_log"; then
            make "$package_target/download" V=s || true
        fi
    done
    rm -f "$retry_log"
}

preflight_download_sources() {
    local download_jobs
    local download_log
    local download_failed=0
    local failure_pattern

    download_jobs=$(($(nproc) * 2))
    download_log=$(mktemp)
    failure_pattern='ERROR: .* failed to build|make .*download: build failed|Hash mismatch|No more mirrors to try - giving up'

    echo "预下载并校验全部源码包，发现错误将停止编译..."
    if ! make download -j"$download_jobs" 2>&1 | tee "$download_log"; then
        download_failed=1
    fi

    if grep -Eq "$failure_pattern" "$download_log"; then
        download_failed=1
    fi

    if (( download_failed != 0 )); then
        echo "源码包预下载出现问题，逐包重试中..." >&2
        grep -E "$failure_pattern" "$download_log" | tail -n 30 >&2 || true
        retry_failed_downloads_verbose "$download_log"
        # 重试成功的包已进入 dl/ 缓存，全量复查成本很低；仍有失败才中止。
        local recheck_log
        recheck_log=$(mktemp)
        if make download -j"$download_jobs" > "$recheck_log" 2>&1 \
            && ! grep -Eq "$failure_pattern" "$recheck_log"; then
            echo "逐包重试成功，源码包预下载与校验通过，继续编译。"
            rm -f "$download_log" "$recheck_log"
            return 0
        fi
        echo "Error: 逐包重试后仍有源码包下载失败，已在正式编译前停止。" >&2
        grep -E "$failure_pattern" "$recheck_log" | tail -n 30 >&2 || true
        if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
            echo "### 源码包预检失败" >> "$GITHUB_STEP_SUMMARY"
            echo "已在正式编译前停止，请查看 Build Firmware 步骤中的详细下载日志。" >> "$GITHUB_STEP_SUMMARY"
        fi
        rm -f "$download_log" "$recheck_log"
        return 1
    fi

    rm -f "$download_log"
    echo "源码包预下载与校验通过。"
}

# 读取设备元信息，确定上游源码和构建目录。
REPO_URL=$(read_ini_by_key "REPO_URL")
REPO_BRANCH=$(read_ini_by_key "REPO_BRANCH")
REPO_BRANCH=${REPO_BRANCH:-main}
BUILD_DIR=$(read_ini_by_key "BUILD_DIR")
COMMIT_HASH=$(read_ini_by_key "COMMIT_HASH")
COMMIT_HASH=${COMMIT_HASH:-none}
EXPECTED_KERNEL=$(read_ini_by_key "EXPECTED_KERNEL")
LAN_ADDR=$(read_ini_by_key "LAN_ADDR")
LAN_ADDR=${LAN_ADDR:-192.168.1.1}
LUCKY_VARIANT=$(read_ini_by_key "LUCKY_VARIANT")
LUCKY_VARIANT=${LUCKY_VARIANT:-wanji_docker}
SLIM_VANTAGE=$(read_ini_by_key "SLIM_VANTAGE")
SLIM_VANTAGE=${SLIM_VANTAGE:-0}
SLIM_OPENCLASH=$(read_ini_by_key "SLIM_OPENCLASH")
SLIM_OPENCLASH=${SLIM_OPENCLASH:-0}

resolve_config_fragments

if [[ $Build_Mod == "config_preview" ]]; then
    print_config_preview
    exit 0
fi

if [[ -d action_build ]]; then
    # GitHub Actions 使用 action_build 作为固定构建目录。
    BUILD_DIR="action_build"
fi

ADGUARD_LITE=0
TURBOACC_PACKAGES=0
if [[ $Dev == "n1_immwrt" || $Dev == "zcube1max_immwrt" || $Dev == "MEDIATEK-WIFI-NO" || $Dev == "S20P-WIFI-YES" ]]; then
    # User standing rule: AdGuardHome = lite panel + core v0.107.80.
    ADGUARD_LITE=1
fi
# S20P mt76: no TurboACC (run47 relay broke with turboacc/bridger/hw-offload).
ADGUARD_LITE="$ADGUARD_LITE" TURBOACC_PACKAGES="$TURBOACC_PACKAGES" \
    DOCKER_STACK_PATCHES_ENABLED="$DOCKER_STACK_PATCHES_ENABLED" \
    DAED_PACKAGES_ENABLED="$DAED_PACKAGES_ENABLED" \
    HONK_PACKAGES_ENABLED="$HONK_PACKAGES_ENABLED" \
    LUCI_STACK="$LUCI_STACK" \
    LAN_ADDR="$LAN_ADDR" \
    LUCKY_VARIANT="$LUCKY_VARIANT" \
    SLIM_OPENCLASH="$SLIM_OPENCLASH" \
    bash "$BASE_PATH/update.sh" "$REPO_URL" "$REPO_BRANCH" "$BUILD_DIR" "$COMMIT_HASH"

if [[ $Dev == "S20P-WIFI-YES" ]]; then
    # Closed tree (chasey 25.12) packages feed lacks lang/rust, but its
    # smartdns Makefile includes ../../lang/rust/rust-package.mk (run60).
    # feeds install -a symlinks every package, so metadata scan parses that
    # Makefile and dies even when smartdns is not selected. Drop every
    # installed package whose Makefile references the missing rust mk.
    _tree="$BASE_PATH/../$BUILD_DIR"
    # Unconditional (run61): gating on feeds/packages/lang/rust/rust-package.mk
    # existence skipped removal, profile defaults then re-selected smartdns
    # and the guard below failed. SmartDNS is dropped on this tree, period:
    # remove every installed/feed copy so the symbol cannot be selected.
    echo "S20P closed: removing smartdns packages unconditionally (dropped, see release notes)"
    while IFS= read -r _mk; do
        _pkg_dir=$(dirname "$_mk")
        echo "  removing $_pkg_dir"
        rm -rf "$_pkg_dir"
    done < <(grep -Rl 'lang/rust/rust-package.mk' "$_tree/package/feeds" --include=Makefile 2>/dev/null || true)
    rm -rf "$_tree/package/feeds/packages/smartdns" \
           "$_tree/package/feeds/luci/luci-app-smartdns" \
           "$_tree/feeds/packages/net/smartdns" \
           "$_tree/feeds/luci/applications/luci-app-smartdns"
    find "$_tree/package/feeds" -maxdepth 2 -name '*smartdns*' -exec rm -rf {} + 2>/dev/null || true
    find "$_tree/feeds" -maxdepth 4 -name '*smartdns*' -exec rm -rf {} + 2>/dev/null || true
    rm -f "$_tree/tmp/.packageinfo" "$_tree/tmp/.packagedeps" 2>/dev/null || true
    unset _tree _mk _pkg_dir
fi

# 机型 files 覆盖层：wrt_core/files/<机型名>/ → 构建树 files/
if [[ -d "$BASE_PATH/files/$Dev" ]]; then
    mkdir -p "$BASE_PATH/../$BUILD_DIR/files"
    cp -a "$BASE_PATH/files/$Dev/." "$BASE_PATH/../$BUILD_DIR/files/"
    # API pushes can drop exec bits; uci-defaults must be executable.
    chmod +x "$BASE_PATH/../$BUILD_DIR/files/etc/uci-defaults/"* 2>/dev/null || true
    echo "已注入机型 files 覆盖层: files/$Dev"
fi

# Preinstall AdGuardHome core v0.107.80 (arm64, official release, pinned sha256)
# into the lite panel's binpath so no first-boot download is needed.
if [[ $ADGUARD_LITE == "1" ]]; then
    AGH_VER="v0.107.80"
    AGH_TARBALL="AdGuardHome_linux_arm64.tar.gz"
    AGH_SHA256="d5e17d0d724418ddef8b7723ed8ade7eef4e621ec5b0e43a341859cca71a3d8f"
    AGH_TMP=$(mktemp -d)
    echo "Downloading AdGuardHome core $AGH_VER (arm64)..."
    curl -fsSL --retry 3 -o "$AGH_TMP/$AGH_TARBALL" \
        "https://github.com/AdguardTeam/AdGuardHome/releases/download/$AGH_VER/$AGH_TARBALL"
    echo "$AGH_SHA256  $AGH_TMP/$AGH_TARBALL" | sha256sum -c -
    tar -xzf "$AGH_TMP/$AGH_TARBALL" -C "$AGH_TMP"
    mkdir -p "$BASE_PATH/../$BUILD_DIR/files/usr/bin/AdGuardHome" \
             "$BASE_PATH/../$BUILD_DIR/files/etc"
    install -m755 "$AGH_TMP/AdGuardHome/AdGuardHome" \
        "$BASE_PATH/../$BUILD_DIR/files/usr/bin/AdGuardHome/AdGuardHome"
    rm -rf "$AGH_TMP"
    echo "AdGuardHome core $AGH_VER preinstalled to /usr/bin/AdGuardHome/AdGuardHome"
fi

apply_config
print_config_fragment_summary
remove_uhttpd_dependency

cd "$BASE_PATH/../$BUILD_DIR"
if grep -qxF 'CONFIG_TARGET_zte_zx279133_DEVICE_zte_zxslc-sr1010=y' .config; then
    git apply "$BASE_PATH/patches/zte-sqm-policy-name-text.patch"
    install -m644 "$BASE_PATH/patches/207-shared-overlay-preserve-state.patch" package/system/fstools/patches/
    install -m644 "$BASE_PATH/patches/745-net-phy-zx279051-gigabit-autoneg.patch" target/linux/zte/patches-7.3/
fi

source "$BASE_PATH/modules/verify.sh"
target_board=$(sed -nE 's/^CONFIG_TARGET_([a-z0-9]+)=y$/\1/p' .config | head -n 1)
target_makefile="target/linux/${target_board:-mediatek}/Makefile"
verify_expected_kernel_version "$EXPECTED_KERNEL" "$target_makefile"
make defconfig
verify_apk_config
verify_daed_config .config "$DAED_PACKAGES_ENABLED"
verify_honk_config .config "$HONK_PACKAGES_ENABLED"
verify_luci_stack_config .config "$LUCI_STACK"
if [[ $Dev == "n1_immwrt" || $Dev == "zcube1max_immwrt" ]]; then
    for sym in luci-app-adguardhome-lite luci-app-mosdns mosdns luci-app-passwall \
               luci-app-openclash luci-app-quickstart luci-app-store \
               luci-app-frpc luci-app-frps luci-app-oaf luci-app-parentcontrol \
               luci-app-ssr-plus luci-app-amlogic luci-app-dockerman; do
        if ! grep -qxF "CONFIG_PACKAGE_${sym}=y" .config; then
            echo "Error: required $Dev package dropped by defconfig: $sym" >&2
            exit 1
        fi
    done
    if grep -qxF "CONFIG_PACKAGE_luci-app-adguardhome=y" .config; then
        echo "Error: legacy luci-app-adguardhome must not be in $Dev image (conflicts with lite)" >&2
        exit 1
    fi
    echo "$Dev required package check passed (adguardhome-lite + mosdns + flippy set)."
fi

if [[ $Dev == "MEDIATEK-WIFI-NO" ]]; then
    for sym in luci-app-adguardhome-lite luci-app-quickstart luci-app-store luci-theme-argon luci-app-passwall luci-app-openclash luci-app-mosdns mosdns luci-app-smartdns luci-app-frpc luci-app-frps luci-app-ddns-go luci-app-oaf luci-app-parentcontrol luci-app-timecontrol luci-app-accesscontrol-plus kmod-nft-offload kmod-nf-flow; do
        if ! grep -qxF "CONFIG_PACKAGE_${sym}=y" .config; then
            echo "Error: required S20P package dropped by defconfig: $sym" >&2
            exit 1
        fi
    done
    if grep -qxF "CONFIG_PACKAGE_luci-app-adguardhome=y" .config; then
        echo "Error: legacy luci-app-adguardhome must not be in S20P image (conflicts with lite)" >&2
        exit 1
    fi
    if grep -qxE "CONFIG_PACKAGE_(luci-app-turboacc|bridger)=y" .config; then
        echo "Error: turboacc/bridger must not be in S20P image (run47 relay breakage)" >&2
        exit 1
    fi
    echo "S20P required package check passed (adguardhome-lite + full plugins, no turboacc/bridger)."
fi

if [[ $Dev == "S20P-WIFI-YES" ]]; then
    for sym in luci-app-adguardhome-lite luci-app-quickstart luci-app-store luci-theme-argon luci-app-passwall luci-app-openclash luci-app-mosdns mosdns luci-app-frpc luci-app-frps luci-app-ddns-go luci-app-oaf luci-app-parentcontrol luci-app-timecontrol luci-app-accesscontrol-plus kmod-mt_wifi kmod-mediatek_hnat kmod-warp luci-app-mtwifi-cfg luci-app-turboacc-mtk; do
        if ! grep -qxF "CONFIG_PACKAGE_${sym}=y" .config; then
            echo "Error: required S20P closed-source package dropped by defconfig: $sym" >&2
            exit 1
        fi
    done
    if grep -qxF "CONFIG_PACKAGE_luci-app-adguardhome=y" .config; then
        echo "Error: legacy luci-app-adguardhome must not be in S20P image (conflicts with lite)" >&2
        exit 1
    fi
    if grep -qxE "CONFIG_PACKAGE_(luci-app-smartdns|smartdns)=y" .config; then
        echo "Error: smartdns must not be in S20P closed image (rust-package.mk missing, run60)" >&2
        exit 1
    fi
    echo "S20P closed-source check passed (mt_wifi + HNAT/WED + adguardhome-lite + full plugins, no smartdns)."
fi

if [[ $Build_Mod == "debug" ]]; then
    exit 0
fi

# 多设备独立 rootfs 会随设备列表和逐设备包配置变化，不能复用旧 target 构建产物。
# make clean 仅清理目标构建目录、目标 staging 和输出，不删除 dl 或已构建工具链。
if grep -qE '^CONFIG_TARGET_MULTI_PROFILE=y$' .config && \
    grep -qE '^CONFIG_TARGET_PER_DEVICE_ROOTFS=y$' .config; then
    echo "检测到多设备独立 rootfs 配置，清理旧目标/rootfs 构建缓存..."
    make clean
fi

TARGET_DIR="$BASE_PATH/../$BUILD_DIR/bin/targets"
if [[ -d $TARGET_DIR ]]; then
    find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*combined.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec rm -f {} +
fi

source "$BASE_PATH/modules/download_fixes.sh"
preflight_download_sources
source "$BASE_PATH/modules/image_build.sh"
enable_ci_rootfs_reclamation
make -j$(($(nproc) + 1)) || {
    make -j1 V=s || {
        echo "=== Rootfs largest files (if present) ===" >&2
        find build_dir/target-*/root-* -type f -printf '%s\t%p\n' 2>/dev/null | sort -nr | head -n 30 >&2 || true
        exit 1
    }
}

FIRMWARE_DIR="$BASE_PATH/../firmware"
\rm -rf "$FIRMWARE_DIR"
mkdir -p "$FIRMWARE_DIR"
firmware_collect_command=cp
if [[ ${GITHUB_ACTIONS:-} == "true" ]]; then
    firmware_collect_command=mv
fi
find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*combined.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec "$firmware_collect_command" -f {} "$FIRMWARE_DIR/" \;
if [[ $Dev == "n1_immwrt" || $Dev == "zcube1max_immwrt" ]]; then
    ls -lh "$FIRMWARE_DIR" || true
    # packit expands firmware/*-generic-targz-rootfs.tar.gz as its input;
    # the glob must match exactly one file. The build already emits
    # immortalwrt-...-generic-targz-rootfs.tar.gz, so adding an openwrt-*
    # copy made two matches and packit's cp failed (run #46). Keep one
    # targz rootfs (renamed) and drop the other rootfs copies.
    n1_targz_target="$FIRMWARE_DIR/openwrt-armsr-armv8-generic-targz-rootfs.tar.gz"
    n1_rootfs=$(find "$FIRMWARE_DIR" -maxdepth 1 -type f -name "*-generic-targz-rootfs.tar.gz" | sort | head -n 1)
    if [[ -z $n1_rootfs ]]; then
        n1_rootfs=$(find "$FIRMWARE_DIR" -maxdepth 1 -type f -name "*rootfs.tar.gz" | sort | head -n 1)
    fi
    if [[ -z $n1_rootfs ]]; then
        echo "Error: no rootfs.tar.gz collected for $Dev packaging" >&2
        exit 1
    fi
    if [[ $n1_rootfs != "$n1_targz_target" ]]; then
        mv -f "$n1_rootfs" "$n1_targz_target"
    fi
    find "$FIRMWARE_DIR" -maxdepth 1 -type f -name "*rootfs.tar.gz" ! -name "openwrt-armsr-armv8-generic-targz-rootfs.tar.gz" -exec rm -f {} +
    ls -lh "$n1_targz_target"
fi
\rm -f "$BASE_PATH/../firmware/Packages.manifest" 2>/dev/null

if [[ -d action_build ]]; then
    make clean
fi
