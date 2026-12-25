// ============================================================================
// Services/DatabaseBackupService.cs — Full SQL Server .bak Backup
// ============================================================================
// Writes a full SQL Server .bak backup of MedicalExamTrackingDB via
// dbo.sp_BackupDatabase and returns the resolved output path.
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public static class DatabaseBackupService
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
}
