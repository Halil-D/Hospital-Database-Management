# Hospital-Database-Management System

**SQL Server + C# Windows Forms** database application implementing a hospital examination and medical procedure tracking system.

---

## Quick Start

### 1. Create the SQL Server Database (SSMS)
1. Open **SQL Server Management Studio (SSMS)**.
2. Run the scripts in **`database/`** in numeric order (`01` through `13`).

### 2. Run the Application
- **CLI:**
  ```powershell
  dotnet run --project src/Hospital-Database-Management
  ```
- **Visual Studio:** Open **`Hospital-Database-Management.sln`** and press **F5**.
- Sign in with Server `localhost` (or `.\SQLEXPRESS`), Username `Admin`, Password `Admin123`.

---

## Features
- **11 normalized tables (3NF)** with `IDENTITY` PKs, FKs, `CHECK`/`UNIQUE`/`DEFAULT` constraints, and covering indexes.
- **4 SQL Triggers** (`2 FOR` + `2 INSTEAD OF`) covering `INSERT`, `UPDATE`, and `DELETE`, automatic cost recalculation, audit logging, archive snapshots, and `Admin` deletion protection.
- **5 Stored-Procedure Reports** with First/Last Name, Status, Category, Keyword, Department, and Date Range filters, plus **`.XLS`** and **`.DOC`** export.
- **Role-Based Access Control (RBAC)** with SHA-256 password hashing and Admin-only user creation & granular Read/Insert/Update/Delete permissions.
- **Safe Deletion & Archiving** via stored procedures writing to `[Deleted Examination Records]`, `[Deleted Patient Records]`, and `[Deleted Doctor's List]`.
- **Transactional Data Import / Export** for **`.csv`**, **`.txt`**, **`.xls`**, and **`.xml`** files written directly to SQL Server.
- **Database Backup & Restore** directly from the UI.

---

## Default Accounts

| Username | Password | Permissions |
| :--- | :--- | :--- |
| **`Admin`** | `Admin123` | Full Access (Read, Insert, Update, Delete, Users, Backup/Restore) |
| **`dr.selim`** | `Doctor123` | Read, Insert, Update |
| **`reception`** | `Staff123` | Read, Insert |
| **`auditor`** | `View123` | Read Only |

---

## Repository Structure

```text
.
├── .gitignore
├── .gitattributes
├── README.md
├── Hospital-Database-Management.sln
├── src/
│   └── Hospital-Database-Management/
│       ├── Hospital-Database-Management.csproj
│       ├── Program.cs                                    # Entry point & login/logout loop
│       ├── Models/
│       │   └── ReportFilterSpecification.cs              # Report filter & stored procedure metadata
│       ├── Security/
│       │   └── AuthenticatedUserSession.cs               # In-memory RBAC session & permission flags
│       ├── Data/
│       │   ├── DatabaseConfiguration.cs                  # Server name, DB name, table whitelist & rules
│       │   ├── BuiltInReportDefinitions.cs               # Definitions for the 5 built-in reports
│       │   ├── ForeignKeyDropdownQueries.cs              # Lookup SQL mapping FK IDs to grid labels
│       │   ├── SqlQueryExecutor.cs                       # Connections, Query/Exec & AppUser context
│       │   └── SqlTableGridAdapter.cs                    # SqlDataAdapter CRUD builder & archived delete
│       ├── Services/
│       │   ├── ReportQueryRunner.cs                      # Executes the 5 report stored procedures
│       │   ├── DatabaseBackupService.cs                  # Full .bak SQL Server backup
│       │   ├── DatabaseRestoreService.cs                 # Verified offline/replace .bak restore
│       │   ├── BulkFileImporter.cs                       # Transactional CSV/TXT/XLS/XML importer
│       │   ├── DelimitedFileExporter.cs                  # RFC-4180 CSV & pipe-delimited TXT exporter
│       │   └── HtmlReportExporter.cs                     # UTF-8 HTML export for .xls & .doc reports
│       └── Forms/
│           ├── DatabaseLoginDialog.cs                    # Login dialog (server & credentials)
│           ├── MainForm.cs                               # Main window core, grid binding & lifecycle
│           ├── MainForm.EventWiring.cs                   # Dropdown events & insert-only grid edit lock
│           ├── MainForm.ToolbarLayout.cs                 # Header bar, 4-tab ribbon & dynamic sizing
│           ├── MainForm.ControlFactories.cs              # DPI-scaled WinForms control builders
│           ├── MainForm.TableEditingAndArchiving.cs      # Table loading, FK lookups, save & delete
│           ├── MainForm.ReportFilteringAndExport.cs      # Report filter UI, execution & export
│           ├── MainForm.FileImportExport.cs              # Import/export file picker dialogs
│           └── MainForm.AdminUserCreation.cs             # Admin-only new user account creation
├── database/
│   ├── 01_Create_Database_And_Drop_Old_Tables.sql        # Create DB & drop old tables cleanly
│   ├── 02_Create_Core_Clinical_Tables.sql                # 6 core 3NF clinical tables
│   ├── 03_Create_Security_Audit_And_Archive_Tables.sql   # AppUsers, 3 archive tables & audit log
│   ├── 04_Create_Covering_Indexes.sql                    # 3 non-clustered covering indexes
│   ├── 05_Create_After_Triggers_Cost_And_Auditing.sql    # 2 AFTER/FOR triggers (cost & audit)
│   ├── 06_Create_InsteadOf_Delete_Triggers_Archive_And_AdminGuard.sql # 2 INSTEAD OF DELETE triggers
│   ├── 07_Create_Examination_Overview_View.sql           # Examination overview summary view
│   ├── 08_Create_Safe_Delete_And_Archive_Procedures.sql  # 3 safe-delete & archiving procedures
│   ├── 09_Create_Five_Report_Procedures.sql              # 5 parameterized report procedures
│   ├── 10_Create_Bulk_Import_Upsert_Procedures.sql       # 2 bulk-import upsert procedures
│   ├── 11_Create_Authentication_And_User_Procedures.sql  # SHA-256 auth & user creation procedures
│   ├── 12_Create_Database_Backup_Procedure.sql           # Full .bak database backup procedure
│   └── 13_Seed_Sample_Data_And_Archive_Demo.sql          # Seed data, RBAC accounts & archive demo
├── samples/                                              # Sample CSV, TXT, and XLS files for import testing
└── docs/
    ├── ER_and_Schema_Diagrams.html                       # Printable ER diagram & relational schema
    └── Assignment_Report_And_Interview_Guide.md
```
