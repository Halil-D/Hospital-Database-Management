/* ============================================================================
   FILE 07: Authentication, User Management & Backup Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates stored procedures for user authentication (SHA-256), admin user
     creation, and full .bak database backups.
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

-- Authenticates a user on LoginForm by hashing the supplied password with SHA-256
-- (style 2 = uppercase hex without '0x' prefix) and matching against active accounts.
-- Returns 1 row containing the user's permission flags on success, or 0 rows on failure.
CREATE OR ALTER PROCEDURE dbo.sp_AuthenticateUser
    @Username NVARCHAR(50), @Password NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Hash NVARCHAR(128) = CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST(ISNULL(@Password, N'') AS VARCHAR(100))), 2);

    SELECT Username, IsAdmin, CanRead, CanInsert, CanUpdate, CanDelete
    FROM dbo.AppUsers
    WHERE LOWER(Username) = LOWER(TRIM(ISNULL(@Username, N''))) AND PasswordHash = @Hash AND IsActive = 1;
END
GO

-- Creates a new non-admin staff account from the "Users (Admin)" tab.
-- Validates non-empty fields and username uniqueness before hashing and inserting.
CREATE OR ALTER PROCEDURE dbo.sp_CreateAppUser
    @Username NVARCHAR(50), @Password NVARCHAR(100), @FullName NVARCHAR(100),
    @CanRead BIT = 1, @CanInsert BIT = 0, @CanUpdate BIT = 0, @CanDelete BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @Username = TRIM(ISNULL(@Username, N'')), @FullName = TRIM(ISNULL(@FullName, N''));

    IF @Username = N'' OR ISNULL(@Password, N'') = N'' OR @FullName = N''
        THROW 50001, N'Username, Password, and Full Name are required.', 1;
    IF EXISTS (SELECT 1 FROM dbo.AppUsers WHERE LOWER(Username) = LOWER(@Username))
        THROW 50002, N'A user with this username already exists.', 1;

    DECLARE @Hash NVARCHAR(128) = CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST(@Password AS VARCHAR(100))), 2);

    INSERT INTO dbo.AppUsers (Username, PasswordHash, FullName, RoleName, IsAdmin, CanRead, CanInsert, CanUpdate, CanDelete, IsActive)
    VALUES (@Username, @Hash, @FullName, N'Staff', 0, @CanRead, @CanInsert, @CanUpdate, @CanDelete, 1);
END
GO

-- Writes a full .bak backup of [MedicalExamTrackingDB] (WITH INIT overwrites an existing file).
-- If @BackupPath is omitted/blank, automatically uses SQL Server's configured default backup
-- directory (or C:\SQLBackups as fallback) and returns the resolved path via the OUTPUT parameter.
CREATE OR ALTER PROCEDURE dbo.sp_BackupDatabase
    @BackupPath NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @BackupPath = TRIM(ISNULL(@BackupPath, N''));

    IF @BackupPath = N''
    BEGIN
        DECLARE @Dir NVARCHAR(400) = ISNULL(NULLIF(TRIM(CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(400))), N''), N'C:\SQLBackups');
        IF RIGHT(@Dir, 1) = N'\' SET @Dir = LEFT(@Dir, LEN(@Dir) - 1);
        SET @BackupPath = CONCAT(@Dir, N'\MedicalExamTrackingDB.bak');
    END

    BACKUP DATABASE [MedicalExamTrackingDB] TO DISK = @BackupPath WITH INIT;
END
GO
