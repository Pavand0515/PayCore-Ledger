-- Internal, not granted to any role. The caller must hold an open transaction and
-- must already have locked and validated any USER wallet whose balance changes.
CREATE PROCEDURE [ledger].[usp_PostJournal]
    @IdempotencyKey VARCHAR(80), @TxnType VARCHAR(20),
    @SourceWalletId BIGINT, @DestinationWalletId BIGINT,
    @CurrencyCode CHAR(3), @Amount DECIMAL(19,4),
    @ReversesJournalId BIGINT, @PaymentRequestId BIGINT,
    @Description NVARCHAR(200), @CountsTowardLimit BIT,
    @JournalId BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT, XACT_ABORT ON;
    BEGIN TRY
        IF @@TRANCOUNT = 0 THROW 50022, 'usp_PostJournal requires an open transaction.', 1;

        DECLARE @Now DATETIME2(7) = SYSUTCDATETIME(),
                @SrcAfter DECIMAL(19,4), @DstAfter DECIMAL(19,4);

        UPDATE [wallet].[Wallets] SET [Balance] = [Balance] - @Amount, [UpdatedAtUtc] = @Now
        WHERE [WalletId] = @SourceWalletId AND [WalletType] = 'USER';
        IF @@ROWCOUNT = 1
            SELECT @SrcAfter = [Balance] FROM [wallet].[Wallets] WHERE [WalletId] = @SourceWalletId;

        UPDATE [wallet].[Wallets] SET [Balance] = [Balance] + @Amount, [UpdatedAtUtc] = @Now
        WHERE [WalletId] = @DestinationWalletId AND [WalletType] = 'USER';
        IF @@ROWCOUNT = 1
            SELECT @DstAfter = [Balance] FROM [wallet].[Wallets] WHERE [WalletId] = @DestinationWalletId;

        INSERT [ledger].[JournalEntries] ([IdempotencyKey],[TxnType],[SourceWalletId],[DestinationWalletId],
            [CurrencyCode],[Amount],[ReversesJournalId],[PaymentRequestId],[Description],[CreatedAtUtc])
        VALUES (@IdempotencyKey, @TxnType, @SourceWalletId, @DestinationWalletId,
            @CurrencyCode, @Amount, @ReversesJournalId, @PaymentRequestId, @Description, @Now);
        SET @JournalId = SCOPE_IDENTITY();

        -- Both legs in ONE statement so the balancing trigger sees a complete journal.
        INSERT [ledger].[LedgerPostings] ([JournalId],[WalletId],[CurrencyCode],[Direction],[Amount],
            [BalanceAfter],[CountsTowardLimit],[PostedAtUtc])
        VALUES (@JournalId, @SourceWalletId,      @CurrencyCode, 'D', @Amount, @SrcAfter, @CountsTowardLimit, @Now),
               (@JournalId, @DestinationWalletId, @CurrencyCode, 'C', @Amount, @DstAfter, 0,                  @Now);
    END TRY
    BEGIN CATCH
        THROW;  -- the owning procedure rolls back
    END CATCH
END;
