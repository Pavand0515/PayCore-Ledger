CREATE PROCEDURE [reporting].[usp_DetectAnomalies]
    @SinceUtc DATETIME2(7) = NULL
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    BEGIN TRY
        SET @SinceUtc = ISNULL(@SinceUtc, DATEADD(DAY, -1, SYSUTCDATETIME()));
        IF @SinceUtc > SYSUTCDATETIME() THROW 50030, 'Start time is in the future.', 1;

        BEGIN TRANSACTION;
        SELECT [AnomalyType], [WalletId], [ReferenceId], [ObservedAtUtc], [Value]
        FROM [reporting].[vw_Anomalies]
        WHERE [ObservedAtUtc] >= @SinceUtc
           OR [AnomalyType] IN ('BALANCE_DRIFT','UNBALANCED_JOURNAL','STALE_PENDING_REQUEST')
        ORDER BY [AnomalyType], [ObservedAtUtc];
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
