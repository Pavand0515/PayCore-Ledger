-- Every journal must be exactly one debit and one equal credit in one currency.
-- This also blocks appending rows to an already-posted journal.
CREATE TRIGGER [ledger].[trg_Postings_MustBalance]
ON [ledger].[LedgerPostings] AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT p.[JournalId]
        FROM [ledger].[LedgerPostings] AS p
        WHERE p.[JournalId] IN (SELECT [JournalId] FROM inserted)
        GROUP BY p.[JournalId]
        HAVING COUNT(*) <> 2
            OR SUM(CASE p.[Direction] WHEN 'C' THEN p.[Amount] ELSE -p.[Amount] END) <> 0
            OR MIN(p.[CurrencyCode]) <> MAX(p.[CurrencyCode])
    )
        THROW 50041, 'Unbalanced journal: expected one debit and one equal credit in one currency.', 1;
END;
GO
CREATE TRIGGER [ledger].[trg_Postings_Immutable]
ON [ledger].[LedgerPostings] INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50040, 'Ledger postings are immutable. Post a reversing journal instead.', 1;
END;
GO
CREATE TRIGGER [ledger].[trg_Journal_Immutable]
ON [ledger].[JournalEntries] INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50040, 'Journal entries are immutable. Post a reversing journal instead.', 1;
END;
