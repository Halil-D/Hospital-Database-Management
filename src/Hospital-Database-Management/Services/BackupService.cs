// ============================================================================
// Services/BackupService.cs — SQL Server Database Backup & Restore
// ============================================================================
// Handles full .bak database backups (via dbo.sp_BackupDatabase) and
// single-user/multi-user database restores against the SQL Server instance.
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static class BackupService
{
    // Runs dbo.sp_BackupDatabase to write a full SQL Server .bak file.
    // If bakPath is blank, the stored procedure chooses SQL Server's default backup folder
    // and returns the actual file path via the InputOutput @BackupPath parameter.
    public static string Backup(string bakPath)
    {
        // Ensure the destination folder exists on disk when a custom path was provided.
        if (Path.GetDirectoryName(bakPath) is { Length: > 0 } dir) Directory.CreateDirectory(dir);
        SqlParameter pathParam = new("@BackupPath", SqlDbType.NVarChar, 400) { Direction = ParameterDirection.InputOutput, Value = bakPath };
        using SqlConnection conn = new(DbClient.ConnStr());
        conn.Open();
        using SqlCommand cmd = DbClient.BuildCmd(conn, null, "dbo.sp_BackupDatabase", CommandType.StoredProcedure, [], pathParam, timeout: 180);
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
        using SqlConnection conn = new(DbClient.ConnStr("master"));
        conn.Open();
        bool singleUser = false;
        try
        {
            // Kick off any remaining sessions by switching the database to SINGLE_USER mode.
            using (SqlCommand c = DbClient.BuildCmd(conn, null, $"ALTER DATABASE [{DbConfig.DatabaseName}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;", CommandType.Text, [])) c.ExecuteNonQuery();
            singleUser = true;
            // Perform the restore, overwriting the existing database (WITH REPLACE).
            using SqlCommand r = DbClient.BuildCmd(conn, null, $"RESTORE DATABASE [{DbConfig.DatabaseName}] FROM DISK = @p WITH REPLACE;", CommandType.Text, [("@p", bakPath)], timeout: 300);
            r.ExecuteNonQuery();
        }
        finally
        {
            // Always restore MULTI_USER access even if RESTORE DATABASE throws an error,
            // so the database is never left stuck in single-user mode.
            if (singleUser)
                using (SqlCommand m = DbClient.BuildCmd(conn, null, $"ALTER DATABASE [{DbConfig.DatabaseName}] SET MULTI_USER;", CommandType.Text, [])) m.ExecuteNonQuery();
        }
    }
}
