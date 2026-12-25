// ============================================================================
// Data/BuiltInReportDefinitions.cs — Configuration for the 5 Built-In Reports
// ============================================================================
// Maps each report dropdown option in MainForm to its SQL Server stored
// procedure and specifies which filter inputs (name, keyword, combo, dates)
// are enabled for that report.
// ============================================================================

namespace MedicalProcedureTracker;

public static partial class DbConfig
{
    // Definitions for the 5 built-in reports. Each entry maps a UI option to its SQL stored procedure
    // and tells MainForm which filter inputs (name, keyword, dropdown, date range) to show.
    public static readonly ReportSpec[] Reports =
    [
        new("1. Patient Exams by Name", "dbo.sp_Report_PatientExaminationsByName", true, null, null,
            "@Status", "Status:", ["All", "Scheduled", "In Progress", "Completed", "Cancelled"], true),
        new("2. Doctor Workload by Name", "dbo.sp_Report_DoctorPerformanceByName", true, "@DepartmentName", "Department:", null, null, null, false),
        new("3. Procedure Utilization", "dbo.sp_Report_ProcedureUtilization", false, "@SearchKeyword", "Keyword:",
            "@Category", "Category:", ["All", "Examination", "Diagnostic Imaging", "Laboratory", "Minor Intervention", "Consultation"], true),
        new("4. Department Summary", "dbo.sp_Report_DepartmentClinicalSummary", false, "@DepartmentName", "Department:", null, null, null, true),
        new("5. Deleted Exams Archive", "dbo.sp_Report_DeletedExaminationsArchive", true, "@DeletedBy", "Deleted By:", null, null, null, false)
    ];
}
