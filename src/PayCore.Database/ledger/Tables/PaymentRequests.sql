-- Mutable gateway lifecycle. Money movement itself lives only in the immutable journal.
CREATE TABLE [ledger].[PaymentRequests]
(
    [PaymentRequestId] BIGINT        IDENTITY(1,1) NOT NULL,
    [IdempotencyKey]   VARCHAR(80)   COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Operation]        VARCHAR(10)   NOT NULL,
    [WalletId]         BIGINT        NOT NULL,
    [CurrencyCode]     CHAR(3)       NOT NULL,
    [Amount]           DECIMAL(19,4) NOT NULL,
    [Status]           VARCHAR(10)   NOT NULL,
    [GatewayReference] VARCHAR(100)  NULL,
    [CreatedAtUtc]     DATETIME2(7)  NOT NULL CONSTRAINT [DF_PaymentRequests_Created] DEFAULT (SYSUTCDATETIME()),
    [CompletedAtUtc]   DATETIME2(7)  NULL,
    CONSTRAINT [PK_PaymentRequests] PRIMARY KEY CLUSTERED ([PaymentRequestId]),
    CONSTRAINT [UQ_PaymentRequests_IdempotencyKey] UNIQUE ([IdempotencyKey]),
    CONSTRAINT [FK_PaymentRequests_Wallet] FOREIGN KEY ([WalletId], [CurrencyCode])
        REFERENCES [wallet].[Wallets] ([WalletId], [CurrencyCode]),
    CONSTRAINT [CK_PaymentRequests_Operation] CHECK ([Operation] IN ('TOPUP','WITHDRAW')),
    CONSTRAINT [CK_PaymentRequests_Status] CHECK ([Status] IN ('PENDING','SETTLED','FAILED')),
    CONSTRAINT [CK_PaymentRequests_Amount] CHECK ([Amount] > 0)
);
GO
CREATE UNIQUE NONCLUSTERED INDEX [UX_PaymentRequests_GatewayReference]
    ON [ledger].[PaymentRequests] ([GatewayReference]) WHERE [GatewayReference] IS NOT NULL;
GO
CREATE NONCLUSTERED INDEX [IX_PaymentRequests_Pending]
    ON [ledger].[PaymentRequests] ([CreatedAtUtc]) INCLUDE ([WalletId], [Amount], [Operation])
    WHERE [Status] = 'PENDING';
