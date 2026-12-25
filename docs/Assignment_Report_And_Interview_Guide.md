# Assignment Report & Week 14 Interview Guide
## Project Topic: Medical Examination & Procedure Tracking Database System

---

## 1. Scenario Analysis & Business Rules (Requirement 1)

### 1.1 Scenario Overview
Hospitals and polyclinics conduct medical examinations where physicians evaluate patients, record vital signs and diagnoses, and perform or order standardized medical procedures (such as physical examinations, 12-lead ECG, echocardiography, blood biochemistry panels, MRI scans, spirometry, and minor interventions). Each examination can include **one or more procedures**, and each procedure belongs to a standardized hospital catalog with a base fee, category, duration, and fasting requirement.

### 1.2 Identified Entities & Relationships
1. **`Departments` (1) — employs — (N) `Doctors`**: Each clinical department (Cardiology, Neurology, Internal Medicine, etc.) employs multiple doctors; each doctor is assigned to one primary department.
2. **`Patients` (1) — undergoes — (N) `Examinations`**: A registered patient can visit the clinic for multiple medical examinations over time; each examination record belongs to one patient.
3. **`Doctors` (1) — conducts — (N) `Examinations`**: A physician conducts multiple medical examinations; each examination has one attending doctor.
4. **`Examinations` (M) — includes — (N) `ProcedureCatalog`** *(resolved into two 1:N relationships via **`ExaminationProcedures`**)*: A single examination may involve multiple medical procedures, and a catalog procedure is performed across many examinations. The associative table `ExaminationProcedures` captures `Quantity`, `AppliedFee`, `ResultSummary`, `ProcedureStatus`, and `PerformedAt`.
5. **`AppUsers`**: Stores user credentials (SHA-256 password hash) and granular CRUD authorization flags (`IsAdmin`, `CanRead`, `CanInsert`, `CanUpdate`, `CanDelete`).
6. **`[Deleted Examination Records]`, `[Deleted Patient Records]` & `[Deleted Doctor's List]`**: Dedicated archive tables capturing full snapshots (including performed procedures, user who deleted the record, reason, and timestamp) whenever examination, patient, or doctor records are deleted.
7. **`ProcedureAuditLog`**: Trigger-managed audit table recording `INSERT`, `UPDATE`, and `DELETE` operations automatically.

---

## 2. Database Schema & Normalization (Requirement 2 & 4a)

All tables satisfy **Third Normal Form (3NF)**:
- Every non-key attribute depends strictly on the table's `IDENTITY(1,1)` Primary Key.
- Transitive dependencies are eliminated (e.g., `DepartmentName` lives in `Departments`, referenced by `Doctors.DepartmentID`; `ProcedureName` and `StandardFee` live in `ProcedureCatalog`, while `ExaminationProcedures` stores `AppliedFee` at the time of service so historical examination costs do not corrupt if catalog prices change later).

| Table Name | Primary Key (`IDENTITY`) | Foreign Keys | Key Constraints, Defaults & Indexes |
| :--- | :--- | :--- | :--- |
| `dbo.Departments` | `DepartmentID` | — | `UNIQUE(DepartmentCode, DepartmentName)`, `CHECK(FloorNumber BETWEEN -3 AND 30)`, `DEFAULT` active/floor |
| `dbo.Doctors` | `DoctorID` | `DepartmentID -> Departments` | `UNIQUE(LicenseNumber)`, `DEFAULT` title/hire date |
| `dbo.Patients` | `PatientID` | — | `UNIQUE(NationalID)`, `CHECK(11 numeric digits)`, `CHECK(Gender IN ('M','F','O'))`, `CHECK(BloodType)`, `IX_Patients_LastName_FirstName` |
| `dbo.ProcedureCatalog` | `ProcedureTypeID` | — | `UNIQUE(ProcedureCode)`, `CHECK(Category)`, `CHECK(StandardFee >= 0)`, `CHECK(Duration 5..480)` |
| `dbo.Examinations` | `ExaminationID` | `PatientID -> Patients`, `DoctorID -> Doctors` | `CHECK(HeartRateBPM 20..260)`, `CHECK(TemperatureC 30..45)`, `CHECK(Status)`, `IX_Examinations_PatientID` |
| `dbo.ExaminationProcedures` | `ExamProcedureID` | `ExaminationID -> Examinations`, `ProcedureTypeID -> ProcedureCatalog` | `CHECK(Quantity >= 1)`, `CHECK(AppliedFee >= 0)`, `CHECK(ProcedureStatus)`, `IX_ExamProcedures_ExaminationID` |
| `dbo.AppUsers` | `UserID` | — | `UNIQUE(Username)`, `DEFAULT` boolean flags for `CanRead`, `CanInsert`, `CanUpdate`, `CanDelete`, `IsAdmin` |
| `dbo.[Deleted Examination Records]` | `ArchiveID` | — | Stores `OriginalExaminationID`, patient/doctor names, `ProceduresSnapshot`, `DeletedBy`, `DeletionReason`, `DeletedAt` |
| `dbo.[Deleted Patient Records]` | `ArchiveID` | — | Stores `OriginalPatientID`, `NationalID`, demographics, `DeletedBy`, `DeletionReason`, `DeletedAt` |
| `dbo.[Deleted Doctor's List]` | `ArchiveID` | — | Stores `OriginalDoctorID`, `LicenseNumber`, `Title`, name, `DepartmentName`, `DeletedBy`, `DeletionReason`, `DeletedAt` |
| `dbo.ProcedureAuditLog` | `AuditID` | — | Populated automatically by triggers with `OldValues`, `NewValues`, `OperationType`, `ChangedAt` |

