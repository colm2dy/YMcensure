#!/usr/bin/env python3
"""Собирает merged_list_v2.json — одну базу замен из трёх источников.

Источники и приоритет (при конфликте побеждает более ранний):
  1. FkCensorData      — основа, формат list_v2.json (копируется как есть);
  2. Hazzz895          — FckCensorData/list.json  ({"tracks": {id: url}});
  3. ym-liberty-db     — gagayhhad-tech/ym-liberty-db/list.json (тот же вид).

Правила:
  * из двух дополнительных баз берутся только ID, которых нет в основной, без дублей;
  * новые ID добавляются в конец sources[0].tracksStorages отдельными хранилищами:
    общий urlTemplate с «%%» (как у FkCensorData: без схемы), а если имя файла не
    совпадает с ID — хранилище-словарь {"tracks": {id: url}};
  * каждый новый файл проверяется: https, известный хост, по ссылке действительно аудио
    (не HTML-заглушка, не 404). Негодные ID пропускаются, причина печатается в отчёте —
    иначе подмена сломала бы воспроизведение трека;
  * недоступный источник или резкое падение числа ID — ошибка без перезаписи файла.

Запуск:   python scripts/build_merged_list.py [--out merged_list_v2.json]
Проверка: python scripts/build_merged_list.py --check merged_list_v2.json [--against-main]
Только стандартная библиотека Python 3.8+.
"""
import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

MAIN_URL = "https://raw.githubusercontent.com/fcensor-data/FkCensorData/refs/heads/main/list_v2.json"
EXTRA_SOURCES = [
    ("Hazzz", "https://raw.githubusercontent.com/Hazzz895/FckCensorData/refs/heads/main/list.json"),
    ("ym-liberty-db", "https://raw.githubusercontent.com/gagayhhad-tech/ym-liberty-db/refs/heads/main/list.json"),
]
# Файлы замен разрешено брать только с этих хостов: чужая база не должна уводить приложение на произвольный сервер.
ALLOWED_HOSTS = {"raw.githubusercontent.com", "huggingface.co"}
MIN_AUDIO_BYTES = 20_000
MAX_DROP = 0.10            # итог не может быть меньше прежнего более чем на 10%
UA = "YMcensure-merge/1.0 (+https://github.com/colm2dy/YMcensure)"


# ---------- сеть ----------

def http_get(url, headers=None, limit=None, retries=3, timeout=30):
    """Возвращает (status, headers, body). Повторяет при сетевых ошибках и 5xx/429."""
    last = None
    for attempt in range(retries):
        req = urllib.request.Request(url, headers={"User-Agent": UA, **(headers or {})})
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                body = r.read(limit) if limit else r.read()
                return r.status, r.headers, body
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 502, 503, 504) and attempt < retries - 1:
                last = e
            else:
                return e.code, e.headers, b""
        except Exception as e:  # сеть, таймаут, DNS
            last = e
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"{url}: {last}")


def fetch_json(url):
    status, _, body = http_get(url)
    if status != 200:
        raise RuntimeError(f"{url}: HTTP {status}")
    return json.loads(body.decode("utf-8-sig"))


# ---------- разбор форматов ----------

def entry_ids(storage):
    """ID, которые отдаёт одно хранилище list_v2: trackIds (числа или {id, v}) и словарь tracks."""
    out = []
    for t in storage.get("trackIds", []) or []:
        tid = t.get("id") if isinstance(t, dict) else t
        if tid is not None:
            out.append(str(tid))
    out.extend(str(k) for k in (storage.get("tracks") or {}).keys())
    return out


def main_ids(main):
    ids = set()
    for src in main.get("sources", []):
        for st in src.get("tracksStorages", []):
            ids.update(entry_ids(st))
    return ids


def resolve(source):
    """Как приложение: хранилища по порядку, первое упоминание ID побеждает."""
    got = {}
    for st in source.get("tracksStorages", []):
        tmpl = st.get("urlTemplate")
        for t in st.get("trackIds", []) or []:
            tid = str(t.get("id") if isinstance(t, dict) else t)
            if tid not in got and tmpl:
                got[tid] = tmpl
        for tid, v in (st.get("tracks") or {}).items():
            got.setdefault(str(tid), v)
    return got


