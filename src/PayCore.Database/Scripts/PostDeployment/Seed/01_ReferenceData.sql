INSERT [wallet].[Currencies] ([CurrencyCode],[Name],[MinorUnits])
SELECT v.c, v.n, v.m
FROM (VALUES ('INR','Indian Rupee',2), ('USD','US Dollar',2)) AS v(c,n,m)
WHERE NOT EXISTS (SELECT 1 FROM [wallet].[Currencies] AS x WHERE x.[CurrencyCode] = v.c);

-- Illustrative limits, not regulatory advice. Existing rows are never overwritten.
INSERT [wallet].[KycTierLimits] ([KycTier],[CurrencyCode],[DailyDebitLimit])
SELECT v.t, v.c, v.l
FROM (VALUES (0,'INR',0), (1,'INR',10000), (2,'INR',100000),
             (0,'USD',0), (1,'USD',120),   (2,'USD',1200)) AS v(t,c,l)
WHERE NOT EXISTS (SELECT 1 FROM [wallet].[KycTierLimits] AS x WHERE x.[KycTier] = v.t AND x.[CurrencyCode] = v.c);
GO
