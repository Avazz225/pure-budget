# DB Sync diagram and description

Pure Budget features a unique way to sync changes between multiple instances. To make it more obvious to other people it will be pictured and explained here.
Synchronization is realised using an external encrypted file. The file serves as a tranfer database similar to a secondary node.
This means there are multiple primary nodes using a common secondary to communicate asynchronously.
Therefore no extra database server is needed to process changes.
All instances primarily use their own internal database. Every change generates an editLog entry.
In the second step the editLog entry is used to append the changes to the secondary node.

## Requirements

- Local `editLog` entries to be synced have the `sharedBatchId` -1. Every change of a synced table needs one.
- All synced tables and their references are listed in `lib/shared_database/sync_tables.dart`.
- The file name, its encryption (16 byte IV + AES-256-CBC) and `remoteDbVersion` stay as they are, because older app versions use the same file. New tables are created with `CREATE TABLE IF NOT EXISTS`; older versions skip their log entries.

## Full Process

```mermaid
graph TD;
  A(["Local change writes an editLog entry"]);
  B(["Download, decrypt and check the file"]);
  C(["Finish an interrupted sync, queue overwritten changes again"]);
  D(["Push: write local changes into the opened file"]);
  E(["Read the changes of the other devices"]);
  F{Anything to upload?};
  G(["Remember the plan in syncJournal"]);
  H(["Encrypt and upload, only if the file is still the same"]);
  I(["Apply everything locally in one transaction"]);

  A-->B;
  B-->C;
  C-->D;
  D-->E;
  E-->F;
  F--yes-->G;
  G-->H;
  H--done-->I;
  H--file changed meanwhile-->B;
  F--no-->I;
```

Nothing changes locally before the upload has succeeded. If anything fails, the local data and the pending `editLog` entries stay as they were, and the next sync tries again.

## Push

- The log is reduced to one operation per row. Whether the row still exists decides, not the order of the entries.
- New rows keep their id if it was never used in the shared file, otherwise they get the next free one. References (`syncedReferences`) and local-only references (`localReferences`) follow.
- Rows that every device creates by itself on a new interval are recognized by their natural key (`naturalKeys`) and stored once. For `categoryOptions` the content that arrives last wins.
- The settlement of a credit card (`autoId` -2) is recognized by day, account and category and stored once. If both devices settled different amounts, `backgroundJobs` corrects it from the synced purchases.
- An update of a row which another device deleted is dropped: the deletion wins.
- The rows with a negative id ("unassigned") exist everywhere. They can only be updated.
- Options and rules without a category are removed.

## Pull

- The position in the shared log (`cursor`) describes the last entry that was processed. Everything after it is read; what counts is the current state of the row, not the type of the entry.
- Without a valid position (first sync after the update, or the file was replaced by one with another history) the whole file is compared once.
- A row is only deleted locally if its id appears in the shared log and the row is gone. Rows the shared file has never seen are uploaded instead.
- Rows changed locally during the sync keep that change, it is part of the next sync.

## Local bookkeeping

These tables only exist on the device and are created by the sync code, not by the schema version.

| Table | Purpose |
|---|---|
| `syncState` | connected path and `cursor` |
| `syncJournal` | uploads: `pending` (result unknown) and `committed` (30 days, to detect changes that were overwritten) |
| `syncIdMap` | only used while ids are exchanged |

An `editLog` entry with the `sharedBatchId` -2 is a marker. It keeps SQLite from giving the id of a removed entry to a new one.

Before the first comparison and before a join replaces the local data, the database is copied to `<database>.before_sync.bak`.

## Storage

A `StorageBackend` (`storage_backend.dart`) returns the file with a revision. An upload names the revision it is based on and fails if the file has changed.

| Storage | Revision | Check on upload |
|---|---|---|
| Folder, SMB | IV and length | directly before replacing |
| Google Drive | checksum | directly before uploading |
| OneDrive | eTag | by the server (`If-Match`) |

"The file does not exist" may only be reported when the storage confirmed it. Every other problem is an error, because a missing file leads to a new file and a new key.
