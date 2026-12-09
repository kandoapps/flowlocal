#!/usr/bin/env python3
"""Подбор констант нарезки server.py на своих записях.

Гоняет asr_eval по одному и тому же набору записей с разными
FLOWLOCAL_TUNE и печатает таблицу WER/CER/RTF против исходных значений.
Записи берутся длиннее одного куска (по умолчанию 15–120 с): на коротких
нарезка не работает вовсе, и они только размывают разницу.

    PY="$HOME/Library/Application Support/FlowLocal/Python/bin/python3"
    "$PY" mac/tools/asr_tune.py                    # набор вариантов ниже
    "$PY" mac/tools/asr_tune.py --limit 40 --json tune.json
    "$PY" mac/tools/asr_tune.py --only '{"MAX_FEED_SEC": 20}'

Как и asr_eval, сравнивает с текстом из истории (почищенным и поправленным),
поэтому цифры годятся для A/B, а не как абсолютная точность.
"""

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asr_eval  # noqa: E402

VARIANTS = [
    {},
    {"MAX_FEED_SEC": 16},
    {"MAX_FEED_SEC": 20},
    {"MAX_FEED_SEC": 25},
    {"LONG_PAUSE_WINS": 2},
    {"LONG_PAUSE_WINS": 4},
    {"SHORT_PAUSE_OK_SEC": 8},
    {"MAX_FEED_SEC": 20, "LONG_PAUSE_WINS": 4},
]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=30)
    ap.add_argument("--min-sec", type=float, default=15.0)
    ap.add_argument("--max-sec", type=float, default=120.0)
    ap.add_argument("--lang", default="auto")
    ap.add_argument("--only", help="один вариант JSON-ом вместо набора")
    ap.add_argument("--variants", help="свой набор: JSON-список вариантов (исходный добавится первым)")
    ap.add_argument("--json", metavar="PATH")
    a = ap.parse_args()

    variants = [{}, json.loads(a.only)] if a.only else VARIANTS
    if a.variants:
        variants = [{}] + json.loads(a.variants)
    rows = asr_eval.load_rows(a.limit, a.min_sec, a.max_sec)
    if not rows:
        raise SystemExit("нет записей нужной длины")
    print(f"записей: {len(rows)}, звука {sum(r['seconds'] for r in rows) / 60:.1f} мин", flush=True)
    py = sys.executable
    results = []
    for v in variants:
        os.environ["FLOWLOCAL_TUNE"] = json.dumps(v)
        items = asr_eval.evaluate(asr_eval.DEFAULT_SERVER, py, rows, a.lang, True)
        n = len(items)
        audio = sum(i["sec"] for i in items) or 1
        r = {"tune": v, "n": n,
             "wer": sum(i["wer"] for i in items) / n,
             "cer": sum(i["cer"] for i in items) / n,
             "rtf": sum(i["wait"] for i in items) / audio}
        results.append(r)
        base = results[0]
        print(f"{json.dumps(v, ensure_ascii=False) or '{}':45s} WER {r['wer']:.4f} ({r['wer'] - base['wer']:+.4f})"
              f"  CER {r['cer']:.4f} ({r['cer'] - base['cer']:+.4f})  RTF {r['rtf']:.4f}", flush=True)
    if a.json:
        with open(a.json, "w") as f:
            json.dump(results, f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
