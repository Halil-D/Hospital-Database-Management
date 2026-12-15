/* ============================================================================
   FILE 00: ALL-IN-ONE SETUP SCRIPT FOR SSMS (Open and Press F5)
   ============================================================================
   Convenience bundle combining Files 01, 02, and 03 in execution order:
     - File 01: Creates [MedicalExamTrackingDB], all 10 tables, and indexes
     - File 02: Creates triggers, summary view, and all stored procedures
     - File 03: Inserts sample users, clinical data, and an archive demo
   ============================================================================ */

/* ============================================================================
   FILE 01: Database, Tables, Constraints, Defaults, and Indexes (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates the [MedicalExamTrackingDB] database (if it does not already exist)
     and rebuilds all 10 tables from scratch:
       - Core clinical data : Departments, Doctors, Patients, ProcedureCatalog,
                              Examinations, ExaminationProcedures
       - App security       : AppUsers
       - History & auditing : [Deleted Examination Records],
                              [Deleted Patient Records], ProcedureAuditLog
     Also creates 3 covering indexes to speed up name lookups and joins.

   Note: Re-running this script drops and recreates all tables (wiping data).
   ============================================================================ */

-- Switch to the system 'master' database so we can check/create our database.
USE [master];
GO

IF DB_ID(N'MedicalExamTrackingDB') IS NULL CREATE DATABASE [MedicalExamTrackingDB];
GO

-- Switch into the hospital tracking database for all subsequent table definitions.
USE [MedicalExamTrackingDB];
GO

-- Drop existing tables in child-before-parent order so foreign-key constraints
-- do not block a clean rebuild.
DROP TABLE IF EXISTS
    dbo.ExaminationProcedures, dbo.Examinations, dbo.ProcedureCatalog,
    dbo.Doctors, dbo.Patients, dbo.Departments,
    dbo.[Deleted Examination Records], dbo.[Deleted Patient Records],
    dbo.ProcedureAuditLog, dbo.AppUsers;
GO

-- ----------------------------------------------------------------------------
-- 1. Departments: Hospital medical units (e.g., Cardiology, Neurology).
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.Departments (
    DepartmentID   INT IDENTITY PRIMARY KEY,                            -- Auto-incrementing unique ID
    DepartmentCode VARCHAR(10)   NOT NULL UNIQUE,                       -- Short code (e.g., 'CARD', 'NEUR')
    DepartmentName NVARCHAR(100) NOT NULL UNIQUE,                       -- Full display name
    FloorNumber    INT           NOT NULL DEFAULT 1 CHECK (FloorNumber BETWEEN -3 AND 30), -- Basement -3 up to floor 30
    PhoneExtension VARCHAR(10)   NULL,                                  -- Internal hospital extension number
    IsActive       BIT           NOT NULL DEFAULT 1,                    -- 1 = active, 0 = closed/inactive
    CreatedAt      DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()         -- Timestamp when the department was added
);

-- ----------------------------------------------------------------------------
-- 2. Doctors: Physicians assigned to a specific department.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.Doctors (
    DoctorID      INT IDENTITY PRIMARY KEY,
    LicenseNumber VARCHAR(20)   NOT NULL UNIQUE,                        -- Official medical license identifier
    FirstName     NVARCHAR(50)  NOT NULL,
    LastName      NVARCHAR(50)  NOT NULL,
    Title         NVARCHAR(40)  NOT NULL DEFAULT N'Specialist Dr.',     -- Academic/clinical title (e.g., 'Prof. Dr.')
    DepartmentID  INT           NOT NULL REFERENCES dbo.Departments(DepartmentID) ON UPDATE CASCADE, -- Links doctor to a department
    Phone         VARCHAR(20)   NULL,
    Email         VARCHAR(100)  NULL,
    IsActive      BIT           NOT NULL DEFAULT 1,                     -- Inactive doctors are excluded from active counts
    HireDate      DATE          NOT NULL DEFAULT CAST(GETDATE() AS DATE)
);

-- ----------------------------------------------------------------------------
-- 3. Patients: Patient registry with basic demographics and insurance details.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.Patients (
    PatientID         INT IDENTITY PRIMARY KEY,
    -- NationalID must be exactly 11 digits (0-9) and unique per patient.
    NationalID        CHAR(11)      NOT NULL UNIQUE CHECK (LEN(NationalID) = 11 AND NationalID NOT LIKE '%[^0-9]%'),
    FirstName         NVARCHAR(50)  NOT NULL,
    LastName          NVARCHAR(50)  NOT NULL,
    DateOfBirth       DATE          NOT NULL CHECK (DateOfBirth <= CAST(GETDATE() AS DATE)), -- Cannot be a future date
    Gender            CHAR(1)       NOT NULL CHECK (Gender IN ('M','F','O')),                -- Male / Female / Other
    BloodType         VARCHAR(5)    NULL     CHECK (BloodType IS NULL OR BloodType IN ('A+','A-','B+','B-','AB+','AB-','O+','O-')),
    Phone             VARCHAR(20)   NOT NULL,
    Email             VARCHAR(100)  NULL,
    Address           NVARCHAR(250) NULL,
    InsuranceProvider NVARCHAR(100) NOT NULL DEFAULT N'General Health Insurance (SGK)',
    RegisteredAt      DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);

-- ----------------------------------------------------------------------------
-- 4. ProcedureCatalog: Master price list of medical procedures, labs & scans.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.ProcedureCatalog (
    ProcedureTypeID      INT IDENTITY PRIMARY KEY,
    ProcedureCode        VARCHAR(15)   NOT NULL UNIQUE,                 -- Standard billing/catalog code (e.g., 'PROC-MRI01')
    ProcedureName        NVARCHAR(120) NOT NULL,
    Category             NVARCHAR(50)  NOT NULL DEFAULT N'Examination' CHECK (Category IN (N'Examination', N'Diagnostic Imaging', N'Laboratory', N'Minor Intervention', N'Consultation')),
    StandardFee          DECIMAL(10,2) NOT NULL DEFAULT 0.00 CHECK (StandardFee >= 0),
    EstimatedDurationMin INT           NOT NULL DEFAULT 20   CHECK (EstimatedDurationMin BETWEEN 5 AND 480), -- 5 min to 8 hours
    RequiresFasting      BIT           NOT NULL DEFAULT 0,              -- 1 = patient must fast beforehand
    Description          NVARCHAR(300) NULL
);

