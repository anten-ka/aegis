"""Aegis: проверка готовой сборки без ядер — каждый файл разбирается и сверяется с остальными.

python3 -I validate.py <out_dir>
Списки, коды и адрес публикации берутся из build.py (разбором, без запуска), чтобы не разойтись.
Проверяет: строки mihomo, JSON AmneziaVPN, AllowedIPs WireGuard (покрывают всё, кроме списков и
частных сетей, и не пересекаются с ними), rule-set sing-box, списки Shadowrocket, профили Happ/INCY,
.sha256 рядом с .dat, сами .dat (protobuf разбирается и сверяется со списками mihomo).
Код выхода: 0 — всё сошлось, 1 — нет (что именно — в stderr).
"""
import ast
import base64
import hashlib
import ipaddress as ia
import json
import os
import re
import sys

HOST = re.compile(r'^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$')
ERR = []


def bad(msg):
    ERR.append(msg)


def consts():
    src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build.py'), encoding='utf-8').read()
    want = {'LISTS', 'BYPASS_LISTS', 'TAGS', 'FILE', 'PUB', 'HAPP_LAN', 'HAPP_DNS', 'HAPP_DNS_SFX',
            'LAN4', 'LAN6', 'BYPASS_RESERVED4', 'BYPASS_RESERVED6', 'BYPASS_ESSENTIAL_DOMAINS',
            'BYPASS_FORBIDDEN_DOMAINS', 'REMOTE_DNS_ALL', 'BUNDLES', 'V2RAYA_MAX_BYTES',
            'V2RAYA_CHUNK', 'ROUTING_LAN4', 'ROUTING_LAN6', 'RU_DNS', 'PRESET_CATALOG'}
    net_list_names = ('LAN4', 'LAN6', 'BYPASS_RESERVED4', 'BYPASS_RESERVED6')
    got = {}
    for node in ast.parse(src).body:
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
            name = node.targets[0].id
            if name in want - set(net_list_names):
                got[name] = ast.literal_eval(node.value)
            elif name in net_list_names:  # [ia.ip_network(x) for x in (...)]
                got[name] = [ia.ip_network(x) for x in ast.literal_eval(node.value.generators[0].iter)]
    missing = want - set(got)
    if missing:
        sys.exit('validate: в build.py не нашлось %s' % ', '.join(sorted(missing)))
    got['ALL_LISTS'] = {**got['LISTS'], **got['BYPASS_LISTS']}
    return got


def dedup_domains(names):
    s = set(names)
    keep = []
    for d in s:
        parts = d.split('.')
        if not any('.'.join(parts[i:]) in s for i in range(1, len(parts) - 1)):
            keep.append(d)
    return sorted(keep)


def collapse_nets(nets):
    nets = list(nets)
    v4 = sorted(ia.collapse_addresses(n for n in nets if n.version == 4))
    v6 = sorted(ia.collapse_addresses(n for n in nets if n.version == 6))
    return v4 + v6


def check_v2raya(rel, t, action, want_doms, want_nets, C):
    raw_len = len(t.encode('utf-8'))
    if raw_len == 0 or raw_len >= C['V2RAYA_MAX_BYTES']:
        bad('%s: размер %d байт вне (0, %d)' % (rel, raw_len, C['V2RAYA_MAX_BYTES']))
        return
    if not t.endswith('\n'):
        bad('%s: нет перевода строки в конце' % rel)
    lines = t.splitlines()
    lan4_line = 'ip(%s) -> direct' % ', '.join('"%s"' % x for x in C['ROUTING_LAN4'])
    lan6_line = 'ip(%s) -> direct' % ', '.join('"%s"' % x for x in C['ROUTING_LAN6'])
    dns_line = 'ip(%s) -> direct' % ', '.join('"%s/32"' % x for x in C['RU_DNS'])
    rem_dns_line = 'ip(%s) -> proxy' % ', '.join('"%s/32"' % x for x in C['REMOTE_DNS_ALL'])
    min_hdr = 6 if action == 'proxy' else (5 if action == 'direct' else 4)
    if len(lines) < min_hdr:
        bad('%s: слишком мало строк (%d)' % (rel, len(lines)))
        return
    if not lines[0].startswith('# Aegis RoutingA: '):
        bad('%s: нет заголовка # Aegis RoutingA' % rel)
    want_def = 'default: direct' if action == 'proxy' else 'default: proxy'
    if lines[1] != want_def:
        bad('%s: строка 2 не «%s»' % (rel, want_def))
    if lines[2] != lan4_line:
        bad('%s: строка 3 не LAN IPv4' % rel)
    if lines[3] != lan6_line:
        bad('%s: строка 4 не LAN IPv6' % rel)
    start = 4
    if action == 'direct':
        if lines[4] != dns_line:
            bad('%s: строка 5 не RU DNS direct' % rel)
        start = 5
    elif action == 'proxy':
        if lines[4] != dns_line:
            bad('%s: строка 5 не RU DNS direct' % rel)
        if lines[5] != rem_dns_line:
            bad('%s: строка 6 не remote DNS proxy' % rel)
        start = 6
    else:
        if any('77.88.8.8' in ln for ln in lines):
            bad('%s: в block-файле не должно быть правила 77.88.8.8' % rel)

    got_doms, got_nets = [], []
    dom_re = re.compile(r'^domain\((.+)\) -> (direct|block|proxy)$')
    ip_re = re.compile(r'^ip\((.+)\) -> (direct|block|proxy)$')
    chunk = C['V2RAYA_CHUNK']
    for idx, ln in enumerate(lines[start:], start + 1):
        dm = dom_re.match(ln)
        if dm:
            if dm.group(2) != action:
                bad('%s:%d: действие %r != %r' % (rel, idx, dm.group(2), action))
                continue
            items = [x.strip() for x in dm.group(1).split(',')]
            if not (1 <= len(items) <= chunk):
                bad('%s:%d: размер чанка доменов %d' % (rel, idx, len(items)))
            for it in items:
                if not it.startswith('domain: ') or not HOST.match(it[8:]):
                    bad('%s:%d: неверный элемент домена %r' % (rel, idx, it[:60]))
                else:
                    got_doms.append(it[8:])
            continue
        im = ip_re.match(ln)
        if im:
            if im.group(2) != action:
                bad('%s:%d: действие %r != %r' % (rel, idx, im.group(2), action))
                continue
            items = [x.strip() for x in im.group(1).split(',')]
            if not (1 <= len(items) <= chunk):
                bad('%s:%d: размер чанка IP %d' % (rel, idx, len(items)))
            for it in items:
                if not (len(it) >= 3 and it[0] == '"' and it[-1] == '"' and '"' not in it[1:-1]):
                    bad('%s:%d: CIDR не в кавычках (критично для IPv6 RoutingA): %r' % (rel, idx, it[:60]))
                    continue
                cidr_s = it[1:-1]
                n = net(cidr_s, '%s:%d' % (rel, idx))
                if n is not None:
                    if str(n) != cidr_s:
                        bad('%s:%d: сеть %r не в каноническом виде' % (rel, idx, cidr_s))
                    got_nets.append(n)
            continue
        bad('%s:%d: некорректная строка RoutingA: %r' % (rel, idx, ln[:80]))
    if got_doms != want_doms:
        bad('%s: домены не совпадают со списками mihomo (%d != %d)' % (rel, len(got_doms), len(want_doms)))
    if got_nets != want_nets:
        bad('%s: сети не совпадают со списками mihomo (%d != %d)' % (rel, len(got_nets), len(want_nets)))


