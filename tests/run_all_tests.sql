/* Standalone assertion suite. Run against a DISPOSABLE database only (ledger rows are permanent).
   sqlcmd -b -I -d PayCoreLedger -i tests/run_all_tests.sql     (non-zero exit on any failure) */
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT OFF;
GO
CREATE TABLE #results (Id INT IDENTITY, Name NVARCHAR(200), Passed BIT);
CREATE TABLE #ids (Name VARCHAR(20) PRIMARY KEY, Id BIGINT);
GO
CREATE PROCEDURE #Assert @Name NVARCHAR(200), @Passed BIT
AS INSERT #results (Name, Passed) VALUES (@Name, ISNULL(@Passed, 0));
GO
CREATE PROCEDURE #NewWallet @Name VARCHAR(20), @Fund DECIMAL(19,4)
AS
BEGIN
    DECLARE @ref VARCHAR(64) = CONCAT('t-', NEWID()), @w BIGINT, @pr BIGINT,
            @k VARCHAR(80) = CONCAT('fund-', NEWID()),
            @email NVARCHAR(256) = CONCAT(LOWER(@Name), N'@example.com');
    EXEC wallet.usp_CreateWallet @ExternalUserRef=@ref, @FullName=N'Test User', @Email=@email,
         @Phone='9876543210', @GovernmentId='TEST-ID-1234', @WalletId=@w OUTPUT, @EmitReceipt=0;
    IF @Fund > 0
    BEGIN
        EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='TOPUP', @WalletId=@w, @Amount=@Fund,
             @IdempotencyKey=@k, @PaymentRequestId=@pr OUTPUT, @EmitReceipt=0;
        EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr, @EmitReceipt=0;
    END
    INSERT #ids VALUES (@Name, @w);
END;
GO
EXEC #NewWallet 'A', 1000;
EXEC #NewWallet 'B', 500;
EXEC #NewWallet 'C', 50000;
GO
-- 1. Happy-path P2P
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @j BIGINT, @d BIT, @ok BIT, @k VARCHAR(80)=CONCAT('p2p-', NEWID());
EXEC ledger.usp_TransferFunds @a, @b, 100.25, @k, @JournalId=@j OUTPUT, @IsDuplicate=@d OUTPUT, @EmitReceipt=0;
SET @ok = IIF((SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=899.75
          AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@b)=600.25, 1, 0);
EXEC #Assert N'P2P: exact balances', @ok;
SET @ok = IIF((SELECT COUNT(*) FROM ledger.LedgerPostings WHERE JournalId=@j)=2
          AND (SELECT SUM(IIF(Direction='C', Amount, -Amount)) FROM ledger.LedgerPostings WHERE JournalId=@j)=0, 1, 0);
EXEC #Assert N'P2P: one debit and one credit netting to zero', @ok;
INSERT #ids VALUES ('P2P', @j);

-- 2. Duplicate key returns the original, no double charge
DECLARE @j2 BIGINT;
EXEC ledger.usp_TransferFunds @a, @b, 100.25, @k, @JournalId=@j2 OUTPUT, @IsDuplicate=@d OUTPUT, @EmitReceipt=0;
SET @ok = IIF(@j2=@j AND @d=1 AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=899.75
          AND (SELECT COUNT(*) FROM ledger.JournalEntries WHERE IdempotencyKey=@k)=1, 1, 0);
EXEC #Assert N'Idempotency: retry returns original id, charged once', @ok;

