// ============================================================================
// Forms/MainForm.EventWiring.cs — Control Event Subscriptions & Grid Edit Guard
// ============================================================================
// Populates table and report dropdowns, wires Enter-to-search shortcuts,
// enforces insert-only editing rules on the DataGridView, and handles grid
// data-conversion errors cleanly.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Populates dropdown lists and wires up control/grid event handlers.
    private void InitializeEvents()
    {
        // Populate the table dropdown (Admins also get the AppUsers table).
        _cmbTables.Items.AddRange(DbConfig.GetVisibleTables(UserSession.IsAdmin));
        _cmbTables.SelectedIndex = 0;
        _cmbTables.SelectedIndexChanged += (_, _) => LoadTable();

        // Populate the 5 reports; switching reports updates visible filter inputs and runs immediately.
        _cmbReports.Items.AddRange(DbConfig.Reports.Select(r => (object)r.DisplayName).ToArray());
        _cmbReports.SelectedIndex = 0;
        _cmbReports.SelectedIndexChanged += (_, _) => { UpdateReportFilterInputs(); RunReport(); };

        // Allow pressing Enter inside any report text box to execute the search right away.
        foreach (TextBox box in new[] { _txtFirst, _txtLast, _txtExtra })
            box.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; RunReport(); } };

        // Enforce insert-only users (e.g. "reception": CanInsert=true, CanUpdate=false):
        // allow typing into brand-new rows (Added / uncommitted new row), but block editing existing rows.
        // Uses DataBoundItem (DataRowView) rather than _dt.Rows[e.RowIndex] so sorting the grid cannot bypass the lock.
        _grid.CellBeginEdit += (_, e) =>
        {
            if (!UserSession.CanUpdate && e.RowIndex >= 0 &&
                _grid.Rows[e.RowIndex].DataBoundItem is DataRowView drv &&
                drv.Row.RowState != DataRowState.Added)
                e.Cancel = true;
        };

        // Catch grid type-conversion errors (e.g., typing letters into a numeric column) gracefully
        // instead of letting WinForms show its generic unhandled data-error dialog.
        _grid.DataError += (_, e) =>
        {
            e.ThrowException = false;
            MessageBox.Show($"Invalid value in '{_grid.Columns[e.ColumnIndex].HeaderText}': {e.Exception?.Message}");
        };
    }
}
