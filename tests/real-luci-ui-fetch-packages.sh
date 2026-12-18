#!/usr/bin/env bash
# 在 runner 宿主机上下载 OpenWrt 依赖包，并把依赖顺序写成 install-order.txt。
# 这些包会 COPY 进 UI Gate 镜像，镜像构建与运行阶段都不再联网。
# 用法: real-luci-ui-fetch-packages.sh <dest-dir> <distfeeds-file> <installed-file> <pkg...>
set -euo pipefail

DEST="${1:?dest dir}"
DISTFEEDS="${2:?distfeeds file}"
INSTALLED="${3:?installed package list}"
shift 3
REQUESTED=("$@")
[ "${#REQUESTED[@]}" -gt 0 ] || { echo 'no packages requested' >&2; exit 1; }

command -v curl >/dev/null || { echo 'missing host command: curl' >&2; exit 1; }
command -v python3 >/dev/null || { echo 'missing host command: python3' >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
mkdir -p "$DEST"

feed_count=0
while read -r kind name url; do
	[ "$kind" = "src/gz" ] || continue
	[ -n "${url:-}" ] || continue
	feed_count=$((feed_count + 1))
	if curl -fsSL --retry 3 --retry-all-errors --max-time 120 -o "$TMP/Packages.$feed_count.gz" "$url/Packages.gz"; then
		gzip -dc "$TMP/Packages.$feed_count.gz" > "$TMP/index.$feed_count"
		printf '%s\n' "$url" > "$TMP/url.$feed_count"
	else
		echo "FAIL: cannot fetch package index for $name ($url)" >&2
		exit 1
	fi
done < "$DISTFEEDS"

[ "$feed_count" -gt 0 ] || { echo 'distfeeds file has no src entries' >&2; exit 1; }
ls "$TMP"/index.* >/dev/null 2>&1 || { echo 'no package index could be fetched' >&2; exit 1; }

python3 - "$TMP" "$INSTALLED" "$DEST" "${REQUESTED[@]}" > "$TMP/urls.txt" <<'PY'
import os, re, sys

tmpdir, installed_file, dest_dir = sys.argv[1], sys.argv[2], sys.argv[3]
requested = sys.argv[4:]

entries = {}      # name -> dict
provides = {}     # virtual name -> real name

indexes = sorted(
    (f for f in os.listdir(tmpdir) if re.fullmatch(r'index\.\d+', f)),
    key=lambda f: int(f.split('.')[1]))

for index_name in indexes:
    feed_url = open(os.path.join(tmpdir, 'url.' + index_name.split('.')[1])).read().strip()
    stanzas = []
    current = {}
    with open(os.path.join(tmpdir, index_name), encoding='utf-8', errors='replace') as handle:
        for line in handle:
            line = line.rstrip('\n')
            if not line.strip():
                if current:
                    stanzas.append(current)
                    current = {}
                continue
            if line.startswith(' '):
                continue
            key, _, value = line.partition(':')
            current[key.strip()] = value.strip()
    if current:
        stanzas.append(current)
    for stanza in stanzas:
        name = stanza.get('Package')
        if not name:
            continue
        stanza['_feed'] = feed_url
        entries.setdefault(name, stanza)
        for virtual in stanza.get('Provides', '').split():
            provides.setdefault(virtual, name)

installed = set()
if os.path.exists(installed_file):
    installed = {l.strip() for l in open(installed_file) if l.strip()}
base_installed = set(installed)

needed = []

def resolve(name, chain):
    if name in installed:
        return
    if name.startswith('@') or name in ('libc', 'libgcc'):
        return
    if name not in entries:
        name = provides.get(name, name)
        if name not in entries:
            print(f'WARN: dependency {name} not found in any feed', file=sys.stderr)
            return
    if name in installed:
        return
    if name in chain:
        return
    entry = entries[name]
    filename = entry.get('Filename')
    if not filename:
        print(f'WARN: package {name} has no Filename', file=sys.stderr)
        return
    sha256 = entry.get('SHA256sum', '').strip()
    if not sha256:
        print(f'FAIL: package {name} has no SHA256sum in feed index', file=sys.stderr)
        sys.exit(1)
    # 先递归依赖，再把自身追加到安装顺序末尾：得到“依赖在前”的拓扑序。
    installed.add(name)
    for dep in entry.get('Depends', '').split(','):
        term = dep.strip()
        if not term:
            continue
        alternatives = [a.strip() for a in term.split('|') if a.strip()]
        for alt in alternatives:
            alt = re.sub(r'\(.*?\)', '', alt).strip().split()[0] if alt else ''
            if not alt:
                continue
            before = len(needed)
            resolve(alt, chain | {name})
            if len(needed) > before:
                break
    needed.append(filename.lstrip('./').rsplit('/', 1)[-1])
    print(f"{sha256}\t{entry['_feed']}/{filename.lstrip('./')}")

for pkg in requested:
    resolve(pkg, frozenset())

with open(os.path.join(dest_dir, 'install-order.txt'), 'w') as order:
    for name in needed:
        order.write(name + '\n')
PY

if [ ! -s "$TMP/urls.txt" ]; then
	echo 'FAIL: no packages resolved from the feeds' >&2
	exit 1
fi

downloaded=0
while IFS="$(printf '\t')" read -r want_sha256 url; do
	[ -n "$url" ] || continue
	out="$DEST/$(basename "$url")"
	if [ ! -s "$out" ]; then
		curl -fsSL --retry 3 --retry-all-errors --max-time 120 -o "$out" "$url"
	fi
	[ -s "$out" ] || { echo "FAIL: empty download for $url" >&2; exit 1; }
	got_sha256="$(sha256sum "$out" | awk '{print $1}')"
	if [ "$got_sha256" != "$want_sha256" ]; then
		echo "FAIL: SHA256 mismatch for $(basename "$out"): index=$want_sha256 actual=$got_sha256" >&2
		exit 1
	fi
	downloaded=$((downloaded + 1))
done < "$TMP/urls.txt"

# 安装顺序必须与下载结果一致，否则镜像构建会缺包。
while IFS= read -r pkg; do
	[ -n "$pkg" ] || continue
	[ -s "$DEST/$pkg" ] || { echo "FAIL: resolved package was not downloaded: $pkg" >&2; exit 1; }
done < "$DEST/install-order.txt"

echo "fetched $downloaded package(s) into $DEST"