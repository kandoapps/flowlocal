"""Кто говорит: деление записи разговора на реплики собеседников.

Два пути:

* Стерео, где у каждого собеседника свой канал (так пишет большинство
  телефоний), - реплики по каналам: где говорит канал, там и человек. Точнее
  любой нейросети, и перебивания не теряются.
* Моно (диктофон, видеозвонок) - нейросети через sherpa-onnx: pyannote
  segmentation 3.0 находит, где кто-то говорит, WeSpeaker ResNet34 даёт
  «отпечаток» голоса, отпечатки собираются в собеседников. Обе модели от
  языка не зависят.

Модели лежат в MODELS_DIR/diarization:

    sherpa-onnx-pyannote-segmentation-3-0/model.onnx
    wespeaker_en_voxceleb_resnet34_LM.onnx

Выход - реплики [Turn(start, end, speaker)] в сэмплах, speaker с нуля по
порядку первого слова: «Собеседник 1» - тот, кто заговорил первым.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from typing import Callable

import numpy as np

SR = 16000
SEG_MODEL = os.path.join("sherpa-onnx-pyannote-segmentation-3-0", "model.onnx")
EMB_MODEL = "wespeaker_en_voxceleb_resnet34_LM.onnx"

# Склейка: та же сторона после паузы короче этого - одна реплика.
MERGE_GAP_SEC = 1.0
# Короче этого - не реплика, а обрывок (вдох, щелчок).
MIN_TURN_SEC = 0.3
# Порог кластеризации, когда число собеседников не задано (косинусное
# расстояние; меньше - дробит одного человека на нескольких).
AUTO_THRESHOLD = 0.6
# Каналы считаем одним и тем же звуком, если корреляция выше этого.
SAME_CHANNEL_CORR = 0.95


@dataclass
class Turn:
    start: int
    end: int
    speaker: int


def models_ready(models_dir: str) -> bool:
    d = os.path.join(models_dir, "diarization")
    return all(os.path.isfile(os.path.join(d, p)) for p in (SEG_MODEL, EMB_MODEL))


def load(models_dir: str, threads: int = 2):
    import sherpa_onnx

    d = os.path.join(models_dir, "diarization")
    seg, emb = os.path.join(d, SEG_MODEL), os.path.join(d, EMB_MODEL)
    for p in (seg, emb):
        if not os.path.isfile(p):
            raise FileNotFoundError(f"нет модели разделения голосов: {p}")
    return sherpa_onnx, seg, emb, threads


def _build(handle, speakers: int):
    sherpa_onnx, seg, emb, threads = handle
    config = sherpa_onnx.OfflineSpeakerDiarizationConfig(
        segmentation=sherpa_onnx.OfflineSpeakerSegmentationModelConfig(
            pyannote=sherpa_onnx.OfflineSpeakerSegmentationPyannoteModelConfig(model=seg),
            num_threads=threads),
        embedding=sherpa_onnx.SpeakerEmbeddingExtractorConfig(model=emb, num_threads=threads),
        clustering=sherpa_onnx.FastClusteringConfig(
            num_clusters=speakers if speakers > 0 else -1, threshold=AUTO_THRESHOLD),
        min_duration_on=0.2,
        min_duration_off=0.4)
    if not config.validate():
        raise RuntimeError("настройки разделения голосов не прошли проверку")
    sd = sherpa_onnx.OfflineSpeakerDiarization(config)
    if sd.sample_rate != SR:
        raise RuntimeError(f"модель разделения голосов ждёт {sd.sample_rate} Гц")
    return sd


def tidy(turns: list[Turn]) -> list[Turn]:
    """Порядок, склейка соседних реплик одной стороны, выброс обрывков,
    номера собеседников по первому слову."""
    turns = sorted((t for t in turns if t.end - t.start >= int(MIN_TURN_SEC * SR)),
                   key=lambda t: (t.start, t.end))
    out: list[Turn] = []
    for t in turns:
        if out and out[-1].speaker == t.speaker and t.start - out[-1].end <= int(MERGE_GAP_SEC * SR):
            out[-1].end = max(out[-1].end, t.end)
        else:
            out.append(Turn(t.start, t.end, t.speaker))
    order: dict[int, int] = {}
    for t in out:
        t.speaker = order.setdefault(t.speaker, len(order))
    return out


def mono(handle, audio: np.ndarray, speakers: int = 0,
         progress: Callable[[float], None] | None = None) -> list[Turn]:
    """Реплики по голосам. speakers=0 - число собеседников определить самим."""
    sd = _build(handle, speakers)

    def cb(done: int, total: int) -> int:
        if progress is not None and total:
            progress(done / total)
        return 0

    result = sd.process(np.ascontiguousarray(audio, dtype=np.float32), callback=cb)
    turns = [Turn(int(r.start * SR), int(r.end * SR), int(r.speaker))
             for r in result.sort_by_start_time()]
    return tidy(turns)


def distinct_channels(chans: np.ndarray) -> bool:
    """Два канала - разные люди, а не одна запись, продублированная в стерео."""
    if chans.ndim != 2 or chans.shape[1] != 2:
        return False
    a, b = chans[:, 0], chans[:, 1]
    if float(np.abs(a - b).max(initial=0.0)) < 1e-4:
        return False
    sa, sb = float(a.std()), float(b.std())
    if sa < 1e-5 or sb < 1e-5:  # один канал пустой - это моно
        return False
    corr = float(np.mean((a - a.mean()) * (b - b.mean())) / (sa * sb))
    return corr < SAME_CHANNEL_CORR


def stereo(chans: np.ndarray,
           segments: Callable[[np.ndarray], list[tuple[int, int]] | None]) -> list[Turn]:
    """Реплики по каналам: канал k - собеседник k. segments - поиск речи
    (VAD) в одном канале; None - VAD нет, тогда по громкости.

    Эхо собеседника в чужом канале (плохая гарнитура) тише его самого:
    отрезок отдаём каналу, только если там он громче, чем в соседнем."""
    turns: list[Turn] = []
    for k in range(chans.shape[1]):
        ch = np.ascontiguousarray(chans[:, k])
        got = segments(ch)
        if got is None:
            got = _loud_segments(ch)
        other = chans[:, 1 - k]
        for s, e in got:
            mine = float(np.sqrt(np.mean(ch[s:e] ** 2)))
            theirs = float(np.sqrt(np.mean(other[s:e] ** 2)))
            if mine >= theirs * 0.5:
                turns.append(Turn(int(s), int(e), k))
    return tidy(turns)


def _loud_segments(x: np.ndarray, win: int = int(0.1 * SR)) -> list[tuple[int, int]]:
    """Запасной поиск речи по громкости: окна заметно громче тишины канала."""
    n = x.size // win
    if n == 0:
        return []
    power = np.sqrt(np.mean(x[: n * win].reshape(n, win) ** 2, axis=1))
    floor = float(np.percentile(power, 20))
    loud = power > max(floor * 4, 3e-3)
    out: list[tuple[int, int]] = []
    i = 0
    while i < n:
        if loud[i]:
            j = i
            while j < n and loud[j]:
                j += 1
            out.append((i * win, j * win))
            i = j
        else:
            i += 1
    return out


def label(speaker: int) -> str:
    return f"Собеседник {speaker + 1}"
