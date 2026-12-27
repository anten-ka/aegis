# Aegis: маршрутизация к сервисам рунета

**27.12.2026 10:43 UTC** · сборка 132 с · ✅ можно публиковать

## Что в списках

| Список | Свои сети целиком | Адресов точечно | Охват, блоков /24 | Строк IPv4 | Строк IPv6 | Доменов | С прошлой сборки |
|---|---:|---:|---:|---:|---:|---:|---|
| **Яндекс** | 47 | 743 | 755 | 662 | 83 | 100 | без изменений |
| **Другие сервисы рунета** | 212 | 2936 | 256 | 2553 | 69 | 307 | +1 / −1 строк |
| **ВК** | 33 | 542 | 247 | 463 | 30 | 63 | без изменений |

goInstaller на сервере примет не больше 16384 блоков /24 на список. Своя сеть — вся сеть принадлежит сервису по RIPE; точечно — адрес в облаке, у оператора или хостера.

## Как разобраны адреса сайта

**Яндекс** — 4556 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 3585 | `███████████████████░░░░░` |
| адресом | 784 | `████░░░░░░░░░░░░░░░░░░░░` |
| CDN — не трогаем | 83 | `░░░░░░░░░░░░░░░░░░░░░░░░` |
| под вопросом | 104 | `█░░░░░░░░░░░░░░░░░░░░░░░` |

**Другие сервисы рунета** — 6054 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 1447 | `██████░░░░░░░░░░░░░░░░░░` |
| адресом | 3051 | `████████████░░░░░░░░░░░░` |
| CDN — не трогаем | 1188 | `█████░░░░░░░░░░░░░░░░░░░` |
| под вопросом | 368 | `█░░░░░░░░░░░░░░░░░░░░░░░` |

**ВК** — 2330 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 163 | `██░░░░░░░░░░░░░░░░░░░░░░` |
| адресом | 702 | `███████░░░░░░░░░░░░░░░░░` |
| CDN — не трогаем | 1255 | `█████████████░░░░░░░░░░░` |
| под вопросом | 210 | `██░░░░░░░░░░░░░░░░░░░░░░` |

## Сервисы: что попадает в списки

<details><summary>Яндекс — по каждому сайту</summary>

| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |
|---|---|---:|---:|---:|---:|
| yandex.ru | AS13238 | 2566 | 147 | 77 | 77 |
| yandex@cloud | AS13238 | 20 | 617 | 0 | 0 |
| yandex@cdn | AS13238 | 326 | 12 | 2 | 24 |
| yandex@maps | AS13238 | 107 | 0 | 0 | 0 |
| yandex@kinopoisk.ru | AS13238 | 101 | 0 | 0 | 0 |
| yandex@market | AS13238 | 88 | 3 | 4 | 0 |
| yandex@mail | AS13238 | 73 | 0 | 0 | 0 |
| yandex@media | AS13238 | 69 | 0 | 0 | 2 |
| yandex@business | AS13238 | 48 | 0 | 0 | 1 |
| yandex@disk | AS13238 | 41 | 0 | 0 | 0 |
| yandex@web | AS13238 | 38 | 0 | 0 | 0 |
| yandex@alice | AS13238 | 36 | 0 | 0 | 0 |
| yandex@tools | AS13238 | 32 | 0 | 0 | 0 |
| yandex@auto.ru | AS13238 | 23 | 2 | 0 | 0 |
| yandex@other | AS13238 | 13 | 0 | 0 | 0 |
| yandex@smartcaptcha | AS13238 | 4 | 2 | 0 | 0 |

</details>

<details><summary>Другие сервисы рунета — по каждому сайту</summary>

| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |
|---|---|---:|---:|---:|---:|
| mts.ru | — | 0 | 772 | 362 | 50 |
| mos.ru | — | 0 | 441 | 58 | 52 |
| vtb.ru | AS24823, AS41551 | 265 | 87 | 33 | 30 |
| sberbank.ru | AS35237 | 250 | 88 | 96 | 16 |
| beeline.ru | — | 0 | 254 | 4 | 16 |
| megafon.ru | — | 0 | 246 | 12 | 49 |
| alfabank.ru | AS15632 | 176 | 36 | 19 | 22 |
| ozon.ru | AS44386, AS207986 | 167 | 15 | 14 | 21 |
| magnit.ru | AS57319 | 58 | 119 | 57 | 19 |
| gosuslugi.ru | AS196747 | 30 | 130 | 2 | 1 |
| wb.ru | AS57073 | 145 | 7 | 0 | 0 |
| nalog.ru | — | 0 | 151 | 0 | 2 |
| t2.ru | — | 0 | 124 | 4 | 14 |
| gazprombank.ru | AS35022, AS48033 | 81 | 22 | 7 | 0 |
| rzd.ru | AS20702 | 27 | 60 | 4 | 8 |
| 2gis.ru | AS197482 | 36 | 45 | 80 | 20 |
| genotek.ru | — | 0 | 53 | 3 | 0 |
| bitrix24.ru | — | 0 | 52 | 149 | 1 |
| detmir.ru | AS42661 | 14 | 37 | 17 | 9 |
| mosreg.ru | AS203891 | 32 | 16 | 25 | 7 |
| vkusvill.ru | AS213506 | 10 | 35 | 83 | 3 |
| pochta.ru | AS49002 | 31 | 10 | 0 | 0 |
| rosreestr.gov.ru | — | 0 | 36 | 0 | 0 |
| tbank.ru | AS43399 | 15 | 18 | 9 | 1 |
| lamoda.ru | AS57906 | 4 | 23 | 22 | 7 |
| x5.ru | AS44704 | 17 | 9 | 3 | 0 |
| avito.ru | AS201012 | 15 | 7 | 46 | 10 |
| cdek.ru | — | 0 | 22 | 18 | 0 |
| rutube.ru | AS207353 | 9 | 13 | 8 | 1 |
| saby.ru | AS208981, AS214063 | 20 | 2 | 4 | 0 |
| vkusnoitochka.ru | — | 0 | 18 | 1 | 6 |
| habr.com | AS204671 | 10 | 6 | 11 | 2 |
| myspar.ru | — | 0 | 13 | 2 | 0 |
| medsi.ru | AS206295 | 2 | 10 | 10 | 0 |
| mosenergosbyt.ru | AS62358 | 5 | 7 | 0 | 0 |
| rendez-vous.ru | AS61326 | 4 | 8 | 0 | 0 |
| reso.ru | AS39266 | 3 | 9 | 0 | 0 |
| hh.ru | AS47724 | 3 | 8 | 9 | 0 |
| invitro.ru | AS197379 | 3 | 7 | 1 | 0 |
| twinby.ru | — | 0 | 8 | 0 | 0 |
| avtodor-tr.ru | AS20698 | 5 | 1 | 8 | 0 |
| fssp.gov.ru | — | 0 | 5 | 1 | 0 |
| leroymerlin.ru | AS208008 | 4 | 1 | 0 | 1 |
| mvd.ru | AS44560 | 2 | 3 | 2 | 0 |
| onepricecoffee.com | — | 0 | 5 | 2 | 0 |
| tenderplan.ru | — | 0 | 5 | 2 | 0 |
| bestbenefits.ru | — | 0 | 4 | 0 | 0 |
| mosobleirc.ru | AS62358 | 2 | 2 | 0 | 0 |
| roszdravnadzor.gov.ru | AS197571 | 2 | 1 | 0 | 0 |

</details>

<details><summary>ВК — по каждому сайту</summary>

| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |
|---|---|---:|---:|---:|---:|
| mail.ru | AS49988, AS60863 | 3 | 216 | 13 | 33 |
| vk.com | AS47541, AS62243 | 78 | 93 | 1 | 9 |
| sferum.ru | AS47541 | 41 | 31 | 1 | 0 |
| rustore.ru | AS47541 | 32 | 39 | 0 | 23 |
| max.ru | AS47541 | 1 | 57 | 0 | 1 |
| mailru@other | — | 0 | 43 | 0 | 0 |
| tetrika-school.ru | — | 0 | 36 | 25 | 0 |
| uchi.ru | — | 0 | 28 | 30 | 4 |
| ok.ru | — | 0 | 27 | 0 | 0 |
| skillfactory.ru | — | 0 | 26 | 28 | 7 |
| dzen.ru | — | 0 | 20 | 0 | 0 |
| gb.ru | — | 0 | 19 | 2 | 0 |
| vk@vkplay.ru | — | 0 | 18 | 2 | 6 |
| cian.ru | — | 0 | 17 | 3 | 0 |
| skillbox.ru | — | 0 | 17 | 415 | 17 |
| vk@vkvideo.ru | AS47541 | 8 | 1 | 0 | 0 |
| tamtam.chat | — | 0 | 6 | 0 | 0 |
| youla.ru | — | 0 | 4 | 1 | 0 |
| mailru@otvet.mail.ru | — | 0 | 2 | 0 | 0 |
| mailru@cloud.mail.ru | — | 0 | 1 | 0 | 0 |
| mailru@news.mail.ru | — | 0 | 1 | 0 | 0 |
| aliexpress.ru | — | 0 | 0 | 734 | 110 |

</details>

## Домены

Имя покрывает и поддомены. Яндекс — 100, Другие сервисы рунета — 307, ВК — 63.

Общие домены, где живут чужие сайты и службы, в списки не берём: yandexcloud.net — 638, dbankcloud.ru — 2, yandexcloud.kz — 1, adjust.com — 1, dbankcloud.com — 1.

Зоны с чужими сайтами (com.ru, msk.ru, площадки вроде tilda.ws) целиком в списки не берём: не встретились.

## Файлы для ядер и приложений

