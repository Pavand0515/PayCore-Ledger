SET NOCOUNT ON;
DECLARE @i INT=1, @ref VARCHAR(64), @k VARCHAR(80), @w BIGINT, @pr BIGINT, @a BIGINT, @b BIGINT;
WHILE @i <= 2
BEGIN
    SELECT @ref = CONCAT('$(RunId)', '-u', @i), @k = CONCAT('$(RunId)', '-fund', @i), @w = NULL, @pr = NULL;
    EXEC wallet.usp_CreateWallet @ExternalUserRef=@ref, @FullName=N'Load User', @Email=N'load@example.com',
         @Phone='9000000000', @GovernmentId='FAKE-LOAD', @WalletId=@w OUTPUT, @EmitReceipt=0;
    EXEC ledger.usp_TopUpOrWithdraw @Action='INITIATE', @Operation='TOPUP', @WalletId=@w, @Amount=5000,
         @IdempotencyKey=@k, @PaymentRequestId=@pr OUTPUT, @EmitReceipt=0;
    EXEC ledger.usp_TopUpOrWithdraw @Action='SETTLE', @PaymentRequestId=@pr, @EmitReceipt=0;
    IF @i = 1 SET @a = @w ELSE SET @b = @w;
    SET @i += 1;
END
SELECT CONCAT(@a, ' ', @b);