def read(out, rel, binary=False):
    p = os.path.join(out, rel)
    try:
        with open(p, 'rb' if binary else 'r', **({} if binary else {'encoding': 'utf-8'})) as fh:
            return fh.read()
    except OSError:
        bad('%s: нет файла' % rel)
        return None


def net(s, rel):
    try:
        return ia.ip_network(s)
    except ValueError:
        bad('%s: не сеть: %r' % (rel, s[:60]))
        return None


def pb_fields(buf):
    """(номер поля, тип, значение) верхнего уровня; длина или varint."""
    i, n = 0, len(buf)
    while i < n:
        key, i = varint(buf, i)
        f, t = key >> 3, key & 7
        if t == 0:
            v, i = varint(buf, i)
        elif t == 2:
            ln, i = varint(buf, i)
            if i + ln > n:
                raise ValueError('обрезано')
            v, i = buf[i:i + ln], i + ln
        else:
            raise ValueError('тип %d' % t)
        yield f, t, v


def varint(buf, i):
    r = s = 0
    while True:
        if i >= len(buf) or s > 63:
            raise ValueError('varint')
        b = buf[i]
        i += 1
        r |= (b & 0x7f) << s
        s += 7
        if not b & 0x80:
            return r, i


def dat_geoip(data):
    out = {}
    for f, t, gi in pb_fields(data):
        if f != 1 or t != 2:
            raise ValueError('GeoIPList: поле %d' % f)
        code, cidrs = None, []
        for f2, t2, v in pb_fields(gi):
            if f2 == 1:
                code = v.decode()
            elif f2 == 2:
                ip = pre = None
                for f3, t3, x in pb_fields(v):
                    if f3 == 1:
                        ip = ia.ip_address(bytes(x))
                    elif f3 == 2:
                        pre = x
                cidrs.append(ia.ip_network('%s/%d' % (ip, pre)))
        out[code] = cidrs
    return out


def dat_geosite(data):
    out = {}
    for f, t, gs in pb_fields(data):
        if f != 1 or t != 2:
            raise ValueError('GeoSiteList: поле %d' % f)
        code, names = None, []
        for f2, t2, v in pb_fields(gs):
            if f2 == 1:
                code = v.decode()
            elif f2 == 2:
                typ = val = None
                for f3, t3, x in pb_fields(v):
                    if f3 == 1:
                        typ = x
                    elif f3 == 2:
                        val = x.decode()
                if typ != 2:
                    raise ValueError('%s: тип домена %r, а нужен 2 (домен с поддоменами)' % (code, typ))
                names.append(val)
        out[code] = names
    return out


def covered(nets, v):
    return sum(n.num_addresses for n in ia.collapse_addresses(x for x in nets if x.version == v))


def is_domain_or_sub(d, blocked):
    if d in blocked:
        return True
    parts = d.split('.')
    return any('.'.join(parts[i:]) in blocked for i in range(1, len(parts) - 1))


