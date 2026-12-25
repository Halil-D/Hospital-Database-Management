// ============================================================================
// Services/BulkFileImporter.cs — Transactional CSV/TXT/XLS/XML Bulk Importer
// ============================================================================
// Parses delimited (.csv/.txt) and Excel 2003 XML (.xls/.xml) files and
// bulk-upserts rows into dbo.Patients or dbo.ProcedureCatalog inside an
// all-or-nothing SQL Server transaction.
// ============================================================================

using System.Data;
using System.Globalization;
using System.Text;
using System.Xml.Linq;
using Microsoft.Data.SqlClient;
using Microsoft.VisualBasic.FileIO;

namespace MedicalProcedureTracker;

public static class BulkFileImporter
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
