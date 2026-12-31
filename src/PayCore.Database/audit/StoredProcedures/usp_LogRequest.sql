-- Internal. Deliberately never re-throws: a logging failure must not turn a
-- committed payment into an apparent failure, or hide the original error.
CREATE PROCEDURE [audit].[usp_LogRequest]
    @ProcedureName SYSNAME, @IdempotencyKey VARCHAR(80), @JournalId BIGINT, @Outcome VARCHAR(10),
    @ErrorNumber INT = NULL, @ErrorMessage NVARCHAR(2048) = NULL,
    @Attempts INT = 1, @LastRetryError INT = NULL
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    IF @@TRANCOUNT > 0 RETURN;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT [audit].[ApiRequestLog] ([ProcedureName],[CallerName],[IdempotencyKey],[JournalId],[Outcome],
                                        [ErrorNumber],[ErrorMessage],[Attempts],[LastRetryError])
        VALUES (@ProcedureName, ORIGINAL_LOGIN(), @IdempotencyKey, @JournalId, @Outcome,
                @ErrorNumber, @ErrorMessage, @Attempts, @LastRetryError);

        IF @ErrorNumber = 50010
            INSERT [audit].[SecurityEvents] ([EventType],[CallerName],[Detail])
            VALUES ('IDEMPOTENCY_KEY_CONFLICT', ORIGINAL_LOGIN(), CONCAT(N'Key: ', @IdempotencyKey));
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        PRINT CONCAT('Audit logging failed: ', ERROR_MESSAGE());
    END CATCH
END;
