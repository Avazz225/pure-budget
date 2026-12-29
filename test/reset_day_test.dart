import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/reset_principles.dart';
import 'package:jne_household_app/services/background_jobs.dart';

import 'helpers/test_database.dart';

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  Future<int> addAccount(String principle, {double income = 0}) =>
      DatabaseHelper().genericInsert('bankaccounts', {
        'name': 'Account',
        'balance': 0.0,
        'income': income,
        'description': '',
        'budgetResetPrinciple': principle,
        'budgetResetDay': 3,
      });

  group('getCurrentRange', () {
    for (final principle in availablePrinciples) {
      test('$principle: contains today and joins up, on every day of three years', () {
        final info = {'principle': principle, 'day': 3};
        var previous = getCurrentRange(info, 1, now: DateTime(2026, 1, 1, 10));
        for (var day = 1; day < 3 * 365; day++) {
          final now = DateTime(2026, 1, 1 + day, 10);
          final range = getCurrentRange(info, 1, now: now);
          expect(now.isBefore(range.end), isTrue, reason: '$now is past ${range.end}');
          expect(now.isBefore(range.start), isFalse, reason: '$now is before ${range.start}');
          if (range.start != previous.start) {
            expect(formatForSqlite(range.start), formatForSqlite(previous.end), reason: 'gap at $now');
          }
          previous = range;
        }
      });
    }
  });

  test('rollover works on the reset day of a month-end account (Dec 31)', () async {
    final id = await addAccount('monthEnd', income: 1000);
    final oldId = await DatabaseHelper().genericInsert('intervals', {
      'start': '2026-11-30 00:00:00',
      'end': '2026-12-31 00:00:00',
      'accountId': id,
    });
    await DatabaseHelper().genericInsert('realizedBankaccounts',
        {'intervalId': oldId, 'accountId': id, 'income': 1000.0, 'balance': 0.0});

    final now = DateTime(2026, 12, 31, 9);
    final account = (await DatabaseHelper().getBankAccounts(null)).where((a) => a.id == id).toList();
    expect(await backgroundJobs(bankAccounts: account, now: now), isTrue);
    expect(await backgroundJobs(bankAccounts: account, now: now), isFalse, reason: 'must not roll over twice');

    final db = await DatabaseHelper().database;
    final rows = await db.query('intervals', where: 'accountId = ?', whereArgs: [id], orderBy: 'id');
    expect(rows, hasLength(2));
    expect(rows.last['start'], '2026-12-31 00:00:00');
    expect(rows.last['end'], '2027-01-31 00:00:00');
  });

  test('rollover of an account without a snapshot uses the account values', () async {
    final id = await addAccount('monthStart', income: 800);
    await DatabaseHelper().genericInsert('intervals',
        {'start': '2026-11-01 00:00:00', 'end': '2026-12-01 00:00:00', 'accountId': id});

    final account = (await DatabaseHelper().getBankAccounts(null)).where((a) => a.id == id).toList();
    expect(await backgroundJobs(bankAccounts: account, now: DateTime(2026, 12, 5)), isTrue);

    final db = await DatabaseHelper().database;
    final realized = await db.query('realizedBankaccounts', where: 'accountId = ?', whereArgs: [id]);
    expect(realized.single['balance'], 800.0);
  });

  test('saving a newly added account creates its interval and snapshot', () async {
    final id = await addAccount('nthDayOfMonth', income: 500);
    final BankAccount account =
        (await DatabaseHelper().getBankAccounts(null)).firstWhere((a) => a.id == id);
    await account.save();

    final db = await DatabaseHelper().database;
    expect(await db.query('intervals', where: 'accountId = ?', whereArgs: [id]), hasLength(1));
    expect(await db.query('realizedBankaccounts', where: 'accountId = ?', whereArgs: [id]), hasLength(1));
  });

  test('filtering on an account without a budget row does not throw', () async {
    await DatabaseHelper().genericInsert('categories', {'name': 'Food', 'color': 'ff0000ff', 'position': 1});
    final id = await addAccount('monthStart');
    final categories = await DatabaseHelper().getCategories('$id');
    expect(categories.map((c) => c.category.id), [-1]);
  });
}
