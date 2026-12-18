#!/bin/sh
# release.yml 的包元数据断言契约：
#   - 24.10 ipk：control.tar.gz 里的 Version: 字段
#   - 25.12 apk v3：apk-tools 3.x adbdump 的 info: 块输出的是 version:
#     （不是 pkgver；src/apk_adb.c 的 ADBI_PI_VERSION -> "version"），
#     且 info.depends 里也有 version:，只能取 info: 下 2 空格缩进的顶层字段
#   - 老式 apk tar + .PKGINFO 的 pkgver = 仍可兜底
#   - “adbdump 不可用”与“adbdump 输出里解析不到 version”是两种不同错误
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
READER="$ROOT/scripts/read-package-version.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

[ -f "$READER" ] || { echo 'FAIL: scripts/read-package-version.sh is missing' >&2; exit 1; }
grep -q 'Assert artifact metadata carries the full version' "$ROOT/.github/workflows/release.yml" || {
	echo 'FAIL: release workflow lost the metadata assertion step' >&2
	exit 1
}
grep -q 'scripts/read-package-version.sh' "$ROOT/.github/workflows/release.yml" || {
	echo 'FAIL: release workflow does not use scripts/read-package-version.sh' >&2
	exit 1
}

failed=0

expect_ok() {
	_name="$1"; _want="$2"; _file="$3"; _apk_bin="${4:-}"
	_out="$(sh "$READER" "$_file" "$_apk_bin" 2>"$TMP/err")" || {
		echo "FAIL: $_name exited non-zero: $(cat "$TMP/err")" >&2
		failed=1
		return
	}
	if [ "$_out" != "$_want" ]; then
		echo "FAIL: $_name returned '$_out', expected '$_want'" >&2
		failed=1
	else
		echo "PASS: $_name -> $_out"
	fi
}

expect_fail() {
	_name="$1"; _needle="$2"; _forbid="${3:-}"; _file="$4"; _apk_bin="${5:-}"
	if _out="$(sh "$READER" "$_file" "$_apk_bin" 2>"$TMP/err")"; then
		echo "FAIL: $_name unexpectedly succeeded: $_out" >&2
		failed=1
		return
	fi
	if ! grep -q "$_needle" "$TMP/err"; then
		echo "FAIL: $_name error did not mention '$_needle': $(cat "$TMP/err")" >&2
		failed=1
		return
	fi
	if [ -n "$_forbid" ] && grep -q "$_forbid" "$TMP/err"; then
		echo "FAIL: $_name error misreported '$_forbid': $(cat "$TMP/err")" >&2
		failed=1
		return
	fi
	echo "PASS: $_name -> $(tr '\n' ' ' < "$TMP/err")"
}

# 1) apk v3：adbdump 输出结构按 apk-tools 3.0.2 serialize_yaml.c 构造。
cat > "$TMP/adbdump-sample.txt" <<'EOF'
#%SCHEMA: 00000002
# ADB block, size: 2048, compat: 0, ver: 0
info:
  name: luci-app-upnp-nat-relay
  version: 1.3.17-r5
  arch: x86_64
  description: 'UPnP NAT Relay for OpenWrt'
  license: GPL-3.0
  installed-size: 1.2 MiB
  depends:
    # 2 items
    - name: luci-base
      version: 26.342.72844~3e7785d
    - name: miniupnpc
      version: 2.2.8-r1
paths:
  - path: /usr/bin/upnp-nat-relay
    type: file
EOF
cat > "$TMP/fake-apk" <<EOF
#!/bin/sh
[ "\$1" = "adbdump" ] || exit 1
cat "$TMP/adbdump-sample.txt"
EOF
chmod +x "$TMP/fake-apk"
printf 'ADBd fake container, not a tar archive\n' > "$TMP/sample.apk"

expect_ok 'apk v3 adbdump info.version' '1.3.17-r5' "$TMP/sample.apk" "$TMP/fake-apk"

# 2) 老式 apk（tar + .PKGINFO）的 pkgver 兜底，不依赖 apk 可执行文件。
mkdir -p "$TMP/legacy"
printf 'pkgname = luci-app-upnp-nat-relay\npkgver = 1.3.17-r5\n' > "$TMP/legacy/.PKGINFO"
tar -czf "$TMP/legacy.apk" -C "$TMP/legacy" .PKGINFO
expect_ok 'legacy apk .PKGINFO pkgver' '1.3.17-r5' "$TMP/legacy.apk"

# 3) adbdump 不可用：错误文案必须明确是工具缺失。
expect_fail 'apk without adbdump binary' 'adbdump is unavailable' 'cannot parse version' "$TMP/sample.apk"

# 4) adbdump 可运行但输出里没有 info.version：必须是“无法解析”，不能误报工具缺失。
cat > "$TMP/fake-apk-no-version" <<'EOF'
#!/bin/sh
[ "$1" = "adbdump" ] || exit 1
printf '%s\n' '#%SCHEMA: 00000002' 'info:' '  name: luci-app-upnp-nat-relay' '  depends:' '    - name: luci-base' '      version: 9.9.9'
EOF
chmod +x "$TMP/fake-apk-no-version"
expect_fail 'adbdump output without info.version' 'cannot parse version' 'adbdump is unavailable' "$TMP/sample.apk" "$TMP/fake-apk-no-version"

# 5) ipk：24.10 的 gzip tar（./control.tar.gz）解析 control 里的 Version。
mkdir -p "$TMP/ipk"
cat > "$TMP/ipk/control" <<'EOF'
Package: luci-app-upnp-nat-relay
Version: 1.3.17-r5
Architecture: all
EOF
tar -czf "$TMP/control.tar.gz" -C "$TMP/ipk" ./control
tar -czf "$TMP/sample.ipk" -C "$TMP" ./control.tar.gz
expect_ok 'ipk control.tar.gz Version' '1.3.17-r5' "$TMP/sample.ipk"

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: ipk and apk metadata parsing follow the real archive formats (info.version, legacy pkgver, distinct errors)'
