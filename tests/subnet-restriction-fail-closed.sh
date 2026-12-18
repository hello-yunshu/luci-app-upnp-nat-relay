#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
RELAY="$ROOT/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

for function in ip_in_subnet protocol_allowed port_in_range port_in_deny_list filter_mapping; do
	awk -v name="$function" '
		$0 == name "() {" { copying = 1 }
		copying { print }
		copying && $0 == "}" { exit }
	' "$RELAY" >> "$TMP/functions.sh"
done

grep -q '^filter_mapping() {' "$TMP/functions.sh" || {
	echo 'FAIL: could not extract the mapping filter' >&2
	exit 1
}

. "$TMP/functions.sh"

cfg_protocols='tcp udp'
cfg_allowed_external_ports='40000-65535'
cfg_deny_ports='22 80 443'
cfg_deny_low_ports=1
cfg_deny_empty_description=0
cfg_restrict_to_subnet=1
cfg_downstream_lan_subnet=''

failed=0

# 空子网 + restrict_to_subnet=1：必须 fail-closed，并明确报配置错误。
result="$(filter_mapping TCP 50001 192.0.2.50 50001 'test')"
[ "$result" = 'reject|downstream_lan_subnet_not_configured' ] || {
	echo "FAIL: empty subnet accepted or mislabeled the mapping: $result" >&2
	failed=1
}

# 直接调用也必须拒绝空子网。
if ip_in_subnet 192.0.2.50 ''; then
	echo 'FAIL: ip_in_subnet accepted an empty subnet' >&2
	failed=1
fi

# 有子网时行为不变。
cfg_downstream_lan_subnet='192.0.2.0/24'
result="$(filter_mapping TCP 50001 192.0.2.50 50001 'test')"
[ "$result" = 'accept|' ] || { echo "FAIL: in-subnet mapping no longer accepted: $result" >&2; failed=1; }

result="$(filter_mapping TCP 50001 198.51.100.9 50001 'test')"
[ "$result" = 'reject|internal_ip_not_in_allowed_subnet' ] || {
	echo "FAIL: out-of-subnet mapping not rejected: $result" >&2
	failed=1
}

# 关闭限制时，空子网不应影响判定。
cfg_restrict_to_subnet=0
cfg_downstream_lan_subnet=''
result="$(filter_mapping TCP 50001 198.51.100.9 50001 'test')"
[ "$result" = 'accept|' ] || {
	echo "FAIL: restrict_to_subnet=0 no longer accepts the mapping: $result" >&2
	failed=1
}

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: an empty downstream subnet fails closed instead of accepting every mapping'
