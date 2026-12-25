// ============================================================================
// Forms/MainForm.Layout.cs — Header, Tabbed Ribbon & DPI-Aware UI Factories
// ============================================================================
// Constructs the MainForm visual hierarchy (header bar, 4-tab ribbon, status
// bar), dynamically resizes the tab strip for DPI/wrapping, and provides
// concise DPI-scaled WinForms control factory helpers.
// ============================================================================

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Constructs the top header bar, the tabbed toolbar, and the bottom status strip.
    private void BuildLayout()
    {
        // Top header displaying the signed-in user's permissions and a "Switch User" button.
        TableLayoutPanel header = new()
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            ColumnCount = 2,
            RowCount = 1,
            Padding = Pad(10, 4, 10, 4)
        };
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

        Button btnSwitch = Btn("Switch User", 100, true, (_, _) => { UserSession.Reset(); LogoutRequested = true; Close(); });
        btnSwitch.Margin = Padding.Empty;
        header.Controls.Add(new Label { Text = UserSession.Summary(), AutoSize = true, Anchor = AnchorStyles.Left }, 0, 0);
        header.Controls.Add(btnSwitch, 1, 0);

        // Tabbed ribbon hosting the 4 feature areas (height adapts dynamically to DPI and wrapped controls).
        _tabs.Height = S(84);

        // Tab 1: Direct table browsing and CRUD editing.
        AddTab("Tables", Lbl("Table:"), _cmbTables, Btn("Refresh", 90, UserSession.CanRead, (_, _) => LoadTable()), _btnSave, _btnDelete);

        // Tab 2: Parameterized clinical & audit reports + Excel/Word export buttons.
        AddTab("Reports", Lbl("Report:"), _cmbReports, _lblFirst, _txtFirst, _lblLast, _txtLast, _lblExtra, _txtExtra,
            _lblCombo, _cmbFilter, _lblFrom, _dtpFrom, _lblTo, _dtpTo,
            Btn("Search", 66, UserSession.CanRead, (_, _) => RunReport()),
            Btn(".XLS", 56, UserSession.CanRead, (_, _) => SaveReport("xls")),
            Btn(".DOC", 56, UserSession.CanRead, (_, _) => SaveReport("doc")));

        // Tab 3: Bulk CSV/TXT/XLS import, CSV/TXT export, and Admin-only SQL backup/restore.
        AddTab("Import / Export & Backup",
            Btn("Import CSV/TXT/XLS", 140, UserSession.CanInsert, (_, _) => ImportFile()),
            Btn("Export CSV/TXT", 115, UserSession.CanRead, (_, _) => ExportFile()),
            Lbl("Backup (.bak):"), _txtBak,
            Btn("Browse...", 75, UserSession.IsAdmin, (_, _) => { if (PickSavePath("SQL Backup (*.bak)|*.bak", Path.GetFileName(_txtBak.Text), Path.GetDirectoryName(_txtBak.Text), false) is { } p) _txtBak.Text = p; }),
            Btn("Backup", 75, UserSession.IsAdmin, (_, _) => RunSafe(() => { string p = BackupService.Backup(_txtBak.Text.Trim()); _txtBak.Text = p; MessageBox.Show(_statusLabel.Text = $"Backup saved to {p}"); })),
            Btn("Restore", 75, UserSession.IsAdmin, (_, _) =>
            {
                if (MessageBox.Show("Restore database from the selected .bak file?", "Confirm Restore", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                RunSafe(() => { BackupService.Restore(_txtBak.Text.Trim()); LoadTable(); MessageBox.Show(_statusLabel.Text = $"Database restored from {_txtBak.Text.Trim()}"); });
            }));

        // Tab 4 (Admin only): Quick form to create new application accounts with custom permissions.
        if (UserSession.IsAdmin)
            AddTab("Users (Admin)", Lbl("New User:"), _txtNewUser, _txtNewPass, _txtNewFull, _chkRead, _chkInsert, _chkUpdate, _chkDelete,
                Btn("Create User", 105, true, (_, _) => CreateUser()));

        // Resize the ribbon to fit the active tab's controls and switch grid mode when changing tabs.
        _tabs.SelectedIndexChanged += (_, _) =>
        {
            UpdateTabsHeight();
            if (_tabs.SelectedIndex == 0 && _viewingReport) LoadTable();
            else if (_tabs.SelectedIndex == 1 && !_viewingReport) RunReport();
        };
        _tabs.SizeChanged += (_, _) => UpdateTabsHeight();

        StatusStrip statusBar = new();
        statusBar.Items.Add(_statusLabel);

        // WinForms processes Dock layout from back-to-front (last added docks first), so adding
        // _grid (Fill) first and header/_tabs/statusBar after ensures _grid fills only the remaining center area.
        Controls.AddRange(new Control[] { _grid, _tabs, header, statusBar });
    }

    // Helper that creates a TabPage containing a wrapping, DPI-padded FlowLayoutPanel toolbar.
    private void AddTab(string title, params Control[] controls)
    {
        FlowLayoutPanel bar = new() { Dock = DockStyle.Fill, Padding = Pad(6, 5, 6, 5), WrapContents = true, AutoScroll = false };
        bar.Controls.AddRange(controls);
        TabPage page = new(title);
        page.Controls.Add(bar);
        _tabs.TabPages.Add(page);
    }

    // Dynamically sizes the TabControl height to fit the active tab's toolbar controls (including tab
    // header chrome and any wrapped rows) so toolbar items never get clipped under the DataGridView.
    private void UpdateTabsHeight()
    {
        if (_tabs.SelectedTab is not { Controls: [FlowLayoutPanel bar, ..] } page) return;
        Rectangle display = _tabs.DisplayRectangle;
        if (display.Width <= 0) return;

        int chromeHeight = _tabs.Height - display.Height;
        int availWidth = Math.Max(1, display.Width - page.Padding.Horizontal);
        int contentHeight = bar.GetPreferredSize(new Size(availWidth, 0)).Height;
        int targetHeight = chromeHeight + page.Padding.Vertical + contentHeight + S(2);
        if (_tabs.Height != targetHeight)
            _tabs.Height = targetHeight;
    }

    // --- DPI-aware UI control factory helpers used throughout MainForm() and BuildLayout() ---
    private int S(int px) => LogicalToDeviceUnits(px);
    private Padding Pad(int l, int t, int r, int b) => new(S(l), S(t), S(r), S(b));
    private Label Lbl(string text) => new() { Text = text, AutoSize = true, Anchor = AnchorStyles.Left, Margin = Pad(6, 4, 2, 4) };
    private ComboBox Cmb(int w) => new() { Width = S(w), DropDownStyle = ComboBoxStyle.DropDownList, Anchor = AnchorStyles.Left, Margin = Pad(4, 4, 8, 4) };
    private TextBox Box(int w, string hint, bool pwd = false) => new() { Width = S(w), PlaceholderText = hint, UseSystemPasswordChar = pwd, Anchor = AnchorStyles.Left, Margin = Pad(3, 4, 6, 4) };
    private CheckBox Chk(string text, bool on = false) => new() { Text = text, Checked = on, AutoSize = true, Anchor = AnchorStyles.Left, Margin = Pad(6, 4, 4, 4) };
    private DateTimePicker Dtp() => new() { Width = S(120), Format = DateTimePickerFormat.Short, ShowCheckBox = true, Checked = false, Anchor = AnchorStyles.Left, Margin = Pad(2, 4, 6, 4) };
    private Button Btn(string text, int minWidth, bool en, EventHandler fn)
    {
        Button b = new()
        {
            Text = text,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            MinimumSize = new Size(S(minWidth), S(28)),
            Padding = Pad(8, 0, 8, 0),
            Enabled = en,
            Anchor = AnchorStyles.Left,
            Margin = Pad(4, 3, 4, 3)
        };
        b.Click += fn;
        return b;
    }
}