-- ----------------------------------------------------------------------------
-- 5. Examinations: Individual clinical visits linking a Patient and a Doctor.
--    TotalProcedureCost and UpdatedAt are automatically maintained by triggers.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.Examinations (
    ExaminationID      INT IDENTITY PRIMARY KEY,
    PatientID          INT           NOT NULL REFERENCES dbo.Patients(PatientID),
    DoctorID           INT           NOT NULL REFERENCES dbo.Doctors(DoctorID),
    ExaminationDate    DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME(),
    ChiefComplaint     NVARCHAR(300) NOT NULL,                          -- Main symptom/reason for visit
    Diagnosis          NVARCHAR(300) NULL,                              -- Clinical diagnosis (may be NULL while still Scheduled)
    ICD10Code          VARCHAR(10)   NULL,                              -- International disease classification code (e.g., 'I10')
    BloodPressure      VARCHAR(15)   NULL,                              -- Recorded as text like '120/80'
    HeartRateBPM       INT           NULL     CHECK (HeartRateBPM IS NULL OR HeartRateBPM BETWEEN 20 AND 260),
    TemperatureC       DECIMAL(4,1)  NULL     CHECK (TemperatureC IS NULL OR TemperatureC BETWEEN 30.0 AND 45.0),
    Status             NVARCHAR(20)  NOT NULL DEFAULT N'Scheduled' CHECK (Status IN (N'Scheduled', N'In Progress', N'Completed', N'Cancelled')),
    TotalProcedureCost DECIMAL(10,2) NOT NULL DEFAULT 0.00 CHECK (TotalProcedureCost >= 0), -- Auto-recalculated by trg_ExamProcedures_RecalculateTotal
    FollowUpDate       DATE          NULL,
    Notes              NVARCHAR(500) NULL,
    CreatedBy          NVARCHAR(50)  NOT NULL DEFAULT N'Admin',
    UpdatedAt          DATETIME2(0)  NULL                               -- Auto-updated on changes via triggers
);

-- ----------------------------------------------------------------------------
-- 6. ExaminationProcedures: Junction/line-item table listing every procedure
--    ordered or performed during an Examination.
--    ON DELETE CASCADE ensures child procedures disappear if an exam is deleted.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.ExaminationProcedures (
    ExamProcedureID INT IDENTITY PRIMARY KEY,
    ExaminationID   INT           NOT NULL REFERENCES dbo.Examinations(ExaminationID) ON UPDATE CASCADE ON DELETE CASCADE,
    ProcedureTypeID INT           NOT NULL REFERENCES dbo.ProcedureCatalog(ProcedureTypeID) ON UPDATE CASCADE,
    Quantity        INT           NOT NULL DEFAULT 1    CHECK (Quantity >= 1),
    AppliedFee      DECIMAL(10,2) NOT NULL DEFAULT 0.00 CHECK (AppliedFee >= 0), -- Actual fee charged (may differ from catalog StandardFee)
    ResultSummary   NVARCHAR(400) NULL,                                           -- Clinical findings / lab result summary
    ProcedureStatus NVARCHAR(20)  NOT NULL DEFAULT N'Ordered' CHECK (ProcedureStatus IN (N'Ordered', N'Completed', N'Cancelled')),
    PerformedAt     DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);

-- ----------------------------------------------------------------------------
-- 7. AppUsers: Desktop app login accounts and fine-grained CRUD permissions.
--    Passwords are stored as uppercase SHA-256 hex hashes (never plaintext).
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.AppUsers (
    UserID       INT IDENTITY PRIMARY KEY,
    Username     NVARCHAR(50)  NOT NULL UNIQUE,
    PasswordHash NVARCHAR(128) NOT NULL,                                -- SHA-256 hex string generated by HASHBYTES
    FullName     NVARCHAR(100) NOT NULL,
    RoleName     NVARCHAR(30)  NOT NULL DEFAULT N'Staff',
    IsAdmin      BIT           NOT NULL DEFAULT 0,                      -- Admins bypass individual flags and can manage users/backups
    CanRead      BIT           NOT NULL DEFAULT 1,
    CanInsert    BIT           NOT NULL DEFAULT 0,
    CanUpdate    BIT           NOT NULL DEFAULT 0,
    CanDelete    BIT           NOT NULL DEFAULT 0,
    IsActive     BIT           NOT NULL DEFAULT 1,                      -- 0 = account locked/disabled
    CreatedAt    DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);

-- ----------------------------------------------------------------------------
-- 8. [Deleted Examination Records]: Read-only archive table populated
--    automatically by trg_Examinations_InsteadOfDelete whenever an exam is deleted.
--    Stores denormalized names and a text snapshot of attached procedures so the
--    historical record stays readable even if the patient/doctor is later removed.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.[Deleted Examination Records] (
    ArchiveID             INT IDENTITY PRIMARY KEY,
    OriginalExaminationID INT           NOT NULL,
    PatientID             INT           NOT NULL,
    PatientFullName       NVARCHAR(110) NOT NULL,
    DoctorID              INT           NOT NULL,
    DoctorFullName        NVARCHAR(150) NOT NULL,
    ExaminationDate       DATETIME2(0)  NOT NULL,
    ChiefComplaint        NVARCHAR(300) NOT NULL,
    Diagnosis             NVARCHAR(300) NULL,
    Status                NVARCHAR(20)  NOT NULL,
    TotalProcedureCost    DECIMAL(10,2) NOT NULL,
    ProceduresSnapshot    NVARCHAR(MAX) NULL,                           -- Semicolon-separated summary of procedures attached at deletion time
    DeletedBy             NVARCHAR(50)  NOT NULL DEFAULT SUSER_SNAME(),
    DeletionReason        NVARCHAR(250) NULL,
    DeletedAt             DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);

-- ----------------------------------------------------------------------------
-- 9. [Deleted Patient Records]: Read-only archive populated by sp_DeletePatientRecord
--    before a patient row is removed from dbo.Patients.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.[Deleted Patient Records] (
    ArchiveID         INT IDENTITY PRIMARY KEY,
    OriginalPatientID INT           NOT NULL,
    NationalID        CHAR(11)      NOT NULL,
    FirstName         NVARCHAR(50)  NOT NULL,
    LastName          NVARCHAR(50)  NOT NULL,
    DateOfBirth       DATE          NOT NULL,
    Gender            CHAR(1)       NOT NULL,
    Phone             VARCHAR(20)   NOT NULL,
    InsuranceProvider NVARCHAR(100) NOT NULL,
    DeletedBy         NVARCHAR(50)  NOT NULL DEFAULT SUSER_SNAME(),
    DeletionReason    NVARCHAR(250) NULL,
    DeletedAt         DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);

-- ----------------------------------------------------------------------------
-- 10. ProcedureAuditLog: Append-only change history written by triggers to track
--     inserts, updates, and deletes across Examinations, ExaminationProcedures,
--     and AppUsers.
-- ----------------------------------------------------------------------------
CREATE TABLE dbo.ProcedureAuditLog (
    AuditID       INT IDENTITY PRIMARY KEY,
    TableName     NVARCHAR(60)  NOT NULL,
    RecordID      INT           NOT NULL,
    OperationType VARCHAR(15)   NOT NULL,                               -- 'INSERT', 'UPDATE', or 'DELETE'
    OldValues     NVARCHAR(500) NULL,
    NewValues     NVARCHAR(500) NULL,
    ChangedBy     NVARCHAR(50)  NOT NULL DEFAULT SUSER_SNAME(),
    ChangedAt     DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);
GO

