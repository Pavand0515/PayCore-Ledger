-- Errors: 50002 amount, 50003 wallet not found, 50004 same wallet, 50005 key,
-- 50006 inactive wallet / rejected user, 50007 currency mismatch, 50008 funds,
-- 50009 daily limit, 50010 key reused with different payload, 50018 ambient transaction.
CREATE PROCEDURE [ledger].[usp_TransferFunds]
    @SourceWalletId      BIGINT,
    @DestinationWalletId BIGINT,
    @Amount              DECIMAL(28,8),   -- wider than storage so excess precision is rejected, not rounded
    @IdempotencyKey      VARCHAR(200),    -- wider than storage so long keys are rejected, not truncated
    @Description         NVARCHAR(200) = NULL,
    @JournalId           BIGINT = NULL OUTPUT,
    @IsDuplicate         BIT    = 0    OUTPUT,
    @EmitReceipt         BIT    = 1
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    IF @@TRANCOUNT > 0 THROW 50018, 'Do not call this procedure inside an open transaction.', 1;

    DECLARE @Attempt INT = 1, @LastRetry INT, @Err INT, @Msg NVARCHAR(2048), @Outcome VARCHAR(10),
            @Lock BIGINT, @First BIGINT, @Second BIGINT,
            @SrcType VARCHAR(20), @SrcStatus VARCHAR(10), @SrcCur CHAR(3), @SrcBal DECIMAL(19,4),
            @SrcTier TINYINT, @SrcKyc VARCHAR(10),
            @DstType VARCHAR(20), @DstStatus VARCHAR(10), @DstCur CHAR(3), @DstKyc VARCHAR(10),
            @Limit DECIMAL(19,4), @Used DECIMAL(19,4), @DayStart DATETIME2(7), @Money DECIMAL(19,4),
            @Key VARCHAR(80) = LEFT(@IdempotencyKey, 80);

    WHILE 1 = 1
    BEGIN
        BEGIN TRY
            SELECT @JournalId = NULL, @IsDuplicate = 0, @SrcType = NULL, @DstType = NULL, @SrcCur = NULL, @DstCur = NULL;

            IF @IdempotencyKey IS NULL OR DATALENGTH(@IdempotencyKey) NOT BETWEEN 8 AND 80 OR @IdempotencyKey LIKE 'SYS:%'
                THROW 50005, 'Idempotency key must be 8-80 characters and must not start with SYS:.', 1;
            IF @Amount IS NULL OR @Amount <= 0 OR @Amount > 999999999999
                THROW 50002, 'Amount is missing or out of range.', 1;
            IF @SourceWalletId IS NULL OR @DestinationWalletId IS NULL
                THROW 50003, 'Wallet not found.', 1;
            IF @SourceWalletId = @DestinationWalletId
                THROW 50004, 'Source and destination must differ.', 1;

            SET @Money  = @Amount;
            SET @First  = CASE WHEN @SourceWalletId < @DestinationWalletId THEN @SourceWalletId ELSE @DestinationWalletId END;
            SET @Second = CASE WHEN @SourceWalletId < @DestinationWalletId THEN @DestinationWalletId ELSE @SourceWalletId END;

            BEGIN TRANSACTION;

            -- Deterministic order: always the lower WalletId first. The index hint makes both
            -- transfer directions lock the same structure (not the nonclustered unique index).
            SELECT @Lock = [WalletId] FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets])) WHERE [WalletId] = @First;
            SELECT @Lock = [WalletId] FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets])) WHERE [WalletId] = @Second;

            -- Checked after locking, so a concurrent retry waits and then sees the original.
            SELECT @JournalId = [JournalId] FROM [ledger].[JournalEntries] WHERE [IdempotencyKey] = @Key;
            IF @JournalId IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM [ledger].[JournalEntries]
                               WHERE [JournalId] = @JournalId AND [TxnType] = 'TRANSFER'
                                 AND [SourceWalletId] = @SourceWalletId
                                 AND [DestinationWalletId] = @DestinationWalletId AND [Amount] = @Amount)
                    THROW 50010, 'Idempotency key was already used for a different request.', 1;
                SET @IsDuplicate = 1;
            END
            ELSE
            BEGIN
                SELECT @SrcType = w.[WalletType], @SrcStatus = w.[Status], @SrcCur = w.[CurrencyCode],
                       @SrcBal = w.[Balance], @SrcTier = u.[KycTier], @SrcKyc = u.[KycStatus]
                FROM [wallet].[Wallets] AS w LEFT JOIN [wallet].[Users] AS u ON u.[UserId] = w.[UserId]
                WHERE w.[WalletId] = @SourceWalletId;

                SELECT @DstType = w.[WalletType], @DstStatus = w.[Status], @DstCur = w.[CurrencyCode],
                       @DstKyc = u.[KycStatus]
                FROM [wallet].[Wallets] AS w LEFT JOIN [wallet].[Users] AS u ON u.[UserId] = w.[UserId]
                WHERE w.[WalletId] = @DestinationWalletId;

                IF ISNULL(@SrcType,'') <> 'USER' OR ISNULL(@DstType,'') <> 'USER' THROW 50003, 'Wallet not found.', 1;
                IF @SrcStatus <> 'ACTIVE' OR @DstStatus <> 'ACTIVE' OR @SrcKyc = 'REJECTED' OR @DstKyc = 'REJECTED'
                    THROW 50006, 'Wallet or user is not active.', 1;
                IF @SrcCur <> @DstCur THROW 50007, 'Cross-currency transfers are not supported.', 1;
                IF EXISTS (SELECT 1 FROM [wallet].[Currencies]
                           WHERE [CurrencyCode] = @SrcCur AND @Amount <> ROUND(@Amount, [MinorUnits]))
                    THROW 50002, 'Amount has more decimal places than the currency allows.', 1;
                IF @SrcBal < @Money THROW 50008, 'Insufficient funds.', 1;

                SET @DayStart = CAST(CAST(SYSUTCDATETIME() AS DATE) AS DATETIME2(7));
                SELECT @Limit = [DailyDebitLimit] FROM [wallet].[KycTierLimits]
                WHERE [KycTier] = @SrcTier AND [CurrencyCode] = @SrcCur;
                SELECT @Used = ISNULL(SUM([Amount]), 0) FROM [ledger].[LedgerPostings]
                WHERE [WalletId] = @SourceWalletId AND [CountsTowardLimit] = 1 AND [PostedAtUtc] >= @DayStart;
                IF @Used + @Money > ISNULL(@Limit, 0) THROW 50009, 'KYC daily limit exceeded.', 1;

                EXEC [ledger].[usp_PostJournal] @Key, 'TRANSFER', @SourceWalletId, @DestinationWalletId,
                     @SrcCur, @Money, NULL, NULL, @Description, 1, @JournalId OUTPUT;
            END

            COMMIT TRANSACTION;
            BREAK;
        END TRY
        BEGIN CATCH
            SELECT @Err = ERROR_NUMBER(), @Msg = ERROR_MESSAGE();
            IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
            -- 13535: temporal period conflict (a later-started transaction updated the row first).
            -- 2601/2627: lost an idempotency race; the retry finds the winner.
            IF @Err IN (1205, 13535, 2601, 2627) AND @Attempt < 10
            BEGIN
                SELECT @Attempt += 1, @LastRetry = @Err;
                WAITFOR DELAY '00:00:00.020';
                CONTINUE;
            END;
            EXEC [audit].[usp_LogRequest] 'ledger.usp_TransferFunds', @Key, NULL, 'FAILED', @Err, @Msg, @Attempt, @LastRetry;
            THROW;
        END CATCH
    END

    SET @Outcome = CASE WHEN @IsDuplicate = 1 THEN 'DUPLICATE' ELSE 'SUCCESS' END;
    EXEC [audit].[usp_LogRequest] 'ledger.usp_TransferFunds', @Key, @JournalId, @Outcome, NULL, NULL, @Attempt, @LastRetry;

    IF @EmitReceipt = 1
        SELECT r.*, @IsDuplicate AS [IsDuplicate] FROM [ledger].[vw_Receipt] AS r WHERE r.[JournalId] = @JournalId;
END;
