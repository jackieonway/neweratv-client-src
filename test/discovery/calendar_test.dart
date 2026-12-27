import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/network/api_transport.dart';
import 'package:neweratv/features/calendar/data/calendar_api.dart';
import 'package:neweratv/features/calendar/data/calendar_models.dart';
import 'package:neweratv/features/calendar/domain/beijing_clock.dart';
import 'package:neweratv/features/calendar/domain/calendar_controller.dart';
import 'package:neweratv/features/calendar/ui/calendar_panel.dart';

import '../support/fake_transport.dart' show FakeTransport;

const String _monday = '2026-12-21';
const String _revalidate = '2026-12-27T16:00:00Z';

/// 北京时间换算为 UTC：输入按北京墙钟解释。
DateTime beijing(String iso, {int hour = 0, int minute = 0}) =>
    DateTime.parse('${iso}T00:00:00+08:00')
        .add(Duration(hours: hour, minutes: minute));

Map<String, dynamic> _card(int index, {bool noEvents = false}) => {
  'work_id': 'w$index',
  'title': '作品 $index',
  'poster': null,
  'rating': 8.5,
  'links': [
    {'site': 'bangumi', 'id': '1'},
  ],
  'events': noEvents
      ? []
      : [
          {
            'event_id': 'e$index',
            'source': 'bangumi',
            'kind': 'regular',
            'episode': '${index + 1}',
            'time': '2026-12-21T04:00:00Z',
            'status': 'published',
            'fetched_at': '2026-12-21T00:00:00Z',
            'stale': false,
          },
        ],
};

List<Map<String, dynamic>> _defaultDays({
  String weekStart = _monday,
  List<String>? missing,
  bool conflict = false,
  bool noEvents = false,
}) => List.generate(7, (index) {
  // week_start 是北京日期串；直接按 UTC 解析该日期串并逐日推进。
  final date = DateTime.parse('${weekStart}T00:00:00Z')
      .add(Duration(days: index))
      .toIso8601String()
      .substring(0, 10);
  return {
    'date': date,
    'weekday': kCalendarWeekdays[index],
    'missing_sources': missing ?? <String>[],
    'stale_sources': <String>[],
    'conflict': conflict,
    'items': [
      if (index != 6 || missing == null) _card(index, noEvents: noEvents),
    ],
  };
});

Map<String, dynamic> _animeJson({
  String weekStart = _monday,
  String revalidate = _revalidate,
  String asOf = '2026-12-21T00:10:00+08:00',
  bool partial = false,
  String timezone = 'Asia/Shanghai',
  dynamic days,
  dynamic pending = const <dynamic>[],
  dynamic sources = const [
    {'id': 'bangumi', 'state': 'ok', 'last_success_at': '2026-12-21T00:00:00Z'},
  ],
}) => {
  'timezone': timezone,
  'partial': partial,
  'week_start': weekStart,
  'as_of': asOf,
  'revalidate_at': revalidate,
  'sources': sources,
  'days': days ?? _defaultDays(weekStart: weekStart),
  'pending': pending,
};

List<Map<String, dynamic>> _bangumiGroups() => List.generate(7, (index) {
  final weekday = kCalendarWeekdays[index];
  return {
    'weekday': {'en': weekday, 'cn': '周${index + 1}'},
    'items': [
      {
        'id': index + 1,
        'name': 'Bangumi $index',
        'name_cn': '番剧 $index',
        'rating': {'score': 7.5},
        'images': {'common': 'https://img.example/b$index.jpg'},
      },
    ],
  };
});

final class _Scheduler {
  final List<Duration> delays = <Duration>[];
  final List<void Function()> callbacks = <void Function()>[];

  void call(Duration delay, void Function() callback) {
    delays.add(delay);
    callbacks.add(callback);
  }

  int get count => callbacks.length;

  Future<void> fire(int index) async {
    callbacks[index]();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }
}

BeijingClock _clockOf(DateTime Function() now) => BeijingClock(now);

