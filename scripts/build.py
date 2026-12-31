"""Aegis: сборка списков «Яндекс», «Другие сервисы рунета», «ВК» и «RoscomVPN (рунет и банки)».

python3 -I, только стандартная библиотека — тот же стек, что у защиты goInstaller.
Адреса и домены — russia.iplist.opencck.org и hydraponique/roscomvpn-geosite (скачивает build.sh),
владелец каждого адреса — RIPEstat. Правила (rules/asn-classes.tsv):
  own   — сеть принадлежит самому сервису: все объявленные сети этой AS целиком;
  isp, cloud, чужая own — только сам адрес (/32, /128);
  cdn   — общий узел: не закрываем;
  нет в таблице, не объявлена — не закрываем, в отчёт.

usage: python3 -I build.py <in_dir> <classes.tsv> <prev_dir> <out_dir>
       python3 -I build.py --reexport <repo_dir>
  in_dir: site-ip4.txt site-ip6.txt site-domains.txt (строки «группа сайт адрес»),
          never4.txt never6.txt (сети, которые не закрываем никогда), never-note (если есть)
  --reexport <repo_dir>: пересобрать выгрузки для ядер, v2rayA и presets/ из уже собранных
          lists/*_with_comments.txt и mihomo/*-domain.txt без запросов к RIPE.
  AEGIS_NEW_MAX — сколько новых блоков разрешить за эту сборку (ручной запуск, README).
Код выхода: 0 — списки собраны и прошли проверки, 1 — не публиковать.
"""
import collections
import datetime
import hashlib
import ipaddress as ia
import json
import os
import re
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

LISTS = {
    'yandex': 'Яндекс',
    'russia': 'Другие сервисы рунета',
    'vk': 'ВК',
    'whitelist': 'RoscomVPN (рунет и банки)',
}
# Списки точечного обхода (всё напрямую, в VPN — только заблокированное).
# В RIPEstat никогда не отправляются; очищаются от пересечений с рунетом, LAN и общими зонами.
BYPASS_LISTS = {
    'geoblock': 'Популярные сервисы и ИИ',
    'refilter': 'Расширенный список (Re:filter)',
}
ALL_LISTS = {**LISTS, **BYPASS_LISTS}
# Код списка в .dat (Xray сверяет без учёта регистра), имя файлов и имя в профиле Happ.
TAGS = {
    'yandex': 'YANDEX', 'russia': 'RU-SERVICES', 'vk': 'VK', 'whitelist': 'WHITELIST',
    'geoblock': 'GEOBLOCK', 'refilter': 'REFILTER',
}
FILE = {
    'yandex': 'yandex', 'russia': 'ru-services', 'vk': 'vk', 'whitelist': 'whitelist',
    'geoblock': 'geoblock', 'refilter': 'refilter',
}
NAME_EN = {
    'yandex': 'Yandex', 'russia': 'RU services', 'vk': 'VK', 'whitelist': 'RU whitelist and banks',
    'geoblock': 'Popular services & AI', 'refilter': 'Extended list (Re:filter)',
}
BYPASS_ESSENTIAL_DOMAINS = (
    'openai.com', 'chatgpt.com', 'oaistatic.com', 'oaiusercontent.com',
    'anthropic.com', 'claude.ai', 'gemini.google.com',
    'discord.com', 'discord.gg', 'discordapp.com',
    'instagram.com', 'facebook.com', 'x.com', 'twitter.com',
    'youtube.com', 'youtu.be', 'googlevideo.com', 'spotify.com',
)
BYPASS_FORBIDDEN_DOMAINS = (
    'gov.ru', 'sberbank.ru', 'vtb.ru', 'tbank.ru', 'gosuslugi.ru',
    'nalog.ru', 'mos.ru', 'yandex.ru', 'ya.ru', 'vk.com', 'mail.ru',
    'ok.ru', 'ozon.ru', 'wildberries.ru', 'wb.ru', 'avito.ru',
)
BYPASS_DOM_MIN, BYPASS_DOM_MAX = 20, 250000
BYPASS_NETS_MIN, BYPASS_NETS_MAX = 10, 100000
REMOTE_DNS_ALL = ('1.1.1.1', '1.0.0.1', '8.8.8.8', '8.8.4.4')
PUB = 'https://raw.githubusercontent.com/anten-ka/aegis/main/'
RIPE = 'https://stat.ripe.net/data/%s/data.json?resource=%s&sourceapp=goinstaller-shield'
CACHE_DAYS = 7
EMPTY_DAYS = 1          # пустой ответ network-info переспрашиваем через сутки, а не через неделю
ANN_DAYS = 2            # announced-prefixes: окно двое суток, берём только объявленное сейчас
OWN_STALE_DAYS = 14     # сети своей AS из прошлой сборки годятся две недели, дальше — стоп
SEEN_DAYS = 30          # блок, которого нет на сайте дольше месяца, уходит из кеша
REFRESH_MAX = 600
NEW_MAX = 500           # новых блоков /24 (/48) за сборку: больше — RIPE не спрашиваем, стоп
NEW_FIRST = 8000        # то же для первой сборки, когда кеша нет
PAR = 6
TRIES = 4
# Потолки — те же, что у защиты на сервере (SHIELD_MAX4/6): что опубликовали, то сервер примет.
MAX4_24 = 16384
MAX6_48 = 16777216
FLOOR4_24 = 1024
LINES_FLOOR = {4: 500, 6: 200}   # рост строк считаем от max(прошлое, это)
LINES_SHRINK_MIN = 20            # падение вдвое считаем, когда строк было хотя бы столько
POINT_MAX = 20000                # адресов точечно в одном списке
WG_MAX = 60000                   # записей в одной строке AllowedIPs
DOM_MIN, DOM_FLOOR, DOM_MAX = 20, 100, 20000
NEW_BASES_MAX = 50               # новых доменов второго уровня в списке за сборку
NAME = re.compile(r'^[a-z0-9@._*-]{1,80}$')
STAT = {'calls': 0, 'errors': 0}


def now():
    return int(time.time())


def ripe(call, res):
    """data из ответа RIPEstat или None. Ответ без status=ok — тоже ошибка."""
    url = RIPE % (call, res)
    if call == 'announced-prefixes':
        url += '&starttime=%d' % (now() - ANN_DAYS * 86400)
    for i in range(TRIES):
        STAT['calls'] += 1
        try:
            with urllib.request.urlopen(url, timeout=30) as r:
                j = json.load(r)
            if j.get('status') == 'ok' and isinstance(j.get('data'), dict):
                return j['data']
        except Exception:  # noqa: BLE001 — сеть или кривой ответ, повтор
            pass
        if i < TRIES - 1:
            time.sleep(2 * 2 ** i)
    STAT['errors'] += 1
    return None


def key_of(a):
    return str(ia.ip_network('%s/%d' % (a, 24 if a.version == 4 else 48), strict=False))


def load_site(path):
    rows = []
    for ln in open(path, encoding='utf-8'):
        f = ln.split()
        if len(f) != 3 or f[0] not in LISTS or not NAME.match(f[1]):
            continue
        try:
            a = ia.ip_address(f[2])
        except ValueError:
            continue
        rows.append((f[0], f[1], a))
    return rows


def load_classes(path):
    cls = {}
    for ln in open(path, encoding='utf-8'):
        if ln.startswith('#') or not ln.strip():
            continue
        f = ln.rstrip('\n').split('\t') + ['', '', '']
        cls[f[0]] = {'class': f[1], 'owner': f[2], 'svc': f[3].split()}
    return cls


def svc_ok(site, pats):
    return any(site == p or (p.endswith('@*') and site.startswith(p[:-1])) for p in pats)


def clean_holder(s):
    """Имя владельца AS пишет сам владелец: в Markdown панели — только простой текст."""
    return re.sub(r'\s+', ' ', re.sub(r"[^\w .,()&'/-]", ' ', s or '?')).strip()[:80] or '?'


def md(s):
    return re.sub(r'([\\`*_\[\]<>|])', r'\\\1', s)


def load_cache(prev):
    c, h = {}, {}
    try:
        for ln in open(os.path.join(prev, 'cache', 'ripe-nets.tsv'), encoding='utf-8'):
            k, p, asn, t = ln.rstrip('\n').split('\t')
            c[k] = (p, asn, int(t))
        for ln in open(os.path.join(prev, 'cache', 'ripe-as.tsv'), encoding='utf-8'):
            asn, t, hold = ln.rstrip('\n').split('\t', 2)
            h[asn] = (clean_holder(hold), int(t))
    except (OSError, ValueError):
        pass
    return c, h


def load_seen(prev, cache):
    """cache/ripe-seen.tsv: «блок, когда он последний раз был на сайте». Отдельный файл,
    а не пятая колонка ripe-nets.tsv: прежний build.py читает кеш как раньше.
    Записи нет (кеш прежней версии) — берём время ответа RIPE."""
    seen = {}
    try:
        for ln in open(os.path.join(prev, 'cache', 'ripe-seen.tsv'), encoding='utf-8'):
            f = ln.rstrip('\n').split('\t')
            if len(f) == 2 and re.fullmatch(r'[0-9]{1,11}', f[1]):
                seen[f[0]] = int(f[1])
    except OSError:
        pass
    return {k: seen.get(k, v[2]) for k, v in cache.items()}


def load_own_cache(prev):
    """cache/ripe-own.tsv: «AS, время, сети через пробел» — запас на случай, если RIPE не ответит."""
    own = {}
    try:
        for ln in open(os.path.join(prev, 'cache', 'ripe-own.tsv'), encoding='utf-8'):
            asn, t, nets = ln.rstrip('\n').split('\t')
            own[asn] = (int(t), [ia.ip_network(x) for x in nets.split()])
    except (OSError, ValueError):
        pass
    return own


def live_prefixes(d):
    """Сети, которые AS объявляет сейчас: последняя отметка совпадает с концом окна запроса.
    Объявленное час назад и снятое (утечка маршрута, ошибка) — не берём."""
    if not isinstance(d, dict) or not d.get('query_endtime'):
        return []
    out = set()
    for x in d.get('prefixes') or []:
        try:
            last = max(t['endtime'] for t in x['timelines'])
            n = ia.ip_network(x['prefix'])
        except (KeyError, TypeError, ValueError):
            continue
        if last == d['query_endtime']:
            out.add(n)
    return sorted(out, key=lambda n: (n.version, n))


def load_prev_list(prev, name):
    out = []
    try:
        for ln in open(os.path.join(prev, 'lists', name), encoding='utf-8'):
            ln = ln.strip()
            if ln and not ln.startswith('#'):
                out.append(ia.ip_network(ln))
    except (OSError, ValueError):
        return None
    return out


def load_prev_domains(prev, f):
    try:
        lines = open(os.path.join(prev, 'mihomo', '%s-domain.txt' % f), encoding='utf-8').read().split()
    except OSError:
        return None
    return {x[2:] for x in lines if x.startswith('+.')}


def units(nets, v):
    s = 24 if v == 4 else 48
    return sum(n.num_addresses for n in nets if n.version == v) >> ((32 if v == 4 else 128) - s)


def bar(n, total, width=24):
    if total <= 0:
        return ''
    k = round(width * n / total)
    return '█' * k + '░' * (width - k)