---

## 3. Triggers Explained (Requirement 4b)

Requirement 4b asks for **at least 3 triggers**, covering **at least two of Insert/Update/Delete**, and **at least one `FOR` and one `INSTEAD OF` trigger**. We implemented **4 triggers** covering all three operations and both types:

1. **`trg_ExamProcedures_RecalculateTotal` (`FOR INSERT, UPDATE, DELETE` on `dbo.ExaminationProcedures`)**
   - **Why `FOR`?** Runs *after* a procedure is inserted, updated, or deleted on an examination.
   - **What it does:** Collects all affected `ExaminationID` values from `inserted` and `deleted`, recalculates `SUM(Quantity * AppliedFee)` for non-cancelled procedures, updates `Examinations.TotalProcedureCost`, and writes `INSERT`/`DELETE` entries into `ProcedureAuditLog`.
2. **`trg_Examinations_AuditUpdate` (`FOR UPDATE` on `dbo.Examinations`)**
   - **What it does:** Stamps `UpdatedAt = SYSDATETIME()` (using `TRIGGER_NESTLEVEL` guard to avoid recursion) and compares `deleted` vs `inserted` pseudo-tables to log changes in `Status`, `Diagnosis`, or `TotalProcedureCost` to `ProcedureAuditLog`.
3. **`trg_Examinations_InsteadOfDelete` (`INSTEAD OF DELETE` on `dbo.Examinations`)**
   - **Why `INSTEAD OF`?** If a standard `FOR DELETE` trigger were used with `ON DELETE CASCADE`, child rows in `ExaminationProcedures` would already be gone before the trigger could snapshot them! Using `INSTEAD OF DELETE` intercepts the delete *before* child rows vanish, aggregates all performed procedures into `ProceduresSnapshot`, writes the archived row to `dbo.[Deleted Examination Records]`, logs the audit record, and then cleanly deletes child procedures and the parent examination.
4. **`trg_AppUsers_ProtectAdminDelete` (`INSTEAD OF DELETE` on `dbo.AppUsers`)**
   - **What it does:** Inspects `deleted` for `LOWER(Username) = 'admin'`. If present, blocks deletion with `RAISERROR` so the primary `Admin` account can never be accidentally removed; otherwise audits and deletes the target user.

---

## 4. Five Reports & PDF / DOC / XLS Export (Requirement 4c & 4d)

All **5 reports** are implemented in `MainForm.cs` (Tab 3) using parameterized **SQL Server Stored Procedures**:
1. **`sp_Report_PatientExaminationsByName`**: Searches patient examination & procedure history by **First Name**, **Last Name**, **First AND Last Name**, Status, and Date Range.
2. **`sp_Report_DoctorPerformanceByName`**: Searches physician workload, unique patients, total procedures performed, and generated revenue by **Doctor First Name**, **Doctor Last Name**, **First AND Last Name**, and Department.
3. **`sp_Report_ProcedureUtilization`**: Ranks medical procedures by times ordered, total units performed, completion count, and total billed amount (filterable by keyword, category, and dates).
4. **`sp_Report_DepartmentClinicalSummary`**: Aggregates active doctors, completed vs. scheduled exams, average patient heart rate & body temperature, and department revenue per polyclinic.
5. **`sp_Report_DeletedExaminationsArchive`**: Searches `dbo.[Deleted Examination Records]` by Patient First/Last Name and `DeletedBy` user.

**Saving Displayed Reports (`MainForm.SaveReport`):**
- Clicking **Save `.XLS`** or **Save `.DOC`** exports the `DataTable` currently displayed in the report grid as an UTF-8 HTML table file opened natively by Microsoft Excel and Microsoft Word.

---

## 5. User Definition & Authorization (Requirement 5)

- Implemented via `dbo.AppUsers`, `Db.cs`, `LoginForm.cs`, and `MainForm.cs` (Tab 5).
- Passwords are never stored in plain text; both T-SQL (`HASHBYTES('SHA2_256', ...)`) and C# (`SHA256.HashData`) use matching uppercase SHA-256 hex digests.
- When signed in as **`Admin`**, the **User Definition & Authorization** panel unlocks, allowing `Admin` to create users and assign individual checkboxes for **Read (`CanRead`)**, **Enter/Insert (`CanInsert`)**, **Update (`CanUpdate`)**, and **Delete (`CanDelete`)**.
- Every data screen binds its action buttons (`Enabled = _session.AllowInsert`, etc.) and server methods to the active `UserSession`. Clicking **Switch User / Logout** lets you immediately log in as the newly created user during the presentation.

