/* ============================================================================
   FILE 04: Non-Clustered Covering Indexes (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates 3 covering indexes to speed up patient name searches, report joins,
     and examination procedure cost recalculations without extra key lookups.
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

-- ----------------------------------------------------------------------------
-- Non-clustered covering indexes (INCLUDE columns avoid extra key lookups
-- during patient name searches, report joins, and cost recalculations).
-- ----------------------------------------------------------------------------
CREATE INDEX IX_Patients_LastName_FirstName  ON dbo.Patients (LastName, FirstName) INCLUDE (NationalID, Phone, InsuranceProvider);
CREATE INDEX IX_Examinations_PatientID       ON dbo.Examinations (PatientID) INCLUDE (DoctorID, ExaminationDate, Status, TotalProcedureCost);
CREATE INDEX IX_ExamProcedures_ExaminationID ON dbo.ExaminationProcedures (ExaminationID) INCLUDE (ProcedureTypeID, Quantity, AppliedFee, ProcedureStatus);
GO
