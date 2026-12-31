CREATE TABLE [ledger].[LedgerPostings]
(
    [PostingId]           BIGINT        IDENTITY(1,1) NOT NULL,
    [JournalId]           BIGINT        NOT NULL,
    [WalletId]            BIGINT        NOT NULL,
    [CurrencyCode]        CHAR(3)       NOT NULL,
    [Direction]           CHAR(1)       NOT NULL,   -- D = debit (wallet down), C = credit (wallet up)
    [Amount]              DECIMAL(19,4) NOT NULL,
    [BalanceAfter]        DECIMAL(19,4) NULL,       -- NULL for system accounts
    [CountsTowardLimit]   BIT           NOT NULL,
    [PostedAtUtc]         DATETIME2(7)  NOT NULL,
    CONSTRAINT [PK_LedgerPostings] PRIMARY KEY CLUSTERED ([PostingId]),
    CONSTRAINT [UQ_LedgerPostings_Journal_Direction] UNIQUE ([JournalId], [Direction]),
    CONSTRAINT [FK_Postings_Journal] FOREIGN KEY ([JournalId]) REFERENCES [ledger].[JournalEntries] ([JournalId]),
    CONSTRAINT [FK_Postings_Wallet] FOREIGN KEY ([WalletId], [CurrencyCode])
        REFERENCES [wallet].[Wallets] ([WalletId], [CurrencyCode]),
    CONSTRAINT [CK_Postings_Amount_Positive] CHECK ([Amount] > 0),
    CONSTRAINT [CK_Postings_Direction] CHECK ([Direction] IN ('D','C'))
);
GO
-- Statements, running balance and per-wallet reconciliation.
CREATE NONCLUSTERED INDEX [IX_Postings_Wallet_PostedAt]
    ON [ledger].[LedgerPostings] ([WalletId], [PostedAtUtc])
    INCLUDE ([Direction], [Amount], [CurrencyCode], [JournalId], [BalanceAfter]);
GO
-- Daily-limit check inside usp_TransferFunds.
CREATE NONCLUSTERED INDEX [IX_Postings_DailyLimit]
    ON [ledger].[LedgerPostings] ([WalletId], [PostedAtUtc])
    INCLUDE ([Amount])
    WHERE [CountsTowardLimit] = 1;
GO
-- Daily reconciliation.
CREATE NONCLUSTERED INDEX [IX_Postings_PostedAt]
    ON [ledger].[LedgerPostings] ([PostedAtUtc])
    INCLUDE ([CurrencyCode], [Direction], [Amount], [JournalId], [WalletId]);
