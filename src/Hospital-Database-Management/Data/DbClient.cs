// ============================================================================
// Data/DbClient.cs — Core SQL Server Connection, Query & CRUD Adapter Layer
// ============================================================================
// Provides low-level SQL Server helpers used across the app:
//   - Connection string builder (Windows Integrated Security)
//   - Parameterized SqlCommand builder
//   - Query (DataTable) and Exec (non-query) helpers
//   - SqlDataAdapter factory for direct grid editing
//   - Safe archived record deletion via stored procedures
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static class DbClient
{
    // Builds a Windows-authenticated (IntegratedSecurity = true) SQL Server connection string.
    // TrustServerCertificate = true avoids local self-signed SSL certificate errors during development.
    public static string ConnStr(string db = DbConfig.DatabaseName) => new SqlConnectionStringBuilder
    {
        DataSource = DbConfig.ServerName, InitialCatalog = db, IntegratedSecurity = true, TrustServerCertificate = true
    }.ConnectionString;

    // Internal helper that creates a parameterized SqlCommand (prevents SQL injection and converts
    // C# null values to SQL DBNull.Value). Optionally attaches a transaction, an extra OUTPUT/INOUT
    // SqlParameter, or a custom timeout for slow operations like backup/restore.
    internal static SqlCommand BuildCmd(SqlConnection conn, SqlTransaction? tx, string sql, CommandType type,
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
        if (!DbConfig.IsAllowedTable(tableName)) throw new ArgumentException($"Unsupported table: {tableName}", nameof(tableName));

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
}
