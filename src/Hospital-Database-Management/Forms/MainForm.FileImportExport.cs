// ============================================================================
// Forms/MainForm.FileImportExport.cs — File Picker Dialogs for Import & Export
// ============================================================================
// Handles opening file dialogs to bulk-import CSV/TXT/XLS/XML data, exporting
// the active grid to CSV/TXT, and providing the shared SaveFileDialog helper.
// ============================================================================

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
            var (table, ins, upd) = BulkFileImporter.ImportFile(ofd.FileName);
            // Refresh the destination table (changing _cmbTables.Text triggers LoadTable automatically if different).
            if (_cmbTables.Text == table) LoadTable(); else _cmbTables.Text = table;
            MessageBox.Show(_statusLabel.Text = $"Imported into dbo.{table}: {ins} inserted, {upd} updated.");
        });
    }

    // Exports whatever rows are currently shown in the grid (table or report) to CSV or pipe-delimited TXT.
    private void ExportFile()
    {
        if (PickSavePath("CSV (*.csv)|*.csv|TXT (*.txt)|*.txt", "Export.csv") is not { } path) return;
        RunSafe(() => { DelimitedFileExporter.ExportDelimited(_dt, path); MessageBox.Show(_statusLabel.Text = $"Exported {_dt.Rows.Count} rows to {path}"); });
    }

    // Reusable SaveFileDialog wrapper; returns the chosen file path or null if cancelled.
    private static string? PickSavePath(string filter, string fileName, string? initialDir = null, bool overwritePrompt = true)
    {
        using SaveFileDialog sfd = new() { Filter = filter, FileName = fileName, InitialDirectory = initialDir ?? "", OverwritePrompt = overwritePrompt };
        return sfd.ShowDialog() == DialogResult.OK ? sfd.FileName : null;
    }
}
