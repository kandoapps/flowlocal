#!/usr/bin/env python3
"""Замер точности и скорости распознавания на своих же записях FlowLocal.

Берёт записи из истории (~/Library/Application Support/FlowLocal/history.json),
прогоняет каждую через server.py --file и сравнивает ответ с текстом, который
человек оставил в истории. Это не эталон: текст уже прошёл чистку и правки,
поэтому цифры годятся только для A/B между версиями бэкенда, а не как
абсолютная точность.

    mac/tools/asr_eval.py                     # 20 последних записей, VAD включён
    mac/tools/asr_eval.py --limit 50          # больше записей
    mac/tools/asr_eval.py --vad both          # с VAD и без, с разницей
    mac/tools/asr_eval.py --show 5            # показать пять худших

    mac/tools/asr_eval.py --save-baseline     # запомнить текущий результат
    mac/tools/asr_eval.py --check             # сверить с эталоном, код 1 при регрессе

Эталон хранит не только средние, но и номера записей: проверка гоняет ровно
тот же набор (пока у него цел звук), а не «последние 20» — иначе каждая новая
диктовка меняла бы корпус и сравнение теряло смысл. Допуски: WER +0,005,
CER +0,003, RTF +15 %. Эталон — `eval-baseline.json` в папке данных FlowLocal,
рядом с записями.

Печатает WER (по словам), CER (по символам), время распознавания и RTF
(секунды работы на секунду звука). Запускать питоном окружения FlowLocal:

    "$HOME/Library/Application Support/FlowLocal/Python/bin/python3" mac/tools/asr_eval.py
"""

import argparse
import json
import os
import re
import subprocess
import sys
import time
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DEFAULT_SERVER = os.path.join(REPO, "mac", "backend", "server.py")
SUPPORT = os.environ.get(
    "FLOWLOCAL_SUPPORT_DIR",
    os.path.expanduser("~/Library/Application Support/FlowLocal"))
# Эталон лежит рядом с записями, а не в репозитории: он ссылается на их номера
# и без них бесполезен.
DEFAULT_BASELINE = os.path.join(SUPPORT, "eval-baseline.json")


def norm_words(text: str) -> list[str]:
    text = text.lower().replace("ё", "е")
    text = re.sub(r"[^а-яa-z0-9\s-]", " ", text)
    return re.sub(r"\s+", " ", text).strip().split()


def norm_chars(text: str) -> str:
    return "".join(norm_words(text))


def edit_distance(ref: list, hyp: list) -> int:
    """Левенштейн по списку слов или символов."""
    if not ref:
        return 0
    prev = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        cur = [i] + [0] * len(hyp)
        for j, h in enumerate(hyp, 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1,
                         prev[j - 1] + (r != h))
        prev = cur
    return prev[-1]


def wer(ref: str, hyp: str) -> float:
    r = norm_words(ref)
    return edit_distance(r, norm_words(hyp)) / len(r) if r else 0.0


def cer(ref: str, hyp: str) -> float:
    r = norm_chars(ref)
    return edit_distance(list(r), list(norm_chars(hyp))) / len(r) if r else 0.0


def load_rows(limit: int, min_sec: float, max_sec: float,
              ids: "list[str] | None" = None) -> list[dict]:
    path = os.path.join(SUPPORT, "history.json")
    if not os.path.exists(path):
        raise SystemExit(f"нет истории: {path}")
    with open(path) as f:
        rows = json.load(f)
    rows = [e for e in rows
            if e.get("audio") and e.get("text") and not e.get("failed")
            and os.path.exists(os.path.join(SUPPORT, "Recordings", e["audio"]))]
    # Эталон задаёт корпус сам: порядок и состав записей фиксированы, иначе
    # каждая новая диктовка сдвигала бы «последние 20» и сравнение ломалось.
    if ids is not None:
        by_id = {e["id"]: e for e in rows}
        missing = [i for i in ids if i not in by_id]
        if missing:
            raise SystemExit(
                f"в истории нет {len(missing)} записей из эталона — звук удалён "
                "или запись стёрта; эталон устарел, снимите новый: --save-baseline")
        return [by_id[i] for i in ids]
    rows = [e for e in rows if min_sec <= e.get("seconds", 0) <= max_sec]
    rows.sort(key=lambda e: e.get("date") or "")
    return rows[-limit:]


def audio_sec(path: str) -> float:
    with wave.open(path) as w:
        return w.getnframes() / float(w.getframerate())


def run_one(server: str, py: str, wav: str, lang: str, vad: bool) -> dict:
    env = dict(os.environ)
    env["FLOWLOCAL_VAD"] = "1" if vad else "0"
    t0 = time.time()
    p = subprocess.run([py, server, "--file", wav, "--lang", lang],
                       capture_output=True, text=True, timeout=300, env=env)
    spent = time.time() - t0
    if p.returncode != 0:
        raise SystemExit(f"server.py упал на {os.path.basename(wav)}:\n{p.stderr[-800:]}")
    lines = [l for l in p.stdout.splitlines() if l.strip()]
    if not lines:
        raise SystemExit(f"server.py ничего не ответил на {os.path.basename(wav)}")
    got = json.loads(lines[-1])
    got["wall"] = spent
    return got


