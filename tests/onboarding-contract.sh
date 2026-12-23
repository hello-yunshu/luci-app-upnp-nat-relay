#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
PKG="$ROOT/package/luci-app-upnp-nat-relay"
RES="$PKG/htdocs/luci-static/resources"
UI="$RES/view/upnp-nat-relay"
ONBOARDING="$RES/upnp-nat-relay/onboarding.js"
OVERVIEW="$UI/overview.js"
SETTINGS="$UI/settings.js"
WIZARD="$UI/wizard.js"
CSS="$RES/upnp-nat-relay/upnp-nat-relay.css"
UTILS="$RES/upnp-nat-relay/utils.js"
ACL="$PKG/root/usr/share/rpcd/acl.d/luci-app-upnp-nat-relay.json"
CONFIG="$PKG/root/etc/config/upnp_nat_relay"
ZH_PO="$PKG/po/zh_Hans/upnp-nat-relay.po"
EN_PO="$PKG/po/en/upnp-nat-relay.po"
POT="$PKG/po/templates/upnp-nat-relay.pot"

fail() { echo "FAIL: $*" >&2; exit 1; }

[ -f "$ONBOARDING" ] || fail 'shared onboarding module is missing'
grep -q "ONBOARDING_SECTION = 'onboarding'" "$ONBOARDING" || fail 'onboarding section name changed'
grep -q "BASIC_GUIDE_ID = 'basic'" "$ONBOARDING" || fail 'basic guide ID missing'
grep -q 'function markSeen' "$ONBOARDING" || fail 'guide dismiss persistence missing'
grep -q 'function resetSeen' "$ONBOARDING" || fail 'guide reset persistence missing'
grep -q 'function setSetupDone' "$ONBOARDING" || fail 'wizard setup completion persistence missing'

grep -q "upnp-nat-relay.onboarding as onboarding" "$OVERVIEW" || fail 'overview does not load onboarding state'
grep -q 'var guideVisible = !basicGuideSeen;' "$OVERVIEW" || fail 'overview guide visibility does not follow persisted state'
grep -q "data-ubr-guide-dismiss" "$OVERVIEW" || fail 'overview guide has no hide control'
grep -q "data-ubr-guide-step" "$OVERVIEW" || fail 'overview guide has no step list'
grep -q "Complete the setup guide below" "$OVERVIEW" || fail 'overview stopped banner does not point at the guide'

grep -q "upnp-nat-relay.onboarding as onboarding" "$SETTINGS" || fail 'settings does not load onboarding state'
grep -q "data-ubr-guide-dismiss" "$SETTINGS" || fail 'settings guide has no hide control'
grep -q "data-ubr-guide-reset" "$SETTINGS" || fail 'settings has no show-guide-again control'
grep -q "_guide_reset" "$SETTINGS" || fail 'settings reset field missing'
grep -q 'handleSaveApply: function' "$SETTINGS" || fail 'native save flow was replaced'

grep -q "upnp-nat-relay.onboarding as onboarding" "$WIZARD" || fail 'wizard does not load onboarding module'
grep -q 'onboarding.setSetupDone()' "$WIZARD" || fail 'wizard does not record setup completion'

grep -q "config guide 'onboarding'" "$CONFIG" || fail 'default config lacks onboarding section'
grep -q "option seen ''" "$CONFIG" || fail 'default config lacks empty seen option'
grep -q "option setup '0'" "$CONFIG" || fail 'default config lacks setup option'
grep -q '"uci": \[ "add", "apply", "confirm", "delete", "order", "rename", "set" \]' "$ACL" || fail 'ACL cannot persist onboarding state through uci'
grep -q '"uci": \[ "changes", "get" \]' "$ACL" || fail 'ACL cannot read onboarding state through uci'

grep -q '\.ubr-guide-next' "$CSS" || fail 'guide card styles missing'
grep -q 'ui=footer-pm-match-7' "$UTILS" || fail 'CSS cache key was not bumped for guide styles'

for po in "$ZH_PO" "$EN_PO" "$POT"; do
	grep -q '^msgid "Hide guide"$' "$po" || fail "PO template missing hide-guide string: $po"
	grep -q '^msgid "Show beginner guide again"$' "$po" || fail "PO template missing show-guide-again string: $po"
	grep -q '^msgid "Start here"$' "$po" || fail "PO template missing start-here string: $po"
done
grep -q '^msgstr "收起引导"$' "$ZH_PO" || fail 'Chinese hide-guide translation missing'
grep -q '^msgstr "重新显示新手引导"$' "$ZH_PO" || fail 'Chinese show-guide-again translation missing'
grep -q '^msgstr "从这里开始"$' "$ZH_PO" || fail 'Chinese start-here translation missing'

echo 'PASS: UPnP onboarding contract'