def day(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime('%d.%m')


# ---------------------------------------------------------------- выгрузки для ядер
# Xray: geoip.dat / geosite.dat — protobuf из app/router/config.proto
# (GeoIPList{1: GeoIP{1: код, 2: CIDR{1: байты адреса, 2: префикс}}},
#  GeoSiteList{1: GeoSite{1: код, 2: Domain{1: тип (2 — домен с поддоменами), 2: имя}}}).
# Сверено с geoip/geosite самого сайта (protoc --decode_raw).
HOST = re.compile(r'^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$')
# Общие чужие домены в списках сервисов (трекеры, облака): по имени их не закрываем.
SHARED = re.compile(r'(^|\.)(google\w*|gstatic|doubleclick|youtube|ytimg|cloudflare\w*|cloudfront|akamai\w*|'
                    r'amazonaws|apple|icloud|microsoft|azure\w*|windows|live|facebook|fbcdn|instagram|whatsapp|'
                    r'adjust|criteo|appsflyer|branch|firebase\w*|sentry|github\w*|jsdelivr|fastly\w*|bunny\w*|'
                    r'gcore\w*|edgekey|edgesuite|telegram|t)\.(com|net|org|io|me|co|app)$|'
                    # облака с чужими сайтами внутри: хранилище Yandex Cloud, службы телефонов Huawei
                    r'(^|\.)(yandexcloud\.(net|kz)|dbankcloud\.(com|cn|ru)|hicloud\.com|huawei\w*\.com)$')
# Зоны, под которыми живут чужие сайты. Само такое имя в список не берём: «+.com.ru» закрыл бы
# все сайты в com.ru. Имена ниже зоны (company.msk.ru) — обычные сайты, их берём.
# .ru и .su — все записи publicsuffix.org (12.11.2026); прочие страны — общее правило SLD ниже.
RU_ZONES = frozenset('''
ac.ru edu.ru gov.ru int.ru mil.ru test.ru com.ru net.ru org.ru pp.ru ras.ru eurodir.ru
adygeya.ru bashkiria.ru bir.ru cbg.ru dagestan.ru grozny.ru kalmykia.ru kustanai.ru marine.ru
mordovia.ru msk.ru mytis.ru nalchik.ru nov.ru pyatigorsk.ru spb.ru vladikavkaz.ru vladimir.ru
na4u.ru mircloud.ru myjino.ru mcdir.ru vps.mcdir.ru mcpre.ru hb.cldmail.ru
abkhazia.su adygeya.su aktyubinsk.su arkhangelsk.su armenia.su ashgabad.su azerbaijan.su
balashov.su bashkiria.su bryansk.su bukhara.su chimkent.su dagestan.su east-kazakhstan.su exnet.su
georgia.su grozny.su ivanovo.su jambyl.su kalmykia.su kaluga.su karacol.su karaganda.su karelia.su
khakassia.su krasnodar.su kurgan.su kustanai.su lenug.su mangyshlak.su mordovia.su msk.su
murmansk.su nalchik.su navoi.su north-kazakhstan.su nov.su obninsk.su penza.su pokrovsk.su
sochi.su spb.su tashkent.su termez.su togliatti.su troitsk.su tselinograd.su tula.su tuva.su
vladikavkaz.su vladimir.su vologda.su
'''.split())
# *.hosting.myjino.ru и т. п. в publicsuffix — каждое имя на уровень ниже тоже зона.
WILD_ZONES = frozenset('hosting.myjino.ru landing.myjino.ru spectrum.myjino.ru vps.myjino.ru'.split())
# Второй уровень других стран: com.tr, co.uk, gov.by, or.jp — двухуровневое имя с такой меткой не берём.
SLD = frozenset('ac co com edu gov gob gouv int mil net nom org or ne go pp ltd plc sch gen'.split())
# Площадки, где под одним именем тысячи чужих сайтов.
HOSTING = frozenset('''
narod.ru ucoz.ru ucoz.net ucoz.com ucoz.org mybb.ru tilda.ws wixsite.com blogspot.com wordpress.com
netlify.app vercel.app pages.dev workers.dev web.app appspot.com herokuapp.com
'''.split())
# IP-чекеры и глобальные домены иностранных банков: в списки рунета не берём
# (российские дочки вроде raiffeisen.ru, unicredit.ru, commerzbank.ru остаются).
CHECKERS_AND_GLOBAL = frozenset('''
ipify.org ifconfig.me ip.sb 2ip.ru ipapi.is iplocate.io showip.net sypexgeo.net
ident.me icanhazip.com myip.com wtfismyip.com checkip.amazonaws.com
ubs.com mizuhogroup.com ccb.com jpmorgan.com deutschebank.com db.com unicredit.eu
raiffeisen.com citigroup.com ing.com hsbc.com bnpparibas.com societegenerale.com
'''.split())


def zone_refused(d):
    lab = d.split('.')
    return (d in RU_ZONES or d in HOSTING or '.'.join(lab[1:]) in WILD_ZONES or
            (len(lab) == 2 and lab[0] in SLD))


def base_of(d):
    """Домен второго уровня (или третьего под зоной из списков выше): yandex.com.tr, firm.msk.ru."""
    lab = d.split('.')
    k = 3 if len(lab) >= 3 and ('.'.join(lab[-2:]) in RU_ZONES or lab[-2] in SLD) else 2
    return '.'.join(lab[-k:])


def pb_varint(n):
    b = bytearray()
    while True:
        x = n & 0x7f
        n >>= 7
        b.append(x | (0x80 if n else 0))
        if not n:
            return bytes(b)


def pb_len(field, data):
    return pb_varint(field << 3 | 2) + pb_varint(len(data)) + data


def pb_int(field, n):
    return pb_varint(field << 3) + pb_varint(n)


def xray_geoip(lists):
    out = []
    for g, nets in lists.items():
        body = [pb_len(1, TAGS[g].encode())]
        for n in nets:
            body.append(pb_len(2, pb_len(1, n.network_address.packed) + pb_int(2, n.prefixlen)))
        out.append(pb_len(1, b''.join(body)))
    return b''.join(out)


def xray_geosite(doms):
    out = []
    for g, names in doms.items():
        body = [pb_len(1, TAGS[g].encode())]
        for d in names:
            body.append(pb_len(2, pb_int(1, 2) + pb_len(2, d.encode())))
        out.append(pb_len(1, b''.join(body)))
    return b''.join(out)


def complement(excl, full):
    """full без всех сетей excl. Один проход по отсортированным сетям: время линейное
    (прежний перебор address_exclude на 5 тыс. разрозненных адресов шёл две минуты)."""
    addr = ia.IPv4Address if full.version == 4 else ia.IPv6Address
    cur, end = int(full.network_address), int(full.broadcast_address)
    out = []
    for e in sorted(ia.collapse_addresses(x for x in excl if x.version == full.version)):
        a, b = int(e.network_address), int(e.broadcast_address)
        if b < cur or a > end:
            continue
        if a > cur:
            out.extend(ia.summarize_address_range(addr(cur), addr(a - 1)))
        cur = b + 1
        if cur > end:
            return out
    out.extend(ia.summarize_address_range(addr(cur), addr(end)))
    return out


LAN4 = [ia.ip_network(x) for x in ('0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
                                     '172.16.0.0/12', '192.168.0.0/16', '224.0.0.0/3')]
LAN6 = [ia.ip_network(x) for x in ('::1/128', 'fc00::/7', 'fe80::/10', 'ff00::/8')]
# Дополнительные служебные/документационные диапазоны, которых не должно быть в bypass CIDR.
BYPASS_RESERVED4 = [ia.ip_network(x) for x in ('192.0.0.0/24', '192.0.2.0/24', '198.18.0.0/15',
                                               '198.51.100.0/24', '203.0.113.0/24')]
BYPASS_RESERVED6 = [ia.ip_network(x) for x in ('::/128', '::ffff:0:0/96', '100::/64', '2001:db8::/32')]
# Частные сети в профиле Happ — как в профиле по умолчанию из документации Happ.
HAPP_LAN = ['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '169.254.0.0/16', '224.0.0.0/4', '255.255.255.255']
# Варианты DNS для профилей Happ / INCY: Cloudflare DoH, Google DoH и без настроек DNS.
HAPP_DNS = {
    'cf': {
        'RemoteDNSType': 'DoH',
        'RemoteDNSDomain': 'https://cloudflare-dns.com/dns-query',
        'RemoteDNSIP': '1.1.1.1',
        'DomesticDNSType': 'DoU',
        'DomesticDNSDomain': '',
        'DomesticDNSIP': '77.88.8.8',
    },
    'gg': {
        'RemoteDNSType': 'DoH',
        'RemoteDNSDomain': 'https://dns.google/dns-query',
        'RemoteDNSIP': '8.8.8.8',
        'DomesticDNSType': 'DoU',
        'DomesticDNSDomain': '',
        'DomesticDNSIP': '77.88.8.8',
    },
    'off': {},
}
HAPP_DNS_SFX = {'cf': '', 'gg': '-gg', 'off': '-nodns'}
# Объединённые наборы для sing-box (.srs) и mihomo (одна пара файлов вместо 4–8).
BUNDLES = {
    'runet': ('yandex', 'russia', 'vk', 'whitelist'),
    'ru-core': ('yandex', 'russia', 'vk'),
    'bypass': ('geoblock', 'refilter'),
}
# v2rayA RoutingA: жёсткий предел v2rayA — 1 MiB, держим запас вдвое (512 KiB).
V2RAYA_MAX_BYTES = 524288
V2RAYA_CHUNK = 16
ROUTING_LAN4 = ('10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12', '192.168.0.0/16')
ROUTING_LAN6 = ('fc00::/7', 'fe80::/10', '::1/128')
RU_DNS = ('77.88.8.8', '77.88.8.1')
# Постоянные пресеты (presets/): (slug, groups, action, title_ru, title_en).
PRESET_CATALOG = (
    ('runet', ('yandex', 'russia', 'vk', 'whitelist'), 'direct',
     'Весь рунет и банки (напрямую)', 'All Runet & banks (direct)'),
    ('ru-core', ('yandex', 'russia', 'vk'), 'direct',
     'Яндекс + сервисы рунета + ВК (напрямую)', 'Yandex + RU services + VK (direct)'),
    ('whitelist', ('whitelist',), 'direct',
     'RoscomVPN: рунет и банки (напрямую)', 'RoscomVPN whitelist & banks (direct)'),
    ('yandex', ('yandex',), 'direct',
     'Яндекс (напрямую)', 'Yandex (direct)'),
    ('block-vk', ('vk',), 'block',
     'Блокировать ВК и Mail.ru', 'Block VK & Mail.ru'),
    ('block-ru', ('yandex', 'russia', 'vk', 'whitelist'), 'block',
     'Блокировать весь рунет (на сервере)', 'Block all Runet (server)'),
    ('geoblock', ('geoblock',), 'proxy',
     'Популярные сервисы и ИИ (только через VPN)', 'Popular services & AI (via VPN)'),
    ('bypass', ('geoblock', 'refilter'), 'proxy',
     'Весь обход: популярные + Re:filter (только через VPN)', 'Full bypass: popular + Re:filter (via VPN)'),
)


def is_domain_or_sub(d, blocked):
    if d in blocked:
        return True
    parts = d.split('.')
    return any('.'.join(parts[i:]) in blocked for i in range(1, len(parts) - 1))


def subtract_nets(nets, excl, version):
    """Убрать из nets все пересечения с excl (одной версии IP), вернуть схлопнутый список."""
    src = list(ia.collapse_addresses(n for n in nets if n.version == version))
    if not src:
        return []
    ex = list(ia.collapse_addresses(n for n in excl if n.version == version))
    if not ex:
        return src
    addr = ia.IPv4Address if version == 4 else ia.IPv6Address
    out = []
    j, m = 0, len(ex)
    for n in src:
        cur, end = int(n.network_address), int(n.broadcast_address)
        while j < m and int(ex[j].broadcast_address) < cur:
            j += 1
        k = j
        while k < m and int(ex[k].network_address) <= end:
            ea, eb = int(ex[k].network_address), int(ex[k].broadcast_address)
            if ea > cur:
                out.extend(ia.summarize_address_range(addr(cur), addr(ea - 1)))
            cur = eb + 1
            if cur > end:
                break
            k += 1
        if cur <= end:
            out.extend(ia.summarize_address_range(addr(cur), addr(end)))
    return list(ia.collapse_addresses(out))


def dedup_domains(names):
    """Убрать дочерние домены при наличии родителя и отсортировать."""
    s = set(names)
    keep = []
    for d in s:
        parts = d.split('.')
        if not any('.'.join(parts[i:]) in s for i in range(1, len(parts) - 1)):
            keep.append(d)
    return sorted(keep)


def merge_nets(groups, nets_map):
    """Объединить и схлопнуть IPv4 и IPv6 сети по нескольким группам."""
    v4 = sorted(ia.collapse_addresses(n for g in groups for n in nets_map[g] if n.version == 4))
    v6 = sorted(ia.collapse_addresses(n for g in groups for n in nets_map[g] if n.version == 6))
    return v4 + v6


def v2raya_routinga(label, action, dom_list, net_list):
    """Самодостаточный файл RoutingA для v2rayA (Settings -> RoutingA -> URL, автообновление 24ч).
    Все CIDR в кавычках: без кавычек двоеточия IPv6 ломают разбор RoutingA."""
    lines = [
        '# Aegis RoutingA: %s (%s) — https://github.com/anten-ka/aegis' % (label, action),
        'default: direct' if action == 'proxy' else 'default: proxy',
        'ip(%s) -> direct' % ', '.join('"%s"' % x for x in ROUTING_LAN4),
        'ip(%s) -> direct' % ', '.join('"%s"' % x for x in ROUTING_LAN6),
    ]
    if action in ('direct', 'proxy'):
        lines.append('ip(%s) -> direct' % ', '.join('"%s/32"' % x for x in RU_DNS))
    if action == 'proxy':
        lines.append('ip(%s) -> proxy' % ', '.join('"%s/32"' % x for x in REMOTE_DNS_ALL))
    for i in range(0, len(dom_list), V2RAYA_CHUNK):
        lines.append('domain(%s) -> %s' % (
            ', '.join('domain: %s' % d for d in dom_list[i:i + V2RAYA_CHUNK]), action))
    for i in range(0, len(net_list), V2RAYA_CHUNK):
        lines.append('ip(%s) -> %s' % (
            ', '.join('"%s"' % n for n in net_list[i:i + V2RAYA_CHUNK]), action))
    return '\n'.join(lines) + '\n'


def v2raya_ext_routinga(label, action, groups):
    """Компактный файл RoutingA для v2rayA со ссылками ext: на aegis-site.dat / aegis-ip.dat."""
    tags = [FILE[g] for g in groups]
    lines = [
        '# Aegis RoutingA (ext): %s (%s) — https://github.com/anten-ka/aegis' % (label, action),
        'default: direct' if action == 'proxy' else 'default: proxy',
        'ip(%s) -> direct' % ', '.join('"%s"' % x for x in ROUTING_LAN4),
        'ip(%s) -> direct' % ', '.join('"%s"' % x for x in ROUTING_LAN6),
    ]
    if action in ('direct', 'proxy'):
        lines.append('ip(%s) -> direct' % ', '.join('"%s/32"' % x for x in RU_DNS))
    if action == 'proxy':
        lines.append('ip(%s) -> proxy' % ', '.join('"%s/32"' % x for x in REMOTE_DNS_ALL))
    lines.append('domain(%s) -> %s' % (
        ', '.join('ext:"aegis-site.dat:%s"' % t for t in tags), action))
    lines.append('ip(%s) -> %s' % (
        ', '.join('ext:"aegis-ip.dat:%s"' % t for t in tags), action))
    return '\n'.join(lines) + '\n'


def xkeen_config_json():
    """/opt/etc/xkeen/xkeen.json — автообновление aegis-ip.dat и aegis-site.dat средствами XKeen 2.3+."""
    return {
        'xkeen': {
            'retries_download': 3,
            'retry_delay_download': 5,
            'xray': {
                'geofile_update': True,
                'geodata': [
                    {'file': 'aegis-ip.dat', 'url': PUB + 'xray/aegis-ip.dat'},
                    {'file': 'aegis-site.dat', 'url': PUB + 'xray/aegis-site.dat'},
                ],
            },
        },
    }


def xkeen_inbounds_json(mode):
    """03_inbounds.json для XKeen 2.3+ и Xray v26 (protocol: tunnel, allowedNetwork, DSCP 61 force-proxy-*)."""
    if mode == 'hybrid':
        inbounds = [
            {
                'tag': 'redirect',
                'port': 1181,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp', 'followRedirect': True},
                'sniffing': {'enabled': True, 'destOverride': ['http', 'tls'], 'routeOnly': True},
            },
            {
                'tag': 'tproxy',
                'port': 1181,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'udp', 'followRedirect': True},
                'streamSettings': {'sockopt': {'tproxy': 'tproxy'}},
                'sniffing': {'enabled': True, 'destOverride': ['quic'], 'routeOnly': True},
            },
            {
                'tag': 'force-proxy-redirect',
                'port': 1191,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp', 'followRedirect': True},
            },
            {
                'tag': 'force-proxy-tproxy',
                'port': 1191,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'udp', 'followRedirect': True},
                'streamSettings': {'sockopt': {'tproxy': 'tproxy'}},
            },
        ]
    elif mode == 'tproxy':
        inbounds = [
            {
                'tag': 'tproxy',
                'port': 1181,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp,udp', 'followRedirect': True},
                'streamSettings': {'sockopt': {'tproxy': 'tproxy'}},
                'sniffing': {'enabled': True, 'destOverride': ['http', 'tls', 'quic'], 'routeOnly': True},
            },
            {
                'tag': 'force-proxy-tproxy',
                'port': 1191,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp,udp', 'followRedirect': True},
                'streamSettings': {'sockopt': {'tproxy': 'tproxy'}},
            },
        ]
    elif mode == 'redirect':
        inbounds = [
            {
                'tag': 'redirect',
                'port': 1181,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp', 'followRedirect': True},
                'sniffing': {'enabled': True, 'destOverride': ['http', 'tls'], 'routeOnly': True},
            },
            {
                'tag': 'force-proxy-redirect',
                'port': 1191,
                'protocol': 'tunnel',
                'settings': {'allowedNetwork': 'tcp', 'followRedirect': True},
            },
        ]
    else:
        raise ValueError('неизвестный режим XKeen inbounds: %r' % (mode,))
    return {'inbounds': inbounds}


