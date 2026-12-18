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

# requireSuccess 必须把后端的可读 message 与 error 代码拼接，不能只显示代码。
UTILS="$ROOT/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/upnp-nat-relay/utils.js"
if command -v node >/dev/null 2>&1; then
	if ! UTILS_JS="$UTILS" node - <<'NODE'
const fs = require('fs');
const source = fs.readFileSync(process.env.UTILS_JS, 'utf8');
const match = source.match(/function requireSuccess\(result\) \{[\s\S]*?\n\}/);
if (!match) {
	console.error('FAIL: utils.js no longer defines requireSuccess as a top-level function');
	process.exit(1);
}
const requireSuccess = new Function('_', match[0] + '\nreturn requireSuccess;')(s => s);
function expectError(input, want) {
	let got = null;
	try { requireSuccess(input); } catch (e) { got = e.message; }
	if (got !== want) {
		console.error(`FAIL: requireSuccess(${JSON.stringify(input)}) -> ${JSON.stringify(got)}, expected ${JSON.stringify(want)}`);
		process.exit(1);
	}
}
expectError({ success: false, error: 'setup_interface_failed', message: 'Interface setup failed' },
	'Interface setup failed (setup_interface_failed)');
expectError({ success: false, error: 'missing_required_config' }, 'missing_required_config');
expectError({ success: false, message: 'Only readable text' }, 'Only readable text');
expectError({ success: false, error: 'same', message: 'same' }, 'same');
expectError({ success: false }, 'service action failed');
expectError(null, 'service action failed');
const ok = requireSuccess({ success: true, value: 1 });
if (!ok || ok.value !== 1) {
	console.error('FAIL: requireSuccess rejected a success:true result');
	process.exit(1);
}
console.log('PASS: requireSuccess joins backend message with error code');
NODE
	then
		echo 'FAIL: requireSuccess message joining contract failed' >&2
		failed=1
	fi
else
	echo 'SKIP: node not available; requireSuccess message joining check skipped'
fi

[ "$failed" -eq 0 ] || exit 1
echo 'PASS: read-only pages hide the default save bar and wizard/settings results are reported truthfully'
