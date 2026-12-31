#!/bin/bash
# Публикация сборки в этот же репозиторий (задача publish в build.yml).
# Не прошедшее проверки и неполное не публикуем — остаются вчерашние файлы.
# Без изменений в списках коммит всё равно есть (meta, кеш RIPE, сводка):
# по дате meta видно, что сборка жива. Сообщение коммита: «Списки ГГГГ-ММ-ДД: …»,
# когда изменились файлы списков, иначе «Сборка ГГГГ-ММ-ДД: списки без изменений»
# (одного кеша RIPE для «Списки» мало).
#
# Та же сборка второй раз (кнопка Re-run у задачи publish) ничего нового не кладёт — стоп с
# понятной причиной: она уже опубликована, а релиз так не выпустить.
#
# После push — для шага релиза (scripts/release.sh), в $GITHUB_OUTPUT, если он задан:
#   sha — опубликованный коммит; date — дата из сообщения (UTC);
#   lists_changed — true/false, изменились ли файлы списков.
#
# Ключ — GITHUB_TOKEN из actions/checkout задачи publish (права только на этот
# репозиторий, contents: write); в скрипте его нет и в командную строку он не попадает.
#
# Вызов: publish.sh <рабочая копия> <сборка>
set -euo pipefail

repo="${1:?}"; new="${2:?}"
lists=(yandex ru-services vk whitelist)
bypass_lists=(geoblock refilter)
# Каталоги файлов списков: их берут страница, профили и серверы. От них зависят
# сообщение коммита и релиз.
outdirs=(lists xray mihomo amnezia wireguard sing-box happ shadowrocket v2raya presets)
# Каталоги, которые пишет только сборка: файлы списков и кеш RIPE.
dirs=("${outdirs[@]}" cache)
day=$(date -u +%Y-%m-%d)

grep -qx 'format=1' "$new/meta" || { echo "::error::В meta нет format=1 — не публикую" >&2; exit 1; }
grep -qx 'ok=1' "$new/meta" || { echo "::error::Сборка не прошла проверки — не публикую" >&2; exit 1; }
need=(xray/aegis-ip.dat xray/aegis-site.dat xray/aegis-ip.dat.sha256 xray/aegis-site.dat.sha256
      stats.json summary.md
      presets/index.json presets/xkeen/xkeen.json presets/v2raya/runet-direct.txt
      v2raya/yandex_ru-services_vk_whitelist-direct.txt
      v2raya/yandex_ru-services_vk_whitelist-proxy.txt
      sing-box/geosite-aegis-runet.srs sing-box/geoip-aegis-runet.srs
      sing-box/geosite-aegis-ru-core.srs sing-box/geoip-aegis-ru-core.srs
      sing-box/geosite-aegis-bypass.srs sing-box/geoip-aegis-bypass.srs
      mihomo/runet-domain.txt mihomo/runet-ip.txt
      mihomo/bypass-domain.txt mihomo/bypass-ip.txt
      v2raya/geoblock-direct.txt v2raya/geoblock-block.txt v2raya/geoblock-proxy.txt
      presets/v2raya/geoblock-ext-proxy.txt
      presets/v2raya/refilter-ext-proxy.txt presets/v2raya/bypass-ext-proxy.txt
      presets/xkeen/geoblock-05_routing.json presets/xkeen/bypass-05_routing.json
      presets/xkeen/bypass-02_dns-cf.json presets/xkeen/bypass-02_dns-gg.json
      wireguard/geoblock_refilter-proxy-ips.txt)
all_combo=$(IFS=_; echo "${lists[*]}")
for act in direct block proxy; do
    for sfx in '' -gg -nodns; do
        need+=("happ/${all_combo}-${act}${sfx}.json")
        need+=("happ/geoblock_refilter-${act}${sfx}.json")
    done
