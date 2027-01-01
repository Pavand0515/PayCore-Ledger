# PayCore Ledger

Double-entry wallet and settlement database for SQL Server 2022 (SDK-style project, `.dacpac`).

## Design in brief

- A wallet is a liability: **credit raises it, debit lowers it**. Every journal is exactly one debit and one equal credit.
- `wallet.Wallets.Balance` is a cache for user wallets. System accounts (gateway clearing, withdrawal suspense) have no cache; derive their balance from postings.
- Journals and postings are append-only (triggers). Corrections are new journals.
- Gateway lifecycle (`PENDING` / `SETTLED` / `FAILED`) is kept in `ledger.PaymentRequests`, so journals never change.
- Money procedures refuse to run inside a caller's transaction, so they can retry deadlocks (1205), temporal conflicts (13535) and duplicate-key races (2601/2627).

## Stored procedures

| Procedure | Notes |
|---|---|
| `wallet.usp_CreateWallet` | New users are tier 1, `PENDING`. Repeat calls return the existing wallet. |
| `wallet.usp_SetKycTier` | Compliance only; not granted to the API role. |
| `ledger.usp_TransferFunds` | Idempotent P2P transfer. |
| `ledger.usp_TopUpOrWithdraw` | `INITIATE`, `SETTLE`, `FAIL`. |
| `ledger.usp_RefundTransaction` | One full refund per transfer. |
| `ledger.usp_PostJournal`, `audit.usp_LogRequest` | Internal; not granted. |
| `reporting.usp_DailyReconciliation`, `usp_AccountStatement`, `usp_DetectAnomalies` | Auditor. |

## Local setup

Needs Docker (x86-64, or emulation), .NET SDK 8 or later, and Bash (Git Bash or WSL on Windows).

```bash
cp .env.example .env            # set MSSQL_SA_PASSWORD: 8+ chars with mixed classes

set -a; source .env; set +a
docker compose up -d --wait
dotnet build src/PayCore.Database -c Release
dotnet tool install -g microsoft.sqlpackage --version 170.6.60
sqlpackage /Action:Publish \
  /SourceFile:src/PayCore.Database/bin/Release/PayCore.Database.dacpac \
  /TargetConnectionString:"Server=localhost,1433;Database=PayCoreLedger;User ID=sa;Password=$MSSQL_SA_PASSWORD;TrustServerCertificate=True" \
  /p:BlockOnPossibleDataLoss=true
scripts/sql.sh -d PayCoreLedger -i /work/tests/run_all_tests.sql
tests/concurrency_test.sh
scripts/sql.sh -d PayCoreLedger -i /work/scripts/smoke_test.sql
```

`docker compose down -v` resets everything.

## Production rollout

See [docs/rollout-checklist.md](docs/rollout-checklist.md). Performance notes: [docs/performance.md](docs/performance.md).

## Known limits (read before going live)

- **No wallet-ownership check in the database.** Anyone holding `role_payment_api` can debit any wallet. The API must authenticate the user and authorise the source wallet.
- The same role can `SETTLE` payment requests. Split gateway callbacks into their own service and role.
- Dynamic Data Masking is display masking, not encryption; it can be probed with `WHERE` clauses. Tokenise or use Always Encrypted for government IDs.
- `db_owner` and `sysadmin` can disable triggers or temporal versioning. For tamper evidence add SQL Server Audit, or evaluate SQL Server 2019 ledger tables.
- KYC limits are sample values, counted per UTC day. A failed withdrawal still uses up limit for that day.
- A failed attempt (for example insufficient funds) does not consume its idempotency key.
- No partial refunds, FX, fees, or gateway calls.

## Results
<img width="1438" height="745" alt="image" src="https://github.com/user-attachments/assets/5103b077-2f58-4fc0-93c8-3e38301d31a9" />

