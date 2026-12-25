// ============================================================================
// Data/DatabaseConfiguration.cs — SQL Server Settings, Table Whitelist & Rules
// ============================================================================
// Centralizes SQL Server connection configuration, visible table lists,
// SQL-injection table whitelists, and read-only archive/audit table rules.
// ============================================================================

namespace MedicalProcedureTracker;

public static partial class DbConfig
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

    // Only administrators can see and manage the dbo.AppUsers table.
    public static string[] GetVisibleTables(bool isAdmin) => isAdmin ? [.. StandardTables, "AppUsers"] : StandardTables;

    // Checks whether a table name is present in our hardcoded whitelist.
    public static bool IsAllowedTable(string tableName) => AllowedTables.Contains(tableName);

    // Archive tables ([Deleted ...]) and the audit trail (ProcedureAuditLog) are strictly
    // system-maintained history tables — users can inspect them, never edit or delete rows in them.
    public static bool IsReadOnlyTable(string tableName) =>
        tableName.StartsWith("[Deleted", StringComparison.OrdinalIgnoreCase) || tableName.Equals("ProcedureAuditLog", StringComparison.OrdinalIgnoreCase);
}
