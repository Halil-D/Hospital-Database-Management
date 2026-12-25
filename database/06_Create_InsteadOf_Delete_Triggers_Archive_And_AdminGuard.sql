/* ============================================================================
   FILE 06: INSTEAD OF DELETE Triggers — Archive & Admin Guard (SQL Server 2017+)
   ============================================================================
   Purpose:
     Adds the 2 INSTEAD OF DELETE triggers to [MedicalExamTrackingDB]:
       - Trigger 3: Archives deleted Examinations + procedures snapshot into
                    [Deleted Examination Records] and logs to ProcedureAuditLog
       - Trigger 4: Blocks deleting the primary "Admin" account while auditing
                    deletions of other AppUsers accounts
   ============================================================================ */

USE [MedicalExamTrackingDB];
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
    DECLARE @DeletedBy NVARCHAR(50)  = ISNULL(
        NULLIF(CAST(SESSION_CONTEXT(N'DeletedBy') AS NVARCHAR(50)), N''),
        ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'AppUser') AS NVARCHAR(50)), N''), SUSER_SNAME())
    );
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
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
    SELECT N'Examinations', d.ExaminationID, 'DELETE',
           CONCAT(N'PatientID=', d.PatientID, N', DoctorID=', d.DoctorID, N', Status=', d.Status, N', Cost=', d.TotalProcedureCost),
           N'Moved to [Deleted Examination Records]', @DeletedBy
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

    -- Pull app-level user from SESSION_CONTEXT if set; otherwise fall back to SQL login.
    DECLARE @ChangedBy NVARCHAR(50) = ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'AppUser') AS NVARCHAR(50)), N''), SUSER_SNAME());

    -- Audit the deleted account(s) and perform the actual removal.
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
    SELECT N'AppUsers', d.UserID, 'DELETE', CONCAT(N'Username=', d.Username, N', Role=', d.RoleName), NULL, @ChangedBy FROM deleted d;

    DELETE u FROM dbo.AppUsers u JOIN deleted d ON u.UserID = d.UserID;
END
GO