# ---------- проверка файлов ----------

def looks_like_audio(b):
    if b[:3] == b"ID3" or b[:4] in (b"fLaC", b"OggS", b"RIFF"):
        return True
    if len(b) >= 2 and b[0] == 0xFF and (b[1] & 0xE0) == 0xE0:   # кадр MPEG
        return True
    return len(b) >= 8 and b[4:8] == b"ftyp"                      # mp4/m4a


def probe(url):
    """(ok, причина). Читает только первые байты."""
    host = re.match(r"https://([^/]+)/", url)
    if not host:
        return False, "не https-ссылка"
    if host.group(1).lower() not in ALLOWED_HOSTS:
        return False, f"хост {host.group(1)} не в списке разрешённых"
    try:
        status, hdr, body = http_get(url, headers={"Range": "bytes=0-31"}, limit=32)
    except RuntimeError as e:
        return False, f"сеть: {str(e)[-90:]}"
    if status not in (200, 206):
        return False, f"HTTP {status}"
    if not looks_like_audio(body):
        kind = "HTML-страница" if body.lstrip()[:1] == b"<" else "не аудио"
        return False, kind
    total = None
    cr = hdr.get("Content-Range")
    if cr and "/" in cr and cr.rsplit("/", 1)[1].isdigit():
        total = int(cr.rsplit("/", 1)[1])
    elif status == 200 and hdr.get("Content-Length", "").isdigit():
        total = int(hdr["Content-Length"])
    if total is not None and total < MIN_AUDIO_BYTES:
        return False, f"слишком маленький файл ({total} Б)"
    return True, "ok"


# ---------- сборка ----------

def template_for(tid, url):
    """urlTemplate вида 'host/path/%%[.ext]' без схемы (как в FkCensorData) или None, если имя файла ≠ ID."""
    bare = url[len("https://"):]
    m = re.fullmatch(r"(.*/)" + re.escape(tid) + r"((?:\.[A-Za-z0-9]{2,5})?)", bare)
    return f"{m.group(1)}%%{m.group(2)}" if m else None


def collect_candidates(main_set, log):
    seen, cands = set(main_set), []
    for name, url in EXTRA_SOURCES:
        data = fetch_json(url)
        tracks = data.get("tracks")
        if not isinstance(tracks, dict):
            raise RuntimeError(f"{name}: нет словаря 'tracks'")
        added = dupes = bad = 0
        for tid, u in tracks.items():
            tid = str(tid)
            if not re.fullmatch(r"\d{1,12}", tid) or not isinstance(u, str):
                bad += 1
                log.append((name, tid, "пропуск", "некорректная запись"))
                continue
            if tid in seen:
                dupes += 1
                continue
            seen.add(tid)
            cands.append((name, tid, u.strip()))
            added += 1
        print(f"  {name}: записей {len(tracks)}, новых {added}, уже есть выше по приоритету {dupes}, некорректных {bad}")
    return cands


def build(out_path):
    log = []
    print("Основа: FkCensorData")
    main = fetch_json(MAIN_URL)
    if not main.get("sources") or not main["sources"][0].get("tracksStorages"):
        raise RuntimeError("в основной базе нет sources[0].tracksStorages")
    base_set = main_ids(main)
    print(f"  уникальных ID в основной базе: {len(base_set)}")

    print("Дополнительные базы:")
    cands = collect_candidates(base_set, log)

    groups, literal, kept = {}, {}, 0
    for name, tid, url in cands:
        ok, why = probe(url)
        if not ok:
            log.append((name, tid, "пропущен", why))
            continue
        kept += 1
        log.append((name, tid, "добавлен", "ok"))
        tmpl = template_for(tid, url)
        if tmpl:
            groups.setdefault(tmpl, []).append(int(tid))
        else:
            literal[tid] = url

    new_storages = [{"trackIds": sorted(ids), "urlTemplate": t} for t, ids in sorted(groups.items())]
    if literal:
        new_storages.append({"tracks": dict(sorted(literal.items(), key=lambda kv: int(kv[0])))})
    main["sources"][0]["tracksStorages"].extend(new_storages)

    total = len(main_ids(main))
    assert total == len(base_set) + kept, "число ID не сходится"
    validate(main, expect_total=total)

    if os.path.exists(out_path):
        try:
            prev = len(main_ids(json.load(open(out_path, encoding="utf-8"))))
            if prev and total < prev * (1 - MAX_DROP):
                raise RuntimeError(f"ID стало {total} против {prev}: больше чем на {int(MAX_DROP*100)}% меньше, файл не перезаписан")
        except json.JSONDecodeError:
            pass

    text = json.dumps(main, ensure_ascii=False, indent=2) + "\n"
    json.loads(text)  # финальная проверка, что получилась валидная JSON
    tmp = out_path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, out_path)

    skipped = [x for x in log if x[2] == "пропущен"]
    print(f"\nДобавлено новых ID: {kept} (в {len(new_storages)} новых хранилищах), пропущено негодных: {len(skipped)}")
    print(f"Итого уникальных ID: {total}  (основа {len(base_set)} + новые {kept})")
    for name, tid, st, why in skipped:
        print(f"  пропущен {tid} [{name}]: {why}")
    summary(base_set, kept, skipped, total)
    return 0


