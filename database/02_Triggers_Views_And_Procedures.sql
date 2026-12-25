/* ============================================================================
   FILE 02: Triggers (FOR & INSTEAD OF), View, and Stored Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Adds all programmable database logic to [MedicalExamTrackingDB]:
       - Section A: 4 Triggers (auto cost recalculation, update auditing,
                    examination delete archiving, and protecting the Admin user)
       - Section B: 1 Summary View (joins exams with patient, doctor, department)
       - Section C: 3 Safe-Delete & Archiving Procedures (exams, patients, and doctors)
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
--      by sp_DeleteExaminationRecord, sp_DeletePatientRecord, or sp_DeleteDoctorRecord (falls back to SQL login).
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