done
for l in "${lists[@]}"; do
    need+=("lists/$l-v4.txt" "mihomo/$l-ip.txt" "mihomo/$l-domain.txt" "amnezia/$l.json"
           "wireguard/$l-allowedips-compact.txt" "wireguard/$l-allowedips-full.txt"
           "wireguard/$l-proxy-ips.txt" "shadowrocket/$l.list"
           "sing-box/geoip-aegis-$l.json" "sing-box/geosite-aegis-$l.json"
           "sing-box/geoip-aegis-$l.srs" "sing-box/geosite-aegis-$l.srs")
    for act in direct block proxy; do
        for sfx in '' -gg -nodns; do
            need+=("happ/$l-${act}${sfx}.json")
        done
    done
done
for l in "${bypass_lists[@]}"; do
    need+=("lists/$l-v4.txt" "mihomo/$l-ip.txt" "mihomo/$l-domain.txt" "amnezia/$l.json"
           "wireguard/$l-proxy-ips.txt" "shadowrocket/$l.list"
           "sing-box/geoip-aegis-$l.json" "sing-box/geosite-aegis-$l.json"
           "sing-box/geoip-aegis-$l.srs" "sing-box/geosite-aegis-$l.srs")
    for act in direct block proxy; do
        for sfx in '' -gg -nodns; do
            need+=("happ/$l-${act}${sfx}.json")
        done
    done
done
for f in "${need[@]}"; do
    [ -s "$new/$f" ] || { echo "::error::$f пустой или его нет — не публикую" >&2; exit 1; }
done

# Каталоги сборки заменяются целиком её файлами, остальное в репозитории не трогается.
stage() {
    for d in "${dirs[@]}"; do
        rm -rf "${repo:?}/$d"
        cp -R "$new/$d" "$repo/"
    done
    cp "$new/meta" "$new/summary.md" "$new/stats.json" "$repo/"
    git -C "$repo" add -A "${dirs[@]}" meta summary.md stats.json
    if git -C "$repo" diff --cached --quiet; then
        echo "::error::Эта сборка уже опубликована (коммит $(git -C "$repo" rev-parse --short HEAD)): в main те же файлы, вплоть до meta. Кнопка Re-run её не выпустит — для релиза: Actions → build → Run workflow с галочкой «Выпустить релиз»." >&2
        exit 1
    fi
    if git -C "$repo" diff --cached --quiet -- "${outdirs[@]}"; then
        changed=false
        msg="Сборка $day: списки без изменений"
    else
        changed=true
        msg="Списки $day: $(git -C "$repo" diff --cached --shortstat -- "${outdirs[@]}" | sed 's/^ //')"
    fi
    git -C "$repo" commit --quiet -m "$msg"
}

git -C "$repo" config user.name "github-actions[bot]"
git -C "$repo" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
stage
# Пока шла сборка, в main мог прийти другой коммит (ручной запуск в очереди, правка README).
# Тогда сборка кладётся заново поверх нового main: её каталоги — её файлами, чужие правки
# остальных файлов сохраняются. Не вышло и так — стоп с понятной причиной, а не молча.
# Ответ git на первый push — в файл: при обогнавшем main его подсказки «rejected… fetch first»
# в журнале выглядели бы ошибкой, хотя дальше идёт штатный повтор. Другую причину — показываем.
perr=$(mktemp)
trap 'rm -f "$perr"' EXIT
if ! git -C "$repo" push --quiet origin HEAD:main 2>"$perr"; then
    if grep -qE '\[rejected\]|non-fast-forward|fetch first' "$perr"; then
        echo "main ушёл вперёд — кладу сборку поверх нового main" >&2
    else
        cat "$perr" >&2
        echo "push не прошёл — пробую ещё раз поверх свежего main" >&2
    fi
    git -C "$repo" fetch --quiet --depth=1 origin main
    git -C "$repo" reset --quiet --hard FETCH_HEAD
    stage
    git -C "$repo" push --quiet origin HEAD:main \
        || { echo "::error::Не публикую: push в main не прошёл и поверх нового main — запустите сборку снова" >&2; exit 1; }
fi
sha=$(git -C "$repo" rev-parse HEAD)
echo "Опубликовано: $msg ($sha)" >&2
if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' sha "$sha" date "$day" lists_changed "$changed" >> "$GITHUB_OUTPUT"
fi
