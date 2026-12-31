CREATE TABLE [wallet].[Currencies]
(
    [CurrencyCode] CHAR(3)     NOT NULL CONSTRAINT [PK_Currencies] PRIMARY KEY CLUSTERED,
    [Name]         VARCHAR(50) NOT NULL,
    [MinorUnits]   TINYINT     NOT NULL,
    CONSTRAINT [CK_Currencies_MinorUnits] CHECK ([MinorUnits] <= 4)
);
