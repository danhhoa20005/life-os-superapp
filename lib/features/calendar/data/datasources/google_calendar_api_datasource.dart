import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../../../../app/config/firebase_config.dart';
import '../../../../core/error/app_exception.dart';
import '../../domain/entities/calendar_entities.dart';
import '../../domain/services/calendar_domain_policies.dart';

class GoogleCalendarConflictException extends AppException {
  final String googleCalendarId;
  final String googleEventId;
  final String? localEtag;

  const GoogleCalendarConflictException({
    required this.googleCalendarId,
    required this.googleEventId,
    this.localEtag,
    String? message,
  }) : super(
         code: 'GCAL_ETAG_CONFLICT',
         message:
             message ??
             'Sự kiện đã được cập nhật từ thiết bị khác trên Google Calendar (xung đột ETag).',
       );
}

class GoogleCalendarRemoteDeletedException extends AppException {
  final int statusCode;
  final String googleCalendarId;
  final String googleEventId;

  const GoogleCalendarRemoteDeletedException({
    required this.statusCode,
    required this.googleCalendarId,
    required this.googleEventId,
    String? message,
  }) : super(
         code: 'GCAL_EVENT_REMOTE_DELETED',
         message:
             message ??
             'Sự kiện đã bị xóa hoặc không còn tồn tại trên Google Calendar (HTTP $statusCode).',
       );
}

class GoogleCalendarRemoteItem {
  final String googleEventId;
  final String status; // 'confirmed', 'tentative', 'cancelled'
  final String? etag;
  final String summary;
  final String? description;
  final String? location;
  final DateTime startsAt;
  final DateTime endsAt;
  final bool isAllDay;
  final String? allDayStartDate;
  final String? allDayEndDateExclusive;
  final String timeZone;
  final CalendarRecurrenceRule recurrence;
  final int reminderMinutesBefore;
  final DateTime updatedAt;

  const GoogleCalendarRemoteItem({
    required this.googleEventId,
    required this.status,
    this.etag,
    required this.summary,
    this.description,
    this.location,
    required this.startsAt,
    required this.endsAt,
    required this.isAllDay,
    this.allDayStartDate,
    this.allDayEndDateExclusive,
    required this.timeZone,
    required this.recurrence,
    required this.reminderMinutesBefore,
    required this.updatedAt,
  });

  bool get isCancelled => status == 'cancelled';
}

class GoogleCalendarEventsDeltaPage {
  final List<GoogleCalendarRemoteItem> items;
  final String? nextSyncToken;
  final bool usedIncrementalSyncToken;
  final bool recoveredFrom410Or400;

  const GoogleCalendarEventsDeltaPage({
    required this.items,
    required this.nextSyncToken,
    required this.usedIncrementalSyncToken,
    this.recoveredFrom410Or400 = false,
  });
}

typedef GoogleCalendarTokenProvider =
    Future<String?> Function({required bool interactive});

/// Official Google Calendar REST API v3 client (`https://www.googleapis.com/calendar/v3`).
class GoogleCalendarApiDataSource {
  static const String baseUrl = 'https://www.googleapis.com/calendar/v3';
  // Google Play OAuth Scope Minimization: request only `calendar.events` (read/create/update events)
  // rather than full `calendar` account settings administration.
  static const List<String> calendarScopes = <String>[
    'https://www.googleapis.com/auth/calendar.events',
  ];

  final http.Client _httpClient;
  final GoogleCalendarTokenProvider? _tokenProviderOverride;

  String? _cachedAccessToken;
  String? _cachedTokenOwnerId;
  DateTime? _cachedTokenExpiresAt;

  GoogleCalendarApiDataSource({
    FirebaseAuth? firebaseAuth,
    http.Client? httpClient,
    GoogleCalendarTokenProvider? tokenProviderOverride,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProviderOverride = tokenProviderOverride;

  /// Redacts OAuth access/refresh tokens, Bearer headers, and query credentials
  /// so sensitive secrets never leak into logs, Firestore, backups, or UI errors.
  static String redactSensitiveTokens(String raw) {
    var out = raw;
    out = out.replaceAll(RegExp(r'ya29\.[A-Za-z0-9._-]+'), '[REDACTED_TOKEN]');
    out = out.replaceAll(RegExp(r'1//[A-Za-z0-9._-]+'), '[REDACTED_REFRESH]');
    out = out.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/-]+=*', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    out = out.replaceAll(
      RegExp(
        r'(access_token|refresh_token|client_secret|id_token)\s*[:=]\s*[^\s,&"}]+',
        caseSensitive: false,
      ),
      r'$1=[REDACTED]',
    );
    return out;
  }

