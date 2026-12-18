#!/bin/sh
# 回归：dry_run=1 时，upnpc 连续失败达到 failure_grace_count 也不能清空 nft 链。
# 对照组用同一份桩件跑 dry_run=0，证明断言确实能抓到「grace 清理」这条路径。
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
echo 'No IGD UPnP Device found on the network !' >&2
exit 1
EOF

chmod +x "$TMP/bin/uci" "$TMP/bin/nft" "$TMP/bin/upnpc"

cat > "$TMP/dry-uci.txt" <<'EOF'
upnp_nat_relay.main=service
upnp_nat_relay.main.enabled='0'
upnp_nat_relay.main.interval='60'
upnp_nat_relay.main.bind_ifname='lo'
upnp_nat_relay.main.bind_ip='192.0.2.10'
upnp_nat_relay.main.downstream_lan_gateway='192.0.2.1'
upnp_nat_relay.main.downstream_lan_subnet='192.0.2.0/24'
upnp_nat_relay.main.downstream_wan_ip='192.0.2.2'
upnp_nat_relay.main.upstream_wan_if='lo'
upnp_nat_relay.main.allowed_external_ports='40000-65535'
upnp_nat_relay.main.protocols='tcp udp'
upnp_nat_relay.main.failure_grace_count='3'
upnp_nat_relay.main.dry_run='1'
upnp_nat_relay.main.restrict_to_subnet='1'
upnp_nat_relay.main.deny_low_ports='1'
upnp_nat_relay.main.log_level='debug'
upnp_nat_relay.upnpc=backend
upnp_nat_relay.upnpc.timeout='5'
EOF
sed "s/dry_run='1'/dry_run='0'/" "$TMP/dry-uci.txt" > "$TMP/live-uci.txt"

failed=0

# run_sync <uci dump> <status dir> <resources dir>
run_sync() {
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
		"$RELAY" --sync > "$TMP/sync.log" 2>&1 || true
}

status_failure_count() {
	sed -n 's/.*"failure_count":\([0-9]*\).*/\1/p' "$1/status.json" 2>/dev/null | head -n1
}

assert_no_flush() {
	if grep -Eq '(^| )flush( |$)|(^| )-f( |$)' "$TMP/calls"; then
		echo "FAIL: $1 wrote/flushed nft rules; dry-run must stay read-only" >&2
		cat "$TMP/calls" >&2
		failed=1
	fi
}

# 1) dry_run=1：连续 3 次失败必须触发 grace 计数，但不得 flush nft。
rm -rf "$TMP/status-dry" "$TMP/res-dry"
mkdir -p "$TMP/status-dry"
: > "$TMP/calls"
for round in 1 2 3; do
	run_sync "$TMP/dry-uci.txt" "$TMP/status-dry" "$TMP/res-dry"
done
assert_no_flush 'dry-run grace path'
count="$(status_failure_count "$TMP/status-dry")"
if [ "$count" != 3 ]; then
	echo "FAIL: dry-run did not reach failure_grace_count=3 (status failure_count='${count}')" >&2
	cat "$TMP/status-dry/status.json" >&2 || true
	failed=1
fi
for cache in \
	"$TMP/res-dry/cache/generated_accept.v1.txt" \
	"$TMP/res-dry/cache/generated_mapping_cache.v1.meta" \
	"$TMP/res-dry/cache/nft_applied_fingerprint.v1.txt"; do
	if [ -e "$cache" ]; then
		echo "FAIL: dry-run grace path wrote a rule cache: $cache" >&2
		failed=1
	fi
done
if [ ! -s "$TMP/status-dry/log_state/grace_cleared" ]; then
	echo 'FAIL: dry-run never entered the grace branch; the guard is untested' >&2
	failed=1
fi
if [ "$failed" -eq 0 ]; then
	echo "  dry-run: failure_count=${count}, nft flush/-f calls=$(grep -Ec '(^| )flush( |$)|(^| )-f( |$)' "$TMP/calls" || true)"
fi

# 2) 对照：同样 3 次失败、dry_run=0，必须真的 flush 并清零计数。
rm -rf "$TMP/status-live" "$TMP/res-live"
mkdir -p "$TMP/status-live"
: > "$TMP/calls"
for round in 1 2 3; do
	run_sync "$TMP/live-uci.txt" "$TMP/status-live" "$TMP/res-live"
done
if ! grep -q 'flush chain inet upnp_nat_relay prerouting' "$TMP/calls"; then
	echo 'FAIL: live grace path never flushed the chain; the dry-run assertion cannot detect a regression' >&2
	cat "$TMP/calls" >&2
	failed=1
fi
count="$(status_failure_count "$TMP/status-live")"
if [ "$count" != 0 ]; then
	echo "FAIL: live grace path did not reset failure_count (got '${count}')" >&2
	failed=1
fi
if [ "$failed" -eq 0 ]; then
	echo "  live control: nft flush chain calls=$(grep -c 'flush chain inet upnp_nat_relay prerouting' "$TMP/calls" || true), failure_count=0"
fi

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: dry-run keeps failure_grace_count from flushing nft rules and from resetting the failure counter, while a live sync still flushes at grace'
