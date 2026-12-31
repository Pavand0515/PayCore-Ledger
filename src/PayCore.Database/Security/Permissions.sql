-- Payment API: named procedures only. No table, view or schema grants.
-- Ownership chaining (all schemas owned by dbo) lets the procedures reach the tables.
GRANT EXECUTE ON OBJECT::[wallet].[usp_CreateWallet]    TO [role_payment_api];
GO
GRANT EXECUTE ON OBJECT::[ledger].[usp_TransferFunds]   TO [role_payment_api];
GO
GRANT EXECUTE ON OBJECT::[ledger].[usp_TopUpOrWithdraw] TO [role_payment_api];
GO
GRANT EXECUTE ON OBJECT::[ledger].[usp_RefundTransaction] TO [role_payment_api];
GO
-- Finance auditor: read ledger and reporting; run reporting procedures.
GRANT SELECT  ON SCHEMA::[ledger]    TO [role_finance_auditor];
GO
GRANT SELECT  ON SCHEMA::[reporting] TO [role_finance_auditor];
GO
GRANT EXECUTE ON SCHEMA::[reporting] TO [role_finance_auditor];
GO
