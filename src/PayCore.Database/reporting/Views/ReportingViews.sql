CREATE VIEW [reporting].[vw_AccountStatement]
AS
SELECT p.[WalletId], p.[PostingId], p.[PostedAtUtc], j.[JournalId], j.[TxnType], p.[Direction],
       p.[CurrencyCode],
       CASE p.[Direction] WHEN 'C' THEN p.[Amount] ELSE -p.[Amount] END AS [SignedAmount],
       p.[BalanceAfter], j.[Description], j.[ReversesJournalId]
FROM [ledger].[LedgerPostings] AS p
JOIN [ledger].[JournalEntries] AS j ON j.[JournalId] = p.[JournalId];
GO
-- One statement, so cached balance and ledger sum come from the same RCSI point in time.
CREATE VIEW [reporting].[vw_WalletReconciliation]
AS
SELECT w.[WalletId], w.[CurrencyCode], w.[Balance] AS [CachedBalance],
       ISNULL(x.[LedgerBalance], 0) AS [LedgerBalance],
       w.[Balance] - ISNULL(x.[LedgerBalance], 0) AS [Drift]
FROM [wallet].[Wallets] AS w
LEFT JOIN
(
    SELECT [WalletId], SUM(CASE [Direction] WHEN 'C' THEN [Amount] ELSE -[Amount] END) AS [LedgerBalance]
    FROM [ledger].[LedgerPostings]
    GROUP BY [WalletId]
) AS x ON x.[WalletId] = w.[WalletId]
WHERE w.[WalletType] = 'USER';
GO
CREATE VIEW [reporting].[vw_LedgerProof]
AS
SELECT [CurrencyCode],
       SUM(CASE [Direction] WHEN 'D' THEN [Amount] ELSE 0 END) AS [TotalDebits],
       SUM(CASE [Direction] WHEN 'C' THEN [Amount] ELSE 0 END) AS [TotalCredits],
       SUM(CASE [Direction] WHEN 'C' THEN [Amount] ELSE -[Amount] END) AS [Net]
FROM [ledger].[LedgerPostings]
GROUP BY [CurrencyCode];
GO
CREATE VIEW [reporting].[vw_Anomalies]
AS
SELECT 'BALANCE_DRIFT' AS [AnomalyType], [WalletId], CAST(NULL AS BIGINT) AS [ReferenceId],
       CAST(SYSUTCDATETIME() AS DATETIME2(7)) AS [ObservedAtUtc], [Drift] AS [Value]
FROM [reporting].[vw_WalletReconciliation]
WHERE [Drift] <> 0
UNION ALL
SELECT 'UNBALANCED_JOURNAL', NULL, j.[JournalId], j.[CreatedAtUtc],
       ISNULL(SUM(CASE p.[Direction] WHEN 'C' THEN p.[Amount] ELSE -p.[Amount] END), 0)
FROM [ledger].[JournalEntries] AS j
LEFT JOIN [ledger].[LedgerPostings] AS p ON p.[JournalId] = j.[JournalId]
GROUP BY j.[JournalId], j.[CreatedAtUtc]
HAVING COUNT(p.[PostingId]) <> 2
    OR SUM(CASE p.[Direction] WHEN 'C' THEN p.[Amount] ELSE -p.[Amount] END) <> 0
UNION ALL
SELECT 'STALE_PENDING_REQUEST', [WalletId], [PaymentRequestId], [CreatedAtUtc], [Amount]
FROM [ledger].[PaymentRequests]
WHERE [Status] = 'PENDING' AND [CreatedAtUtc] < DATEADD(HOUR, -24, SYSUTCDATETIME())
UNION ALL
SELECT 'HIGH_VELOCITY', [WalletId], NULL,
       DATEADD(HOUR, DATEDIFF(HOUR, CAST('2000-01-01' AS DATETIME2(7)), [PostedAtUtc]), CAST('2000-01-01' AS DATETIME2(7))),
       CAST(COUNT(*) AS DECIMAL(19,4))
FROM [ledger].[LedgerPostings]
WHERE [CountsTowardLimit] = 1
GROUP BY [WalletId], DATEADD(HOUR, DATEDIFF(HOUR, CAST('2000-01-01' AS DATETIME2(7)), [PostedAtUtc]), CAST('2000-01-01' AS DATETIME2(7)))
HAVING COUNT(*) >= 10
UNION ALL
SELECT 'LARGE_DEBIT', p.[WalletId], p.[JournalId], p.[PostedAtUtc], p.[Amount]
FROM [ledger].[LedgerPostings] AS p
JOIN [wallet].[Wallets] AS w ON w.[WalletId] = p.[WalletId]
JOIN [wallet].[Users] AS u ON u.[UserId] = w.[UserId]
JOIN [wallet].[KycTierLimits] AS l ON l.[KycTier] = u.[KycTier] AND l.[CurrencyCode] = p.[CurrencyCode]
WHERE p.[CountsTowardLimit] = 1 AND p.[Amount] >= l.[DailyDebitLimit] * 0.8;
