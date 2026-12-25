// ============================================================================
// Db.cs — Data Access, Session State, Reporting, Import/Export & Backup Layer
// ============================================================================
// Contains all non-UI logic that talks to SQL Server or the local filesystem:
//   - ReportSpec   : Metadata describing each report and which filter controls it uses
//   - UserSession  : Holds the currently logged-in user and their CRUD permissions
//   - Db           : SQL connection builder, query/exec helpers, table editing adapter,
//                    archived deletion, backup/restore, and CSV/TXT/XLS/HTML file I/O
// ============================================================================

using System.Data;
using System.Globalization;
using System.Net;
using System.Text;
using System.Xml.Linq;
using Microsoft.Data.SqlClient;
using Microsoft.VisualBasic.FileIO;

namespace MedicalProcedureTracker;

// Describes one selectable report in the "Reports" tab so both the UI (MainForm)
// and query runner (Db.RunReport) stay driven by a single configuration list.
//   DisplayName     : Label shown in the report dropdown
//   ProcedureName   : SQL Server stored procedure to execute
//   UsesNameFilters : If true, shows First Name / Last Name boxes (@FirstName, @LastName)
//   ExtraParam/Label: Optional extra text filter (e.g. @DepartmentName, @SearchKeyword, @DeletedBy)
//   ComboParam/Label/Items: Optional dropdown filter (e.g. @Status or @Category)
//   UsesDateRange   : If true, shows From / To date pickers (@StartDate, @EndDate)
public sealed record ReportSpec(
    string DisplayName, string ProcedureName, bool UsesNameFilters,
    string? ExtraParam, string? ExtraLabel,
    string? ComboParam, string? ComboLabel, string[]? ComboItems,
    bool UsesDateRange);

// Global in-memory session for the currently signed-in application user.
// Populated by LoginForm after dbo.sp_AuthenticateUser succeeds, and cleared on logout.
public static class UserSession
{
    public static string CurrentUser { get; private set; } = "";
    public static bool IsAdmin { get; private set; }
    public static bool CanRead { get; private set; }
    public static bool CanInsert { get; private set; }
    public static bool CanUpdate { get; private set; }
    public static bool CanDelete { get; private set; }

    // Loads user identity and permission flags from the single DataRow returned by sp_AuthenticateUser.
    // Admins (or the built-in "admin" username) automatically receive every permission.
    public static void Set(DataRow r)
    {
        CurrentUser = Convert.ToString(r["Username"]) ?? "";
        IsAdmin = Convert.ToBoolean(r["IsAdmin"]) || CurrentUser.Equals("admin", StringComparison.OrdinalIgnoreCase);
        CanRead = IsAdmin || Convert.ToBoolean(r["CanRead"]);
        CanInsert = IsAdmin || Convert.ToBoolean(r["CanInsert"]);
        CanUpdate = IsAdmin || Convert.ToBoolean(r["CanUpdate"]);
        CanDelete = IsAdmin || Convert.ToBoolean(r["CanDelete"]);
    }

    // Clears the current session (called when clicking "Switch User").
    public static void Reset() { CurrentUser = ""; IsAdmin = CanRead = CanInsert = CanUpdate = CanDelete = false; }

    // Builds the human-readable banner text shown in the top-left of MainForm,
    // e.g. "User: dr.selim — Read, Insert, Update" or "User: Admin — Admin (Full Access)".
    public static string Summary() => IsAdmin
        ? $"User: {CurrentUser} — Admin (Full Access)"
        : $"User: {CurrentUser} — {string.Join(", ", new[] { CanRead ? "Read" : null, CanInsert ? "Insert" : null, CanUpdate ? "Update" : null, CanDelete ? "Delete" : null }.Where(p => p is not null).DefaultIfEmpty("No Permissions"))}";
}

