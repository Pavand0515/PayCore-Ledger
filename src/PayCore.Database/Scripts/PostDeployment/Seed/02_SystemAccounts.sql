INSERT [wallet].[Wallets] ([UserId],[WalletType],[CurrencyCode])
SELECT NULL, t.WalletType, c.[CurrencyCode]
FROM [wallet].[Currencies] AS c
CROSS JOIN (VALUES ('GATEWAY_CLEARING'), ('WITHDRAWAL_SUSPENSE')) AS t(WalletType)
WHERE NOT EXISTS (SELECT 1 FROM [wallet].[Wallets] AS w
                  WHERE w.[WalletType] = t.WalletType AND w.[CurrencyCode] = c.[CurrencyCode]);
GO
