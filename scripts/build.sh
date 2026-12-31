#!/bin/bash
# Aegis: сборка списков рунета («Яндекс», «Другие сервисы рунета», «ВК», «RoscomVPN (рунет и банки)»)
# и списков точечного обхода («Популярные сервисы и ИИ», «Расширенный список (Re:filter)»).
#
# Скачивание — curl со своим конфигом и повторами (4 попытки, паузы 2, 4, 8 с;
# повторяем только сетевой сбой и 5xx/429/408 — как сетевой слой goInstaller).
# Разбор и проверки — python3 -I scripts/build.py. Сайт, roscomvpn-geosite, RIPEstat и
# список сетей Telegram открыты. api.github.com/meta без ключа отвечает 60 раз в час на адрес, а адреса
# машин GitHub общие: в Action ключ запуска (GH_TOKEN, только чтение) уходит в отдельный
# конфиг curl 0600 только для api.github.com — не в argv. Не ответил и он — сети GitHub
# из прошлой сборки (cache/github-nets.txt) и строка на панели.
#
# Вызов: build.sh <прошлая сборка> <куда> [таблица владельцев]
#   прошлая сборка — каталог с lists/ и cache/ (в Action — сам репозиторий);
#   SHIELD_NO_TG=1 — не ходить за списком Telegram (из России он закрыт).
set -euo pipefail

prev="${1:?нужен каталог прошлой сборки (может быть пустым)}"
out="${2:?нужен каталог для результата}"
here=$(cd "$(dirname "$0")" && pwd)
classes="${3:-$here/../rules/asn-classes.tsv}"
site="${SHIELD_SITE:-https://russia.iplist.opencck.org}"
tpl='%7Bgroup%7D%20%7Bsite%7D%20%7Bdata%7D'
groups='group=yandex&group=russia&group=vk'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

cfg="$work/.curl"
( umask 077; {
    echo 'silent'; echo 'show-error'; echo 'location'
    echo 'connect-timeout = 30'; echo 'max-time = 120'
    echo 'max-filesize = 20000000'
    echo 'proto = "=https"'; echo 'proto-redir = "=https"'
    echo 'user-agent = "aegis-build (+https://github.com/anten-ka/aegis)"'
} > "$cfg" )

# Конфиг для api.github.com: тот же плюс ключ. printf — встроенная команда bash,
# ключ не попадает в список процессов.
ghcfg="$work/.curl-gh"
( umask 077; cp "$cfg" "$ghcfg"
  if [[ "${GH_TOKEN:-}" =~ ^[A-Za-z0-9_.-]+$ ]]; then
      printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" >> "$ghcfg"
  fi )

# fetch <что> <url> <файл> [конфиг] [warning] — до 4 попыток; окончательный ответ не повторяем.
# warning — когда у вызова есть запас (прошлая сборка, встроенный список): сборка идёт дальше,
# и ::error:: в журнале был бы неправдой.
fetch() {
    local what="$1" url="$2" dst="$3" conf="${4:-$cfg}" lvl="${5:-error}" i code rc
    for i in 1 2 3 4; do
        rc=0
        code=$(curl --config "$conf" -o "$dst" -w '%{http_code}' "$url") || rc=$?
        if [ "$rc" -eq 0 ] && [ "$code" = 200 ]; then return 0; fi
        case "$code" in 5??|429|408|000) ;; *) [ "$rc" -eq 0 ] && break ;; esac
        echo "  $what: попытка $i из 4 — curl $rc, ответ ${code:-нет}" >&2
        [ "$i" -lt 4 ] && sleep $(( 1 << i ))
    done
    echo "::$lvl::$what: не скачалось (curl $rc, ответ ${code:-нет})" >&2
    return 1
}

echo "Сайт: адреса и домены групп yandex, russia и vk" >&2
fetch "сайт, IPv4" "$site/?format=custom&data=ip4&$groups&template=$tpl" "$work/site-ip4.txt"
fetch "сайт, IPv6" "$site/?format=custom&data=ip6&$groups&template=$tpl" "$work/site-ip6.txt"
fetch "сайт, домены" "$site/?format=custom&data=domains&$groups&template=$tpl" "$work/site-domains.txt"

wl_base="${AEGIS_WHITELIST_BASE:-https://raw.githubusercontent.com/hydraponique/roscomvpn-geosite/master/data}"
echo "RoscomVPN (рунет и банки): hydraponique/roscomvpn-geosite" >&2
if fetch "roscomvpn whitelist" "$wl_base/whitelist" "$work/roscom-whitelist.txt" "$cfg" warning &&
   fetch "roscomvpn category-ru" "$wl_base/category-ru" "$work/roscom-category-ru.txt" "$cfg" warning; then
    wl_mode="live"