def summary(base_set, kept, skipped, total):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not path:
        return
    with open(path, "a", encoding="utf-8") as f:
        f.write(f"### Объединённая база замен\n\n- Уникальных ID: **{total}** (основа {len(base_set)} + новые {kept})\n"
                f"- Пропущено негодных: {len(skipped)}\n\n")
        for name, tid, _, why in skipped:
            f.write(f"- `{tid}` [{name}]: {why}\n")


# ---------- проверка файла ----------

def validate(doc, expect_total=None):
    if not isinstance(doc, dict) or not isinstance(doc.get("sources"), list) or not doc["sources"]:
        raise AssertionError("нет sources[]")
    seen = {}
    for si, src in enumerate(doc["sources"]):
        sts = src.get("tracksStorages")
        if not isinstance(sts, list) or not sts:
            raise AssertionError(f"sources[{si}].tracksStorages пуст или не список")
        for i, st in enumerate(sts):
            has_tmpl = isinstance(st.get("urlTemplate"), str) and isinstance(st.get("trackIds"), list)
            has_map = isinstance(st.get("tracks"), dict)
            if not (has_tmpl or has_map):
                raise AssertionError(f"хранилище #{i}: нет ни urlTemplate+trackIds, ни tracks")
            for tid in entry_ids(st):
                if not re.fullmatch(r"\d+", tid):
                    raise AssertionError(f"хранилище #{i}: некорректный ID {tid!r}")
                seen[tid] = seen.get(tid, 0) + 1
    got = resolve(doc["sources"][0])
    if expect_total is not None and len(got) != expect_total:
        raise AssertionError(f"приложение разрешит {len(got)} ID, ожидалось {expect_total}")
    return len(got)


def check(path, against_main):
    doc = json.load(open(path, encoding="utf-8"))
    n = validate(doc)
    print(f"JSON валиден, структура list_v2 корректна. Уникальных ID, которые разрешит приложение: {n}")
    if against_main:
        main = fetch_json(MAIN_URL)
        base = main_ids(main)
        sts = doc["sources"][0]["tracksStorages"]
        orig_len = len(main["sources"][0]["tracksStorages"])
        added = set()
        for st in sts[orig_len:]:
            ids = entry_ids(st)
            dup = [i for i in ids if i in base or i in added]
            if dup:
                raise AssertionError(f"новые хранилища содержат дубли/пересечения с основой: {dup[:5]}")
            added.update(ids)
        missing = base - set(resolve(doc["sources"][0]))
        if missing:
            raise AssertionError(f"из основы пропало ID: {len(missing)}")
        print(f"Основа: {len(base)} ID, новых без дублей: {len(added)}, итого {len(base) + len(added)}. Конфликтов с основой нет.")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default="merged_list_v2.json")
    ap.add_argument("--check", metavar="FILE")
    ap.add_argument("--against-main", action="store_true", help="с --check: сверить с основной базой по сети")
    a = ap.parse_args()
    try:
        return check(a.check, a.against_main) if a.check else build(a.out)
    except (RuntimeError, AssertionError) as e:
        print(f"ОШИБКА: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
