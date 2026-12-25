/* ============================================================================
   FILE 07: Examination Overview Summary View (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates reporting/convenience view dbo.vw_ExaminationOverview in
     [MedicalExamTrackingDB].
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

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