elif [ -s "$prev/mihomo/whitelist-domain.txt" ]; then
    wl_mode="prev"
    echo "::warning::roscomvpn-geosite не скачался — взяты домены и адреса из прошлой сборки" >&2
    echo "RoscomVPN (рунет и банки): не скачался — взят из прошлой сборки" >> "$work/never-note"
else
    echo "::error::roscomvpn-geosite не скачался, и прошлого списка whitelist нет" >&2
    exit 1
fi
python3 -I - "$here/build.py" "$work" "$prev" "$wl_mode" <<'PY'
import importlib.util, ipaddress as ia, os, random, socket, struct, sys
from concurrent.futures import ThreadPoolExecutor

build_py, work, prev, mode = sys.argv[1:5]
spec = importlib.util.spec_from_file_location('aegis_build', build_py)
B = importlib.util.module_from_spec(spec)
spec.loader.exec_module(B)

never_names = ('github.com', 'githubusercontent.com', 'telegram.org', 't.me')


def allowed_domain(d):
    return (bool(B.HOST.match(d))
            and not B.zone_refused(d)
            and not B.SHARED.search(d)
            and not any(d == x or d.endswith('.' + x) for x in never_names)
            and not any(d == x or d.endswith('.' + x) for x in B.CHECKERS_AND_GLOBAL))


doms = set()
if mode == 'live':
    for fn in ('roscom-whitelist.txt', 'roscom-category-ru.txt'):
        for raw in open(os.path.join(work, fn), encoding='utf-8'):
            s = raw.split('#', 1)[0].strip()
            if not s:
                continue
            tok = s.split()[0].lower()
            if tok.startswith(('regexp:', 'keyword:', 'include:')):
                continue
            if tok.startswith('domain:'):
                d = tok[7:]
            elif tok.startswith('full:'):
                d = tok[5:]
            elif ':' in tok:
                continue
            else:
                d = tok
            d = d.rstrip('.')
            if allowed_domain(d):
                doms.add(d)
else:
    for raw in open(os.path.join(prev, 'mihomo', 'whitelist-domain.txt'), encoding='utf-8'):
        s = raw.strip().lower()
        if s.startswith('+.'):
            s = s[2:]
        s = s.rstrip('.')
        if allowed_domain(s):
            doms.add(s)

if len(doms) < 20:
    sys.exit('в whitelist почти нет доменов (%d)' % len(doms))

with open(os.path.join(work, 'site-domains.txt'), 'a', encoding='utf-8') as fh:
    for d in sorted(doms):
        base = B.base_of(d)
        if B.NAME.match(base):
            fh.write('whitelist %s %s\n' % (base, d))

resolvers = []
try:
    for ln in open('/etc/resolv.conf', encoding='utf-8'):
        f = ln.split()
        if len(f) >= 2 and f[0] == 'nameserver':
            try:
                ns = ia.ip_address(f[1].split('%', 1)[0])
                resolvers.append((socket.AF_INET6 if ns.version == 6 else socket.AF_INET, str(ns)))
            except ValueError:
                pass
except OSError:
    pass


def good_ip(ip):
    if ip.version == 6 and ip.ipv4_mapped is not None:
        return False
    return not (ip.is_private or ip.is_reserved or ip.is_multicast or
                ip.is_loopback or ip.is_link_local or ip.is_unspecified)


def dns_aaaa(domain):
    if not resolvers:
        return ()
    fam, server = resolvers[0]
    txid = random.randrange(1, 65535)
    try:
        labels = b''.join(bytes([len(p)]) + p.encode('ascii') for p in domain.split('.')) + b'\x00'
    except (UnicodeEncodeError, ValueError):
        return ()
    req = struct.pack('!HHHHHH', txid, 0x0100, 1, 0, 0, 0) + labels + struct.pack('!HH', 28, 1)
    s = socket.socket(fam, socket.SOCK_DGRAM)
    s.settimeout(4)
    try:
        s.sendto(req, (server, 53))
        data, _ = s.recvfrom(4096)
    except OSError:
        return ()
    finally:
        s.close()
    if len(data) < 12 or struct.unpack('!H', data[:2])[0] != txid:
        return ()
    qd, an = struct.unpack('!HH', data[4:8])
    pos = 12

    def skip_name(p):
        while p < len(data):
            ln = data[p]
            if ln == 0:
                return p + 1
            if (ln & 0xc0) == 0xc0:
                return p + 2
            p += 1 + ln
        return len(data)

    for _ in range(qd):
        pos = skip_name(pos) + 4
    out = []
    for _ in range(an):
        pos = skip_name(pos)
        if pos + 10 > len(data):
            break
        rtype, _, _, rdlen = struct.unpack('!HHIH', data[pos:pos + 10])
        pos += 10
        if rtype == 28 and rdlen == 16 and pos + 16 <= len(data):
            ip = ia.IPv6Address(data[pos:pos + 16])
            if good_ip(ip):
                out.append(str(ip))
        pos += rdlen
    return out


