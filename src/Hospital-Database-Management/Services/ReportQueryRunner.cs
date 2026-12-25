// ============================================================================
// Services/ReportQueryRunner.cs — Stored-Procedure Report Execution
// ============================================================================
// Executes any of the 5 built-in clinical and audit reports defined in
// DbConfig.Reports, passing only the parameters supported by that report.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public static class ReportQueryRunner
{
    // Executes one of the 5 reports from DbConfig.Reports, forwarding only the parameters that
    // the chosen ReportSpec actually accepts.
    public static DataTable RunReport(int idx, string first, string last, string extra, string combo, DateTime? start, DateTime? end)
    {
        ReportSpec s = DbConfig.Reports[Math.Clamp(idx, 0, DbConfig.Reports.Length - 1)];
        List<(string, object?)> p = [];
        if (s.UsesNameFilters) { p.Add(("@FirstName", first)); p.Add(("@LastName", last)); }
        if (s.ExtraParam is not null) p.Add((s.ExtraParam, extra));
        if (s.ComboParam is not null) p.Add((s.ComboParam, combo));
        if (s.UsesDateRange) { p.Add(("@StartDate", start?.Date)); p.Add(("@EndDate", end?.Date)); }
        return DbClient.Query(s.ProcedureName, CommandType.StoredProcedure, [.. p]);
    }
}
