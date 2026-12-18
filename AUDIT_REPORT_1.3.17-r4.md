# luci-app-upnp-nat-relay 1.3.17-r4 全量审计报告

- 审计对象：`hello-yunshu/luci-app-upnp-nat-relay`
- 审计提交：`8a0fae9accd3e2153bc5249a845b108fc8aaa54e`（`main`，2026-11-27）
- 版本来源：仓库 `VERSION=1.3.17`，`PKG_RELEASE=4`，预期发版号 `v1.3.17-4`
- 审计日期：2026-12-18
- 审计方式：只读。未改代码、未 push、未打 tag、未在 PR 留言；临时文件均在 `/tmp`，审计结束已清理。

## 一、结论

**当前不具备发版条件。** 共发现 7 个阻断项，其中 3 个已用实际产物或本地复现证实，1 个是本仓库自身 UI 门禁未通过，1 个是升级路径缺陷，2 个是安全/功能缺陷。

阻断项摘要：

| 编号 | 阻断项 | 性质 | 证据强度 |
|---|---|---|---|
| B1 | 发布产物版本号丢失：实际包版本为 `4`，不是 `1.3.17-r4` | 打包/升级 | 已用 CI 产物证实 |
| B2 | 干跑模式仍会通过快速恢复安装 DNAT 规则 | 安全/行为 | 已本地复现 |
| B3 | exact SHA 的 Real LuCI UI Gate 为红，且无人工/实机验收记录 | 发布证据 | Actions API 证实 |
| B4 | 向导 OpenClash auto 与自动配置失败被静默当作成功 | 功能/文案 | 代码与测试静态证实 |
| B5 | OpenClash 只读页出现默认保存栏，违反 O-7 可否决项 | UI 规范 | 代码与 LuCI 框架静态证实 |
| B6 | `restrict_to_subnet=1` 但子网为空时对所有内网 IP 放行 | 安全默认 | 已本地复现 |
| B7 | 升级后服务不会自动恢复/运行新版本 | 升级路径 | 代码与 OpenWrt 打包规则静态证实 |

修完 B1–B7，并补齐 exact-SHA 的 UI 门禁与人工/实机复核后，才建议进入“可发布”评审。

## 二、验收要求从哪里推导

本轮没有预设问题清单，验收基线来自仓库自身：

