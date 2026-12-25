// ============================================================================
// Data/SqlTableGridAdapter.cs — Editable Grid SqlDataAdapter & Safe Archiving
// ============================================================================
// Builds table-bound SqlDataAdapters for DataGridView CRUD editing, executes
// adapter updates with AppUser session context, and routes Examination,
// Patient, and Doctor deletions to their archiving stored procedures.
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static partial class DbClient
{
    // Runs adapter.Update while stamping UserSession.CurrentUser into SQL SESSION_CONTEXT
    // so audit triggers log the application user for grid inserts, updates, and deletes.
    public static int UpdateAdapter(SqlDataAdapter adapter, DataTable table) =>
        RunWithAdapterContext(adapter, () => adapter.Update(table));

    public static int UpdateAdapter(SqlDataAdapter adapter, DataRow[] rows) =>
        RunWithAdapterContext(adapter, () => adapter.Update(rows));

    private static int RunWithAdapterContext(SqlDataAdapter adapter, Func<int> updateAction)
    {
        SqlConnection conn = adapter.SelectCommand?.Connection
            ?? throw new InvalidOperationException("Adapter has no associated SQL connection.");
        bool openedHere = conn.State != ConnectionState.Open;
        if (openedHere) conn.Open();
        SetAppUserContext(conn, null, UserSession.CurrentUser);
        try
        {
            return updateAction();
        }
        finally
        {
            try { SetAppUserContext(conn, null, null); } catch { }
            if (openedHere && conn.State == ConnectionState.Open) conn.Close();
        }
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
