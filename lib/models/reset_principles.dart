import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/interval.dart';

DateTime nthBusinessDay(int year, int month, [int dayCount = 1]) {
  if (dayCount < 1) {
    throw ArgumentError("Der Wert für 'dayCount' muss mindestens 1 sein.");
  }
  
  DateTime currentDate = DateTime(year, month, 1);
  int businessDays = 0;

  while (businessDays < dayCount) {
    if (currentDate.weekday < 6) { // Montag bis Freitag sind Werktage
      businessDays++;
    }
    if (businessDays < dayCount) {
      currentDate = DateTime(currentDate.year, currentDate.month, currentDate.day + 1);
    }
  }
  return currentDate;
}

DateTime nthLastBusinessDay(int year, int month, [int dayCount = 1]) {
  if (dayCount < 1) {
    throw ArgumentError("Der Wert für 'dayCount' muss mindestens 1 sein.");
  }
  
  DateTime currentDate = (month == 12)
      ? DateTime(year + 1, 1, 0)
      : DateTime(year, month + 1, 0);

  int businessDays = 0;
  
  while (businessDays < dayCount) {
    if (currentDate.weekday < 6) {
      businessDays++;
    }
    if (businessDays < dayCount) {
      currentDate = DateTime(currentDate.year, currentDate.month, currentDate.day - 1);
    }
  }
  return currentDate;
}

DateTime nthDay(int year, int month, [int dayCount = 1]) {
  if (dayCount < 1) {
    throw ArgumentError("Der Wert für 'dayCount' muss mindestens 1 sein.");
  }
  return DateTime(year, month, dayCount);
}

DateTime nthLastDay(int year, int month, [int dayCount = 1]) {
  if (dayCount < 1) {
    throw ArgumentError("Der Wert für 'dayCount' muss mindestens 1 sein.");
  }
  
  return DateTime(year, month + 1, 1 - dayCount);
}

bool isSameDay(DateTime d1, DateTime d2) {
  return d1.year == d2.year && d1.month == d2.month && d1.day == d2.day;
}

DateTime getCreditCardStartDayLastMonth(Map<String, dynamic> resetInfo, int accountId) {
  DateTime today = DateTime.now();
  today = DateTime(today.year, today.month, 1);
  
  PBInterval adapt = getDateRangeForPrinciple(resetInfo, accountId, year: today.year, month: today.month, now: today);

  if (dateInRange(adapt, today)) {
    return adapt.start;
  } else if (dateBeforeRange(today, adapt.end)) {
    DateTime targetDay = subtractMonths(today, 1);
    return getDateRangeForPrinciple(resetInfo, accountId, year: today.year, month: today.month, now: targetDay).start;
  } else {
    DateTime targetDay = subtractMonths(today, -1);
    return getDateRangeForPrinciple(resetInfo, accountId, year: today.year, month: today.month, now: targetDay).start;
  }
}

List<PBInterval> getMultipleRanges(Map<String, dynamic> resetInfo, int count, DateTime firstDate, int accountId) {
  DateTime today = DateTime.now();
  bool include = true;

  List<PBInterval> result = [];

  for (int i = 0; i < count; i++) {
    if (!include) break;

    DateTime targetDay = subtractMonths(today, i);
    PBInterval range = getDateRangeForPrinciple(
      resetInfo,
      accountId,
      year: targetDay.year,
      month: targetDay.month,
      now: targetDay,
    );

    if (dateInOrAfterRange(firstDate, range.end)) {
      result.add(range);
    } else {
      include = false;
    }
  }

  return result;
}

DateTime subtractMonths(DateTime date, int months) {
  int year = date.year;
  int month = date.month - months;
  while (month <= 0) {
    year--;
    month += 12;
  }
  int day = date.day;
  int lastDayOfMonth = DateTime(year, month + 1, 0).day;
  if (day > lastDayOfMonth) {
    day = lastDayOfMonth;
  }
  return DateTime(year, month, day);
}

