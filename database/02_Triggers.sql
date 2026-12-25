/* ============================================================================
   FILE 02: Triggers — FOR & INSTEAD OF (SQL Server 2017+)
   ============================================================================
   Purpose:
     Adds 4 triggers (2 AFTER/FOR + 2 INSTEAD OF) to [MedicalExamTrackingDB]:
       - Auto cost recalculation & audit logging on ExaminationProcedures
       - Update timestamping & audit logging on Examinations
       - Examination delete archiving via INSTEAD OF DELETE
       - Admin account deletion protection via INSTEAD OF DELETE
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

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
