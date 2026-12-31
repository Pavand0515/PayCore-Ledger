# Production rollout checklist

## Before
- [ ] CI is green on the exact commit; deploy that run's `.dacpac` artifact, do not rebuild.
- [ ] For Azure SQL Database, build with the `SqlAzureV12` DSP (see the `.sqlproj`) and test on a staging database.
- [ ] Full backup taken and a restore rehearsed; note the point-in-time restore target.
- [ ] Generate and review the change script:
      `sqlpackage /Action:Script /SourceFile:... /TargetConnectionString:... /OutputPath:deploy.sql`
- [ ] Also run `/Action:DeployReport` and check for data loss, table rebuilds and index builds on large tables.
- [ ] RCSI: switching it on for a busy existing database needs a maintenance window. Azure SQL Database has it on by default.
- [ ] Confirm KYC limits with compliance (the seed never overwrites existing rows).

## Deploy
- [ ] Deploy with a dedicated identity (Entra ID or a pipeline secret), never `sa`.
- [ ] `/p:BlockOnPossibleDataLoss=true /p:DropObjectsNotInSource=false`
- [ ] Create application logins/users and add them to `role_payment_api` / `role_finance_auditor`. No `db_datareader`, no `UNMASK`.

## After
- [ ] `EXEC reporting.usp_DailyReconciliation @FailOnBreak = 1;`
- [ ] Verify the API identity cannot `SELECT` from `wallet.Users`.
- [ ] Do **not** run the test, smoke or concurrency scripts in production: ledger rows are permanent.
- [ ] Schedule daily reconciliation and `usp_DetectAnomalies`; alert on failures.
- [ ] Alert on deadlocks, `LastRetryError IS NOT NULL` in `audit.ApiRequestLog`, lock waits and log growth.
- [ ] Set retention for `audit` log tables and temporal history; back up with the database.
- [ ] Turn on Query Store and capture the baselines in `performance.md`.

## Rollback
- [ ] Before traffic resumes: restore to the noted point in time.
- [ ] After traffic resumes: do not restore over live money movements. Roll forward with a fixed `.dacpac`.
