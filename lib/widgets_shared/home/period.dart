import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/interval.dart';

/// Days and names of a budget interval. Its end is the first day after it.
extension Period on PBInterval {
  DateTime get lastDay => DateUtils.addDaysToDate(end, end.hour == 0 && end.minute == 0 ? -1 : 0);

  int get days => _between(start, lastDay) + 1;

  bool contains(DateTime day) => !day.isBefore(start) && day.isBefore(end);

  /// Days that are left, [now] included.
  int daysLeft(DateTime now) => _between(now, lastDay) + 1;

  /// "Dezember", "Dezember 2025" or "15. Nov. – 14. Dez.".
  String label({DateTime? now}) {
    final locale = I18n.getLocaleString();
    final sameYear = lastDay.year == (now ?? DateTime.now()).year;
    if (start.day == 1 && DateUtils.isSameMonth(start, lastDay) && lastDay.day == DateUtils.getDaysInMonth(start.year, start.month)) {
      final format = sameYear ? DateFormat("LLLL", locale) : DateFormat.yMMMM(locale);
      return toBeginningOfSentenceCase(format.format(start), locale);
    }
    final last = sameYear ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale);
    final first = start.year == lastDay.year ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale);
    return "${first.format(start)} – ${last.format(lastDay)}";
  }
}

/// Calendar days, free of daylight saving time.
int _between(DateTime a, DateTime b) =>
  DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
