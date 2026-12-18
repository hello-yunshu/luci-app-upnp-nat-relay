#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
MAKEFILE="$ROOT/package/luci-app-upnp-nat-relay/Makefile"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/bin" "$TMP/init.d" "$TMP/etc/config" "$TMP/usr/share/upnp_nat_relay" "$TMP/tmp"

extract_script() {
	awk -v name="$1" '
		$0 == "define Package/luci-app-upnp-nat-relay/" name { copying = 1; next }
		copying && $0 == "endef" { exit }
		copying { print }
	' "$MAKEFILE" | sed 's/\$\$/$/g' > "$2"
}

extract_script postinst "$TMP/postinst.raw"
extract_script prerm "$TMP/prerm.raw"

grep -q 'upnp_nat_relay' "$TMP/postinst.raw" || { echo 'FAIL: postinst not found in Makefile' >&2; exit 1; }
grep -q 'upnp_nat_relay' "$TMP/prerm.raw" || { echo 'FAIL: prerm not found in Makefile' >&2; exit 1; }

rewrite_paths() {
	sed \
		-e "s|/etc/init.d/|$TMP/init.d/|g" \
		-e "s|/etc/config/|$TMP/etc/config/|g" \
		-e "s|/usr/share/upnp_nat_relay/|$TMP/usr/share/upnp_nat_relay/|g" \
		-e "s|/tmp/.upnp_nat_relay_upgrade_running|$TMP/tmp/.upnp_nat_relay_upgrade_running|g" \
		-e "s|/tmp/luci-indexcache\.|$TMP/tmp/luci-indexcache.|g" \
		-e "s|/tmp/luci-modulecache/|$TMP/tmp/luci-modulecache/|g" \
		"$1"
}
rewrite_paths "$TMP/postinst.raw" > "$TMP/postinst"
rewrite_paths "$TMP/prerm.raw" > "$TMP/prerm"

cat > "$TMP/init.d/upnp_nat_relay" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$INIT_CALLS"
if [ "$1" = "status" ]; then
	[ "${SERVICE_RUNNING:-0}" = "1" ]
	exit $?
fi
exit 0
EOF
cp "$TMP/init.d/upnp_nat_relay" "$TMP/init.d/rpcd"
sed -i "s|upnp_nat_relay|rpcd|" "$TMP/init.d/rpcd" 2>/dev/null || true

cat > "$TMP/bin/uci" <<'EOF'
#!/bin/sh
[ "$1" = "-q" ] && shift
case "$1" in
	get)
		case "$2" in
			upnp_nat_relay.main.enabled) printf '%s\n' "${ENABLED:-1}"; exit 0 ;;
			luci.languages.zh_cn) exit 0 ;;
		esac
		exit 1
		;;
	commit|set|delete) exit 0 ;;
esac
exit 1
EOF
chmod +x "$TMP/bin/uci" "$TMP/init.d/upnp_nat_relay" "$TMP/init.d/rpcd"

MARKER="$TMP/tmp/.upnp_nat_relay_upgrade_running"
CALLS="$TMP/calls"
failed=0

run_prerm() {
	_action="$1"
	: > "$CALLS"
	rm -f "$MARKER"
	PATH="$TMP/bin:$PATH" INIT_CALLS="$CALLS" SERVICE_RUNNING="$2" sh "$TMP/prerm" "$_action" >/dev/null 2>&1
}

run_postinst() {
	: > "$CALLS"
	PATH="$TMP/bin:$PATH" INIT_CALLS="$CALLS" ENABLED="$1" SERVICE_RUNNING="$2" sh "$TMP/postinst" "${3:-upgrade}" >/dev/null 2>&1
}

expect_call() {
	grep -qx "$1" "$CALLS" || { echo "FAIL: expected init action '$1' ($2)" >&2; cat "$CALLS" >&2; failed=1; }
}
reject_call() {
	if grep -qx "$1" "$CALLS"; then
		echo "FAIL: unexpected init action '$1' ($2)" >&2
		cat "$CALLS" >&2
		failed=1
	fi
}

# 1) opkg 升级：prerm 先记录运行状态并停服务，postinst 必须重新启动。
run_prerm upgrade 1
if [ "$(cat "$MARKER" 2>/dev/null)" != "1" ]; then
	echo 'FAIL: prerm did not record the running state before stopping on upgrade' >&2
	failed=1
fi
expect_call stop 'prerm must stop the old daemon'
run_postinst 1 0 upgrade
expect_call enable 'postinst must keep the service enabled'
expect_call restart 'opkg upgrade must restart the new version'
reject_call start 'restart is required, not a bare start'
[ -e "$MARKER" ] && { echo 'FAIL: postinst left the upgrade marker behind' >&2; failed=1; }

# 1b) 有些包管理器不给 prerm 传 upgrade 实参：仍必须记录运行状态。
run_prerm '' 1
if [ "$(cat "$MARKER" 2>/dev/null)" != "1" ]; then
	echo 'FAIL: prerm without an explicit upgrade argument did not record the running state' >&2
	failed=1
fi

# 2) opkg 升级但升级前已手动停止：不得擅自启动。
run_prerm upgrade 0
if [ "$(cat "$MARKER" 2>/dev/null)" != "0" ]; then
	echo 'FAIL: prerm did not record the stopped state' >&2
	failed=1
fi
run_postinst 1 0 upgrade
expect_call enable 'postinst must keep the service enabled'
reject_call restart 'stopped-before-upgrade must stay stopped'
reject_call start 'stopped-before-upgrade must stay stopped'

# 3) apk 升级：不执行 prerm，旧进程仍在跑，postinst 必须重启以载入新版本。
rm -f "$MARKER"
run_postinst 1 1 upgrade
expect_call restart 'apk upgrade must restart the still-running old daemon'

# 4) 全新安装：没有旧进程，不得启动。
rm -f "$MARKER"
run_postinst 1 0 install
expect_call enable 'fresh install must enable the service'
reject_call restart 'fresh install must not restart'
reject_call start 'fresh install must not start the daemon'

# 5) 安装时 enabled=0：不得启动。
rm -f "$MARKER"
run_postinst 0 0 install
reject_call restart 'disabled config must not restart'
reject_call start 'disabled config must not start'

# 6) 卸载：不写升级标记。
run_prerm remove 1
expect_call stop 'uninstall must stop the daemon'
if [ -e "$MARKER" ]; then
	echo 'FAIL: uninstall wrote an upgrade marker that could leak into the next install' >&2
	failed=1
fi

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: upgrade restarts the service on opkg and apk, preserves stopped state, and install/uninstall stay inactive'
