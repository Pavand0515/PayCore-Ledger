# Performance

Plan shapes below are **expected from the schema and queries, not measured**. Confirm them with actual plans.

## `ledger.usp_TransferFunds`

| Step | Access path | Why |
|---|---|---|
| Lock both wallets | 2 seeks, `PK_Wallets` (U, held to commit) | Lower `WalletId` first removes the A→B / B→A cycle. The index hint stops the optimiser locking a nonclustered index instead. |
| Duplicate check | Seek, `UQ_JournalEntries_IdempotencyKey` | Covering: it needs only the key and `JournalId`. |
| Wallet, user, limit | Singleton seeks on primary keys | |
| Daily usage | Range seek, `IX_Postings_DailyLimit` + stream aggregate | Filtered to outbound rows, `Amount` included, no key lookup. |
| Update balances | Clustered updates; old versions go to `audit.WalletsHistory` | |
| Insert journal and postings | 1 + 2 rows; the trigger seeks `UQ_LedgerPostings_Journal_Direction` | |

The receipt (`ledger.vw_Receipt`) does a key lookup per leg for `BalanceAfter`. It runs after commit, on two rows.

**Throughput limit:** transfers touching the same wallet run one at a time by design. A very busy merchant wallet will queue; indexes cannot fix that (sub-accounts or batched settlement can).

## Daily reconciliation

1. Day totals: range seek on `IX_Postings_PostedAt` then hash or stream aggregate. `OPTION (RECOMPILE)` lets the plan use the real date range.
2. Drift: ordered scan of `IX_Postings_Wallet_PostedAt`, aggregate by wallet, join to `Wallets`.
3. Ledger proof: full scan of one narrow index.

Steps 2 and 3 grow with all history. When they get slow, add verified daily balance checkpoints (only sum rows after the checkpoint) or a nonclustered columnstore index, and run on a readable replica.

## Covering indexes, key lookups and lock escalation

A covering index holds every column a query needs, so SQL Server does not jump back to the clustered index for each row (a key lookup). That means fewer page reads and fewer locks taken by locking reads.

It **reduces the risk** of lock escalation but does not prevent it. Escalation is triggered at roughly 5,000 locks on one object by one statement (or by lock memory pressure), so the main protections here are: narrow seeks, short transactions, row versioning for reads (RCSI), and batching any bulk maintenance below that threshold.

Indexes also cost writes: each posting maintains every index on the table. Check usage before adding more.

## Measurement template

Run with `SET STATISTICS IO, TIME ON` and "Include actual execution plan", on production-like data volume.

| Scenario | Postings rows | p50 ms | p99 ms | Logical reads | Key lookups | Notes |
|---|---|---|---|---|---|---|
| Transfer, new | | | | | | |
| Transfer, duplicate | | | | | | |
| Transfer, hot wallet, N sessions | | | | | | |
| Daily reconciliation | | | | | | |

```sql
-- Index usage
SELECT OBJECT_NAME(s.object_id) AS tbl, i.name, s.user_seeks, s.user_scans, s.user_lookups, s.user_updates
FROM sys.dm_db_index_usage_stats s JOIN sys.indexes i ON i.object_id=s.object_id AND i.index_id=s.index_id
WHERE s.database_id = DB_ID();

-- Lock waits and escalations
SELECT OBJECT_NAME(object_id) AS tbl, index_id, row_lock_wait_count, page_lock_wait_count, index_lock_promotion_count
FROM sys.dm_db_index_operational_stats(DB_ID(), NULL, NULL, NULL);

-- Retries seen by the procedures
SELECT LastRetryError, COUNT(*) AS n, MAX(Attempts) AS max_attempts
FROM audit.ApiRequestLog WHERE LastRetryError IS NOT NULL GROUP BY LastRetryError;
```
