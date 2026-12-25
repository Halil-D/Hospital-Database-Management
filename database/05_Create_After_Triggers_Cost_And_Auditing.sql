/* ============================================================================
   FILE 05: AFTER (FOR) Triggers — Cost Recalculation & Auditing (SQL Server 2017+)
   ============================================================================
   Purpose:
     Adds the 2 AFTER/FOR triggers to [MedicalExamTrackingDB]:
       - Trigger 1: Auto cost recalculation & INSERT/UPDATE/DELETE audit logging
                    on dbo.ExaminationProcedures
       - Trigger 2: Automatic UpdatedAt timestamping & change auditing on
                    dbo.Examinations
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

-- ----------------------------------------------------------------------------
-- Trigger 1 (FOR INSERT, UPDATE, DELETE on ExaminationProcedures):
-- Whenever procedures are added, modified, or removed for an examination:
--   1. Recalculates Examinations.TotalProcedureCost (excluding 'Cancelled' items)
--      and refreshes Examinations.UpdatedAt.
--   2. Logs INSERT, UPDATE, and DELETE events to dbo.ProcedureAuditLog.
-- Note: Uses SQL Server's virtual 'inserted' (new rows) and 'deleted' (old rows)
--       tables so multi-row statements are handled accurately in one set operation.
-- ----------------------------------------------------------------------------
CREATE OR ALTER TRIGGER dbo.trg_ExamProcedures_RecalculateTotal
ON dbo.ExaminationProcedures FOR INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;

    -- Pull app-level user from SESSION_CONTEXT if set; otherwise fall back to DeletedBy or SQL login.
    DECLARE @ChangedBy NVARCHAR(50) = ISNULL(
        NULLIF(CAST(SESSION_CONTEXT(N'AppUser') AS NVARCHAR(50)), N''),
        ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'DeletedBy') AS NVARCHAR(50)), N''), SUSER_SNAME())
    );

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
        INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
        SELECT N'ExaminationProcedures', i.ExamProcedureID, 'INSERT', NULL,
               CONCAT(N'ExamID=', i.ExaminationID, N', ProcTypeID=', i.ProcedureTypeID, N', Qty=', i.Quantity, N', Fee=', i.AppliedFee, N', Status=', i.ProcedureStatus),
               @ChangedBy
        FROM inserted i;

    -- Audit UPDATEs (rows exist in both 'inserted' and 'deleted') when procedure details change.
    IF EXISTS (SELECT 1 FROM inserted) AND EXISTS (SELECT 1 FROM deleted)
        INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
        SELECT N'ExaminationProcedures', i.ExamProcedureID, 'UPDATE',
               CONCAT(N'ExamID=', d.ExaminationID, N', ProcTypeID=', d.ProcedureTypeID, N', Qty=', d.Quantity, N', Fee=', d.AppliedFee, N', Status=', d.ProcedureStatus),
               CONCAT(N'ExamID=', i.ExaminationID, N', ProcTypeID=', i.ProcedureTypeID, N', Qty=', i.Quantity, N', Fee=', i.AppliedFee, N', Status=', i.ProcedureStatus),
               @ChangedBy
        FROM inserted i JOIN deleted d ON i.ExamProcedureID = d.ExamProcedureID
        WHERE d.ExaminationID <> i.ExaminationID
           OR d.ProcedureTypeID <> i.ProcedureTypeID
           OR d.Quantity <> i.Quantity
           OR d.AppliedFee <> i.AppliedFee
           OR d.ProcedureStatus <> i.ProcedureStatus
           OR ISNULL(d.ResultSummary, N'') <> ISNULL(i.ResultSummary, N'');

    -- Audit pure DELETEs (rows exist in 'deleted' only).
    IF EXISTS (SELECT 1 FROM deleted) AND NOT EXISTS (SELECT 1 FROM inserted)
        INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
        SELECT N'ExaminationProcedures', d.ExamProcedureID, 'DELETE',
               CONCAT(N'ExamID=', d.ExaminationID, N', ProcTypeID=', d.ProcedureTypeID, N', Qty=', d.Quantity, N', Fee=', d.AppliedFee, N', Status=', d.ProcedureStatus),
               NULL, @ChangedBy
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

    -- Pull app-level user from SESSION_CONTEXT if set; otherwise fall back to DeletedBy or SQL login.
    DECLARE @ChangedBy NVARCHAR(50) = ISNULL(
        NULLIF(CAST(SESSION_CONTEXT(N'AppUser') AS NVARCHAR(50)), N''),
        ISNULL(NULLIF(CAST(SESSION_CONTEXT(N'DeletedBy') AS NVARCHAR(50)), N''), SUSER_SNAME())
    );

    -- Stamp the modification timestamp on all updated examination rows.
    UPDATE e SET e.UpdatedAt = SYSDATETIME()
    FROM dbo.Examinations e JOIN inserted i ON e.ExaminationID = i.ExaminationID;

    -- Only write an audit record when key clinical/financial fields actually changed.
    INSERT INTO dbo.ProcedureAuditLog (TableName, RecordID, OperationType, OldValues, NewValues, ChangedBy)
    SELECT N'Examinations', i.ExaminationID, 'UPDATE',
           CONCAT(N'Status=', d.Status, N', Diagnosis=', ISNULL(d.Diagnosis, N'N/A'), N', Cost=', d.TotalProcedureCost),
           CONCAT(N'Status=', i.Status, N', Diagnosis=', ISNULL(i.Diagnosis, N'N/A'), N', Cost=', i.TotalProcedureCost),
           @ChangedBy
    FROM inserted i JOIN deleted d ON i.ExaminationID = d.ExaminationID
    WHERE ISNULL(d.Status, N'') <> ISNULL(i.Status, N'') OR ISNULL(d.Diagnosis, N'') <> ISNULL(i.Diagnosis, N'') OR d.TotalProcedureCost <> i.TotalProcedureCost;
END
GO