-- ----------------------------------------------------------------------------
-- Non-clustered covering indexes (INCLUDE columns avoid extra key lookups
-- during patient name searches, report joins, and cost recalculations).
-- ----------------------------------------------------------------------------
CREATE INDEX IX_Patients_LastName_FirstName  ON dbo.Patients (LastName, FirstName) INCLUDE (NationalID, Phone, InsuranceProvider);
CREATE INDEX IX_Examinations_PatientID       ON dbo.Examinations (PatientID) INCLUDE (DoctorID, ExaminationDate, Status, TotalProcedureCost);
CREATE INDEX IX_ExamProcedures_ExaminationID ON dbo.ExaminationProcedures (ExaminationID) INCLUDE (ProcedureTypeID, Quantity, AppliedFee, ProcedureStatus);
GO


/* ============================================================================
   FILE 02: Triggers (FOR & INSTEAD OF), View, and Stored Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Adds all programmable database logic to [MedicalExamTrackingDB]:
       - Section A: 4 Triggers (auto cost recalculation, update auditing,
                    examination delete archiving, and protecting the Admin user)
       - Section B: 1 Summary View (joins exams with patient, doctor, department)
       - Section C: 2 Safe-Delete & Archiving Procedures (exams and patients)
       - Section D: 5 Parameterized Report Procedures (called by the Reports tab)
       - Section E: 2 Bulk-Import Upsert Procedures (update-or-insert by natural key)
       - Section F: 3 Auth, User Management & Backup Procedures
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

/* ============================================================================
   SECTION A: TRIGGERS (2 AFTER/FOR Triggers + 2 INSTEAD OF Triggers)
   ============================================================================ */

-- ----------------------------------------------------------------------------
-- Trigger 1 (FOR INSERT, UPDATE, DELETE on ExaminationProcedures):
-- Whenever procedures are added, modified, or removed for an examination:
--   1. Recalculates Examinations.TotalProcedureCost (excluding 'Cancelled' items)
--      and refreshes Examinations.UpdatedAt.
--   2. Logs pure INSERT and DELETE events to dbo.ProcedureAuditLog.
-- Note: Uses SQL Server's virtual 'inserted' (new rows) and 'deleted' (old rows)
--       tables so multi-row statements are handled accurately in one set operation.
-- ----------------------------------------------------------------------------
CREATE OR ALTER TRIGGER dbo.trg_ExamProcedures_RecalculateTotal
ON dbo.ExaminationProcedures FOR INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;

    -- Collect the distinct ExaminationIDs touched by this statement.
    DECLARE @Affected TABLE (ExaminationID INT PRIMARY KEY);
    INSERT INTO @Affected SELECT ExaminationID FROM inserted WHERE ExaminationID IS NOT NULL
                          UNION SELECT ExaminationID FROM deleted WHERE ExaminationID IS NOT NULL;

    -- Re-sum Quantity * AppliedFee for every non-cancelled procedure on each affected exam.
    -- OUTER APPLY runs the sum per exam; ISNULL(..., 0.00) handles exams with zero active procedures.
    UPDATE e
    SET e.TotalProcedureCost = ISNULL(c.TotalCost, 0.00), e.UpdatedAt = SYSDATETIME()
    FROM dbo.Examinations e
    JOIN @Affected a ON e.ExaminationID = a.ExaminationID
    OUTER APPLY (
        SELECT SUM(CAST(ep.Quantity AS DECIMAL(10,2)) * ep.AppliedFee) AS TotalCost
        FROM dbo.ExaminationProcedures ep
        WHERE ep.ExaminationID = e.ExaminationID AND ep.ProcedureStatus <> N'Cancelled'
    ) c;

    -- Audit pure INSERTs (rows exist in 'inserted' only).
    IF EXISTS (SELECT 1 FROM inserted) AND NOT EXISTS (SELECT 1 FROM deleted)
        INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues)
        SELECT N'ExaminationProcedures', i.ExamProcedureID, 'INSERT', NULL,
               CONCAT(N'ExamID=', i.ExaminationID, N', ProcTypeID=', i.ProcedureTypeID, N', Qty=', i.Quantity, N', Fee=', i.AppliedFee, N', Status=', i.ProcedureStatus)
        FROM inserted i;

    -- Audit pure DELETEs (rows exist in 'deleted' only).
    IF EXISTS (SELECT 1 FROM deleted) AND NOT EXISTS (SELECT 1 FROM inserted)
        INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues)
        SELECT N'ExaminationProcedures', d.ExamProcedureID, 'DELETE',
               CONCAT(N'ExamID=', d.ExaminationID, N', ProcTypeID=', d.ProcedureTypeID, N', Qty=', d.Quantity, N', Fee=', d.AppliedFee, N', Status=', d.ProcedureStatus), NULL
        FROM deleted d;
END
GO

-- ----------------------------------------------------------------------------
-- Trigger 2 (FOR UPDATE on Examinations):
-- Automatically stamps UpdatedAt whenever an examination row is modified and
-- writes an audit entry whenever Status, Diagnosis, or TotalProcedureCost changes.
-- ----------------------------------------------------------------------------
CREATE OR ALTER TRIGGER dbo.trg_Examinations_AuditUpdate
ON dbo.Examinations FOR UPDATE AS
BEGIN
    SET NOCOUNT ON;
    -- Guard against infinite recursion: the UPDATE on UpdatedAt below re-fires this trigger
    -- if recursive triggers are enabled, so exit immediately when nest level > 1.
    IF TRIGGER_NESTLEVEL(OBJECT_ID(N'dbo.trg_Examinations_AuditUpdate')) > 1 RETURN;

    -- Stamp the modification timestamp on all updated examination rows.
    UPDATE e SET e.UpdatedAt = SYSDATETIME()
    FROM dbo.Examinations e JOIN inserted i ON e.ExaminationID = i.ExaminationID;

    -- Only write an audit record when key clinical/financial fields actually changed.
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues)
    SELECT N'Examinations', i.ExaminationID, 'UPDATE',
           CONCAT(N'Status=', d.Status, N', Diagnosis=', ISNULL(d.Diagnosis, N'N/A'), N', Cost=', d.TotalProcedureCost),
           CONCAT(N'Status=', i.Status, N', Diagnosis=', ISNULL(i.Diagnosis, N'N/A'), N', Cost=', i.TotalProcedureCost)
    FROM inserted i JOIN deleted d ON i.ExaminationID = d.ExaminationID
    WHERE ISNULL(d.Status, N'') <> ISNULL(i.Status, N'') OR ISNULL(d.Diagnosis, N'') <> ISNULL(i.Diagnosis, N'') OR d.TotalProcedureCost <> i.TotalProcedureCost;
END
GO