def evaluate(server: str, py: str, rows: list[dict], lang: str, vad: bool) -> list[dict]:
    out = []
    for e in rows:
        wav = os.path.join(SUPPORT, "Recordings", e["audio"])
        got = run_one(server, py, wav, lang, vad)
        out.append({
            "id": e["id"],
            "audio": os.path.basename(wav),
            "sec": audio_sec(wav),
            "wait": got.get("sec", 0.0),
            "wall": got["wall"],
            "lang": got.get("lang", "?"),
            "conf": len(got.get("conf") or []),
            "ref": e["text"],
            "hyp": got.get("text", ""),
            "wer": wer(e["text"], got.get("text", "")),
            "cer": cer(e["text"], got.get("text", "")),
        })
    return out


def report(items: list[dict], title: str, show: int) -> dict:
    total_audio = sum(i["sec"] for i in items) or 1.0
    summary = {
        "title": title,
        "n": len(items),
        "wer": sum(i["wer"] for i in items) / len(items),
        "cer": sum(i["cer"] for i in items) / len(items),
        "wait": sum(i["wait"] for i in items) / len(items),
        "rtf": sum(i["wait"] for i in items) / total_audio,
    }
    print(f"{title}: {summary['n']} записей, звук {total_audio:.0f} с")
    print(f"  WER {summary['wer']:.3f}   CER {summary['cer']:.3f}   "
          f"ожидание {summary['wait']:.2f} с   RTF {summary['rtf']:.3f}")
    if show:
        print("  худшие:")
        for i in sorted(items, key=lambda x: -x["wer"])[:show]:
            print(f"    {i['sec']:.0f}s WER {i['wer']:.3f}  {i['hyp'][:90] or '—'}")
    return summary


