#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
VIEWS="$ROOT/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay"
WIZARD="$VIEWS/wizard.js"
OPENCLASH="$VIEWS/openclash.js"
SETTINGS="$VIEWS/settings.js"

failed=0

# O-7：只读页必须真的不渲染默认保存/应用/重置栏。
for handler in handleSave handleSaveApply handleReset; do
	if ! grep -Eq "^	$handler: null,?" "$OPENCLASH"; then
		echo "FAIL: OpenClash read-only page does not disable $handler" >&2
		failed=1
	fi
done

# B4：不得再提供“自动写入 OpenClash 规则”的入口或调用。
if grep -q 'Automatically write rules' "$WIZARD"; then
	echo 'FAIL: wizard still offers the unsupported OpenClash auto write mode' >&2
	failed=1
fi
if grep -Eq 'setup-openclash|callSetupOpenclash' "$WIZARD"; then
	echo 'FAIL: wizard still calls the unsupported setup-openclash RPC' >&2
	failed=1
fi
if grep -q "value: 'auto'" "$WIZARD"; then
	echo 'FAIL: wizard still lists an auto OpenClash mode value' >&2
	failed=1
fi
if ! grep -q 'requireSuccess' "$WIZARD"; then
	echo 'FAIL: wizard ignores RPC success:false results' >&2
	failed=1
fi

# 关闭自动同步必须同步停止服务，而不是只提示“已停止”。
grep -q 'callServiceStop' "$SETTINGS" || {
	echo 'FAIL: settings page does not stop the service when automatic sync is disabled' >&2
	failed=1
}

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: read-only pages hide the default save bar and wizard/settings results are reported truthfully'
