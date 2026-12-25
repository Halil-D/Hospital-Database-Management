// ============================================================================
// Forms/MainForm.ReportFilteringAndExport.cs — Report Filters, Run & Export
// ============================================================================
// Synchronizes report filter controls with the selected ReportSpec, executes
// report stored procedures via ReportQueryRunner, and saves report output as
// Excel/Word-compatible HTML files.
// ============================================================================

using System.Data;

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // Shows or hides the report filter controls (First/Last name, extra text box, combo dropdown,
    // date range pickers) to match the ReportSpec of whichever report is currently selected.
    private void UpdateReportFilterInputs()
    {
        ReportSpec s = DbConfig.Reports[Math.Clamp(_cmbReports.SelectedIndex, 0, DbConfig.Reports.Length - 1)];
        _lblFirst.Visible = _txtFirst.Visible = _lblLast.Visible = _txtLast.Visible = s.UsesNameFilters;
        _lblExtra.Visible = _txtExtra.Visible = s.ExtraLabel is not null;
        if (s.ExtraLabel is not null) { _lblExtra.Text = s.ExtraLabel; _txtExtra.PlaceholderText = s.ExtraLabel.TrimEnd(':'); }

        _lblCombo.Visible = _cmbFilter.Visible = s.ComboItems is not null;
        if (s.ComboItems is not null)
        {
            _lblCombo.Text = s.ComboLabel!;
            _cmbFilter.Items.Clear();
            _cmbFilter.Items.AddRange(s.ComboItems);
            _cmbFilter.SelectedIndex = 0;
        }

        _lblFrom.Visible = _dtpFrom.Visible = _lblTo.Visible = _dtpTo.Visible = s.UsesDateRange;
        UpdateTabsHeight();
    }

    // Runs the selected report stored procedure using the current filter bar values and shows results read-only.
    private void RunReport() => RunSafe(() =>
    {
        if (!UserSession.CanRead) return;
        _viewingReport = true;
        // DateTimePickers have ShowCheckBox = true: only send a date filter when the user checked the box.
        DataTable table = ReportQueryRunner.RunReport(_cmbReports.SelectedIndex, _txtFirst.Text.Trim(), _txtLast.Text.Trim(), _txtExtra.Text.Trim(),
            _cmbFilter.Text, _dtpFrom.Checked ? _dtpFrom.Value : null, _dtpTo.Checked ? _dtpTo.Value : null);
        BindGrid(table, true, false, false, false, $"Report: {_cmbReports.Text} ({table.Rows.Count} rows)");
    });

    // Exports the active report as an HTML-formatted .xls (Excel) or .doc (Word) file.
    private void SaveReport(string ext)
    {
        if (!_viewingReport) RunReport();
        if (PickSavePath($"*.{ext}|*.{ext}", $"Report_{DateTime.Now:yyyyMMdd_HHmm}.{ext}") is not { } path) return;
        RunSafe(() => { HtmlReportExporter.ExportHtmlReport(_dt, _cmbReports.Text, path); MessageBox.Show(_statusLabel.Text = $"Saved: {path}"); });
    }
}
