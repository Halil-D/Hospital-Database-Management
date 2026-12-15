// ============================================================================
// MainForm.cs — Main Application Workspace Window
// ============================================================================
// Builds the entire UI in code (no WinForms Designer file) and connects user
// actions to Db.cs. The window is laid out top-to-bottom as:
//   1. Header bar    : Shows the logged-in user/permissions + "Switch User" button
//   2. Tabbed ribbon : 4 tabs (Tables, Reports, Import/Export & Backup, Users [Admin only])
//   3. Main DataGrid : Displays either an editable database table OR a read-only report
//   4. Status bar    : Shows row counts and feedback messages at the bottom
//
// Permissions from UserSession (Read/Insert/Update/Delete/IsAdmin) control which
// buttons, tabs, and grid editing capabilities are enabled.
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public sealed class MainForm : Form
{
    // Checked by Program.cs after this window closes: true means re-open LoginForm,
    // false means the user closed the window to quit the application.
    public bool LogoutRequested { get; private set; }

    // Database state for the grid currently on screen:
    //   _adapter       : Active table adapter used to save edits back to SQL Server (null in report mode)
    //   _dt            : In-memory rows currently bound to _grid
    //   _viewingReport : Tracks whether _grid is showing a report (read-only) vs. a table
    private SqlDataAdapter? _adapter;
    private DataTable _dt = new();
    private bool _viewingReport;

    // Dropdown selectors for choosing a table, a report, or a report's combo filter (Status/Category).
    private readonly ComboBox _cmbTables = new() { Width = 220, DropDownStyle = ComboBoxStyle.DropDownList, Margin = new Padding(4, 4, 8, 4) };
    private readonly ComboBox _cmbReports = new() { Width = 205, DropDownStyle = ComboBoxStyle.DropDownList, Margin = new Padding(4, 4, 8, 4) };
    private readonly ComboBox _cmbFilter = new() { Width = 130, DropDownStyle = ComboBoxStyle.DropDownList, Margin = new Padding(3, 4, 6, 4) };

    // Dynamic report filter controls — shown/hidden per report by UpdateReportFilterInputs().
    private readonly Label _lblFirst = Lbl("First:"), _lblLast = Lbl("Last:"), _lblExtra = Lbl("Filter:"), _lblCombo = Lbl("Status:"), _lblFrom = Lbl("From:"), _lblTo = Lbl("To:");
    private readonly TextBox _txtFirst = Box(85, "First Name"), _txtLast = Box(85, "Last Name"), _txtExtra = Box(105, "Filter");
    private readonly DateTimePicker _dtpFrom = Dtp(), _dtpTo = Dtp();

    // Backup/Restore path input (Import/Export & Backup tab).
    private readonly TextBox _txtBak = Box(250, "Default SQL backup path");

    // New user creation controls (Users [Admin] tab).
    private readonly TextBox _txtNewUser = Box(110, "Username"), _txtNewPass = Box(110, "Password", true), _txtNewFull = Box(145, "Full Name");
    private readonly CheckBox _chkRead = Chk("Read", true), _chkInsert = Chk("Insert"), _chkUpdate = Chk("Update"), _chkDelete = Chk("Delete");

    // Shared grid action buttons, the central data grid, and the bottom status bar label.
    private readonly Button _btnSave;
    private readonly Button _btnDelete;
    private readonly DataGridView _grid = new() { Dock = DockStyle.Fill, AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill };
    private readonly ToolStripStatusLabel _statusLabel = new() { Spring = true, TextAlign = ContentAlignment.MiddleLeft };

    public MainForm()
    {
        Text = $"MedicalExamTrackingDB — {UserSession.CurrentUser}";
        ClientSize = new Size(1120, 620);
        MinimumSize = new Size(920, 500);
        StartPosition = FormStartPosition.CenterScreen;

        // Create Save & Delete buttons once so BindGrid() can toggle their Enabled state
        // depending on whether the user is viewing a writable table, a read-only table, or a report.
        _btnSave = Btn("Save Changes", 105, UserSession.CanInsert || UserSession.CanUpdate, (_, _) => SaveTable());
        _btnDelete = Btn("Delete Selected (Archive)", 170, UserSession.CanDelete, (_, _) => DeleteSelected());

        InitializeEvents();
        BuildLayout();
        UpdateReportFilterInputs();

        // Automatically load the first table on startup if the user has Read permission.
        if (UserSession.CanRead) LoadTable();
        else _statusLabel.Text = "Signed in without Read permission.";
    }

    // Populates dropdown lists and wires up control/grid event handlers.
    private void InitializeEvents()
    {
        // Populate the table dropdown (Admins also get the AppUsers table).
        _cmbTables.Items.AddRange(Db.GetVisibleTables(UserSession.IsAdmin));
        _cmbTables.SelectedIndex = 0;
        _cmbTables.SelectedIndexChanged += (_, _) => LoadTable();

        // Populate the 5 reports; switching reports updates visible filter inputs and runs immediately.
        _cmbReports.Items.AddRange(Db.Reports.Select(r => (object)r.DisplayName).ToArray());
        _cmbReports.SelectedIndex = 0;
        _cmbReports.SelectedIndexChanged += (_, _) => { UpdateReportFilterInputs(); RunReport(); };

        // Allow pressing Enter inside any report text box to execute the search right away.
        foreach (TextBox box in new[] { _txtFirst, _txtLast, _txtExtra })
            box.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; RunReport(); } };

        // Enforce insert-only users (e.g. "reception": CanInsert=true, CanUpdate=false):
        // allow typing into brand-new rows (Added / uncommitted new row), but block editing existing rows.
        _grid.CellBeginEdit += (_, e) =>
        {
            if (!UserSession.CanUpdate && e.RowIndex < _dt.Rows.Count && _dt.Rows[e.RowIndex].RowState != DataRowState.Added)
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

    // Constructs the top header bar, the tabbed toolbar, and the bottom status strip.
    private void BuildLayout()
    {
        // Top header displaying the signed-in user's permissions and a "Switch User" button.
        Panel header = new() { Dock = DockStyle.Top, Height = 36, Padding = new Padding(10, 5, 10, 4) };
        Button btnSwitch = Btn("Switch User", 100, true, (_, _) => { UserSession.Reset(); LogoutRequested = true; Close(); });
        btnSwitch.Dock = DockStyle.Right;
        header.Controls.Add(new Label { Text = UserSession.Summary(), Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft });
        header.Controls.Add(btnSwitch);

        // Tabbed ribbon hosting the 4 feature areas.
        TabControl tabs = new() { Dock = DockStyle.Top, Height = 74 };

        // Tab 1: Direct table browsing and CRUD editing.
        AddTab(tabs, "Tables", Lbl("Table:"), _cmbTables, Btn("Refresh", 90, UserSession.CanRead, (_, _) => LoadTable()), _btnSave, _btnDelete);

        // Tab 2: Parameterized clinical & audit reports + Excel/Word export buttons.
        AddTab(tabs, "Reports", Lbl("Report:"), _cmbReports, _lblFirst, _txtFirst, _lblLast, _txtLast, _lblExtra, _txtExtra,
            _lblCombo, _cmbFilter, _lblFrom, _dtpFrom, _lblTo, _dtpTo,
            Btn("Search", 66, UserSession.CanRead, (_, _) => RunReport()),
            Btn(".XLS", 52, UserSession.CanRead, (_, _) => SaveReport("xls")),
            Btn(".DOC", 52, UserSession.CanRead, (_, _) => SaveReport("doc")));

        // Tab 3: Bulk CSV/TXT/XLS import, CSV/TXT export, and Admin-only SQL backup/restore.
        AddTab(tabs, "Import / Export & Backup",
            Btn("Import CSV/TXT/XLS", 140, UserSession.CanInsert, (_, _) => ImportFile()),
            Btn("Export CSV/TXT", 115, UserSession.CanRead, (_, _) => ExportFile()),
            Lbl("Backup (.bak):"), _txtBak,
            Btn("Browse...", 75, UserSession.IsAdmin, (_, _) => { if (PickSavePath("SQL Backup (*.bak)|*.bak", Path.GetFileName(_txtBak.Text), Path.GetDirectoryName(_txtBak.Text), false) is { } p) _txtBak.Text = p; }),
            Btn("Backup", 75, UserSession.IsAdmin, (_, _) => RunSafe(() => { string p = Db.Backup(_txtBak.Text.Trim()); _txtBak.Text = p; MessageBox.Show(_statusLabel.Text = $"Backup saved to {p}"); })),
            Btn("Restore", 75, UserSession.IsAdmin, (_, _) =>
            {
                if (MessageBox.Show("Restore database from the selected .bak file?", "Confirm Restore", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                RunSafe(() => { Db.Restore(_txtBak.Text.Trim()); LoadTable(); MessageBox.Show(_statusLabel.Text = $"Database restored from {_txtBak.Text.Trim()}"); });
            }));

        // Tab 4 (Admin only): Quick form to create new application accounts with custom permissions.
        if (UserSession.IsAdmin)
            AddTab(tabs, "Users (Admin)", Lbl("New User:"), _txtNewUser, _txtNewPass, _txtNewFull, _chkRead, _chkInsert, _chkUpdate, _chkDelete,
                Btn("Create User", 105, true, (_, _) => CreateUser()));

        // Automatically switch the main grid between table mode and report mode when changing tabs.
        tabs.SelectedIndexChanged += (_, _) =>
        {
            if (tabs.SelectedIndex == 0 && _viewingReport) LoadTable();
            else if (tabs.SelectedIndex == 1 && !_viewingReport) RunReport();
        };

        StatusStrip statusBar = new();
        statusBar.Items.Add(_statusLabel);

        // WinForms processes Dock layout from back-to-front (last added docks first), so adding
        // _grid (Fill) first and header/tabs/statusBar after ensures _grid fills only the remaining center area.
        Controls.AddRange(new Control[] { _grid, tabs, header, statusBar });
    }

    // Helper that creates a TabPage containing a single horizontally scrollable FlowLayoutPanel toolbar.
    private static void AddTab(TabControl tabs, string title, params Control[] controls)
    {
        FlowLayoutPanel bar = new() { Dock = DockStyle.Fill, Padding = new Padding(6, 8, 6, 4), WrapContents = false, AutoScroll = true };
        bar.Controls.AddRange(controls);
        TabPage page = new(title);
        page.Controls.Add(bar);
        tabs.TabPages.Add(page);
    }

    // Shows or hides the report filter controls (First/Last name, extra text box, combo dropdown,
    // date range pickers) to match the ReportSpec of whichever report is currently selected.
    private void UpdateReportFilterInputs()
    {
        ReportSpec s = Db.Reports[Math.Clamp(_cmbReports.SelectedIndex, 0, Db.Reports.Length - 1)];
        _lblFirst.Visible = _txtFirst.Visible = _lblLast.Visible = _txtLast.Visible = s.UsesNameFilters;
        _lblExtra.Visible = _txtExtra.Visible = s.ExtraLabel is not null;
        if (s.ExtraLabel is not null) { _lblExtra.Text = s.ExtraLabel; _txtExtra.PlaceholderText = s.ExtraLabel.TrimEnd(':'); }

        _lblCombo.Visible = _cmbFilter.Visible = s.ComboItems is not null;
        if (s.ComboItems is not null)
        {
            _lblCombo.Text = s.ComboLabel!;
            _cmbFilter.Items.Clear();
            _cmbFilter.Items.AddRange(s.ComboItems);
            _cmbFilter.SelectedIndex = 0;
        }

        _lblFrom.Visible = _dtpFrom.Visible = _lblTo.Visible = _dtpTo.Visible = s.UsesDateRange;
    }

    // Replaces the DataGridView's data source and updates edit/button permissions in one consistent place.
    private void BindGrid(DataTable table, bool readOnly, bool canAdd, bool canSave, bool canDelete, string status)
    {
        _grid.DataSource = null;
        _grid.Columns.Clear();
        _dt = table;
        _grid.DataSource = _dt;
        _grid.ReadOnly = readOnly;
        _grid.AllowUserToAddRows = canAdd;
        // Disable built-in Delete-key row removal so all deletions go through our "Delete Selected (Archive)" button.
        _grid.AllowUserToDeleteRows = false;
        _btnSave.Enabled = canSave;
        _btnDelete.Enabled = canDelete;
        _statusLabel.Text = status;
    }

    // Fetches all rows from the selected SQL table and configures the grid for viewing or editing.
    private void LoadTable() => RunSafe(() =>
    {
        if (!UserSession.CanRead) return;
        _viewingReport = false;
        string tableName = _cmbTables.Text;

        // Dispose the previous adapter before creating a fresh one for the newly selected table.
        _adapter?.Dispose();
        _adapter = Db.CreateTableAdapter(tableName);
        DataTable table = new();
        _adapter.Fill(table);

        // Archive and audit tables are always read-only; other tables respect UserSession permissions.
        bool readOnly = Db.IsReadOnlyTable(tableName);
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
            if (!Db.ForeignKeyLookups.TryGetValue(col.Name, out var lookup)) continue;

            DataGridViewComboBoxColumn combo = new()
            {
                Name = col.Name, HeaderText = lookup.Header, DataPropertyName = col.DataPropertyName,
                DataSource = Db.Query(lookup.LookupSql), ValueMember = "Id", DisplayMember = "Label",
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
            _adapter.Update(_dt);
            // Reload the table so SQL Server defaults, IDENTITY keys, and trigger-computed columns
            // (like TotalProcedureCost and UpdatedAt) appear immediately in the grid.
            LoadTable();
            _statusLabel.Text = $"Saved changes to dbo.{_cmbTables.Text}.";
        });
    }

    // Deletes the currently highlighted row after confirmation.
    // For Examinations and Patients, routes through archiving stored procedures so the deleted data
    // is preserved in [Deleted Examination Records] / [Deleted Patient Records].
    private void DeleteSelected()
    {
        if (_viewingReport || Db.IsReadOnlyTable(_cmbTables.Text) || _grid.CurrentRow is null || _grid.CurrentRow.IsNewRow) return;

        // Column 0 holds the primary key; if it is null/DBNull, the row hasn't been saved to SQL yet.
        object? rawId = _grid.CurrentRow.Cells[0].Value;
        if (rawId is null || rawId == DBNull.Value) { MessageBox.Show("Save the new row before deleting it."); return; }

        int id = Convert.ToInt32(rawId);
        if (MessageBox.Show($"Delete record #{id} from {_cmbTables.Text}?", "Confirm", MessageBoxButtons.YesNo) != DialogResult.Yes) return;

        RunSafe(() =>
        {
            // Try the archiving stored procedure first; for non-archived tables (like Doctors or Departments),
            // remove the row from the grid and let SqlDataAdapter issue a normal DELETE.
            if (!Db.DeleteArchivedRecord(_cmbTables.Text, id, UserSession.CurrentUser)) { _grid.Rows.Remove(_grid.CurrentRow); _adapter?.Update(_dt); }
            LoadTable();
            _statusLabel.Text = $"Deleted record #{id} from dbo.{_cmbTables.Text}.";
        });
    }

    // Runs the selected report stored procedure using the current filter bar values and shows results read-only.
    private void RunReport() => RunSafe(() =>
    {
        if (!UserSession.CanRead) return;
        _viewingReport = true;
        // DateTimePickers have ShowCheckBox = true: only send a date filter when the user checked the box.
        DataTable table = Db.RunReport(_cmbReports.SelectedIndex, _txtFirst.Text.Trim(), _txtLast.Text.Trim(), _txtExtra.Text.Trim(),
            _cmbFilter.Text, _dtpFrom.Checked ? _dtpFrom.Value : null, _dtpTo.Checked ? _dtpTo.Value : null);
        BindGrid(table, true, false, false, false, $"Report: {_cmbReports.Text} ({table.Rows.Count} rows)");
    });

    // Exports the active report as an HTML-formatted .xls (Excel) or .doc (Word) file.
    private void SaveReport(string ext)
    {
        if (!_viewingReport) RunReport();
        if (PickSavePath($"*.{ext}|*.{ext}", $"Report_{DateTime.Now:yyyyMMdd_HHmm}.{ext}") is not { } path) return;
        RunSafe(() => { Db.ExportHtmlReport(_dt, _cmbReports.Text, path); MessageBox.Show(_statusLabel.Text = $"Saved: {path}"); });
    }

    // Opens a file picker (defaulting to the bundled SampleData folder) and bulk-imports the chosen file.
    private void ImportFile()
    {
        using OpenFileDialog ofd = new() { Filter = "Import Files (*.csv;*.txt;*.xls;*.xml)|*.csv;*.txt;*.xls;*.xml", InitialDirectory = Path.Combine(AppContext.BaseDirectory, "SampleData") };
        if (ofd.ShowDialog() != DialogResult.OK) return;
        RunSafe(() =>
        {
            var (table, ins, upd) = Db.ImportFile(ofd.FileName);
            // Refresh the destination table (changing _cmbTables.Text triggers LoadTable automatically if different).
            if (_cmbTables.Text == table) LoadTable(); else _cmbTables.Text = table;
            MessageBox.Show(_statusLabel.Text = $"Imported into dbo.{table}: {ins} inserted, {upd} updated.");
        });
    }

    // Exports whatever rows are currently shown in the grid (table or report) to CSV or pipe-delimited TXT.
    private void ExportFile()
    {
        if (PickSavePath("CSV (*.csv)|*.csv|TXT (*.txt)|*.txt", "Export.csv") is not { } path) return;
        RunSafe(() => { Db.ExportDelimited(_dt, path); MessageBox.Show(_statusLabel.Text = $"Exported {_dt.Rows.Count} rows to {path}"); });
    }

    // Admin action: creates a new user in dbo.AppUsers via dbo.sp_CreateAppUser (which hashes the password).
    private void CreateUser() => RunSafe(() =>
    {
        string username = _txtNewUser.Text.Trim();
        Db.Exec("dbo.sp_CreateAppUser", CommandType.StoredProcedure,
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

    // Release unmanaged ADO.NET resources held by the active SqlDataAdapter and DataTable on window close.
    protected override void Dispose(bool disposing) { if (disposing) { _adapter?.Dispose(); _dt.Dispose(); } base.Dispose(disposing); }

    // Wraps UI actions so any SQL/IO exception is shown cleanly in a MessageBox instead of crashing the app.
    private static void RunSafe(Action action) { try { action(); } catch (Exception ex) { MessageBox.Show(ex.Message); } }

    // --- Compact UI control factory helpers used throughout BuildLayout() and field initializers ---
    private static Label Lbl(string text) => new() { Text = text, AutoSize = true, Margin = new Padding(6, 7, 2, 0) };
    private static TextBox Box(int w, string hint, bool pwd = false) => new() { Width = w, PlaceholderText = hint, UseSystemPasswordChar = pwd, Margin = new Padding(3, 4, 6, 4) };
    private static CheckBox Chk(string text, bool on = false) => new() { Text = text, Checked = on, AutoSize = true, Margin = new Padding(6, 6, 4, 4) };
    private static DateTimePicker Dtp() => new() { Width = 105, Format = DateTimePickerFormat.Short, ShowCheckBox = true, Checked = false, Margin = new Padding(2, 4, 6, 4) };
    private static Button Btn(string text, int w, bool en, EventHandler fn) { Button b = new() { Text = text, Size = new Size(w, 26), Enabled = en, Margin = new Padding(4, 3, 4, 3) }; b.Click += fn; return b; }
}
