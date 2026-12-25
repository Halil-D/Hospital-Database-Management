/* ============================================================================
   FILE 05: 5 Report Stored Procedures (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates the 5 parameterized report procedures bound to the "Reports" tab
     in MainForm.

   Note on optional filters across all 5 reports:
     - NULLIF(TRIM(@Param), N'') treats blank/whitespace inputs the same as NULL
       (meaning "no filter applied").
     - Date ranges use "< DATEADD(DAY, 1, @EndDate)" so timestamps at any time
       during @EndDate (up to 23:59:59) are included.
   ============================================================================ */

USE [MedicalExamTrackingDB];
GO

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
