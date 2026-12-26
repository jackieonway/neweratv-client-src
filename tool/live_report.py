#!/usr/bin/env python3
"""从已脱敏的实时事件生成长播验收摘要；不读取原始 Android 日志。"""

import argparse
import json
import re
from collections import Counter
from pathlib import Path

_EVENT = re.compile(
    r"(?P<utc>[0-9]+(?:\.[0-9]+)?) "
    r"(?:(?:NTV_LIVE (?P<clock>[0-9]+) "
    r"(?P<event>[A-Za-z]+)(?: v=(?P<value>-?[0-9]+))?(?: d=(?P<detail>-?[0-9]+))?)"
    r"|(?P<native>native_source_error|behind_live_window))"
)
_REQUIRED_POSITION_MAX_GAP = 15.0
_STALLED_POSITION_SECONDS = 24.0


def summarize(lines, required_seconds=1800):
    """只统计首次实际播放位置之后的完整采样与异常。"""
    positions = []
    sequences = []
    failures = Counter()
    buffering = []
    http_errors = Counter()
    segment_latency = {0: [], 1: []}
    start = None
    last = None
    prior_clock = None
    for line in lines:
        row = _EVENT.fullmatch(line.strip())
        if row is None:
            raise ValueError('发现不符合脱敏事件格式的内容')
        utc = float(row['utc'])
        event = row['event'] or row['native']
        clock = int(row['clock']) if row['clock'] else None
        value = int(row['value']) if row['value'] is not None else None
        detail = int(row['detail']) if row['detail'] is not None else None
        if last is not None and utc < last:
            raise ValueError('事件时间戳逆序')
        if prior_clock is not None and clock is not None and clock < prior_clock:
            raise ValueError('应用单调时钟重置，不能合并为一次长播')
        last = utc
        if clock is not None:
            prior_clock = clock
        if event == 'position' and detail == 1 and start is None:
            start = utc
        if start is None:
            continue
        if event == 'position':
            positions.append((utc, value, detail))
        if event == 'manifestSequence' and value is not None:
            sequences.append(value)
        if event == 'sourceHttp' and value is not None:
            resource = {0: 'manifest', 1: 'segment', 2: 'key'}.get(detail, 'unknown')
            http_errors[f'{resource}:{value}'] += 1
        if event == 'segmentLatency' and detail in segment_latency and value is not None:
            segment_latency[detail].append(value)
        if event == 'buffering' and value == 1:
            buffering.append(utc)
        if event in ('native_source_error', 'behind_live_window', 'decoderFailure',
                     'recovery', 'staleManifest', 'sourceHttp', 'sourceRetry', 'sourceFailure'):
            failures[event] += 1

    playing = [utc for utc, position, detail in positions
               if detail == 1 and position is not None]
    # HLS 窗口滑动时原生位置可以回退；只识别连续不变化，不能用单调性判退。
    stationary = 0.0
    same_since = None
    last_position = None
    for utc, position, detail in positions:
        if detail != 1 or position is None:
            same_since = None
            continue
        if same_since is None or position != last_position:
            same_since = utc
        stationary = max(stationary, utc - same_since)
        last_position = position
    covered = playing[-1] - playing[0] if len(playing) > 1 else 0
    max_gap = max((b - a for a, b in zip(playing, playing[1:])), default=None)
    minute_buckets = len({int((t - start) // 60) for t in playing})
    playback_errors = sum(failures[name] for name in (
        'native_source_error', 'behind_live_window', 'decoderFailure', 'recovery', 'staleManifest'
    ))
    interruption = bool(
        buffering or playback_errors or stationary >= _STALLED_POSITION_SECONDS
        or any(detail != 1 for _, _, detail in positions)
    )
    enough = (
        covered >= required_seconds
        and max_gap is not None and max_gap <= _REQUIRED_POSITION_MAX_GAP
        and minute_buckets >= required_seconds // 60 + 1
        and len(set(sequences)) > 1 and sequences[-1] > sequences[0]
    )
    return {
        'result': 'interrupted' if interruption else (
            'trace_pass' if enough else 'insufficient_trace'
        ),
        'covered_seconds': round(covered, 3),
        'playing_minutes_sampled': minute_buckets,
        'position_samples': len(positions),
        'maximum_playing_sample_gap_seconds': None if max_gap is None else round(max_gap, 3),
        'maximum_stationary_position_seconds': round(stationary, 3),
        'buffering_after_playback_started': len(buffering),
        'first_sequence': sequences[0] if sequences else None,
        'last_sequence': sequences[-1] if sequences else None,
        'http_errors_by_resource': dict(sorted(http_errors.items())),
        'segment_request_max_ms': {
            name: max(segment_latency[detail], default=None)
            for detail, name in ((0, 'on_demand'), (1, 'prefetch'))
        },
        'events': dict(sorted(failures.items())),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('trace', type=Path)
    parser.add_argument('--min-seconds', type=int, default=1800)
    args = parser.parse_args()
    if args.min_seconds < 1:
        parser.error('最短时间必须为正')
    try:
        with args.trace.open(encoding='utf-8') as trace:
            report = summarize(trace, args.min_seconds)
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if report['result'] == 'trace_pass' else 1


if __name__ == '__main__':
    raise SystemExit(main())
