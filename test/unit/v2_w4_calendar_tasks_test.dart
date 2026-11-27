import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/theme/app_theme.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/native_alarm_scheduler_bridge.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/widgets/lifeos_top_toast.dart';
import 'package:life_os/features/authentication/domain/entities/auth_session_fsm.dart';
import 'package:life_os/features/authentication/domain/entities/user_entity.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_bloc.dart';
import 'package:life_os/features/authentication/presentation/bloc/auth_state.dart';
import 'package:life_os/features/calendar/data/datasources/google_calendar_api_datasource.dart';
import 'package:life_os/features/calendar/data/repositories/calendar_repository_impl.dart';
import 'package:life_os/features/calendar/domain/entities/calendar_entities.dart';
import 'package:life_os/features/calendar/domain/repositories/calendar_repository.dart';
import 'package:life_os/features/calendar/domain/services/calendar_domain_policies.dart';
import 'package:life_os/features/calendar/domain/services/daily_planner_timeblock_engine.dart';
import 'package:life_os/features/calendar/presentation/bloc/calendar_bloc.dart';
import 'package:life_os/features/calendar/presentation/pages/planning_page.dart';
import 'package:life_os/features/family/presentation/bloc/family_bloc.dart';
import 'package:life_os/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:life_os/features/tasks/domain/entities/task_entities.dart';
import 'package:life_os/features/tasks/domain/repositories/task_repository.dart';
import 'package:life_os/features/tasks/domain/services/task_domain_policies.dart';
import 'package:life_os/features/tasks/presentation/bloc/task_bloc.dart';
import 'package:life_os/features/tasks/presentation/pages/tasks_board_page.dart';
import 'package:mocktail/mocktail.dart';

http.Response _jsonUtf8(Object? data, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

class _NoOpDeviceCalendarDriver implements DeviceCalendarDriver {
  const _NoOpDeviceCalendarDriver();

  @override
  bool get isSupportedPlatform => false;

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<List<DeviceCalendarInfo>> listCalendars() async =>
      const <DeviceCalendarInfo>[];

  @override
  Future<List<DeviceCalendarEventItem>> listEvents({
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async => const <DeviceCalendarEventItem>[];

  @override
  Future<int?> upsertEvent({
    int? deviceEventId,
    int? deviceCalendarId,
    required String title,
    String? description,
    String? location,
    required DateTime startsAt,
    required DateTime endsAt,
    bool isAllDay = false,
    String timeZone = 'Asia/Ho_Chi_Minh',
    String? rrule,
    int reminderMinutesBefore = 15,
  }) async => null;

  @override
  Future<bool> deleteEvent(int deviceEventId) async => false;
}

// ignore: subtype_of_sealed_class
class _SpyWriteBatch extends Fake implements WriteBatch {
  final WriteBatch _inner;
  final _SpyFirestore _parent;
  int _ops = 0;

  _SpyWriteBatch(this._inner, this._parent);

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    _ops += 1;
    _inner.set<T>(document, data, options);
  }

  @override
  void update<T>(DocumentReference<T> document, T data) {
    _ops += 1;
    _inner.update<T>(document, data);
  }

  @override
  void delete(DocumentReference<Object?> document) {
    _ops += 1;
    _inner.delete(document);
  }

  @override
  Future<void> commit() async {
    _parent.commitAttempt += 1;
    if (_parent.failOnCommitAttempt == _parent.commitAttempt) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message: 'Simulated transient mid-batch commit failure',
      );
    }
    _parent.committedBatchSizes.add(_ops);
    await _inner.commit();
  }
}

// ignore: subtype_of_sealed_class
class _SpyFirestore extends Fake implements FirebaseFirestore {
  final FakeFirebaseFirestore _inner;
  final List<int> committedBatchSizes = <int>[];
  int commitAttempt = 0;
  int? failOnCommitAttempt;

  _SpyFirestore(this._inner, {this.failOnCommitAttempt});

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _inner.collection(collectionPath);

  @override
  WriteBatch batch() => _SpyWriteBatch(_inner.batch(), this);
}

class _MockAuthBloc extends Mock implements AuthBloc {}