-- ----------------------------------------------------------------------------
-- Trigger 3 (INSTEAD OF DELETE on Examinations):
-- Intercepts EVERY DELETE against dbo.Examinations so clinical history is never
-- silently lost:
--   1. Reads optional DeletedBy / DeletionReason metadata passed via SESSION_CONTEXT
--      by sp_DeleteExaminationRecord or sp_DeletePatientRecord (falls back to SQL login).
--   2. Copies the examination + denormalized patient/doctor names + a STRING_AGG snapshot
--      of all attached procedures into dbo.[Deleted Examination Records].
--   3. Logs the deletion to dbo.ProcedureAuditLog.
--   4. Finally deletes the child ExaminationProcedures and the parent Examination row.
-- ----------------------------------------------------------------------------
CREATE OR ALTER TRIGGER dbo.trg_Examinations_InsteadOfDelete
ON dbo.Examinations INSTEAD OF DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM deleted) RETURN;

    -- Pull app-level user & reason from SESSION_CONTEXT if the caller set them; otherwise use defaults.
    DECLARE @DeletedBy NVARCHAR(50)  = ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'DeletedBy') AS NVARCHAR(50)), N''), SUSER_SNAME());
    DECLARE @Reason    NVARCHAR(250) = ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'DeletionReason') AS NVARCHAR(250)), N''), N'Archived via INSTEAD OF DELETE Trigger');

    -- Archive each deleted examination along with a single-string summary of its procedures.
    INSERT INTO dbo.[Deleted Examination Records]
        (OriginalExaminationID, PatientID, PatientFullName, DoctorID, DoctorFullName,
         ExaminationDate, ChiefComplaint, Diagnosis, Status, TotalProcedureCost, ProceduresSnapshot, DeletedBy, DeletionReason, DeletedAt)
    SELECT
        d.ExaminationID, d.PatientID, CONCAT(p.FirstName, N' ', p.LastName),
        d.DoctorID, CONCAT(doc.Title, N' ', doc.FirstName, N' ', doc.LastName),
        d.ExaminationDate, d.ChiefComplaint, d.Diagnosis, d.Status, d.TotalProcedureCost,
        ISNULL(snap.Summary, N'No additional procedures attached'), @DeletedBy, @Reason, SYSDATETIME()
    FROM deleted d
    JOIN dbo.Patients p  ON d.PatientID = p.PatientID
    JOIN dbo.Doctors doc ON d.DoctorID  = doc.DoctorID
    OUTER APPLY (
        -- Combine all procedures belonging to this exam into one semicolon-separated summary string.
        SELECT STRING_AGG(CONCAT(pc.ProcedureCode, N' - ', pc.ProcedureName, N' (x', ep.Quantity, N', ', ep.AppliedFee, N')'), N'; ') AS Summary
        FROM dbo.ExaminationProcedures ep JOIN dbo.ProcedureCatalog pc ON ep.ProcedureTypeID = pc.ProcedureTypeID
        WHERE ep.ExaminationID = d.ExaminationID
    ) snap;

    -- Record the deletion event in the central audit log.
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues)
    SELECT N'Examinations', d.ExaminationID, 'DELETE',
           CONCAT(N'PatientID=', d.PatientID, N', DoctorID=', d.DoctorID, N', Status=', d.Status, N', Cost=', d.TotalProcedureCost),
           N'Moved to [Deleted Examination Records]'
    FROM deleted d;

    -- Because this is an INSTEAD OF trigger, SQL Server did not perform the actual delete yet —
    -- remove child procedures first, then remove the examination row itself.
    DELETE ep FROM dbo.ExaminationProcedures ep JOIN deleted d ON ep.ExaminationID = d.ExaminationID;
    DELETE e  FROM dbo.Examinations e           JOIN deleted d ON e.ExaminationID  = d.ExaminationID;
END
GO

-- ----------------------------------------------------------------------------
-- Trigger 4 (INSTEAD OF DELETE on AppUsers):
-- Security safeguard that blocks anyone from deleting the built-in "Admin"
-- account, while auditing and completing deletions of any other user account.
-- ----------------------------------------------------------------------------
CREATE OR ALTER TRIGGER dbo.trg_AppUsers_ProtectAdminDelete
ON dbo.AppUsers INSTEAD OF DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted WHERE LOWER(Username) = N'admin')
    BEGIN
        RAISERROR(N'Security Policy Violation: The primary "Admin" user account cannot be deleted.', 16, 1);
        RETURN;
    END

    -- Audit the deleted account(s) and perform the actual removal.
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues)
    SELECT N'AppUsers', d.UserID, 'DELETE', CONCAT(N'Username=', d.Username, N', Role=', d.RoleName), NULL FROM deleted d;

    DELETE u FROM dbo.AppUsers u JOIN deleted d ON u.UserID = d.UserID;
END
GO

/* ============================================================================
   SECTION B: SUMMARY VIEW
   ============================================================================ */

-- Flat, human-readable overview joining Examinations with Patient, Doctor,
-- Department, and a live count of attached procedures (handy for ad-hoc SQL queries).
CREATE OR ALTER VIEW dbo.vw_ExaminationOverview AS
SELECT
    e.ExaminationID, e.ExaminationDate, p.PatientID, p.NationalID AS PatientNationalID,
    p.FirstName AS PatientFirstName, p.LastName AS PatientLastName, CONCAT(p.FirstName, N' ', p.LastName) AS PatientFullName,
    doc.DoctorID, CONCAT(doc.Title, N' ', doc.FirstName, N' ', doc.LastName) AS DoctorFullName,
    dept.DepartmentName, e.ChiefComplaint, e.Diagnosis, e.ICD10Code, e.BloodPressure, e.HeartRateBPM, e.TemperatureC, e.Status,
    (SELECT COUNT(*) FROM dbo.ExaminationProcedures ep WHERE ep.ExaminationID = e.ExaminationID) AS ProcedureCount,
    e.TotalProcedureCost, e.FollowUpDate, e.Notes, e.CreatedBy
FROM dbo.Examinations e
JOIN dbo.Patients p       ON e.PatientID      = p.PatientID
JOIN dbo.Doctors doc      ON e.DoctorID       = doc.DoctorID
JOIN dbo.Departments dept ON doc.DepartmentID = dept.DepartmentID;
GO

/* ============================================================================
   SECTION C: SAFE DELETION & ARCHIVING STORED PROCEDURES
   ============================================================================ */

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

/* ============================================================================
   SECTION D: 5 REPORT STORED PROCEDURES (Bound to the "Reports" tab in MainForm)
   Note on optional filters across all 5 reports:
     - NULLIF(TRIM(@Param), N'') treats blank/whitespace inputs the same as NULL
       (meaning "no filter applied").
     - Date ranges use "< DATEADD(DAY, 1, @EndDate)" so timestamps at any time
       during @EndDate (up to 23:59:59) are included.
   ============================================================================ */

