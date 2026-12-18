#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
PKG="$ROOT/package/luci-app-upnp-nat-relay"
MAKEFILE="$PKG/Makefile"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

if ! command -v make >/dev/null 2>&1; then
	echo 'SKIP: GNU make is required to evaluate the package version contract' >&2
	exit 77
fi

REPO_VERSION="$(cat "$ROOT/VERSION")"
case "$REPO_VERSION" in
	[0-9]*.[0-9]*.[0-9]*) ;;
	*) echo "FAIL: repository VERSION is not x.y.z: $REPO_VERSION" >&2; exit 1 ;;
esac

# 真实 include 顺序：Makefile 第 1 行是 include $(TOPDIR)/rules.mk。
# 测试不再抽掉这一行，而是搭一个带 rules.mk/package.mk 的假 TOPDIR，
# 直接跑真实的包 Makefile（末尾追加 print-version 目标）。
grep -q '^include $(TOPDIR)/rules.mk$' "$MAKEFILE" || {
	echo 'FAIL: Makefile no longer includes $(TOPDIR)/rules.mk first' >&2
	exit 1
}
grep -Fq '$(firstword $(MAKEFILE_LIST))' "$MAKEFILE" || {
	echo 'FAIL: version path must resolve from the first MAKEFILE_LIST entry, not the last' >&2
	exit 1
}

# make_pkg_tree <根目录> [package-version] [root-version]
make_pkg_tree() {
	_top="$1"
	mkdir -p "$_top/rules.d" "$_top/package/luci-app-upnp-nat-relay"
	printf '%s\n' '# stub rules.mk used by the version contract test' > "$_top/rules.mk"
	printf '%s\n' '# stub package.mk used by the version contract test' > "$_top/rules.d/package.mk"
	cp "$MAKEFILE" "$_top/package/luci-app-upnp-nat-relay/Makefile"
	cat >> "$_top/package/luci-app-upnp-nat-relay/Makefile" <<'EOF'

print-version:
	@printf '%s\n' '$(PKG_VERSION)'
EOF
	[ -n "${2:-}" ] && printf '%s\n' "$2" > "$_top/package/luci-app-upnp-nat-relay/VERSION"
	[ -n "${3:-}" ] && printf '%s\n' "$3" > "$_top/VERSION"
	return 0
}

run_version() {
	make -s -C "$1/package/luci-app-upnp-nat-relay" \
		TOPDIR="$1" INCLUDE_DIR="$1/rules.d" print-version
}

# 布局 A：仓库布局（包目录无 VERSION，仓库根有 VERSION）。
make_pkg_tree "$TMP/repo" '' "$REPO_VERSION"
got="$(run_version "$TMP/repo")"
[ "$got" = "$REPO_VERSION" ] || {
	echo "FAIL: repository layout resolved '$got', expected '$REPO_VERSION'" >&2
	exit 1
}

# 布局 B：OpenWrt 源码树/SDK 布局（TOPDIR 只有小写 version，包目录有 VERSION）。
# 这是审计复现的回归点：TOPDIR 无大写 VERSION 时必须仍能读到包目录 VERSION。
make_pkg_tree "$TMP/tree" "$REPO_VERSION" ''
printf '24.10.8\n' > "$TMP/tree/version"
got="$(run_version "$TMP/tree")"
[ "$got" = "$REPO_VERSION" ] || {
	echo "FAIL: OpenWrt-tree layout resolved '$got', expected '$REPO_VERSION' (TOPDIR has only lowercase version)" >&2
	exit 1
}

# 布局 C：两处都没有 VERSION 时必须失败，不能退化成空版本。
make_pkg_tree "$TMP/missing" '' ''
if run_version "$TMP/missing" >"$TMP/missing.out" 2>&1; then
	echo 'FAIL: a package with no VERSION file still built' >&2
	exit 1
fi
grep -q 'PKG_VERSION is empty' "$TMP/missing.out" || {
	echo 'FAIL: missing VERSION did not fail with the version assertion' >&2
	cat "$TMP/missing.out" >&2
	exit 1
}

# 布局 D：VERSION 只有一个 revision（历史上的 `Version: 4` 退化）必须失败。
make_pkg_tree "$TMP/bare" '4' ''
if run_version "$TMP/bare" >"$TMP/bare.out" 2>&1; then
	echo 'FAIL: a bare revision was accepted as PKG_VERSION' >&2
	exit 1
fi
grep -q 'not a full x.y.z version' "$TMP/bare.out" || {
	echo 'FAIL: bare revision did not fail with the full-version assertion' >&2
	cat "$TMP/bare.out" >&2
	exit 1
}

# 打包阶段必须把版本写进脚本，并留下断言。
grep -q '^SCRIPT_VERSION="@PKG_VERSION@"' "$PKG/root/usr/bin/upnp-nat-relay" || {
	echo 'FAIL: relay script no longer carries a version placeholder' >&2
	exit 1
}
grep -Fq 'SCRIPT_VERSION="$(PKG_VERSION)"' "$MAKEFILE" || {
	echo 'FAIL: Makefile does not assert the stamped SCRIPT_VERSION' >&2
	exit 1
}

# CI 必须把 VERSION 复制进 SDK 并校验产物元数据。
grep -q 'cp "\$GITHUB_WORKSPACE/\$REPO_NAME/VERSION" "./package/\$PKG_NAME/VERSION"' "$ROOT/.github/workflows/release.yml" || {
	echo 'FAIL: release workflow does not copy VERSION into the SDK package' >&2
	exit 1
}
grep -q 'Assert artifact metadata carries the full version' "$ROOT/.github/workflows/release.yml" || {
	echo 'FAIL: release workflow does not assert the artifact version' >&2
	exit 1
}

echo 'PASS: version resolves under the real include order (repo root, package dir) and rejects empty/bare revisions'