Future<void> _settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('无确定播出时刻时不显示时间，带时区的时间使用北京时间', () {
    for (final value in [null, '', ' ', '时间待定', '待定', '25:65', '2026-05-05']) {
      expect(broadcastTime(value), isNull);
    }
    expect(broadcastTime('7:30'), '07:30');
    expect(broadcastTime('2026-12-21T04:12:00Z'), '12:12');
    expect(broadcastTime('2026-12-21T04:12:00+09:00'), '03:12');
  });

  testWidgets('聚合放送可用时，Bangumi 失败保留说明和重试', (tester) async {
    final clock = _clockOf(() => beijing(_monday, hour: 8));
    final scheduler = _Scheduler();
    var attempts = 0;
    final controller = CalendarController<BangumiLoad>(
      load: () async {
        attempts++;
        throw CalendarHttpException(503);
      },
      clock: clock,
      scheduler: scheduler.call,
    );
    addTearDown(controller.dispose);
    const hint = 'Bangumi 排期暂不可用，下方仍可查看每日放送。';
    Future<void> render(String? notice) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarPanel<BangumiLoad>(
              controller: controller,
              asAnime: false,
              unavailableHint: notice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render(null);
    expect(find.text('加载失败'), findsOneWidget);
    await render(hint);
    expect(find.text('加载失败'), findsNothing);
    expect(find.text(hint), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text(hint), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('日历适配器', () {
    test('聚合契约校验通过并保留待定与 partial', () async {
      final clock = _clockOf(() => beijing(_monday, hour: 8));
      final api = CalendarApi(
        FakeTransport(
          handler: (request, token) async => ApiResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode(_animeJson(partial: true, pending: [_card(99)])),
          ),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      final load = await api.loadAnime(
        cookie: 'ntv_session=TOKEN; ntv_refresh=refresh-TOKEN',
      );
      expect(load.calendar.partial, isTrue);
      expect(load.calendar.pending.single.title, '作品 99');
      expect(load.calendar.days.length, 7);
      expect(load.week, _monday);
    });

    test('聚合契约拒绝错误结构', () async {
      final clock = _clockOf(() => beijing(_monday, hour: 8));
      ApiResponse ok(Map<String, dynamic> body) => ApiResponse(
        statusCode: 200,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode(body),
      );

      // timezone 错误
      final badTz = CalendarApi(
        FakeTransport(
          handler: (request, token) async => ok(_animeJson(timezone: 'UTC')),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      await expectLater(
        badTz.loadAnime(),
        throwsA(isA<CalendarFormatException>()),
      );

      // revalidate_at 不晚于 as_of
      final badDeadline = CalendarApi(
        FakeTransport(
          handler: (request, token) async =>
              ok(_animeJson(revalidate: '2026-12-21T00:00:00+08:00')),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      await expectLater(
        badDeadline.loadAnime(),
        throwsA(isA<CalendarFormatException>()),
      );

      // days 数量错误
      final badDays = CalendarApi(
        FakeTransport(
          handler: (request, token) async =>
              ok(_animeJson(days: _defaultDays().take(6).toList())),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      await expectLater(
        badDays.loadAnime(),
        throwsA(isA<CalendarFormatException>()),
      );

      // 卡片缺事件
      final badCard = CalendarApi(
        FakeTransport(
          handler: (request, token) async =>
              ok(_animeJson(pending: [_card(88, noEvents: true)])),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      await expectLater(
        badCard.loadAnime(),
        throwsA(isA<CalendarFormatException>()),
      );
    });

    test('Bangumi 契约依赖响应头且要求七组', () async {
      final clock = _clockOf(() => beijing(_monday, hour: 8));
      ApiResponse ok(String body, {Map<String, String> headers = const {}}) =>
          ApiResponse(statusCode: 200, headers: headers, body: body);
      final api = CalendarApi(
        FakeTransport(
          handler: (request, token) async => ok(
            jsonEncode(_bangumiGroups()),
            headers: const {'X-Calendar-Revalidate-At': _revalidate},
          ),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      final load = await api.loadBangumi();
      expect(load.groups.length, 7);
      expect(load.groups[0].items.single.displayName, '番剧 0');
      expect(load.deadline, DateTime.parse(_revalidate).toUtc());

      final noHeader = CalendarApi(
        FakeTransport(
          handler: (request, token) async => ok(jsonEncode(_bangumiGroups())),
        ),
        Uri.parse('https://site-a.example'),
        clock,
      );
      await expectLater(
        noHeader.loadBangumi(),
        throwsA(isA<CalendarFormatException>()),
      );
    });

    test('HTTP 状态映射：401/403/307 为鉴权，503 为不可用', () async {
      final clock = _clockOf(() => beijing(_monday, hour: 8));
      for (final status in const [401, 403, 307, 503, 500]) {
        final api = CalendarApi(
          FakeTransport(
            handler: (request, token) async => ApiResponse(
              statusCode: status,
              headers: const {},
              body: 'Unauthorized',
            ),
          ),
          Uri.parse('https://site-a.example'),
          clock,
        );
        await expectLater(
          api.loadAnime(),
          throwsA(
            isA<CalendarHttpException>()
                .having((e) => e.status, 'status', status)
                .having(
                  (e) => e.auth,
                  'auth',
                  const [401, 403, 307].contains(status),
                )
                .having((e) => e.unavailable, 'unavailable', status == 503),
          ),
        );
      }
    });
  });

  group('周界与重试状态机', () {
    late DateTime current;
    late BeijingClock clock;
    late _Scheduler scheduler;

    setUp(() {
      current = beijing(_monday, hour: 8);
      clock = _clockOf(() => current);
      scheduler = _Scheduler();
    });

    CalendarController<T> makeController<T>(
      Future<CalendarResult<T>> Function() load,
    ) => CalendarController<T>(
      load: load,
      clock: clock,
      scheduler: scheduler.call,
    );

    test('周日跨周：旧周响应不覆盖新周，并触发新周重取', () async {
      final weekW1 = _monday;
      late CalendarResult<BangumiLoad> response;
      var loadCalls = 0;
      final controller = makeController<BangumiLoad>(() async {
        loadCalls++;
        return response;
      });
      // 周日 23:59 发起刷新（目标周 W1）。
      current = beijing('2026-12-27', hour: 23, minute: 59);
      final groups = _bangumiGroups();
      response = CalendarResult<BangumiLoad>(
        value: BangumiLoad.parse(groups, _revalidate, current, clock),
        week: weekW1,
        deadline: DateTime.parse(_revalidate).toUtc(),
      );
      // 不等待加载完成先跨周。
      final pending = controller.refresh();
      current = beijing('2026-12-28', hour: 0, minute: 1);
      await pending;
      await _settle();

      // 旧周数据必须被丢弃。
      expect(controller.value, isNull, reason: '旧周响应不得覆盖新周');
      expect(loadCalls, greaterThan(1), reason: '跨周后应触发新周重取');
    });

    test('deadline 过期视为失效，恢复可见时丢弃旧周数据', () async {
      final controller = makeController<BangumiLoad>(() async {
        final now = clock.now();
        return CalendarResult<BangumiLoad>(
          value: BangumiLoad.parse(_bangumiGroups(), _revalidate, now, clock),
          week: clock.weekOf(now),
          deadline: DateTime.parse(_revalidate).toUtc(),
        );
      });
      await controller.refresh();
      expect(controller.value, isNotNull);

      // 时钟推进到 deadline 之后：恢复可见触发重读，数据过期被丢弃。
      current = DateTime.parse(_revalidate)
          .toUtc()
          .add(const Duration(hours: 2));
      await controller.resume();
      expect(controller.value, isNull, reason: '过期数据不得保留');
      expect(controller.error, isTrue);
    });

    test('503 清空并按 3/12/90 秒与 5 分钟退避', () async {
      final controller = makeController<BangumiLoad>(
        () async => throw CalendarHttpException(503),
      );
      await controller.refresh();
      expect(controller.value, isNull);
      expect(controller.error, isTrue);
      expect(scheduler.delays[0], const Duration(seconds: 3));

      await scheduler.fire(0);
      expect(scheduler.delays[1], const Duration(seconds: 12));
      await scheduler.fire(1);
      expect(scheduler.delays[2], const Duration(seconds: 90));
      await scheduler.fire(2);
      expect(scheduler.delays[3], const Duration(minutes: 5));
      await scheduler.fire(3);
      // 之后每 5 分钟。
      expect(scheduler.delays[4], const Duration(minutes: 5));
    });

    test('401 清空、停止重试且不再调度', () async {
      final controller = makeController<BangumiLoad>(
        () async => throw CalendarHttpException(401),
      );
      await controller.refresh();
      expect(controller.auth, isTrue);
      expect(controller.error, isFalse);
      expect(controller.value, isNull);
      expect(scheduler.count, 0, reason: '鉴权失败不得安排任何重试');
      expect(controller.nextRetryAt, isNull);
    });

    test('普通网络失败保留未过期数据并在北京零点重读', () async {
      var fail = false;
      final controller = makeController<BangumiLoad>(() async {
        if (fail) throw const CalendarFormatException('网络中断');
        final now = clock.now();
        return CalendarResult<BangumiLoad>(
          value: BangumiLoad.parse(_bangumiGroups(), _revalidate, now, clock),
          week: clock.weekOf(now),
          deadline: DateTime.parse(_revalidate).toUtc(),
        );
      });
      await controller.refresh();
      expect(controller.value, isNotNull);

      fail = true;
      await controller.resume();
      expect(controller.value, isNotNull, reason: '未过期数据应保留');
      expect(controller.error, isTrue);
      // 重试期限不超过北京零点。
      final midnight = clock.nextMidnight(clock.now());
      expect(
        controller.nextRetryAt!.isBefore(midnight) ||
            controller.nextRetryAt == midnight,
        isTrue,
      );
    });

    test('503 重试期限不超过北京零点', () async {
      final controller = makeController<BangumiLoad>(
        () async => throw CalendarHttpException(503),
      );
      await controller.refresh();
      final midnight = clock.nextMidnight(clock.now());
      expect(controller.nextRetryAt!.isBefore(midnight), isTrue);
    });
  });

  group('周视图界面', () {
    for (final size in const [
      Size(390, 844),
      Size(844, 390),
      Size(1180, 820),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('切星期不重复请求，待定与不完整来源可见 $size $brightness', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final transport = FakeTransport(
            handler: (request, token) async => ApiResponse(
              statusCode: 200,
              headers: const {'content-type': 'application/json'},
              body: jsonEncode(
                _animeJson(
                  partial: true,
                  days: _defaultDays(missing: const ['bilibili']),
                  pending: [_card(99), _card(100), _card(101)],
                ),
              ),
            ),
          );
          var now = beijing(_monday, hour: 8);
          final clock = _clockOf(() => now);
          final api = CalendarApi(
            transport,
            Uri.parse('https://site-a.example'),
            clock,
          );
          final scheduler = _Scheduler();
          final controller = CalendarController<AnimeLoad>(
            load: () async {
              final result = await api.loadAnime();
              return CalendarResult<AnimeLoad>(
                value: result,
                week: result.week,
                deadline: result.deadline,
              );
            },
            clock: clock,
            scheduler: scheduler.call,
          );
          String? searched;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: CalendarPanel<AnimeLoad>(
                    onSearch: (title) => searched = title,
                    controller: controller,
                    asAnime: true,
                    title: '新番放送',
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(transport.requests.length, 1);
          expect(find.text('新番放送'), findsOneWidget);
          expect(find.text('周一'), findsOneWidget);
          expect(find.textContaining(' · 12:00'), findsOneWidget);
          expect(find.text('待定'), findsOneWidget);
          expect(find.text('作品 99'), findsOneWidget);
          Rect cardRect(int index) => tester.getRect(
            find.ancestor(
              of: find.text('作品 $index'),
              matching: find.byType(Card),
            ),
          );
          final first = cardRect(99);
          final second = cardRect(100);
          final third = cardRect(101);
          expect(first.top, second.top);
          expect(first.right, lessThan(second.left));
          if (size.width == 390) {
            expect(third.left, first.left);
            expect(third.top, greaterThan(first.bottom));
          } else {
            expect(third.top, first.top);
            expect(third.left, greaterThan(second.right));
          }
          final pendingCard = find.ancestor(
            of: find.text('作品 99'),
            matching: find.byType(Card),
          );
          expect(
            find.descendant(of: pendingCard, matching: find.text('评分 8.5')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pendingCard,
              matching: find.text('bangumi · 100'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pendingCard,
              matching: find.textContaining('12:00'),
            ),
            findsNothing,
          );
          await tester.ensureVisible(find.text('作品 99'));
          await tester.tap(find.text('作品 99'));
          expect(searched, '作品 99');
          expect(find.textContaining('缺失来源：bilibili'), findsOneWidget);

          // 切换星期标签：仅本地状态，不发起请求。
          final wednesday = find.byKey(
            const ValueKey<String>('calendar-day-Wed'),
          );
          await tester.ensureVisible(wednesday);
          await tester.tap(wednesday);
          await tester.pumpAndSettle();
          expect(transport.requests.length, 1, reason: '切星期不应重复请求');

          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        });
      }
    }

    testWidgets('鉴权失败显示登录提示且不显示骨架屏', (tester) async {
      final transport = FakeTransport(
        handler: (request, token) async => ApiResponse(
          statusCode: 401,
          headers: const {},
          body: 'Unauthorized',
        ),
      );
      final clock = _clockOf(() => beijing(_monday, hour: 8));
      final api = CalendarApi(
        transport,
        Uri.parse('https://site-a.example'),
        clock,
      );
      final controller = CalendarController<AnimeLoad>(
        load: () async {
          final result = await api.loadAnime();
          return CalendarResult<AnimeLoad>(
            value: result,
            week: result.week,
            deadline: result.deadline,
          );
        },
        clock: clock,
        scheduler: _Scheduler().call,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarPanel<AnimeLoad>(
              controller: controller,
              asAnime: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('登录后可查看排期'), findsOneWidget);
      expect(find.text('排期需要登录'), findsOneWidget);
      controller.dispose();
    });
  });
}
