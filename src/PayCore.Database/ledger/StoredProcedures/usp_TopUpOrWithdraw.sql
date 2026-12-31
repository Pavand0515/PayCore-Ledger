-- @Action: INITIATE (@Operation, @WalletId, @Amount, @IdempotencyKey) | SETTLE | FAIL (@PaymentRequestId)
--   TOPUP    INITIATE: no money moves     SETTLE: gateway -> wallet    FAIL: status only
--   WITHDRAW INITIATE: wallet -> suspense SETTLE: suspense -> gateway  FAIL: suspense -> wallet
-- Errors: 50001, 50002, 50003, 50005, 50006, 50008, 50009, 50010, 50014 request not found,
-- 50015 invalid state change, 50018, 50020 gateway reference reused, 50021 system account missing.
CREATE PROCEDURE [ledger].[usp_TopUpOrWithdraw]
    @Action           VARCHAR(10),
    @Operation        VARCHAR(10)   = NULL,
    @WalletId         BIGINT        = NULL,
    @Amount           DECIMAL(28,8) = NULL,
    @IdempotencyKey   VARCHAR(200)  = NULL,
    @GatewayReference VARCHAR(100)  = NULL,
    @PaymentRequestId BIGINT        = NULL OUTPUT,
    @JournalId        BIGINT        = NULL OUTPUT,
    @IsDuplicate      BIT           = 0    OUTPUT,
    @EmitReceipt      BIT           = 1
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    IF @@TRANCOUNT > 0 THROW 50018, 'Do not call this procedure inside an open transaction.', 1;

    DECLARE @Attempt INT = 1, @LastRetry INT, @Err INT, @Msg NVARCHAR(2048), @Outcome VARCHAR(10),
            @Op VARCHAR(10), @Wid BIGINT, @Money DECIMAL(19,4), @Currency CHAR(3), @State VARCHAR(10),
            @Target VARCHAR(10), @Status VARCHAR(10), @Bal DECIMAL(19,4), @Tier TINYINT, @Kyc VARCHAR(10),
            @Limit DECIMAL(19,4), @Used DECIMAL(19,4), @DayStart DATETIME2(7),
            @Gateway BIGINT, @Suspense BIGINT, @SysKey VARCHAR(80),
            @Key VARCHAR(80) = LEFT(@IdempotencyKey, 80);

    WHILE 1 = 1
    BEGIN
        BEGIN TRY
            SELECT @JournalId = NULL, @IsDuplicate = 0, @Op = NULL, @Currency = NULL, @Status = NULL, @State = NULL;

            IF @Action IS NULL OR @Action NOT IN ('INITIATE','SETTLE','FAIL')
                THROW 50001, 'Action must be INITIATE, SETTLE or FAIL.', 1;

            IF @Action = 'INITIATE'
            BEGIN
                SET @PaymentRequestId = NULL;
                IF @Operation IS NULL OR @Operation NOT IN ('TOPUP','WITHDRAW') THROW 50001, 'Operation must be TOPUP or WITHDRAW.', 1;
                IF @IdempotencyKey IS NULL OR DATALENGTH(@IdempotencyKey) NOT BETWEEN 8 AND 80 OR @IdempotencyKey LIKE 'SYS:%'
                    THROW 50005, 'Idempotency key must be 8-80 characters and must not start with SYS:.', 1;
                IF @Amount IS NULL OR @Amount <= 0 OR @Amount > 999999999999 THROW 50002, 'Amount is missing or out of range.', 1;
                SET @Money = @Amount;

                BEGIN TRANSACTION;
                SELECT @Currency = [CurrencyCode]
                FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets]))
                WHERE [WalletId] = @WalletId AND [WalletType] = 'USER';
                IF @Currency IS NULL THROW 50003, 'Wallet not found.', 1;

                SELECT @PaymentRequestId = [PaymentRequestId] FROM [ledger].[PaymentRequests] WHERE [IdempotencyKey] = @Key;
                IF @PaymentRequestId IS NOT NULL
                BEGIN
                    IF NOT EXISTS (SELECT 1 FROM [ledger].[PaymentRequests]
                                   WHERE [PaymentRequestId] = @PaymentRequestId AND [Operation] = @Operation
                                     AND [WalletId] = @WalletId AND [Amount] = @Amount)
                        THROW 50010, 'Idempotency key was already used for a different request.', 1;
                    SET @IsDuplicate = 1;
                    SELECT TOP (1) @JournalId = [JournalId] FROM [ledger].[JournalEntries]
                    WHERE [PaymentRequestId] = @PaymentRequestId ORDER BY [JournalId];
                END
                ELSE
                BEGIN
                    SELECT @Status = w.[Status], @Bal = w.[Balance], @Tier = u.[KycTier], @Kyc = u.[KycStatus]
                    FROM [wallet].[Wallets] AS w JOIN [wallet].[Users] AS u ON u.[UserId] = w.[UserId]
                    WHERE w.[WalletId] = @WalletId;
                    IF @Status <> 'ACTIVE' OR @Kyc = 'REJECTED' THROW 50006, 'Wallet or user is not active.', 1;
                    IF EXISTS (SELECT 1 FROM [wallet].[Currencies]
                               WHERE [CurrencyCode] = @Currency AND @Amount <> ROUND(@Amount, [MinorUnits]))
                        THROW 50002, 'Amount has more decimal places than the currency allows.', 1;

                    IF @Operation = 'WITHDRAW'
                    BEGIN
                        IF @Bal < @Money THROW 50008, 'Insufficient funds.', 1;
                        SET @DayStart = CAST(CAST(SYSUTCDATETIME() AS DATE) AS DATETIME2(7));
                        SELECT @Limit = [DailyDebitLimit] FROM [wallet].[KycTierLimits]
                        WHERE [KycTier] = @Tier AND [CurrencyCode] = @Currency;
                        SELECT @Used = ISNULL(SUM([Amount]), 0) FROM [ledger].[LedgerPostings]
                        WHERE [WalletId] = @WalletId AND [CountsTowardLimit] = 1 AND [PostedAtUtc] >= @DayStart;
                        IF @Used + @Money > ISNULL(@Limit, 0) THROW 50009, 'KYC daily limit exceeded.', 1;
                    END

                    INSERT [ledger].[PaymentRequests] ([IdempotencyKey],[Operation],[WalletId],[CurrencyCode],[Amount],[Status])
                    VALUES (@Key, @Operation, @WalletId, @Currency, @Money, 'PENDING');
                    SET @PaymentRequestId = SCOPE_IDENTITY();

                    IF @Operation = 'WITHDRAW'
                    BEGIN
                        SELECT @Suspense = [WalletId] FROM [wallet].[Wallets]
                        WHERE [WalletType] = 'WITHDRAWAL_SUSPENSE' AND [CurrencyCode] = @Currency;
                        IF @Suspense IS NULL THROW 50021, 'System account missing.', 1;
                        SET @SysKey = CONCAT('SYS:PR:', @PaymentRequestId, ':HOLD');
                        EXEC [ledger].[usp_PostJournal] @SysKey, 'WITHDRAW_HOLD', @WalletId, @Suspense,
                             @Currency, @Money, NULL, @PaymentRequestId, N'Withdrawal hold', 1, @JournalId OUTPUT;
                    END
                END
                COMMIT TRANSACTION;
            END
            ELSE
            BEGIN
                SET @Target = CASE @Action WHEN 'SETTLE' THEN 'SETTLED' ELSE 'FAILED' END;
                BEGIN TRANSACTION;

                SELECT @Op = [Operation], @Wid = [WalletId], @Money = [Amount], @Currency = [CurrencyCode], @State = [Status]
                FROM [ledger].[PaymentRequests] WITH (UPDLOCK, HOLDLOCK)
                WHERE [PaymentRequestId] = @PaymentRequestId;
                IF @Op IS NULL THROW 50014, 'Payment request not found.', 1;

                IF @State = @Target
                BEGIN
                    SET @IsDuplicate = 1;
                    SELECT TOP (1) @JournalId = [JournalId] FROM [ledger].[JournalEntries]
                    WHERE [PaymentRequestId] = @PaymentRequestId ORDER BY [JournalId] DESC;
                END
                ELSE
                BEGIN
                    IF @State <> 'PENDING' THROW 50015, 'Payment request is already in a final state.', 1;
                    IF @GatewayReference IS NOT NULL AND EXISTS
                       (SELECT 1 FROM [ledger].[PaymentRequests]
                        WHERE [GatewayReference] = @GatewayReference AND [PaymentRequestId] <> @PaymentRequestId)
                        THROW 50020, 'Gateway reference is already used by another request.', 1;

                    SELECT @Gateway = [WalletId] FROM [wallet].[Wallets]
                    WHERE [WalletType] = 'GATEWAY_CLEARING' AND [CurrencyCode] = @Currency;
                    SELECT @Suspense = [WalletId] FROM [wallet].[Wallets]
                    WHERE [WalletType] = 'WITHDRAWAL_SUSPENSE' AND [CurrencyCode] = @Currency;
                    IF @Gateway IS NULL OR @Suspense IS NULL THROW 50021, 'System account missing.', 1;

                    -- Lock order here is always request, then the one user wallet.
                    SELECT @Bal = [Balance] FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets]))
                    WHERE [WalletId] = @Wid;

                    -- Money already received or held is booked even if the wallet was frozen since.
                    SET @SysKey = CONCAT('SYS:PR:', @PaymentRequestId, ':', @Action);
                    IF @Op = 'TOPUP' AND @Action = 'SETTLE'
                        EXEC [ledger].[usp_PostJournal] @SysKey, 'TOPUP', @Gateway, @Wid,
                             @Currency, @Money, NULL, @PaymentRequestId, N'Gateway deposit', 0, @JournalId OUTPUT;
                    ELSE IF @Op = 'WITHDRAW' AND @Action = 'SETTLE'
                        EXEC [ledger].[usp_PostJournal] @SysKey, 'WITHDRAW_SETTLE', @Suspense, @Gateway,
                             @Currency, @Money, NULL, @PaymentRequestId, N'Bank payout', 0, @JournalId OUTPUT;
                    ELSE IF @Op = 'WITHDRAW' AND @Action = 'FAIL'
                        EXEC [ledger].[usp_PostJournal] @SysKey, 'WITHDRAW_RELEASE', @Suspense, @Wid,
                             @Currency, @Money, NULL, @PaymentRequestId, N'Withdrawal released', 0, @JournalId OUTPUT;

                    UPDATE [ledger].[PaymentRequests]
                    SET [Status] = @Target, [CompletedAtUtc] = SYSUTCDATETIME(),
                        [GatewayReference] = ISNULL(@GatewayReference, [GatewayReference])
                    WHERE [PaymentRequestId] = @PaymentRequestId;
                END
                COMMIT TRANSACTION;
            END
            BREAK;
        END TRY
        BEGIN CATCH
            SELECT @Err = ERROR_NUMBER(), @Msg = ERROR_MESSAGE();
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            IF @Err IN (1205, 13535, 2601, 2627) AND @Attempt < 10
            BEGIN
                SELECT @Attempt += 1, @LastRetry = @Err;
                WAITFOR DELAY '00:00:00.020';
                CONTINUE;
            END;
            EXEC [audit].[usp_LogRequest] 'ledger.usp_TopUpOrWithdraw', @Key, NULL, 'FAILED', @Err, @Msg, @Attempt, @LastRetry;
            THROW;
        END CATCH
    END

    SET @Outcome = CASE WHEN @IsDuplicate = 1 THEN 'DUPLICATE' ELSE 'SUCCESS' END;
    EXEC [audit].[usp_LogRequest] 'ledger.usp_TopUpOrWithdraw', @Key, @JournalId, @Outcome, NULL, NULL, @Attempt, @LastRetry;

    IF @EmitReceipt = 1
        SELECT [PaymentRequestId], [Operation], [WalletId], [CurrencyCode], [Amount], [Status],
               [GatewayReference], @JournalId AS [JournalId], @IsDuplicate AS [IsDuplicate]
        FROM [ledger].[PaymentRequests] WHERE [PaymentRequestId] = @PaymentRequestId;
END;
