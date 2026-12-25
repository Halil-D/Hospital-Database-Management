// ============================================================================
// Data/DbConfig.cs — Database Connection Settings, Table Lists & Lookups
// ============================================================================
// Centralizes SQL Server connection configuration, table whitelists, read-only
// table rules, foreign-key lookup queries, and built-in report definitions.
// ============================================================================

namespace MedicalProcedureTracker;

public static class DbConfig
{
    // SQL Server instance address entered on LoginForm (e.g., "localhost" or ".\SQLEXPRESS").
    public static string ServerName { get; set; } = "";

    // Fixed database name created by the SQL setup scripts in /database.
    public const string DatabaseName = "MedicalExamTrackingDB";

    // Tables visible to all logged-in users in the "Tables" dropdown.
    // Note: bracketed names contain spaces in SQL Server.
    public static readonly string[] StandardTables =
    [
        "Examinations", "ExaminationProcedures", "Patients", "Doctors", "Departments",
        "ProcedureCatalog", "[Deleted Examination Records]", "[Deleted Patient Records]", "[Deleted Doctor's List]", "ProcedureAuditLog"
    ];

    // Whitelist of every table name allowed to be interpolated into "SELECT * FROM dbo.{tableName}".
    // Prevents SQL injection if an unexpected table name were ever passed to CreateTableAdapter.
    private static readonly HashSet<string> AllowedTables = new([.. StandardTables, "AppUsers"], StringComparer.OrdinalIgnoreCase);

    // Definitions for the 5 built-in reports. Each entry maps a UI option to its SQL stored procedure
    // and tells MainForm which filter inputs (name, keyword, dropdown, date range) to show.
    public static readonly ReportSpec[] Reports =
    [
        new("1. Patient Exams by Name", "dbo.sp_Report_PatientExaminationsByName", true, null, null,
            "@Status", "Status:", ["All", "Scheduled", "In Progress", "Completed", "Cancelled"], true),
        new("2. Doctor Workload by Name", "dbo.sp_Report_DoctorPerformanceByName", true, "@DepartmentName", "Department:", null, null, null, false),
        new("3. Procedure Utilization", "dbo.sp_Report_ProcedureUtilization", false, "@SearchKeyword", "Keyword:",
            "@Category", "Category:", ["All", "Examination", "Diagnostic Imaging", "Laboratory", "Minor Intervention", "Consultation"], true),
        new("4. Department Summary", "dbo.sp_Report_DepartmentClinicalSummary", false, "@DepartmentName", "Department:", null, null, null, true),
        new("5. Deleted Exams Archive", "dbo.sp_Report_DeletedExaminationsArchive", true, "@DeletedBy", "Deleted By:", null, null, null, false)
    ];

    // Maps foreign-key column names (e.g. "PatientID") to a friendly column header and a lookup query.
    // MainForm uses this to replace raw numeric ID cells in the grid with readable dropdown lists
    // (for example, showing "Ahmet Yılmaz (10234567890)" instead of "1").
    public static readonly Dictionary<string, (string Header, string LookupSql)> ForeignKeyLookups = new(StringComparer.OrdinalIgnoreCase)
    {
        ["DepartmentID"]    = ("Department", "SELECT DepartmentID AS Id, DepartmentName AS Label FROM dbo.Departments ORDER BY DepartmentName"),
        ["PatientID"]       = ("Patient", "SELECT PatientID AS Id, CONCAT(FirstName, N' ', LastName, N' (', NationalID, N')') AS Label FROM dbo.Patients ORDER BY LastName, FirstName"),
        ["DoctorID"]        = ("Doctor", "SELECT DoctorID AS Id, CONCAT(Title, N' ', FirstName, N' ', LastName) AS Label FROM dbo.Doctors ORDER BY LastName, FirstName"),
        ["ProcedureTypeID"] = ("Procedure", "SELECT ProcedureTypeID AS Id, CONCAT(ProcedureCode, N' - ', ProcedureName) AS Label FROM dbo.ProcedureCatalog ORDER BY ProcedureCode"),
        ["ExaminationID"]   = ("Examination", "SELECT e.ExaminationID AS Id, CONCAT(N'#', e.ExaminationID, N' - ', p.FirstName, N' ', p.LastName) AS Label FROM dbo.Examinations e JOIN dbo.Patients p ON e.PatientID = p.PatientID ORDER BY e.ExaminationID DESC")
    };

    // Only administrators can see and manage the dbo.AppUsers table.
    public static string[] GetVisibleTables(bool isAdmin) => isAdmin ? [.. StandardTables, "AppUsers"] : StandardTables;

    // Checks whether a table name is present in our hardcoded whitelist.
    public static bool IsAllowedTable(string tableName) => AllowedTables.Contains(tableName);

    // Archive tables ([Deleted ...]) and the audit trail (ProcedureAuditLog) are strictly
    // system-maintained history tables — users can inspect them, never edit or delete rows in them.
    public static bool IsReadOnlyTable(string tableName) =>
        tableName.StartsWith("[Deleted", StringComparison.OrdinalIgnoreCase) || tableName.Equals("ProcedureAuditLog", StringComparison.OrdinalIgnoreCase);
}
