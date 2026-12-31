CREATE PROCEDURE [reporting].[usp_AccountStatement]
    @WalletId BIGINT, @FromDate DATE, @ToDate DATE   -- both inclusive, UTC
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    BEGIN TRY
        IF @FromDate IS NULL OR @ToDate IS NULL OR @FromDate > @ToDate THROW 50030, 'Invalid date range.', 1;

        DECLARE @From DATETIME2(7) = CAST(@FromDate AS DATETIME2(7));
        DECLARE @To   DATETIME2(7) = DATEADD(DAY, 1, CAST(@ToDate AS DATETIME2(7)));

        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM [reporting].[vw_WalletReconciliation] WHERE [WalletId] = @WalletId)
            THROW 50003, 'Wallet not found.', 1;

        SELECT @WalletId AS [WalletId], ISNULL(SUM([SignedAmount]), 0) AS [OpeningBalance]
        FROM [reporting].[vw_AccountStatement]
        WHERE [WalletId] = @WalletId AND [PostedAtUtc] < @From;

        SELECT [PostedAtUtc], [JournalId], [TxnType], [Direction], [CurrencyCode],
               [SignedAmount], [BalanceAfter], [Description], [ReversesJournalId]
        FROM [reporting].[vw_AccountStatement]
        WHERE [WalletId] = @WalletId AND [PostedAtUtc] >= @From AND [PostedAtUtc] < @To
        ORDER BY [PostedAtUtc], [PostingId];
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
