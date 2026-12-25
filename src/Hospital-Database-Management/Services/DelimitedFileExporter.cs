// ============================================================================
// Services/DelimitedFileExporter.cs — CSV & Pipe-Delimited TXT Exporter
// ============================================================================
// Exports any DataTable to RFC-4180 CSV (comma-separated) or TXT
// (pipe-separated) UTF-8 text files.
// ============================================================================

using System.Data;
using System.Globalization;
using System.Text;

namespace MedicalProcedureTracker;

public static class DelimitedFileExporter
{
    // Exports the currently displayed DataTable to a CSV (comma-separated) or TXT (pipe-separated) file.
    // Properly quotes and escapes values containing the delimiter, quotes, or line breaks (RFC 4180 style).
    public static void ExportDelimited(DataTable table, string filePath)
    {
        char sep = filePath.EndsWith(".txt", StringComparison.OrdinalIgnoreCase) ? '|' : ',';
        static string Esc(string v, char s) => v.IndexOfAny([s, '"', '\n', '\r']) >= 0 ? $"\"{v.Replace("\"", "\"\"")}\"" : v;
        IEnumerable<string> lines = new[] { string.Join(sep, table.Columns.Cast<DataColumn>().Select(c => Esc(c.ColumnName, sep))) }
            .Concat(table.Rows.Cast<DataRow>().Where(r => r.RowState != DataRowState.Deleted)
                .Select(r => string.Join(sep, r.ItemArray.Select(v => Esc(Convert.ToString(v, CultureInfo.InvariantCulture) ?? "", sep)))));
        File.WriteAllText(filePath, string.Join(Environment.NewLine, lines), Encoding.UTF8);
    }
}