-- Report 1: Lists patient examinations with attending doctor, department, and a
-- comma-separated summary of performed procedures. Filterable by patient name,
-- exam status, and examination date range.
CREATE OR ALTER PROCEDURE dbo.sp_Report_PatientExaminationsByName
    @FirstName NVARCHAR(50) = NULL, @LastName NVARCHAR(50) = NULL, @Status NVARCHAR(20) = NULL, @StartDate DATE = NULL, @EndDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @FirstName = NULLIF(TRIM(@FirstName), N''), @LastName = NULLIF(TRIM(@LastName), N''), @Status = NULLIF(TRIM(@Status), N'');

    SELECT
        e.ExaminationID AS [Exam ID], CONVERT(VARCHAR(16), e.ExaminationDate, 120) AS [Exam Date],
        p.NationalID AS [National ID], p.FirstName AS [Patient First Name], p.LastName AS [Patient Last Name],
        dept.DepartmentName AS [Department], CONCAT(doc.Title, N' ', doc.FirstName, N' ', doc.LastName) AS [Attending Doctor],
        e.ChiefComplaint AS [Chief Complaint], ISNULL(e.Diagnosis, N'Pending') AS [Diagnosis], ISNULL(e.ICD10Code, N'-') AS [ICD-10],
        e.Status AS [Status], ISNULL(procs.List, N'General Exam Only') AS [Performed Procedures], e.TotalProcedureCost AS [Total Cost]
    FROM dbo.Examinations e
    JOIN dbo.Patients p       ON e.PatientID      = p.PatientID
    JOIN dbo.Doctors doc      ON e.DoctorID       = doc.DoctorID
    JOIN dbo.Departments dept ON doc.DepartmentID = dept.DepartmentID
    OUTER APPLY (
        -- Roll up all procedures for this examination into a single readable text column.
        SELECT STRING_AGG(CONCAT(pc.ProcedureName, N' (x', ep.Quantity, N')'), N', ') AS List
        FROM dbo.ExaminationProcedures ep JOIN dbo.ProcedureCatalog pc ON ep.ProcedureTypeID = pc.ProcedureTypeID
        WHERE ep.ExaminationID = e.ExaminationID
    ) procs
    WHERE (@FirstName IS NULL OR p.FirstName LIKE N'%' + @FirstName + N'%')
      AND (@LastName  IS NULL OR p.LastName  LIKE N'%' + @LastName  + N'%')
      AND (@Status    IS NULL OR @Status = N'All' OR e.Status = @Status)
      AND (@StartDate IS NULL OR e.ExaminationDate >= @StartDate)
      AND (@EndDate   IS NULL OR e.ExaminationDate <  DATEADD(DAY, 1, @EndDate))
    ORDER BY e.ExaminationDate DESC, p.LastName, p.FirstName;
END
GO

-- Report 2: Aggregates each doctor's workload — total/completed exams, unique patients,
-- total procedure units, total revenue, and average non-zero exam cost.
-- Uses LEFT JOIN so doctors with zero exams still appear in the workload report.
CREATE OR ALTER PROCEDURE dbo.sp_Report_DoctorPerformanceByName
    @FirstName NVARCHAR(50) = NULL, @LastName NVARCHAR(50) = NULL, @DepartmentName NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @FirstName = NULLIF(TRIM(@FirstName), N''), @LastName = NULLIF(TRIM(@LastName), N''), @DepartmentName = NULLIF(TRIM(@DepartmentName), N'');

    SELECT
        doc.DoctorID AS [Doctor ID], doc.LicenseNumber AS [License No], doc.Title AS [Title],
        doc.FirstName AS [Doctor First Name], doc.LastName AS [Doctor Last Name], dept.DepartmentName AS [Department],
        COUNT(DISTINCT e.ExaminationID) AS [Total Examinations],
        SUM(CASE WHEN e.Status = N'Completed' THEN 1 ELSE 0 END) AS [Completed Exams],
        COUNT(DISTINCT e.PatientID) AS [Unique Patients], ISNULL(SUM(ps.ProcUnits), 0) AS [Procedures Performed],
        CAST(ISNULL(SUM(e.TotalProcedureCost), 0.00) AS DECIMAL(12,2)) AS [Total Procedure Revenue],
        -- NULLIF(..., 0) excludes $0/unbilled exams from dragging down the average cost per exam.
        CAST(ISNULL(AVG(NULLIF(e.TotalProcedureCost, 0)), 0.00) AS DECIMAL(10,2)) AS [Avg Cost Per Exam]
    FROM dbo.Doctors doc
    JOIN dbo.Departments dept    ON doc.DepartmentID = dept.DepartmentID
    LEFT JOIN dbo.Examinations e ON doc.DoctorID     = e.DoctorID
    OUTER APPLY (
        -- Pre-aggregate procedure quantities per exam so joining doesn't multiply exam rows/revenues.
        SELECT SUM(ep.Quantity) AS ProcUnits FROM dbo.ExaminationProcedures ep
        WHERE ep.ExaminationID = e.ExaminationID AND ep.ProcedureStatus <> N'Cancelled'
    ) ps
    WHERE (@FirstName      IS NULL OR doc.FirstName LIKE N'%' + @FirstName + N'%')
      AND (@LastName       IS NULL OR doc.LastName  LIKE N'%' + @LastName  + N'%')
      AND (@DepartmentName IS NULL OR @DepartmentName = N'All' OR dept.DepartmentName LIKE N'%' + @DepartmentName + N'%')
    GROUP BY doc.DoctorID, doc.LicenseNumber, doc.Title, doc.FirstName, doc.LastName, dept.DepartmentName
    ORDER BY [Total Examinations] DESC, doc.LastName;
END
GO

-- Report 3: Measures how often each procedure in ProcedureCatalog was ordered, completed,
-- and billed within an optional date window, keyword (name or code), and category.
CREATE OR ALTER PROCEDURE dbo.sp_Report_ProcedureUtilization
    @SearchKeyword NVARCHAR(100) = NULL, @Category NVARCHAR(50) = NULL, @StartDate DATE = NULL, @EndDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @SearchKeyword = NULLIF(TRIM(@SearchKeyword), N''), @Category = NULLIF(TRIM(@Category), N'');

    SELECT
        pc.ProcedureCode AS [Procedure Code], pc.ProcedureName AS [Procedure Name], pc.Category AS [Category],
        pc.StandardFee AS [Standard Fee], pc.EstimatedDurationMin AS [Est. Duration (Min)],
        COUNT(ep.ExamProcedureID) AS [Times Ordered],
        ISNULL(SUM(CASE WHEN ep.ProcedureStatus <> N'Cancelled' THEN ep.Quantity ELSE 0 END), 0) AS [Total Units],
        SUM(CASE WHEN ep.ProcedureStatus = N'Completed' THEN 1 ELSE 0 END) AS [Completed Orders],
        CAST(ISNULL(SUM(CASE WHEN ep.ProcedureStatus <> N'Cancelled' THEN CAST(ep.Quantity AS DECIMAL(10,2)) * ep.AppliedFee ELSE 0 END), 0.00) AS DECIMAL(12,2)) AS [Total Billed Amount]
    FROM dbo.ProcedureCatalog pc
    -- Date filters stay inside the LEFT JOIN ON clause so unused catalog items still show up with 0 orders.
    LEFT JOIN dbo.ExaminationProcedures ep ON pc.ProcedureTypeID = ep.ProcedureTypeID
        AND (@StartDate IS NULL OR ep.PerformedAt >= @StartDate)
        AND (@EndDate   IS NULL OR ep.PerformedAt <  DATEADD(DAY, 1, @EndDate))
    WHERE (@SearchKeyword IS NULL OR pc.ProcedureName LIKE N'%' + @SearchKeyword + N'%' OR pc.ProcedureCode LIKE N'%' + @SearchKeyword + N'%')
      AND (@Category      IS NULL OR @Category = N'All' OR pc.Category = @Category)
    GROUP BY pc.ProcedureCode, pc.ProcedureName, pc.Category, pc.StandardFee, pc.EstimatedDurationMin
    ORDER BY [Total Billed Amount] DESC, pc.ProcedureCode;
