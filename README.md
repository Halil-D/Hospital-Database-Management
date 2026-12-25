# Hospital-Database-Management System

**SQL Server + C# Windows Forms** database application implementing a hospital examination and medical procedure tracking system.

---

## Quick Start

### 1. Create the SQL Server Database (SSMS)
1. Open **SQL Server Management Studio (SSMS)**.
2. Open **`database/00_Run_All_Setup.sql`** and press **F5 (Execute)**.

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
│       ├── Db.cs                             # SQL helpers, RBAC session, Import/Export & Backup/Restore
│       ├── LoginForm.cs                      # Login dialog
│       └── MainForm.cs                       # Table editor, 5 reports, import/export, users & backup/restore
├── database/
<<<<<<< Updated upstream
│   ├── 01_Create_Database_And_Tables.sql     # 10 tables, PK/FKs, constraints, defaults & indexes
│   ├── 02_Triggers_Views_And_Procedures.sql  # 4 triggers, 1 view & 12 stored procedures
=======
│   ├── 00_Run_All_Setup.sql                  # All-in-one SSMS installer (01 + 02 + 03)
│   ├── 01_Create_Database_And_Tables.sql     # 11 tables, PK/FKs, constraints, defaults & indexes
│   ├── 02_Triggers_Views_And_Procedures.sql  # 4 triggers, 1 view & 13 stored procedures
>>>>>>> Stashed changes
│   └── 03_Seed_Sample_Data.sql               # Seed data & default RBAC accounts
├── samples/                                  # Sample CSV, TXT, and XLS files for import testing
└── docs/
    ├── ER_and_Schema_Diagrams.html           # Printable ER diagram & relational schema
    ├── Assignment_Report_And_Interview_Guide.md
    └── SQL_Server_Project_Details_2026_EN.docx
```
