/* ============================================================================
   FILE 01: Create Database & Drop Existing Tables (SQL Server 2017+)
   ============================================================================
   Purpose:
     Creates the [MedicalExamTrackingDB] database (if it does not already exist)
     and drops any existing tables in child-before-parent order so scripts 02–04
     can rebuild all 11 tables and 3 indexes cleanly from scratch.

   Note: Re-running this script drops all existing tables (wiping data).
   ============================================================================ */

-- Switch to the system 'master' database so we can check/create our database.
USE [master];
GO

IF DB_ID(N'MedicalExamTrackingDB') IS NULL CREATE DATABASE [MedicalExamTrackingDB];
GO

-- Switch into the hospital tracking database for all subsequent table definitions.
USE [MedicalExamTrackingDB];
GO

-- Drop existing tables in child-before-parent order so foreign-key constraints
-- do not block a clean rebuild.
DROP TABLE IF EXISTS
    dbo.ExaminationProcedures, dbo.Examinations, dbo.ProcedureCatalog,
    dbo.Doctors, dbo.Patients, dbo.Departments,
    dbo.[Deleted Examination Records], dbo.[Deleted Patient Records], dbo.[Deleted Doctor's List],
    dbo.ProcedureAuditLog, dbo.AppUsers;
GO
