// ============================================================================
// Services/HtmlReportExporter.cs — Excel (.xls) & Word (.doc) HTML Report Export
// ============================================================================
// Exports report DataTables as UTF-8 BOM HTML documents with a bordered
// <table> that Microsoft Excel and Word open natively without Office interop.
// ============================================================================

using System.Data;
using System.Net;
using System.Text;

namespace MedicalProcedureTracker;

public static class HtmlReportExporter
{
    // Exports a report DataTable as a clean UTF-8 HTML document with a bordered <table>.
    // Saved with a .xls or .doc extension because Microsoft Excel and Word natively open
    // HTML tables as spreadsheets/documents without requiring heavy Office interop libraries.
    // UTF-8 BOM (new UTF8Encoding(true)) ensures Turkish/Unicode characters render properly in Excel/Word.
    public static void ExportHtmlReport(DataTable table, string title, string filePath)
    {
        string hdr = string.Concat(table.Columns.Cast<DataColumn>().Select(c => $"<th>{WebUtility.HtmlEncode(c.ColumnName)}</th>"));
        string body = string.Concat(table.Rows.Cast<DataRow>().Where(r => r.RowState != DataRowState.Deleted)
            .Select(r => $"<tr>{string.Concat(r.ItemArray.Select(v => $"<td>{WebUtility.HtmlEncode(Convert.ToString(v))}</td>"))}</tr>"));
        File.WriteAllText(filePath, $"<html><meta charset='utf-8'><body><h3>{WebUtility.HtmlEncode(title)}</h3><table border='1'><tr>{hdr}</tr>{body}</table></body></html>", new UTF8Encoding(true));
    }
}
