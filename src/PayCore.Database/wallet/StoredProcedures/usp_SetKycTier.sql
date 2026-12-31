-- Compliance operation. Intentionally NOT granted to role_payment_api.
CREATE PROCEDURE [wallet].[usp_SetKycTier]
    @ExternalUserRef VARCHAR(64), @KycTier TINYINT, @KycStatus VARCHAR(10)
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    IF @@TRANCOUNT > 0 THROW 50018, 'Do not call this procedure inside an open transaction.', 1;
    BEGIN TRY
        IF @KycTier IS NULL OR @KycTier > 2 OR @KycStatus IS NULL OR @KycStatus NOT IN ('PENDING','VERIFIED','REJECTED')
            THROW 50001, 'Invalid KYC tier or status.', 1;

        BEGIN TRANSACTION;
        UPDATE [wallet].[Users] SET [KycTier] = @KycTier, [KycStatus] = @KycStatus
        WHERE [ExternalUserRef] = @ExternalUserRef;
        IF @@ROWCOUNT = 0 THROW 50003, 'User not found.', 1;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