socket.setdefaulttimeout(4)


def resolve_one(d):
    v4, v6 = set(), set()
    try:
        for _, _, _, _, sa in socket.getaddrinfo(d, None, socket.AF_UNSPEC, socket.SOCK_STREAM):
            try:
                ip = ia.ip_address(sa[0].split('%', 1)[0])
            except ValueError:
                continue
            if not good_ip(ip):
                continue
            if ip.version == 4:
                v4.add(str(ip))
            else:
                v6.add(str(ip))
    except OSError:
        pass
    if not v6:
        v6.update(dns_aaaa(d))
    return d, v4, v6


rows4, rows6 = set(), set()
seen4, seen6 = set(), set()
with ThreadPoolExecutor(32) as ex:
    for d, v4, v6 in ex.map(resolve_one, sorted(doms)):
        base = B.base_of(d)
        if not B.NAME.match(base):
            continue
        for ip in v4:
            rows4.add((base, ip))
            seen4.add(ip)
        for ip in v6:
            rows6.add((base, ip))
            seen6.add(ip)

if mode == 'prev':
    site_map = {}
    cmt = os.path.join(prev, 'lists', 'whitelist_with_comments.txt')
    if os.path.isfile(cmt):
        for ln in open(cmt, encoding='utf-8'):
            if '#' not in ln:
                continue
            left, right = ln.split('#', 1)
            net_s = left.strip()
            site = right.split('|', 1)[0].strip()
            if net_s and B.NAME.match(site):
                site_map[net_s] = site
    for ver, rows, seen in ((4, rows4, seen4), (6, rows6, seen6)):
        lp = os.path.join(prev, 'lists', 'whitelist-v%d.txt' % ver)
        if not os.path.isfile(lp):
            continue
        for ln in open(lp, encoding='utf-8'):
            s = ln.strip()
            if not s or s.startswith('#'):
                continue
            try:
                n = ia.ip_network(s, strict=False)
            except ValueError:
                continue
            if n.prefixlen == n.max_prefixlen:
                ip = str(n.network_address)
                if ip not in seen:
                    rows.add((site_map.get(str(n), 'whitelist.prev'), ip))

with open(os.path.join(work, 'site-ip4.txt'), 'a', encoding='utf-8') as fh:
    for base, ip in sorted(rows4):
        fh.write('whitelist %s %s\n' % (base, ip))
with open(os.path.join(work, 'site-ip6.txt'), 'a', encoding='utf-8') as fh:
    for base, ip in sorted(rows6):
        fh.write('whitelist %s %s\n' % (base, ip))
print('whitelist: %d доменов, %d записей IPv4, %d записей IPv6 (режим %s)' % (
    len(doms), len(rows4), len(rows6), mode), file=sys.stderr)
PY

echo "Что не закрываем никогда: GitHub и Telegram" >&2
mkdir -p "$out/cache"
if fetch "GitHub meta" "https://api.github.com/meta" "$work/gh-meta.json" "$ghcfg" warning &&
   python3 -I - "$work/gh-meta.json" "$work/gh.txt" <<'PY'
import ipaddress, json, sys
meta = json.load(open(sys.argv[1]))
nets = sorted({str(ipaddress.ip_network(n, strict=False)) for k in ('hooks', 'web', 'api', 'git', 'packages', 'pages',
               'importer') for n in meta.get(k, [])})
if len(nets) < 10:
    sys.exit('в ответе GitHub meta почти нет сетей')
open(sys.argv[2], 'w').write(''.join(n + '\n' for n in nets))
PY
then
    cp "$work/gh.txt" "$out/cache/github-nets.txt"
elif [ -s "$prev/cache/github-nets.txt" ]; then
    cp "$prev/cache/github-nets.txt" "$work/gh.txt"
    cp "$work/gh.txt" "$out/cache/github-nets.txt"
    echo "GitHub: список сетей не скачался — взят из прошлой сборки" >> "$work/never-note"