def xkeen_routing_json(groups, action):
    """05_routing.json для XKeen 2.3+ (hybrid inbound tags, vless-reality, ext:aegis-*.dat)."""
    tags = [FILE[g] for g in groups]
    if action == 'proxy':
        out_tag = 'vless-reality'
        final_tag = 'direct'
    else:
        out_tag = 'direct' if action == 'direct' else 'block'
        final_tag = 'vless-reality'
    rules = [
        {
            'type': 'field',
            'inboundTag': ['force-proxy-redirect', 'force-proxy-tproxy'],
            'outboundTag': 'vless-reality',
        },
        {
            'type': 'field',
            'ip': list(ROUTING_LAN4) + list(ROUTING_LAN6),
            'outboundTag': 'direct',
        },
    ]
    if action in ('direct', 'proxy'):
        rules.append({
            'type': 'field',
            'ip': list(RU_DNS),
            'outboundTag': 'direct',
        })
    if action == 'proxy':
        rules.append({
            'type': 'field',
            'ip': list(REMOTE_DNS_ALL),
            'outboundTag': 'vless-reality',
        })
    rules.append({
        'type': 'field',
        'domain': ['ext:aegis-site.dat:%s' % t for t in tags],
        'outboundTag': out_tag,
    })
    rules.append({
        'type': 'field',
        'ip': ['ext:aegis-ip.dat:%s' % t for t in tags],
        'outboundTag': out_tag,
    })
    rules.append({
        'type': 'field',
        'inboundTag': ['redirect', 'tproxy'],
        'outboundTag': final_tag,
    })
    return {
        'routing': {
            'domainStrategy': 'IPIfNonMatch',
            'rules': rules,
        },
    }


def xkeen_dns_json(groups, provider, action='direct'):
    """02_dns.json для XKeen: раздельное разрешение доменов.
    action='direct': домены рунета -> 77.88.8.8, остальное -> CF/Google;
    action='proxy': домены обхода -> CF/Google (через VPN), остальное -> 77.88.8.8/77.88.8.1 (напрямую)."""
    tags = [FILE[g] for g in groups]
    upstream = ['1.1.1.1', '1.0.0.1'] if provider == 'cf' else ['8.8.8.8', '8.8.4.4']
    if action == 'proxy':
        return {
            'dns': {
                'queryStrategy': 'UseIP',
                'servers': [
                    {
                        'address': upstream[0],
                        'domains': ['ext:aegis-site.dat:%s' % t for t in tags],
                        'skipFallback': True,
                    },
                    *RU_DNS,
                ],
            },
        }
    return {
        'dns': {
            'queryStrategy': 'UseIP',
            'servers': [
                {
                    'address': RU_DNS[0],
                    'domains': ['ext:aegis-site.dat:%s' % t for t in tags],
                    'skipFallback': True,
                },
                *upstream,
            ],
        },
    }


def mihomo_rules_yaml(slug, target, action):
    """Фрагмент rule-providers (interval: 86400) и rules для mihomo / Nikki / OpenClash."""
    act_str = 'PROXY' if action == 'proxy' else ('DIRECT' if action == 'direct' else 'REJECT')
    lines = [
        '# Aegis mihomo rules: %s (%s) — https://github.com/anten-ka/aegis' % (slug, action),
        'rule-providers:',
        '  aegis-%s-domain:' % target,
        '    type: http',
        '    behavior: domain',
        '    format: text',
        '    url: %smihomo/%s-domain.txt' % (PUB, target),
        '    path: ./rule-set/aegis-%s-domain.txt' % target,
        '    interval: 86400',
        '  aegis-%s-ip:' % target,
        '    type: http',
        '    behavior: ipcidr',
        '    format: text',
        '    url: %smihomo/%s-ip.txt' % (PUB, target),
        '    path: ./rule-set/aegis-%s-ip.txt' % target,
        '    interval: 86400',
        '',
        'rules:',
        '  - RULE-SET,aegis-%s-domain,%s' % (target, act_str),
        '  - RULE-SET,aegis-%s-ip,%s,no-resolve' % (target, act_str),
    ]
    if action == 'proxy':
        lines.append('  - MATCH,DIRECT')
    return '\n'.join(lines) + '\n'


def singbox_rules_json(target, action):
    """Фрагмент route (rule_set + rules) для sing-box 1.14 (actions, без устаревших block/dns outbound)."""
    rule = {'rule_set': ['aegis-%s-domain' % target, 'aegis-%s-ip' % target]}
    if action == 'proxy':
        rule['action'] = 'route'
        rule['outbound'] = 'proxy'
    elif action == 'direct':
        rule['action'] = 'route'
        rule['outbound'] = 'direct'
    else:
        rule['action'] = 'reject'
    route = {
        'rule_set': [
            {
                'tag': 'aegis-%s-domain' % target,
                'type': 'remote',
                'format': 'binary',
                'url': PUB + 'sing-box/geosite-aegis-%s.srs' % target,
                'update_interval': '24h',
            },
            {
                'tag': 'aegis-%s-ip' % target,
                'type': 'remote',
                'format': 'binary',
                'url': PUB + 'sing-box/geoip-aegis-%s.srs' % target,
                'update_interval': '24h',
            },
        ],
        'rules': [
            {'action': 'sniff'},
            {'protocol': 'dns', 'action': 'hijack-dns'},
            {'ip_is_private': True, 'action': 'route', 'outbound': 'direct'},
            rule,
        ],
    }
    if action == 'proxy':
        route['final'] = 'direct'
    return {'route': route}


def xray_routing_json(groups, action, server=False):
    """Фрагмент routing для Xray (клиентский direct/proxy или серверный blocked)."""
    tags = [FILE[g] for g in groups]
    if server:
        rules = [
            {
                'type': 'field',
                'domain': ['ext:aegis-site.dat:%s' % t for t in tags],
                'outboundTag': 'blocked',
            },
            {
                'type': 'field',
                'ip': ['ext:aegis-ip.dat:%s' % t for t in tags],
                'outboundTag': 'blocked',
            },
        ]
    else:
        out_tag = 'proxy' if action == 'proxy' else ('direct' if action == 'direct' else 'block')
        final_tag = 'direct' if action == 'proxy' else 'proxy'
        rules = [
            {
                'type': 'field',
                'ip': list(ROUTING_LAN4) + list(ROUTING_LAN6),
                'outboundTag': 'direct',
            },
        ]
        if action in ('direct', 'proxy'):
            rules.append({
                'type': 'field',
                'ip': list(RU_DNS),
                'outboundTag': 'direct',
            })
        if action == 'proxy':
            rules.append({
                'type': 'field',
                'ip': list(REMOTE_DNS_ALL),
                'outboundTag': 'proxy',
            })
        rules.append({
            'type': 'field',
            'domain': ['ext:aegis-site.dat:%s' % t for t in tags],
            'outboundTag': out_tag,
        })
        rules.append({
            'type': 'field',
            'ip': ['ext:aegis-ip.dat:%s' % t for t in tags],
            'outboundTag': out_tag,
        })
        rules.append({
            'type': 'field',
            'network': 'tcp,udp',
            'outboundTag': final_tag,
        })
    return {
        'routing': {
            'domainStrategy': 'IPIfNonMatch',
            'rules': rules,
        },
    }


