-- Errors: 50001 invalid argument, 50017 existing user details differ, 50018 ambient
-- transaction, 50019 unsupported currency, 50006 user rejected.
CREATE PROCEDURE [wallet].[usp_CreateWallet]
    @ExternalUserRef VARCHAR(64),
    @FullName        NVARCHAR(200),
    @Email           NVARCHAR(256),
    @Phone           VARCHAR(20),
    @GovernmentId    VARCHAR(40),
    @CurrencyCode    CHAR(3) = 'INR',
    @WalletId        BIGINT  = NULL OUTPUT,
    @IsDuplicate     BIT     = 0    OUTPUT,
    @EmitReceipt     BIT     = 1
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    IF @@TRANCOUNT > 0 THROW 50018, 'Do not call this procedure inside an open transaction.', 1;

    DECLARE @UserId BIGINT, @Attempt INT = 1, @LastRetry INT, @Err INT, @Msg NVARCHAR(2048), @Outcome VARCHAR(10);

    WHILE 1 = 1
    BEGIN
        BEGIN TRY
            SELECT @WalletId = NULL, @UserId = NULL, @IsDuplicate = 0;

            IF NULLIF(LTRIM(@ExternalUserRef), '') IS NULL OR NULLIF(LTRIM(@FullName), N'') IS NULL
               OR NULLIF(LTRIM(@Email), N'') IS NULL OR NULLIF(LTRIM(@Phone), '') IS NULL
               OR NULLIF(LTRIM(@GovernmentId), '') IS NULL
                THROW 50001, 'User reference, name, email, phone and government ID are required.', 1;
            IF NOT EXISTS (SELECT 1 FROM [wallet].[Currencies] WHERE [CurrencyCode] = @CurrencyCode)
                THROW 50019, 'Unsupported currency.', 1;

            BEGIN TRANSACTION;

            -- Key-range lock serialises concurrent creation of the same user.
            SELECT @UserId = [UserId]
            FROM [wallet].[Users] WITH (UPDLOCK, HOLDLOCK)
            WHERE [ExternalUserRef] = @ExternalUserRef;

            IF @UserId IS NULL
            BEGIN
                INSERT [wallet].[Users] ([ExternalUserRef],[FullName],[Email],[Phone],[GovernmentId])
                VALUES (@ExternalUserRef, @FullName, @Email, @Phone, @GovernmentId);
                SET @UserId = SCOPE_IDENTITY();
            END
            ELSE
            BEGIN
                -- Compare in predicates: they see real values even when the caller sees masks.
                IF NOT EXISTS (SELECT 1 FROM [wallet].[Users]
                               WHERE [UserId] = @UserId AND [Email] = @Email AND [GovernmentId] = @GovernmentId)
                    THROW 50017, 'User reference already exists with different details.', 1;
                IF EXISTS (SELECT 1 FROM [wallet].[Users] WHERE [UserId] = @UserId AND [KycStatus] = 'REJECTED')
                    THROW 50006, 'User is not allowed to open wallets.', 1;

                SELECT @WalletId = [WalletId] FROM [wallet].[Wallets]
                WHERE [UserId] = @UserId AND [CurrencyCode] = @CurrencyCode;
            END

            IF @WalletId IS NOT NULL
                SET @IsDuplicate = 1;
            ELSE
            BEGIN
                INSERT [wallet].[Wallets] ([UserId],[WalletType],[CurrencyCode],[Balance])
                VALUES (@UserId, 'USER', @CurrencyCode, 0);
                SET @WalletId = SCOPE_IDENTITY();
            END

            COMMIT TRANSACTION;
            BREAK;
        END TRY
        BEGIN CATCH
            SELECT @Err = ERROR_NUMBER(), @Msg = ERROR_MESSAGE();
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            IF @Err IN (1205, 2601, 2627) AND @Attempt < 10
            BEGIN
                SELECT @Attempt += 1, @LastRetry = @Err;
                WAITFOR DELAY '00:00:00.020';
                CONTINUE;
            END;
            EXEC [audit].[usp_LogRequest] 'wallet.usp_CreateWallet', NULL, NULL, 'FAILED', @Err, @Msg, @Attempt, @LastRetry;
            THROW;
        END CATCH
    END

    SET @Outcome = CASE WHEN @IsDuplicate = 1 THEN 'DUPLICATE' ELSE 'SUCCESS' END;
    EXEC [audit].[usp_LogRequest] 'wallet.usp_CreateWallet', NULL, NULL, @Outcome, NULL, NULL, @Attempt, @LastRetry;

    IF @EmitReceipt = 1
        SELECT w.[WalletId], w.[CurrencyCode], w.[Balance], w.[Status], u.[KycTier], u.[KycStatus],
               l.[DailyDebitLimit], @IsDuplicate AS [IsDuplicate]
        FROM [wallet].[Wallets] AS w
        JOIN [wallet].[Users] AS u ON u.[UserId] = w.[UserId]
        JOIN [wallet].[KycTierLimits] AS l ON l.[KycTier] = u.[KycTier] AND l.[CurrencyCode] = w.[CurrencyCode]
        WHERE w.[WalletId] = @WalletId;
END;