def check_happ(out, rel, c, action, dns, C):
    t = read(out, rel)
    if t is None:
        return
    try:
        j = json.loads(t)
    except ValueError as e:
        bad('%s: %s' % (rel, e))
        return
    dns_fields = C['HAPP_DNS'][dns]
    base_keys = {'Name', 'GlobalProxy', 'Geoipurl', 'Geositeurl', 'LastUpdated', 'DnsHosts', 'DirectSites',
                 'DirectIp', 'ProxySites', 'ProxyIp', 'BlockSites', 'BlockIp', 'DomainStrategy', 'FakeDNS'}
    keys = base_keys | set(dns_fields)
    sites = ['geosite:' + f for f in c]
    gips = ['geoip:' + f for f in c]
    d = action == 'direct'
    p = action == 'proxy'
    b = action == 'block'
    want_gp = 'false' if p else 'true'
    if set(j) != keys:
        bad('%s: поля %s' % (rel, sorted(set(j) ^ keys)))
    elif not (j['Geoipurl'] == C['PUB'] + 'xray/aegis-ip.dat' and j['Geositeurl'] == C['PUB'] + 'xray/aegis-site.dat'
              and j['GlobalProxy'] == want_gp and j['FakeDNS'] == 'false' and j['DnsHosts'] == {}
              and j['DomainStrategy'] in ('AsIs', 'IPIfNonMatch', 'IPOnDemand')
              and re.fullmatch(r'[0-9]{9,11}', j['LastUpdated'])
              and j['DirectSites'] == (sites if d else [])
              and j['DirectIp'] == (gips if d else []) + C['HAPP_LAN']
              and j['ProxySites'] == (sites if p else [])
              and j['ProxyIp'] == (gips if p else [])
              and j['BlockSites'] == (sites if b else [])
              and j['BlockIp'] == (gips if b else [])
              and re.fullmatch(r'[ -~]{1,80}', j['Name'])
              and all(j[k] == v for k, v in dns_fields.items())):
        bad('%s: значения полей' % rel)
    elif len(t) > 1500:
        bad('%s: %d байт — ссылка happ:// не влезет в QR' % (rel, len(t)))
    elif re.search(r'[+/]', base64.b64encode(t.encode()).decode()):
        bad('%s: в base64 есть «+» или «/» — ссылка happ:// может не открыться' % rel)