PBInterval getDateRangeForPrinciple(Map<String, dynamic> resetInfo, int accountId, {int? year, int? month, DateTime? now}) {
  DateTime today = now ?? DateTime.now();
  int targetYear = year ?? today.year;
  int targetMonth = month ?? today.month;

  String principle = resetInfo['principle'];
  int day = resetInfo['day'];

  if (principleWithoutDay.contains(principle)) {
    day = 1;
  }

  switch (principle) {
    case 'monthStart':
    case 'nthDayOfMonth':
      DateTime targetDate = nthDay(targetYear, targetMonth, day);
      return isSameDay(today, targetDate) || today.isAfter(targetDate)
          ? PBInterval({'start': targetDate, 'end': nthDay(targetYear, targetMonth + 1, day), 'accountId': accountId})
          : PBInterval({'start': nthDay(targetYear, targetMonth - 1, day), 'end': targetDate, 'accountId': accountId});
    
    case 'monthEnd':
    case 'nthLastDayOfMonth':
      DateTime targetDate = nthLastDay(targetYear, targetMonth, day);
      return isSameDay(today, targetDate) || today.isBefore(targetDate)
          ? PBInterval({'start': nthLastDay(targetYear, targetMonth - 1, day), 'end': targetDate, 'accountId': accountId})
          : PBInterval({'start': targetDate, 'end': nthLastDay(targetYear, targetMonth + 1, day), 'accountId': accountId});
    
    case 'firstBusinessDayOfMonth':
    case 'nthBusinessDayOfMonth':
      DateTime targetDate = nthBusinessDay(targetYear, targetMonth, day);
      return isSameDay(today, targetDate) || today.isAfter(targetDate)
          ? PBInterval({'start': targetDate, 'end': nthBusinessDay(targetYear, targetMonth + 1, day), 'accountId': accountId})
          : PBInterval({'start': nthBusinessDay(targetYear, targetMonth - 1, day), 'end': targetDate, 'accountId': accountId});
    
    case 'lastBusinessDayOfMonth':
    case 'nthLastBusinessDayOfMonth':
      DateTime targetDate = nthLastBusinessDay(targetYear, targetMonth, day);
      return isSameDay(today, targetDate) || today.isBefore(targetDate)
          ? PBInterval({'start': nthLastBusinessDay(targetYear, targetMonth - 1, day), 'end': targetDate, 'accountId': accountId})
          : PBInterval({'start': targetDate, 'end': nthLastBusinessDay(targetYear, targetMonth + 1, day), 'accountId': accountId});
    
    default:
      throw ArgumentError("Ungültiges Prinzip: $principle");
  }
}

/// The interval that is running at [now], for creating or updating the current
/// interval of an account.
///
/// For the principles that count from the end of the month,
/// [getDateRangeForPrinciple] still returns the interval that ended at midnight
/// when called on the reset day itself. In that case the following one is used.
PBInterval getCurrentRange(Map<String, dynamic> resetInfo, int accountId, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final range = getDateRangeForPrinciple(resetInfo, accountId, now: today);
  if (today.isBefore(range.end)) return range;

  final next = DateTime(range.end.year, range.end.month, range.end.day + 1);
  return getDateRangeForPrinciple(resetInfo, accountId, now: next);
}

DateTime getDateForPrinciple(String principle, int day, int targetYear, int targetMonth) {
  if (principleWithoutDay.contains(principle)) {
    day = 1;
  }

  switch (principle) {
    case 'monthStart':
    case 'nthDayOfMonth':
      return nthDay(targetYear, targetMonth, day);
    
    case 'monthEnd':
    case 'nthLastDayOfMonth':
      return nthLastDay(targetYear, targetMonth, day);
    
    case 'firstBusinessDayOfMonth':
    case 'nthBusinessDayOfMonth':
      return nthBusinessDay(targetYear, targetMonth, day);
    
    case 'lastBusinessDayOfMonth':
    case 'nthLastBusinessDayOfMonth':
      return nthLastBusinessDay(targetYear, targetMonth, day);
    
    default:
      throw ArgumentError("Ungültiges Prinzip: $principle");
  }
}

bool dateInOrAfterRange(DateTime date, DateTime rangeEnd) {
  return !rangeEnd.isBefore(date) && !date.isAtSameMomentAs(rangeEnd);
}

bool dateBeforeRange(DateTime date, DateTime rangeStart) {
  return date.isBefore(rangeStart);
}

bool dateAfterRange(PBInterval range, DateTime date) {
  return date.isAfter(range.end);
}

bool dateInRange(PBInterval range, DateTime date) {
  return (date.isAtSameMomentAs(range.start) || date.isAfter(range.start)) && (date.isAtSameMomentAs(range.end) || date.isBefore(range.end));
}