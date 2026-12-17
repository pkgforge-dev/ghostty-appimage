#!/bin/sh

set -eux

ARCH="$(uname -m)"
GHOSTTY_VERSION="$(cat VERSION)"
PUB_KEY="RWQlAjJC23149WL2sEpT/l0QKy7hMIFhYdQOFy0Z7z7PbneUgvlsnYcV"

rm -rf AppDir dist ghostty-*

# Upstream's GTK runtime requires the system freetype, zlib and libpng
# libraries (GTK itself links them) and fails configure if they are
# disabled with -fno-sys. Let the GTK defaults use the system copies;
# quick-sharun bundles them into the AppDir with the rest of GTK.
BUILD_ARGS="
	-Dcpu=baseline \
	-Doptimize=ReleaseFast \
	-Dpie=true \
    -Dgtk-wayland=true \
    -Dgtk-x11=true \
    -Demit-docs=false \
    -Dstrip=true"

if [ "${GHOSTTY_VERSION}" = "tip" ]; then
	wget "https://github.com/ghostty-org/ghostty/releases/download/tip/ghostty-source.tar.gz" -O "ghostty-${GHOSTTY_VERSION}.tar.gz"
	wget "https://github.com/ghostty-org/ghostty/releases/download/tip/ghostty-source.tar.gz.minisig" -O "ghostty-${GHOSTTY_VERSION}.tar.gz.minisig"
	GHOSTTY_VERSION="$(tar -xOf "ghostty-${GHOSTTY_VERSION}.tar.gz" --wildcards --no-wildcards-match-slash "*/VERSION" | head -n1)"
	[ -n "${GHOSTTY_VERSION}" ] || {
		echo "error: failed to determine Ghostty version from tarball" >&2
		exit 1
	}
	echo "${GHOSTTY_VERSION}" >VERSION
	mv ghostty-tip.tar.gz "ghostty-${GHOSTTY_VERSION}.tar.gz"
	mv ghostty-tip.tar.gz.minisig "ghostty-${GHOSTTY_VERSION}.tar.gz.minisig"
else
	wget "https://release.files.ghostty.org/${GHOSTTY_VERSION}/ghostty-${GHOSTTY_VERSION}.tar.gz"
	wget "https://release.files.ghostty.org/${GHOSTTY_VERSION}/ghostty-${GHOSTTY_VERSION}.tar.gz.minisig"
fi

minisign -V -m "ghostty-${GHOSTTY_VERSION}.tar.gz" -P "${PUB_KEY}" -s "ghostty-${GHOSTTY_VERSION}.tar.gz.minisig"

tar -xzmf "ghostty-${GHOSTTY_VERSION}.tar.gz"

rm "ghostty-${GHOSTTY_VERSION}.tar.gz" \
	"ghostty-${GHOSTTY_VERSION}.tar.gz.minisig"

BUILD_ARGS="${BUILD_ARGS} -Dversion-string=${GHOSTTY_VERSION}"

# Configure Zig: https://ziglang.org
ZIG_VERSION="$(cat "ghostty-${GHOSTTY_VERSION}/build.zig.zon" | grep ".minimum_zig_version" | cut -d'"' -f2)"
ZIG_PACKAGE_NAME="zig-${ARCH}-linux-${ZIG_VERSION}"

# Point Zig at the pre-fetched offline cache. 0.16.0 changed the caching
# structure, so older versions are fed the package dir via `--system`. From 0.16
# on, use ZIG_GLOBAL_CACHE_DIR: 0.17.0 removed `--global-cache-dir` from
# `zig build` (it only exists on `build-exe`/`run`), while the env var is honored
# by every version.
ZIG_MAJOR="$(echo "${ZIG_VERSION}" | cut -d. -f1)"
ZIG_MINOR="$(echo "${ZIG_VERSION}" | cut -d. -f2)"
if [ "${ZIG_MAJOR}" -gt 0 ] || [ "${ZIG_MINOR}" -ge 16 ]; then
	export ZIG_GLOBAL_CACHE_DIR=/tmp/offline-cache
else
	BUILD_ARGS="${BUILD_ARGS} --system /tmp/offline-cache/p"
fi
CURRENT_ZIG_VERSION=$(zig version 2>/dev/null || true)
if [ "$CURRENT_ZIG_VERSION" != "$ZIG_VERSION" ]; then
	echo "Installing Zig ${ZIG_VERSION}..."
	ZIG_URL="https://ziglang.org/download/${ZIG_VERSION}/${ZIG_PACKAGE_NAME}.tar.xz"
	rm -rf /opt/zig*
	unlink /usr/local/bin/zig || true
	wget "${ZIG_URL}" -O /tmp/zig-linux.tar.xz
	tar -xJf /tmp/zig-linux.tar.xz -C /opt
	ln -s "/opt/${ZIG_PACKAGE_NAME}/zig" /usr/local/bin/zig
	echo "Zig ${ZIG_VERSION} installed successfully"
else
	echo "Zig ${ZIG_VERSION} is already installed, skipping installation"
fi

(
	cd "ghostty-${GHOSTTY_VERSION}"
	if [ "${ZIG_MAJOR}" -gt 0 ] || [ "${ZIG_MINOR}" -ge 17 ]; then
		# 0.17's standalone `zig fetch` stores tarballs with the upstream top-level
		# directory still nested, which the following `zig build` rejects as a hash
		# mismatch. `zig build --fetch` fills the cache in the layout the build
		# expects and also resolves lazy/transitive dependencies.
		zig build --fetch=all ${BUILD_ARGS}
	else
		ZIG_GLOBAL_CACHE_DIR=/tmp/offline-cache ./nix/build-support/fetch-zig-cache.sh
	fi
	zig build ${BUILD_ARGS}
)