def allowed_ips(nets):
    v4 = complement([n for n in nets if n.version == 4] + LAN4, ia.ip_network('0.0.0.0/0'))
    v6 = complement([n for n in nets if n.version == 6] + LAN6, ia.ip_network('::/0'))
    return v4 + v6


def combos_of(src_lists):
    """Все наборы списков в порядке src_lists."""
    gs = list(src_lists)
    out = []
    for size in range(1, len(gs) + 1):
        for mask in range(1, 1 << len(gs)):
            c = [g for i, g in enumerate(gs) if mask >> i & 1]
            if len(c) == size:
                out.append(c)
    return out


def combos():
    """Все наборы списков рунета в порядке LISTS: yandex, ru-services, vk, yandex_ru-services, …"""
    return combos_of(LISTS)


def bypass_combos():
    """Наборы списков точечного обхода в порядке BYPASS_LISTS: geoblock, refilter, geoblock_refilter."""
    return combos_of(BYPASS_LISTS)


def combo_name(c):
    return '_'.join(FILE[g] for g in c)


def load_domains(path, never_names):
    doms = {g: set() for g in LISTS}
    shared = set()
    refused = {g: set() for g in LISTS}
    sites = {g: set() for g in LISTS}     # сайты, чьи домены вошли в список
    try:
        lines = open(path, encoding='utf-8').read().split('\n')
    except OSError:
        lines = []
    for ln in lines:
        f = ln.split()
        if len(f) != 3 or f[0] not in LISTS:
            continue
        d = f[2].lower().rstrip('.')
        if not HOST.match(d):
            continue
        if zone_refused(d):
            refused[f[0]].add(d)
            continue
        if (SHARED.search(d) or any(d == x or d.endswith('.' + x) for x in never_names) or
                any(d == x or d.endswith('.' + x) for x in CHECKERS_AND_GLOBAL)):
            shared.add(d)
            continue
        doms[f[0]].add(d)
        if NAME.match(f[1]):
            sites[f[0]].add(f[1])
    out = {}
    for g, s in doms.items():  # домен идёт с поддоменами: дочернее имя при родителе лишнее
        keep = []
        for d in s:
            parts = d.split('.')
            if not any('.'.join(parts[i:]) in s for i in range(1, len(parts) - 1)):
                keep.append(d)
        out[g] = sorted(keep)
    return out, shared, refused, sites


def load_bypass(in_dir, runet_doms, runet_nets):
    """Загрузить и очистить списки точечного обхода (geoblock, refilter) без запросов к RIPEstat.
    Исключаются: любые домены и поддомены из 4 списков рунета, BYPASS_FORBIDDEN_DOMAINS,
    RU_ZONES, HOSTING, CHECKERS_AND_GLOBAL, невалидный HOST, а также все CIDR,
    пересекающиеся с LAN4/LAN6, служебными сетями и любыми сетями/адресами рунета."""
    blocked_doms = (
        {d for g in LISTS for d in runet_doms[g]}
        | set(BYPASS_FORBIDDEN_DOMAINS)
        | set(CHECKERS_AND_GLOBAL)
    )
    excl4 = list(LAN4) + list(BYPASS_RESERVED4) + [n for n in runet_nets if n.version == 4]
    excl6 = list(LAN6) + list(BYPASS_RESERVED6) + [n for n in runet_nets if n.version == 6]
    b_doms = {}
    b_entries = {}
    b_dropped = {}
    for g in BYPASS_LISTS:
        f = FILE[g]
        raw_d = []
        dpath = os.path.join(in_dir, 'bypass-%s-domains.txt' % f)
        try:
            raw_d = [ln.strip().lower().rstrip('.') for ln in open(dpath, encoding='utf-8') if ln.strip()]
        except OSError:
            pass
        if g == 'geoblock':
            raw_d.extend(BYPASS_ESSENTIAL_DOMAINS)
        kept_d = set()
        drop_d_ru = 0
        drop_d_bad = 0
        for d in raw_d:
            if not HOST.match(d) or zone_refused(d):
                drop_d_bad += 1
                continue
            if is_domain_or_sub(d, blocked_doms):
                drop_d_ru += 1
                continue
            kept_d.add(d)
        b_doms[g] = dedup_domains(kept_d)

        raw_v4, raw_v6 = [], []
        drop_ip_bad = 0
        ipath = os.path.join(in_dir, 'bypass-%s-ips.txt' % f)
        try:
            for ln in open(ipath, encoding='utf-8'):
                s = ln.split('#', 1)[0].strip()
                if not s:
                    continue
                try:
                    n = ia.ip_network(s, strict=False)
                except ValueError:
                    drop_ip_bad += 1
                    continue
                if n.version == 4:
                    raw_v4.append(n)
                else:
                    raw_v6.append(n)
        except OSError:
            pass
        col_v4 = list(ia.collapse_addresses(raw_v4))
        col_v6 = list(ia.collapse_addresses(raw_v6))
        clean_v4 = subtract_nets(col_v4, excl4, 4)
        clean_v6 = subtract_nets(col_v6, excl6, 6)
        b_entries[g] = {n: 'bypass | %s' % f for n in clean_v4 + clean_v6}
        b_dropped[g] = {
            'dom_ru': drop_d_ru,
            'dom_bad': drop_d_bad,
            'ip_bad': drop_ip_bad,
            'ip_before': len(col_v4) + len(col_v6),
            'ip_after': len(clean_v4) + len(clean_v6),
        }
    return b_doms, b_entries, b_dropped


def happ_profile(c, action, stamp, dns='cf'):
    """Профиль маршрутизации Happ и INCY (поля — по документации Happ dev-docs/routing и INCY docs-en/routing).
    action='direct'/'block': GlobalProxy='true' (весь мир в VPN, списки — напрямую или блок).
    action='proxy': GlobalProxy='false' (весь мир напрямую, в VPN — только ProxySites/ProxyIp;
    RemoteDNS используется для ProxySites, DomesticDNS — для прямого трафика)."""
    sites = ['geosite:%s' % FILE[g] for g in c]
    ips = ['geoip:%s' % FILE[g] for g in c]
    d = action == 'direct'
    p = action == 'proxy'
    b = action == 'block'
    prof = {
        'Name': 'Aegis: %s (%s)' % (' + '.join(NAME_EN[g] for g in c), action),
        'GlobalProxy': 'false' if p else 'true',
        'Geoipurl': PUB + 'xray/aegis-ip.dat',
        'Geositeurl': PUB + 'xray/aegis-site.dat',
        'LastUpdated': stamp,
        'DnsHosts': {},
        'DirectSites': sites if d else [],
        'DirectIp': (ips if d else []) + HAPP_LAN,
        'ProxySites': sites if p else [],
        'ProxyIp': ips if p else [],
        'BlockSites': sites if b else [],
        'BlockIp': ips if b else [],
        'DomainStrategy': 'IPIfNonMatch',
        'FakeDNS': 'false',
    }
    prof.update(HAPP_DNS[dns])
    return prof


def geo_stamp(prev, shas, gen):
    """LastUpdated профилей Happ — когда .dat менялись в последний раз: Happ и INCY по нему
    перекачивают файлы, и без изменений качать незачем."""
    try:
        for f, h in shas.items():
            if open(os.path.join(prev, 'xray', f + '.sha256'), encoding='ascii').read().strip() != h:
                return str(gen)
        t = json.load(open(os.path.join(prev, 'happ', 'yandex-direct.json'), encoding='utf-8'))['LastUpdated']
        if isinstance(t, str) and re.fullmatch(r'[0-9]{9,11}', t):
            return t
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return str(gen)


