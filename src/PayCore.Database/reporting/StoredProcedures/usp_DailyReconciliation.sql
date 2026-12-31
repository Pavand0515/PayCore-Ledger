-- Result 1: the day's totals per currency. Result 2: drifting wallets (all time).
-- Result 3: whole-ledger proof. Errors: 50030 future date, 50031 reconciliation failed.
CREATE PROCEDURE [reporting].[usp_DailyReconciliation]
    @BusinessDate DATE = NULL,   -- UTC; default today
    @FailOnBreak  BIT  = 0
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    BEGIN TRY
        SET @BusinessDate = ISNULL(@BusinessDate, CAST(SYSUTCDATETIME() AS DATE));
        IF @BusinessDate > CAST(SYSUTCDATETIME() AS DATE) THROW 50030, 'Business date is in the future.', 1;

        DECLARE @From DATETIME2(7) = CAST(@BusinessDate AS DATETIME2(7));
        DECLARE @To   DATETIME2(7) = DATEADD(DAY, 1, @From);

        BEGIN TRANSACTION;

        SELECT @BusinessDate AS [BusinessDate], [CurrencyCode],
               COUNT_BIG(*) AS [PostingCount],
               SUM(CASE [Direction] WHEN 'D' THEN [Amount] ELSE 0 END) AS [TotalDebits],
               SUM(CASE [Direction] WHEN 'C' THEN [Amount] ELSE 0 END) AS [TotalCredits],
               SUM(CASE [Direction] WHEN 'C' THEN [Amount] ELSE -[Amount] END) AS [Net]
        FROM [ledger].[LedgerPostings]
        WHERE [PostedAtUtc] >= @From AND [PostedAtUtc] < @To
        GROUP BY [CurrencyCode]
        OPTION (RECOMPILE);

        SELECT [WalletId], [CurrencyCode], [CachedBalance], [LedgerBalance], [Drift]
        FROM [reporting].[vw_WalletReconciliation]
        WHERE [Drift] <> 0;
        DECLARE @Breaks INT = @@ROWCOUNT;

        SELECT [CurrencyCode], [TotalDebits], [TotalCredits], [Net] FROM [reporting].[vw_LedgerProof];

        IF @FailOnBreak = 1 AND (@Breaks > 0 OR EXISTS (SELECT 1 FROM [reporting].[vw_LedgerProof] WHERE [Net] <> 0))
            THROW 50031, 'Reconciliation failed: drift or non-zero ledger net.', 1;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