1. **版本与发布流程**：`VERSION` + `PKG_RELEASE` 生成 tag `v1.3.17-4`；[release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L38-L40) 负责推导 tag，[release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L204-L253) 负责发布 ipk/apk 与 `sha256sums.txt`。
2. **UI 验收**：[UI_DESIGN_SPEC.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L226-L231) E-2 要求“exact SHA Actions 成功 + 产物 SHA-256 + 截图 + 人工逐行审阅 + 设备实机回看”；E-3 明确“未终结 job 不计为通过”。O-7 是可否决项（[L100-L101](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L100-L101)、[L255](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L255)）。
3. **行为契约**：README 明确“干跑模式（只读取，不写入规则）”（[README.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/README.md#L57-L64)）、默认允许 40000-65535、拒绝低位端口、限制到下游子网等安全默认。
4. **升级/安装**：`conffiles` 保留 `/etc/config/upnp_nat_relay`；发布说明承诺“opkg/apk 自动检测升级并保留 UCI 配置”（[release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L226-L230)）。
5. **测试门禁**：`proxy-compatibility.yml` 运行全部 shell 契约测试；`real-luci-ui.yml` 运行 zh_cn/en 两套真实 LuCI 容器矩阵。
6. **文档一致性**：README、CHANGELOG、默认 UCI、UI 文案、包描述应对应实际行为。

## 三、实测结果（原始命令与结论）

### 3.1 可实跑部分

环境：Linux x86_64，Node v22.23.4，Python 3.13.5，ShellCheck 0.11.0；**无 docker、nft、uci、opkg、apk、make、busybox、OpenWrt 实机**。

| 命令 | 结果 |
|---|---|
| `for t in tests/*.sh; do sh "$t"; done` | 12 个契约测试全部 PASS；`tests/real-luci-ui-provision.sh` 因缺 docker 失败（它是容器辅助脚本，不是独立测试） |
| `python3 tests/proxy-upstream-policy.py` | 5/5 PASS |
| `sh -n` 三个 shell 文件 | 全部通过 |
| `node --check` 8 个 JS + 公共 JS | 全部通过 |
| `shellcheck -s sh -S warning` | 仅 `local` 的 POSIX 警告、SC1083 case 模式误报、SC2034 init 常量；无阻断级问题 |

> 注意：这些测试通过**不能**证明 B1–B7 不存在。它们大多是静态 grep 或桩件测试，且关键路径没有被覆盖（见 3.4）。

### 3.2 exact-SHA CI 门禁

对 `8a0fae9` 的 Actions 查询结果：

- `Build and Release`：**success**（06:24–06:32）
- `Proxy compatibility canary`：**success**
- `Real LuCI UI Gate`：**failure**（1h21m）

UI Gate 的两个 job：

| job | 结论 | steps | 时间 |
|---|---|---|---|
| `real-luci-ui (zh_cn)` | success | 16 | 07:11–07:45 |
| `real-luci-ui (en)` | failure | **0** | 06:24–07:09 |

en job 的失败注解是：

> The hosted runner lost communication with the server. Anything in your workflow that terminates the runner process, starves it for CPU/Memory, or blocks its network access can cause this error.

zh_cn 侧实际数字：`VISUAL_MATRIX 1686/1686 pass`、`WIZARD_MODE_MATRIX 420/420 pass`、`WIZARD_FLOW_MATRIX 2100/2100 pass`。也就是说，**中文半场是绿的，英文半场没有有效证据**。按 E-3，该 job 不能算通过；按 E-2，整个 run 不是 exact-SHA 成功。最近四次 UI Gate（r4 准备、multiline 修复、centralize 版本源）全部为红，最后一次绿是 2026-11-25 的 `fix(sh): keep the relay POSIX-compatible`。

### 3.3 发布产物版本（B1）

从 `Build and Release` 运行 `45951636591` 下载产物：

```
./apk/luci-app-upnp-nat-relay-4.apk
./ipk/luci-app-upnp-nat-relay_4_all.ipk
```

ipk 的 control：

```
Package: luci-app-upnp-nat-relay
Version: 4
```

包内替换结果：

```
SCRIPT_VERSION=""
RPCD_VERSION=""
var FOOTER_VERSION = '-r4';
```

对比已发布的 `v1.3.17-3`：

```
Version: 1.3.17-r3
SCRIPT_VERSION="1.3.17"
```

结论：CI 构建“成功”，但产物版本号丢成 `4`，tag 仍会是 `v1.3.17-4`。这不是显示问题，会破坏 opkg/apk 的版本比较与后续升级路径。

### 3.4 干跑模式复现（B2）

用仓库脚本原函数 + 桩件执行（`cfg_dry_run=1`，缓存有效）：

```
cfg_dry_run=1
LOG_INFO: Fast restore: 1 DNAT rules restored from cache atomically
NFT_APPLIED_CACHE=tcp|40001|192.0.2.1:wan

NFT_CALL: nft -c -f /tmp/upnp-nft-replace.XXXXXX
NFT_CALL: nft -f /tmp/upnp-nft-replace.XXXXXX

flush chain inet upnp_nat_relay prerouting
add rule inet upnp_nat_relay prerouting iifname "wan" tcp dport 40001 dnat ip to 192.0.2.1:40001 comment "upnp_nat_relay_dnat"
```

干跑模式仍调用了 `nft -f` 安装 DNAT，并写入 fingerprint 缓存。

### 3.5 子网限制 fail-open 复现（B6）

用 `filter_mapping` 原函数：

```
subnet='' restrict=1        -> accept|
subnet=192.168.3.0/24 restrict=1 -> reject|internal_ip_not_in_allowed_subnet
```

即：只要子网为空，`restrict_to_subnet=1` 就变成“全部允许”，与安全默认相反。

### 3.6 日志级别筛选复现（非阻断）

用 `logread` 桩件（debug/info/warn/err 各一条）：

```
level=all  -> 4 条
level=warn -> 只有 warn 一条（期望 warn + error）
level=info -> 只有 info 一条（期望 info + warn + error）
```

### 3.7 i18n 统计（非阻断）

运行时抽取 381 条 `_()` 文案；zh_Hans 501 条，POT 494 条。

- zh_Hans 缺失 2 条：
  - `Click "Detect" to check status.`
  - `Zone "%s" already exists. Use "Fix Zone Settings" instead.`
- POT 模板缺失 9 条（其中 7 条 zh 已有，模板未重新生成）。

### 3.8 其他已核实事实

- `gh run delete --help` 没有 `--confirm` 参数；[cleanup.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/cleanup.yml#L43) 使用 `gh run delete "$run_id" --confirm ... || true`，删除会失败但被 `|| true` 吞掉，清理实际未生效。
- 上一版 `v1.3.17-3` 的 `sha256sums.txt` 内容为 `./apk/...`、`./ipk/...`；Release 资产是平铺下载的，用户直接 `sha256sum -c` 会找不到路径。

## 四、阻断项

### B1. 发布产物版本号丢失（P0，阻断）

**证据**

- [Makefile](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/Makefile#L4-L5) 用 `$(dir $(realpath $(lastword $(MAKEFILE_LIST))))../../VERSION` 取版本。仓库内该路径是仓库根 `VERSION`；但 [release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L116-L119) 只把 `package/luci-app-upnp-nat-relay` 复制进 SDK 的 `./package/`，`../../VERSION` 变成 SDK 根 `/builder/VERSION`，不是仓库 `VERSION`。CI 产物因此 `PKG_VERSION` 为空。
- 实际产物：`Version: 4`、`SCRIPT_VERSION=""`、`RPCD_VERSION=""`、`FOOTER_VERSION='-r4'`（见 3.3）。
- 同一构建的 APK 文件名也是 `luci-app-upnp-nat-relay-4.apk`。
- 发布 workflow 没有任何“产物版本 == tag 版本”的断言；`Collect package` 只用 `${PKG_NAME}*` 匹配，所以 `4` 也能通过。

**影响**

- tag `v1.3.17-4` 与包 `Version: 4` 不一致；UI 版本会显示 `4`。
- 从 `1.3.17-r3` 升级到 `4` 后，后续 `1.3.18-r1` 在 opkg 的版本比较中很可能低于 `4`，用户会被卡住无法正常升级。
- ipk 与 apk 两个产物都受影响；且 UI Gate 的 provision 用仓库 `VERSION` 替换，测试看到的是 `1.3.17-r4`，会掩盖该问题。

**最小修复建议**

1. 让包目录自包含：`PKG_VERSION:=$(shell cat $(CURDIR)/VERSION 2>/dev/null || cat $(CURDIR)/../../VERSION 2>/dev/null)`，并在 release workflow 的 `Prepare package source` 中把仓库 `VERSION` 复制到 `./package/$PKG_NAME/VERSION`；或直接把 `VERSION` 放进包目录，根 `VERSION` 作为唯一源并在 CI 里 `cmp` 校验。
2. 在 `Collect package` 后增加断言：
   - ipk：`tar -xzOf <ipk> ./control | grep -qx "Version: $(cat VERSION)-r${PKG_RELEASE}"`
   - apk：文件名必须是 `luci-app-upnp-nat-relay-$(cat VERSION)-r${PKG_RELEASE}.apk`
3. release job 创建 Release 前再核对 tag 与产物版本一致。

**复验方法**

重跑 `Build and Release`（`publish=false`），确认控制文件 `Version: 1.3.17-r4`、两个文件名正确；再在 OpenWrt 容器中装 r3 后升级 r4，确认 `opkg list-installed` 版本为 `1.3.17-r4`，且后续 r5 能被识别为升级。

---

### B2. 干跑模式仍会安装 DNAT（P0，安全/行为）

**证据**

- [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L1027-L1077) 的 `nft_fast_restore` 只校验缓存签名/配置，没有检查 `cfg_dry_run`。
- [do_sync](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L2332-L2347) 在 dry-run 分支之前已经写入 generated cache。
- [do_daemon](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L3244) 启动时无条件调用 `nft_fast_restore`。
- 本地桩件复现见 3.4。

**影响**

用户在维护窗口开启 `dry_run=1`，执行一次 `--sync` 或打开向导，随后重启/重启服务，daemon 会从 dry-run 生成的缓存恢复 DNAT，违反 README 的“只读取，不写入规则”。这是安全敏感功能，不能按“显示问题”排期。

**最小修复建议**

- 在 `nft_fast_restore` 开头（`generated_mapping_cache_valid_no_ttl` 之前或之后）增加：
  ```sh
  [ "${cfg_dry_run}" = "1" ] && { log_debug "Fast restore skipped: dry_run=1"; return 0; }
  ```
- 同时建议 dry-run 不写 `NFT_APPLIED_CACHE`/generated cache，或在 meta 中标记 `dry_run=1` 并让 fast restore 拒绝。
- 新增 `tests/dry-run-no-nft.sh`：桩件断言 dry-run 下不出现 `nft ... -f`/`add rule`。

**复验方法**

`dry_run=1` 执行 `--sync`，再启动 daemon；`nft list table inet upnp_nat_relay` 应为空（或不存在），`NFT_APPLIED_CACHE` 不存在。

---

### B3. exact-SHA UI 门禁为红，且无人工/实机验收（P0，发布证据）

**证据**

- `8a0fae9` 的 `Real LuCI UI Gate` 结论为 `failure`；en job `steps=0`，注解为 runner lost communication；zh_cn job 绿。
- 按 [UI_DESIGN_SPEC.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L226-L231) E-2/E-3：未终结 job 不计为通过，不能把 zh 绿当成整个 UI 验收通过。
- 仓库内没有 exact SHA 的人工逐行审阅记录，也没有设备实机回看记录（E-2 要求）。
- [release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L175-L181) 的 release job 只依赖 `check-version` 和 `build`，**不依赖 UI Gate**；即使 UI Gate 红，手动 publish 仍可发版。

**影响**

当前不能声称“UI 已验收”。这不是已证实的 UI 功能失败，而是发布证据门禁未闭环；同时 release workflow 没有阻止这种状态发版。

**最小修复建议**

1. 在同一 SHA 重跑 `Real LuCI UI Gate`，直到 en/zh 两半都终结为 success；若 runner 仍丢通信，把 en/zh 拆成两个独立 workflow/并发 job，降低单 job 体积（当前每语言证据约 330 MB）。
2. 在 release job 增加门禁：查询 `repos/{repo}/commits/{sha}/check-runs`，要求 `Real LuCI UI Gate` 为 success；不满足则 `exit 1`。
3. 按 E-2 补人工逐行审阅与设备实机记录；不能只凭自动门禁 PASS。

**复验方法**

`gh api repos/hello-yunshu/luci-app-upnp-nat-relay/commits/<sha>/check-runs` 中 UI Gate 为 success；证据目录包含 en/zh 截图、SHA-256、人工审阅表和设备回看记录。

---

### B4. 向导 OpenClash auto / 自动配置失败被静默当作成功（P1，功能/文案）

**证据**

- [wizard.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/wizard.js#L736-L752) 仍提供 `Auto (Automatically write rules)`，并写明“Auto mode will write RETURN rules...”。
- [wizard.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/wizard.js#L1053-L1073) 在 auto 模式调用 `callSetupOpenclash`，但 `rpcWithRetry` 只对网络异常重试，**不会因 `{success:false}` 拒绝**，随后仍弹 “Configuration saved successfully / Auto configuration applied”。
- 后端 [openclash_inbound_bypass_unsupported](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L1456-L1458) 始终返回 `success:false, action:unsupported`。README 也明确“拒绝生成或写入”。
- 同一段还忽略了 `setup-interface` / `fix-zone` 的 `success:false`；自动配置失败也会显示成功。
- 测试假绿：[openclash-inbound-bypass-unsupported.sh](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/tests/openclash-inbound-bypass-unsupported.sh#L109-L113) 和 [runtime-hot-apply-contract.sh](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/tests/runtime-hot-apply-contract.sh#L27-L40) 只扫 `openclash.js`，不扫 `wizard.js`；[real-luci-ui-wizard-flow.cjs](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/tests/real-luci-ui-wizard-flow.cjs#L45) 明确把 auto 模式的网络/防火墙/服务启动排除在覆盖外。

**影响**

用户按向导选择 Auto，期望写 OpenClash 规则；实际什么都没写，却收到成功提示。若接口/区域配置失败，也会被同样的成功提示掩盖。这是“可用路径不可用 + 静默失败”，不能按文案问题排期。

**最小修复建议**

1. 删除向导中的 OpenClash auto 选项（只保留 Off/Prompt），或保留但明确标注“不支持，不会写入”，且不再调用 `setup-openclash`。
2. 对 `setup-interface`、`fix-zone`、`setup-openclash` 的返回值调用 `utils.requireSuccess`，失败时显示具体错误，不显示成功。
3. 把 `wizard.js` 纳入两个契约测试的扫描范围，并新增“auto 模式返回 success:false 时不得出现成功通知”的断言。
4. 同步更新 zh/en 文案与 POT。

**复验方法**

UI Gate 的 wizard-flow 增加 auto 模式用例；mock `setup-openclash` 返回 unsupported，断言页面出现错误/不支持提示，且不出现 “Configuration saved successfully”。

---

### B5. OpenClash 只读页出现默认保存栏（P1，UI 可否决项 O-7）

**证据**

- [openclash.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/openclash.js#L32-L40) 只用 `form.Map` 展示状态和一个“移除遗留规则”按钮，页面自身没有可保存字段。
- 文件末尾（[L113-L122](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/openclash.js#L113-L122)）没有像 [diagnostics.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/diagnostics.js#L45-L47) 那样设置 `handleSave/handleSaveApply/handleReset = null`。
- LuCI `view.addFooter()` 只要三个 handler 任一为真就渲染保存栏；`openclash` 继承默认 handler，因此会渲染可用的 Save / Save & Apply / Reset。
- UI 规范 O-7 是明确的可否决项（[L100-L101](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L100-L101)、[L255](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/docs/UI_DESIGN_SPEC.md#L255)）；现有 visual 测试没有断言只读页不得出现 `.cbi-page-actions`。

**影响**

只读页出现无效保存栏，用户点击会触发无意义的 UCI 保存/应用与页面重载，属于规范否决项。

**最小修复建议**

在 `openclash.js` 末尾补：

```js
handleSave: null,
handleSaveApply: null,
handleReset: null
```

并在 `real-luci-ui-visual.cjs` 增加断言：`openclash` 页面不存在 `.cbi-page-actions`。

**复验方法**

UI Gate 截图中 OpenClash 页面底部无保存栏；DOM 断言通过。

---

### B6. `restrict_to_subnet=1` 但子网为空时 fail-open（P1，安全默认）

**证据**

- [ip_in_subnet](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L723-L745) 在 `_pi_subnet` 为空时直接 `return 0`。
- [filter_mapping](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L814-L819) 只在 `restrict_to_subnet=1` 时调用它；空子网即全部接受。
- [network.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/network.js#L306-L320) 允许清空子网（`rmempty=true`，留空自动探测）；自动探测失败时 `load_config` 保持空值。
- 本地复现见 3.5。

**影响**

`restrict_to_subnet` 的设计目的是阻止 DNAT 指向下游 LAN 之外的地址；空子网时它变成“允许任意内网 IP”，是安全过滤的 fail-open。下游 LAN 上能控制 UPnP 映射的一方可能把目标指到非预期网段。

**最小修复建议**

- 当 `restrict_to_subnet=1` 且子网为空时，`filter_mapping` 应拒绝（`reject|subnet_restriction_unavailable`），而不是放行；或在 `load_config` 用 `bind_ip/netmask` 推导，仍失败则拒绝并在日志中说明。
- 对 `downstream_lan_subnet` 做 CIDR 合法性校验（当前 init 只校验 string）。
- 新增测试：空子网 + restrict=1 → 全部 reject。

**复验方法**

在 UI 清空子网并启用限制，执行 `--dry-run`，所有映射应被拒绝；日志给出原因。

---

### B7. 升级后服务不会自动恢复/运行新版本（P1，升级路径）

**证据**

- [Makefile prerm](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/Makefile#L104-L113) 在卸载/升级前执行 `stop` + `disable`。
- [Makefile postinst](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/Makefile#L94) 在安装/升级后只执行 `enable`，没有 `start`/`restart`。
- ipk（opkg）升级会执行旧包 prerm，因此服务被停掉，postinst 不会拉起；apk 升级通常不执行 pre-deinstall，旧进程继续跑旧二进制，新版本也不会被激活。
- 发布说明承诺升级并保留 UCI（[release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L226-L230)），但没有说明升级会中断转发。
- 仓库没有安装/升级/卸载 E2E 测试；`real-luci-ui` 只把文件复制进容器，不经过 opkg/apk。

**影响**

opkg 用户升级后 relay 停摆，直到重启或手动启动；apk 用户升级后运行的仍是旧进程。对“端口转发”这种基础服务，这是升级路径的功能缺陷。

**最小修复建议**

- 在 postinst 中增加：若 `PKG_UPGRADE=1` 且 `uci -q get upnp_nat_relay.main.enabled` 为 `1`，执行 `restart`；仅在全新安装时执行 `enable`，避免覆盖管理员主动 `disable` 的选择。
- 增加 OpenWrt 容器 E2E：安装 r3 → 升级 r4 → 断言 `status` 为 running、nft 表存在、`SCRIPT_VERSION` 为新版本。
- 发布说明补充升级期间会短暂重启。

**复验方法**

在 24.10 容器用 `opkg install` 先装 r3 再装 r4，检查 `/etc/init.d/upnp_nat_relay status`、`nft list table inet upnp_nat_relay` 和 `--status`；在 25.12 容器用 apk 做同样验证。

## 五、非阻断项（可排期，但建议 r4 一并处理）

| 编号 | 问题 | 证据 | 最小修复 / 复验 |
|---|---|---|---|
| N1 | README/包描述与行为不一致：仍列 `backend`、`auto_config_*`、`upnpc.command`、`custom` section；说日志写 `/tmp/.../upnp-nat-relay.log`；说诊断页有环境/网络/依赖检查；架构图画 OpenClash 规则；Makefile 包描述仍写 “OpenClash RETURN support” | [README.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/README.md#L387)、[README.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/README.md#L397-L445)、[README.md](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/README.md#L225-L227)、[Makefile](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/Makefile#L21-L25) | 删除已移除项；日志改为 syslog；诊断描述对齐实际 Logs 页；包描述去掉 OpenClash RETURN |
| N2 | i18n 不完整：zh 缺 2 条，POT 缺 9 条（7 条 zh 已有但模板未更新） | 见 3.7 | 补 zh 两条；重新生成 POT；UI Gate 增加 i18n 完整性检查 |
| N3 | 日志级别筛选是“等于”而非“不低于”：选 warn 看不到 error，选 info 看不到 warn/error | [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L3278-L3293) `line_priority($0) == min` | 改为 `>= min`；补 shell 测试（见 3.6） |
| N4 | 设置页关闭“Enable Automatic Sync”只改 UCI，却提示“Service has been stopped”；服务要等下一轮才停 | [settings.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/settings.js#L111-L118) | 关闭时调用 `callServiceStop`，成功后再提示停止 |
| N5 | 委托用户打开 OpenClash 页时 `uci.load('openclash')` 无权限（ACL 只给 `upnp_nat_relay`），遗留规则区对非 root 静默消失 | [openclash.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/openclash.js#L35)、[ACL](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/share/rpcd/acl.d/luci-app-upnp-nat-relay.json#L1-L20) | 新增只读 RPC 返回“是否存在遗留 section”，避免开放 openclash UCI 读取 |
| N6 | `Cleanup Old Runs` 使用当前 gh CLI 不存在的 `gh run delete --confirm`，删除失败被无条件忽略，清理实际未生效 | [cleanup.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/cleanup.yml#L43) | 去掉 `--confirm`，加 `--repo "$GITHUB_REPOSITORY"`，失败不要无条件吞掉 |
| N7 | Release 的 `sha256sums.txt` 记录 `./ipk/...`、`./apk/...`，但 Release 资产是平铺的，用户直接校验会找不到文件 | [release.yml](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/.github/workflows/release.yml#L191-L195)、v1.3.17-3 实际文件 | 生成时去掉子目录前缀（或保留目录并说明下载方式） |
| N8 | 大量已不支持的 OpenClash 写入死代码与未使用 helper 仍保留，存在误改后重新启用的风险 | [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L2865-L2869)（`return 1` 后仍有整段写入逻辑）、`nft_add_dnat_rule` 无调用 | 删除死代码或加明确编译期/测试守卫；保留 `openclash_remove_*` 清理逻辑 |
| N9 | 安装时若 `luci.languages.zh_cn` 缺失会写入该全局选项，并**总是** `uci commit luci`，修改了包范围外的全局 LuCI 配置 | [Makefile](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/Makefile#L95-L96) | 改为仅在语言缺失且用户未配置时追加，或移除，交给 luci-i18n 依赖 |
| N10 | 状态/缓存文件非原子写入，`/tmp/upnp_nat_relay` 默认 755/644，可能被并发读到半截 JSON 或被本机其他用户读取 | [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L304-L308)、[write_status](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L1100-L1113) | 写临时文件后 `mv`；`umask 077` 或 `chmod 700/600` |
| N11 | `setup-interface` 无条件覆盖同名接口；`fix-zone` 把已有 zone 的 `network` 直接改成 `upnp_nat_lan`，可能丢掉用户原有网络 | [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L2789-L2800)、[fix_zone](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L2838-L2841) | 覆盖前检测并提示；zone 用 `add_list` 保留原 network |
| N12 | 端口冲突检测用 `index(line, proto)` 子串匹配，注释/接口名里出现 `tcp` 可能误判冲突 | [upnp-nat-relay](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/root/usr/bin/upnp-nat-relay#L867) | 改为按字段/词边界匹配协议，而不是全行子串 |
| N13 | 少量 HTML 注入面：`gateway_value`/`dns_value` 未转义直接进 `innerHTML`；wizard 摘要、mappings 的 `reason` 也走 `innerHTML` | [network.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/network.js#L471-L487)、[mappings.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/mappings.js#L182-L183) | 统一 `escapeHtml`；当前多为管理员/本地输入，非远程可利用，故非阻断 |
| N14 | 测试假绿/覆盖缺口：`runtime-hot-apply-contract.sh` 第 15 行断言 `cfg_openclash_auto_restart` 根本不存在；两个 OpenClash 测试只扫 `openclash.js`；无 dry-run、版本、空子网、O-7、auto apply、升级测试 | [runtime-hot-apply-contract.sh](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/tests/runtime-hot-apply-contract.sh#L15)、[openclash-inbound-bypass-unsupported.sh](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/tests/openclash-inbound-bypass-unsupported.sh#L109-L113) | 按 B1/B2/B4/B5/B6/B7 增加回归；把 wizard.js 纳入扫描 |
| N15 | 概览“OpenWrt Version”徽标使用 `package_manager` 作为状态键，包管理器未知时版本徽标会被误判橙色 | [overview.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/overview.js#L388) | 改为 `statusKey: 'openwrt_version'` |
| N16 | `show_advanced_config` 在设置页描述为“允许 setup 改变网络/防火墙/OpenClash”，实际只控制网络页高级字段显示 | [settings.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/settings.js#L70-L72)、[network.js](file:///workspace/luci-app-upnp-nat-relay-dlsmyqy6/package/luci-app-upnp-nat-relay/htdocs/luci-static/resources/view/upnp-nat-relay/network.js#L285-L287) | 改文案，或真正接到 wizard 的 setup 流程 |
| N17 | 发布/UI 容器使用可变 tag（`ghcr.io/openwrt/sdk:x86_64-v24.10.5`、`openwrt/rootfs:x86_64-24.10.8`），不可复现 | release.yml / real-luci-ui.yml | 固定 digest；在文档记录 |
| N18 | 卸载只靠 prerm stop，若 `clear_on_stop=0` 会留下 nft 规则；`/etc/upnp_nat_relay` 状态不清理 | Makefile / prerm | 卸载时强制清理本插件表与状态目录，或明确文档说明 |

## 六、未验证 / 环境受限项

以下项目**没有**被伪造成通过：

1. **无 OpenWrt 实机 / root / systemd / opkg / apk**：不能实际安装 ipk/apk，不能验证 conffile 保留、prerm/postinst 顺序、procd 启停、升级中断/恢复、UCI 校验、syslog/logread。B1/B7 的结论基于 CI 产物与 OpenWrt 打包规则静态审计；B7 需要容器复验。
2. **无 docker**：不能重跑 Real LuCI UI Gate，也不能复现 OpenClash 页面的真实 DOM/截图；B5 基于 LuCI `view.addFooter` 代码与规范静态判定。exact-SHA 的 zh 证据来自 Actions 产物，en 无有效证据。
3. **无 nft / netns**：不能验证真实 nft 语法、`dnat ip to`、fw4 共存、DNAT 实际转发、冲突检测在真实 ruleset 下的行为。B2 用桩件复现的是“会调用 nft”，不是真实内核转发。
4. **无 SDK / make**：不能用本地 `make` 重建包；B1 使用 Actions 实际构建产物。
5. **无下游路由器 / IGD / OpenClash 运行时**：不能验证 UPnP 映射读取、外部 IP 解析、OpenClash localnetwork 实际行为、`upnpc` 超时/异常输出。
6. **apk 元数据未解包**：只确认文件名 `-4.apk`，未用 apk-tools 检查 `.PKGINFO`/conffiles。
7. **签名/qualification.json**：本仓库发布流程未定义签名或 qualification.json，只有 `sha256sums.txt`；本轮不作为阻断，但也不存在可核对的签名链路。
8. **E-2 的人工逐行审阅与设备实机回看**：仓库内未发现记录，本轮无法替代。

## 七、发布前复验清单

- [ ] **B1**：CI 产物 `Version: 1.3.17-r4`，ipk/apk 文件名与 tag 一致；r3→r4→r5 版本比较正常。
- [ ] **B2**：`dry_run=1` 下 `--sync` + 重启 daemon，nft 表不存在；新增回归测试通过。
- [ ] **B3**：同一 SHA 的 `Real LuCI UI Gate` en/zh 均 success；release workflow 有门禁；人工审阅 + 设备记录齐备。
- [ ] **B4**：向导不再宣称会写 OpenClash；auto 模式 `success:false` 显示错误；wizard.js 纳入契约测试。
- [ ] **B5**：OpenClash 只读页无保存栏；visual 测试断言通过。
- [ ] **B6**：空子网 + `restrict_to_subnet=1` 全部拒绝；回归测试通过。
- [ ] **B7**：opkg/apk 升级后服务 running 且新二进制生效；E2E 通过。
- [ ] 建议同时完成 N1（文档）、N2（i18n）、N3（日志）、N6/N7（CI/校验和）。

## 八、最终判定

**不具备发版条件。** 阻断项为 **B1、B2、B3、B4、B5、B6、B7**。其中 B1 和 B2 必须先修，否则会出现“发出去的包版本错误、干跑模式却真实下发 DNAT”的高风险后果；B3 不修则没有符合本仓自身规范的 UI 验收证据；B4/B5/B6/B7 分别对应功能、UI 可否决项、安全默认和升级路径，均不应留到下一版。

修完上述阻断项并完成 exact-SHA UI 门禁、人工审阅和设备复验后，再按 `v1.3.17-4` 重新走发布流程。

## 附录：原始命令与输出摘录

### A. 本地环境与契约测试

```text
$ uname -a
Linux team-10-6fzg4 6.18.5 #1 SMP ... x86_64 GNU/Linux
$ node --version
v22.23.4
$ python3 --version
Python 3.13.5
$ shellcheck --version
0.11.0
$ command -v docker nft uci opkg apk make busybox
（均无）
```

```text
$ for t in tests/*.sh; do sh "$t"; done
tests/fw4-detection-timeout.sh                          PASS
tests/log-output-bounded.sh                             PASS
tests/log-repeat-suppression.sh                         PASS
tests/network-auto-detect-throttle.sh                   PASS
tests/network-cache-age.sh                              PASS
tests/nft-atomic-rebuild.sh                             PASS
tests/openclash-inbound-bypass-unsupported.sh           PASS
tests/openclash-status-cache-freshness.sh               PASS
tests/real-luci-ui-provision.sh                         FAIL (missing host command: docker)
tests/reload-enable-transitions.sh                      PASS
tests/runtime-hot-apply-contract.sh                     PASS
tests/uci-deny-port-list-contract.sh                    PASS
tests/uci-multiline-value-contract.sh                   PASS
```

`real-luci-ui-provision.sh` 是容器辅助脚本，不是独立测试；它失败只说明本机无 docker。

```text
$ python3 tests/proxy-upstream-policy.py
Ran 5 tests in 0.045s
OK

$ sh -n upnp-nat-relay && sh -n rpcd/upnp_nat_relay && sh -n init.d/upnp_nat_relay
（全部通过）

$ node --check <8 个 JS 文件>
（全部通过）

$ shellcheck -s sh -S warning ...
SC3043 'local' is undefined（OpenWrt ash/dash 实际支持）
SC1083 case 模式误报
SC2034 init 常量未使用（rc.common 约定）
（无阻断级问题）
```

### B. CI 门禁与产物

```text
8a0fae9 的 Actions：
Build and Release             success
Proxy compatibility canary    success
Real LuCI UI Gate             failure

Real LuCI UI Gate #45951636457：
real-luci-ui (zh_cn)  success  steps=16  07:11–07:45
real-luci-ui (en)     failure  steps=0   06:24–07:09
annotation: The hosted runner lost communication with the server.

zh_cn 矩阵：
VISUAL_MATRIX       1686/1686 pass
WIZARD_MODE_MATRIX   420/420 pass
WIZARD_FLOW_MATRIX  2100/2100 pass
```

```text
Build and Release #45951636591 产物：
./apk/luci-app-upnp-nat-relay-4.apk
./ipk/luci-app-upnp-nat-relay_4_all.ipk

ipk control：
Package: luci-app-upnp-nat-relay
Version: 4

包内：
SCRIPT_VERSION=""
RPCD_VERSION=""
var FOOTER_VERSION = '-r4';

对比 v1.3.17-3：
Version: 1.3.17-r3
SCRIPT_VERSION="1.3.17"
```

### C. 本地复现原始输出

干跑模式（B2）：

```text
cfg_dry_run=1
LOG_INFO: Fast restore: 1 DNAT rules restored from cache atomically
NFT_APPLIED_CACHE=tcp|40001|192.0.2.1:wan

NFT_CALL: nft -c -f /tmp/upnp-nft-replace.XXXXXX
NFT_CALL: nft -f /tmp/upnp-nft-replace.XXXXXX

flush chain inet upnp_nat_relay prerouting
add rule inet upnp_nat_relay prerouting iifname "wan" tcp dport 40001 dnat ip to 192.0.2.1:40001 comment "upnp_nat_relay_dnat"
```

子网限制（B6）：

```text
subnet='' restrict=1              -> accept|
subnet=192.168.3.0/24 restrict=1  -> reject|internal_ip_not_in_allowed_subnet
```

日志级别（N3）：

```text
level=all  -> debug / info / warn / error 四条
level=warn -> 只有 warn（期望 warn + error）
level=info -> 只有 info（期望 info + warn + error）
```

### D. i18n 与 CI 配置

```text
runtime msgids: 381
zh_Hans msgids: 501
POT msgids: 494

zh_Hans 缺失：
  'Click "Detect" to check status.'
  'Zone "%s" already exists. Use "Fix Zone Settings" instead.'

POT 缺失 9 条：
  'Click "Detect" to check status.'
  'Project'
  'Retry the page; if it keeps failing, check the service log.'
  'Technical details'
  'Unable to load OpenClash status'
  'Unable to load configuration'
  'Unable to load mappings'
  'Unable to load status'
  'Zone "%s" already exists. Use "Fix Zone Settings" instead.'
```

```text
$ gh run delete --help
USAGE
  gh run delete [<run-id>] [flags]
（没有 --confirm）
```

上一版 `v1.3.17-3` 的 `sha256sums.txt`：

```text
b3b5...  ./apk/luci-app-upnp-nat-relay-1.3.17-r3.apk
b20f...  ./ipk/luci-app-upnp-nat-relay_1.3.17-r3_all.ipk
```
