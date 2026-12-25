// ============================================================================
// Data/ForeignKeyDropdownQueries.cs — Foreign-Key ID to Readable Label Lookups
// ============================================================================
// Defines the lookup SQL queries used by MainForm to replace raw numeric
// foreign-key ID columns in the DataGridView with human-readable dropdowns.
// ============================================================================

namespace MedicalProcedureTracker;

public static partial class DbConfig
{
    // Maps foreign-key column names (e.g. "PatientID") to a friendly column header and a lookup query.
    // MainForm uses this to replace raw numeric ID cells in the grid with readable dropdown lists
    // (for example, showing "Ahmet Yılmaz (10234567890)" instead of "1").
    public static readonly Dictionary<string, (string Header, string LookupSql)> ForeignKeyLookups = new(StringComparer.OrdinalIgnoreCase)
    {
        ["DepartmentID"]    = ("Department", "SELECT DepartmentID AS Id, DepartmentName AS Label FROM dbo.Departments ORDER BY DepartmentName"),
        ["PatientID"]       = ("Patient", "SELECT PatientID AS Id, CONCAT(FirstName, N' ', LastName, N' (', NationalID, N')') AS Label FROM dbo.Patients ORDER BY LastName, FirstName"),
        ["DoctorID"]        = ("Doctor", "SELECT DoctorID AS Id, CONCAT(Title, N' ', FirstName, N' ', LastName) AS Label FROM dbo.Doctors ORDER BY LastName, FirstName"),
        ["ProcedureTypeID"] = ("Procedure", "SELECT ProcedureTypeID AS Id, CONCAT(ProcedureCode, N' - ', ProcedureName) AS Label FROM dbo.ProcedureCatalog ORDER BY ProcedureCode"),
        ["ExaminationID"]   = ("Examination", "SELECT e.ExaminationID AS Id, CONCAT(N'#', e.ExaminationID, N' - ', p.FirstName, N' ', p.LastName) AS Label FROM dbo.Examinations e JOIN dbo.Patients p ON e.PatientID = p.PatientID ORDER BY e.ExaminationID DESC")
    };
}
