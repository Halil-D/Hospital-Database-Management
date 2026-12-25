// ============================================================================
// Forms/MainForm.AdminUserCreation.cs — Admin-Only User Management & Creation
// ============================================================================
// Handles displaying dbo.AppUsers when switching to the "Users (Admin)" tab and
// creating new staff accounts with granular Read/Insert/Update/Delete flags via
// dbo.sp_CreateAppUser.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Switches the main grid (and the Tables dropdown) to dbo.AppUsers, reloading if already selected.
    private void ShowAppUsersTable()
    {
        if (_cmbTables.Text == "AppUsers") LoadTable();
        else _cmbTables.SelectedItem = "AppUsers";
    }

    // Admin action: creates a new user in dbo.AppUsers via dbo.sp_CreateAppUser (which hashes the password).
    private void CreateUser() => RunSafe(() =>
    {
        string username = _txtNewUser.Text.Trim();
        DbClient.Exec("dbo.sp_CreateAppUser", CommandType.StoredProcedure,
            ("@Username", username), ("@Password", _txtNewPass.Text), ("@FullName", _txtNewFull.Text),
            ("@CanRead", _chkRead.Checked), ("@CanInsert", _chkInsert.Checked), ("@CanUpdate", _chkUpdate.Checked), ("@CanDelete", _chkDelete.Checked));
        _txtNewUser.Clear(); _txtNewPass.Clear(); _txtNewFull.Clear();
        // Refresh AppUsers in the grid so the admin immediately sees the newly added account.
        ShowAppUsersTable();
        MessageBox.Show(_statusLabel.Text = $"User '{username}' created.");
    });
}