END
GO

-- Report 4: High-level clinical & financial KPIs per hospital department
-- (active doctor headcount, exam counts by status, average patient vitals, and total revenue).
CREATE OR ALTER PROCEDURE dbo.sp_Report_DepartmentClinicalSummary
    @DepartmentName NVARCHAR(100) = NULL, @StartDate DATE = NULL, @EndDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @DepartmentName = NULLIF(TRIM(@DepartmentName), N'');

    SELECT
        dept.DepartmentCode AS [Dept Code], dept.DepartmentName AS [Department Name], dept.FloorNumber AS [Floor],
        COUNT(DISTINCT doc.DoctorID) AS [Active Doctors], COUNT(DISTINCT e.ExaminationID) AS [Total Examinations],
        SUM(CASE WHEN e.Status = N'Completed' THEN 1 ELSE 0 END) AS [Completed],
        SUM(CASE WHEN e.Status IN (N'Scheduled', N'In Progress') THEN 1 ELSE 0 END) AS [Open / Scheduled],
        CAST(ISNULL(AVG(CAST(e.HeartRateBPM AS DECIMAL(10,1))), 0.0) AS DECIMAL(5,1)) AS [Avg Heart Rate (BPM)],
        CAST(ISNULL(AVG(e.TemperatureC), 0.0) AS DECIMAL(4,1)) AS [Avg Temp (C)],
        CAST(ISNULL(SUM(e.TotalProcedureCost), 0.00) AS DECIMAL(12,2)) AS [Department Revenue]
    FROM dbo.Departments dept
    LEFT JOIN dbo.Doctors doc    ON dept.DepartmentID = doc.DepartmentID AND doc.IsActive = 1
    LEFT JOIN dbo.Examinations e ON doc.DoctorID      = e.DoctorID
                                AND (@StartDate IS NULL OR e.ExaminationDate >= @StartDate)
                                AND (@EndDate   IS NULL OR e.ExaminationDate <  DATEADD(DAY, 1, @EndDate))
    WHERE (@DepartmentName IS NULL OR @DepartmentName = N'All' OR dept.DepartmentName LIKE N'%' + @DepartmentName + N'%')
    GROUP BY dept.DepartmentCode, dept.DepartmentName, dept.FloorNumber
    ORDER BY [Total Examinations] DESC, dept.DepartmentName;
END
GO

-- Report 5: Searches the [Deleted Examination Records] archive by patient name
-- and/or the user who performed the deletion, newest archives first.
CREATE OR ALTER PROCEDURE dbo.sp_Report_DeletedExaminationsArchive
    @FirstName NVARCHAR(50) = NULL, @LastName NVARCHAR(50) = NULL, @DeletedBy NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT @FirstName = NULLIF(TRIM(@FirstName), N''), @LastName = NULLIF(TRIM(@LastName), N''), @DeletedBy = NULLIF(TRIM(@DeletedBy), N'');

    SELECT
        ArchiveID AS [Archive ID], OriginalExaminationID AS [Original Exam ID],
        PatientFullName AS [Patient Name], DoctorFullName AS [Doctor Name],
        CONVERT(VARCHAR(16), ExaminationDate, 120) AS [Original Exam Date],
        ChiefComplaint AS [Chief Complaint], ISNULL(Diagnosis, N'-') AS [Diagnosis],
        Status AS [Last Status], TotalProcedureCost AS [Total Cost], ProceduresSnapshot AS [Archived Procedures],
        DeletedBy AS [Deleted By], ISNULL(DeletionReason, N'-') AS [Deletion Reason],
        CONVERT(VARCHAR(19), DeletedAt, 120) AS [Deleted At]
    FROM dbo.[Deleted Examination Records]
    WHERE (@FirstName IS NULL OR PatientFullName LIKE N'%' + @FirstName + N'%')
      AND (@LastName  IS NULL OR PatientFullName LIKE N'%' + @LastName  + N'%')
      AND (@DeletedBy IS NULL OR DeletedBy       LIKE N'%' + @DeletedBy + N'%')
    ORDER BY DeletedAt DESC, ArchiveID DESC;
END
GO

/* ============================================================================
   SECTION E: DATA IMPORT UPSERTS (Update if key exists, otherwise Insert)
   Called row-by-row inside a transaction by Db.ImportFile().
   ============================================================================ */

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

/* ============================================================================
   SECTION F: AUTHENTICATION, USER MANAGEMENT & DATABASE BACKUP
   ============================================================================ */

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


/* ============================================================================
   FILE 03: Seed Sample Data (Users, Departments, Doctors, Patients, Catalog, Exams & Archive Demo)
   ============================================================================
   Purpose:
     Populates [MedicalExamTrackingDB] with realistic starter data so you can
     immediately log in, browse tables, run all 5 reports, and inspect the
     archive & audit tables.

   Must be run AFTER Files 01 and 02 on freshly created empty tables (foreign-key
   IDs 1..10 below assume IDENTITY counters start at 1).
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

SET NOCOUNT ON;

/* ----------------------------------------------------------------------------
   1. Application Users (4 role presets for testing permission levels):
        Admin     / Admin123  -> Full Admin access (including Users & Backup)
        dr.selim  / Doctor123 -> Read + Insert + Update (no Delete)
        reception / Staff123  -> Read + Insert only (cannot edit existing rows)
        auditor   / View123   -> Read-only access
   ---------------------------------------------------------------------------- */
INSERT INTO dbo.AppUsers (Username, PasswordHash, FullName, RoleName, IsAdmin, CanRead, CanInsert, CanUpdate, CanDelete, IsActive)
VALUES
    (N'Admin',     CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST('Admin123'  AS VARCHAR(100))), 2), N'System Administrator',    N'Administrator', 1, 1, 1, 1, 1, 1),
    (N'dr.selim',  CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST('Doctor123' AS VARCHAR(100))), 2), N'Prof. Dr. Selim Arslan',  N'Doctor',        0, 1, 1, 1, 0, 1),
    (N'reception', CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST('Staff123'  AS VARCHAR(100))), 2), N'Elif Demir (Front Desk)', N'Receptionist',  0, 1, 1, 0, 0, 1),
    (N'auditor',   CONVERT(NVARCHAR(128), HASHBYTES('SHA2_256', CAST('View123'   AS VARCHAR(100))), 2), N'Murat Koç (Auditor)',     N'Auditor',       0, 1, 0, 0, 0, 1);

