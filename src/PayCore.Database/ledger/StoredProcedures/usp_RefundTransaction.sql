-- Full refund of a TRANSFER, as a new offsetting journal. History is never modified.
-- Errors: 50005 key, 50006 inactive, 50010 key conflict, 50011 not refundable,
-- 50012 already refunded, 50013 recipient lacks funds, 50018 ambient transaction.
CREATE PROCEDURE [ledger].[usp_RefundTransaction]
    @OriginalJournalId BIGINT,
    @IdempotencyKey    VARCHAR(200),
    @Reason            NVARCHAR(200) = NULL,
    @JournalId         BIGINT = NULL OUTPUT,
    @IsDuplicate       BIT    = 0    OUTPUT,
    @EmitReceipt       BIT    = 1
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    IF @@TRANCOUNT > 0 THROW 50018, 'Do not call this procedure inside an open transaction.', 1;

    DECLARE @Attempt INT = 1, @LastRetry INT, @Err INT, @Msg NVARCHAR(2048), @Outcome VARCHAR(10),
            @Lock BIGINT, @First BIGINT, @Second BIGINT, @Payer BIGINT, @Payee BIGINT,
            @Amount DECIMAL(19,4), @Currency CHAR(3), @Bal DECIMAL(19,4),
            @Key VARCHAR(80) = LEFT(@IdempotencyKey, 80);

    WHILE 1 = 1
    BEGIN
        BEGIN TRY
            SELECT @JournalId = NULL, @IsDuplicate = 0, @Payer = NULL, @Payee = NULL;

            IF @IdempotencyKey IS NULL OR DATALENGTH(@IdempotencyKey) NOT BETWEEN 8 AND 80 OR @IdempotencyKey LIKE 'SYS:%'
                THROW 50005, 'Idempotency key must be 8-80 characters and must not start with SYS:.', 1;

            -- Safe without locks: journal rows never change.
            SELECT @Payer = [SourceWalletId], @Payee = [DestinationWalletId], @Amount = [Amount], @Currency = [CurrencyCode]
            FROM [ledger].[JournalEntries]
            WHERE [JournalId] = @OriginalJournalId AND [TxnType] = 'TRANSFER';
            IF @Payer IS NULL THROW 50011, 'Original transfer not found or not refundable.', 1;

            SET @First  = CASE WHEN @Payer < @Payee THEN @Payer ELSE @Payee END;
            SET @Second = CASE WHEN @Payer < @Payee THEN @Payee ELSE @Payer END;

            BEGIN TRANSACTION;
            SELECT @Lock = [WalletId] FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets])) WHERE [WalletId] = @First;
            SELECT @Lock = [WalletId] FROM [wallet].[Wallets] WITH (UPDLOCK, HOLDLOCK, INDEX([PK_Wallets])) WHERE [WalletId] = @Second;

            SELECT @JournalId = [JournalId] FROM [ledger].[JournalEntries] WHERE [IdempotencyKey] = @Key;
            IF @JournalId IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM [ledger].[JournalEntries]
                               WHERE [JournalId] = @JournalId AND [TxnType] = 'REFUND'
                                 AND [ReversesJournalId] = @OriginalJournalId)
                    THROW 50010, 'Idempotency key was already used for a different request.', 1;
                SET @IsDuplicate = 1;
            END
            ELSE
            BEGIN
                IF EXISTS (SELECT 1 FROM [ledger].[JournalEntries] WHERE [ReversesJournalId] = @OriginalJournalId)
                    THROW 50012, 'Transaction has already been refunded.', 1;
                IF EXISTS (SELECT 1 FROM [wallet].[Wallets] WHERE [WalletId] IN (@Payer, @Payee) AND [Status] <> 'ACTIVE')
                    THROW 50006, 'Wallet is not active.', 1;
                SELECT @Bal = [Balance] FROM [wallet].[Wallets] WHERE [WalletId] = @Payee;
                IF @Bal < @Amount THROW 50013, 'Recipient has insufficient funds for refund.', 1;

                EXEC [ledger].[usp_PostJournal] @Key, 'REFUND', @Payee, @Payer,
                     @Currency, @Amount, @OriginalJournalId, NULL, @Reason, 0, @JournalId OUTPUT;
            END

            COMMIT TRANSACTION;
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
            EXEC [audit].[usp_LogRequest] 'ledger.usp_RefundTransaction', @Key, NULL, 'FAILED', @Err, @Msg, @Attempt, @LastRetry;
            THROW;
        END CATCH
    END

    SET @Outcome = CASE WHEN @IsDuplicate = 1 THEN 'DUPLICATE' ELSE 'SUCCESS' END;
    EXEC [audit].[usp_LogRequest] 'ledger.usp_RefundTransaction', @Key, @JournalId, @Outcome, NULL, NULL, @Attempt, @LastRetry;

    IF @EmitReceipt = 1
        SELECT r.*, @IsDuplicate AS [IsDuplicate] FROM [ledger].[vw_Receipt] AS r WHERE r.[JournalId] = @JournalId;
END;
