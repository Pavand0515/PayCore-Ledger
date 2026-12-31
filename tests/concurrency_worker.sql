SET NOCOUNT ON;
DECLARE @i INT = 0, @k VARCHAR(80);
WHILE @i < 200
BEGIN
    SET @k = CONCAT('$(RunId)', '-$(Dir)-', @i);
    EXEC ledger.usp_TransferFunds $(Src), $(Dst), 1, @k, @EmitReceipt=0;
    SET @i += 1;
END
