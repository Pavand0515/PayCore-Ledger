CREATE TABLE [wallet].[Users]
(
    [UserId]          BIGINT        IDENTITY(1,1) NOT NULL,
    [ExternalUserRef] VARCHAR(64)   NOT NULL,
    [FullName]        NVARCHAR(200) NOT NULL,
    [Email]           NVARCHAR(256) MASKED WITH (FUNCTION = 'email()') NOT NULL,
    [Phone]           VARCHAR(20)   MASKED WITH (FUNCTION = 'partial(0,"XXXXXX",4)') NOT NULL,
    [GovernmentId]    VARCHAR(40)   MASKED WITH (FUNCTION = 'partial(0,"XXXXXXXX",4)') NOT NULL,
    [KycTier]         TINYINT       NOT NULL CONSTRAINT [DF_Users_KycTier] DEFAULT (1),
    [KycStatus]       VARCHAR(10)   NOT NULL CONSTRAINT [DF_Users_KycStatus] DEFAULT ('PENDING'),
    [CreatedAtUtc]    DATETIME2(7)  NOT NULL CONSTRAINT [DF_Users_Created] DEFAULT (SYSUTCDATETIME()),
    [ValidFrom]       DATETIME2(7)  GENERATED ALWAYS AS ROW START NOT NULL,
    [ValidTo]         DATETIME2(7)  GENERATED ALWAYS AS ROW END   NOT NULL,
    PERIOD FOR SYSTEM_TIME ([ValidFrom], [ValidTo]),
    CONSTRAINT [PK_Users] PRIMARY KEY CLUSTERED ([UserId]),
    CONSTRAINT [UQ_Users_ExternalUserRef] UNIQUE ([ExternalUserRef]),
    CONSTRAINT [CK_Users_KycTier] CHECK ([KycTier] IN (0,1,2)),
    CONSTRAINT [CK_Users_KycStatus] CHECK ([KycStatus] IN ('PENDING','VERIFIED','REJECTED'))
)
WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = [audit].[UsersHistory]));
