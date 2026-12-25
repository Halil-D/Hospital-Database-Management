/* ============================================================================
   FILE 02: Core Clinical Tables (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates the 6 normalized (3NF) core clinical tables in [MedicalExamTrackingDB]:
       1. Departments
       2. Doctors
       3. Patients
       4. ProcedureCatalog
       5. Examinations
       6. ExaminationProcedures
   ============================================================================ */

USE [MedicalExamTrackingDB];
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
GO
