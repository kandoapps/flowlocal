#!/bin/bash
# Самопроверка логики без окна: словарь, обучение на правках, стили, шёпот.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -O -swift-version 5 \
    Sources/FlowLocal/TextCleaner.swift Sources/FlowLocal/Vocabulary.swift \
    Sources/FlowLocal/TextStyle.swift Sources/FlowLocal/CodeSpeech.swift Sources/FlowLocal/WhisperGain.swift \
    Sources/FlowLocal/Snippets.swift Sources/FlowLocal/ScreenContext.swift \
    tools/selftest/main.swift -o build/selftest
build/selftest

# Определитель языка - на питоне: ему нужны numpy и серверный код.
PY="$HOME/Library/Application Support/FlowLocal/Python/bin/python3"
if [ -x "$PY" ]; then
    "$PY" tools/selftest_lang.py
else
    echo "  (проверка языка пропущена: нет окружения FlowLocal)"
fi
