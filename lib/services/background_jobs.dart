import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/category_budget_plain.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/realized_bankaccounts.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/realized_category_budgets.dart';
import 'package:jne_household_app/models/reset_principles.dart';
import 'package:jne_household_app/services/transfers.dart';
import 'package:sqflite/sqflite.dart';

Future<PBInterval?> _lastInterval(DatabaseHelper dbHelper, int accountId, DatabaseExecutor db) async {
  final List<PBInterval> latest = await dbHelper.getIntervals(filter: "accountId = ?", filterArgs: [accountId], order: "id DESC", limit: 1, dbObj: db);
  return latest.firstOrNull;
}

Future<bool> checkNewInterval({DatabaseHelper ?dbHelper, List<BankAccount> ?bankAccounts, DateTime? now}) async {
  final logger = Logger();
  logger.debug("Checking if new interval has started", tag: "background jobs");
  dbHelper ??= DatabaseHelper();
  final db = await dbHelper.database;
  DateTime today = now ?? DateTime.now();
  bankAccounts ??= await dbHelper.getBankAccounts(null);

  for (BankAccount ba in bankAccounts) {
    final lastInterval = await _lastInterval(dbHelper, ba.id!, db);
    if (lastInterval == null) {
      logger.warning("Account ${ba.id} has no interval, assuming new interval needed", tag: "background jobs");
      return true;
    }
    if (today.isAfter(lastInterval.end)){
      return true;
    }
  }
  return false;
}

Future<bool>? _running;

/// Accounts that were not opened for longer than this start over with the
/// current interval. It also keeps a wrong clock from booking for decades.
const _maxMissedYears = 5;

/// Starts all intervals that are due, also those of months in which the app
/// was never opened, and settles late credit card bookings.
///
/// Returns whether anything changed. Calls while a run is still going join it,
/// otherwise both would start the same interval.
Future<bool> backgroundJobs({DatabaseHelper ?dbHelper, List<BankAccount> ?bankAccounts, DateTime? now}) {
  return _running ??= _runJobs(dbHelper ?? DatabaseHelper(), bankAccounts, now ?? DateTime.now())
      .whenComplete(() => _running = null);
}

Future<bool> _runJobs(DatabaseHelper dbHelper, List<BankAccount> ?bankAccounts, DateTime today) async {
  final logger = Logger();
  logger.debug("Starting background jobs", tag: "background jobs");
  final accounts = bankAccounts ?? await dbHelper.getBankAccounts(null);

  bool didChanges = false;
  (Object, StackTrace)? failure;
  void failed(BankAccount account, Object e, StackTrace stack) {
    logger.error("Background jobs failed for account ${account.id}: $e", tag: "background jobs");
    failure ??= (e, stack);
  }

  final db = await dbHelper.database;
  final last = {for (final account in accounts) account: await _lastInterval(dbHelper, account.id!, db)};
  while (true) {
    // In the order of time: what an interval passes on to another account has to
    // be booked before that account closes the interval it belongs to.
    final due = last.keys.where((account) => last[account] == null || today.isAfter(last[account]!.end)).toList();
    if (due.isEmpty) break;
    DateTime endOf(BankAccount account) => last[account]?.end ?? DateTime(0);
    final next = due.reduce((a, b) => endOf(b).isBefore(endOf(a)) ? b : a);
    try {
      // all or nothing per interval: a half finished one would never be completed
      last[next] = await dbHelper.transaction((db) => _startNextInterval(dbHelper, next, last[next], today, db));
      didChanges = true;
    } catch (e, stack) {
      failed(next, e, stack);
      last.remove(next);
    }
  }

  for (final card in last.keys.where((account) => account.isCreditCard)) {
    try {
      if (await dbHelper.transaction((db) => _settleLateBookings(dbHelper, card, db))) didChanges = true;
    } catch (e, stack) {
      failed(card, e, stack);
    }
  }
  if (failure case (final e, final stack)) Error.throwWithStackTrace(e, stack);

  logger.debug("Finished background jobs", tag: "background jobs");
  return didChanges;
}

/// Closes [lastInterval] and starts the one after it.
Future<PBInterval> _startNextInterval(DatabaseHelper dbHelper, BankAccount ba, PBInterval? lastInterval, DateTime today, DatabaseExecutor db) async {
  final logger = Logger();
  logger.debug("Creating new interval for bankaccount ${ba.id}", tag: "background jobs");
  final follows = lastInterval != null && lastInterval.end.isAfter(DateTime(today.year - _maxMissedYears, today.month, today.day));
  final newInterval = getCurrentRange({'principle': ba.budgetResetPrinciple, 'day': ba.budgetResetDay}, ba.id!, now: follows ? lastInterval.end : today);
  // after a change of the reset day both would share some days
  if (follows && newInterval.start.isBefore(lastInterval.end)) newInterval.start = lastInterval.end;
  await newInterval.save(dbObj: db);

  double balance = ba.balance;
  if (lastInterval != null) {
    balance = await _closeInterval(dbHelper, ba, lastInterval, follows ? lastInterval.end : today, db);
  }

  final newBankAccount = RealizedBankaccounts({
    'intervalId': newInterval.id,
    'accountId': ba.id,
    'income': ba.income,
    'balance': balance
  });
  await newBankAccount.save(dbObj: db);
  logger.debug("Created new realizedBankAccount with id ${newBankAccount.id}", tag: "background jobs");

  // process realizedCategory budgets for new interval
  final List<CategoryBudgetPlain> categoryBudgets = await dbHelper.getCategoryBudgets(dbObj: db);
  for (CategoryBudgetPlain cat in categoryBudgets.where((c) => c.accountId == ba.id)) {
    await RealizedCategoryBudgets({
      "overrideBankAccount": cat.overrideBankAccount,
      "intervalId": newInterval.id,
      "accountId": ba.id,
      "budget": cat.budget,
      "categoryId": cat.categoryId
    }).save(dbObj: db);
  }

  // process autoExpenses for new interval
  if (lastInterval != null) {
    final List<AutoExpense> autoExpenses = await dbHelper.getAutoExpenses(noMoneyFlow: false, dbObj: db);
    for (final AutoExpense ae in autoExpenses.where((ae) => ae.accountId == ba.id)) {
      await ae.processUpcomingAE(newInterval, db, true);
    }
  }
  return newInterval;
}