def main():
    out = sys.argv[1]
    C = consts()
    runet_files = [C['FILE'][g] for g in C['LISTS']]
    bypass_files = [C['FILE'][g] for g in C['BYPASS_LISTS']]
    files = runet_files + bypass_files
    tag = {C['FILE'][g]: C['TAGS'][g] for g in C['ALL_LISTS']}
    ips, doms = {}, {}

    # mihomo — от них сверяется всё остальное
    for f in files:
        rel = 'mihomo/%s-ip.txt' % f
        t = read(out, rel)
        if t is not None:
            ips[f] = [x for x in (net(s, rel) for s in t.split('\n') if s) if x]
            if not ips[f]:
                bad('%s: пусто' % rel)
            if [str(x) for x in ips[f]] != [s for s in t.split('\n') if s]:
                bad('%s: сети не в каноническом виде' % rel)
        rel = 'mihomo/%s-domain.txt' % f
        t = read(out, rel)
        if t is not None:
            lines = [s for s in t.split('\n') if s]
            for s in lines:
                if not (s.startswith('+.') and HOST.match(s[2:])):
                    bad('%s: строка %r' % (rel, s[:60]))
            doms[f] = [s[2:] for s in lines]
            if not doms[f]:
                bad('%s: пусто' % rel)
    if ERR:
        return finish()

    # Xray: .dat и .sha256
    for name, parse, want in (('aegis-ip.dat', dat_geoip, {tag[f]: ips[f] for f in files}),
                              ('aegis-site.dat', dat_geosite, {tag[f]: doms[f] for f in files})):
        data = read(out, 'xray/' + name, binary=True)
        sha = read(out, 'xray/%s.sha256' % name)
        if data is None or sha is None:
            continue
        if not re.fullmatch(r'[0-9a-f]{64}', sha):
            bad('xray/%s.sha256: не 64 шестнадцатеричных знака без перевода строки' % name)
        elif sha != hashlib.sha256(data).hexdigest():
            bad('xray/%s.sha256: не совпадает с файлом' % name)
        try:
            got = parse(data)
        except (ValueError, UnicodeDecodeError, TypeError) as e:
            bad('xray/%s: не разбирается: %s' % (name, e))
            continue
        if got != want:
            bad('xray/%s: содержимое не совпадает со списками mihomo (коды %s)' % (name, sorted(got)))

    for f in files:
        # AmneziaVPN: только IPv4
        rel = 'amnezia/%s.json' % f
        t = read(out, rel)
        if t is not None:
            try:
                j = json.loads(t)
                if not isinstance(j, list) or any(set(x) != {'hostname', 'ip'} or x['ip'] != '' for x in j):
                    bad('%s: не тот формат' % rel)
                elif [ia.ip_network(x['hostname']) for x in j] != [x for x in ips[f] if x.version == 4]:
                    bad('%s: не совпадает с IPv4 списка' % rel)
            except (ValueError, TypeError, KeyError) as e:
                bad('%s: %s' % (rel, e))
        # sing-box: version 2, одно правило
        for kind, field, want in (('geosite', 'domain_suffix', doms[f]), ('geoip', 'ip_cidr', [str(x) for x in ips[f]])):
            rel = 'sing-box/%s-aegis-%s.json' % (kind, f)
            t = read(out, rel)
            if t is None:
                continue
            try:
                j = json.loads(t)
                if j.get('version') != 2 or j.get('rules') != [{field: want}]:
                    bad('%s: не version 2 или не совпадает со списком' % rel)
            except ValueError as e:
                bad('%s: %s' % (rel, e))
        # Shadowrocket
        rel = 'shadowrocket/%s.list' % f
        t = read(out, rel)
        if t is not None:
            want = ['DOMAIN-SUFFIX,' + d for d in doms[f]] + ['IP-CIDR,%s,no-resolve' % x for x in ips[f]]
            got = [s for s in t.split('\n') if s and not s.startswith('#')]
            if got != want:
                bad('%s: не совпадает со списком' % rel)

    # Антипересечение и безопасность bypass-списков (geoblock, rkn)
    runet_dom_set = {d for f in runet_files for d in doms[f]} | set(C['BYPASS_FORBIDDEN_DOMAINS'])
    runet_own_nets = []
    for f in runet_files:
        cp = os.path.join(out, 'lists', '%s_with_comments.txt' % f)
        if os.path.isfile(cp):
            for ln in open(cp, encoding='utf-8'):
                ln = ln.strip()
                if '#' in ln:
                    left, right = ln.split('#', 1)
                    if right.strip().endswith('целиком'):
                        try:
                            runet_own_nets.append(ia.ip_network(left.strip()))
                        except ValueError:
                            pass
    excl4 = list(C['LAN4']) + list(C['BYPASS_RESERVED4']) + [n for n in runet_own_nets if n.version == 4]
    excl6 = list(C['LAN6']) + list(C['BYPASS_RESERVED6']) + [n for n in runet_own_nets if n.version == 6]
    for bf in bypass_files:
        ov_d = [d for d in doms[bf] if is_domain_or_sub(d, runet_dom_set)]
        if ov_d:
            bad('mihomo/%s-domain.txt: пересечение с рунетом/запрещёнными доменами (%d, напр. %s)' % (
                bf, len(ov_d), ', '.join(ov_d[:5])))
        for v, ex in ((4, excl4), (6, excl6)):
            bv = [n for n in ips[bf] if n.version == v]
            if bv and ex:
                if covered(bv + ex, v) != covered(bv, v) + covered(ex, v):
                    bad('mihomo/%s-ip.txt: IPv%d пересекается с LAN/служебными или own-сетями рунета' % (bf, v))
        # Не выпускаем server-block пресеты и WireGuard complement для bypass-списков
        for forbidden_rel in (
            'presets/xray/server-block-%s.json' % bf,
            'wireguard/%s-allowedips-full.txt' % bf,
            'wireguard/%s-allowedips-compact.txt' % bf,
        ):
            if os.path.exists(os.path.join(out, forbidden_rel)):
                bad('%s: запрещённый файл для bypass-списка' % forbidden_rel)
    for rkn_v2 in ('v2raya/rkn-direct.txt', 'v2raya/rkn-block.txt', 'v2raya/rkn-proxy.txt',
                   'v2raya/geoblock_rkn-direct.txt', 'v2raya/geoblock_rkn-block.txt', 'v2raya/geoblock_rkn-proxy.txt'):
        if os.path.exists(os.path.join(out, rkn_v2)):
            bad('%s: для rkn самодостаточный v2rayA не должен выпускаться (превышает лимит; только ext:.dat)' % rkn_v2)
    gb_dom_set = set(doms['geoblock'])
    missing_ess = [d for d in C['BYPASS_ESSENTIAL_DOMAINS'] if not is_domain_or_sub(d, gb_dom_set)]
    if missing_ess:
        bad('mihomo/geoblock-domain.txt: отсутствуют обязательные домены: %s' % ', '.join(missing_ess))

    # Наборы списков рунета: WireGuard (allowedips + proxy-ips), Happ/INCY (direct/block/proxy), v2rayA (direct/block/proxy)
    combos = []
    for mask in range(1, 1 << len(runet_files)):
        combos.append([f for i, f in enumerate(runet_files) if mask >> i & 1])
    for c in combos:
        name = '_'.join(c)
        c_doms = dedup_domains(d for f in c for d in doms[f])
        c_nets = collapse_nets(x for f in c for x in ips[f])
        rel = 'wireguard/%s-allowedips-full.txt' % name
        t = read(out, rel)
        if t is not None:
            if not t.startswith('AllowedIPs = ') or not t.endswith('\n') or t.count('\n') != 1:
                bad('%s: не одна строка «AllowedIPs = …»' % rel)
            else:
                a = [x for x in (net(s.strip(), rel) for s in t[13:].split(',')) if x]
                ex = [x for f in c for x in ips[f]]
                for v, lan, full in ((4, C['LAN4'], 1 << 32), (6, C['LAN6'], 1 << 128)):
                    sa, se = covered(a, v), covered(ex + lan, v)
                    su = covered(a + ex + lan, v)
                    if su != full or su != sa + se:
                        bad('%s: IPv%d — AllowedIPs и списки %s' % (rel, v, 'пересекаются' if su != sa + se else 'покрывают не всё'))
        rel = 'wireguard/%s-allowedips-compact.txt' % name
        t = read(out, rel)
        if t is not None and (not t.startswith('AllowedIPs = ') or
                              not all(net(s.strip(), rel) for s in t[13:].split(','))):
            bad('%s: не строка AllowedIPs' % rel)
        rel = 'wireguard/%s-proxy-ips.txt' % name
        t = read(out, rel)
        if t is not None:
            if not t.startswith('AllowedIPs = ') or not t.endswith('\n') or t.count('\n') != 1:
                bad('%s: не одна строка «AllowedIPs = …»' % rel)
            else:
                got_nets = [x for x in (net(s.strip(), rel) for s in t[13:].split(',')) if x]
                if not got_nets or got_nets != c_nets:
                    bad('%s: сети не совпадают со схлопнутым списком (%d != %d)' % (
                        rel, len(got_nets), len(c_nets)))
                for v, lan in ((4, C['LAN4']), (6, C['LAN6'])):
                    gv = [n for n in got_nets if n.version == v]
                    if gv and covered(gv + lan, v) != covered(gv, v) + covered(lan, v):
                        bad('%s: IPv%d пересекается с LAN' % (rel, v))
        for action in ('direct', 'block', 'proxy'):
            for dns, sfx in C['HAPP_DNS_SFX'].items():
                check_happ(out, 'happ/%s-%s%s.json' % (name, action, sfx), c, action, dns, C)
            rel = 'v2raya/%s-%s.txt' % (name, action)
            t = read(out, rel)
            if t is not None:
                check_v2raya(rel, t, action, c_doms, c_nets, C)

    # Наборы списков точечного обхода (geoblock, rkn, geoblock_rkn):
    # WireGuard proxy-ips, Happ (direct/block/proxy), v2rayA geoblock-{direct,block,proxy}
    b_combos = []
    for mask in range(1, 1 << len(bypass_files)):
        b_combos.append([f for i, f in enumerate(bypass_files) if mask >> i & 1])
    for c in b_combos:
        name = '_'.join(c)
        c_doms = dedup_domains(d for f in c for d in doms[f])
        c_nets = collapse_nets(x for f in c for x in ips[f])
        rel = 'wireguard/%s-proxy-ips.txt' % name
        t = read(out, rel)
        if t is not None:
            if not t.startswith('AllowedIPs = ') or not t.endswith('\n') or t.count('\n') != 1:
                bad('%s: не одна строка «AllowedIPs = …»' % rel)
            else:
                got_nets = [x for x in (net(s.strip(), rel) for s in t[13:].split(',')) if x]
                if not got_nets or got_nets != c_nets:
                    bad('%s: сети не совпадают со схлопнутым bypass-списком (%d != %d)' % (
                        rel, len(got_nets), len(c_nets)))
        for action in ('direct', 'block', 'proxy'):
            for dns, sfx in C['HAPP_DNS_SFX'].items():
                check_happ(out, 'happ/%s-%s%s.json' % (name, action, sfx), c, action, dns, C)
            if c == ['geoblock']:
                rel = 'v2raya/geoblock-%s.txt' % action
                t = read(out, rel)
                if t is not None:
                    check_v2raya(rel, t, action, c_doms, c_nets, C)

    # Объединённые наборы mihomo и sing-box (runet, ru-core)
    for slug, groups in C['BUNDLES'].items():
        gfiles = [C['FILE'][g] for g in groups]
        b_doms = dedup_domains(d for f in gfiles for d in doms[f])
        b_nets = collapse_nets(x for f in gfiles for x in ips[f])
        rel = 'mihomo/%s-domain.txt' % slug
        t = read(out, rel)
        if t is not None:
            lines = [s for s in t.split('\n') if s]
            if lines != ['+.' + d for d in b_doms]:
                bad('%s: не совпадает с объединёнными доменами %s' % (rel, slug))
        rel = 'mihomo/%s-ip.txt' % slug
        t = read(out, rel)
        if t is not None:
            lines = [s for s in t.split('\n') if s]
            if lines != [str(x) for x in b_nets]:
                bad('%s: не совпадает с объединёнными сетями %s' % (rel, slug))
        for kind, field, want in (('geosite', 'domain_suffix', b_doms), ('geoip', 'ip_cidr', [str(x) for x in b_nets])):
            rel = 'sing-box/%s-aegis-%s.json' % (kind, slug)
            t = read(out, rel)
            if t is not None:
                try:
                    j = json.loads(t)
                    if j.get('version') != 2 or j.get('rules') != [{field: want}]:
                        bad('%s: не version 2 или не совпадает с объединённым списком %s' % (rel, slug))
                except ValueError as e:
                    bad('%s: %s' % (rel, e))

    # Постоянные пресеты (presets/)
    check_presets(out, C)
    return finish()


