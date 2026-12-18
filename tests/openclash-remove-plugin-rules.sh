#!/bin/sh
# OpenClash 清理契约：只删除 comment 为本插件标记的 lan_ac_traffic 规则，
# 外来规则全部保留；uci 删除后索引前移，循环必须继续正确扫描。
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
RELAY="$ROOT/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

extract_function() {
	awk -v name="$1" '
		$0 == name "() {" { copying = 1 }
		copying { print }
		copying && $0 == "}" { exit }
	' "$RELAY" >> "$TMP/functions.sh"
}

extract_function openclash_rule_label
extract_function openclash_remove_plugin_rules

OPENCLASH_RULE_COMMENT="upnp_nat_relay_openclash"

# 有状态 uci 桩件：配置每行一个 section，格式为 comment=<value>；
# delete 会真正删除行，因此后续 section 的 @lan_ac_traffic[N] 索引会前移。
mkdir -p "$TMP/bin"
cat > "$TMP/bin/uci" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-q" ] && shift
cmd="${1:-}"
case "$cmd" in
	get)
		spec="$2"
		case "$spec" in
			openclash.@lan_ac_traffic*)
				rest="${spec#openclash.@lan_ac_traffic[}"
				case "$rest" in
					*\]*) ;;
					*) exit 1 ;;
				esac
				idx="${rest%%]*}"
				suffix="${rest#*]}"
				line="$(sed -n "$((idx + 1))p" "$UCI_STATE")"
				[ -n "$line" ] || exit 1
				case "$suffix" in
					"") printf '%s\n' "openclash"; exit 0 ;;
					".comment") printf '%s\n' "${line#comment=}"; exit 0 ;;
					*) exit 1 ;;
				esac
				;;
		esac
		exit 1
		;;
	delete)
		spec="$2"
		case "$spec" in
			openclash.@lan_ac_traffic*)
				rest="${spec#openclash.@lan_ac_traffic[}"
				case "$rest" in
					*\]*) ;;
					*) exit 1 ;;
				esac
				idx="${rest%%]*}"
				line="$(sed -n "$((idx + 1))p" "$UCI_STATE")"
				[ -n "$line" ] || exit 1
				printf '%s\n' "$cmd $spec" >> "$UCI_LOG"
				sed -i "$((idx + 1))d" "$UCI_STATE"
				exit 0
				;;
		esac
		exit 1
		;;
	commit)
		printf '%s\n' "$cmd $*" >> "$UCI_LOG"
		exit 0
		;;
esac
exit 1
EOF
chmod +x "$TMP/bin/uci"

. "$TMP/functions.sh"

failed=0
: > "$TMP/uci.log"
run_remove() {
	UCI_STATE="$1" UCI_LOG="$TMP/uci.log" PATH="$TMP/bin:$PATH" openclash_remove_plugin_rules
}

assert_state() {
	_name="$1"; _file="$2"; _want="$3"
	_got="$(cat "$_file")"
	if [ "$_got" != "$_want" ]; then
		echo "FAIL: $_name — remaining sections mismatch" >&2
		printf '  expected:\n%s\n  actual:\n%s\n' "$_want" "$_got" >&2
		failed=1
	else
		echo "PASS: $_name (remaining: $(printf '%s' "$_got" | tr '\n' ' '))"
	fi
}

# 1) 混合规则：插件规则与外来规则交错，含连续插件规则；索引前移后仍要删净且不动外来规则。
cat > "$TMP/mixed.state" <<'EOF'
comment=user-rule-a
comment=upnp_nat_relay_openclash
comment=upnp_nat_relay_openclash
comment=user-rule-b
comment=upnp_nat_relay_openclash
comment=user-rule-c
EOF
removed="$(run_remove "$TMP/mixed.state")"
[ "$removed" = "3" ] || { echo "FAIL: mixed rule removal count was '$removed', expected 3" >&2; failed=1; }
assert_state 'mixed rules keep all foreign sections' "$TMP/mixed.state" \
"comment=user-rule-a
comment=user-rule-b
comment=user-rule-c"

# 2) 第二次清理必须幂等：没有插件规则时不删除、不改配置。
before="$(cat "$TMP/mixed.state")"
removed="$(run_remove "$TMP/mixed.state")"
[ "$removed" = "0" ] || { echo "FAIL: second cleanup removed '$removed', expected 0" >&2; failed=1; }
[ "$(cat "$TMP/mixed.state")" = "$before" ] || { echo 'FAIL: second cleanup modified foreign rules' >&2; failed=1; }
echo "PASS: repeated cleanup is idempotent (removed=$removed)"

# 3) 全是插件规则：连续删除到空表。
cat > "$TMP/all-plugin.state" <<'EOF'
comment=upnp_nat_relay_openclash
comment=upnp_nat_relay_openclash
EOF
removed="$(run_remove "$TMP/all-plugin.state")"
[ "$removed" = "2" ] || { echo "FAIL: all-plugin removal count was '$removed', expected 2" >&2; failed=1; }
[ ! -s "$TMP/all-plugin.state" ] || { echo 'FAIL: all-plugin cleanup left sections behind' >&2; failed=1; }
echo "PASS: all plugin rules removed (removed=$removed)"

# 4) 只有外来规则（含无 comment 的 section）：一个都不能删。
cat > "$TMP/foreign-only.state" <<'EOF'
comment=user-rule-a
comment=
comment=user-rule-b
EOF
before="$(cat "$TMP/foreign-only.state")"
removed="$(run_remove "$TMP/foreign-only.state")"
[ "$removed" = "0" ] || { echo "FAIL: foreign-only cleanup removed '$removed', expected 0" >&2; failed=1; }
[ "$(cat "$TMP/foreign-only.state")" = "$before" ] || { echo 'FAIL: foreign-only cleanup modified sections' >&2; failed=1; }
echo "PASS: foreign-only config untouched (removed=$removed)"

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: plugin-only cleanup preserves foreign OpenClash rules through index shifts'