/// Settles [lastInterval] and returns the balance the next one starts with. A
/// credit card is settled on the day [settledOn].
Future<double> _closeInterval(DatabaseHelper dbHelper, BankAccount ba, PBInterval lastInterval, DateTime settledOn, DatabaseExecutor db) async {
  if (ba.isCreditCard) {
    final spentByCategory = await cardSpending(db, ba.id!, lastInterval.start, lastInterval.end);
    for (final MapEntry(key: categoryId, value: spent) in spentByCategory.entries) {
      if (spent.abs() < 0.005) continue;
      await _settle(dbHelper, ba, categoryId, spent, settledOn, db);
    }
    return 0;
  }

  final spent = sumOf(await db.query("expenses", columns: ["amount"], where: "accountId = ? AND date >= ? AND date < ?", whereArgs: [ba.id, formatForSqlite(lastInterval.start), formatForSqlite(lastInterval.end)]));
  final received = sumOf(await receivedFlows(db, ba.id!, lastInterval.start, lastInterval.end));

  // Accounts that were never edited have no snapshot yet: use the account itself.
  final snapshot = await dbHelper.genericSelect("realizedBankaccounts", filter: "accountId = ?", filterArgs: [ba.id], order: "intervalId DESC", onlyFirst: true, dbObj: db);
  final last = snapshot == null ? null : RealizedBankaccounts(snapshot);
  final balance = (last?.balance ?? ba.balance) + (last?.income ?? ba.income) + received - spent;
  await dbHelper.genericUpdate("bankaccounts", {
    "id": ba.id,
    "balance": balance
  }, dbObj: db);
  return balance;
}

Future<void> _settle(DatabaseHelper dbHelper, BankAccount card, int categoryId, double amount, DateTime date, DatabaseExecutor db) async {
  await dbHelper.insertRefill({
    "accountId": card.refillsFrom,
    "creditAccountId": card.id,
    "amount": amount,
    "categoryId": categoryId,
    "date": formatForSqlite(date)
  }, dbObj: db);
  await Expense({
    "accountId": card.refillsFrom,
    "categoryId": categoryId,
    "amount": amount,
    "date": formatForSqlite(date),
    "description": I18n.translate("refillAcc", placeholders: {"name": card.name}),
    "autoId": settlementId
  }).save(dbObj: db);
}

/// Corrects the last settlement of [card] if its bookings have changed since,
/// by hand, by an import or by another device.
///
/// It is left alone if a version before 5.0 made it, if it was edited or if the
/// paying account has already closed the interval it belongs to.
Future<bool> _settleLateBookings(DatabaseHelper dbHelper, BankAccount card, DatabaseExecutor db) async {
  final List<PBInterval> intervals = await dbHelper.getIntervals(filter: "accountId = ?", filterArgs: [card.id], order: "id DESC", limit: 2, dbObj: db);
  if (intervals.length < 2) return false;
  final closed = intervals.last;
  final paying = await _lastInterval(dbHelper, card.refillsFrom, db);
  if (paying == null || closed.end.isBefore(paying.start)) return false;

  final date = formatForSqlite(closed.end);
  final refills = await db.query("creditCardRefills", where: "creditAccountId = ? AND date >= ?", whereArgs: [card.id, date]);
  // without any settlement nothing tells whether this interval was ever settled
  if (refills.isEmpty || refills.any((refill) => refill["date"] != date || refill["accountId"] != card.refillsFrom)) return false;

  bool changed = false;
  final expected = await cardSpending(db, card.id!, closed.start, closed.end);
  for (final categoryId in {...expected.keys, for (final refill in refills) refill["categoryId"] as int? ?? -1}) {
    final amount = expected[categoryId] ?? 0.0;
    final booked = refills.where((refill) => (refill["categoryId"] ?? -1) == categoryId).toList();
    if (booked.length > 1 || (amount - sumOf(booked)).abs() < 0.005) continue;
    if (booked.isEmpty) {
      await _settle(dbHelper, card, categoryId, amount, closed.end, db);
      changed = true;
      continue;
    }
    final expense = (await db.query(
      "expenses", columns: ["id"],
      where: "accountId = ? AND autoId = ? AND categoryId = ? AND date = ? AND ABS(amount - ?) < 0.005",
      whereArgs: [card.refillsFrom, settlementId, categoryId, date, booked.single["amount"]],
    )).firstOrNull;
    if (expense == null) continue;
    await dbHelper.genericUpdate("creditCardRefills", {"id": booked.single["id"], "amount": amount}, dbObj: db);
    await dbHelper.genericUpdate("expenses", {"id": expense["id"], "amount": amount}, dbObj: db);
    changed = true;
  }
  return changed;
}
