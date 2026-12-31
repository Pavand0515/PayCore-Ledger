CREATE TABLE [audit].[ApiRequestLog]
(
    [LogId]           BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT [PK_ApiRequestLog] PRIMARY KEY CLUSTERED,
    [LoggedAtUtc]     DATETIME2(7)   NOT NULL CONSTRAINT [DF_ApiLog_At] DEFAULT (SYSUTCDATETIME()),
    [ProcedureName]   SYSNAME        NOT NULL,
    [CallerName]      SYSNAME        NOT NULL,
    [IdempotencyKey]  VARCHAR(80)    NULL,
    [JournalId]       BIGINT         NULL,
    [Outcome]         VARCHAR(10)    NOT NULL,
    [ErrorNumber]     INT            NULL,
    [ErrorMessage]    NVARCHAR(2048) NULL,
    [Attempts]        INT            NOT NULL,
    [LastRetryError]  INT            NULL,
    CONSTRAINT [CK_ApiLog_Outcome] CHECK ([Outcome] IN ('SUCCESS','DUPLICATE','FAILED'))
);
GO
CREATE NONCLUSTERED INDEX [IX_ApiLog_LoggedAt] ON [audit].[ApiRequestLog] ([LoggedAtUtc]);
GO
CREATE TABLE [audit].[SecurityEvents]
(
    [EventId]     BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT [PK_SecurityEvents] PRIMARY KEY CLUSTERED,
    [LoggedAtUtc] DATETIME2(7)   NOT NULL CONSTRAINT [DF_SecEvt_At] DEFAULT (SYSUTCDATETIME()),
    [EventType]   VARCHAR(40)    NOT NULL,
    [CallerName]  SYSNAME        NOT NULL,
    [Detail]      NVARCHAR(400)  NULL
);
