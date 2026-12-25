// ============================================================================
// Services/DataTransferService.cs — CSV, TXT, XLS/XML Import & Report Export
// ============================================================================
// Handles bulk transactional imports from delimited/Excel XML files into
// SQL Server, as well as exporting DataTables to CSV/TXT or HTML-formatted
// .xls/.doc reports.
// ============================================================================

using System.Data;
using System.Globalization;
using System.Net;
using System.Text;
using System.Xml.Linq;
using Microsoft.Data.SqlClient;
using Microsoft.VisualBasic.FileIO;

namespace MedicalProcedureTracker;

public static class DataTransferService
{
    // Bulk-imports rows from a CSV, TXT (pipe/semicolon/comma), or Excel XML (.xls/.xml) file
    // into either dbo.Patients or dbo.ProcedureCatalog using an all-or-nothing SQL transaction.
    // Returns the target table name and how many rows were inserted vs. updated (upsert).
    public static (string TargetTable, int Inserted, int Updated) ImportFile(string filePath)
    {
        List<string[]> rows = ReadImportRows(filePath);
        if (rows.Count < 2) throw new InvalidOperationException("File must include a header row and at least one data row.");

        // Auto-detect target table by inspecting the first header cell (strip UTF-8 BOM '\uFEFF' if present):
        // "NationalID" -> Patients import; anything else -> ProcedureCatalog import.
        bool isPatients = rows[0][0].TrimStart('\uFEFF').Equals("NationalID", StringComparison.OrdinalIgnoreCase);
        int inserted = 0, updated = 0;

        using SqlConnection conn = new(DbClient.ConnStr());
        conn.Open();
        // Wrap the whole file in a transaction so a bad row rolls back the entire import cleanly.
        using SqlTransaction tx = conn.BeginTransaction();
        try
        {
            foreach (string[] c in rows.Skip(1)) // Skip row 0 (the header row)
            {
                // Each upsert stored procedure sets @ActionTaken to "INSERTED" or "UPDATED".
                SqlParameter action = new("@ActionTaken", SqlDbType.VarChar, 10) { Direction = ParameterDirection.Output };
                if (isPatients)
                {
                    if (c.Length < 7) continue; // Skip incomplete/malformed patient rows
                    DateTime.TryParse(c[3], CultureInfo.InvariantCulture, DateTimeStyles.None, out DateTime dob);
                    using SqlCommand cmd = DbClient.BuildCmd(conn, tx, "dbo.sp_ImportPatientRecord", CommandType.StoredProcedure, [
                        ("@NationalID", c[0]), ("@FirstName", c[1]), ("@LastName", c[2]),
                        ("@DateOfBirth", dob == default ? new DateTime(1990, 1, 1) : dob.Date), // Fallback date if unparseable
                        ("@Gender", c[4]), ("@BloodType", c[5]), ("@Phone", c[6]),
                        ("@Email", Col(c, 7)), ("@Address", Col(c, 8)), ("@InsuranceProvider", Col(c, 9))
                    ], action);
                    cmd.ExecuteNonQuery();
                }
                else
                {
                    if (c.Length < 4) continue; // Skip incomplete/malformed procedure rows
                    // Normalize decimal separator (',' -> '.') so European and US numbers both parse reliably.
                    decimal.TryParse(c[3].Replace(',', '.'), NumberStyles.Any, CultureInfo.InvariantCulture, out decimal fee);
                    int duration = int.TryParse(Col(c, 4), out int d) ? d : 20; // Default to 20 min if missing
                    using SqlCommand cmd = DbClient.BuildCmd(conn, tx, "dbo.sp_ImportProcedureCatalogItem", CommandType.StoredProcedure, [
                        ("@ProcedureCode", c[0]), ("@ProcedureName", c[1]), ("@Category", c[2]),
                        ("@StandardFee", fee), ("@EstimatedDurationMin", duration),
                        ("@RequiresFasting", Col(c, 5) == "1"), ("@Description", Col(c, 6))
                    ], action);
                    cmd.ExecuteNonQuery();
                }

                if (string.Equals(Convert.ToString(action.Value), "INSERTED", StringComparison.OrdinalIgnoreCase)) inserted++;
                else updated++;
            }

            tx.Commit();
            return (isPatients ? "Patients" : "ProcedureCatalog", inserted, updated);
        }
        catch { tx.Rollback(); throw; }
    }

