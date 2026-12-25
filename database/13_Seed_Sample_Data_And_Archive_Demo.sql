/* ============================================================================
   FILE 13: Seed Sample Data (Users, Departments, Doctors, Patients, Catalog, Exams & Archive Demo)
   ============================================================================
   Purpose:
     Populates [MedicalExamTrackingDB] with realistic starter data so you can
     immediately log in, browse tables, run all 5 reports, and inspect the
     archive & audit tables.

   Must be run AFTER Files 01 through 12 on freshly created empty tables (foreign-key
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

/* 3. Doctors (assigned DoctorID 1 through 9; #8 and #9 are archived below into [Deleted Doctor's List]) */
INSERT INTO dbo.Doctors (LicenseNumber, FirstName, LastName, Title, DepartmentID, Phone, Email, HireDate)
VALUES
    ('MED-2014-001', N'Selim',  N'Arslan',   N'Prof. Dr.',      1, '0532-111-2233', 'selim.arslan@hospital.org',   '2016-03-15'),
    ('MED-2018-042', N'Aylin',  N'Korkmaz',  N'Assoc. Prof.',   1, '0533-222-3344', 'aylin.korkmaz@hospital.org',  '2019-09-01'),
    ('MED-2017-105', N'Burak',  N'Öztürk',   N'Specialist Dr.', 2, '0535-333-4455', 'burak.ozturk@hospital.org',   '2018-05-20'),
    ('MED-2015-088', N'Deniz',  N'Şahin',    N'Prof. Dr.',      3, '0536-444-5566', 'deniz.sahin@hospital.org',    '2017-01-10'),
    ('MED-2020-219', N'Emre',   N'Çelik',    N'Specialist Dr.', 4, '0537-555-6677', 'emre.celik@hospital.org',     '2021-07-12'),
    ('MED-2019-164', N'Selin',  N'Arslan',   N'Specialist Dr.', 5, '0538-666-7788', 'selin.arslan@hospital.org',   '2020-02-03'),
    ('MED-2016-073', N'Hakan',  N'Yıldırım', N'Assoc. Prof.',   6, '0539-777-8899', 'hakan.yildirim@hospital.org', '2018-11-18'),
    ('MED-2011-019', N'Kemal',  N'Aydın',    N'Prof. Dr.',      2, '0530-888-9900', 'kemal.aydin@hospital.org',    '2014-06-01'),
    ('MED-2021-310', N'Elif',   N'Yıldız',   N'Specialist Dr.', 3, '0541-999-0011', 'elif.yildiz@hospital.org',    '2022-04-11');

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
   - Exercises sp_DeleteExaminationRecord + trg_Examinations_InsteadOfDelete on
     Examination #10 so [Deleted Examination Records] and Report 5 immediately
     have a sample archived record out of the box.
   - Exercises sp_DeleteDoctorRecord on Doctors #8 and #9 so [Deleted Doctor's List]
     immediately has 2 sample archived doctor records out of the box.
   ---------------------------------------------------------------------------- */
EXEC dbo.sp_DeleteExaminationRecord
    @ExaminationID  = 10,
    @DeletedBy      = N'Admin',
    @DeletionReason = N'Duplicate reception booking cleaned up and archived';

EXEC dbo.sp_DeleteDoctorRecord
    @DoctorID       = 8,
    @DeletedBy      = N'Admin',
    @DeletionReason = N'Retired from active hospital service';

EXEC dbo.sp_DeleteDoctorRecord
    @DoctorID       = 9,
    @DeletedBy      = N'Admin',
    @DeletionReason = N'Transferred to Ankara City Hospital';
GO