else
    echo "::error::GitHub meta не скачался, и прошлого списка сетей GitHub нет" >&2
    exit 1
fi
# Список сетей Telegram из России не открывается; на машинах GitHub он есть.
# Не скачался — встроенный (сети Telegram меняются редко) и строка на панели.
if [ "${SHIELD_NO_TG:-0}" != "0" ] || ! fetch "Telegram" "https://core.telegram.org/resources/cidr.txt" "$work/tg.txt" "$cfg" warning; then
    printf '%s\n' 91.108.4.0/22 91.108.8.0/22 91.108.12.0/22 91.108.16.0/22 91.108.20.0/22 \
        91.108.56.0/22 91.105.192.0/23 149.154.160.0/20 185.76.151.0/24 95.161.64.0/20 \
        2001:b28:f23d::/48 2001:b28:f23f::/48 2001:67c:4e8::/48 2001:b28:f23c::/48 2a0a:f280::/32 > "$work/tg.txt"
    echo "Telegram: список не скачался — взят встроенный" >> "$work/never-note"
fi
python3 -I - "$work" <<'PY'
import ipaddress, json, sys
d = sys.argv[1]
nets = set()
for f in ('/gh.txt', '/tg.txt'):
    nets.update(l.strip() for l in open(d + f) if l.strip())
ok = [ipaddress.ip_network(n, strict=False) for n in nets]
for v in (4, 6):
    with open('%s/never%d.txt' % (d, v), 'w') as fh:
        fh.write(''.join('%s\n' % n for n in ipaddress.collapse_addresses(x for x in ok if x.version == v)))
PY

rf_base="${AEGIS_REFILTER_BASE:-https://raw.githubusercontent.com/1andrevich/Re-filter-lists/main}"
echo "Точечный обход (geoblock): roscomvpn-geosite + Re-filter community + Telegram" >&2
if fetch "roscomvpn category-geoblock-ru" "$wl_base/category-geoblock-ru" "$work/gb-category-geoblock-ru.txt" "$cfg" warning &&
   fetch "roscomvpn youtube" "$wl_base/youtube" "$work/gb-youtube.txt" "$cfg" warning &&
   fetch "roscomvpn telegram" "$wl_base/telegram" "$work/gb-telegram.txt" "$cfg" warning &&
   fetch "roscomvpn google-deepmind" "$wl_base/google-deepmind" "$work/gb-google-deepmind.txt" "$cfg" warning &&
   fetch "roscomvpn github" "$wl_base/github" "$work/gb-github.txt" "$cfg" warning &&
   fetch "Re-filter community" "$rf_base/community.lst" "$work/gb-community.lst" "$cfg" warning; then
    gb_dom_mode="live"
elif [ -s "$prev/mihomo/geoblock-domain.txt" ]; then
    gb_dom_mode="prev"
    echo "::warning::geoblock домены не скачались — взяты из прошлой сборки" >&2
    echo "Популярные сервисы и ИИ (домены): не скачались — взяты из прошлой сборки" >> "$work/never-note"
else
    echo "::error::geoblock домены не скачались, и прошлого списка geoblock нет" >&2
    exit 1
fi
if fetch "Re-filter community_ips" "$rf_base/community_ips.lst" "$work/gb-community_ips.lst" "$cfg" warning &&
   fetch "Re-filter discord_ips" "$rf_base/discord_ips.lst" "$work/gb-discord_ips.lst" "$cfg" warning; then
    gb_ip_mode="live"
elif [ -s "$prev/mihomo/geoblock-ip.txt" ]; then
    gb_ip_mode="prev"
    echo "::warning::geoblock IP не скачались — взяты из прошлой сборки" >&2
    echo "Популярные сервисы и ИИ (сети): не скачались — взяты из прошлой сборки" >> "$work/never-note"
else
    echo "::error::geoblock IP не скачались, и прошлого списка geoblock нет" >&2
    exit 1
fi

echo "Точечный обход (refilter): Re-filter domains_all + ipsum" >&2
if fetch "Re-filter domains_all" "$rf_base/domains_all.lst" "$work/refilter-domains_all.lst" "$cfg" warning; then
    refilter_dom_mode="live"
elif [ -s "$prev/mihomo/refilter-domain.txt" ]; then
    refilter_dom_mode="prev"
    echo "::warning::refilter домены не скачались — взяты из прошлой сборки" >&2
    echo "Расширенный список Re:filter (домены): не скачались — взяты из прошлой сборки" >> "$work/never-note"
