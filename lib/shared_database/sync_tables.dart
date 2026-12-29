/// Tables that take part in the synchronization, parents before children.
/// Names received from the remote file are only used if they are listed here.
const List<String> syncedTables = [
  'bankaccounts',
  'categories',
  'autoexpenses',
  'intervals',
  'categoryBudgets',
  'expenses',
  'creditCardRefills',
  'realizedBankaccounts',
  'realizedCategoryBudgets',
  'realizedAutoexpenses',
  ...addedTables,
];

/// Tables introduced with version 5.0. Shared files of older versions do not
/// have them, so they are created on opening. The older versions skip the log
/// entries of unknown tables and leave the rows alone.
const List<String> addedTables = ['categoryOptions', 'categoryRules'];

/// Columns that hold the id of a row in another table: table -> column -> parent.
const Map<String, Map<String, String>> syncedReferences = {
  'bankaccounts': {'refillsFrom': 'bankaccounts'},
  'autoexpenses': {'accountId': 'bankaccounts', 'receiverAccountId': 'bankaccounts', 'categoryId': 'categories'},
  'intervals': {'accountId': 'bankaccounts'},
  'categoryBudgets': {'accountId': 'bankaccounts', 'overrideBankAccount': 'bankaccounts', 'categoryId': 'categories'},
  'expenses': {'accountId': 'bankaccounts', 'categoryId': 'categories', 'autoId': 'autoexpenses'},
  'creditCardRefills': {'accountId': 'bankaccounts', 'creditAccountId': 'bankaccounts', 'categoryId': 'categories'},
  'realizedBankaccounts': {'intervalId': 'intervals', 'accountId': 'bankaccounts'},
  'realizedCategoryBudgets': {
    'intervalId': 'intervals',
    'accountId': 'bankaccounts',
    'overrideBankAccount': 'bankaccounts',
    'categoryId': 'categories',
  },
  'realizedAutoexpenses': {'intervalId': 'intervals', 'autoexpenseId': 'autoexpenses', 'expenseId': 'expenses'},
  'categoryOptions': {'categoryId': 'categories'},
  'categoryRules': {'categoryId': 'categories'},
};

/// The same for tables that stay on this device. They are not transferred, but
/// have to follow when the id of a synchronized row changes.
const Map<String, Map<String, String>> localReferences = {
  'importBatches': {'accountId': 'bankaccounts'},
  'importedExpenses': {'expenseId': 'expenses'},
};

/// Every device creates these rows on its own when a new interval starts. A new
/// local row with the same key as a remote one is the same thing, not a new one.
const Map<String, List<String>> naturalKeys = {
  'intervals': ['accountId', 'start'],
  'realizedBankaccounts': ['intervalId', 'accountId'],
  'realizedCategoryBudgets': ['intervalId', 'accountId', 'categoryId'],
  'realizedAutoexpenses': ['intervalId', 'autoexpenseId'],
  'categoryOptions': ['categoryId'],
  'creditCardRefills': ['creditAccountId', 'categoryId', 'date'],
};

/// Tables with a natural key whose rows are entered by the user: the content
/// that arrives last is kept instead of the first one.
const Set<String> lastWriteWins = {'categoryOptions'};

typedef Row = Map<String, Object?>;

/// Table and id of a row; usable in sets and as map key.
typedef RowKey = (String table, int id);

/// Whether both rows agree in all columns they have in common.
bool sameContent(Row a, Row b, {bool ignoreId = false}) {
  for (final entry in a.entries) {
    if (ignoreId && entry.key == 'id') continue;
    if (b.containsKey(entry.key) && b[entry.key] != entry.value) return false;
  }
  return true;
}
