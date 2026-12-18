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

# 只取版本解析与断言这一段，放进临时 make 工程里真正执行一次，而不是 grep 文字。
awk '
	/^PKG_VERSION_FILE:=/ { copy = 1 }
	copy { print }
	copy && /^endif$/ { count++; if (count == 2) exit }
' "$MAKEFILE" > "$TMP/version.mk"
grep -q '^PKG_VERSION_FILE:=' "$TMP/version.mk" || {
	echo 'FAIL: Makefile no longer resolves PKG_VERSION from a version file' >&2
	exit 1
}
cat >> "$TMP/version.mk" <<'EOF'

print-version:
	@printf '%s\n' '$(PKG_VERSION)'
EOF

REPO_VERSION="$(cat "$ROOT/VERSION")"
case "$REPO_VERSION" in
	[0-9]*.[0-9]*.[0-9]*) ;;
	*) echo "FAIL: repository VERSION is not x.y.z: $REPO_VERSION" >&2; exit 1 ;;
esac

# 布局 A：源码树（包目录没有 VERSION，回退到仓库根 VERSION）。
mkdir -p "$TMP/in-tree/package/luci-app-upnp-nat-relay"
cp "$TMP/version.mk" "$TMP/in-tree/package/luci-app-upnp-nat-relay/Makefile"
cp "$ROOT/VERSION" "$TMP/in-tree/VERSION"
got="$(make -s -C "$TMP/in-tree/package/luci-app-upnp-nat-relay" print-version)"
if [ "$got" != "$REPO_VERSION" ]; then
	echo "FAIL: in-tree build resolved version '$got', expected '$REPO_VERSION'" >&2
	exit 1
fi

# 布局 B：SDK 构建（CI 把 VERSION 复制进包目录，仓库根不存在）。
mkdir -p "$TMP/sdk/package/luci-app-upnp-nat-relay"
cp "$TMP/version.mk" "$TMP/sdk/package/luci-app-upnp-nat-relay/Makefile"
cp "$ROOT/VERSION" "$TMP/sdk/package/luci-app-upnp-nat-relay/VERSION"
got="$(make -s -C "$TMP/sdk/package/luci-app-upnp-nat-relay" print-version)"
if [ "$got" != "$REPO_VERSION" ]; then
	echo "FAIL: SDK build resolved version '$got', expected '$REPO_VERSION'" >&2
	exit 1
fi

# 布局 C：两份 VERSION 都不存在时必须失败，不能退化成空版本。
mkdir -p "$TMP/missing/package/luci-app-upnp-nat-relay"
cp "$TMP/version.mk" "$TMP/missing/package/luci-app-upnp-nat-relay/Makefile"
if make -s -C "$TMP/missing/package/luci-app-upnp-nat-relay" print-version >"$TMP/missing.out" 2>&1; then
	echo 'FAIL: a package with no VERSION file still built' >&2
	exit 1
fi
grep -q 'PKG_VERSION is empty' "$TMP/missing.out" || {
	echo 'FAIL: missing VERSION did not fail with the version assertion' >&2
	cat "$TMP/missing.out" >&2
	exit 1
}

# 布局 D：VERSION 只有一个 revision（历史上的 `Version: 4` 退化）必须失败。
mkdir -p "$TMP/bare/package/luci-app-upnp-nat-relay"
cp "$TMP/version.mk" "$TMP/bare/package/luci-app-upnp-nat-relay/Makefile"
printf '4\n' > "$TMP/bare/package/luci-app-upnp-nat-relay/VERSION"
if make -s -C "$TMP/bare/package/luci-app-upnp-nat-relay" print-version >"$TMP/bare.out" 2>&1; then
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

echo 'PASS: package version resolves from VERSION in both layouts and rejects empty/bare revisions'