/* 2. Departments (assigned DepartmentID 1 through 6 in order) */
INSERT INTO dbo.Departments (DepartmentCode, DepartmentName, FloorNumber, PhoneExtension, IsActive)
VALUES
    ('CARD', N'Cardiology',          2, '2101', 1),
    ('INTM', N'Internal Medicine',   1, '1105', 1),
    ('NEUR', N'Neurology',           3, '3102', 1),
    ('ORTH', N'Orthopedics',         1, '1208', 1),
    ('RADI', N'Radiology & Imaging', 0, '1010', 1),
    ('PULM', N'Pulmonology',         2, '2204', 1);

/* 3. Doctors (assigned DoctorID 1 through 7; DepartmentID links to Departments above) */
INSERT INTO dbo.Doctors (LicenseNumber, FirstName, LastName, Title, DepartmentID, Phone, Email, HireDate)
VALUES
    ('MED-2014-001', N'Selim',  N'Arslan',   N'Prof. Dr.',      1, '0532-111-2233', 'selim.arslan@hospital.org',   '2016-03-15'),
    ('MED-2018-042', N'Aylin',  N'Korkmaz',  N'Assoc. Prof.',   1, '0533-222-3344', 'aylin.korkmaz@hospital.org',  '2019-09-01'),
    ('MED-2017-105', N'Burak',  N'Öztürk',   N'Specialist Dr.', 2, '0535-333-4455', 'burak.ozturk@hospital.org',   '2018-05-20'),
    ('MED-2015-088', N'Deniz',  N'Şahin',    N'Prof. Dr.',      3, '0536-444-5566', 'deniz.sahin@hospital.org',    '2017-01-10'),
    ('MED-2020-219', N'Emre',   N'Çelik',    N'Specialist Dr.', 4, '0537-555-6677', 'emre.celik@hospital.org',     '2021-07-12'),
    ('MED-2019-164', N'Selin',  N'Arslan',   N'Specialist Dr.', 5, '0538-666-7788', 'selin.arslan@hospital.org',   '2020-02-03'),
    ('MED-2016-073', N'Hakan',  N'Yıldırım', N'Assoc. Prof.',   6, '0539-777-8899', 'hakan.yildirim@hospital.org', '2018-11-18');

/* 4. Patients (assigned PatientID 1 through 8; includes duplicate first/last names to test name filters) */
INSERT INTO dbo.Patients (NationalID, FirstName, LastName, DateOfBirth, Gender, BloodType, Phone, Email, Address, InsuranceProvider)
VALUES
    ('10234567890', N'Ahmet',  N'Yılmaz',  '1982-04-14', 'M', 'A+',  '0505-101-2020', 'ahmet.yilmaz@mail.com',  N'Çankaya, Ankara',     N'General Health Insurance (SGK)'),
    ('10987654322', N'Ahmet',  N'Kaya',    '1975-11-28', 'M', 'O+',  '0506-202-3030', 'ahmet.kaya@mail.com',    N'Kadıköy, İstanbul',   N'Allianz Private Health'),
    ('11456789014', N'Zeynep', N'Yılmaz',  '1994-07-03', 'F', 'B+',  '0507-303-4040', 'zeynep.yilmaz@mail.com', N'Nilüfer, Bursa',      N'General Health Insurance (SGK)'),
    ('12345678902', N'Merve',  N'Aydın',   '1990-02-19', 'F', 'AB+', '0532-404-5050', 'merve.aydin@mail.com',   N'Bornova, İzmir',      N'Acıbadem Sigorta'),
    ('13456789016', N'Caner',  N'Polat',   '1968-09-09', 'M', 'A-',  '0533-505-6060', 'caner.polat@mail.com',   N'Yenimahalle, Ankara', N'General Health Insurance (SGK)'),
    ('14567890128', N'Fatma',  N'Erdoğan', '1959-12-25', 'F', 'O-',  '0542-606-7070', 'fatma.erdogan@mail.com', N'Muratpaşa, Antalya',  N'General Health Insurance (SGK)'),
    ('15678901230', N'Kerem',  N'Aksoy',   '2001-06-17', 'M', 'B-',  '0544-707-8080', 'kerem.aksoy@mail.com',   N'Tepebaşı, Eskişehir', N'Anadolu Sigorta'),
    ('16789012344', N'Büşra',  N'Güneş',   '1997-08-30', 'F', 'A+',  '0555-808-9090', 'busra.gunes@mail.com',   N'Beşiktaş, İstanbul',  N'General Health Insurance (SGK)');

/* 5. Procedure Catalog (assigned ProcedureTypeID 1 through 10 across all 5 categories) */
INSERT INTO dbo.ProcedureCatalog (ProcedureCode, ProcedureName, Category, StandardFee, EstimatedDurationMin, RequiresFasting, Description)
VALUES
    ('PROC-EXM01', N'Comprehensive Physical Examination',   N'Examination',        450.00,  20, 0, N'Standard specialist medical examination and vital signs assessment'),
    ('PROC-ECG01', N'12-Lead Electrocardiogram (ECG)',      N'Examination',        350.00,  15, 0, N'Resting cardiac electrical activity recording'),
    ('PROC-ECH02', N'Transthoracic Echocardiography',       N'Diagnostic Imaging', 1450.00, 30, 0, N'Doppler ultrasound imaging of heart chambers and valves'),
    ('PROC-LAB01', N'Complete Blood Count & Biochemistry',  N'Laboratory',         520.00,  15, 1, N'Fasting venous blood panel (CBC, glucose, lipid profile, liver/renal)'),
    ('PROC-MRI01', N'Cranial MRI Scan (Contrast-Free)',     N'Diagnostic Imaging', 2600.00, 40, 0, N'High-resolution magnetic resonance imaging of the brain'),
    ('PROC-XRY01', N'Digital Chest X-Ray (PA & Lateral)',   N'Diagnostic Imaging', 480.00,  15, 0, N'Thoracic radiographic examination'),
    ('PROC-USG01', N'Abdominal Doppler Ultrasound',         N'Diagnostic Imaging', 980.00,  25, 1, N'Fasting hepatobiliary and abdominal organ ultrasonography'),
    ('PROC-SPI01', N'Pulmonary Function Test (Spirometry)', N'Examination',        600.00,  25, 0, N'Airflow and lung volume measurement'),
    ('PROC-ORT01', N'Joint Injection / Arthrocentesis',     N'Minor Intervention', 1200.00, 30, 0, N'Sterile intra-articular aspiration or corticosteroid injection'),
    ('PROC-CON01', N'Multidisciplinary Specialist Consult', N'Consultation',       550.00,  25, 0, N'Second-opinion cross-departmental clinical consultation');

/* 6. Examinations (assigned ExaminationID 1 through 10 using dates relative to today) */
INSERT INTO dbo.Examinations
    (PatientID, DoctorID, ExaminationDate, ChiefComplaint, Diagnosis, ICD10Code, BloodPressure, HeartRateBPM, TemperatureC, Status, FollowUpDate, Notes, CreatedBy)
