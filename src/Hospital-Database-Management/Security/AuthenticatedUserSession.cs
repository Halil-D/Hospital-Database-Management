// ============================================================================
// Security/AuthenticatedUserSession.cs — In-Memory Authenticated User & Permission State
// ============================================================================
// Global in-memory session for the currently signed-in application user.
// Populated by LoginForm after dbo.sp_AuthenticateUser succeeds, and cleared
// on logout ("Switch User").
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

// Global in-memory session for the currently signed-in application user.
// Populated by LoginForm after dbo.sp_AuthenticateUser succeeds, and cleared on logout.
public static class UserSession
{
    public static string CurrentUser { get; private set; } = "";
    public static bool IsAdmin { get; private set; }
    public static bool CanRead { get; private set; }
    public static bool CanInsert { get; private set; }
    public static bool CanUpdate { get; private set; }
    public static bool CanDelete { get; private set; }

    // Loads user identity and permission flags from the single DataRow returned by sp_AuthenticateUser.
    // Admins (or the built-in "admin" username) automatically receive every permission.
    public static void Set(DataRow r)
    {
        CurrentUser = Convert.ToString(r["Username"]) ?? "";
        IsAdmin = Convert.ToBoolean(r["IsAdmin"]) || CurrentUser.Equals("admin", StringComparison.OrdinalIgnoreCase);
        CanRead = IsAdmin || Convert.ToBoolean(r["CanRead"]);
        CanInsert = IsAdmin || Convert.ToBoolean(r["CanInsert"]);
        CanUpdate = IsAdmin || Convert.ToBoolean(r["CanUpdate"]);
        CanDelete = IsAdmin || Convert.ToBoolean(r["CanDelete"]);
    }

    // Clears the current session (called when clicking "Switch User").
    public static void Reset() { CurrentUser = ""; IsAdmin = CanRead = CanInsert = CanUpdate = CanDelete = false; }

    // Builds the human-readable banner text shown in the top-left of MainForm,
    // e.g. "User: dr.selim — Read, Insert, Update" or "User: Admin — Admin (Full Access)".
    public static string Summary() => IsAdmin
        ? $"User: {CurrentUser} — Admin (Full Access)"
        : $"User: {CurrentUser} — {string.Join(", ", new[] { CanRead ? "Read" : null, CanInsert ? "Insert" : null, CanUpdate ? "Update" : null, CanDelete ? "Delete" : null }.Where(p => p is not null).DefaultIfEmpty("No Permissions"))}";
}
