#!/usr/bin/env python3
"""Проверка определителя языка без моделей: только текст и пороги.

Числа уверенности взяты с живой проверки: «fance.» вместо Thank you дала
-0.522, русское «Спасибо» -0.323, «Запусти NPM Instol» -0.368. Эти случаи
и держат границу между «переспросить у Parakeet» и «оставить русское».
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "backend"))

import server  # noqa: E402

fails = 0


def check(ok: bool, name: str) -> None:
    global fails
    if ok:
        print(f"  ✓ {name}")
    else:
        fails += 1
        print(f"  ✗ {name}")


print("Язык: английская фраза")
for text, want in [
    ("Please send me the report by Friday.", True),
    ("The quick brown fox jumps over the lazy dog.", True),
    ("Сделай PR в main branch.", False),
    ("Открой Pull Request.", False),
    ("Запусти NPM Instol.", False),
    ("Please сенд ми the report by Friday.", False),
    ("fance.", False),
    ("РеТурн гриттинг", False),
]:
    check(server.is_english(text) is want, f"{text!r} → {want}")

print("Язык: переспросить ли у Parakeet")
for text, lp, want in [
    ("fance.", -0.522, True),                          # Thank you, коротко и непонятно
    ("Please сенд ми the report by Friday.", -0.2, True),  # смесь латиницы и кириллицы
    ("сенд зис", -0.5, True),                          # короткий транслит без русских признаков
    ("Открой Pull Request.", -0.274, False),           # русская фраза с терминами
    ("Запусти NPM Instol.", -0.368, False),
    ("Проверь main branch.", -0.2, False),
    ("Спасибо.", -0.323, False),
    ("Сделай это.", -0.2, False),
]:
    check(server.should_try_en(text, lp) is want, f"{text!r} при {lp} → {want}")

if fails:
    print(f"провалено: {fails}")
    sys.exit(1)
print("язык: всё сходится")
