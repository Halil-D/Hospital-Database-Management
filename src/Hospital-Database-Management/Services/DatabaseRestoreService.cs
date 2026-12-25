// ============================================================================
// Services/DatabaseRestoreService.cs — Verified SQL Server .bak Restore
// ============================================================================
// Pre-validates a .bak file with RESTORE VERIFYONLY, takes the database
// OFFLINE WITH ROLLBACK IMMEDIATE, restores WITH REPLACE & RECOVERY, and
// safely brings the database back ONLINE if the restore fails.
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static class DatabaseRestoreService
{
    // Restores the database from a .bak file, replacing the current database contents.
    public static void Restore(string bakPath)
    {
        if (string.IsNullOrWhiteSpace(bakPath))
            throw new InvalidOperationException("Please specify a .bak backup file to restore.");

        // Drop any idle pooled connections still holding locks on MedicalExamTrackingDB.
        SqlConnection.ClearAllPools();
        // Connect to the 'master' database because SQL Server cannot restore a database while
        // you are currently connected to it.
        using SqlConnection conn = new(DbClient.ConnStr("master"));
        conn.Open();

        // Validate the backup file BEFORE taking the live database offline so a missing or
        // corrupt .bak file aborts cleanly without affecting the running database.
        using (SqlCommand verify = DbClient.BuildCmd(conn, null, "RESTORE VERIFYONLY FROM DISK = @p;", CommandType.Text, [("@p", bakPath)], timeout: 180))
            verify.ExecuteNonQuery();

        bool tookOffline = false;
        try
        {
            // Take the database OFFLINE with immediate rollback instead of SINGLE_USER so other
            // tools (such as SSMS in the background) cannot sneak in and grab a connection before RESTORE runs.
            using (SqlCommand c = DbClient.BuildCmd(conn, null, $"ALTER DATABASE [{DbConfig.DatabaseName}] SET OFFLINE WITH ROLLBACK IMMEDIATE;", CommandType.Text, []))
                c.ExecuteNonQuery();
            tookOffline = true;

            // Perform the restore, overwriting the existing database (WITH REPLACE) and bringing it ONLINE (RECOVERY).
            using SqlCommand r = DbClient.BuildCmd(conn, null, $"RESTORE DATABASE [{DbConfig.DatabaseName}] FROM DISK = @p WITH REPLACE, RECOVERY;", CommandType.Text, [("@p", bakPath)], timeout: 300);
            r.ExecuteNonQuery();
        }
        finally
        {
            // If RESTORE failed while the database was still OFFLINE, bring it back ONLINE cleanly
            // without masking the original restore exception.
            if (tookOffline)
            {
                try
                {
                    using SqlCommand stateCmd = DbClient.BuildCmd(conn, null, "SELECT state_desc FROM sys.databases WHERE name = @db;", CommandType.Text, [("@db", DbConfig.DatabaseName)]);
                    if (string.Equals(Convert.ToString(stateCmd.ExecuteScalar()), "OFFLINE", StringComparison.OrdinalIgnoreCase))
                    {
                        using SqlCommand online = DbClient.BuildCmd(conn, null, $"ALTER DATABASE [{DbConfig.DatabaseName}] SET ONLINE;", CommandType.Text, []);
                        online.ExecuteNonQuery();
                    }
                }
                catch { /* Preserve original restore error if bringing the database online also fails. */ }
            }
        }
    }
}
