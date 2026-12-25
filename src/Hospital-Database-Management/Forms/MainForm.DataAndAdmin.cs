// ============================================================================
// Forms/MainForm.DataAndAdmin.cs — Import/Export, File Picker & User Creation
// ============================================================================
// Handles bulk file import, CSV/TXT export, SaveFileDialog helper, and
// Admin-only user account creation.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Opens a file picker (defaulting to the bundled SampleData folder) and bulk-imports the chosen file.
    private void ImportFile()
    {
        using OpenFileDialog ofd = new() { Filter = "Import Files (*.csv;*.txt;*.xls;*.xml)|*.csv;*.txt;*.xls;*.xml", InitialDirectory = Path.Combine(AppContext.BaseDirectory, "SampleData") };
        if (ofd.ShowDialog() != DialogResult.OK) return;
        RunSafe(() =>
        {
            var (table, ins, upd) = DataTransferService.ImportFile(ofd.FileName);
            // Refresh the destination table (changing _cmbTables.Text triggers LoadTable automatically if different).
            if (_cmbTables.Text == table) LoadTable(); else _cmbTables.Text = table;
            MessageBox.Show(_statusLabel.Text = $"Imported into dbo.{table}: {ins} inserted, {upd} updated.");
        });
    }

    // Exports whatever rows are currently shown in the grid (table or report) to CSV or pipe-delimited TXT.
    private void ExportFile()
    {
        if (PickSavePath("CSV (*.csv)|*.csv|TXT (*.txt)|*.txt", "Export.csv") is not { } path) return;
        RunSafe(() => { DataTransferService.ExportDelimited(_dt, path); MessageBox.Show(_statusLabel.Text = $"Exported {_dt.Rows.Count} rows to {path}"); });
    }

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

    // Reusable SaveFileDialog wrapper; returns the chosen file path or null if cancelled.
    private static string? PickSavePath(string filter, string fileName, string? initialDir = null, bool overwritePrompt = true)
    {
        using SaveFileDialog sfd = new() { Filter = filter, FileName = fileName, InitialDirectory = initialDir ?? "", OverwritePrompt = overwritePrompt };
        return sfd.ShowDialog() == DialogResult.OK ? sfd.FileName : null;
    }
}
