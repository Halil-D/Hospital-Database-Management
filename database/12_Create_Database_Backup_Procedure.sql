/* ============================================================================
   FILE 12: Database Backup Stored Procedure (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates dbo.sp_BackupDatabase to write full .bak backups of
     [MedicalExamTrackingDB] (defaulting to SQL Server's default backup folder).
   ============================================================================ */

USE [MedicalExamTrackingDB];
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
