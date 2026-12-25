// ============================================================================
// Forms/DatabaseLoginDialog.cs — Database Connection & User Authentication Dialog
// ============================================================================
// Displayed first when the app starts (and again whenever someone clicks
// "Switch User"). It collects:
//   1. The SQL Server instance name (e.g., localhost, .\SQLEXPRESS, (localdb)\MSSQLLocalDB)
//   2. An application username and password stored in dbo.AppUsers
//
// Authentication runs inside SQL Server via dbo.sp_AuthenticateUser, which
// hashes the password with SHA-256 and returns the user's permission flags.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed class LoginForm : Form
{
    // Input fields hosted in a DPI-aware TableLayoutPanel so labels never overlap text boxes.
    private readonly TextBox _txtServer = new() { Dock = DockStyle.Fill };
    private readonly TextBox _txtUser = new() { Dock = DockStyle.Fill };
    private readonly TextBox _txtPass = new() { Dock = DockStyle.Fill, UseSystemPasswordChar = true }; // Mask typed password characters

    public LoginForm()
    {
        // Configure basic dialog window appearance (centered, non-resizable).
        Text = "Database Login";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;

        int S(int px) => LogicalToDeviceUnits(px);

        _txtServer.MinimumSize = new Size(S(220), 0);
        _txtServer.Margin = new Padding(0, 0, 0, S(10));
        _txtUser.Margin = new Padding(0, 0, 0, S(10));
        _txtPass.Margin = new Padding(0, 0, 0, S(14));

        // 2-column grid: column 0 auto-sizes to the widest label ("SQL Server:") at any DPI/font scale,
        // guaranteeing a clean gap before the text boxes in column 1.
        TableLayoutPanel layout = new()
        {
            ColumnCount = 2,
            RowCount = 4,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            Padding = new Padding(S(20), S(18), S(20), S(18))
        };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
        for (int i = 0; i < 4; i++)
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));

        Label MakeLabel(string text, int bottomGap) => new()
        {
            Text = text,
            AutoSize = true,
            Anchor = AnchorStyles.Left,
            Margin = new Padding(0, 0, S(12), S(bottomGap))
        };

        layout.Controls.Add(MakeLabel("SQL Server:", 10), 0, 0);
        layout.Controls.Add(_txtServer, 1, 0);
        layout.Controls.Add(MakeLabel("Username:", 10), 0, 1);
        layout.Controls.Add(_txtUser, 1, 1);
        layout.Controls.Add(MakeLabel("Password:", 14), 0, 2);
        layout.Controls.Add(_txtPass, 1, 2);

        // Wire up Login and Exit buttons aligned cleanly with the input column.
        TableLayoutPanel buttons = new()
        {
            ColumnCount = 2,
            RowCount = 1,
            Dock = DockStyle.Top,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            Margin = Padding.Empty
        };
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
        buttons.RowStyles.Add(new RowStyle(SizeType.AutoSize));

        Button btnLogin = new()
        {
            Text = "Login",
            AutoSize = true,
            Dock = DockStyle.Top,
            MinimumSize = new Size(S(95), S(30)),
            Margin = new Padding(0, 0, S(5), 0)
        };
        btnLogin.Click += OnLoginClick;

        Button btnCancel = new()
        {
            Text = "Exit",
            AutoSize = true,
            Dock = DockStyle.Top,
            MinimumSize = new Size(S(95), S(30)),
            Margin = new Padding(S(5), 0, 0, 0)
        };
        btnCancel.Click += (_, _) => Close();

        buttons.Controls.Add(btnLogin, 0, 0);
        buttons.Controls.Add(btnCancel, 1, 0);
        layout.Controls.Add(buttons, 1, 3);

        Controls.Add(layout);
        ClientSize = layout.GetPreferredSize(Size.Empty);
        layout.Dock = DockStyle.Fill;

        // Pressing Enter triggers Login; pressing Escape triggers Exit.
        AcceptButton = btnLogin;
        CancelButton = btnCancel;
    }

    // Attempts to connect to the chosen SQL Server and verify the user's credentials.
    private void OnLoginClick(object? sender, EventArgs e)
    {
        // Save the server name globally so all subsequent queries in DbClient target it.
        DbConfig.ServerName = _txtServer.Text.Trim();
        try
        {
            // Call the SQL authentication stored procedure. It returns 1 row on valid
            // credentials (with permission flags), or 0 rows if invalid/inactive.
            DataTable dt = DbClient.Query("dbo.sp_AuthenticateUser", CommandType.StoredProcedure, ("@Username", _txtUser.Text), ("@Password", _txtPass.Text));
            if (dt.Rows.Count == 0) { MessageBox.Show("Invalid username or password."); return; }

            // Store the authenticated user's profile & permissions for the session,
            // then signal Program.cs (via DialogResult.OK) to open MainForm.
            UserSession.Set(dt.Rows[0]);
            DialogResult = DialogResult.OK;
            Close();
        }
        catch (Exception ex) { MessageBox.Show("SQL Connection Error:\n" + ex.Message); }
    }
}
