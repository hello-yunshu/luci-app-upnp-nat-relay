#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
RELAY="$ROOT/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/bin"

cat > "$TMP/bin/uci" <<'EOF'
#!/bin/sh
case "$1" in
	-q) shift ;;
esac
case "$1" in
	show) cat "$UCI_DUMP"; exit 0 ;;
	commit|set|delete|add) exit 0 ;;
esac
exit 1
EOF

cat > "$TMP/bin/nft" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$NFT_CALLS"
case "$*" in
	"list table inet upnp_nat_relay"|"list chain inet upnp_nat_relay prerouting") exit 0 ;;
	"list ruleset") exit 0 ;;
esac
if [ "$1" = "-c" ] && [ "$2" = "-f" ]; then cat "$3" > "$NFT_BATCH"; exit 0; fi
if [ "$1" = "-f" ]; then cat "$2" > "$NFT_BATCH"; exit 0; fi
exit 0
EOF

cat > "$TMP/bin/upnpc" <<'EOF'
#!/bin/sh
printf '%s\n' " 1 TCP 50001->192.0.2.50:50001 'relay test' 0"
exit 0
EOF

chmod +x "$TMP/bin/uci" "$TMP/bin/nft" "$TMP/bin/upnpc"

cat > "$TMP/dry-uci.txt" <<'EOF'
upnp_nat_relay.main=service
upnp_nat_relay.main.enabled='0'
upnp_nat_relay.main.interval='60'
upnp_nat_relay.main.bind_ifname='eth9'
upnp_nat_relay.main.bind_ip='192.0.2.10'
upnp_nat_relay.main.downstream_lan_gateway='192.0.2.1'
upnp_nat_relay.main.downstream_lan_subnet='192.0.2.0/24'
upnp_nat_relay.main.downstream_wan_ip='192.0.2.2'
upnp_nat_relay.main.upstream_wan_if='eth0'
upnp_nat_relay.main.allowed_external_ports='40000-65535'
upnp_nat_relay.main.protocols='tcp udp'
upnp_nat_relay.main.dry_run='1'
upnp_nat_relay.main.restrict_to_subnet='1'
upnp_nat_relay.main.deny_low_ports='1'
upnp_nat_relay.main.log_level='info'
upnp_nat_relay.upnpc=backend
upnp_nat_relay.upnpc.timeout='5'
EOF
sed "s/dry_run='1'/dry_run='0'/" "$TMP/dry-uci.txt" > "$TMP/live-uci.txt"

failed=0

# run_daemon <uci dump> <status dir> <resources dir>
run_daemon() {
	rm -rf "$2" "$TMP/calls" "$TMP/batch"
	mkdir -p "$2"
	: > "$TMP/calls"
	env UPNP_NAT_RELAY_PATH_PREFIX="$TMP/bin" \
		PATH="$TMP/bin:$PATH" \
		UCI_DUMP="$1" \
		NFT_CALLS="$TMP/calls" \
		NFT_BATCH="$TMP/batch" \
		UPNP_NAT_RELAY_STATUS_DIR="$2" \
		UPNP_NAT_RELAY_RESOURCES_DIR="$3" \
		UPNP_NAT_RELAY_LOCK_FILE="$TMP/relay.lock" \
		UPNP_NAT_RELAY_CHECK_LOCK_FILE="$TMP/check.lock" \
		UPNP_NAT_RELAY_OC_LOCK_FILE="$TMP/oc.lock" \
		"$RELAY" --daemon > "$TMP/daemon.log" 2>&1
}

assert_no_nft_batch() {
	if grep -Eq '(^| )-f( |$)' "$TMP/calls"; then
		echo "FAIL: $1 invoked \`nft -f\`" >&2
		cat "$TMP/calls" >&2
		failed=1
	fi
}

# 1) 空缓存下的 dry_run：不得下发规则，也不得生成任何规则指纹缓存。
run_daemon "$TMP/dry-uci.txt" "$TMP/status-dry" "$TMP/res-dry" || {
	echo 'FAIL: dry-run daemon exited non-zero' >&2
	cat "$TMP/daemon.log" >&2
	failed=1
}
assert_no_nft_batch 'dry-run with an empty cache'
for cache in \
	"$TMP/res-dry/cache/generated_accept.v1.txt" \
	"$TMP/res-dry/cache/generated_mapping_cache.v1.meta" \
	"$TMP/res-dry/cache/nft_applied_fingerprint.v1.txt"; do
	if [ -e "$cache" ]; then
		echo "FAIL: dry-run wrote a rule fingerprint cache: $cache" >&2
		failed=1
	fi
done
if [ ! -f "$TMP/status-dry/log_state/dry_run" ]; then
	echo 'FAIL: dry-run daemon never entered the dry-run branch' >&2
	failed=1
fi

# 2) 同一桩件下的真实同步：必须下发 nft 事务并写入缓存，证明断言不是假绿。
run_daemon "$TMP/live-uci.txt" "$TMP/status-live" "$TMP/res-live" || {
	echo 'FAIL: live daemon exited non-zero' >&2
	cat "$TMP/daemon.log" >&2
	failed=1
}
if ! grep -Eq '(^| )-f( |$)' "$TMP/calls"; then
	echo 'FAIL: live sync never called `nft -f`; the dry-run assertion cannot detect a regression' >&2
	cat "$TMP/calls" >&2
	failed=1
fi
if [ ! -s "$TMP/res-live/cache/generated_accept.v1.txt" ]; then
	echo 'FAIL: live sync did not persist the accepted mapping cache' >&2
	failed=1
fi

# 3) 带着一份「合法」指纹缓存的 dry_run：修复前 fast restore 会直接装回 DNAT。
if [ -s "$TMP/res-live/cache/generated_mapping_cache.v1.meta" ]; then
	mkdir -p "$TMP/res-seeded"
	cp -a "$TMP/res-live/." "$TMP/res-seeded/"
	# 去掉「已应用指纹」，模拟重启后只剩生成缓存：未修复的 fast restore 会重装 DNAT。
	rm -f "$TMP/res-seeded/cache/nft_applied_fingerprint.v1.txt"
	run_daemon "$TMP/dry-uci.txt" "$TMP/status-seeded" "$TMP/res-seeded" || {
		echo 'FAIL: dry-run daemon with a seeded cache exited non-zero' >&2
		cat "$TMP/daemon.log" >&2
		failed=1
	}
	assert_no_nft_batch 'dry-run with a valid fingerprint cache (fast restore)'
else
	echo 'FAIL: live sync produced no fingerprint cache; the fast-restore assertion cannot run' >&2
	failed=1
fi

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: dry-run never applies nft rules or writes rule caches, including fast restore, while a live sync still does'
