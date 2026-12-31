CREATE TABLE [wallet].[KycTierLimits]
(
    [KycTier]         TINYINT       NOT NULL,
    [CurrencyCode]    CHAR(3)       NOT NULL,
    [DailyDebitLimit] DECIMAL(19,4) NOT NULL,
    CONSTRAINT [PK_KycTierLimits] PRIMARY KEY CLUSTERED ([KycTier], [CurrencyCode]),
    CONSTRAINT [FK_KycTierLimits_Currency] FOREIGN KEY ([CurrencyCode]) REFERENCES [wallet].[Currencies] ([CurrencyCode]),
    CONSTRAINT [CK_KycTierLimits_Limit] CHECK ([DailyDebitLimit] >= 0)
);