-- 3. Same key, different payload
DECLARE @e INT = 0;
BEGIN TRY EXEC ledger.usp_TransferFunds @a, @b, 5, @k, @EmitReceipt=0; END TRY
BEGIN CATCH SET @e = ERROR_NUMBER(); END CATCH;
SET @ok = IIF(@e=50010, 1, 0);
EXEC #Assert N'Idempotency: conflicting payload rejected (50010)', @ok;
GO
-- 4. Insufficient funds: zero partial writes
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @e INT=0, @ok BIT, @k VARCHAR(80)=CONCAT('nsf-', NEWID());
DECLARE @balA DECIMAL(19,4)=(SELECT Balance FROM wallet.Wallets WHERE WalletId=@a),
        @balB DECIMAL(19,4)=(SELECT Balance FROM wallet.Wallets WHERE WalletId=@b),
        @nj INT=(SELECT COUNT(*) FROM ledger.JournalEntries), @np INT=(SELECT COUNT(*) FROM ledger.LedgerPostings);
BEGIN TRY EXEC ledger.usp_TransferFunds @a, @b, 999999, @k, @EmitReceipt=0; END TRY
BEGIN CATCH SET @e = ERROR_NUMBER(); END CATCH;
SET @ok = IIF(@e=50008 AND @@TRANCOUNT=0
      AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=@balA
      AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@b)=@balB
      AND (SELECT COUNT(*) FROM ledger.JournalEntries)=@nj
      AND (SELECT COUNT(*) FROM ledger.LedgerPostings)=@np, 1, 0);
