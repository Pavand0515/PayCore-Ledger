/* 5 users, 10 transactions, duplicate retry, refund, temporal history, reconciliation.
   Re-runnable; every run adds new users. Never run against production. */
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
DECLARE @run CHAR(8) = LEFT(CONVERT(CHAR(36), NEWID()), 8), @i INT = 1, @w BIGINT, @pr BIGINT, @fund DECIMAL(19,4) = 5000;
DECLARE @wallets TABLE (N INT PRIMARY KEY, WalletId BIGINT, Ref VARCHAR(64));
DECLARE @ref VARCHAR(64), @name NVARCHAR(200), @mail NVARCHAR(256), @k VARCHAR(80), @gov VARCHAR(40);

-- Transactions 1-5: one settled top-up per user
WHILE @i <= 5
BEGIN
    SELECT @ref = CONCAT('smoke-', @run, '-', @i), @name = CONCAT(N'Smoke User ', @i),
           @mail = CONCAT(N'user', @i, N'@example.com'), @gov = CONCAT('FAKE-ID-000', @i),
           @k = CONCAT('smk-', @run, '-top-', @i), @w = NULL, @pr = NULL;
    EXEC wallet.usp_CreateWallet @ExternalUserRef=@ref, @FullName=@name, @Email=@mail,
         @Phone='9000000000', @GovernmentId=@gov, @WalletId=@w OUTPUT, @EmitReceipt=0;
    EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='TOPUP', @WalletId=@w, @Amount=@fund,
         @IdempotencyKey=@k, @PaymentRequestId=@pr OUTPUT, @EmitReceipt=0;
    EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr, @EmitReceipt=0;
    INSERT @wallets VALUES (@i, @w, @ref);
    SET @i += 1;
END

DECLARE @w1 BIGINT=(SELECT WalletId FROM @wallets WHERE N=1), @w2 BIGINT=(SELECT WalletId FROM @wallets WHERE N=2),
        @w3 BIGINT=(SELECT WalletId FROM @wallets WHERE N=3), @w4 BIGINT=(SELECT WalletId FROM @wallets WHERE N=4),
        @w5 BIGINT=(SELECT WalletId FROM @wallets WHERE N=5), @j1 BIGINT,
        @k1 VARCHAR(80)=CONCAT('smk-',@run,'-t1'), @k2 VARCHAR(80)=CONCAT('smk-',@run,'-t2'),
        @k3 VARCHAR(80)=CONCAT('smk-',@run,'-t3'), @k4 VARCHAR(80)=CONCAT('smk-',@run,'-wd'),
        @k5 VARCHAR(80)=CONCAT('smk-',@run,'-rf');

-- Transactions 6-8: transfers
EXEC ledger.usp_TransferFunds @w1, @w2, 750, @k1, @JournalId=@j1 OUTPUT;
EXEC ledger.usp_TransferFunds @w2, @w3, 300, @k2;
EXEC ledger.usp_TransferFunds @w4, @w5, 1250.50, @k3;

-- Transaction 9: withdrawal, held then settled
SET @pr = NULL;
EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='WITHDRAW', @WalletId=@w5, @Amount=1000,
     @IdempotencyKey=@k4, @PaymentRequestId=@pr OUTPUT;
EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr;

PRINT '--- Duplicate retry of transfer 1 (IsDuplicate = 1, same JournalId) ---';
EXEC ledger.usp_TransferFunds @w1, @w2, 750, @k1;

PRINT '--- Transaction 10: refund of transfer 1 ---';
EXEC ledger.usp_RefundTransaction @j1, @k5, N'Customer dispute';

DECLARE @r1 VARCHAR(64) = (SELECT Ref FROM @wallets WHERE N=1);
EXEC wallet.usp_SetKycTier @r1, 2, 'VERIFIED';

PRINT '--- Wallet 1 balance history ---';
SELECT WalletId, Balance, ValidFrom, ValidTo FROM wallet.Wallets FOR SYSTEM_TIME ALL
WHERE WalletId = @w1 ORDER BY ValidFrom;
PRINT '--- User 1 KYC history ---';
SELECT ExternalUserRef, KycTier, KycStatus, ValidFrom, ValidTo FROM wallet.Users FOR SYSTEM_TIME ALL
WHERE ExternalUserRef = @r1 ORDER BY ValidFrom;

PRINT '--- Final balances (expected 5000, 4700, 5300, 3749.50, 5250.50) ---';
SELECT s.N, w.WalletId, w.Balance FROM @wallets s JOIN wallet.Wallets w ON w.WalletId = s.WalletId ORDER BY s.N;

PRINT '--- Reconciliation ---';
EXEC reporting.usp_DailyReconciliation @FailOnBreak = 1;
GO