def export_cores(out, entries, doms, prev, gen):
    files = []

    def put(rel, data, count, core, listed=True):
        p = os.path.join(out, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        mode = 'wb' if isinstance(data, bytes) else 'w'
        with open(p, mode, **({} if mode == 'wb' else {'encoding': 'utf-8'})) as fh:
            fh.write(data)
        if listed:
            files.append((core, rel, count, os.path.getsize(p)))

    nets = {g: sorted(ia.collapse_addresses(n for n in entries[g] if n.version == 4)) +
            sorted(ia.collapse_addresses(n for n in entries[g] if n.version == 6)) for g in ALL_LISTS}
    dat_items = (
        ('aegis-ip.dat', xray_geoip(nets), sum(map(len, nets.values()))),
        ('aegis-site.dat', xray_geosite(doms), sum(map(len, doms.values()))),
    )
    shas = {f: hashlib.sha256(data).hexdigest() for f, data, _ in dat_items}
    # Вычисляем stamp до записи новых .sha256, чтобы --reexport на месте видел прежние хеши.
    stamp = geo_stamp(prev, shas, gen)
    for f, data, cnt in dat_items:
        put('xray/' + f, data, cnt, 'Xray')
        # 64 знака без перевода строки: так ждёт INCY (и скрипт обновления на сервере).
        put('xray/%s.sha256' % f, shas[f], 1, 'Xray', listed=False)
    for g in ALL_LISTS:
        f = FILE[g]
        put('mihomo/%s-ip.txt' % f, ''.join('%s\n' % n for n in nets[g]), len(nets[g]), 'mihomo')
        put('mihomo/%s-domain.txt' % f, ''.join('+.%s\n' % d for d in doms[g]), len(doms[g]), 'mihomo')
        v4 = [n for n in nets[g] if n.version == 4]
        put('amnezia/%s.json' % f, json.dumps([{'hostname': str(n), 'ip': ''} for n in v4], indent=1) + '\n',
            len(v4), 'AmneziaVPN')
        put('sing-box/geosite-aegis-%s.json' % f,
            json.dumps({'version': 2, 'rules': [{'domain_suffix': doms[g]}]}, indent=1) + '\n',
            len(doms[g]), 'sing-box')
        put('sing-box/geoip-aegis-%s.json' % f,
            json.dumps({'version': 2, 'rules': [{'ip_cidr': [str(n) for n in nets[g]]}]}, indent=1) + '\n',
            len(nets[g]), 'sing-box')
        put('shadowrocket/%s.list' % f,
            '# Aegis: %s — https://github.com/anten-ka/aegis\n' % ALL_LISTS[g] +
            ''.join('DOMAIN-SUFFIX,%s\n' % d for d in doms[g]) +
            ''.join('IP-CIDR,%s,no-resolve\n' % n for n in nets[g]),
            len(doms[g]) + len(nets[g]), 'Shadowrocket')
    # Объединённые наборы для sing-box и mihomo: runet, ru-core и bypass (geoblock + refilter).
    for slug, groups in BUNDLES.items():
        b_doms = dedup_domains(d for g in groups for d in doms[g])
        b_nets = merge_nets(groups, nets)
        put('mihomo/%s-domain.txt' % slug, ''.join('+.%s\n' % d for d in b_doms), len(b_doms), 'mihomo')
        put('mihomo/%s-ip.txt' % slug, ''.join('%s\n' % n for n in b_nets), len(b_nets), 'mihomo')
        put('sing-box/geosite-aegis-%s.json' % slug,
            json.dumps({'version': 2, 'rules': [{'domain_suffix': b_doms}]}, indent=1) + '\n',
            len(b_doms), 'sing-box')
        put('sing-box/geoip-aegis-%s.json' % slug,
            json.dumps({'version': 2, 'rules': [{'ip_cidr': [str(n) for n in b_nets]}]}, indent=1) + '\n',
            len(b_nets), 'sing-box')
    # WireGuard: одна строка AllowedIPs на туннель — каждый набор списков отдельным файлом.
    # Happ и INCY: один активный профиль — на каждый набор, все 3 направления (direct, block, proxy).
    # v2rayA: самодостаточный RoutingA на каждый набор и действие (прямая ссылка с автообновлением 24ч).
    wg_cache = {}
    happ_cache = {}
    v2raya_cache = {}
    for c in combos():
        name = combo_name(c)
        own = [n for g in c for n in entries[g] if entries[g][n].endswith('целиком')]
        for kind, src in (('compact', own), ('full', [n for g in c for n in nets[g]])):
            a = allowed_ips(src)
            txt = 'AllowedIPs = %s\n' % ', '.join(map(str, a))
            wg_cache[(name, kind)] = (txt, len(a))
            put('wireguard/%s-allowedips-%s.txt' % (name, kind), txt, len(a), 'WireGuard / AmneziaWG')
        c_doms = dedup_domains(d for g in c for d in doms[g])
        c_nets = merge_nets(c, nets)
        # WireGuard proxy-ips для наборов рунета (например, доступ к РФ из-за границы через VPN в РФ).
        wp_txt = 'AllowedIPs = %s\n' % ', '.join(map(str, c_nets))
        wg_cache[(name, 'proxy')] = (wp_txt, len(c_nets))
        put('wireguard/%s-proxy-ips.txt' % name, wp_txt, len(c_nets), 'WireGuard / AmneziaWG')
        for action in ('direct', 'block', 'proxy'):
            for dns, sfx in HAPP_DNS_SFX.items():
                h_txt = json.dumps(happ_profile(c, action, stamp, dns), ensure_ascii=False, separators=(',', ':')) + '\n'
                happ_cache[(name, action, dns)] = h_txt
                put('happ/%s-%s%s.json' % (name, action, sfx), h_txt, len(c), 'Happ / INCY')
            v_txt = v2raya_routinga(name, action, c_doms, c_nets)
            v2raya_cache[(name, action)] = (v_txt, len(c_doms) + len(c_nets))
            put('v2raya/%s-%s.txt' % (name, action), v_txt, len(c_doms) + len(c_nets), 'v2rayA')
    # Точечный обход (geoblock, refilter, geoblock_refilter): WireGuard proxy-ips, Happ (direct/block/proxy),
    # v2rayA самодостаточный только для geoblock (direct/block/proxy < 512 KiB; refilter -> только ext:.dat).
    for c in bypass_combos():
        name = combo_name(c)
        c_doms = dedup_domains(d for g in c for d in doms[g])
        c_nets = merge_nets(c, nets)
        # WireGuard: прямое включение bypass CIDR в туннель (не complement!).
        w_txt = 'AllowedIPs = %s\n' % ', '.join(map(str, c_nets))
        wg_cache[(name, 'proxy')] = (w_txt, len(c_nets))
        put('wireguard/%s-proxy-ips.txt' % name, w_txt, len(c_nets), 'WireGuard / AmneziaWG')
        # Happ / INCY: все 3 направления (proxy: GlobalProxy=false; direct/block: GlobalProxy=true).
        for action in ('direct', 'block', 'proxy'):
            for dns, sfx in HAPP_DNS_SFX.items():
                h_txt = json.dumps(happ_profile(c, action, stamp, dns), ensure_ascii=False, separators=(',', ':')) + '\n'
                happ_cache[(name, action, dns)] = h_txt
                put('happ/%s-%s%s.json' % (name, action, sfx), h_txt, len(c), 'Happ / INCY')
            # v2rayA: самодостаточный RoutingA только для geoblock (< 512 KiB; refilter ~75k доменов -> только ext:.dat).
            if c == ['geoblock']:
                v_txt = v2raya_routinga(name, action, c_doms, c_nets)
                v2raya_cache[(name, action)] = (v_txt, len(c_doms) + len(c_nets))
                put('v2raya/%s-%s.txt' % (name, action), v_txt, len(c_doms) + len(c_nets), 'v2rayA')
    # Постоянные человекочитаемые пресеты (presets/).
    put('presets/xkeen/xkeen.json', json.dumps(xkeen_config_json(), ensure_ascii=False, indent=2) + '\n', 2, 'XKeen')
    for mode in ('hybrid', 'tproxy', 'redirect'):
        doc = xkeen_inbounds_json(mode)
        put('presets/xkeen/03_inbounds-%s.json' % mode,
            json.dumps(doc, ensure_ascii=False, indent=2) + '\n', len(doc['inbounds']), 'XKeen')
    runet_groups = BUNDLES['runet']
    bypass_groups = BUNDLES['bypass']
    for prov in ('cf', 'gg'):
        doc = xkeen_dns_json(runet_groups, prov, action='direct')
        put('presets/xkeen/runet-02_dns-%s.json' % prov,
            json.dumps(doc, ensure_ascii=False, indent=2) + '\n', len(doc['dns']['servers']), 'XKeen')
        bdoc = xkeen_dns_json(bypass_groups, prov, action='proxy')
        put('presets/xkeen/bypass-02_dns-%s.json' % prov,
            json.dumps(bdoc, ensure_ascii=False, indent=2) + '\n', len(bdoc['dns']['servers']), 'XKeen')
    put('presets/v2raya/runet-ext-direct.txt',
        v2raya_ext_routinga('runet', 'direct', runet_groups), len(runet_groups), 'v2rayA')
    for slug_ext, ext_groups in (('geoblock', ('geoblock',)), ('refilter', ('refilter',)), ('bypass', bypass_groups)):
        put('presets/v2raya/%s-ext-proxy.txt' % slug_ext,
            v2raya_ext_routinga(slug_ext, 'proxy', ext_groups), len(ext_groups), 'v2rayA')

    preset_entries = []
    for slug, groups, action, title_ru, title_en in PRESET_CATALOG:
        cname = combo_name(groups)
        pfiles = {}
        # XKeen 05_routing (все кроме серверного block-ru)
        if slug != 'block-ru':
            r_rel = 'presets/xkeen/%s-05_routing.json' % slug
            r_doc = xkeen_routing_json(groups, action)
            put(r_rel, json.dumps(r_doc, ensure_ascii=False, indent=2) + '\n', len(r_doc['routing']['rules']), 'XKeen')
            pfiles['xkeen_routing'] = r_rel
        # v2rayA self-contained & ext RoutingA
        if (cname, action) in v2raya_cache:
            v_sfx = '' if action == 'block' else '-' + action
            v_rel = 'presets/v2raya/%s%s.txt' % (slug, v_sfx)
            v_txt, v_cnt = v2raya_cache[(cname, action)]
            put(v_rel, v_txt, v_cnt, 'v2rayA')
            pfiles['v2raya'] = v_rel
        if slug == 'runet':
            pfiles['v2raya_ext'] = 'presets/v2raya/runet-ext-direct.txt'
        elif slug in ('geoblock', 'bypass'):
            pfiles['v2raya_ext'] = 'presets/v2raya/%s-ext-proxy.txt' % slug
        # Happ / INCY (все кроме block-ru; для runet и geoblock также вариант Google DNS)
        if slug != 'block-ru':
            h_sfx = '' if action == 'block' else '-' + action
            h_rel = 'presets/happ/%s%s.json' % (slug, h_sfx)
            put(h_rel, happ_cache[(cname, action, 'cf')], len(groups), 'Happ / INCY')
            pfiles['happ'] = h_rel
            if slug == 'runet':
                hg_rel = 'presets/happ/runet-direct-gg.json'
                put(hg_rel, happ_cache[(cname, action, 'gg')], len(groups), 'Happ / INCY')
                pfiles['happ_gg'] = hg_rel
            elif slug == 'geoblock':
                hg_rel = 'presets/happ/geoblock-proxy-gg.json'
                put(hg_rel, happ_cache[(cname, action, 'gg')], len(groups), 'Happ / INCY')
                pfiles['happ_gg'] = hg_rel
        # mihomo и sing-box фрагменты (runet, ru-core, whitelist, block-vk, geoblock, bypass)
        if slug in ('runet', 'ru-core', 'whitelist', 'block-vk', 'geoblock', 'bypass'):
            target = 'vk' if slug == 'block-vk' else slug
            m_rel = 'presets/mihomo/%s-rules.yaml' % slug
            put(m_rel, mihomo_rules_yaml(slug, target, action), 2, 'mihomo')
            pfiles['mihomo'] = m_rel
            sb_rel = 'presets/sing-box/%s-rules.json' % slug
            sb_doc = singbox_rules_json(target, action)
            put(sb_rel, json.dumps(sb_doc, ensure_ascii=False, indent=2) + '\n',
                len(sb_doc['route']['rule_set']), 'sing-box')
            pfiles['sing_box'] = sb_rel
        # Xray routing фрагменты (клиентские runet/whitelist/geoblock/bypass и серверные block-vk/block-ru)
        if slug in ('runet', 'whitelist', 'geoblock', 'bypass'):
            x_rel = 'presets/xray/%s-routing.json' % slug
            x_doc = xray_routing_json(groups, action, server=False)
            put(x_rel, json.dumps(x_doc, ensure_ascii=False, indent=2) + '\n', len(x_doc['routing']['rules']), 'Xray')
            pfiles['xray'] = x_rel
        elif slug in ('block-vk', 'block-ru'):
            x_rel = 'presets/xray/server-%s.json' % slug
            x_doc = xray_routing_json(groups, action, server=True)
            put(x_rel, json.dumps(x_doc, ensure_ascii=False, indent=2) + '\n', len(x_doc['routing']['rules']), 'Xray')
            pfiles['xray'] = x_rel
        # WireGuard / AmneziaWG
        if slug in ('runet', 'ru-core', 'whitelist'):
            w_rel = 'presets/wireguard/%s-allowedips.txt' % slug
            w_txt, w_cnt = wg_cache[(cname, 'compact')]
            put(w_rel, w_txt, w_cnt, 'WireGuard / AmneziaWG')
            pfiles['wireguard'] = w_rel
            if slug == 'runet':
                wf_rel = 'presets/wireguard/runet-allowedips-full.txt'
                wf_txt, wf_cnt = wg_cache[(cname, 'full')]
                put(wf_rel, wf_txt, wf_cnt, 'WireGuard / AmneziaWG')
                pfiles['wireguard_full'] = wf_rel
        elif slug in ('geoblock', 'bypass'):
            w_rel = 'presets/wireguard/%s-proxy-ips.txt' % slug
            w_txt, w_cnt = wg_cache[(cname, 'proxy')]
            put(w_rel, w_txt, w_cnt, 'WireGuard / AmneziaWG')
            pfiles['wireguard'] = w_rel
        preset_entries.append({
            'slug': slug,
            'title': title_ru,
            'title_en': title_en,
            'lists': [FILE[g] for g in groups],
            'action': action,
            'files': pfiles,
        })

    index_doc = {
        'format': 1,
        'generated': gen,
        'base': PUB,
        'shared': {
            'xray_ip_dat': 'xray/aegis-ip.dat',
            'xray_site_dat': 'xray/aegis-site.dat',
            'xray_ip_sha256': 'xray/aegis-ip.dat.sha256',
            'xray_site_sha256': 'xray/aegis-site.dat.sha256',
            'xkeen_json': 'presets/xkeen/xkeen.json',
            'xkeen_inbounds_hybrid': 'presets/xkeen/03_inbounds-hybrid.json',
            'xkeen_inbounds_tproxy': 'presets/xkeen/03_inbounds-tproxy.json',
            'xkeen_inbounds_redirect': 'presets/xkeen/03_inbounds-redirect.json',
            'xkeen_dns_cf': 'presets/xkeen/runet-02_dns-cf.json',
            'xkeen_dns_gg': 'presets/xkeen/runet-02_dns-gg.json',
            'xkeen_bypass_dns_cf': 'presets/xkeen/bypass-02_dns-cf.json',
            'xkeen_bypass_dns_gg': 'presets/xkeen/bypass-02_dns-gg.json',
            'v2raya_runet_ext': 'presets/v2raya/runet-ext-direct.txt',
            'v2raya_geoblock_ext': 'presets/v2raya/geoblock-ext-proxy.txt',
            'v2raya_refilter_ext': 'presets/v2raya/refilter-ext-proxy.txt',
            'v2raya_bypass_ext': 'presets/v2raya/bypass-ext-proxy.txt',
            'singbox_runet_geosite': 'sing-box/geosite-aegis-runet.srs',
            'singbox_runet_geoip': 'sing-box/geoip-aegis-runet.srs',
            'singbox_ru_core_geosite': 'sing-box/geosite-aegis-ru-core.srs',
            'singbox_ru_core_geoip': 'sing-box/geoip-aegis-ru-core.srs',
            'singbox_geoblock_geosite': 'sing-box/geosite-aegis-geoblock.srs',
            'singbox_geoblock_geoip': 'sing-box/geoip-aegis-geoblock.srs',
            'singbox_refilter_geosite': 'sing-box/geosite-aegis-refilter.srs',
            'singbox_refilter_geoip': 'sing-box/geoip-aegis-refilter.srs',
            'singbox_bypass_geosite': 'sing-box/geosite-aegis-bypass.srs',
            'singbox_bypass_geoip': 'sing-box/geoip-aegis-bypass.srs',
            'mihomo_runet_domain': 'mihomo/runet-domain.txt',
            'mihomo_runet_ip': 'mihomo/runet-ip.txt',
            'mihomo_ru_core_domain': 'mihomo/ru-core-domain.txt',
            'mihomo_ru_core_ip': 'mihomo/ru-core-ip.txt',
            'mihomo_geoblock_domain': 'mihomo/geoblock-domain.txt',
            'mihomo_geoblock_ip': 'mihomo/geoblock-ip.txt',
            'mihomo_refilter_domain': 'mihomo/refilter-domain.txt',
            'mihomo_refilter_ip': 'mihomo/refilter-ip.txt',
            'mihomo_bypass_domain': 'mihomo/bypass-domain.txt',
            'mihomo_bypass_ip': 'mihomo/bypass-ip.txt',
            'aegis_update_sh': 'scripts/aegis-update.sh',
        },
        'presets': preset_entries,
    }
    put('presets/index.json', json.dumps(index_doc, ensure_ascii=False, indent=2) + '\n',
        len(preset_entries), 'Presets')
    return files


def write_meta(out, gen, ok):
    with open(os.path.join(out, 'meta'), 'w', encoding='utf-8') as fh:
        fh.write('format=1\ngenerated=%d\nok=%d\n' % (gen, 1 if ok else 0))


def stop_new(out, new_keys, limit, rows, notes, t0):
    """Новых блоков больше предела: RIPE не спрашиваем вовсе, публиковать нечего."""
    os.makedirs(out, exist_ok=True)
    nk = set(new_keys)
    per = collections.Counter()
    for g, s, a in rows:
        if key_of(a) in nk:
            per[(g, s)] += 1
    ts = datetime.datetime.now(datetime.timezone.utc).strftime('%d.%m.%Y %H:%M UTC')
    L = ['# Aegis: маршрутизация к сервисам рунета', '',
         '**%s** · %.0f с · ❌ не публикуем — остаются прошлые списки' % (ts, time.time() - t0), '',
         '## Проверки', '',
         '- ❌ новых блоков для RIPE: %d — больше предела %d. RIPE не спрашивали.' % (len(new_keys), limit)]
    L += ['- ' + n for n in notes]
    L += ['', 'Если рост настоящий (новый список, большая выгрузка сайта) — запустите сборку вручную '
          '(Actions → build → Run workflow) с new_max не меньше %d.' % len(new_keys), '',
          '| Список | Сайт | Новых блоков |', '|---|---|---:|']
    for (g, s), n in per.most_common(15):
        L.append('| %s | %s | %d |' % (LISTS[g], md(s), n))
    with open(os.path.join(out, 'summary.md'), 'w', encoding='utf-8') as fh:
        fh.write('\n'.join(L) + '\n')
    write_meta(out, now(), False)
    print('ok=0 new_keys=%d limit=%d calls=0' % (len(new_keys), limit))
    return 1


def new_limit(cached, notes):
    v = os.environ.get('AEGIS_NEW_MAX', '').strip()
    if v:
        if re.fullmatch(r'[0-9]{1,7}', v):
            notes.append('⚠️ предел новых блоков на эту сборку поднят вручную: %d' % int(v))
            return int(v)
        notes.append('⚠️ AEGIS_NEW_MAX — не число, взят обычный предел')
    return NEW_FIRST if not cached else max(NEW_MAX, cached // 2)


def main():
    in_dir, cls_f, prev, out = sys.argv[1:5]
    t0 = time.time()
    gen = now()
    rows = load_site(os.path.join(in_dir, 'site-ip4.txt')) + load_site(os.path.join(in_dir, 'site-ip6.txt'))
    cls = load_classes(cls_f)
    never = [ia.ip_network(x.strip()) for f in ('never4.txt', 'never6.txt')
             for x in open(os.path.join(in_dir, f), encoding='utf-8') if x.strip()]
    never = list(ia.collapse_addresses(n for n in never if n.version == 4)) + \
        list(ia.collapse_addresses(n for n in never if n.version == 6))
    cache, hcache = load_cache(prev)
    seen = load_seen(prev, cache)
    own_cache = load_own_cache(prev)
    fresh = now() - CACHE_DAYS * 86400
    fails, notes = [], []
    try:
        for ln in open(os.path.join(in_dir, 'never-note'), encoding='utf-8'):
            if ln.strip():
                notes.append('⚠️ ' + ln.strip())
    except OSError:
        pass

    # 1. Владелец каждого блока /24 (/48) — RIPE, с кешем прошлой сборки.
    keys = {}
    for g, s, a in rows:
        keys.setdefault(key_of(a), a)
    new_keys = [k for k in keys if k not in cache]
    limit = new_limit(len(cache), notes)
    if len(new_keys) > limit:
        return stop_new(out, new_keys, limit, rows, notes, t0)
    # Устаревшие — не больше REFRESH_MAX за сборку, старые первыми:
    # полный обход растягивается на неделю, RIPE не получает 2 тыс. запросов разом.
    stale = sorted((k for k in keys if k in cache and cache[k][2] < fresh), key=lambda k: cache[k][2])
    need = new_keys + stale[:REFRESH_MAX]
    hits = len(keys) - len(need)

    def look(k):
        d = ripe('network-info', str(keys[k]))
        if d is None:
            return k, None
        p = d.get('prefix') or '-'
        asn = str((d.get('asns') or ['-'])[0])
        try:
            p = str(ia.ip_network(p))
        except (TypeError, ValueError):
            p = '-'
        if not re.fullmatch(r'[0-9]{1,10}', asn):
            asn = '-'
        t = now()
        if p == '-' or asn == '-':  # не объявлена: переспросим через сутки, а не через неделю
            t -= (CACHE_DAYS - EMPTY_DAYS) * 86400
        return k, (p, asn, t)
    with ThreadPoolExecutor(PAR) as ex:
        for k, v in ex.map(look, need):
            if v is not None:
                cache[k] = v
    asns = sorted({cache[k][1] for k in keys if k in cache and cache[k][1] != '-'}, key=int)
    hneed = [a for a in asns if a not in hcache or hcache[a][1] < fresh]
    with ThreadPoolExecutor(PAR) as ex:
        for a, d in zip(hneed, ex.map(lambda a: ripe('as-overview', 'AS' + a), hneed)):
            if d is not None:
                hcache[a] = (clean_holder(d.get('holder')), now())

    # 2. Разбор каждого адреса по правилам.
    kinds = collections.defaultdict(collections.Counter)      # список -> правило -> адресов
    per_site = collections.defaultdict(lambda: collections.defaultdict(set))
    unknown = collections.defaultdict(lambda: [0, set()])
    entries = collections.defaultdict(dict)                    # список -> сеть -> подпись
    own_used = collections.defaultdict(set)
    for g, s, a in rows:
        k = key_of(a)
        if k not in cache:
            kind = 'нет ответа RIPE'
            asn = '-'
        else:
            p, asn, _ = cache[k]
            c = cls.get(asn)
            if p == '-' or asn == '-':
                kind = 'под вопросом'
            elif c is None:
                kind = 'под вопросом'
                unknown[asn][0] += 1
                unknown[asn][1].add(s)
            elif c['class'] == 'own' and svc_ok(s, c['svc']):
                kind = 'своя сеть'
                own_used[g].add(asn)
            elif c['class'] == 'cdn':
                kind = 'CDN — не трогаем'
            else:
                kind = 'адресом'
        kinds[g][kind] += 1
        per_site[(g, s)][kind].add(a)
        if kind == 'адресом':
            n = ia.ip_network(a)
            entries[g].setdefault(n, '%s | AS%s %s | адрес' % (s, asn, (cls.get(asn) or {}).get('owner') or hcache.get(asn, ('?',))[0]))

    # 3. Свои сети — все сети, которые AS объявляет сейчас, целиком.
    # Нет ответа RIPE — сети прошлой сборки (не старше OWN_STALE_DAYS) или стоп:
    # молча выпавший сервис хуже вчерашнего списка.
    own_all = sorted({a for v in own_used.values() for a in v}, key=int)
    with ThreadPoolExecutor(PAR) as ex:
        ann = dict(zip(own_all, ex.map(lambda a: ripe('announced-prefixes', 'AS' + a), own_all)))
    own_nets, own_keep = {}, {}
    for a in own_all:
        live = live_prefixes(ann.get(a))
        old = own_cache.get(a)
        who = 'AS%s (%s)' % (a, cls[a]['owner'])
        why = 'не ответил' if ann.get(a) is None else 'не назвал ни одной объявленной сети'
        if live:
            if old and len(old[1]) >= 4 and 2 * len(live) < len(old[1]):
                notes.append('⚠️ %s: объявленных сетей меньше вдвое (%d → %d)' % (who, len(old[1]), len(live)))
            own_nets[a] = live
            own_keep[a] = (now(), live)
        elif old and old[0] >= now() - OWN_STALE_DAYS * 86400:
            notes.append('⚠️ %s: RIPE %s — взяты сети прошлой сборки (%d, от %s)' % (who, why, len(old[1]), day(old[0])))
            own_nets[a] = old[1]
            own_keep[a] = old
        else:
            fails.append('❌ %s: RIPE %s, свежих сетей прошлой сборки нет — сервис выпал бы из списка' % (who, why))
    for g, used in own_used.items():
        for a in used:
            for n in own_nets.get(a, []):
                entries[g][n] = '%s | AS%s | своя сеть целиком' % (cls[a]['owner'], a)

    # 4. Что не закрываем никогда: частное, служебное, GitHub, Telegram.
    dropped = collections.defaultdict(list)
    for g in LISTS:
        for n in list(entries[g]):
            why = None
            if n.is_private or n.is_reserved or n.is_multicast or n.is_loopback or n.is_link_local:
                why = 'частная или служебная'
            elif any(n.overlaps(x) for x in never if x.version == n.version):
                why = 'GitHub или Telegram'
            if why:
                dropped[g].append((n, why, entries[g].pop(n)))

    # 5. Списки, проверки, сравнение с прошлой сборкой.
    os.makedirs(os.path.join(out, 'lists'), exist_ok=True)
    os.makedirs(os.path.join(out, 'cache'), exist_ok=True)
    summary = {}
    for g in LISTS:
        for v in (4, 6):
            nets = list(ia.collapse_addresses(n for n in entries[g] if n.version == v))
            name = '%s-v%d.txt' % (FILE[g], v)
            u = units(nets, v)
            old = load_prev_list(prev, name)
            ou = units(old, v) if old else None
            summary[(g, v)] = (nets, u, old, ou)
            lim = MAX4_24 if v == 4 else MAX6_48
            if u > lim:
                fails.append('❌ %s: %d блоков — больше потолка %d' % (name, u, lim))
            if ou is not None and v == 4 and u > 3 * max(ou, FLOOR4_24):
                fails.append('❌ %s: охват вырос больше чем втрое (%d → %d блоков /24)' % (name, ou, u))
            if ou and v == 4 and u * 2 < ou:
                fails.append('❌ %s: охват меньше половины прошлого (%d → %d блоков /24)' % (name, ou, u))
            # Строки: точечные адреса почти не двигают охват, их рост виден только здесь.
            if old is not None:
                if len(nets) > 3 * max(len(old), LINES_FLOOR[v]):
                    fails.append('❌ %s: строк больше чем втрое (%d → %d)' % (name, len(old), len(nets)))
                if len(old) >= LINES_SHRINK_MIN and len(nets) * 2 < len(old):
                    fails.append('❌ %s: строк меньше половины прошлого (%d → %d)' % (name, len(old), len(nets)))
            if v == 4 and len(nets) < 50:
                fails.append('❌ %s: всего %d записей' % (name, len(nets)))
            with open(os.path.join(out, 'lists', name), 'w', encoding='utf-8') as fh:
                fh.write(''.join('%s\n' % n for n in nets))
        point = sum(1 for n in entries[g] if n.prefixlen == n.max_prefixlen)
        if point > POINT_MAX:
            fails.append('❌ «%s»: %d адресов точечно — больше потолка %d' % (LISTS[g], point, POINT_MAX))
        with open(os.path.join(out, 'lists', '%s_with_comments.txt' % FILE[g]), 'w', encoding='utf-8') as fh:
            for n in sorted(entries[g], key=lambda n: (n.version, n)):
                fh.write('%s # %s\n' % (n, entries[g][n]))
    asked = len(need) + len(hneed) + len(own_all)
    err_share = STAT['errors'] / max(1, asked)
    if err_share > 0.05:
        fails.append('❌ RIPE не ответил на %.0f%% запросов (%d из %d)' % (100 * err_share, STAT['errors'], asked))

    doms, shared_doms, refused, dom_sites = load_domains(os.path.join(in_dir, 'site-domains.txt'),
                                              ('github.com', 'githubusercontent.com', 'telegram.org', 't.me'))
    dom_new = {}
    for g in LISTS:
        n, title = len(doms[g]), LISTS[g]
        old = load_prev_domains(prev, FILE[g])
        if n < DOM_MIN:
            fails.append('❌ домены «%s»: всего %d' % (title, n))
        if n > DOM_MAX:
            fails.append('❌ домены «%s»: %d — больше потолка %d' % (title, n, DOM_MAX))
        if old is None:
            continue
        if n > 3 * max(len(old), DOM_FLOOR):
            fails.append('❌ домены «%s»: больше чем втрое (%d → %d)' % (title, len(old), n))
        if old and n * 2 < len(old):
            fails.append('❌ домены «%s»: меньше половины прошлого (%d → %d)' % (title, len(old), n))
        added = sorted(set(doms[g]) - old)
        new_b = sorted({base_of(d) for d in added} - {base_of(d) for d in old})
        dom_new[g] = (added, new_b)
        if len(new_b) > NEW_BASES_MAX:
            fails.append('❌ домены «%s»: %d новых доменов второго уровня за сборку — больше %d'
                         % (title, len(new_b), NEW_BASES_MAX))

    # 5b. Списки точечного обхода (geoblock, refilter) — без RIPEstat, со строгой очисткой от ВСЕХ сетей рунета и LAN.
    runet_all_nets = [n for g in LISTS for n in entries[g]]
    b_doms, b_entries, b_dropped = load_bypass(in_dir, doms, runet_all_nets)
    for g in BYPASS_LISTS:
        doms[g] = b_doms[g]
        entries[g] = b_entries[g]
        f, title = FILE[g], BYPASS_LISTS[g]
        for v in (4, 6):
            nets_v = list(ia.collapse_addresses(n for n in entries[g] if n.version == v))
            name = '%s-v%d.txt' % (f, v)
            u = units(nets_v, v)
            old = load_prev_list(prev, name)
            ou = units(old, v) if old else None
            summary[(g, v)] = (nets_v, u, old, ou)
            if v == 4 and len(nets_v) < BYPASS_NETS_MIN:
                fails.append('❌ %s: всего %d записей' % (name, len(nets_v)))
            if len(nets_v) > BYPASS_NETS_MAX:
                fails.append('❌ %s: %d записей — больше потолка %d' % (name, len(nets_v), BYPASS_NETS_MAX))
            if old is not None:
                if len(nets_v) > 3 * max(len(old), LINES_FLOOR[v]):
                    fails.append('❌ %s: строк больше чем втрое (%d → %d)' % (name, len(old), len(nets_v)))
                if len(old) >= LINES_SHRINK_MIN and len(nets_v) * 2 < len(old):
                    fails.append('❌ %s: строк меньше половины прошлого (%d → %d)' % (name, len(old), len(nets_v)))
            with open(os.path.join(out, 'lists', name), 'w', encoding='utf-8') as fh:
                fh.write(''.join('%s\n' % n for n in nets_v))
        with open(os.path.join(out, 'lists', '%s_with_comments.txt' % f), 'w', encoding='utf-8') as fh:
            for n in sorted(entries[g], key=lambda n: (n.version, n)):
                fh.write('%s # %s\n' % (n, entries[g][n]))
        nd = len(doms[g])
        old_d = load_prev_domains(prev, f)
        if nd < BYPASS_DOM_MIN:
            fails.append('❌ домены «%s»: всего %d' % (title, nd))
        if nd > BYPASS_DOM_MAX:
            fails.append('❌ домены «%s»: %d — больше потолка %d' % (title, nd, BYPASS_DOM_MAX))
        if old_d is not None:
            if nd > 3 * max(len(old_d), DOM_FLOOR):
                fails.append('❌ домены «%s»: больше чем втрое (%d → %d)' % (title, len(old_d), nd))
            if old_d and nd * 2 < len(old_d):
                fails.append('❌ домены «%s»: меньше половины прошлого (%d → %d)' % (title, len(old_d), nd))

    core_files = export_cores(out, entries, doms, prev, gen)
    wg = max((cnt, rel) for core, rel, cnt, _ in core_files if core.startswith('WireGuard'))
    if wg[0] > WG_MAX:
        fails.append('❌ %s: %d записей AllowedIPs — больше потолка %d' % (wg[1], wg[0], WG_MAX))
    v2max = max((size, rel) for _, rel, _, size in core_files if rel.startswith('v2raya/'))
    if v2max[0] >= V2RAYA_MAX_BYTES:
        fails.append('❌ %s: %d байт — больше потолка %d байт для v2rayA' % (v2max[1], v2max[0], V2RAYA_MAX_BYTES))

    # Кеш: блок, которого нет на сайте дольше SEEN_DAYS, уходит. Ушедший на время остаётся:
    # иначе после временного провала данных сайта вернувшиеся блоки шли бы как новые
    # и упирались в предел новых — публикация вставала до ручного запуска.
    for k in keys:
        seen[k] = gen
    keep = sorted(k for k in cache if seen.get(k, 0) >= gen - SEEN_DAYS * 86400)
    used_as = {cache[k][1] for k in keep} | set(own_all)
    with open(os.path.join(out, 'cache', 'ripe-nets.tsv'), 'w', encoding='utf-8') as fh:
        for k in keep:
            p, asn, t = cache[k]
            fh.write('%s\t%s\t%s\t%d\n' % (k, p, asn, t))
    with open(os.path.join(out, 'cache', 'ripe-seen.tsv'), 'w', encoding='utf-8') as fh:
        for k in keep:
            fh.write('%s\t%d\n' % (k, seen[k]))
    with open(os.path.join(out, 'cache', 'ripe-as.tsv'), 'w', encoding='utf-8') as fh:
        for a, (hold, t) in sorted(((a, v) for a, v in hcache.items() if a in used_as), key=lambda x: int(x[0])):
            fh.write('%s\t%d\t%s\n' % (a, t, hold))
    with open(os.path.join(out, 'cache', 'ripe-own.tsv'), 'w', encoding='utf-8') as fh:
        for a in own_all:
            if a in own_keep:
                fh.write('%s\t%d\t%s\n' % (a, own_keep[a][0], ' '.join(map(str, own_keep[a][1]))))
        # Своя AS, которой в этой сборке нет, держится, пока её сети годятся как запас.
        for a, (t, nets) in sorted(own_cache.items()):
            if a not in own_all and t >= now() - OWN_STALE_DAYS * 86400:
                fh.write('%s\t%d\t%s\n' % (a, t, ' '.join(map(str, nets))))

    ok = not fails
    # «Все проверки пройдены» — только без замечаний: рядом с ⚠️ это читалось бы как «всё чисто».
    good = '✅ блокирующих ошибок нет, замечания ниже' if notes else '✅ все проверки пройдены'
    checks = (fails if fails else [good]) + notes

    # 6. Панель — $GITHUB_STEP_SUMMARY.
    ts = datetime.datetime.now(datetime.timezone.utc).strftime('%d.%m.%Y %H:%M UTC')
    L = []
    L.append('# Aegis: маршрутизация к сервисам рунета')
    L.append('')
    L.append('**%s** · сборка %.0f с · %s' % (
        ts, time.time() - t0, '✅ можно публиковать' if ok else '❌ не публикуем — остаются прошлые списки'))
    L.append('')
    L.append('## Что в списках')
    L.append('')
    L.append('| Список | Свои сети целиком | Адресов точечно | Охват, блоков /24 | Строк IPv4 | Строк IPv6 | Доменов | С прошлой сборки |')
    L.append('|---|---:|---:|---:|---:|---:|---:|---|')
    for g, title in LISTS.items():
        nets4, u4, old4, ou4 = summary[(g, 4)]
        nets6, _, old6, _ = summary[(g, 6)]
        whole = sum(1 for n in entries[g] if entries[g][n].endswith('целиком'))
        point = sum(1 for n in entries[g] if n.prefixlen == n.max_prefixlen)
        if old4 is None:
            delta = 'первая сборка'
        else:
            add = len(set(nets4 + nets6) - set(old4 + (old6 or [])))
            rem = len(set(old4 + (old6 or [])) - set(nets4 + nets6))
            delta = 'без изменений' if not add and not rem else '+%d / −%d строк' % (add, rem)
        L.append('| **%s** | %d | %d | %d | %d | %d | %d | %s |' % (title, whole, point, u4, len(nets4), len(nets6),
                                                                  len(doms[g]), delta))
    L.append('')
    L.append('goInstaller на сервере примет не больше %d блоков /24 на список. Своя сеть — вся сеть принадлежит сервису '
             'по RIPE; точечно — адрес в облаке, у оператора или хостера.' % MAX4_24)
    L.append('')
    L.append('## Точечный обход (только заблокированное через VPN)')
    L.append('')
    L.append('| Список | Строк IPv4 | Строк IPv6 | Доменов | Исключено (рунет/зоны) | С прошлой сборки |')
    L.append('|---|---:|---:|---:|---:|---|')
    for g, title in BYPASS_LISTS.items():
        nets4, _, old4, _ = summary[(g, 4)]
        nets6, _, old6, _ = summary[(g, 6)]
        if old4 is None:
            delta = 'первая сборка'
        else:
            add = len(set(nets4 + nets6) - set(old4 + (old6 or [])))
            rem = len(set(old4 + (old6 or [])) - set(nets4 + nets6))
            delta = 'без изменений' if not add and not rem else '+%d / −%d строк' % (add, rem)
        bd = b_dropped[g]
        excl_n = bd['dom_ru'] + bd['dom_bad'] + max(0, bd['ip_before'] - bd['ip_after'])
        L.append('| **%s** | %d | %d | %d | %d | %s |' % (
            title, len(nets4), len(nets6), len(doms[g]), excl_n, delta))
    L.append('')
    L.append('## Как разобраны адреса сайта')
    L.append('')
    order = ['своя сеть', 'адресом', 'CDN — не трогаем', 'под вопросом', 'нет ответа RIPE']
    for g, title in LISTS.items():
        tot = sum(kinds[g].values())
        L.append('**%s** — %d адресов с сайта' % (title, tot))
        L.append('')
        L.append('| Правило | Адресов | |')
        L.append('|---|---:|---|')
        for k in order:
            if kinds[g][k]:
                L.append('| %s | %d | `%s` |' % (k, kinds[g][k], bar(kinds[g][k], tot)))
        L.append('')
    L.append('## Сервисы: что попадает в списки')
    L.append('')
    for g, title in LISTS.items():
        L.append('<details><summary>%s — по каждому сайту</summary>' % title)
        L.append('')
        L.append('| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |')
        L.append('|---|---|---:|---:|---:|---:|')
        sites = [(s, d) for (gg, s), d in per_site.items() if gg == g]
        sites.sort(key=lambda x: (-(len(x[1]['своя сеть']) + len(x[1]['адресом'])), x[0]))
        for s, d in sites:
            owners = sorted({cache[key_of(a)][1] for a in d['своя сеть'] if key_of(a) in cache}, key=int)
            L.append('| %s | %s | %d | %d | %d | %d |' % (md(s), ', '.join('AS' + a for a in owners) or '—',
                                                         len(d['своя сеть']), len(d['адресом']),
                                                         len(d['CDN — не трогаем']), len(d['под вопросом'])))
        L.append('')
        L.append('</details>')
        L.append('')
    L.append('## Домены')
    L.append('')
    L.append('Имя покрывает и поддомены. ' + ', '.join('%s — %d' % (LISTS[g], len(doms[g])) for g in LISTS) + '.')
    L.append('')
    by_sfx = collections.Counter('.'.join(d.split('.')[-2:]) for d in shared_doms)
    L.append('Общие домены, где живут чужие сайты и службы, в списки не берём: %s.' % (
        ', '.join('%s — %d' % kv for kv in by_sfx.most_common(6)) or 'нет'))
    ref = sorted({d for s in refused.values() for d in s})
    L.append('')
    L.append('Зоны с чужими сайтами (com.ru, msk.ru, площадки вроде tilda.ws) целиком в списки не берём: %s.' % (
        ', '.join('`%s`' % d for d in ref[:10]) + (' и ещё %d' % (len(ref) - 10) if len(ref) > 10 else '')
        if ref else 'не встретились'))
    for g in LISTS:
        if g in dom_new and dom_new[g][0]:
            added, new_b = dom_new[g]
            L.append('')
            L.append('Новое в «%s»: %d имён, новых доменов второго уровня — %d%s' % (
                LISTS[g], len(added), len(new_b),
                (': ' + ', '.join('`%s`' % d for d in new_b[:20]) + (' …' if len(new_b) > 20 else ''))
                if new_b else ''))
    L.append('')
    L.append('## Файлы для ядер и приложений')
    L.append('')
    L.append('Как подключить — README репозитория и [генератор маршрутизации](https://aegis-routing.github.io/).')
    L.append('')
    L.append('<details><summary>%d файлов</summary>' % len(core_files))
    L.append('')
    L.append('| Для чего | Файл | Записей | Размер |')
    L.append('|---|---|---:|---:|')
    for core, rel, cnt, size in core_files:
        L.append('| %s | `%s` | %d | %s |' % (core, rel, cnt, ('%.0f КБ' % (size / 1024)) if size >= 1024 else '%d Б' % size))
    L.append('')
    L.append('</details>')
    L.append('')
    L.append('## Владельцы, которых нет в таблице')
    L.append('')
    if unknown:
        L.append('Их адреса **в списки не берём**, пока владельца не внесут в `asn-classes.tsv`.')
        L.append('')
        L.append('| AS | Владелец по RIPE | Адресов | Где встретился |')
        L.append('|---|---|---:|---|')
        for a, (n, ss) in sorted(unknown.items(), key=lambda x: (-x[1][0], int(x[0])))[:15]:
            L.append('| AS%s | %s | %d | %s |' % (a, md(hcache.get(a, ('?',))[0]), n, ', '.join(md(x) for x in sorted(ss)[:4])))
        if len(unknown) > 15:
            L.append('')
            L.append('…и ещё %d AS.' % (len(unknown) - 15))
    else:
        L.append('Все владельцы разобраны.')
    L.append('')
    L.append('## Проверки')
    L.append('')
    for c in checks:
        L.append('- ' + c)
    for g in LISTS:
        if dropped[g]:
            L.append('- выкинуто из «%s»: %d (%s)' % (LISTS[g], len(dropped[g]),
                                                  ', '.join(sorted({w for _, w, _ in dropped[g]}))))
    L.append('- RIPE: %d запросов, из кеша %d блоков из %d, без ответа %d' % (STAT['calls'], hits, len(keys), STAT['errors']))
    L.append('')
    L.append('Источники: [russia.iplist.opencck.org](https://russia.iplist.opencck.org) (MIT, rekryt/iplist) · '
             '[roscomvpn-geosite](https://github.com/hydraponique/roscomvpn-geosite) (MIT, hydraponique/roscomvpn-geosite) · '
             '[Re-filter-lists](https://github.com/1andrevich/Re-filter-lists) · '
             '[RIPEstat](https://stat.ripe.net) · правила — `rules/asn-classes.tsv` · '
             '[генератор маршрутизации](https://aegis-routing.github.io/).')
    with open(os.path.join(out, 'summary.md'), 'w', encoding='utf-8') as fh:
        fh.write('\n'.join(L) + '\n')
    write_meta(out, gen, ok)
    # stats.json — для страницы-конфигуратора: сколько чего и когда собрано.
    st = {'format': 1, 'generated': gen, 'lists': {}, 'files': {}}
    for g in LISTS:
        # sites — сайты, от которых в список что-то попало (адрес, сеть, домен);
        # outside — те из них, что не входят в сервисы своих сетей группы
        # (в «ВК» — сайты, которые не порталы VK: страница и README называют их).
        got = {s for (gg, s), d in per_site.items() if gg == g and (d.get('адресом') or d.get('своя сеть'))} | dom_sites[g]
        pats = {p for c in cls.values() if c['class'] == 'own' and any(svc_ok(s, c['svc']) for s in got)
                for p in c['svc']}
        st['lists'][FILE[g]] = {
            'title': LISTS[g],
            'whole': sum(1 for n in entries[g] if entries[g][n].endswith('целиком')),
            'point': sum(1 for n in entries[g] if n.prefixlen == n.max_prefixlen),
            'v4': len(summary[(g, 4)][0]), 'v6': len(summary[(g, 6)][0]),
            'domains': len(doms[g]), 'site_addrs': sum(kinds[g].values()),
            'rules': {k: kinds[g][k] for k in order if kinds[g][k]},
            'sites': sorted(got), 'outside': sorted(s for s in got if not svc_ok(s, pats)),
        }
    for g in BYPASS_LISTS:
        v4_n = len(summary[(g, 4)][0])
        v6_n = len(summary[(g, 6)][0])
        st['lists'][FILE[g]] = {
            'title': BYPASS_LISTS[g],
            'kind': 'bypass',
            'whole': 0,
            'point': sum(1 for n in entries[g] if n.prefixlen == n.max_prefixlen),
            'v4': v4_n,
            'v6': v6_n,
            'domains': len(doms[g]),
            'site_addrs': 0,
            'rules': {},
            'sites': [],
            'outside': [],
        }
    for core, rel, cnt, size in core_files:
        st['files'][rel] = {'core': core, 'count': cnt, 'size': size}
    for g in ALL_LISTS:
        for v in (4, 6):
            p = 'lists/%s-v%d.txt' % (FILE[g], v)
            st['files'][p] = {'core': 'list', 'count': len(summary[(g, v)][0]),
                              'size': os.path.getsize(os.path.join(out, p))}
    with open(os.path.join(out, 'stats.json'), 'w', encoding='utf-8') as fh:
        json.dump(st, fh, ensure_ascii=False, indent=1)
        fh.write('\n')
    print('ok=%d calls=%d errors=%d cache_hits=%d/%d' % (ok, STAT['calls'], STAT['errors'], hits, len(keys)))
    return 0 if ok else 1


def reexport(repo):
    """Пересобрать выгрузки для ядер, v2rayA и presets/ из уже собранных списков в repo."""
    stats_path = os.path.join(repo, 'stats.json')
    st = json.load(open(stats_path, encoding='utf-8'))
    if st.get('format') != 1 or not isinstance(st.get('generated'), int) or not isinstance(st.get('lists'), dict):
        sys.exit('reexport: некорректный stats.json')
    gen = st['generated']
    entries = {}
    doms = {}
    for g in ALL_LISTS:
        f = FILE[g]
        cpath = os.path.join(repo, 'lists', '%s_with_comments.txt' % f)
        g_entries = {}
        for ln in open(cpath, encoding='utf-8'):
            ln = ln.strip()
            if not ln or ln.startswith('#'):
                continue
            if '#' in ln:
                left, right = ln.split('#', 1)
                g_entries[ia.ip_network(left.strip())] = right.strip()
            else:
                g_entries[ia.ip_network(ln)] = ''
        if not g_entries:
            sys.exit('reexport: пустой файл %s' % cpath)
        entries[g] = g_entries
        dpath = os.path.join(repo, 'mihomo', '%s-domain.txt' % f)
        g_doms = [ln.strip()[2:] for ln in open(dpath, encoding='utf-8') if ln.strip().startswith('+.')]
        if not g_doms:
            sys.exit('reexport: пустой файл %s' % dpath)
        doms[g] = g_doms

    # Повторно вычитаем ВСЕ сети рунета + LAN/служебные из bypass-списков и синхронизируем lists/ + stats.json.
    runet_all_nets = [n for g in LISTS for n in entries[g]]
    excl4 = list(LAN4) + list(BYPASS_RESERVED4) + [n for n in runet_all_nets if n.version == 4]
    excl6 = list(LAN6) + list(BYPASS_RESERVED6) + [n for n in runet_all_nets if n.version == 6]
    for g in BYPASS_LISTS:
        f = FILE[g]
        clean_v4 = subtract_nets(entries[g], excl4, 4)
        clean_v6 = subtract_nets(entries[g], excl6, 6)
        entries[g] = {n: 'bypass | %s' % f for n in clean_v4 + clean_v6}
        for v, nets_v in ((4, clean_v4), (6, clean_v6)):
            with open(os.path.join(repo, 'lists', '%s-v%d.txt' % (f, v)), 'w', encoding='utf-8') as fh:
                fh.write(''.join('%s\n' % n for n in nets_v))
        with open(os.path.join(repo, 'lists', '%s_with_comments.txt' % f), 'w', encoding='utf-8') as fh:
            for n in sorted(entries[g], key=lambda n: (n.version, n)):
                fh.write('%s # %s\n' % (n, entries[g][n]))
        if f in st['lists'] and isinstance(st['lists'][f], dict):
            st['lists'][f]['v4'] = len(clean_v4)
            st['lists'][f]['v6'] = len(clean_v6)
            st['lists'][f]['point'] = sum(1 for n in entries[g] if n.prefixlen == n.max_prefixlen)
            st['lists'][f]['domains'] = len(doms[g])

    core_files = export_cores(repo, entries, doms, repo, gen)
    wg = max((cnt, rel) for core, rel, cnt, _ in core_files if core.startswith('WireGuard'))
    if wg[0] > WG_MAX:
        sys.exit('reexport: %s: %d записей AllowedIPs > %d' % (wg[1], wg[0], WG_MAX))
    v2max = max((size, rel) for _, rel, _, size in core_files if rel.startswith('v2raya/'))
    if v2max[0] >= V2RAYA_MAX_BYTES:
        sys.exit('reexport: %s: %d байт >= %d' % (v2max[1], v2max[0], V2RAYA_MAX_BYTES))

    files_map = {}
    for core, rel, cnt, size in core_files:
        files_map[rel] = {'core': core, 'count': cnt, 'size': size}
    for g in ALL_LISTS:
        for v in (4, 6):
            p = 'lists/%s-v%d.txt' % (FILE[g], v)
            fp = os.path.join(repo, p)
            cnt = sum(1 for ln in open(fp, encoding='utf-8') if ln.strip() and not ln.startswith('#'))
            files_map[p] = {'core': 'list', 'count': cnt, 'size': os.path.getsize(fp)}
    st['files'] = files_map
    with open(stats_path, 'w', encoding='utf-8') as fh:
        json.dump(st, fh, ensure_ascii=False, indent=1)
        fh.write('\n')
    print('reexport: ok files=%d v2raya_max=%d (%s) generated=%d' % (
        len(files_map), v2max[0], v2max[1], gen))
    return 0


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--reexport':
        sys.exit(reexport(sys.argv[2]))
    sys.exit(main())