EXEC #Assert N'Insufficient funds: 50008 and nothing written', @ok;
GO
-- 5. Refund preserves history
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @orig BIGINT=(SELECT Id FROM #ids WHERE Name='P2P'), @r BIGINT, @r2 BIGINT, @d BIT, @e INT=0, @ok BIT,
        @k VARCHAR(80)=CONCAT('ref-', NEWID()), @k2 VARCHAR(80)=CONCAT('ref-', NEWID());
SELECT * INTO #before FROM ledger.LedgerPostings WHERE JournalId=@orig;
EXEC ledger.usp_RefundTransaction @orig, @k, @JournalId=@r OUTPUT, @EmitReceipt=0;
SET @ok = IIF((SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=1000
          AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@b)=500
          AND (SELECT ReversesJournalId FROM ledger.JournalEntries WHERE JournalId=@r)=@orig
          AND (SELECT COUNT(*) FROM ledger.LedgerPostings WHERE JournalId=@r)=2, 1, 0);
EXEC #Assert N'Refund: offsetting journal restores balances', @ok;
SET @ok = IIF(NOT EXISTS (SELECT * FROM #before EXCEPT SELECT * FROM ledger.LedgerPostings WHERE JournalId=@orig), 1, 0);
EXEC #Assert N'Refund: original postings unchanged', @ok;
EXEC ledger.usp_RefundTransaction @orig, @k, @JournalId=@r2 OUTPUT, @IsDuplicate=@d OUTPUT, @EmitReceipt=0;
SET @ok = IIF(@r2=@r AND @d=1, 1, 0);
EXEC #Assert N'Refund: retry is idempotent', @ok;
BEGIN TRY EXEC ledger.usp_RefundTransaction @orig, @k2, @EmitReceipt=0; END TRY
BEGIN CATCH SET @e = ERROR_NUMBER(); END CATCH;
SET @ok = IIF(@e=50012, 1, 0);
EXEC #Assert N'Refund: second refund rejected (50012)', @ok;
GO
-- 6. KYC daily limit (tier 1 INR = 10000)
DECLARE @c BIGINT=(SELECT Id FROM #ids WHERE Name='C'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @e INT=0, @ok BIT, @k1 VARCHAR(80)=CONCAT('lim-', NEWID()), @k2 VARCHAR(80)=CONCAT('lim-', NEWID());
EXEC ledger.usp_TransferFunds @c, @b, 10000, @k1, @EmitReceipt=0;
BEGIN TRY EXEC ledger.usp_TransferFunds @c, @b, 0.01, @k2, @EmitReceipt=0; END TRY
BEGIN CATCH SET @e = ERROR_NUMBER(); END CATCH;
SET @ok = IIF(@e=50009 AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@c)=40000, 1, 0);
EXEC #Assert N'KYC: exact limit allowed, one paisa over rejected', @ok;
GO
-- 7. Withdrawal hold, release, settle
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @pr BIGINT, @pr2 BIGINT, @e INT=0, @ok BIT, @d BIT,
        @k VARCHAR(80)=CONCAT('wd-', NEWID()), @k2 VARCHAR(80)=CONCAT('wd-', NEWID());
EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='WITHDRAW', @WalletId=@a, @Amount=200,
     @IdempotencyKey=@k, @PaymentRequestId=@pr OUTPUT, @EmitReceipt=0;
SET @ok = IIF((SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=800, 1, 0);
EXEC #Assert N'Withdraw: pending holds funds', @ok;
EXEC ledger.usp_TopUpOrWithdraw @Action='FAIL', @PaymentRequestId=@pr, @EmitReceipt=0;
SET @ok = IIF((SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=1000, 1, 0);
EXEC #Assert N'Withdraw: failure releases hold', @ok;
BEGIN TRY EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr, @EmitReceipt=0; END TRY
BEGIN CATCH SET @e = ERROR_NUMBER(); END CATCH;
SET @ok = IIF(@e=50015, 1, 0);
EXEC #Assert N'Withdraw: cannot settle a failed request (50015)', @ok;
EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='WITHDRAW', @WalletId=@a, @Amount=100,
     @IdempotencyKey=@k2, @PaymentRequestId=@pr2 OUTPUT, @EmitReceipt=0;
EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr2, @EmitReceipt=0;
EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr2, @IsDuplicate=@d OUTPUT, @EmitReceipt=0;
SET @ok = IIF(@d=1 AND (SELECT Balance FROM wallet.Wallets WHERE WalletId=@a)=900, 1, 0);
EXEC #Assert N'Withdraw: repeated settle callback posts once', @ok;
GO
-- 8. Immutability and balancing triggers
DECLARE @j BIGINT=(SELECT Id FROM #ids WHERE Name='P2P'), @e INT, @ok BIT,
        @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @k VARCHAR(80)=CONCAT('bad-', NEWID()), @new BIGINT;
SET @e=0; BEGIN TRY UPDATE ledger.LedgerPostings SET Amount=1 WHERE JournalId=@j; END TRY
BEGIN CATCH SET @e=ERROR_NUMBER(); IF XACT_STATE()<>0 ROLLBACK; END CATCH;
SET @ok=IIF(@e=50040,1,0); EXEC #Assert N'Immutable: UPDATE blocked', @ok;
SET @e=0; BEGIN TRY DELETE ledger.JournalEntries WHERE JournalId=@j; END TRY
BEGIN CATCH SET @e=ERROR_NUMBER(); IF XACT_STATE()<>0 ROLLBACK; END CATCH;
SET @ok=IIF(@e=50040,1,0); EXEC #Assert N'Immutable: DELETE blocked', @ok;
SET @e=0;
BEGIN TRY
    BEGIN TRAN;
    INSERT ledger.JournalEntries (IdempotencyKey,TxnType,SourceWalletId,DestinationWalletId,CurrencyCode,Amount,CreatedAtUtc)
    VALUES (@k,'TRANSFER',@a,@b,'INR',10,SYSUTCDATETIME());
    SET @new=SCOPE_IDENTITY();
    INSERT ledger.LedgerPostings (JournalId,WalletId,CurrencyCode,Direction,Amount,CountsTowardLimit,PostedAtUtc)
    VALUES (@new,@a,'INR','D',10,0,SYSUTCDATETIME());
    COMMIT;
END TRY
BEGIN CATCH SET @e=ERROR_NUMBER(); IF XACT_STATE()<>0 ROLLBACK; END CATCH;
SET @ok=IIF(@e=50041 AND NOT EXISTS (SELECT 1 FROM ledger.JournalEntries WHERE IdempotencyKey=@k),1,0);
EXEC #Assert N'Balancing: one-sided journal rejected (50041)', @ok;
GO
-- 9. Least privilege and masking
IF DATABASE_PRINCIPAL_ID('t_api') IS NULL     CREATE USER t_api WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID('t_auditor') IS NULL CREATE USER t_auditor WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID('t_reader') IS NULL  CREATE USER t_reader WITHOUT LOGIN;
ALTER ROLE role_payment_api ADD MEMBER t_api;
ALTER ROLE role_finance_auditor ADD MEMBER t_auditor;
GRANT SELECT ON wallet.Users TO t_reader;
GO
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @b BIGINT=(SELECT Id FROM #ids WHERE Name='B'),
        @e INT=0, @n INT, @j BIGINT, @ok BIT, @k VARCHAR(80)=CONCAT('sec-', NEWID()),
        @k2 VARCHAR(80)=CONCAT('sec-', NEWID()), @mail NVARCHAR(256);
EXECUTE AS USER = 't_api';
BEGIN TRY SELECT @n=COUNT(*) FROM wallet.Wallets; END TRY BEGIN CATCH SET @e=ERROR_NUMBER(); END CATCH;
EXEC ledger.usp_TransferFunds @a, @b, 1, @k, @JournalId=@j OUTPUT, @EmitReceipt=0;
REVERT;
SET @ok=IIF(@e=229,1,0); EXEC #Assert N'Security: API role cannot read tables', @ok;
SET @ok=IIF(@j IS NOT NULL,1,0); EXEC #Assert N'Security: API role can transfer via procedure', @ok;
SET @e=0; SET @n=NULL;
EXECUTE AS USER = 't_auditor';
SELECT @n=COUNT(*) FROM reporting.vw_LedgerProof;
BEGIN TRY EXEC ledger.usp_TransferFunds @a, @b, 1, @k2, @EmitReceipt=0; END TRY BEGIN CATCH SET @e=ERROR_NUMBER(); END CATCH;
REVERT;
SET @ok=IIF(@n>0 AND @e=229,1,0); EXEC #Assert N'Security: auditor reads but cannot move money', @ok;
EXECUTE AS USER = 't_reader';
SELECT TOP (1) @mail=Email FROM wallet.Users WHERE Email=N'a@example.com';
REVERT;
SET @ok=IIF(@mail IS NOT NULL AND @mail<>N'a@example.com',1,0); EXEC #Assert N'DDM: email masked without UNMASK', @ok;
GO
DROP USER t_api; DROP USER t_auditor; DROP USER t_reader;
GO
-- 10. Temporal history and reconciliation proof
DECLARE @a BIGINT=(SELECT Id FROM #ids WHERE Name='A'), @ok BIT;
SET @ok=IIF((SELECT COUNT(*) FROM wallet.Wallets FOR SYSTEM_TIME ALL WHERE WalletId=@a)>1,1,0);
EXEC #Assert N'Temporal: wallet balance history retained', @ok;
SET @ok=IIF((SELECT SUM(IIF(Direction='C',Amount,-Amount)) FROM ledger.LedgerPostings)=0,1,0);
EXEC #Assert N'Reconciliation: SUM(credits) - SUM(debits) = 0', @ok;
SET @ok=IIF(NOT EXISTS (SELECT 1 FROM reporting.vw_WalletReconciliation WHERE Drift<>0),1,0);
EXEC #Assert N'Reconciliation: no cached balance drift', @ok;
GO
SELECT Id, IIF(Passed=1,'PASS','FAIL') AS Result, Name FROM #results ORDER BY Id;
-- The expected count catches assertions silently skipped by an aborted batch.
IF EXISTS (SELECT 1 FROM #results WHERE Passed=0) OR (SELECT COUNT(*) FROM #results) <> 24
    THROW 59999, 'TEST SUITE FAILED', 1;
PRINT 'ALL TESTS PASSED';
GO