  @override
  String toString() =>
      'GoogleCalendarApiDataSource(hasAuthorizedToken: $hasAuthorizedToken, '
      'scopes: $calendarScopes)';

  bool get hasAuthorizedToken =>
      _cachedAccessToken != null &&
      _cachedAccessToken!.isNotEmpty &&
      (_cachedTokenExpiresAt == null ||
          DateTime.now().isBefore(_cachedTokenExpiresAt!));

  void cacheManualAccessToken(String token, {String? ownerId}) {
    _cachedAccessToken = token.trim();
    _cachedTokenOwnerId = ownerId?.trim();
    _cachedTokenExpiresAt = DateTime.now().add(const Duration(minutes: 50));
  }

  Future<void> revokeAndDisconnect({String? ownerId}) async {
    final prev = _cachedAccessToken;
    _cachedAccessToken = null;
    _cachedTokenOwnerId = null;
    _cachedTokenExpiresAt = null;
    if (prev != null &&
        prev.isNotEmpty &&
        !kIsWeb &&
        FirebaseConfig.isGoogleSignInInitialized) {
      try {
        await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(
          accessToken: prev,
        );
      } catch (_) {}
    }
  }

  Future<String> acquireAccessToken({
    bool interactive = true,
    String? manualTokenOverride,
    String? ownerId,
  }) async {
    final normalizedOwner = ownerId?.trim();
    if (normalizedOwner != null &&
        normalizedOwner.isNotEmpty &&
        _cachedTokenOwnerId != null &&
        _cachedTokenOwnerId != normalizedOwner) {
      _cachedAccessToken = null;
      _cachedTokenExpiresAt = null;
      _cachedTokenOwnerId = null;
    }

    if (manualTokenOverride != null && manualTokenOverride.trim().isNotEmpty) {
      cacheManualAccessToken(manualTokenOverride, ownerId: normalizedOwner);
      return _cachedAccessToken!;
    }

    if (hasAuthorizedToken) {
      return _cachedAccessToken!;
    }

    final overrideProvider = _tokenProviderOverride;
    if (overrideProvider != null) {
      final provided = await overrideProvider(interactive: interactive);
      if (provided != null && provided.isNotEmpty) {
        cacheManualAccessToken(provided, ownerId: normalizedOwner);
        return provided;
      }
      throw const AppException(
        code: 'AUTH_REQUIRED',
        message: 'Chưa cấp quyền kết nối Google Calendar.',
      );
    }

    // F18 / CAL-02: Authorize Google Calendar OAuth scopes strictly via GoogleSignIn.authorizationClient
    // across ALL platforms (including Web Google Identity Services TokenClient), never mutating
    // `_firebaseAuth` primary user state!
    try {
      await FirebaseConfig.ensureGoogleSignInInitialized();
      final headers = await GoogleSignIn.instance.authorizationClient
          .authorizationHeaders(calendarScopes, promptIfNecessary: interactive);
      final authHeader = headers?['Authorization'] ?? '';
      if (authHeader.startsWith('Bearer ')) {
        final token = authHeader.substring(7).trim();
        if (token.isNotEmpty) {
          cacheManualAccessToken(token, ownerId: normalizedOwner);
          return token;
        }
      }
      if (interactive) {
        final authz = await GoogleSignIn.instance.authorizationClient
            .authorizeScopes(calendarScopes);
        if (authz.accessToken.isNotEmpty) {
          cacheManualAccessToken(authz.accessToken, ownerId: normalizedOwner);
          return authz.accessToken;
        }
      }
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const AppException(
          code: 'AUTH_CANCELED',
          message: 'Bạn đã hủy cấp quyền kết nối Google Calendar.',
        );
      }
      throw AppException(
        code: 'GCAL_OAUTH_CONFIG',
        message:
            'Cần hoàn tất OAuth SHA-1 trên Firebase Cloud hoặc nhập OAuth Access Token để đồng bộ Google Calendar (${e.code.name}).',
      );
    } on MissingPluginException {
      throw const AppException(
        code: 'AUTH_REQUIRED',
        message: 'Chưa cấp quyền kết nối Google Calendar.',
      );
    } on UnimplementedError {
      throw const AppException(
        code: 'AUTH_REQUIRED',
        message: 'Chưa cấp quyền kết nối Google Calendar.',
      );
    }

