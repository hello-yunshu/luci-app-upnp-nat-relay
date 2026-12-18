# UI Gate 的运行时镜像：依赖包（以及非 bootstrap-only 时的 Aurora 主题）由宿主机
# 下载后放进构建上下文，镜像构建阶段以 `--network none` 离线安装，运行期容器
# 不再联网取包、也不安装任何包。
#
# 为什么不在工作流里直接 `opkg install`：GitHub runner 上的 OpenWrt 容器走
# docker 默认桥接网络时，容器内 opkg 下载会稳定失败（`wget returned 4`）；
# 换 host 网络又会让 netifd 改写 runner 自己的 eth0。因此在宿主机用 curl 取包，
# 容器内只做离线安装。
FROM openwrt/rootfs:x86_64-24.10.8

COPY pkgs /tmp/pkgs

RUN set -eu; \
	mkdir -p /var/lock; \
	while IFS= read -r pkg; do \
		[ -n "$pkg" ] || continue; \
		opkg install "/tmp/pkgs/$pkg"; \
	done < /tmp/pkgs/install-order.txt; \
	rm -rf /tmp/pkgs