// Central database & file-processing utility class used by LoginForm and MainForm.
public static class Db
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

    // Builds a Windows-authenticated (IntegratedSecurity = true) SQL Server connection string.
    // TrustServerCertificate = true avoids local self-signed SSL certificate errors during development.
    public static string ConnStr(string db = DatabaseName) => new SqlConnectionStringBuilder
    {
        DataSource = ServerName, InitialCatalog = db, IntegratedSecurity = true, TrustServerCertificate = true
    }.ConnectionString;

    // Only administrators can see and manage the dbo.AppUsers table.
    public static string[] GetVisibleTables(bool isAdmin) => isAdmin ? [.. StandardTables, "AppUsers"] : StandardTables;

    // Archive tables ([Deleted ...]) and the audit trail (ProcedureAuditLog) are strictly
    // system-maintained history tables — users can inspect them, never edit or delete rows in them.
    public static bool IsReadOnlyTable(string tableName) =>
        tableName.StartsWith("[Deleted", StringComparison.OrdinalIgnoreCase) || tableName.Equals("ProcedureAuditLog", StringComparison.OrdinalIgnoreCase);

    // Internal helper that creates a parameterized SqlCommand (prevents SQL injection and converts
    // C# null values to SQL DBNull.Value). Optionally attaches a transaction, an extra OUTPUT/INOUT
    // SqlParameter, or a custom timeout for slow operations like backup/restore.
    private static SqlCommand BuildCmd(SqlConnection conn, SqlTransaction? tx, string sql, CommandType type,
        (string Name, object? Value)[] parameters, SqlParameter? extra = null, int? timeout = null)
    {
        SqlCommand cmd = new(sql, conn, tx) { CommandType = type };
        if (timeout.HasValue) cmd.CommandTimeout = timeout.Value;
        foreach ((string name, object? value) in parameters) cmd.Parameters.AddWithValue(name, value ?? DBNull.Value);
        if (extra is not null) cmd.Parameters.Add(extra);
        return cmd;
    }

    // Runs a SELECT query or stored procedure and returns all result rows in a disconnected DataTable.
    public static DataTable Query(string sql, CommandType type = CommandType.Text, params (string, object?)[] parameters)
    {
        using SqlConnection conn = new(ConnStr());
        using SqlCommand cmd = BuildCmd(conn, null, sql, type, parameters);
        using SqlDataAdapter adapter = new(cmd);
        DataTable table = new();
        adapter.Fill(table);
        return table;
    }

    // Runs an INSERT, UPDATE, DELETE, or non-query stored procedure and returns the affected row count.
    public static int Exec(string sql, CommandType type = CommandType.Text, params (string, object?)[] parameters)
    {
        using SqlConnection conn = new(ConnStr());
        conn.Open();
        using SqlCommand cmd = BuildCmd(conn, null, sql, type, parameters);
        return cmd.ExecuteNonQuery();
    }

    // Creates a SqlDataAdapter bound to a single table so MainForm's DataGridView can both load rows
    // and push user edits/inserts/deletes back to SQL Server via adapter.Update(dataTable).
    public static SqlDataAdapter CreateTableAdapter(string tableName)
    {
        // Reject any table name not in our hardcoded whitelist.
        if (!AllowedTables.Contains(tableName)) throw new ArgumentException($"Unsupported table: {tableName}", nameof(tableName));

        SqlDataAdapter adapter = new($"SELECT * FROM dbo.{tableName}", ConnStr());

        // SqlCommandBuilder inspects the SELECT statement's schema and auto-generates INSERT,
        // UPDATE, and DELETE SQL commands. OverwriteChanges matches rows by primary key only
        // (avoids concurrency errors when triggers update columns like UpdatedAt or TotalProcedureCost).
        _ = new SqlCommandBuilder(adapter) { ConflictOption = ConflictOption.OverwriteChanges };

        // Custom INSERT fixup: by default, SqlCommandBuilder sends NULL for every cell the user left
        // blank in a new grid row, which overrides SQL Server column DEFAULTs (like CreatedAt, Status,
        // IsActive) and fails NOT NULL constraints. Here we strip NULL parameters out of the INSERT
        // column list right before execution so SQL Server fills in its defined DEFAULT values instead.
        adapter.RowUpdating += (_, e) =>
        {
            if (e.StatementType != StatementType.Insert || e.Command is null) return;
            var cols = e.Command.Parameters.Cast<SqlParameter>()
                .Where(p => p.Value is not null && p.Value != DBNull.Value && !string.IsNullOrEmpty(p.SourceColumn)).ToList();
            if (cols.Count > 0)
                e.Command.CommandText = $"INSERT INTO dbo.{tableName} ({string.Join(",", cols.Select(p => $"[{p.SourceColumn}]"))}) VALUES ({string.Join(",", cols.Select(p => p.ParameterName))})";
        };
        return adapter;
    }

    // Executes one of the 5 reports from Db.Reports, forwarding only the parameters that
    // the chosen ReportSpec actually accepts.
    public static DataTable RunReport(int idx, string first, string last, string extra, string combo, DateTime? start, DateTime? end)
    {
        ReportSpec s = Reports[Math.Clamp(idx, 0, Reports.Length - 1)];
        List<(string, object?)> p = [];
        if (s.UsesNameFilters) { p.Add(("@FirstName", first)); p.Add(("@LastName", last)); }
        if (s.ExtraParam is not null) p.Add((s.ExtraParam, extra));
        if (s.ComboParam is not null) p.Add((s.ComboParam, combo));
        if (s.UsesDateRange) { p.Add(("@StartDate", start?.Date)); p.Add(("@EndDate", end?.Date)); }
        return Query(s.ProcedureName, CommandType.StoredProcedure, [.. p]);
    }

    // Safely deletes an Examination, Patient, or Doctor record by calling its dedicated archiving stored procedure
    // (which snapshots the row into [Deleted ...] and logs who deleted it).
    // Returns true if handled via stored procedure; returns false for other tables so MainForm falls back
    // to a regular SqlDataAdapter row deletion.
    public static bool DeleteArchivedRecord(string tableName, int id, string deletedBy)
    {
        (string proc, string idParam)? target = tableName switch
        {
            "Examinations" => ("dbo.sp_DeleteExaminationRecord", "@ExaminationID"),
            "Patients" => ("dbo.sp_DeletePatientRecord", "@PatientID"),
            "Doctors" => ("dbo.sp_DeleteDoctorRecord", "@DoctorID"),
            _ => null
        };
        if (target is null) return false;
        Exec(target.Value.proc, CommandType.StoredProcedure, (target.Value.idParam, id), ("@DeletedBy", deletedBy), ("@DeletionReason", "Deleted from UI"));
        return true;
    }

    // Runs dbo.sp_BackupDatabase to write a full SQL Server .bak file.
    // If bakPath is blank, the stored procedure chooses SQL Server's default backup folder
    // and returns the actual file path via the InputOutput @BackupPath parameter.
    public static string Backup(string bakPath)
    {
        // Ensure the destination folder exists on disk when a custom path was provided.
        if (Path.GetDirectoryName(bakPath) is { Length: > 0 } dir) Directory.CreateDirectory(dir);
        SqlParameter pathParam = new("@BackupPath", SqlDbType.NVarChar, 400) { Direction = ParameterDirection.InputOutput, Value = bakPath };
        using SqlConnection conn = new(ConnStr());
        conn.Open();
        using SqlCommand cmd = BuildCmd(conn, null, "dbo.sp_BackupDatabase", CommandType.StoredProcedure, [], pathParam, timeout: 180);
        cmd.ExecuteNonQuery();
        return Convert.ToString(pathParam.Value) ?? bakPath;
    }

    // Restores the database from a .bak file, replacing the current database contents.
    public static void Restore(string bakPath)
    {
        // Drop any idle pooled connections still holding locks on MedicalExamTrackingDB.
        SqlConnection.ClearAllPools();
        // Connect to the 'master' database because SQL Server cannot restore a database while
        // you are currently connected to it.
        using SqlConnection conn = new(ConnStr("master"));
        conn.Open();
        bool singleUser = false;
        try
        {
            // Kick off any remaining sessions by switching the database to SINGLE_USER mode.
            using (SqlCommand c = BuildCmd(conn, null, $"ALTER DATABASE [{DatabaseName}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;", CommandType.Text, [])) c.ExecuteNonQuery();
            singleUser = true;
            // Perform the restore, overwriting the existing database (WITH REPLACE).
            using SqlCommand r = BuildCmd(conn, null, $"RESTORE DATABASE [{DatabaseName}] FROM DISK = @p WITH REPLACE;", CommandType.Text, [("@p", bakPath)], timeout: 300);
            r.ExecuteNonQuery();
        }
        finally
        {
            // Always restore MULTI_USER access even if RESTORE DATABASE throws an error,
            // so the database is never left stuck in single-user mode.
            if (singleUser)
                using (SqlCommand m = BuildCmd(conn, null, $"ALTER DATABASE [{DatabaseName}] SET MULTI_USER;", CommandType.Text, [])) m.ExecuteNonQuery();
        }
    }

    // Bulk-imports rows from a CSV, TXT (pipe/semicolon/comma), or Excel XML (.xls/.xml) file
    // into either dbo.Patients or dbo.ProcedureCatalog using an all-or-nothing SQL transaction.
    // Returns the target table name and how many rows were inserted vs. updated (upsert).
    public static (string TargetTable, int Inserted, int Updated) ImportFile(string filePath)
    {
        List<string[]> rows = ReadImportRows(filePath);
        if (rows.Count < 2) throw new InvalidOperationException("File must include a header row and at least one data row.");

        // Auto-detect target table by inspecting the first header cell (strip UTF-8 BOM '\uFEFF' if present):
        // "NationalID" -> Patients import; anything else -> ProcedureCatalog import.
        bool isPatients = rows[0][0].TrimStart('\uFEFF').Equals("NationalID", StringComparison.OrdinalIgnoreCase);
        int inserted = 0, updated = 0;

        using SqlConnection conn = new(ConnStr());
        conn.Open();
        // Wrap the whole file in a transaction so a bad row rolls back the entire import cleanly.
        using SqlTransaction tx = conn.BeginTransaction();
        try
        {
            foreach (string[] c in rows.Skip(1)) // Skip row 0 (the header row)
            {
                // Each upsert stored procedure sets @ActionTaken to "INSERTED" or "UPDATED".
                SqlParameter action = new("@ActionTaken", SqlDbType.VarChar, 10) { Direction = ParameterDirection.Output };
                if (isPatients)
                {
                    if (c.Length < 7) continue; // Skip incomplete/malformed patient rows
                    DateTime.TryParse(c[3], CultureInfo.InvariantCulture, DateTimeStyles.None, out DateTime dob);
                    using SqlCommand cmd = BuildCmd(conn, tx, "dbo.sp_ImportPatientRecord", CommandType.StoredProcedure, [
                        ("@NationalID", c[0]), ("@FirstName", c[1]), ("@LastName", c[2]),
                        ("@DateOfBirth", dob == default ? new DateTime(1990, 1, 1) : dob.Date), // Fallback date if unparseable
                        ("@Gender", c[4]), ("@BloodType", c[5]), ("@Phone", c[6]),
                        ("@Email", Col(c, 7)), ("@Address", Col(c, 8)), ("@InsuranceProvider", Col(c, 9))
                    ], action);
                    cmd.ExecuteNonQuery();
                }
                else
                {
                    if (c.Length < 4) continue; // Skip incomplete/malformed procedure rows
                    // Normalize decimal separator (',' -> '.') so European and US numbers both parse reliably.
                    decimal.TryParse(c[3].Replace(',', '.'), NumberStyles.Any, CultureInfo.InvariantCulture, out decimal fee);
                    int duration = int.TryParse(Col(c, 4), out int d) ? d : 20; // Default to 20 min if missing
                    using SqlCommand cmd = BuildCmd(conn, tx, "dbo.sp_ImportProcedureCatalogItem", CommandType.StoredProcedure, [
                        ("@ProcedureCode", c[0]), ("@ProcedureName", c[1]), ("@Category", c[2]),
                        ("@StandardFee", fee), ("@EstimatedDurationMin", duration),
                        ("@RequiresFasting", Col(c, 5) == "1"), ("@Description", Col(c, 6))
                    ], action);
                    cmd.ExecuteNonQuery();
                }

                if (string.Equals(Convert.ToString(action.Value), "INSERTED", StringComparison.OrdinalIgnoreCase)) inserted++;
                else updated++;
            }

            tx.Commit();
            return (isPatients ? "Patients" : "ProcedureCatalog", inserted, updated);
        }
        catch { tx.Rollback(); throw; }
    }

    // Exports the currently displayed DataTable to a CSV (comma-separated) or TXT (pipe-separated) file.
    // Properly quotes and escapes values containing the delimiter, quotes, or line breaks (RFC 4180 style).
    public static void ExportDelimited(DataTable table, string filePath)
    {
        char sep = filePath.EndsWith(".txt", StringComparison.OrdinalIgnoreCase) ? '|' : ',';
        static string Esc(string v, char s) => v.IndexOfAny([s, '"', '\n', '\r']) >= 0 ? $"\"{v.Replace("\"", "\"\"")}\"" : v;
        IEnumerable<string> lines = new[] { string.Join(sep, table.Columns.Cast<DataColumn>().Select(c => Esc(c.ColumnName, sep))) }
            .Concat(table.Rows.Cast<DataRow>().Select(r => string.Join(sep, r.ItemArray.Select(v => Esc(Convert.ToString(v, CultureInfo.InvariantCulture) ?? "", sep)))));
        File.WriteAllText(filePath, string.Join(Environment.NewLine, lines), Encoding.UTF8);
    }

    // Exports a report DataTable as a clean UTF-8 HTML document with a bordered <table>.
    // Saved with a .xls or .doc extension because Microsoft Excel and Word natively open
    // HTML tables as spreadsheets/documents without requiring heavy Office interop libraries.
    // UTF-8 BOM (new UTF8Encoding(true)) ensures Turkish/Unicode characters render properly in Excel/Word.
    public static void ExportHtmlReport(DataTable table, string title, string filePath)
    {
        string hdr = string.Concat(table.Columns.Cast<DataColumn>().Select(c => $"<th>{WebUtility.HtmlEncode(c.ColumnName)}</th>"));
        string body = string.Concat(table.Rows.Cast<DataRow>().Select(r => $"<tr>{string.Concat(r.ItemArray.Select(v => $"<td>{WebUtility.HtmlEncode(Convert.ToString(v))}</td>"))}</tr>"));
        File.WriteAllText(filePath, $"<html><meta charset='utf-8'><body><h3>{WebUtility.HtmlEncode(title)}</h3><table border='1'><tr>{hdr}</tr>{body}</table></body></html>", new UTF8Encoding(true));
    }

    // Safe array indexer that returns "" instead of throwing IndexOutOfRangeException for optional trailing columns.
    private static string Col(string[] c, int i) => i < c.Length ? c[i] : "";

    // Parses an import file into a list of string arrays (one array per row).
    // Supports two formats:
    //   1. Excel 2003 XML Spreadsheet (.xls / .xml) — extracts <Row>/<Cell> elements via LINQ to XML.
    //   2. Delimited text (.csv / .txt) — auto-detects '|', ';', or ',' per line and handles quoted fields.
    private static List<string[]> ReadImportRows(string filePath)
    {
        string ext = Path.GetExtension(filePath);
        if (ext.Equals(".xls", StringComparison.OrdinalIgnoreCase) || ext.Equals(".xml", StringComparison.OrdinalIgnoreCase))
            return XDocument.Load(filePath).Descendants().Where(e => e.Name.LocalName == "Row")
                .Select(r => r.Elements().Where(c => c.Name.LocalName == "Cell").Select(c => c.Value.Trim()).ToArray())
                .Where(r => r.Length > 0).ToList();

        List<string[]> rows = [];
        foreach (string line in File.ReadLines(filePath, Encoding.UTF8).Where(l => !string.IsNullOrWhiteSpace(l)))
        {
            string sep = line.Contains('|') ? "|" : line.Contains(';') ? ";" : ",";
            using TextFieldParser p = new(new StringReader(line)) { TextFieldType = FieldType.Delimited, HasFieldsEnclosedInQuotes = true };
            p.SetDelimiters(sep);
            if (p.ReadFields() is { } f) rows.Add(f.Select(s => s.Trim()).ToArray());
        }
        return rows;
    }
}
