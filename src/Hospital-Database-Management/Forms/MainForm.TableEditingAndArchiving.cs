// ============================================================================
// Forms/MainForm.TableEditingAndArchiving.cs — Table Loading, FK Lookups & CRUD
// ============================================================================
// Handles loading SQL tables into the DataGridView, replacing foreign-key IDs
// with human-readable dropdown columns, saving grid edits, and archiving rows
// on deletion.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Fetches all rows from the selected SQL table and configures the grid for viewing or editing.
    private void LoadTable() => RunSafe(() =>
    {
        if (!UserSession.CanRead) return;
        _viewingReport = false;
        string tableName = _cmbTables.Text;

        // Dispose the previous adapter before creating a fresh one for the newly selected table.
        _adapter?.Dispose();
        _adapter = DbClient.CreateTableAdapter(tableName);
        DataTable table = new();
        _adapter.Fill(table);

        // Archive and audit tables are always read-only; other tables respect UserSession permissions.
        bool readOnly = DbConfig.IsReadOnlyTable(tableName);
        BindGrid(table, readOnly || (!UserSession.CanInsert && !UserSession.CanUpdate), !readOnly && UserSession.CanInsert,
            !readOnly && (UserSession.CanInsert || UserSession.CanUpdate), !readOnly && UserSession.CanDelete,
            $"Loaded dbo.{tableName} ({table.Rows.Count} rows)");

        // Convert foreign-key ID columns into readable dropdowns on editable tables.
        if (!readOnly) ApplyLookupColumns();
        // Column 0 is always the auto-incrementing IDENTITY primary key — lock it so users can't edit it.
        if (_grid.Columns.Count > 0) _grid.Columns[0].ReadOnly = true;
        // Hide password hashes when an Admin inspects dbo.AppUsers.
        if (_grid.Columns.Contains("PasswordHash")) _grid.Columns["PasswordHash"]!.Visible = false;
    });

    // Replaces raw foreign-key integer columns (e.g., PatientID, DoctorID, DepartmentID) with
    // DataGridViewComboBoxColumn dropdowns so users pick names instead of memorizing numeric IDs.
    private void ApplyLookupColumns()
    {
        // Start at index 1 to skip column 0 (the table's own primary key, e.g. PatientID on Patients).
        for (int i = 1; i < _grid.Columns.Count; i++)
        {
            DataGridViewColumn col = _grid.Columns[i];
            if (!DbConfig.ForeignKeyLookups.TryGetValue(col.Name, out var lookup)) continue;

            DataGridViewComboBoxColumn combo = new()
            {
                Name = col.Name, HeaderText = lookup.Header, DataPropertyName = col.DataPropertyName,
                DataSource = DbClient.Query(lookup.LookupSql), ValueMember = "Id", DisplayMember = "Label",
                DisplayStyle = DataGridViewComboBoxDisplayStyle.DropDownButton, FlatStyle = FlatStyle.Flat
            };
            _grid.Columns.RemoveAt(i);
            _grid.Columns.Insert(i, combo);
        }
    }

    // Commits any pending in-cell edits in the grid and pushes all Added/Modified rows to SQL Server.
    private void SaveTable()
    {
        if (_viewingReport || _adapter is null) { MessageBox.Show("Load an editable table before saving."); return; }
        RunSafe(() =>
        {
            // Validate() + EndEdit() flush the currently focused cell's text into the underlying DataTable
            // before _adapter.Update(_dt) sends SQL INSERT/UPDATE statements.
            Validate();
            _grid.EndEdit();
            if (!UserSession.CanUpdate && _dt.GetChanges(DataRowState.Modified) is not null)
            {
                MessageBox.Show("You do not have Update permission to modify existing records.");
                return;
            }
            DbClient.UpdateAdapter(_adapter, _dt);
            // Reload the table so SQL Server defaults, IDENTITY keys, and trigger-computed columns
            // (like TotalProcedureCost and UpdatedAt) appear immediately in the grid.
            LoadTable();
            _statusLabel.Text = $"Saved changes to dbo.{_cmbTables.Text}.";
        });
    }

    // Deletes the currently highlighted row after confirmation.
    // For Examinations, Patients, and Doctors, routes through archiving stored procedures so the deleted data
    // is preserved in [Deleted Examination Records] / [Deleted Patient Records] / [Deleted Doctor's List].
    private void DeleteSelected()
    {
        if (_viewingReport || DbConfig.IsReadOnlyTable(_cmbTables.Text) || _grid.CurrentRow is null || _grid.CurrentRow.IsNewRow) return;

        // Column 0 holds the primary key; if it is null/DBNull, the row hasn't been saved to SQL yet.
        object? rawId = _grid.CurrentRow.Cells[0].Value;
        if (rawId is null || rawId == DBNull.Value) { MessageBox.Show("Save the new row before deleting it."); return; }

        int id = Convert.ToInt32(rawId);
        if (MessageBox.Show($"Delete record #{id} from {_cmbTables.Text}?", "Confirm", MessageBoxButtons.YesNo) != DialogResult.Yes) return;

        RunSafe(() =>
        {
            // Try the archiving stored procedure first; for non-archived tables (like Departments or ProcedureCatalog),
            // delete only the target row via SqlDataAdapter and roll back its in-memory state if SQL rejects the delete.
            if (!DbClient.DeleteArchivedRecord(_cmbTables.Text, id, UserSession.CurrentUser) &&
                _grid.CurrentRow.DataBoundItem is DataRowView drv)
            {
                DataRow row = drv.Row;
                try
                {
                    row.Delete();
                    if (_adapter is not null) DbClient.UpdateAdapter(_adapter, [row]);
                }
                catch
                {
                    row.RejectChanges();
                    throw;
                }
            }
            LoadTable();
            _statusLabel.Text = $"Deleted record #{id} from dbo.{_cmbTables.Text}.";
        });
    }
}