Как подключить — README репозитория и [генератор маршрутизации](https://aegis-routing.github.io/).

<details><summary>48 файлов</summary>

| Для чего | Файл | Записей | Размер |
|---|---|---:|---:|
| Xray | `xray/aegis-ip.dat` | 3860 | 40 КБ |
| Xray | `xray/aegis-site.dat` | 470 | 10 КБ |
| mihomo | `mihomo/yandex-ip.txt` | 745 | 13 КБ |
| mihomo | `mihomo/yandex-domain.txt` | 100 | 1 КБ |
| AmneziaVPN | `amnezia/yandex.json` | 662 | 34 КБ |
| sing-box | `sing-box/geosite-aegis-yandex.json` | 100 | 2 КБ |
| sing-box | `sing-box/geoip-aegis-yandex.json` | 745 | 18 КБ |
| Shadowrocket | `shadowrocket/yandex.list` | 845 | 30 КБ |
| mihomo | `mihomo/ru-services-ip.txt` | 2622 | 44 КБ |
| mihomo | `mihomo/ru-services-domain.txt` | 307 | 6 КБ |
| AmneziaVPN | `amnezia/ru-services.json` | 2553 | 130 КБ |
| sing-box | `sing-box/geosite-aegis-ru-services.json` | 307 | 8 КБ |
| sing-box | `sing-box/geoip-aegis-ru-services.json` | 2622 | 62 КБ |
| Shadowrocket | `shadowrocket/ru-services.list` | 2929 | 103 КБ |
| mihomo | `mihomo/vk-ip.txt` | 493 | 8 КБ |
| mihomo | `mihomo/vk-domain.txt` | 63 | 873 Б |
| AmneziaVPN | `amnezia/vk.json` | 463 | 24 КБ |
| sing-box | `sing-box/geosite-aegis-vk.json` | 63 | 1 КБ |
| sing-box | `sing-box/geoip-aegis-vk.json` | 493 | 12 КБ |
| Shadowrocket | `shadowrocket/vk.list` | 556 | 19 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex-allowedips-compact.txt` | 381 | 5 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex-allowedips-full.txt` | 6835 | 131 КБ |
| Happ / INCY | `happ/yandex-direct.json` | 1 | 534 Б |
| Happ / INCY | `happ/yandex-block.json` | 1 | 532 Б |
| WireGuard / AmneziaWG | `wireguard/ru-services-allowedips-compact.txt` | 1264 | 19 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services-allowedips-full.txt` | 20838 | 389 КБ |
| Happ / INCY | `happ/ru-services-direct.json` | 1 | 549 Б |
| Happ / INCY | `happ/ru-services-block.json` | 1 | 547 Б |
| WireGuard / AmneziaWG | `wireguard/vk-allowedips-compact.txt` | 405 | 6 КБ |
| WireGuard / AmneziaWG | `wireguard/vk-allowedips-full.txt` | 4803 | 88 КБ |
| Happ / INCY | `happ/vk-direct.json` | 1 | 522 Б |
| Happ / INCY | `happ/vk-block.json` | 1 | 520 Б |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services-allowedips-compact.txt` | 1378 | 21 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services-allowedips-full.txt` | 26092 | 494 КБ |
| Happ / INCY | `happ/yandex_ru-services-direct.json` | 2 | 590 Б |
| Happ / INCY | `happ/yandex_ru-services-block.json` | 2 | 588 Б |
| WireGuard / AmneziaWG | `wireguard/yandex_vk-allowedips-compact.txt` | 552 | 8 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk-allowedips-full.txt` | 10527 | 200 КБ |
| Happ / INCY | `happ/yandex_vk-direct.json` | 2 | 563 Б |
| Happ / INCY | `happ/yandex_vk-block.json` | 2 | 561 Б |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk-allowedips-compact.txt` | 1414 | 21 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk-allowedips-full.txt` | 23921 | 449 КБ |
| Happ / INCY | `happ/ru-services_vk-direct.json` | 2 | 578 Б |
| Happ / INCY | `happ/ru-services_vk-block.json` | 2 | 576 Б |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk-allowedips-compact.txt` | 1512 | 23 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk-allowedips-full.txt` | 28790 | 546 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk-direct.json` | 3 | 619 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-block.json` | 3 | 617 Б |

</details>

## Владельцы, которых нет в таблице

Их адреса **в списки не берём**, пока владельца не внесут в `asn-classes.tsv`.

| AS | Владелец по RIPE | Адресов | Где встретился |
|---|---|---:|---|
| AS45102 | ALIBABA-CN-NET - Alibaba (US) Technology Co., Ltd. | 59 | aliexpress.ru, rustore.ru |
| AS199524 | GCORE G-Core Labs S.A. | 32 | alfabank.ru, megafon.ru, vtb.ru, yandex@cdn |
| AS211914 | AERCA-NET AER-CA LLC | 27 | aliexpress.ru |
| AS6762 | SEABONE-NET TELECOM ITALIA SPARKLE S.p.A. | 26 | aliexpress.ru |
| AS1299 | TWELVE99 Arelion Sweden AB | 19 | aliexpress.ru, avito.ru |
| AS49063 | DTLN Data Storage Center JSC | 17 | 2gis.ru, beeline.ru, detmir.ru, mos.ru |
| AS21051 | NIVAL-AS ASTRUM LLC | 16 | mail.ru, vk@vkplay.ru |
| AS54994 | ML-1432-54994 - Meteverse Limited. | 15 | mts.ru |
| AS25513 | ASN-MGTS-USPD PJSC Moscow city telephone network | 13 | mos.ru |
| AS19750 | AS-CRITEO - Criteo Corp. | 12 | lamoda.ru, skillbox.ru, skillfactory.ru |
| AS201589 | EdgeAmLLC EDGEAM LLC | 12 | alfabank.ru, mail.ru, megafon.ru |
| AS62268 | E-Moskva-AS Joint Stock Company Electronic Moscow | 11 | mos.ru |
| AS9002 | RETN-AS RETN Limited | 10 | yandex@cdn, yandex@media |
| AS43647 | AS-SERVERCORE-UZ SERVERCORE CIS FE LLC | 10 | yandex.ru |
| AS199669 | ATLEX-AS Okay-Telecom Ltd. | 10 | mts.ru, skillbox.ru |

…и ещё 156 AS.

## Проверки

- ✅ все проверки пройдены
- RIPE: 932 запросов, из кеша 1937 блоков из 2537, без ответа 0

Источники: [russia.iplist.opencck.org](https://russia.iplist.opencck.org) (MIT, rekryt/iplist) · [RIPEstat](https://stat.ripe.net) · правила — `rules/asn-classes.tsv` · [генератор маршрутизации](https://aegis-routing.github.io/).
