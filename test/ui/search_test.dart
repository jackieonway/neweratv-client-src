import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neweratv/core/navigation/app_destination.dart';
import 'package:neweratv/core/theme/player_v2.dart';
import 'package:neweratv/features/calendar/data/calendar_models.dart';
import 'package:neweratv/features/calendar/domain/beijing_clock.dart';
import 'package:neweratv/features/calendar/domain/calendar_controller.dart';
import 'package:neweratv/features/calendar/ui/schedule_page.dart';
import 'package:neweratv/features/profile/data/personal_repository.dart';
import 'package:neweratv/features/profile/domain/personal_controller.dart';
import 'package:neweratv/features/search/data/search_api.dart';
import 'package:neweratv/features/search/domain/search_controller.dart';
import 'package:neweratv/features/search/ui/search_page.dart';
import 'package:neweratv/features/shell/player_navigation.dart';

import '../support/fake_transport.dart' show FakeTransport;
import '../support/search_events.dart' show FixtureEventSource;
import '../support/ui_capture.dart';

void main() {
  setUpAll(loadUiFonts);
  for (final size in uiSizes) {
    for (final day in [false, true]) {
      final name = '${size.width.toInt()}-${day ? 'day' : 'night'}';
      testWidgets('排期到搜索 $name', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final key = GlobalKey();
        final personal = PersonalController(
          repository: InMemoryPersonalRepository(),
          spaceKey: 'fixture',
          accountId: 'fixture',
        );
        addTearDown(personal.dispose);
        for (final (i, title) in [
          '日照群峰',
          '灯火人间',
          '蓝色海岸',
          '城市脉搏',
          '潮汐来信',
          '山海之间',
        ].indexed) {
          await personal.addHistory(
            title,
            searchedAt: i < 3 ? DateTime(2020) : DateTime.now(),
          );
        }
        const titles = ['山海之间', '潮汐来信', '城市脉搏', '蓝色海岸', '远方', '星河'];
        const sources = ['晴空影视', '海湾片库', '星河视频', '拾光影院'];
        final events = [
          {'type': 'start', 'query': '海', 'totalSources': 4, 'timestamp': 1},
          for (final (i, src) in sources.indexed)
            {
              'type': 'source_result',
              'source': 's$i',
              'sourceName': src,
              'results': [
                for (int j = 0; j < (i < 2 ? 2 : 1); j++)
                  {
                    'title': j == 0 ? titles[0] : titles[3],
                    'id': 'm$j',
                    'year': '2026',
                    'source': 's$i',
                    'source_name': src,
                    'episodes': List.generate(
                      (j == 0 ? 5 : 8) - i,
                      (n) => '第$n集',
                    ),
                  },
              ],
            },
          {'type': 'complete', 'totalResults': 6, 'completedSources': 4},
        ];
        final c = SearchCoordinator(cookieResolver: () => null)
          ..siteApi = SearchApi(
            FakeTransport(handler: (_, _) async => throw StateError('离线')),
            Uri.parse('https://example.invalid'),
            eventSource: FixtureEventSource(
              events.map((e) => 'data: ${jsonEncode(e)}\n\n').toList(),
            ),
          );
        addTearDown(c.dispose);
        final now = DateTime.utc(2026, 12, 23);
        final clock = BeijingClock(() => now);
        AnimeCard card(int i) => AnimeCard(
          workId: 'work$i',
          title: titles[i],
          poster: null,
          rating: 9.4 - .3 * i,
          links: const [],
          events: [
            AnimeEvent(
              eventId: 'e$i',
              source: i.isEven ? '哔哩哔哩' : 'Bangumi',
              kind: 'anime',
              episode: '第 ${i + 5} 集',
              time: i == 1
                  ? null
                  : '${17 + (i + 1) ~/ 2}:${i.isEven ? '30' : '00'}',
              status: '',
              fetchedAt: now,
              stale: false,
            ),
          ],
        );
        final data = AnimeLoad.of(
          AnimeCalendar(
            partial: false,
            weekStart: clock.weekOf(now),
            asOf: now,
            revalidateAt: now.add(const Duration(hours: 2)),
            sources: const [],
            days: [
              for (final weekday in [
                'Mon',
                'Tue',
                'Wed',
                'Thu',
                'Fri',
                'Sat',
                'Sun',
              ])
                AnimeDay(
                  date: '',
                  weekday: weekday,
                  missingSources: const [],
                  staleSources: const [],
                  conflict: false,
                  items: List.generate(6, card),
                ),
            ],
            pending: [card(4)],
          ),
        );
        final calendar = CalendarController<AnimeLoad>(
          clock: clock,
          load: () async => CalendarResult(
            value: data,
            week: data.week,
            deadline: data.deadline,
          ),
          scheduler: (_, _) {},
        );
        addTearDown(calendar.dispose);
        await calendar.refresh();
        final nav = GlobalKey<NavigatorState>();
        await c.submit('海');
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              navigatorKey: nav,
              debugShowCheckedModeBanner: false,
              theme: reviewTheme(day),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: EdgeInsets.only(top: size.width == 390 ? 29 : 0),
                ),
                child: child!,
              ),
              home: Scaffold(
                backgroundColor: PlayerPalette(day).background,
                body: SafeArea(
                  child: SearchPage(
                    controller: c,
                    personalController: personal,
                  ),
                ),
                bottomNavigationBar: PlayerNavigation(
                  selected: AppDestination.search,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        );
        Future<void> snap(String state) async {
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await captureUi(t, key, 'search/$state-$name');
        }

        Future<void> tap(Finder f) async {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await snap('search');
        final year = t.getTopLeft(
          find.byKey(const ValueKey('search-year-filter')),
        );
        final sort = t.getTopLeft(find.byKey(const ValueKey('search-sort')));
        expect(
          sort.dy,
          size.width > size.height ? equals(year.dy) : greaterThan(year.dy),
        );
        expect(c.results, hasLength(6));
        await tap(find.byKey(const ValueKey('search-recent')));
        await snap('recent');
        await tap(find.text('清空'));
        await captureUi(t, key, 'search/erase-$name');
        await tap(find.text('取消'));
        await tap(find.byKey(const ValueKey('recent-山海之间')));
        expect(c.query, '山海之间');
        Future<String?> push() => nav.currentState!.push<String>(
          MaterialPageRoute(builder: (_) => SchedulePage(controller: calendar)),
        );
        final result = push();
        await snap('calendar');
        expect(find.text('时间待定'), findsNothing);
        expect(find.text('17:30'), findsOneWidget);
        final firstRow = t.getTopLeft(find.text('山海之间').last).dy;
        expect(t.getTopLeft(find.text('潮汐来信').last).dy, firstRow);

        await tap(find.text('待定'));
        expect(find.text('时间待定'), findsNothing);
        await tap(find.text('远方'));
        await c.submit((await result)!);
        await t.pumpAndSettle();
        expect(c.query, '远方');
        final next = push();
        await t.pumpAndSettle();
        await tap(find.text('周一'));
        await tap(find.text('潮汐来信'));
        await c.submit((await next)!);
        await t.pumpAndSettle();
        expect(
          t
              .widget<TextField>(find.byKey(const ValueKey('search-field')))
              .controller!
              .text,
          '潮汐来信',
        );
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
