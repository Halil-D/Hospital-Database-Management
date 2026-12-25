/* ============================================================================
   FILE 06: Data Import Upsert Stored Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Update-or-insert (upsert) stored procedures called row-by-row inside a
     transaction by DataTransferService.ImportFile().
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

-- Upserts a procedure catalog entry matched by unique ProcedureCode.
-- Sets @ActionTaken to 'UPDATED' or 'INSERTED' so the app can display import totals.
CREATE OR ALTER PROCEDURE dbo.sp_ImportProcedureCatalogItem
    @ProcedureCode VARCHAR(15), @ProcedureName NVARCHAR(120), @Category NVARCHAR(50),
    @StandardFee DECIMAL(10,2), @EstimatedDurationMin INT, @RequiresFasting BIT,
    @Description NVARCHAR(300) = NULL, @ActionTaken VARCHAR(10) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.ProcedureCatalog
    SET ProcedureName = @ProcedureName, Category = @Category, StandardFee = @StandardFee,
        EstimatedDurationMin = @EstimatedDurationMin, RequiresFasting = @RequiresFasting, Description = @Description
    WHERE ProcedureCode = @ProcedureCode;

    IF @@ROWCOUNT > 0 SET @ActionTaken = 'UPDATED';
    ELSE
    BEGIN
        INSERT INTO dbo.ProcedureCatalog (ProcedureCode, ProcedureName, Category, StandardFee, EstimatedDurationMin, RequiresFasting, Description)
        VALUES (@ProcedureCode, @ProcedureName, @Category, @StandardFee, @EstimatedDurationMin, @RequiresFasting, @Description);
        SET @ActionTaken = 'INSERTED';
    END
END
GO

-- Upserts a patient record matched by unique 11-digit NationalID.
-- Cleans empty BloodType to NULL and falls back to default SGK insurance if blank.
CREATE OR ALTER PROCEDURE dbo.sp_ImportPatientRecord
    @NationalID CHAR(11), @FirstName NVARCHAR(50), @LastName NVARCHAR(50), @DateOfBirth DATE, @Gender CHAR(1),
    @BloodType VARCHAR(5) = NULL, @Phone VARCHAR(20), @Email VARCHAR(100) = NULL, @Address NVARCHAR(250) = NULL,
    @InsuranceProvider NVARCHAR(100) = N'General Health Insurance (SGK)', @ActionTaken VARCHAR(10) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @BloodType = NULLIF(TRIM(@BloodType), '');
    SET @InsuranceProvider = ISNULL(NULLIF(TRIM(@InsuranceProvider), N''), N'General Health Insurance (SGK)');

    UPDATE dbo.Patients
    SET FirstName = @FirstName, LastName = @LastName, DateOfBirth = @DateOfBirth, Gender = @Gender,
        BloodType = @BloodType, Phone = @Phone, Email = @Email, Address = @Address, InsuranceProvider = @InsuranceProvider
    WHERE NationalID = @NationalID;

    IF @@ROWCOUNT > 0 SET @ActionTaken = 'UPDATED';
    ELSE
    BEGIN
        INSERT INTO dbo.Patients (NationalID, FirstName, LastName, DateOfBirth, Gender, BloodType, Phone, Email, Address, InsuranceProvider)
        VALUES (@NationalID, @FirstName, @LastName, @DateOfBirth, @Gender, @BloodType, @Phone, @Email, @Address, @InsuranceProvider);
        SET @ActionTaken = 'INSERTED';
    END
END
GO
