// ============================================================================
// Data/SqlQueryExecutor.cs — SQL Server Connections, Parameterized Query & Exec
// ============================================================================
// Provides low-level SQL Server execution helpers used across the app:
//   - Windows Integrated Security connection string builder
//   - Parameterized SqlCommand builder (SQL-injection safe)
//   - SESSION_CONTEXT(N'AppUser') tracking for database audit triggers
//   - Query (DataTable) and Exec (non-query) helpers
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static partial class DbClient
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

    // Sets or clears SESSION_CONTEXT(N'AppUser') on an open connection so SQL Server audit
    // triggers record the signed-in application user instead of the Windows SQL login.
    internal static void SetAppUserContext(SqlConnection conn, SqlTransaction? tx, string? username)
    {
        using SqlCommand cmd = BuildCmd(conn, tx, "sys.sp_set_session_context", CommandType.StoredProcedure,
            [("@key", "AppUser"), ("@value", string.IsNullOrWhiteSpace(username) ? null : username)]);
        cmd.ExecuteNonQuery();
    }

    // Runs an INSERT, UPDATE, DELETE, or non-query stored procedure and returns the affected row count.
    public static int Exec(string sql, CommandType type = CommandType.Text, params (string, object?)[] parameters)
    {
        using SqlConnection conn = new(ConnStr());
        conn.Open();
        SetAppUserContext(conn, null, UserSession.CurrentUser);
        try
        {
            using SqlCommand cmd = BuildCmd(conn, null, sql, type, parameters);
            return cmd.ExecuteNonQuery();
        }
        finally
        {
            // Clear session context before returning the connection to the pool.
            try { SetAppUserContext(conn, null, null); } catch { }
        }
    }
}