class _MockFamilyBloc extends Mock implements FamilyBloc {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    NativeDeviceCalendarBridge.setDriverOverride(
      const _NoOpDeviceCalendarDriver(),
    );
  });

  tearDown(() async {
    NativeDeviceCalendarBridge.setDriverOverride(
      const _NoOpDeviceCalendarDriver(),
    );
    NativeAlarmSchedulerBridge.instance.resetDebugCounters();
    final scheduled = await NativeAlarmSchedulerBridge.instance
        .listScheduledAlarms();
    for (final a in scheduled) {
      await NativeAlarmSchedulerBridge.instance.cancelEventAlarm(a.eventId);
    }
    CalendarBloc.resetAutoSyncCooldownForTest();
  });

  group('M07.01 — Calendar Time Model, All-Day vs Timed, Leap Year & DST', () {
    test(
      'Separates all-day exclusive dates from timed UTC/IANA instants & rejects end < start',
      () async {
        // 1. All-day multi-day range (inclusive 2026-04-02..2026-04-03 => exclusive 2026-04-04)
        final multiDayRes = CalendarTemporalValidator.validateAndNormalize(
          startsAt: DateTime(2026, 4, 2, 0, 0),
          endsAt: DateTime(2026, 4, 3, 23, 59),
          isAllDay: true,
        );
        expect(multiDayRes, isA<Success<CalendarNormalizedSpan>>());
        final multiSpan =
            (multiDayRes as Success<CalendarNormalizedSpan>).value;
        expect(multiSpan.allDayStartDate, const CalendarDateOnly(2026, 4, 2));
        expect(
          multiSpan.allDayEndDateExclusive,
          const CalendarDateOnly(2026, 4, 4),
        );
        expect(multiSpan.allDaySpanDays, 2);

        // 2. Inverted all-day range (exclusive <= start) fails closed
        final badAllDay = CalendarTemporalValidator.validateAndNormalize(
          startsAt: DateTime(2026, 4, 5),
          endsAt: DateTime(2026, 4, 5),
          isAllDay: true,
          explicitAllDayStartDate: const CalendarDateOnly(2026, 4, 5),
          explicitAllDayEndDateExclusive: const CalendarDateOnly(2026, 4, 5),
        );
        expect(badAllDay, isA<Err<CalendarNormalizedSpan>>());

        // 3. Timed end < start & invalid IANA timezone fail closed
        final invertedTimed = CalendarTemporalValidator.validateAndNormalize(
          startsAt: DateTime.utc(2026, 5, 1, 10, 0),
          endsAt: DateTime.utc(2026, 5, 1, 9, 59),
          isAllDay: false,
        );
        expect(invertedTimed, isA<Err<CalendarNormalizedSpan>>());

        final badTz = CalendarTemporalValidator.validateAndNormalize(
          startsAt: DateTime.utc(2026, 5, 1, 10, 0),
          endsAt: DateTime.utc(2026, 5, 1, 11, 0),
          isAllDay: false,
          timeZone: 'Invalid/Zone With Spaces',
        );
        expect(badTz, isA<Err<CalendarNormalizedSpan>>());

        // 4. Overnight timed event (23:30 day D -> 01:30 day D+1) succeeds and marks spansMidnight
        final db = FakeFirebaseFirestore();
        final repo = CalendarRepositoryImpl(CalendarRemoteDataSource(db));
        final overnightRes = await repo.createEvent(
          userId: 'u_m0701',
          userName: 'An',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Trực ca đêm',
          startsAt: DateTime(2026, 6, 10, 23, 30),
          endsAt: DateTime(2026, 6, 11, 1, 30),
          timeZone: 'Asia/Ho_Chi_Minh',
          publishBusySlot: false,
        );
        expect(overnightRes, isA<Success<CalendarEventEntity>>());
        final overnight = (overnightRes as Success<CalendarEventEntity>).value;
        expect(overnight.spansMidnight, isTrue);

        // Fail-closed at repository layer directly if caller bypasses UseCase
        final directErr = await repo.createEvent(
          userId: 'u_m0701',
          userName: 'An',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Lỗi ngược giờ',
          startsAt: DateTime(2026, 6, 10, 14, 0),
          endsAt: DateTime(2026, 6, 10, 13, 0),
          publishBusySlot: false,
        );
        expect(directErr, isA<Err<CalendarEventEntity>>());
      },
    );

    test(
      'Handles Feb 29 leap year, Jan 31 month-end clamping, and US DST wall-clock preservation',
      () {
        // 1. Feb 29 yearly recurrence: 2024-02-29 -> 2025-02-28 -> ... -> 2028-02-29!
        const yearlyRule = CalendarRecurrenceRule(
          frequency: RecurrenceFrequency.yearly,
        );
        final leapOccs = yearlyRule.expandOccurrences(
          firstStart: DateTime.utc(2024, 2, 29, 9, 0),
          windowStart: DateTime.utc(2024, 1, 1),
          windowEnd: DateTime.utc(2028, 12, 31),
          timeZone: 'UTC',
        );
        expect(
          leapOccs.map((d) => '${d.year}-${d.month}-${d.day}').toList(),
          <String>[
            '2024-2-29',
            '2025-2-28',
            '2026-2-28',
            '2027-2-28',
            '2028-2-29',
          ],
        );

        // 2. Jan 31 monthly recurrence: does NOT drift to Mar 2; returns to Mar 31!
        const monthlyRule = CalendarRecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
        );
        final monthEndOccs = monthlyRule.expandOccurrences(
          firstStart: DateTime.utc(2024, 1, 31, 8, 30),
          windowStart: DateTime.utc(2024, 1, 1),
          windowEnd: DateTime.utc(2024, 5, 15),
          timeZone: 'UTC',
        );
        expect(
          monthEndOccs.map((d) => '${d.year}-${d.month}-${d.day}').toList(),
          <String>['2024-1-31', '2024-2-29', '2024-3-31', '2024-4-30'],
        );

        // 3. America/New_York spring forward DST on 2026-03-08 (UTC-5 -> UTC-4):
        // 09:00 New York on 2026-03-07 is 14:00Z; on 2026-03-08 is 13:00Z!
        const dailyRule = CalendarRecurrenceRule(
          frequency: RecurrenceFrequency.daily,
        );
        final dstStart = CalendarTimezoneEngine.utcInstantFromWallClock(
          ianaTimeZone: 'America/New_York',
          year: 2026,
          month: 3,
          day: 7,
          hour: 9,
          minute: 0,
        );
        expect(dstStart.hour, 14);
        final dstOccs = dailyRule.expandOccurrences(
          firstStart: dstStart,
          windowStart: DateTime.utc(2026, 3, 7),
          windowEnd: DateTime.utc(2026, 3, 9, 23, 59),
          timeZone: 'America/New_York',
        );
        expect(dstOccs.length, 3);
        expect(dstOccs[0].toUtc().hour, 14); // EST (UTC-5) -> 09:00 local
        expect(dstOccs[1].toUtc().hour, 13); // EDT (UTC-4) -> 09:00 local!
        expect(dstOccs[2].toUtc().hour, 13); // EDT (UTC-4) -> 09:00 local!

        // DailyPlannerTimeblockEngine also preserves wall-clock hour across DST
        final masterSlot = TimeBlockSlot(
          id: 'tb_ny',
          title: 'Daily Standup',
          startsAt: dstStart,
          endsAt: dstStart.add(const Duration(minutes: 30)),
          ownerUserId: 'u_ny',
          timeZoneId: 'America/New_York',
        );
        final expandedBlocks =
            DailyPlannerTimeblockEngine.expandRecurringWithExceptions(
              master: masterSlot,
              intervalDays: 1,
              maxOccurrences: 3,
            );
        expect(expandedBlocks[0].startsAt.toUtc().hour, 14);
        expect(expandedBlocks[1].startsAt.toUtc().hour, 13);
      },
    );
  });

  group('M07.02 — OAuth Scope Minimization, Token Redaction & Reconnect', () {
    test(
      'GoogleCalendarApiDataSource minimizes scopes, isolates tokens per UID, redacts secrets from toString/errors/backups & supports disconnect/reconnect',
      () async {
        expect(GoogleCalendarApiDataSource.calendarScopes, const <String>[
          'https://www.googleapis.com/auth/calendar.events',
        ]);

        const secretAccess = 'ya29.a0AfB_secret_oauth_access_token_xyz';
        const secretRefresh = '1//0g_secret_refresh_token_abc';

        final db = FakeFirebaseFirestore();
        var deleteCalRequests = 0;
        final mockHttp = MockClient((req) async {
          if (req.method == 'DELETE' &&
              req.url.path.contains('/calendars/gcal_sec')) {
            deleteCalRequests++;
            return http.Response(
              'Unauthorized Bearer $secretAccess refresh_token=$secretRefresh',
              500,
            );
          }
          if (req.method == 'GET' && req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {
                  'id': 'primary',
                  'summary': 'Lịch chính',
                  'primary': true,
                  'timeZone': 'Asia/Ho_Chi_Minh',
                },
              ],
            });
          }
          if (req.method == 'GET' && req.url.path.contains('/events')) {
            return _jsonUtf8({'items': [], 'nextSyncToken': 'tok_reconn_1'});
          }
          return _jsonUtf8({});
        });

        final api = GoogleCalendarApiDataSource(httpClient: mockHttp);
        api.cacheManualAccessToken(secretAccess, ownerId: 'user_A');

        // toString() never reveals raw token
        expect(api.toString(), isNot(contains(secretAccess)));
        expect(api.hasAuthorizedToken, isTrue);

        // Switching userId invalidates cached token instead of leaking across users
        await expectLater(
          () => api.acquireAccessToken(interactive: false, ownerId: 'user_B'),
          throwsA(isA<AppException>()),
        );
        expect(api.hasAuthorizedToken, isFalse);

        // Redactor scrubs all token patterns
        final scrubbed = GoogleCalendarApiDataSource.redactSensitiveTokens(
          'Auth failed Bearer $secretAccess access_token=$secretAccess refresh_token=$secretRefresh ya29.other 1//other',
        );
        expect(scrubbed, isNot(contains(secretAccess)));
        expect(scrubbed, isNot(contains(secretRefresh)));
        expect(scrubbed, isNot(contains('ya29.')));
        expect(scrubbed, isNot(contains('1//')));

        // Inject failing API whose error contains OAuth tokens -> verify Firestore & Backup payload are sanitized!
        final leakyMockHttp = MockClient(
          (req) async => http.Response('err', 502),
        );
        final leakyApi = _CustomErrorGoogleApi(
          httpClient: leakyMockHttp,
          errorToThrow: const AppException(
            code: 'GCAL_ERR',
            message:
                'Failed with Bearer $secretAccess refresh_token=$secretRefresh',
          ),
        );
        leakyApi.cacheManualAccessToken(secretAccess, ownerId: 'user_A');

        final remote = CalendarRemoteDataSource(db, googleApi: leakyApi);
        const secCal = ManagedCalendarEntity(
          id: 'cal_sec',
          ownerId: 'user_A',
          summary: 'Lịch phụ',
          source: CalendarProviderSource.googleCalendar,
          googleCalendarId: 'gcal_sec',
        );
        await db
            .collection('users')
            .doc('user_A')
            .collection('calendars')
            .doc(secCal.id)
            .set({
              'id': secCal.id,
              'ownerId': 'user_A',
              'summary': secCal.summary,
              'googleCalendarId': 'gcal_sec',
              'source': 'googleCalendar',
            });

        await expectLater(
          () => remote.deleteCalendar(userId: 'user_A', calendar: secCal),
          throwsA(isA<AppException>()),
        );

        final calSnap = await db
            .collection('users')
            .doc('user_A')
            .collection('calendars')
            .doc(secCal.id)
            .get();
        final storedErr = (calSnap.data()?['lastSyncError'] as String?) ?? '';
        expect(storedErr, isNot(contains(secretAccess)));
        expect(storedErr, isNot(contains(secretRefresh)));

        // Exported user backup collections contain zero OAuth tokens
        final backupCals = await db
            .collection('users')
            .doc('user_A')
            .collection('calendars')
            .get();
        final backupEvents = await db
            .collection('users')
            .doc('user_A')
            .collection('private_events')
            .get();
        final backupSagas = await db
            .collection('users')
            .doc('user_A')
            .collection('calendar_delete_sagas')
            .get();
        final backupJson = jsonEncode({
          'calendars': backupCals.docs.map((d) => d.data().toString()).toList(),
          'private_events': backupEvents.docs
              .map((d) => d.data().toString())
              .toList(),
          'calendar_delete_sagas': backupSagas.docs
              .map((d) => d.data().toString())
              .toList(),
        });
        expect(backupJson, isNot(contains(secretAccess)));
        expect(backupJson, isNot(contains(secretRefresh)));

        // Disconnect clears syncToken & removes local Google copies WITHOUT sending remote DELETE
        final remoteOk = CalendarRemoteDataSource(db, googleApi: api);
        final repoOk = CalendarRepositoryImpl(remoteOk);
        api.cacheManualAccessToken(secretAccess, ownerId: 'user_A');
        await db
            .collection('users')
            .doc('user_A')
            .collection('private_events')
            .doc('gcal_ev_pulled')
            .set({
              'id': 'gcal_ev_pulled',
              'ownerId': 'user_A',
              'calendarId': secCal.id,
              'title': 'Synced Google Event',
              'googleEventId': 'remote_1',
              'googleCalendarId': 'gcal_sec',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 7, 1, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 7, 1, 10)),
            });

        final beforeDeleteCount = deleteCalRequests;
        final discRes = await repoOk.disconnectGoogleCalendar(
          userId: 'user_A',
          deletePulledLocalEvents: true,
        );
        expect(discRes, isA<Success<void>>());
        expect(deleteCalRequests, beforeDeleteCount);
        expect(api.hasAuthorizedToken, isFalse);

        // Reconnect works cleanly with fresh token
        final reconnRes = await repoOk.reconnectGoogleCalendar(
          userId: 'user_A',
          userName: 'An',
          manualAccessTokenOverride: 'ya29.fresh_reconnected_tok',
        );
        expect(reconnRes, isA<Success<GoogleCalendarSyncReport>>());
        expect(api.hasAuthorizedToken, isTrue);
      },
    );
  });

  group('M07.03 — Two-Way Sync Pagination, 410 Gone, ETag Conflicts & Dedup', () {
    test(
      'Handles paginated calendarList/events, 410 Gone & 400 fallback resync, deterministic ETag/updatedAt conflicts, all-day roundtrip & device dedup',
      () async {
        final db = FakeFirebaseFirestore();
        var phase = 'initial_410';

        final mockHttp = MockClient((req) async {
          final uri = req.url;
          if (req.method == 'GET' && uri.path.endsWith('/calendarList')) {
            final pt = uri.queryParameters['pageToken'];
            if (pt == null) {
              return _jsonUtf8({
                'items': [
                  {
                    'id': 'primary',
                    'summary': 'Chính',
                    'primary': true,
                    'timeZone': 'Asia/Ho_Chi_Minh',
                  },
                ],
                'nextPageToken': 'cal_page_2',
              });
            }
            return _jsonUtf8({
              'items': [
                {
                  'id': 'work@group.calendar.google.com',
                  'summary': 'Công việc',
                  'primary': false,
                  'timeZone': 'Asia/Ho_Chi_Minh',
                },
              ],
            });
          }

          if (req.method == 'PATCH') {
            return _jsonUtf8({
              'id': 'ev_conflict_local',
              'etag': '"etag_v3_pushed"',
            });
          }

          if (req.method == 'GET' && uri.path.contains('/events')) {
            if (uri.path.contains('work%40')) {
              return _jsonUtf8({'items': [], 'nextSyncToken': 'sync_work_1'});
            }
            if (phase == 'initial_410') {
              if (uri.queryParameters['syncToken'] == 'expired_tok_1') {
                return http.Response('Gone', 410);
              }
              final pt = uri.queryParameters['pageToken'];
              if (pt == null) {
                return _jsonUtf8({
                  'items': [
                    {
                      'id': 'g_shared_dev',
                      'status': 'confirmed',
                      'etag': '"e_dev"',
                      'summary': 'Sự kiện có trên máy',
                      'start': {
                        'dateTime': '2026-08-01T08:00:00Z',
                        'timeZone': 'Asia/Ho_Chi_Minh',
                      },
                      'end': {
                        'dateTime': '2026-08-01T09:00:00Z',
                        'timeZone': 'Asia/Ho_Chi_Minh',
                      },
                      'updated': '2026-07-01T10:00:00Z',
                    },
                  ],
                  'nextPageToken': 'ev_p2',
                });
              }
              return _jsonUtf8({
                'items': [
                  {
                    'id': 'g_allday_2d',
                    'status': 'confirmed',
                    'etag': '"e_ad2"',
                    'summary': 'Nghỉ lễ 2 ngày',
                    'start': {'date': '2026-09-02'},
                    'end': {'date': '2026-09-04'},
                    'updated': '2026-07-01T10:00:00Z',
                  },
                  {
                    'id': 'g_remote_newer',
                    'status': 'confirmed',
                    'etag': '"etag_remote_new"',
                    'summary': 'Tiêu đề từ Google mới hơn',
                    'start': {'dateTime': '2026-08-02T10:00:00Z'},
                    'end': {'dateTime': '2026-08-02T11:00:00Z'},
                    'updated': '2026-08-02T09:00:00Z',
                  },
                  {
                    'id': 'g_local_newer',
                    'status': 'confirmed',
                    'etag': '"etag_remote_old"',
                    'summary': 'Tiêu đề Google cũ hơn',
                    'start': {'dateTime': '2026-08-03T10:00:00Z'},
                    'end': {'dateTime': '2026-08-03T11:00:00Z'},
                    'updated': '2026-08-01T08:00:00Z',
                  },
                ],
                'nextSyncToken': 'sync_fresh_2',
              });
            } else if (phase == 'bad_400_no_token') {
              if (uri.queryParameters['syncToken'] == 'sync_fresh_2') {
                return http.Response('Invalid syncToken', 400);
              }
              // Returns NO nextSyncToken on resync -> stale token MUST be cleared!
              return _jsonUtf8({'items': []});
            }
          }
          return _jsonUtf8({});
        });

        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_sync',
        );
        final remote = CalendarRemoteDataSource(db, googleApi: api);
        final repo = CalendarRepositoryImpl(remote);

        // Seed expired syncToken + local Device-Calendar copy + 2 conflict scenarios
        await db
            .collection('users')
            .doc('u_sync')
            .collection('calendars')
            .doc('primary')
            .set({
              'id': 'primary',
              'ownerId': 'u_sync',
              'summary': 'Chính',
              'isPrimary': true,
              'isSelected': true,
              'source': 'googleCalendar',
              'googleCalendarId': 'primary',
              'googleSyncToken': 'expired_tok_1',
            });

        // Pre-existing device calendar copy of `g_shared_dev` with googleCalendarId == null
        await db
            .collection('users')
            .doc('u_sync')
            .collection('private_events')
            .doc('devcal_1001')
            .set({
              'id': 'devcal_1001',
              'calendarId': 'primary',
              'ownerId': 'u_sync',
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Sự kiện có trên máy',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 1, 8)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 1, 9)),
              'googleEventId': 'g_shared_dev',
              'deviceEventId': 1001,
              'syncStatus': 'synced',
            });

        // Dirty local event OLDER than remote update -> remote wins
        await db
            .collection('users')
            .doc('u_sync')
            .collection('private_events')
            .doc('ev_conflict_remote')
            .set({
              'id': 'ev_conflict_remote',
              'calendarId': 'primary',
              'ownerId': 'u_sync',
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Bản local cũ',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 2, 10)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 2, 11)),
              'googleEventId': 'g_remote_newer',
              'googleCalendarId': 'primary',
              'googleEtag': '"etag_v1"',
              'syncStatus': 'pendingUpload',
              'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 8, 1, 9)),
            });

        // Dirty local event NEWER than remote -> local wins and PATCHes remote!
        await db
            .collection('users')
            .doc('u_sync')
            .collection('private_events')
            .doc('ev_conflict_local')
            .set({
              'id': 'ev_conflict_local',
              'calendarId': 'primary',
              'ownerId': 'u_sync',
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Bản local mới hơn',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 3, 10)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 8, 3, 11)),
              'googleEventId': 'g_local_newer',
              'googleCalendarId': 'primary',
              'googleEtag': '"etag_v1"',
              'syncStatus': 'pendingUpload',
              'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 8, 3, 12)),
            });

        // Wait: step 1 creates `ev_conflict_local` as pendingUpload -> pre-push phase pushes it,
        // so simulate conflict directly on CalendarSyncConflictResolver AND pull phase:
        final r1 = CalendarSyncConflictResolver.resolve(
          local: CalendarEventEntity(
            id: 'x1',
            ownerId: 'u_sync',
            ownerName: 'An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Local Old',
            startsAt: DateTime.utc(2026, 8, 2, 10),
            endsAt: DateTime.utc(2026, 8, 2, 11),
            googleEtag: '"etag_v1"',
            syncStatus: CalendarSyncStatus.pendingUpload,
            updatedAt: DateTime.utc(2026, 8, 1, 9),
          ),
          remoteEtag: '"etag_remote_new"',
          remoteUpdatedAtUtc: DateTime.utc(2026, 8, 2, 9),
          remoteDeleted: false,
        );
        expect(r1.action, CalendarConflictAction.acceptRemoteConflictResolved);

        final r2 = CalendarSyncConflictResolver.resolve(
          local: CalendarEventEntity(
            id: 'x2',
            ownerId: 'u_sync',
            ownerName: 'An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Local New',
            startsAt: DateTime.utc(2026, 8, 3, 10),
            endsAt: DateTime.utc(2026, 8, 3, 11),
            googleEtag: '"etag_v1"',
            syncStatus: CalendarSyncStatus.pendingUpload,
            updatedAt: DateTime.utc(2026, 8, 3, 12),
          ),
          remoteEtag: '"etag_remote_old"',
          remoteUpdatedAtUtc: DateTime.utc(2026, 8, 1, 8),
          remoteDeleted: false,
        );
        expect(
          r2.action,
          CalendarConflictAction.keepLocalUploadConflictResolved,
        );

        final syncRes = await repo.syncWithGoogleCalendar(
          userId: 'u_sync',
          userName: 'An',
        );
        expect(syncRes, isA<Success<GoogleCalendarSyncReport>>());
        final report = (syncRes as Success<GoogleCalendarSyncReport>).value;
        expect(report.calendarsSynced, 2); // Both pages of calendarList
        expect(
          report.usedIncrementalSyncToken,
          isFalse,
        ); // 410 recovered via full resync!

        // Verify device-vs-google dedup: only 1 doc for g_shared_dev!
        final allEvents = await db
            .collection('users')
            .doc('u_sync')
            .collection('private_events')
            .get();
        final sharedMatches = allEvents.docs
            .where((d) => d.data()['googleEventId'] == 'g_shared_dev')
            .toList();
        expect(sharedMatches.length, 1);
        expect(sharedMatches.single.id, 'devcal_1001');

        // Verify 2-day all-day preserved exclusive dates 2026-09-02..2026-09-04
        final allDayDoc = allEvents.docs.firstWhere(
          (d) => d.data()['googleEventId'] == 'g_allday_2d',
        );
        expect(allDayDoc.data()['allDayStartDate'], '2026-09-02');
        expect(allDayDoc.data()['allDayEndDateExclusive'], '2026-09-04');

        // Verify `410 Gone` saved fresh syncToken `sync_fresh_2`
        final primaryCalSnap = await db
            .collection('users')
            .doc('u_sync')
            .collection('calendars')
            .doc('primary')
            .get();
        expect(primaryCalSnap.data()?['googleSyncToken'], 'sync_fresh_2');

        // Phase 2: `400` invalid syncToken + null nextSyncToken clears expired token!
        phase = 'bad_400_no_token';
        final deltaRes = await api.listEventsDelta(
          accessToken: 'tok_sync',
          googleCalendarId: 'primary',
          syncToken: 'sync_fresh_2',
        );
        expect(deltaRes.usedIncrementalSyncToken, isFalse);

        final syncRes2 = await repo.syncWithGoogleCalendar(
          userId: 'u_sync',
          userName: 'An',
        );
        expect(syncRes2, isA<Success<GoogleCalendarSyncReport>>());
        final primaryAfter400 = await db
            .collection('users')
            .doc('u_sync')
            .collection('calendars')
            .doc('primary')
            .get();
        expect(primaryAfter400.data()?['googleSyncToken'], isNull);
      },
    );

    test(
      'Chunked Google pull commits 550+ remote events in <= 400-write Firestore batches',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final spyDb = _SpyFirestore(fakeDb);
        final items = List.generate(
          550,
          (i) => {
            'id': 'bulk_ev_$i',
            'status': 'confirmed',
            'etag': '"et_$i"',
            'summary': 'Sự kiện $i',
            'start': {'dateTime': '2026-10-01T08:00:00Z'},
            'end': {'dateTime': '2026-10-01T09:00:00Z'},
            'updated': '2026-09-01T00:00:00Z',
          },
        );
        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {'id': 'primary', 'summary': 'Chính', 'primary': true},
              ],
            });
          }
          return _jsonUtf8({'items': items, 'nextSyncToken': 'bulk_tok_1'});
        });
        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_bulk',
        );
        final repo = CalendarRepositoryImpl(
          CalendarRemoteDataSource(spyDb, googleApi: api),
        );
        final res = await repo.syncWithGoogleCalendar(
          userId: 'u_bulk',
          userName: 'An',
        );
        expect(res, isA<Success<GoogleCalendarSyncReport>>());
        expect(spyDb.committedBatchSizes.every((s) => s <= 400), isTrue);
        expect(
          spyDb.committedBatchSizes.fold<int>(0, (a, b) => a + b),
          greaterThan(550),
        );
      },
    );
  });

  group('M07.04 — Delete Saga, 550+ Chunked Batch, 404/410 & Partial Retry', () {
    test(
      '550+ event delete saga handles 404/410 idempotently, reports exact partial failure, and retries safely to completion',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        // Attempt 1 = chunk 1 (400 ops) succeeds; Attempt 2 = chunk 2 (151 ops) fails!
        final spyDb = _SpyFirestore(fakeDb, failOnCommitAttempt: 2);

        final mockHttp = MockClient((req) async {
          if (req.method == 'DELETE') {
            // Simulate remote Google calendar already returning 404 Not Found
            return http.Response('Not Found', 404);
          }
          return http.Response('{}', 200);
        });
        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_del',
        );

        const cal = ManagedCalendarEntity(
          id: 'cal_saga_550',
          ownerId: 'u_saga',
          summary: 'Lịch 550 sự kiện',
          source: CalendarProviderSource.googleCalendar,
          googleCalendarId: 'gcal_saga@group.calendar.google.com',
        );
        await fakeDb
            .collection('users')
            .doc('u_saga')
            .collection('calendars')
            .doc(cal.id)
            .set({
              'id': cal.id,
              'ownerId': 'u_saga',
              'summary': cal.summary,
              'googleCalendarId': cal.googleCalendarId,
            });
        for (var i = 0; i < 550; i++) {
          await fakeDb
              .collection('users')
              .doc('u_saga')
              .collection('private_events')
              .doc('ev_$i')
              .set({
                'id': 'ev_$i',
                'ownerId': 'u_saga',
                'calendarId': cal.id,
                'title': 'Sự kiện $i',
              });
        }

        final remote = CalendarRemoteDataSource(spyDb, googleApi: api);
        final repo = CalendarRepositoryImpl(remote);

        // 1. First attempt: chunk 1 (400) deleted, chunk 2 (151) fails mid-batch
        final partialRes = await repo.deleteCalendarWithSaga(
          userId: 'u_saga',
          calendar: cal,
          operationId: 'op_saga_550',
        );
        expect(partialRes, isA<Success<CalendarDeleteSagaReport>>());
        final partial = (partialRes as Success<CalendarDeleteSagaReport>).value;
        expect(partial.operationId, 'op_saga_550');
        expect(partial.isPartialFailure, isTrue);
        expect(partial.remoteCalendarDeleted, isTrue);
        expect(partial.remoteIdempotentNotFoundCount, 1);
        expect(partial.deletedLocalEventIds.length, 400);
        expect(partial.remainingLocalEventIds.length, 150);
        expect(partial.calendarDeletedLocally, isFalse);
        expect(spyDb.committedBatchSizes, [400]);

        // Verify 150 events + calendar doc still exist safely
        final midEvents = await fakeDb
            .collection('users')
            .doc('u_saga')
            .collection('private_events')
            .get();
        expect(midEvents.docs.length, 150);

        // 2. Retry pending sagas safely without failing commit
        spyDb.failOnCommitAttempt = null;
        final retryRes = await repo.retryPendingDeleteSagas(userId: 'u_saga');
        expect(retryRes, isA<Success<List<CalendarDeleteSagaReport>>>());
        final retried =
            (retryRes as Success<List<CalendarDeleteSagaReport>>).value;
        expect(retried, isNotEmpty);
        expect(retried.last.isCompletedCleanly, isTrue);
        expect(retried.last.deletedLocalEventIds.length, 150);
        expect(retried.last.remainingLocalEventIds, isEmpty);
        expect(retried.last.calendarDeletedLocally, isTrue);

        final afterEvents = await fakeDb
            .collection('users')
            .doc('u_saga')
            .collection('private_events')
            .get();
        expect(afterEvents.docs, isEmpty);
        final calAfter = await fakeDb
            .collection('users')
            .doc('u_saga')
            .collection('calendars')
            .doc(cal.id)
            .get();
        expect(calAfter.exists, isFalse);
      },
    );

    test(
      'deleteEventsWithSaga handles remote 404/410 idempotently and tracks failed remote IDs safely',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/g_404')) return http.Response('404', 404);
          if (req.url.path.endsWith('/g_410')) return http.Response('410', 410);
          return http.Response('Server Error', 503);
        });
        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_ev_del',
        );
        final remote = CalendarRemoteDataSource(fakeDb, googleApi: api);

        final events = [
          CalendarEventEntity(
            id: 'e1',
            ownerId: 'u1',
            ownerName: 'An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Gone 404',
            startsAt: DateTime(2026, 8, 1, 9),
            endsAt: DateTime(2026, 8, 1, 10),
            googleCalendarId: 'primary',
            googleEventId: 'g_404',
          ),
          CalendarEventEntity(
            id: 'e2',
            ownerId: 'u1',
            ownerName: 'An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Gone 410',
            startsAt: DateTime(2026, 8, 2, 9),
            endsAt: DateTime(2026, 8, 2, 10),
            googleCalendarId: 'primary',
            googleEventId: 'g_410',
          ),
          CalendarEventEntity(
            id: 'e3',
            ownerId: 'u1',
            ownerName: 'An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Remote Fail 503',
            startsAt: DateTime(2026, 8, 3, 9),
            endsAt: DateTime(2026, 8, 3, 10),
            googleCalendarId: 'primary',
            googleEventId: 'g_503',
          ),
        ];
        for (final e in events) {
          await fakeDb
              .collection('users')
              .doc('u1')
              .collection('private_events')
              .doc(e.id)
              .set({
                'id': e.id,
                'ownerId': 'u1',
                'title': e.title,
                'googleEventId': e.googleEventId,
                'googleCalendarId': 'primary',
              });
        }

        final report = await remote.deleteEventsWithSaga(
          userId: 'u1',
          events: events,
          operationId: 'ev_saga_1',
        );
        expect(report.deletedRemoteEventIds, containsAll(['e1', 'e2']));
        expect(report.failedRemoteEventIds, ['e3']);
        expect(report.remoteIdempotentNotFoundCount, 2);
        expect(report.deletedLocalEventIds, ['e1', 'e2']);
        expect(report.remainingLocalEventIds, ['e3']);
        expect(report.isPartialFailure, isTrue);
        expect(
          (await fakeDb
                  .collection('users')
                  .doc('u1')
                  .collection('private_events')
                  .doc('e3')
                  .get())
              .exists,
          isTrue,
        );
      },
    );
  });

  group(
    'M07.05 & M07.07 — UID-Scoped Alarm Dedup, Exact Fallback & Planning UX',
    () {
      test(
        'CalendarAlarmId scopes deterministically by UID/event/occurrence/kind, CalendarBloc cancels stale reminders & handles inexact alarm fallback',
        () async {
          final t1 = DateTime.utc(2027, 1, 10, 9, 0);
          final t2 = DateTime.utc(2027, 1, 17, 9, 0);

          final aU1 = CalendarAlarmId.forEvent(
            uid: 'user_1',
            eventId: 'ev_weekly',
            occurrenceStart: t1,
          );
          final aU2 = CalendarAlarmId.forEvent(
            uid: 'user_2',
            eventId: 'ev_weekly',
            occurrenceStart: t1,
          );
          final aOcc2 = CalendarAlarmId.forEvent(
            uid: 'user_1',
            eventId: 'ev_weekly',
            occurrenceStart: t2,
          );
          final aKindSnooze = CalendarAlarmId.forEvent(
            uid: 'user_1',
            eventId: 'ev_weekly',
            occurrenceStart: t1,
            kind: CalendarReminderKind.snooze,
          );

          expect(aU1, isNot(equals(aU2)));
          expect(aU1, isNot(equals(aOcc2)));
          expect(aU1, isNot(equals(aKindSnooze)));
          expect(aU1.length, lessThanOrEqualTo(128));

          // Simulate Android platform channel returning exactScheduled == false
          const channel = MethodChannel('vn.lifeos.app/alarm_scheduler');
          final mockChannelStore = <String, Map<String, dynamic>>{};
          NativeAlarmSchedulerBridge.instance
              .setDebugForceAndroidPlatformForTest(true);
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'scheduleAlarm') {
                  final args = Map<String, dynamic>.from(call.arguments as Map);
                  final stored = <String, dynamic>{
                    'eventId': args['eventId'],
                    'title': args['title'],
                    'subtitle': args['subtitle'],
                    'triggerAtEpochMs': args['triggerAtEpochMs'],
                    'minutesBefore': args['minutesBefore'],
                    'fullScreen': args['fullScreen'],
                    'exactScheduled': false,
                  };
                  mockChannelStore[args['eventId'] as String] = stored;
                  return stored;
                }
                if (call.method == 'cancelAlarm') {
                  final args = Map<String, dynamic>.from(call.arguments as Map);
                  mockChannelStore.remove(args['eventId'] as String?);
                  return true;
                }
                if (call.method == 'listScheduledAlarms') {
                  return mockChannelStore.values.toList();
                }
                if (call.method == 'getScheduledAlarm') {
                  final args = Map<String, dynamic>.from(call.arguments as Map);
                  return mockChannelStore[args['eventId'] as String?];
                }
                return true;
              });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null);
          });

          final db = FakeFirebaseFirestore();
          final repo = CalendarRepositoryImpl(CalendarRemoteDataSource(db));
          final bloc = CalendarBloc(
            repository: repo,
            createEvent: CreateCalendarEventUseCase(repo),
          );
          addTearDown(bloc.close);

          final futureStart = DateTime.now().add(const Duration(hours: 4));
          bloc.add(
            CalendarEventCreated(
              CreateCalendarEventParams(
                userId: 'u_alarm',
                userName: 'An',
                visibility: CalendarEventVisibility.privateEvent,
                title: 'Họp đầu tuần',
                startsAt: futureStart,
                endsAt: futureStart.add(const Duration(hours: 1)),
                reminderMinutesBefore: 15,
              ),
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));

          expect(bloc.state.alarmDegradedToInexact, isTrue);
          final alarms = await NativeAlarmSchedulerBridge.instance
              .listScheduledAlarms();
          expect(alarms.length, 1);
          expect(alarms.single.exactScheduled, isFalse);
          expect(alarms.single.eventId, startsWith('calrm_u_alarm_'));

          // Deleting event cancels UID-scoped OS alarm cleanly
          final savedEv =
              (await db
                      .collection('users')
                      .doc('u_alarm')
                      .collection('private_events')
                      .get())
                  .docs
                  .single;
          bloc.add(
            CalendarEventDeleted(
              userId: 'u_alarm',
              visibility: CalendarEventVisibility.privateEvent,
              eventId: savedEv.id,
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
          expect(
            await NativeAlarmSchedulerBridge.instance.listScheduledAlarms(),
            isEmpty,
          );
        },
      );

      testWidgets(
        'PlanningPage renders conflict pill for overlapping timed events, excludes midnight-ending previous event & searches accented/unaccented Vietnamese',
        (tester) async {
          final db = FakeFirebaseFirestore();
          final calRepo = CalendarRepositoryImpl(CalendarRemoteDataSource(db));
          final taskRepo = TaskRepositoryImpl(TaskRemoteDataSource(db));
          final authBloc = _MockAuthBloc();
          final famBloc = _MockFamilyBloc();

          final testUser = UserEntity(
            id: 'u_plan',
            email: 'an@lifeos.vn',
            fullName: 'Nguyễn An',
            timezone: 'Asia/Ho_Chi_Minh',
            onboardingCompleted: true,
            availabilityOptIn: false,
            createdAt: DateTime(2026, 1, 1),
          );
          when(() => authBloc.state).thenReturn(
            AuthState(
              status: AuthStatus.authenticated,
              sessionPhase: AuthSessionPhase.authenticated,
              user: testUser,
            ),
          );
          when(
            () => authBloc.stream,
          ).thenAnswer((_) => const Stream<AuthState>.empty());
          when(() => famBloc.state).thenReturn(const FamilyState());
          when(
            () => famBloc.stream,
          ).thenAnswer((_) => const Stream<FamilyState>.empty());

          final now = DateTime.now();
          final today9 = DateTime(now.year, now.month, now.day, 9, 0);
          final yesterday22 = DateTime(now.year, now.month, now.day - 1, 22, 0);
          final todayMidnight = DateTime(now.year, now.month, now.day, 0, 0);

          await calRepo.createEvent(
            userId: 'u_plan',
            userName: 'Nguyễn An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Sự kiện hôm qua kết lúc 0h',
            startsAt: yesterday22,
            endsAt: todayMidnight,
            publishBusySlot: false,
          );
          await calRepo.createEvent(
            userId: 'u_plan',
            userName: 'Nguyễn An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Họp kế hoạch quý',
            startsAt: today9,
            endsAt: today9.add(const Duration(minutes: 60)),
            publishBusySlot: false,
          );
          await calRepo.createEvent(
            userId: 'u_plan',
            userName: 'Nguyễn An',
            visibility: CalendarEventVisibility.privateEvent,
            title: 'Phỏng vấn ứng viên',
            startsAt: today9.add(const Duration(minutes: 30)),
            endsAt: today9.add(const Duration(minutes: 90)),
            publishBusySlot: false,
          );

          tester.view.physicalSize = const Size(800, 1400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final calBloc = CalendarBloc(
            repository: calRepo,
            createEvent: CreateCalendarEventUseCase(calRepo),
          )..add(const CalendarWatchStarted(userId: 'u_plan'));
          final taskBloc = TaskBloc(
            repository: taskRepo,
            createTask: CreateTaskUseCase(taskRepo),
            respondToTask: RespondToTaskUseCase(taskRepo),
          )..add(const TasksWatchStarted(userId: 'u_plan'));

          try {
            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.light(),
                builder: (_, child) => LifeOsTopToastHost(child: child!),
                home: MultiBlocProvider(
                  providers: [
                    BlocProvider<AuthBloc>.value(value: authBloc),
                    BlocProvider<FamilyBloc>.value(value: famBloc),
                    BlocProvider<CalendarBloc>.value(value: calBloc),
                    BlocProvider<TaskBloc>.value(value: taskBloc),
                  ],
                  child: const PlanningPage(initialViewMode: 'day'),
                ),
              ),
            );
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await tester.pump();
            await tester.pumpAndSettle();

            // Exclusive-midnight yesterday event does NOT bleed onto today!
            expect(find.text('Sự kiện hôm qua kết lúc 0h'), findsNothing);
            // Overlapping timed events show conflict pills & planner banner!
            expect(find.text('Họp kế hoạch quý'), findsOneWidget);
            expect(find.text('Phỏng vấn ứng viên'), findsOneWidget);
            expect(find.textContaining('Trùng 30p'), findsAtLeastNWidgets(1));

            // Vietnamese accent-insensitive search on PlanningPage
            await tester.tap(
              find.byKey(const Key('toggle_calendar_search_chip')),
            );
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const Key('calendar_search_field')),
              'hop ke hoach',
            );
            await tester.pumpAndSettle();
            expect(find.text('Họp kế hoạch quý'), findsOneWidget);
            expect(find.text('Phỏng vấn ứng viên'), findsNothing);
          } finally {
            unawaited(calBloc.close());
            unawaited(taskBloc.close());
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        },
      );
    },
  );

  group(
    'M08.01–M08.05 — Tasks Validation, State Machine, RBAC, Reminders & Board UX',
    () {
      test(
        'M08.01: Validates scope/assignee/title/dueAt and deduplicates double-submit via operationId',
        () async {
          final db = FakeFirebaseFirestore();
          final repo = TaskRepositoryImpl(TaskRemoteDataSource(db));
          final createUc = CreateTaskUseCase(repo);

          // Private task cannot specify familyId or another assignee
          final badPrivFam = await createUc(
            const CreateTaskParams(
              createdBy: 'u1',
              creatorName: 'An',
              familyId: 'fam1',
              assigneeId: 'u1',
              assigneeName: 'An',
              title: 'Việc riêng tư',
              scope: TaskScope.privateTask,
            ),
          );
          expect(badPrivFam, isA<Err<TaskEntity>>());

          final badPrivAssignee = await createUc(
            const CreateTaskParams(
              createdBy: 'u1',
              creatorName: 'An',
              assigneeId: 'u2',
              assigneeName: 'Bình',
              title: 'Việc riêng tư giao người khác',
              scope: TaskScope.privateTask,
            ),
          );
          expect(badPrivAssignee, isA<Err<TaskEntity>>());

          final badSharedNoFam = await createUc(
            const CreateTaskParams(
              createdBy: 'u1',
              creatorName: 'An',
              assigneeId: 'u1',
              assigneeName: 'An',
              title: 'Việc chung thiếu nhóm',
              scope: TaskScope.sharedTask,
            ),
          );
          expect(badSharedNoFam, isA<Err<TaskEntity>>());

          // Double submit with identical operationId produces ONLY ONE doc
          final bloc = TaskBloc(
            repository: repo,
            createTask: createUc,
            respondToTask: RespondToTaskUseCase(repo),
          );
          addTearDown(bloc.close);

          const params = CreateTaskParams(
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u1',
            assigneeName: 'An',
            title: 'Đóng học phí',
            scope: TaskScope.privateTask,
            operationId: 'op_double_tap_1',
          );
          bloc.add(const TaskCreateSubmitted(params));
          bloc.add(const TaskCreateSubmitted(params));
          await Future<void>.delayed(const Duration(milliseconds: 80));

          // Even calling repository directly again with same operationId returns existing doc
          final dupRepoRes = await repo.createTask(
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u1',
            assigneeName: 'An',
            title: 'Đóng học phí',
            priority: TaskPriorityLevel.medium,
            recurrence: TaskRecurrence.none,
            scope: TaskScope.privateTask,
            operationId: 'op_double_tap_1',
          );
          expect(dupRepoRes, isA<Success<TaskEntity>>());

          final personalSnap = await db
              .collection('users')
              .doc('u1')
              .collection('personal_tasks')
              .get();
          expect(personalSnap.docs.length, 1);
        },
      );

      test(
        'M08.02: Pure-Dart TaskStateMachine enforces transitions, sets/clears completedAtUtc & completedByUid on done/reopen & clamps Jan 31 recurrence',
        () async {
          final db = FakeFirebaseFirestore();
          final repo = TaskRepositoryImpl(TaskRemoteDataSource(db));

          final jan31Next2024 = TaskEntity.computeNextOccurrence(
            DateTime.utc(2024, 1, 31, 9, 0),
            TaskRecurrence.monthly,
          );
          expect(jan31Next2024, DateTime.utc(2024, 2, 29, 9, 0));
          final jan31Next2025 = TaskEntity.computeNextOccurrence(
            DateTime.utc(2025, 1, 31, 9, 0),
            TaskRecurrence.monthly,
          );
          expect(jan31Next2025, DateTime.utc(2025, 2, 28, 9, 0));

          final created =
              (await repo.createTask(
                        createdBy: 'u_sm',
                        creatorName: 'An',
                        assigneeId: 'u_sm',
                        assigneeName: 'An',
                        title: 'Dọn dẹp',
                        priority: TaskPriorityLevel.medium,
                        recurrence: TaskRecurrence.none,
                      )
                      as Success<TaskEntity>)
                  .value;

          // accepted -> inProgress -> done
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_sm',
              task: created,
              nextStatus: TaskWorkflowStatus.inProgress,
            ),
            isA<Success<void>>(),
          );
          final inProgTask = created.copyWith(
            status: TaskWorkflowStatus.inProgress,
          );
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_sm',
              task: inProgTask,
              nextStatus: TaskWorkflowStatus.done,
            ),
            isA<Success<void>>(),
          );

          final doneDoc = await db
              .collection('users')
              .doc('u_sm')
              .collection('personal_tasks')
              .doc(created.id)
              .get();
          expect(doneDoc.data()?['status'], 'done');
          expect(doneDoc.data()?['completedAtUtc'], isA<Timestamp>());
          expect(doneDoc.data()?['completedByUid'], 'u_sm');

          // Reopen: done -> accepted clears completedAtUtc & completedByUid!
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_sm',
              task: inProgTask.copyWith(status: TaskWorkflowStatus.done),
              nextStatus: TaskWorkflowStatus.accepted,
            ),
            isA<Success<void>>(),
          );
          final reopenedDoc = await db
              .collection('users')
              .doc('u_sm')
              .collection('personal_tasks')
              .doc(created.id)
              .get();
          expect(reopenedDoc.data()?['status'], 'accepted');
          expect(reopenedDoc.data()?.containsKey('completedAtUtc'), isFalse);
          expect(reopenedDoc.data()?.containsKey('completedByUid'), isFalse);

          // Complete reopened task back to `done`, then verify invalid transitions fail closed!
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_sm',
              task: inProgTask.copyWith(status: TaskWorkflowStatus.accepted),
              nextStatus: TaskWorkflowStatus.done,
            ),
            isA<Success<void>>(),
          );
          final doneDeclineErr = await repo.updateTaskStatus(
            actorUserId: 'u_sm',
            task: inProgTask.copyWith(status: TaskWorkflowStatus.done),
            nextStatus: TaskWorkflowStatus.declined,
          );
          expect(doneDeclineErr, isA<Err<void>>());

          // Declined task is terminal
          final declinedTask = created.copyWith(
            status: TaskWorkflowStatus.declined,
          );
          expect(
            TaskStateMachine.canTransition(
              TaskWorkflowStatus.declined,
              TaskWorkflowStatus.done,
            ),
            isFalse,
          );
          expect(
            TaskStateMachine.canTransition(
              TaskWorkflowStatus.declined,
              TaskWorkflowStatus.inProgress,
            ),
            isFalse,
          );
          expect(
            TaskStateMachine.canTransition(
              TaskWorkflowStatus.proposed,
              TaskWorkflowStatus.done,
            ),
            isFalse,
          );
          await db
              .collection('users')
              .doc('u_sm')
              .collection('personal_tasks')
              .doc(created.id)
              .update({'status': 'declined'});
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_sm',
              task: declinedTask,
              nextStatus: TaskWorkflowStatus.done,
            ),
            isA<Err<void>>(),
          );
        },
      );

      test(
        'M08.03 & M08.04: Enforces private isolation, blocks revoked member, reassigns safely on leave & manages single reminder + calendar unlink on complete/delete',
        () async {
          final db = FakeFirebaseFirestore();
          final repo = TaskRepositoryImpl(TaskRemoteDataSource(db));

          await db.collection('families').doc('fam_rbac').set({
            'id': 'fam_rbac',
            'ownerId': 'u_owner',
            'memberIds': ['u_owner', 'u_member', 'u_revoked'],
            'bannedUserIds': ['u_revoked'],
          });
          await db
              .collection('families')
              .doc('fam_rbac')
              .collection('members')
              .doc('u_owner')
              .set({
                'userId': 'u_owner',
                'fullName': 'Minh',
                'role': 'owner',
                'status': 'active',
              });
          await db
              .collection('families')
              .doc('fam_rbac')
              .collection('members')
              .doc('u_member')
              .set({
                'userId': 'u_member',
                'fullName': 'Lan',
                'role': 'member',
                'status': 'active',
              });
          await db
              .collection('families')
              .doc('fam_rbac')
              .collection('members')
              .doc('u_revoked')
              .set({
                'userId': 'u_revoked',
                'fullName': 'Cựu Thành Viên',
                'role': 'member',
                'status': 'removed',
              });

          // 1. Private task isolation + 1 reminder + 1 linked calendar event
          final futureDue = DateTime.now().add(const Duration(hours: 3));
          final privTask =
              (await repo.createTask(
                        createdBy: 'u_owner',
                        creatorName: 'Minh',
                        assigneeId: 'u_owner',
                        assigneeName: 'Minh',
                        title: 'Hồ sơ thuế cá nhân',
                        dueAt: futureDue,
                        priority: TaskPriorityLevel.high,
                        recurrence: TaskRecurrence.none,
                        scope: TaskScope.privateTask,
                        linkCalendarEvent: true,
                      )
                      as Success<TaskEntity>)
                  .value;

          expect(privTask.reminderRecordId, isNotNull);
          expect(privTask.linkedCalendarEventId, isNotNull);
          final remsBefore = await db
              .collection('users')
              .doc('u_owner')
              .collection('task_reminders')
              .get();
          expect(remsBefore.docs.length, 1);
          final calBefore = await db
              .collection('users')
              .doc('u_owner')
              .collection('private_events')
              .doc(privTask.linkedCalendarEventId!)
              .get();
          expect(calBefore.exists, isTrue);

          // Other user cannot read or mutate owner's private task
          final readAuth = TaskAccessPolicy.authorizeRead(
            actorUserId: 'u_member',
            task: privTask,
          );
          expect(readAuth, isA<Err<void>>());
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_member',
              task: privTask,
              nextStatus: TaskWorkflowStatus.done,
            ),
            isA<Err<void>>(),
          );
          expect(
            await repo.deleteTask(actorUserId: 'u_member', task: privTask),
            isA<Err<void>>(),
          );

          // Completing task auto-removes reminder record & linked calendar event!
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_owner',
              task: privTask,
              nextStatus: TaskWorkflowStatus.done,
            ),
            isA<Success<void>>(),
          );
          expect(
            (await db
                    .collection('users')
                    .doc('u_owner')
                    .collection('task_reminders')
                    .get())
                .docs,
            isEmpty,
          );
          expect(
            (await db
                    .collection('users')
                    .doc('u_owner')
                    .collection('private_events')
                    .doc(privTask.linkedCalendarEventId!)
                    .get())
                .exists,
            isFalse,
          );

          // 2. Shared task creation with delete cleanup & revoked member block
          final sharedTask =
              (await repo.createTask(
                        createdBy: 'u_owner',
                        creatorName: 'Minh',
                        familyId: 'fam_rbac',
                        assigneeId: 'u_member',
                        assigneeName: 'Lan',
                        title: 'Đóng tiền điện nhóm',
                        dueAt: futureDue,
                        priority: TaskPriorityLevel.high,
                        recurrence: TaskRecurrence.none,
                        scope: TaskScope.sharedTask,
                        linkCalendarEvent: true,
                      )
                      as Success<TaskEntity>)
                  .value;

          // Revoked member cannot watch, mutate, or create family tasks
          final revokedStreamItems = await repo
              .watchTasks(userId: 'u_revoked', familyId: 'fam_rbac')
              .first;
          expect(
            (revokedStreamItems as Success<List<TaskEntity>>).value,
            isEmpty,
          );
          expect(
            await repo.updateTaskStatus(
              actorUserId: 'u_revoked',
              task: sharedTask,
              nextStatus: TaskWorkflowStatus.inProgress,
            ),
            isA<Err<void>>(),
          );
          expect(
            await repo.createTask(
              createdBy: 'u_revoked',
              creatorName: 'Cựu Thành Viên',
              familyId: 'fam_rbac',
              assigneeId: 'u_owner',
              assigneeName: 'Minh',
              title: 'Tác vụ trái phép',
              priority: TaskPriorityLevel.low,
              recurrence: TaskRecurrence.none,
            ),
            isA<Err<TaskEntity>>(),
          );

          // Reassign open tasks when `u_member` leaves the family -> safely transfers to active owner `u_owner`!
          await db.collection('families').doc('fam_rbac').update({
            'memberIds': ['u_owner'],
            'bannedUserIds': ['u_revoked', 'u_member'],
          });
          await db
              .collection('families')
              .doc('fam_rbac')
              .collection('members')
              .doc('u_member')
              .update({'status': 'removed'});

          final reassignRes = await repo.reassignTasksForDepartedMember(
            actorUserId: 'u_owner',
            familyId: 'fam_rbac',
            departedUserId: 'u_member',
          );
          expect((reassignRes as Success<int>).value, 1);
          final reassignedDoc = await db
              .collection('families')
              .doc('fam_rbac')
              .collection('tasks')
              .doc(sharedTask.id)
              .get();
          expect(reassignedDoc.data()?['assigneeId'], 'u_owner');

          // Delete removes task, its reminder record, and linked shared calendar event
          expect(
            await repo.deleteTask(
              actorUserId: 'u_owner',
              task: sharedTask.copyWith(assigneeId: 'u_owner'),
            ),
            isA<Success<void>>(),
          );
          expect(
            (await db
                    .collection('families')
                    .doc('fam_rbac')
                    .collection('shared_events')
                    .doc(sharedTask.linkedCalendarEventId!)
                    .get())
                .exists,
            isFalse,
          );
        },
      );

      testWidgets(
        'M08.05: TaskBoardEngine stable urgency sort, reorder persistence, assignee filter & accent-insensitive Vietnamese search in UnifiedTasksBoardView',
        (tester) async {
          final now = DateTime(2026, 11, 20, 14, 0);
          final tOverdue = TaskEntity(
            id: 't_overdue',
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u1',
            assigneeName: 'An',
            title: 'Nộp tiền nước',
            dueAt: DateTime(2026, 11, 20, 9, 0),
            status: TaskWorkflowStatus.accepted,
          );
          final tToday = TaskEntity(
            id: 't_today',
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u2',
            assigneeName: 'Bình',
            title: 'Dọn nhà cuối tuần',
            dueAt: DateTime(2026, 11, 20, 18, 0),
            status: TaskWorkflowStatus.accepted,
          );
          final tUpcoming = TaskEntity(
            id: 't_upcoming',
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u1',
            assigneeName: 'An',
            title: 'Khám sức khỏe',
            dueAt: DateTime(2026, 11, 25, 10, 0),
            status: TaskWorkflowStatus.accepted,
          );

          final sorted = TaskBoardEngine.sortStable([
            tUpcoming,
            tToday,
            tOverdue,
          ], referenceNow: now);
          expect(sorted.map((t) => t.id).toList(), [
            't_overdue',
            't_today',
            't_upcoming',
          ]);

          // Reorder test on two upcoming tasks persists stable custom `displayOrder`
          final tUpcoming2 = tUpcoming.copyWith(title: 'Kiểm tra xe');
          final tUpcomingB = TaskEntity(
            id: 't_upcoming_b',
            createdBy: 'u1',
            creatorName: 'An',
            assigneeId: 'u1',
            assigneeName: 'An',
            title: 'Kiểm tra xe',
            dueAt: DateTime(2026, 11, 26, 10, 0),
            status: TaskWorkflowStatus.accepted,
          );
          expect(tUpcoming2.title, 'Kiểm tra xe');
          final reordered = TaskBoardEngine.reorderWithinList(
            orderedTasks: [tUpcoming, tUpcomingB],
            oldIndex: 1,
            newIndex: 0,
          );
          expect(
            TaskBoardEngine.sortStable(
              reordered,
              referenceNow: now,
            ).map((t) => t.id).toList(),
            ['t_upcoming_b', 't_upcoming'],
          );

          // Pump UnifiedTasksBoardView & verify assignee filter + Vietnamese unaccented search!
          final db = FakeFirebaseFirestore();
          final repo = TaskRepositoryImpl(TaskRemoteDataSource(db));
          for (final t in [tOverdue, tToday, tUpcoming]) {
            await db
                .collection('users')
                .doc('u1')
                .collection('personal_tasks')
                .doc(t.id)
                .set({
                  'id': t.id,
                  'createdBy': 'u1',
                  'creatorName': t.creatorName,
                  'assigneeId': t.assigneeId,
                  'assigneeName': t.assigneeName,
                  'title': t.title,
                  'dueAt': Timestamp.fromDate(t.dueAt!),
                  'priority': 'medium',
                  'status': 'accepted',
                  'recurrence': 'none',
                  'createdAt': Timestamp.fromDate(now),
                });
          }

          final authBloc = _MockAuthBloc();
          final famBloc = _MockFamilyBloc();
          when(() => authBloc.state).thenReturn(
            AuthState(
              status: AuthStatus.authenticated,
              sessionPhase: AuthSessionPhase.authenticated,
              user: UserEntity(
                id: 'u1',
                email: 'an@lifeos.vn',
                fullName: 'An',
                timezone: 'Asia/Ho_Chi_Minh',
                onboardingCompleted: true,
                availabilityOptIn: false,
                createdAt: DateTime(2026, 1, 1),
              ),
            ),
          );
          when(
            () => authBloc.stream,
          ).thenAnswer((_) => const Stream<AuthState>.empty());
          when(() => famBloc.state).thenReturn(const FamilyState());
          when(
            () => famBloc.stream,
          ).thenAnswer((_) => const Stream<FamilyState>.empty());

          tester.view.physicalSize = const Size(800, 1400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final taskBloc = TaskBloc(
            repository: repo,
            createTask: CreateTaskUseCase(repo),
            respondToTask: RespondToTaskUseCase(repo),
          )..add(const TasksWatchStarted(userId: 'u1'));

          try {
            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.light(),
                builder: (_, child) => LifeOsTopToastHost(child: child!),
                home: MultiBlocProvider(
                  providers: [
                    BlocProvider<AuthBloc>.value(value: authBloc),
                    BlocProvider<FamilyBloc>.value(value: famBloc),
                    BlocProvider<TaskBloc>.value(value: taskBloc),
                  ],
                  child: Scaffold(
                    body: UnifiedTasksBoardView(
                      userId: 'u1',
                      referenceDate: now,
                    ),
                  ),
                ),
              ),
            );
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await tester.pump();
            await tester.pumpAndSettle();

            expect(find.text('Nộp tiền nước'), findsOneWidget);
            expect(find.text('Dọn nhà cuối tuần'), findsOneWidget);

            // Search unaccented Vietnamese `'don nha'` -> finds ONLY `'Dọn nhà cuối tuần'`
            await tester.enterText(
              find.byKey(const Key('tasks_search_field')),
              'don nha',
            );
            await tester.pumpAndSettle();
            expect(find.text('Dọn nhà cuối tuần'), findsOneWidget);
            expect(find.text('Nộp tiền nước'), findsNothing);

            // Clear search & filter by derived assignee 'Bình'
            await tester.tap(find.byKey(const Key('tasks_search_clear_btn')));
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(ChoiceChip, 'Bình'));
            await tester.pumpAndSettle();
            expect(find.text('Dọn nhà cuối tuần'), findsOneWidget);
            expect(find.text('Nộp tiền nước'), findsNothing);
          } finally {
            unawaited(taskBloc.close());
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        },
      );
    },
  );
}

class _CustomErrorGoogleApi extends GoogleCalendarApiDataSource {
  final AppException errorToThrow;

  _CustomErrorGoogleApi({
    required super.httpClient,
    required this.errorToThrow,
  });

  @override
  Future<void> deleteSecondaryCalendar({
    required String accessToken,
    required String googleCalendarId,
  }) async {
    throw errorToThrow;
  }
}
