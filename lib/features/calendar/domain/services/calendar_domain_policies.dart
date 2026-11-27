import 'package:equatable/equatable.dart';

import '../../../../core/error/app_exception.dart';
import '../../../../core/error/failure.dart';
import '../entities/calendar_entities.dart';

/// Pure calendar date (`YYYY-MM-DD`) without time-of-day or timezone shift.
///
/// Used for RFC 5545 / Google Calendar v3 all-day events where `end` is exclusive.
class CalendarDateOnly extends Equatable
    implements Comparable<CalendarDateOnly> {
  final int year;
  final int month;
  final int day;

  const CalendarDateOnly(this.year, this.month, this.day);

  factory CalendarDateOnly.fromDateTime(DateTime dt) =>
      CalendarDateOnly(dt.year, dt.month, dt.day);

  static bool isLeapYear(int year) =>
      (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);

  static int daysInMonth(int year, int month) {
    return switch (month) {
      1 || 3 || 5 || 7 || 8 || 10 || 12 => 31,
      4 || 6 || 9 || 11 => 30,
      2 => isLeapYear(year) ? 29 : 28,
      _ => throw ArgumentError.value(month, 'month', 'Tháng không hợp lệ'),
    };
  }

  static bool isValidYmd(int year, int month, int day) {
    if (year < 1 || year > 9999 || month < 1 || month > 12 || day < 1) {
      return false;
    }
    return day <= daysInMonth(year, month);
  }

  static CalendarDateOnly? tryParseIso(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim();
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(clean);
    if (match == null) return null;
    final y = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2)!);
    final d = int.tryParse(match.group(3)!);
    if (y == null || m == null || d == null || !isValidYmd(y, m, d)) {
      return null;
    }
    return CalendarDateOnly(y, m, d);
  }

  String toIsoDateString() {
    final y = year.toString().padLeft(4, '0');
    final m = month.toString().padLeft(2, '0');
    final d = day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  DateTime toUtcMidnight() => DateTime.utc(year, month, day);

  DateTime toLocalMidnight() => DateTime(year, month, day);

  int get weekday => toUtcMidnight().weekday;

  CalendarDateOnly addDays(int days) {
    final shifted = DateTime.utc(year, month, day + days);
    return CalendarDateOnly(shifted.year, shifted.month, shifted.day);
  }

  CalendarDateOnly addMonthsClamped(int months) {
    final zeroBasedMonth = (month - 1) + months;
    final targetYear =
        year +
        (zeroBasedMonth >= 0
            ? zeroBasedMonth ~/ 12
            : ((zeroBasedMonth + 1) ~/ 12) - 1);
    final targetMonth = ((zeroBasedMonth % 12) + 12) % 12 + 1;
    final maxDay = daysInMonth(targetYear, targetMonth);
    final targetDay = day > maxDay ? maxDay : day;
    return CalendarDateOnly(targetYear, targetMonth, targetDay);
  }

  CalendarDateOnly addYearsClamped(int years) {
    final targetYear = year + years;
    final maxDay = daysInMonth(targetYear, month);
    final targetDay = day > maxDay ? maxDay : day;
    return CalendarDateOnly(targetYear, month, targetDay);
  }

  int differenceInDays(CalendarDateOnly other) =>
      toUtcMidnight().difference(other.toUtcMidnight()).inDays;

  bool isBefore(CalendarDateOnly other) => compareTo(other) < 0;

  bool isAfter(CalendarDateOnly other) => compareTo(other) > 0;

  @override
  int compareTo(CalendarDateOnly other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  List<Object?> get props => [year, month, day];
}

enum _DstRuleFamily { none, us2007Plus, euUtc, australiaSouthEast }

class _TimezoneRule {
  final int standardOffsetMinutes;
  final int dstOffsetMinutes;
  final _DstRuleFamily dstRule;

  const _TimezoneRule({
    required this.standardOffsetMinutes,
    this.dstOffsetMinutes = 0,
    this.dstRule = _DstRuleFamily.none,
  });
}

/// Pure-Dart IANA timezone validator, UTC <-> wall-clock converter, and DST helper.
abstract final class CalendarTimezoneEngine {
  static const String defaultTimeZone = 'Asia/Ho_Chi_Minh';

  static final RegExp _ianaFormatRegex = RegExp(
    r'^(?:UTC|GMT|Etc/UTC|Etc/GMT(?:[+-]\d{1,2})?|[A-Za-z][A-Za-z0-9_+-]*(?:/[A-Za-z0-9_+-]+){1,2})$',
  );

  static const Map<String, _TimezoneRule> _knownRules = <String, _TimezoneRule>{
    'UTC': _TimezoneRule(standardOffsetMinutes: 0),
    'Etc/UTC': _TimezoneRule(standardOffsetMinutes: 0),
    'GMT': _TimezoneRule(standardOffsetMinutes: 0),
    'Etc/GMT': _TimezoneRule(standardOffsetMinutes: 0),
    'Asia/Ho_Chi_Minh': _TimezoneRule(standardOffsetMinutes: 7 * 60),
    'Asia/Saigon': _TimezoneRule(standardOffsetMinutes: 7 * 60),
    'Asia/Bangkok': _TimezoneRule(standardOffsetMinutes: 7 * 60),
    'Asia/Jakarta': _TimezoneRule(standardOffsetMinutes: 7 * 60),
    'Asia/Singapore': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Kuala_Lumpur': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Manila': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Shanghai': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Taipei': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Hong_Kong': _TimezoneRule(standardOffsetMinutes: 8 * 60),
    'Asia/Tokyo': _TimezoneRule(standardOffsetMinutes: 9 * 60),
    'Asia/Seoul': _TimezoneRule(standardOffsetMinutes: 9 * 60),
    'Asia/Kolkata': _TimezoneRule(standardOffsetMinutes: 5 * 60 + 30),
    'Asia/Calcutta': _TimezoneRule(standardOffsetMinutes: 5 * 60 + 30),
    'Asia/Dubai': _TimezoneRule(standardOffsetMinutes: 4 * 60),
    'America/New_York': _TimezoneRule(
      standardOffsetMinutes: -5 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'America/Toronto': _TimezoneRule(
      standardOffsetMinutes: -5 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'America/Chicago': _TimezoneRule(
      standardOffsetMinutes: -6 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'America/Denver': _TimezoneRule(
      standardOffsetMinutes: -7 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'America/Los_Angeles': _TimezoneRule(
      standardOffsetMinutes: -8 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'America/Vancouver': _TimezoneRule(
      standardOffsetMinutes: -8 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.us2007Plus,
    ),
    'Europe/London': _TimezoneRule(
      standardOffsetMinutes: 0,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Dublin': _TimezoneRule(
      standardOffsetMinutes: 0,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Berlin': _TimezoneRule(
      standardOffsetMinutes: 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Paris': _TimezoneRule(
      standardOffsetMinutes: 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Rome': _TimezoneRule(
      standardOffsetMinutes: 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Madrid': _TimezoneRule(
      standardOffsetMinutes: 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Amsterdam': _TimezoneRule(
      standardOffsetMinutes: 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Europe/Athens': _TimezoneRule(
      standardOffsetMinutes: 2 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.euUtc,
    ),
    'Australia/Sydney': _TimezoneRule(
      standardOffsetMinutes: 10 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.australiaSouthEast,
    ),
    'Australia/Melbourne': _TimezoneRule(
      standardOffsetMinutes: 10 * 60,
      dstOffsetMinutes: 60,
      dstRule: _DstRuleFamily.australiaSouthEast,
    ),
  };

  static bool isValidIanaTimeZone(String? tz) {
    if (tz == null) return false;
    final trimmed = tz.trim();
    if (trimmed.isEmpty || trimmed.length > 64) return false;
    if (trimmed.contains('..') || trimmed.contains(' ')) return false;
    return _ianaFormatRegex.hasMatch(trimmed);
  }

  static String normalizeTimeZone(
    String? tz, {
    String fallback = defaultTimeZone,
  }) {
    if (tz == null) return fallback;
    final clean = tz.trim();
    if (clean.isEmpty) return fallback;
    return isValidIanaTimeZone(clean) ? clean : fallback;
  }

  static bool supportsKnownOffsetCalculation(String tz) =>
      _knownRules.containsKey(tz.trim());

  static DateTime _nthSundayOfMonthUtc(int year, int month, int nth) {
    final first = DateTime.utc(year, month, 1);
    final offsetToSunday = (DateTime.sunday - first.weekday + 7) % 7;
    return DateTime.utc(year, month, 1 + offsetToSunday + (nth - 1) * 7);
  }

  static DateTime _lastSundayOfMonthUtc(int year, int month) {
    final lastDay = CalendarDateOnly.daysInMonth(year, month);
    final last = DateTime.utc(year, month, lastDay);
    final backToSunday = (last.weekday - DateTime.sunday + 7) % 7;
    return DateTime.utc(year, month, lastDay - backToSunday);
  }

  static bool _isInDstAtUtc(_TimezoneRule rule, DateTime utcInstant) {
    final u = utcInstant.toUtc();
    switch (rule.dstRule) {
      case _DstRuleFamily.none:
        return false;
      case _DstRuleFamily.us2007Plus:
        final springLocalDay = _nthSundayOfMonthUtc(u.year, 3, 2);
        final springUtc = DateTime.utc(
          springLocalDay.year,
          springLocalDay.month,
          springLocalDay.day,
          2,
        ).subtract(Duration(minutes: rule.standardOffsetMinutes));
        final fallLocalDay = _nthSundayOfMonthUtc(u.year, 11, 1);
        final fallUtc =
            DateTime.utc(
              fallLocalDay.year,
              fallLocalDay.month,
              fallLocalDay.day,
              2,
            ).subtract(
              Duration(
                minutes: rule.standardOffsetMinutes + rule.dstOffsetMinutes,
              ),
            );
        return !u.isBefore(springUtc) && u.isBefore(fallUtc);
      case _DstRuleFamily.euUtc:
        final springDay = _lastSundayOfMonthUtc(u.year, 3);
        final springUtc = DateTime.utc(
          springDay.year,
          springDay.month,
          springDay.day,
          1,
        );
        final fallDay = _lastSundayOfMonthUtc(u.year, 10);
        final fallUtc = DateTime.utc(
          fallDay.year,
          fallDay.month,
          fallDay.day,
          1,
        );
        return !u.isBefore(springUtc) && u.isBefore(fallUtc);
      case _DstRuleFamily.australiaSouthEast:
        final fallDay = _lastSundayOfMonthUtc(u.year, 4);
        final firstAprSunday = _nthSundayOfMonthUtc(u.year, 4, 1);
        final endDstDay = firstAprSunday;
        final endDstUtc =
            DateTime.utc(
              endDstDay.year,
              endDstDay.month,
              endDstDay.day,
              3,
            ).subtract(
              Duration(
                minutes: rule.standardOffsetMinutes + rule.dstOffsetMinutes,
              ),
            );
        final startDstDay = _nthSundayOfMonthUtc(u.year, 10, 1);
        final startDstUtc = DateTime.utc(
          startDstDay.year,
          startDstDay.month,
          startDstDay.day,
          2,
        ).subtract(Duration(minutes: rule.standardOffsetMinutes));
        // Ignore unused fallDay lint by keeping southern-hemisphere clarity.
        assert(fallDay.year == u.year);
        return u.isBefore(endDstUtc) || !u.isBefore(startDstUtc);
    }
  }

  static Duration? offsetForUtcInstant(
    String ianaTimeZone,
    DateTime utcInstant,
  ) {
    final rule = _knownRules[ianaTimeZone.trim()];
    if (rule == null) return null;
    final inDst = _isInDstAtUtc(rule, utcInstant);
    return Duration(
      minutes: rule.standardOffsetMinutes + (inDst ? rule.dstOffsetMinutes : 0),
    );
  }

  /// Resolves a zoned wall-clock date/time into the true UTC instant, handling
  /// DST spring-forward gaps and fall-back overlaps deterministically.
  static DateTime utcInstantFromWallClock({
    required String ianaTimeZone,
    required int year,
    required int month,
    required int day,
    required int hour,
    required int minute,
    int second = 0,
  }) {
    final rule = _knownRules[ianaTimeZone.trim()];
    final naiveUtc = DateTime.utc(year, month, day, hour, minute, second);
    if (rule == null) {
      return DateTime(year, month, day, hour, minute, second).toUtc();
    }
    final standardCandidate = naiveUtc.subtract(
      Duration(minutes: rule.standardOffsetMinutes),
    );
    if (rule.dstRule == _DstRuleFamily.none || rule.dstOffsetMinutes == 0) {
      return standardCandidate;
    }
    final dstCandidate = naiveUtc.subtract(
      Duration(minutes: rule.standardOffsetMinutes + rule.dstOffsetMinutes),
    );
    // Standard instant evaluates inside DST during spring-forward or unambiguous DST.
    if (_isInDstAtUtc(rule, dstCandidate) &&
        !_isInDstAtUtc(rule, standardCandidate)) {
      // Ambiguous fall-back fold or valid DST: return earlier instant (DST) consistently.
      return dstCandidate;
    }
    if (_isInDstAtUtc(rule, dstCandidate)) {
      return dstCandidate;
    }
    if (_isInDstAtUtc(rule, standardCandidate)) {
      // Non-existent spring-forward hour (e.g. 02:30 US): advance past gap.
      return standardCandidate;
    }
    return standardCandidate;
  }

  /// Converts a UTC instant into wall-clock fields (`DateTime.utc(...)` carrying
  /// wall-clock Y/M/D/H/M/S in `ianaTimeZone` for timezone-agnostic math).
  static DateTime wallClockViewInZone(DateTime instant, String ianaTimeZone) {
    final utc = instant.toUtc();
    final offset = offsetForUtcInstant(ianaTimeZone, utc);
    if (offset == null) {
      final local = instant.toLocal();
      return DateTime.utc(
        local.year,
        local.month,
        local.day,
        local.hour,
        local.minute,
        local.second,
      );
    }
    return utc.add(offset);
  }

  /// Advances a timed recurring instant by calendar wall-clock steps so DST changes
  /// preserve the event's local hour and minute (and clamp day 29..31 on short months).
  static DateTime stepRecurringInstant({
    required DateTime current,
    required RecurrenceFrequency frequency,
    required int interval,
    String? ianaTimeZone,
  }) {
    final safeInterval = interval < 1 ? 1 : interval;
    final useZone =
        ianaTimeZone != null && supportsKnownOffsetCalculation(ianaTimeZone);
    if (useZone) {
      final wall = wallClockViewInZone(current, ianaTimeZone);
      final baseDate = CalendarDateOnly(wall.year, wall.month, wall.day);
      final nextDate = switch (frequency) {
        RecurrenceFrequency.daily => baseDate.addDays(safeInterval),
        RecurrenceFrequency.weekly => baseDate.addDays(7 * safeInterval),
        RecurrenceFrequency.monthly => baseDate.addMonthsClamped(safeInterval),
        RecurrenceFrequency.yearly => baseDate.addYearsClamped(safeInterval),
        RecurrenceFrequency.none => baseDate.addDays(1),
      };
      final nextUtc = utcInstantFromWallClock(
        ianaTimeZone: ianaTimeZone,
        year: nextDate.year,
        month: nextDate.month,
        day: nextDate.day,
        hour: wall.hour,
        minute: wall.minute,
        second: wall.second,
      );
      return current.isUtc ? nextUtc : nextUtc.toLocal();
    }

    final baseDate = CalendarDateOnly.fromDateTime(current);
    final nextDate = switch (frequency) {
      RecurrenceFrequency.daily => baseDate.addDays(safeInterval),
      RecurrenceFrequency.weekly => baseDate.addDays(7 * safeInterval),
      RecurrenceFrequency.monthly => baseDate.addMonthsClamped(safeInterval),
      RecurrenceFrequency.yearly => baseDate.addYearsClamped(safeInterval),
      RecurrenceFrequency.none => baseDate.addDays(1),
    };
    return current.isUtc
        ? DateTime.utc(
            nextDate.year,
            nextDate.month,
            nextDate.day,
            current.hour,
            current.minute,
            current.second,
            current.millisecond,
            current.microsecond,
          )
        : DateTime(
            nextDate.year,
            nextDate.month,
            nextDate.day,
            current.hour,
            current.minute,
            current.second,
            current.millisecond,
            current.microsecond,
          );
  }
}

/// Result of fail-closed temporal & metadata normalization for calendar events.
class CalendarNormalizedSpan extends Equatable {
  final bool isAllDay;
  final String timeZone;
  final CalendarDateOnly? allDayStartDate;
  final CalendarDateOnly? allDayEndDateExclusive;
  final DateTime startsAtUtc;
  final DateTime endsAtUtc;
  final DateTime localStartsAt;
  final DateTime localEndsAt;

  const CalendarNormalizedSpan({
    required this.isAllDay,
    required this.timeZone,
    this.allDayStartDate,
    this.allDayEndDateExclusive,
    required this.startsAtUtc,
    required this.endsAtUtc,
    required this.localStartsAt,
    required this.localEndsAt,
  });

  int get allDaySpanDays {
    if (!isAllDay ||
        allDayStartDate == null ||
        allDayEndDateExclusive == null) {
      return 0;
    }
    return allDayEndDateExclusive!.differenceInDays(allDayStartDate!);
  }

  @override
  List<Object?> get props => [
    isAllDay,
    timeZone,
    allDayStartDate,
    allDayEndDateExclusive,
    startsAtUtc,
    endsAtUtc,
    localStartsAt,
    localEndsAt,
  ];
}

abstract final class CalendarTemporalValidator {
  static Result<CalendarNormalizedSpan> validateAndNormalize({
    required DateTime startsAt,
    required DateTime endsAt,
    required bool isAllDay,
    String timeZone = CalendarTimezoneEngine.defaultTimeZone,
    CalendarDateOnly? explicitAllDayStartDate,
    CalendarDateOnly? explicitAllDayEndDateExclusive,
    int reminderMinutesBefore = 30,
  }) {
    final cleanTz = timeZone.trim();
    if (!CalendarTimezoneEngine.isValidIanaTimeZone(cleanTz)) {
      return const Err(
        ValidationFailure(
          message: 'Múi giờ IANA không hợp lệ (ví dụ: Asia/Ho_Chi_Minh).',
        ),
      );
    }
    if (reminderMinutesBefore < 0 || reminderMinutesBefore > 40320) {
      return const Err(
        ValidationFailure(
          message: 'Thời gian nhắc nhở phải nằm trong khoảng 0 đến 28 ngày.',
        ),
      );
    }

    if (isAllDay) {
      if (explicitAllDayStartDate != null &&
          explicitAllDayEndDateExclusive != null) {
        if (!explicitAllDayEndDateExclusive.isAfter(explicitAllDayStartDate)) {
          return const Err(
            ValidationFailure(
              message:
                  'Ngày kết thúc (exclusive) của sự kiện cả ngày phải sau ngày bắt đầu.',
            ),
          );
        }
        final startLocal = explicitAllDayStartDate.toLocalMidnight();
        final endLocal = explicitAllDayEndDateExclusive.toLocalMidnight();
        return Success(
          CalendarNormalizedSpan(
            isAllDay: true,
            timeZone: cleanTz,
            allDayStartDate: explicitAllDayStartDate,
            allDayEndDateExclusive: explicitAllDayEndDateExclusive,
            startsAtUtc: explicitAllDayStartDate.toUtcMidnight(),
            endsAtUtc: explicitAllDayEndDateExclusive.toUtcMidnight(),
            localStartsAt: startLocal,
            localEndsAt: endLocal,
          ),
        );
      }

      if (endsAt.isBefore(startsAt)) {
        return const Err(
          ValidationFailure(
            message: 'Thời gian kết thúc không được trước thời gian bắt đầu.',
          ),
        );
      }

      final startDate = CalendarDateOnly.fromDateTime(startsAt);
      final startsMidnight = DateTime(
        startsAt.year,
        startsAt.month,
        startsAt.day,
      );
      final endsIsExclusiveMidnight =
          endsAt.hour == 0 &&
          endsAt.minute == 0 &&
          endsAt.second == 0 &&
          endsAt.millisecond == 0 &&
          endsAt.microsecond == 0 &&
          endsAt.isAfter(startsMidnight);

      final endExclusive = endsIsExclusiveMidnight
          ? CalendarDateOnly.fromDateTime(endsAt)
          : CalendarDateOnly.fromDateTime(endsAt).addDays(1);

      if (!endExclusive.isAfter(startDate)) {
        return const Err(
          ValidationFailure(
            message: 'Ngày kết thúc sự kiện cả ngày không hợp lệ.',
          ),
        );
      }

      return Success(
        CalendarNormalizedSpan(
          isAllDay: true,
          timeZone: cleanTz,
          allDayStartDate: startDate,
          allDayEndDateExclusive: endExclusive,
          startsAtUtc: startDate.toUtcMidnight(),
          endsAtUtc: endExclusive.toUtcMidnight(),
          localStartsAt: startDate.toLocalMidnight(),
          localEndsAt: endExclusive.toLocalMidnight(),
        ),
      );
    }

    // Timed event validation (allows overnight events spanning midnight,
    // rejects end < start).
    if (endsAt.isBefore(startsAt)) {
      return const Err(
        ValidationFailure(
          message: 'Thời gian kết thúc không được trước thời gian bắt đầu.',
        ),
      );
    }

    final startUtc = startsAt.toUtc();
    final endUtc = endsAt.toUtc();
    if (endUtc.isBefore(startUtc)) {
      return const Err(
        ValidationFailure(
          message: 'Thời điểm kết thúc UTC không được trước thời điểm bắt đầu.',
        ),
      );
    }

    return Success(
      CalendarNormalizedSpan(
        isAllDay: false,
        timeZone: cleanTz,
        allDayStartDate: null,
        allDayEndDateExclusive: null,
        startsAtUtc: startUtc,
        endsAtUtc: endUtc,
        localStartsAt: startUtc.toLocal(),
        localEndsAt: endUtc.toLocal(),
      ),
    );
  }
}

enum CalendarReminderKind {
  eventReminder('evt'),
  beforeEvent('pre'),
  snooze('snz'),
  taskReminder('tsk');

  final String code;
  const CalendarReminderKind(this.code);
}

/// Deterministic UID-scoped + eventId + occurrence + kind alarm identifier
/// preventing cross-account overwrites and recurring occurrence collisions.
abstract final class CalendarAlarmId {
  static int _fnv1a32(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static String _sanitizeSegment(String raw, {int maxLen = 28}) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (cleaned.isEmpty) return 'none';
    if (cleaned.length <= maxLen) return cleaned;
    final h = _fnv1a32(raw).toRadixString(16).padLeft(7, '0');
    return '${cleaned.substring(0, maxLen - 8)}_$h';
  }

  static String occurrenceKey(DateTime? occurrenceStart) {
    if (occurrenceStart == null) return 'single';
    final u = occurrenceStart.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    final h = u.hour.toString().padLeft(2, '0');
    final min = u.minute.toString().padLeft(2, '0');
    return '$y$m${d}T$h${min}Z';
  }

  static String forEvent({
    required String uid,
    required String eventId,
    DateTime? occurrenceStart,
    CalendarReminderKind kind = CalendarReminderKind.eventReminder,
  }) {
    final safeUid = _sanitizeSegment(uid, maxLen: 20);
    final uidHash = _fnv1a32(uid.trim()).toRadixString(16).padLeft(7, '0');
    final safeEvent = _sanitizeSegment(eventId, maxLen: 36);
    final occ = occurrenceKey(occurrenceStart);
    return 'calrm_${safeUid}_${uidHash}_${safeEvent}_${occ}_${kind.code}';
  }

  static String legacyId(String eventId) => eventId.trim();

  static int stableIntRequestCode(String alarmId) => _fnv1a32(alarmId);
}

enum CalendarConflictAction {
  unchanged,
  acceptRemote,
  acceptRemoteDelete,
  keepLocalPendingDelete,
  keepLocalUpload,
  acceptRemoteConflictResolved,
  keepLocalUploadConflictResolved,
}

class CalendarConflictResolution extends Equatable {
  final CalendarConflictAction action;
  final String reason;

  const CalendarConflictResolution({
    required this.action,
    required this.reason,
  });

  @override
  List<Object?> get props => [action, reason];
}

/// Deterministic ETag + `updatedAtUtc` conflict resolver for two-way Google Calendar sync.
abstract final class CalendarSyncConflictResolver {
  static CalendarConflictResolution resolve({
    required CalendarEventEntity? local,
    required String? remoteEtag,
    required DateTime? remoteUpdatedAtUtc,
    required bool remoteDeleted,
  }) {
    if (local == null) {
      return remoteDeleted
          ? const CalendarConflictResolution(
              action: CalendarConflictAction.unchanged,
              reason: 'Sự kiện mới từ xa đã bị hủy, bỏ qua.',
            )
          : const CalendarConflictResolution(
              action: CalendarConflictAction.acceptRemote,
              reason: 'Sự kiện mới từ Google Calendar.',
            );
    }

    if (local.syncStatus == CalendarSyncStatus.pendingDelete) {
      return const CalendarConflictResolution(
        action: CalendarConflictAction.keepLocalPendingDelete,
        reason: 'Bản ghi cục bộ đang chờ xóa, không khôi phục ngược.',
      );
    }

    final localIsDirty = local.syncStatus == CalendarSyncStatus.pendingUpload;
    final cleanLocalEtag = local.googleEtag?.trim();
    final cleanRemoteEtag = remoteEtag?.trim();
    final sameEtag =
        cleanLocalEtag != null &&
        cleanLocalEtag.isNotEmpty &&
        cleanRemoteEtag != null &&
        cleanRemoteEtag.isNotEmpty &&
        cleanLocalEtag == cleanRemoteEtag;

    if (!localIsDirty) {
      if (remoteDeleted) {
        return const CalendarConflictResolution(
          action: CalendarConflictAction.acceptRemoteDelete,
          reason: 'Sự kiện đã bị hủy trên Google Calendar.',
        );
      }
      if (sameEtag && local.syncStatus == CalendarSyncStatus.synced) {
        return const CalendarConflictResolution(
          action: CalendarConflictAction.unchanged,
          reason: 'ETag trùng khớp và bản cục bộ không thay đổi.',
        );
      }
      return const CalendarConflictResolution(
        action: CalendarConflictAction.acceptRemote,
        reason: 'Cập nhật thay đổi từ Google Calendar.',
      );
    }

    // Dirty local record vs remote change/deletion.
    final localUpdatedUtc = local.updatedAt?.toUtc();
    final remoteUpdated = remoteUpdatedAtUtc?.toUtc();

    if (remoteDeleted) {
      if (remoteUpdated != null &&
          localUpdatedUtc != null &&
          remoteUpdated.isAfter(localUpdatedUtc)) {
        return const CalendarConflictResolution(
          action: CalendarConflictAction.acceptRemoteDelete,
          reason: 'Bản xóa từ xa mới hơn bản sửa cục bộ.',
        );
      }
      return const CalendarConflictResolution(
        action: CalendarConflictAction.keepLocalUpload,
        reason: 'Bản sửa cục bộ mới hơn nên giữ lại để đồng bộ.',
      );
    }

    if (sameEtag) {
      return const CalendarConflictResolution(
        action: CalendarConflictAction.keepLocalUpload,
        reason: 'ETag chưa đổi trên máy chủ, đẩy thay đổi cục bộ.',
      );
    }

    if (remoteUpdated != null &&
        (localUpdatedUtc == null || remoteUpdated.isAfter(localUpdatedUtc))) {
      return const CalendarConflictResolution(
        action: CalendarConflictAction.acceptRemoteConflictResolved,
        reason: 'Xung đột ETag: bản cập nhật trên Google mới hơn cục bộ.',
      );
    }

    return const CalendarConflictResolution(
      action: CalendarConflictAction.keepLocalUploadConflictResolved,
      reason: 'Xung đột ETag: bản sửa cục bộ mới hơn hoặc đồng thời.',
    );
  }
}

/// Pure-Dart chunked Firestore WriteBatch planner (`<= 400` ops per commit).
abstract final class CalendarBatchPlanner {
  static const int defaultMaxBatchOps = 400;

  static List<List<T>> chunk<T>(
    List<T> items, {
    int maxBatchOps = defaultMaxBatchOps,
  }) {
    if (items.isEmpty) return const <List<Never>>[];
    final effectiveSize = maxBatchOps.clamp(1, 499);
    final chunks = <List<T>>[];
    for (var i = 0; i < items.length; i += effectiveSize) {
      final end = (i + effectiveSize > items.length)
          ? items.length
          : i + effectiveSize;
      chunks.add(items.sublist(i, end));
    }
    return chunks;
  }
}

/// Detailed outcome of a calendar/event delete saga supporting partial-failure retry.
class CalendarDeleteSagaReport extends Equatable {
  final String operationId;
  final String calendarId;
  final int totalEventsRequested;
  final List<String> deletedLocalEventIds;
  final List<String> remainingLocalEventIds;
  final List<String> deletedRemoteEventIds;
  final List<String> failedRemoteEventIds;
  final int remoteIdempotentNotFoundCount;
  final int batchesCommitted;
  final bool calendarDeletedLocally;
  final bool remoteCalendarDeleted;
  final bool localOnlyDisconnected;
  final String? errorMessageRedacted;

  const CalendarDeleteSagaReport({
    required this.operationId,
    required this.calendarId,
    required this.totalEventsRequested,
    this.deletedLocalEventIds = const <String>[],
    this.remainingLocalEventIds = const <String>[],
    this.deletedRemoteEventIds = const <String>[],
    this.failedRemoteEventIds = const <String>[],
    this.remoteIdempotentNotFoundCount = 0,
    this.batchesCommitted = 0,
    this.calendarDeletedLocally = false,
    this.remoteCalendarDeleted = false,
    this.localOnlyDisconnected = false,
    this.errorMessageRedacted,
  });

  bool get isPartialFailure =>
      remainingLocalEventIds.isNotEmpty ||
      failedRemoteEventIds.isNotEmpty ||
      !calendarDeletedLocally;

  bool get isCompletedCleanly => !isPartialFailure;

  @override
  List<Object?> get props => [
    operationId,
    calendarId,
    totalEventsRequested,
    deletedLocalEventIds,
    remainingLocalEventIds,
    deletedRemoteEventIds,
    failedRemoteEventIds,
    remoteIdempotentNotFoundCount,
    batchesCommitted,
    calendarDeletedLocally,
    remoteCalendarDeleted,
    localOnlyDisconnected,
    errorMessageRedacted,
  ];
}