    // Exports the currently displayed DataTable to a CSV (comma-separated) or TXT (pipe-separated) file.
    // Properly quotes and escapes values containing the delimiter, quotes, or line breaks (RFC 4180 style).
    public static void ExportDelimited(DataTable table, string filePath)
    {
        char sep = filePath.EndsWith(".txt", StringComparison.OrdinalIgnoreCase) ? '|' : ',';
        static string Esc(string v, char s) => v.IndexOfAny([s, '"', '\n', '\r']) >= 0 ? $"\"{v.Replace("\"", "\"\"")}\"" : v;
        IEnumerable<string> lines = new[] { string.Join(sep, table.Columns.Cast<DataColumn>().Select(c => Esc(c.ColumnName, sep))) }
            .Concat(table.Rows.Cast<DataRow>().Select(r => string.Join(sep, r.ItemArray.Select(v => Esc(Convert.ToString(v, CultureInfo.InvariantCulture) ?? "", sep)))));
        File.WriteAllText(filePath, string.Join(Environment.NewLine, lines), Encoding.UTF8);
    }

    // Exports a report DataTable as a clean UTF-8 HTML document with a bordered <table>.
    // Saved with a .xls or .doc extension because Microsoft Excel and Word natively open
    // HTML tables as spreadsheets/documents without requiring heavy Office interop libraries.
    // UTF-8 BOM (new UTF8Encoding(true)) ensures Turkish/Unicode characters render properly in Excel/Word.
    public static void ExportHtmlReport(DataTable table, string title, string filePath)
    {
        string hdr = string.Concat(table.Columns.Cast<DataColumn>().Select(c => $"<th>{WebUtility.HtmlEncode(c.ColumnName)}</th>"));
        string body = string.Concat(table.Rows.Cast<DataRow>().Select(r => $"<tr>{string.Concat(r.ItemArray.Select(v => $"<td>{WebUtility.HtmlEncode(Convert.ToString(v))}</td>"))}</tr>"));
        File.WriteAllText(filePath, $"<html><meta charset='utf-8'><body><h3>{WebUtility.HtmlEncode(title)}</h3><table border='1'><tr>{hdr}</tr>{body}</table></body></html>", new UTF8Encoding(true));
    }

    // Safe array indexer that returns "" instead of throwing IndexOutOfRangeException for optional trailing columns.
    private static string Col(string[] c, int i) => i < c.Length ? c[i] : "";

    // Parses an import file into a list of string arrays (one array per row).
    // Supports two formats:
    //   1. Excel 2003 XML Spreadsheet (.xls / .xml) — extracts <Row>/<Cell> elements via LINQ to XML.
    //   2. Delimited text (.csv / .txt) — auto-detects '|', ';', or ',' per line and handles quoted fields.
    private static List<string[]> ReadImportRows(string filePath)
    {
        string ext = Path.GetExtension(filePath);
        if (ext.Equals(".xls", StringComparison.OrdinalIgnoreCase) || ext.Equals(".xml", StringComparison.OrdinalIgnoreCase))
            return XDocument.Load(filePath).Descendants().Where(e => e.Name.LocalName == "Row")
                .Select(r => r.Elements().Where(c => c.Name.LocalName == "Cell").Select(c => c.Value.Trim()).ToArray())
                .Where(r => r.Length > 0).ToList();

        List<string[]> rows = [];
        foreach (string line in File.ReadLines(filePath, Encoding.UTF8).Where(l => !string.IsNullOrWhiteSpace(l)))
        {
            string sep = line.Contains('|') ? "|" : line.Contains(';') ? ";" : ",";
            using TextFieldParser p = new(new StringReader(line)) { TextFieldType = FieldType.Delimited, HasFieldsEnclosedInQuotes = true };
            p.SetDelimiters(sep);
            if (p.ReadFields() is { } f) rows.Add(f.Select(s => s.Trim()).ToArray());
        }
        return rows;
    }
}
