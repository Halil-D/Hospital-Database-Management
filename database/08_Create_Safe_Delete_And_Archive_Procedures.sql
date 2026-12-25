/* ============================================================================
   FILE 08: Safe Deletion & Archiving Stored Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates the 3 transactional safe-delete stored procedures that archive
     deleted Examinations, Patients, and Doctors into their corresponding
     [Deleted ...] history tables before removing the active rows.
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

-- ----------------------------------------------------------------------------
-- sp_DeleteExaminationRecord:
-- Called by the C# app when deleting an examination. Passes the app's username
-- and deletion reason via SESSION_CONTEXT so trg_Examinations_InsteadOfDelete
-- records the true app user (rather than just the Windows SQL login) in the archive.
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_DeleteExaminationRecord
    @ExaminationID INT, @DeletedBy NVARCHAR(50) = N'Admin', @DeletionReason NVARCHAR(250) = N'User requested deletion'
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Examinations WHERE ExaminationID = @ExaminationID)
        THROW 50010, N'Examination record not found.', 1;

    BEGIN TRY
        BEGIN TRAN;
        -- Store metadata in the connection's session context for the INSTEAD OF DELETE trigger to read.
        EXEC sys.sp_set_session_context N'DeletedBy', @DeletedBy;
        EXEC sys.sp_set_session_context N'DeletionReason', @DeletionReason;
        -- Fires trg_Examinations_InsteadOfDelete (which archives the row + procedures, then deletes).
        DELETE FROM dbo.Examinations WHERE ExaminationID = @ExaminationID;
        -- Clear session context so pooled connections don't leak stale metadata to future queries.
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;
        THROW;
    END CATCH
END
GO

-- ----------------------------------------------------------------------------
-- sp_DeletePatientRecord:
-- Safely removes a patient inside a single transaction:
--   1. Deletes (and archives via trigger) all of the patient's Examinations first
--      so the foreign key on Examinations.PatientID is satisfied and no exam is lost.
--   2. Copies the patient's demographics into dbo.[Deleted Patient Records].
--   3. Deletes the row from dbo.Patients.
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_DeletePatientRecord
    @PatientID INT, @DeletedBy NVARCHAR(50) = N'Admin', @DeletionReason NVARCHAR(250) = N'Patient record removed'
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Patients WHERE PatientID = @PatientID)
        THROW 50011, N'Patient record not found.', 1;

    BEGIN TRY
        BEGIN TRAN;
        -- Step 1: Archive & remove all examinations linked to this patient (triggers trg_Examinations_InsteadOfDelete).
        DECLARE @CascadeReason NVARCHAR(250) = CONCAT(N'Cascade from Patient deletion: ', ISNULL(@DeletionReason, N''));
        EXEC sys.sp_set_session_context N'DeletedBy', @DeletedBy;
        EXEC sys.sp_set_session_context N'DeletionReason', @CascadeReason;
        DELETE FROM dbo.Examinations WHERE PatientID = @PatientID;
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;

        -- Step 2: Snapshot the patient record into [Deleted Patient Records].
        INSERT INTO dbo.[Deleted Patient Records]
            (OriginalPatientID, NationalID, FirstName, LastName, DateOfBirth, Gender, Phone, InsuranceProvider, DeletedBy, DeletionReason, DeletedAt)
        SELECT PatientID, NationalID, FirstName, LastName, DateOfBirth, Gender, Phone, InsuranceProvider,
               ISNULL(NULLIF(@DeletedBy, N''), SUSER_SNAME()),
               ISNULL(NULLIF(@DeletionReason, N''), N'Deleted via sp_DeletePatientRecord'), SYSDATETIME()
        FROM dbo.Patients WHERE PatientID = @PatientID;

        -- Step 3: Remove the patient now that all dependent exams are archived and gone.
        DELETE FROM dbo.Patients WHERE PatientID = @PatientID;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;
        THROW;
    END CATCH
END
GO

-- ----------------------------------------------------------------------------
-- sp_DeleteDoctorRecord:
-- Safely removes a doctor inside a single transaction:
--   1. Deletes (and archives via trigger) all of the doctor's Examinations first
--      so the foreign key on Examinations.DoctorID is satisfied and no exam is lost.
--   2. Copies the doctor's profile and department name into dbo.[Deleted Doctor's List].
--   3. Deletes the row from dbo.Doctors.
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_DeleteDoctorRecord
    @DoctorID INT, @DeletedBy NVARCHAR(50) = N'Admin', @DeletionReason NVARCHAR(250) = N'Doctor record removed'
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Doctors WHERE DoctorID = @DoctorID)
        THROW 50012, N'Doctor record not found.', 1;

    BEGIN TRY
        BEGIN TRAN;
        -- Step 1: Archive & remove all examinations linked to this doctor (triggers trg_Examinations_InsteadOfDelete).
        DECLARE @CascadeReason NVARCHAR(250) = CONCAT(N'Cascade from Doctor deletion: ', ISNULL(@DeletionReason, N''));
        EXEC sys.sp_set_session_context N'DeletedBy', @DeletedBy;
        EXEC sys.sp_set_session_context N'DeletionReason', @CascadeReason;
        DELETE FROM dbo.Examinations WHERE DoctorID = @DoctorID;
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;

        -- Step 2: Snapshot the doctor record into [Deleted Doctor's List].
        INSERT INTO dbo.[Deleted Doctor's List]
            (OriginalDoctorID, LicenseNumber, Title, FirstName, LastName, DepartmentID, DepartmentName,
             Phone, Email, HireDate, DeletedBy, DeletionReason, DeletedAt)
        SELECT doc.DoctorID, doc.LicenseNumber, doc.Title, doc.FirstName, doc.LastName,
               doc.DepartmentID, dept.DepartmentName, doc.Phone, doc.Email, doc.HireDate,
               ISNULL(NULLIF(@DeletedBy, N''), SUSER_SNAME()),
               ISNULL(NULLIF(@DeletionReason, N''), N'Deleted via sp_DeleteDoctorRecord'), SYSDATETIME()
        FROM dbo.Doctors doc
        JOIN dbo.Departments dept ON doc.DepartmentID = dept.DepartmentID
        WHERE doc.DoctorID = @DoctorID;

        -- Step 3: Remove the doctor now that all dependent exams are archived and gone.
        DELETE FROM dbo.Doctors WHERE DoctorID = @DoctorID;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC sys.sp_set_session_context N'DeletedBy', NULL;
        EXEC sys.sp_set_session_context N'DeletionReason', NULL;
        THROW;
    END CATCH
END
GO
