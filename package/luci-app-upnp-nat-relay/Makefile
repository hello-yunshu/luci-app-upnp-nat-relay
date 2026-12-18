include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-upnp-nat-relay
# 版本号唯一来源是仓库根 VERSION。SDK 构建时 CI 会把该文件复制到包目录内，
# 源码树内构建则回退到仓库根。两条路径都取不到版本时立即失败：PKG_VERSION 为空
# 会让 OpenWrt 产出 `Version: 4` 这样的裸 revision 包，直接破坏升级判断。
# 注意：这里必须用 MAKEFILE_LIST 的**首项**。第 1 行 include 之后末项会是
# $(TOPDIR)/rules.mk，用它解析会落到 TOPDIR（OpenWrt 树里只有小写 version），
# 导致 make defconfig 直接报 PKG_VERSION is empty。
PKG_VERSION_FILE:=$(firstword $(wildcard $(dir $(realpath $(firstword $(MAKEFILE_LIST))))VERSION $(dir $(realpath $(firstword $(MAKEFILE_LIST))))../../VERSION))
PKG_VERSION:=$(strip $(shell cat $(PKG_VERSION_FILE) 2>/dev/null))

ifeq ($(PKG_VERSION),)
$(error PKG_VERSION is empty: no VERSION file next to the package or at the repository root)
endif
ifeq ($(shell printf '%s' '$(PKG_VERSION)' | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' && printf yes),)
$(error PKG_VERSION '$(PKG_VERSION)' is not a full x.y.z version; refusing to build a package labeled with a bare revision)
endif

PKG_RELEASE:=4

PKG_MAINTAINER:=yunshu
PKG_LICENSE:=GPL-3.0

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-upnp-nat-relay
  SECTION:=luci
  CATEGORY:=LuCI
  TITLE:=UPnP NAT Relay - Relay downstream UPnP mappings through upstream NAT
  DEPENDS:=+luci-base +miniupnpc +nftables +coreutils-timeout +flock
  CONFLICTS:=luci-app-upnp-bridge-relay
  PKGARCH:=all
endef

define Package/luci-app-upnp-nat-relay/description
OpenWrt plugin for relaying downstream router UPnP mappings through
upstream NAT with an atomic nftables DNAT table, plus an OpenClash
compatibility report. Includes LuCI web interface with Chinese and
English translations.
endef

define Package/luci-app-upnp-nat-relay/conffiles
/etc/config/upnp_nat_relay
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./root ./htdocs $(PKG_BUILD_DIR)/
endef

define Build/Compile
	mkdir -p $(PKG_BUILD_DIR)/lmo; \
	for po_dir in $(CURDIR)/po/*/; do \
		[ -d "$$$$po_dir" ] || continue; \
		lang=$$$$(basename "$$$$po_dir"); \
		[ "$$$$lang" = "templates" ] && continue; \
		[ -f "$$$$po_dir/upnp-nat-relay.po" ] || continue; \
		lmo_lang="$$$$lang"; \
		[ "$$$$lmo_lang" = "zh_Hans" ] && lmo_lang="zh-cn"; \
		if [ -x "$(STAGING_DIR_HOSTPKG)/bin/po2lmo" ]; then \
			"$(STAGING_DIR_HOSTPKG)/bin/po2lmo" "$$$$po_dir/upnp-nat-relay.po" "$(PKG_BUILD_DIR)/lmo/upnp-nat-relay.$$$$lmo_lang.lmo" || exit 1; \
		else \
			echo "ERROR: po2lmo not found at $(STAGING_DIR_HOSTPKG)/bin; build luci-base/host first" >&2; \
			exit 1; \
		fi; \
	done; \
	sed -i 's/@PKG_VERSION@/$(PKG_VERSION)/g' $(PKG_BUILD_DIR)/root/usr/bin/upnp-nat-relay
	sed -i 's/@PKG_VERSION@/$(PKG_VERSION)/g' $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/upnp_nat_relay
	sed -i 's/@PKG_VERSION@/$(PKG_VERSION)/g; s/@PKG_FULL_VERSION@/$(PKG_VERSION)-r$(PKG_RELEASE)/g' $(PKG_BUILD_DIR)/htdocs/luci-static/resources/upnp-nat-relay/utils.js
	grep -q '^SCRIPT_VERSION="$(PKG_VERSION)"$$' $(PKG_BUILD_DIR)/root/usr/bin/upnp-nat-relay || { echo "ERROR: SCRIPT_VERSION was not stamped with $(PKG_VERSION)" >&2; exit 1; }
	grep -q '^RPCD_VERSION="$(PKG_VERSION)"$$' $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/upnp_nat_relay || { echo "ERROR: RPCD_VERSION was not stamped with $(PKG_VERSION)" >&2; exit 1; }
	grep -q '$(PKG_VERSION)-r$(PKG_RELEASE)' $(PKG_BUILD_DIR)/htdocs/luci-static/resources/upnp-nat-relay/utils.js || { echo "ERROR: FOOTER_VERSION was not stamped with $(PKG_VERSION)-r$(PKG_RELEASE)" >&2; exit 1; }
	if grep -rq -e '@PKG_VERSION@' -e '@PKG_FULL_VERSION@' $(PKG_BUILD_DIR)/root $(PKG_BUILD_DIR)/htdocs; then echo "ERROR: unsubstituted version placeholder left in the package payload" >&2; exit 1; fi
endef

define Package/luci-app-upnp-nat-relay/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/root/usr/bin/upnp-nat-relay $(1)/usr/bin/
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(PKG_BUILD_DIR)/root/etc/config/upnp_nat_relay $(1)/etc/config/
	$(INSTALL_DIR) $(1)/usr/share/upnp_nat_relay
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/root/etc/config/upnp_nat_relay $(1)/usr/share/upnp_nat_relay/config.default
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/root/etc/init.d/upnp_nat_relay $(1)/etc/init.d/
	$(INSTALL_DIR) $(1)/etc/upnp_nat_relay
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/root/usr/libexec/rpcd/upnp_nat_relay $(1)/usr/libexec/rpcd/
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/upnp-nat-relay
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/htdocs/luci-static/resources/view/upnp-nat-relay/*.js $(1)/www/luci-static/resources/view/upnp-nat-relay/
	$(INSTALL_DIR) $(1)/www/luci-static/resources/upnp-nat-relay
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/htdocs/luci-static/resources/upnp-nat-relay/*.js $(PKG_BUILD_DIR)/htdocs/luci-static/resources/upnp-nat-relay/*.css $(1)/www/luci-static/resources/upnp-nat-relay/
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/root/usr/share/luci/menu.d/luci-app-upnp-nat-relay.json $(1)/usr/share/luci/menu.d/
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/root/usr/share/rpcd/acl.d/luci-app-upnp-nat-relay.json $(1)/usr/share/rpcd/acl.d/
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/i18n
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/lmo/*.lmo $(1)/usr/lib/lua/luci/i18n/
endef

define Package/luci-app-upnp-nat-relay/postinst
#!/bin/sh
# 升级后必须让新版本真正生效：opkg 会先经 prerm 停服务，apk 则可能让旧进程继续
# 运行。prerm 在升级时记录原运行状态，这里据此 restart，未运行过的保持停止。
[ -n "$${IPKG_INSTROOT}" ] || { \
	if [ "$${PKG_UPGRADE}" != "1" ] && [ "$$1" != "upgrade" ] && [ -f /etc/config/upnp_bridge_relay ]; then \
		if [ ! -f /etc/config/upnp_nat_relay ] || cmp -s /etc/config/upnp_nat_relay /usr/share/upnp_nat_relay/config.default; then \
			cp -p /etc/config/upnp_bridge_relay /etc/config/upnp_nat_relay 2>/dev/null || true; \
		fi; \
	fi; \
	[ -x /etc/init.d/upnp_bridge_relay ] && /etc/init.d/upnp_bridge_relay stop 2>/dev/null; \
	[ -x /etc/init.d/upnp_bridge_relay ] && /etc/init.d/upnp_bridge_relay disable 2>/dev/null; \
	if uci -q get upnp_nat_relay.main.openclash_auto_restart >/dev/null 2>&1; then \
		uci -q delete upnp_nat_relay.main.openclash_auto_restart && uci -q commit upnp_nat_relay; \
	fi; \
	if [ -x /etc/init.d/upnp_nat_relay ]; then \
		/etc/init.d/upnp_nat_relay enable 2>/dev/null; \
		_nrl_was_running=""; \
		if [ -f /tmp/.upnp_nat_relay_upgrade_running ]; then \
			_nrl_was_running="$$(cat /tmp/.upnp_nat_relay_upgrade_running 2>/dev/null)"; \
			rm -f /tmp/.upnp_nat_relay_upgrade_running; \
		fi; \
		_nrl_enabled="$$(uci -q get upnp_nat_relay.main.enabled 2>/dev/null)"; \
		if [ "$${_nrl_enabled}" = "1" ]; then \
			if [ "$${_nrl_was_running}" = "1" ]; then \
				/etc/init.d/upnp_nat_relay restart 2>/dev/null; \
			elif [ -z "$${_nrl_was_running}" ] && /etc/init.d/upnp_nat_relay status >/dev/null 2>&1; then \
				/etc/init.d/upnp_nat_relay restart 2>/dev/null; \
			fi; \
		fi; \
	fi; \
	uci -q get luci.languages.zh_cn >/dev/null || uci -q set luci.languages.zh_cn='简体中文'; \
	uci -q commit luci; \
	rm -f /tmp/luci-indexcache.*; \
	rm -rf /tmp/luci-modulecache/; \
	/etc/init.d/rpcd reload 2>/dev/null; \
	exit 0; \
}
endef

define Package/luci-app-upnp-nat-relay/prerm
#!/bin/sh
# 升级前无条件记录运行状态：不同包管理器给 prerm 的实参不一致，只依赖参数会漏记。
# 真正卸载时删掉标记，避免泄漏到下一次安装。
[ -n "$${IPKG_INSTROOT}" ] || { \
	if [ -x /etc/init.d/upnp_nat_relay ]; then \
		if /etc/init.d/upnp_nat_relay status >/dev/null 2>&1; then \
			printf '1\n' > /tmp/.upnp_nat_relay_upgrade_running; \
		else \
			printf '0\n' > /tmp/.upnp_nat_relay_upgrade_running; \
		fi; \
		/etc/init.d/upnp_nat_relay stop 2>/dev/null; \
		/etc/init.d/upnp_nat_relay disable 2>/dev/null; \
	fi; \
	case "$$1" in remove|purge) rm -f /tmp/.upnp_nat_relay_upgrade_running ;; esac; \
	rm -f /tmp/luci-indexcache.*; \
	rm -rf /tmp/luci-modulecache/; \
	exit 0; \
}
endef

$(eval $(call BuildPackage,luci-app-upnp-nat-relay))
