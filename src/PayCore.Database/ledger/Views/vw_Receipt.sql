CREATE VIEW [ledger].[vw_Receipt]
AS
SELECT  j.[JournalId], j.[IdempotencyKey], j.[TxnType], j.[SourceWalletId], j.[DestinationWalletId],
        j.[CurrencyCode], j.[Amount], j.[ReversesJournalId], j.[PaymentRequestId], j.[CreatedAtUtc],
        d.[BalanceAfter] AS [SourceBalanceAfter],
        c.[BalanceAfter] AS [DestinationBalanceAfter]
FROM [ledger].[JournalEntries] AS j
JOIN [ledger].[LedgerPostings] AS d ON d.[JournalId] = j.[JournalId] AND d.[Direction] = 'D'
JOIN [ledger].[LedgerPostings] AS c ON c.[JournalId] = j.[JournalId] AND c.[Direction] = 'C';
