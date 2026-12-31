# Aegis: маршрутизация к сервисам рунета

**31.12.2026 11:32 UTC** · сборка 61 с · ✅ можно публиковать

## Что в списках

| Список | Свои сети целиком | Адресов точечно | Охват, блоков /24 | Строк IPv4 | Строк IPv6 | Доменов | С прошлой сборки |
|---|---:|---:|---:|---:|---:|---:|---|
| **Яндекс** | 47 | 743 | 755 | 662 | 83 | 100 | без изменений |
| **Другие сервисы рунета** | 213 | 2938 | 257 | 2553 | 69 | 307 | без изменений |
| **ВК** | 34 | 542 | 248 | 464 | 30 | 63 | без изменений |
| **RoscomVPN (рунет и банки)** | 182 | 334 | 1099 | 294 | 24 | 481 | +41 / −25 строк |

goInstaller на сервере примет не больше 16384 блоков /24 на список. Своя сеть — вся сеть принадлежит сервису по RIPE; точечно — адрес в облаке, у оператора или хостера.

## Точечный обход (только заблокированное через VPN)

| Список | Строк IPv4 | Строк IPv6 | Доменов | Исключено (рунет/зоны) | С прошлой сборки |
|---|---:|---:|---:|---:|---|
| **Популярные сервисы и ИИ** | 923 | 4 | 1442 | 9 | без изменений |
| **Расширенный список (Re:filter)** | 25258 | 0 | 74996 | 34 | без изменений |

## Как разобраны адреса сайта

**Яндекс** — 4554 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 3583 | `███████████████████░░░░░` |
| адресом | 784 | `████░░░░░░░░░░░░░░░░░░░░` |
| CDN — не трогаем | 83 | `░░░░░░░░░░░░░░░░░░░░░░░░` |
| под вопросом | 104 | `█░░░░░░░░░░░░░░░░░░░░░░░` |

**Другие сервисы рунета** — 6057 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 1447 | `██████░░░░░░░░░░░░░░░░░░` |
| адресом | 3053 | `████████████░░░░░░░░░░░░` |
| CDN — не трогаем | 1189 | `█████░░░░░░░░░░░░░░░░░░░` |
| под вопросом | 368 | `█░░░░░░░░░░░░░░░░░░░░░░░` |

**ВК** — 2331 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 163 | `██░░░░░░░░░░░░░░░░░░░░░░` |
| адресом | 702 | `███████░░░░░░░░░░░░░░░░░` |
| CDN — не трогаем | 1256 | `█████████████░░░░░░░░░░░` |
| под вопросом | 210 | `██░░░░░░░░░░░░░░░░░░░░░░` |

**RoscomVPN (рунет и банки)** — 737 адресов с сайта

| Правило | Адресов | |
|---|---:|---|
| своя сеть | 29 | `█░░░░░░░░░░░░░░░░░░░░░░░` |
| адресом | 510 | `█████████████████░░░░░░░` |
| CDN — не трогаем | 102 | `███░░░░░░░░░░░░░░░░░░░░░` |
| под вопросом | 96 | `███░░░░░░░░░░░░░░░░░░░░░` |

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
| yandex@alice | AS13238 | 36 | 0 | 0 | 0 |
| yandex@web | AS13238 | 36 | 0 | 0 | 0 |
| yandex@tools | AS13238 | 32 | 0 | 0 | 0 |
| yandex@auto.ru | AS13238 | 23 | 2 | 0 | 0 |
| yandex@other | AS13238 | 13 | 0 | 0 | 0 |
| yandex@smartcaptcha | AS13238 | 4 | 2 | 0 | 0 |

</details>

<details><summary>Другие сервисы рунета — по каждому сайту</summary>

| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |
|---|---|---:|---:|---:|---:|
| mts.ru | — | 0 | 773 | 362 | 50 |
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
| t2.ru | — | 0 | 125 | 4 | 14 |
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
| tbank.ru | AS43399 | 15 | 18 | 10 | 1 |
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
| aliexpress.ru | — | 0 | 0 | 735 | 110 |

</details>

<details><summary>RoscomVPN (рунет и банки) — по каждому сайту</summary>