---

## 6. Deletion Stored Procedures & `"Deleted X Records"` (Requirement 6)

- **`dbo.sp_DeleteExaminationRecord (@ExaminationID, @DeletedBy, @DeletionReason)`**: Wraps deletion inside a `TRY...CATCH` transaction, fires `trg_Examinations_InsteadOfDelete` to snapshot the examination and its procedures into **`dbo.[Deleted Examination Records]`**, and stamps the application username and deletion reason.
- **`dbo.sp_DeletePatientRecord (@PatientID, @DeletedBy, @DeletionReason)`**: Archives any patient examinations into `dbo.[Deleted Examination Records]` and writes the deleted patient into **`dbo.[Deleted Patient Records]`** inside an atomic transaction.
- **`dbo.sp_DeleteDoctorRecord (@DoctorID, @DeletedBy, @DeletionReason)`**: Archives any doctor examinations into `dbo.[Deleted Examination Records]` and writes the deleted doctor into **`dbo.[Deleted Doctor's List]`** inside an atomic transaction.

---

## 7. Data Import / Export Mechanism (Requirement 7)

- Implemented in `MainForm.cs` (Tab 4: `ImportFile` / `ExportFile`).
- Supports **`.csv`**, **`.txt`**, **`.xls`**, and **`.xml`** files.
- During **Import**, every row is parsed inside a `SqlTransaction` and written directly into **`dbo.ProcedureCatalog`** (via `sp_ImportProcedureCatalogItem`) or **`dbo.Patients`** (via `sp_ImportPatientRecord`). Afterward, the `DataGridView` executes a fresh `SELECT` from SQL Server to prove the imported rows exist permanently in the database table.

---

## 8. Database Backup & Restore (Requirement 8)

- Implemented in `MainForm.cs` (Tab 4) and `Db.cs` (`Db.Backup` / `Db.Restore`) with two buttons literally labeled **`Backup`** and **`Restore`**.
- **Why student Backup/Restore demos usually fail—and how ours avoids it:**
  1. *Folder permissions:* Pre-fills SQL Server's own `SERVERPROPERTY('InstanceDefaultBackupPath')` directory so the `MSSQLSERVER` Windows service account always has write permission.
  2. *"Database is in use" error on Restore:* `DbHelper.RestoreDatabase` calls `SqlConnection.ClearAllPools()`, connects to the **`[master]`** database, executes `ALTER DATABASE [MedicalExamTrackingDB] SET SINGLE_USER WITH ROLLBACK IMMEDIATE`, runs `RESTORE DATABASE ... WITH REPLACE`, and restores `MULTI_USER` inside a `finally` block.

---

## 9. Week 14 Team Interview Q&A Cheat Sheet (Requirement 10 & 12)

1. **Q: What is the difference between your `FOR` trigger and your `INSTEAD OF` trigger?**
   - **A:** A `FOR` (same as `AFTER`) trigger runs *after* SQL Server completes the `INSERT`, `UPDATE`, or `DELETE`—we use `trg_ExamProcedures_RecalculateTotal` (`FOR INSERT, UPDATE, DELETE`) to recalculate `Examinations.TotalProcedureCost` from the updated child rows. An `INSTEAD OF` trigger intercepts the DML statement *before* SQL Server modifies the table and replaces it with custom logic—we use `trg_Examinations_InsteadOfDelete` so we can snapshot all child `ExaminationProcedures` into `[Deleted Examination Records]` *before* deleting them, and `trg_AppUsers_ProtectAdminDelete` to block deleting `Admin`.
2. **Q: How do you prevent SQL Injection in your C# application?**
   - **A:** Every single SQL query and stored procedure call in `DbHelper` uses parameterized `SqlCommand` objects (`@FirstName`, `@LastName`, `@PatientID`, etc. via `SqlParameter`), never string concatenation of user input.
3. **Q: How does searching by First Name only, Last Name only, or First AND Last Name work in one Stored Procedure?**
   - **A:** In `sp_Report_PatientExaminationsByName`, the `WHERE` clause checks `(@FirstName IS NULL OR @FirstName = N'' OR p.FirstName LIKE N'%' + @FirstName + N'%') AND (@LastName IS NULL OR @LastName = N'' OR p.LastName LIKE N'%' + @LastName + N'%')`. If only First Name is typed, Last Name evaluates to true; if only Last Name is typed, First Name evaluates to true; if both are typed, both conditions must match simultaneously.
4. **Q: Why did you store `AppliedFee` in `ExaminationProcedures` when `StandardFee` already exists in `ProcedureCatalog`?**
   - **A:** If hospital management increases a procedure's `StandardFee` in `ProcedureCatalog` next year, historical completed examinations must retain the actual fee billed on the date of examination. Storing `AppliedFee` (initialized from `StandardFee`) preserves historical financial accuracy while keeping the schema in 3NF.
