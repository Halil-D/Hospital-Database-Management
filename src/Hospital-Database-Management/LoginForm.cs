// ============================================================================
// LoginForm.cs — Database Connection & User Authentication Dialog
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
    // Input fields positioned manually inside the fixed-size dialog window.
    private readonly TextBox _txtServer = new() { Location = new Point(110, 20), Width = 200 };
    private readonly TextBox _txtUser = new() { Location = new Point(110, 55), Width = 200 };
    private readonly TextBox _txtPass = new() { Location = new Point(110, 90), Width = 200, UseSystemPasswordChar = true }; // Mask typed password characters

    public LoginForm()
    {
        // Configure basic dialog window appearance (centered, non-resizable).
        Text = "Database Login";
        ClientSize = new Size(340, 180);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;

        // Add field labels alongside their corresponding text boxes.
        Controls.AddRange(new Control[]
        {
            new Label { Text = "SQL Server:", Location = new Point(20, 23), AutoSize = true }, _txtServer,
            new Label { Text = "Username:", Location = new Point(20, 58), AutoSize = true }, _txtUser,
            new Label { Text = "Password:", Location = new Point(20, 93), AutoSize = true }, _txtPass
        });

        // Wire up Login and Exit buttons.
        Button btnLogin = new() { Text = "Login", Location = new Point(110, 130), Size = new Size(95, 30) };
        btnLogin.Click += OnLoginClick;
        Button btnCancel = new() { Text = "Exit", Location = new Point(215, 130), Size = new Size(95, 30) };
        btnCancel.Click += (_, _) => Close();
        Controls.AddRange(new Control[] { btnLogin, btnCancel });

        // Pressing Enter triggers Login; pressing Escape triggers Exit.
        AcceptButton = btnLogin;
        CancelButton = btnCancel;
    }

    // Attempts to connect to the chosen SQL Server and verify the user's credentials.
    private void OnLoginClick(object? sender, EventArgs e)
    {
        // Save the server name globally so all subsequent queries in Db.cs target it.
        Db.ServerName = _txtServer.Text.Trim();
        try
        {
            // Call the SQL authentication stored procedure. It returns 1 row on valid
            // credentials (with permission flags), or 0 rows if invalid/inactive.
            DataTable dt = Db.Query("dbo.sp_AuthenticateUser", CommandType.StoredProcedure, ("@Username", _txtUser.Text), ("@Password", _txtPass.Text));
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