    throw const AppException(
      code: 'AUTH_REQUIRED',
      message: 'Chưa cấp quyền OAuth cho Google Calendar API.',
    );
  }

  Map<String, String> _headers(String accessToken) => <String, String>{
    'Authorization': 'Bearer $accessToken',
    'Accept': 'application/json',
    'Content-Type': 'application/json; charset=utf-8',
  };

  Future<void> _invalidateIfUnauthorized(
    int statusCode,
    String accessToken,
  ) async {
    if (statusCode == 401) {
      _cachedAccessToken = null;
      _cachedTokenOwnerId = null;
      _cachedTokenExpiresAt = null;
      if (!kIsWeb && FirebaseConfig.isGoogleSignInInitialized) {
        try {
          await GoogleSignIn.instance.authorizationClient
              .clearAuthorizationToken(accessToken: accessToken);
        } catch (_) {}
      }
    }
  }

  /// `GET /users/me/calendarList` — includes BOTH writable AND read-only calendars,
  /// paginated across `nextPageToken` pages with infinite-loop protection.
  Future<List<ManagedCalendarEntity>> listCalendars({
    required String accessToken,
    required String ownerId,
  }) async {
    final result = <ManagedCalendarEntity>[];
    final seenPageTokens = <String>{};
    String? pageToken;
    var pages = 0;

    while (pages < 50) {
      pages++;
      final uri = Uri.parse('$baseUrl/users/me/calendarList').replace(
        queryParameters: <String, String>{
          'maxResults': '250',
          if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
        },
      );
      final resp = await _httpClient.get(uri, headers: _headers(accessToken));
      await _invalidateIfUnauthorized(resp.statusCode, accessToken);
      if (resp.statusCode != 200) {
        throw AppException(
          code: 'GCAL_API_ERROR',
          message: redactSensitiveTokens(
            'Google CalendarList trả mã lỗi HTTP ${resp.statusCode}.',
          ),
        );
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final rawItems = (data['items'] as List<dynamic>?) ?? const <dynamic>[];

      for (final item in rawItems) {
        if (item is! Map<String, dynamic>) continue;
        final gId = (item['id'] as String?) ?? '';
        if (gId.isEmpty) continue;
        final isPrimary = (item['primary'] as bool?) ?? false;
        final accessRole = ((item['accessRole'] as String?) ?? 'writer').trim();
        final isReadOnly =
            accessRole == 'reader' || accessRole == 'freeBusyReader';
        result.add(
          ManagedCalendarEntity(
            id: isPrimary ? 'primary' : _sanitizeDocId(gId),
            ownerId: ownerId,
            summary: (item['summary'] as String?) ?? 'Lịch Google',
            description: item['description'] as String?,
            timeZone: CalendarTimezoneEngine.normalizeTimeZone(
              item['timeZone'] as String?,
            ),
            colorHex: (item['backgroundColor'] as String?) ?? '#0B7A2A',
            isPrimary: isPrimary,
            isSelected: (item['selected'] as bool?) ?? true,
            isReadOnly: isReadOnly,
            source: CalendarProviderSource.googleCalendar,
            googleCalendarId: gId,
          ),
        );
      }

      final nextToken = data['nextPageToken'] as String?;
      if (nextToken == null ||
          nextToken.isEmpty ||
          !seenPageTokens.add(nextToken)) {
        break;
      }
      pageToken = nextToken;
    }
    return result;
  }

  /// `POST /calendars` — creates a new secondary Google Calendar on the user's account.
  Future<ManagedCalendarEntity> createSecondaryCalendar({
    required String accessToken,
    required String ownerId,
    required String summary,
    String? description,
    String timeZone = 'Asia/Ho_Chi_Minh',
    String colorHex = '#0B7A2A',
  }) async {
    final resp = await _httpClient.post(
      Uri.parse('$baseUrl/calendars'),
      headers: _headers(accessToken),
      body: jsonEncode(<String, dynamic>{
        'summary': summary,
        if (description != null && description.isNotEmpty)
          'description': description,
        'timeZone': timeZone,
      }),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AppException(
        code: 'GCAL_CREATE_CALENDAR_ERROR',
        message:
            'Không thể tạo bộ lịch trên Google Calendar (HTTP ${resp.statusCode}).',
      );
    }
    final body = jsonDecode(resp.body) as Map<String, dynamic>;
    final gId = (body['id'] as String?) ?? '';

    // Apply custom background color in CalendarList best-effort
    if (gId.isNotEmpty) {
      try {
        await _httpClient.patch(
          Uri.parse(
            '$baseUrl/users/me/calendarList/${Uri.encodeComponent(gId)}?colorRgbFormat=true',
          ),
          headers: _headers(accessToken),
          body: jsonEncode(<String, dynamic>{
            'backgroundColor': colorHex,
            'foregroundColor': '#ffffff',
          }),
        );
      } catch (_) {}
    }

    return ManagedCalendarEntity(
      id: _sanitizeDocId(gId),
      ownerId: ownerId,
      summary: (body['summary'] as String?) ?? summary,
      description: body['description'] as String?,
      timeZone: (body['timeZone'] as String?) ?? timeZone,
      colorHex: colorHex,
      isPrimary: false,
      isSelected: true,
      source: CalendarProviderSource.googleCalendar,
      googleCalendarId: gId,
    );
  }

  bool _lastDeleteCalendarWasNotFound = false;

  bool get lastDeleteCalendarWasNotFound => _lastDeleteCalendarWasNotFound;

  /// `DELETE /calendars/{calendarId}`
  Future<void> deleteSecondaryCalendar({
    required String accessToken,
    required String googleCalendarId,
  }) async {
    _lastDeleteCalendarWasNotFound = false;
    if (googleCalendarId == 'primary') return;
    final resp = await _httpClient.delete(
      Uri.parse('$baseUrl/calendars/${Uri.encodeComponent(googleCalendarId)}'),
      headers: _headers(accessToken),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode == 404 || resp.statusCode == 410) {
      _lastDeleteCalendarWasNotFound = true;
      return;
    }
    if (resp.statusCode != 204 && resp.statusCode != 200) {
      throw AppException(
        code: 'GCAL_DELETE_CALENDAR_ERROR',
        message: redactSensitiveTokens(
          'Không thể xóa bộ lịch trên Google Calendar (HTTP ${resp.statusCode}).',
        ),
      );
    }
  }

  /// `GET /calendars/{calendarId}/events` with incremental `syncToken` and
  /// single-retry recovery for `410 Gone` or invalid `syncToken` (`400`).
  Future<GoogleCalendarEventsDeltaPage> listEventsDelta({
    required String accessToken,
    required String googleCalendarId,
    String? syncToken,
    DateTime? fullSyncTimeMin,
    bool isResyncRetry = false,
  }) async {
    final encodedCalId = Uri.encodeComponent(googleCalendarId);
    final collected = <GoogleCalendarRemoteItem>[];
    final seenPageTokens = <String>{};
    String? pageToken;
    String? nextSyncToken;
    final usingIncremental = syncToken != null && syncToken.trim().isNotEmpty;
    var pages = 0;

    while (pages < 200) {
      pages++;
      final query = <String, String>{
        'singleEvents': 'false',
        'showDeleted': 'true',
        'maxResults': '250',
        if (pageToken != null) 'pageToken': pageToken,
      };
      if (usingIncremental) {
        query['syncToken'] = syncToken.trim();
      } else {
        final minDt =
            (fullSyncTimeMin ??
                    DateTime.now().subtract(const Duration(days: 90)))
                .toUtc();
        query['timeMin'] = minDt.toIso8601String();
      }

      final uri = Uri.parse(
        '$baseUrl/calendars/$encodedCalId/events',
      ).replace(queryParameters: query);
      final resp = await _httpClient.get(uri, headers: _headers(accessToken));
      await _invalidateIfUnauthorized(resp.statusCode, accessToken);

      // Google Calendar API spec: HTTP 410 Gone (or 400 invalid syncToken)
      // means syncToken expired/corrupted -> reset syncToken and perform ONE full resync!
      if ((resp.statusCode == 410 || resp.statusCode == 400) &&
          usingIncremental &&
          !isResyncRetry) {
        return listEventsDelta(
          accessToken: accessToken,
          googleCalendarId: googleCalendarId,
          syncToken: null,
          fullSyncTimeMin: fullSyncTimeMin,
          isResyncRetry: true,
        );
      }

      if (resp.statusCode != 200) {
        throw AppException(
          code: 'GCAL_LIST_EVENTS_ERROR',
          message: redactSensitiveTokens(
            'Lỗi đồng bộ danh sách sự kiện Google Calendar (HTTP ${resp.statusCode}).',
          ),
        );
      }

      final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
      final rawItems =
          (jsonMap['items'] as List<dynamic>?) ?? const <dynamic>[];
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          final parsed = _parseRemoteEvent(raw);
          if (parsed != null) collected.add(parsed);
        }
      }

      final nextToken = jsonMap['nextPageToken'] as String?;
      nextSyncToken = jsonMap['nextSyncToken'] as String? ?? nextSyncToken;
      if (nextToken == null ||
          nextToken.isEmpty ||
          !seenPageTokens.add(nextToken)) {
        break;
      }
      pageToken = nextToken;
    }

    return GoogleCalendarEventsDeltaPage(
      items: collected,
      nextSyncToken: nextSyncToken,
      usedIncrementalSyncToken: usingIncremental,
      recoveredFrom410Or400: isResyncRetry,
    );
  }

  /// `GET /calendars/{calendarId}/events/{eventId}` — fetches the authoritative
  /// remote event (used to resolve `412 Precondition Failed` ETag conflicts).
  /// Returns `null` when Google responds with `404` or `410`.
  Future<GoogleCalendarRemoteItem?> getEvent({
    required String accessToken,
    required String googleCalendarId,
    required String googleEventId,
  }) async {
    final encodedCalId = Uri.encodeComponent(googleCalendarId);
    final encodedEvId = Uri.encodeComponent(googleEventId);
    final resp = await _httpClient.get(
      Uri.parse('$baseUrl/calendars/$encodedCalId/events/$encodedEvId'),
      headers: _headers(accessToken),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode == 404 || resp.statusCode == 410) {
      return null;
    }
    if (resp.statusCode != 200) {
      throw AppException(
        code: 'GCAL_GET_EVENT_ERROR',
        message: redactSensitiveTokens(
          'Không thể đọc thông tin sự kiện trên Google Calendar (HTTP ${resp.statusCode}).',
        ),
      );
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) {
      throw const AppException(
        code: 'GCAL_GET_EVENT_ERROR',
        message: 'Phản hồi chi tiết sự kiện từ Google Calendar không hợp lệ.',
      );
    }
    final parsed = _parseRemoteEvent(decoded);
    if (parsed == null) {
      throw const AppException(
        code: 'GCAL_GET_EVENT_ERROR',
        message: 'Không thể phân tích chi tiết sự kiện từ Google Calendar.',
      );
    }
    return parsed;
  }

  /// `POST /calendars/{calendarId}/events`
  Future<({String googleEventId, String? etag})> insertEvent({
    required String accessToken,
    required String googleCalendarId,
    required CalendarEventEntity event,
  }) async {
    final encodedCalId = Uri.encodeComponent(googleCalendarId);
    final resp = await _httpClient.post(
      Uri.parse('$baseUrl/calendars/$encodedCalId/events'),
      headers: _headers(accessToken),
      body: jsonEncode(_toGoogleEventPayload(event)),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AppException(
        code: 'GCAL_INSERT_EVENT_ERROR',
        message:
            'Không thể đẩy sự kiện mới lên Google Calendar (HTTP ${resp.statusCode}).',
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (
      googleEventId: (data['id'] as String?) ?? '',
      etag: data['etag'] as String?,
    );
  }

  /// `PATCH /calendars/{calendarId}/events/{eventId}` with optimistic `If-Match`
  /// concurrency check (`412` -> [GoogleCalendarConflictException]) and fail-closed
  /// `404`/`410` remote-deletion protection (`allowExplicitRecreate: false` default).
  Future<({String googleEventId, String? etag})> patchEvent({
    required String accessToken,
    required String googleCalendarId,
    required String googleEventId,
    required CalendarEventEntity event,
    String? expectedEtag,
    bool allowExplicitRecreate = false,
  }) async {
    final encodedCalId = Uri.encodeComponent(googleCalendarId);
    final encodedEvId = Uri.encodeComponent(googleEventId);
    final rawEtag = (expectedEtag ?? event.googleEtag)?.trim();
    final headers = <String, String>{
      ..._headers(accessToken),
      if (rawEtag != null && rawEtag.isNotEmpty) 'If-Match': rawEtag,
    };
    final resp = await _httpClient.patch(
      Uri.parse('$baseUrl/calendars/$encodedCalId/events/$encodedEvId'),
      headers: headers,
      body: jsonEncode(_toGoogleEventPayload(event)),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode == 412) {
      throw GoogleCalendarConflictException(
        googleCalendarId: googleCalendarId,
        googleEventId: googleEventId,
        localEtag: rawEtag,
      );
    }
    if (resp.statusCode == 404 || resp.statusCode == 410) {
      if (allowExplicitRecreate) {
        return insertEvent(
          accessToken: accessToken,
          googleCalendarId: googleCalendarId,
          event: event,
        );
      }
      throw GoogleCalendarRemoteDeletedException(
        statusCode: resp.statusCode,
        googleCalendarId: googleCalendarId,
        googleEventId: googleEventId,
      );
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AppException(
        code: 'GCAL_PATCH_EVENT_ERROR',
        message:
            'Không thể cập nhật sự kiện trên Google Calendar (HTTP ${resp.statusCode}).',
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (
      googleEventId: (data['id'] as String?) ?? googleEventId,
      etag: data['etag'] as String?,
    );
  }

  /// `DELETE /calendars/{calendarId}/events/{eventId}` returning idempotent status.
  /// HTTP 404 / 410 are treated as already deleted (`alreadyNotFound: true`).
  Future<({bool deleted, bool alreadyNotFound})> deleteEventWithStatus({
    required String accessToken,
    required String googleCalendarId,
    required String googleEventId,
  }) async {
    final encodedCalId = Uri.encodeComponent(googleCalendarId);
    final encodedEvId = Uri.encodeComponent(googleEventId);
    final resp = await _httpClient.delete(
      Uri.parse('$baseUrl/calendars/$encodedCalId/events/$encodedEvId'),
      headers: _headers(accessToken),
    );
    await _invalidateIfUnauthorized(resp.statusCode, accessToken);
    if (resp.statusCode == 404 || resp.statusCode == 410) {
      return (deleted: true, alreadyNotFound: true);
    }
    if (resp.statusCode == 204 || resp.statusCode == 200) {
      return (deleted: true, alreadyNotFound: false);
    }
    throw AppException(
      code: 'GCAL_DELETE_EVENT_ERROR',
      message: redactSensitiveTokens(
        'Không thể xóa sự kiện trên Google Calendar (HTTP ${resp.statusCode}).',
      ),
    );
  }

  /// `DELETE /calendars/{calendarId}/events/{eventId}`
  Future<void> deleteEvent({
    required String accessToken,
    required String googleCalendarId,
    required String googleEventId,
  }) async {
    await deleteEventWithStatus(
      accessToken: accessToken,
      googleCalendarId: googleCalendarId,
      googleEventId: googleEventId,
    );
  }

  static Map<String, dynamic> _toGoogleEventPayload(CalendarEventEntity ev) {
    final rrule = ev.recurrence.toRruleString();
    final safeTz = CalendarTimezoneEngine.normalizeTimeZone(ev.timeZone);
    final Map<String, dynamic> startObj;
    final Map<String, dynamic> endObj;

    if (ev.isAllDay) {
      final startDate =
          ev.effectiveAllDayStartDate ??
          CalendarDateOnly.fromDateTime(ev.startsAt);
      final endDate =
          ev.effectiveAllDayEndDateExclusive ?? startDate.addDays(1);
      startObj = <String, dynamic>{'date': startDate.toIsoDateString()};
      endObj = <String, dynamic>{'date': endDate.toIsoDateString()};
    } else {
      startObj = <String, dynamic>{
        'dateTime': ev.startsAt.toUtc().toIso8601String(),
        'timeZone': safeTz,
      };
      endObj = <String, dynamic>{
        'dateTime': ev.endsAt.toUtc().toIso8601String(),
        'timeZone': safeTz,
      };
    }

    return <String, dynamic>{
      'summary': ev.title,
      if (ev.description != null) 'description': ev.description,
      if (ev.location != null) 'location': ev.location,
      'start': startObj,
      'end': endObj,
      'recurrence': rrule != null ? <String>[rrule] : <String>[],
      'reminders': <String, dynamic>{
        'useDefault': false,
        'overrides': <Map<String, dynamic>>[
          if (ev.reminderMinutesBefore > 0)
            <String, dynamic>{
              'method': 'popup',
              'minutes': ev.reminderMinutesBefore,
            },
        ],
      },
    };
  }

  static GoogleCalendarRemoteItem? _parseRemoteEvent(Map<String, dynamic> raw) {
    final gId = (raw['id'] as String?) ?? '';
    if (gId.isEmpty) return null;
    final status = (raw['status'] as String?) ?? 'confirmed';
    final updatedAt =
        DateTime.tryParse((raw['updated'] ?? '').toString())?.toUtc() ??
        DateTime.now().toUtc();

    if (status == 'cancelled') {
      final now = DateTime.now().toUtc();
      return GoogleCalendarRemoteItem(
        googleEventId: gId,
        status: 'cancelled',
        etag: raw['etag'] as String?,
        summary: '',
        startsAt: now,
        endsAt: now,
        isAllDay: false,
        timeZone: 'Asia/Ho_Chi_Minh',
        recurrence: CalendarRecurrenceRule.none,
        reminderMinutesBefore: 30,
        updatedAt: updatedAt,
      );
    }

    final startMap =
        (raw['start'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final endMap =
        (raw['end'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final startDateOnly = startMap['date'] as String?;
    final endDateOnly = endMap['date'] as String?;

    final isAllDay = startDateOnly != null && startDateOnly.isNotEmpty;
    DateTime startsAt;
    DateTime endsAt;
    String? normalizedAllDayStart;
    String? normalizedAllDayEndExclusive;

    if (isAllDay) {
      final startDate = CalendarDateOnly.tryParseIso(startDateOnly);
      if (startDate == null) return null;
      final parsedEndDate = CalendarDateOnly.tryParseIso(endDateOnly);
      final endExclusive =
          (parsedEndDate != null && parsedEndDate.isAfter(startDate))
          ? parsedEndDate
          : startDate.addDays(1);
      normalizedAllDayStart = startDate.toIsoDateString();
      normalizedAllDayEndExclusive = endExclusive.toIsoDateString();
      startsAt = startDate.toLocalMidnight();
      endsAt = endExclusive.toLocalMidnight();
    } else {
      final parsedStart = DateTime.tryParse(
        (startMap['dateTime'] ?? '').toString(),
      );
      if (parsedStart == null) return null;
      startsAt = parsedStart.toLocal();
      final endDtRaw = (endMap['dateTime'] ?? '').toString();
      if (endDtRaw.isNotEmpty) {
        final parsedEnd = DateTime.tryParse(endDtRaw);
        if (parsedEnd == null ||
            parsedEnd.toUtc().isBefore(parsedStart.toUtc())) {
          return null;
        }
        endsAt = parsedEnd.toLocal();
      } else {
        endsAt = startsAt.add(const Duration(hours: 1));
      }
    }

    CalendarRecurrenceRule recurrence = CalendarRecurrenceRule.none;
    final rawRecurrence = raw['recurrence'];
    if (rawRecurrence is Iterable) {
      for (final line in rawRecurrence) {
        final s = line.toString();
        if (s.toUpperCase().startsWith('RRULE:')) {
          recurrence = CalendarRecurrenceRule.fromRruleString(s);
          break;
        }
      }
    }

    var reminderMinutes = 30;
    final remindersMap = raw['reminders'];
    if (remindersMap is Map<String, dynamic>) {
      final overrides = remindersMap['overrides'];
      if (overrides is Iterable && overrides.isNotEmpty) {
        final first = overrides.first;
        if (first is Map<String, dynamic> && first['minutes'] is num) {
          reminderMinutes = (first['minutes'] as num).toInt().clamp(0, 40320);
        }
      }
    }

    return GoogleCalendarRemoteItem(
      googleEventId: gId,
      status: status,
      etag: raw['etag'] as String?,
      summary: (raw['summary'] as String?)?.trim().isNotEmpty == true
          ? (raw['summary'] as String).trim()
          : '(Sự kiện không tiêu đề)',
      description: raw['description'] as String?,
      location: raw['location'] as String?,
      startsAt: startsAt,
      endsAt: endsAt,
      isAllDay: isAllDay,
      allDayStartDate: normalizedAllDayStart,
      allDayEndDateExclusive: normalizedAllDayEndExclusive,
      timeZone: CalendarTimezoneEngine.normalizeTimeZone(
        startMap['timeZone'] as String?,
      ),
      recurrence: recurrence,
      reminderMinutesBefore: reminderMinutes,
      updatedAt: updatedAt,
    );
  }

  static String _sanitizeDocId(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return clean.isEmpty ? 'gcal_custom' : clean;
  }
}
