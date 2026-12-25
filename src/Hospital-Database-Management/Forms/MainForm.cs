// ============================================================================
// Forms/MainForm.cs — Main Application Workspace Window (Core & Lifecycle)
// ============================================================================
// Builds the entire UI in code (no WinForms Designer file) and connects user
// actions to the Data/ and Services/ layers. The window is laid out top-to-bottom as:
//   1. Header bar    : Shows the logged-in user/permissions + "Switch User" button
//   2. Tabbed ribbon : 4 tabs (Tables, Reports, Import/Export & Backup, Users [Admin only])
//   3. Main DataGrid : Displays either an editable database table OR a read-only report
//   4. Status bar    : Shows row counts and feedback messages at the bottom
//
// Permissions from UserSession (Read/Insert/Update/Delete/IsAdmin) control which
// buttons, tabs, and grid editing capabilities are enabled.
//
// Partial files:
//   - MainForm.cs              : Fields, constructor, events, grid binding & lifecycle
//   - MainForm.Layout.cs       : Header, tabbed toolbar, dynamic sizing & control factories
//   - MainForm.Tables.cs       : Table loading, FK lookup dropdowns, save & archive delete
//   - MainForm.Reports.cs      : Report filter visibility, execution & .XLS/.DOC export
//   - MainForm.DataAndAdmin.cs : Import/export, backup/restore dialogs & admin user creation
// ============================================================================

using System.Data;
using Microsoft.Data.SqlClient;

namespace MedicalProcedureTracker;

public sealed partial class MainForm : Form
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
    private readonly ComboBox _cmbTables;
    private readonly ComboBox _cmbReports;
    private readonly ComboBox _cmbFilter;

    // Dynamic report filter controls — shown/hidden per report by UpdateReportFilterInputs().
    private readonly Label _lblFirst, _lblLast, _lblExtra, _lblCombo, _lblFrom, _lblTo;
    private readonly TextBox _txtFirst, _txtLast, _txtExtra;
    private readonly DateTimePicker _dtpFrom, _dtpTo;

    // Backup/Restore path input (Import/Export & Backup tab).
    private readonly TextBox _txtBak;

    // New user creation controls (Users [Admin] tab).
    private readonly TextBox _txtNewUser, _txtNewPass, _txtNewFull;
    private readonly CheckBox _chkRead, _chkInsert, _chkUpdate, _chkDelete;

    // Shared grid action buttons, tabbed toolbar, central data grid, and bottom status bar label.
    private readonly Button _btnSave;
    private readonly Button _btnDelete;
    private readonly TabControl _tabs = new() { Dock = DockStyle.Top };
    private readonly DataGridView _grid = new()
    {
        Dock = DockStyle.Fill,
        AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill,
        ColumnHeadersHeightSizeMode = DataGridViewColumnHeadersHeightSizeMode.AutoSize
    };
    private readonly ToolStripStatusLabel _statusLabel = new() { Spring = true, TextAlign = ContentAlignment.MiddleLeft };

    public MainForm()
    {
        Text = $"MedicalExamTrackingDB — {UserSession.CurrentUser}";
        Rectangle workArea = Screen.FromControl(this).WorkingArea;
        ClientSize = new Size(Math.Min(S(1180), Math.Max(S(920), workArea.Width - S(40))), Math.Min(S(640), Math.Max(S(500), workArea.Height - S(60))));
        MinimumSize = new Size(Math.Min(S(920), workArea.Width), Math.Min(S(500), workArea.Height));
        StartPosition = FormStartPosition.CenterScreen;

        _grid.RowTemplate.Height = Math.Max(_grid.RowTemplate.Height, S(24));

        // Initialize DPI-scaled toolbar inputs and filter controls.
        _cmbTables = Cmb(225);
        _cmbReports = Cmb(215);
        _cmbFilter = Cmb(145);

        _lblFirst = Lbl("First:"); _lblLast = Lbl("Last:"); _lblExtra = Lbl("Filter:");
        _lblCombo = Lbl("Status:"); _lblFrom = Lbl("From:"); _lblTo = Lbl("To:");
        _txtFirst = Box(95, "First Name"); _txtLast = Box(95, "Last Name"); _txtExtra = Box(115, "Filter");
        _dtpFrom = Dtp(); _dtpTo = Dtp();

        _txtBak = Box(250, "Default SQL backup path");

        _txtNewUser = Box(115, "Username"); _txtNewPass = Box(115, "Password", true); _txtNewFull = Box(150, "Full Name");
        _chkRead = Chk("Read", true); _chkInsert = Chk("Insert"); _chkUpdate = Chk("Update"); _chkDelete = Chk("Delete");

        // Create Save & Delete buttons once so BindGrid() can toggle their Enabled state
        // depending on whether the user is viewing a writable table, a read-only table, or a report.
        _btnSave = Btn("Save Changes", 105, UserSession.CanInsert || UserSession.CanUpdate, (_, _) => SaveTable());
        _btnDelete = Btn("Delete Selected (Archive)", 170, UserSession.CanDelete, (_, _) => DeleteSelected());

        InitializeEvents();
        BuildLayout();
        UpdateReportFilterInputs();
        UpdateTabsHeight();

        // Automatically load the first table on startup if the user has Read permission.
        if (UserSession.CanRead) LoadTable();
        else _statusLabel.Text = "Signed in without Read permission.";
    }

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

    protected override void OnLoad(EventArgs e) { base.OnLoad(e); UpdateTabsHeight(); }
    protected override void OnShown(EventArgs e) { base.OnShown(e); UpdateTabsHeight(); }
    protected override void OnDpiChanged(DpiChangedEventArgs e) { base.OnDpiChanged(e); UpdateTabsHeight(); }

    // Release unmanaged ADO.NET resources held by the active SqlDataAdapter and DataTable on window close.
    protected override void Dispose(bool disposing) { if (disposing) { _adapter?.Dispose(); _dt.Dispose(); } base.Dispose(disposing); }

    // Wraps UI actions so any SQL/IO exception is shown cleanly in a MessageBox instead of crashing the app.
    private static void RunSafe(Action action) { try { action(); } catch (Exception ex) { MessageBox.Show(ex.Message); } }
}
