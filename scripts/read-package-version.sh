#!/bin/sh
# 读取 OpenWrt 软件包（.ipk / .apk）的版本号，供 release.yml 的元数据断言复用。
# 用法: read-package-version.sh <package-file> [apk-bin]
# 成功时 stdout 输出一行版本号；失败时 stderr 输出具体原因并返回非 0。
set -eu

file="${1:?package file}"
apk_bin="${2:-}"

read_ipk_version() {
	# 24.10 的 ipk 是 gzip tar（./control.tar.gz），老格式才是 ar 容器。
	control="$(tar -xzOf "$1" ./control.tar.gz 2>/dev/null | tar -xzO ./control 2>/dev/null || true)"
	if [ -z "$control" ]; then
		control="$(ar p "$1" control.tar.gz 2>/dev/null | tar -xzO ./control 2>/dev/null || true)"
	fi
	if [ -z "$control" ]; then
		echo "cannot read control metadata from the ipk" >&2
		return 1
	fi
	version="$(printf '%s\n' "$control" | sed -n 's/^Version: //p' | head -1)"
	if [ -z "$version" ]; then
		echo "cannot parse Version from ipk control metadata" >&2
		return 1
	fi
	printf '%s\n' "$version"
}

read_apk_version() {
	# 老式 apk（tar + .PKGINFO）先用 pkgver 兜底。
	version="$(tar -xzOf "$1" .PKGINFO 2>/dev/null | sed -n 's/^pkgver = //p' | head -1 || true)"
	if [ -n "$version" ]; then
		printf '%s\n' "$version"
		return 0
	fi
	if [ -z "$apk_bin" ] || [ ! -x "$apk_bin" ]; then
		echo "apk adbdump is unavailable; apk-tools >= 3 is required to read v3 .apk metadata" >&2
		return 1
	fi
	dump="$("$apk_bin" adbdump "$1" 2>/dev/null || true)"
	if [ -z "$dump" ]; then
		echo "cannot parse version from apk metadata: adbdump produced no output" >&2
		return 1
	fi
	# apk-tools 3.x 的 adbdump 在 info: 块里输出 2 空格缩进的 version:
	# （不是 pkgver）；依赖条目里也有 version:，所以只取 info: 下的顶层字段。
	version="$(printf '%s\n' "$dump" | awk '
		/^info:[[:space:]]*$/ { in_info = 1; next }
		in_info && /^[^[:space:]]/ { in_info = 0 }
		in_info && /^  version:[[:space:]]*/ {
			sub(/^  version:[[:space:]]*/, "")
			sub(/[[:space:]]+$/, "")
			print
			exit
		}
	' | tr -d "'")"
	if [ -z "$version" ]; then
		echo "cannot parse version from apk metadata: info.version not found in adbdump output" >&2
		return 1
	fi
	printf '%s\n' "$version"
}

case "$file" in
	*.ipk) read_ipk_version "$file" ;;
	*.apk) read_apk_version "$file" ;;
	*) echo "unsupported package type: $file" >&2; exit 1 ;;
esac
