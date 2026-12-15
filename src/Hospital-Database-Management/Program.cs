// ============================================================================
// Program.cs — Application Entry Point
// ============================================================================
// This file starts the Windows Forms desktop app and manages the top-level
// Login -> Main Window -> Switch User loop.
// ============================================================================

namespace MedicalProcedureTracker;

internal static class Program
{
    // Windows Forms UI components (like file dialogs and the clipboard) require
    // the main thread to run in Single-Threaded Apartment (STA) mode.
    [STAThread]
    private static void Main()
    {
        // Applies default WinForms settings: high-DPI scaling, visual styles,
        // and standard text rendering.
        ApplicationConfiguration.Initialize();

        // Keep cycling between the Login dialog and the Main window so a user
        // can click "Switch User" without restarting the whole program.
        while (true)
        {
            // Step 1: Show the login modal dialog. If the user clicks Exit or
            // closes the window (anything other than DialogResult.OK), quit.
            using LoginForm login = new();
            if (login.ShowDialog() != DialogResult.OK)
                break;

            // Step 2: Login succeeded — open the main database management window
            // and block here until the user closes it or clicks "Switch User".
            using MainForm main = new();
            Application.Run(main);

            // Step 3: If the user closed the window normally (not via "Switch User"),
            // exit the loop and terminate the app. Otherwise loop back to LoginForm.
            if (!main.LogoutRequested)
                break;
        }
    }
}
