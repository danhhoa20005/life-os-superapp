import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:life_os/app/config/firebase_config.dart';
import 'package:life_os/core/error/app_exception.dart';
import 'package:life_os/core/services/native_device_calendar_bridge.dart';
import 'package:life_os/core/services/native_secure_vault_bridge.dart';
import 'package:life_os/features/calendar/data/datasources/google_calendar_api_datasource.dart';
import 'package:life_os/features/calendar/data/repositories/calendar_repository_impl.dart';
import 'package:life_os/features/calendar/domain/entities/calendar_entities.dart';
import 'package:life_os/features/financial_ai/data/datasources/gemini_remote_datasource.dart';
import 'package:life_os/features/financial_ai/data/repositories/gemini_copilot_repository_impl.dart';
import 'package:life_os/features/financial_ai/domain/entities/gemini_copilot_entities.dart';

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
        message: 'Simulated chunk commit failure',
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

void main() {
  setUpAll(() {
    NativeDeviceCalendarBridge.setDriverOverride(
      const _NoOpDeviceCalendarDriver(),
    );
  });

  tearDown(() async {
    NativeDeviceCalendarBridge.setDriverOverride(
      const _NoOpDeviceCalendarDriver(),
    );
    await NativeSecureVaultBridge.instance.clearAllSecrets();
  });

  group('CAL-002 — Google Calendar PATCH If-Match & 412 Conflict Handling', () {
    test(
      'patchEvent sends If-Match header and throws GoogleCalendarConflictException on HTTP 412',
      () async {
        String? capturedIfMatch;
        final mockHttp = MockClient((req) async {
          if (req.method == 'PATCH') {
            capturedIfMatch =
                req.headers['If-Match'] ?? req.headers['if-match'];
            return _jsonUtf8({
              'error': {'code': 412, 'message': 'Precondition Failed'},
            }, 412);
          }
          return _jsonUtf8({}, 404);
        });

        final api = GoogleCalendarApiDataSource(httpClient: mockHttp);
        final event = CalendarEventEntity(
          id: 'ev_1',
          ownerId: 'u_cal',
          ownerName: 'Minh',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Họp quý 4',
          startsAt: DateTime.utc(2026, 12, 1, 9, 0),
          endsAt: DateTime.utc(2026, 12, 1, 10, 0),
          googleCalendarId: 'primary',
          googleEventId: 'g_ev_1',
          googleEtag: '"etag-v1"',
          syncStatus: CalendarSyncStatus.pendingUpload,
        );

        await expectLater(
          () => api.patchEvent(
            accessToken: 'tok_cal',
            googleCalendarId: 'primary',
            googleEventId: 'g_ev_1',
            event: event,
          ),
          throwsA(
            isA<GoogleCalendarConflictException>()
                .having((e) => e.code, 'code', 'GCAL_ETAG_CONFLICT')
                .having(
                  (e) => e.googleCalendarId,
                  'googleCalendarId',
                  'primary',
                )
                .having((e) => e.googleEventId, 'googleEventId', 'g_ev_1')
                .having((e) => e.localEtag, 'localEtag', '"etag-v1"'),
          ),
        );
        expect(capturedIfMatch, '"etag-v1"');
      },
    );

    test(
      'Repository catches 412, calls getEvent, and resolves via CalendarSyncConflictResolver without silent overwrite',
      () async {
        // Case A: Remote is newer -> remote wins, local updated to remote, NO second PATCH!
        final dbA = FakeFirebaseFirestore();
        final patchIfMatchHeadersA = <String?>[];
        var getEventCalledA = 0;

        final mockHttpA = MockClient((req) async {
          if (req.method == 'PATCH' && req.url.path.endsWith('/g_ev_412_a')) {
            patchIfMatchHeadersA.add(
              req.headers['If-Match'] ?? req.headers['if-match'],
            );
            return _jsonUtf8({'error': 'Precondition Failed'}, 412);
          }
          if (req.method == 'GET' && req.url.path.endsWith('/g_ev_412_a')) {
            getEventCalledA += 1;
            return _jsonUtf8({
              'id': 'g_ev_412_a',
              'status': 'confirmed',
              'etag': '"etag-v2-remote"',
              'summary': 'Tiêu đề mới trên Google',
              'start': {'dateTime': '2026-12-02T09:00:00Z'},
              'end': {'dateTime': '2026-12-02T10:00:00Z'},
              'updated': DateTime.now()
                  .toUtc()
                  .add(const Duration(minutes: 10))
                  .toIso8601String(),
            });
          }
          return _jsonUtf8({}, 404);
        });

        final apiA = GoogleCalendarApiDataSource(
          httpClient: mockHttpA,
          tokenProviderOverride: ({required interactive}) async => 'tok_a',
        );
        final repoA = CalendarRepositoryImpl(
          CalendarRemoteDataSource(dbA, googleApi: apiA),
        );

        final existingA = CalendarEventEntity(
          id: 'local_a',
          ownerId: 'u_a',
          ownerName: 'An',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Tiêu đề ban đầu',
          startsAt: DateTime.utc(2026, 12, 2, 9, 0),
          endsAt: DateTime.utc(2026, 12, 2, 10, 0),
          googleCalendarId: 'primary',
          googleEventId: 'g_ev_412_a',
          googleEtag: '"etag-v1"',
          syncStatus: CalendarSyncStatus.synced,
        );

        final resA = await repoA.updateEvent(
          userId: 'u_a',
          userName: 'An',
          existingEvent: existingA,
          title: 'Sửa cục bộ cũ hơn',
          startsAt: existingA.startsAt,
          endsAt: existingA.endsAt,
          syncToGoogle: true,
        );

        expect(resA, isA<Success<CalendarEventEntity>>());
        final updatedA = (resA as Success<CalendarEventEntity>).value;
        expect(getEventCalledA, 1);
        expect(patchIfMatchHeadersA, <String?>['"etag-v1"']);
        expect(updatedA.title, 'Tiêu đề mới trên Google');
        expect(updatedA.googleEtag, '"etag-v2-remote"');
        expect(updatedA.syncStatus, CalendarSyncStatus.synced);

        // Case B: Local edit is newer -> retries PATCH with latest remote ETag from getEvent!
        final dbB = FakeFirebaseFirestore();
        final patchIfMatchHeadersB = <String?>[];
        var getEventCalledB = 0;

        final mockHttpB = MockClient((req) async {
          if (req.method == 'PATCH' && req.url.path.endsWith('/g_ev_412_b')) {
            final ifMatch = req.headers['If-Match'] ?? req.headers['if-match'];
            patchIfMatchHeadersB.add(ifMatch);
            if (ifMatch == '"etag-v1"') {
              return _jsonUtf8({'error': 'Precondition Failed'}, 412);
            }
            return _jsonUtf8({
              'id': 'g_ev_412_b',
              'etag': '"etag-v3-merged"',
              'status': 'confirmed',
            });
          }
          if (req.method == 'GET' && req.url.path.endsWith('/g_ev_412_b')) {
            getEventCalledB += 1;
            return _jsonUtf8({
              'id': 'g_ev_412_b',
              'status': 'confirmed',
              'etag': '"etag-v2-server"',
              'summary': 'Tiêu đề cũ trên Google',
              'start': {'dateTime': '2026-12-03T09:00:00Z'},
              'end': {'dateTime': '2026-12-03T10:00:00Z'},
              'updated': DateTime.now()
                  .toUtc()
                  .subtract(const Duration(minutes: 10))
                  .toIso8601String(),
            });
          }
          return _jsonUtf8({}, 404);
        });

        final apiB = GoogleCalendarApiDataSource(
          httpClient: mockHttpB,
          tokenProviderOverride: ({required interactive}) async => 'tok_b',
        );
        final repoB = CalendarRepositoryImpl(
          CalendarRemoteDataSource(dbB, googleApi: apiB),
        );

        final existingB = CalendarEventEntity(
          id: 'local_b',
          ownerId: 'u_b',
          ownerName: 'Bình',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Tiêu đề ban đầu',
          startsAt: DateTime.utc(2026, 12, 3, 9, 0),
          endsAt: DateTime.utc(2026, 12, 3, 10, 0),
          googleCalendarId: 'primary',
          googleEventId: 'g_ev_412_b',
          googleEtag: '"etag-v1"',
          syncStatus: CalendarSyncStatus.synced,
        );

        final resB = await repoB.updateEvent(
          userId: 'u_b',
          userName: 'Bình',
          existingEvent: existingB,
          title: 'Sửa cục bộ mới hơn',
          startsAt: existingB.startsAt,
          endsAt: existingB.endsAt,
          syncToGoogle: true,
        );

        expect(resB, isA<Success<CalendarEventEntity>>());
        final updatedB = (resB as Success<CalendarEventEntity>).value;
        expect(getEventCalledB, 1);
        expect(patchIfMatchHeadersB, <String?>[
          '"etag-v1"',
          '"etag-v2-server"',
        ]);
        expect(updatedB.title, 'Sửa cục bộ mới hơn');
        expect(updatedB.googleEtag, '"etag-v3-merged"');
        expect(updatedB.syncStatus, CalendarSyncStatus.synced);

        // Case C: syncWithGoogleCalendar pre-push 412 -> getEvent resolves newer remote safely
        final dbC = FakeFirebaseFirestore();
        const uidC = 'u_sync_412';
        await dbC
            .collection('users')
            .doc(uidC)
            .collection('private_events')
            .doc('ev_sync_412')
            .set({
              'id': 'ev_sync_412',
              'calendarId': 'primary',
              'ownerId': uidC,
              'ownerName': 'Cường',
              'visibility': 'privateEvent',
              'title': 'Local Pending Cũ',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 6, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 6, 10)),
              'googleCalendarId': 'primary',
              'googleEventId': 'g_sync_412',
              'googleEtag': '"etag-old-1"',
              'syncStatus': 'pendingUpload',
              'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 5, 8)),
            });

        var get412SyncCalls = 0;
        var patch412SyncCalls = 0;
        final mockHttpC = MockClient((req) async {
          if (req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {'id': 'primary', 'summary': 'Chính', 'primary': true},
              ],
            });
          }
          if (req.method == 'PATCH' && req.url.path.endsWith('/g_sync_412')) {
            patch412SyncCalls += 1;
            return _jsonUtf8({'error': 'Precondition Failed'}, 412);
          }
          if (req.method == 'GET' && req.url.path.endsWith('/g_sync_412')) {
            get412SyncCalls += 1;
            return _jsonUtf8({
              'id': 'g_sync_412',
              'status': 'confirmed',
              'etag': '"etag-new-2"',
              'summary': 'Remote Thắng Xung Đột',
              'start': {'dateTime': '2026-12-06T09:00:00Z'},
              'end': {'dateTime': '2026-12-06T10:00:00Z'},
              'updated': '2026-12-06T12:00:00Z',
            });
          }
          if (req.method == 'GET' && req.url.path.endsWith('/events')) {
            return _jsonUtf8({'items': [], 'nextSyncToken': 'tok_c_1'});
          }
          return _jsonUtf8({}, 404);
        });

        final apiC = GoogleCalendarApiDataSource(
          httpClient: mockHttpC,
          tokenProviderOverride: ({required interactive}) async => 'tok_c',
        );
        final repoC = CalendarRepositoryImpl(
          CalendarRemoteDataSource(dbC, googleApi: apiC),
        );
        final syncC = await repoC.syncWithGoogleCalendar(
          userId: uidC,
          userName: 'Cường',
        );
        expect(syncC, isA<Success<GoogleCalendarSyncReport>>());
        expect(patch412SyncCalls, 1);
        expect(get412SyncCalls, 1);
        final docC = await dbC
            .collection('users')
            .doc(uidC)
            .collection('private_events')
            .doc('ev_sync_412')
            .get();
        expect(docC.data()?['title'], 'Remote Thắng Xung Đột');
        expect(docC.data()?['googleEtag'], '"etag-new-2"');
        expect(docC.data()?['syncStatus'], 'synced');
      },
    );
  });

  group('CAL-004 — Prevent Resurrection on PATCH 404/410', () {
    test(
      'patchEvent never calls POST /events on 404/410 by default and requires allowExplicitRecreate: true to recreate',
      () async {
        var postInsertCalls = 0;
        var nextStatus = 404;

        final mockHttp = MockClient((req) async {
          if (req.method == 'PATCH') {
            return _jsonUtf8({'error': 'Not found / Gone'}, nextStatus);
          }
          if (req.method == 'POST' && req.url.path.endsWith('/events')) {
            postInsertCalls += 1;
            return _jsonUtf8({
              'id': 'g_recreated_1',
              'etag': '"etag-new"',
              'status': 'confirmed',
            });
          }
          return _jsonUtf8({}, 404);
        });

        final api = GoogleCalendarApiDataSource(httpClient: mockHttp);
        final event = CalendarEventEntity(
          id: 'ev_404',
          ownerId: 'u_1',
          ownerName: 'An',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Sự kiện đã xóa ở remote',
          startsAt: DateTime.utc(2026, 12, 4, 8, 0),
          endsAt: DateTime.utc(2026, 12, 4, 9, 0),
          googleCalendarId: 'primary',
          googleEventId: 'g_deleted_1',
        );

        // 404 -> throws GoogleCalendarRemoteDeletedException, 0 POST calls
        nextStatus = 404;
        await expectLater(
          () => api.patchEvent(
            accessToken: 'tok',
            googleCalendarId: 'primary',
            googleEventId: 'g_deleted_1',
            event: event,
          ),
          throwsA(
            isA<GoogleCalendarRemoteDeletedException>()
                .having((e) => e.code, 'code', 'GCAL_EVENT_REMOTE_DELETED')
                .having((e) => e.statusCode, 'statusCode', 404),
          ),
        );
        expect(postInsertCalls, 0);

        // 410 -> throws GoogleCalendarRemoteDeletedException, 0 POST calls
        nextStatus = 410;
        await expectLater(
          () => api.patchEvent(
            accessToken: 'tok',
            googleCalendarId: 'primary',
            googleEventId: 'g_deleted_1',
            event: event,
          ),
          throwsA(
            isA<GoogleCalendarRemoteDeletedException>()
                .having((e) => e.code, 'code', 'GCAL_EVENT_REMOTE_DELETED')
                .having((e) => e.statusCode, 'statusCode', 410),
          ),
        );
        expect(postInsertCalls, 0);

        // Explicit user-confirmed recreate: allowExplicitRecreate: true -> allows POST /events
        final recreated = await api.patchEvent(
          accessToken: 'tok',
          googleCalendarId: 'primary',
          googleEventId: 'g_deleted_1',
          event: event,
          allowExplicitRecreate: true,
        );
        expect(postInsertCalls, 1);
        expect(recreated.googleEventId, 'g_recreated_1');
      },
    );

    test(
      'Repository marks syncConflict + remote_deleted without resurrecting deleted remote event',
      () async {
        final db = FakeFirebaseFirestore();
        var postInsertCalls = 0;

        final mockHttp = MockClient((req) async {
          if (req.method == 'PATCH') {
            return _jsonUtf8({'error': 'Gone'}, 410);
          }
          if (req.method == 'POST' && req.url.path.endsWith('/events')) {
            postInsertCalls += 1;
            return _jsonUtf8({'id': 'should_never_happen'});
          }
          return _jsonUtf8({}, 404);
        });

        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_410',
        );
        final repo = CalendarRepositoryImpl(
          CalendarRemoteDataSource(db, googleApi: api),
        );

        final existing = CalendarEventEntity(
          id: 'ev_remote_del',
          ownerId: 'u_del',
          ownerName: 'An',
          visibility: CalendarEventVisibility.privateEvent,
          title: 'Sự kiện bị xóa từ web',
          startsAt: DateTime.utc(2026, 12, 5, 10, 0),
          endsAt: DateTime.utc(2026, 12, 5, 11, 0),
          googleCalendarId: 'primary',
          googleEventId: 'g_gone_1',
          googleEtag: '"etag-1"',
          syncStatus: CalendarSyncStatus.synced,
        );

        final res = await repo.updateEvent(
          userId: 'u_del',
          userName: 'An',
          existingEvent: existing,
          title: 'Sửa sau khi đã xóa trên Google',
          startsAt: existing.startsAt,
          endsAt: existing.endsAt,
          syncToGoogle: true,
        );

        expect(res, isA<Success<CalendarEventEntity>>());
        final saved = (res as Success<CalendarEventEntity>).value;
        expect(postInsertCalls, 0);
        expect(saved.syncStatus, CalendarSyncStatus.syncConflict);

        final docSnap = await db
            .collection('users')
            .doc('u_del')
            .collection('private_events')
            .doc('ev_remote_del')
            .get();
        expect(docSnap.data()?['syncStatus'], 'syncConflict');
        expect(docSnap.data()?['syncConflictReason'], 'remote_deleted');
        expect(docSnap.data()?['remoteDeletedDetected'], isTrue);
        expect(docSnap.data()?['remoteDeleteStatusCode'], 410);

        // Subsequent syncWithGoogleCalendar must keep conflict intact and NOT resurrect!
        var syncPostCalls = 0;
        final syncHttp = MockClient((req) async {
          if (req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {'id': 'primary', 'summary': 'Chính', 'primary': true},
              ],
            });
          }
          if (req.method == 'POST' && req.url.path.endsWith('/events')) {
            syncPostCalls += 1;
            return _jsonUtf8({'id': 'bad_resurrection'});
          }
          if (req.method == 'GET' && req.url.path.endsWith('/events')) {
            return _jsonUtf8({
              'nextSyncToken': 'tok_after_del',
              'items': [
                {
                  'id': 'g_gone_1',
                  'status': 'cancelled',
                  'updated': '2026-11-29T12:00:00Z',
                },
              ],
            });
          }
          return _jsonUtf8({}, 404);
        });
        final syncRepo = CalendarRepositoryImpl(
          CalendarRemoteDataSource(
            db,
            googleApi: GoogleCalendarApiDataSource(
              httpClient: syncHttp,
              tokenProviderOverride: ({required interactive}) async => 'tok_s',
            ),
          ),
        );
        final syncAfter = await syncRepo.syncWithGoogleCalendar(
          userId: 'u_del',
          userName: 'An',
        );
        expect(syncAfter, isA<Success<GoogleCalendarSyncReport>>());
        expect(syncPostCalls, 0);
        final docAfterSync = await db
            .collection('users')
            .doc('u_del')
            .collection('private_events')
            .doc('ev_remote_del')
            .get();
        expect(docAfterSync.exists, isTrue);
        expect(docAfterSync.data()?['syncStatus'], 'syncConflict');
      },
    );
  });

  group('CAL-001 & CAL-003 — Chunked Total Writes & Scoped 410 Full Resync', () {
    test(
      'CAL-001: Pull batch counts event + availability writes <= 400 and defers syncToken until all chunks succeed',
      () async {
        final fakeDb = FakeFirebaseFirestore();
        const uid = 'u_chunk';
        const famId = 'fam_chunk';

        // Seed 220 remote-linked events that ALSO have family availability slots.
        // Remote cancelling all 220 triggers 220 * 2 = 440 Firestore delete ops!
        final cancelItems = <Map<String, dynamic>>[];
        for (var i = 0; i < 220; i++) {
          final docId = 'gcal_bulk_del_$i';
          final gId = 'bulk_del_$i';
          await fakeDb
              .collection('users')
              .doc(uid)
              .collection('private_events')
              .doc(docId)
              .set({
                'id': docId,
                'calendarId': 'primary',
                'ownerId': uid,
                'ownerName': 'An',
                'familyId': famId,
                'visibility': 'privateEvent',
                'title': 'Busy $i',
                'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 1, 9)),
                'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 1, 10)),
                'googleEventId': gId,
                'googleCalendarId': 'primary',
                'syncStatus': 'synced',
              });
          await fakeDb
              .collection('families')
              .doc(famId)
              .collection('availability')
              .doc(docId)
              .set({'id': docId, 'ownerId': uid});
          cancelItems.add({
            'id': gId,
            'status': 'cancelled',
            'updated': '2026-11-29T10:00:00Z',
          });
        }

        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {'id': 'primary', 'summary': 'Chính', 'primary': true},
              ],
            });
          }
          return _jsonUtf8({
            'items': cancelItems,
            'nextSyncToken': 'sync_after_440_deletes',
          });
        });

        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_chunk',
        );
        // 1. Fail on chunk commit #3 (calendar list = #1, event/avail chunk1 = #2 [400 ops], chunk2 = #3 [40 ops])
        // -> syncToken MUST NOT be written yet!
        final failingSpyDb = _SpyFirestore(fakeDb, failOnCommitAttempt: 3);
        final repo = CalendarRepositoryImpl(
          CalendarRemoteDataSource(failingSpyDb, googleApi: api),
        );
        final failedRes = await repo.syncWithGoogleCalendar(
          userId: uid,
          userName: 'An',
        );
        expect(failedRes.isFailure, isTrue);
        final calDuringFailure = await fakeDb
            .collection('users')
            .doc(uid)
            .collection('calendars')
            .doc('primary')
            .get();
        expect(calDuringFailure.data()?['googleSyncToken'], isNull);

        // 2. Retry cleanly with fresh SpyFirestore -> all chunks <= 400 and syncToken saved AFTER chunks!
        final spyDbOk = _SpyFirestore(fakeDb);
        final repoOk = CalendarRepositoryImpl(
          CalendarRemoteDataSource(spyDbOk, googleApi: api),
        );
        final okRes = await repoOk.syncWithGoogleCalendar(
          userId: uid,
          userName: 'An',
        );
        expect(okRes, isA<Success<GoogleCalendarSyncReport>>());
        expect(spyDbOk.committedBatchSizes.every((s) => s <= 400), isTrue);
        final calAfterOk = await fakeDb
            .collection('users')
            .doc(uid)
            .collection('calendars')
            .doc('primary')
            .get();
        expect(calAfterOk.data()?['googleSyncToken'], 'sync_after_440_deletes');
      },
    );

    test(
      'CAL-003: 410 Gone full resync prunes stale events of matching (ownerId, googleCalendarId) only and preserves private/pending/other-calendar events',
      () async {
        final db = FakeFirebaseFirestore();
        const uid = 'u_410_scope';

        await db
            .collection('users')
            .doc(uid)
            .collection('calendars')
            .doc('primary')
            .set({
              'id': 'primary',
              'ownerId': uid,
              'summary': 'Chính',
              'isPrimary': true,
              'isSelected': true,
              'source': 'googleCalendar',
              'googleCalendarId': 'primary',
              'googleSyncToken': 'expired_primary_tok',
            });
        await db
            .collection('users')
            .doc(uid)
            .collection('calendars')
            .doc('work_cal')
            .set({
              'id': 'work_cal',
              'ownerId': uid,
              'summary': 'Công việc',
              'isPrimary': false,
              'isSelected': true,
              'source': 'googleCalendar',
              'googleCalendarId': 'work@group.calendar.google.com',
              'googleSyncToken': 'valid_work_tok',
            });

        // 1. Stale synced copy on `primary` (missing from 410 full resync) -> MUST BE PRUNED!
        await db
            .collection('users')
            .doc(uid)
            .collection('private_events')
            .doc('gcal_stale_primary')
            .set({
              'id': 'gcal_stale_primary',
              'calendarId': 'primary',
              'ownerId': uid,
              'ownerName': 'An',
              'familyId': 'fam_410',
              'visibility': 'privateEvent',
              'title': 'Stale Google Event',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 10, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 10, 10)),
              'googleEventId': 'g_stale_1',
              'googleCalendarId': 'primary',
              'syncStatus': 'synced',
            });
        await db
            .collection('families')
            .doc('fam_410')
            .collection('availability')
            .doc('gcal_stale_primary')
            .set({'id': 'gcal_stale_primary', 'ownerId': uid});

        // 2. Active synced copy on `primary` (returned by full resync) -> KEPT!
        await db
            .collection('users')
            .doc(uid)
            .collection('private_events')
            .doc('gcal_keep_primary')
            .set({
              'id': 'gcal_keep_primary',
              'calendarId': 'primary',
              'ownerId': uid,
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Keep Google Event',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 11, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 11, 10)),
              'googleEventId': 'g_keep_1',
              'googleCalendarId': 'primary',
              'googleEtag': '"etag-keep"',
              'syncStatus': 'synced',
            });

        // 3. Private LifeOS-only event (`googleEventId == null`) -> MUST BE PRESERVED!
        await db
            .collection('users')
            .doc(uid)
            .collection('private_events')
            .doc('lifeos_private_only')
            .set({
              'id': 'lifeos_private_only',
              'calendarId': 'primary',
              'ownerId': uid,
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Lịch riêng LifeOS',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 12, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 12, 10)),
              'syncStatus': 'localOnly',
            });

        // 4. Pending local unsynced event on `primary` (`pendingLocalSync: true`) -> MUST BE PRESERVED!
        await db
            .collection('users')
            .doc(uid)
            .collection('private_events')
            .doc('gcal_pending_local')
            .set({
              'id': 'gcal_pending_local',
              'calendarId': 'primary',
              'ownerId': uid,
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Sửa local chưa đồng bộ',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 13, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 13, 10)),
              'googleEventId': 'g_pending_1',
              'googleCalendarId': 'primary',
              'pendingLocalSync': true,
              'syncStatus': 'synced',
            });

        // 5. Synced event on OTHER Google calendar (`work@group.calendar.google.com`) -> MUST BE PRESERVED!
        await db
            .collection('users')
            .doc(uid)
            .collection('private_events')
            .doc('gcal_work_1')
            .set({
              'id': 'gcal_work_1',
              'calendarId': 'work_cal',
              'ownerId': uid,
              'ownerName': 'An',
              'visibility': 'privateEvent',
              'title': 'Sự kiện lịch Công việc',
              'startsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 14, 9)),
              'endsAt': Timestamp.fromDate(DateTime.utc(2026, 12, 14, 10)),
              'googleEventId': 'g_work_ev_1',
              'googleCalendarId': 'work@group.calendar.google.com',
              'syncStatus': 'synced',
            });

        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/calendarList')) {
            return _jsonUtf8({
              'items': [
                {'id': 'primary', 'summary': 'Chính', 'primary': true},
                {
                  'id': 'work@group.calendar.google.com',
                  'summary': 'Công việc',
                  'primary': false,
                },
              ],
            });
          }
          if (req.url.path.contains('/calendars/primary/events')) {
            if (req.url.queryParameters['syncToken'] == 'expired_primary_tok') {
              return _jsonUtf8({'error': 'Gone'}, 410);
            }
            return _jsonUtf8({
              'nextSyncToken': 'fresh_primary_tok',
              'items': [
                {
                  'id': 'g_keep_1',
                  'status': 'confirmed',
                  'etag': '"etag-keep"',
                  'summary': 'Keep Google Event',
                  'start': {'dateTime': '2026-12-11T09:00:00Z'},
                  'end': {'dateTime': '2026-12-11T10:00:00Z'},
                  'updated': '2026-11-29T08:00:00Z',
                },
              ],
            });
          }
          if (req.url.path.contains('work%40group.calendar.google.com')) {
            return _jsonUtf8({
              'nextSyncToken': 'valid_work_tok_2',
              'items': [],
            });
          }
          return _jsonUtf8({}, 404);
        });

        final api = GoogleCalendarApiDataSource(
          httpClient: mockHttp,
          tokenProviderOverride: ({required interactive}) async => 'tok_410',
        );
        final repo = CalendarRepositoryImpl(
          CalendarRemoteDataSource(db, googleApi: api),
        );

        final res = await repo.syncWithGoogleCalendar(
          userId: uid,
          userName: 'An',
        );
        expect(res, isA<Success<GoogleCalendarSyncReport>>());

        final eventsCol = db
            .collection('users')
            .doc(uid)
            .collection('private_events');
        // Stale event + its family availability slot pruned!
        expect(
          (await eventsCol.doc('gcal_stale_primary').get()).exists,
          isFalse,
        );
        expect(
          (await db
                  .collection('families')
                  .doc('fam_410')
                  .collection('availability')
                  .doc('gcal_stale_primary')
                  .get())
              .exists,
          isFalse,
        );

        // Active, private LifeOS, pendingLocalSync, and other-calendar events preserved!
        expect((await eventsCol.doc('gcal_keep_primary').get()).exists, isTrue);
        expect(
          (await eventsCol.doc('lifeos_private_only').get()).exists,
          isTrue,
        );
        expect(
          (await eventsCol.doc('gcal_pending_local').get()).exists,
          isTrue,
        );
        expect((await eventsCol.doc('gcal_work_1').get()).exists, isTrue);
      },
    );
  });

  group(
    'AI-021, AI-022 & AI-023 — Gemini Versioned Consent, Allowlist & Session Snapshot Race Guard',
    () {
      test(
        'AI-021: Legacy {enabled: true} without versioned consent v2 fails closed (0 HTTP requests) and requires reaffirmation',
        () async {
          final vault = NativeSecureVaultBridge.testable();
          var httpCalls = 0;
          final mockHttp = MockClient((_) async {
            httpCalls += 1;
            return _jsonUtf8({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'assistantInsightVi': 'OK',
                          'transactions': [],
                        }),
                      },
                    ],
                  },
                },
              ],
            });
          });

          const uid = 'u_legacy_ai';
          await vault.writeSecret(
            key: 'gemini_ai_api_key_v2__u_$uid',
            value: 'AIzaSyLegacyTestKey123456',
          );
          await vault.writeSecret(
            key: 'gemini_ai_config_v2__u_$uid',
            value: jsonEncode({
              'ownerUserId': uid,
              'enabled': true,
              'modelId': 'gemini-2.5-flash',
              'maskSensitiveInfo': true,
              'strictOfflineMode': false,
            }),
          );

          final ds = GeminiRemoteDataSource(
            httpClient: mockHttp,
            vault: vault,
            initialUserId: uid,
          );
          final repo = GeminiCopilotRepositoryImpl(
            ds,
            userIdProvider: () => uid,
          );

          final loaded = await ds.readConfig(userId: uid);
          expect(loaded.enabled, isFalse);
          expect(loaded.cloudAiConsentGranted, isFalse);
          expect(loaded.requiresConsentReaffirmation, isTrue);
          expect(loaded.isReadyForCloud, isFalse);
          expect(ds.cloudAiConsentGranted, isFalse);

          // Hybrid analysis makes 0 HTTP requests while legacy config is fail-closed
          final hybridRes = await repo.analyzeHybridOmniCommand(
            rawInput: 'Tư vấn tiết kiệm chi tiêu giúp mình?',
          );
          expect(hybridRes.isSuccess, isTrue);
          expect((hybridRes as Success).value.usedGeminiCloud, isFalse);
          expect(httpCalls, 0);

          // Version 1 consent also fails closed (requires >= kCurrentCloudAiConsentVersion == 2)
          await vault.writeSecret(
            key: 'gemini_ai_config_v2__u_$uid',
            value: jsonEncode({
              'ownerUserId': uid,
              'enabled': true,
              'cloudAiConsentGranted': true,
              'cloudAiConsentVersion': 1,
            }),
          );
          final v1Cfg = await ds.readConfig(userId: uid);
          expect(v1Cfg.enabled, isFalse);
          expect(v1Cfg.requiresConsentReaffirmation, isTrue);
          expect(httpCalls, 0);

          // Explicit consent v2 writes version & timestamp and permits cloud calls
          final v2Cfg = await ds.writeConfig(
            userId: uid,
            cloudAiConsentGranted: true,
          );
          expect(v2Cfg.enabled, isTrue);
          expect(v2Cfg.cloudAiConsentGranted, isTrue);
          expect(
            v2Cfg.consentVersion,
            GeminiRemoteDataSource.kCurrentCloudAiConsentVersion,
          );
          expect(v2Cfg.requiresConsentReaffirmation, isFalse);
          expect(v2Cfg.consentUpdatedAtUtc, isNotNull);

          final storedJson =
              jsonDecode(
                    (await vault.readSecret('gemini_ai_config_v2__u_$uid'))!,
                  )
                  as Map<String, dynamic>;
          expect(storedJson['cloudAiConsentGranted'], isTrue);
          expect(
            storedJson['cloudAiConsentVersion'],
            GeminiRemoteDataSource.kCurrentCloudAiConsentVersion,
          );
          expect(storedJson['cloudAiConsentUpdatedAtUtc'], isNotNull);

          final okRes = await repo.analyzeHybridOmniCommand(
            rawInput: 'Tư vấn tiết kiệm chi tiêu giúp mình?',
          );
          expect(okRes.isSuccess, isTrue);
          expect((okRes as Success).value.usedGeminiCloud, isTrue);
          expect(httpCalls, 1);
        },
      );

      test(
        'AI-022: Mid-flight UID switch, consent revocation, and strictOfflineMode drop response (GEMINI_SESSION_STALE_OR_REVOKED)',
        () async {
          final vault = NativeSecureVaultBridge.testable();
          late Completer<http.Response> pendingResponse;
          var httpCalls = 0;

          final mockHttp = MockClient((_) async {
            httpCalls += 1;
            return pendingResponse.future;
          });

          final ds = GeminiRemoteDataSource(
            httpClient: mockHttp,
            vault: vault,
            initialUserId: 'user_A',
          );
          var activeUid = 'user_A';
          final repo = GeminiCopilotRepositoryImpl(
            ds,
            userIdProvider: () => activeUid,
          );

          await ds.writeConfig(
            userId: 'user_A',
            newApiKey: 'AIzaSySessionGuardTestKeyA',
            cloudAiConsentGranted: true,
            enabled: true,
          );

          final okPayload = jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'assistantInsightVi': 'Dữ liệu riêng của User A',
                        'transactions': [],
                      }),
                    },
                  ],
                },
              },
            ],
          });

          // 1. Switch user A -> B while HTTP call is in flight -> dropped immediately!
          pendingResponse = Completer<http.Response>();
          final inFlightUidSwitch = repo.analyzeHybridOmniCommand(
            rawInput: 'Tư vấn ngân sách tháng của tài khoản A?',
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(httpCalls, 1);

          final genBeforeSwitch = ds.sessionGeneration;
          activeUid = 'user_B';
          ds.setActiveUserId('user_B');
          expect(ds.sessionGeneration, greaterThan(genBeforeSwitch));

          pendingResponse.complete(_jsonUtf8(jsonDecode(okPayload)));
          final switchOutcome = await inFlightUidSwitch;
          expect(switchOutcome.isFailure, isTrue);
          expect(
            switchOutcome.failureOrNull?.code,
            'GEMINI_SESSION_STALE_OR_REVOKED',
          );

          // 2. Revoke consent while HTTP call is in flight -> dropped immediately!
          activeUid = 'user_A';
          ds.setActiveUserId('user_A');
          await ds.writeConfig(
            userId: 'user_A',
            cloudAiConsentGranted: true,
            enabled: true,
          );
          pendingResponse = Completer<http.Response>();
          final inFlightConsentRevoke = ds.generateMultiDomainPlan(
            userId: 'user_A',
            rawInput: 'Tư vấn chi tiêu?',
            config: await ds.readConfig(userId: 'user_A'),
            referenceNow: DateTime(2026, 11, 29, 10),
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));

          await ds.writeConfig(userId: 'user_A', cloudAiConsentGranted: false);
          pendingResponse.complete(_jsonUtf8(jsonDecode(okPayload)));
          await expectLater(
            () => inFlightConsentRevoke,
            throwsA(
              isA<AppException>().having(
                (e) => e.code,
                'code',
                'GEMINI_SESSION_STALE_OR_REVOKED',
              ),
            ),
          );

          // 3. Enable strictOfflineMode while HTTP call is in flight -> dropped immediately!
          await ds.writeConfig(
            userId: 'user_A',
            strictOfflineMode: false,
            cloudAiConsentGranted: true,
            enabled: true,
          );
          pendingResponse = Completer<http.Response>();
          final inFlightStrictOffline = ds.generateMultiDomainPlan(
            userId: 'user_A',
            rawInput: 'Tư vấn đầu tư?',
            config: await ds.readConfig(userId: 'user_A'),
            referenceNow: DateTime(2026, 11, 29, 10),
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));

          await ds.writeConfig(userId: 'user_A', strictOfflineMode: true);
          pendingResponse.complete(_jsonUtf8(jsonDecode(okPayload)));
          await expectLater(
            () => inFlightStrictOffline,
            throwsA(
              isA<AppException>().having(
                (e) => e.code,
                'code',
                'GEMINI_SESSION_STALE_OR_REVOKED',
              ),
            ),
          );

          // 4. clearConfig also bumps sessionGeneration
          final genBeforeClear = ds.sessionGeneration;
          await ds.clearConfig(userId: 'user_A');
          expect(ds.sessionGeneration, greaterThan(genBeforeClear));

          // 5. verifyConnection also drops mid-flight response when UID switches
          activeUid = 'user_A';
          ds.setActiveUserId('user_A');
          pendingResponse = Completer<http.Response>();
          final inFlightVerify = repo.verifyConnection(
            candidateApiKey: 'AIzaSyVerifyStaleKey999',
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
          activeUid = 'user_B';
          ds.setActiveUserId('user_B');
          pendingResponse.complete(_jsonUtf8(jsonDecode(okPayload)));
          final verifyOutcome = await inFlightVerify;
          expect(verifyOutcome.isFailure, isTrue);
          expect(
            verifyOutcome.failureOrNull?.code,
            'GEMINI_SESSION_STALE_OR_REVOKED',
          );
          expect((await ds.readConfig(userId: 'user_A')).hasApiKey, isFalse);
        },
      );

      test(
        'AI-022 & AI-023: Model allowlist blocks path traversal / unknown models with 0 HTTP calls and zero secret/prompt leakage',
        () async {
          for (final preset in GeminiModelPreset.values) {
            expect(GeminiModelPreset.isAllowedModelId(preset.modelId), isTrue);
            expect(
              GeminiRemoteDataSource.isAllowedModelId(preset.modelId),
              isTrue,
            );
          }

          final vault = NativeSecureVaultBridge.testable();
          var httpCalls = 0;
          final mockHttp = MockClient((_) async {
            httpCalls += 1;
            return _jsonUtf8({});
          });

          const apiKey = 'AIzaSySecretDoNotLog998877';
          final ds = GeminiRemoteDataSource(
            httpClient: mockHttp,
            vault: vault,
            initialUserId: 'u_model',
          );
          final validCfg = await ds.writeConfig(
            userId: 'u_model',
            newApiKey: apiKey,
            cloudAiConsentGranted: true,
            enabled: true,
          );

          for (final badModel in const <String>[
            'gemini-unknown-preview',
            '../projects/evil/models/gemini-2.5-flash',
            'gemini-2.5-flash?alt=sse',
            'gemini-2.5-flash/override',
            '',
          ]) {
            await expectLater(
              () => ds.verifyConnection(userId: 'u_model', modelId: badModel),
              throwsA(
                isA<AppException>().having(
                  (e) => e.code,
                  'code',
                  'GEMINI_INVALID_MODEL',
                ),
              ),
            );
            await expectLater(
              () => ds.generateMultiDomainPlan(
                userId: 'u_model',
                rawInput: 'Lương 40tr STK 19036888999',
                config: validCfg.copyWith(modelId: badModel),
                referenceNow: DateTime(2026, 11, 29, 10),
              ),
              throwsA(
                isA<AppException>().having(
                  (e) => e.code,
                  'code',
                  'GEMINI_INVALID_MODEL',
                ),
              ),
            );
          }
          expect(httpCalls, 0);
          expect(ds.toString(), isNot(contains(apiKey)));
        },
      );
    },
  );

  group('SEC-005 — App Check Client Policy Resolution', () {
    test(
      'AppCheckClientPolicy resolves Play Release, Debug/Emulator, GitHub Sideload, Web, iOS & forbids debug on release',
      () {
        // 1. Play Release Android -> playIntegrity
        final playRelease = AppCheckClientPolicy.resolve(
          isReleaseBuild: true,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
          distributionFlavor: 'play',
        );
        expect(playRelease.providerKind, AppCheckProviderKind.playIntegrity);
        expect(playRelease.isClientSdkIntegrated, isFalse);
        expect(playRelease.isSupportedChannel, isTrue);
        expect(playRelease.supportsStrictBackendEnforcement, isTrue);

        // 2. Debug / Local Emulator -> debug
        final debugAndroid = AppCheckClientPolicy.resolve(
          isReleaseBuild: false,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
          distributionFlavor: 'play',
        );
        expect(debugAndroid.providerKind, AppCheckProviderKind.debug);
        expect(debugAndroid.isClientSdkIntegrated, isFalse);

        final localEmulator = AppCheckClientPolicy.resolve(
          isReleaseBuild: false,
          isWeb: true,
          useEmulator: true,
        );
        expect(localEmulator.providerKind, AppCheckProviderKind.debug);

        // 3. GitHub Sideload Release -> disabledForUnsupportedChannel
        final githubSideload = AppCheckClientPolicy.resolve(
          isReleaseBuild: true,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
          distributionFlavor: 'github',
        );
        expect(
          githubSideload.providerKind,
          AppCheckProviderKind.disabledForUnsupportedChannel,
        );
        expect(githubSideload.isSupportedChannel, isFalse);
        expect(githubSideload.supportsStrictBackendEnforcement, isFalse);
        expect(githubSideload.isClientSdkIntegrated, isFalse);

        // 4. Web -> recaptchaEnterprise
        final webRelease = AppCheckClientPolicy.resolve(
          isReleaseBuild: true,
          isWeb: true,
        );
        expect(
          webRelease.providerKind,
          AppCheckProviderKind.recaptchaEnterprise,
        );
        expect(webRelease.isClientSdkIntegrated, isFalse);

        // 5. iOS Release -> appAttest
        final iosRelease = AppCheckClientPolicy.resolve(
          isReleaseBuild: true,
          isWeb: false,
          targetPlatform: TargetPlatform.iOS,
        );
        expect(iosRelease.providerKind, AppCheckProviderKind.appAttest);
        expect(iosRelease.isClientSdkIntegrated, isFalse);

        // 6. Release Guard: NEVER use debug provider on any release build even if useEmulator=true
        for (final releaseCase in <AppCheckClientPolicy>[
          AppCheckClientPolicy.resolve(
            isReleaseBuild: true,
            isWeb: false,
            targetPlatform: TargetPlatform.android,
            distributionFlavor: 'play',
            useEmulator: true,
          ),
          AppCheckClientPolicy.resolve(
            isReleaseBuild: true,
            isWeb: false,
            targetPlatform: TargetPlatform.android,
            distributionFlavor: 'github',
            useEmulator: true,
          ),
          AppCheckClientPolicy.resolve(
            isReleaseBuild: true,
            isWeb: true,
            useEmulator: true,
          ),
          AppCheckClientPolicy.resolve(
            isReleaseBuild: true,
            isWeb: false,
            targetPlatform: TargetPlatform.iOS,
            useEmulator: true,
          ),
        ]) {
          expect(releaseCase.providerKind, isNot(AppCheckProviderKind.debug));
          expect(releaseCase.isDebugProvider, isFalse);
          expect(releaseCase.isClientSdkIntegrated, isFalse);
        }

        expect(FirebaseConfig.appCheckPolicy.isClientSdkIntegrated, isFalse);
      },
    );
  });
}
