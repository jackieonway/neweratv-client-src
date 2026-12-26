import unittest

from tool.live_report import summarize


def samples(end=1800):
    for seconds in range(0, end + 1, 5):
        yield f"{seconds} NTV_LIVE {1000 * seconds} position v={8000 + (seconds % 30) * 1000} d=1"
        yield f"{seconds} NTV_LIVE {1000 * seconds} manifestSequence v={100 + seconds}"


class TraceReportTest(unittest.TestCase):
    def test_full_window(self):
        result = summarize(samples())
        self.assertEqual(result['result'], 'trace_pass')
        self.assertEqual(result['playing_minutes_sampled'], 31)

    def test_playing_flag_and_advancing_manifest_cannot_hide_frozen_position(self):
        trace = (row.split(' position ')[0] + ' position v=8000 d=1'
                 if ' position ' in row else row for row in samples())
        report = summarize(trace)
        self.assertEqual(report['result'], 'interrupted')
        self.assertEqual(report['maximum_stationary_position_seconds'], 1800)

    def test_ui_sample_cannot_hide_native_interruption(self):
        report = summarize([*samples(), '1800.2 native_source_error'])
        self.assertEqual(report['result'], 'interrupted')
        self.assertEqual(report['events']['native_source_error'], 1)

    def test_short_or_sparsely_sampled_window_is_not_a_pass(self):
        self.assertEqual(summarize(samples(10))['result'], 'insufficient_trace')
        sparse = [row for row in samples() if not row.startswith(('100 ', '105 ', '110 '))]
        self.assertEqual(summarize(sparse)['result'], 'insufficient_trace')

    def test_http_breakdown_distinguishes_manifest_and_segment(self):
        report = summarize([
            *samples(5),
            '6 NTV_LIVE 6000 sourceHttp v=404 d=0',
            '7 NTV_LIVE 7000 sourceHttp v=404 d=1',
            '8 NTV_LIVE 8000 segmentLatency v=14002 d=1',
            '9 NTV_LIVE 9000 segmentLatency v=2831 d=0',
        ])
        self.assertEqual(report['http_errors_by_resource'], {'manifest:404': 1, 'segment:404': 1})
        self.assertEqual(report['segment_request_max_ms'], {'on_demand': 2831, 'prefetch': 14002})

    def test_resets_and_unsanitized_rows_are_rejected(self):
        with self.assertRaises(ValueError):
            summarize([*samples(5), '10 NTV_LIVE 20 position v=8000 d=1'])
        with self.assertRaises(ValueError):
            summarize(['0 unexpected raw diagnostic content'])


if __name__ == '__main__':
    unittest.main()