| Сайт | Свои сети (AS) | Своя сеть | Адресом | CDN | Под вопросом |
|---|---|---:|---:|---:|---:|
| aeroflot.ru | — | 0 | 16 | 0 | 0 |
| gu-st.ru | — | 0 | 16 | 0 | 0 |
| wink.ru | — | 0 | 16 | 0 | 0 |
| rzd.ru | — | 0 | 12 | 0 | 0 |
| mrgcdn.ru | — | 0 | 10 | 0 | 0 |
| ibamoscow.ru | — | 0 | 8 | 0 | 0 |
| slavbank.ru | — | 0 | 8 | 0 | 0 |
| mail.ru | — | 0 | 6 | 0 | 0 |
| mvk.com | — | 0 | 6 | 0 | 0 |
| vk.cc | — | 0 | 6 | 0 | 0 |
| vk.com | AS47541 | 6 | 0 | 0 | 0 |
| vk.me | — | 0 | 6 | 0 | 0 |
| vk.ru | — | 0 | 6 | 0 | 0 |
| vkontakte.ru | — | 0 | 6 | 0 | 0 |
| vkvideo.ru | — | 0 | 6 | 0 | 0 |
| yandexadexchange.net | — | 0 | 6 | 0 | 0 |
| t2.ru | — | 0 | 5 | 0 | 0 |
| tele2.ru | — | 0 | 5 | 0 | 0 |
| rncoluminis.ru | — | 0 | 4 | 0 | 0 |
| ya.ru | — | 0 | 4 | 0 | 0 |
| yandex.az | — | 0 | 4 | 0 | 0 |
| yandex.by | — | 0 | 4 | 0 | 0 |
| yandex.co.il | — | 0 | 4 | 0 | 0 |
| yandex.com | — | 0 | 4 | 0 | 0 |
| yandex.com.am | — | 0 | 4 | 0 | 0 |
| yandex.com.ge | — | 0 | 4 | 0 | 0 |
| yandex.ee | — | 0 | 4 | 0 | 0 |
| yandex.eu | — | 0 | 4 | 0 | 0 |
| yandex.lt | — | 0 | 4 | 0 | 0 |
| yandex.lv | — | 0 | 4 | 0 | 0 |
| yandex.md | — | 0 | 4 | 0 | 0 |
| yandex.ru | AS13238 | 4 | 0 | 0 | 0 |
| yandex.tj | — | 0 | 4 | 0 | 0 |
| yandex.tm | — | 0 | 4 | 0 | 0 |
| yandex.uz | — | 0 | 4 | 0 | 0 |
| avito.ru | AS201012 | 3 | 0 | 0 | 0 |
| avito.st | — | 0 | 3 | 0 | 0 |
| gazeta.ru | — | 0 | 3 | 0 | 0 |
| government.ru | — | 0 | 3 | 0 | 0 |
| kremlin.ru | — | 0 | 3 | 0 | 0 |
| lenta.ru | — | 0 | 3 | 0 | 0 |
| mycdn.me | — | 0 | 3 | 0 | 0 |
| okcdn.ru | — | 0 | 3 | 0 | 0 |
| pochta.ru | — | 0 | 3 | 0 | 0 |
| rambler.ru | — | 0 | 3 | 0 | 0 |
| vkcloud-static.ru | — | 0 | 3 | 0 | 0 |
| wb.ru | AS57073 | 3 | 0 | 0 | 0 |
| bank.in | — | 0 | 2 | 0 | 0 |
| clstorage.net | — | 0 | 2 | 0 | 0 |
| cscampus.ru | — | 0 | 2 | 0 | 0 |
| dzen.ru | — | 0 | 2 | 0 | 0 |
| edadeal.io | — | 0 | 2 | 0 | 0 |
| edadeal.ru | — | 0 | 2 | 0 | 0 |
| gosuslugi.ru | — | 0 | 2 | 0 | 0 |
| imgsmail.ru | — | 0 | 2 | 0 | 0 |
| kinopoisk.ru | — | 0 | 2 | 0 | 0 |
| megafon.ru | — | 0 | 2 | 0 | 0 |
| naydex.net | — | 0 | 2 | 0 | 0 |
| ok.ru | — | 0 | 2 | 0 | 0 |
| ozon.ru | AS44386 | 2 | 0 | 0 | 0 |
| ozone.ru | — | 0 | 2 | 0 | 0 |
| prvbank.ru | — | 0 | 2 | 0 | 0 |
| rostaxi.org | — | 0 | 2 | 0 | 0 |
| russiacalling.com | — | 0 | 2 | 0 | 0 |
| static-storage.net | — | 0 | 2 | 0 | 0 |
| stv.ru | — | 0 | 2 | 0 | 0 |
| tamtam.chat | — | 0 | 2 | 0 | 0 |
| turbopages.org | — | 0 | 2 | 0 | 0 |
| userapi.com | — | 0 | 2 | 0 | 0 |
| uxfeedback.ru | — | 0 | 2 | 0 | 0 |
| vk.design | — | 0 | 2 | 0 | 0 |
| vk.link | — | 0 | 2 | 0 | 0 |
| vkuserlive.net | — | 0 | 2 | 0 | 0 |
| vkuserphoto.ru | — | 0 | 2 | 0 | 0 |
| vkusnoitochka.ru | — | 0 | 2 | 0 | 0 |
| vtb.com | — | 0 | 2 | 0 | 0 |
| vtb.ru | AS24823 | 2 | 0 | 0 | 0 |
| vtbcareer.com | — | 0 | 2 | 0 | 0 |
| vtbindia.com | — | 0 | 2 | 0 | 0 |
| vtbrussia.ru | — | 0 | 2 | 0 | 0 |
| webvisor.com | — | 0 | 2 | 0 | 0 |
| wildberries.ru | — | 0 | 2 | 0 | 0 |
| xn--90ab2c.xn--p1ai | — | 0 | 2 | 0 | 0 |
| xn--d1acpjx3f.xn--p1ai | — | 0 | 2 | 0 | 0 |
| yandex-team.ru | — | 0 | 2 | 0 | 0 |
| yandex.aero | — | 0 | 2 | 0 | 0 |
| yandex.cloud | — | 0 | 2 | 0 | 0 |
| yandex.com.ru | — | 0 | 2 | 0 | 0 |
| yandex.de | — | 0 | 2 | 0 | 0 |
| yandex.fi | — | 0 | 2 | 0 | 0 |
| yandex.fr | — | 0 | 2 | 0 | 0 |
| yandex.jobs | — | 0 | 2 | 0 | 0 |
| yandex.net | — | 0 | 2 | 0 | 0 |
| yandex.org | — | 0 | 2 | 0 | 0 |
| yandex.pl | — | 0 | 2 | 0 | 0 |
| yandex.st | — | 0 | 2 | 0 | 0 |
| yandex.tr | — | 0 | 2 | 0 | 0 |
| yandexwebcache.net | — | 0 | 2 | 0 | 0 |
| yastat.net | — | 0 | 2 | 0 | 0 |
| yastatic-net.ru | — | 0 | 2 | 0 | 0 |
| yastatic.net | — | 0 | 2 | 0 | 0 |
| 1c.ru | AS61293 | 1 | 0 | 0 | 0 |
| 1cfresh.com | — | 0 | 1 | 0 | 1 |
| 1cloud.ru | — | 0 | 1 | 0 | 0 |
| 1internet.tv | — | 0 | 1 | 0 | 0 |
| 2gis.ae | — | 0 | 1 | 0 | 0 |
| 2gis.am | — | 0 | 1 | 0 | 0 |
| 2gis.az | — | 0 | 1 | 0 | 0 |
| 2gis.by | — | 0 | 1 | 0 | 0 |
| 2gis.com | — | 0 | 1 | 0 | 0 |
| 2gis.ge | — | 0 | 1 | 0 | 0 |
| 2gis.kg | — | 0 | 1 | 0 | 0 |
| 2gis.tj | — | 0 | 1 | 0 | 0 |
| 2gis.uz | — | 0 | 1 | 0 | 0 |
| 47news.ru | — | 0 | 1 | 0 | 0 |
| 4meeting.me | — | 0 | 1 | 0 | 0 |
| 5post.market | — | 0 | 1 | 0 | 0 |
| abr.ru | AS50640 | 1 | 0 | 0 | 0 |
| aclub.ru | — | 0 | 1 | 0 | 0 |
| adfox.ru | — | 0 | 1 | 0 | 0 |
| alefbank.com | — | 0 | 1 | 0 | 0 |
| alfa-bank.com | — | 0 | 1 | 0 | 0 |
| alfa-bank.ru | — | 0 | 1 | 0 | 0 |
| alfa-finance.com | — | 0 | 1 | 0 | 0 |
| alfa-fx.com | — | 0 | 1 | 0 | 0 |
| alfabank.com | — | 0 | 1 | 0 | 0 |
| alfabank.ru | AS15632 | 1 | 0 | 0 | 0 |
| alfafinance.biz | — | 0 | 1 | 0 | 0 |
| alfafinance.ru | — | 0 | 1 | 0 | 0 |
| alfafuture.com | — | 0 | 1 | 0 | 0 |
| alfafuture.ru | — | 0 | 1 | 0 | 0 |
| alfafx.com | — | 0 | 1 | 0 | 0 |
| alfaleasing.ru | AS211928 | 1 | 0 | 0 | 0 |
| alfaprivate.com | — | 0 | 1 | 0 | 0 |
| altai.ru | — | 0 | 1 | 0 | 0 |
| amur.ru | — | 0 | 1 | 0 | 0 |
| asia-pay.ru | — | 0 | 1 | 0 | 0 |
| auto.ru | — | 0 | 1 | 0 | 0 |
| autowp.ru | — | 0 | 1 | 0 | 0 |
| baltbank.ru | — | 0 | 1 | 0 | 0 |
| bankermak.ru | — | 0 | 1 | 0 | 0 |
| bankline.ru | — | 0 | 1 | 0 | 0 |
| beeline.ru | — | 0 | 1 | 0 | 0 |
| beta-bank.com | — | 0 | 1 | 0 | 0 |
| bitrix24.ru | — | 0 | 1 | 0 | 0 |
| bronevik.com | — | 0 | 1 | 0 | 0 |
| bryansk.ru | — | 0 | 1 | 0 | 0 |
| chuvashia.ru | — | 0 | 1 | 0 | 0 |
| cikrf.ru | — | 0 | 1 | 0 | 0 |
| citydrive.ru | — | 0 | 1 | 0 | 0 |
| commerzbank.ru | — | 0 | 1 | 0 | 0 |
| corp.ru | — | 0 | 1 | 0 | 0 |
| dellin.ru | — | 0 | 1 | 0 | 0 |
| dixy.ru | — | 0 | 1 | 0 | 0 |
| dnevnik.ru | — | 0 | 1 | 0 | 0 |
| dns-shop.ru | — | 0 | 1 | 0 | 0 |
| domclick.ru | — | 0 | 1 | 0 | 0 |
| drweb.ru | — | 0 | 1 | 0 | 0 |
| ebs.ru | — | 0 | 1 | 0 | 0 |
| ekburg.ru | — | 0 | 1 | 0 | 1 |
| finuslugi.ru | — | 0 | 1 | 0 | 0 |
| fivepost.ru | — | 0 | 1 | 0 | 0 |
| fut.ru | — | 0 | 1 | 2 | 0 |
| goskey.ru | — | 0 | 1 | 0 | 0 |
| grfc.ru | — | 0 | 1 | 0 | 0 |
| hh.ru | AS47724 | 1 | 0 | 0 | 0 |
| i-ola.ru | — | 0 | 1 | 0 | 0 |
| idx5.ru | — | 0 | 1 | 0 | 0 |
| izbirkom.ru | — | 0 | 1 | 0 | 0 |
| jamal.ru | — | 0 | 1 | 0 | 0 |
| kaluga.ru | — | 0 | 1 | 0 | 0 |
| kazanexpress.ru | — | 0 | 1 | 0 | 0 |
| kemerovo.ru | — | 0 | 1 | 0 | 0 |
| kirov.ru | — | 0 | 1 | 0 | 0 |
| kommersant.ru | — | 0 | 1 | 0 | 0 |
| kostroma.ru | — | 0 | 1 | 0 | 0 |
| krasnoyarsk.ru | — | 0 | 1 | 0 | 0 |
| krasyar.ru | — | 0 | 1 | 0 | 0 |
| lemanapro.ru | — | 0 | 1 | 0 | 0 |
| lenta.com | — | 0 | 1 | 0 | 0 |
| lipetsk.ru | — | 0 | 1 | 0 | 0 |
| lmru.tech | — | 0 | 1 | 0 | 0 |
| lumiflex.ru | — | 0 | 1 | 0 | 0 |
| magadan.ru | — | 0 | 1 | 0 | 0 |
| mari.ru | — | 0 | 1 | 0 | 0 |
| max.ru | — | 0 | 1 | 0 | 0 |
| mm.ru | — | 0 | 1 | 0 | 0 |
| mnogolososya.ru | — | 0 | 1 | 0 | 0 |
| moex.com | AS35021 | 1 | 0 | 0 | 0 |
| mos.ru | — | 0 | 1 | 0 | 0 |
| mts.ru | — | 0 | 1 | 0 | 0 |
| mvs-bank.ru | — | 0 | 1 | 0 | 0 |
| myapelsin.ru | — | 0 | 1 | 0 | 0 |
| mymts.ru | — | 0 | 1 | 0 | 0 |
| nalog.ru | — | 0 | 1 | 0 | 0 |
| netmonet.co | — | 0 | 1 | 0 | 0 |
| noosferabank.ru | — | 0 | 1 | 0 | 0 |
| orb.ru | — | 0 | 1 | 0 | 0 |
| penza.ru | — | 0 | 1 | 0 | 0 |
| psbank.ru | AS42231 | 1 | 0 | 0 | 0 |
| psblog.ru | — | 0 | 1 | 0 | 0 |
| psk.ru | — | 0 | 1 | 0 | 0 |
| qms.ru | — | 0 | 1 | 0 | 0 |
| rbc.ru | — | 0 | 1 | 0 | 0 |
| rkomi.ru | — | 0 | 1 | 0 | 0 |
| rostelecom.ru | — | 0 | 1 | 0 | 0 |
| rshb.ru | AS41615 | 1 | 0 | 0 | 0 |
| rsscenter.cloud | — | 0 | 1 | 0 | 0 |
| rt.ru | — | 0 | 1 | 0 | 0 |
| rutube.ru | — | 0 | 1 | 1 | 0 |
| rutubelist.ru | — | 0 | 1 | 0 | 0 |
| ryazan.ru | — | 0 | 1 | 0 | 0 |
| sakhalin.ru | — | 0 | 1 | 0 | 0 |
| sbermarket.ru | — | 0 | 1 | 0 | 0 |
| selkombank.ru | — | 0 | 1 | 0 | 0 |
| sev.ru | — | 0 | 1 | 0 | 0 |
| sistema-capital.com | — | 0 | 1 | 0 | 0 |
| smbcr-bank.ru | — | 0 | 1 | 0 | 0 |
| smolensk.ru | — | 0 | 1 | 0 | 0 |
| ssb.msk.ru | — | 0 | 1 | 0 | 0 |
| surgut.ru | — | 0 | 1 | 0 | 0 |
| svoy.academy | — | 0 | 1 | 0 | 0 |
| tagbank.ru | — | 0 | 1 | 0 | 0 |
| tatarstan.ru | — | 0 | 1 | 0 | 0 |
| taximaxim.ru | — | 0 | 1 | 0 | 0 |
| tbank-online.com | — | 0 | 1 | 0 | 0 |
| timeweb.cloud | — | 0 | 1 | 0 | 0 |
| timeweb.com | — | 0 | 1 | 0 | 0 |
| tips.tips | — | 0 | 1 | 0 | 0 |
| tnt-online.ru | — | 0 | 1 | 0 | 0 |
| tom.ru | — | 0 | 1 | 0 | 0 |
| topdelivery.ru | — | 0 | 1 | 0 | 0 |
| tu-tu.ru | — | 0 | 1 | 0 | 0 |
| tula.ru | — | 0 | 1 | 0 | 0 |
| tutu.ru | — | 0 | 1 | 0 | 0 |
| ulan-ude.ru | — | 0 | 1 | 0 | 0 |
| vgtrk.ru | — | 0 | 1 | 0 | 0 |
| vk-apps.com | — | 0 | 1 | 0 | 0 |
| vk-apps.ru | — | 0 | 1 | 0 | 0 |
| vk-portal.net | — | 0 | 1 | 0 | 0 |
| vk.company | — | 0 | 1 | 0 | 0 |
| vk.team | — | 0 | 1 | 0 | 0 |
| vkgo.app | — | 0 | 1 | 0 | 0 |
| vklive.app | — | 0 | 1 | 0 | 0 |
| vkmessenger.app | — | 0 | 1 | 0 | 0 |
| vkmessenger.com | — | 0 | 1 | 0 | 0 |
| vkuser.net | — | 0 | 1 | 0 | 0 |
| vkuseraudio.com | — | 0 | 1 | 0 | 0 |
| vkuseraudio.net | — | 0 | 1 | 0 | 0 |
| vkuseraudio.ru | — | 0 | 1 | 0 | 0 |
| vkusercdn.ru | — | 0 | 1 | 0 | 0 |
| vkuservideo.com | — | 0 | 1 | 0 | 0 |
| vkuservideo.net | — | 0 | 1 | 0 | 0 |
| vkuservideo.ru | — | 0 | 1 | 0 | 0 |
| vkusvill.ru | — | 0 | 1 | 0 | 0 |
| vladivostok.ru | — | 0 | 1 | 0 | 0 |
| vlb100.ru | — | 0 | 1 | 0 | 0 |
| vologda.ru | — | 0 | 1 | 0 | 0 |
| vtb-russia.com | — | 0 | 1 | 0 | 0 |
| vtb.promo | — | 0 | 1 | 0 | 0 |
| vtb24.com | — | 0 | 1 | 0 | 0 |
| vtb24.ru | — | 0 | 1 | 0 | 0 |
| vtbfamily.ru | — | 0 | 1 | 0 | 0 |
| vtbrussia.com | — | 0 | 1 | 0 | 0 |
| vtbstrana.ru | — | 0 | 1 | 0 | 0 |
| x5.ru | AS44704 | 1 | 0 | 0 | 0 |
| x5.tech | — | 0 | 1 | 0 | 0 |
| x5club.ru | — | 0 | 1 | 0 | 0 |
| x5id.ru | — | 0 | 1 | 0 | 0 |
| x5paket.ru | — | 0 | 1 | 0 | 0 |
| xn--80aacoonefzg3am8b1fsb.xn--p1ai | — | 0 | 1 | 0 | 0 |
| xn--80acgfbsl1azdqr.xn--p1ai | — | 0 | 1 | 0 | 0 |
| yakutia.ru | — | 0 | 1 | 0 | 0 |
| yaroslavl.ru | — | 0 | 1 | 0 | 0 |
| yota.ru | — | 0 | 1 | 0 | 1 |
| youla.io | — | 0 | 1 | 0 | 0 |
| youla.ru | — | 0 | 1 | 0 | 0 |
| zentotem.net | — | 0 | 1 | 0 | 0 |
| 2gis.com.cy | — | 0 | 0 | 0 | 2 |
| 2gis.cz | — | 0 | 0 | 0 | 2 |
| 2gis.kz | — | 0 | 0 | 0 | 2 |
| 2gis.ru | — | 0 | 0 | 1 | 0 |
| 2gis.ua | — | 0 | 0 | 2 | 0 |
| 5ka.ru | — | 0 | 0 | 1 | 0 |
| animego.me | — | 0 | 0 | 1 | 0 |
| ankb.ru | — | 0 | 0 | 0 | 1 |
| appstorrent.ru | — | 0 | 0 | 2 | 0 |
| arkhangelsk.ru | — | 0 | 0 | 0 | 1 |
| astrakhan.ru | — | 0 | 0 | 0 | 1 |
| av.ru | — | 0 | 0 | 1 | 0 |
| avtoto.ru | — | 0 | 0 | 1 | 0 |
| bank-arzamas.ru | — | 0 | 0 | 0 | 1 |
| bank-credit-suisse-moscow.ru | — | 0 | 0 | 0 | 1 |
| bank131.com | — | 0 | 0 | 4 | 0 |
| banka-ui.dev | — | 0 | 0 | 1 | 0 |
| banki.ru | — | 0 | 0 | 0 | 1 |
| belgorod.ru | — | 0 | 0 | 0 | 1 |
| bfa.ru | — | 0 | 0 | 0 | 1 |
| buryatia.ru | — | 0 | 0 | 4 | 0 |
| cbr.ru | — | 0 | 0 | 1 | 0 |
| cdn-tinkoff.ru | — | 0 | 0 | 1 | 0 |
| chel.ru | — | 0 | 0 | 0 | 1 |
| chelyabinsk.ru | — | 0 | 0 | 0 | 1 |
| chita.ru | — | 0 | 0 | 0 | 1 |
| chizhik.club | — | 0 | 0 | 1 | 0 |
| chukotka.ru | — | 0 | 0 | 0 | 1 |
| credistory.ru | — | 0 | 0 | 1 | 0 |
| credit-zenit.ru | — | 0 | 0 | 2 | 0 |
| crimea.ru | — | 0 | 0 | 0 | 1 |
| csat.ru | — | 0 | 0 | 0 | 1 |
| dbo-dengi.online | — | 0 | 0 | 0 | 1 |
| dodopizza.ru | — | 0 | 0 | 1 | 0 |
| dom.ru | — | 0 | 0 | 1 | 0 |
| donationalerts.com | — | 0 | 0 | 1 | 0 |
| e5.ru | — | 0 | 0 | 1 | 0 |
| emias.info | — | 0 | 0 | 1 | 0 |
| fastvps.ru | — | 0 | 0 | 0 | 1 |
| fix-price.com | — | 0 | 0 | 1 | 0 |
| forshtadt.ru | — | 0 | 0 | 1 | 0 |
| freestylediabetes.ru | — | 0 | 0 | 0 | 1 |
| gazprombank.ru | — | 0 | 0 | 1 | 0 |
| gazprombank.tech | — | 0 | 0 | 1 | 0 |
| gazprompay.ru | — | 0 | 0 | 1 | 0 |
| gorodpay.ru | — | 0 | 0 | 1 | 0 |
| gpb.ru | — | 0 | 0 | 1 | 0 |
| gpmdi.ru | — | 0 | 0 | 1 | 0 |
| hematonix.ru | — | 0 | 0 | 0 | 1 |
| ican-sinocare.ru | — | 0 | 0 | 1 | 0 |
| irk.ru | — | 0 | 0 | 1 | 0 |
| irkutsk.ru | — | 0 | 0 | 0 | 1 |
| ivanovo.ru | — | 0 | 0 | 0 | 1 |
| iz.ru | — | 0 | 0 | 1 | 0 |
| izhevsk.ru | — | 0 | 0 | 0 | 1 |
| jivo.ru | — | 0 | 0 | 0 | 1 |
| jivochat.com | — | 0 | 0 | 0 | 1 |
| jivosite.com | — | 0 | 0 | 0 | 1 |
| jpmorgan.ru | — | 0 | 0 | 0 | 3 |
| jx5.ru | — | 0 | 0 | 1 | 0 |
| karelia.ru | — | 0 | 0 | 0 | 1 |
| kaspersky.com | — | 0 | 0 | 0 | 1 |
| kaspersky.ru | — | 0 | 0 | 1 | 0 |
| kazan.ru | — | 0 | 0 | 4 | 0 |
| kchr.ru | — | 0 | 0 | 1 | 0 |
| khakassia.ru | — | 0 | 0 | 0 | 1 |
| khv.ru | — | 0 | 0 | 0 | 1 |
| kinescope.io | — | 0 | 0 | 0 | 1 |
| kinescopecdn.net | — | 0 | 0 | 0 | 1 |
| korona.com | — | 0 | 0 | 2 | 0 |
| kp.ru | — | 0 | 0 | 0 | 1 |
| krd.ru | — | 0 | 0 | 1 | 0 |
| kuper.ru | — | 0 | 0 | 1 | 0 |
| kurgan.ru | — | 0 | 0 | 0 | 1 |
| kursk.ru | — | 0 | 0 | 0 | 1 |
| lava.ru | — | 0 | 0 | 0 | 1 |
| magnit.ru | — | 0 | 0 | 1 | 0 |
| mangalib.me | — | 0 | 0 | 0 | 1 |
| mari-el.ru | — | 0 | 0 | 0 | 2 |
| medtrum.eu | — | 0 | 0 | 0 | 1 |
| medtrum.ru | — | 0 | 0 | 0 | 1 |
| megamarket.ru | — | 0 | 0 | 1 | 0 |
| memealerts.com | — | 0 | 0 | 1 | 0 |
| mgfoms.ru | — | 0 | 0 | 0 | 1 |
| mirpayonline.ru | — | 0 | 0 | 0 | 1 |
| miya-news.online | — | 0 | 0 | 0 | 1 |
| mosreg.ru | — | 0 | 0 | 1 | 0 |
| mtsdengi.ru | — | 0 | 0 | 0 | 1 |
| murmansk.ru | — | 0 | 0 | 0 | 1 |
| nbki.ru | — | 0 | 0 | 1 | 0 |
| nn.ru | — | 0 | 0 | 0 | 1 |
| novosibirsk.ru | — | 0 | 0 | 0 | 1 |
| nsk.ru | — | 0 | 0 | 0 | 1 |
| nspk.ru | — | 0 | 0 | 1 | 0 |
| okko.sport | — | 0 | 0 | 1 | 0 |
| okko.tv | — | 0 | 0 | 1 | 0 |
| okolo.app | — | 0 | 0 | 0 | 3 |
| omsk.ru | — | 0 | 0 | 0 | 1 |
| perekrestok.ru | — | 0 | 0 | 1 | 0 |
| perm.ru | — | 0 | 0 | 0 | 1 |
| pskov.ru | — | 0 | 0 | 1 | 0 |
| ptz.ru | — | 0 | 0 | 0 | 1 |
| pvubank.com | — | 0 | 0 | 1 | 0 |
| redheadsound.studio | — | 0 | 0 | 1 | 0 |
| rkbank.ru | — | 0 | 0 | 4 | 0 |
| rzd-bonus.ru | — | 0 | 0 | 0 | 1 |
| samara.ru | — | 0 | 0 | 1 | 0 |
| saratov.ru | — | 0 | 0 | 0 | 1 |
| sber.ws | — | 0 | 0 | 0 | 1 |
| sbercoin.com | — | 0 | 0 | 4 | 0 |
| sbermegamarket.ru | — | 0 | 0 | 1 | 0 |
| sbpgpb.ru | — | 0 | 0 | 1 | 0 |
| spvb.ru | — | 0 | 0 | 1 | 0 |
| tambov.ru | — | 0 | 0 | 0 | 2 |
| taxsee.com | — | 0 | 0 | 0 | 1 |
| tilda.cc | — | 0 | 0 | 0 | 1 |
| tochka-tech.com | — | 0 | 0 | 0 | 1 |
| tochka.com | — | 0 | 0 | 1 | 0 |
| tomsk.ru | — | 0 | 0 | 0 | 1 |
| trbcdn.net | — | 0 | 0 | 1 | 0 |
| tsk.ru | — | 0 | 0 | 0 | 1 |
| tuva.ru | — | 0 | 0 | 0 | 1 |
| tver.ru | — | 0 | 0 | 0 | 1 |
| tyumen.ru | — | 0 | 0 | 0 | 1 |
| udm.ru | — | 0 | 0 | 0 | 1 |
| udmurtia.ru | — | 0 | 0 | 0 | 2 |
| usedesk.ru | — | 0 | 0 | 1 | 0 |
| victoria-group.ru | — | 0 | 0 | 1 | 0 |
| vl.ru | — | 0 | 0 | 0 | 1 |
| volgograd.ru | — | 0 | 0 | 1 | 0 |
| vrn.ru | — | 0 | 0 | 0 | 1 |
| vtbglobalperspectives.com | — | 0 | 0 | 0 | 2 |
| westernunion.ru | — | 0 | 0 | 0 | 2 |
| whoosh.bike | — | 0 | 0 | 1 | 0 |
| windsurf.com | — | 0 | 0 | 1 | 0 |
| x5l.ru | — | 0 | 0 | 1 | 0 |
| x5q.ru | — | 0 | 0 | 1 | 0 |
| x5static.net | — | 0 | 0 | 1 | 0 |
| xn----7sb7akeedqd.xn--p1ai | — | 0 | 0 | 0 | 1 |
| xn--80ajghhoc2aj1c8b.xn--p1ai | — | 0 | 0 | 1 | 0 |
| xn--b1aew.xn--p1ai | — | 0 | 0 | 2 | 0 |
| yamal.ru | — | 0 | 0 | 0 | 1 |
| yandex.com.tr | — | 0 | 0 | 0 | 2 |
| yandex.kz | — | 0 | 0 | 0 | 2 |
| yandexcom.net | — | 0 | 0 | 2 | 0 |
| yandexwebcache.org | — | 0 | 0 | 4 | 0 |
| yoobusiness.ru | — | 0 | 0 | 1 | 0 |
| zdrav10.ru | — | 0 | 0 | 0 | 2 |
| ziraatbank.ru | — | 0 | 0 | 0 | 1 |
| zr.ru | — | 0 | 0 | 4 | 0 |

