CREATE TABLE [wallet].[Wallets]
(
    [WalletId]     BIGINT        IDENTITY(1,1) NOT NULL,
    [UserId]       BIGINT        NULL,            -- NULL only for system accounts
    [WalletType]   VARCHAR(20)   NOT NULL,
    [CurrencyCode] CHAR(3)       NOT NULL,
    [Balance]      DECIMAL(19,4) NOT NULL CONSTRAINT [DF_Wallets_Balance] DEFAULT (0),
    [Status]       VARCHAR(10)   NOT NULL CONSTRAINT [DF_Wallets_Status] DEFAULT ('ACTIVE'),
    [CreatedAtUtc] DATETIME2(7)  NOT NULL CONSTRAINT [DF_Wallets_Created] DEFAULT (SYSUTCDATETIME()),
    [UpdatedAtUtc] DATETIME2(7)  NOT NULL CONSTRAINT [DF_Wallets_Updated] DEFAULT (SYSUTCDATETIME()),
    [ValidFrom]    DATETIME2(7)  GENERATED ALWAYS AS ROW START NOT NULL,
    [ValidTo]      DATETIME2(7)  GENERATED ALWAYS AS ROW END   NOT NULL,
    PERIOD FOR SYSTEM_TIME ([ValidFrom], [ValidTo]),
    CONSTRAINT [PK_Wallets] PRIMARY KEY CLUSTERED ([WalletId]),
    CONSTRAINT [UQ_Wallets_Id_Currency] UNIQUE ([WalletId], [CurrencyCode]),
    CONSTRAINT [FK_Wallets_Users] FOREIGN KEY ([UserId]) REFERENCES [wallet].[Users] ([UserId]),
    CONSTRAINT [FK_Wallets_Currency] FOREIGN KEY ([CurrencyCode]) REFERENCES [wallet].[Currencies] ([CurrencyCode]),
    CONSTRAINT [CK_Wallets_Balance_NonNegative] CHECK ([Balance] >= 0),
    CONSTRAINT [CK_Wallets_Status] CHECK ([Status] IN ('ACTIVE','FROZEN','CLOSED')),
    CONSTRAINT [CK_Wallets_Type] CHECK ([WalletType] IN ('USER','GATEWAY_CLEARING','WITHDRAWAL_SUSPENSE')),
    -- System account balances are derived from postings, never cached (avoids a hot row).
    CONSTRAINT [CK_Wallets_Owner] CHECK (
        ([WalletType] =  'USER' AND [UserId] IS NOT NULL) OR
        ([WalletType] <> 'USER' AND [UserId] IS NULL AND [Balance] = 0))
)
WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = [audit].[WalletsHistory]));
GO
CREATE UNIQUE NONCLUSTERED INDEX [UX_Wallets_User_Currency]
    ON [wallet].[Wallets] ([UserId], [CurrencyCode]) WHERE [UserId] IS NOT NULL;
GO
CREATE UNIQUE NONCLUSTERED INDEX [UX_Wallets_System_Currency]
    ON [wallet].[Wallets] ([WalletType], [CurrencyCode]) WHERE [WalletType] <> 'USER';