else
    echo "::error::refilter домены не скачались, и прошлого списка refilter нет" >&2
    exit 1
fi
if fetch "Re-filter ipsum" "$rf_base/ipsum.lst" "$work/refilter-ipsum.lst" "$cfg" warning; then
    refilter_ip_mode="live"
elif [ -s "$prev/mihomo/refilter-ip.txt" ]; then
    refilter_ip_mode="prev"
    echo "::warning::refilter IP не скачались — взяты из прошлой сборки" >&2
    echo "Расширенный список Re:filter (сети): не скачались — взяты из прошлой сборки" >> "$work/never-note"
else
    echo "::error::refilter IP не скачались, и прошлого списка refilter нет" >&2
    exit 1
fi

python3 -I - "$work" "$prev" "$gb_dom_mode" "$gb_ip_mode" "$refilter_dom_mode" "$refilter_ip_mode" <<'PY'
import os, sys

work, prev, gb_dm, gb_im, rf_dm, rf_im = sys.argv[1:7]


def read_geosite(path):
    out = []
    for raw in open(path, encoding='utf-8'):
        s = raw.split('#', 1)[0].strip()
        if not s:
            continue
        tok = s.split()[0].lower()
        if tok.startswith(('regexp:', 'keyword:', 'include:')):
            continue
        if tok.startswith('domain:'):
            d = tok[7:]
        elif tok.startswith('full:'):
            d = tok[5:]
        elif ':' in tok:
            continue
        else:
            d = tok
        d = d.rstrip('.')
        if d:
            out.append(d)
    return out


def read_plain(path):
    out = []
    for raw in open(path, encoding='utf-8'):
        s = raw.split('#', 1)[0].strip()
        if s:
            out.append(s)
    return out


def read_prev_doms(slug):
    out = []
    for raw in open(os.path.join(prev, 'mihomo', '%s-domain.txt' % slug), encoding='utf-8'):
        s = raw.strip().lower()
        if s.startswith('+.'):
            s = s[2:]
        s = s.rstrip('.')
        if s:
            out.append(s)
    return out


gb_doms = []
if gb_dm == 'live':
    for fn in ('gb-category-geoblock-ru.txt', 'gb-youtube.txt', 'gb-telegram.txt',
               'gb-google-deepmind.txt', 'gb-github.txt'):
        gb_doms.extend(read_geosite(os.path.join(work, fn)))
    gb_doms.extend(d.lower().rstrip('.') for d in read_plain(os.path.join(work, 'gb-community.lst')))
else:
    gb_doms.extend(read_prev_doms('geoblock'))

gb_ips = []
if gb_im == 'live':
    gb_ips.extend(read_plain(os.path.join(work, 'gb-community_ips.lst')))
    gb_ips.extend(read_plain(os.path.join(work, 'gb-discord_ips.lst')))
    gb_ips.extend(read_plain(os.path.join(work, 'tg.txt')))
else:
    gb_ips.extend(read_plain(os.path.join(prev, 'mihomo', 'geoblock-ip.txt')))
    gb_ips.extend(read_plain(os.path.join(work, 'tg.txt')))

rf_doms = ([d.lower().rstrip('.') for d in read_plain(os.path.join(work, 'refilter-domains_all.lst'))]
           if rf_dm == 'live' else read_prev_doms('refilter'))
rf_ips = (read_plain(os.path.join(work, 'refilter-ipsum.lst'))
          if rf_im == 'live' else read_plain(os.path.join(prev, 'mihomo', 'refilter-ip.txt')))

for fn, items in (
    ('bypass-geoblock-domains.txt', gb_doms),
    ('bypass-geoblock-ips.txt', gb_ips),
    ('bypass-refilter-domains.txt', rf_doms),
    ('bypass-refilter-ips.txt', rf_ips),
):
    with open(os.path.join(work, fn), 'w', encoding='utf-8') as fh:
        fh.write(''.join('%s\n' % x for x in items))

print('bypass raw: geoblock=%d dom / %d ip (%s/%s), refilter=%d dom / %d ip (%s/%s)' % (
    len(gb_doms), len(gb_ips), gb_dm, gb_im, len(rf_doms), len(rf_ips), rf_dm, rf_im), file=sys.stderr)
PY

echo "Разбор: владельцы по RIPE, правила, проверки" >&2
rc=0
python3 -I "$here/build.py" "$work" "$classes" "$prev" "$out" || rc=$?
exit "$rc"