def write_baseline(path: str, summary: dict, items: list[dict],
                   args: argparse.Namespace, vad: bool) -> None:
    data = {
        "version": 1,
        "created": time.strftime("%Y-%m-%d"),
        "settings": {
            "lang": args.lang,
            "vad": "on" if vad else "off",
            "limit": args.limit,
            "min_sec": args.min_sec,
            "max_sec": args.max_sec,
        },
        "summary": {k: round(summary[k], 4)
                    for k in ("n", "wer", "cer", "wait", "rtf")},
        "items": [{
            "id": i["id"],
            "audio": i["audio"],
            "sec": round(i["sec"], 2),
            "wer": round(i["wer"], 4),
            "cer": round(i["cer"], 4),
            "wait": round(i["wait"], 3),
        } for i in items],
    }
    with open(path, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    print(f"эталон записан: {path}")


def check_baseline(base: dict, items: list[dict], summary: dict,
                   tol_wer: float, tol_cer: float, tol_rtf: float) -> bool:
    """Сверить с эталоном. True — в норме, False — регрессия."""
    was = base["summary"]
    print(f"эталон от {base.get('created', '?')}: {was['n']} записей, "
          f"WER {was['wer']:.3f}  CER {was['cer']:.3f}  RTF {was['rtf']:.3f}")
    ok = True
    for name, cur, old, tol, rel in (
            ("WER", summary["wer"], was["wer"], tol_wer, False),
            ("CER", summary["cer"], was["cer"], tol_cer, False),
            ("RTF", summary["rtf"], was["rtf"], tol_rtf, True)):
        limit = old * tol if rel else tol
        delta = cur - old
        bad = delta > limit
        ok = ok and not bad
        print(f"  {name} {cur:.3f} ({delta:+.3f}, допуск {limit:.3f}) — "
              f"{'ХУЖЕ ЭТАЛОНА' if bad else 'в норме'}")

    # Тот же номер, но другая длительность — звук подменили, сравнивать нельзя.
    old_by_id = {i["id"]: i for i in base["items"]}
    changed = [i for i in items
               if i["id"] in old_by_id
               and abs(i["sec"] - old_by_id[i["id"]]["sec"]) > 0.1]
    if changed:
        ok = False
        print(f"  звук изменился у {len(changed)} записей — эталон несравним, "
              "снимите новый: --save-baseline")

    worse = []
    for i in items:
        old = old_by_id.get(i["id"])
        if old is not None:
            worse.append((i["wer"] - old["wer"], i))
    worse.sort(key=lambda d: -d[0])
    regressed = [d for d in worse if d[0] > 0.02]
    if regressed:
        print("  хуже всего:")
        for delta, i in regressed[:5]:
            print(f"    {delta:+.3f} WER  {i['audio']}  {i['hyp'][:70] or '—'}")
    return ok


def main() -> None:
    ap = argparse.ArgumentParser(
        description="WER/CER и скорость распознавания на записях из истории")
    ap.add_argument("--limit", type=int, default=20, help="сколько последних записей (20)")
    ap.add_argument("--min-sec", type=float, default=3.0, help="короче не брать (3)")
    ap.add_argument("--max-sec", type=float, default=30.0, help="дольше не брать (30)")
    ap.add_argument("--lang", default="auto", help="auto | ru | en | code (auto)")
    ap.add_argument("--vad", choices=("on", "off", "both"), default="on",
                    help="Silero VAD: on | off | both (on)")
    ap.add_argument("--show", type=int, default=0, metavar="N",
                    help="показать N худших записей (0)")
    ap.add_argument("--server", default=DEFAULT_SERVER, help="путь к server.py")
    ap.add_argument("--json", metavar="PATH", help="сохранить результаты в JSON")
    ap.add_argument("--baseline", default=DEFAULT_BASELINE, metavar="PATH",
                    help="эталон (данные FlowLocal/eval-baseline.json)")
    ap.add_argument("--save-baseline", action="store_true",
                    help="записать текущий результат как эталон")
    ap.add_argument("--check", action="store_true",
                    help="сверить с эталоном; код 1, если стало хуже")
    ap.add_argument("--tol-wer", type=float, default=0.005, metavar="X",
                    help="допуск WER (0.005)")
    ap.add_argument("--tol-cer", type=float, default=0.003, metavar="X",
                    help="допуск CER (0.003)")
    ap.add_argument("--tol-rtf", type=float, default=0.15, metavar="X",
                    help="допуск RTF относительно эталона, 0.15 = 15%% (0.15)")
    args = ap.parse_args()

    try:
        import onnx_asr  # noqa: F401 - проверка, что питон правильный
    except ImportError:
        raise SystemExit(
            "нужен питон окружения FlowLocal: "
            f'"{os.path.join(SUPPORT, "Python/bin/python3")}" {sys.argv[0]}')

    py = os.path.join(SUPPORT, "Python/bin/python3")
    if not os.path.exists(py):
        raise SystemExit(f"нет окружения FlowLocal: {py}")
    if not os.path.exists(args.server):
        raise SystemExit(f"нет server.py: {args.server}")
    if args.check and args.save_baseline:
        raise SystemExit("--check и --save-baseline — разные режимы")

    base = None
    if args.check:
        if not os.path.exists(args.baseline):
            raise SystemExit(f"нет эталона: {args.baseline}\n"
                             "сначала запишите: --save-baseline")
        with open(args.baseline) as f:
            base = json.load(f)
        # Корпус и настройки берём из эталона: «последние 20» уже другие.
        rows = load_rows(args.limit, args.min_sec, args.max_sec,
                         [i["id"] for i in base["items"]])
        args.lang = base.get("settings", {}).get("lang", args.lang)
        args.vad = "on" if base.get("settings", {}).get("vad", "on") == "on" else "off"
    else:
        rows = load_rows(args.limit, args.min_sec, args.max_sec)
    if not rows:
        raise SystemExit("в истории нет записей с звуком и текстом")

    runs = {"on": [], "off": []}
    sum_on = sum_off = None
    if args.vad in ("on", "both"):
        runs["on"] = evaluate(args.server, py, rows, args.lang, True)
        title = "Сейчас, VAD включён" if args.check else "VAD включён"
        sum_on = report(runs["on"], title, args.show)
    if args.vad in ("off", "both"):
        runs["off"] = evaluate(args.server, py, rows, args.lang, False)
        title = "Сейчас, VAD выключен" if args.check else "VAD выключен"
        sum_off = report(runs["off"], title, args.show)
    if args.vad == "both":
        on, off = runs["on"], runs["off"]
        d_w = (sum(i["wer"] for i in on) - sum(i["wer"] for i in off)) / len(on)
        d_c = (sum(i["cer"] for i in on) - sum(i["cer"] for i in off)) / len(on)
        print(f"разница (VAD - без VAD): WER {d_w:+.3f}, CER {d_c:+.3f}")

    if args.save_baseline:
        if sum_on is None:
            raise SystemExit("эталон снимаем с VAD: --vad on или both")
        write_baseline(args.baseline, sum_on, runs["on"], args, True)

    if args.check:
        assert base is not None
        items = runs["on"] if sum_on is not None else runs["off"]
        summary = sum_on if sum_on is not None else sum_off
        if check_baseline(base, items, summary,
                          args.tol_wer, args.tol_cer, args.tol_rtf):
            print("эталон пройден")
        else:
            print("РЕГРЕССИЯ: стало хуже эталона")
            sys.exit(1)

    if args.json:
        with open(args.json, "w") as f:
            json.dump({"rows": len(rows), "runs": runs}, f, ensure_ascii=False, indent=1)
        print(f"результаты: {args.json}")


if __name__ == "__main__":
    main()
