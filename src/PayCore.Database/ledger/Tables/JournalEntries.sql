CREATE TABLE [ledger].[JournalEntries]
(
    [JournalId]           BIGINT        IDENTITY(1,1) NOT NULL,
    [IdempotencyKey]      VARCHAR(80)   COLLATE Latin1_General_100_BIN2 NOT NULL,
    [TxnType]             VARCHAR(20)   NOT NULL,
    [SourceWalletId]      BIGINT        NOT NULL,
    [DestinationWalletId] BIGINT        NOT NULL,
    [CurrencyCode]        CHAR(3)       NOT NULL,
    [Amount]              DECIMAL(19,4) NOT NULL,
    [ReversesJournalId]   BIGINT        NULL,
    [PaymentRequestId]    BIGINT        NULL,
    [Description]         NVARCHAR(200) NULL,
    [CreatedAtUtc]        DATETIME2(7)  NOT NULL,
    CONSTRAINT [PK_JournalEntries] PRIMARY KEY CLUSTERED ([JournalId]),
    CONSTRAINT [UQ_JournalEntries_IdempotencyKey] UNIQUE ([IdempotencyKey]),
    CONSTRAINT [FK_Journal_Source] FOREIGN KEY ([SourceWalletId], [CurrencyCode])
        REFERENCES [wallet].[Wallets] ([WalletId], [CurrencyCode]),
    CONSTRAINT [FK_Journal_Destination] FOREIGN KEY ([DestinationWalletId], [CurrencyCode])
        REFERENCES [wallet].[Wallets] ([WalletId], [CurrencyCode]),
    CONSTRAINT [FK_Journal_Reverses] FOREIGN KEY ([ReversesJournalId]) REFERENCES [ledger].[JournalEntries] ([JournalId]),
    CONSTRAINT [FK_Journal_PaymentRequest] FOREIGN KEY ([PaymentRequestId]) REFERENCES [ledger].[PaymentRequests] ([PaymentRequestId]),
    CONSTRAINT [CK_Journal_Amount] CHECK ([Amount] > 0),
    CONSTRAINT [CK_Journal_Wallets] CHECK ([SourceWalletId] <> [DestinationWalletId]),
    CONSTRAINT [CK_Journal_Type] CHECK ([TxnType] IN
        ('TRANSFER','REFUND','TOPUP','WITHDRAW_HOLD','WITHDRAW_SETTLE','WITHDRAW_RELEASE'))
);
GO
CREATE UNIQUE NONCLUSTERED INDEX [UX_Journal_Reverses]
    ON [ledger].[JournalEntries] ([ReversesJournalId]) WHERE [ReversesJournalId] IS NOT NULL;
GO
CREATE NONCLUSTERED INDEX [IX_Journal_PaymentRequest]
    ON [ledger].[JournalEntries] ([PaymentRequestId]) WHERE [PaymentRequestId] IS NOT NULL;