def check_presets(out, C):
    # 1. presets/xkeen/xkeen.json
    rel = 'presets/xkeen/xkeen.json'
    t = read(out, rel)
    if t is not None:
        try:
            j = json.loads(t)
            want_geo = [
                {'file': 'aegis-ip.dat', 'url': C['PUB'] + 'xray/aegis-ip.dat'},
                {'file': 'aegis-site.dat', 'url': C['PUB'] + 'xray/aegis-site.dat'},
            ]
            xk = j.get('xkeen') if isinstance(j, dict) else None
            if not (isinstance(j, dict) and set(j) == {'xkeen'} and isinstance(xk, dict)
                    and xk.get('retries_download') == 3 and xk.get('retry_delay_download') == 5
                    and isinstance(xk.get('xray'), dict) and xk['xray'].get('geofile_update') is True
                    and xk['xray'].get('geodata') == want_geo):
                bad('%s: неожиданный формат xkeen.json' % rel)
        except ValueError as e:
            bad('%s: %s' % (rel, e))

    # 2. presets/xkeen/03_inbounds-{hybrid,tproxy,redirect}.json
    want_inb = {
        'hybrid': ['redirect', 'tproxy', 'force-proxy-redirect', 'force-proxy-tproxy'],
        'tproxy': ['tproxy', 'force-proxy-tproxy'],
        'redirect': ['redirect', 'force-proxy-redirect'],
    }
    for mode, tags in want_inb.items():
        rel = 'presets/xkeen/03_inbounds-%s.json' % mode
        t = read(out, rel)
        if t is None:
            continue
        try:
            j = json.loads(t)
            inbs = j.get('inbounds')
            if not isinstance(inbs, list) or [x.get('tag') for x in inbs] != tags:
                bad('%s: теги inbounds не %s' % (rel, tags))
                continue
            for ib in inbs:
                st = ib.get('settings') or {}
                if ib.get('protocol') != 'tunnel' or not st.get('allowedNetwork') or st.get('followRedirect') is not True:
                    bad('%s: inbound %r не соответствует Xray v26 tunnel/allowedNetwork' % (rel, ib.get('tag')))
                if 'tproxy' in ib.get('tag', ''):
                    if ((ib.get('streamSettings') or {}).get('sockopt') or {}).get('tproxy') != 'tproxy':
                        bad('%s: inbound %r без sockopt.tproxy=tproxy' % (rel, ib.get('tag')))
                want_port = 1191 if ib['tag'].startswith('force-proxy-') else 1181
                if ib.get('port') != want_port:
                    bad('%s: inbound %r порт %r != %d' % (rel, ib['tag'], ib.get('port'), want_port))
        except (ValueError, TypeError) as e:
            bad('%s: %s' % (rel, e))

    # 3. presets/xkeen/{runet,bypass}-02_dns-{cf,gg}.json
    runet_site_tags = ['ext:aegis-site.dat:' + C['FILE'][g] for g in C['BUNDLES']['runet']]
    bypass_site_tags = ['ext:aegis-site.dat:' + C['FILE'][g] for g in C['BUNDLES']['bypass']]
    for prov, ips_up in (('cf', ['1.1.1.1', '1.0.0.1']), ('gg', ['8.8.8.8', '8.8.4.4'])):
        rel = 'presets/xkeen/runet-02_dns-%s.json' % prov
        t = read(out, rel)
        if t is not None:
            try:
                j = json.loads(t)
                dns = j.get('dns') or {}
                srvs = dns.get('servers') or []
                if not (dns.get('queryStrategy') == 'UseIP' and len(srvs) == 3
                        and isinstance(srvs[0], dict) and srvs[0].get('address') == C['RU_DNS'][0]
                        and srvs[0].get('domains') == runet_site_tags and srvs[0].get('skipFallback') is True
                        and srvs[1:] == ips_up):
                    bad('%s: неожиданный формат 02_dns' % rel)
            except ValueError as e:
                bad('%s: %s' % (rel, e))
        brel = 'presets/xkeen/bypass-02_dns-%s.json' % prov
        bt = read(out, brel)
        if bt is not None:
            try:
                j = json.loads(bt)
                dns = j.get('dns') or {}
                srvs = dns.get('servers') or []
                if not (dns.get('queryStrategy') == 'UseIP' and len(srvs) == 3
                        and isinstance(srvs[0], dict) and srvs[0].get('address') == ips_up[0]
                        and srvs[0].get('domains') == bypass_site_tags and srvs[0].get('skipFallback') is True
                        and srvs[1:] == list(C['RU_DNS'])):
                    bad('%s: неожиданный формат bypass 02_dns' % brel)
            except ValueError as e:
                bad('%s: %s' % (brel, e))

    # 4. presets/v2raya/{runet-ext-direct,{geoblock,rkn,bypass}-ext-proxy}.txt
    ext_specs = [
        ('presets/v2raya/runet-ext-direct.txt', 'direct', C['BUNDLES']['runet']),
        ('presets/v2raya/geoblock-ext-proxy.txt', 'proxy', ('geoblock',)),
        ('presets/v2raya/rkn-ext-proxy.txt', 'proxy', ('rkn',)),
        ('presets/v2raya/bypass-ext-proxy.txt', 'proxy', C['BUNDLES']['bypass']),
    ]
    for rel, ext_act, ext_groups in ext_specs:
        t = read(out, rel)
        if t is not None:
            raw_len = len(t.encode('utf-8'))
            max_b = 1024 if ext_act == 'proxy' else C['V2RAYA_MAX_BYTES']
            if raw_len == 0 or raw_len >= max_b:
                bad('%s: размер %d вне лимита (%d)' % (rel, raw_len, max_b))
            want_def = 'default: direct' if ext_act == 'proxy' else 'default: proxy'
            want_dom_ext = 'domain(%s) -> %s' % (
                ', '.join('ext:"aegis-site.dat:%s"' % C['FILE'][g] for g in ext_groups), ext_act)
            want_ip_ext = 'ip(%s) -> %s' % (
                ', '.join('ext:"aegis-ip.dat:%s"' % C['FILE'][g] for g in ext_groups), ext_act)
            lines = t.splitlines()
            if not (lines and lines[0].startswith('# Aegis RoutingA') and want_def in lines
                    and want_dom_ext in lines and want_ip_ext in lines
                    and any('77.88.8.8/32' in ln for ln in lines)
                    and (ext_act != 'proxy' or any('1.1.1.1/32' in ln and '-> proxy' in ln for ln in lines))):
                bad('%s: неверный формат компактного ext RoutingA' % rel)

    # 5. По всем каноническим пресетам из PRESET_CATALOG
    lan_all = list(C['ROUTING_LAN4']) + list(C['ROUTING_LAN6'])
    for slug, groups, action, _, _ in C['PRESET_CATALOG']:
        gfiles = [C['FILE'][g] for g in groups]
        cname = '_'.join(gfiles)
        want_site_ext = ['ext:aegis-site.dat:' + f for f in gfiles]
        want_ip_ext = ['ext:aegis-ip.dat:' + f for f in gfiles]

        # XKeen 05_routing
        if slug != 'block-ru':
            rel = 'presets/xkeen/%s-05_routing.json' % slug
            t = read(out, rel)
            if t is not None:
                try:
                    j = json.loads(t)
                    rt = j.get('routing') or {}
                    rules = rt.get('rules') or []
                    out_tag = 'vless-reality' if action == 'proxy' else ('direct' if action == 'direct' else 'block')
                    final_tag = 'direct' if action == 'proxy' else 'vless-reality'
                    want_rules = [
                        {'type': 'field', 'inboundTag': ['force-proxy-redirect', 'force-proxy-tproxy'], 'outboundTag': 'vless-reality'},
                        {'type': 'field', 'ip': lan_all, 'outboundTag': 'direct'},
                    ]
                    if action in ('direct', 'proxy'):
                        want_rules.append({'type': 'field', 'ip': list(C['RU_DNS']), 'outboundTag': 'direct'})
                    if action == 'proxy':
                        want_rules.append({'type': 'field', 'ip': list(C['REMOTE_DNS_ALL']), 'outboundTag': 'vless-reality'})
                    want_rules.extend([
                        {'type': 'field', 'domain': want_site_ext, 'outboundTag': out_tag},
                        {'type': 'field', 'ip': want_ip_ext, 'outboundTag': out_tag},
                        {'type': 'field', 'inboundTag': ['redirect', 'tproxy'], 'outboundTag': final_tag},
                    ])
                    if rt.get('domainStrategy') != 'IPIfNonMatch' or rules != want_rules:
                        bad('%s: правила XKeen routing не совпадают с эталоном' % rel)
                except ValueError as e:
                    bad('%s: %s' % (rel, e))

        # v2rayA preset == v2raya/<combo>-<action>.txt (кроме bypass — там только ext)
        if slug != 'bypass':
            v_sfx = '' if action == 'block' else '-' + action
            v_rel = 'presets/v2raya/%s%s.txt' % (slug, v_sfx)
            v_src = 'v2raya/%s-%s.txt' % (cname, action)
            vt, vst = read(out, v_rel), read(out, v_src)
            if vt is not None and vst is not None and vt != vst:
                bad('%s: не совпадает с %s' % (v_rel, v_src))

        # Happ preset == happ/<combo>-<action>.json
        if slug != 'block-ru':
            h_sfx = '' if action == 'block' else '-' + action
            h_rel = 'presets/happ/%s%s.json' % (slug, h_sfx)
            h_src = 'happ/%s-%s.json' % (cname, action)
            ht, hst = read(out, h_rel), read(out, h_src)
            if ht is not None and hst is not None and ht != hst:
                bad('%s: не совпадает с %s' % (h_rel, h_src))
            if slug == 'runet':
                hg_rel, hg_src = 'presets/happ/runet-direct-gg.json', 'happ/%s-direct-gg.json' % cname
                hgt, hgst = read(out, hg_rel), read(out, hg_src)
                if hgt is not None and hgst is not None and hgt != hgst:
                    bad('%s: не совпадает с %s' % (hg_rel, hg_src))
            elif slug == 'geoblock':
                hg_rel, hg_src = 'presets/happ/geoblock-proxy-gg.json', 'happ/%s-proxy-gg.json' % cname
                hgt, hgst = read(out, hg_rel), read(out, hg_src)
                if hgt is not None and hgst is not None and hgt != hgst:
                    bad('%s: не совпадает с %s' % (hg_rel, hg_src))

        # mihomo & sing-box snippets
        if slug in ('runet', 'ru-core', 'whitelist', 'block-vk', 'geoblock', 'bypass'):
            target = 'vk' if slug == 'block-vk' else slug
            act_m = 'PROXY' if action == 'proxy' else ('DIRECT' if action == 'direct' else 'REJECT')
            m_rel = 'presets/mihomo/%s-rules.yaml' % slug
            mt = read(out, m_rel)
            if mt is not None:
                need_lines = [
                    'rule-providers:',
                    '    url: %smihomo/%s-domain.txt' % (C['PUB'], target),
                    '    url: %smihomo/%s-ip.txt' % (C['PUB'], target),
                    '    interval: 86400',
                    'rules:',
                    '  - RULE-SET,aegis-%s-domain,%s' % (target, act_m),
                    '  - RULE-SET,aegis-%s-ip,%s,no-resolve' % (target, act_m),
                ]
                if action == 'proxy':
                    need_lines.append('  - MATCH,DIRECT')
                for nl in need_lines:
                    if nl not in mt:
                        bad('%s: нет строки %r' % (m_rel, nl))
            sb_rel = 'presets/sing-box/%s-rules.json' % slug
            sbt = read(out, sb_rel)
            if sbt is not None:
                try:
                    j = json.loads(sbt)
                    rt = j.get('route') or {}
                    rs = rt.get('rule_set') or []
                    rules = rt.get('rules') or []
                    want_rs = [
                        {'tag': 'aegis-%s-domain' % target, 'type': 'remote', 'format': 'binary',
                         'url': C['PUB'] + 'sing-box/geosite-aegis-%s.srs' % target, 'update_interval': '24h'},
                        {'tag': 'aegis-%s-ip' % target, 'type': 'remote', 'format': 'binary',
                         'url': C['PUB'] + 'sing-box/geoip-aegis-%s.srs' % target, 'update_interval': '24h'},
                    ]
                    want_last = {'rule_set': ['aegis-%s-domain' % target, 'aegis-%s-ip' % target]}
                    if action == 'proxy':
                        want_last.update({'action': 'route', 'outbound': 'proxy'})
                    elif action == 'direct':
                        want_last.update({'action': 'route', 'outbound': 'direct'})
                    else:
                        want_last['action'] = 'reject'
                    if rs != want_rs or not rules or rules[-1] != want_last:
                        bad('%s: неверный формат sing-box 1.14 rule_set/rules' % sb_rel)
                    if action == 'proxy' and rt.get('final') != 'direct':
                        bad('%s: для bypass-пресета route.final должен быть "direct"' % sb_rel)
                    if any(r.get('outbound') in ('block', 'dns') for r in rules if isinstance(r, dict)):
                        bad('%s: устаревший outbound block/dns вместо action' % sb_rel)
                except ValueError as e:
                    bad('%s: %s' % (sb_rel, e))

        # Xray routing presets
        if slug in ('runet', 'whitelist', 'geoblock', 'bypass'):
            x_rel = 'presets/xray/%s-routing.json' % slug
            xt = read(out, x_rel)
            if xt is not None:
                try:
                    j = json.loads(xt)
                    rt = j.get('routing') or {}
                    out_tag = 'proxy' if action == 'proxy' else 'direct'
                    final_tag = 'direct' if action == 'proxy' else 'proxy'
                    want_rules = [
                        {'type': 'field', 'ip': lan_all, 'outboundTag': 'direct'},
                        {'type': 'field', 'ip': list(C['RU_DNS']), 'outboundTag': 'direct'},
                    ]
                    if action == 'proxy':
                        want_rules.append({'type': 'field', 'ip': list(C['REMOTE_DNS_ALL']), 'outboundTag': 'proxy'})
                    want_rules.extend([
                        {'type': 'field', 'domain': want_site_ext, 'outboundTag': out_tag},
                        {'type': 'field', 'ip': want_ip_ext, 'outboundTag': out_tag},
                        {'type': 'field', 'network': 'tcp,udp', 'outboundTag': final_tag},
                    ])
                    if rt.get('domainStrategy') != 'IPIfNonMatch' or rt.get('rules') != want_rules:
                        bad('%s: правила Xray routing не совпадают с эталоном' % x_rel)
                except ValueError as e:
                    bad('%s: %s' % (x_rel, e))
        elif slug in ('block-vk', 'block-ru'):
            x_rel = 'presets/xray/server-%s.json' % slug
            xt = read(out, x_rel)
            if xt is not None:
                try:
                    j = json.loads(xt)
                    rt = j.get('routing') or {}
                    want_rules = [
                        {'type': 'field', 'domain': want_site_ext, 'outboundTag': 'blocked'},
                        {'type': 'field', 'ip': want_ip_ext, 'outboundTag': 'blocked'},
                    ]
                    if rt.get('domainStrategy') != 'IPIfNonMatch' or rt.get('rules') != want_rules:
                        bad('%s: правила Xray server-block не совпадают с эталоном' % x_rel)
                except ValueError as e:
                    bad('%s: %s' % (x_rel, e))

        # WireGuard presets
        if slug in ('runet', 'ru-core', 'whitelist'):
            w_rel = 'presets/wireguard/%s-allowedips.txt' % slug
            w_src = 'wireguard/%s-allowedips-compact.txt' % cname
            wt, wst = read(out, w_rel), read(out, w_src)
            if wt is not None and wst is not None and wt != wst:
                bad('%s: не совпадает с %s' % (w_rel, w_src))
            if slug == 'runet':
                wf_rel, wf_src = 'presets/wireguard/runet-allowedips-full.txt', 'wireguard/%s-allowedips-full.txt' % cname
                wft, wfst = read(out, wf_rel), read(out, wf_src)
                if wft is not None and wfst is not None and wft != wfst:
                    bad('%s: не совпадает с %s' % (wf_rel, wf_src))
        elif slug in ('geoblock', 'bypass'):
            w_rel = 'presets/wireguard/%s-proxy-ips.txt' % slug
            w_src = 'wireguard/%s-proxy-ips.txt' % cname
            wt, wst = read(out, w_rel), read(out, w_src)
            if wt is not None and wst is not None and wt != wst:
                bad('%s: не совпадает с %s' % (w_rel, w_src))

    # 6. presets/index.json — целостность каталога и всех ссылок
    idx_rel = 'presets/index.json'
    t = read(out, idx_rel)
    if t is None:
        return
    try:
        idx = json.loads(t)
    except ValueError as e:
        bad('%s: %s' % (idx_rel, e))
        return
    if not (isinstance(idx, dict) and idx.get('format') == 1 and idx.get('base') == C['PUB']
            and isinstance(idx.get('generated'), int) and not isinstance(idx.get('generated'), bool)
            and isinstance(idx.get('shared'), dict) and idx['shared']
            and isinstance(idx.get('presets'), list)):
        bad('%s: некорректные верхнеуровневые поля' % idx_rel)
        return
    want_slugs = [row[0] for row in C['PRESET_CATALOG']]
    got_slugs = [p.get('slug') for p in idx['presets'] if isinstance(p, dict)]
    if got_slugs != want_slugs:
        bad('%s: список slug %s != %s' % (idx_rel, got_slugs, want_slugs))
    indexed_presets = set()

    def check_ref(ref, owner):
        if not isinstance(ref, str) or not ref or ref.startswith('/') or '..' in ref.split('/'):
            bad('%s: некорректный путь %r в %s' % (idx_rel, ref, owner))
            return
        if ref.startswith('presets/'):
            indexed_presets.add(ref)
        p = os.path.join(out, ref)
        if ref.endswith('.srs'):
            src = os.path.join(out, ref[:-4] + '.json')
            if not os.path.isfile(src) or os.path.getsize(src) == 0:
                bad('%s: нет исходника %s для %s' % (idx_rel, ref[:-4] + '.json', ref))
            if os.path.isfile(p) and open(p, 'rb').read(4) != b'SRS\x02':
                bad('%s: %s не SRS версии 2' % (idx_rel, ref))
        elif ref.startswith('scripts/'):
            if os.path.isdir(os.path.join(out, 'scripts')) and not (os.path.isfile(p) and os.path.getsize(p) > 0):
                bad('%s: ссылка %s ведёт на отсутствующий скрипт' % (idx_rel, ref))
        else:
            if not (os.path.isfile(p) and os.path.getsize(p) > 0):
                bad('%s: ссылка %s в %s отсутствует или пуста' % (idx_rel, ref, owner))

    for k, ref in idx['shared'].items():
        check_ref(ref, 'shared.' + k)
    for p_entry in idx['presets']:
        if not isinstance(p_entry, dict) or not isinstance(p_entry.get('files'), dict) or not p_entry['files']:
            bad('%s: пустой или некорректный пресет %r' % (idx_rel, p_entry))
            continue
        for k, ref in p_entry['files'].items():
            check_ref(ref, 'presets.%s.%s' % (p_entry.get('slug'), k))

    # Проверяем, что все файлы в presets/ (кроме index.json) перечислены в каталоге.
    pdir = os.path.join(out, 'presets')
    if os.path.isdir(pdir):
        on_disk = set()
        for root, _, fnames in os.walk(pdir):
            for fn in fnames:
                full = os.path.join(root, fn)
                rel_p = os.path.relpath(full, out).replace(os.sep, '/')
                if rel_p != idx_rel:
                    on_disk.add(rel_p)
        extra = sorted(on_disk - indexed_presets)
        if extra:
            bad('%s: файлы в presets/ не указаны в каталоге: %s' % (idx_rel, ', '.join(extra)))


def finish():
    for e in ERR:
        print('::error::validate: ' + e, file=sys.stderr)
    print('validate: %s' % ('ошибок нет' if not ERR else '%d ошибок' % len(ERR)), file=sys.stderr)
    return 1 if ERR else 0


sys.exit(main())
