// ============================================================================
// Models/ReportFilterSpecification.cs — Report Filter & Stored Procedure Metadata
// ============================================================================
// Defines the configuration record describing each selectable report in the
// "Reports" tab so both the UI (MainForm) and query runner (ReportQueryRunner)
// stay driven by a single configuration list.
// ============================================================================

namespace MedicalProcedureTracker;

// Describes one selectable report in the "Reports" tab so both the UI (MainForm)
// and query runner (ReportQueryRunner.RunReport) stay driven by a single configuration list.
//   DisplayName     : Label shown in the report dropdown
//   ProcedureName   : SQL Server stored procedure to execute
//   UsesNameFilters : If true, shows First Name / Last Name boxes (@FirstName, @LastName)
//   ExtraParam/Label: Optional extra text filter (e.g. @DepartmentName, @SearchKeyword, @DeletedBy)
//   ComboParam/Label/Items: Optional dropdown filter (e.g. @Status or @Category)
//   UsesDateRange   : If true, shows From / To date pickers (@StartDate, @EndDate)
public sealed record ReportSpec(
    string DisplayName, string ProcedureName, bool UsesNameFilters,
    string? ExtraParam, string? ExtraLabel,
    string? ComboParam, string? ComboLabel, string[]? ComboItems,
    bool UsesDateRange);