</details>

## Домены

Имя покрывает и поддомены. Яндекс — 100, Другие сервисы рунета — 307, ВК — 63, RoscomVPN (рунет и банки) — 481.

Общие домены, где живут чужие сайты и службы, в списки не берём: yandexcloud.net — 638, dbankcloud.ru — 2, adjust.com — 1, dbankcloud.com — 1, yandexcloud.kz — 1.

Зоны с чужими сайтами (com.ru, msk.ru, площадки вроде tilda.ws) целиком в списки не берём: не встретились.

## Файлы для ядер и приложений

Как подключить — README репозитория и [генератор маршрутизации](https://aegis-routing.github.io/).

<details><summary>368 файлов</summary>

| Для чего | Файл | Записей | Размер |
|---|---|---:|---:|
| Xray | `xray/aegis-ip.dat` | 30364 | 299 КБ |
| Xray | `xray/aegis-site.dat` | 77389 | 1596 КБ |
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
| mihomo | `mihomo/vk-ip.txt` | 494 | 8 КБ |
| mihomo | `mihomo/vk-domain.txt` | 63 | 873 Б |
| AmneziaVPN | `amnezia/vk.json` | 464 | 24 КБ |
| sing-box | `sing-box/geosite-aegis-vk.json` | 63 | 1 КБ |
| sing-box | `sing-box/geoip-aegis-vk.json` | 494 | 12 КБ |
| Shadowrocket | `shadowrocket/vk.list` | 557 | 19 КБ |
| mihomo | `mihomo/whitelist-ip.txt` | 318 | 5 КБ |
| mihomo | `mihomo/whitelist-domain.txt` | 481 | 6 КБ |
| AmneziaVPN | `amnezia/whitelist.json` | 294 | 15 КБ |
| sing-box | `sing-box/geosite-aegis-whitelist.json` | 481 | 9 КБ |
| sing-box | `sing-box/geoip-aegis-whitelist.json` | 318 | 8 КБ |
| Shadowrocket | `shadowrocket/whitelist.list` | 799 | 23 КБ |
| mihomo | `mihomo/geoblock-ip.txt` | 927 | 15 КБ |
| mihomo | `mihomo/geoblock-domain.txt` | 1442 | 24 КБ |
| AmneziaVPN | `amnezia/geoblock.json` | 923 | 47 КБ |
| sing-box | `sing-box/geosite-aegis-geoblock.json` | 1442 | 31 КБ |
| sing-box | `sing-box/geoip-aegis-geoblock.json` | 927 | 22 КБ |
| Shadowrocket | `shadowrocket/geoblock.list` | 2369 | 73 КБ |
| mihomo | `mihomo/refilter-ip.txt` | 25258 | 425 КБ |
| mihomo | `mihomo/refilter-domain.txt` | 74996 | 1330 КБ |
| AmneziaVPN | `amnezia/refilter.json` | 25258 | 1288 КБ |
| sing-box | `sing-box/geosite-aegis-refilter.json` | 74996 | 1697 КБ |
| sing-box | `sing-box/geoip-aegis-refilter.json` | 25258 | 597 КБ |
| Shadowrocket | `shadowrocket/refilter.list` | 100254 | 3103 КБ |
| mihomo | `mihomo/runet-domain.txt` | 710 | 11 КБ |
| mihomo | `mihomo/runet-ip.txt` | 3970 | 68 КБ |
| sing-box | `sing-box/geosite-aegis-runet.json` | 710 | 14 КБ |
| sing-box | `sing-box/geoip-aegis-runet.json` | 3970 | 95 КБ |
| mihomo | `mihomo/ru-core-domain.txt` | 458 | 8 КБ |
| mihomo | `mihomo/ru-core-ip.txt` | 3803 | 65 КБ |
| sing-box | `sing-box/geosite-aegis-ru-core.json` | 458 | 11 КБ |
| sing-box | `sing-box/geoip-aegis-ru-core.json` | 3803 | 91 КБ |
| mihomo | `mihomo/bypass-domain.txt` | 75770 | 1343 КБ |
| mihomo | `mihomo/bypass-ip.txt` | 25262 | 425 КБ |
| sing-box | `sing-box/geosite-aegis-bypass.json` | 75770 | 1713 КБ |
| sing-box | `sing-box/geoip-aegis-bypass.json` | 25262 | 597 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex-allowedips-compact.txt` | 381 | 5 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex-allowedips-full.txt` | 6835 | 131 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex-proxy-ips.txt` | 745 | 14 КБ |
| Happ / INCY | `happ/yandex-direct.json` | 1 | 712 Б |
| Happ / INCY | `happ/yandex-direct-gg.json` | 1 | 704 Б |
| Happ / INCY | `happ/yandex-direct-nodns.json` | 1 | 534 Б |
| v2rayA | `v2raya/yandex-direct.txt` | 845 | 19 КБ |
| Happ / INCY | `happ/yandex-block.json` | 1 | 710 Б |
| Happ / INCY | `happ/yandex-block-gg.json` | 1 | 702 Б |
| Happ / INCY | `happ/yandex-block-nodns.json` | 1 | 532 Б |
| v2rayA | `v2raya/yandex-block.txt` | 845 | 18 КБ |
| Happ / INCY | `happ/yandex-proxy.json` | 1 | 711 Б |
| Happ / INCY | `happ/yandex-proxy-gg.json` | 1 | 703 Б |
| Happ / INCY | `happ/yandex-proxy-nodns.json` | 1 | 533 Б |
| v2rayA | `v2raya/yandex-proxy.txt` | 845 | 19 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services-allowedips-compact.txt` | 1263 | 19 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services-allowedips-full.txt` | 20847 | 389 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services-proxy-ips.txt` | 2622 | 47 КБ |
| Happ / INCY | `happ/ru-services-direct.json` | 1 | 727 Б |
| Happ / INCY | `happ/ru-services-direct-gg.json` | 1 | 719 Б |
| Happ / INCY | `happ/ru-services-direct-nodns.json` | 1 | 549 Б |
| v2rayA | `v2raya/ru-services-direct.txt` | 2929 | 63 КБ |
| Happ / INCY | `happ/ru-services-block.json` | 1 | 725 Б |
| Happ / INCY | `happ/ru-services-block-gg.json` | 1 | 717 Б |
| Happ / INCY | `happ/ru-services-block-nodns.json` | 1 | 547 Б |
| v2rayA | `v2raya/ru-services-block.txt` | 2929 | 63 КБ |
| Happ / INCY | `happ/ru-services-proxy.json` | 1 | 726 Б |
| Happ / INCY | `happ/ru-services-proxy-gg.json` | 1 | 718 Б |
| Happ / INCY | `happ/ru-services-proxy-nodns.json` | 1 | 548 Б |
| v2rayA | `v2raya/ru-services-proxy.txt` | 2929 | 63 КБ |
| WireGuard / AmneziaWG | `wireguard/vk-allowedips-compact.txt` | 418 | 6 КБ |
| WireGuard / AmneziaWG | `wireguard/vk-allowedips-full.txt` | 4816 | 88 КБ |
| WireGuard / AmneziaWG | `wireguard/vk-proxy-ips.txt` | 494 | 9 КБ |
| Happ / INCY | `happ/vk-direct.json` | 1 | 700 Б |
| Happ / INCY | `happ/vk-direct-gg.json` | 1 | 692 Б |
| Happ / INCY | `happ/vk-direct-nodns.json` | 1 | 522 Б |
| v2rayA | `v2raya/vk-direct.txt` | 557 | 12 КБ |
| Happ / INCY | `happ/vk-block.json` | 1 | 698 Б |
| Happ / INCY | `happ/vk-block-gg.json` | 1 | 690 Б |
| Happ / INCY | `happ/vk-block-nodns.json` | 1 | 520 Б |
| v2rayA | `v2raya/vk-block.txt` | 557 | 12 КБ |
| Happ / INCY | `happ/vk-proxy.json` | 1 | 699 Б |
| Happ / INCY | `happ/vk-proxy-gg.json` | 1 | 691 Б |
| Happ / INCY | `happ/vk-proxy-nodns.json` | 1 | 521 Б |
| v2rayA | `v2raya/vk-proxy.txt` | 557 | 12 КБ |
| WireGuard / AmneziaWG | `wireguard/whitelist-allowedips-compact.txt` | 928 | 14 КБ |
| WireGuard / AmneziaWG | `wireguard/whitelist-allowedips-full.txt` | 4094 | 74 КБ |
| WireGuard / AmneziaWG | `wireguard/whitelist-proxy-ips.txt` | 318 | 6 КБ |
| Happ / INCY | `happ/whitelist-direct.json` | 1 | 734 Б |
| Happ / INCY | `happ/whitelist-direct-gg.json` | 1 | 726 Б |
| Happ / INCY | `happ/whitelist-direct-nodns.json` | 1 | 556 Б |
| v2rayA | `v2raya/whitelist-direct.txt` | 799 | 17 КБ |
| Happ / INCY | `happ/whitelist-block.json` | 1 | 732 Б |
| Happ / INCY | `happ/whitelist-block-gg.json` | 1 | 724 Б |
| Happ / INCY | `happ/whitelist-block-nodns.json` | 1 | 554 Б |
| v2rayA | `v2raya/whitelist-block.txt` | 799 | 17 КБ |
| Happ / INCY | `happ/whitelist-proxy.json` | 1 | 733 Б |
| Happ / INCY | `happ/whitelist-proxy-gg.json` | 1 | 725 Б |
| Happ / INCY | `happ/whitelist-proxy-nodns.json` | 1 | 555 Б |
| v2rayA | `v2raya/whitelist-proxy.txt` | 799 | 17 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services-allowedips-compact.txt` | 1377 | 21 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services-allowedips-full.txt` | 26101 | 494 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services-proxy-ips.txt` | 3344 | 60 КБ |
| Happ / INCY | `happ/yandex_ru-services-direct.json` | 2 | 768 Б |
| Happ / INCY | `happ/yandex_ru-services-direct-gg.json` | 2 | 760 Б |
| Happ / INCY | `happ/yandex_ru-services-direct-nodns.json` | 2 | 590 Б |
| v2rayA | `v2raya/yandex_ru-services-direct.txt` | 3744 | 80 КБ |
| Happ / INCY | `happ/yandex_ru-services-block.json` | 2 | 766 Б |
| Happ / INCY | `happ/yandex_ru-services-block-gg.json` | 2 | 758 Б |
| Happ / INCY | `happ/yandex_ru-services-block-nodns.json` | 2 | 588 Б |
| v2rayA | `v2raya/yandex_ru-services-block.txt` | 3744 | 80 КБ |
| Happ / INCY | `happ/yandex_ru-services-proxy.json` | 2 | 767 Б |
| Happ / INCY | `happ/yandex_ru-services-proxy-gg.json` | 2 | 759 Б |
| Happ / INCY | `happ/yandex_ru-services-proxy-nodns.json` | 2 | 589 Б |
| v2rayA | `v2raya/yandex_ru-services-proxy.txt` | 3744 | 80 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk-allowedips-compact.txt` | 565 | 8 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk-allowedips-full.txt` | 10540 | 200 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk-proxy-ips.txt` | 1226 | 23 КБ |
| Happ / INCY | `happ/yandex_vk-direct.json` | 2 | 741 Б |
| Happ / INCY | `happ/yandex_vk-direct-gg.json` | 2 | 733 Б |
| Happ / INCY | `happ/yandex_vk-direct-nodns.json` | 2 | 563 Б |
| v2rayA | `v2raya/yandex_vk-direct.txt` | 1385 | 30 КБ |
| Happ / INCY | `happ/yandex_vk-block.json` | 2 | 739 Б |
| Happ / INCY | `happ/yandex_vk-block-gg.json` | 2 | 731 Б |
| Happ / INCY | `happ/yandex_vk-block-nodns.json` | 2 | 561 Б |
| v2rayA | `v2raya/yandex_vk-block.txt` | 1385 | 30 КБ |
| Happ / INCY | `happ/yandex_vk-proxy.json` | 2 | 740 Б |
| Happ / INCY | `happ/yandex_vk-proxy-gg.json` | 2 | 732 Б |
| Happ / INCY | `happ/yandex_vk-proxy-nodns.json` | 2 | 562 Б |
| v2rayA | `v2raya/yandex_vk-proxy.txt` | 1385 | 30 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk-allowedips-compact.txt` | 1424 | 22 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk-allowedips-full.txt` | 23941 | 449 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk-proxy-ips.txt` | 3092 | 55 КБ |
| Happ / INCY | `happ/ru-services_vk-direct.json` | 2 | 756 Б |
| Happ / INCY | `happ/ru-services_vk-direct-gg.json` | 2 | 748 Б |
| Happ / INCY | `happ/ru-services_vk-direct-nodns.json` | 2 | 578 Б |
| v2rayA | `v2raya/ru-services_vk-direct.txt` | 3461 | 74 КБ |
| Happ / INCY | `happ/ru-services_vk-block.json` | 2 | 754 Б |
| Happ / INCY | `happ/ru-services_vk-block-gg.json` | 2 | 746 Б |
| Happ / INCY | `happ/ru-services_vk-block-nodns.json` | 2 | 576 Б |
| v2rayA | `v2raya/ru-services_vk-block.txt` | 3461 | 74 КБ |
| Happ / INCY | `happ/ru-services_vk-proxy.json` | 2 | 755 Б |
| Happ / INCY | `happ/ru-services_vk-proxy-gg.json` | 2 | 747 Б |
| Happ / INCY | `happ/ru-services_vk-proxy-nodns.json` | 2 | 577 Б |
| v2rayA | `v2raya/ru-services_vk-proxy.txt` | 3461 | 74 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_whitelist-allowedips-compact.txt` | 928 | 14 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_whitelist-allowedips-full.txt` | 10180 | 193 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_whitelist-proxy-ips.txt` | 1044 | 19 КБ |
| Happ / INCY | `happ/yandex_whitelist-direct.json` | 2 | 775 Б |
| Happ / INCY | `happ/yandex_whitelist-direct-gg.json` | 2 | 767 Б |
| Happ / INCY | `happ/yandex_whitelist-direct-nodns.json` | 2 | 597 Б |
| v2rayA | `v2raya/yandex_whitelist-direct.txt` | 1563 | 34 КБ |
| Happ / INCY | `happ/yandex_whitelist-block.json` | 2 | 773 Б |
| Happ / INCY | `happ/yandex_whitelist-block-gg.json` | 2 | 765 Б |
| Happ / INCY | `happ/yandex_whitelist-block-nodns.json` | 2 | 595 Б |
| v2rayA | `v2raya/yandex_whitelist-block.txt` | 1563 | 33 КБ |
| Happ / INCY | `happ/yandex_whitelist-proxy.json` | 2 | 774 Б |
| Happ / INCY | `happ/yandex_whitelist-proxy-gg.json` | 2 | 766 Б |
| Happ / INCY | `happ/yandex_whitelist-proxy-nodns.json` | 2 | 596 Б |
| v2rayA | `v2raya/yandex_whitelist-proxy.txt` | 1563 | 34 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_whitelist-allowedips-compact.txt` | 1579 | 24 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_whitelist-allowedips-full.txt` | 22573 | 425 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_whitelist-proxy-ips.txt` | 2829 | 51 КБ |
| Happ / INCY | `happ/ru-services_whitelist-direct.json` | 2 | 790 Б |
| Happ / INCY | `happ/ru-services_whitelist-direct-gg.json` | 2 | 782 Б |
| Happ / INCY | `happ/ru-services_whitelist-direct-nodns.json` | 2 | 612 Б |
| v2rayA | `v2raya/ru-services_whitelist-direct.txt` | 3489 | 74 КБ |
| Happ / INCY | `happ/ru-services_whitelist-block.json` | 2 | 788 Б |
| Happ / INCY | `happ/ru-services_whitelist-block-gg.json` | 2 | 780 Б |
| Happ / INCY | `happ/ru-services_whitelist-block-nodns.json` | 2 | 610 Б |
| v2rayA | `v2raya/ru-services_whitelist-block.txt` | 3489 | 74 КБ |
| Happ / INCY | `happ/ru-services_whitelist-proxy.json` | 2 | 789 Б |
| Happ / INCY | `happ/ru-services_whitelist-proxy-gg.json` | 2 | 781 Б |
| Happ / INCY | `happ/ru-services_whitelist-proxy-nodns.json` | 2 | 611 Б |
| v2rayA | `v2raya/ru-services_whitelist-proxy.txt` | 3489 | 74 КБ |
| WireGuard / AmneziaWG | `wireguard/vk_whitelist-allowedips-compact.txt` | 965 | 14 КБ |
| WireGuard / AmneziaWG | `wireguard/vk_whitelist-allowedips-full.txt` | 7375 | 135 КБ |
| WireGuard / AmneziaWG | `wireguard/vk_whitelist-proxy-ips.txt` | 754 | 14 КБ |
| Happ / INCY | `happ/vk_whitelist-direct.json` | 2 | 763 Б |
| Happ / INCY | `happ/vk_whitelist-direct-gg.json` | 2 | 755 Б |
| Happ / INCY | `happ/vk_whitelist-direct-nodns.json` | 2 | 585 Б |
| v2rayA | `v2raya/vk_whitelist-direct.txt` | 1247 | 26 КБ |
| Happ / INCY | `happ/vk_whitelist-block.json` | 2 | 761 Б |
| Happ / INCY | `happ/vk_whitelist-block-gg.json` | 2 | 753 Б |
| Happ / INCY | `happ/vk_whitelist-block-nodns.json` | 2 | 583 Б |
| v2rayA | `v2raya/vk_whitelist-block.txt` | 1247 | 26 КБ |
| Happ / INCY | `happ/vk_whitelist-proxy.json` | 2 | 762 Б |
| Happ / INCY | `happ/vk_whitelist-proxy-gg.json` | 2 | 754 Б |
| Happ / INCY | `happ/vk_whitelist-proxy-nodns.json` | 2 | 584 Б |
| v2rayA | `v2raya/vk_whitelist-proxy.txt` | 1247 | 26 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk-allowedips-compact.txt` | 1522 | 23 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk-allowedips-full.txt` | 28810 | 546 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk-proxy-ips.txt` | 3803 | 69 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk-direct.json` | 3 | 797 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-direct-gg.json` | 3 | 789 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-direct-nodns.json` | 3 | 619 Б |
| v2rayA | `v2raya/yandex_ru-services_vk-direct.txt` | 4261 | 91 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk-block.json` | 3 | 795 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-block-gg.json` | 3 | 787 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-block-nodns.json` | 3 | 617 Б |
| v2rayA | `v2raya/yandex_ru-services_vk-block.txt` | 4261 | 91 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk-proxy.json` | 3 | 796 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-proxy-gg.json` | 3 | 788 Б |
| Happ / INCY | `happ/yandex_ru-services_vk-proxy-nodns.json` | 3 | 618 Б |
| v2rayA | `v2raya/yandex_ru-services_vk-proxy.txt` | 4261 | 91 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_whitelist-allowedips-compact.txt` | 1579 | 24 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_whitelist-allowedips-full.txt` | 27937 | 531 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_whitelist-proxy-ips.txt` | 3552 | 64 КБ |
| Happ / INCY | `happ/yandex_ru-services_whitelist-direct.json` | 3 | 831 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-direct-gg.json` | 3 | 823 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-direct-nodns.json` | 3 | 653 Б |
| v2rayA | `v2raya/yandex_ru-services_whitelist-direct.txt` | 4250 | 90 КБ |
| Happ / INCY | `happ/yandex_ru-services_whitelist-block.json` | 3 | 829 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-block-gg.json` | 3 | 821 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-block-nodns.json` | 3 | 651 Б |
| v2rayA | `v2raya/yandex_ru-services_whitelist-block.txt` | 4250 | 90 КБ |
| Happ / INCY | `happ/yandex_ru-services_whitelist-proxy.json` | 3 | 830 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-proxy-gg.json` | 3 | 822 Б |
| Happ / INCY | `happ/yandex_ru-services_whitelist-proxy-nodns.json` | 3 | 652 Б |
| v2rayA | `v2raya/yandex_ru-services_whitelist-proxy.txt` | 4250 | 90 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk_whitelist-allowedips-compact.txt` | 965 | 14 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk_whitelist-allowedips-full.txt` | 13111 | 247 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_vk_whitelist-proxy-ips.txt` | 1476 | 27 КБ |
| Happ / INCY | `happ/yandex_vk_whitelist-direct.json` | 3 | 804 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-direct-gg.json` | 3 | 796 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-direct-nodns.json` | 3 | 626 Б |
| v2rayA | `v2raya/yandex_vk_whitelist-direct.txt` | 2007 | 43 КБ |
| Happ / INCY | `happ/yandex_vk_whitelist-block.json` | 3 | 802 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-block-gg.json` | 3 | 794 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-block-nodns.json` | 3 | 624 Б |
| v2rayA | `v2raya/yandex_vk_whitelist-block.txt` | 2007 | 43 КБ |
| Happ / INCY | `happ/yandex_vk_whitelist-proxy.json` | 3 | 803 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-proxy-gg.json` | 3 | 795 Б |
| Happ / INCY | `happ/yandex_vk_whitelist-proxy-nodns.json` | 3 | 625 Б |
| v2rayA | `v2raya/yandex_vk_whitelist-proxy.txt` | 2007 | 43 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk_whitelist-allowedips-compact.txt` | 1614 | 25 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk_whitelist-allowedips-full.txt` | 25103 | 472 КБ |
| WireGuard / AmneziaWG | `wireguard/ru-services_vk_whitelist-proxy-ips.txt` | 3251 | 58 КБ |
| Happ / INCY | `happ/ru-services_vk_whitelist-direct.json` | 3 | 819 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-direct-gg.json` | 3 | 811 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-direct-nodns.json` | 3 | 641 Б |
| v2rayA | `v2raya/ru-services_vk_whitelist-direct.txt` | 3923 | 83 КБ |
| Happ / INCY | `happ/ru-services_vk_whitelist-block.json` | 3 | 817 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-block-gg.json` | 3 | 809 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-block-nodns.json` | 3 | 639 Б |
| v2rayA | `v2raya/ru-services_vk_whitelist-block.txt` | 3923 | 83 КБ |
| Happ / INCY | `happ/ru-services_vk_whitelist-proxy.json` | 3 | 818 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-proxy-gg.json` | 3 | 810 Б |
| Happ / INCY | `happ/ru-services_vk_whitelist-proxy-nodns.json` | 3 | 640 Б |
| v2rayA | `v2raya/ru-services_vk_whitelist-proxy.txt` | 3923 | 83 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk_whitelist-allowedips-compact.txt` | 1614 | 25 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk_whitelist-allowedips-full.txt` | 30266 | 575 КБ |
| WireGuard / AmneziaWG | `wireguard/yandex_ru-services_vk_whitelist-proxy-ips.txt` | 3970 | 72 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-direct.json` | 4 | 860 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-direct-gg.json` | 4 | 852 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-direct-nodns.json` | 4 | 682 Б |
| v2rayA | `v2raya/yandex_ru-services_vk_whitelist-direct.txt` | 4680 | 99 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-block.json` | 4 | 858 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-block-gg.json` | 4 | 850 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-block-nodns.json` | 4 | 680 Б |
| v2rayA | `v2raya/yandex_ru-services_vk_whitelist-block.txt` | 4680 | 99 КБ |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-proxy.json` | 4 | 859 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-proxy-gg.json` | 4 | 851 Б |
| Happ / INCY | `happ/yandex_ru-services_vk_whitelist-proxy-nodns.json` | 4 | 681 Б |
| v2rayA | `v2raya/yandex_ru-services_vk_whitelist-proxy.txt` | 4680 | 99 КБ |
| WireGuard / AmneziaWG | `wireguard/geoblock-proxy-ips.txt` | 927 | 16 КБ |
| Happ / INCY | `happ/geoblock-direct.json` | 1 | 731 Б |
| Happ / INCY | `happ/geoblock-direct-gg.json` | 1 | 723 Б |
| Happ / INCY | `happ/geoblock-direct-nodns.json` | 1 | 553 Б |
| v2rayA | `v2raya/geoblock-direct.txt` | 2369 | 54 КБ |
| Happ / INCY | `happ/geoblock-block.json` | 1 | 729 Б |
| Happ / INCY | `happ/geoblock-block-gg.json` | 1 | 721 Б |
| Happ / INCY | `happ/geoblock-block-nodns.json` | 1 | 551 Б |
| v2rayA | `v2raya/geoblock-block.txt` | 2369 | 54 КБ |
| Happ / INCY | `happ/geoblock-proxy.json` | 1 | 730 Б |
| Happ / INCY | `happ/geoblock-proxy-gg.json` | 1 | 722 Б |
| Happ / INCY | `happ/geoblock-proxy-nodns.json` | 1 | 552 Б |
| v2rayA | `v2raya/geoblock-proxy.txt` | 2369 | 54 КБ |
| WireGuard / AmneziaWG | `wireguard/refilter-proxy-ips.txt` | 25258 | 449 КБ |
| Happ / INCY | `happ/refilter-direct.json` | 1 | 735 Б |
| Happ / INCY | `happ/refilter-direct-gg.json` | 1 | 727 Б |
| Happ / INCY | `happ/refilter-direct-nodns.json` | 1 | 557 Б |
| Happ / INCY | `happ/refilter-block.json` | 1 | 733 Б |
| Happ / INCY | `happ/refilter-block-gg.json` | 1 | 725 Б |
| Happ / INCY | `happ/refilter-block-nodns.json` | 1 | 555 Б |
| Happ / INCY | `happ/refilter-proxy.json` | 1 | 734 Б |
| Happ / INCY | `happ/refilter-proxy-gg.json` | 1 | 726 Б |
| Happ / INCY | `happ/refilter-proxy-nodns.json` | 1 | 556 Б |
| WireGuard / AmneziaWG | `wireguard/geoblock_refilter-proxy-ips.txt` | 25262 | 449 КБ |
| Happ / INCY | `happ/geoblock_refilter-direct.json` | 2 | 795 Б |
| Happ / INCY | `happ/geoblock_refilter-direct-gg.json` | 2 | 787 Б |
| Happ / INCY | `happ/geoblock_refilter-direct-nodns.json` | 2 | 617 Б |
| Happ / INCY | `happ/geoblock_refilter-block.json` | 2 | 793 Б |
| Happ / INCY | `happ/geoblock_refilter-block-gg.json` | 2 | 785 Б |
| Happ / INCY | `happ/geoblock_refilter-block-nodns.json` | 2 | 615 Б |
| Happ / INCY | `happ/geoblock_refilter-proxy.json` | 2 | 794 Б |
| Happ / INCY | `happ/geoblock_refilter-proxy-gg.json` | 2 | 786 Б |
| Happ / INCY | `happ/geoblock_refilter-proxy-nodns.json` | 2 | 616 Б |
| XKeen | `presets/xkeen/xkeen.json` | 2 | 451 Б |
| XKeen | `presets/xkeen/03_inbounds-hybrid.json` | 4 | 1 КБ |
| XKeen | `presets/xkeen/03_inbounds-tproxy.json` | 2 | 754 Б |
| XKeen | `presets/xkeen/03_inbounds-redirect.json` | 2 | 542 Б |
| XKeen | `presets/xkeen/runet-02_dns-cf.json` | 3 | 374 Б |
| XKeen | `presets/xkeen/bypass-02_dns-cf.json` | 3 | 298 Б |
| XKeen | `presets/xkeen/runet-02_dns-gg.json` | 3 | 374 Б |
| XKeen | `presets/xkeen/bypass-02_dns-gg.json` | 3 | 298 Б |
| v2rayA | `presets/v2raya/runet-ext-direct.txt` | 4 | 560 Б |
| v2rayA | `presets/v2raya/geoblock-ext-proxy.txt` | 1 | 457 Б |
| v2rayA | `presets/v2raya/refilter-ext-proxy.txt` | 1 | 457 Б |
| v2rayA | `presets/v2raya/bypass-ext-proxy.txt` | 2 | 515 Б |
| XKeen | `presets/xkeen/runet-05_routing.json` | 6 | 1 КБ |
| v2rayA | `presets/v2raya/runet-direct.txt` | 4680 | 99 КБ |
| Happ / INCY | `presets/happ/runet-direct.json` | 4 | 860 Б |
| Happ / INCY | `presets/happ/runet-direct-gg.json` | 4 | 852 Б |
| mihomo | `presets/mihomo/runet-rules.yaml` | 2 | 624 Б |
| sing-box | `presets/sing-box/runet-rules.json` | 2 | 938 Б |
| Xray | `presets/xray/runet-routing.json` | 5 | 1 КБ |
| WireGuard / AmneziaWG | `presets/wireguard/runet-allowedips.txt` | 1614 | 25 КБ |
| WireGuard / AmneziaWG | `presets/wireguard/runet-allowedips-full.txt` | 30266 | 575 КБ |
| XKeen | `presets/xkeen/ru-core-05_routing.json` | 6 | 1 КБ |
| v2rayA | `presets/v2raya/ru-core-direct.txt` | 4261 | 91 КБ |
| Happ / INCY | `presets/happ/ru-core-direct.json` | 3 | 797 Б |
| mihomo | `presets/mihomo/ru-core-rules.yaml` | 2 | 642 Б |
| sing-box | `presets/sing-box/ru-core-rules.json` | 2 | 950 Б |
| WireGuard / AmneziaWG | `presets/wireguard/ru-core-allowedips.txt` | 1522 | 23 КБ |
| XKeen | `presets/xkeen/whitelist-05_routing.json` | 6 | 1 КБ |
| v2rayA | `presets/v2raya/whitelist-direct.txt` | 799 | 17 КБ |
| Happ / INCY | `presets/happ/whitelist-direct.json` | 1 | 734 Б |
| mihomo | `presets/mihomo/whitelist-rules.yaml` | 2 | 660 Б |
| sing-box | `presets/sing-box/whitelist-rules.json` | 2 | 962 Б |
| Xray | `presets/xray/whitelist-routing.json` | 5 | 941 Б |
| WireGuard / AmneziaWG | `presets/wireguard/whitelist-allowedips.txt` | 928 | 14 КБ |
| XKeen | `presets/xkeen/yandex-05_routing.json` | 6 | 1 КБ |
| v2rayA | `presets/v2raya/yandex-direct.txt` | 845 | 19 КБ |
| Happ / INCY | `presets/happ/yandex-direct.json` | 1 | 712 Б |
| XKeen | `presets/xkeen/block-vk-05_routing.json` | 5 | 1014 Б |
| v2rayA | `presets/v2raya/block-vk.txt` | 557 | 12 КБ |
| Happ / INCY | `presets/happ/block-vk.json` | 1 | 698 Б |
| mihomo | `presets/mihomo/block-vk-rules.yaml` | 2 | 602 Б |
| sing-box | `presets/sing-box/block-vk-rules.json` | 2 | 891 Б |
| Xray | `presets/xray/server-block-vk.json` | 2 | 355 Б |
| v2rayA | `presets/v2raya/block-ru.txt` | 4680 | 99 КБ |
| Xray | `presets/xray/server-block-ru.json` | 2 | 599 Б |
| XKeen | `presets/xkeen/geoblock-05_routing.json` | 7 | 1 КБ |
| v2rayA | `presets/v2raya/geoblock-proxy.txt` | 2369 | 54 КБ |
| Happ / INCY | `presets/happ/geoblock-proxy.json` | 1 | 730 Б |
| Happ / INCY | `presets/happ/geoblock-proxy-gg.json` | 1 | 722 Б |
| mihomo | `presets/mihomo/geoblock-rules.yaml` | 2 | 665 Б |
| sing-box | `presets/sing-box/geoblock-rules.json` | 2 | 978 Б |
| Xray | `presets/xray/geoblock-routing.json` | 6 | 1 КБ |
| WireGuard / AmneziaWG | `presets/wireguard/geoblock-proxy-ips.txt` | 927 | 16 КБ |
| XKeen | `presets/xkeen/bypass-05_routing.json` | 7 | 1 КБ |
| Happ / INCY | `presets/happ/bypass-proxy.json` | 2 | 794 Б |
| mihomo | `presets/mihomo/bypass-rules.yaml` | 2 | 647 Б |
| sing-box | `presets/sing-box/bypass-rules.json` | 2 | 966 Б |
| Xray | `presets/xray/bypass-routing.json` | 6 | 1 КБ |
| WireGuard / AmneziaWG | `presets/wireguard/bypass-proxy-ips.txt` | 25262 | 449 КБ |
| Presets | `presets/index.json` | 8 | 7 КБ |

</details>

## Владельцы, которых нет в таблице

Их адреса **в списки не берём**, пока владельца не внесут в `asn-classes.tsv`.

| AS | Владелец по RIPE | Адресов | Где встретился |
|---|---|---:|---|
| AS45102 | ALIBABA-CN-NET - Alibaba (US) Technology Co., Ltd. | 61 | aliexpress.ru, medtrum.eu, medtrum.ru, rustore.ru |
| AS199524 | GCORE G-Core Labs S.A. | 32 | alfabank.ru, megafon.ru, vtb.ru, yandex@cdn |
| AS211914 | AERCA-NET AER-CA LLC | 27 | aliexpress.ru |
| AS6762 | SEABONE-NET TELECOM ITALIA SPARKLE S.p.A. | 26 | aliexpress.ru |
| AS49063 | DTLN Data Storage Center JSC | 20 | 1cfresh.com, 2gis.ru, beeline.ru, detmir.ru |
| AS1299 | TWELVE99 Arelion Sweden AB | 19 | aliexpress.ru, avito.ru |
| AS21051 | NIVAL-AS ASTRUM LLC | 16 | mail.ru, vk@vkplay.ru |
| AS54994 | ML-1432-54994 - Meteverse Limited. | 15 | mts.ru |
| AS201589 | EdgeAmLLC EDGEAM LLC | 15 | alfabank.ru, jivo.ru, jivochat.com, jivosite.com |
| AS25513 | ASN-MGTS-USPD PJSC Moscow city telephone network | 13 | mos.ru |
| AS19750 | AS-CRITEO - Criteo Corp. | 12 | lamoda.ru, skillbox.ru, skillfactory.ru |
| AS43298 | StormNetworks Storm Networks LLC | 11 | alfabank.ru, banki.ru, fastvps.ru, habr.com |
| AS62268 | E-Moskva-AS Joint Stock Company Electronic Moscow | 11 | mos.ru |
| AS200107 | KL-EXT Kaspersky Lab Switzerland GmbH | 11 | kaspersky.com, magnit.ru |
| AS9002 | RETN-AS RETN Limited | 10 | yandex@cdn, yandex@media |

…и ещё 197 AS.

## Проверки

- ✅ все проверки пройдены
- RIPE: 648 запросов, из кеша 2089 блоков из 2689, без ответа 0

Источники: [russia.iplist.opencck.org](https://russia.iplist.opencck.org) (MIT, rekryt/iplist) · [roscomvpn-geosite](https://github.com/hydraponique/roscomvpn-geosite) (MIT, hydraponique/roscomvpn-geosite) · [Re-filter-lists](https://github.com/1andrevich/Re-filter-lists) · [RIPEstat](https://stat.ripe.net) · правила — `rules/asn-classes.tsv` · [генератор маршрутизации](https://aegis-routing.github.io/).