VALUES
    (1, 1, DATEADD(DAY, -14, SYSDATETIME()), N'Exertional chest tightness and palpitations',       N'Essential Primary Hypertension',     'I10',   '148/94', 88, 36.7, N'Completed',   DATEADD(DAY, 16, CAST(GETDATE() AS DATE)), N'Started ACE inhibitor; low-sodium diet advised.', N'Admin'),
    (2, 2, DATEADD(DAY, -10, SYSDATETIME()), N'Shortness of breath during stair climbing',         N'Mild Mitral Valve Regurgitation',    'I34.0', '132/84', 82, 36.6, N'Completed',   DATEADD(DAY, 60, CAST(GETDATE() AS DATE)), N'Annual echocardiogram follow-up scheduled.',     N'dr.selim'),
    (3, 4, DATEADD(DAY, -8,  SYSDATETIME()), N'Recurrent throbbing headache and photophobia',      N'Migraine without Aura',              'G43.0', '118/76', 74, 36.5, N'Completed',   DATEADD(DAY, 30, CAST(GETDATE() AS DATE)), N'Cranial MRI ruled out structural lesions.',       N'Admin'),
    (4, 3, DATEADD(DAY, -6,  SYSDATETIME()), N'Persistent fatigue and epigastric discomfort',      N'Iron Deficiency Anemia & Gastritis', 'D50.9', '112/70', 79, 36.8, N'Completed',   DATEADD(DAY, 21, CAST(GETDATE() AS DATE)), N'Fasting blood panel and abdominal USG completed.',N'Admin'),
    (5, 7, DATEADD(DAY, -4,  SYSDATETIME()), N'Chronic dry cough lasting over 3 weeks',            N'Bronchial Hyperreactivity',          'J45.9', '126/80', 80, 37.1, N'Completed',   DATEADD(DAY, 14, CAST(GETDATE() AS DATE)), N'Inhaler prescribed after spirometry test.',      N'reception'),
    (6, 5, DATEADD(DAY, -3,  SYSDATETIME()), N'Right knee swelling and pain while walking',        N'Primary Gonarthrosis (Knee OA)',     'M17.1', '136/82', 76, 36.6, N'Completed',   DATEADD(DAY, 15, CAST(GETDATE() AS DATE)), N'Intra-articular injection performed smoothly.',  N'Admin'),
    (1, 3, DATEADD(DAY, -2,  SYSDATETIME()), N'Routine metabolic & lipid control follow-up',       N'Mixed Hyperlipidemia',               'E78.2', '130/82', 75, 36.6, N'In Progress', NULL,                                      N'Awaiting final biochemistry review.',            N'dr.selim'),
    (7, 5, DATEADD(DAY, -1,  SYSDATETIME()), N'Left ankle sprain after sports injury',             N'Ankle Ligament Sprain',              'S93.4', '120/78', 84, 36.7, N'Completed',   DATEADD(DAY, 10, CAST(GETDATE() AS DATE)), N'Elastic bandage and rest recommended.',          N'Admin'),
    (8, 4, DATEADD(DAY,  1,  SYSDATETIME()), N'Intermittent dizziness and numbness in fingers',    NULL,                                  NULL,    '116/74', 72, 36.5, N'Scheduled',   NULL,                                      N'Initial neurological consultation scheduled.',    N'reception'),
    (5, 1, DATEADD(DAY, -12, SYSDATETIME()), N'Duplicate test booking created by mistake at desk', N'Cancelled Duplicate Entry',          NULL,    '124/80', 76, 36.6, N'Cancelled',   NULL,                                      N'To be archived in Deleted Examination Records.',  N'reception');

/* ----------------------------------------------------------------------------
   7. Examination Procedures:
   Inserting these rows automatically fires trg_ExamProcedures_RecalculateTotal,
   which computes TotalProcedureCost on each Examination and writes INSERT rows
   to ProcedureAuditLog.
   ---------------------------------------------------------------------------- */
INSERT INTO dbo.ExaminationProcedures (ExaminationID, ProcedureTypeID, Quantity, AppliedFee, ResultSummary, ProcedureStatus)
VALUES
    (1, 1, 1, 450.00,  N'BP elevated at 148/94 mmHg; heart sounds regular.',             N'Completed'),
    (1, 2, 1, 350.00,  N'Normal sinus rhythm, rate 88 bpm, mild LVH voltage.',           N'Completed'),
    (1, 4, 1, 520.00,  N'LDL 162 mg/dL, creatinine normal, fasting glucose 98 mg/dL.',   N'Completed'),
    (2, 1, 1, 450.00,  N'Grade 2/6 systolic murmur at apex.',                            N'Completed'),
    (2, 2, 1, 350.00,  N'Sinus rhythm, no ischemic ST-T changes.',                       N'Completed'),
    (2, 3, 1, 1450.00, N'EF 60%, mild mitral regurgitation, normal chamber dimensions.', N'Completed'),
    (3, 1, 1, 450.00,  N'Cranial nerves II-XII intact, no focal neurological deficit.',  N'Completed'),
    (3, 5, 1, 2600.00, N'Normal brain parenchyma and cerebral ventricles.',              N'Completed'),
    (4, 1, 1, 450.00,  N'Mild conjunctival pallor and epigastric tenderness.',           N'Completed'),
    (4, 4, 1, 520.00,  N'Hemoglobin 10.4 g/dL, Ferritin 9 ng/mL.',                       N'Completed'),
    (4, 7, 1, 980.00,  N'Normal liver, gallbladder, spleen, and kidneys.',               N'Completed'),
    (5, 1, 1, 450.00,  N'Mild expiratory wheezing on forced expiration.',                N'Completed'),
    (5, 6, 1, 480.00,  N'Clear lung fields, normal cardiothoracic ratio.',               N'Completed'),
    (5, 8, 1, 600.00,  N'FEV1/FVC 74%, +14% reversibility post-bronchodilator.',         N'Completed'),
    (6, 1, 1, 450.00,  N'Medial joint line tenderness and mild effusion in right knee.', N'Completed'),
    (6, 9, 1, 1200.00, N'15 mL synovial fluid aspirated + corticosteroid injected.',     N'Completed'),
    (7, 1, 1, 450.00,  N'Blood pressure improved to 130/82 mmHg.',                       N'Completed'),
    (7, 4, 1, 520.00,  N'Sample collected, lipid panel processing.',                     N'Ordered'),
    (8, 1, 1, 450.00,  N'Lateral malleolus swelling, neurovascularly intact.',           N'Completed'),
    (8, 6, 1, 480.00,  N'No fracture line observed on radiograph.',                      N'Completed'),
    (9, 1, 1, 450.00,  N'Scheduled initial neurological assessment.',                    N'Ordered'),
    (10, 1, 1, 450.00, N'Duplicate registration entry.',                                 N'Cancelled');
GO

/* ----------------------------------------------------------------------------
   8. Archive Demo:
   Exercises sp_DeleteExaminationRecord + trg_Examinations_InsteadOfDelete on
   Examination #10 so [Deleted Examination Records] and Report 5 immediately
   have a sample archived record out of the box.
   ---------------------------------------------------------------------------- */
EXEC dbo.sp_DeleteExaminationRecord
    @ExaminationID  = 10,
    @DeletedBy      = N'Admin',
    @DeletionReason = N'Duplicate reception booking cleaned up and archived';
GO
