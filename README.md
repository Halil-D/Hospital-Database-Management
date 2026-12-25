# Hospital-Database-Management System

**SQL Server + C# Windows Forms** database application implementing a hospital examination and medical procedure tracking system.

---

## Quick Start

### 1. Create the SQL Server Database (SSMS)
1. Open **SQL Server Management Studio (SSMS)**.
2. Run the scripts in **`database/`** in numeric order (`01` through `08`).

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
│       ├── Program.cs                        # Entry point & login/logout loop
│       ├── Models/
│       │   └── ReportSpec.cs                 # Report metadata & filter specification
│       ├── Data/
│       │   ├── DbConfig.cs                   # Server settings, table lists, reports & FK lookups
│       │   ├── DbClient.cs                   # SQL connection, queries, table adapter & archiving
│       │   └── UserSession.cs                # In-memory RBAC session state
│       ├── Services/
│       │   ├── ReportService.cs              # Stored-procedure report execution
│       │   ├── BackupService.cs              # SQL Server .bak backup & restore
│       │   └── DataTransferService.cs        # CSV/TXT/XLS/XML import & CSV/TXT/HTML export
│       └── Forms/
│           ├── LoginForm.cs                  # Login dialog
│           ├── MainForm.cs                   # Main window core, events, grid binding & lifecycle
│           ├── MainForm.Layout.cs            # Header, tabbed toolbar, sizing & control factories
│           ├── MainForm.Tables.cs            # Table loading, FK lookups, save & archive delete
│           ├── MainForm.Reports.cs           # Report filters, execution & .XLS/.DOC export
│           └── MainForm.DataAndAdmin.cs      # Import/export, file dialogs & admin user creation
├── database/
│   ├── 01_Create_Database_And_Tables.sql     # 11 tables, PK/FKs, constraints, defaults & indexes
│   ├── 02_Triggers.sql                       # 4 triggers (2 FOR + 2 INSTEAD OF)
│   ├── 03_Views.sql                          # Examination overview view
│   ├── 04_Archive_Procedures.sql             # 3 safe-delete & archiving stored procedures
│   ├── 05_Report_Procedures.sql              # 5 parameterized report stored procedures
│   ├── 06_Import_Procedures.sql              # 2 bulk-import upsert stored procedures
│   ├── 07_Auth_And_Backup_Procedures.sql     # Auth, user creation & database backup procedures
│   └── 08_Seed_Sample_Data.sql               # Seed data, default RBAC accounts & archive demo
├── samples/                                  # Sample CSV, TXT, and XLS files for import testing
└── docs/
    ├── ER_and_Schema_Diagrams.html           # Printable ER diagram & relational schema
    ├── Assignment_Report_And_Interview_Guide.md
    └── SQL_Server_Project_Details_2026_EN.docx
```
