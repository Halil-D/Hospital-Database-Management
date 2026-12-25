// ============================================================================
// Forms/MainForm.AdminUserCreation.cs — Admin-Only Application User Creation
// ============================================================================
// Handles creating new staff accounts with granular Read/Insert/Update/Delete
// flags from the "Users (Admin)" tab via dbo.sp_CreateAppUser.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Admin action: creates a new user in dbo.AppUsers via dbo.sp_CreateAppUser (which hashes the password).
    private void CreateUser() => RunSafe(() =>
    {
        string username = _txtNewUser.Text.Trim();
        DbClient.Exec("dbo.sp_CreateAppUser", CommandType.StoredProcedure,
            ("@Username", username), ("@Password", _txtNewPass.Text), ("@FullName", _txtNewFull.Text),
            ("@CanRead", _chkRead.Checked), ("@CanInsert", _chkInsert.Checked), ("@CanUpdate", _chkUpdate.Checked), ("@CanDelete", _chkDelete.Checked));
        _txtNewUser.Clear(); _txtNewPass.Clear(); _txtNewFull.Clear();
        // Switch the grid to AppUsers so the admin immediately sees the newly added account.
        if (_cmbTables.Text == "AppUsers") LoadTable(); else _cmbTables.Text = "AppUsers";
        MessageBox.Show(_statusLabel.Text = $"User '{username}' created.");
    });
}
